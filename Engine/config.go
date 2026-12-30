package engine

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"fmt"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
)

type obj = map[string]any

var privateRanges = []string{"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "127.0.0.0/8", "169.254.0.0/16",
	"224.0.0.0/4", "255.255.255.255/32", "::1/128", "fc00::/7", "fe80::/10", "ff00::/8"}

// makeConfig telefon üçün konfiqurasiya. Heç bir lokal port açılmır: telefonda onlara başqa tətbiqlər də çata bilərdi.
// `tun` olmayanda yalnız serveri yoxlamaq üçün çıxış qurulur.
func makeConfig(p Profile, w way, direct []string, tun bool) (*core.Config, error) {
	c := obj{
		"log":       obj{"loglevel": "warning", "access": "none"},
		"outbounds": []obj{vless(p, w)},
	}
	if tun {
		rules := []obj{
			{"outboundTag": "dns", "port": "53"},
			{"outboundTag": "direct", "ip": privateRanges},
			// Server yalnız IPv4 çıxışı verir.
			{"outboundTag": "block", "ip": []string{"::/0"}},
		}
		if len(direct) > 0 {
			d := make([]string, len(direct))
			for i, s := range direct {
				d[i] = "domain:" + s
			}
			rules = append(rules, obj{"outboundTag": "direct", "domain": d})
		}
		// QUIC TCP tunelinin içində çox yavaşdır; bağlananda brauzerlər özü TCP-yə keçir.
		rules = append(rules, obj{"outboundTag": "block", "network": "udp", "port": "443"})

		c["stats"] = obj{}
		c["policy"] = obj{"system": obj{"statsOutboundUplink": true, "statsOutboundDownlink": true}}
		// Ad işlənmir, amma boş olsa Xray şəbəkə qurğularının siyahısını oxuyur, Android isə bunu qadağan edir.
		c["inbounds"] = []obj{{"tag": "in", "port": 0, "protocol": "tun", "settings": obj{"name": "tun", "mtu": MTU},
			"sniffing": obj{"enabled": true, "destOverride": []string{"http", "tls", "quic"}, "routeOnly": true}}}
		// Tunel hər ünvana «qoşuldu» cavabı verir, ona görə proqramlar IPv6 ünvanı heç görməməlidir:
		// AAAA boş qayıdır. HTTPS qeydi (65) də boş qayıdır, o biri sorğular VPN-lə ötürülür.
		c["dns"] = obj{"servers": []string{DNS1, DNS2}, "queryStrategy": "UseIPv4"}
		c["outbounds"] = append(c["outbounds"].([]obj),
			obj{"tag": "direct", "protocol": "freedom"},
			obj{"tag": "block", "protocol": "blackhole"},
			// "direct" sorğuları wires.Dial tutub VPN-ə yönəldir.
			obj{"tag": "dns", "protocol": "dns", "settings": obj{"rewriteAddress": DNS1, "rules": []obj{
				{"action": "hijack", "qType": "1,28"}, {"action": "return", "qType": "64-65"}, {"action": "direct"}}}})
		c["routing"] = obj{"domainStrategy": "AsIs", "rules": rules}
	}
	b, err := json.Marshal(c)
	if err != nil {
		return nil, err
	}
	d, err := serial.DecodeJSONConfig(bytes.NewReader(b))
	if err != nil {
		return nil, err
	}
	return d.Build()
}

var testCA string // testlərdə özü imzalanmış sertifikatın faylı

func vless(p Profile, w way) obj {
	if p.reality() {
		return obj{"tag": "vpn", "protocol": "vless",
			"streamSettings": obj{"network": "raw", "security": "reality", "realitySettings": obj{"serverName": p.SNI, "fingerprint": first(p.Fingerprint, "chrome"),
				"publicKey": p.PublicKey, "shortId": p.ShortID, "spiderX": "/"}},
			"settings": obj{"vnext": []obj{{"address": w.ip, "port": p.Port, "users": []obj{{"id": p.UserID, "encryption": "none", "flow": vision}}}}}}
	}
	tls := obj{"serverName": p.SNI}
	if testCA != "" {
		tls["certificates"] = []obj{{"usage": "verify", "certificateFile": testCA}}
	}
	if p.Fingerprint != "" {
		tls["fingerprint"] = p.Fingerprint
	}
	s := obj{"path": p.Path, "host": p.Host}
	stream := obj{"network": p.Network, "security": "tls", "tlsSettings": tls, p.Network + "Settings": s}
	if p.Network == "xhttp" && p.Mode != "" {
		s["mode"] = p.Mode
	}
	switch w.route {
	case hidden:
		delete(tls, "fingerprint") // Safari kimi görünüşlər ECH-lə uyğun gəlmir, defolt Chrome-dur
		tls["echConfigList"] = base64.StdEncoding.EncodeToString(w.key)
	case fragment:
		// Hissə domendən qısadır ki, ad heç vaxt bir parçada bütöv qalmasın.
		size := max(1, min(15, len(p.SNI)-1))
		stream["finalmask"] = obj{"tcp": []obj{{"type": "fragment", "settings": obj{"packets": "tlshello",
			"length": fmt.Sprintf("%d-%d", max(1, size/3), size), "delay": "0-1"}}}}
	}
	return obj{"tag": "vpn", "protocol": "vless", "streamSettings": stream,
		"settings": obj{"vnext": []obj{{"address": w.ip, "port": p.Port, "users": []obj{{"id": p.UserID, "encryption": "none"}}}}}}
}
