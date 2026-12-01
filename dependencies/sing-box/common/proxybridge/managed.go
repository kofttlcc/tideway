package proxybridge

import (
	std_bufio "bufio"
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"io"
	"net"
	"sync"

	"github.com/sagernet/sing-box/adapter"
	boxdialer "github.com/sagernet/sing-box/common/dialer"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing/common/auth"
	E "github.com/sagernet/sing/common/exceptions"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/protocol/socks"
	"github.com/sagernet/sing/protocol/socks/socks5"
	"github.com/sagernet/sing/service"
)

type torConnectionManager interface {
	NewTorConnection(context.Context, N.Dialer, net.Conn, adapter.InboundContext, N.CloseHandlerFunc) (io.Closer, <-chan struct{}, func() error)
}

type ManagedCloseReceipt struct {
	Started, ListenerClosed, AcceptJoined, ConnectionsJoined, WatcherJoined bool
	FirstError, CloseError error
}

// ManagedBridge is a Tor-only CONNECT bridge. Its retained owner covers the
// accept loop, every original handshake and every original joined relay.
type ManagedBridge struct {
	ctx context.Context
	cancel context.CancelFunc
	logger logger.ContextLogger
	tag string
	dialer N.Dialer
	connection torConnectionManager
	username, password string
	authenticator *auth.Authenticator
	mu sync.Mutex
	started, closing bool
	listener *net.TCPListener
	entries map[*managedBridgeConn]struct{}
	workers sync.WaitGroup
	acceptDone, watchDone, stopWatch, closeDone chan struct{}
	closeOnce sync.Once
	receipt ManagedCloseReceipt
}

func NewManaged(ctx context.Context, logger logger.ContextLogger, tag string, dialer N.Dialer) (*ManagedBridge, error) {
	direct, ok := dialer.(*boxdialer.DefaultDialer)
	if !ok || direct == nil { return nil, E.New("managed Tor requires the covered direct DefaultDialer") }
	manager, ok := service.FromContext[adapter.ConnectionManager](ctx).(torConnectionManager)
	if !ok || manager == nil { return nil, E.New("managed Tor connection join capability unavailable") }
	var credentials [32]byte
	if _, err := rand.Read(credentials[:]); err != nil { return nil, err }
	ctx, cancel := context.WithCancel(ctx)
	username, password := hex.EncodeToString(credentials[:16]), hex.EncodeToString(credentials[16:])
	return &ManagedBridge{ctx: ctx, cancel: cancel, logger: logger, tag: tag, dialer: dialer, connection: manager,
		username: username, password: password, authenticator: auth.NewAuthenticator([]auth.User{{Username: username, Password: password}}),
		entries: make(map[*managedBridgeConn]struct{}), acceptDone: make(chan struct{}), watchDone: make(chan struct{}), stopWatch: make(chan struct{}), closeDone: make(chan struct{})}, nil
}

func (b *ManagedBridge) Start() error {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.started || b.closing { return E.New("managed Tor bridge already started or closing") }
	if err := b.ctx.Err(); err != nil { return err }
	b.started = true
	b.receipt.Started = true
	listener, err := net.ListenTCP("tcp", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)})
	b.listener = listener
	if err != nil {
		b.receipt.FirstError = err
		close(b.acceptDone)
		close(b.watchDone)
		return err
	}
	go b.acceptLoopManaged()
	go func() {
		defer close(b.watchDone)
		select {
		case <-b.ctx.Done(): b.beginClose()
		case <-b.stopWatch:
		}
	}()
	return nil
}

func (b *ManagedBridge) Port() uint16 {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.listener == nil { return 0 }
	return M.SocksaddrFromNet(b.listener.Addr()).Port
}
func (b *ManagedBridge) Username() string { return b.username }
func (b *ManagedBridge) Password() string { return b.password }

func (b *ManagedBridge) record(err error) {
	if err == nil { return }
	b.mu.Lock()
	if b.receipt.FirstError == nil { b.receipt.FirstError = err }
	b.mu.Unlock()
}

func (b *ManagedBridge) beginClose() {
	b.closeOnce.Do(func() {
		b.mu.Lock()
		b.closing = true // close admission before scheduling the original worker
		b.mu.Unlock()
		go b.closeOwned()
	})
}

func (b *ManagedBridge) Close(ctx context.Context) (ManagedCloseReceipt, error) {
	b.beginClose()
	var waitErr error
	select {
	case <-b.closeDone:
	case <-ctx.Done(): waitErr = ctx.Err()
	}
	b.mu.Lock()
	receipt := b.receipt
	b.mu.Unlock()
	return receipt, errors.Join(receipt.FirstError, receipt.CloseError, waitErr)
}

func (b *ManagedBridge) closeOwned() {
	defer close(b.closeDone)
	b.mu.Lock()
	b.closing = true
	listener, started := b.listener, b.started
	b.mu.Unlock()
	b.cancel()
	var closeErr error
	if listener != nil { closeErr = listener.Close() }
	b.mu.Lock()
	b.receipt.ListenerClosed = true
	b.receipt.CloseError = errors.Join(b.receipt.CloseError, closeErr)
	b.mu.Unlock()
	if started { <-b.acceptDone }
	b.mu.Lock()
	b.receipt.AcceptJoined = true
	entries := make([]*managedBridgeConn, 0, len(b.entries))
	for entry := range b.entries { entries = append(entries, entry) }
	b.mu.Unlock()
	// Stop all original sockets concurrently so a stuck close cannot prevent
	// another connection from receiving its own shutdown. Join those calls too.
	var stops sync.WaitGroup
	stops.Add(len(entries))
	for _, entry := range entries { go func(e *managedBridgeConn) { defer stops.Done(); e.stop() }(entry) }
	stops.Wait()
	b.workers.Wait() // no further Add after the original accept loop returned
	close(b.stopWatch)
	if started { <-b.watchDone }
	b.mu.Lock()
	b.receipt.ConnectionsJoined = true
	b.receipt.WatcherJoined = true
	b.mu.Unlock()
}

func (b *ManagedBridge) acceptLoopManaged() {
	defer close(b.acceptDone)
	for {
		conn, err := b.listener.AcceptTCP()
		if err != nil {
			b.mu.Lock(); stopping := b.closing; b.mu.Unlock()
			if !stopping { b.record(err); b.beginClose() }
			return
		}
		ctx, cancel := context.WithCancel(log.ContextWithNewID(b.ctx))
		entry := &managedBridgeConn{bridge: b, ctx: ctx, cancel: cancel, conn: &managedBridgeSocket{Conn: conn}}
		b.mu.Lock()
		b.entries[entry] = struct{}{}
		b.workers.Add(1)
		b.mu.Unlock()
		go entry.run()
	}
}

type managedBridgeSocket struct {
	net.Conn
	once sync.Once
	closeError error
}
func (c *managedBridgeSocket) Close() error { c.once.Do(func() { c.closeError = c.Conn.Close() }); return c.closeError }
func (c *managedBridgeSocket) Upstream() any { return c.Conn }
// Only write-interface discovery unwraps; full Close still uses this owner.
func (c *managedBridgeSocket) WriterReplaceable() bool { return true }

type managedBridgeConn struct {
	bridge *ManagedBridge
	ctx context.Context
	cancel context.CancelFunc
	conn *managedBridgeSocket
	reader *std_bufio.Reader
	mu sync.Mutex
	stopped bool
	relay io.Closer
	joined <-chan struct{}
	result func() error
}

func (e *managedBridgeConn) stop() {
	e.mu.Lock(); e.stopped = true; relay := e.relay; e.mu.Unlock()
	e.cancel()
	e.conn.Close()
	if relay != nil { relay.Close() }
}

func (e *managedBridgeConn) run() {
	defer e.bridge.workers.Done()
	stopWatch, watchDone := make(chan struct{}), make(chan struct{})
	go func() {
		defer close(watchDone)
		select {
		case <-e.ctx.Done(): e.stop()
		case <-stopWatch:
		}
	}()
	defer func() { close(stopWatch); <-watchDone }()
	defer func() {
		e.cancel()
		closeErr := e.conn.Close()
		e.bridge.mu.Lock()
		e.bridge.receipt.CloseError = errors.Join(e.bridge.receipt.CloseError, closeErr)
		delete(e.bridge.entries, e)
		e.bridge.mu.Unlock()
	}()
	if e.ctx.Err() != nil { e.stop(); return }
	e.reader = std_bufio.NewReader(e.conn)
	err := socks.HandleConnectionEx(e.ctx, e.conn, e.reader, e.bridge.authenticator, e, e, 0, M.SocksaddrFromNet(e.conn.RemoteAddr()), nil)
	if err != nil {
		e.bridge.record(err)
		// Legacy SOCKS authentication errors may contain attempted credentials;
		// retain the original error in the owner, never emit it to a trace.
		e.bridge.logger.DebugContext(e.ctx, e.bridge.tag, " SOCKS handshake ended")
	}
	e.mu.Lock(); joined, result := e.joined, e.result; e.mu.Unlock()
	if joined != nil { <-joined; e.bridge.record(result()) }
}

func (e *managedBridgeConn) NewConnectionEx(ctx context.Context, conn net.Conn, source, destination M.Socksaddr, onClose N.CloseHandlerFunc) {
	e.mu.Lock()
	if e.stopped {
		e.mu.Unlock()
		if onClose != nil { onClose(context.Canceled) }
		return
	}
	// The SOCKS reader may already hold application bytes. Keep that exact
	// reader in the relay instead of discarding bytes read past the handshake.
	conn = &managedBufferedConn{Conn: conn, reader: e.reader}
	metadata := adapter.InboundContext{Source: source, Destination: destination, Network: N.NetworkTCP}
	e.relay, e.joined, e.result = e.bridge.connection.NewTorConnection(ctx, e.bridge.dialer, conn, metadata, onClose)
	e.mu.Unlock()
}

// This is invoked by the existing SOCKS PacketListener hook before a UDP
// socket, association, packet buffer or association goroutine exists.
func (e *managedBridgeConn) ListenPacket(_ net.ListenConfig, _ context.Context, _, _ string) (net.PacketConn, error) {
	err := E.New("managed Tor upstream bridge supports SOCKS CONNECT only")
	writeErr := socks5.WriteResponse(e.conn, socks5.Response{ReplyCode: socks5.ReplyCodeUnsupported})
	return nil, errors.Join(err, writeErr)
}

func (e *managedBridgeConn) NewPacketConnectionEx(_ context.Context, conn N.PacketConn, _, _ M.Socksaddr, onClose N.CloseHandlerFunc) {
	// Defensive unreachable branch; no managed UDP packet producer exists.
	err := E.New("managed Tor UDP connection forbidden")
	closeErr := conn.Close()
	e.bridge.record(errors.Join(err, closeErr))
	if onClose != nil { onClose(err) }
}

// Handshake reporting still traverses to the original LazyConn. Only reads
// retain the original SOCKS reader and its already buffered application data.
type managedBufferedConn struct {
	net.Conn
	reader *std_bufio.Reader
}
func (c *managedBufferedConn) Read(p []byte) (int, error) { return c.reader.Read(p) }
func (c *managedBufferedConn) Upstream() any { return c.Conn }
func (c *managedBufferedConn) ReaderReplaceable() bool { return false }
func (c *managedBufferedConn) WriterReplaceable() bool { return true }
