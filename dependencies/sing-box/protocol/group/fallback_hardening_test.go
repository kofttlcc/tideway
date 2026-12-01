package group

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/dialer"
	"github.com/sagernet/sing-box/common/interrupt"
	"github.com/sagernet/sing-box/common/urltest"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common"
	"github.com/sagernet/sing/common/json/badoption"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/service"
)

func waitCond(t *testing.T, timeout time.Duration, desc string, fn func() bool) {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if fn() {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", desc)
}

type mockParallelOutbound struct {
	*mockFallbackOutbound
	parallelCalls atomic.Int32
}

var _ dialer.ParallelNetworkDialer = (*mockParallelOutbound)(nil)

func newMockParallelOutbound(tag string, probeTarget string) *mockParallelOutbound {
	return &mockParallelOutbound{
		mockFallbackOutbound: newMockFallbackOutbound(tag, probeTarget),
	}
}

func (m *mockParallelOutbound) DialParallelNetwork(
	ctx context.Context,
	network string,
	destination M.Socksaddr,
	destinationAddresses []netip.Addr,
	strategy *C.NetworkStrategy,
	interfaceType []C.InterfaceType,
	fallbackInterfaceType []C.InterfaceType,
	fallbackDelay time.Duration,
) (net.Conn, error) {
	m.parallelCalls.Add(1)
	m.mu.Lock()
	dialFail := m.dialFail
	m.mu.Unlock()
	if dialFail {
		return nil, errors.New("parallel dial failed on " + m.tag)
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

func (m *mockParallelOutbound) ListenSerialNetworkPacket(
	ctx context.Context,
	destination M.Socksaddr,
	destinationAddresses []netip.Addr,
	strategy *C.NetworkStrategy,
	interfaceType []C.InterfaceType,
	fallbackInterfaceType []C.InterfaceType,
	fallbackDelay time.Duration,
) (net.PacketConn, netip.Addr, error) {
	pc, err := m.ListenPacket(ctx, destination)
	if err != nil {
		return nil, netip.Addr{}, err
	}
	return pc, destinationAddresses[0], nil
}

func TestFallbackDuplicateTagsRejectedAndBackupRescueFailureCounted(t *testing.T) {
	ctx := service.ContextWithDefaultRegistry(context.Background())
	ctx = service.ContextWithPtr(ctx, urltest.NewHistoryStorage())
	if _, err := NewFallback(ctx, nil, log.NewNOPFactory().Logger(), "dup-fb", option.FallbackOutboundOptions{
		Outbounds: []string{"node-a", "node-a"},
	}); err == nil {
		t.Fatalf("expected duplicate tag error from NewFallback")
	}

	primary := newMockFallbackOutbound("primary", "")
	backup1 := newMockFallbackOutbound("backup-1", "")
	backup2 := newMockFallbackOutbound("backup-2", "")
	primary.setState(5*time.Millisecond, false, true)
	backup1.setState(0, true, true) // rescue also fails + probe fails!
	backup2.setState(5*time.Millisecond, false, false)

	fb, _, _ := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds: []string{"primary", "backup-1", "backup-2"},
		FailTimes: 2,
	}, primary, backup1, backup2)

	// Two rescued dials where backup-1 fails before backup-2 succeeds must count onDialFailure on backup-1 too!
	for i := range 2 {
		c, err := fb.DialContext(context.Background(), N.NetworkTCP, M.ParseSocksaddr("1.1.1.1:443"))
		if err != nil {
			t.Fatalf("dial %d failed: %v", i, err)
		}
		_ = c.Close()
	}

	waitCond(t, 2*time.Second, "backup-1 marked unhealthy after 2 rescue failures", func() bool {
		fb.group.stateMu.RLock()
		unhealthy := !fb.group.memberByTag["backup-1"].healthy
		fb.group.stateMu.RUnlock()
		return unhealthy
	})
}

type earlyMacHandshakeConn struct {
	net.Conn
}

func (c *earlyMacHandshakeConn) NeedHandshakeForWrite() bool {
	return true
}

type earlyMacHandshakeOutbound struct {
	*mockFallbackOutbound
}

func (m *earlyMacHandshakeOutbound) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	m.mu.Lock()
	target := m.probeTarget
	m.mu.Unlock()
	if destination.String() == target {
		return m.mockFallbackOutbound.DialContext(ctx, network, destination)
	}
	c1, c2 := net.Pipe()
	_ = c2.Close()
	return &earlyMacHandshakeConn{Conn: c1}, nil
}

func TestFallbackMultiIPNoAmplificationAndEarlyHandshakeTracking(t *testing.T) {
	primary := newMockParallelOutbound("primary", "")
	backup := newMockParallelOutbound("backup", "")
	primary.setState(0, true, true)
	backup.setState(5*time.Millisecond, false, false)

	fb, _, _ := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds: []string{"primary", "backup"},
		FailTimes: 2,
	}, primary, backup)

	addrs := []netip.Addr{
		netip.MustParseAddr("2001:db8::1"),
		netip.MustParseAddr("2001:db8::2"),
		netip.MustParseAddr("198.51.100.1"),
		netip.MustParseAddr("198.51.100.2"),
	}
	conn, err := dialer.DialSerialNetwork(
		context.Background(),
		fb,
		N.NetworkTCP,
		M.ParseSocksaddr("example.com:443"),
		addrs,
		nil, nil, nil, 0,
	)
	if err != nil {
		t.Fatalf("expected multi-IP dial rescued on backup, got %v", err)
	}
	_ = conn.Close()

	if got := primary.parallelCalls.Load(); got != 1 {
		t.Fatalf("expected 1 parallel call on primary, got %d", got)
	}
	if got := fb.group.memberByTag["primary"].consecutiveDialFail.Load(); got != 1 {
		t.Fatalf("expected consecutiveDialFail=1 (not 4), got %d", got)
	}
	if got := fb.Now(); got != "primary" {
		t.Fatalf("expected primary still selected before 2nd failure, got %s", got)
	}

	// Verify early handshake failure tracking via adapter.HandshakeResultObserver.
	hp := &earlyMacHandshakeOutbound{mockFallbackOutbound: newMockFallbackOutbound("hs-primary", "")}
	hb := newMockFallbackOutbound("hs-backup", "")
	hp.setState(2*time.Millisecond, true, false)
	hb.setState(2*time.Millisecond, false, false)
	fbHS, _, srv := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds: []string{"hs-primary", "hs-backup"},
		FailTimes: 2,
	}, hp, hb)
	hp.probeTarget = srv.Listener.Addr().String()
	fbHS.group.memberByTag["hs-primary"].consecutiveDialFail.Store(1)

	hsConn, err := fbHS.DialContext(context.Background(), N.NetworkTCP, M.ParseSocksaddr("example.com:443"))
	if err != nil {
		t.Fatalf("DialContext on hs-primary failed: %v", err)
	}
	defer hsConn.Close()
	observer, ok := common.Cast[adapter.HandshakeResultObserver](hsConn)
	if !ok {
		t.Fatalf("expected HandshakeResultObserver via common.Cast")
	}
	observer.OnHandshakeFailure(errors.New("handshake reset"))
	waitCond(t, 2*time.Second, "early handshake failure triggers fast verify demotion", func() bool {
		return fbHS.Now() == "hs-backup"
	})
}

type blockingMacProbeOutbound struct {
	*mockFallbackOutbound
	onProbe func(ctx context.Context) error
}

func (b *blockingMacProbeOutbound) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	b.mu.Lock()
	target := b.probeTarget
	b.mu.Unlock()
	if destination.String() == target && b.onProbe != nil {
		if err := b.onProbe(ctx); err != nil {
			return nil, err
		}
	}
	return b.mockFallbackOutbound.DialContext(ctx, network, destination)
}

func TestFallbackDemoteGenSafetyNetBootCollisionOddTickAndPinnedNetwork(t *testing.T) {
	// 1. All-nodes-down safety net recovers on 1st passing probe while keeping recover_times=3 for active backup preemption.
	p1 := newMockFallbackOutbound("primary", "")
	b1 := newMockFallbackOutbound("backup", "")
	p1.setState(0, true, false)
	b1.setState(0, true, false)
	fb, _, _ := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds:    []string{"primary", "backup"},
		RecoverTimes: 3,
	}, p1, b1)

	_, _ = fb.URLTest(context.Background())
	if fb.Now() != "primary" {
		t.Fatalf("expected safety net #1 primary, got %s", fb.Now())
	}
	b1.setState(5*time.Millisecond, false, false)
	_, _ = fb.group.urlTest(context.Background(), true, false)
	if fb.Now() != "backup" {
		t.Fatalf("expected immediate safety-net promotion of backup on 1st passing probe, got %s", fb.Now())
	}
	p1.setState(5*time.Millisecond, false, false)
	_, _ = fb.group.urlTest(context.Background(), true, false)
	_, _ = fb.group.urlTest(context.Background(), true, false)
	if fb.Now() != "backup" {
		t.Fatalf("expected recover_times=3 to hold on healthy backup after 2/3 probes, got %s", fb.Now())
	}
	_, _ = fb.group.urlTest(context.Background(), true, false)
	if fb.Now() != "primary" {
		t.Fatalf("expected failback to primary on 3/3 probes, got %s", fb.Now())
	}

	// 2. loopCheck odd-tick bug fix ([P1-4]) + unattended degraded failback past idle_timeout ([P2-2]).
	p2 := newMockFallbackOutbound("primary", "")
	b2 := newMockFallbackOutbound("backup", "")
	p2.setState(2*time.Millisecond, true, false)
	b2.setState(2*time.Millisecond, false, false)
	fbLoop, _, _ := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds:    []string{"primary", "backup"},
		Interval:     badoption.Duration(40 * time.Millisecond),
		IdleTimeout:  badoption.Duration(40 * time.Millisecond),
		RecoverTimes: 2,
	}, p2, b2)
	_ = fbLoop.PostStart()
	waitCond(t, 2*time.Second, "boot probe demotes primary to backup", func() bool {
		return fbLoop.Now() == "backup"
	})
	time.Sleep(100 * time.Millisecond) // past idle_timeout!
	p2.setState(2*time.Millisecond, false, false)
	waitCond(t, 2*time.Second, "unattended loopCheck fails back to primary", func() bool {
		return fbLoop.Now() == "primary"
	})

	// 3. Boot collision ([P1-3-NEW]) + demoteGen ([P1-1]).
	entered := make(chan struct{})
	var blockedFirst atomic.Bool
	p3Base := newMockFallbackOutbound("primary", "")
	b3 := newMockFallbackOutbound("backup", "")
	p3Base.setState(2*time.Millisecond, true, true)
	b3.setState(2*time.Millisecond, false, false)
	p3 := &blockingMacProbeOutbound{
		mockFallbackOutbound: p3Base,
		onProbe: func(ctx context.Context) error {
			if blockedFirst.CompareAndSwap(false, true) {
				close(entered)
				<-ctx.Done()
				return ctx.Err()
			}
			return nil
		},
	}
	fbBoot, _, srv := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds: []string{"primary", "backup"},
	}, p3, b3)
	p3Base.probeTarget = srv.Listener.Addr().String()

	ifCtx, ifCancel := context.WithCancel(context.Background())
	fbBoot.InterfaceUpdated(ifCtx)
	<-entered
	_ = fbBoot.PostStart()
	ifCancel()
	waitCond(t, 2*time.Second, "PostStart coalesced check demotes primary after canceled InterfaceUpdated", func() bool {
		return fbBoot.Now() == "backup"
	})

	// 4. Pinning TCP-only outbound does not leak UDP onto unpinned backup ([P2-3]).
	tcpOnly := newMockFallbackOutbound("tcp-only", "")
	tcpOnly.networks = []string{N.NetworkTCP}
	udpDual := newMockFallbackOutbound("udp-dual", "")
	fbPin, _, _ := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds: []string{"udp-dual", "tcp-only"},
	}, udpDual, tcpOnly)
	if !fbPin.SelectOutbound("tcp-only") {
		t.Fatalf("SelectOutbound(tcp-only) failed")
	}
	if _, err := fbPin.ListenPacket(interrupt.ContextWithIsExternalConnection(context.Background()), M.ParseSocksaddr("8.8.8.8:53")); err == nil {
		t.Fatalf("expected UDP ListenPacket to fail when pinned to TCP-only outbound")
	}
}

type aetherStyleMacLazyConn struct {
	net.Conn
	rejectOnRead bool
	written      atomic.Bool
	readDone     atomic.Bool
}

func (c *aetherStyleMacLazyConn) NeedHandshakeForWrite() bool {
	return !c.written.Load()
}

func (c *aetherStyleMacLazyConn) NeedHandshakeForRead() bool {
	return !c.readDone.Load()
}

func (c *aetherStyleMacLazyConn) Write(p []byte) (int, error) {
	c.written.Store(true)
	return len(p), nil
}

func (c *aetherStyleMacLazyConn) Read(p []byte) (int, error) {
	if c.rejectOnRead {
		return 0, errors.New("unexpected EOF reading 84B ServerResponsePrefix")
	}
	c.readDone.Store(true)
	if len(p) == 0 {
		return 0, nil
	}
	p[0] = 'K'
	return 1, nil
}

type aetherStyleMacLazyOutbound struct {
	*mockFallbackOutbound
	rejectOnRead atomic.Bool
}

func (m *aetherStyleMacLazyOutbound) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	m.mu.Lock()
	target := m.probeTarget
	m.mu.Unlock()
	if destination.String() == target {
		return m.mockFallbackOutbound.DialContext(ctx, network, destination)
	}
	c1, c2 := net.Pipe()
	go func() {
		<-ctx.Done()
		_ = c2.Close()
	}()
	return &aetherStyleMacLazyConn{Conn: c1, rejectOnRead: m.rejectOnRead.Load()}, nil
}

func TestFallbackMacLazyReadHandshakeAndMidBatchPerformUpdateCheckAndCycleGuard(t *testing.T) {
	hp := &aetherStyleMacLazyOutbound{mockFallbackOutbound: newMockFallbackOutbound("lazy-primary", "")}
	hb := newMockFallbackOutbound("lazy-backup", "")
	hp.rejectOnRead.Store(true)
	hp.setState(2*time.Millisecond, true, false)
	hb.setState(2*time.Millisecond, false, false)

	fbLazy, _, srv := newTestFallback(t, option.FallbackOutboundOptions{
		Outbounds: []string{"lazy-primary", "lazy-backup"},
		FailTimes: 2,
	}, hp, hb)
	hp.probeTarget = srv.Listener.Addr().String()
	fbLazy.group.memberByTag["lazy-primary"].consecutiveDialFail.Store(1)

	conn, err := fbLazy.DialContext(context.Background(), N.NetworkTCP, M.ParseSocksaddr("example.com:443"))
	if err != nil {
		t.Fatalf("DialContext failed: %v", err)
	}
	defer conn.Close()

	if _, err := conn.Write([]byte("client-initial-burst")); err != nil {
		t.Fatalf("Write failed: %v", err)
	}
	if got := fbLazy.group.memberByTag["lazy-primary"].consecutiveDialFail.Load(); got != 1 {
		t.Fatalf("expected consecutiveDialFail still 1 before ServerResponsePrefix read, got %d", got)
	}
	if _, err := conn.Read(make([]byte, 8)); err == nil {
		t.Fatalf("expected Read failure on rejected ServerResponsePrefix")
	}
	waitCond(t, 2*time.Second, "lazy read failure demotes lazy-primary", func() bool {
		return fbLazy.Now() == "lazy-backup"
	})

	// Cyclic fallback group dial must break cycle cleanly and rescue onto backup!
	backup := newMockFallbackOutbound("backup", srv.Listener.Addr().String())
	ctx := service.ContextWithDefaultRegistry(context.Background())
	history := urltest.NewHistoryStorage()
	ctx = service.ContextWithPtr(ctx, history)
	mgr := newMockOutboundManager(backup)
	ctx = service.ContextWith[adapter.OutboundManager](ctx, mgr)

	fbARaw, err := NewFallback(ctx, nil, log.NewNOPFactory().Logger(), "fb-a", option.FallbackOutboundOptions{
		Outbounds: []string{"fb-b", "backup"},
		URL:       srv.URL,
	})
	if err != nil {
		t.Fatalf("NewFallback fb-a: %v", err)
	}
	fbBRaw, err := NewFallback(ctx, nil, log.NewNOPFactory().Logger(), "fb-b", option.FallbackOutboundOptions{
		Outbounds: []string{"fb-a"},
		URL:       srv.URL,
	})
	if err != nil {
		t.Fatalf("NewFallback fb-b: %v", err)
	}
	fbA := fbARaw.(*Fallback)
	fbB := fbBRaw.(*Fallback)
	mgr.outbounds["fb-a"] = fbA
	mgr.outbounds["fb-b"] = fbB
	mgr.order = append(mgr.order, fbA, fbB)
	if err := fbA.Start(); err != nil {
		t.Fatalf("fbA.Start: %v", err)
	}
	defer fbA.Close()
	if err := fbB.Start(); err != nil {
		t.Fatalf("fbB.Start: %v", err)
	}
	defer fbB.Close()

	rescued, err := fbA.DialContext(context.Background(), N.NetworkTCP, M.ParseSocksaddr("1.1.1.1:443"))
	if err != nil {
		t.Fatalf("expected cyclic fb-a->fb-b to rescue onto backup, got %v", err)
	}
	_ = rescued.Close()
}
