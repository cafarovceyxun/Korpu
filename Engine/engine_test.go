package engine

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"runtime"
	"strings"
	"syscall"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
)

const id = "11111111-2222-4333-8444-555555555555"

// Tests/main.swift ilə eyni nümunələr: iki oxuyucu eyni nəticə verməlidir.
func TestLinks(t *testing.T) {
	ws, err := parseLink(" vless://" + id + "@cdn.example.com:443?encryption=none&security=tls&type=ws&sni=cdn.example.com&host=cdn.example.com&path=%2Fabc%2Fd#Mac%20WS\n")
	if err != nil || ws.Path != "/abc/d" || ws.Name != "Mac WS" || ws.Network != "ws" || ws.Port != 443 || ws.problem() != "" {
		t.Fatal(ws, err)
	}
	x, err := parseLink("vless://" + id + "@cdn.example.com:443?security=tls&type=xhttp&path=%2Fq&mode=auto")
	if err != nil || x.SNI != "cdn.example.com" || x.Host != x.SNI || x.Mode != "auto" || x.Name != "XHTTP" {
		t.Fatal(x, err)
	}
	for _, bad := range []string{"https://example.com", "vless://səhv@example.com:443?security=tls&type=ws",
		"vless://" + id + "@example.com?security=tls&type=ws", "vless://" + id + "@example.com:443?type=ws",
		"vless://" + id + "@example.com:443?security=tls&type=grpc",
		"vless://" + id + "@203.0.113.7:443?security=reality&type=tcp&flow=xtls-rprx-vision&sni=a.example.com&pbk=qısa",
		"vless://" + id + "@203.0.113.7:443?security=reality&type=tcp&sni=a.example.com&pbk=" + strings.Repeat("A", 43)} {
		if _, err := parseLink(bad); err == nil {
			t.Error("qəbul olundu:", bad)
		}
	}
	re, err := parseLink("vless://" + id + "@203.0.113.7:443?encryption=none&security=reality&type=tcp&flow=xtls-rprx-vision&sni=site.example.com&fp=chrome&pbk=" + strings.Repeat("A", 43) + "&sid=0a1b#Birbaşa")
	if back, _ := parseLink(re.link()); err != nil || !re.reality() || re.SNI != "site.example.com" || re.ShortID != "0a1b" || back.PublicKey != re.PublicKey || back.Name != "Birbaşa" {
		t.Fatal(re, err)
	}
	odd := ws
	odd.Name, odd.Path, odd.Fingerprint = "Ev & iş + ə", "/a b?ed=1&x=+", "chrome"
	back, err := parseLink(odd.link())
	back.ID = odd.ID
	if err != nil || back != odd {
		t.Fatal(back, err)
	}
	if r := ws.redact("dial wss://cdn/abc/d user " + strings.ToUpper(id)); strings.Contains(r, "abc/d") || strings.Contains(r, "2222") {
		t.Error(r)
	}
	if r := directRules("https://www.bank.az/giris, *.gov.az\naz x!y"); !reflect.DeepEqual(r, []string{"bank.az", "gov.az", "az"}) {
		t.Error(r)
	}
}

func must[T any](v T, err error) T {
	if err != nil {
		panic(err)
	}
	return v
}

// server əsl Xray serveri və onun arxasındakı «internet»: bütün ünvanlar bir lokal HTTP və DNS cavabdehinə gedir.
type server struct {
	t      *testing.T
	config []byte
	cmd    *exec.Cmd
	ws, xh int
}

func freePort() int {
	l := must(net.Listen("tcp", "127.0.0.1:0"))
	defer l.Close()
	return l.Addr().(*net.TCPAddr).Port
}

func newServer(t *testing.T) *server {
	dir := t.TempDir()
	key := must(ecdsa.GenerateKey(elliptic.P256(), rand.Reader))
	tmpl := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "localhost"}, DNSNames: []string{"localhost"},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour), IsCA: true, BasicConstraintsValid: true,
		KeyUsage: x509.KeyUsageDigitalSignature | x509.KeyUsageCertSign, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der := must(x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key))
	crt, k := filepath.Join(dir, "c.pem"), filepath.Join(dir, "k.pem")
	os.WriteFile(crt, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}), 0o600)
	os.WriteFile(k, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: must(x509.MarshalPKCS8PrivateKey(key))}), 0o600)
	testCA = crt

	web := must(net.Listen("tcp", "127.0.0.1:0"))
	mux := http.NewServeMux()
	mux.HandleFunc("/generate_204", func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(204) })
	mux.HandleFunc("/trace", func(w http.ResponseWriter, _ *http.Request) { fmt.Fprint(w, "fl=1\nip=203.0.113.10\nloc=DE\n") })
	mux.HandleFunc("/big", func(w http.ResponseWriter, _ *http.Request) { io.CopyN(w, zeros{}, 20<<20) })
	go http.Serve(web, mux)
	go serveDNS(must(net.ListenPacket("udp", web.Addr().String())))
	checkURL, exitURL = "http://check.example/generate_204", "http://check.example/trace"

	s := &server{t: t, ws: freePort(), xh: freePort()}
	in := func(port int, network string) obj {
		return obj{"listen": "127.0.0.1", "port": port, "protocol": "vless",
			"settings": obj{"decryption": "none", "clients": []obj{{"id": id}}},
			"streamSettings": obj{"network": network, "security": "tls", network + "Settings": obj{"path": "/sirr"},
				"tlsSettings": obj{"certificates": []obj{{"certificateFile": crt, "keyFile": k}}}}}
	}
	s.config = must(json.Marshal(obj{"log": obj{"loglevel": "error"}, "inbounds": []obj{in(s.ws, "ws"), in(s.xh, "xhttp")},
		"outbounds": []obj{{"protocol": "freedom", "settings": obj{"redirect": web.Addr().String(), "finalRules": []obj{{"action": "allow"}}}}}}))
	s.start()
	t.Cleanup(func() { s.stop(); web.Close() })
	return s
}

type zeros struct{}

func (zeros) Read(b []byte) (int, error) { return len(b), nil }

func serveDNS(c net.PacketConn) {
	b := make([]byte, 1500)
	for {
		n, from, err := c.ReadFrom(b)
		if err != nil {
			return
		}
		var m dnsmessage.Message
		if m.Unpack(b[:n]) != nil {
			continue
		}
		q := m.Questions[0]
		m.Response, m.Additionals = true, nil
		h := dnsmessage.ResourceHeader{Name: q.Name, Class: q.Class, TTL: 60}
		switch q.Type {
		case dnsmessage.TypeA:
			m.Answers = []dnsmessage.Resource{{Header: h, Body: &dnsmessage.AResource{A: [4]byte{203, 0, 113, 5}}}}
		case dnsmessage.TypeAAAA:
			m.Answers = []dnsmessage.Resource{{Header: h, Body: &dnsmessage.AAAAResource{AAAA: [16]byte{0x20, 1}}}}
		case dnsmessage.TypeTXT:
			m.Answers = []dnsmessage.Resource{{Header: h, Body: &dnsmessage.TXTResource{TXT: []string{"salam"}}}}
		}
		c.WriteTo(must(m.Pack()), from)
	}
}

func (s *server) start() {
	s.cmd = exec.Command("../Vendor/xray", "run", "-config", "stdin:")
	s.cmd.Stdin, s.cmd.Stdout, s.cmd.Stderr = bytes.NewReader(s.config), os.Stderr, os.Stderr
	if err := s.cmd.Start(); err != nil {
		s.t.Fatal("Vendor/xray lazımdır (./fetch-xray.sh): ", err)
	}
	for range 100 {
		if c, err := net.Dial("tcp", fmt.Sprintf("127.0.0.1:%d", s.xh)); err == nil {
			c.Close()
			return
		}
		time.Sleep(50 * time.Millisecond)
	}
	s.t.Fatal("server qalxmadı")
}

func (s *server) stop() { s.cmd.Process.Kill(); s.cmd.Wait() }

func (s *server) profile(name, network string, port int) Profile {
	return Profile{ID: name, Name: name, Address: "localhost", Port: port, UserID: id, Network: network, Path: "/sirr", Host: "localhost", SNI: "localhost"}
}

// phone telefonun şəbəkə yığınıdır; paketləri tunel deskriptoruna iOS-dakı kimi 4 baytlıq başlıqla yazır.
func phone(t *testing.T) (*stack.Stack, int) {
	fds := must(syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0))
	for _, fd := range fds {
		syscall.SetsockoptInt(fd, syscall.SOL_SOCKET, syscall.SO_SNDBUF, 1<<20)
		syscall.SetsockoptInt(fd, syscall.SOL_SOCKET, syscall.SO_RCVBUF, 4<<20)
	}
	ep := channel.New(1024, MTU, "")
	s := stack.New(stack.Options{NetworkProtocols: []stack.NetworkProtocolFactory{ipv4.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol}})
	s.CreateNIC(1, ep)
	s.AddProtocolAddress(1, tcpip.ProtocolAddress{Protocol: ipv4.ProtocolNumber, AddressWithPrefix: tcpip.AddrFrom4([4]byte{198, 18, 0, 1}).WithPrefix()}, stack.AddressProperties{})
	s.SetRouteTable([]tcpip.Route{{Destination: header.IPv4EmptySubnet, NIC: 1}})
	ctx, cancel := context.WithCancel(context.Background())
	go func() {
		for {
			p := ep.ReadContext(ctx)
			if p == nil {
				return
			}
			syscall.Write(fds[0], append([]byte{0, 0, 0, 2}, p.ToView().AsSlice()...))
			p.DecRef()
		}
	}()
	go func() {
		b := make([]byte, 4096)
		for {
			n, err := syscall.Read(fds[0], b)
			if err != nil || n == 0 {
				return
			}
			p := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(append([]byte(nil), b[4:n]...))})
			ep.InjectInbound(ipv4.ProtocolNumber, p)
			p.DecRef()
		}
	}()
	t.Cleanup(func() { cancel(); s.Close() })
	return s, fds[1]
}

func get(s *stack.Stack, path string) (int64, error) {
	c := http.Client{Timeout: 20 * time.Second, Transport: &http.Transport{DisableKeepAlives: true, DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return gonet.DialContextTCP(ctx, s, tcpip.FullAddress{Addr: tcpip.AddrFrom4([4]byte{203, 0, 113, 5}), Port: 80}, ipv4.ProtocolNumber)
	}}}
	r, err := c.Get("http://site.example" + path)
	if err != nil {
		return 0, err
	}
	defer r.Body.Close()
	return io.Copy(io.Discard, r.Body)
}

func query(t *testing.T, s *stack.Stack, q dnsmessage.Type) dnsmessage.Message {
	c := must(gonet.DialUDP(s, nil, &tcpip.FullAddress{Addr: tcpip.AddrFrom4([4]byte{1, 1, 1, 1}), Port: 53}, ipv4.ProtocolNumber))
	defer c.Close()
	c.SetDeadline(time.Now().Add(5 * time.Second))
	m := dnsmessage.Message{Header: dnsmessage.Header{ID: 7, RecursionDesired: true},
		Questions: []dnsmessage.Question{{Name: dnsmessage.MustNewName("site.example."), Type: q, Class: dnsmessage.ClassINET}}}
	c.Write(must(m.Pack()))
	b := make([]byte, 1500)
	n, err := c.Read(b)
	if err != nil {
		t.Fatal(q, err)
	}
	var r dnsmessage.Message
	if err := r.Unpack(b[:n]); err != nil {
		t.Fatal(err)
	}
	return r
}

type events struct {
	c  chan string
	fd int
}

func (e *events) Changed(state, message string) { e.c <- state + "|" + message }
func (e *events) OpenTunnel() int               { return e.fd }

func (e *events) want(t *testing.T, prefix string) {
	t.Helper()
	select {
	case s := <-e.c:
		if !strings.HasPrefix(s, prefix) {
			t.Fatalf("%q gözlənilirdi, %q gəldi\n%s", prefix, s, Status(0))
		}
	case <-time.After(40 * time.Second):
		t.Fatalf("%q gəlmədi\n%s", prefix, Status(0))
	}
}

func current0(t *testing.T) (s status) {
	if err := json.Unmarshal([]byte(Status(0)), &s); err != nil {
		t.Fatal(err)
	}
	return
}

func TestTunnel(t *testing.T) {
	tick = 200 * time.Millisecond
	s := newServer(t)
	ws, xh, dead := s.profile("WS", "ws", s.ws), s.profile("XH", "xhttp", s.xh), s.profile("Ölü", "ws", freePort())
	device, fd := phone(t)
	e := &events{make(chan string, 20), fd}

	var probes map[string]int
	json.Unmarshal([]byte(Probe(encode([]Profile{ws, xh, dead}))), &probes)
	if probes["WS"] < 0 || probes["XH"] < 0 || probes["Ölü"] != -1 {
		t.Fatal("yoxlama:", probes)
	}

	// Seçilmiş server ölüdür: ehtiyata keçməlidir.
	if err := Start(encode(request{Profiles: []Profile{xh, dead}, Selected: "Ölü", Failover: true}), e); err != nil {
		t.Fatal(err)
	}
	e.want(t, "connecting")
	e.want(t, "on")
	if st := current0(t); st.Active != "XH" || st.Since == 0 {
		t.Fatal(st)
	}
	if _, err := get(device, "/trace"); err != nil {
		t.Fatal("xhttp:", err, Status(0))
	}
	Stop()
	e.want(t, "off|")

	// Yenidən, bu dəfə WebSocket.
	device, e.fd = phone(t)
	Start(encode(request{Profiles: []Profile{ws}, Selected: "WS"}), e)
	e.want(t, "connecting")
	e.want(t, "on")
	if a := query(t, device, dnsmessage.TypeA); len(a.Answers) != 1 {
		t.Error("A:", a)
	}
	if a := query(t, device, dnsmessage.TypeAAAA); len(a.Answers) != 0 || a.RCode != 0 {
		t.Error("AAAA boş olmalıdır:", a)
	}
	if a := query(t, device, dnsmessage.Type(65)); len(a.Answers) != 0 || a.RCode != 0 {
		t.Error("HTTPS boş olmalıdır:", a)
	}
	if a := query(t, device, dnsmessage.TypeTXT); len(a.Answers) != 1 {
		t.Error("TXT VPN-lə getməlidir:", a)
	}
	start := time.Now()
	n, err := get(device, "/big")
	if err != nil || n != 20<<20 {
		t.Fatal("böyük fayl:", n, err)
	}
	var m runtime.MemStats
	runtime.ReadMemStats(&m)
	t.Logf("20 MB %.1f saniyəyə, yaddaş %d MB", time.Since(start).Seconds(), (m.Sys-m.HeapReleased)>>20)
	if st := current0(t); st.IP != "203.0.113.10" || st.Country != "DE" || st.Down < 20<<20 {
		t.Error(st)
	}

	// Şəbəkə dəyişəndə dərhal, səbəbsiz bərpa.
	NetworkChanged()
	e.want(t, "reconnecting|")
	e.want(t, "on")
	if _, err := get(device, "/trace"); err != nil {
		t.Fatal(err)
	}

	// Server düşür, sonra qayıdır.
	s.stop()
	go get(device, "/trace")
	e.want(t, "reconnecting|Server")
	s.start()
	e.want(t, "on")
	if _, err := get(device, "/trace"); err != nil {
		t.Fatal(err)
	}
	Stop()
	e.want(t, "off|")
	if l := encode(journal.after(0)); strings.Contains(l, "sirr") || strings.Contains(l, id) {
		t.Error("jurnalda sirr qalıb:", l)
	}

	// Heç bir server işləmirsə səbəb göstərilir, sonsuz sınanmır.
	e.fd = -100 // tunel açılmamalıdır
	Start(encode(request{Profiles: []Profile{dead}}), e)
	e.want(t, "connecting")
	e.want(t, "off|Server cavab vermir")
}
