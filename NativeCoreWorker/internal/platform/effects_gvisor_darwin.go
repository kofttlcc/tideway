//go:build darwin && cgo && with_gvisor

package platform

import (
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	"github.com/sagernet/sing-tun"
)

var _ tun.GVisorTun = (*ownedDarwinTUN)(nil)

func (t *ownedDarwinTUN) WritePacket(pkt *stack.PacketBuffer) (int, error) {
	g, ok := t.DarwinTUN.(tun.GVisorTun)
	if !ok {
		return 0, ErrUnsupported
	}
	return g.WritePacket(pkt)
}

func (t *ownedDarwinTUN) NewEndpoint() (stack.LinkEndpoint, stack.NICOptions, error) {
	g, ok := t.DarwinTUN.(tun.GVisorTun)
	if !ok {
		return nil, stack.NICOptions{}, ErrUnsupported
	}
	return g.NewEndpoint()
}
