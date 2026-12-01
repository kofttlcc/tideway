package mux

import (
	"context"
	"errors"
	"io"
	"net"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

type blockingDialer struct {
	dialFunc func(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error)
}

func (d *blockingDialer) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	return d.dialFunc(ctx, network, destination)
}

func (d *blockingDialer) ListenPacket(ctx context.Context, destination M.Socksaddr) (net.PacketConn, error) {
	return nil, errors.New("unsupported")
}

func TestClientCloseUnblocksBlackholeDialImmediately(t *testing.T) {
	var dialCount atomic.Int32
	dialStarted := make(chan struct{})
	var startOnce sync.Once

	client, err := NewClient(Options{
		Logger:   logger.NOP(),
		Protocol: "h2mux",
		Dialer: &blockingDialer{
			dialFunc: func(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
				dialCount.Add(1)
				startOnce.Do(func() { close(dialStarted) })
				<-ctx.Done()
				return nil, ctx.Err()
			},
		},
	})
	if err != nil {
		t.Fatalf("NewClient: %v", err)
	}

	dialDone := make(chan error, 1)
	go func() {
		_, dialErr := client.DialContext(context.Background(), N.NetworkTCP, M.ParseSocksaddrHostPort("127.0.0.1", 443))
		dialDone <- dialErr
	}()

	select {
	case <-dialStarted:
	case <-time.After(time.Second):
		t.Fatal("dial did not start")
	}

	startClose := time.Now()
	if err := client.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}
	if elapsed := time.Since(startClose); elapsed >= 500*time.Millisecond {
		t.Fatalf("Close blocked too long: %v", elapsed)
	}

	select {
	case dialErr := <-dialDone:
		if dialErr == nil {
			t.Fatal("expected DialContext error after Close")
		}
	case <-time.After(500 * time.Millisecond):
		t.Fatal("DialContext did not abort within 500ms after Close")
	}

	if got := dialCount.Load(); got != 1 {
		t.Fatalf("expected 1 dial attempt without retry after Close, got %d", got)
	}
}

type testServiceHandler struct{}

func (h *testServiceHandler) NewConnectionEx(ctx context.Context, conn net.Conn, source M.Socksaddr, destination M.Socksaddr, onClose N.CloseHandlerFunc) {
	N.CloseOnHandshakeFailure(conn, onClose, nil)
	_ = conn.Close()
}

func (h *testServiceHandler) NewPacketConnectionEx(ctx context.Context, conn N.PacketConn, source M.Socksaddr, destination M.Socksaddr, onClose N.CloseHandlerFunc) {
	N.CloseOnHandshakeFailure(conn, onClose, nil)
	_ = conn.Close()
}

func TestClientResetUnblocksWithoutHoldingLockAndRecoversNewGeneration(t *testing.T) {
	var dialCount atomic.Int32
	attempt0Started := make(chan struct{})
	attempt0Canceled := make(chan struct{})

	// Start an in-memory h2mux server for attempt 1 after Reset.
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.Listen: %v", err)
	}
	defer ln.Close()

	srv, err := NewService(ServiceOptions{
		Logger:    logger.NOP(),
		HandlerEx: &testServiceHandler{},
	})
	if err != nil {
		t.Fatalf("NewService: %v", err)
	}
	go func() {
		for {
			c, acceptErr := ln.Accept()
			if acceptErr != nil {
				return
			}
			go func(conn net.Conn) {
				srv.NewConnectionEx(context.Background(), conn, M.Socksaddr{}, M.Socksaddr{}, nil)
			}(c)
		}
	}()

	client, err := NewClient(Options{
		Logger:   logger.NOP(),
		Protocol: "h2mux",
		Dialer: &blockingDialer{
			dialFunc: func(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
				n := dialCount.Add(1)
				if n == 1 {
					close(attempt0Started)
					<-ctx.Done()
					close(attempt0Canceled)
					return nil, ctx.Err()
				}
				var d net.Dialer
				return d.DialContext(ctx, "tcp", ln.Addr().String())
			},
		},
	})
	if err != nil {
		t.Fatalf("NewClient: %v", err)
	}
	defer client.Close()

	dialDone := make(chan error, 1)
	go func() {
		c, dialErr := client.DialContext(context.Background(), N.NetworkTCP, M.ParseSocksaddrHostPort("example.com", 443))
		if c != nil {
			_ = c.Close()
		}
		dialDone <- dialErr
	}()

	select {
	case <-attempt0Started:
	case <-time.After(time.Second):
		t.Fatal("attempt 0 did not start")
	}

	resetStart := time.Now()
	client.Reset()
	if elapsed := time.Since(resetStart); elapsed >= 500*time.Millisecond {
		t.Fatalf("Reset blocked too long while dial in flight: %v", elapsed)
	}

	select {
	case <-attempt0Canceled:
	case <-time.After(500 * time.Millisecond):
		t.Fatal("Reset did not cancel in-flight dial within 500ms")
	}

	select {
	case dialErr := <-dialDone:
		if dialErr != nil {
			t.Fatalf("expected second generation dial after Reset to succeed, got: %v", dialErr)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("DialContext did not finish after Reset")
	}
}

func TestClientResetDuringBlockedHandshakeClosesOrphanConn(t *testing.T) {
	handshakeEntered := make(chan struct{})
	var serverPipe net.Conn
	var pipeMu sync.Mutex
	defer func() {
		pipeMu.Lock()
		if serverPipe != nil {
			_ = serverPipe.Close()
		}
		pipeMu.Unlock()
	}()

	client, err := NewClient(Options{
		Logger:   logger.NOP(),
		Protocol: "h2mux",
		Dialer: &blockingDialer{
			dialFunc: func(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
				c1, c2 := net.Pipe()
				pipeMu.Lock()
				serverPipe = c2
				pipeMu.Unlock()
				// Leave c2 unread so NewClientConn blocks inside newClientSession handshake until Close().
				close(handshakeEntered)
				return c1, nil
			},
		},
	})
	if err != nil {
		t.Fatalf("NewClient: %v", err)
	}

	dialDone := make(chan error, 1)
	go func() {
		_, dialErr := client.DialContext(context.Background(), N.NetworkTCP, M.ParseSocksaddrHostPort("127.0.0.1", 443))
		dialDone <- dialErr
	}()

	select {
	case <-handshakeEntered:
	case <-time.After(time.Second):
		t.Fatal("dial did not reach handshake")
	}

	// Give newClientSession a brief moment to enter handshake read.
	time.Sleep(20 * time.Millisecond)

	closeStart := time.Now()
	if err := client.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}
	if elapsed := time.Since(closeStart); elapsed >= 500*time.Millisecond {
		t.Fatalf("Close blocked during handshake: %v", elapsed)
	}

	select {
	case dialErr := <-dialDone:
		if dialErr == nil {
			t.Fatal("expected DialContext failure on Close")
		}
	case <-time.After(500 * time.Millisecond):
		t.Fatal("DialContext did not return within 500ms after Close during handshake")
	}

	client.access.Lock()
	remaining := client.connections.Len()
	client.access.Unlock()
	if remaining != 0 {
		t.Fatalf("expected 0 orphan connections in client, got %d", remaining)
	}
}

func TestClientConcurrentDialResetCloseRace(t *testing.T) {
	client, err := NewClient(Options{
		Logger:   logger.NOP(),
		Protocol: "h2mux",
		Dialer: &blockingDialer{
			dialFunc: func(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
				select {
				case <-ctx.Done():
					return nil, ctx.Err()
				case <-time.After(20 * time.Millisecond):
					c1, c2 := net.Pipe()
					go func() {
						_, _ = io.Copy(io.Discard, c2)
					}()
					go func() {
						time.Sleep(30 * time.Millisecond)
						_ = c2.Close()
					}()
					return c1, nil
				}
			},
		},
	})
	if err != nil {
		t.Fatalf("NewClient: %v", err)
	}

	var wg sync.WaitGroup
	for i := 0; i < 16; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			ctx, cancel := context.WithTimeout(context.Background(), 200*time.Millisecond)
			defer cancel()
			c, dialErr := client.DialContext(ctx, N.NetworkTCP, M.ParseSocksaddrHostPort("127.0.0.1", 443))
			if dialErr == nil && c != nil {
				_ = c.Close()
			}
		}()
	}
	wg.Add(1)
	go func() {
		defer wg.Done()
		for i := 0; i < 5; i++ {
			time.Sleep(10 * time.Millisecond)
			client.Reset()
		}
	}()
	time.Sleep(35 * time.Millisecond)
	if err := client.Close(); err != nil {
		t.Fatalf("Close: %v", err)
	}
	wg.Wait()
}
