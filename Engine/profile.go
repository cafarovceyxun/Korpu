package engine

import (
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"net/url"
	"regexp"
	"strconv"
	"strings"
)

// Profile bir VLESS serveridir. JSON sahələri Shared/Profile.swift ilə eynidir.
type Profile struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Address     string `json:"address"`
	Port        int    `json:"port"`
	UserID      string `json:"userID"`
	Network     string `json:"network"` // ws, xhttp
	Path        string `json:"path"`
	Host        string `json:"host"`
	SNI         string `json:"sni"`
	Mode        string `json:"mode,omitempty"` // yalnız xhttp
	Fingerprint string `json:"fingerprint,omitempty"`
}

var (
	uuidRE   = regexp.MustCompile(`^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$`)
	domainRE = regexp.MustCompile(`^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,}$`)
	ruleRE   = regexp.MustCompile(`^([a-z0-9-]+\.)*[a-z0-9-]{2,}$`)

	errNotVless   = errors.New("Bu, vless:// linki deyil.")
	errBadAddress = errors.New("Linkdə ünvan və ya port səhvdir.")
	errBadID      = errors.New("Linkdəki UUID səhvdir.")
)

func newID() string {
	var b [16]byte
	rand.Read(b[:])
	b[6], b[8] = b[6]&0x0f|0x40, b[8]&0x3f|0x80
	return strings.ToUpper(fmt.Sprintf("%x-%x-%x-%x-%x", b[:4], b[4:6], b[6:8], b[8:10], b[10:]))
}

func first(s ...string) string {
	for _, v := range s {
		if v != "" {
			return v
		}
	}
	return ""
}

func parseLink(link string) (p Profile, err error) {
	link = strings.TrimSpace(link)
	if len(link) < 8 || !strings.EqualFold(link[:8], "vless://") {
		return p, errNotVless
	}
	u, err := url.Parse(link)
	if err != nil {
		return p, errBadAddress
	}
	port, err := strconv.Atoi(u.Port())
	if u.Hostname() == "" || err != nil || port < 1 || port > 65535 {
		return p, errBadAddress
	}
	user := u.User.Username()
	if !uuidRE.MatchString(user) {
		return p, errBadID
	}
	// Linklərdə "+" boşluq yox, elə "+" deməkdir.
	q, err := url.ParseQuery(strings.ReplaceAll(u.RawQuery, "+", "%2B"))
	if err != nil {
		return p, errBadAddress
	}
	if s := first(q.Get("security"), "none"); s != "tls" {
		return p, fmt.Errorf("Bu link növü dəstəklənmir: security=%s.", s)
	}
	network := first(q.Get("type"), "tcp")
	switch network {
	case "ws", "xhttp":
	case "splithttp":
		network = "xhttp"
	default:
		return p, fmt.Errorf("Bu link növü dəstəklənmir: type=%s.", network)
	}
	sni := first(q.Get("sni"), q.Get("host"), u.Hostname())
	return Profile{
		ID: newID(), Name: first(u.Fragment, strings.ToUpper(network)), Address: u.Hostname(), Port: port, UserID: user,
		Network: network, Path: first(q.Get("path"), "/"), Host: first(q.Get("host"), sni), SNI: sni,
		Mode: q.Get("mode"), Fingerprint: q.Get("fp"),
	}, nil
}

func (p Profile) link() string {
	esc := func(s string) string { return strings.ReplaceAll(url.QueryEscape(s), "+", "%20") }
	q := [][2]string{{"encryption", "none"}, {"security", "tls"}, {"type", p.Network}, {"sni", p.SNI}, {"host", p.Host}, {"path", p.Path}}
	if p.Mode != "" {
		q = append(q, [2]string{"mode", p.Mode})
	}
	if p.Fingerprint != "" {
		q = append(q, [2]string{"fp", p.Fingerprint})
	}
	parts := make([]string, len(q))
	for i, e := range q {
		parts[i] = e[0] + "=" + esc(e[1])
	}
	return fmt.Sprintf("vless://%s@%s:%d?%s#%s", p.UserID, p.Address, p.Port, strings.Join(parts, "&"), esc(p.Name))
}

func validHost(s string) bool {
	a, err := netip.ParseAddr(s)
	return domainRE.MatchString(s) || err == nil && a.Is4()
}

func (p Profile) problem() string {
	switch {
	case !validHost(p.Address):
		return "Ünvan düzgün deyil."
	case p.Port < 1 || p.Port > 65535:
		return "Port 1–65535 arasında olmalıdır."
	case !uuidRE.MatchString(p.UserID):
		return "UUID düzgün deyil."
	case !strings.HasPrefix(p.Path, "/"):
		return "Yol «/» ilə başlamalıdır."
	case !validHost(p.SNI) || !validHost(p.Host):
		return "SNI və ya Host düzgün deyil."
	case p.Network != "ws" && p.Network != "xhttp":
		return "Növ düzgün deyil."
	}
	return ""
}

// redact jurnal sətrindən serverin sirlərini silir.
func (p Profile) redact(s string) string {
	s = regexp.MustCompile(`(?i)`+regexp.QuoteMeta(p.UserID)).ReplaceAllString(s, "•••")
	if len(p.Path) > 1 {
		s = strings.ReplaceAll(s, p.Path, "/•••")
	}
	return s
}

// directRules «VPN-siz saytlar» mətnini domenlərə çevirir: "bank.az" və ya bütöv zona üçün "az".
func directRules(text string) []string {
	out := []string{}
	for _, w := range strings.FieldsFunc(strings.ToLower(text), func(r rune) bool { return r == ',' || r == ' ' || r == '\n' || r == '\t' || r == '\r' }) {
		if _, rest, ok := strings.Cut(w, "://"); ok {
			w = rest
		}
		if i := strings.IndexAny(w, "/:"); i >= 0 {
			w = w[:i]
		}
		w = strings.TrimPrefix(strings.TrimLeft(w, "*."), "www.")
		if ruleRE.MatchString(w) {
			out = append(out, w)
		}
	}
	return out
}

func encode(v any) string {
	b, _ := json.Marshal(v)
	return string(b)
}

// ParseLinks hər sətirdə bir link olan mətni oxuyur: {"profiles":[…],"error":"…"}.
// Səhv sətir qalanlarını pozmur.
func ParseLinks(text string) string {
	r := struct {
		Profiles []Profile `json:"profiles"`
		Error    string    `json:"error"`
	}{Profiles: []Profile{}}
	for _, l := range strings.Fields(text) {
		p, err := parseLink(l)
		if err == nil {
			r.Profiles = append(r.Profiles, p)
		} else if r.Error == "" {
			r.Error = err.Error()
		}
	}
	if len(r.Profiles) == 0 && r.Error == "" {
		r.Error = errNotVless.Error()
	}
	return encode(r)
}

// MakeLink profilin vless:// linkini verir.
func MakeLink(profile string) string {
	var p Profile
	if json.Unmarshal([]byte(profile), &p) != nil {
		return ""
	}
	return p.link()
}

// Problem profildəki ilk səhvi verir, səhv yoxdursa boş mətn.
func Problem(profile string) string {
	var p Profile
	if json.Unmarshal([]byte(profile), &p) != nil {
		return "Profil oxunmadı."
	}
	return p.problem()
}

// IsDomain mətnin tam domen adı olduğunu yoxlayır.
func IsDomain(s string) bool { return domainRE.MatchString(s) }
