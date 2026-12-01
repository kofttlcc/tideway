package route

import (
	"context"
	"crypto/tls"
	"net"
	"net/netip"
	"strings"
	"testing"
	"time"

	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	R "github.com/sagernet/sing-box/route/rule"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

type rescueStubFakeIPStore struct {
	prefix netip.Prefix
	items  map[netip.Addr]string
}

func (s *rescueStubFakeIPStore) Start() error                            { return nil }
func (s *rescueStubFakeIPStore) Close() error                            { return nil }
func (s *rescueStubFakeIPStore) Contains(addr netip.Addr) bool           { return s.prefix.Contains(addr) }
func (s *rescueStubFakeIPStore) Create(string, bool) (netip.Addr, error) { return netip.Addr{}, nil }
func (s *rescueStubFakeIPStore) Reset() error                            { return nil }
func (s *rescueStubFakeIPStore) Lookup(addr netip.Addr) (string, bool)   { d, ok := s.items[addr]; return d, ok }

type rescueStubFakeIPTransport struct {
	adapter.DNSTransport
	store adapter.FakeIPStore
}

func (t *rescueStubFakeIPTransport) Store() adapter.FakeIPStore { return t.store }

type rescueStubDNSTransportManager struct {
	adapter.DNSTransportManager
	fakeIP adapter.FakeIPTransport
}

func (m *rescueStubDNSTransportManager) FakeIP() adapter.FakeIPTransport { return m.fakeIP }

type rescueStubSniffRule struct {
	action adapter.RuleAction
}

func (r *rescueStubSniffRule) Type() string                                           { return C.RuleTypeDefault }
func (r *rescueStubSniffRule) Start() error                                           { return nil }
func (r *rescueStubSniffRule) Close() error                                           { return nil }
func (r *rescueStubSniffRule) UpdateRuleSet(context.Context, string, logger.Logger) {}
func (r *rescueStubSniffRule) Match(*adapter.InboundContext) bool                     { return true }
func (r *rescueStubSniffRule) Action() adapter.RuleAction                             { return r.action }
func (r *rescueStubSniffRule) String() string                                         { return r.action.String() }

func newRescueStubRouter(sniffTimeout time.Duration) *Router {
	return &Router{
		ctx:    context.Background(),
		logger: log.NewNOPFactory().NewLogger("router-rescue-test"),
		dnsTransport: &rescueStubDNSTransportManager{
			fakeIP: &rescueStubFakeIPTransport{
				store: &rescueStubFakeIPStore{
					prefix: netip.MustParsePrefix("198.18.0.0/15"),
					items:  map[netip.Addr]string{},
				},
			},
		},
		rules: []adapter.Rule{
			&rescueStubSniffRule{
				action: &R.RuleActionSniff{
					Timeout:             sniffTimeout,
					OverrideDestination: false,
				},
			},
		},
	}
}

func captureTLSClientHello(t *testing.T, serverName string) []byte {
	t.Helper()
	c1, s1 := net.Pipe()
	handshakeDone := make(chan struct{})
	go func() {
		defer close(handshakeDone)
		_ = c1.SetDeadline(time.Now().Add(5 * time.Second))
		_ = tls.Client(c1, &tls.Config{
			ServerName:         serverName,
			InsecureSkipVerify: true,
		}).Handshake()
	}()

	_ = s1.SetReadDeadline(time.Now().Add(5 * time.Second))
	buf := make([]byte, 16384)
	n, err := s1.Read(buf)
	_ = c1.Close()
	_ = s1.Close()
	<-handshakeDone
	if err != nil {
		t.Fatalf("failed to capture TLS ClientHello: %v", err)
	}
	return append([]byte(nil), buf[:n]...)
}

func openPipeWithPayload(t *testing.T, payload []byte, writeTimeout time.Duration) net.Conn {
	t.Helper()
	c1, s1 := net.Pipe()
	writeDone := make(chan struct{})
	go func() {
		defer close(writeDone)
		defer c1.Close()
		_ = c1.SetWriteDeadline(time.Now().Add(writeTimeout))
		if _, err := c1.Write(payload); err != nil {
			t.Errorf("pipe write failed: %v", err)
		}
	}()
	t.Cleanup(func() {
		_ = c1.Close()
		_ = s1.Close()
		<-writeDone
	})
	return s1
}

func TestMatchRuleRescuesUnmappedFakeIPWhenSniffOverrideDestinationFalse(t *testing.T) {
	const sniffTimeout = 3 * time.Second
	helloBytes := captureTLSClientHello(t, "no-override-rescue.example.com")
	router := newRescueStubRouter(sniffTimeout)
	s1 := openPipeWithPayload(t, helloBytes, sniffTimeout)

	metadata := adapter.InboundContext{
		Network:     N.NetworkTCP,
		Destination: M.ParseSocksaddrHostPort("198.18.1.77", 443),
	}
	_, _, buffers, packetBuffers, fatalErr := router.matchRule(context.Background(), &metadata, s1, nil)
	if fatalErr != nil {
		t.Fatalf("expected SNI rescue to succeed even with OverrideDestination=false, got error: %v", fatalErr)
	}
	for _, b := range buffers {
		b.Release()
	}
	N.ReleaseMultiPacketBuffer(packetBuffers)

	if !metadata.FakeIP {
		t.Fatalf("expected metadata.FakeIP=true after SNI rescue")
	}
	if metadata.Destination.Fqdn != "no-override-rescue.example.com" || metadata.Destination.Port != 443 {
		t.Fatalf("expected Destination=no-override-rescue.example.com:443, got %v", metadata.Destination)
	}
	if metadata.OriginDestination.Addr != netip.MustParseAddr("198.18.1.77") {
		t.Fatalf("expected OriginDestination=198.18.1.77, got %v", metadata.OriginDestination)
	}
}

func TestMatchRuleRejectsUnmappedFakeIPWithoutDomainBeforeFinalOutbound(t *testing.T) {
	const sniffTimeout = 3 * time.Second
	router := newRescueStubRouter(sniffTimeout)
	s1 := openPipeWithPayload(t, []byte("OPAQUE_NON_DOMAIN_TRAFFIC"), sniffTimeout)

	metadata := adapter.InboundContext{
		Network:     N.NetworkTCP,
		Destination: M.ParseSocksaddrHostPort("198.18.1.88", 443),
	}
	_, _, buffers, packetBuffers, fatalErr := router.matchRule(context.Background(), &metadata, s1, nil)
	if fatalErr == nil || !strings.Contains(fatalErr.Error(), "missing fakeip record") {
		t.Fatalf("expected missing fakeip record error, got: %v", fatalErr)
	}
	if len(buffers) != 0 || len(packetBuffers) != 0 {
		t.Fatalf("expected matchRule to release sniff buffers on error")
	}
}
