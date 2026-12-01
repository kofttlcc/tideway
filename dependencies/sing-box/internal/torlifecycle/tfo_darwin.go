//go:build darwin

// Necessary dial routines adapted from github.com/database64128/tfo-go/v2 v2.3.2.
// Source provenance and pins: tfo-helper-audit/source-pins.json.
/*
MIT License

Copyright (c) 2021 database64128

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

package torlifecycle

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"os"
	"strconv"
	"sync/atomic"
	"syscall"
	"time"

	"github.com/database64128/netx-go"
	tfo "github.com/database64128/tfo-go/v2"
	"golang.org/x/sys/unix"
)

// This private cache mirrors only the original Darwin unsupported-sockopt
// fallback. It never turns a connectx error into a second dial or payload replay.
var managedTFONotSupported atomic.Bool

// DialTFO is called only while the managed lazy owner's original Write token
// is held. Returned conn+error remains acquired and must be closed by that owner.
func DialTFO(ctx context.Context, d *tfo.Dialer, network, address string, payload []byte) (net.Conn, error) {
	if ctx == nil || !Managed(ctx) { return nil, errors.New("managed Tor TFO requires its original scope") }
	if d == nil { return nil, errors.New("managed Tor TFO dialer missing") }
	if network != "tcp" && network != "tcp4" && network != "tcp6" { return nil, net.UnknownNetworkError(network) }
	raddr, err := managedTFODestination(network, address)
	if err != nil { return nil, err }
	if err = ctx.Err(); err != nil { return nil, err }
	// The empty-payload path is the original standard-library operation.
	if len(payload) == 0 { return d.Dialer.DialContext(ctx, network, address) }
	if d.DisableTFO || (d.Fallback && (managedTFONotSupported.Load() || !d.TFO())) {
		conn, err := d.Dialer.DialContext(ctx, network, address)
		if err != nil { return conn, err }
		err = managedTFOWrite(ctx, conn, func() error { return managedTFOWriteBytes(conn, payload) })
		return conn, err
	}
	var laddr *net.TCPAddr
	if d.LocalAddr != nil {
		var ok bool
		laddr, ok = d.LocalAddr.(*net.TCPAddr)
		if !ok { return nil, &net.AddrError{Err: "mismatched local address type", Addr: d.LocalAddr.String()} }
		if laddr != nil && len(laddr.IP) != 0 && !laddr.IP.IsUnspecified() && ((laddr.IP.To4() != nil) != (raddr.IP.To4() != nil)) {
			return nil, &net.AddrError{Err: "mismatched local address family", Addr: laddr.String()}
		}
	}
	deadline := d.Deadline
	if d.Timeout != 0 { deadline = managedTFOEarlier(deadline, time.Now().Add(d.Timeout)) }
	if value, ok := ctx.Deadline(); ok { deadline = managedTFOEarlier(deadline, value) }
	if !deadline.IsZero() {
		var cancel context.CancelFunc
		ctx, cancel = context.WithDeadline(ctx, deadline)
		defer cancel()
	}
	if d.Cancel != nil {
		var cancel context.CancelFunc
		ctx, cancel = context.WithCancel(ctx)
		joined := make(chan struct{})
		go func() {
			defer close(joined)
			select { case <-d.Cancel: cancel(); case <-ctx.Done(): }
		}()
		defer func() { cancel(); <-joined }()
	}
	if err = ctx.Err(); err != nil { return nil, err }
	conn, err := managedTFOSingle(ctx, d, network, laddr, raddr, payload)
	if err != nil { return conn, &net.OpError{Op: "dial", Net: network, Source: d.LocalAddr, Addr: raddr, Err: err} }
	tcp, ok := conn.(*net.TCPConn)
	if !ok { return conn, errors.New("managed Tor TFO FileConn is not TCP") }
	if d.KeepAlive >= 0 {
		if err = tcp.SetKeepAlive(true); err != nil { return conn, err }
		period := d.KeepAlive
		if period == 0 { period = 15 * time.Second }
		if err = tcp.SetKeepAlivePeriod(period); err != nil { return conn, err }
	}
	return conn, nil
}

func managedTFODestination(network, address string) (*net.TCPAddr, error) {
	host, port, err := net.SplitHostPort(address)
	if err != nil { return nil, err }
	ip, err := netip.ParseAddr(host)
	if err != nil { return nil, &net.AddrError{Err: "managed Tor TFO requires a literal IP", Addr: host} }
	if port == "" { return nil, &net.AddrError{Err: "managed Tor TFO requires a numeric port", Addr: address} }
	for _, digit := range port { if digit < '0' || digit > '9' { return nil, &net.AddrError{Err: "managed Tor TFO requires a numeric port", Addr: address} } }
	number, err := strconv.Atoi(port)
	if err != nil || number > 65535 { return nil, &net.AddrError{Err: "invalid port", Addr: address} }
	is4 := ip.Is4() || ip.Is4In6()
	if (network == "tcp4" && !is4) || (network == "tcp6" && is4) { return nil, &net.AddrError{Err: "mismatched remote address family", Addr: address} }
	return &net.TCPAddr{IP: net.IP(ip.AsSlice()), Port: number, Zone: ip.Zone()}, nil
}

func managedTFOEarlier(a, b time.Time) time.Time {
	if a.IsZero() { return b }
	if b.IsZero() || a.Before(b) { return a }
	return b
}

type managedTFODeadliner interface { SetWriteDeadline(time.Time) error }

// AfterFunc's stop result is not a join. If it began, wait for the original
// callback, retain its error, then clear the temporary deadline before success.
func managedTFOWrite(ctx context.Context, conn managedTFODeadliner, write func() error) (err error) {
	deadline, _ := ctx.Deadline()
	if err = conn.SetWriteDeadline(deadline); err != nil { return err }
	joined := make(chan struct{})
	var interruptError error
	stop := context.AfterFunc(ctx, func() {
		defer close(joined)
		interruptError = conn.SetWriteDeadline(time.Unix(0, 0))
	})
	defer func() {
		if !stop() {
			<-joined
			RecordClose(ctx, interruptError)
			if err == nil { err = ctx.Err() }
		}
		if resetError := conn.SetWriteDeadline(time.Time{}); resetError != nil {
			if err == nil { err = resetError } else { RecordClose(ctx, resetError) }
		}
	}()
	if err = ctx.Err(); err != nil { return err }
	return write()
}

func managedTFOWriteBytes(conn net.Conn, payload []byte) error {
	n, err := conn.Write(payload)
	if err == nil && n != len(payload) { return io.ErrShortWrite }
	return err
}

func managedTFOSingle(ctx context.Context, d *tfo.Dialer, network string, laddr, raddr *net.TCPAddr, payload []byte) (net.Conn, error) {
	family, ipv6only := unix.AF_INET6, false
	if network == "tcp4" || (network == "tcp" && ((laddr != nil && laddr.IP.To4() != nil) || raddr.IP.To4() != nil)) { family = unix.AF_INET }
	if network == "tcp6" { ipv6only = true }
	domain := family
	if d.MultipathTCP() { domain = 39 } // Original Darwin AF_MULTIPATH.
	syscall.ForkLock.RLock()
	fd, err := unix.Socket(domain, unix.SOCK_STREAM, unix.IPPROTO_TCP)
	if err == nil { unix.CloseOnExec(fd) }
	syscall.ForkLock.RUnlock()
	if err != nil { return nil, os.NewSyscallError("socket", err) }
	rawOwned := true
	defer func() { if rawOwned { RecordClose(ctx, unix.Close(fd)) } }()
	if err = unix.SetNonblock(fd, true); err != nil { return nil, os.NewSyscallError("setnonblock", err) }
	if family == unix.AF_INET6 && !d.MultipathTCP() {
		value := 0
		if ipv6only { value = 1 }
		if err = unix.SetsockoptInt(fd, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, value); err != nil { return nil, os.NewSyscallError("setsockopt(IPV6_V6ONLY)", err) }
	}
	if err = unix.SetsockoptInt(fd, unix.IPPROTO_TCP, unix.TCP_NODELAY, 1); err != nil { return nil, os.NewSyscallError("setsockopt(TCP_NODELAY)", err) }
	if err = unix.SetsockoptInt(fd, unix.IPPROTO_TCP, 0x218, 1); err != nil { // TCP_FASTOPEN_FORCE_ENABLE
		if !d.Fallback || !errors.Is(err, errors.ErrUnsupported) { return nil, os.NewSyscallError("setsockopt(TCP_FASTOPEN_FORCE_ENABLE)", err) }
		managedTFONotSupported.Store(true)
	}
	file := os.NewFile(uintptr(fd), "")
	if file == nil { return nil, errors.New("managed Tor TFO could not own its socket file") }
	rawOwned = false // Exact ownership transfer: never close this numeric fd again.
	defer func() { RecordClose(ctx, file.Close()) }()
	raw, err := file.SyscallConn()
	if err != nil { return nil, err }
	controlNetwork := "tcp6"
	if network == "tcp4" || family == unix.AF_INET { controlNetwork = "tcp4" }
	if d.ControlContext != nil {
		if err = d.ControlContext(ctx, controlNetwork, raddr.String(), raw); err != nil { return nil, err }
	} else if d.Control != nil {
		if err = d.Control(controlNetwork, raddr.String(), raw); err != nil { return nil, err }
	}
	if laddr != nil {
		local, err := managedTFOSockaddr(laddr, family)
		if err != nil { return nil, err }
		var bindError error
		if err = raw.Control(func(fd uintptr) { bindError = unix.Bind(int(fd), local) }); err != nil { return nil, err }
		if bindError != nil { return nil, os.NewSyscallError("bind", bindError) }
	}
	remote, err := managedTFOSockaddr(raddr, family)
	if err != nil { return nil, err }
	var written int
	if err = managedTFOWrite(ctx, file, func() error {
		var connectError error
		written, connectError = managedTFOConnect(raw, remote, payload)
		return connectError
	}); err != nil { return nil, err }
	if written < 0 || written > len(payload) { return nil, errors.New("managed Tor TFO connectx returned an invalid byte count") }
	conn, err := net.FileConn(file)
	if err != nil { return conn, err }
	tcp, ok := conn.(*net.TCPConn)
	if !ok { return conn, errors.New("managed Tor TFO FileConn is not TCP") }
	if written < len(payload) {
		if err = managedTFOWrite(ctx, tcp, func() error { return managedTFOWriteBytes(tcp, payload[written:]) }); err != nil { return tcp, err }
	}
	return tcp, nil
}

func managedTFOSockaddr(addr *net.TCPAddr, family int) (unix.Sockaddr, error) {
	ip := addr.IP
	if family == unix.AF_INET {
		if len(ip) == 0 { ip = net.IPv4zero }
		ip4 := ip.To4()
		if ip4 == nil { return nil, &net.AddrError{Err: "non-IPv4 address", Addr: ip.String()} }
		return &unix.SockaddrInet4{Port: addr.Port, Addr: [4]byte(ip4)}, nil
	}
	if len(ip) == 0 || ip.Equal(net.IPv4zero) { ip = net.IPv6zero }
	ip6 := ip.To16()
	if ip6 == nil { return nil, &net.AddrError{Err: "non-IPv6 address", Addr: ip.String()} }
	return &unix.SockaddrInet6{Port: addr.Port, ZoneId: uint32(netx.ZoneCache.Index(addr.Zone)), Addr: [16]byte(ip6)}, nil
}

func managedTFOConnect(raw syscall.RawConn, remote unix.Sockaddr, payload []byte) (written int, err error) {
	var pending bool
	if pollError := raw.Write(func(fd uintptr) bool {
		if pending { return true }
		iov := []unix.Iovec{{Base: &payload[0], Len: uint64(len(payload))}}
		n, callError := unix.Connectx(int(fd), 0, nil, remote, unix.SAE_ASSOCID_ANY, unix.CONNECT_DATA_IDEMPOTENT, iov, nil)
		written, err = int(n), callError
		if err == unix.EINPROGRESS { pending = true; err = nil; return false }
		return true
	}); pollError != nil { return 0, pollError }
	if err != nil { return 0, os.NewSyscallError("connectx", err) }
	if pollError := raw.Control(func(fd uintptr) {
		code, socketError := unix.GetsockoptInt(int(fd), unix.SOL_SOCKET, unix.SO_ERROR)
		if socketError != nil { err = os.NewSyscallError("getsockopt", socketError)
		} else if code != 0 { err = os.NewSyscallError("connectx", syscall.Errno(code)) }
	}); pollError != nil { return 0, pollError }
	return written, err
}
