package route

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/internal/torlifecycle"
	"github.com/sagernet/sing-box/common/dialer"
	"github.com/sagernet/sing-box/common/sniff"
	"github.com/sagernet/sing-box/common/tlsfragment"
	"github.com/sagernet/sing-box/common/tlsspoof"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing/common"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/bufio"
	"github.com/sagernet/sing/common/canceler"
	E "github.com/sagernet/sing/common/exceptions"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/common/x/list"
)

var _ adapter.ConnectionManager = (*ConnectionManager)(nil)

type ConnectionManager struct {
	logger      logger.ContextLogger
	access      sync.Mutex
	connections list.List[io.Closer]
}

func NewConnectionManager(logger logger.ContextLogger) *ConnectionManager {
	return &ConnectionManager{
		logger: logger,
	}
}

func (m *ConnectionManager) Start(stage adapter.StartStage) error {
	return nil
}

func (m *ConnectionManager) Count() int {
	return m.connections.Len()
}

func (m *ConnectionManager) CloseAll() {
	m.access.Lock()
	var closers []io.Closer
	for element := m.connections.Front(); element != nil; {
		nextElement := element.Next()
		closers = append(closers, element.Value)
		m.connections.Remove(element)
		element = nextElement
	}
	m.access.Unlock()
	for _, closer := range closers {
		common.Close(closer)
	}
}

func (m *ConnectionManager) Close() error {
	m.CloseAll()
	return nil
}

func (m *ConnectionManager) TrackConn(conn net.Conn) net.Conn {
	m.access.Lock()
	element := m.connections.PushBack(conn)
	m.access.Unlock()
	return &trackedConn{
		Conn:    conn,
		manager: m,
		element: element,
	}
}

func (m *ConnectionManager) TrackPacketConn(conn net.PacketConn) net.PacketConn {
	m.access.Lock()
	element := m.connections.PushBack(conn)
	m.access.Unlock()
	return &trackedPacketConn{
		PacketConn: conn,
		manager:    m,
		element:    element,
	}
}

func (m *ConnectionManager) NewConnection(ctx context.Context, this N.Dialer, conn net.Conn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	ctx = adapter.WithContext(ctx, &metadata)
	var (
		remoteConn net.Conn
		err        error
	)
	if len(metadata.DestinationAddresses) > 0 || metadata.Destination.IsIP() {
		remoteConn, err = dialer.DialSerialNetwork(ctx, this, N.NetworkTCP, metadata.Destination, metadata.DestinationAddresses, metadata.NetworkStrategy, metadata.NetworkType, metadata.FallbackNetworkType, metadata.FallbackDelay)
	} else {
		remoteConn, err = this.DialContext(ctx, N.NetworkTCP, metadata.Destination)
	}
	if err != nil {
		var remoteString string
		if len(metadata.DestinationAddresses) > 0 {
			remoteString = "[" + strings.Join(common.Map(metadata.DestinationAddresses, netip.Addr.String), ",") + "]"
		} else {
			remoteString = metadata.Destination.String()
		}
		var dialerString string
		if outbound, isOutbound := this.(adapter.Outbound); isOutbound {
			dialerString = " using outbound/" + outbound.Type() + "[" + outbound.Tag() + "]"
		}
		err = E.Cause(err, "open connection to ", remoteString, dialerString)
		N.CloseOnHandshakeFailure(conn, onClose, err)
		m.logger.ErrorContext(ctx, err)
		return
	}
	err = N.ReportConnHandshakeSuccess(conn, remoteConn)
	if err != nil {
		err = E.Cause(err, "report handshake success")
		remoteConn.Close()
		N.CloseOnHandshakeFailure(conn, onClose, err)
		m.logger.ErrorContext(ctx, err)
		return
	}
	dialedConn := remoteConn
	if metadata.TLSFragment || metadata.TLSRecordFragment {
		remoteConn = tf.NewConn(remoteConn, ctx, metadata.TLSFragment, metadata.TLSRecordFragment, metadata.TLSFragmentFallbackDelay)
	}
	if metadata.TLSSpoof != "" {
		spoofConn, spoofErr := tlsspoof.NewConn(remoteConn, metadata.TLSSpoofMethod, metadata.TLSSpoof)
		if spoofErr != nil {
			spoofErr = E.Cause(spoofErr, "tls_spoof setup")
			remoteConn.Close()
			N.CloseOnHandshakeFailure(conn, onClose, spoofErr)
			m.logger.ErrorContext(ctx, spoofErr)
			return
		}
		remoteConn = spoofConn
	}
	serverFirst := sniff.Skip(&metadata)
	var done atomic.Bool
	if m.kickWriteHandshake(ctx, conn, remoteConn, dialedConn, serverFirst, false, &done, onClose) {
		return
	}
	if m.kickWriteHandshake(ctx, remoteConn, conn, nil, serverFirst, true, &done, onClose) {
		return
	}
	go m.connectionCopy(ctx, conn, remoteConn, false, &done, onClose)
	go m.connectionCopy(ctx, remoteConn, conn, true, &done, onClose)
}

func (m *ConnectionManager) NewPacketConnection(ctx context.Context, this N.Dialer, conn N.PacketConn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	ctx = adapter.WithContext(ctx, &metadata)
	var (
		remotePacketConn   net.PacketConn
		remoteConn         net.Conn
		destinationAddress netip.Addr
		err                error
	)
	if metadata.UDPConnect {
		_, isParallelInterface := this.(dialer.ParallelInterfaceDialer)
		_, isParallelNetwork := this.(dialer.ParallelNetworkDialer)
		isParallelDialer := isParallelInterface || isParallelNetwork
		if len(metadata.DestinationAddresses) > 0 {
			if isParallelDialer {
				remoteConn, err = dialer.DialSerialNetwork(ctx, this, N.NetworkUDP, metadata.Destination, metadata.DestinationAddresses, metadata.NetworkStrategy, metadata.NetworkType, metadata.FallbackNetworkType, metadata.FallbackDelay)
			} else {
				remoteConn, err = N.DialSerial(ctx, this, N.NetworkUDP, metadata.Destination, metadata.DestinationAddresses)
			}
		} else if metadata.Destination.IsIP() {
			if isParallelDialer {
				remoteConn, err = dialer.DialSerialNetwork(ctx, this, N.NetworkUDP, metadata.Destination, metadata.DestinationAddresses, metadata.NetworkStrategy, metadata.NetworkType, metadata.FallbackNetworkType, metadata.FallbackDelay)
			} else {
				remoteConn, err = this.DialContext(ctx, N.NetworkUDP, metadata.Destination)
			}
		} else {
			remoteConn, err = this.DialContext(ctx, N.NetworkUDP, metadata.Destination)
		}
		if err != nil {
			var remoteString string
			if len(metadata.DestinationAddresses) > 0 {
				remoteString = "[" + strings.Join(common.Map(metadata.DestinationAddresses, netip.Addr.String), ",") + "]"
			} else {
				remoteString = metadata.Destination.String()
			}
			var dialerString string
			if outbound, isOutbound := this.(adapter.Outbound); isOutbound {
				dialerString = " using outbound/" + outbound.Type() + "[" + outbound.Tag() + "]"
			}
			err = E.Cause(err, "open packet connection to ", remoteString, dialerString)
			N.CloseOnHandshakeFailure(conn, onClose, err)
			m.logger.ErrorContext(ctx, err)
			return
		}
		remotePacketConn = bufio.NewUnbindPacketConn(remoteConn)
		connRemoteAddr := M.AddrFromNet(remoteConn.RemoteAddr())
		if connRemoteAddr != metadata.Destination.Addr {
			destinationAddress = connRemoteAddr
		}
	} else {
		if len(metadata.DestinationAddresses) > 0 {
			remotePacketConn, destinationAddress, err = dialer.ListenSerialNetworkPacket(ctx, this, metadata.Destination, metadata.DestinationAddresses, metadata.NetworkStrategy, metadata.NetworkType, metadata.FallbackNetworkType, metadata.FallbackDelay)
		} else if packetDialer, withDestination := this.(dialer.PacketDialerWithDestination); withDestination {
			remotePacketConn, destinationAddress, err = packetDialer.ListenPacketWithDestination(ctx, metadata.Destination)
		} else {
			remotePacketConn, err = this.ListenPacket(ctx, metadata.Destination)
		}
		if err != nil {
			var dialerString string
			if outbound, isOutbound := this.(adapter.Outbound); isOutbound {
				dialerString = " using outbound/" + outbound.Type() + "[" + outbound.Tag() + "]"
			}
			err = E.Cause(err, "listen packet connection using ", dialerString)
			N.CloseOnHandshakeFailure(conn, onClose, err)
			m.logger.ErrorContext(ctx, err)
			return
		}
	}
	err = N.ReportPacketConnHandshakeSuccess(conn, remotePacketConn)
	if err != nil {
		conn.Close()
		remotePacketConn.Close()
		m.logger.ErrorContext(ctx, "report handshake success: ", err)
		return
	}
	if destinationAddress.IsValid() {
		var originDestination M.Socksaddr
		if metadata.RouteOriginalDestination.IsValid() {
			originDestination = metadata.RouteOriginalDestination
		} else {
			originDestination = metadata.Destination
		}
		if natConn, loaded := common.Cast[bufio.NATPacketConn](conn); loaded {
			natConn.UpdateDestination(destinationAddress)
		} else {
			destination := M.SocksaddrFrom(destinationAddress, metadata.Destination.Port)
			if metadata.Destination != destination {
				if metadata.UDPDisableDomainUnmapping {
					remotePacketConn = bufio.NewUnidirectionalNATPacketConn(bufio.NewPacketConn(remotePacketConn), destination, originDestination)
				} else {
					remotePacketConn = bufio.NewNATPacketConn(bufio.NewPacketConn(remotePacketConn), destination, originDestination)
				}
			} else if metadata.RouteOriginalDestination.IsValid() && metadata.RouteOriginalDestination != metadata.Destination {
				remotePacketConn = bufio.NewDestinationNATPacketConn(bufio.NewPacketConn(remotePacketConn), metadata.Destination, metadata.RouteOriginalDestination)
			}
		}
	} else if metadata.RouteOriginalDestination.IsValid() && metadata.RouteOriginalDestination != metadata.Destination {
		remotePacketConn = bufio.NewDestinationNATPacketConn(bufio.NewPacketConn(remotePacketConn), metadata.Destination, metadata.RouteOriginalDestination)
	}
	var udpTimeout time.Duration
	if metadata.UDPTimeout > 0 {
		udpTimeout = metadata.UDPTimeout
	} else {
		protocol := metadata.Protocol
		if protocol == "" {
			protocol = C.PortProtocols[metadata.Destination.Port]
		}
		if protocol != "" {
			udpTimeout = C.ProtocolTimeouts[protocol]
		}
	}
	if udpTimeout > 0 {
		ctx, conn = canceler.NewPacketConn(ctx, conn, udpTimeout)
	}
	destination := bufio.NewPacketConn(remotePacketConn)
	var done atomic.Bool
	go m.packetConnectionCopy(ctx, conn, destination, false, &done, onClose)
	go m.packetConnectionCopy(ctx, destination, conn, true, &done, onClose)
}

func (m *ConnectionManager) connectionCopy(ctx context.Context, source net.Conn, destination net.Conn, direction bool, done *atomic.Bool, onClose N.CloseHandlerFunc) {
	_, err := bufio.CopyWithIncreateBuffer(destination, source, bufio.DefaultIncreaseBufferAfter, bufio.DefaultBatchSize)
	if err != nil {
		common.Close(source, destination)
	} else {
		destinationWriter, _ := N.UnwrapCountWriter(destination, nil)
		duplexDst, isDuplex := N.UnwrapWriter(destinationWriter).(N.WriteCloser)
		if isDuplex {
			err = duplexDst.CloseWrite()
			if err != nil {
				common.Close(source, destination)
			}
		} else {
			destination.Close()
		}
	}
	if done.Swap(true) {
		if onClose != nil {
			onClose(err)
		}
		common.Close(source, destination)
	}
	if !direction {
		if err == nil {
			m.logger.DebugContext(ctx, "connection upload finished")
		} else if !E.IsClosedOrCanceled(err) {
			m.logger.ErrorContext(ctx, "connection upload closed: ", err)
		} else {
			m.logger.TraceContext(ctx, "connection upload closed")
		}
	} else {
		if err == nil {
			m.logger.DebugContext(ctx, "connection download finished")
		} else if !E.IsClosedOrCanceled(err) {
			m.logger.ErrorContext(ctx, "connection download closed: ", err)
		} else {
			m.logger.TraceContext(ctx, "connection download closed")
		}
	}
}

func (m *ConnectionManager) kickWriteHandshake(ctx context.Context, source net.Conn, destination net.Conn, observerTarget net.Conn, serverFirst bool, direction bool, done *atomic.Bool, onClose N.CloseHandlerFunc) bool {
	if !N.NeedHandshakeForWrite(destination) {
		return false
	}
	var (
		err          error
		wrotePayload bool
	)
	if serverFirst {
		_ = destination.SetWriteDeadline(time.Now().Add(C.ReadPayloadTimeout))
		_, err = destination.Write(nil)
		_ = destination.SetWriteDeadline(time.Time{})
	} else {
		var cachedBuffer *buf.Buffer
		sourceReader, readCounters := N.UnwrapCountReader(source, nil)
		destinationWriter, writeCounters := N.UnwrapCountWriter(destination, nil)
		if cachedReader, ok := sourceReader.(N.CachedReader); ok {
			cachedBuffer = cachedReader.ReadCached()
		}
		if cachedBuffer != nil {
			wrotePayload = true
			dataLen := cachedBuffer.Len()
			_, err = destinationWriter.Write(cachedBuffer.Bytes())
			cachedBuffer.Release()
			if err == nil {
				for _, counter := range readCounters {
					counter(int64(dataLen))
				}
				for _, counter := range writeCounters {
					counter(int64(dataLen))
				}
			}
		} else {
			_ = destination.SetWriteDeadline(time.Now().Add(C.ReadPayloadTimeout))
			_, err = destinationWriter.Write(nil)
			_ = destination.SetWriteDeadline(time.Time{})
		}
	}
	if err == nil {
		return false
	}
	if !wrotePayload && (E.IsMulti(err, os.ErrInvalid, context.DeadlineExceeded, io.EOF) || E.IsTimeout(err)) {
		return false
	}
	if !direction && observerTarget != nil && ctx.Err() == nil {
		if observer, ok := common.Cast[adapter.HandshakeResultObserver](observerTarget); ok {
			observer.OnHandshakeFailure(err)
		}
	}
	if !done.Swap(true) {
		if onClose != nil {
			onClose(err)
		}
	}
	common.Close(source, destination)
	if !direction {
		m.logger.ErrorContext(ctx, "connection upload handshake: ", err)
	} else {
		m.logger.ErrorContext(ctx, "connection download handshake: ", err)
	}
	return true
}

func (m *ConnectionManager) packetConnectionCopy(ctx context.Context, source N.PacketReader, destination N.PacketWriter, direction bool, done *atomic.Bool, onClose N.CloseHandlerFunc) {
	_, err := bufio.CopyPacket(destination, source)
	if !direction {
		if err == nil {
			m.logger.DebugContext(ctx, "packet upload finished")
		} else if E.IsClosedOrCanceled(err) {
			m.logger.TraceContext(ctx, "packet upload closed")
		} else {
			m.logger.DebugContext(ctx, "packet upload closed: ", err)
		}
	} else {
		if err == nil {
			m.logger.DebugContext(ctx, "packet download finished")
		} else if E.IsClosedOrCanceled(err) {
			m.logger.TraceContext(ctx, "packet download closed")
		} else {
			m.logger.DebugContext(ctx, "packet download closed: ", err)
		}
	}
	if !done.Swap(true) {
		if onClose != nil {
			onClose(err)
		}
	}
	common.Close(source, destination)
}

type trackedConn struct {
	net.Conn
	manager *ConnectionManager
	element *list.Element[io.Closer]
}

func (c *trackedConn) Close() error {
	c.manager.access.Lock()
	c.manager.connections.Remove(c.element)
	c.manager.access.Unlock()
	return c.Conn.Close()
}

func (c *trackedConn) Upstream() any {
	return c.Conn
}

func (c *trackedConn) ReaderReplaceable() bool {
	return true
}

func (c *trackedConn) WriterReplaceable() bool {
	return true
}

type trackedPacketConn struct {
	net.PacketConn
	manager *ConnectionManager
	element *list.Element[io.Closer]
}

func (c *trackedPacketConn) Close() error {
	c.manager.access.Lock()
	c.manager.connections.Remove(c.element)
	c.manager.access.Unlock()
	return c.PacketConn.Close()
}

func (c *trackedPacketConn) Upstream() any {
	return bufio.NewPacketConn(c.PacketConn)
}

func (c *trackedPacketConn) ReaderReplaceable() bool {
	return true
}

func (c *trackedPacketConn) WriterReplaceable() bool {
	return true
}

// NewTorConnection is a narrow owned relay for the managed Tor bridge. It does
// not change adapter.ConnectionManager or the ordinary connection paths.
func (m *ConnectionManager) NewTorConnection(ctx context.Context, this N.Dialer, conn net.Conn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) (io.Closer, <-chan struct{}, func() error) {
	ctx, scope := torlifecycle.New(adapter.WithContext(ctx, &metadata))
	ctx, cancel := context.WithCancel(ctx)
	r := &torRelayOwner{scope: scope, ctx: ctx, cancel: cancel, input: &torRelaySocket{Conn: conn}, joined: make(chan struct{}), stopWatch: make(chan struct{}), watchDone: make(chan struct{})}
	go func() {
		defer close(r.watchDone)
		select {
		case <-ctx.Done():
			r.Close()
		case <-r.stopWatch:
		}
	}()
	go r.run(this, metadata, onClose)
	return r, r.joined, r.result
}

type torRelaySocket struct {
	net.Conn
	once sync.Once
	err error
}

func (s *torRelaySocket) Close() error {
	s.once.Do(func() { s.err = s.Conn.Close() })
	return s.err
}

// The wrapper changes only close ownership; preserve the underlying handshake
// and buffered/counting interfaces through the normal common.Cast traversal.
func (s *torRelaySocket) Upstream() any { return s.Conn }
func (s *torRelaySocket) ReaderReplaceable() bool { return true }
func (s *torRelaySocket) WriterReplaceable() bool { return true }

type torRelayOwner struct {
	scope *torlifecycle.Scope
	rawCopyResults []error
	ctx context.Context
	cancel context.CancelFunc
	mu sync.Mutex
	input, remote *torRelaySocket
	closed bool
	firstError, cleanupError error
	joined, stopWatch, watchDone chan struct{}
}

func (r *torRelayOwner) record(err error) {
	if err == nil { return }
	r.mu.Lock()
	if r.firstError == nil { r.firstError = err }
	r.mu.Unlock()
}

func (r *torRelayOwner) recordCleanup(err error) {
	if err == nil { return }
	r.mu.Lock(); r.cleanupError = errors.Join(r.cleanupError, err); r.mu.Unlock()
}

func (r *torRelayOwner) Close() error {
	r.scope.CloseAdmission()
	r.mu.Lock()
	r.closed = true
	remote := r.remote
	r.mu.Unlock()
	r.cancel()
	inputErr := r.input.Close()
	var remoteErr error
	if remote != nil { remoteErr = remote.Close() }
	return errors.Join(inputErr, remoteErr)
}

func (r *torRelayOwner) result() error {
	// The result is stable only after joined. Earlier reads explicitly remain
	// incomplete and never report a nil completion result.
	select {
	case <-r.joined:
	default:
		return E.New("managed Tor relay not joined")
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	var remoteErr error
	if r.remote != nil { remoteErr = r.remote.err }
	return errors.Join(r.firstError, r.cleanupError, r.input.err, remoteErr)
}

func (r *torRelayOwner) run(this N.Dialer, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	defer close(r.joined)
	defer func() {
		r.Close()
		close(r.stopWatch)
		<-r.watchDone
		r.recordCleanup(r.scope.Wait()) // original racer/late-close/Write returns
		r.mu.Lock()
		var remoteErr error
		if r.remote != nil { remoteErr = r.remote.err }
		result := errors.Join(r.firstError, r.cleanupError, r.input.err, remoteErr)
		r.mu.Unlock()
		if onClose != nil { onClose(result) }
	}()
	if err := r.ctx.Err(); err != nil { r.record(err); return }
	// This path is called only by proxybridge with an unmodified minimal
	// InboundContext. Refuse unexpected transformation semantics explicitly.
	if metadata.Network != N.NetworkTCP || len(metadata.DestinationAddresses) != 0 || metadata.NetworkStrategy != nil || len(metadata.NetworkType) != 0 || len(metadata.FallbackNetworkType) != 0 || metadata.FallbackDelay != 0 || metadata.TLSFragment || metadata.TLSRecordFragment || metadata.TLSSpoof != "" {
		err := E.New("managed Tor relay does not accept unowned route metadata overrides")
		r.record(err)
		if reporter, ok := common.Cast[N.HandshakeFailure](r.input); ok { r.recordCleanup(reporter.HandshakeFailure(err)) }
		return
	}
	direct, ok := this.(*dialer.DefaultDialer)
	if !ok || direct == nil { r.record(E.New("managed Tor relay requires direct DefaultDialer")); return }
	// The true bridge produces one literal destination, with no resolver or
	// address-race wrapper. Domains retain DefaultDialer's original rejection.
	remote, err := direct.DialContext(r.ctx, N.NetworkTCP, metadata.Destination)
	// A dialer may return both an acquired connection and an error. Keep its
	// original close owner before inspecting the error.
	if remote != nil {
		r.mu.Lock()
		r.remote = &torRelaySocket{Conn: remote}
		stopped := r.closed
		r.mu.Unlock()
		if stopped { r.remote.Close() }
	}
	if err == nil && remote == nil { err = E.New("managed Tor dial returned no connection") }
	if err == nil { err = r.ctx.Err() }
	if err != nil {
		r.record(err)
		if reporter, ok := common.Cast[N.HandshakeFailure](r.input); ok { r.recordCleanup(reporter.HandshakeFailure(err)) }
		return
	}
	if err = N.ReportConnHandshakeSuccess(r.input, r.remote); err != nil { r.record(err); return }
	serverFirst := sniff.Skip(&metadata)
	if err = torWriteHandshake(r.input, r.remote, serverFirst); err != nil { r.record(err); return }
	if err = torWriteHandshake(r.remote, r.input, serverFirst); err != nil { r.record(err); return }
	var copies sync.WaitGroup
	copies.Add(2)
	go func() { defer copies.Done(); r.copy(r.input, r.remote) }()
	go func() { defer copies.Done(); r.copy(r.remote, r.input) }()
	copies.Wait()
}

func (r *torRelayOwner) copy(source, destination *torRelaySocket) {
	_, err := bufio.CopyWithIncreateBuffer(destination, source, bufio.DefaultIncreaseBufferAfter, bufio.DefaultBatchSize)
	r.mu.Lock()
	r.rawCopyResults = append(r.rawCopyResults, err)
	expectedStop := r.closed && (errors.Is(err, net.ErrClosed) || errors.Is(err, context.Canceled))
	if err != nil && !expectedStop && r.firstError == nil { r.firstError = err }
	r.mu.Unlock()
	if err != nil {
		r.Close()
		return
	}
	writer, _ := N.UnwrapCountWriter(destination.Conn, nil)
	if duplex, ok := N.UnwrapWriter(writer).(N.WriteCloser); ok {
		if err = duplex.CloseWrite(); err != nil { r.record(err); r.Close() }
	} else {
		// Closing this destination also unblocks the opposite copy; its actual
		// return is still joined by run rather than inferred from this close.
		destination.Close()
	}
}

func torWriteHandshake(source, destination net.Conn, serverFirst bool) error {
	if !N.NeedHandshakeForWrite(destination) { return nil }
	var err error
	var wrotePayload bool
	if !serverFirst {
		sourceReader, readCounters := N.UnwrapCountReader(source, nil)
		destinationWriter, writeCounters := N.UnwrapCountWriter(destination, nil)
		if cachedReader, ok := sourceReader.(N.CachedReader); ok {
			if cached := cachedReader.ReadCached(); cached != nil {
				wrotePayload = true
				length := cached.Len()
				_, err = destinationWriter.Write(cached.Bytes())
				cached.Release()
				if err == nil {
					for _, counter := range readCounters { counter(int64(length)) }
					for _, counter := range writeCounters { counter(int64(length)) }
				}
			}
		}
	}
	if !wrotePayload {
		if err = destination.SetWriteDeadline(time.Now().Add(C.ReadPayloadTimeout)); err != nil { return err }
		_, err = destination.Write(nil)
		resetErr := destination.SetWriteDeadline(time.Time{})
		if resetErr != nil { return errors.Join(err, resetErr) }
	}
	// Managed lazy Write may perform the actual dial; its original error must survive.
	return err
}
