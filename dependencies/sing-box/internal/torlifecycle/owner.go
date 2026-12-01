// Package torlifecycle is internal accounting for the managed Tor relay only.
package torlifecycle

import (
	"context"
	"errors"
	"net"
	"sync"
)

type ownerKey struct{}

type Scope struct {
	mu sync.Mutex
	closing bool
	active int
	done chan struct{}
	closeErrors []error
}

func New(ctx context.Context) (context.Context, *Scope) {
	s := &Scope{done: make(chan struct{})}
	return context.WithValue(ctx, ownerKey{}, s), s
}

func from(ctx context.Context) *Scope {
	if ctx == nil { return nil }
	s, _ := ctx.Value(ownerKey{}).(*Scope)
	return s
}

func Managed(ctx context.Context) bool { return from(ctx) != nil }

// Begin and CloseAdmission share one lock; no new effect may start after a
// rejected registration. The caller finishes only after its real work returns.
func Begin(ctx context.Context) (func(), bool) {
	s := from(ctx)
	if s == nil { return func() {}, true }
	s.mu.Lock()
	if s.closing { s.mu.Unlock(); return nil, false }
	s.active++
	s.mu.Unlock()
	var once sync.Once
	return func() { once.Do(func() {
		s.mu.Lock()
		s.active--
		if s.closing && s.active == 0 { close(s.done) }
		s.mu.Unlock()
	}) }, true
}

func (s *Scope) CloseAdmission() {
	s.mu.Lock()
	if !s.closing {
		s.closing = true
		if s.active == 0 { close(s.done) }
	}
	s.mu.Unlock()
}

func (s *Scope) Wait() error {
	<-s.done
	s.mu.Lock()
	defer s.mu.Unlock()
	return errors.Join(s.closeErrors...)
}

func RecordClose(ctx context.Context, err error) {
	if err == nil { return }
	if s := from(ctx); s != nil {
		s.mu.Lock(); s.closeErrors = append(s.closeErrors, err); s.mu.Unlock()
	}
}

// OwnConn is applied before manager tracking. Both manager and relay then call
// the same original Close, including its first failure; no numeric-FD retry.
func OwnConn(ctx context.Context, conn net.Conn) net.Conn {
	if conn == nil || !Managed(ctx) { return conn }
	if _, owned := conn.(*ownedConn); owned { return conn }
	return &ownedConn{Conn: conn, ctx: ctx}
}

type ownedConn struct {
	net.Conn
	ctx context.Context
	once sync.Once
	closeError error
}

func (c *ownedConn) Close() error {
	c.once.Do(func() { c.closeError = c.Conn.Close(); RecordClose(c.ctx, c.closeError) })
	return c.closeError
}
func (c *ownedConn) Upstream() any { return c.Conn }
func (c *ownedConn) ReaderReplaceable() bool { return true }
func (c *ownedConn) WriterReplaceable() bool { return true }
