package dialer

import (
	"context"
	"errors"
	"io"
	"net"
	"os"
	"sync"
	"time"

	"github.com/sagernet/sing-box/internal/torlifecycle"
	M "github.com/sagernet/sing/common/metadata"

	"github.com/database64128/tfo-go/v2"
)

// torSlowOpenConn owns one delayed TFO dial. Its lifetime remains in the Tor
// scope until original dial/I/O and the original visible socket Close return.
// The private Darwin helper also retains its original FD/callback obligations.
type torSlowOpenConn struct {
	dialer *tfo.Dialer
	ctx context.Context
	cancel context.CancelFunc
	network string
	destination M.Socksaddr
	finishLifetime func()
	mu sync.Mutex
	writeMu sync.Mutex
	ops sync.WaitGroup
	conn net.Conn
	firstError error
	closeError error
	created chan struct{}
	dialDone chan struct{}
	closed bool
	closedSignal chan struct{}
	closeOnce sync.Once
	closeDone chan struct{}
	socketCloseStarted bool
	socketCloseDone chan struct{}
	readDeadline time.Time
	writeDeadline time.Time
	deadlineChanged chan struct{}
	dialDeadlineError error
}

func newTorSlowOpenConn(dialer *tfo.Dialer, ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	finish, admitted := torlifecycle.Begin(ctx)
	if !admitted { return nil, context.Canceled }
	dialCtx, cancel := context.WithCancel(ctx)
	return &torSlowOpenConn{
		dialer: dialer, ctx: dialCtx, cancel: cancel, network: network,
		destination: destination, finishLifetime: finish,
		created: make(chan struct{}), dialDone: make(chan struct{}),
		closedSignal: make(chan struct{}), closeDone: make(chan struct{}),
		socketCloseDone: make(chan struct{}), deadlineChanged: make(chan struct{}),
	}, nil
}

func (c *torSlowOpenConn) beginIO() error {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed { return net.ErrClosed }
	c.ops.Add(1)
	return nil
}

func (c *torSlowOpenConn) Read(b []byte) (int, error) {
	if err := c.beginIO(); err != nil { return 0, err }
	defer c.ops.Done()
	for {
		c.mu.Lock()
		if c.closed { c.mu.Unlock(); return 0, net.ErrClosed }
		conn, err := c.conn, c.firstError
		deadline, changed := c.readDeadline, c.deadlineChanged
		c.mu.Unlock()
		if err != nil { return 0, err }
		if conn != nil { return conn.Read(b) }
		var timer *time.Timer
		var expired <-chan time.Time
		if !deadline.IsZero() {
			remaining := time.Until(deadline)
			if remaining <= 0 { return 0, os.ErrDeadlineExceeded }
			timer = time.NewTimer(remaining)
			expired = timer.C
		}
		select {
		case <-c.created:
		case <-changed:
		case <-c.closedSignal:
		case <-c.ctx.Done():
			if timer != nil { timer.Stop() }
			c.mu.Lock(); deadlineErr := c.dialDeadlineError; c.mu.Unlock()
			return 0, errors.Join(c.ctx.Err(), deadlineErr)
		case <-expired:
			// A concurrent extension can invalidate this timer's snapshot.
			c.mu.Lock(); current := c.readDeadline; c.mu.Unlock()
			if !current.IsZero() && !time.Now().Before(current) { return 0, os.ErrDeadlineExceeded }
		}
		if timer != nil { timer.Stop() }
	}
}

func (c *torSlowOpenConn) Write(b []byte) (int, error) {
	if err := c.beginIO(); err != nil { return 0, err }
	defer c.ops.Done()
	// Serializes only publication of the delayed first dial. Later writes use
	// the same original socket without holding the owner lock during I/O.
	c.writeMu.Lock()
	c.mu.Lock()
	if c.closed { c.mu.Unlock(); c.writeMu.Unlock(); return 0, net.ErrClosed }
	if c.firstError != nil { err := c.firstError; c.mu.Unlock(); c.writeMu.Unlock(); return 0, err }
	if c.conn != nil {
		conn := c.conn
		c.mu.Unlock(); c.writeMu.Unlock()
		return conn.Write(b)
	}
	if !c.writeDeadline.IsZero() && !time.Now().Before(c.writeDeadline) {
		c.mu.Unlock(); c.writeMu.Unlock()
		return 0, os.ErrDeadlineExceeded
	}
	if err := c.ctx.Err(); err != nil { c.mu.Unlock(); c.writeMu.Unlock(); return 0, err }
	finish, admitted := torlifecycle.Begin(c.ctx)
	if !admitted { c.mu.Unlock(); c.writeMu.Unlock(); return 0, context.Canceled }
	c.mu.Unlock()
	defer c.writeMu.Unlock()
	defer finish()
	watcherDone := make(chan struct{})
	go c.watchDialDeadline(watcherDone)
	conn, dialErr := torlifecycle.DialTFO(c.ctx, c.dialer, c.network, c.destination.String(), b)
	c.mu.Lock()
	// Preserve an acquired socket before examining a paired error or Close.
	c.conn = conn
	err := errors.Join(dialErr, c.dialDeadlineError)
	if err == nil && c.ctx.Err() != nil { err = c.ctx.Err() }
	if err == nil && c.closed { err = net.ErrClosed }
	if err == nil && conn == nil { err = errors.New("Tor lazy TFO dial returned no socket") }
	if err == nil {
		// Saved deadlines apply to the same original socket before publication.
		// A real SetDeadline failure (including os.ErrInvalid) is not discarded.
		readErr := conn.SetReadDeadline(c.readDeadline)
		writeErr := conn.SetWriteDeadline(c.writeDeadline)
		err = errors.Join(readErr, writeErr)
	}
	c.firstError = err
	closeSocket := conn != nil && (c.closed || err != nil) && !c.socketCloseStarted
	if closeSocket { c.socketCloseStarted = true }
	close(c.created)
	close(c.dialDone)
	c.mu.Unlock()
	if closeSocket {
		c.closeSocket(conn)
		c.mu.Lock(); err = errors.Join(err, c.closeError); c.mu.Unlock()
	}
	<-watcherDone
	if err != nil { return 0, err }
	return len(b), nil
}

// This one watcher belongs to the original first Write. That Write joins it
// before releasing its scope token; changing deadlines never starts a new dial.
func (c *torSlowOpenConn) watchDialDeadline(done chan struct{}) {
	defer close(done)
	for {
		c.mu.Lock(); deadline, changed := c.writeDeadline, c.deadlineChanged; c.mu.Unlock()
		var timer *time.Timer
		var expired <-chan time.Time
		if !deadline.IsZero() {
			timer = time.NewTimer(time.Until(deadline))
			expired = timer.C
		}
		select {
		case <-c.dialDone:
			if timer != nil { timer.Stop() }; return
		case <-c.ctx.Done():
			if timer != nil { timer.Stop() }; return
		case <-changed:
			if timer != nil { timer.Stop() }
		case <-expired:
			c.mu.Lock()
			select {
			case <-c.dialDone: c.mu.Unlock(); return
			default:
			}
			current := c.writeDeadline
			if !current.IsZero() && !time.Now().Before(current) {
				c.dialDeadlineError = os.ErrDeadlineExceeded
				c.cancel()
				c.mu.Unlock()
				return
			}
			c.mu.Unlock()
		}
	}
}

func (c *torSlowOpenConn) closeSocket(conn net.Conn) {
	err := conn.Close()
	c.mu.Lock(); c.closeError = err; c.mu.Unlock()
	close(c.socketCloseDone)
}

func (c *torSlowOpenConn) Close() error {
	c.closeOnce.Do(func() {
		c.mu.Lock()
		c.closed = true
		close(c.closedSignal)
		c.cancel()
		conn := c.conn
		closeSocket := conn != nil && !c.socketCloseStarted
		if closeSocket { c.socketCloseStarted = true }
		c.mu.Unlock()
		if closeSocket { c.closeSocket(conn) }
		// beginIO and this admission barrier share mu, so Wait cannot race a
		// later Add. The first Write also joins its deadline watcher and any
		// late acquired socket's original Close before returning.
		c.ops.Wait()
		c.mu.Lock(); socketStarted := c.socketCloseStarted; c.mu.Unlock()
		if socketStarted { <-c.socketCloseDone }
		c.finishLifetime()
		close(c.closeDone)
	})
	<-c.closeDone
	c.mu.Lock(); defer c.mu.Unlock()
	// The enclosing scope OwnConn records this first close error once.
	return c.closeError
}

func (c *torSlowOpenConn) LocalAddr() net.Addr {
	c.mu.Lock(); conn := c.conn; c.mu.Unlock()
	if conn == nil { return M.Socksaddr{} }
	return conn.LocalAddr()
}

func (c *torSlowOpenConn) RemoteAddr() net.Addr {
	c.mu.Lock(); conn := c.conn; c.mu.Unlock()
	if conn == nil { return M.Socksaddr{} }
	return conn.RemoteAddr()
}

func (c *torSlowOpenConn) setDeadline(deadline time.Time, read, write bool) error {
	if err := c.beginIO(); err != nil { return err }
	defer c.ops.Done()
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed { return net.ErrClosed }
	if read { c.readDeadline = deadline }
	if write { c.writeDeadline = deadline }
	close(c.deadlineChanged)
	c.deadlineChanged = make(chan struct{})
	if c.conn == nil { return nil }
	if read && write { return c.conn.SetDeadline(deadline) }
	if read { return c.conn.SetReadDeadline(deadline) }
	return c.conn.SetWriteDeadline(deadline)
}

func (c *torSlowOpenConn) SetDeadline(t time.Time) error { return c.setDeadline(t, true, true) }
func (c *torSlowOpenConn) SetReadDeadline(t time.Time) error { return c.setDeadline(t, true, false) }
func (c *torSlowOpenConn) SetWriteDeadline(t time.Time) error { return c.setDeadline(t, false, true) }

// Preserve relay half-close without exposing the raw socket to copy bypasses.
// An unused lazy connection has no write half to close; do not dial just for EOF.
func (c *torSlowOpenConn) CloseWrite() error {
	if err := c.beginIO(); err != nil { return err }
	defer c.ops.Done()
	c.mu.Lock(); conn, err := c.conn, c.firstError; c.mu.Unlock()
	if err != nil { return err }
	if conn == nil { return os.ErrInvalid }
	writer, ok := conn.(interface { CloseWrite() error })
	if !ok { return errors.New("Tor lazy socket does not support CloseWrite") }
	return writer.CloseWrite()
}

// Do not let copy optimizations escape this owner's active-I/O accounting.
func (c *torSlowOpenConn) Upstream() any { return nil }
func (c *torSlowOpenConn) ReaderReplaceable() bool { return false }
func (c *torSlowOpenConn) WriterReplaceable() bool { return false }
func (c *torSlowOpenConn) NeedHandshake() bool {
	c.mu.Lock(); defer c.mu.Unlock()
	return c.conn == nil
}
func (c *torSlowOpenConn) WriteTo(w io.Writer) (int64, error) {
	if err := c.beginIO(); err != nil { return 0, err }
	defer c.ops.Done()
	return io.Copy(w, struct{ io.Reader }{c})
}
