//go:build darwin && cgo && with_gvisor

package ownedtun

import (
	"bytes"
	"errors"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	gHdr "github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	tun "github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/buf"
	"golang.org/x/sys/unix"
)

var _ tun.GVisorTun = (*NativeTun)(nil)

type stubOwner struct {
	closed bool
}

func (s *stubOwner) WithDescriptor(fn func(int) error) error {
	return fn(-1)
}

func (s *stubOwner) CloseDescriptor() error {
	s.closed = true
	return nil
}

func TestNewRejectsMissingOwnerHooksOrInvalidMTUAndClosesCleanly(t *testing.T) {
	validHooks := Hooks{
		Start:              func() error { return nil },
		UpdateRouteOptions: func(tun.Options) error { return nil },
		CloseEffects:       func() error { return nil },
	}

	partialNilOwner, err := New(tun.Options{MTU: 1500}, nil, validHooks)
	if err == nil || !strings.Contains(err.Error(), "ownedTunOriginalOwnerOrHooksMissing") {
		t.Fatalf("expected ownedTunOriginalOwnerOrHooksMissing, got: %v", err)
	}
	if partialNilOwner == nil {
		t.Fatalf("expected partial NativeTun returned on constructor failure")
	}
	if closeErr := partialNilOwner.Close(); closeErr != nil && !errors.Is(closeErr, partialNilOwner.receipt.InitError) {
		t.Fatalf("unexpected close error on failed constructor object: %v", closeErr)
	}

	owner := &stubOwner{}
	partialZeroMTU, err := New(tun.Options{MTU: 0}, owner, validHooks)
	if err == nil || !strings.Contains(err.Error(), "ownedTunInvalidMTU") {
		t.Fatalf("expected ownedTunInvalidMTU, got: %v", err)
	}
	_ = partialZeroMTU.Close()
}

func TestIovecBufferOutputPacketHeaderValidation(t *testing.T) {
	b := newIovecBuffer(1500)

	if _, err := b.nextIovecsOutput(nil); !errors.Is(err, unix.EINVAL) {
		t.Fatalf("expected EINVAL on nil buffer, got: %v", err)
	}

	empty := buf.NewSize(16)
	defer empty.Release()
	if _, err := b.nextIovecsOutput(empty); !errors.Is(err, unix.EINVAL) {
		t.Fatalf("expected EINVAL on empty buffer, got: %v", err)
	}

	v4 := buf.NewSize(20)
	defer v4.Release()
	v4.Write([]byte{0x45, 0x00})
	vecs, err := b.nextIovecsOutput(v4)
	if err != nil {
		t.Fatalf("expected valid IPv4 header packet, got: %v", err)
	}
	if vecs[0].Len != PacketOffset || vecs[1].Len != 2 {
		t.Fatalf("unexpected IPv4 iovecs lengths: head=%d payload=%d", vecs[0].Len, vecs[1].Len)
	}

	v6 := buf.NewSize(40)
	defer v6.Release()
	v6.Write([]byte{0x60, 0x00})
	vecs6, err := b.nextIovecsOutput(v6)
	if err != nil {
		t.Fatalf("expected valid IPv6 header packet, got: %v", err)
	}
	if vecs6[0].Len != PacketOffset || vecs6[1].Len != 2 {
		t.Fatalf("unexpected IPv6 iovecs lengths: head=%d payload=%d", vecs6[0].Len, vecs6[1].Len)
	}

	invalidVer := buf.NewSize(8)
	defer invalidVer.Release()
	invalidVer.Write([]byte{0x30, 0x00})
	if _, err := b.nextIovecsOutput(invalidVer); !errors.Is(err, unix.EAFNOSUPPORT) {
		t.Fatalf("expected EAFNOSUPPORT for IPv3 header, got: %v", err)
	}
}

type socketpairOwner struct {
	mu      sync.Mutex
	fd      int
	closed  bool
	nextErr error
}

func newSocketpairOwner(t *testing.T) (*socketpairOwner, int) {
	t.Helper()
	fds, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatalf("Socketpair: %v", err)
	}
	if err := unix.SetNonblock(fds[1], true); err != nil {
		_ = unix.Close(fds[0])
		_ = unix.Close(fds[1])
		t.Fatalf("SetNonblock peer: %v", err)
	}
	t.Cleanup(func() { _ = unix.Close(fds[1]) })
	return &socketpairOwner{fd: fds[0]}, fds[1]
}

func (o *socketpairOwner) WithDescriptor(fn func(int) error) error {
	o.mu.Lock()
	if o.closed || o.fd < 0 {
		o.mu.Unlock()
		return unix.EBADF
	}
	inject := o.nextErr
	o.nextErr = nil
	fd := o.fd
	o.mu.Unlock()
	if inject != nil {
		return inject
	}
	return fn(fd)
}

func (o *socketpairOwner) CloseDescriptor() error {
	o.mu.Lock()
	defer o.mu.Unlock()
	if o.closed {
		return nil
	}
	o.closed = true
	fd := o.fd
	o.fd = -1
	if fd >= 0 {
		return unix.Close(fd)
	}
	return nil
}

type testNetworkDispatcher struct {
	delivered chan tcpip.NetworkProtocolNumber
}

func (d *testNetworkDispatcher) DeliverNetworkPacket(protocol tcpip.NetworkProtocolNumber, _ *stack.PacketBuffer) {
	select {
	case d.delivered <- protocol:
	default:
	}
}

func (d *testNetworkDispatcher) DeliverLinkPacket(tcpip.NetworkProtocolNumber, *stack.PacketBuffer) {}

func TestNativeTunGVisorWritePacketEndpointAndTransientErrors(t *testing.T) {
	validHooks := Hooks{
		Start:              func() error { return nil },
		UpdateRouteOptions: func(tun.Options) error { return nil },
		CloseEffects:       func() error { return nil },
	}

	owner, peerFD := newSocketpairOwner(t)
	nt, err := New(tun.Options{MTU: 1500}, owner, validHooks)
	if err != nil {
		t.Fatalf("New(NativeTun): %v", err)
	}

	var v4Payload [20]byte
	v4Payload[0] = 0x45
	v4Payload[9] = 17
	pkt4 := stack.NewPacketBuffer(stack.PacketBufferOptions{
		Payload: buffer.MakeWithData(v4Payload[:]),
	})
	pkt4.NetworkProtocolNumber = gHdr.IPv4ProtocolNumber
	n, err := nt.WritePacket(pkt4)
	pkt4.DecRef()
	if err != nil || n != len(v4Payload) {
		t.Fatalf("WritePacket IPv4 got n=%d err=%v, want n=%d nil", n, err, len(v4Payload))
	}

	var readBuf [64]byte
	rn, err := unix.Read(peerFD, readBuf[:])
	if err != nil || rn != PacketOffset+len(v4Payload) {
		t.Fatalf("peer Read IPv4 got n=%d err=%v", rn, err)
	}
	if !bytes.Equal(readBuf[:PacketOffset], packetHeader4) || !bytes.Equal(readBuf[PacketOffset:rn], v4Payload[:]) {
		t.Fatalf("unexpected IPv4 frame bytes: hdr=%x body=%x", readBuf[:PacketOffset], readBuf[PacketOffset:rn])
	}

	var v6Payload [40]byte
	v6Payload[0] = 0x60
	pkt6 := stack.NewPacketBuffer(stack.PacketBufferOptions{
		Payload: buffer.MakeWithData(v6Payload[:]),
	})
	pkt6.NetworkProtocolNumber = gHdr.IPv6ProtocolNumber
	n, err = nt.WritePacket(pkt6)
	pkt6.DecRef()
	if err != nil || n != len(v6Payload) {
		t.Fatalf("WritePacket IPv6 got n=%d err=%v, want n=%d nil", n, err, len(v6Payload))
	}

	rn, err = unix.Read(peerFD, readBuf[:])
	if err != nil || rn != PacketOffset+len(v6Payload) {
		t.Fatalf("peer Read IPv6 got n=%d err=%v", rn, err)
	}
	if !bytes.Equal(readBuf[:PacketOffset], packetHeader6) || !bytes.Equal(readBuf[PacketOffset:rn], v6Payload[:]) {
		t.Fatalf("unexpected IPv6 frame bytes: hdr=%x body=%x", readBuf[:PacketOffset], readBuf[PacketOffset:rn])
	}

	ep, _, err := nt.NewEndpoint()
	if err != nil {
		t.Fatalf("NewEndpoint: %v", err)
	}
	disp := &testNetworkDispatcher{delivered: make(chan tcpip.NetworkProtocolNumber, 4)}
	ep.Attach(disp)

	inboundFrame := append(append([]byte{}, packetHeader4...), v4Payload[:]...)
	if _, err := unix.Write(peerFD, inboundFrame); err != nil {
		t.Fatalf("peer Write inbound frame: %v", err)
	}
	select {
	case proto := <-disp.delivered:
		if proto != gHdr.IPv4ProtocolNumber {
			t.Fatalf("unexpected delivered protocol: %v", proto)
		}
	case <-time.After(500 * time.Millisecond):
		t.Fatalf("timed out waiting for inbound packet delivery via NewEndpoint")
	}

	detachStart := time.Now()
	ep.Attach(nil)
	if elapsed := time.Since(detachStart); elapsed >= 200*time.Millisecond {
		t.Fatalf("ep.Attach(nil) took %v, expected < 200ms", elapsed)
	}
	if err := nt.Close(); err != nil {
		t.Fatalf("Close after Attach(nil): %v", err)
	}

	// Verify transient unix.ENOBUFS does not stop NativeTun, whereas unix.EBADF poisons/stops it.
	owner2, peerFD2 := newSocketpairOwner(t)
	nt2, err := New(tun.Options{MTU: 1500}, owner2, validHooks)
	if err != nil {
		t.Fatalf("New(nt2): %v", err)
	}
	owner2.mu.Lock()
	owner2.nextErr = unix.ENOBUFS
	owner2.mu.Unlock()
	if _, err := nt2.Write([]byte("abcd")); !errors.Is(err, unix.ENOBUFS) {
		t.Fatalf("expected ENOBUFS, got %v", err)
	}
	if nt2.stopped() {
		t.Fatalf("transient ENOBUFS must not stop NativeTun")
	}
	if wn, err := nt2.Write([]byte("abcd")); err != nil || wn != 4 {
		t.Fatalf("expected Write to recover after transient ENOBUFS, got n=%d err=%v", wn, err)
	}
	var drain [16]byte
	if rn, err := unix.Read(peerFD2, drain[:]); err != nil || string(drain[:rn]) != "abcd" {
		t.Fatalf("peer read after recovery got %q err=%v", string(drain[:rn]), err)
	}

	owner2.mu.Lock()
	owner2.nextErr = unix.EBADF
	owner2.mu.Unlock()
	if _, err := nt2.Write([]byte("abcd")); !errors.Is(err, unix.EBADF) {
		t.Fatalf("expected EBADF, got %v", err)
	}
	if !nt2.stopped() {
		t.Fatalf("EBADF must stop/poison NativeTun")
	}
	if err := nt2.Close(); !errors.Is(err, unix.EBADF) {
		t.Fatalf("expected Close to preserve EBADF failure, got %v", err)
	}
}
