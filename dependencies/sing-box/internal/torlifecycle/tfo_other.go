//go:build !darwin

package torlifecycle

import (
	"context"
	"errors"
	"net"

	tfo "github.com/database64128/tfo-go/v2"
)

// The only reviewed managed payload implementation is Darwin. No socket,
// callback, resolver, watcher or fallback is entered on another platform.
func DialTFO(ctx context.Context, d *tfo.Dialer, network, address string, payload []byte) (net.Conn, error) {
	return nil, errors.New("managed Tor TFO is unsupported outside Darwin")
}
