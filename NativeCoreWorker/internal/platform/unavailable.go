package platform

import (
	"context"
	"errors"
	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/control"
	"github.com/sagernet/sing/common/x/list"
)

// No nil-success producer. Production OS producers are a required integration
// surface. They fail explicitly while isolated tests install SyntheticHost.
type UnavailableHost struct{}

func (UnavailableHost) Handle(_ context.Context, r Request, _ any) (any, error) {
	if r.Method == ReadSystemSSHHostKey {
		return nil, ErrProtected
	}
	return nil, ErrUnavailable
}

type unavailableMonitor struct{ err error }

func (u *unavailableMonitor) Start() error                         { return u.err }
func (u *unavailableMonitor) Close() error                         { return nil } // no resource was created
func (u *unavailableMonitor) DefaultInterface() *control.Interface { return nil }
func (u *unavailableMonitor) OverrideAndroidVPN() bool             { return false }
func (u *unavailableMonitor) AndroidVPNEnabled() bool              { return false }
func (u *unavailableMonitor) RegisterCallback(tun.DefaultInterfaceUpdateCallback) *list.Element[tun.DefaultInterfaceUpdateCallback] {
	return nil
}
func (u *unavailableMonitor) UnregisterCallback(*list.Element[tun.DefaultInterfaceUpdateCallback]) {}
func (u *unavailableMonitor) RegisterMyInterface(string)                                           {}
func (u *unavailableMonitor) MyInterfaces() []string                                               { return nil }

var _ = errors.Is
