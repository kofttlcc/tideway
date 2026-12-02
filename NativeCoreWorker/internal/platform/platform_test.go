//go:build darwin && cgo

package platform

import (
	"bufio"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/process"
	"github.com/sagernet/sing-tun"
	"golang.org/x/sys/unix"
	"local.tideway/nativeworker/internal/parent"
)

func testPlatformIdentity() Identity {
	zeroDigest := hex.EncodeToString(make([]byte, sha256.Size))
	return Identity{
		Session:         NewToken(),
		Generation:      NewToken(),
		Instance:        NewToken(),
		Revision:        1,
		SourceDigest:    zeroDigest,
		EffectiveDigest: zeroDigest,
		PlatformObject:  NewToken(),
	}
}

func dupPipeWriteFD(t *testing.T) int {
	t.Helper()
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatalf("os.Pipe: %v", err)
	}
	defer r.Close()
	dupFD, err := unix.Dup(int(w.Fd()))
	_ = w.Close()
	if err != nil {
		t.Fatalf("unix.Dup: %v", err)
	}
	return dupFD
}

func TestEffectBrokerConcurrentOpenInterfaceAndCloseEffects(t *testing.T) {
	id := testPlatformIdentity()
	errRaw := errors.New("rawFallbackSentinel")

	// Sequential close-before-open verifies ErrClosed and single descriptor close.
	dupFD := dupPipeWriteFD(t)
	broker := &EffectBroker{
		Identity: id,
		tunOwner: &OwnedTUNFD{fd: dupFD},
		raw:      func(*tun.Options) (tun.Tun, error) { return nil, errRaw },
	}
	if err := broker.closeEffects(); err != nil {
		t.Fatalf("closeEffects returned unexpected error: %v", err)
	}
	if !broker.isClosed() {
		t.Fatalf("expected broker.isClosed() == true after closeEffects")
	}
	if owner, closed := broker.takeTUNOwner(); !closed || owner != nil {
		t.Fatalf("expected takeTUNOwner() == (nil, true) after closeEffects, got (%v, %v)", owner, closed)
	}
	if _, err := unix.FcntlInt(uintptr(dupFD), unix.F_GETFD, 0); err == nil {
		_ = unix.Close(dupFD)
		t.Fatalf("expected closeEffects to close owned descriptor %d", dupFD)
	}
	if _, err := broker.Handle(context.Background(), Request{Identity: id, Method: OpenInterface}, InterfaceRequest{Options: &tun.Options{}}); !errors.Is(err, ErrClosed) {
		t.Fatalf("expected ErrClosed after closeEffects for OpenInterface, got: %v", err)
	}
	if _, err := broker.Handle(context.Background(), Request{Identity: id, Method: ClearDNSCache}, nil); !errors.Is(err, ErrClosed) {
		t.Fatalf("expected ErrClosed after closeEffects for ClearDNSCache, got: %v", err)
	}

	// Concurrent Handle(OpenInterface) + closeEffects under -race.
	for iter := 0; iter < 64; iter++ {
		fd := dupPipeWriteFD(t)
		b := &EffectBroker{
			Identity: id,
			tunOwner: &OwnedTUNFD{fd: fd},
			raw:      func(*tun.Options) (tun.Tun, error) { return nil, errRaw },
		}

		start := make(chan struct{})
		var wg sync.WaitGroup
		var handleErrs [2]error
		var closeErr error

		for i := 0; i < 2; i++ {
			wg.Add(1)
			go func(idx int) {
				defer wg.Done()
				<-start
				_, handleErrs[idx] = b.Handle(
					context.Background(),
					Request{Identity: id, Method: OpenInterface},
					InterfaceRequest{Options: &tun.Options{}},
				)
			}(i)
		}

		wg.Add(1)
		go func() {
			defer wg.Done()
			<-start
			closeErr = b.closeEffects()
		}()

		close(start)
		wg.Wait()

		if closeErr != nil {
			t.Fatalf("iter %d: closeEffects error: %v", iter, closeErr)
		}
		for idx, err := range handleErrs {
			if err == nil {
				t.Fatalf("iter %d goroutine %d: expected non-nil error for non-utun/closed broker", iter, idx)
			}
		}
		if !b.isClosed() {
			t.Fatalf("iter %d: expected broker closed after closeEffects", iter)
		}
		if _, err := unix.FcntlInt(uintptr(fd), unix.F_GETFD, 0); err == nil {
			_ = unix.Close(fd)
			t.Fatalf("iter %d: descriptor %d leaked open after concurrent closeEffects/OpenInterface", iter, fd)
		}
		if _, err := b.Handle(context.Background(), Request{Identity: id, Method: OpenInterface}, InterfaceRequest{Options: &tun.Options{}}); !errors.Is(err, ErrClosed) {
			t.Fatalf("iter %d: expected ErrClosed post-close, got: %v", iter, err)
		}
	}
}

func TestOwnerPrincipalValidateMatrix(t *testing.T) {
	tests := []struct {
		name      string
		principal OwnerPrincipal
		euid      int
		wantErr   bool
	}{
		{name: "unverified", principal: OwnerPrincipal{uid: 501, verified: false, rootAuthorized: true}, euid: 0, wantErr: true},
		{name: "zero_uid", principal: OwnerPrincipal{uid: 0, verified: true, rootAuthorized: true}, euid: 0, wantErr: true},
		{name: "root_euid_without_rootAuthorized", principal: OwnerPrincipal{uid: 501, verified: true, rootAuthorized: false}, euid: 0, wantErr: true},
		{name: "root_euid_with_rootAuthorized", principal: OwnerPrincipal{uid: 501, verified: true, rootAuthorized: true}, euid: 0, wantErr: false},
		{name: "non_root_matching_uid", principal: OwnerPrincipal{uid: 501, verified: true, rootAuthorized: false}, euid: 501, wantErr: false},
		{name: "non_root_mismatching_uid", principal: OwnerPrincipal{uid: 501, verified: true, rootAuthorized: true}, euid: 502, wantErr: true},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			err := tc.principal.validate(tc.euid)
			if tc.wantErr && err == nil {
				t.Fatalf("expected error for %+v with euid=%d", tc.principal, tc.euid)
			}
			if !tc.wantErr && err != nil {
				t.Fatalf("unexpected error for %+v with euid=%d: %v", tc.principal, tc.euid, err)
			}
		})
	}
}

func TestNewDarwinHostForSessionFailedProofRejectsFindConnectionOwner(t *testing.T) {
	id := testPlatformIdentity()
	unverified := parent.Proof{}
	host, err := NewDarwinHostForSession(id, &unverified, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession failed: %v", err)
	}
	defer host.Close()

	_, err = host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_TCP,
		SourceAddress:      "127.0.0.1",
		SourcePort:         12345,
		DestinationAddress: "127.0.0.1",
		DestinationPort:    80,
	})
	if err == nil || !strings.Contains(err.Error(), "kernelRequesterPrincipalAuthorizationRequired") {
		t.Fatalf("expected kernelRequesterPrincipalAuthorizationRequired, got %v", err)
	}
}

func TestDarwinHostFindConnectionOwnerLiveLoopbackAndErrors(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("live non-root loopback owner test requires non-root euid")
	}
	if os.Getuid() != os.Geteuid() {
		t.Skip("setuid execution unsupported for direct non-root owner lookup")
	}

	execPath, err := os.Executable()
	if err != nil {
		t.Fatalf("os.Executable: %v", err)
	}
	if resolved, err := filepath.EvalSymlinks(execPath); err == nil {
		execPath = resolved
	}

	id := testPlatformIdentity()
	host, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	defer host.Close()

	normalizePath := func(p string) string {
		if resolved, err := filepath.EvalSymlinks(p); err == nil {
			return resolved
		}
		return p
	}

	t.Run("LiveTCPLoopback", func(t *testing.T) {
		ln, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatalf("net.Listen: %v", err)
		}
		defer ln.Close()

		accepted := make(chan net.Conn, 1)
		go func() {
			c, acceptErr := ln.Accept()
			if acceptErr == nil {
				accepted <- c
			}
		}()

		client, err := net.Dial("tcp4", ln.Addr().String())
		if err != nil {
			t.Fatalf("net.Dial: %v", err)
		}
		defer client.Close()
		serverConn := <-accepted
		defer serverConn.Close()

		srcAddr := client.LocalAddr().(*net.TCPAddr)
		dstAddr := ln.Addr().(*net.TCPAddr)

		val, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
			IpProtocol:         syscall.IPPROTO_TCP,
			SourceAddress:      srcAddr.IP.String(),
			SourcePort:         int32(srcAddr.Port),
			DestinationAddress: dstAddr.IP.String(),
			DestinationPort:    int32(dstAddr.Port),
		})
		if err != nil {
			t.Fatalf("FindConnectionOwner(TCP) failed: %v", err)
		}
		owner, ok := val.(*adapter.ConnectionOwner)
		if !ok || owner == nil {
			t.Fatalf("expected *adapter.ConnectionOwner, got %#v", val)
		}
		if owner.ProcessID != uint32(os.Getpid()) {
			t.Fatalf("expected PID %d, got %d", os.Getpid(), owner.ProcessID)
		}
		if owner.UserId != int32(os.Geteuid()) {
			t.Fatalf("expected UID %d, got %d", os.Geteuid(), owner.UserId)
		}
		if normalizePath(owner.ProcessPath) != execPath {
			t.Fatalf("expected ProcessPath %q, got %q", execPath, owner.ProcessPath)
		}
		if len(host.OwnerProofs()) == 0 {
			t.Fatal("expected OwnerProofs() to be populated after successful lookup")
		}
	})

	t.Run("LiveConnectedUDPLoopback", func(t *testing.T) {
		pc, err := net.ListenPacket("udp4", "127.0.0.1:0")
		if err != nil {
			t.Fatalf("net.ListenPacket: %v", err)
		}
		defer pc.Close()

		dstAddr := pc.LocalAddr().(*net.UDPAddr)
		client, err := net.DialUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)}, dstAddr)
		if err != nil {
			t.Fatalf("net.DialUDP: %v", err)
		}
		defer client.Close()

		srcAddr := client.LocalAddr().(*net.UDPAddr)
		val, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
			IpProtocol:         syscall.IPPROTO_UDP,
			SourceAddress:      srcAddr.IP.String(),
			SourcePort:         int32(srcAddr.Port),
			DestinationAddress: dstAddr.IP.String(),
			DestinationPort:    int32(dstAddr.Port),
		})
		if err != nil {
			t.Fatalf("FindConnectionOwner(connected UDP) failed: %v", err)
		}
		owner := val.(*adapter.ConnectionOwner)
		if owner.ProcessID != uint32(os.Getpid()) || owner.UserId != int32(os.Geteuid()) || normalizePath(owner.ProcessPath) != execPath {
			t.Fatalf("unexpected connected UDP owner: %+v", owner)
		}
	})

	t.Run("LiveUnconnectedWildcardUDPSocket", func(t *testing.T) {
		pc, err := net.ListenPacket("udp4", "0.0.0.0:0")
		if err != nil {
			t.Fatalf("net.ListenPacket(0.0.0.0:0): %v", err)
		}
		defer pc.Close()

		localAddr := pc.LocalAddr().(*net.UDPAddr)
		val, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
			IpProtocol:         syscall.IPPROTO_UDP,
			SourceAddress:      "127.0.0.1",
			SourcePort:         int32(localAddr.Port),
			DestinationAddress: "127.0.0.1",
			DestinationPort:    5353,
		})
		if err != nil {
			t.Fatalf("FindConnectionOwner(unconnected 0.0.0.0 UDP) failed: %v", err)
		}
		owner := val.(*adapter.ConnectionOwner)
		if owner.ProcessID != uint32(os.Getpid()) || owner.UserId != int32(os.Geteuid()) || normalizePath(owner.ProcessPath) != execPath {
			t.Fatalf("unexpected unconnected UDP owner: %+v", owner)
		}
	})

	t.Run("NegativeErrorCases", func(t *testing.T) {
		// DestinationPort 0 -> EINVAL (22)
		_, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
			IpProtocol:         syscall.IPPROTO_TCP,
			SourceAddress:      "127.0.0.1",
			SourcePort:         12345,
			DestinationAddress: "127.0.0.1",
			DestinationPort:    0,
		})
		if err == nil || !strings.Contains(err.Error(), "sameUserConnectionOwnerUnavailable:22") {
			t.Fatalf("expected EINVAL (22) for DestinationPort=0, got %v", err)
		}

		// Unsupported protocol -> EINVAL (22)
		_, err = host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
			IpProtocol:         syscall.IPPROTO_ICMP,
			SourceAddress:      "127.0.0.1",
			SourcePort:         12345,
			DestinationAddress: "127.0.0.1",
			DestinationPort:    80,
		})
		if err == nil || !strings.Contains(err.Error(), "sameUserConnectionOwnerUnavailable:22") {
			t.Fatalf("expected EINVAL (22) for non-TCP/UDP protocol, got %v", err)
		}

		// Unmatched port -> unavailable
		_, err = host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
			IpProtocol:         syscall.IPPROTO_TCP,
			SourceAddress:      "127.0.0.1",
			SourcePort:         1,
			DestinationAddress: "127.0.0.1",
			DestinationPort:    2,
		})
		if err == nil || !strings.Contains(err.Error(), "sameUserConnectionOwnerUnavailable:") {
			t.Fatalf("expected sameUserConnectionOwnerUnavailable for unmatched tuple, got %v", err)
		}

		// Wrong payload type -> ErrUnknown
		_, err = host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, "invalid-payload")
		if !errors.Is(err, ErrUnknown) {
			t.Fatalf("expected ErrUnknown for invalid payload, got %v", err)
		}
	})
}

func TestDarwinHostFindConnectionOwnerUnderProcessAndFDChurn(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("live non-root loopback owner test requires non-root euid")
	}
	if os.Getuid() != os.Geteuid() {
		t.Skip("setuid execution unsupported for direct non-root owner lookup")
	}

	execPath, err := os.Executable()
	if err != nil {
		t.Fatalf("os.Executable: %v", err)
	}
	if resolved, err := filepath.EvalSymlinks(execPath); err == nil {
		execPath = resolved
	}
	normalizePath := func(p string) string {
		if resolved, err := filepath.EvalSymlinks(p); err == nil {
			return resolved
		}
		return p
	}

	id := testPlatformIdentity()
	host, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	defer host.Close()

	// Start unrelated same-UID child-process churn BEFORE opening target sockets
	// so the churner does not transiently duplicate target sockets across fork().
	churnProc := exec.Command("/bin/sh", "-c", "while :; do /usr/bin/true; done")
	if err := churnProc.Start(); err != nil {
		t.Fatalf("start churnProc: %v", err)
	}
	defer func() {
		if churnProc.Process != nil {
			_ = churnProc.Process.Kill()
		}
		_ = churnProc.Wait()
	}()

	// Persistent TCP loopback connection owned by this test process
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.Listen: %v", err)
	}
	defer ln.Close()

	accepted := make(chan net.Conn, 1)
	go func() {
		if c, acceptErr := ln.Accept(); acceptErr == nil {
			accepted <- c
		}
	}()
	tcpClient, err := net.Dial("tcp4", ln.Addr().String())
	if err != nil {
		t.Fatalf("net.Dial: %v", err)
	}
	defer tcpClient.Close()
	serverConn := <-accepted
	defer serverConn.Close()
	tcpSrc := tcpClient.LocalAddr().(*net.TCPAddr)
	tcpDst := ln.Addr().(*net.TCPAddr)

	// Persistent connected UDP socket owned by this test process
	udpServer, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.ListenPacket: %v", err)
	}
	defer udpServer.Close()
	udpDst := udpServer.LocalAddr().(*net.UDPAddr)
	udpClient, err := net.DialUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)}, udpDst)
	if err != nil {
		t.Fatalf("net.DialUDP: %v", err)
	}
	defer udpClient.Close()
	udpSrc := udpClient.LocalAddr().(*net.UDPAddr)

	// Start concurrent socket FD open/close churn
	var stop atomic.Bool
	var churnWG sync.WaitGroup

	churnWG.Add(1)
	go func() {
		defer churnWG.Done()
		for !stop.Load() {
			pc, pcErr := net.ListenPacket("udp4", "127.0.0.1:0")
			if pcErr == nil {
				_ = pc.Close()
			}
		}
	}()

	defer func() {
		stop.Store(true)
		churnWG.Wait()
	}()

	const trials = 30
	for i := 0; i < trials; i++ {
		req := &adapter.FindConnectionOwnerRequest{
			IpProtocol:         syscall.IPPROTO_TCP,
			SourceAddress:      tcpSrc.IP.String(),
			SourcePort:         int32(tcpSrc.Port),
			DestinationAddress: tcpDst.IP.String(),
			DestinationPort:    int32(tcpDst.Port),
		}
		if i%2 == 1 {
			req = &adapter.FindConnectionOwnerRequest{
				IpProtocol:         syscall.IPPROTO_UDP,
				SourceAddress:      udpSrc.IP.String(),
				SourcePort:         int32(udpSrc.Port),
				DestinationAddress: udpDst.IP.String(),
				DestinationPort:    int32(udpDst.Port),
			}
		}
		val, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, req)
		if err != nil {
			t.Fatalf("trial %d (proto=%d) FindConnectionOwner failed under churn: %v", i, req.IpProtocol, err)
		}
		owner, ok := val.(*adapter.ConnectionOwner)
		if !ok || owner == nil {
			t.Fatalf("trial %d: expected *adapter.ConnectionOwner, got %#v", i, val)
		}
		if owner.ProcessID != uint32(os.Getpid()) || owner.UserId != int32(os.Geteuid()) || normalizePath(owner.ProcessPath) != execPath {
			t.Fatalf("trial %d: unexpected owner %+v (want pid=%d uid=%d path=%q)", i, owner, os.Getpid(), os.Geteuid(), execPath)
		}
	}
}

func dialDualStackIPv6ToIPv4(t *testing.T, sockType int, dstIP [4]byte, dstPort int, connect bool) (fd int, localPort int) {
	t.Helper()
	fd, err := unix.Socket(unix.AF_INET6, sockType, 0)
	if err != nil {
		t.Fatalf("unix.Socket(AF_INET6, %d): %v", sockType, err)
	}
	if err := unix.SetsockoptInt(fd, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0); err != nil {
		_ = unix.Close(fd)
		t.Fatalf("IPV6_V6ONLY=0: %v", err)
	}
	if !connect {
		if err := unix.Bind(fd, &unix.SockaddrInet6{Port: 0}); err != nil {
			_ = unix.Close(fd)
			t.Fatalf("bind dual-stack UDP: %v", err)
		}
	} else {
		var mapped [16]byte
		mapped[10] = 0xff
		mapped[11] = 0xff
		copy(mapped[12:], dstIP[:])
		if err := unix.Connect(fd, &unix.SockaddrInet6{Addr: mapped, Port: dstPort}); err != nil {
			_ = unix.Close(fd)
			t.Fatalf("connect dual-stack ::ffff:127.0.0.1:%d: %v", dstPort, err)
		}
	}
	sa, err := unix.Getsockname(fd)
	if err != nil {
		_ = unix.Close(fd)
		t.Fatalf("getsockname: %v", err)
	}
	sa6 := sa.(*unix.SockaddrInet6)
	return fd, sa6.Port
}

func TestDarwinHostHelperChildSockets(t *testing.T) {
	if os.Getenv("TIDEWAY_TEST_CHILD_OWNER") != "1" {
		return
	}
	tcpPort, _ := strconv.Atoi(os.Getenv("TIDEWAY_TEST_TCP_PORT"))
	udpPort, _ := strconv.Atoi(os.Getenv("TIDEWAY_TEST_UDP_PORT"))
	ip4 := [4]byte{127, 0, 0, 1}

	tcpFD, tcpLPort := dialDualStackIPv6ToIPv4(t, unix.SOCK_STREAM, ip4, tcpPort, true)
	defer unix.Close(tcpFD)

	halfFD, halfLPort := dialDualStackIPv6ToIPv4(t, unix.SOCK_STREAM, ip4, tcpPort, true)
	defer unix.Close(halfFD)
	if err := unix.Shutdown(halfFD, unix.SHUT_WR); err != nil {
		t.Fatalf("shutdown SHUT_WR: %v", err)
	}

	udpConnFD, udpConnLPort := dialDualStackIPv6ToIPv4(t, unix.SOCK_DGRAM, ip4, udpPort, true)
	defer unix.Close(udpConnFD)

	udpUnconnFD, udpUnconnLPort := dialDualStackIPv6ToIPv4(t, unix.SOCK_DGRAM, ip4, udpPort, false)
	defer unix.Close(udpUnconnFD)

	fmt.Printf("READY %d %d %d %d %d\n", os.Getpid(), tcpLPort, halfLPort, udpConnLPort, udpUnconnLPort)
	_, _ = bufio.NewReader(os.Stdin).ReadByte()
}

func TestDarwinHostFindConnectionOwnerExternalDualStackHalfClosedAndListenReject(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("live non-root loopback owner test requires non-root euid")
	}
	if os.Getuid() != os.Geteuid() {
		t.Skip("setuid execution unsupported for direct non-root owner lookup")
	}

	execPath, err := os.Executable()
	if err != nil {
		t.Fatalf("os.Executable: %v", err)
	}
	if resolved, err := filepath.EvalSymlinks(execPath); err == nil {
		execPath = resolved
	}
	normalizePath := func(p string) string {
		if resolved, err := filepath.EvalSymlinks(p); err == nil {
			return resolved
		}
		return p
	}

	id := testPlatformIdentity()
	host, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	defer host.Close()

	tcpLn, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.Listen(tcp4): %v", err)
	}
	defer tcpLn.Close()
	tcpDstPort := tcpLn.Addr().(*net.TCPAddr).Port

	var acceptedMu sync.Mutex
	var accepted []net.Conn
	defer func() {
		acceptedMu.Lock()
		for _, c := range accepted {
			_ = c.Close()
		}
		acceptedMu.Unlock()
	}()
	go func() {
		for {
			c, acceptErr := tcpLn.Accept()
			if acceptErr != nil {
				return
			}
			acceptedMu.Lock()
			accepted = append(accepted, c)
			acceptedMu.Unlock()
		}
	}()

	udpSrv, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.ListenPacket(udp4): %v", err)
	}
	defer udpSrv.Close()
	udpDstPort := udpSrv.LocalAddr().(*net.UDPAddr).Port

	// Spawn an external child process that holds dual-stack AF_INET6 sockets communicating over IPv4.
	cmd := exec.Command(os.Args[0], "-test.run=^TestDarwinHostHelperChildSockets$")
	cmd.Env = append(os.Environ(),
		"TIDEWAY_TEST_CHILD_OWNER=1",
		fmt.Sprintf("TIDEWAY_TEST_TCP_PORT=%d", tcpDstPort),
		fmt.Sprintf("TIDEWAY_TEST_UDP_PORT=%d", udpDstPort),
	)
	stdinPipe, err := cmd.StdinPipe()
	if err != nil {
		t.Fatalf("StdinPipe: %v", err)
	}
	stdoutPipe, err := cmd.StdoutPipe()
	if err != nil {
		t.Fatalf("StdoutPipe: %v", err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatalf("cmd.Start: %v", err)
	}
	defer func() {
		_ = stdinPipe.Close()
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
	}()

	line, err := bufio.NewReader(stdoutPipe).ReadString('\n')
	if err != nil {
		t.Fatalf("read child ready line: %v", err)
	}
	var childPID, tcpLPort, halfLPort, udpConnLPort, udpUnconnLPort int
	if _, err := fmt.Sscanf(strings.TrimSpace(line), "READY %d %d %d %d %d", &childPID, &tcpLPort, &halfLPort, &udpConnLPort, &udpUnconnLPort); err != nil {
		t.Fatalf("parse child ready line %q: %v", line, err)
	}
	// Give Darwin TCP loopback FIN exchange a moment so half-closed socket enters FIN_WAIT_2/CLOSE_WAIT.
	time.Sleep(25 * time.Millisecond)

	cases := []struct {
		name string
		req  *adapter.FindConnectionOwnerRequest
	}{
		{
			name: "ExternalDualStackAF_INET6_TCP_over_IPv4",
			req: &adapter.FindConnectionOwnerRequest{
				IpProtocol: syscall.IPPROTO_TCP, SourceAddress: "127.0.0.1", SourcePort: int32(tcpLPort),
				DestinationAddress: "127.0.0.1", DestinationPort: int32(tcpDstPort),
			},
		},
		{
			name: "ExternalHalfClosed_FIN_WAIT_TCP",
			req: &adapter.FindConnectionOwnerRequest{
				IpProtocol: syscall.IPPROTO_TCP, SourceAddress: "127.0.0.1", SourcePort: int32(halfLPort),
				DestinationAddress: "127.0.0.1", DestinationPort: int32(tcpDstPort),
			},
		},
		{
			name: "ExternalDualStackAF_INET6_ConnectedUDP_over_IPv4",
			req: &adapter.FindConnectionOwnerRequest{
				IpProtocol: syscall.IPPROTO_UDP, SourceAddress: "127.0.0.1", SourcePort: int32(udpConnLPort),
				DestinationAddress: "127.0.0.1", DestinationPort: int32(udpDstPort),
			},
		},
		{
			name: "ExternalDualStackAF_INET6_UnconnectedUDP_over_IPv4",
			req: &adapter.FindConnectionOwnerRequest{
				IpProtocol: syscall.IPPROTO_UDP, SourceAddress: "127.0.0.1", SourcePort: int32(udpUnconnLPort),
				DestinationAddress: "127.0.0.1", DestinationPort: int32(udpDstPort),
			},
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			val, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, tc.req)
			if err != nil {
				t.Fatalf("FindConnectionOwner failed: %v", err)
			}
			owner := val.(*adapter.ConnectionOwner)
			if owner.ProcessID != uint32(childPID) || owner.UserId != int32(os.Geteuid()) || normalizePath(owner.ProcessPath) != execPath {
				t.Fatalf("expected child PID %d path %q, got %+v", childPID, execPath, owner)
			}
		})
	}

	// Listening socket (TSI_S_LISTEN) must remain rejected even after allowing SYN_SENT..FIN_WAIT_2.
	t.Run("RejectTSI_S_LISTEN", func(t *testing.T) {
		_, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
			IpProtocol: syscall.IPPROTO_TCP, SourceAddress: "127.0.0.1", SourcePort: int32(tcpDstPort),
			DestinationAddress: "127.0.0.1", DestinationPort: 65432,
		})
		if err == nil || !strings.Contains(err.Error(), "sameUserConnectionOwnerUnavailable:") {
			t.Fatalf("expected listening socket to be rejected, got err=%v", err)
		}
	})

	// Real Apple-signed external binary (/usr/bin/curl) TCP connection lookup.
	t.Run("RealExternalBinary_Curl", func(t *testing.T) {
		if _, err := os.Stat("/usr/bin/curl"); err != nil {
			t.Skip("/usr/bin/curl not present")
		}
		holdCh := make(chan struct{})
		defer close(holdCh)
		curlLn, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatalf("net.Listen: %v", err)
		}
		defer curlLn.Close()
		curlSrvPort := curlLn.Addr().(*net.TCPAddr).Port

		connReady := make(chan net.Conn, 1)
		go func() {
			c, err := curlLn.Accept()
			if err == nil {
				connReady <- c
				<-holdCh
				_ = c.Close()
			}
		}()

		curlCmd := exec.Command("/usr/bin/curl", "-s", "--max-time", "5", fmt.Sprintf("http://127.0.0.1:%d/probe", curlSrvPort))
		if err := curlCmd.Start(); err != nil {
			t.Fatalf("start curl: %v", err)
		}
		defer func() {
			_ = curlCmd.Process.Kill()
			_ = curlCmd.Wait()
		}()

		srvConn := <-connReady
		remoteAddr := srvConn.RemoteAddr().(*net.TCPAddr)
		val, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
			IpProtocol: syscall.IPPROTO_TCP, SourceAddress: remoteAddr.IP.String(), SourcePort: int32(remoteAddr.Port),
			DestinationAddress: "127.0.0.1", DestinationPort: int32(curlSrvPort),
		})
		if err != nil {
			t.Fatalf("FindConnectionOwner(/usr/bin/curl) failed: %v", err)
		}
		owner := val.(*adapter.ConnectionOwner)
		if owner.ProcessID != uint32(curlCmd.Process.Pid) || normalizePath(owner.ProcessPath) != "/usr/bin/curl" {
			t.Fatalf("expected /usr/bin/curl pid=%d, got %+v", curlCmd.Process.Pid, owner)
		}
	})
}

func TestDarwinHostFindConnectionOwnerIPv6SYN_SENTIPv4MappedHighFDsAndBurst(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("live non-root loopback owner test requires non-root euid")
	}
	if os.Getuid() != os.Geteuid() {
		t.Skip("setuid execution unsupported for direct non-root owner lookup")
	}

	execPath, err := os.Executable()
	if err != nil {
		t.Fatalf("os.Executable: %v", err)
	}
	if resolved, err := filepath.EvalSymlinks(execPath); err == nil {
		execPath = resolved
	}
	normalizePath := func(p string) string {
		if resolved, err := filepath.EvalSymlinks(p); err == nil {
			return resolved
		}
		return p
	}

	id := testPlatformIdentity()
	host, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	defer host.Close()

	// 1. Native IPv6 ::1 TCP + ::1 connected UDP + dual-stack :: unconnected UDP
	ln6, err := net.Listen("tcp6", "[::1]:0")
	if err != nil {
		t.Fatalf("net.Listen(tcp6): %v", err)
	}
	defer ln6.Close()
	acc6 := make(chan net.Conn, 1)
	go func() {
		if c, e := ln6.Accept(); e == nil {
			acc6 <- c
		}
	}()
	cli6, err := net.Dial("tcp6", ln6.Addr().String())
	if err != nil {
		t.Fatalf("net.Dial(tcp6): %v", err)
	}
	defer cli6.Close()
	srv6 := <-acc6
	defer srv6.Close()
	cli6Addr := cli6.LocalAddr().(*net.TCPAddr)
	ln6Addr := ln6.Addr().(*net.TCPAddr)

	val6, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_TCP,
		SourceAddress:      "::1",
		SourcePort:         int32(cli6Addr.Port),
		DestinationAddress: "::1",
		DestinationPort:    int32(ln6Addr.Port),
	})
	if err != nil {
		t.Fatalf("FindConnectionOwner(IPv6 TCP ::1) failed: %v", err)
	}
	if owner := val6.(*adapter.ConnectionOwner); owner.ProcessID != uint32(os.Getpid()) || normalizePath(owner.ProcessPath) != execPath {
		t.Fatalf("unexpected IPv6 TCP owner: %+v", owner)
	}

	udp6Srv, err := net.ListenPacket("udp6", "[::1]:0")
	if err != nil {
		t.Fatalf("net.ListenPacket(udp6): %v", err)
	}
	defer udp6Srv.Close()
	udp6Dst := udp6Srv.LocalAddr().(*net.UDPAddr)
	udp6Cli, err := net.DialUDP("udp6", &net.UDPAddr{IP: net.IPv6loopback}, udp6Dst)
	if err != nil {
		t.Fatalf("net.DialUDP(udp6): %v", err)
	}
	defer udp6Cli.Close()
	udp6Src := udp6Cli.LocalAddr().(*net.UDPAddr)

	valU6, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_UDP,
		SourceAddress:      "::1",
		SourcePort:         int32(udp6Src.Port),
		DestinationAddress: "::1",
		DestinationPort:    int32(udp6Dst.Port),
	})
	if err != nil {
		t.Fatalf("FindConnectionOwner(IPv6 connected UDP ::1) failed: %v", err)
	}
	if owner := valU6.(*adapter.ConnectionOwner); owner.ProcessID != uint32(os.Getpid()) {
		t.Fatalf("unexpected IPv6 connected UDP owner: %+v", owner)
	}

	udpDualFD, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatalf("unix.Socket(AF_INET6, DGRAM): %v", err)
	}
	defer unix.Close(udpDualFD)
	_ = unix.SetsockoptInt(udpDualFD, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0)
	if err := unix.Bind(udpDualFD, &unix.SockaddrInet6{Port: 0}); err != nil {
		t.Fatalf("unix.Bind(::): %v", err)
	}
	saDual, err := unix.Getsockname(udpDualFD)
	if err != nil {
		t.Fatalf("unix.Getsockname: %v", err)
	}
	udpDualPort := saDual.(*unix.SockaddrInet6).Port
	valDual6, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_UDP,
		SourceAddress:      "::1",
		SourcePort:         int32(udpDualPort),
		DestinationAddress: "::1",
		DestinationPort:    5353,
	})
	if err != nil {
		t.Fatalf("FindConnectionOwner(IPv6 unconnected dual-stack UDP) failed: %v", err)
	}
	if owner := valDual6.(*adapter.ConnectionOwner); owner.ProcessID != uint32(os.Getpid()) {
		t.Fatalf("unexpected IPv6 unconnected dual-stack UDP owner: %+v", owner)
	}

	// 2. Real TSI_S_SYN_SENT non-blocking TCP socket
	synSrvFD, err := unix.Socket(unix.AF_INET, unix.SOCK_STREAM, 0)
	if err != nil {
		t.Fatalf("unix.Socket(SYN_SENT srv): %v", err)
	}
	defer unix.Close(synSrvFD)
	if err := unix.Bind(synSrvFD, &unix.SockaddrInet4{Addr: [4]byte{127, 0, 0, 1}}); err != nil {
		t.Fatalf("unix.Bind(SYN_SENT srv): %v", err)
	}
	if err := unix.Listen(synSrvFD, 0); err != nil {
		t.Fatalf("unix.Listen(SYN_SENT srv): %v", err)
	}
	synSrvSA, err := unix.Getsockname(synSrvFD)
	if err != nil {
		t.Fatalf("unix.Getsockname(SYN_SENT srv): %v", err)
	}
	synDstPort := synSrvSA.(*unix.SockaddrInet4).Port

	synCliFD, err := unix.Socket(unix.AF_INET, unix.SOCK_STREAM, 0)
	if err != nil {
		t.Fatalf("unix.Socket(SYN_SENT cli): %v", err)
	}
	defer unix.Close(synCliFD)
	if err := unix.SetNonblock(synCliFD, true); err != nil {
		t.Fatalf("unix.SetNonblock: %v", err)
	}
	_ = unix.Connect(synCliFD, &unix.SockaddrInet4{Port: synDstPort, Addr: [4]byte{127, 0, 0, 1}})
	synCliSA, err := unix.Getsockname(synCliFD)
	if err != nil {
		t.Fatalf("unix.Getsockname(SYN_SENT cli): %v", err)
	}
	synSrcPort := synCliSA.(*unix.SockaddrInet4).Port
	valSYN, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_TCP,
		SourceAddress:      "127.0.0.1",
		SourcePort:         int32(synSrcPort),
		DestinationAddress: "127.0.0.1",
		DestinationPort:    int32(synDstPort),
	})
	if err != nil {
		t.Fatalf("FindConnectionOwner(TSI_S_SYN_SENT) failed: %v", err)
	}
	if owner := valSYN.(*adapter.ConnectionOwner); owner.ProcessID != uint32(os.Getpid()) {
		t.Fatalf("unexpected SYN_SENT owner: %+v", owner)
	}

	// 3. IPv4-mapped IPv6 address (::ffff:127.0.0.1) against live IPv4 socket
	ln4, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.Listen(tcp4): %v", err)
	}
	defer ln4.Close()
	acc4 := make(chan net.Conn, 1)
	go func() {
		if c, e := ln4.Accept(); e == nil {
			acc4 <- c
		}
	}()
	cli4, err := net.Dial("tcp4", ln4.Addr().String())
	if err != nil {
		t.Fatalf("net.Dial(tcp4): %v", err)
	}
	defer cli4.Close()
	srv4 := <-acc4
	defer srv4.Close()
	cli4Addr := cli4.LocalAddr().(*net.TCPAddr)
	ln4Addr := ln4.Addr().(*net.TCPAddr)

	valMapped, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_TCP,
		SourceAddress:      "::ffff:127.0.0.1",
		SourcePort:         int32(cli4Addr.Port),
		DestinationAddress: "::ffff:127.0.0.1",
		DestinationPort:    int32(ln4Addr.Port),
	})
	if err != nil {
		t.Fatalf("FindConnectionOwner(::ffff:127.0.0.1) failed: %v", err)
	}
	if owner := valMapped.(*adapter.ConnectionOwner); owner.ProcessID != uint32(os.Getpid()) {
		t.Fatalf("unexpected IPv4-mapped owner: %+v", owner)
	}

	// 4. Unrelated sibling process holding > 8300 FDs must NOT abort attribution
	hogCmd := exec.Command("python3", "-c",
		"import os, resource, sys\n"+
			"soft, hard = resource.getrlimit(resource.RLIMIT_NOFILE)\n"+
			"target = 10000 if (hard == resource.RLIM_INFINITY or hard >= 10000) else hard\n"+
			"resource.setrlimit(resource.RLIMIT_NOFILE, (target, hard))\n"+
			"fd = os.open('/dev/null', os.O_RDONLY)\n"+
			"kept = [os.dup(fd) for _ in range(8300)]\n"+
			"print('READY', len(kept), flush=True)\n"+
			"sys.stdin.read()\n")
	hogStdin, err := hogCmd.StdinPipe()
	if err != nil {
		t.Fatalf("hog StdinPipe: %v", err)
	}
	hogStdout, err := hogCmd.StdoutPipe()
	if err != nil {
		t.Fatalf("hog StdoutPipe: %v", err)
	}
	if err := hogCmd.Start(); err != nil {
		t.Fatalf("hog Start: %v", err)
	}
	defer func() {
		_ = hogStdin.Close()
		_ = hogCmd.Wait()
	}()
	readyLine, err := bufio.NewReader(hogStdout).ReadString('\n')
	if err != nil || !strings.HasPrefix(readyLine, "READY") {
		t.Fatalf("hog failed to open FDs: line=%q err=%v", readyLine, err)
	}

	valHighFD, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_TCP,
		SourceAddress:      "127.0.0.1",
		SourcePort:         int32(cli4Addr.Port),
		DestinationAddress: "127.0.0.1",
		DestinationPort:    int32(ln4Addr.Port),
	})
	if err != nil {
		t.Fatalf("FindConnectionOwner with >8300-FD sibling failed: %v", err)
	}
	if owner := valHighFD.(*adapter.ConnectionOwner); owner.ProcessID != uint32(os.Getpid()) {
		t.Fatalf("unexpected owner with >8300-FD sibling: %+v", owner)
	}

	// 5. Concurrent burst (24 simultaneous lookups) must serialize cleanly without budget exhaustion
	const burstN = 24
	burstErrs := make(chan error, burstN)
	var burstWG sync.WaitGroup
	for i := 0; i < burstN; i++ {
		burstWG.Add(1)
		go func() {
			defer burstWG.Done()
			v, berr := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
				IpProtocol:         syscall.IPPROTO_TCP,
				SourceAddress:      "127.0.0.1",
				SourcePort:         int32(cli4Addr.Port),
				DestinationAddress: "127.0.0.1",
				DestinationPort:    int32(ln4Addr.Port),
			})
			if berr != nil {
				burstErrs <- berr
				return
			}
			if v.(*adapter.ConnectionOwner).ProcessID != uint32(os.Getpid()) {
				burstErrs <- fmt.Errorf("wrong pid")
			}
		}()
	}
	burstWG.Wait()
	close(burstErrs)
	for berr := range burstErrs {
		t.Fatalf("concurrent burst FindConnectionOwner failed: %v", berr)
	}
}

const burstHelperEnv = "TIDEWAY_PLATFORM_BURST_HELPER"

func TestDarwinHostHelperBurstSockets(t *testing.T) {
	if os.Getenv(burstHelperEnv) != "1" {
		return
	}
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("Listen tcp4: %v", err)
	}
	defer ln.Close()
	go func() {
		for {
			c, e := ln.Accept()
			if e != nil {
				return
			}
			_ = c
		}
	}()
	srvPort := ln.Addr().(*net.TCPAddr).Port

	var lines []string
	var closers []func() error

	for i := 0; i < 8; i++ {
		c, err := net.Dial("tcp4", ln.Addr().String())
		if err != nil {
			t.Fatalf("Dial tcp4: %v", err)
		}
		closers = append(closers, c.Close)
		cliPort := c.LocalAddr().(*net.TCPAddr).Port
		lines = append(lines, fmt.Sprintf("tcp %d %d %d", os.Getpid(), cliPort, srvPort))
	}

	sink, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("ListenPacket udp4 sink: %v", err)
	}
	defer sink.Close()
	sinkPort := sink.LocalAddr().(*net.UDPAddr).Port

	for i := 0; i < 8; i++ {
		fd, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, unix.IPPROTO_UDP)
		if err != nil {
			t.Fatalf("Socket udp6: %v", err)
		}
		closers = append(closers, func() error { return unix.Close(fd) })
		if err := unix.SetsockoptInt(fd, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0); err != nil {
			t.Fatalf("IPV6_V6ONLY=0: %v", err)
		}
		if err := unix.Bind(fd, &unix.SockaddrInet6{}); err != nil {
			t.Fatalf("Bind(::): %v", err)
		}
		mapped := &unix.SockaddrInet6{
			Port: sinkPort,
			Addr: [16]byte{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 127, 0, 0, 1},
		}
		if err := unix.Sendto(fd, []byte("u"), 0, mapped); err != nil {
			t.Fatalf("Sendto(::ffff:127.0.0.1): %v", err)
		}
		sa, err := unix.Getsockname(fd)
		if err != nil {
			t.Fatalf("Getsockname: %v", err)
		}
		udpPort := sa.(*unix.SockaddrInet6).Port
		lines = append(lines, fmt.Sprintf("udp %d %d %d", os.Getpid(), udpPort, sinkPort))
	}
	defer func() {
		for _, fn := range closers {
			_ = fn()
		}
	}()

	for _, line := range lines {
		fmt.Println(line)
	}
	fmt.Println("READY")
	_, _ = bufio.NewReader(os.Stdin).ReadBytes(0)
}

func TestDarwinHostUnconnectedDualStackUDPAnd64SocketBurst(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("live non-root loopback owner test requires non-root euid")
	}
	if os.Getuid() != os.Geteuid() {
		t.Skip("setuid execution unsupported for direct non-root owner lookup")
	}

	id := testPlatformIdentity()
	host, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	defer func() { _ = host.Close() }()

	// 1. Unconnected dual-stack AF_INET6 (IPV6_V6ONLY=0) UDP socket after real sendto(::ffff:127.0.0.1).
	sink, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("ListenPacket sink: %v", err)
	}
	defer sink.Close()
	sinkPort := sink.LocalAddr().(*net.UDPAddr).Port

	dualFD, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, unix.IPPROTO_UDP)
	if err != nil {
		t.Fatalf("Socket dualFD: %v", err)
	}
	defer unix.Close(dualFD)
	if err := unix.SetsockoptInt(dualFD, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0); err != nil {
		t.Fatalf("setsockopt IPV6_V6ONLY=0: %v", err)
	}
	if err := unix.Bind(dualFD, &unix.SockaddrInet6{}); err != nil {
		t.Fatalf("Bind(::): %v", err)
	}
	if err := unix.Sendto(dualFD, []byte("hi"), 0, &unix.SockaddrInet6{
		Port: sinkPort,
		Addr: [16]byte{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 127, 0, 0, 1},
	}); err != nil {
		t.Fatalf("Sendto dual-stack: %v", err)
	}
	dualSA, err := unix.Getsockname(dualFD)
	if err != nil {
		t.Fatalf("Getsockname dualFD: %v", err)
	}
	dualPort := dualSA.(*unix.SockaddrInet6).Port

	for _, dst := range []struct {
		addr string
		port int
	}{
		{"127.0.0.1", sinkPort},
		{"198.18.0.1", 443},
	} {
		v, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
			IpProtocol:         syscall.IPPROTO_UDP,
			SourceAddress:      "127.0.0.1",
			SourcePort:         int32(dualPort),
			DestinationAddress: dst.addr,
			DestinationPort:    int32(dst.port),
		})
		if err != nil {
			t.Fatalf("dual-stack unconnected UDP lookup dst=%s:%d failed: %v", dst.addr, dst.port, err)
		}
		if owner := v.(*adapter.ConnectionOwner); owner.ProcessID != uint32(os.Getpid()) {
			t.Fatalf("dual-stack unexpected owner: %+v", owner)
		}
	}

	// 2. IPV6_V6ONLY=1 socket bound to [::]:port MUST remain isolated from IPv4 queries.
	v6OnlyFD, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, unix.IPPROTO_UDP)
	if err != nil {
		t.Fatalf("Socket v6OnlyFD: %v", err)
	}
	defer unix.Close(v6OnlyFD)
	if err := unix.SetsockoptInt(v6OnlyFD, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 1); err != nil {
		t.Fatalf("setsockopt IPV6_V6ONLY=1: %v", err)
	}
	if err := unix.Bind(v6OnlyFD, &unix.SockaddrInet6{}); err != nil {
		t.Fatalf("Bind(::) v6Only: %v", err)
	}
	v6OnlySA, err := unix.Getsockname(v6OnlyFD)
	if err != nil {
		t.Fatalf("Getsockname v6OnlyFD: %v", err)
	}
	v6OnlyPort := v6OnlySA.(*unix.SockaddrInet6).Port
	if _, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_UDP,
		SourceAddress:      "127.0.0.1",
		SourcePort:         int32(v6OnlyPort),
		DestinationAddress: "198.18.0.1",
		DestinationPort:    443,
	}); err == nil || !strings.Contains(err.Error(), "sameUserConnectionOwnerUnavailable") {
		t.Fatalf("IPV6_V6ONLY=1 socket should not match IPv4 query; got err=%v", err)
	}

	// 3. 64 concurrent queries across 4 child processes (32 TCP + 32 UDP) must all succeed.
	exe, err := os.Executable()
	if err != nil {
		t.Fatalf("os.Executable: %v", err)
	}
	type burstCase struct {
		proto   int32
		pid     uint32
		srcPort int32
		dstPort int32
	}
	var cases []burstCase
	for c := 0; c < 4; c++ {
		cmd := exec.Command(exe, "-test.run=^TestDarwinHostHelperBurstSockets$")
		cmd.Env = append(os.Environ(), burstHelperEnv+"=1")
		stdin, err := cmd.StdinPipe()
		if err != nil {
			t.Fatalf("StdinPipe: %v", err)
		}
		stdout, err := cmd.StdoutPipe()
		if err != nil {
			t.Fatalf("StdoutPipe: %v", err)
		}
		if err := cmd.Start(); err != nil {
			t.Fatalf("Start burst helper: %v", err)
		}
		defer func(in interface{ Close() error }, proc *exec.Cmd) {
			_ = in.Close()
			_ = proc.Wait()
		}(stdin, cmd)

		reader := bufio.NewReader(stdout)
		for {
			line, err := reader.ReadString('\n')
			if err != nil {
				t.Fatalf("read helper line: %v", err)
			}
			line = strings.TrimSpace(line)
			if line == "READY" {
				break
			}
			fields := strings.Fields(line)
			if len(fields) != 4 {
				continue
			}
			pidVal, _ := strconv.Atoi(fields[1])
			srcVal, _ := strconv.Atoi(fields[2])
			dstVal, _ := strconv.Atoi(fields[3])
			proto := int32(syscall.IPPROTO_TCP)
			if fields[0] == "udp" {
				proto = int32(syscall.IPPROTO_UDP)
			}
			cases = append(cases, burstCase{
				proto:   proto,
				pid:     uint32(pidVal),
				srcPort: int32(srcVal),
				dstPort: int32(dstVal),
			})
		}
	}
	if len(cases) != 64 {
		t.Fatalf("expected 64 burst sockets across 4 children, got %d", len(cases))
	}

	startGate := make(chan struct{})
	errCh := make(chan error, len(cases))
	var wg sync.WaitGroup
	for _, tc := range cases {
		wg.Add(1)
		go func(tc burstCase) {
			defer wg.Done()
			<-startGate
			v, qErr := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
				IpProtocol:         tc.proto,
				SourceAddress:      "127.0.0.1",
				SourcePort:         tc.srcPort,
				DestinationAddress: "127.0.0.1",
				DestinationPort:    tc.dstPort,
			})
			if qErr != nil {
				errCh <- fmt.Errorf("proto=%d pid=%d src=%d: %w", tc.proto, tc.pid, tc.srcPort, qErr)
				return
			}
			owner := v.(*adapter.ConnectionOwner)
			if owner.ProcessID != tc.pid {
				errCh <- fmt.Errorf("proto=%d src=%d expected pid=%d got=%d", tc.proto, tc.srcPort, tc.pid, owner.ProcessID)
			}
		}(tc)
	}
	close(startGate)
	wg.Wait()
	close(errCh)
	var errs []string
	for qErr := range errCh {
		errs = append(errs, qErr.Error())
	}
	if len(errs) > 0 {
		t.Fatalf("64-socket burst had %d failures (first: %s)", len(errs), errs[0])
	}
}

func TestDarwinHostFindConnectionOwnerErrNotFoundWrapping(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("live non-root owner lookup test requires non-root euid")
	}
	if os.Getuid() != os.Geteuid() {
		t.Skip("setuid execution unsupported for direct non-root owner lookup")
	}

	id := testPlatformIdentity()
	host := NewDarwinHost(id)
	defer host.Close()

	// Unmatched tuple (len(cands) == 0 after successful inventory) must keep
	// sameUserConnectionOwnerUnavailable:5:stage:1 and wrap process.ErrNotFound.
	_, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_UDP,
		SourceAddress:      "198.18.0.1",
		SourcePort:         1,
		DestinationAddress: "198.18.0.2",
		DestinationPort:    53,
	})
	if err == nil {
		t.Fatal("expected error for unmatched tuple, got nil")
	}
	if !strings.Contains(err.Error(), "sameUserConnectionOwnerUnavailable:5:stage:1") {
		t.Fatalf("expected sameUserConnectionOwnerUnavailable:5:stage:1 in error, got %v", err)
	}
	if !errors.Is(err, process.ErrNotFound) {
		t.Fatalf("expected unmatched tuple error to wrap process.ErrNotFound, got %v", err)
	}

	// Invalid parameter (DestinationPort: 0 -> EINVAL stage 0) must NOT wrap process.ErrNotFound.
	_, err = host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_TCP,
		SourceAddress:      "127.0.0.1",
		SourcePort:         12345,
		DestinationAddress: "127.0.0.1",
		DestinationPort:    0,
	})
	if err == nil {
		t.Fatal("expected EINVAL error for DestinationPort=0, got nil")
	}
	if !strings.Contains(err.Error(), "sameUserConnectionOwnerUnavailable:22:stage:0") {
		t.Fatalf("expected sameUserConnectionOwnerUnavailable:22:stage:0, got %v", err)
	}
	if errors.Is(err, process.ErrNotFound) {
		t.Fatalf("expected EINVAL error NOT to wrap process.ErrNotFound, got %v", err)
	}
}

func TestFindProcessDualPathAttributionFallback(t *testing.T) {
	id := testPlatformIdentity()
	host := NewDarwinHost(id)
	defer host.Close()

	if host.OwnerLookupMode() != OwnerLookupStrict {
		t.Fatalf("expected default OwnerLookupMode == OwnerLookupStrict, got %v", host.OwnerLookupMode())
	}
	host.SetOwnerLookupMode(OwnerLookupFastObservation)
	if host.OwnerLookupMode() != OwnerLookupFastObservation {
		t.Fatalf("expected OwnerLookupFastObservation after switch, got %v", host.OwnerLookupMode())
	}
	host.SetOwnerLookupMode(OwnerLookupStrict)
	if host.OwnerLookupMode() != OwnerLookupStrict {
		t.Fatalf("expected OwnerLookupStrict after restore, got %v", host.OwnerLookupMode())
	}

	// Verify bounded exec-path LRU capacity & lookup hit/eviction.
	lru := newDarwinExecPathLRU(256)
	for pid := int32(1); pid <= 300; pid++ {
		lru.put(pid, uint64(1000+pid), 0, uint32(pid), fmt.Sprintf("/usr/bin/app-%d", pid))
	}
	sec, _, ver, path, ok := lru.hint(300)
	if !ok || sec != 1300 || ver != 300 || path != "/usr/bin/app-300" {
		t.Fatalf("expected newest PID 300 in exec path LRU, got (%d, %d, %q, %v)", sec, ver, path, ok)
	}
	if _, _, _, _, oldOK := lru.hint(1); oldOK {
		t.Fatalf("expected oldest PID 1 to be evicted from 256-entry LRU")
	}

	if os.Geteuid() == 0 || os.Getuid() != os.Geteuid() {
		return
	}

	// Both fast observation and strict paths must return controlled process.ErrNotFound for unmatched tuples.
	unmatched := &adapter.FindConnectionOwnerRequest{
		IpProtocol:         syscall.IPPROTO_UDP,
		SourceAddress:      "198.18.0.1",
		SourcePort:         1,
		DestinationAddress: "198.18.0.2",
		DestinationPort:    53,
	}
	for _, mode := range []OwnerLookupMode{OwnerLookupFastObservation, OwnerLookupStrict} {
		host.SetOwnerLookupMode(mode)
		_, err := host.Handle(context.Background(), Request{Identity: id, Method: FindConnectionOwner}, unmatched)
		if !errors.Is(err, process.ErrNotFound) {
			t.Fatalf("mode %s: expected process.ErrNotFound for unmatched tuple, got %v", mode.String(), err)
		}
	}
}
