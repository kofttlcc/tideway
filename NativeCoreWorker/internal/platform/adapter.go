package platform

import (
	"context"
	"errors"
	"net/netip"
	"reflect"
	"sync"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/logger"
)

type Platform struct {
	Gate      *Gate
	Ledger    *Ledger
	mu        sync.Mutex
	manager   adapter.NetworkManager
	resources []closeable
	defaults  []*DefaultMonitor
	neighbors []*NeighborMonitor
	closing   bool
}

func New(id Identity, h Host) (*Platform, error) {
	g, e := NewGate(id, h)
	if e != nil {
		return nil, e
	}
	ledger := NewLedger(id)
	if r, ok := h.(interface {
		ResourceLedger() *Ledger
		BindGate(*Gate)
	}); ok {
		ledger = r.ResourceLedger()
		if ledger.id != id {
			return nil, ErrStale
		}
		r.BindGate(g)
	}
	p := &Platform{Gate: g, Ledger: ledger}
	if lifecycle, ok := h.(closeable); ok {
		p.resources = append(p.resources, lifecycle)
	}
	return p, nil
}

func (p *Platform) call(ctx context.Context, m Method, in any) (any, error) {
	return p.Gate.Call(ctx, p.Gate.id, m, in)
}
func (p *Platform) flag(m Method) bool {
	v, e := typed[bool](p.call(context.Background(), m, nil))
	if e != nil {
		p.Gate.record("", m, "unavailable", e)
	}
	return e == nil && v
}
func (p *Platform) own(c closeable) error {
	if c == nil {
		return ErrUnknown
	}
	p.mu.Lock()
	if p.closing || !p.Gate.Active() {
		p.mu.Unlock()
		e := c.Close()
		if e != nil {
			p.Gate.MarkDirty("lateResourceCleanup")
		}
		return ErrClosed
	}
	p.resources = append(p.resources, c)
	p.mu.Unlock()
	return nil
}
func (p *Platform) Initialize(n adapter.NetworkManager) error {
	if n == nil {
		return errors.New("nilNetworkManager")
	}
	p.mu.Lock()
	if p.manager != nil && p.manager != n {
		p.mu.Unlock()
		return ErrStale
	}
	p.mu.Unlock()
	_, e := p.call(context.Background(), Initialize, InitRequest{n})
	if e != nil {
		return e
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.closing {
		return ErrClosed
	}
	if p.manager != nil && p.manager != n {
		return ErrStale
	}
	p.manager = n
	return nil
}
func (p *Platform) UsePlatformAutoDetectInterfaceControl() bool {
	return p.flag(UsePlatformAutoDetectInterfaceControl)
}
func (p *Platform) AutoDetectInterfaceControl(fd int) error {
	return p.Gate.Borrow(context.Background(), p.Gate.id, fd)
}
func (p *Platform) UsePlatformInterface() bool { return p.flag(UsePlatformInterface) }
func (p *Platform) OpenInterface(o *tun.Options, opts option.TunPlatformOptions) (tun.Tun, error) {
	if o == nil {
		return nil, errors.New("nilNativeOptions")
	}
	v, e := typed[tun.Tun](p.call(context.Background(), OpenInterface, InterfaceRequest{o, opts}))
	if e != nil {
		return nil, e
	}
	if v == nil {
		return nil, ErrUnavailable
	}
	if e = p.own(v); e != nil {
		return nil, e
	}
	return v, nil
}
func (p *Platform) ProcessPlatformOptions(o option.TunPlatformOptions) error {
	_, e := p.call(context.Background(), ProcessPlatformOptions, o)
	return e
}
func (p *Platform) UsePlatformDefaultInterfaceMonitor() bool {
	return p.flag(UsePlatformDefaultInterfaceMonitor)
}
func (p *Platform) CreateDefaultInterfaceMonitor(l logger.Logger) tun.DefaultInterfaceMonitor {
	s, e := typed[Stream](p.call(context.Background(), CreateDefaultInterfaceMonitor, DefaultMonitorRequest{l}))
	if e != nil {
		p.Gate.record("", CreateDefaultInterfaceMonitor, "unavailable", e)
		return &unavailableMonitor{err: e}
	}
	m := NewDefaultMonitor(p.Gate, s)
	if e = p.own(m); e != nil {
		return &unavailableMonitor{err: e}
	}
	p.mu.Lock()
	p.defaults = append(p.defaults, m)
	p.mu.Unlock()
	return m
}
func (p *Platform) UsePlatformNetworkInterfaces() bool { return p.flag(UsePlatformNetworkInterfaces) }
func (p *Platform) NetworkInterfaces() ([]adapter.NetworkInterface, error) {
	return typed[[]adapter.NetworkInterface](p.call(context.Background(), NetworkInterfaces, nil))
}
func (p *Platform) UnderNetworkExtension() bool { return p.flag(UnderNetworkExtension) }
func (p *Platform) NetworkExtensionIncludeAllNetworks() bool {
	return p.flag(NetworkExtensionIncludeAllNetworks)
}
func (p *Platform) ClearDNSCache() {
	_, e := p.call(context.Background(), ClearDNSCache, nil)
	if e != nil {
		p.Gate.record("", ClearDNSCache, "unavailable", e)
	}
}
func (p *Platform) RequestPermissionForWIFIState() error {
	_, e := p.call(context.Background(), RequestPermissionForWIFIState, nil)
	return e
}
func (p *Platform) ReadWIFIState(ctx context.Context) adapter.WIFIState {
	v, e := typed[adapter.WIFIState](p.call(ctx, ReadWIFIState, nil))
	if e != nil {
		p.Gate.record("", ReadWIFIState, "unavailable", e)
	}
	return v
}
func (p *Platform) UsePlatformConnectionOwnerFinder() bool {
	return p.flag(UsePlatformConnectionOwnerFinder)
}
func (p *Platform) FindConnectionOwner(r *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, error) {
	if r == nil {
		return nil, ErrUnknown
	}
	return typed[*adapter.ConnectionOwner](p.call(context.Background(), FindConnectionOwner, r))
}
func (p *Platform) UsePlatformWIFIMonitor() bool  { return p.flag(UsePlatformWIFIMonitor) }
func (p *Platform) UsePlatformNotification() bool { return p.flag(UsePlatformNotification) }
func (p *Platform) SendNotification(n *adapter.Notification) error {
	if n == nil {
		return ErrUnknown
	}
	_, e := p.call(context.Background(), SendNotification, n)
	return e
}
func (p *Platform) CancelNotification(s string, t int32) error {
	_, e := p.call(context.Background(), CancelNotification, CancelNotificationRequest{s, t})
	return e
}
func (p *Platform) MyInterfaceAddress() []netip.Addr {
	v, e := typed[[]netip.Addr](p.call(context.Background(), MyInterfaceAddress, nil))
	if e != nil {
		p.Gate.record("", MyInterfaceAddress, "unavailable", e)
	}
	return v
}
func (p *Platform) UsePlatformNeighborResolver() bool { return p.flag(UsePlatformNeighborResolver) }
func listenerEqual(a, b adapter.NeighborUpdateListener) bool {
	if a == nil || b == nil {
		return false
	}
	ta := reflect.TypeOf(a)
	return ta == reflect.TypeOf(b) && ta.Comparable() && a == b
}
func (p *Platform) StartNeighborMonitor(l adapter.NeighborUpdateListener) error {
	if l == nil || !reflect.TypeOf(l).Comparable() {
		return ErrUnknown
	}
	p.mu.Lock()
	for _, n := range p.neighbors {
		if listenerEqual(n.listener, l) {
			p.mu.Unlock()
			return ErrUnknown
		}
	}
	p.mu.Unlock()
	s, e := typed[Stream](p.call(context.Background(), StartNeighborMonitor, l))
	if e != nil {
		return e
	}
	m, e := NewNeighborMonitor(p.Gate, s, l)
	if e != nil {
		_ = s.Close()
		return e
	}
	if e = p.own(m); e != nil {
		return e
	}
	p.mu.Lock()
	p.neighbors = append(p.neighbors, m)
	p.mu.Unlock()
	return nil
}
func (p *Platform) CloseNeighborMonitor(l adapter.NeighborUpdateListener) error {
	p.mu.Lock()
	var target *NeighborMonitor
	for _, n := range p.neighbors {
		if listenerEqual(n.listener, l) {
			target = n
			break
		}
	}
	p.mu.Unlock()
	if target == nil {
		return ErrUnknown
	}
	e := target.Close()
	p.Gate.record(target.token, CloseNeighborMonitor, "cleanup", e)
	return e
}
func (p *Platform) UsePlatformShell() bool { return p.flag(UsePlatformShell) }
func (p *Platform) CheckPlatformShell() error {
	_, e := p.call(context.Background(), CheckPlatformShell, nil)
	return e
}
func (p *Platform) OpenShellSession(u *adapter.PlatformUser, c string, env []string, term string, r, cols int32) (adapter.ShellSession, error) {
	v, e := typed[adapter.ShellSession](p.call(context.Background(), OpenShellSession, ShellRequest{u, c, env, term, r, cols}))
	if e != nil {
		return nil, e
	}
	if e = p.own(v); e != nil {
		return nil, e
	}
	return v, nil
}
func (p *Platform) LookupUser(s string) (*adapter.PlatformUser, error) {
	return typed[*adapter.PlatformUser](p.call(context.Background(), LookupUser, s))
}
func (p *Platform) LookupSFTPServer() (string, error) {
	return typed[string](p.call(context.Background(), LookupSFTPServer, nil))
}
func (p *Platform) ReadSystemSSHHostKey() ([]byte, error) {
	p.Gate.record("", ReadSystemSSHHostKey, "refused", ErrProtected)
	return nil, ErrProtected
}
func (p *Platform) TailscaleHostname() string {
	v, e := typed[string](p.call(context.Background(), TailscaleHostname, nil))
	if e != nil {
		p.Gate.record("", TailscaleHostname, "unavailable", e)
	}
	return v
}
func (p *Platform) UsePlatformBridge() bool { return p.flag(UsePlatformBridge) }
func (p *Platform) CreateBridge(o adapter.BridgeOptions) (adapter.BridgeSession, error) {
	v, e := typed[adapter.BridgeSession](p.call(context.Background(), CreateBridge, o))
	if e != nil {
		return nil, e
	}
	if e = p.own(v); e != nil {
		return nil, e
	}
	return v, nil
}

type Receipt struct {
	Counts    GateCounts        `json:"counts"`
	Identity  Identity          `json:"identity"`
	InFlight  int               `json:"inFlight"`
	Events    []Event           `json:"events"`
	Dirty     []string          `json:"dirty"`
	FDs       []FDReceipt       `json:"fds"`
	Listeners []ListenerReceipt `json:"listeners"`
	Drained   bool              `json:"drained"`
}

func (p *Platform) Receipt() Receipt {
	a, es, ds := p.Gate.Receipt()
	r := Receipt{Counts: p.Gate.Counts(), Identity: p.Gate.id, InFlight: a, Events: es, Dirty: ds, FDs: p.Ledger.Receipts(), Drained: a == 0 && len(ds) == 0}
	p.mu.Lock()
	defer p.mu.Unlock()
	for _, m := range p.defaults {
		r.Listeners = append(r.Listeners, m.Receipt())
	}
	for _, m := range p.neighbors {
		r.Listeners = append(r.Listeners, m.Receipt())
	}
	for _, c := range p.resources {
		if x, ok := c.(interface{ ExtraFDReceipts() []FDReceipt }); ok {
			r.FDs = append(r.FDs, x.ExtraFDReceipts()...)
		}
	}
	return r
}
func (p *Platform) Close(ctx context.Context) error {
	p.Gate.CloseAdmission()
	p.mu.Lock()
	p.closing = true
	cs := append([]closeable(nil), p.resources...)
	p.mu.Unlock()
	var es []error
	for i := len(cs) - 1; i >= 0; i-- {
		if e := cs[i].Close(); e != nil {
			es = append(es, e)
		}
	}
	if e := p.Gate.Join(ctx); e != nil {
		es = append(es, e)
	}
	if e := p.Ledger.Close(); e != nil {
		es = append(es, e)
	}
	if len(es) > 0 {
		p.Gate.MarkDirty("platformCleanupUnknown")
	}
	return errors.Join(es...)
}

var _ adapter.PlatformInterface = (*Platform)(nil)
