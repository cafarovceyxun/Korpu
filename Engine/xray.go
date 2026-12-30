package engine

import (
	"bufio"
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	_ "github.com/xtls/xray-core/app/dispatcher"
	_ "github.com/xtls/xray-core/app/proxyman/inbound"
	_ "github.com/xtls/xray-core/app/proxyman/outbound"
	"github.com/xtls/xray-core/common/log"
	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/common/platform"
	"github.com/xtls/xray-core/common/session"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/features/outbound"
	"github.com/xtls/xray-core/features/stats"
	"github.com/xtls/xray-core/transport/internet"
)

// box işləyən bir Xray-dir.
type box struct {
	core *core.Instance
	fd   int
}

// open Xray-i işə salır. `fd` mənfidirsə tunel yoxdur, yalnız serverə çıxış qurulur.
func open(p Profile, w way, direct []string, fd int) (*box, error) {
	c, err := makeConfig(p, w, direct, fd >= 0)
	if err != nil {
		return nil, err
	}
	b := &box{fd: -1}
	if fd >= 0 {
		// iOS-da Go tuneli yaddaşdan siləndə deskriptoru bağlayır; sistemin öz deskriptoruna toxunmasın deyə nüsxə verilir.
		if b.fd, err = syscall.Dup(fd); err != nil {
			return nil, err
		}
		os.Setenv(platform.TunFdKey, strconv.Itoa(b.fd))
	}
	b.core, err = core.New(c)
	log.RegisterHandler(journal) // Xray hər dəfə öz jurnalını qoyur
	if err == nil {
		err = b.core.Start()
	}
	if err != nil {
		b.close()
		return nil, err
	}
	return b, nil
}

// swap serveri dəyişir, tunel açıq qalır: həm trafik VPN-siz çıxmır, həm də Xray-in iOS tunel oxucusu
// bağlanandan sonra bir paket udduğu üçün tuneli yenidən açmaq növbəti bağlantını kəsərdi.
func (b *box) swap(p Profile, w way) error {
	c, err := makeConfig(p, w, nil, false)
	if err != nil {
		return err
	}
	m := b.core.GetFeature(outbound.ManagerType()).(outbound.Manager)
	if err := m.RemoveHandler(context.Background(), "vpn"); err != nil {
		return err
	}
	return core.AddOutboundHandler(b.core, c.Outbound[0])
}

func (b *box) close() {
	if b.core != nil {
		b.core.Close()
	}
	if b.fd >= 0 && runtime.GOOS != "ios" && runtime.GOOS != "darwin" {
		syscall.Close(b.fd)
	}
	b.fd = -1
}

// wires serverlərə açıq TCP bağlantılarını izləyir ki, qırılanda hamısı birdən bağlansın:
// yoxsa proqramlar ölü bağlantıda dəqiqələrlə gözləyərdi.
type wires struct {
	internet.SystemDialer
	mu   sync.Mutex
	open map[*wire]struct{}
	main *box // tunel

	tries atomic.Int64 // TCP qoşulma cəhdləri
}

type wire struct{ net.Conn }

var sockets = &wires{SystemDialer: &internet.DefaultSystemDialer{}, open: map[*wire]struct{}{}}

func init() { internet.UseAlternativeSystemDialer(sockets) }

func (w *wires) Dial(ctx context.Context, src xnet.Address, dest xnet.Destination, opt *internet.SocketConfig) (net.Conn, error) {
	if dest.Port == 53 && dest.Address.String() == DNS1 {
		w.mu.Lock()
		b := w.main
		w.mu.Unlock()
		if b == nil {
			return nil, errors.New("tunel bağlıdır")
		}
		// Xray-in dialerProxy ayarı bunu edərdi, amma o, bütün prosesə ortaqdır: paralel server yoxlaması onu pozur.
		return b.dial(ctx, dest.Network.SystemString(), dest.NetAddr())
	}
	if dest.Network == xnet.Network_TCP {
		w.tries.Add(1)
	}
	c, err := w.SystemDialer.Dial(ctx, src, dest, opt)
	if err != nil || dest.Network != xnet.Network_TCP {
		return c, err
	}
	s := &wire{c}
	w.mu.Lock()
	w.open[s] = struct{}{}
	w.mu.Unlock()
	return s, nil
}

func (s *wire) Close() error {
	sockets.mu.Lock()
	delete(sockets.open, s)
	sockets.mu.Unlock()
	return s.Conn.Close()
}

func (w *wires) use(b *box) {
	w.mu.Lock()
	w.main = b
	w.mu.Unlock()
}

func (w *wires) cut() {
	w.mu.Lock()
	defer w.mu.Unlock()
	for s := range w.open {
		s.Conn.Close()
	}
	clear(w.open)
}

func (b *box) counter(name string) int64 {
	m, ok := b.core.GetFeature(stats.ManagerType()).(stats.Manager)
	if !ok {
		return 0
	}
	c := m.GetCounter("outbound>>>vpn>>>traffic>>>" + name)
	if c == nil {
		return 0
	}
	return c.Value()
}

// traffic gələn baytlar və göndərmə əlaməti. Server tam düşəndə heç bir bayt getmir, ona görə cəhdlər də sayılır.
func (b *box) traffic() (down, sent int64) {
	return b.counter("downlink"), b.counter("uplink") + sockets.tries.Load()
}

func (b *box) dial(ctx context.Context, network, addr string) (net.Conn, error) {
	d, err := xnet.ParseDestination(network + ":" + addr)
	if err != nil {
		return nil, err
	}
	// Sorğu bitəndən sonra da açıq qalan bağlantı sorğunun ctx-i ilə kəsilməməlidir.
	return core.Dial(session.SetForcedOutboundTagToContext(context.WithoutCancel(ctx), "vpn"), b.core, d)
}

func (b *box) client(timeout time.Duration) (*http.Client, func()) {
	t := &http.Transport{DialContext: b.dial, TLSHandshakeTimeout: timeout}
	return &http.Client{Transport: t, Timeout: timeout}, t.CloseIdleConnections
}

// latency serverin həqiqətən işlədiyini yoxlayır. Birinci sorğu əl sıxmanı da ölçür, ona görə ikincinin vaxtı qaytarılır.
func (b *box) latency(ctx context.Context, timeout time.Duration) (int, error) {
	c, done := b.client(timeout)
	defer done()
	ms := 0
	for range 2 {
		r, _ := http.NewRequestWithContext(ctx, "GET", checkURL, nil)
		start := time.Now()
		res, err := c.Do(r)
		if err != nil {
			return 0, err
		}
		io.Copy(io.Discard, res.Body)
		res.Body.Close()
		if res.StatusCode != 204 {
			return 0, errors.New(res.Status)
		}
		ms = int(time.Since(start).Milliseconds())
	}
	return ms, nil
}

// exit saytların gördüyü IP və ölkə.
func (b *box) exit(ctx context.Context) (ip, country string) {
	c, done := b.client(10 * time.Second)
	defer done()
	r, _ := http.NewRequestWithContext(ctx, "GET", exitURL, nil)
	res, err := c.Do(r)
	if err != nil {
		return
	}
	defer res.Body.Close()
	return parseTrace(io.LimitReader(res.Body, 1<<16))
}

func parseTrace(r io.Reader) (ip, country string) {
	for s := bufio.NewScanner(r); s.Scan(); {
		switch k, v, _ := strings.Cut(s.Text(), "="); k {
		case "ip":
			ip = v
		case "loc":
			country = v
		}
	}
	return
}
