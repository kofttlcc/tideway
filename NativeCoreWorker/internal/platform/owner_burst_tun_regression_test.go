//go:build darwin && cgo

package platform

import (
	"bufio"
	"context"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/checksum"
	gvisorheader "github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/link/channel"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/daemon"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-tun"
	singjson "github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/service"
	"golang.org/x/sys/unix"
)

func TestBreakMixedDeadline64SocketBurst(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("non-root euid required")
	}
	id := testPlatformIdentity()
	host, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	defer host.Close()

	const count = 64
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("Listen: %v", err)
	}
	defer ln.Close()
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			defer c.Close()
		}
	}()

	type sockPair struct {
		conn net.Conn
		req  *adapter.FindConnectionOwnerRequest
	}
	sockets := make([]sockPair, count)
	for i := 0; i < count; i++ {
		c, err := net.Dial("tcp4", ln.Addr().String())
		if err != nil {
			t.Fatalf("Dial %d: %v", i, err)
		}
		defer c.Close()
		la := c.LocalAddr().(*net.TCPAddr)
		ra := c.RemoteAddr().(*net.TCPAddr)
		sockets[i] = sockPair{
			conn: c,
			req: &adapter.FindConnectionOwnerRequest{
				IpProtocol:         syscall.IPPROTO_TCP,
				SourceAddress:      la.IP.String(),
				SourcePort:         int32(la.Port),
				DestinationAddress: ra.IP.String(),
				DestinationPort:    int32(ra.Port),
			},
		}
	}

	// Deterministic cold-cache race: 150µs tight-deadline caller initiates the sweep while 63 healthy 2s callers coalesce onto it.
	errs := make([]error, count)
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		ctx, cancel := context.WithTimeout(context.Background(), 150*time.Microsecond)
		defer cancel()
		_, err := host.Handle(ctx, Request{Identity: id, Method: FindConnectionOwner}, sockets[0].req)
		errs[0] = err
	}()
	time.Sleep(50 * time.Microsecond)
	for i := 1; i < count; i++ {
		i := i
		wg.Add(1)
		go func() {
			defer wg.Done()
			ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
			defer cancel()
			_, err := host.Handle(ctx, Request{Identity: id, Method: FindConnectionOwner}, sockets[i].req)
			errs[i] = err
		}()
	}
	wg.Wait()

	for i := 1; i < count; i++ {
		if errs[i] != nil {
			t.Fatalf("healthy caller %d poisoned by 150µs initiator (err[0]=%v): %v", i, errs[0], errs[i])
		}
	}
}

func TestDualStackNoBindAndV6OnlyRegression(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("non-root euid required")
	}
	id := testPlatformIdentity()
	host, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	defer host.Close()

	execPath, _ := os.Executable()
	if resolved, err := filepath.EvalSymlinks(execPath); err == nil {
		execPath = resolved
	}

	// 1. socket(AF_INET6, SOCK_DGRAM) IPV6_V6ONLY=0 WITHOUT explicit bind(), sendto(::ffff:127.0.0.1)
	fd1, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatalf("Socket 1: %v", err)
	}
	defer unix.Close(fd1)
	_ = unix.SetsockoptInt(fd1, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0)
	var v4mapped [16]byte
	copy(v4mapped[10:12], []byte{0xff, 0xff})
	copy(v4mapped[12:16], []byte{127, 0, 0, 1})
	if err := unix.Sendto(fd1, []byte("ping"), 0, &unix.SockaddrInet6{Port: 5353, Addr: v4mapped}); err != nil {
		t.Fatalf("Sendto v4mapped: %v", err)
	}
	sa1, err := unix.Getsockname(fd1)
	if err != nil {
		t.Fatalf("Getsockname 1: %v", err)
	}
	p1 := uint16(sa1.(*unix.SockaddrInet6).Port)

	for _, srcIP := range []string{"127.0.0.1", "198.18.0.1"} {
		owner, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
			IpProtocol:         syscall.IPPROTO_UDP,
			SourceAddress:      srcIP,
			SourcePort:         int32(p1),
			DestinationAddress: "8.8.8.8",
			DestinationPort:    53,
		})
		if err != nil {
			t.Fatalf("no-bind dual-stack UDP src=%s failed: %v", srcIP, err)
		}
		got := owner.(*adapter.ConnectionOwner)
		if !strings.Contains(got.ProcessPath, filepath.Base(execPath)) {
			t.Fatalf("unexpected process path for no-bind dual-stack UDP: %+v", got)
		}
	}

	// 2. socket(AF_INET6, SOCK_DGRAM) IPV6_V6ONLY=0 WITHOUT bind(), sendto(::1) then sendto(::ffff:127.0.0.1)
	fd2, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatalf("Socket 2: %v", err)
	}
	defer unix.Close(fd2)
	_ = unix.SetsockoptInt(fd2, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0)
	var loopback6 [16]byte
	loopback6[15] = 1
	_ = unix.Sendto(fd2, []byte("v6"), 0, &unix.SockaddrInet6{Port: 5353, Addr: loopback6})
	_ = unix.Sendto(fd2, []byte("v4"), 0, &unix.SockaddrInet6{Port: 5353, Addr: v4mapped})
	sa2, _ := unix.Getsockname(fd2)
	p2 := uint16(sa2.(*unix.SockaddrInet6).Port)
	if owner, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_UDP,
		SourceAddress:      "198.18.0.1",
		SourcePort:         int32(p2),
		DestinationAddress: "1.1.1.1",
		DestinationPort:    53,
	}); err != nil || owner == nil {
		t.Fatalf("no-bind v6-then-v4 dual-stack UDP failed: %v", err)
	}

	// 3. Connected AF_INET6 UDP to ::ffff:127.0.0.1
	fd3, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatalf("Socket 3: %v", err)
	}
	defer unix.Close(fd3)
	_ = unix.SetsockoptInt(fd3, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0)
	if err := unix.Connect(fd3, &unix.SockaddrInet6{Port: 5353, Addr: v4mapped}); err != nil {
		t.Fatalf("Connect v4mapped: %v", err)
	}
	sa3, _ := unix.Getsockname(fd3)
	p3 := uint16(sa3.(*unix.SockaddrInet6).Port)
	if owner, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_UDP,
		SourceAddress:      "127.0.0.1",
		SourcePort:         int32(p3),
		DestinationAddress: "127.0.0.1",
		DestinationPort:    5353,
	}); err != nil || owner == nil {
		t.Fatalf("connected v4-mapped AF_INET6 UDP failed: %v", err)
	}

	// 4. IPV6_V6ONLY=1 bind(::) MUST reject IPv4 and MUST match IPv6
	fd4, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatalf("Socket 4: %v", err)
	}
	defer unix.Close(fd4)
	if err := unix.SetsockoptInt(fd4, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 1); err != nil {
		t.Fatalf("IPV6_V6ONLY=1: %v", err)
	}
	if err := unix.Bind(fd4, &unix.SockaddrInet6{}); err != nil {
		t.Fatalf("Bind :: v6only=1: %v", err)
	}
	sa4, _ := unix.Getsockname(fd4)
	p4 := uint16(sa4.(*unix.SockaddrInet6).Port)
	if owner, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_UDP,
		SourceAddress:      "127.0.0.1",
		SourcePort:         int32(p4),
		DestinationAddress: "127.0.0.1",
		DestinationPort:    5353,
	}); err == nil {
		t.Fatalf("expected IPV6_V6ONLY=1 socket to reject IPv4 query, got %+v", owner)
	}
	if owner, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_UDP,
		SourceAddress:      "::1",
		SourcePort:         int32(p4),
		DestinationAddress: "::1",
		DestinationPort:    5353,
	}); err != nil || owner == nil {
		t.Fatalf("expected IPV6_V6ONLY=1 socket to match IPv6 query, got %v", err)
	}
}

func TestLiveUID501RunningAppSocketsReadOnly(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("non-root euid required")
	}
	uid := os.Getuid()
	out, err := exec.Command("lsof", "-n", "-P", "-i", "-F", "pcPTn", "-a", "-u", strconv.Itoa(uid)).Output()
	if err != nil && len(out) == 0 {
		t.Skipf("lsof unavailable or returned no sockets: %v", err)
	}

	type liveSocket struct {
		pid   int32
		proto int32
		src   netip.AddrPort
		dst   netip.AddrPort
	}
	var candidates []liveSocket
	var curPID int32
	var curProto int32
	scanner := bufio.NewScanner(strings.NewReader(string(out)))
	for scanner.Scan() {
		line := scanner.Text()
		if len(line) < 2 {
			continue
		}
		tag, val := line[0], line[1:]
		switch tag {
		case 'p':
			if p, err := strconv.Atoi(val); err == nil {
				curPID = int32(p)
			}
			curProto = 0
		case 'P':
			switch strings.ToUpper(val) {
			case "TCP":
				curProto = syscall.IPPROTO_TCP
			case "UDP":
				curProto = syscall.IPPROTO_UDP
			default:
				curProto = 0
			}
		case 'n':
			if curPID <= 0 || curPID == int32(os.Getpid()) || curProto == 0 {
				continue
			}
			arrow := strings.Index(val, "->")
			if arrow <= 0 {
				continue
			}
			sAP, err1 := netip.ParseAddrPort(val[:arrow])
			dAP, err2 := netip.ParseAddrPort(val[arrow+2:])
			if err1 == nil && err2 == nil {
				candidates = append(candidates, liveSocket{
					pid:   curPID,
					proto: curProto,
					src:   netip.AddrPortFrom(sAP.Addr().Unmap(), sAP.Port()),
					dst:   netip.AddrPortFrom(dAP.Addr().Unmap(), dAP.Port()),
				})
			}
		}
	}
	if len(candidates) == 0 {
		t.Skip("no established live same-UID sockets visible at this instant")
	}

	id := testPlatformIdentity()
	host, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	defer host.Close()

	matched := 0
	var details []string
	for i, c := range candidates {
		if i >= 12 {
			break
		}
		res, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
			IpProtocol:         c.proto,
			SourceAddress:      c.src.Addr().String(),
			SourcePort:         int32(c.src.Port()),
			DestinationAddress: c.dst.Addr().String(),
			DestinationPort:    int32(c.dst.Port()),
		})
		if err != nil {
			details = append(details, fmt.Sprintf("pid=%d %s->%s: err=%v (may have closed)", c.pid, c.src, c.dst, err))
			continue
		}
		owner := res.(*adapter.ConnectionOwner)
		if owner.ProcessPath == "" || owner.UserId != int32(uid) {
			t.Fatalf("incomplete owner on live socket pid=%d: %+v", c.pid, owner)
		}
		matched++
		details = append(details, fmt.Sprintf("pid=%d %s->%s => %s (uid=%d)", c.pid, c.src, c.dst, owner.ProcessPath, owner.UserId))
	}
	t.Logf("Live UID-%d socket probe matched=%d/%d:\n%s", uid, matched, len(candidates), strings.Join(details, "\n"))
	if matched == 0 {
		t.Fatalf("expected at least 1 live UID-%d socket to attribute cleanly, details:\n%s", uid, strings.Join(details, "\n"))
	}
}

func TestDarwinHostTCPSynSentLookup(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("non-root euid required")
	}
	id := testPlatformIdentity()
	host, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	defer host.Close()

	srvFD, err := unix.Socket(unix.AF_INET, unix.SOCK_STREAM, 0)
	if err != nil {
		t.Fatalf("Socket srv: %v", err)
	}
	defer unix.Close(srvFD)
	if err := unix.Bind(srvFD, &unix.SockaddrInet4{Addr: [4]byte{127, 0, 0, 1}}); err != nil {
		t.Fatalf("Bind srv: %v", err)
	}
	if err := unix.Listen(srvFD, 0); err != nil {
		t.Fatalf("Listen srv: %v", err)
	}
	srvSA, _ := unix.Getsockname(srvFD)
	dstPort := uint16(srvSA.(*unix.SockaddrInet4).Port)

	cliFD, err := unix.Socket(unix.AF_INET, unix.SOCK_STREAM, 0)
	if err != nil {
		t.Fatalf("Socket cli: %v", err)
	}
	defer unix.Close(cliFD)
	_ = unix.SetNonblock(cliFD, true)
	_ = unix.Connect(cliFD, &unix.SockaddrInet4{Port: int(dstPort), Addr: [4]byte{127, 0, 0, 1}})
	cliSA, _ := unix.Getsockname(cliFD)
	srcPort := uint16(cliSA.(*unix.SockaddrInet4).Port)

	owner, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_TCP,
		SourceAddress:      "127.0.0.1",
		SourcePort:         int32(srcPort),
		DestinationAddress: "127.0.0.1",
		DestinationPort:    int32(dstPort),
	})
	if err != nil || owner == nil {
		t.Fatalf("DarwinHost TSI_S_SYN_SENT lookup failed: owner=%+v err=%v", owner, err)
	}
}

func TestBurstWithNewChildProcessWarmCache(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("non-root euid required")
	}
	id := testPlatformIdentity()
	host, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	defer host.Close()

	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("Listen: %v", err)
	}
	defer ln.Close()
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			defer c.Close()
		}
	}()

	warmConn, err := net.Dial("tcp4", ln.Addr().String())
	if err != nil {
		t.Fatalf("Dial warm: %v", err)
	}
	defer warmConn.Close()
	warmReq := &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_TCP,
		SourceAddress:      warmConn.LocalAddr().(*net.TCPAddr).IP.String(),
		SourcePort:         int32(warmConn.LocalAddr().(*net.TCPAddr).Port),
		DestinationAddress: warmConn.RemoteAddr().(*net.TCPAddr).IP.String(),
		DestinationPort:    int32(warmConn.RemoteAddr().(*net.TCPAddr).Port),
	}
	if _, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, warmReq); err != nil {
		t.Fatalf("warm lookup: %v", err)
	}

	h, portStr, _ := net.SplitHostPort(ln.Addr().String())
	cmd := exec.Command("python3", "-c", fmt.Sprintf(
		"import socket, sys; s = socket.create_connection((%q, %s), timeout=5); print(s.getsockname()[1], flush=True); sys.stdin.read()",
		h, portStr))
	stdin, _ := cmd.StdinPipe()
	stdout, _ := cmd.StdoutPipe()
	if err := cmd.Start(); err != nil {
		t.Skipf("python3 child spawn unavailable: %v", err)
	}
	defer func() {
		_ = stdin.Close()
		_ = cmd.Wait()
	}()
	line, err := bufio.NewReader(stdout).ReadString('\n')
	if err != nil {
		t.Fatalf("read child port: %v", err)
	}
	cp, _ := strconv.Atoi(strings.TrimSpace(line))
	childReq := &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_TCP,
		SourceAddress:      "127.0.0.1",
		SourcePort:         int32(cp),
		DestinationAddress: h,
		DestinationPort:    int32(ln.Addr().(*net.TCPAddr).Port),
	}

	const count = 64
	errs := make([]error, count)
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		ctx, cancel := context.WithTimeout(context.Background(), 150*time.Microsecond)
		defer cancel()
		_, errs[0] = host.Handle(ctx, Request{Identity: id, Method: FindConnectionOwner}, childReq)
	}()
	time.Sleep(30 * time.Microsecond)
	for i := 1; i < count; i++ {
		i := i
		wg.Add(1)
		go func() {
			defer wg.Done()
			ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
			defer cancel()
			if i%2 == 0 {
				res, err := host.Handle(ctx, Request{Identity: id, Method: FindConnectionOwner}, childReq)
				if err == nil {
					owner := res.(*adapter.ConnectionOwner)
					if !strings.Contains(strings.ToLower(owner.ProcessPath), "python") {
						err = fmt.Errorf("unexpected child owner: %+v", owner)
					}
				}
				errs[i] = err
			} else {
				_, errs[i] = host.Handle(ctx, Request{Identity: id, Method: FindConnectionOwner}, warmReq)
			}
		}()
	}
	wg.Wait()
	for i := 1; i < count; i++ {
		if errs[i] != nil {
			t.Fatalf("warm-cache child burst caller %d failed: %v", i, errs[i])
		}
	}
}

type channelGVisorTun struct {
	ep   *channel.Endpoint
	mtu  uint32
	txCh chan []byte
}

func newChannelGVisorTun(mtu uint32) *channelGVisorTun {
	return &channelGVisorTun{
		ep:   channel.New(256, mtu, ""),
		mtu:  mtu,
		txCh: make(chan []byte, 256),
	}
}

func (t *channelGVisorTun) Read(p []byte) (int, error)           { return 0, io.EOF }
func (t *channelGVisorTun) Write(p []byte) (int, error)          { return len(p), nil }
func (t *channelGVisorTun) Name() (string, error)                { return "utun99", nil }
func (t *channelGVisorTun) Start() error                         { return nil }
func (t *channelGVisorTun) Close() error                         { t.ep.Close(); return nil }
func (t *channelGVisorTun) UpdateRouteOptions(tun.Options) error { return nil }
func (t *channelGVisorTun) WritePacket(pkt *stack.PacketBuffer) (int, error) {
	raw := flattenPacketBuffer(pkt)
	select {
	case t.txCh <- append([]byte(nil), raw...):
	default:
	}
	return len(raw), nil
}
func (t *channelGVisorTun) NewEndpoint() (stack.LinkEndpoint, stack.NICOptions, error) {
	return t.ep, stack.NICOptions{}, nil
}
func (t *channelGVisorTun) readOutbound(ctx context.Context) []byte {
	// Drain either ep.q (from gVisor WritePackets) or txCh (from Direct WritePacket).
	for {
		if pkt := t.ep.Read(); pkt != nil {
			raw := flattenPacketBuffer(pkt)
			pkt.DecRef()
			return raw
		}
		select {
		case raw := <-t.txCh:
			return raw
		case <-time.After(5 * time.Millisecond):
			if pkt := t.ep.Read(); pkt != nil {
				raw := flattenPacketBuffer(pkt)
				pkt.DecRef()
				return raw
			}
		case <-ctx.Done():
			return nil
		}
	}
}

type tunHookHost struct {
	*DarwinHost
	tunDev tun.Tun
}

func (h *tunHookHost) Handle(ctx context.Context, req Request, payload any) (any, error) {
	if req.Method == OpenInterface {
		return h.tunDev, nil
	}
	return h.DarwinHost.Handle(ctx, req, payload)
}

type boxTestLogWriter struct {
	t *testing.T
}

func (w *boxTestLogWriter) DisableColors() {}
func (w *boxTestLogWriter) WriteMessage(level log.Level, message string) {
	w.t.Logf("[sing-box:%d] %s", level, message)
}

func TestTUNInboundNonFlowOutboundFakeIPGlobalAndDualStackAttribution(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("non-root euid required")
	}

	execPath, _ := os.Executable()
	if resolved, err := filepath.EvalSymlinks(execPath); err == nil {
		execPath = resolved
	}

	// 1. Start real local TCP & UDP echo target servers + a minimal SOCKS5 TCP+UDP proxy server.
	// Note: sing-box "socks" outbound does NOT implement N.FlowOutbound, forcing RouteConnectionEx / RoutePacketConnectionEx!
	tcpEchoLn, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("tcpEchoLn: %v", err)
	}
	defer tcpEchoLn.Close()
	go func() {
		for {
			c, err := tcpEchoLn.Accept()
			if err != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				_, _ = io.Copy(conn, conn)
			}(c)
		}
	}()
	tcpEchoPort := uint16(tcpEchoLn.Addr().(*net.TCPAddr).Port)

	udpEchoConn, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("udpEchoConn: %v", err)
	}
	defer udpEchoConn.Close()
	go func() {
		buf := make([]byte, 2048)
		for {
			n, addr, err := udpEchoConn.ReadFrom(buf)
			if err != nil {
				return
			}
			_, _ = udpEchoConn.WriteTo(buf[:n], addr)
		}
	}()
	udpEchoPort := uint16(udpEchoConn.LocalAddr().(*net.UDPAddr).Port)

	socksLn, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("socksLn: %v", err)
	}
	defer socksLn.Close()
	socksPort := uint16(socksLn.Addr().(*net.TCPAddr).Port)

	// 2. Reserve free API port.
	apiProbeLn, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("apiProbeLn: %v", err)
	}
	apiPort := uint16(apiProbeLn.Addr().(*net.TCPAddr).Port)
	_ = apiProbeLn.Close()

	// 3. Create real unmodified DarwinHost wrapped ONLY to inject synthetic channelGVisorTun at OpenInterface.
	id := testPlatformIdentity()
	darwinHost, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	chanTun := newChannelGVisorTun(1500)
	hookHost := &tunHookHost{DarwinHost: darwinHost, tunDev: chanTun}
	plat, err := New(id, hookHost)
	if err != nil {
		t.Fatalf("platform.New: %v", err)
	}
	defer plat.Close(context.Background())

	// Pick a real host IPv4 address from unmodified DarwinHost.MyInterfaceAddress() so route.isLocalSource passes unmodified.
	var localIP netip.Addr
	for _, a := range plat.MyInterfaceAddress() {
		if a.Is4() && !a.IsLoopback() {
			localIP = a
			break
		}
	}
	if !localIP.IsValid() {
		for _, a := range plat.MyInterfaceAddress() {
			if a.Is4() {
				localIP = a
				break
			}
		}
	}
	if !localIP.IsValid() {
		t.Fatalf("no IPv4 host address from DarwinHost.MyInterfaceAddress()")
	}

	// Start local TCP sink on localIP:0 so tcpConn stays deterministically ESTABLISHED without external gateway RSTs,
	// and launch the SOCKS5 test server before starting sing-box so both UDP and TCP TUN flows can dial through it.
	tcpSinkLn, err := net.Listen("tcp4", net.JoinHostPort(localIP.String(), "0"))
	if err != nil {
		t.Fatalf("tcpSinkLn: %v", err)
	}
	defer tcpSinkLn.Close()
	var acceptedSinkConns []net.Conn
	var sinkMu sync.Mutex
	go func() {
		for {
			c, err := tcpSinkLn.Accept()
			if err != nil {
				return
			}
			sinkMu.Lock()
			acceptedSinkConns = append(acceptedSinkConns, c)
			sinkMu.Unlock()
		}
	}()
	defer func() {
		sinkMu.Lock()
		for _, c := range acceptedSinkConns {
			_ = c.Close()
		}
		sinkMu.Unlock()
	}()
	tcpSinkPort := uint16(tcpSinkLn.Addr().(*net.TCPAddr).Port)
	go serveTestSOCKS5(t, socksLn, tcpSinkPort, tcpEchoPort, udpEchoPort)

	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	ctx = include.Context(ctx)
	ctx = service.ContextWith[adapter.PlatformInterface](ctx, plat)

	cacheDBPath := filepath.Join(t.TempDir(), "cache.db")
	rawConfig := []byte(fmt.Sprintf(`{
		"log": { "level": "warn" },
		"experimental": {
			"cache_file": { "enabled": true, "path": %q, "store_fakeip": true },
			"clash_api": { "default_mode": "Global" }
		},
		"services": [
			{ "type": "api", "tag": "tideway-api", "listen": "127.0.0.1", "listen_port": %d }
		],
		"dns": {
			"servers": [
				{ "type": "local", "tag": "local-dns" },
				{ "type": "fakeip", "tag": "fakeip-dns", "inet4_range": "198.18.0.0/15" }
			],
			"rules": [
				{ "query_type": ["A"], "action": "route", "server": "fakeip-dns" }
			],
			"final": "local-dns"
		},
		"inbounds": [
			{ "type": "tun", "tag": "tun-in", "address": ["198.18.0.1/24"], "mtu": 1500, "stack": "gvisor", "auto_route": false }
		],
		"outbounds": [
			{ "type": "direct", "tag": "DIRECT" },
			{ "type": "socks", "tag": "1", "server": "127.0.0.1", "server_port": %d },
			{ "type": "selector", "tag": "Proxy", "outbounds": ["1", "DIRECT"], "default": "1" }
		],
		"route": {
			"find_process": true,
			"rules": [
				{ "action": "sniff" },
				{ "protocol": "dns", "action": "hijack-dns" },
				{ "clash_mode": "Global", "action": "route", "outbound": "Proxy" }
			],
			"final": "Proxy"
		}
	}`, cacheDBPath, apiPort, socksPort))

	cfg, err := singjson.UnmarshalExtendedContext[option.Options](ctx, rawConfig)
	if err != nil {
		t.Fatalf("UnmarshalExtendedContext: %v", err)
	}
	instance, err := box.New(box.Options{
		Context:           ctx,
		Options:           cfg,
		PlatformLogWriter: &boxTestLogWriter{t: t},
	})
	if err != nil {
		t.Fatalf("box.New: %v", err)
	}
	if err := instance.Start(); err != nil {
		t.Fatalf("instance.Start: %v", err)
	}
	defer instance.Close()

	// Subscribe to SubscribeConnections over real gRPC API service!
	grpcConn, err := daemon.NewRemoteClient(daemon.RemoteClientOptions{
		ServerURL: fmt.Sprintf("http://127.0.0.1:%d", apiPort),
	})
	if err != nil {
		t.Fatalf("NewRemoteClient: %v", err)
	}
	defer grpcConn.Close()
	apiClient := daemon.NewStartedServiceClient(grpcConn)
	stream, err := apiClient.SubscribeConnections(ctx, &daemon.SubscribeConnectionsRequest{Interval: int64(50 * time.Millisecond)})
	if err != nil {
		t.Fatalf("SubscribeConnections: %v", err)
	}

	var connMu sync.Mutex
	seenConns := map[string]*daemon.Connection{}
	go func() {
		for {
			evs, err := stream.Recv()
			if err != nil {
				return
			}
			connMu.Lock()
			if evs.Reset_ {
				clear(seenConns)
			}
			for _, ev := range evs.Events {
				if c := ev.GetConnection(); c != nil {
					seenConns[c.GetId()] = c
				}
			}
			connMu.Unlock()
		}
	}()

	// A. Create real dual-stack AF_INET6 (IPV6_V6ONLY=0) unconnected UDP socket owned by this test PID!
	udpFD, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatalf("Socket UDP6: %v", err)
	}
	defer unix.Close(udpFD)
	_ = unix.SetsockoptInt(udpFD, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0)
	if err := unix.Bind(udpFD, &unix.SockaddrInet6{}); err != nil {
		t.Fatalf("Bind UDP6 :: : %v", err)
	}
	udpSA, _ := unix.Getsockname(udpFD)
	udpSrcPort := uint16(udpSA.(*unix.SockaddrInet6).Port)

	// Wait briefly until gVisor attaches dispatcher to chanTun.ep.
	attachDeadline := time.Now().Add(2 * time.Second)
	for !chanTun.ep.IsAttached() && time.Now().Before(attachDeadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if !chanTun.ep.IsAttached() {
		t.Fatalf("channel endpoint was never attached by gVisor stack")
	}

	// 1) Inject DNS A query for domain 1 & domain 2 -> 8.8.8.8:53 to get FakeIP via hijack-dns.
	// Note: tun address 198.18.0.1/24 claims .2 as tun's default Inet4DNSAddress, while fakeip 198.18.0.0/15 starts at .2, so domain 2 gets .3.
	resolveFakeIP := func(domain string) [4]byte {
		dnsReq := buildMinimalDNSPacket(domain)
		dnsPkt := buildUDPPacketBuffer(localIP.As4(), [4]byte{8, 8, 8, 8}, udpSrcPort, 53, dnsReq)
		chanTun.ep.InjectInbound(gvisorheader.IPv4ProtocolNumber, dnsPkt)
		dnsPkt.DecRef()

		var resolved [4]byte
		deadline := time.Now().Add(4 * time.Second)
		for time.Now().Before(deadline) {
			rctx, rcancel := context.WithTimeout(ctx, 500*time.Millisecond)
			raw := chanTun.readOutbound(rctx)
			rcancel()
			if raw == nil {
				continue
			}
			if len(raw) >= gvisorheader.IPv4MinimumSize+gvisorheader.UDPMinimumSize && raw[9] == uint8(gvisorheader.UDPProtocolNumber) {
				ihl := int(raw[0]&0x0f) * 4
				srcP := binary.BigEndian.Uint16(raw[ihl : ihl+2])
				dstP := binary.BigEndian.Uint16(raw[ihl+2 : ihl+4])
				if srcP == 53 && dstP == udpSrcPort && len(raw) >= ihl+8+4 {
					copy(resolved[:], raw[len(raw)-4:])
					return resolved
				}
			}
		}
		return resolved
	}
	_ = resolveFakeIP("tun-nonflow-seed.example")
	fakeIP := resolveFakeIP("tun-nonflow-e2e.example")
	if fakeIP[0] != 198 || (fakeIP[1] != 18 && fakeIP[1] != 19) || fakeIP == [4]byte{198, 18, 0, 2} {
		t.Fatalf("expected non-colliding FakeIP from hijack-dns, got %v (localIP=%s)", fakeIP, localIP)
	}

	// 2) Inject dual-stack IPv4 UDP datagram -> FakeIP:udpEchoPort through SOCKS5 UDP ASSOCIATE!
	udpPayload := []byte("TUN_NONFLOW_UDP_DUALSTACK_OK")
	udpDataPkt := buildUDPPacketBuffer(localIP.As4(), fakeIP, udpSrcPort, udpEchoPort, udpPayload)
	chanTun.ep.InjectInbound(gvisorheader.IPv4ProtocolNumber, udpDataPkt)
	udpDataPkt.DecRef()

	var udpEchoed bool
	udpDeadline := time.Now().Add(4 * time.Second)
	for time.Now().Before(udpDeadline) {
		rctx, rcancel := context.WithTimeout(ctx, 500*time.Millisecond)
		raw := chanTun.readOutbound(rctx)
		rcancel()
		if raw == nil {
			continue
		}
		if len(raw) >= 28 && raw[9] == uint8(gvisorheader.UDPProtocolNumber) {
			ihl := int(raw[0]&0x0f) * 4
			if len(raw) > ihl+8 && strings.Contains(string(raw[ihl+8:]), string(udpPayload)) {
				udpEchoed = true
				break
			}
		}
	}
	if !udpEchoed {
		connMu.Lock()
		var dump []string
		for _, c := range seenConns {
			dump = append(dump, fmt.Sprintf("net=%s in=%s src=%s dest=%s rule=%s chain=%v proc=%+v",
				c.GetNetwork(), c.GetInboundType(), c.GetSource(), c.GetDestination(), c.GetRule(), c.GetChainList(), c.GetProcessInfo()))
		}
		connMu.Unlock()
		t.Fatalf("did not receive echoed UDP payload from SOCKS5 over TUN FakeIP=%v localIP=%s (seenConns=%v)", fakeIP, localIP, dump)
	}

	// B. Dial the deterministic local ESTABLISHED TCP socket owned by THIS test PID targeting localIP:tcpSinkPort.
	tcpConn, err := net.Dial("tcp4", tcpSinkLn.Addr().String())
	if err != nil {
		t.Fatalf("Dial tcpSink: %v", err)
	}
	defer tcpConn.Close()
	tcpSrcPort := uint16(tcpConn.LocalAddr().(*net.TCPAddr).Port)
	tcpDstIP := localIP.As4()

	// Perform minimal TCP SYN -> SYN-ACK -> ACK + PSH/ACK payload over channelTun!
	const cliSeq0 uint32 = 0x11223344
	synPkt := buildTCPPacketBuffer(localIP.As4(), tcpDstIP, tcpSrcPort, tcpSinkPort, cliSeq0, 0, gvisorheader.TCPFlagSyn, nil)
	chanTun.ep.InjectInbound(gvisorheader.IPv4ProtocolNumber, synPkt)
	synPkt.DecRef()

	var srvSeq uint32
	var gotSynAck, tcpEchoed bool
	tcpPayload := []byte("TUN_NONFLOW_TCP_OK")
	tcpDeadline := time.Now().Add(4 * time.Second)
	for time.Now().Before(tcpDeadline) && !tcpEchoed {
		rctx, rcancel := context.WithTimeout(ctx, 500*time.Millisecond)
		raw := chanTun.readOutbound(rctx)
		rcancel()
		if raw == nil {
			continue
		}
		if len(raw) < 40 || raw[9] != uint8(gvisorheader.TCPProtocolNumber) {
			continue
		}
		ihl := int(raw[0]&0x0f) * 4
		tcpHdr := gvisorheader.TCP(raw[ihl:])
		if tcpHdr.SourcePort() != tcpSinkPort || tcpHdr.DestinationPort() != tcpSrcPort {
			continue
		}
		flags := tcpHdr.Flags()
		if !gotSynAck && flags.Contains(gvisorheader.TCPFlagSyn|gvisorheader.TCPFlagAck) {
			gotSynAck = true
			srvSeq = tcpHdr.SequenceNumber()
			// ACK handshake + immediately send TCP payload
			ackPkt := buildTCPPacketBuffer(localIP.As4(), tcpDstIP, tcpSrcPort, tcpSinkPort, cliSeq0+1, srvSeq+1, gvisorheader.TCPFlagAck, nil)
			chanTun.ep.InjectInbound(gvisorheader.IPv4ProtocolNumber, ackPkt)
			ackPkt.DecRef()
			dataPkt := buildTCPPacketBuffer(localIP.As4(), tcpDstIP, tcpSrcPort, tcpSinkPort, cliSeq0+1, srvSeq+1, gvisorheader.TCPFlagAck|gvisorheader.TCPFlagPsh, tcpPayload)
			chanTun.ep.InjectInbound(gvisorheader.IPv4ProtocolNumber, dataPkt)
			dataPkt.DecRef()
		} else if gotSynAck {
			dataOff := int(tcpHdr.DataOffset())
			if len(raw) > ihl+dataOff && strings.Contains(string(raw[ihl+dataOff:]), string(tcpPayload)) {
				tcpEchoed = true
			}
		}
	}
	if !gotSynAck || !tcpEchoed {
		t.Fatalf("TCP over non-FlowOutbound TUN failed: synAck=%v echoed=%v", gotSynAck, tcpEchoed)
	}

	// Verify SubscribeConnections emitted non-empty ProcessInfo + Proxy chain + clash_mode=Global for BOTH TCP and UDP!
	var gotTCP, gotUDP bool
	subDeadline := time.Now().Add(4 * time.Second)
	for time.Now().Before(subDeadline) && (!gotTCP || !gotUDP) {
		connMu.Lock()
		for _, c := range seenConns {
			pi := c.GetProcessInfo()
			if pi == nil || pi.GetProcessPath() == "" {
				continue
			}
			if !strings.Contains(pi.GetProcessPath(), filepath.Base(execPath)) || pi.GetUserId() != int32(os.Getuid()) {
				continue
			}
			hasGlobal := strings.Contains(c.GetRule(), "clash_mode=Global")
			hasSocksChain := false
			for _, ch := range c.GetChainList() {
				if ch == "1" || ch == "Proxy" {
					hasSocksChain = true
				}
			}
			if !hasGlobal || !hasSocksChain || c.GetInboundType() != "tun" {
				continue
			}
			switch c.GetNetwork() {
			case "tcp":
				gotTCP = true
			case "udp":
				if c.GetDestination() != "8.8.8.8:53" {
					gotUDP = true
				}
			}
		}
		connMu.Unlock()
		if !gotTCP || !gotUDP {
			time.Sleep(50 * time.Millisecond)
		}
	}
	if !gotTCP || !gotUDP {
		connMu.Lock()
		var dump []string
		for _, c := range seenConns {
			dump = append(dump, fmt.Sprintf("net=%s in=%s dest=%s rule=%s chain=%v proc=%+v",
				c.GetNetwork(), c.GetInboundType(), c.GetDestination(), c.GetRule(), c.GetChainList(), c.GetProcessInfo()))
		}
		connMu.Unlock()
		t.Fatalf("expected SubscribeConnections TUN non-FlowOutbound attribution for both TCP (%v) and dual-stack UDP (%v); seen:\n%s",
			gotTCP, gotUDP, strings.Join(dump, "\n"))
	}
}

func serveTestSOCKS5(t *testing.T, ln net.Listener, tcpSinkPort uint16, tcpTargetPort uint16, udpTargetPort uint16) {
	for {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		go func(conn net.Conn) {
			defer conn.Close()
			buf := make([]byte, 512)
			n, err := conn.Read(buf)
			if err != nil || n < 3 || buf[0] != 5 {
				return
			}
			_, _ = conn.Write([]byte{5, 0})
			n, err = conn.Read(buf)
			if err != nil || n < 7 || buf[0] != 5 {
				return
			}
			cmd := buf[1]
			atyp := buf[3]
			var dstPort uint16
			switch atyp {
			case 1:
				dstPort = binary.BigEndian.Uint16(buf[8:10])
			case 3:
				dlen := int(buf[4])
				dstPort = binary.BigEndian.Uint16(buf[5+dlen : 7+dlen])
			case 4:
				if n < 22 {
					return
				}
				dstPort = binary.BigEndian.Uint16(buf[20:22])
			default:
				return
			}
			switch cmd {
			case 1: // CONNECT
				targetAddr := fmt.Sprintf("127.0.0.1:%d", dstPort)
				if dstPort == 0 || dstPort == tcpSinkPort {
					targetAddr = fmt.Sprintf("127.0.0.1:%d", tcpTargetPort)
				}
				up, err := net.DialTimeout("tcp4", targetAddr, 2*time.Second)
				if err != nil {
					_, _ = conn.Write([]byte{5, 5, 0, 1, 0, 0, 0, 0, 0, 0})
					return
				}
				defer up.Close()
				_, _ = conn.Write([]byte{5, 0, 0, 1, 127, 0, 0, 1, 0, 0})
				go func() { _, _ = io.Copy(up, conn); _ = up.Close() }()
				_, _ = io.Copy(conn, up)
			case 3: // UDP ASSOCIATE
				udpRelay, err := net.ListenPacket("udp4", "127.0.0.1:0")
				if err != nil {
					_, _ = conn.Write([]byte{5, 1, 0, 1, 0, 0, 0, 0, 0, 0})
					return
				}
				defer udpRelay.Close()
				rPort := uint16(udpRelay.LocalAddr().(*net.UDPAddr).Port)
				reply := []byte{5, 0, 0, 1, 127, 0, 0, 1, byte(rPort >> 8), byte(rPort)}
				_, _ = conn.Write(reply)
				go func() {
					pbuf := make([]byte, 4096)
					for {
						pn, peer, err := udpRelay.ReadFrom(pbuf)
						if err != nil {
							return
						}
						if pn < 8 {
							continue
						}
						var hdrLen int
						var tPort uint16
						switch pbuf[3] {
						case 1:
							if pn < 10 {
								continue
							}
							hdrLen = 10
							tPort = binary.BigEndian.Uint16(pbuf[8:10])
						case 3:
							dlen := int(pbuf[4])
							if pn < 7+dlen {
								continue
							}
							hdrLen = 7 + dlen
							tPort = binary.BigEndian.Uint16(pbuf[5+dlen : 7+dlen])
						case 4:
							if pn < 22 {
								continue
							}
							hdrLen = 22
							tPort = binary.BigEndian.Uint16(pbuf[20:22])
						default:
							continue
						}
						if tPort == 0 {
							tPort = udpTargetPort
						}
						upUDP, err := net.DialUDP("udp4", nil, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: int(tPort)})
						if err != nil {
							continue
						}
						_, _ = upUDP.Write(pbuf[hdrLen:pn])
						ebuf := make([]byte, 4096)
						_ = upUDP.SetReadDeadline(time.Now().Add(time.Second))
						en, err := upUDP.Read(ebuf)
						_ = upUDP.Close()
						if err == nil && en > 0 {
							resp := append([]byte(nil), pbuf[:hdrLen]...)
							resp = append(resp, ebuf[:en]...)
							_, _ = udpRelay.WriteTo(resp, peer)
						}
					}
				}()
				_, _ = io.Copy(io.Discard, conn)
			}
		}(c)
	}
}

func flattenPacketBuffer(pkt *stack.PacketBuffer) []byte {
	v := pkt.ToView()
	defer v.Release()
	return v.AsSlice()
}

func buildMinimalDNSPacket(domain string) []byte {
	var q []byte
	q = append(q, 0x12, 0x34, 0x01, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00)
	for _, label := range strings.Split(domain, ".") {
		q = append(q, byte(len(label)))
		q = append(q, label...)
	}
	q = append(q, 0x00, 0x00, 0x01, 0x00, 0x01)
	return q
}

func buildUDPPacketBuffer(src [4]byte, dst [4]byte, sport uint16, dport uint16, payload []byte) *stack.PacketBuffer {
	total := gvisorheader.IPv4MinimumSize + gvisorheader.UDPMinimumSize + len(payload)
	raw := make([]byte, total)
	ip := gvisorheader.IPv4(raw[:gvisorheader.IPv4MinimumSize])
	ip.Encode(&gvisorheader.IPv4Fields{
		TotalLength: uint16(total),
		TTL:         64,
		Protocol:    uint8(gvisorheader.UDPProtocolNumber),
		SrcAddr:     tcpip.AddrFrom4(src),
		DstAddr:     tcpip.AddrFrom4(dst),
	})
	ip.SetChecksum(^ip.CalculateChecksum())
	udp := gvisorheader.UDP(raw[gvisorheader.IPv4MinimumSize:])
	udp.Encode(&gvisorheader.UDPFields{
		SrcPort: sport,
		DstPort: dport,
		Length:  uint16(gvisorheader.UDPMinimumSize + len(payload)),
	})
	copy(raw[gvisorheader.IPv4MinimumSize+gvisorheader.UDPMinimumSize:], payload)
	xsum := gvisorheader.PseudoHeaderChecksum(gvisorheader.UDPProtocolNumber, tcpip.AddrFrom4(src), tcpip.AddrFrom4(dst), uint16(gvisorheader.UDPMinimumSize+len(payload)))
	xsum = checksum.Checksum(raw[gvisorheader.IPv4MinimumSize:], xsum)
	udp.SetChecksum(^xsum)
	return stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(raw)})
}

func buildTCPPacketBuffer(src [4]byte, dst [4]byte, sport uint16, dport uint16, seq uint32, ack uint32, flags gvisorheader.TCPFlags, payload []byte) *stack.PacketBuffer {
	total := gvisorheader.IPv4MinimumSize + gvisorheader.TCPMinimumSize + len(payload)
	raw := make([]byte, total)
	ip := gvisorheader.IPv4(raw[:gvisorheader.IPv4MinimumSize])
	ip.Encode(&gvisorheader.IPv4Fields{
		TotalLength: uint16(total),
		TTL:         64,
		Protocol:    uint8(gvisorheader.TCPProtocolNumber),
		SrcAddr:     tcpip.AddrFrom4(src),
		DstAddr:     tcpip.AddrFrom4(dst),
	})
	ip.SetChecksum(^ip.CalculateChecksum())
	tcpSeg := gvisorheader.TCP(raw[gvisorheader.IPv4MinimumSize:])
	tcpSeg.Encode(&gvisorheader.TCPFields{
		SrcPort:    sport,
		DstPort:    dport,
		SeqNum:     seq,
		AckNum:     ack,
		DataOffset: gvisorheader.TCPMinimumSize,
		Flags:      flags,
		WindowSize: 65535,
	})
	copy(raw[gvisorheader.IPv4MinimumSize+gvisorheader.TCPMinimumSize:], payload)
	xsum := gvisorheader.PseudoHeaderChecksum(gvisorheader.TCPProtocolNumber, tcpip.AddrFrom4(src), tcpip.AddrFrom4(dst), uint16(gvisorheader.TCPMinimumSize+len(payload)))
	xsum = checksum.Checksum(raw[gvisorheader.IPv4MinimumSize:], xsum)
	tcpSeg.SetChecksum(^xsum)
	return stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(raw)})
}

