package route

import (
	"context"
	"errors"
	"fmt"
	"net/netip"
	"sync"
	"testing"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/process"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	R "github.com/sagernet/sing-box/route/rule"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/json/badoption"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/common/x/list"
	"github.com/sagernet/sing/service"

	mDNS "github.com/miekg/dns"
)

type recordingLogger struct {
	mu     sync.Mutex
	errors []string
	warns  []string
	infos  []string
	debugs []string
}

func (l *recordingLogger) Trace(args ...any) {}
func (l *recordingLogger) Debug(args ...any) {
	l.mu.Lock()
	l.debugs = append(l.debugs, fmt.Sprint(args...))
	l.mu.Unlock()
}
func (l *recordingLogger) Info(args ...any) {
	l.mu.Lock()
	l.infos = append(l.infos, fmt.Sprint(args...))
	l.mu.Unlock()
}
func (l *recordingLogger) Warn(args ...any) {
	l.mu.Lock()
	l.warns = append(l.warns, fmt.Sprint(args...))
	l.mu.Unlock()
}
func (l *recordingLogger) Error(args ...any) {
	l.mu.Lock()
	l.errors = append(l.errors, fmt.Sprint(args...))
	l.mu.Unlock()
}
func (l *recordingLogger) Fatal(args ...any) {}
func (l *recordingLogger) Panic(args ...any) {}
func (l *recordingLogger) TraceContext(ctx context.Context, args ...any) {}
func (l *recordingLogger) DebugContext(ctx context.Context, args ...any) { l.Debug(args...) }
func (l *recordingLogger) InfoContext(ctx context.Context, args ...any)  { l.Info(args...) }
func (l *recordingLogger) WarnContext(ctx context.Context, args ...any)  { l.Warn(args...) }
func (l *recordingLogger) ErrorContext(ctx context.Context, args ...any) { l.Error(args...) }
func (l *recordingLogger) FatalContext(ctx context.Context, args ...any) {}
func (l *recordingLogger) PanicContext(ctx context.Context, args ...any) {}

var _ log.ContextLogger = (*recordingLogger)(nil)

func TestFindProcessInfoSeverityOnFatalVsNotFound(t *testing.T) {
	src := netip.MustParseAddrPort("127.0.0.1:50000")
	dst := netip.MustParseAddrPort("127.0.0.1:443")

	t.Run("fatal_principal_error_must_log_Error_not_Info", func(t *testing.T) {
		logger := &recordingLogger{}
		searcher := &stubProcessSearcher{err: errors.New("kernelRequesterPrincipalAuthorizationRequired")}
		r := &Router{
			logger:          logger,
			processSearcher: searcher,
		}
		meta := &adapter.InboundContext{
			Network:     N.NetworkTCP,
			Source:      M.SocksaddrFromNetIP(src),
			Destination: M.SocksaddrFromNetIP(dst),
		}
		r.searchProcessInfo(context.Background(), meta)
		if meta.ProcessInfo != nil {
			t.Fatalf("expected nil ProcessInfo, got %+v", meta.ProcessInfo)
		}
		if len(logger.errors) == 0 {
			t.Fatalf("fatal FindConnectionOwner error swallowed without Error log (warns=%v infos=%v debugs=%v)", logger.warns, logger.infos, logger.debugs)
		}
	})

	t.Run("transient_not_found_logs_Info_not_Error", func(t *testing.T) {
		logger := &recordingLogger{}
		searcher := &stubProcessSearcher{err: process.ErrNotFound}
		r := &Router{
			logger:          logger,
			processSearcher: searcher,
		}
		meta := &adapter.InboundContext{
			Network:     N.NetworkTCP,
			Source:      M.SocksaddrFromNetIP(src),
			Destination: M.SocksaddrFromNetIP(dst),
		}
		r.searchProcessInfo(context.Background(), meta)
		if len(logger.errors) != 0 {
			t.Fatalf("expected no Error log on ErrNotFound, got %v", logger.errors)
		}
		if len(logger.infos) == 0 {
			t.Fatalf("expected Info log on ErrNotFound")
		}
	})

	t.Run("wrapped_sameUserConnectionOwnerUnavailable_stage1_logs_Info_not_Warn_or_Error", func(t *testing.T) {
		logger := &recordingLogger{}
		wrappedErr := fmt.Errorf("sameUserConnectionOwnerUnavailable:5:stage:1: %w", process.ErrNotFound)
		searcher := &stubProcessSearcher{err: wrappedErr}
		r := &Router{
			logger:          logger,
			processSearcher: searcher,
		}
		meta := &adapter.InboundContext{
			Network:     N.NetworkUDP,
			Source:      M.SocksaddrFromNetIP(src),
			Destination: M.SocksaddrFromNetIP(dst),
		}
		r.searchProcessInfo(context.Background(), meta)
		if len(logger.warns) != 0 {
			t.Fatalf("expected no Warn log on wrapped ErrNotFound, got %v", logger.warns)
		}
		if len(logger.errors) != 0 {
			t.Fatalf("expected no Error log on wrapped ErrNotFound, got %v", logger.errors)
		}
		if len(logger.infos) == 0 {
			t.Fatalf("expected Info log on wrapped ErrNotFound")
		}
	})
}

func TestIsLocalSourceIncludesTunIPv4AndMappedIPv6(t *testing.T) {
	tunIP := netip.MustParseAddr("198.18.0.1")
	mappedTunIP := netip.MustParseAddr("::ffff:198.18.0.1")
	nonLocalIP := netip.MustParseAddr("1.1.1.1")

	r := &Router{
		platformInterface: &stubPlatformWithAddrs{addrs: []netip.Addr{tunIP}},
		network:           &stubNetworkManager{finder: &stubInterfaceFinder{}},
	}
	if !r.isLocalSource(tunIP) {
		t.Fatalf("expected isLocalSource(%s) to be true", tunIP)
	}
	if !r.isLocalSource(mappedTunIP) {
		t.Fatalf("expected isLocalSource(%s) to be true via unmapping", mappedTunIP)
	}
	if r.isLocalSource(nonLocalIP) {
		t.Fatalf("expected isLocalSource(%s) to be false", nonLocalIP)
	}
}

type recordingDNSRouter struct {
	stubDNSRouter
	mu              sync.Mutex
	lastProcessInfo *adapter.ConnectionOwner
	exchangeCount   int
}

func (d *recordingDNSRouter) ExchangeAsync(ctx context.Context, message *mDNS.Msg, _ adapter.DNSQueryOptions, callback func(response *mDNS.Msg, err error)) {
	d.mu.Lock()
	d.exchangeCount++
	if meta := adapter.ContextFrom(ctx); meta != nil {
		d.lastProcessInfo = meta.ProcessInfo
	}
	d.mu.Unlock()
	reply := new(mDNS.Msg)
	reply.SetReply(message)
	callback(reply, nil)
}

type nopPacketWriter struct {
	mu      sync.Mutex
	written int
}

func (w *nopPacketWriter) WritePacket(buffer *buf.Buffer, _ M.Socksaddr) error {
	buffer.Release()
	w.mu.Lock()
	w.written++
	w.mu.Unlock()
	return nil
}

type stubDynamicRuleSet struct {
	adapter.RuleSet
	mu        sync.Mutex
	name      string
	metadata  adapter.RuleSetMetadata
	callbacks list.List[adapter.RuleSetUpdateCallback]
}

func (s *stubDynamicRuleSet) Name() string { return s.name }
func (s *stubDynamicRuleSet) StartContext(context.Context, *adapter.HTTPStartContext) error {
	return nil
}
func (s *stubDynamicRuleSet) Metadata() adapter.RuleSetMetadata {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.metadata
}
func (s *stubDynamicRuleSet) RegisterCallback(cb adapter.RuleSetUpdateCallback) *list.Element[adapter.RuleSetUpdateCallback] {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.callbacks.PushBack(cb)
}
func (s *stubDynamicRuleSet) UnregisterCallback(el *list.Element[adapter.RuleSetUpdateCallback]) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.callbacks.Remove(el)
}
func (s *stubDynamicRuleSet) Close() error { return nil }
func (s *stubDynamicRuleSet) updateMetadata(meta adapter.RuleSetMetadata) {
	s.mu.Lock()
	s.metadata = meta
	cbs := s.callbacks.Array()
	s.mu.Unlock()
	for _, cb := range cbs {
		cb(s)
	}
}

type stubNetworkManagerWithInit struct {
	stubNetworkManager
}

func (n *stubNetworkManagerWithInit) Initialize([]adapter.RuleSet) {}

type stubNonFlowOutbound struct {
	adapter.Outbound
	tag string
}

func (o *stubNonFlowOutbound) Type() string         { return C.TypeSOCKS }
func (o *stubNonFlowOutbound) Tag() string          { return o.tag }
func (o *stubNonFlowOutbound) Network() []string    { return []string{N.NetworkTCP, N.NetworkUDP} }
func (o *stubNonFlowOutbound) Dependencies() []string { return nil }

func makeTestDNSQueryPayload(t *testing.T) []byte {
	t.Helper()
	msg := new(mDNS.Msg)
	msg.SetQuestion("example.com.", mDNS.TypeA)
	payload, err := msg.Pack()
	if err != nil {
		t.Fatalf("pack DNS query: %v", err)
	}
	return payload
}

func TestHijackDNSPacketSkipsProcessSearchWithoutDNSProcessRules(t *testing.T) {
	payload := makeTestDNSQueryPayload(t)
	meta := adapter.InboundContext{
		Inbound:     "tun-in",
		InboundType: C.TypeTun,
		Network:     N.NetworkUDP,
		Source:      M.ParseSocksaddrHostPort("127.0.0.1", 55000),
		Destination: M.ParseSocksaddrHostPort("127.0.0.1", 53),
	}

	t.Run("find_process_true_without_dns_process_rule_skips_searcher", func(t *testing.T) {
		dnsStub := &recordingDNSRouter{}
		searcher := &stubProcessSearcher{
			owner: &adapter.ConnectionOwner{ProcessID: 214, ProcessPath: "/usr/sbin/mDNSResponder", UserId: 65},
		}
		ctx := service.ContextWith[adapter.DNSRouter](context.Background(), dnsStub)
		ctx = service.ContextWith[adapter.NetworkManager](ctx, &stubNetworkManagerWithInit{
			stubNetworkManager: stubNetworkManager{finder: &stubInterfaceFinder{}},
		})
		r := NewRouter(ctx, log.NewNOPFactory(), option.RouteOptions{FindProcess: true}, option.DNSOptions{})
		r.processSearcher = searcher

		if !r.NeedFindProcess() {
			t.Fatal("expected NeedFindProcess() == true when find_process is enabled")
		}
		if r.NeedFindDNSProcess() {
			t.Fatal("expected NeedFindDNSProcess() == false without DNS process rules")
		}

		writer := &nopPacketWriter{}
		r.HijackDNSPacket(context.Background(), payload, writer, meta)

		if _, called := searcher.last(); called {
			t.Fatalf("expected HijackDNSPacket NOT to call processSearcher without DNS process rules")
		}
		if dnsStub.exchangeCount != 1 || writer.written != 1 {
			t.Fatalf("expected DNS exchange and write to complete (exchange=%d written=%d)", dnsStub.exchangeCount, writer.written)
		}
	})

	t.Run("find_process_true_with_dns_process_rule_invokes_searcher", func(t *testing.T) {
		dnsStub := &recordingDNSRouter{}
		searcher := &stubProcessSearcher{
			owner: &adapter.ConnectionOwner{ProcessID: 5010, ProcessPath: "/usr/bin/dig", UserId: 501, UserName: "mac"},
		}
		ctx := service.ContextWith[adapter.DNSRouter](context.Background(), dnsStub)
		ctx = service.ContextWith[adapter.NetworkManager](ctx, &stubNetworkManagerWithInit{
			stubNetworkManager: stubNetworkManager{finder: &stubInterfaceFinder{}},
		})
		dnsOpts := option.DNSOptions{
			RawDNSOptions: option.RawDNSOptions{
				Rules: []option.DNSRule{
					{
						Type: C.RuleTypeDefault,
						DefaultOptions: option.DefaultDNSRule{
							RawDefaultDNSRule: option.RawDefaultDNSRule{
								ProcessName: badoption.Listable[string]{"dig"},
							},
						},
					},
				},
			},
		}
		r := NewRouter(ctx, log.NewNOPFactory(), option.RouteOptions{FindProcess: true}, dnsOpts)
		r.processSearcher = searcher

		if !r.NeedFindDNSProcess() {
			t.Fatal("expected NeedFindDNSProcess() == true when dns.rules contains process rule")
		}

		writer := &nopPacketWriter{}
		r.HijackDNSPacket(context.Background(), payload, writer, meta)

		if _, called := searcher.last(); !called {
			t.Fatalf("expected HijackDNSPacket to invoke processSearcher when DNS process rules exist")
		}
		if dnsStub.lastProcessInfo == nil || dnsStub.lastProcessInfo.ProcessID != 5010 {
			t.Fatalf("expected DNS ExchangeAsync to receive ProcessInfo PID 5010, got %+v", dnsStub.lastProcessInfo)
		}
	})

	t.Run("dns_rule_set_update_toggles_needFindDNSProcess", func(t *testing.T) {
		dnsStub := &recordingDNSRouter{}
		searcher := &stubProcessSearcher{
			owner: &adapter.ConnectionOwner{ProcessID: 6010, ProcessPath: "/usr/bin/curl", UserId: 501},
		}
		plat := &stubPlatformWithAddrs{
			stubPlatformInterface: stubPlatformInterface{enabled: true},
		}
		ctx := service.ContextWith[adapter.DNSRouter](context.Background(), dnsStub)
		ctx = service.ContextWith[adapter.NetworkManager](ctx, &stubNetworkManagerWithInit{
			stubNetworkManager: stubNetworkManager{finder: &stubInterfaceFinder{}},
		})
		ctx = service.ContextWith[adapter.PlatformInterface](ctx, plat)
		dnsOpts := option.DNSOptions{
			RawDNSOptions: option.RawDNSOptions{
				Rules: []option.DNSRule{
					{
						Type: C.RuleTypeDefault,
						DefaultOptions: option.DefaultDNSRule{
							RawDefaultDNSRule: option.RawDefaultDNSRule{
								RuleSet: badoption.Listable[string]{"dns-dynamic"},
							},
						},
					},
				},
			},
		}
		r := NewRouter(ctx, log.NewNOPFactory(), option.RouteOptions{FindProcess: true}, dnsOpts)
		rs := &stubDynamicRuleSet{
			name:     "dns-dynamic",
			metadata: adapter.RuleSetMetadata{ContainsProcessRule: false},
		}
		r.ruleSets = []adapter.RuleSet{rs}
		r.ruleSetMap["dns-dynamic"] = rs
		if err := r.Start(adapter.StartStateStart); err != nil {
			t.Fatalf("Router.Start failed: %v", err)
		}
		defer r.Close()
		r.processSearcher = searcher

		if r.NeedFindDNSProcess() {
			t.Fatal("expected NeedFindDNSProcess() == false before rule-set contains process rule")
		}
		r.HijackDNSPacket(context.Background(), payload, &nopPacketWriter{}, meta)
		if _, called := searcher.last(); called {
			t.Fatal("expected no process lookup before rule-set contains process rule")
		}

		// Rule-set updates to contain a process rule -> must enable DNS process lookup.
		rs.updateMetadata(adapter.RuleSetMetadata{ContainsProcessRule: true})
		if !r.NeedFindDNSProcess() {
			t.Fatal("expected NeedFindDNSProcess() == true after DNS rule-set update adds process rule")
		}
		r.HijackDNSPacket(context.Background(), payload, &nopPacketWriter{}, meta)
		if _, called := searcher.last(); !called {
			t.Fatal("expected process lookup after DNS rule-set update adds process rule")
		}

		// Rule-set updates back to no process rules -> disables DNS process lookup again.
		rs.updateMetadata(adapter.RuleSetMetadata{ContainsProcessRule: false})
		if r.NeedFindDNSProcess() {
			t.Fatal("expected NeedFindDNSProcess() == false after DNS rule-set removes process rule")
		}
	})
}

func TestPreMatchAvoidsDuplicateProcessSearchWithoutRouteProcessRules(t *testing.T) {
	nonFlow := &stubNonFlowOutbound{tag: "proxy-out"}
	outboundMgr := &stubOutboundManager{
		outbounds: map[string]adapter.Outbound{"proxy-out": nonFlow},
		def:       nonFlow,
	}
	searcher := &stubProcessSearcher{
		owner: &adapter.ConnectionOwner{ProcessID: 7777, ProcessPath: "/usr/bin/app", UserId: 501},
	}

	ctx := context.Background()
	ctx = service.ContextWith[adapter.OutboundManager](ctx, outboundMgr)
	ctx = service.ContextWith[adapter.DNSRouter](ctx, &stubDNSRouter{})
	ctx = service.ContextWith[adapter.DNSTransportManager](ctx, &stubDNSTransportManager{})
	ctx = service.ContextWith[adapter.NetworkManager](ctx, &stubNetworkManagerWithInit{
		stubNetworkManager: stubNetworkManager{finder: &stubInterfaceFinder{}},
	})

	// 1. Without route process rules, PreMatch returning PreMatchContinue must NOT invoke processSearcher.
	rNoRule := NewRouter(ctx, log.NewNOPFactory(), option.RouteOptions{FindProcess: true}, option.DNSOptions{})
	rNoRule.processSearcher = searcher
	res := rNoRule.PreMatch(adapter.InboundContext{
		Inbound:     "tun-in",
		InboundType: C.TypeTun,
		Network:     N.NetworkUDP,
		Source:      M.ParseSocksaddrHostPort("127.0.0.1", 51234),
		Destination: M.ParseSocksaddrHostPort("17.253.34.125", 123),
	}, nil)
	if res.Action != adapter.PreMatchContinue {
		t.Fatalf("expected PreMatchContinue for non-flow outbound, got %v", res.Action)
	}
	if _, called := searcher.last(); called {
		t.Fatal("expected PreMatch NOT to invoke processSearcher when no route process rules exist and result is PreMatchContinue")
	}

	// 2. With a route process rule, PreMatch MUST invoke processSearcher so the rule can match.
	ruleOpt := option.Rule{
		Type: C.RuleTypeDefault,
		DefaultOptions: option.DefaultRule{
			RawDefaultRule: option.RawDefaultRule{
				ProcessName: badoption.Listable[string]{"app"},
			},
			RuleAction: option.RuleAction{
				Action: C.RuleActionTypeReject,
				RejectOptions: option.RejectActionOptions{
					Method: C.RuleActionRejectMethodDefault,
				},
			},
		},
	}
	rWithRule := NewRouter(ctx, log.NewNOPFactory(), option.RouteOptions{
		FindProcess: true,
		Rules:       []option.Rule{ruleOpt},
	}, option.DNSOptions{})
	compiledRule, err := R.NewRule(ctx, rWithRule.logger, ruleOpt, false)
	if err != nil {
		t.Fatalf("R.NewRule: %v", err)
	}
	rWithRule.rules = []adapter.Rule{compiledRule}
	rWithRule.processSearcher = searcher

	res2 := rWithRule.PreMatch(adapter.InboundContext{
		Inbound:     "tun-in",
		InboundType: C.TypeTun,
		Network:     N.NetworkUDP,
		Source:      M.ParseSocksaddrHostPort("127.0.0.1", 51234),
		Destination: M.ParseSocksaddrHostPort("17.253.34.125", 123),
	}, nil)
	if res2.Action != adapter.PreMatchReject {
		t.Fatalf("expected PreMatchReject for matching process rule, got %v", res2.Action)
	}
	if _, called := searcher.last(); !called {
		t.Fatal("expected PreMatch to invoke processSearcher when route process rules exist")
	}
}
