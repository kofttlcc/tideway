//go:build darwin && cgo

package rawfile

import (
	"bytes"
	"errors"
	"testing"

	"golang.org/x/sys/unix"
	"local.xiliu/nativeworker/internal/ownedtun/stopfd"
)

type testBorrower struct {
	fd int
}

func (b testBorrower) WithDescriptor(fn func(int) error) error {
	return fn(b.fd)
}

func TestIovecHelpersAndWriteValidation(t *testing.T) {
	v := AppendIovecFromBytes(nil, nil, 1)
	if len(v) != 0 {
		t.Fatalf("expected empty iovec slice for empty bytes, got %d", len(v))
	}

	v = AppendIovecFromBytes(v, []byte("hello"), 1)
	v = AppendIovecFromBytes(v, []byte("world"), 1)
	if len(v) != 1 {
		t.Fatalf("expected coalesced iovec len 1, got %d", len(v))
	}
	if got := bytesFromIovec(v[0]); !bytes.Equal(got, []byte("helloworld")) {
		t.Fatalf("coalesced slice = %q, want %q", got, "helloworld")
	}

	if err := NonBlockingWriteIovec(testBorrower{-1}, nil); err != nil {
		t.Fatalf("empty NonBlockingWriteIovec unexpected error: %v", err)
	}
	oversized := make([]unix.Iovec, MaxIovs+1)
	if err := NonBlockingWriteIovec(testBorrower{-1}, oversized); !errors.Is(err, unix.EINVAL) {
		t.Fatalf("expected EINVAL for >MaxIovs, got %v", err)
	}
}

func TestPollerAndBlockingReadUntilStopped(t *testing.T) {
	if _, err := NewPoller(nil, nil, false); err == nil {
		t.Fatal("NewPoller(nil, nil, false) should fail")
	}

	stop, err := stopfd.New()
	if err != nil {
		t.Fatalf("stopfd.New() failed: %v", err)
	}
	defer stop.Close()

	fds := []int{-1, -1}
	if err := unix.Pipe(fds); err != nil {
		t.Fatalf("unix.Pipe failed: %v", err)
	}
	defer unix.Close(fds[0])
	defer unix.Close(fds[1])
	if err := unix.SetNonblock(fds[0], true); err != nil {
		t.Fatalf("SetNonblock failed: %v", err)
	}

	poller, err := NewPoller(stop, testBorrower{fds[0]}, false)
	if err != nil {
		t.Fatalf("NewPoller failed: %v", err)
	}

	if err := stop.Stop(); err != nil {
		t.Fatalf("stop.Stop() failed: %v", err)
	}

	var buf [64]byte
	n, err := BlockingReadUntilStopped(poller, testBorrower{fds[0]}, buf[:], stop.Stopped)
	if err != nil || n != -1 {
		t.Fatalf("BlockingReadUntilStopped() = (%d, %v), want (-1, nil)", n, err)
	}

	if err := poller.Close(); err != nil {
		t.Fatalf("poller.Close() failed: %v", err)
	}
	r := poller.Receipt()
	if !r.Acquired || !r.CloseAttempted || !r.Closed || r.CloseCalls != 1 {
		t.Fatalf("unexpected poller receipt after close: %+v", r)
	}
}
