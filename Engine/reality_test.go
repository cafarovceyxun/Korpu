package engine

import (
	"encoding/json"
	"os/exec"
	"regexp"
	"strconv"
	"testing"
	"time"
)

// Əsl Xray Reality serveri: tunelin içindən trafik, sonra tanımadığı qonağın «ev sahibi» sayta ötürülməsi.
func TestReality(t *testing.T) {
	s := newServer(t)
	out := string(must(exec.Command("../Vendor/xray", "x25519").Output()))
	pair := regexp.MustCompile(`[A-Za-z0-9_-]{43}`).FindAllString(out, -1)
	var conf map[string]any
	json.Unmarshal(s.config, &conf)
	port := freePort()
	conf["inbounds"] = []obj{{"listen": "127.0.0.1", "port": port, "protocol": "vless",
		"settings": obj{"decryption": "none", "clients": []obj{{"id": id, "flow": vision}}},
		"streamSettings": obj{"network": "raw", "security": "reality", "realitySettings": obj{
			"target": "localhost:" + strconv.Itoa(s.xh), "serverNames": []string{"localhost"}, "privateKey": pair[0], "shortIds": []string{"0a1b"}}}}}
	r := &server{t: t, config: must(json.Marshal(conf)), xh: port}
	r.start()
	defer r.stop()

	p := Profile{ID: "RE", Name: "RE", Address: "127.0.0.1", Port: port, UserID: id, Network: "tcp", Path: "/", Host: "localhost", SNI: "localhost", PublicKey: pair[1], ShortID: "0a1b"}
	device, fd := phone(t)
	e := &events{make(chan string, 20), fd}
	if err := Start(encode(request{Profiles: []Profile{p}}), e); err != nil {
		t.Fatal(err)
	}
	defer Stop()
	e.want(t, "connecting")
	e.want(t, "on")
	start := time.Now()
	if n, err := get(device, "/big"); err != nil || n != 20<<20 {
		t.Fatal(n, err)
	}
	t.Logf("20 MB %.1f saniyəyə", time.Since(start).Seconds())
	p.PublicKey = pair[0]
	if w, err := find(t.Context(), p); err == nil {
		t.Fatal("səhv açarla qoşuldu:", w)
	}
}
