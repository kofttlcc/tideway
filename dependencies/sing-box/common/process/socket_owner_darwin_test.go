//go:build darwin && cgo

package process_test

import (
	"bufio"
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/sing-box/common/process"
	"github.com/sagernet/sing-box/log"
	N "github.com/sagernet/sing/common/network"
	"golang.org/x/sys/unix"
)

func TestDarwinFindProcessInfoUnderProcessAndFDChurn(t *testing.T) {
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

	searcher, err := process.NewSearcher(process.Config{
		Logger: log.NewNOPFactory().NewLogger("process-churn-test"),
	})
	if err != nil {
		t.Fatalf("process.NewSearcher: %v", err)
	}
	defer searcher.Close()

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

	// Live TCP loopback connection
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

	tcpSrc := netip.MustParseAddrPort(tcpClient.LocalAddr().String())
	tcpDst := netip.MustParseAddrPort(ln.Addr().String())

	// Live connected UDP socket
	udpServer, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.ListenPacket: %v", err)
	}
	defer udpServer.Close()
	udpDstAddr := udpServer.LocalAddr().(*net.UDPAddr)
	udpClient, err := net.DialUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)}, udpDstAddr)
	if err != nil {
		t.Fatalf("net.DialUDP: %v", err)
	}
	defer udpClient.Close()

	udpSrc := netip.MustParseAddrPort(udpClient.LocalAddr().String())
	udpDst := netip.MustParseAddrPort(udpDstAddr.String())

	// Concurrent socket FD churn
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
		network := N.NetworkTCP
		src, dst := tcpSrc, tcpDst
		if i%2 == 1 {
			network = N.NetworkUDP
			src, dst = udpSrc, udpDst
		}
		info, err := process.FindProcessInfo(searcher, context.Background(), network, src, dst)
		if err != nil {
			t.Fatalf("trial %d (%s) FindProcessInfo failed under churn: %v", i, network, err)
		}
		if info == nil || info.UserId != int32(os.Geteuid()) || normalizePath(info.ProcessPath) != execPath {
			t.Fatalf("trial %d (%s): unexpected ProcessInfo %+v (want uid=%d path=%q)", i, network, info, os.Geteuid(), execPath)
		}
	}
}

func TestDarwinDupSameProcessAllowedAndInheritedChildRejected(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("live non-root loopback owner test requires non-root euid")
	}
	if os.Getuid() != os.Geteuid() {
		t.Skip("setuid execution unsupported for direct non-root owner lookup")
	}

	searcher, err := process.NewSearcher(process.Config{
		Logger: log.NewNOPFactory().NewLogger("process-dup-test"),
	})
	if err != nil {
		t.Fatalf("process.NewSearcher: %v", err)
	}
	defer searcher.Close()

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
	tcpConn, err := net.Dial("tcp4", ln.Addr().String())
	if err != nil {
		t.Fatalf("net.Dial: %v", err)
	}
	defer tcpConn.Close()
	serverConn := <-accepted
	defer serverConn.Close()

	src := netip.MustParseAddrPort(tcpConn.LocalAddr().String())
	dst := netip.MustParseAddrPort(ln.Addr().String())

	// 1. Duplicate FD in the SAME process must still succeed.
	f, err := tcpConn.(*net.TCPConn).File()
	if err != nil {
		t.Fatalf("TCPConn.File: %v", err)
	}
	dupFD, err := unix.Dup(int(f.Fd()))
	if err != nil {
		_ = f.Close()
		t.Fatalf("unix.Dup: %v", err)
	}
	if info, err := process.FindProcessInfo(searcher, context.Background(), N.NetworkTCP, src, dst); err != nil || info == nil {
		_ = unix.Close(dupFD)
		_ = f.Close()
		t.Fatalf("expected same-process dup FD to succeed, got info=%v err=%v", info, err)
	}
	_ = unix.Close(dupFD)

	// 2. Socket inherited by a child process must be rejected as ambiguous (ErrNotFound).
	cmd := exec.Command("/bin/sleep", "2")
	cmd.ExtraFiles = []*os.File{f}
	if err := cmd.Start(); err != nil {
		_ = f.Close()
		t.Fatalf("cmd.Start: %v", err)
	}
	_ = f.Close()
	// Give child a brief moment to finish exec/remain alive
	time.Sleep(50 * time.Millisecond)

	if info, err := process.FindProcessInfo(searcher, context.Background(), N.NetworkTCP, src, dst); err == nil {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
		t.Fatalf("expected inherited child socket to be rejected as ambiguous, got info=%+v", info)
	}

	_ = cmd.Process.Kill()
	_ = cmd.Wait()

	// 3. Once the child exits, sole ownership is restored and lookup succeeds again.
	if info, err := process.FindProcessInfo(searcher, context.Background(), N.NetworkTCP, src, dst); err != nil || info == nil {
		t.Fatalf("expected sole ownership after child exit to succeed, got info=%v err=%v", info, err)
	}
}

func TestDarwinDualStackIPv6HalfClosedAndListenRejection(t *testing.T) {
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

	searcher, err := process.NewSearcher(process.Config{
		Logger: log.NewNOPFactory().NewLogger("process-dualstack-test"),
	})
	if err != nil {
		t.Fatalf("process.NewSearcher: %v", err)
	}
	defer searcher.Close()

	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.Listen: %v", err)
	}
	defer ln.Close()
	tcpDst := netip.MustParseAddrPort(ln.Addr().String())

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
			c, err := ln.Accept()
			if err != nil {
				return
			}
			acceptedMu.Lock()
			accepted = append(accepted, c)
			acceptedMu.Unlock()
		}
	}()

	openDualStack := func(sockType int, dport int, connect bool) (int, int) {
		fd, err := unix.Socket(unix.AF_INET6, sockType, 0)
		if err != nil {
			t.Fatalf("Socket: %v", err)
		}
		if err := unix.SetsockoptInt(fd, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0); err != nil {
			_ = unix.Close(fd)
			t.Fatalf("IPV6_V6ONLY=0: %v", err)
		}
		if connect {
			var mapped [16]byte
			mapped[10], mapped[11], mapped[12], mapped[15] = 0xff, 0xff, 127, 1
			if err := unix.Connect(fd, &unix.SockaddrInet6{Addr: mapped, Port: dport}); err != nil {
				_ = unix.Close(fd)
				t.Fatalf("Connect: %v", err)
			}
		} else {
			if err := unix.Bind(fd, &unix.SockaddrInet6{Port: 0}); err != nil {
				_ = unix.Close(fd)
				t.Fatalf("Bind: %v", err)
			}
		}
		sa, err := unix.Getsockname(fd)
		if err != nil {
			_ = unix.Close(fd)
			t.Fatalf("Getsockname: %v", err)
		}
		return fd, sa.(*unix.SockaddrInet6).Port
	}

	// 1. Dual-stack AF_INET6 TCP connected to IPv4
	tcpFD, tcpLPort := openDualStack(unix.SOCK_STREAM, int(tcpDst.Port()), true)
	defer unix.Close(tcpFD)

	// 2. Half-closed TCP (SHUT_WR -> FIN_WAIT_1/2)
	halfFD, halfLPort := openDualStack(unix.SOCK_STREAM, int(tcpDst.Port()), true)
	defer unix.Close(halfFD)
	if err := unix.Shutdown(halfFD, unix.SHUT_WR); err != nil {
		t.Fatalf("Shutdown(SHUT_WR): %v", err)
	}
	time.Sleep(25 * time.Millisecond)

	// 3. Dual-stack AF_INET6 connected & unconnected UDP
	udpSrv, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("ListenPacket: %v", err)
	}
	defer udpSrv.Close()
	udpDst := netip.MustParseAddrPort(udpSrv.LocalAddr().String())

	udpConnFD, udpConnLPort := openDualStack(unix.SOCK_DGRAM, int(udpDst.Port()), true)
	defer unix.Close(udpConnFD)
	udpUnconnFD, udpUnconnLPort := openDualStack(unix.SOCK_DGRAM, int(udpDst.Port()), false)
	defer unix.Close(udpUnconnFD)

	for _, tc := range []struct {
		name string
		net  string
		src  netip.AddrPort
		dst  netip.AddrPort
	}{
		{"DualStackTCP", N.NetworkTCP, netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), uint16(tcpLPort)), tcpDst},
		{"HalfClosedTCP", N.NetworkTCP, netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), uint16(halfLPort)), tcpDst},
		{"DualStackConnectedUDP", N.NetworkUDP, netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), uint16(udpConnLPort)), udpDst},
		{"DualStackUnconnectedUDP", N.NetworkUDP, netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), uint16(udpUnconnLPort)), udpDst},
	} {
		info, err := process.FindProcessInfo(searcher, context.Background(), tc.net, tc.src, tc.dst)
		if err != nil || info == nil {
			t.Fatalf("%s failed: info=%v err=%v", tc.name, info, err)
		}
		if normalizePath(info.ProcessPath) != execPath || info.UserId != int32(os.Geteuid()) {
			t.Fatalf("%s unexpected owner: %+v", tc.name, info)
		}
	}

	// 4. Listening socket (TSI_S_LISTEN) must remain rejected
	if info, err := process.FindProcessInfo(searcher, context.Background(), N.NetworkTCP, tcpDst, netip.MustParseAddrPort("127.0.0.1:65432")); err == nil {
		t.Fatalf("expected LISTEN socket to be rejected, got %+v", info)
	}

	// 5. External /usr/bin/curl child lookup
	if _, err := os.Stat("/usr/bin/curl"); err == nil {
		hold := make(chan struct{})
		defer close(hold)
		curlLn, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatalf("Listen: %v", err)
		}
		defer curlLn.Close()
		srvPort := curlLn.Addr().(*net.TCPAddr).Port
		connCh := make(chan net.Conn, 1)
		go func() {
			if c, err := curlLn.Accept(); err == nil {
				connCh <- c
				<-hold
				_ = c.Close()
			}
		}()
		curl := exec.Command("/usr/bin/curl", "-s", "--max-time", "5", fmt.Sprintf("http://127.0.0.1:%d/test", srvPort))
		if err := curl.Start(); err != nil {
			t.Fatalf("start curl: %v", err)
		}
		defer func() {
			_ = curl.Process.Kill()
			_ = curl.Wait()
		}()
		c := <-connCh
		src := netip.MustParseAddrPort(c.RemoteAddr().String())
		dst := netip.MustParseAddrPort(fmt.Sprintf("127.0.0.1:%d", srvPort))
		info, err := process.FindProcessInfo(searcher, context.Background(), N.NetworkTCP, src, dst)
		if err != nil || info == nil || !strings.HasSuffix(normalizePath(info.ProcessPath), "/curl") {
			t.Fatalf("expected /usr/bin/curl, got info=%+v err=%v", info, err)
		}
	}
}

func TestDarwinIPv6SYN_SENTAndHighFDProcessTolerance(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("live non-root loopback owner test requires non-root euid")
	}
	if os.Getuid() != os.Geteuid() {
		t.Skip("setuid execution unsupported for direct non-root owner lookup")
	}

	searcher, err := process.NewSearcher(process.Config{
		Logger: log.NewNOPFactory().NewLogger("process-ipv6-highfd-test"),
	})
	if err != nil {
		t.Fatalf("process.NewSearcher: %v", err)
	}
	defer searcher.Close()

	// 1. Native IPv6 ::1 TCP + unconnected :: dual-stack UDP
	ln6, err := net.Listen("tcp6", "[::1]:0")
	if err != nil {
		t.Fatalf("Listen(tcp6): %v", err)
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
		t.Fatalf("Dial(tcp6): %v", err)
	}
	defer cli6.Close()
	srv6 := <-acc6
	defer srv6.Close()

	if info, err := process.FindProcessInfo(searcher, context.Background(), N.NetworkTCP,
		netip.MustParseAddrPort(cli6.LocalAddr().String()),
		netip.MustParseAddrPort(ln6.Addr().String())); err != nil || info == nil || info.UserId != int32(os.Geteuid()) {
		t.Fatalf("IPv6 TCP lookup failed: info=%+v err=%v", info, err)
	}

	// 2. Real TSI_S_SYN_SENT non-blocking TCP socket
	synSrvFD, err := unix.Socket(unix.AF_INET, unix.SOCK_STREAM, 0)
	if err != nil {
		t.Fatalf("Socket: %v", err)
	}
	defer unix.Close(synSrvFD)
	if err := unix.Bind(synSrvFD, &unix.SockaddrInet4{Addr: [4]byte{127, 0, 0, 1}}); err != nil {
		t.Fatalf("Bind: %v", err)
	}
	if err := unix.Listen(synSrvFD, 0); err != nil {
		t.Fatalf("Listen: %v", err)
	}
	synSrvSA, _ := unix.Getsockname(synSrvFD)
	synDstPort := uint16(synSrvSA.(*unix.SockaddrInet4).Port)

	synCliFD, err := unix.Socket(unix.AF_INET, unix.SOCK_STREAM, 0)
	if err != nil {
		t.Fatalf("Socket cli: %v", err)
	}
	defer unix.Close(synCliFD)
	_ = unix.SetNonblock(synCliFD, true)
	_ = unix.Connect(synCliFD, &unix.SockaddrInet4{Port: int(synDstPort), Addr: [4]byte{127, 0, 0, 1}})
	synCliSA, _ := unix.Getsockname(synCliFD)
	synSrcPort := uint16(synCliSA.(*unix.SockaddrInet4).Port)

	if info, err := process.FindProcessInfo(searcher, context.Background(), N.NetworkTCP,
		netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), synSrcPort),
		netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), synDstPort)); err != nil || info == nil {
		t.Fatalf("TSI_S_SYN_SENT lookup failed: info=%+v err=%v", info, err)
	}

	// 3. Sibling holding >8300 FDs must NOT abort attribution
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
		t.Fatalf("StdinPipe: %v", err)
	}
	hogStdout, err := hogCmd.StdoutPipe()
	if err != nil {
		t.Fatalf("StdoutPipe: %v", err)
	}
	if err := hogCmd.Start(); err != nil {
		t.Fatalf("Start: %v", err)
	}
	defer func() {
		_ = hogStdin.Close()
		_ = hogCmd.Wait()
	}()
	line := make([]byte, 64)
	if n, err := hogStdout.Read(line); err != nil || !strings.HasPrefix(string(line[:n]), "READY") {
		t.Fatalf("hog failed: n=%d err=%v", n, err)
	}

	if info, err := process.FindProcessInfo(searcher, context.Background(), N.NetworkTCP,
		netip.MustParseAddrPort(cli6.LocalAddr().String()),
		netip.MustParseAddrPort(ln6.Addr().String())); err != nil || info == nil {
		t.Fatalf("lookup with >8300-FD sibling failed: info=%+v err=%v", info, err)
	}
}

const singBoxBurstHelperEnv = "XILIU_SINGBOX_BURST_HELPER"

func TestDarwinHelperBurstSockets(t *testing.T) {
	if os.Getenv(singBoxBurstHelperEnv) != "1" {
		return
	}
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("Listen: %v", err)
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
			t.Fatalf("Dial: %v", err)
		}
		closers = append(closers, c.Close)
		cliPort := c.LocalAddr().(*net.TCPAddr).Port
		lines = append(lines, fmt.Sprintf("tcp %d %d %d", os.Getpid(), cliPort, srvPort))
	}

	sink, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("ListenPacket sink: %v", err)
	}
	defer sink.Close()
	sinkPort := sink.LocalAddr().(*net.UDPAddr).Port

	for i := 0; i < 8; i++ {
		fd, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, unix.IPPROTO_UDP)
		if err != nil {
			t.Fatalf("Socket: %v", err)
		}
		closers = append(closers, func() error { return unix.Close(fd) })
		if err := unix.SetsockoptInt(fd, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0); err != nil {
			t.Fatalf("IPV6_V6ONLY=0: %v", err)
		}
		if err := unix.Bind(fd, &unix.SockaddrInet6{}); err != nil {
			t.Fatalf("Bind(::): %v", err)
		}
		if err := unix.Sendto(fd, []byte("u"), 0, &unix.SockaddrInet6{
			Port: sinkPort,
			Addr: [16]byte{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 127, 0, 0, 1},
		}); err != nil {
			t.Fatalf("Sendto: %v", err)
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

func TestDarwinDualStackUDPAfterSendtoAnd64SocketBurst(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("live non-root loopback owner test requires non-root euid")
	}
	if os.Getuid() != os.Geteuid() {
		t.Skip("setuid execution unsupported for direct non-root owner lookup")
	}

	searcher, err := process.NewSearcher(process.Config{
		Logger: log.NewNOPFactory().NewLogger("process-burst-test"),
	})
	if err != nil {
		t.Fatalf("NewSearcher: %v", err)
	}
	defer searcher.Close()

	// 1. Unconnected dual-stack AF_INET6 (IPV6_V6ONLY=0) UDP socket after real sendto(::ffff:127.0.0.1).
	sink, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("ListenPacket sink: %v", err)
	}
	defer sink.Close()
	sinkPort := uint16(sink.LocalAddr().(*net.UDPAddr).Port)

	dualFD, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, unix.IPPROTO_UDP)
	if err != nil {
		t.Fatalf("Socket dualFD: %v", err)
	}
	defer unix.Close(dualFD)
	if err := unix.SetsockoptInt(dualFD, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0); err != nil {
		t.Fatalf("IPV6_V6ONLY=0: %v", err)
	}
	if err := unix.Bind(dualFD, &unix.SockaddrInet6{}); err != nil {
		t.Fatalf("Bind(::): %v", err)
	}
	if err := unix.Sendto(dualFD, []byte("ping"), 0, &unix.SockaddrInet6{
		Port: int(sinkPort),
		Addr: [16]byte{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, 127, 0, 0, 1},
	}); err != nil {
		t.Fatalf("Sendto(::ffff:127.0.0.1): %v", err)
	}
	dualSA, err := unix.Getsockname(dualFD)
	if err != nil {
		t.Fatalf("Getsockname: %v", err)
	}
	dualPort := uint16(dualSA.(*unix.SockaddrInet6).Port)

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

	srcIPv4 := netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), dualPort)
	for _, dst := range []netip.AddrPort{
		netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), sinkPort),
		netip.AddrPortFrom(netip.MustParseAddr("198.18.0.1"), 443),
	} {
		info, err := process.FindProcessInfo(searcher, context.Background(), N.NetworkUDP, srcIPv4, dst)
		if err != nil || info == nil || info.UserId != int32(os.Geteuid()) || normalizePath(info.ProcessPath) != execPath {
			t.Fatalf("dual-stack UDP lookup dst=%v failed: info=%+v err=%v", dst, info, err)
		}
	}

	// 2. IPV6_V6ONLY=1 socket bound to [::]:port must NOT falsely match IPv4 query.
	v6OnlyFD, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, unix.IPPROTO_UDP)
	if err != nil {
		t.Fatalf("Socket v6OnlyFD: %v", err)
	}
	defer unix.Close(v6OnlyFD)
	if err := unix.SetsockoptInt(v6OnlyFD, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 1); err != nil {
		t.Fatalf("IPV6_V6ONLY=1: %v", err)
	}
	if err := unix.Bind(v6OnlyFD, &unix.SockaddrInet6{}); err != nil {
		t.Fatalf("Bind(::) v6Only: %v", err)
	}
	v6OnlySA, err := unix.Getsockname(v6OnlyFD)
	if err != nil {
		t.Fatalf("Getsockname v6OnlyFD: %v", err)
	}
	v6OnlyPort := uint16(v6OnlySA.(*unix.SockaddrInet6).Port)
	if info, err := process.FindProcessInfo(searcher, context.Background(), N.NetworkUDP,
		netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), v6OnlyPort),
		netip.AddrPortFrom(netip.MustParseAddr("198.18.0.1"), 443),
	); !errors.Is(err, process.ErrNotFound) || info != nil {
		t.Fatalf("IPV6_V6ONLY=1 matched IPv4 query unexpectedly: info=%+v err=%v", info, err)
	}

	// 3. 64 concurrent lookups across 4 child processes (32 TCP + 32 UDP) -> 64/64 pass.
	exe, err := os.Executable()
	if err != nil {
		t.Fatalf("os.Executable: %v", err)
	}
	type burstCase struct {
		network string
		pid     uint32
		srcPort uint16
		dstPort uint16
	}
	var cases []burstCase
	for c := 0; c < 4; c++ {
		cmd := exec.Command(exe, "-test.run=^TestDarwinHelperBurstSockets$")
		cmd.Env = append(os.Environ(), singBoxBurstHelperEnv+"=1")
		stdin, err := cmd.StdinPipe()
		if err != nil {
			t.Fatalf("StdinPipe: %v", err)
		}
		stdout, err := cmd.StdoutPipe()
		if err != nil {
			t.Fatalf("StdoutPipe: %v", err)
		}
		if err := cmd.Start(); err != nil {
			t.Fatalf("Start helper: %v", err)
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
			network := N.NetworkTCP
			if fields[0] == "udp" {
				network = N.NetworkUDP
			}
			cases = append(cases, burstCase{
				network: network,
				pid:     uint32(pidVal),
				srcPort: uint16(srcVal),
				dstPort: uint16(dstVal),
			})
		}
	}
	if len(cases) != 64 {
		t.Fatalf("expected 64 burst sockets, got %d", len(cases))
	}

	searcher.ResetCache()
	startGate := make(chan struct{})
	errCh := make(chan error, len(cases))
	var wg sync.WaitGroup
	for _, tc := range cases {
		wg.Add(1)
		go func(tc burstCase) {
			defer wg.Done()
			<-startGate
			info, qErr := process.FindProcessInfo(
				searcher,
				context.Background(),
				tc.network,
				netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), tc.srcPort),
				netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), tc.dstPort),
			)
			if qErr != nil {
				errCh <- fmt.Errorf("%s pid=%d src=%d: %w", tc.network, tc.pid, tc.srcPort, qErr)
				return
			}
			if info == nil || info.UserId != int32(os.Geteuid()) || normalizePath(info.ProcessPath) != execPath {
				errCh <- fmt.Errorf("%s src=%d expected uid=%d path=%q got=%+v", tc.network, tc.srcPort, os.Geteuid(), execPath, info)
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
