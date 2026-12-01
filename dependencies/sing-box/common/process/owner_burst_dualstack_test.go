package process

import (
	"bufio"
	"context"
	"fmt"
	"net"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/sagernet/sing-box/log"
	N "github.com/sagernet/sing/common/network"
	"golang.org/x/sys/unix"
)

func TestDarwinLibprocNoBindDualStackV6OnlyAndLiveUID501(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("non-root euid required")
	}
	execPath, _ := os.Executable()
	if resolved, err := filepath.EvalSymlinks(execPath); err == nil {
		execPath = resolved
	}

	// 1. no-bind AF_INET6 IPV6_V6ONLY=0 sendto(::ffff:127.0.0.1)
	fd1, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatalf("Socket 1: %v", err)
	}
	defer unix.Close(fd1)
	_ = unix.SetsockoptInt(fd1, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0)
	var v4mapped [16]byte
	copy(v4mapped[10:12], []byte{0xff, 0xff})
	copy(v4mapped[12:16], []byte{127, 0, 0, 1})
	if err := unix.Sendto(fd1, []byte("x"), 0, &unix.SockaddrInet6{Port: 5353, Addr: v4mapped}); err != nil {
		t.Fatalf("Sendto: %v", err)
	}
	sa1, _ := unix.Getsockname(fd1)
	p1 := uint16(sa1.(*unix.SockaddrInet6).Port)
	info1, err := findDarwinLibprocOwner(context.Background(), N.NetworkUDP,
		netip.AddrPortFrom(netip.MustParseAddr("198.18.0.1"), p1),
		netip.AddrPortFrom(netip.MustParseAddr("8.8.8.8"), 53))
	if err != nil || info1 == nil || !strings.Contains(info1.ProcessPath, filepath.Base(execPath)) {
		t.Fatalf("no-bind dual-stack UDP failed: info=%+v err=%v", info1, err)
	}

	// 2. no-bind sendto(::1) then sendto(::ffff:127.0.0.1)
	fd2, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatalf("Socket 2: %v", err)
	}
	defer unix.Close(fd2)
	_ = unix.SetsockoptInt(fd2, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0)
	var loopback6 [16]byte
	loopback6[15] = 1
	_ = unix.Sendto(fd2, []byte("a"), 0, &unix.SockaddrInet6{Port: 5353, Addr: loopback6})
	_ = unix.Sendto(fd2, []byte("b"), 0, &unix.SockaddrInet6{Port: 5353, Addr: v4mapped})
	sa2, _ := unix.Getsockname(fd2)
	p2 := uint16(sa2.(*unix.SockaddrInet6).Port)
	if info2, err := findDarwinLibprocOwner(context.Background(), N.NetworkUDP,
		netip.AddrPortFrom(netip.MustParseAddr("198.18.0.1"), p2),
		netip.AddrPortFrom(netip.MustParseAddr("1.1.1.1"), 53)); err != nil || info2 == nil {
		t.Fatalf("no-bind v6-then-v4 dual-stack UDP failed: err=%v", err)
	}

	// 3. IPV6_V6ONLY=1 bind(::) must reject IPv4 and match IPv6
	fd3, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatalf("Socket 3: %v", err)
	}
	defer unix.Close(fd3)
	if err := unix.SetsockoptInt(fd3, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 1); err != nil {
		t.Fatalf("IPV6_V6ONLY=1: %v", err)
	}
	if err := unix.Bind(fd3, &unix.SockaddrInet6{}); err != nil {
		t.Fatalf("Bind :: v6only=1: %v", err)
	}
	sa3, _ := unix.Getsockname(fd3)
	p3 := uint16(sa3.(*unix.SockaddrInet6).Port)
	if info3, err := findDarwinLibprocOwner(context.Background(), N.NetworkUDP,
		netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), p3),
		netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), 5353)); err == nil {
		t.Fatalf("expected IPV6_V6ONLY=1 to reject IPv4 query, got %+v", info3)
	}
	if info3v6, err := findDarwinLibprocOwner(context.Background(), N.NetworkUDP,
		netip.AddrPortFrom(netip.MustParseAddr("::1"), p3),
		netip.AddrPortFrom(netip.MustParseAddr("::1"), 5353)); err != nil || info3v6 == nil {
		t.Fatalf("expected IPV6_V6ONLY=1 to match IPv6 query, got err=%v", err)
	}

	// 4. Live UID-501 app sockets via lsof read-only
	uid := os.Getuid()
	out, _ := exec.Command("lsof", "-n", "-P", "-i", "-F", "pcPTn", "-a", "-u", strconv.Itoa(uid)).Output()
	if len(out) > 0 {
		type liveSock struct {
			pid int32
			net string
			src netip.AddrPort
			dst netip.AddrPort
		}
		var list []liveSock
		var curPID int32
		var curNet string
		sc := bufio.NewScanner(strings.NewReader(string(out)))
		for sc.Scan() {
			line := sc.Text()
			if len(line) < 2 {
				continue
			}
			switch line[0] {
			case 'p':
				p, _ := strconv.Atoi(line[1:])
				curPID = int32(p)
				curNet = ""
			case 'P':
				switch strings.ToUpper(line[1:]) {
				case "TCP":
					curNet = N.NetworkTCP
				case "UDP":
					curNet = N.NetworkUDP
				default:
					curNet = ""
				}
			case 'n':
				if curPID <= 0 || curPID == int32(os.Getpid()) || curNet == "" {
					continue
				}
				if arrow := strings.Index(line[1:], "->"); arrow > 0 {
					sAP, e1 := netip.ParseAddrPort(line[1 : 1+arrow])
					dAP, e2 := netip.ParseAddrPort(line[1+arrow+2:])
					if e1 == nil && e2 == nil {
						list = append(list, liveSock{curPID, curNet, netip.AddrPortFrom(sAP.Addr().Unmap(), sAP.Port()), netip.AddrPortFrom(dAP.Addr().Unmap(), dAP.Port())})
					}
				}
			}
		}
		if len(list) > 0 {
			matched := 0
			for i, item := range list {
				if i >= 10 {
					break
				}
				owner, err := findDarwinLibprocOwner(context.Background(), item.net, item.src, item.dst)
				if err == nil && owner != nil && owner.ProcessPath != "" && owner.UserId == int32(uid) {
					matched++
				}
			}
			t.Logf("libproc live UID-%d sockets matched=%d/%d", uid, matched, min(len(list), 10))
			if matched == 0 {
				t.Fatalf("expected >=1 live UID-%d socket matched by libproc", uid)
			}
		}
	}
}

func TestDarwinLibprocBurstWithNewChildProcessWarmCache(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("non-root euid required")
	}
	searcher, err := NewSearcher(Config{Logger: log.NewNOPFactory().NewLogger("child-burst")})
	if err != nil {
		t.Fatalf("NewSearcher: %v", err)
	}
	defer searcher.Close()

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

	// Warm the cache on parent socket first.
	warmConn, err := net.Dial("tcp4", ln.Addr().String())
	if err != nil {
		t.Fatalf("Dial warm: %v", err)
	}
	defer warmConn.Close()
	if _, err := findDarwinLibprocOwner(context.Background(), N.NetworkTCP,
		netip.MustParseAddrPort(warmConn.LocalAddr().String()),
		netip.MustParseAddrPort(warmConn.RemoteAddr().String())); err != nil {
		t.Fatalf("warm lookup: %v", err)
	}

	// Spawn a brand-new child process AFTER cache is already warm!
	host, portStr, _ := net.SplitHostPort(ln.Addr().String())
	cmd := exec.Command("python3", "-c", fmt.Sprintf(
		"import socket, sys; s = socket.create_connection((%q, %s), timeout=5); print(s.getsockname()[1], flush=True); sys.stdin.read()",
		host, portStr))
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
	cp, err := strconv.Atoi(strings.TrimSpace(line))
	if err != nil {
		t.Fatalf("parse child port %q: %v", line, err)
	}
	childSrc := netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), uint16(cp))
	childDst := netip.MustParseAddrPort(ln.Addr().String())

	// 64 concurrent queries across warm socket + new child socket, with a 150µs caller!
	const n = 64
	errs := make([]error, n)
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		ctx, cancel := context.WithTimeout(context.Background(), 150*time.Microsecond)
		defer cancel()
		_, errs[0] = findDarwinLibprocOwner(ctx, N.NetworkTCP, childSrc, childDst)
	}()
	time.Sleep(30 * time.Microsecond)
	for i := 1; i < n; i++ {
		i := i
		wg.Add(1)
		go func() {
			defer wg.Done()
			ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
			defer cancel()
			if i%2 == 0 {
				info, err := findDarwinLibprocOwner(ctx, N.NetworkTCP, childSrc, childDst)
				if err == nil && (info == nil || !strings.Contains(strings.ToLower(info.ProcessPath), "python")) {
					err = fmt.Errorf("unexpected child owner: %+v", info)
				}
				errs[i] = err
			} else {
				_, errs[i] = findDarwinLibprocOwner(ctx, N.NetworkTCP,
					netip.MustParseAddrPort(warmConn.LocalAddr().String()),
					netip.MustParseAddrPort(warmConn.RemoteAddr().String()))
			}
		}()
	}
	wg.Wait()
	for i := 1; i < n; i++ {
		if errs[i] != nil {
			t.Fatalf("warm-cache child burst caller %d failed: %v", i, errs[i])
		}
	}
}
