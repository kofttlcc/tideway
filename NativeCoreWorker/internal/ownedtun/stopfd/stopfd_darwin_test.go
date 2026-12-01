//go:build darwin && cgo

package stopfd

import (
	"errors"
	"testing"

	"golang.org/x/sys/unix"
)

func TestStopFDLifecycleSignalAndRevocation(t *testing.T) {
	sf, err := New()
	if err != nil {
		t.Fatalf("New() unexpected error: %v", err)
	}
	if sf == nil {
		t.Fatal("New() returned nil StopFD")
	}

	receipts := sf.Receipts()
	if len(receipts) != 2 {
		t.Fatalf("Receipts() count = %d, want 2", len(receipts))
	}
	for _, r := range receipts {
		if !r.Acquired || !r.Captured || r.Unknown || r.CloseAttempted || r.Closed {
			t.Fatalf("unexpected initial receipt for %s: %+v", r.Side, r)
		}
	}

	if sf.Stopped() {
		t.Fatal("Stopped() should be false initially")
	}

	var buf [1]byte
	err = sf.WithReadDescriptor(func(fd int) error {
		_, readErr := unix.Read(fd, buf[:])
		return readErr
	})
	if !errors.Is(err, unix.EAGAIN) && !errors.Is(err, unix.EWOULDBLOCK) {
		t.Fatalf("expected nonblocking EAGAIN before Stop(), got %v", err)
	}

	if err := sf.Stop(); err != nil {
		t.Fatalf("first Stop() error: %v", err)
	}
	if !sf.Stopped() {
		t.Fatal("Stopped() should be true after Stop()")
	}
	if err := sf.Stop(); err != nil {
		t.Fatalf("second Stop() should be idempotent, got %v", err)
	}

	var n int
	err = sf.WithReadDescriptor(func(fd int) error {
		var readErr error
		n, readErr = unix.Read(fd, buf[:])
		return readErr
	})
	if err != nil || n != 1 || buf[0] != 1 {
		t.Fatalf("unexpected read after Stop(): n=%d buf=%v err=%v", n, buf, err)
	}

	if err := sf.Close(); err != nil {
		t.Fatalf("Close() unexpected error: %v", err)
	}
	if err := sf.Close(); err != nil {
		t.Fatalf("second Close() should remain clean, got %v", err)
	}
	for _, r := range sf.Receipts() {
		if !r.CloseAttempted || !r.Closed || r.CloseCalls != 1 {
			t.Fatalf("unexpected post-close receipt for %s: %+v", r.Side, r)
		}
	}

	if err := sf.WithReadDescriptor(func(int) error { return nil }); err == nil {
		t.Fatal("WithReadDescriptor should fail after Close()")
	}
}
