package route

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"slices"
	"sync"
	"syscall"
	"testing"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/process"
	"github.com/sagernet/sing-box/common/trafficcontrol"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/experimental/clashmode"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	R "github.com/sagernet/sing-box/route/rule"
	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing-tun/gtcpip/header"
	"github.com/sagernet/sing/common/control"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/common/x/list"
	"github.com/sagernet/sing/service"
)

type recordedProcessLookup struct {
	network     string
	source      netip.AddrPort
	destination netip.AddrPort
}

type stubProcessSearcher struct {
	mu      sync.Mutex
	lookups []recordedProcessLookup
	owner   *adapter.ConnectionOwner
	err     error
}

func (s *stubProcessSearcher) FindProcessInfo(_ context.Context, network string, source netip.AddrPort, destination netip.AddrPort) (*adapter.ConnectionOwner, error) {
	s.mu.Lock()
	s.lookups = append(s.lookups, recordedProcessLookup{
		network:     network,
		source:      source,
		destination: destination,
	})
	s.mu.Unlock()
	if s.err != nil {
		return nil, s.err
	}
	return s.owner, nil
}

func (s *stubProcessSearcher) ResetCache() {}

func (s *stubProcessSearcher) Close() error { return nil }

func (s *stubProcessSearcher) last() (recordedProcessLookup, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.lookups) == 0 {
		return recordedProcessLookup{}, false
	}
	return s.lookups[len(s.lookups)-1], true
}

type stubPlatformInterface struct {
	adapter.PlatformInterface
	enabled bool
	lastReq *adapter.FindConnectionOwnerRequest
	owner   *adapter.ConnectionOwner
	err     error
}

func (p *stubPlatformInterface) UsePlatformConnectionOwnerFinder() bool {
	return p.enabled
}

func (p *stubPlatformInterface) FindConnectionOwner(request *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, error) {
	p.lastReq = request
	if p.err != nil {
		return nil, p.err
	}
	return p.owner, nil
}

func TestSearchProcessInfoPrecedenceAndOverrides(t *testing.T) {
	newRouter := func(searcher process.Searcher) *Router {
		return &Router{
			logger:          log.NewNOPFactory().NewLogger("router-test"),
			processSearcher: searcher,
		}
	}

	t.Run("ProcessLookupDestination_and_Network_override_OriginDestination_for_UoT", func(t *testing.T) {
		searcher := &stubProcessSearcher{
			owner: &adapter.ConnectionOwner{ProcessID: 1234, ProcessPath: "/Applications/Curl.app/Contents/MacOS/curl", UserId: -1},
		}
		router := newRouter(searcher)
		metadata := &adapter.InboundContext{
			Network:                  N.NetworkUDP,
			Source:                   M.ParseSocksaddrHostPort("127.0.0.1", 54321),
			Destination:              M.ParseSocksaddrHostPort("1.1.1.1", 53),
			OriginDestination:        M.ParseSocksaddrHostPort("198.18.0.1", 53), // e.g. FakeIP overwrite
			ProcessLookupDestination: M.ParseSocksaddrHostPort("127.0.0.1", 7890),
			ProcessLookupNetwork:     N.NetworkTCP,
		}
		router.searchProcessInfo(context.Background(), metadata)

		if metadata.ProcessInfo == nil || metadata.ProcessInfo.ProcessID != 1234 {
			t.Fatalf("expected ProcessInfo PID 1234, got %+v", metadata.ProcessInfo)
		}
		got, ok := searcher.last()
		if !ok {
			t.Fatal("expected searcher to be invoked")
		}
		if got.network != N.NetworkTCP {
			t.Fatalf("expected lookup network %q, got %q", N.NetworkTCP, got.network)
		}
		if got.destination != netip.MustParseAddrPort("127.0.0.1:7890") {
			t.Fatalf("expected lookup destination 127.0.0.1:7890, got %v", got.destination)
		}
	})

	t.Run("ProcessLookupDestination_for_domain_CONNECT_and_FakeIP_over_proxy", func(t *testing.T) {
		searcher := &stubProcessSearcher{
			owner: &adapter.ConnectionOwner{ProcessID: 4321, ProcessPath: "/usr/bin/curl", UserId: -1},
		}
		router := newRouter(searcher)
		metadata := &adapter.InboundContext{
			Network:                  N.NetworkTCP,
			Source:                   M.ParseSocksaddrHostPort("127.0.0.1", 51000),
			Destination:              M.Socksaddr{Fqdn: "example.com", Port: 443},
			OriginDestination:        M.ParseSocksaddrHostPort("198.18.0.99", 443),
			ProcessLookupDestination: M.ParseSocksaddrHostPort("127.0.0.1", 6152),
			ProcessLookupNetwork:     N.NetworkTCP,
		}
		router.searchProcessInfo(context.Background(), metadata)

		got, ok := searcher.last()
		if !ok {
			t.Fatal("expected searcher to be invoked")
		}
		if got.destination != netip.MustParseAddrPort("127.0.0.1:6152") {
			t.Fatalf("expected ProcessLookupDestination 127.0.0.1:6152, got %v", got.destination)
		}
	})

	t.Run("ProcessLookupDestination_for_SOCKS5_UDP_Associate", func(t *testing.T) {
		searcher := &stubProcessSearcher{
			owner: &adapter.ConnectionOwner{ProcessID: 5555, ProcessPath: "/usr/local/bin/game", UserId: -1},
		}
		router := newRouter(searcher)
		metadata := &adapter.InboundContext{
			Network:                  N.NetworkUDP,
			Source:                   M.ParseSocksaddrHostPort("127.0.0.1", 60000),
			Destination:              M.ParseSocksaddrHostPort("8.8.8.8", 53),
			OriginDestination:        M.ParseSocksaddrHostPort("127.0.0.1", 40001),
			ProcessLookupDestination: M.ParseSocksaddrHostPort("127.0.0.1", 40001),
			ProcessLookupNetwork:     N.NetworkUDP,
		}
		router.searchProcessInfo(context.Background(), metadata)

		got, ok := searcher.last()
		if !ok {
			t.Fatal("expected searcher to be invoked")
		}
		if got.network != N.NetworkUDP || got.destination != netip.MustParseAddrPort("127.0.0.1:40001") {
			t.Fatalf("unexpected UDP associate lookup: %+v", got)
		}
	})

	t.Run("Fallback_to_OriginDestination_then_Destination_when_ProcessLookup_unset", func(t *testing.T) {
		searcher := &stubProcessSearcher{
			owner: &adapter.ConnectionOwner{ProcessID: 777, ProcessPath: "/bin/sh", UserId: -1},
		}
		router := newRouter(searcher)

		m1 := &adapter.InboundContext{
			Network:           N.NetworkTCP,
			Source:            M.ParseSocksaddrHostPort("127.0.0.1", 52001),
			OriginDestination: M.ParseSocksaddrHostPort("127.0.0.1", 8080),
			Destination:       M.ParseSocksaddrHostPort("93.184.216.34", 80),
		}
		router.searchProcessInfo(context.Background(), m1)
		if got, _ := searcher.last(); got.destination != netip.MustParseAddrPort("127.0.0.1:8080") {
			t.Fatalf("expected OriginDestination fallback 127.0.0.1:8080, got %v", got.destination)
		}

		m2 := &adapter.InboundContext{
			Network:     N.NetworkTCP,
			Source:      M.ParseSocksaddrHostPort("127.0.0.1", 52002),
			Destination: M.ParseSocksaddrHostPort("93.184.216.34", 443),
		}
		router.searchProcessInfo(context.Background(), m2)
		if got, _ := searcher.last(); got.destination != netip.MustParseAddrPort("93.184.216.34:443") {
			t.Fatalf("expected Destination fallback 93.184.216.34:443, got %v", got.destination)
		}
	})

	t.Run("FQDN_ProcessLookupDestination_or_unsupported_network_is_ignored", func(t *testing.T) {
		searcher := &stubProcessSearcher{
			owner: &adapter.ConnectionOwner{ProcessID: 888, ProcessPath: "/bin/sh", UserId: -1},
		}
		router := newRouter(searcher)
		metadata := &adapter.InboundContext{
			Network:                  N.NetworkTCP,
			Source:                   M.ParseSocksaddrHostPort("127.0.0.1", 52003),
			Destination:              M.ParseSocksaddrHostPort("1.2.3.4", 443),
			ProcessLookupDestination: M.Socksaddr{Fqdn: "proxy.local", Port: 7890},
			ProcessLookupNetwork:     N.NetworkTCP,
		}
		router.searchProcessInfo(context.Background(), metadata)
		if got, _ := searcher.last(); got.destination != netip.MustParseAddrPort("1.2.3.4:443") {
			t.Fatalf("expected fallback to IP destination when ProcessLookupDestination is FQDN, got %v", got.destination)
		}
	})
}

func TestPlatformSearcherNormalizationAndValidation(t *testing.T) {
	plat := &stubPlatformInterface{
		enabled: true,
		owner:   &adapter.ConnectionOwner{ProcessID: 99, ProcessPath: "/usr/bin/ssh"},
	}
	searcher := newPlatformSearcher(plat)

	// IPv4-mapped IPv6 addresses must be unmapped cleanly.
	mappedSrc := netip.MustParseAddrPort("[::ffff:127.0.0.1]:50123")
	mappedDst := netip.MustParseAddrPort("[::ffff:127.0.0.1]:7890")
	owner, err := searcher.FindProcessInfo(context.Background(), N.NetworkTCP, mappedSrc, mappedDst)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if owner == nil || owner.ProcessID != 99 {
		t.Fatalf("unexpected owner: %+v", owner)
	}
	if plat.lastReq == nil {
		t.Fatal("expected FindConnectionOwner to be called")
	}
	if plat.lastReq.IpProtocol != syscall.IPPROTO_TCP ||
		plat.lastReq.SourceAddress != "127.0.0.1" || plat.lastReq.SourcePort != 50123 ||
		plat.lastReq.DestinationAddress != "127.0.0.1" || plat.lastReq.DestinationPort != 7890 {
		t.Fatalf("unexpected FindConnectionOwnerRequest: %+v", plat.lastReq)
	}

	// Invalid destination returns process.ErrNotFound without invoking platform.
	plat.lastReq = nil
	_, err = searcher.FindProcessInfo(context.Background(), N.NetworkTCP, netip.MustParseAddrPort("127.0.0.1:50123"), netip.AddrPort{})
	if !errors.Is(err, process.ErrNotFound) {
		t.Fatalf("expected ErrNotFound for invalid destination, got %v", err)
	}
	if plat.lastReq != nil {
		t.Fatalf("platform should not be called for invalid destination, got %+v", plat.lastReq)
	}

	// Invalid source returns process.ErrNotFound without invoking platform.
	_, err = searcher.FindProcessInfo(context.Background(), N.NetworkUDP, netip.AddrPort{}, netip.MustParseAddrPort("127.0.0.1:7890"))
	if !errors.Is(err, process.ErrNotFound) {
		t.Fatalf("expected ErrNotFound for invalid source, got %v", err)
	}
	if plat.lastReq != nil {
		t.Fatalf("platform should not be called for invalid source, got %+v", plat.lastReq)
	}
}

type stubInterfaceFinder struct {
	control.InterfaceFinder
	interfaces []control.Interface
}

func (f *stubInterfaceFinder) Interfaces() []control.Interface {
	return f.interfaces
}

func (f *stubInterfaceFinder) RegisterInterfaceUpdateCallback(callback control.InterfaceUpdateCallback) *list.Element[control.InterfaceUpdateCallback] {
	return nil
}

func (f *stubInterfaceFinder) UnregisterInterfaceUpdateCallback(element *list.Element[control.InterfaceUpdateCallback]) {
}

type stubNetworkManager struct {
	adapter.NetworkManager
	finder control.InterfaceFinder
}

func (n *stubNetworkManager) InterfaceFinder() control.InterfaceFinder {
	return n.finder
}

type stubPlatformWithAddrs struct {
	stubPlatformInterface
	addrs []netip.Addr
}

func (p *stubPlatformWithAddrs) MyInterfaceAddress() []netip.Addr {
	return p.addrs
}

type stubDNSRouter struct {
	adapter.DNSRouter
}

func (d *stubDNSRouter) LookupReverseMapping(ip netip.Addr) (string, bool) {
	return "", false
}

type stubDNSTransportManager struct {
	adapter.DNSTransportManager
}

func (m *stubDNSTransportManager) FakeIP() adapter.FakeIPTransport {
	return nil
}

type stubFlowOutbound struct {
	adapter.Outbound
	tun.Port
	tag string
}

func (o *stubFlowOutbound) Type() string         { return C.TypeDirect }
func (o *stubFlowOutbound) Tag() string          { return o.tag }
func (o *stubFlowOutbound) Network() []string    { return []string{N.NetworkTCP, N.NetworkUDP} }
func (o *stubFlowOutbound) Dependencies() []string { return nil }
func (o *stubFlowOutbound) PreMatchFlow(network string, destination netip.Addr) adapter.PreMatchAction {
	return adapter.PreMatchFlow
}

type stubSelectorOutbound struct {
	adapter.OutboundGroup
	tag string
	now string
}

func (s *stubSelectorOutbound) Type() string           { return C.TypeSelector }
func (s *stubSelectorOutbound) Tag() string            { return s.tag }
func (s *stubSelectorOutbound) Network() []string      { return []string{N.NetworkTCP, N.NetworkUDP} }
func (s *stubSelectorOutbound) Dependencies() []string { return []string{s.now} }
func (s *stubSelectorOutbound) Now() string            { return s.now }
func (s *stubSelectorOutbound) All() []string          { return []string{s.now} }

type stubOutboundManager struct {
	adapter.OutboundManager
	outbounds map[string]adapter.Outbound
	def       adapter.Outbound
}

func (m *stubOutboundManager) Outbound(tag string) (adapter.Outbound, bool) {
	out, ok := m.outbounds[tag]
	return out, ok
}

func (m *stubOutboundManager) Default() adapter.Outbound {
	return m.def
}

func TestIsLocalSourceUnmapsAndPreMatchPopulatesFlowTrackerProcessInfo(t *testing.T) {
	finder := &stubInterfaceFinder{
		interfaces: []control.Interface{
			{
				Index: 1,
				Name:  "en0",
				Flags: net.FlagUp,
				Addresses: []netip.Prefix{
					netip.MustParsePrefix("192.0.2.10/24"),
					netip.MustParsePrefix("2001:db8::10/64"),
				},
			},
		},
	}
	netMgr := &stubNetworkManager{finder: finder}
	plat := &stubPlatformWithAddrs{
		addrs: []netip.Addr{
			netip.MustParseAddr("198.51.100.7"),
		},
	}
	searcher := &stubProcessSearcher{
		owner: &adapter.ConnectionOwner{
			ProcessID:   4242,
			ProcessPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
			UserId:      501,
			UserName:    "mac",
		},
	}

	ctx := context.Background()
	logger := log.NewNOPFactory().NewLogger("router-prematch-test")
	clashMgr := clashmode.NewManager(ctx, logger, "Global", []string{"Global", "Direct"})
	if err := clashMgr.Start(adapter.StartStateStart); err != nil {
		t.Fatalf("clashMgr.Start: %v", err)
	}
	defer clashMgr.Close()
	ctx = service.ContextWith(ctx, clashMgr)

	flowDirect := &stubFlowOutbound{tag: "flow-direct"}
	proxySelector := &stubSelectorOutbound{tag: "Proxy", now: "flow-direct"}
	outboundMgr := &stubOutboundManager{
		outbounds: map[string]adapter.Outbound{
			"Proxy":       proxySelector,
			"flow-direct": flowDirect,
		},
		def: proxySelector,
	}

	ruleOpts := option.Rule{
		Type: C.RuleTypeDefault,
		DefaultOptions: option.DefaultRule{
			RawDefaultRule: option.RawDefaultRule{
				ClashMode: "Global",
			},
			RuleAction: option.RuleAction{
				Action: C.RuleActionTypeRoute,
				RouteOptions: option.RouteActionOptions{
					Outbound: "Proxy",
				},
			},
		},
	}
	compiledRule, err := R.NewRule(ctx, logger, ruleOpts, false)
	if err != nil {
		t.Fatalf("R.NewRule: %v", err)
	}
	if err := compiledRule.Start(); err != nil {
		t.Fatalf("compiledRule.Start: %v", err)
	}

	trafficMgr := trafficcontrol.NewManager(outboundMgr)
	if err := trafficMgr.Start(adapter.StartStateInitialize); err != nil {
		t.Fatalf("trafficMgr.Start: %v", err)
	}
	defer trafficMgr.Close()

	router := &Router{
		ctx:               ctx,
		logger:            logger,
		outbound:          outboundMgr,
		dns:               &stubDNSRouter{},
		dnsTransport:      &stubDNSTransportManager{},
		network:           netMgr,
		rules:             []adapter.Rule{compiledRule},
		needFindProcess:   true,
		processSearcher:   searcher,
		platformInterface: plat,
	}
	router.AppendTracker(trafficMgr)

	// 1. Verify isLocalSource handles IPv4-mapped IPv6 cleanly across loopback, MyInterfaceAddress, and InterfaceFinder.
	for _, tc := range []struct {
		addr netip.Addr
		want bool
	}{
		{netip.MustParseAddr("127.0.0.1"), true},
		{netip.MustParseAddr("::ffff:127.0.0.1"), true},
		{netip.MustParseAddr("::ffff:198.51.100.7"), true},
		{netip.MustParseAddr("::ffff:192.0.2.10"), true},
		{netip.MustParseAddr("2001:db8::10"), true},
		{netip.MustParseAddr("198.18.0.55"), false},
	} {
		if got := router.isLocalSource(tc.addr); got != tc.want {
			t.Fatalf("isLocalSource(%v) = %v, want %v", tc.addr, got, tc.want)
		}
	}

	// 2. PreMatch with clash_mode=Global -> Proxy -> FlowOutbound must still attribute process info
	// when Source is IPv4-mapped local interface IP and zero process rules exist.
	srcMapped := netip.MustParseAddrPort("[::ffff:192.0.2.10]:54321")
	dstRemote := netip.MustParseAddrPort("93.184.216.34:443")
	verdict := adapter.JudgeFlow(router, "tun-in", C.TypeTun, uint8(header.TCPProtocolNumber), srcMapped, dstRemote, nil)
	if verdict.Action != tun.ActionFlow || verdict.NewTracker == nil {
		t.Fatalf("expected ActionFlow with tracker from PreMatch, got %+v", verdict)
	}
	gotLookup, ok := searcher.last()
	if !ok {
		t.Fatal("expected FindProcessInfo to be called during PreMatch")
	}
	if gotLookup.source.Addr() != netip.MustParseAddr("::ffff:192.0.2.10") && gotLookup.source.Addr() != netip.MustParseAddr("192.0.2.10") {
		t.Fatalf("unexpected source passed to FindProcessInfo: %v", gotLookup.source)
	}
	if gotLookup.destination != dstRemote {
		t.Fatalf("unexpected destination passed to FindProcessInfo: %v", gotLookup.destination)
	}

	ft := verdict.NewTracker()
	ft.AttachFlow(nil)
	defer ft.CloseFlow(0)

	conns := trafficMgr.Connections()
	if len(conns) != 1 {
		t.Fatalf("expected 1 active tracked connection, got %d", len(conns))
	}
	meta := conns[0]
	if meta.Outbound != "flow-direct" || meta.OutboundType != C.TypeDirect || !slices.Equal(meta.Chain, []string{"flow-direct"}) {
		t.Fatalf("unexpected tracker outbound=%q type=%q chain=%v", meta.Outbound, meta.OutboundType, meta.Chain)
	}
	if meta.Metadata.ProcessInfo == nil {
		t.Fatal("expected FlowTracker Metadata.ProcessInfo to be populated on PreMatch flow")
	}
	if meta.Metadata.ProcessInfo.ProcessID != 4242 || meta.Metadata.ProcessInfo.ProcessPath != "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" || meta.Metadata.ProcessInfo.UserId != 501 {
		t.Fatalf("unexpected ProcessInfo on PreMatch flow: %+v", meta.Metadata.ProcessInfo)
	}
}
