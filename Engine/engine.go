// Package engine Körpü-nün telefon mühərrikidir: Xray, server seçimi, nəzarət və bərpa.
// iOS genişlənməsi və Android xidməti eyni kodu işlədir (gomobile).
package engine

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"runtime"
	"runtime/debug"
	"strings"
	"sync"
	"time"

	"github.com/xtls/xray-core/common/log"
)

const (
	MTU  = 1500
	DNS1 = "1.1.1.1"
	DNS2 = "8.8.8.8"
)

var (
	checkURL = "https://www.gstatic.com/generate_204"
	exitURL  = "https://www.cloudflare.com/cdn-cgi/trace"
	tick     = 5 * time.Second
	renew    = 10 * time.Minute

	errNetwork = errors.New("Şəbəkə dəyişdi.")
	errSilent  = errors.New("Server cavab vermir.")
	errBlocked = errors.New("Server cavab vermir. Domen bloklana bilər.")
)

func init() {
	if runtime.GOOS == "ios" { // genişlənməyə cəmi 50 MB verilir
		debug.SetGCPercent(20)
		debug.SetMemoryLimit(32 << 20)
	}
}

// Listener vəziyyət dəyişəndə çağırılır: "connecting", "on", "reconnecting", "off".
// `message` qırılmanın səbəbidir, şəbəkə dəyişəndə və istifadəçi ayıranda boşdur. İçindən Start və Stop çağırmaq olmaz.
type Listener interface {
	Changed(state, message string)
	// OpenTunnel ilk server cavab verəndən sonra bir dəfə çağırılır və tunelin deskriptorunu qaytarır (alınmasa -1).
	// Ona qədər telefonun interneti adi qaydada işləyir.
	OpenTunnel() int
}

// request Start-a verilən JSON.
type request struct {
	Profiles []Profile `json:"profiles"`
	Selected string    `json:"selected"`
	Failover bool      `json:"failover"`
	Direct   string    `json:"direct"`
}

type status struct {
	State   string `json:"state"`
	Message string `json:"message"`
	Active  string `json:"active"` // profilin id-si
	Since   int64  `json:"since"`  // unix saniyə
	Latency int    `json:"latency"`
	IP      string `json:"ip"`
	Country string `json:"country"`
	Down    int64  `json:"down"`
	Up      int64  `json:"up"`
	Log     []line `json:"log"`
}

type line struct {
	ID   int64  `json:"id"`
	Time int64  `json:"time"`
	Text string `json:"text"`
}

// tunnel bir qoşulmanın bütün həyatıdır. Hər şey `run` içində ardıcıl gedir.
type tunnel struct {
	req      request
	listener Listener
	cancel   context.CancelFunc
	done     chan struct{}
	check    chan struct{}
	network  chan struct{}

	// yalnız run işlədir
	profile Profile
	way     way
	keyed   time.Time

	mu     sync.Mutex
	st     status
	box    *box // ilk uğurlu qoşulmada açılır
	round  int
	online bool
}

var (
	lifecycle sync.Mutex // Start və Stop bir-birini gözləyir
	mu        sync.Mutex
	current   *tunnel
	last      = status{State: "off"}
	journal   = &logbook{}
)

// Start qoşulmağa başlayır və dərhal qayıdır; nəticə Listener-ə gəlir.
func Start(requestJSON string, l Listener) error {
	var r request
	if err := json.Unmarshal([]byte(requestJSON), &r); err != nil {
		return err
	}
	if len(r.candidates()) == 0 {
		return errors.New("Server yoxdur.")
	}
	lifecycle.Lock()
	defer lifecycle.Unlock()
	stop()
	journal.hide(r.Profiles)
	ctx, cancel := context.WithCancel(context.Background())
	t := &tunnel{req: r, listener: l, cancel: cancel, done: make(chan struct{}),
		check: make(chan struct{}, 1), network: make(chan struct{}, 1), online: true}
	t.st.State = "connecting"
	mu.Lock()
	current = t
	mu.Unlock()
	go t.run(ctx)
	return nil
}

// Stop tuneli bağlayır və tam dayanmasını gözləyir.
func Stop() {
	lifecycle.Lock()
	defer lifecycle.Unlock()
	stop()
}

func stop() {
	if t := now(); t != nil {
		t.cancel()
		<-t.done
	}
}

func now() *tunnel {
	mu.Lock()
	defer mu.Unlock()
	return current
}

// SetOnline cihazda internetin olub-olmadığını bildirir. İnternetsiz server yoxlanmır.
func SetOnline(on bool) {
	if t := now(); t != nil {
		t.mu.Lock()
		t.online = on
		t.mu.Unlock()
		if on {
			poke(t.check)
		}
	}
}

// NetworkChanged Wi-Fi ilə mobil şəbəkə arasında keçiddə çağırılır: köhnə bağlantılar ölür, dərhal yenidən qoşulur.
func NetworkChanged() {
	if t := now(); t != nil {
		poke(t.network)
	}
}

// Check serveri növbədənkənar yoxlayır (məsələn, telefon yuxudan ayılanda).
func Check() {
	if t := now(); t != nil {
		poke(t.check)
	}
}

func poke(c chan struct{}) {
	select {
	case c <- struct{}{}:
	default:
	}
}

// Status vəziyyəti və `after` nömrəsindən sonrakı jurnal sətirlərini JSON kimi verir.
func Status(after int64) string {
	mu.Lock()
	t, s := current, last
	mu.Unlock()
	if t != nil {
		t.mu.Lock()
		s = t.st
		if t.box != nil {
			s.Down, s.Up = t.box.counter("downlink"), t.box.counter("uplink")
		}
		t.mu.Unlock()
	}
	s.Log = journal.after(after)
	return encode(s)
}

// ClearLog jurnalı təmizləyir.
func ClearLog() { journal.clear() }

// Probe serverləri ayrıca yoxlayır: {"id": millisaniyə}. Cavab verməyən serverin qiyməti -1-dir.
func Probe(profilesJSON string) string {
	var list []Profile
	if json.Unmarshal([]byte(profilesJSON), &list) != nil {
		return "{}"
	}
	journal.hide(list)
	var wg sync.WaitGroup
	var m sync.Mutex
	out, slots := map[string]int{}, make(chan struct{}, 6)
	for _, p := range list {
		wg.Go(func() {
			slots <- struct{}{}
			defer func() { <-slots }()
			ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
			defer cancel()
			ms := -1
			if w, err := find(ctx, p); err == nil {
				ms = w.ms
			}
			m.Lock()
			out[p.ID] = ms
			m.Unlock()
		})
	}
	wg.Wait()
	return encode(out)
}

// candidates seçilmiş server birinci olmaqla sınanacaq serverlərdir.
func (r request) candidates() []Profile {
	var head, rest []Profile
	for _, p := range r.Profiles {
		if p.ID == r.Selected {
			head = append(head, p)
		} else {
			rest = append(rest, p)
		}
	}
	if len(head) == 0 && len(rest) > 0 {
		head, rest = rest[:1], rest[1:]
	}
	if r.Failover {
		head = append(head, rest...)
	}
	return head
}

func (t *tunnel) run(ctx context.Context) {
	worked, wait, failure := false, 2*time.Second, error(errBlocked)
	t.tell("connecting", "")
	for ctx.Err() == nil {
		reached := false
		for _, p := range t.req.candidates() {
			err := t.up(ctx, p)
			if err == nil {
				worked, reached, wait = true, true, 2*time.Second
				err = t.watch(ctx)
			}
			t.down()
			if ctx.Err() != nil {
				break
			}
			failure = err
			if !reached {
				note(p.Name + ": " + err.Error())
				continue
			}
			if err == errNetwork {
				note("Şəbəkə dəyişdi, yenidən qoşulur")
				t.tell("reconnecting", "")
			} else {
				note("Bağlantı qırıldı: " + err.Error())
				t.tell("reconnecting", err.Error())
			}
			break
		}
		// Heç vaxt qoşulmayıbsa sonsuz sınamırıq: istifadəçi səbəbi görməlidir.
		if !worked || ctx.Err() != nil {
			break
		}
		if failure != errNetwork {
			t.rest(ctx, wait)
			wait = min(wait*2, 30*time.Second)
		}
		t.settle(ctx)
	}
	message := ""
	if ctx.Err() == nil {
		message = failure.Error()
	}
	t.cancel()
	sockets.use(nil)
	if t.box != nil {
		t.box.close()
	}
	t.mu.Lock()
	t.st.State, t.st.Message = "off", message
	mu.Lock()
	current, last = nil, t.st
	mu.Unlock()
	t.mu.Unlock()
	t.listener.Changed("off", message)
	close(t.done)
}

// up əvvəl serveri yoxlayır, yalnız işləyirsə trafiki ona yönəldir.
func (t *tunnel) up(ctx context.Context, p Profile) error {
	note(p.Name + ": qoşulur")
	w, err := find(ctx, p)
	if err != nil {
		return err
	}
	if t.box != nil {
		err = t.box.swap(p, w)
	} else {
		fd := t.listener.OpenTunnel()
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if fd < 0 {
			return errors.New("Sistem VPN tunelini açmadı.")
		}
		var b *box
		b, err = open(p, w, directRules(t.req.Direct), fd)
		t.mu.Lock()
		t.box = b
		t.mu.Unlock()
		sockets.use(b)
	}
	if err != nil {
		return err
	}
	if !w.private {
		note("Şifrəli DNS cavab vermədi, ünvan adi DNS ilə tapıldı")
	}
	t.mu.Lock()
	t.round++
	round := t.round
	t.st.Active, t.st.Latency, t.st.Since = p.ID, w.ms, time.Now().Unix()
	t.mu.Unlock()
	t.profile, t.way, t.keyed = p, w, time.Now()
	note(p.Name + ": qoşuldu" + w.label())
	t.tell("on", "")
	go func() {
		ip, country := t.box.exit(ctx)
		t.mu.Lock()
		defer t.mu.Unlock()
		if t.round == round {
			t.st.IP, t.st.Country = ip, country
		}
	}()
	return nil
}

// down ölü bağlantıları kəsir. Tunel açıq qalır ki, bərpa olunana qədər trafik VPN-siz çıxmasın.
func (t *tunnel) down() {
	t.mu.Lock()
	t.round++
	t.st.Active, t.st.Since, t.st.Latency, t.st.IP, t.st.Country = "", 0, 0, "", ""
	t.mu.Unlock()
	sockets.cut()
}

// watch bağlantı qırılana qədər işləyir. Batareyaya görə boş dayananda server yoxlanmır:
// yalnız sorğu gedib cavab gəlməyəndə, bir də kənardan xahiş ediləndə.
func (t *tunnel) watch(ctx context.Context) error {
	drain(t.network)
	drain(t.check)
	every := time.NewTicker(tick)
	defer every.Stop()
	b := t.box
	down, sent := b.traffic()
	stalled, misses := 0, 0
	for {
		ask := false
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-t.network:
			return errNetwork
		case <-t.check:
			ask = true
		case <-every.C:
			d, s := b.traffic()
			if (d != down || s != sent) && t.way.route == hidden && time.Since(t.keyed) > renew {
				t.refresh(ctx)
			}
			switch {
			case d != down:
				stalled = 0
			case s != sent || stalled > 0:
				stalled++
			}
			down, sent = d, s
			ask = stalled >= 2 || misses > 0
		}
		if !ask || !t.isOnline() {
			continue
		}
		ms, err := b.latency(ctx, 8*time.Second)
		stalled = 0
		down, sent = b.traffic()
		if err != nil {
			if misses++; misses >= 2 {
				return errSilent
			}
			continue
		}
		misses = 0
		t.mu.Lock()
		t.st.Latency = ms
		t.mu.Unlock()
	}
}

// refresh ECH açarını təzələyir: Cloudflare onu tez-tez dəyişir. Açıq bağlantılar kəsilmir.
func (t *tunnel) refresh(ctx context.Context) {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	t.keyed = time.Now()
	if key, err := echKey(ctx, t.profile, t.way.ip); err == nil && !bytes.Equal(key, t.way.key) {
		w := t.way
		w.key = key
		if t.box.swap(t.profile, w) == nil {
			t.way = w
		}
	}
}

// rest növbəti cəhdə qədər gözləyir; şəbəkə dəyişsə dərhal qayıdır.
func (t *tunnel) rest(ctx context.Context, d time.Duration) {
	select {
	case <-ctx.Done():
	case <-t.network:
	case <-time.After(d):
	}
}

// settle internetin qayıtmasını gözləyir. Keçid anında sistem bir neçə dəfə xəbər verir, ona görə bir saniyə də dözür.
func (t *tunnel) settle(ctx context.Context) {
	for ctx.Err() == nil {
		select {
		case <-ctx.Done():
		case <-time.After(time.Second):
		}
		if t.isOnline() {
			return
		}
	}
}

func (t *tunnel) isOnline() bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	return t.online
}

func (t *tunnel) tell(state, message string) {
	t.mu.Lock()
	t.st.State, t.st.Message = state, message
	t.mu.Unlock()
	t.listener.Changed(state, message)
}

func drain(c chan struct{}) {
	select {
	case <-c:
	default:
	}
}

// logbook son 500 jurnal sətrini saxlayır, serverlərin sirlərini silir.
type logbook struct {
	mu      sync.Mutex
	lines   []line
	next    int64
	secrets []Profile
}

func note(s string) { journal.add(s) }

func (l *logbook) add(s string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	for _, p := range l.secrets {
		s = p.redact(s)
	}
	l.next++
	l.lines = append(l.lines, line{l.next, time.Now().Unix(), s})
	if n := len(l.lines) - 500; n > 0 {
		l.lines = append([]line(nil), l.lines[n:]...)
	}
}

func (l *logbook) hide(p []Profile) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.secrets = p
}

func (l *logbook) after(id int64) []line {
	l.mu.Lock()
	defer l.mu.Unlock()
	out := []line{}
	for _, e := range l.lines {
		if e.ID > id {
			out = append(out, e)
		}
	}
	return out
}

func (l *logbook) clear() {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.lines = nil
}

// Handle Xray-in öz xəbərdarlıqlarını qəbul edir.
func (l *logbook) Handle(m log.Message) {
	g, ok := m.(*log.GeneralMessage)
	if !ok || g.Severity == log.Severity_Unknown || g.Severity > log.Severity_Warning {
		return
	}
	// Hər server yoxlamasında təkrarlanır və istifadəçiyə heç nə demir.
	if s := g.String(); !strings.HasSuffix(s, " started") && !strings.Contains(s, "is deprecated") {
		l.add(s)
	}
}
