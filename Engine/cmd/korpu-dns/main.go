// korpu-dns Mac tətbiqinin köməkçisidir: serverin ünvanını şifrəli DNS ilə, ECH açarını serverin özündən tapır.
//
//	korpu-dns <host> <port>                  {"ip":"…","ech":"base64","private":true} yazıb çıxır
//	korpu-dns <host> <port> <lokal port>     sonra açarı Xray-ə verməyə davam edir
//
// İkinci halda Xray açarı DNS serverindən soruşur kimi buradan alır və özü təzələyir (echConfigList: "ad+h2c://…").
// stdin bağlananda çıxır: tətbiq çöksə də tək qalmır.
package main

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"sync"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"korpu/engine/ech"
)

const fresh = 5 * time.Minute

func main() {
	if len(os.Args) < 3 {
		os.Exit(2)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()
	ip, private, err := ech.Resolve(ctx, os.Args[1])
	if err != nil {
		fmt.Println("{}")
		os.Exit(1)
	}
	addr := net.JoinHostPort(ip, os.Args[2])
	key, _ := ech.Key(ctx, addr)
	print := func() {
		b, _ := json.Marshal(map[string]any{"ip": ip, "ech": base64.StdEncoding.EncodeToString(key), "private": private})
		fmt.Println(string(b))
	}
	if len(os.Args) < 4 {
		print()
		return
	}
	l, err := net.Listen("tcp", "127.0.0.1:"+os.Args[3])
	if err != nil {
		os.Exit(1)
	}
	print()
	go serve(l, addr, key)
	io.Copy(io.Discard, os.Stdin)
}

func serve(l net.Listener, addr string, key []byte) {
	var mu sync.Mutex
	taken := time.Now()
	s := &http.Server{Protocols: new(http.Protocols), Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(io.LimitReader(r.Body, 4096))
		var m dnsmessage.Message
		if m.Unpack(b) != nil || len(m.Questions) != 1 {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		mu.Lock()
		if time.Since(taken) > fresh {
			ctx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
			if k, err := ech.Key(ctx, addr); err == nil {
				key, taken = k, time.Now()
			}
			cancel()
		}
		k := key
		mu.Unlock()
		q := m.Questions[0]
		h := dnsmessage.ResourceHeader{Name: q.Name, Class: q.Class, TTL: uint32(fresh.Seconds())}
		a := dnsmessage.Message{Header: dnsmessage.Header{ID: m.ID, Response: true}, Questions: m.Questions,
			Answers: []dnsmessage.Resource{{Header: h, Body: &dnsmessage.HTTPSResource{SVCBResource: dnsmessage.SVCBResource{
				Priority: 1, Target: dnsmessage.MustNewName("."), Params: []dnsmessage.SVCParam{{Key: dnsmessage.SVCParamECH, Value: k}}}}}}}
		out, err := a.Pack()
		if err != nil {
			w.WriteHeader(http.StatusInternalServerError)
			return
		}
		w.Header().Set("Content-Type", "application/dns-message")
		w.Write(out)
	})}
	s.Protocols.SetUnencryptedHTTP2(true)
	s.Serve(l)
}
