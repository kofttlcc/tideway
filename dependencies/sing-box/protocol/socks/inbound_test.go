package socks_test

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
	"testing"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/process"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	boxsocks "github.com/sagernet/sing-box/protocol/socks"
	"github.com/sagernet/sing/common/auth"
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
	ch       chan capturedRoute
}

func newRecordingProcessRouter(t *testing.T) *recordingProcessRouter {
	t.Helper()
	searcher, err := process.NewSearcher(process.Config{
		Logger: log.NewNOPFactory().NewLogger("socks-process-test"),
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
	r.ch <- capturedRoute{isPacket: false, metadata: metadata, owner: owner, ownerErr: err}
	_ = conn.Close()
	if onClose != nil {
		onClose(nil)
	}
}

func (r *recordingProcessRouter) RoutePacketConnectionEx(ctx context.Context, conn N.PacketConn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	owner, err := r.lookup(ctx, metadata)
	r.ch <- capturedRoute{isPacket: true, metadata: metadata, owner: owner, ownerErr: err}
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

func assertResolvedSelf(t *testing.T, rec capturedRoute, wantTag, wantNet string, wantDstPort uint16, wantUser string) {
	t.Helper()
	if rec.metadata.Inbound != wantTag {
		t.Fatalf("expected Inbound=%q, got %q", wantTag, rec.metadata.Inbound)
	}
	if rec.metadata.InboundType != "socks" {
		t.Fatalf("expected InboundType=socks, got %q", rec.metadata.InboundType)
	}
	if rec.metadata.User != wantUser {
		t.Fatalf("expected User=%q, got %q", wantUser, rec.metadata.User)
	}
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

func socks5Connect(t *testing.T, addr string, user, pass string, destHost string, destIP net.IP, destPort uint16) net.Conn {
	t.Helper()
	c, err := net.Dial("tcp4", addr)
	if err != nil {
		t.Fatalf("dial %s: %v", addr, err)
	}
	if user == "" {
		if _, err := c.Write([]byte{0x05, 0x01, 0x00}); err != nil {
			t.Fatalf("socks5 greeting: %v", err)
		}
		var resp [2]byte
		if _, err := io.ReadFull(c, resp[:]); err != nil {
			t.Fatalf("socks5 greeting resp: %v", err)
		}
		if resp != [2]byte{0x05, 0x00} {
			t.Fatalf("unexpected socks5 no-auth resp: %v", resp)
		}
	} else {
		if _, err := c.Write([]byte{0x05, 0x01, 0x02}); err != nil {
			t.Fatalf("socks5 auth greeting: %v", err)
		}
		var resp [2]byte
		if _, err := io.ReadFull(c, resp[:]); err != nil {
			t.Fatalf("socks5 auth greeting resp: %v", err)
		}
		if resp != [2]byte{0x05, 0x02} {
			t.Fatalf("unexpected socks5 user/pass method resp: %v", resp)
		}
		authReq := make([]byte, 0, 3+len(user)+len(pass))
		authReq = append(authReq, 0x01, byte(len(user)))
		authReq = append(authReq, user...)
		authReq = append(authReq, byte(len(pass)))
		authReq = append(authReq, pass...)
		if _, err := c.Write(authReq); err != nil {
			t.Fatalf("socks5 user/pass auth: %v", err)
		}
		var authResp [2]byte
		if _, err := io.ReadFull(c, authResp[:]); err != nil {
			t.Fatalf("socks5 user/pass auth resp: %v", err)
		}
		if authResp != [2]byte{0x01, 0x00} {
			t.Fatalf("unexpected socks5 user/pass status: %v", authResp)
		}
	}

	var req []byte
	if destIP != nil {
		ip4 := destIP.To4()
		req = []byte{0x05, 0x01, 0x00, 0x01, ip4[0], ip4[1], ip4[2], ip4[3]}
	} else {
		req = make([]byte, 0, 7+len(destHost))
		req = append(req, 0x05, 0x01, 0x00, 0x03, byte(len(destHost)))
		req = append(req, destHost...)
	}
	req = binary.BigEndian.AppendUint16(req, destPort)
	if _, err := c.Write(req); err != nil {
		t.Fatalf("socks5 connect req: %v", err)
	}
	return c
}

func socks5UDPAssociate(t *testing.T, tcpAddr, user, pass string) {
	t.Helper()
	c, err := net.Dial("tcp4", tcpAddr)
	if err != nil {
		t.Fatalf("dial %s: %v", tcpAddr, err)
	}
	defer c.Close()

	if user == "" {
		if _, err := c.Write([]byte{0x05, 0x01, 0x00}); err != nil {
			t.Fatalf("socks5 greeting: %v", err)
		}
		var authResp [2]byte
		if _, err := io.ReadFull(c, authResp[:]); err != nil {
			t.Fatalf("socks5 auth resp: %v", err)
		}
	} else {
		if _, err := c.Write([]byte{0x05, 0x01, 0x02}); err != nil {
			t.Fatalf("socks5 auth greeting: %v", err)
		}
		var methodResp [2]byte
		if _, err := io.ReadFull(c, methodResp[:]); err != nil {
			t.Fatalf("socks5 method resp: %v", err)
		}
		authReq := make([]byte, 0, 3+len(user)+len(pass))
		authReq = append(authReq, 0x01, byte(len(user)))
		authReq = append(authReq, user...)
		authReq = append(authReq, byte(len(pass)))
		authReq = append(authReq, pass...)
		if _, err := c.Write(authReq); err != nil {
			t.Fatalf("socks5 auth req: %v", err)
		}
		var authResp [2]byte
		if _, err := io.ReadFull(c, authResp[:]); err != nil {
			t.Fatalf("socks5 auth resp: %v", err)
		}
		if authResp != [2]byte{0x01, 0x00} {
			t.Fatalf("socks5 auth failed: %v", authResp)
		}
	}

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

	pkt := []byte{0, 0, 0, 1, 8, 8, 8, 8, 0, 53, 'p', 'i', 'n', 'g'}
	if _, err := pc.Write(pkt); err != nil {
		t.Fatalf("write udp packet: %v", err)
	}
	time.Sleep(50 * time.Millisecond)
}

func TestSOCKSInboundProcessLookupAndAuth(t *testing.T) {
	ctx := context.Background()
	logger := log.NewNOPFactory().NewLogger("socks-inbound-test")
	listenIP := badoption.Addr(netip.MustParseAddr("127.0.0.1"))

	t.Run("SOCKS5_Domain_IP_SOCKS4_and_UDPAssociate", func(t *testing.T) {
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

		// 1. SOCKS5 domain CONNECT
		c1 := socks5Connect(t, addr, "", "", "example.com", nil, 443)
		assertResolvedSelf(t, waitRoute(t, router), "socks-in", N.NetworkTCP, port, "")
		_ = c1.Close()

		// 2. SOCKS5 IP literal CONNECT
		c2 := socks5Connect(t, addr, "", "", "", net.IPv4(93, 184, 216, 34), 443)
		rec2 := waitRoute(t, router)
		assertResolvedSelf(t, rec2, "socks-in", N.NetworkTCP, port, "")
		if rec2.metadata.Destination.String() != "93.184.216.34:443" {
			t.Fatalf("expected destination 93.184.216.34:443, got %v", rec2.metadata.Destination)
		}
		_ = c2.Close()

		// 3. SOCKS4 CONNECT
		c4, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial socks4: %v", err)
		}
		socks4Req := []byte{0x04, 0x01, 0x01, 0xbb, 93, 184, 216, 34, 0x00}
		if _, err := c4.Write(socks4Req); err != nil {
			t.Fatalf("socks4 req: %v", err)
		}
		assertResolvedSelf(t, waitRoute(t, router), "socks-in", N.NetworkTCP, port, "")
		_ = c4.Close()

		// 4. SOCKS5 UDP ASSOCIATE
		socks5UDPAssociate(t, addr, "", "")
		recUDP := waitRoute(t, router)
		if !recUDP.isPacket {
			t.Fatal("expected packet route for SOCKS5 UDP ASSOCIATE")
		}
		if !recUDP.metadata.OriginDestination.IsIP() {
			t.Fatalf("expected OriginDestination to be populated for UDP ASSOCIATE, got %v", recUDP.metadata.OriginDestination)
		}
		assertResolvedSelf(t, recUDP, "socks-in", N.NetworkUDP, 0, "")
	})

	t.Run("AuthenticatedSOCKS5RejectsBadAndResolvesValidUser", func(t *testing.T) {
		router := newRecordingProcessRouter(t)
		port := reserveTCPPort(t)
		in, err := boxsocks.NewInbound(ctx, router, logger, "socks-auth", option.SocksInboundOptions{
			ListenOptions: option.ListenOptions{
				Listen:     &listenIP,
				ListenPort: port,
				UDPTimeout: option.UDPTimeoutCompat(10 * time.Second),
			},
			Users: []auth.User{
				{Username: "bob", Password: "pw"},
			},
		})
		if err != nil {
			t.Fatalf("socks.NewInbound auth: %v", err)
		}
		if err := in.Start(adapter.StartStateStart); err != nil {
			t.Fatalf("socks.Start auth: %v", err)
		}
		defer in.Close()

		addr := net.JoinHostPort("127.0.0.1", itoa(port))

		// Wrong password must fail auth (0x01, non-zero) and never route
		cBad, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		_, _ = cBad.Write([]byte{0x05, 0x01, 0x02})
		var methodResp [2]byte
		if _, err := io.ReadFull(cBad, methodResp[:]); err != nil {
			t.Fatalf("method resp: %v", err)
		}
		_, _ = cBad.Write([]byte{0x01, 3, 'b', 'o', 'b', 3, 'b', 'a', 'd'})
		var authResp [2]byte
		if _, err := io.ReadFull(cBad, authResp[:]); err != nil {
			t.Fatalf("auth resp: %v", err)
		}
		if authResp[1] == 0x00 {
			t.Fatalf("expected auth failure for wrong password, got %v", authResp)
		}
		_ = cBad.Close()
		select {
		case unexpected := <-router.ch:
			t.Fatalf("unexpected routed connection after auth failure: %+v", unexpected)
		case <-time.After(50 * time.Millisecond):
		}

		// Valid auth on TCP CONNECT
		cGood := socks5Connect(t, addr, "bob", "pw", "example.org", nil, 443)
		assertResolvedSelf(t, waitRoute(t, router), "socks-auth", N.NetworkTCP, port, "bob")
		_ = cGood.Close()

		// Valid auth on UDP ASSOCIATE
		socks5UDPAssociate(t, addr, "bob", "pw")
		recUDP := waitRoute(t, router)
		if !recUDP.isPacket {
			t.Fatal("expected packet route for authenticated SOCKS5 UDP ASSOCIATE")
		}
		assertResolvedSelf(t, recUDP, "socks-auth", N.NetworkUDP, 0, "bob")
	})
}
