//go:build darwin && !cgo

package process

import (
	"context"
	"github.com/sagernet/sing-box/adapter"
	"net/netip"
)

func findDarwinLibprocOwner(ctx context.Context, network string, source, destination netip.AddrPort) (*adapter.ConnectionOwner, error) {
	return nil, ErrNotFound
}
