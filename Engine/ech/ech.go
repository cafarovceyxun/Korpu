// Package ech domeni gizlətmək üçündür: Cloudflare arxasındakı serverin ECH açarını və ünvanını elə tapır ki,
// yolda heç kim nə DNS sorğusunda, nə də TLS salamlaşmasında domeni görmür. Telefon mühərriki və Mac eyni kodu işlədir.
package ech

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"io"
	"net"
	"net/http"
	"slices"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

var (
	Public = "cloudflare-ech.com" // Cloudflare-in bütün ECH bağlantılarında açıq görünən ümumi ad
	dohURL = "https://cloudflare-dns.com/dns-query"
	dohIP  = "104.16.249.249:443" // 1.1.1.1 çox yerdə bağlıdır; bu, Cloudflare-in adi sayt ünvanıdır
	Roots  *x509.CertPool         // yalnız testlərdə
)

// Key `addr` (IP:port) ünvanındakı serverin ECH açarını özündən alır. Açar adətən DNS-dədir, amma filtrlər həmin
// qeydi bağlayır. Standartda (RFC 9849) isə server yanlış açar görəndə düzgününü qaytarır və bunu `Public` adının
// sertifikatı ilə təsdiqləyir, ona görə yolda saxtalaşdırmaq olmur. Server ECH bilmirsə xəta qayıdır.
func Key(ctx context.Context, addr string) ([]byte, error) {
	c, err := (&net.Dialer{Timeout: 8 * time.Second}).DialContext(ctx, "tcp", addr)
	if err != nil {
		return nil, err
	}
	defer c.Close()
	ctx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	// Standart TLS: uTLS bu cavabda `Public` sertifikatını yoxlaya bilmir.
	err = tls.Client(c, &tls.Config{ServerName: "example.com", EncryptedClientHelloConfigList: decoy(), RootCAs: Roots}).HandshakeContext(ctx)
	if err == nil {
		return nil, errors.New("server ECH bilmir")
	}
	var r *tls.ECHRejectionError
	if errors.As(err, &r) && len(r.RetryConfigList) > 0 {
		return r.RetryConfigList, nil
	}
	return nil, err
}

// decoy təsadüfi açarlı ECHConfigList: X25519, HKDF-SHA256, AES-128-GCM.
func decoy() []byte {
	k, _ := ecdh.X25519().GenerateKey(rand.Reader)
	c := append([]byte{7, 0, 0x20, 0, 32}, k.PublicKey().Bytes()...)
	c = append(c, 0, 4, 0, 1, 0, 1, 0, byte(len(Public)))
	c = append(append(c, Public...), 0, 0)
	return append([]byte{0, byte(len(c) + 4), 0xfe, 0x0d, 0, byte(len(c))}, c...)
}

// Lookup domenin IPv4 ünvanını şifrəli DNS ilə tapır; DNS serverinin adı da ECH ilə gizlədilir.
func Lookup(ctx context.Context, host string) (string, error) {
	name, err := dnsmessage.NewName(host + ".")
	if err != nil {
		return "", err
	}
	q := dnsmessage.Message{Header: dnsmessage.Header{RecursionDesired: true},
		Questions: []dnsmessage.Question{{Name: name, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET}}}
	body, err := q.Pack()
	if err != nil {
		return "", err
	}
	key, err := Key(ctx, dohIP)
	if err != nil {
		return "", err
	}
	r, err := http.NewRequestWithContext(ctx, "POST", dohURL, bytes.NewReader(body))
	if err != nil {
		return "", err
	}
	// Standart TLS: uTLS-in Chrome görünüşü bu serverin ECH ilə cavabını səhv yoxlayır.
	d := &tls.Dialer{Config: &tls.Config{EncryptedClientHelloConfigList: key, NextProtos: []string{"h2"}, ServerName: r.URL.Hostname()}}
	t := &http.Transport{ForceAttemptHTTP2: true, DialTLSContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return d.DialContext(ctx, "tcp", dohIP)
	}}
	defer t.CloseIdleConnections()
	r.Header.Set("Content-Type", "application/dns-message")
	r.Header.Set("Accept", "application/dns-message")
	r.Header.Set("User-Agent", "")
	res, err := t.RoundTrip(r)
	if err != nil {
		return "", err
	}
	defer res.Body.Close()
	b, err := io.ReadAll(io.LimitReader(res.Body, 1<<16))
	if err != nil {
		return "", err
	}
	var a dnsmessage.Message
	if err := a.Unpack(b); err != nil {
		return "", err
	}
	for _, e := range a.Answers {
		if v, ok := e.Body.(*dnsmessage.AResource); ok {
			return net.IP(v.A[:]).String(), nil
		}
	}
	return "", errors.New("ünvan yoxdur")
}

// Resolve şifrəli və sistem DNS-ini eyni anda soruşur. Şifrəli cavab üstündür, çünki sistem DNS-i saxtalaşdırıla bilər;
// iki saniyəyə gəlməsə sistemin cavabı götürülür. IPv4 yolu olmayan şəbəkədə sistemin (NAT64) ünvanı işlənir.
// `private` şifrəli cavabın işləndiyini bildirir.
func Resolve(ctx context.Context, host string) (ip string, private bool, err error) {
	if net.ParseIP(host) != nil {
		return host, true, nil
	}
	v4 := false
	if c, err := net.Dial("udp4", "1.1.1.1:53"); err == nil { // paket getmir, yalnız marşrut yoxlanır
		c.Close()
		v4 = true
	}
	safe, system := make(chan string, 1), make(chan string, 1)
	go func() {
		ip := ""
		if v4 {
			ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
			defer cancel()
			ip, _ = Lookup(ctx, host)
		}
		safe <- ip
	}()
	go func() {
		list, _ := net.DefaultResolver.LookupHost(ctx, host)
		if i := slices.IndexFunc(list, func(a string) bool { return net.ParseIP(a).To4() != nil }); v4 && i >= 0 {
			list = list[i:]
		}
		system <- append(list, "")[0]
	}()
	for i, c := range []chan string{safe, system} {
		select {
		case ip := <-c:
			if ip != "" {
				return ip, i == 0, nil
			}
		case <-ctx.Done():
			return "", false, ctx.Err()
		}
	}
	return "", false, errors.New(host + " ünvanı tapılmadı.")
}
