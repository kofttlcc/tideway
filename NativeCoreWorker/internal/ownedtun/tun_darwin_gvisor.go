//go:build darwin && cgo && with_gvisor

package ownedtun

import (
	"context"
	"errors"
	"os"
	"sync"
	"time"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	gHdr "github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/link/channel"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	tun "github.com/sagernet/sing-tun"
	"github.com/sagernet/sing-tun/gtcpip/header"
	"golang.org/x/sys/unix"
	"local.tideway/nativeworker/internal/ownedtun/rawfile"
)

var _ tun.GVisorTun = (*NativeTun)(nil)

// WritePacket writes an outbound gVisor packet prefixed with the Darwin utun
// 4-byte protocol family header through the exclusive DescriptorOwner.
func (t *NativeTun) WritePacket(pkt *stack.PacketBuffer) (int, error) {
	if pkt == nil {
		return 0, unix.EINVAL
	}
	if err := t.enter(); err != nil {
		return 0, err
	}
	defer t.operations.Done()
	t.writeAccess.Lock()
	defer t.writeAccess.Unlock()

	var headVec unix.Iovec
	switch pkt.NetworkProtocolNumber {
	case gHdr.IPv4ProtocolNumber:
		headVec = packetHeaderVec4
	case gHdr.IPv6ProtocolNumber:
		headVec = packetHeaderVec6
	default:
		return 0, unix.EAFNOSUPPORT
	}

	iovecs := t.writeIovecs[:0]
	iovecs = append(iovecs, headVec)
	dataLen := 0
	for _, s := range pkt.AsSlices() {
		if len(s) == 0 {
			continue
		}
		dataLen += len(s)
		iovecs = rawfile.AppendIovecFromBytes(iovecs, s, rawfile.MaxIovs)
	}
	defer func() {
		clear(iovecs)
		t.writeIovecs = iovecs[:0]
	}()
	if dataLen == 0 {
		return 0, nil
	}

	for {
		if t.stopped() {
			return 0, os.ErrClosed
		}
		err := rawfile.NonBlockingWriteIovec(t.owner, iovecs)
		if err == nil {
			return dataLen, nil
		}
		if errors.Is(err, unix.EINTR) {
			continue
		}
		if errors.Is(err, unix.EAGAIN) || errors.Is(err, unix.EWOULDBLOCK) {
			stop, waitErr := t.writePoller.Wait(t.stopped)
			if stop {
				return 0, errors.Join(os.ErrClosed, t.packetFailure(waitErr))
			}
			if waitErr != nil && !errors.Is(waitErr, unix.EINTR) {
				return 0, t.packetFailure(waitErr)
			}
			continue
		}
		return 0, t.packetFailure(err)
	}
}

// NewEndpoint creates a channel-backed gVisor LinkEndpoint pumped through
// NativeTun's owned descriptor without exposing or duplicating raw FDs.
func (t *NativeTun) NewEndpoint() (stack.LinkEndpoint, stack.NICOptions, error) {
	if err := t.enter(); err != nil {
		return nil, stack.NICOptions{}, err
	}
	t.operations.Done()

	t.mu.Lock()
	mtu := uint32(t.options.MTU)
	t.mu.Unlock()

	inner := channel.New(1024, mtu, "")
	inner.LinkEPCapabilities = stack.CapabilityRXChecksumOffload
	return &ownedChannelEndpoint{
		Endpoint: inner,
		tun:      t,
		mtu:      int(mtu),
	}, stack.NICOptions{}, nil
}

type ownedChannelEndpoint struct {
	*channel.Endpoint
	tun    *NativeTun
	mtu    int
	mu     sync.Mutex
	cancel context.CancelFunc
	wg     sync.WaitGroup
}

func (e *ownedChannelEndpoint) Attach(dispatcher stack.NetworkDispatcher) {
	e.mu.Lock()
	prevCancel := e.cancel
	e.cancel = nil
	e.mu.Unlock()

	if prevCancel != nil {
		prevCancel()
		e.tun.wakeReadPoller()
	}
	e.Endpoint.Attach(dispatcher)
	e.wg.Wait()

	if dispatcher == nil {
		return
	}

	ctx, cancel := context.WithCancel(context.Background())
	e.mu.Lock()
	e.cancel = cancel
	e.wg.Add(2)
	e.mu.Unlock()

	go e.readPump(ctx)
	go e.writePump(ctx)
}

func (e *ownedChannelEndpoint) Wait() {
	e.wg.Wait()
	e.Endpoint.Wait()
}

func (e *ownedChannelEndpoint) injectPayload(payload []byte) {
	if len(payload) == 0 {
		return
	}
	var proto tcpip.NetworkProtocolNumber
	switch header.IPVersion(payload) {
	case header.IPv4Version:
		proto = gHdr.IPv4ProtocolNumber
	case header.IPv6Version:
		proto = gHdr.IPv6ProtocolNumber
	default:
		return
	}
	// buffer.MakeWithData immediately copies payload into a right-sized pooled
	// gVisor chunk (NewViewWithData), so no intermediate heap []byte copy is needed.
	pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{
		Payload: buffer.MakeWithData(payload),
	})
	e.InjectInbound(proto, pkt)
	pkt.DecRef()
}

func (e *ownedChannelEndpoint) readPump(ctx context.Context) {
	defer e.wg.Done()
	stopExtra := func() bool { return ctx.Err() != nil }

	e.tun.mu.Lock()
	useBatch := e.tun.options.EXP_MultiPendingPackets
	e.tun.mu.Unlock()

	if useBatch {
		for {
			buffers, err := e.tun.batchReadUntil(stopExtra)
			if err != nil {
				if ctx.Err() != nil || errors.Is(err, os.ErrClosed) || !isTransientPacketIOError(err) {
					return
				}
				select {
				case <-ctx.Done():
					return
				case <-time.After(5 * time.Millisecond):
					continue
				}
			}
			for _, b := range buffers {
				e.injectPayload(b.Bytes())
				b.Release()
			}
		}
	}

	buf := make([]byte, e.mtu+PacketOffset)
	for {
		n, err := e.tun.readUntil(buf, stopExtra)
		if err != nil {
			if ctx.Err() != nil || errors.Is(err, os.ErrClosed) || !isTransientPacketIOError(err) {
				return
			}
			select {
			case <-ctx.Done():
				return
			case <-time.After(5 * time.Millisecond):
				continue
			}
		}
		if n <= PacketOffset {
			continue
		}
		e.injectPayload(buf[PacketOffset:n])
	}
}

func (e *ownedChannelEndpoint) writePump(ctx context.Context) {
	defer e.wg.Done()
	for {
		pkt := e.ReadContext(ctx)
		if pkt == nil {
			return
		}
		_, _ = e.tun.WritePacket(pkt)
		pkt.DecRef()
	}
}
