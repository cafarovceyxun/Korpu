package engine

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"io"
	"math/big"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"korpu/engine/ech"
)

// cdn Cloudflare kimidir: TLS-i özü açır, ECH bilir və yanlış açara düzgününü qaytarır.
type cdn struct {
	conf atomic.Pointer[tls.Config]
	cert tls.Certificate
}

func newCDN(t *testing.T) *cdn {
	key := must(ecdsa.GenerateKey(elliptic.P256(), rand.Reader))
	tmpl := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "cdn"}, DNSNames: []string{"site.example", "public.example"},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour), IsCA: true, BasicConstraintsValid: true,
		KeyUsage: x509.KeyUsageDigitalSignature | x509.KeyUsageCertSign, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}}
	der := must(x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key))
	pemCert := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	old, pub := testCA, ech.Public
	testCA = filepath.Join(t.TempDir(), "cdn.pem")
	os.WriteFile(testCA, pemCert, 0o600)
	ech.Public, ech.Roots = "public.example", x509.NewCertPool()
	ech.Roots.AppendCertsFromPEM(pemCert)
	t.Cleanup(func() { testCA, ech.Public, ech.Roots = old, pub, nil })
	c := &cdn{cert: tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}}
	c.rotate()
	return c
}

// rotate ECH açarını dəyişir; köhnəsi daha qəbul olunmur.
func (c *cdn) rotate() {
	out := string(must(exec.Command("../Vendor/xray", "tls", "ech", "-serverName", "public.example").Output()))
	_, out, _ = strings.Cut(out, "ECH config list:")
	list, keys, _ := strings.Cut(out, "ECH server keys:")
	config := must(base64.StdEncoding.DecodeString(strings.TrimSpace(list)))
	private := must(base64.StdEncoding.DecodeString(strings.TrimSpace(keys)))
	c.conf.Store(&tls.Config{Certificates: []tls.Certificate{c.cert}, NextProtos: []string{"h2", "http/1.1"},
		EncryptedClientHelloKeys: []tls.EncryptedClientHelloKey{{Config: config[2:], PrivateKey: private[2:34], SendAsRetry: true}}})
}

func pipe(a, b net.Conn) {
	go func() { io.Copy(a, b); a.Close(); b.Close() }()
	io.Copy(b, a)
	a.Close()
	b.Close()
}

func TestRoutes(t *testing.T) {
	s := newServer(t) // yalnız «internet» və yoxlama ünvanları üçün
	c := newCDN(t)
	// CDN-in arxasındakı TLS-siz server
	var conf map[string]any
	json.Unmarshal(s.config, &conf)
	port := freePort()
	conf["inbounds"] = []obj{{"listen": "127.0.0.1", "port": port, "protocol": "vless", "settings": obj{"decryption": "none", "clients": []obj{{"id": id}}},
		"streamSettings": obj{"network": "ws", "wsSettings": obj{"path": "/sirr"}}}}
	origin := &server{t: t, config: must(json.Marshal(conf)), xh: port}
	origin.start()
	defer origin.stop()

	var banned atomic.Pointer[[]string]
	ban := func(names ...string) { banned.Store(&names) }
	inner := must(net.Listen("tcp", "127.0.0.1:0"))
	defer inner.Close()
	go func() {
		for {
			n, err := inner.Accept()
			if err != nil {
				return
			}
			go func() {
				u := tls.Server(n, c.conf.Load())
				if u.Handshake() != nil {
					n.Close()
					return
				}
				if o, err := net.Dial("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(port))); err == nil {
					pipe(u, o)
				}
			}()
		}
	}()
	// Firewall: ilk 4 KB-da qadağan olunmuş ad görsə bağlantını cavabsız qoyur.
	outer := must(net.Listen("tcp", "127.0.0.1:0"))
	defer outer.Close()
	go func() {
		for {
			n, err := outer.Accept()
			if err != nil {
				return
			}
			go func() {
				o := must(net.Dial("tcp", inner.Addr().String()))
				go func() { io.Copy(n, o); n.Close() }()
				var seen []byte
				b := make([]byte, 4096)
				for {
					k, err := n.Read(b)
					if err != nil {
						o.Close()
						return
					}
					if len(seen) < 4096 {
						seen = append(seen, b[:k]...)
						for _, name := range *banned.Load() {
							if bytes.Contains(seen, []byte(name)) {
								time.Sleep(20 * time.Second)
								n.Close()
								o.Close()
								return
							}
						}
					}
					o.Write(b[:k])
				}
			}()
		}
	}()

	p := Profile{ID: "R", Name: "R", Address: "127.0.0.1", Port: outer.Addr().(*net.TCPAddr).Port, UserID: id, Network: "ws", Path: "/sirr", Host: "site.example", SNI: "site.example"}
	dir := t.TempDir()
	Remember(dir)
	t.Cleanup(func() { memory.file, memory.routes = "", nil })
	expect := func(route string, limit time.Duration) {
		t.Helper()
		start := time.Now()
		w, err := find(context.Background(), p)
		if d := time.Since(start); err != nil || w.route != route || d > limit {
			t.Fatalf("%q gözlənilirdi: %q %v %v", route, w.route, err, d)
		}
	}
	ban("site.example") // domen açıq görünsə bağlantı ölür: ECH onu heç vaxt göstərməməlidir
	expect(hidden, time.Second)
	ban("public.example") // ECH-in özü bağlıdır
	expect(plain, 4*time.Second)
	ban("site.example", "public.example")
	expect(fragment, 6*time.Second)
	expect(fragment, 4*time.Second) // yadda qalıb, adi yolu gözləmir
	memory.routes = nil
	Remember(dir)
	if remembered("R") != fragment {
		t.Error("yol faylda saxlanmayıb")
	}

	// Açar dəyişəndə tunel özü təzələyir, qırılmır.
	ban("site.example")
	oldTick, oldRenew := tick, renew
	tick, renew = 100*time.Millisecond, 300*time.Millisecond
	defer func() { tick, renew = oldTick, oldRenew }()
	device, fd := phone(t)
	e := &events{make(chan string, 20), fd}
	Start(encode(request{Profiles: []Profile{p}}), e)
	defer Stop()
	e.want(t, "connecting")
	e.want(t, "on")
	if _, err := get(device, "/trace"); err != nil {
		t.Fatal(err)
	}
	c.rotate()
	ok := false
	for range 20 {
		if _, err := get(device, "/trace"); err == nil {
			ok = true
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	if st := current0(t); !ok || st.State != "on" || len(e.c) != 0 {
		t.Fatal("açar təzələnmədi:", ok, st)
	}
}
