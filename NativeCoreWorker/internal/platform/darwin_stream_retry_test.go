//go:build darwin && cgo

package platform

import (
	"context"
	"errors"
	"net"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/sing/common/control"
)

func TestDarwinStreamRetriesTransientErrorsWithoutPoisoningMonitor(t *testing.T) {
	id := testPlatformIdentity()
	host := newDarwinHost(id, realDarwinBackend())
	defer func() { _ = host.Close() }()
	gate, err := NewGate(id, host)
	if err != nil {
		t.Fatalf("NewGate: %v", err)
	}
	defer gate.CloseAdmission()

	var attempts atomic.Int32
	iface := control.Interface{
		Index: 1,
		Name:  "en0",
		MTU:   1500,
		Flags: net.FlagUp,
	}

	stream := NewDarwinStream(id, func(ctx context.Context) (Update, error) {
		n := attempts.Add(1)
		// Fail initially once, succeed, then fail 3 times mid-stream, then recover again.
		switch n {
		case 1, 3, 4, 5:
			return Update{}, errors.New("DarwinNoDefaultRoute")
		default:
			if n == 2 {
				return Update{Interface: &iface}, nil
			}
			updated := iface
			updated.MTU = 1480
			return Update{Interface: &updated}, nil
		}
	})
	stream.retryDelay = 20 * time.Millisecond

	mon := NewDefaultMonitor(gate, stream)
	if err := mon.Start(); err != nil {
		t.Fatalf("DefaultMonitor.Start failed on recoverable first error: %v", err)
	}
	defer func() {
		_ = mon.Close()
	}()

	// Wait through the mid-stream transient blip and recovery.
	deadline := time.Now().Add(4 * time.Second)
	for time.Now().Before(deadline) {
		cur := mon.DefaultInterface()
		if cur != nil && cur.MTU == 1480 {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	cur := mon.DefaultInterface()
	if cur == nil || cur.MTU != 1480 {
		t.Fatalf("expected DefaultMonitor to recover after transient errors and receive MTU=1480, got %+v", cur)
	}
	if !gate.Active() {
		t.Fatalf("expected Gate to remain active (not poisoned by transient stream errors)")
	}
	if receipt := mon.Receipt(); receipt.Error != "" {
		t.Fatalf("expected clean monitor receipt without error, got %+v", receipt)
	}
}

func TestDarwinStreamExhaustsBoundedRetriesAndExits(t *testing.T) {
	id := testPlatformIdentity()
	var attempts atomic.Int32
	transientErr := errors.New("DarwinNoDefaultRoute")

	stream := NewDarwinStream(id, func(ctx context.Context) (Update, error) {
		attempts.Add(1)
		return Update{}, transientErr
	})
	stream.retryDelay = 10 * time.Millisecond
	stream.maxConsecutive = 5

	token := NewToken()
	if err := stream.Bind(id, token); err != nil {
		t.Fatalf("Bind: %v", err)
	}

	_, err := stream.Next(context.Background())
	if !errors.Is(err, transientErr) {
		t.Fatalf("expected Next to return transientErr after bounded exhaustion, got: %v", err)
	}
	if err := stream.Join(context.Background()); !errors.Is(err, transientErr) {
		t.Fatalf("expected Join to return transientErr, got: %v", err)
	}
	if got := attempts.Load(); got != 5 {
		t.Fatalf("expected exactly 5 bounded attempts, got %d", got)
	}
}

func TestDarwinStreamResetsErrorStreakOnSuccess(t *testing.T) {
	id := testPlatformIdentity()
	var attempts atomic.Int32
	iface := control.Interface{Index: 1, Name: "en0", MTU: 1500, Flags: net.FlagUp}

	// Fail 3 times (< maxConsecutive=4), succeed once (resets counter), fail 3 more times, then succeed.
	stream := NewDarwinStream(id, func(ctx context.Context) (Update, error) {
		n := attempts.Add(1)
		switch {
		case n >= 1 && n <= 3:
			return Update{}, errors.New("DarwinNoDefaultRoute")
		case n == 4:
			return Update{Interface: &iface}, nil
		case n >= 5 && n <= 7:
			return Update{}, errors.New("DarwinDefaultInterfaceDown")
		default:
			updated := iface
			updated.MTU = 1400
			return Update{Interface: &updated}, nil
		}
	})
	stream.retryDelay = 10 * time.Millisecond
	stream.maxConsecutive = 4

	token := NewToken()
	if err := stream.Bind(id, token); err != nil {
		t.Fatalf("Bind: %v", err)
	}
	defer func() { _ = stream.Close() }()

	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	u1, err := stream.Next(ctx)
	if err != nil || u1.Interface == nil || u1.Interface.MTU != 1500 {
		t.Fatalf("expected first update MTU=1500, got u=%+v err=%v", u1, err)
	}
	u2, err := stream.Next(ctx)
	if err != nil || u2.Interface == nil || u2.Interface.MTU != 1400 {
		t.Fatalf("expected second update MTU=1400 after streak reset, got u=%+v err=%v", u2, err)
	}
}

func TestDarwinStreamFailsFastOnUnrecoverableErrors(t *testing.T) {
	for _, unrecErr := range []error{ErrStale, ErrUnsupported, ErrPermission} {
		t.Run(unrecErr.Error(), func(t *testing.T) {
			id := testPlatformIdentity()
			var attempts atomic.Int32
			stream := NewDarwinStream(id, func(ctx context.Context) (Update, error) {
				attempts.Add(1)
				return Update{}, unrecErr
			})
			stream.retryDelay = 500 * time.Millisecond
			stream.maxConsecutive = 15

			if err := stream.Bind(id, NewToken()); err != nil {
				t.Fatalf("Bind: %v", err)
			}
			start := time.Now()
			_, err := stream.Next(context.Background())
			if !errors.Is(err, unrecErr) {
				t.Fatalf("expected %v, got %v", unrecErr, err)
			}
			if elapsed := time.Since(start); elapsed >= 250*time.Millisecond {
				t.Fatalf("unrecoverable error waited instead of failing fast: %v", elapsed)
			}
			if got := attempts.Load(); got != 1 {
				t.Fatalf("expected 1 attempt on unrecoverable error, got %d", got)
			}
		})
	}
}

func TestDarwinStreamStopInterruptsBackoffWaitImmediately(t *testing.T) {
	id := testPlatformIdentity()
	enteredBackoff := make(chan struct{})
	var once atomic.Bool

	stream := NewDarwinStream(id, func(ctx context.Context) (Update, error) {
		if once.CompareAndSwap(false, true) {
			close(enteredBackoff)
		}
		return Update{}, errors.New("DarwinNoDefaultRoute")
	})
	// Use a long backoff so only ctx.Done() cancellation allows fast Close().
	stream.retryDelay = 10 * time.Second
	stream.maxConsecutive = 15

	if err := stream.Bind(id, NewToken()); err != nil {
		t.Fatalf("Bind: %v", err)
	}
	<-enteredBackoff
	time.Sleep(15 * time.Millisecond)

	start := time.Now()
	if err := stream.Close(); err != nil {
		t.Fatalf("Close returned error during retry backoff: %v", err)
	}
	if elapsed := time.Since(start); elapsed >= 500*time.Millisecond {
		t.Fatalf("Close took too long interrupting retry backoff: %v", elapsed)
	}
}
