package engine

import (
	"context"
	"encoding/json"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"time"

	"korpu/engine/ech"
)

// Serverə gedən yollar: adi, domeni şifrələyən (ECH) və TLS salamlaşmasını parçalayan.
const (
	plain    = ""
	hidden   = "ech"
	fragment = "fragment"
)

// way serverə işləyən yoldur.
type way struct {
	ip      string
	route   string
	key     []byte // yalnız ECH
	ms      int
	private bool // ünvan şifrəli DNS-dən gəlib
}

func (w way) label() string {
	switch w.route {
	case hidden:
		return " (domen gizlidir, ECH)"
	case fragment:
		return " (parçalama ilə)"
	}
	return ""
}

var (
	head  = 1500 * time.Millisecond // növbəti yolun gözləmə vaxtı
	lead  = 2500 * time.Millisecond // ECH-in üstünlüyü: yavaş şəbəkədə domen tələsik açılmasın
	known sync.Map                  // domen → son tapılan IP

	memory struct {
		sync.Mutex
		file   string
		routes map[string]string // profil → son işləyən yol
	}
)

// Remember son işləyən yolların saxlandığı qovluğu göstərir. Faylda sirr yoxdur.
func Remember(dir string) {
	memory.Lock()
	defer memory.Unlock()
	memory.file = filepath.Join(dir, "routes.json")
	if b, err := os.ReadFile(memory.file); err == nil {
		json.Unmarshal(b, &memory.routes)
	}
}

func remember(id, route string) {
	memory.Lock()
	defer memory.Unlock()
	if memory.routes[id] == route {
		return
	}
	if memory.routes == nil {
		memory.routes = map[string]string{}
	}
	memory.routes[id] = route
	if memory.file != "" {
		os.WriteFile(memory.file, []byte(encode(memory.routes)), 0o600)
	}
}

func remembered(id string) string {
	memory.Lock()
	defer memory.Unlock()
	return memory.routes[id]
}

// resolve ünvanı tapır. Yenidən qoşularkən ad sorğusu cavabsız qala bilər (iOS-da tunel açıqdır),
// ona görə çox gözləmədən son bilinən ünvan götürülür.
func resolve(ctx context.Context, host string) (string, bool, error) {
	old, seen := known.Load(host)
	timeout := 10 * time.Second
	if seen {
		timeout = 3 * time.Second
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	ip, private, err := ech.Resolve(ctx, host)
	if err == nil {
		known.Store(host, ip)
	} else if seen {
		return old.(string), true, nil
	}
	return ip, private, err
}

func echKey(ctx context.Context, p Profile, ip string) ([]byte, error) {
	return ech.Key(ctx, net.JoinHostPort(ip, strconv.Itoa(p.Port)))
}

// routes sınanacaq yolların sırasıdır. ECH həmişə birincidir ki, domen lazım olmayan yerdə görünməsin;
// qalan ikisindən son dəfə işləyən əvvəl gəlir. Reality-də gizlədiləsi domen yoxdur.
func routes(p Profile) []string {
	switch {
	case p.reality():
		return []string{plain}
	case remembered(p.ID) == fragment:
		return []string{hidden, fragment, plain}
	}
	return []string{hidden, plain, fragment}
}

// find serverə işləyən yolu tapır. Yollar fərqlə, əvvəlki tez alınmasa dərhal başlayır və ilk işləyən seçilir:
// bağlanmış yol adətən cavabsız qalır və onu axıra qədər gözləmək olmaz.
func find(ctx context.Context, p Profile) (way, error) {
	ip, private, err := resolve(ctx, p.Address)
	if err != nil {
		return way{}, err
	}
	routes := routes(p)
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	results := make(chan *way, len(routes))
	try := func(route string) {
		var err error
		w := way{ip: ip, route: route, private: private}
		if route == hidden {
			if w.key, err = echKey(ctx, p, ip); err != nil {
				results <- nil
				return
			}
		}
		b, err := open(p, w, nil, -1)
		if err != nil {
			results <- nil
			return
		}
		defer b.close()
		if w.ms, err = b.latency(ctx, 10*time.Second); err != nil {
			results <- nil
			return
		}
		results <- &w
	}
	next := time.NewTimer(0)
	defer next.Stop()
	for running := 0; len(routes) > 0 || running > 0; {
		select {
		case <-ctx.Done():
			return way{}, errBlocked
		case <-next.C:
			if len(routes) > 0 {
				wait := head
				if routes[0] == hidden {
					wait = lead
				}
				go try(routes[0])
				routes = routes[1:]
				running++
				next.Reset(wait)
			}
		case w := <-results:
			running--
			if w != nil {
				remember(p.ID, w.route)
				return *w, nil
			}
			next.Reset(0)
		}
	}
	return way{}, errBlocked
}
