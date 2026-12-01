//go:build darwin && cgo

package platform

import (
	"context"
	"sync/atomic"
	"testing"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing/common/control"
)

func TestUsePlatformNetworkInterfacesReturnsFalseWithoutObserveDarwin(t *testing.T) {
	id := testPlatformIdentity()
	var observeCalls atomic.Int32
	backend := DarwinReadBackend{
		facts: func() (NativeSystemFacts, error) {
			return NativeSystemFacts{}, nil
		},
		observe: func(context.Context) (DarwinObservation, error) {
			observeCalls.Add(1)
			return DarwinObservation{}, nil
		},
		defaultInterface: func(context.Context) (*control.Interface, error) {
			return nil, nil
		},
		neighbors: func() ([]adapter.NeighborEntry, error) {
			return nil, nil
		},
		owner: func(context.Context, *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
			return nil, SelfOwnerProof{}, ErrUnsupported
		},
	}

	host := newDarwinHost(id, backend)
	defer func() { _ = host.Close() }()

	val, err := host.Handle(context.Background(), Request{Identity: id, Method: UsePlatformNetworkInterfaces}, nil)
	if err != nil {
		t.Fatalf("UsePlatformNetworkInterfaces returned error: %v", err)
	}
	enabled, ok := val.(bool)
	if !ok || enabled {
		t.Fatalf("expected UsePlatformNetworkInterfaces to return false, got %#v", val)
	}
	if got := observeCalls.Load(); got != 0 {
		t.Fatalf("expected 0 ObserveDarwin calls, got %d", got)
	}
}
