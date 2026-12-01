package group

import (
	"context"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/interrupt"
	"github.com/sagernet/sing-box/common/urltest"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/service"
)

type mockFallbackOutbound struct {
	tag          string
	networks     []string
	mu           sync.Mutex
	probeDelay   time.Duration
	probeFail    bool
	dialFail     bool
	udpFail      bool
	dialCount    atomic.Int32
	udpCount     atomic.Int32
	probeTarget  string
	activeConns  []*trackedConn
}

type trackedConn struct {
	net.Conn
	closed atomic.Bool
}

func (c *trackedConn) Close() error {
	c.closed.Store(true)
	return c.Conn.Close()
}

func newMockFallbackOutbound(tag string, probeTarget string) *mockFallbackOutbound {
	return &mockFallbackOutbound{
		tag:         tag,
		networks:    []string{N.NetworkTCP, N.NetworkUDP},
		probeTarget: probeTarget,
	}
}

func (m *mockFallbackOutbound) Type() string           { return "direct" }
func (m *mockFallbackOutbound) Tag() string            { return m.tag }
func (m *mockFallbackOutbound) Network() []string      { return m.networks }
func (m *mockFallbackOutbound) Dependencies() []string { return nil }

func (m *mockFallbackOutbound) setState(probeDelay time.Duration, probeFail bool, dialFail bool) {
	m.mu.Lock()
	m.probeDelay = probeDelay
	m.probeFail = probeFail
	m.dialFail = dialFail
	m.mu.Unlock()
}

func (m *mockFallbackOutbound) setUDPFail(fail bool) {
	m.mu.Lock()
	m.udpFail = fail
	m.mu.Unlock()
}

func (m *mockFallbackOutbound) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	m.dialCount.Add(1)
	m.mu.Lock()
	probeDelay := m.probeDelay
	probeFail := m.probeFail
	dialFail := m.dialFail
	target := m.probeTarget
	m.mu.Unlock()

	isProbe := destination.String() == target
	if isProbe {
		if probeDelay > 0 {
			select {
			case <-time.After(probeDelay):
			case <-ctx.Done():
				return nil, ctx.Err()
			}
		}
		if probeFail {
			return nil, errors.New("probe failed")
		}
		raw, err := (&net.Dialer{}).DialContext(ctx, "tcp", target)
		if err != nil {
			return nil, err
		}
		return raw, nil
	}

	if dialFail {
		return nil, errors.New("dial failed on " + m.tag)
	}
	c1, c2 := net.Pipe()
	go func() {
		<-ctx.Done()
		_ = c2.Close()
	}()
	tc := &trackedConn{Conn: c1}
	m.mu.Lock()
	m.activeConns = append(m.activeConns, tc)
	m.mu.Unlock()
	return tc, nil
}

func (m *mockFallbackOutbound) ListenPacket(ctx context.Context, destination M.Socksaddr) (net.PacketConn, error) {
	m.udpCount.Add(1)
	m.mu.Lock()
	udpFail := m.udpFail
	m.mu.Unlock()
	if udpFail {
		return nil, errors.New("udp listen failed on " + m.tag)
	}
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	return pc, nil
}

type mockOutboundManager struct {
	outbounds map[string]adapter.Outbound
	order     []adapter.Outbound
}

func newMockOutboundManager(outs ...adapter.Outbound) *mockOutboundManager {
	m := &mockOutboundManager{
		outbounds: make(map[string]adapter.Outbound, len(outs)),
		order:     outs,
	}
	for _, o := range outs {
		m.outbounds[o.Tag()] = o
	}
	return m
}

func (m *mockOutboundManager) Start(stage adapter.StartStage) error { return nil }
func (m *mockOutboundManager) Close() error                         { return nil }
func (m *mockOutboundManager) Outbounds() []adapter.Outbound        { return m.order }
func (m *mockOutboundManager) Outbound(tag string) (adapter.Outbound, bool) {
	o, ok := m.outbounds[tag]
	return o, ok
}
func (m *mockOutboundManager) Default() adapter.Outbound { return m.order[0] }
func (m *mockOutboundManager) Remove(tag string) error   { delete(m.outbounds, tag); return nil }
func (m *mockOutboundManager) Create(ctx context.Context, router adapter.Router, logger log.ContextLogger, tag string, outboundType string, options any) error {
	return nil
}

func newTestFallback(t *testing.T, opts option.FallbackOutboundOptions, outs ...adapter.Outbound) (*Fallback, *urltest.HistoryStorage, *httptest.Server) {
	t.Helper()
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	t.Cleanup(srv.Close)

	for _, o := range outs {
		if mo, ok := o.(*mockFallbackOutbound); ok && mo.probeTarget == "" {
			mo.probeTarget = srv.Listener.Addr().String()
		}
	}
	if opts.URL == "" {
		opts.URL = srv.URL
	}

	ctx := service.ContextWithDefaultRegistry(context.Background())
	history := urltest.NewHistoryStorage()
	ctx = service.ContextWithPtr(ctx, history)
	mgr := newMockOutboundManager(outs...)
	ctx = service.ContextWith[adapter.OutboundManager](ctx, mgr)

	raw, err := NewFallback(ctx, nil, log.NewNOPFactory().Logger(), "fb-test", opts)
	if err != nil {
		t.Fatalf("NewFallback failed: %v", err)
	}
	fb := raw.(*Fallback)
	if err := fb.Start(); err != nil {
		t.Fatalf("Fallback.Start failed: %v", err)
	}
	t.Cleanup(func() {
		_ = fb.Close()
	})
	return fb, history, srv
}

func TestFallbackStrictPriorityIgnoresLowerBackupLatency(t *testing.T) {
	primary := newMockFallbackOutbound("primary", "")
	backup := newMockFallbackOutbound("backup", "")
	primary.setState(80*time.Millisecond, false, false)
	backup.setState(5*time.Millisecond, false, false)

	fb, history, _ := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds: []string{"primary", "backup"},
	}, primary, backup)

	if _, err := fb.URLTest(context.Background()); err != nil {
		t.Fatalf("URLTest failed: %v", err)
	}
	if got := fb.Now(); got != "primary" {
		t.Fatalf("expected strict priority primary even with higher latency, got %q", got)
	}
	if h1 := history.LoadURLTestHistory("primary"); h1 == nil || h1.Delay == 0 {
		t.Fatalf("expected primary history recorded, got %+v", h1)
	}
	if h2 := history.LoadURLTestHistory("backup"); h2 == nil {
		t.Fatalf("expected backup history recorded")
	}
}

func TestFallbackMaxDelayDemotionAndAntiFlappingRecoverTimes(t *testing.T) {
	primary := newMockFallbackOutbound("primary", "")
	backup := newMockFallbackOutbound("backup", "")
	primary.setState(120*time.Millisecond, false, false)
	backup.setState(10*time.Millisecond, false, false)

	fb, _, _ := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds:    []string{"primary", "backup"},
		MaxDelay:     60,
		RecoverTimes: 2,
	}, primary, backup)

	// Cold-start probe: primary delay (120ms) > max_delay (60ms) -> demote to backup.
	if _, err := fb.group.urlTest(context.Background(), true, true); err != nil {
		t.Fatalf("initial urlTest failed: %v", err)
	}
	if got := fb.Now(); got != "backup" {
		t.Fatalf("expected demotion to backup on max_delay breach, got %q", got)
	}

	// Open an external connection while on backup to verify bidirectional interrupt on failback.
	extCtx := interrupt.ContextWithIsExternalConnection(context.Background())
	backupConn, err := fb.DialContext(extCtx, N.NetworkTCP, M.ParseSocksaddr("1.1.1.1:443"))
	if err != nil {
		t.Fatalf("DialContext on backup failed: %v", err)
	}
	defer backupConn.Close()

	// Primary recovers to 10ms (< max_delay 60ms).
	primary.setState(10*time.Millisecond, false, false)

	// 1st periodic probe (bypassRecover=false): streak=1 < recover_times(2) -> must NOT failback yet!
	if _, err := fb.group.urlTest(context.Background(), true, false); err != nil {
		t.Fatalf("1st recovery probe failed: %v", err)
	}
	if got := fb.Now(); got != "backup" {
		t.Fatalf("expected anti-flapping to keep backup after 1st healthy probe, got %q", got)
	}
	backup.mu.Lock()
	closedAfter1 := backup.activeConns[0].closed.Load()
	backup.mu.Unlock()
	if closedAfter1 {
		t.Fatalf("expected backup connection still open before failback")
	}

	// 2nd consecutive periodic probe: streak=2 == recover_times(2) -> failback to primary + interrupt backup conn!
	if _, err := fb.group.urlTest(context.Background(), true, false); err != nil {
		t.Fatalf("2nd recovery probe failed: %v", err)
	}
	if got := fb.Now(); got != "primary" {
		t.Fatalf("expected failback to primary after 2 consecutive healthy probes, got %q", got)
	}
	backup.mu.Lock()
	closedAfter2 := backup.activeConns[0].closed.Load()
	backup.mu.Unlock()
	if !closedAfter2 {
		t.Fatalf("expected default interrupt_exist_connections=true to close backup external conn on failback")
	}
}

func TestFallbackManualURLTestBypassesRecoverTimes(t *testing.T) {
	primary := newMockFallbackOutbound("primary", "")
	backup := newMockFallbackOutbound("backup", "")
	primary.setState(0, true, false)
	backup.setState(5*time.Millisecond, false, false)

	fb, _, _ := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds:    []string{"primary", "backup"},
		RecoverTimes: 3,
	}, primary, backup)

	if _, err := fb.URLTest(context.Background()); err != nil {
		t.Fatalf("initial URLTest failed: %v", err)
	}
	if got := fb.Now(); got != "backup" {
		t.Fatalf("expected backup after primary failed, got %q", got)
	}

	// Primary recovers; single manual URLTest must bypass recover_times=3.
	primary.setState(5*time.Millisecond, false, false)
	if _, err := fb.URLTest(context.Background()); err != nil {
		t.Fatalf("manual URLTest failed: %v", err)
	}
	if got := fb.Now(); got != "primary" {
		t.Fatalf("expected manual URLTest to bypass recover_times and immediately failback to primary, got %q", got)
	}
}

func TestFallbackInFlightRescueAndFastVerifyDemotion(t *testing.T) {
	primary := newMockFallbackOutbound("primary", "")
	backup1 := newMockFallbackOutbound("backup-1", "")
	backup2 := newMockFallbackOutbound("backup-2", "")

	// Primary fails both dial and probe; backup-1 fails dial; backup-2 succeeds.
	primary.setState(0, true, true)
	backup1.setState(5*time.Millisecond, false, true)
	backup2.setState(5*time.Millisecond, false, false)

	fb, _, _ := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds: []string{"primary", "backup-1", "backup-2"},
		FailTimes: 2,
	}, primary, backup1, backup2)

	if got := fb.Now(); got != "primary" {
		t.Fatalf("expected startup primary, got %q", got)
	}

	// 1st dial fails on primary and backup-1, rescued in-flight by backup-2 (up to 2 backups).
	conn1, err := fb.DialContext(context.Background(), N.NetworkTCP, M.ParseSocksaddr("1.1.1.1:443"))
	if err != nil {
		t.Fatalf("expected 1st dial rescued by backup-2, got err: %v", err)
	}
	_ = conn1.Close()
	// After 1st dial failure (< fail_times=2), group selection is still primary.
	if got := fb.Now(); got != "primary" {
		t.Fatalf("expected primary before fail_times threshold, got %q", got)
	}

	// 2nd dial failure reaches fail_times=2 -> triggers async URL verify -> demotes primary!
	conn2, err := fb.DialContext(context.Background(), N.NetworkTCP, M.ParseSocksaddr("1.1.1.1:443"))
	if err != nil {
		t.Fatalf("expected 2nd dial rescued by backup-2, got err: %v", err)
	}
	_ = conn2.Close()

	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if fb.Now() == "backup-1" {
			break
		}
		time.Sleep(15 * time.Millisecond)
	}
	if got := fb.Now(); got != "backup-1" {
		t.Fatalf("expected fast verify to demote primary to backup-1, got %q", got)
	}

	// Verify UDP ListenPacket in-flight rescue too.
	backup1.setUDPFail(true)
	backup2.setUDPFail(false)
	pc, err := fb.ListenPacket(context.Background(), M.ParseSocksaddr("8.8.8.8:53"))
	if err != nil {
		t.Fatalf("expected UDP ListenPacket rescued by backup-2, got err: %v", err)
	}
	_ = pc.Close()
}

func TestFallbackSafetyNetWhenAllUnhealthy(t *testing.T) {
	primary := newMockFallbackOutbound("primary", "")
	backup := newMockFallbackOutbound("backup", "")
	primary.setState(0, true, false)
	backup.setState(0, true, false)

	fb, _, _ := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds: []string{"primary", "backup"},
	}, primary, backup)

	if _, err := fb.URLTest(context.Background()); err != nil {
		t.Fatalf("URLTest failed: %v", err)
	}
	// Safety net must keep #1 primary selected instead of nil/empty.
	if got := fb.Now(); got != "primary" {
		t.Fatalf("expected safety net to return primary (#1), got %q", got)
	}
}

func TestFallbackEphemeralPinUnpinAndInterruptToggle(t *testing.T) {
	primary := newMockFallbackOutbound("primary", "")
	backup := newMockFallbackOutbound("backup", "")
	primary.setState(10*time.Millisecond, false, false)
	backup.setState(10*time.Millisecond, false, false)

	falseVal := false
	fb, _, _ := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds:                 []string{"primary", "backup"},
		InterruptExistConnections: &falseVal,
	}, primary, backup)

	if fb.IsPinned() || fb.PinnedTag() != "" {
		t.Fatalf("expected initially unpinned")
	}

	extCtx := interrupt.ContextWithIsExternalConnection(context.Background())
	conn, err := fb.DialContext(extCtx, N.NetworkTCP, M.ParseSocksaddr("1.1.1.1:443"))
	if err != nil {
		t.Fatalf("DialContext failed: %v", err)
	}
	defer conn.Close()

	// Pin to unknown tag must return false.
	if fb.SelectOutbound("nonexistent") {
		t.Fatalf("expected SelectOutbound(nonexistent) to return false")
	}

	// Pin to backup.
	if !fb.SelectOutbound("backup") {
		t.Fatalf("expected SelectOutbound(backup) to succeed")
	}
	if !fb.IsPinned() || fb.PinnedTag() != "backup" || fb.Now() != "backup" {
		t.Fatalf("expected pinned to backup, got pinned=%v tag=%q now=%q", fb.IsPinned(), fb.PinnedTag(), fb.Now())
	}

	// With InterruptExistConnections=false, external conn on primary must NOT be closed.
	primary.mu.Lock()
	closedWhenDisabled := primary.activeConns[0].closed.Load()
	primary.mu.Unlock()
	if closedWhenDisabled {
		t.Fatalf("expected external conn preserved when interrupt_exist_connections=false")
	}

	// Even after URLTest, pinned node stays active.
	if _, err := fb.URLTest(context.Background()); err != nil {
		t.Fatalf("URLTest while pinned failed: %v", err)
	}
	if fb.Now() != "backup" {
		t.Fatalf("expected pinned node backup to stay active after URLTest, got %q", fb.Now())
	}

	// Unpin via empty string restores automatic priority (#1 primary).
	if !fb.SelectOutbound("") {
		t.Fatalf("expected SelectOutbound('') to unpin")
	}
	if fb.IsPinned() || fb.PinnedTag() != "" || fb.Now() != "primary" {
		t.Fatalf("expected unpinned and restored to primary, got pinned=%v tag=%q now=%q", fb.IsPinned(), fb.PinnedTag(), fb.Now())
	}
}
