package mixed_test

import (
	"bufio"
	"bytes"
	"context"
	"encoding/binary"
	"io"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/process"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	boxhttp "github.com/sagernet/sing-box/protocol/http"
	"github.com/sagernet/sing-box/protocol/mixed"
	boxsocks "github.com/sagernet/sing-box/protocol/socks"
	"github.com/sagernet/sing/common/json/badoption"
	N "github.com/sagernet/sing/common/network"
)

type capturedRoute struct {
	isPacket bool
	metadata adapter.InboundContext
	owner    *adapter.ConnectionOwner
	ownerErr error
}

type recordingProcessRouter struct {
	adapter.Router
	searcher process.Searcher
	mu       sync.Mutex
	routes   []capturedRoute
	ch       chan capturedRoute
}

func newRecordingProcessRouter(t *testing.T) *recordingProcessRouter {
	t.Helper()
	searcher, err := process.NewSearcher(process.Config{
		Logger: log.NewNOPFactory().NewLogger("process-test"),
	})
	if err != nil {
		t.Fatalf("process.NewSearcher: %v", err)
	}
	t.Cleanup(func() { _ = searcher.Close() })
	return &recordingProcessRouter{
		searcher: searcher,
		ch:       make(chan capturedRoute, 16),
	}
}

func (r *recordingProcessRouter) lookup(ctx context.Context, metadata adapter.InboundContext) (*adapter.ConnectionOwner, error) {
	if !metadata.ProcessLookupDestination.IsIP() || metadata.ProcessLookupNetwork == "" {
		return nil, process.ErrNotFound
	}
	return process.FindProcessInfo(
		r.searcher,
		ctx,
		metadata.ProcessLookupNetwork,
		metadata.Source.AddrPort(),
		metadata.ProcessLookupDestination.AddrPort(),
	)
}

func (r *recordingProcessRouter) RouteConnectionEx(ctx context.Context, conn net.Conn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	owner, err := r.lookup(ctx, metadata)
	rec := capturedRoute{isPacket: false, metadata: metadata, owner: owner, ownerErr: err}
	r.mu.Lock()
	r.routes = append(r.routes, rec)
	r.mu.Unlock()
	r.ch <- rec
	_ = conn.Close()
	if onClose != nil {
		onClose(nil)
	}
}

func (r *recordingProcessRouter) RoutePacketConnectionEx(ctx context.Context, conn N.PacketConn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	owner, err := r.lookup(ctx, metadata)
	rec := capturedRoute{isPacket: true, metadata: metadata, owner: owner, ownerErr: err}
	r.mu.Lock()
	r.routes = append(r.routes, rec)
	r.mu.Unlock()
	r.ch <- rec
	_ = conn.Close()
	if onClose != nil {
		onClose(nil)
	}
}

func reserveTCPPort(t *testing.T) uint16 {
	t.Helper()
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("reserveTCPPort: %v", err)
	}
	port := uint16(ln.Addr().(*net.TCPAddr).Port)
	_ = ln.Close()
	return port
}

func normalizedExe(t *testing.T) string {
	t.Helper()
	exe, err := os.Executable()
	if err != nil {
		t.Fatalf("os.Executable: %v", err)
	}
	if resolved, err := filepath.EvalSymlinks(exe); err == nil {
		return resolved
	}
	return exe
}

func assertResolvedSelf(t *testing.T, rec capturedRoute, wantNet string, wantDstPort uint16) {
	t.Helper()
	if rec.metadata.ProcessLookupNetwork != wantNet {
		t.Fatalf("expected ProcessLookupNetwork=%q, got %q", wantNet, rec.metadata.ProcessLookupNetwork)
	}
	if !rec.metadata.ProcessLookupDestination.IsIP() {
		t.Fatalf("expected IP ProcessLookupDestination, got %v", rec.metadata.ProcessLookupDestination)
	}
	if wantDstPort != 0 && rec.metadata.ProcessLookupDestination.Port != wantDstPort {
		t.Fatalf("expected ProcessLookupDestination port %d, got %d", wantDstPort, rec.metadata.ProcessLookupDestination.Port)
	}
	if rec.ownerErr != nil {
		t.Fatalf("expected process lookup to succeed, got error: %v", rec.ownerErr)
	}
	if rec.owner == nil || rec.owner.ProcessPath == "" {
		t.Fatalf("expected non-empty ConnectionOwner, got %+v", rec.owner)
	}
	gotPath := rec.owner.ProcessPath
	if resolved, err := filepath.EvalSymlinks(gotPath); err == nil {
		gotPath = resolved
	}
	wantPath := normalizedExe(t)
	if gotPath != wantPath {
		t.Fatalf("expected ProcessPath %q, got %q", wantPath, gotPath)
	}
}

func waitRoute(t *testing.T, r *recordingProcessRouter) capturedRoute {
	t.Helper()
	select {
	case rec := <-r.ch:
		return rec
	case <-time.After(5 * time.Second):
		t.Fatal("timed out waiting for routed connection")
		return capturedRoute{}
	}
}

func socks5Connect(t *testing.T, addr string) net.Conn {
	t.Helper()
	c, err := net.Dial("tcp4", addr)
	if err != nil {
		t.Fatalf("dial %s: %v", addr, err)
	}
	// Greeting: version 5, 1 method, no-auth (0)
	if _, err := c.Write([]byte{0x05, 0x01, 0x00}); err != nil {
		t.Fatalf("socks5 greeting: %v", err)
	}
	var resp [2]byte
	if _, err := io.ReadFull(c, resp[:]); err != nil {
		t.Fatalf("socks5 greeting resp: %v", err)
	}
	if resp != [2]byte{0x05, 0x00} {
		t.Fatalf("unexpected socks5 auth resp: %v", resp)
	}
	host := "example.com"
	req := make([]byte, 0, 7+len(host))
	req = append(req, 0x05, 0x01, 0x00, 0x03, byte(len(host)))
	req = append(req, host...)
	req = binary.BigEndian.AppendUint16(req, 443)
	if _, err := c.Write(req); err != nil {
		t.Fatalf("socks5 connect req: %v", err)
	}
	return c
}

func socks5UDPAssociate(t *testing.T, tcpAddr string) {
	t.Helper()
	c, err := net.Dial("tcp4", tcpAddr)
	if err != nil {
		t.Fatalf("dial %s: %v", tcpAddr, err)
	}
	defer c.Close()

	if _, err := c.Write([]byte{0x05, 0x01, 0x00}); err != nil {
		t.Fatalf("socks5 greeting: %v", err)
	}
	var authResp [2]byte
	if _, err := io.ReadFull(c, authResp[:]); err != nil {
		t.Fatalf("socks5 auth resp: %v", err)
	}
	// UDP ASSOCIATE 0.0.0.0:0
	if _, err := c.Write([]byte{0x05, 0x03, 0x00, 0x01, 0, 0, 0, 0, 0, 0}); err != nil {
		t.Fatalf("socks5 udp associate req: %v", err)
	}
	br := bufio.NewReader(c)
	hdr := make([]byte, 4)
	if _, err := io.ReadFull(br, hdr); err != nil {
		t.Fatalf("socks5 udp associate resp hdr: %v", err)
	}
	if hdr[1] != 0x00 {
		t.Fatalf("socks5 udp associate failed status=%d", hdr[1])
	}
	var udpIP net.IP
	switch hdr[3] {
	case 0x01:
		ip4 := make([]byte, 4)
		if _, err := io.ReadFull(br, ip4); err != nil {
			t.Fatalf("read ipv4: %v", err)
		}
		udpIP = net.IP(ip4)
	case 0x04:
		ip6 := make([]byte, 16)
		if _, err := io.ReadFull(br, ip6); err != nil {
			t.Fatalf("read ipv6: %v", err)
		}
		udpIP = net.IP(ip6)
	default:
		t.Fatalf("unexpected atyp %d", hdr[3])
	}
	var portBuf [2]byte
	if _, err := io.ReadFull(br, portBuf[:]); err != nil {
		t.Fatalf("read udp port: %v", err)
	}
	udpPort := int(binary.BigEndian.Uint16(portBuf[:]))

	pc, err := net.DialUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)}, &net.UDPAddr{IP: udpIP, Port: udpPort})
	if err != nil {
		t.Fatalf("DialUDP: %v", err)
	}
	defer pc.Close()

	// SOCKS5 UDP packet header: RSV(2)=0, FRAG=0, ATYP=1(IPv4), DST=8.8.8.8:53, payload="ping"
	pkt := []byte{0, 0, 0, 1, 8, 8, 8, 8, 0, 53, 'p', 'i', 'n', 'g'}
	if _, err := pc.Write(pkt); err != nil {
		t.Fatalf("write udp packet: %v", err)
	}
	// Keep c & pc alive until router callback receives the packet.
	time.Sleep(50 * time.Millisecond)
}

func TestProxyInboundsProcessLookupMixedHTTPAndSOCKS(t *testing.T) {
	ctx := context.Background()
	logger := log.NewNOPFactory().NewLogger("inbound-process-test")
	listenIP := badoption.Addr(netip.MustParseAddr("127.0.0.1"))

	t.Run("MixedInbound_HTTPConnect_PlainHTTP_Upgrade_SOCKS5Connect_UDPAssociate", func(t *testing.T) {
		router := newRecordingProcessRouter(t)
		port := reserveTCPPort(t)
		in, err := mixed.NewInbound(ctx, router, logger, "mixed-in", option.HTTPMixedInboundOptions{
			ListenOptions: option.ListenOptions{
				Listen:     &listenIP,
				ListenPort: port,
			},
		})
		if err != nil {
			t.Fatalf("mixed.NewInbound: %v", err)
		}
		if err := in.Start(adapter.StartStateStart); err != nil {
			t.Fatalf("mixed.Start: %v", err)
		}
		defer in.Close()

		addr := net.JoinHostPort("127.0.0.1", itoa(port))

		// 1. HTTP CONNECT (domain)
		c1, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		_, _ = io.WriteString(c1, "CONNECT example.com:443 HTTP/1.1\r\nHost: example.com:443\r\n\r\n")
		assertResolvedSelf(t, waitRoute(t, router), N.NetworkTCP, port)
		_ = c1.Close()

		// 2. Plain HTTP GET (pipe.Pipe() inside sing/protocol/http)
		c2, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		_, _ = io.WriteString(c2, "GET http://example.com/path HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n")
		assertResolvedSelf(t, waitRoute(t, router), N.NetworkTCP, port)
		_ = c2.Close()

		// 3. HTTP Connection: Upgrade (pipe.Pipe() inside sing/protocol/http)
		c3, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		_, _ = io.WriteString(c3, "GET http://example.com/ws HTTP/1.1\r\nHost: example.com\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n")
		assertResolvedSelf(t, waitRoute(t, router), N.NetworkTCP, port)
		_ = c3.Close()

		// 4. SOCKS5 CONNECT
		c4 := socks5Connect(t, addr)
		assertResolvedSelf(t, waitRoute(t, router), N.NetworkTCP, port)
		_ = c4.Close()

		// 5. SOCKS5 UDP ASSOCIATE
		socks5UDPAssociate(t, addr)
		rec5 := waitRoute(t, router)
		if !rec5.isPacket {
			t.Fatal("expected packet route for SOCKS5 UDP ASSOCIATE")
		}
		assertResolvedSelf(t, rec5, N.NetworkUDP, 0)
	})

	t.Run("HTTPInbound_PlainHTTP_and_CONNECT", func(t *testing.T) {
		router := newRecordingProcessRouter(t)
		port := reserveTCPPort(t)
		in, err := boxhttp.NewInbound(ctx, router, logger, "http-in", option.HTTPMixedInboundOptions{
			ListenOptions: option.ListenOptions{
				Listen:     &listenIP,
				ListenPort: port,
			},
		})
		if err != nil {
			t.Fatalf("http.NewInbound: %v", err)
		}
		if err := in.Start(adapter.StartStateStart); err != nil {
			t.Fatalf("http.Start: %v", err)
		}
		defer in.Close()

		addr := net.JoinHostPort("127.0.0.1", itoa(port))

		c1, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		_, _ = io.WriteString(c1, "GET http://example.org/test HTTP/1.1\r\nHost: example.org\r\n\r\n")
		assertResolvedSelf(t, waitRoute(t, router), N.NetworkTCP, port)
		_ = c1.Close()

		c2, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		_, _ = io.WriteString(c2, "CONNECT example.org:443 HTTP/1.1\r\nHost: example.org:443\r\n\r\n")
		assertResolvedSelf(t, waitRoute(t, router), N.NetworkTCP, port)
		_ = c2.Close()
	})

	t.Run("SOCKSInbound_CONNECT_and_UDPAssociate", func(t *testing.T) {
		router := newRecordingProcessRouter(t)
		port := reserveTCPPort(t)
		in, err := boxsocks.NewInbound(ctx, router, logger, "socks-in", option.SocksInboundOptions{
			ListenOptions: option.ListenOptions{
				Listen:     &listenIP,
				ListenPort: port,
			},
		})
		if err != nil {
			t.Fatalf("socks.NewInbound: %v", err)
		}
		if err := in.Start(adapter.StartStateStart); err != nil {
			t.Fatalf("socks.Start: %v", err)
		}
		defer in.Close()

		addr := net.JoinHostPort("127.0.0.1", itoa(port))

		c1 := socks5Connect(t, addr)
		assertResolvedSelf(t, waitRoute(t, router), N.NetworkTCP, port)
		_ = c1.Close()

		socks5UDPAssociate(t, addr)
		rec := waitRoute(t, router)
		if !rec.isPacket {
			t.Fatal("expected packet route for SOCKS5 UDP ASSOCIATE")
		}
		assertResolvedSelf(t, rec, N.NetworkUDP, 0)
	})
}

func itoa(v uint16) string {
	var buf [8]byte
	i := len(buf)
	n := int(v)
	if n == 0 {
		return "0"
	}
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	return string(bytes.Clone(buf[i:]))
}
