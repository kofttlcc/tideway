package control

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/textproto"
	"strings"
	"sync"
)

// ManagedCloseReceipt describes only this controller's original owners. A
// returned Close error or an unjoined owner must not be promoted to Tor-wide
// completion. The original socket is never exposed or closed a second time.
type ManagedCloseReceipt struct {
	ReaderJoined, WriterJoined, SubscriptionsJoined, SocketClosed bool
	FirstError, CloseError error
}

// ManagedConn is the opt-in controller used by the managed Tor caller. The
// private legacy Conn is used only as the existing response decoder; none of
// its synchronous readers, event loops, or Close methods are invoked here.
type ManagedConn struct {
	mu sync.Mutex
	raw net.Conn
	decoder *Conn
	pending *managedRequest
	closing bool
	terminalAcknowledged bool
	stop chan struct{}
	readerDone chan struct{}
	socketDone chan struct{}
	writerDone chan struct{}
	socketReturned bool
	socketError error
	readError error
	firstError error
	firstCloseWaitError error
	subscriptionCloseError error
	subscriptionClosers int
	subscriptions map[*ManagedSubscription]struct{}
	ownedSubscriptions map[*ManagedSubscription]struct{}
	subscriptionChange chan struct{}
	subscriptionGate chan struct{}
	authGate chan struct{}
	authenticated bool
}

type managedRequest struct {
	command string
	terminal bool
	done chan struct{}
	writeDone chan struct{}
	writeReturned, responseReceived, completed bool
	response *Response
	writeError, responseError error
}

type managedErrors struct {
	first error
	later []error
}

func (e *managedErrors) Error() string {
	text := e.first.Error()
	for _, later := range e.later { text += "; subsequent cleanup: " + later.Error() }
	return text
}

func (e *managedErrors) Unwrap() error { return e.first }

func combineManagedErrors(values ...error) error {
	var present []error
	for _, value := range values { if value != nil { present = append(present, value) } }
	if len(present) == 0 { return nil }
	if len(present) == 1 { return present[0] }
	return &managedErrors{first: present[0], later: present[1:]}
}

func managedContext(ctx context.Context) context.Context {
	if ctx == nil { return context.Background() }
	return ctx
}

func managedDone(ch <-chan struct{}) bool {
	select { case <-ch: return true; default: return false }
}

// NewManagedConn transfers ownership of conn before starting its sole reader.
// Even an invalid nil input returns an inspectable owner, never a raw socket.
func NewManagedConn(conn net.Conn) *ManagedConn {
	noWriter := make(chan struct{})
	close(noWriter)
	c := &ManagedConn{
		raw: conn, stop: make(chan struct{}), readerDone: make(chan struct{}),
		socketDone: make(chan struct{}), writerDone: noWriter,
		subscriptions: make(map[*ManagedSubscription]struct{}),
		ownedSubscriptions: make(map[*ManagedSubscription]struct{}),
		subscriptionChange: make(chan struct{}, 1), subscriptionGate: make(chan struct{}, 1),
		authGate: make(chan struct{}, 1),
	}
	c.subscriptionGate <- struct{}{}
	c.authGate <- struct{}{}
	if conn == nil {
		c.firstError = errors.New("managed control socket missing")
		c.socketError = c.firstError
		c.closing, c.socketReturned = true, true
		close(c.stop); close(c.readerDone); close(c.socketDone)
		return c
	}
	c.decoder = NewConn(textproto.NewConn(conn))
	go c.readResponses()
	return c
}

func (c *ManagedConn) remember(err error) {
	if err == nil { return }
	c.mu.Lock()
	if c.firstError == nil { c.firstError = err }
	c.mu.Unlock()
}

func (c *ManagedConn) closedErrorLocked() error {
	if c.firstError != nil { return c.firstError }
	if c.socketError != nil { return c.socketError }
	return errors.New("managed control connection is closing")
}

// Request never queues behind another request: the Tor wire has no request
// identifier. Once registered, this exact pending slot survives a caller's
// timeout, partial write, or early response until both the original writer and
// original reply (or socket close) have returned. A later request cannot borrow
// the slot, and no command is replayed.
func (c *ManagedConn) Request(ctx context.Context, format string, args ...interface{}) (*Response, error) {
	return c.request(ctx, false, fmt.Sprintf(format, args...))
}

func (c *ManagedConn) request(ctx context.Context, terminal bool, command string) (*Response, error) {
	ctx = managedContext(ctx)
	if err := ctx.Err(); err != nil { return nil, err }
	// Managed callers issue one command, not a pipelined or data-block command.
	// Preserve the caller's bytes; unsupported framing is rejected, not cleaned.
	if command == "" || strings.ContainsAny(command, "\r\n\x00") {
		return nil, errors.New("managed control requires one complete command line")
	}
	c.mu.Lock()
	if c.closing || c.terminalAcknowledged {
		err := c.closedErrorLocked(); c.mu.Unlock(); return nil, err
	}
	if c.pending != nil {
		c.mu.Unlock()
		return nil, errors.New("managed control original request is still pending; no later dispatch")
	}
	if err := ctx.Err(); err != nil { c.mu.Unlock(); return nil, err }
	pending := &managedRequest{command: command, terminal: terminal, done: make(chan struct{}), writeDone: make(chan struct{})}
	c.pending, c.writerDone = pending, pending.writeDone
	c.mu.Unlock()
	go c.writeRequest(pending)
	select {
	case <-pending.done:
		return pending.response, combineManagedErrors(pending.writeError, pending.responseError)
	case <-ctx.Done():
		// Prefer a fully observed result if it won the same boundary. Otherwise
		// record the original timeout without releasing the pending wire slot.
		if managedDone(pending.done) { return pending.response, combineManagedErrors(pending.writeError, pending.responseError) }
		c.remember(ctx.Err())
		return nil, ctx.Err()
	}
}

func (c *ManagedConn) finishPendingLocked(pending *managedRequest) {
	if pending != c.pending || pending.completed || !pending.writeReturned || (!pending.responseReceived && !c.socketReturned) { return }
	if !pending.responseReceived { pending.responseError = c.closedErrorLocked() }
	pending.completed = true
	close(pending.done)
	if !c.closing && !c.terminalAcknowledged { c.pending = nil }
}

func (c *ManagedConn) writeRequest(pending *managedRequest) {
	bytes := []byte(pending.command + "\r\n")
	var first error
	defer func() {
		// Failure closes dispatch before this pending slot can be completed.
		// All shutdown work owned by this writer runs before its final return
		// boundary; a received reply cannot admit a successor in that interval.
		if first != nil { c.beginClose(first) }
		c.mu.Lock()
		pending.writeReturned, pending.writeError = true, first
		c.finishPendingLocked(pending)
		// Last state publication while still holding the dispatch lock. There
		// is no owner work after this signal, only releasing that lock/returning.
		close(pending.writeDone)
		c.mu.Unlock()
	}()
	for offset := 0; offset < len(bytes); {
		c.mu.Lock(); closing := c.closing; c.mu.Unlock()
		if closing { first = errors.New("managed control original writer interrupted by close"); break }
		count, err := c.raw.Write(bytes[offset:])
		if count < 0 || count > len(bytes)-offset { first = errors.New("managed control writer returned an invalid byte count"); break }
		offset += count
		if err != nil { first = err; break }
		if count == 0 { first = errors.New("managed control writer made no progress"); break }
	}
}

func (c *ManagedConn) readResponses() {
	defer close(c.readerDone)
	for {
		response, err := c.decoder.ReadResponse()
		if err != nil {
			c.mu.Lock()
			c.readError = err
			wasClosing := c.closing
			terminalAcknowledged := c.terminalAcknowledged
			c.mu.Unlock()
			// Only the explicitly marked HALT's successful reply authorizes an
			// orderly peer EOF. Preserve the raw read result above; unrelated
			// EOF (even with no pending request) remains a transport failure.
			expectedEnd := terminalAcknowledged && errors.Is(err, io.EOF)
			if (wasClosing && errors.Is(err, net.ErrClosed)) || expectedEnd { c.beginClose(nil) } else { c.beginClose(err) }
			return
		}
		if response.IsAsync() {
			if err = c.dispatchEvent(response); err != nil { c.beginClose(err); return }
			continue
		}
		c.mu.Lock()
		pending := c.pending
		if c.closing && (pending == nil || pending.completed) {
			// A buffered reply after terminal close cannot mutate an already
			// published request result or be assigned to another request.
			c.mu.Unlock(); return
		}
		if pending == nil || pending.responseReceived {
			c.mu.Unlock()
			c.beginClose(errors.New("managed control received a response without its original pending request"))
			return
		}
		pending.response, pending.responseReceived = response, true
		if !response.IsOk() {
			pending.responseError = response.Err
			if c.firstError == nil { c.firstError = response.Err }
		}
		terminalAccepted := pending.terminal && response.IsOk()
		if terminalAccepted { c.terminalAcknowledged = true }
		c.finishPendingLocked(pending)
		c.mu.Unlock()
		// Dispatch was closed atomically with accepting this exact reply.
		// Reuse the same socket owner, without issuing QUIT or another HALT.
		if terminalAccepted { c.beginClose(nil) }
	}
}

// beginClose owns the only raw.Close call. It does not wait for a protocol
// command or a reader lock; closing the original socket wakes its I/O owners.
func (c *ManagedConn) beginClose(first error) {
	c.mu.Lock()
	if first != nil && c.firstError == nil { c.firstError = first }
	if c.closing { c.mu.Unlock(); return }
	c.closing = true
	close(c.stop)
	subscriptions := make([]*ManagedSubscription, 0, len(c.ownedSubscriptions))
	for subscription := range c.ownedSubscriptions { subscriptions = append(subscriptions, subscription) }
	c.subscriptions = make(map[*ManagedSubscription]struct{})
	c.mu.Unlock()
	for _, subscription := range subscriptions { subscription.stopSending(nil) }
	go func() {
		err := c.raw.Close()
		c.mu.Lock()
		c.socketError, c.socketReturned = err, true
		if c.pending != nil { c.finishPendingLocked(c.pending) }
		c.mu.Unlock()
		close(c.socketDone)
	}()
}

func (c *ManagedConn) closeReceipt() ManagedCloseReceipt {
	c.mu.Lock()
	defer c.mu.Unlock()
	return ManagedCloseReceipt{
		ReaderJoined: managedDone(c.readerDone), WriterJoined: managedDone(c.writerDone),
		SubscriptionsJoined: len(c.ownedSubscriptions) == 0 && c.subscriptionClosers == 0,
		SocketClosed: managedDone(c.socketDone) && c.socketError == nil,
		FirstError: c.firstError,
		CloseError: combineManagedErrors(c.socketError, c.subscriptionCloseError),
	}
}

func waitManaged(ctx context.Context, done <-chan struct{}) error {
	if managedDone(done) { return nil }
	select { case <-done: return nil; case <-ctx.Done(): return ctx.Err() }
}

func (c *ManagedConn) Close(ctx context.Context) (ManagedCloseReceipt, error) {
	ctx = managedContext(ctx)
	c.beginClose(nil)
	c.mu.Lock(); writerDone := c.writerDone; c.mu.Unlock()
	var waitError error
	for _, done := range []<-chan struct{}{c.socketDone, c.readerDone, writerDone} {
		if err := waitManaged(ctx, done); err != nil { waitError = err; break }
	}
	for waitError == nil {
		c.mu.Lock(); remaining := len(c.ownedSubscriptions) + c.subscriptionClosers; c.mu.Unlock()
		if remaining == 0 { break }
		select { case <-c.subscriptionChange: case <-ctx.Done(): waitError = ctx.Err() }
	}
	if waitError != nil {
		c.mu.Lock(); if c.firstCloseWaitError == nil { c.firstCloseWaitError = waitError }; c.mu.Unlock()
	}
	receipt := c.closeReceipt()
	return receipt, combineManagedErrors(receipt.FirstError, receipt.CloseError, waitError)
}
