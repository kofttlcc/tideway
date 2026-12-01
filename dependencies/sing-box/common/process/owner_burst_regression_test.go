package process

import (
	"context"
	"net"
	"net/netip"
	"os"
	"sync"
	"testing"
	"time"

	"github.com/sagernet/sing-box/log"
	N "github.com/sagernet/sing/common/network"
)

func TestBreakSearcherMixedDeadline64SocketBurst(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("non-root euid required")
	}
	searcher, err := NewSearcher(Config{
		Logger: log.NewNOPFactory().NewLogger("burst-poison-test"),
	})
	if err != nil {
		t.Fatalf("NewSearcher: %v", err)
	}
	defer searcher.Close()

	const count = 64
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("Listen: %v", err)
	}
	defer ln.Close()
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			defer c.Close()
		}
	}()

	type addrPair struct {
		src netip.AddrPort
		dst netip.AddrPort
	}
	pairs := make([]addrPair, count)
	for i := 0; i < count; i++ {
		c, err := net.Dial("tcp4", ln.Addr().String())
		if err != nil {
			t.Fatalf("Dial %d: %v", i, err)
		}
		defer c.Close()
		pairs[i] = addrPair{
			src: netip.MustParseAddrPort(c.LocalAddr().String()),
			dst: netip.MustParseAddrPort(c.RemoteAddr().String()),
		}
	}

	// Deterministic cold-cache test directly against findDarwinLibprocOwner
	errs := make([]error, count)
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		ctx, cancel := context.WithTimeout(context.Background(), 200*time.Microsecond)
		defer cancel()
		_, err := findDarwinLibprocOwner(ctx, N.NetworkTCP, pairs[0].src, pairs[0].dst)
		errs[0] = err
	}()
	time.Sleep(50 * time.Microsecond)
	for i := 1; i < count; i++ {
		i := i
		wg.Add(1)
		go func() {
			defer wg.Done()
			ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
			defer cancel()
			_, err := findDarwinLibprocOwner(ctx, N.NetworkTCP, pairs[i].src, pairs[i].dst)
			errs[i] = err
		}()
	}
	wg.Wait()

	for i := 1; i < count; i++ {
		if errs[i] != nil {
			t.Fatalf("healthy libproc caller %d poisoned by 200µs initiator (err[0]=%v): %v", i, errs[0], errs[i])
		}
	}
}
