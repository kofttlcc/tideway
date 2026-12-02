//go:build darwin && cgo

package platform

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"os/user"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	boxroute "github.com/sagernet/sing-box/route"
	"github.com/sagernet/sing/common/control"
	"golang.org/x/net/route"
	"golang.org/x/sys/unix"
)

var ErrFieldUnknown = errors.New("nativeFieldObservationUnknown")

type NICObservation struct {
	Interface   control.Interface `json:"interface"`
	Type        C.InterfaceType   `json:"type"`
	DNSServers  []string          `json:"dnsServers"`
	Gateways    []netip.Addr      `json:"gateways"`
	Expensive   *bool             `json:"expensive"`
	Constrained *bool             `json:"constrained"`
	FieldScope  string            `json:"fieldScope"`
}
type DarwinObservation struct {
	Origin           string                  `json:"origin"`
	Interfaces       []NICObservation        `json:"interfaces"`
	DefaultInterface *control.Interface      `json:"defaultInterface"`
	DefaultError     string                  `json:"defaultError,omitempty"`
	DefaultScope     string                  `json:"defaultScope"`
	System           NativeSystemFacts       `json:"system"`
	Path             NativePathFacts         `json:"path"`
	Neighbors        []adapter.NeighborEntry `json:"neighbors"`
	NeighborError    string                  `json:"neighborError,omitempty"`
	SelfUser         *adapter.PlatformUser   `json:"selfUser,omitempty"`
	SFTPServer       string                  `json:"sftpServer,omitempty"`
	SFTPError        string                  `json:"sftpError,omitempty"`
	Scope            string                  `json:"scope"`
}
type DarwinHost struct {
	mu            sync.Mutex
	wifiLifecycle sync.Mutex
	closed        bool
	id            Identity
	gate          *Gate
	ledger        *Ledger
	manager       adapter.NetworkManager
	wifi          *DarwinStream
	wifiDone      chan struct{}
	ownerProofs     []SelfOwnerProof
	ownerLookupMode atomic.Uint32
	backend         DarwinReadBackend
	effects         *EffectBroker
}

func NewDarwinHost(id Identity) *DarwinHost {
	return newDarwinHost(id, realDarwinBackend())
}
func newDarwinHost(id Identity, backend DarwinReadBackend) *DarwinHost {
	return &DarwinHost{id: id, backend: backend, ledger: NewLedger(id), effects: &EffectBroker{Identity: id, raw: rawDarwinConstructor, producers: productionEffects(id, "", nil)}}
}
func (h *DarwinHost) SetOwnerLookupMode(mode OwnerLookupMode) {
	if h == nil {
		return
	}
	h.ownerLookupMode.Store(uint32(mode))
}
func (h *DarwinHost) OwnerLookupMode() OwnerLookupMode {
	if h == nil {
		return OwnerLookupStrict
	}
	return OwnerLookupMode(h.ownerLookupMode.Load())
}
func (h *DarwinHost) ResourceLedger() *Ledger { return h.ledger }
func (h *DarwinHost) BindGate(g *Gate) {
	h.mu.Lock()
	h.gate = g
	h.effects.markDirty = func(code string) { g.MarkDirty(code); g.CloseAdmission() }
	h.mu.Unlock()
}

var (
	uidNameCacheMu sync.RWMutex
	uidNameCache   = make(map[uint32]string, 16)
)

func lookupUIDName(uid uint32) (string, error) {
	u, e := user.LookupId(strconv.FormatUint(uint64(uid), 10))
	if e != nil {
		return "", e
	}
	return u.Username, nil
}
func lookupUIDNameCached(uid uint32) (string, error) {
	uidNameCacheMu.RLock()
	if name, ok := uidNameCache[uid]; ok {
		uidNameCacheMu.RUnlock()
		return name, nil
	}
	uidNameCacheMu.RUnlock()

	name, err := lookupUIDName(uid)
	if err != nil {
		return "", err
	}
	uidNameCacheMu.Lock()
	if len(uidNameCache) >= 128 {
		clear(uidNameCache)
	}
	uidNameCache[uid] = name
	uidNameCacheMu.Unlock()
	return name, nil
}
func selfUser() (*adapter.PlatformUser, error) {
	name, e := lookupUIDName(uint32(os.Getuid()))
	if e != nil {
		return nil, e
	}
	return nativeUser(name)
}
func sftpDiscovery() (string, error) {
	// Closed OS asset discovery, no execution and no arbitrary wire path.
	for _, path := range []string{"/usr/libexec/sftp-server", "/usr/lib/ssh/sftp-server"} {
		info, e := os.Lstat(path)
		if e != nil {
			if errors.Is(e, os.ErrNotExist) {
				continue
			}
			return "", e
		}
		if info.Mode().IsRegular() && info.Mode()&0111 != 0 {
			return path, nil
		}
	}
	return "", ErrUnsupported
}
func defaultDarwinInterface(ctx context.Context) (*control.Interface, error) {
	if e := ctx.Err(); e != nil {
		return nil, e
	}
	rib, e := route.FetchRIB(unix.AF_UNSPEC, route.RIBTypeRoute, 0)
	if e != nil {
		return nil, e
	}
	if len(rib) > 32*1024*1024 {
		return nil, errors.New("DarwinRouteInventoryOverflow")
	}
	messages, e := route.ParseRIB(route.RIBTypeRoute, rib)
	if e != nil {
		return nil, e
	}
	index, e := defaultGatewayIndex(messages)
	if e != nil {
		return nil, e
	}
	return resolveDefaultGateway(index, net.InterfaceByIndex)
}
func resolveDefaultGateway(index int, lookup func(int) (*net.Interface, error)) (*control.Interface, error) {
	iface, e := lookup(index)
	if e != nil {
		return nil, e
	}
	if iface.Flags&net.FlagUp == 0 {
		return nil, errors.New("DarwinDefaultInterfaceDown")
	}
	value, e := control.InterfaceFromNet(*iface)
	return &value, e
}
func defaultGatewayIndex(messages []route.Message) (int, error) {
	// The fixed native bind contract uses an UP GATEWAY default. macOS may
	// keep its physical gateway scoped when a VPN owns an unscoped link route.
	// App adapter decision: prefer unscoped, then a sole scoped gateway;
	// ambiguous candidates are UNKNOWN, with IPv6 fallback. Upstream instead
	// selects its first matching IPv4 gateway, regardless of IFSCOPE.
	// NWPath observation separately reports the effective VPN/traffic path.
	for _, family := range []int{4, 6} {
		indices, scoped := map[int]bool{}, map[int]bool{}
		for _, raw := range messages {
			m, ok := raw.(*route.RouteMessage)
			if !ok || len(m.Addrs) <= unix.RTAX_NETMASK || m.Flags&unix.RTF_UP == 0 || m.Flags&unix.RTF_GATEWAY == 0 {
				continue
			}
			zero := false
			switch a := m.Addrs[unix.RTAX_DST].(type) {
			case *route.Inet4Addr:
				zero = family == 4 && a.IP == [4]byte{}
			case *route.Inet6Addr:
				zero = family == 6 && a.IP == [16]byte{}
			}
			if !zero {
				continue
			}
			switch mask := m.Addrs[unix.RTAX_NETMASK].(type) {
			case *route.Inet4Addr:
				if mask.IP != [4]byte{} {
					continue
				}
			case *route.Inet6Addr:
				if mask.IP != [16]byte{} {
					continue
				}
			case nil:
			default:
				continue
			}
			if m.Flags&unix.RTF_IFSCOPE != 0 {
				scoped[m.Index] = true
			} else {
				indices[m.Index] = true
			}
		}
		if len(indices) == 0 {
			indices = scoped
		}
		if len(indices) > 1 {
			return 0, errors.New("DarwinDefaultRouteAmbiguous")
		}
		for index := range indices {
			return index, nil
		}
	}
	return 0, errors.New("DarwinNoDefaultRoute")
}
func nics(system NativeSystemFacts, path NativePathFacts) ([]NICObservation, error) {
	all, e := net.Interfaces()
	if e != nil {
		return nil, e
	}
	if len(all) > 256 {
		return nil, errors.New("DarwinNICInventoryOverflow")
	}
	result := make([]NICObservation, 0, len(all))
	for _, iface := range all {
		native, e := control.InterfaceFromNet(iface)
		if e != nil {
			return nil, e
		}
		n := NICObservation{Interface: native, Type: C.InterfaceTypeOther, FieldScope: "getifaddrs/interface ioctl; SystemConfiguration service DNS/router; NWPath cost only when this NIC belongs to observed selected path"}
		switch system.InterfaceTypes[iface.Name] {
		case "IEEE80211":
			n.Type = C.InterfaceTypeWIFI
		case "Ethernet":
			n.Type = C.InterfaceTypeEthernet
		case "WWAN":
			n.Type = C.InterfaceTypeCellular
		}
		if iface.Flags&net.FlagLoopback != 0 {
			f := false
			n.Expensive = &f
			n.Constrained = &f
		}
		for _, p := range path.Interfaces {
			if p.Name == iface.Name && p.Index == iface.Index {
				a, b := path.Expensive, path.Constrained
				n.Expensive = &a
				n.Constrained = &b
			}
		}
		services := map[string]bool{}
		for key, value := range system.Services {
			var name string
			_ = json.Unmarshal(value["InterfaceName"], &name)
			if name != iface.Name {
				continue
			}
			parts := strings.Split(key, "/")
			if len(parts) != 5 {
				continue
			}
			services[parts[3]] = true
			var router string
			_ = json.Unmarshal(value["Router"], &router)
			if router != "" {
				a, e := netip.ParseAddr(router)
				if e != nil {
					return nil, e
				}
				n.Gateways = append(n.Gateways, a)
			}
		}
		for service := range services {
			var servers []string
			_ = json.Unmarshal(system.Services["State:/Network/Service/"+service+"/DNS"]["ServerAddresses"], &servers)
			n.DNSServers = append(n.DNSServers, servers...)
		}
		result = append(result, n)
	}
	return result, nil
}
func ObserveDarwin(ctx context.Context) (DarwinObservation, error) {
	o := DarwinObservation{Origin: "real Darwin framework/libproc/getifaddrs/sysctl observations", Scope: "read-only host; no TUN/settings/permission prompt/notification/shell/key operation", DefaultScope: "fixed native bind: UP GATEWAY default, prefer unscoped then sole scoped gateway; effective selected traffic path is reported separately"}
	if e := ctx.Err(); e != nil {
		return o, e
	}
	var e error
	o.System, e = nativeFacts()
	if e != nil {
		return o, e
	}
	o.Path, e = nativePath()
	if e != nil {
		return o, e
	}
	if !o.Path.CancelJoined {
		return o, ErrProducerCleanupUnknown
	}
	if e = ctx.Err(); e != nil {
		return o, e
	}
	o.Interfaces, e = nics(o.System, o.Path)
	if e != nil {
		return o, e
	}
	o.DefaultInterface, e = defaultDarwinInterface(ctx)
	if e != nil {
		o.DefaultError = e.Error()
	}
	o.Neighbors, e = boxroute.ReadNeighborEntries()
	if e != nil {
		o.NeighborError = e.Error()
	}
	o.SelfUser, e = selfUser()
	if e != nil {
		return o, e
	}
	o.SFTPServer, e = sftpDiscovery()
	if e != nil {
		o.SFTPError = e.Error()
	}
	return o, ctx.Err()
}

func (h *DarwinHost) Handle(ctx context.Context, r Request, in any) (value any, failure error) {
	defer func() {
		if errors.Is(failure, ErrProducerCleanupUnknown) {
			h.mu.Lock()
			g := h.gate
			h.mu.Unlock()
			if g != nil {
				g.MarkDirty("DarwinProducerCleanupUnknown")
				g.CloseAdmission()
			}
		}
	}()
	if r.Identity != h.id {
		return nil, ErrStale
	}
	if e := ctx.Err(); e != nil {
		return nil, e
	}
	switch r.Method {
	case Initialize:
		req, ok := in.(InitRequest)
		if !ok || req.Manager == nil {
			return nil, ErrUnknown
		}
		h.mu.Lock()
		defer h.mu.Unlock()
		if h.manager != nil && h.manager != req.Manager {
			return nil, ErrStale
		}
		h.manager = req.Manager
		return nil, nil
	case UsePlatformDefaultInterfaceMonitor, UsePlatformConnectionOwnerFinder, UsePlatformNeighborResolver, UsePlatformInterface:
		return true, nil
	case UsePlatformAutoDetectInterfaceControl:
		return false, nil // use the core's existing Darwin bind control; explicit selection
	case UnderNetworkExtension, NetworkExtensionIncludeAllNetworks:
		return false, nil // this is the ordinary process backend, never an NE host
	case AutoDetectInterfaceControl:
		return nil, ErrUnsupported // no borrowed FD retained/closed
	case UsePlatformNetworkInterfaces:
		return false, nil
	case NetworkInterfaces:
		o, e := h.backend.observe(ctx)
		if e != nil {
			return nil, e
		}
		result := make([]adapter.NetworkInterface, 0, len(o.Interfaces))
		for _, n := range o.Interfaces {
			if n.Expensive == nil || n.Constrained == nil {
				return nil, fmt.Errorf("%w:cost:%s", ErrFieldUnknown, n.Interface.Name)
			}
			result = append(result, adapter.NetworkInterface{Interface: n.Interface, Type: n.Type, DNSServers: n.DNSServers, Gateways: n.Gateways, Expensive: *n.Expensive, Constrained: *n.Constrained})
		}
		return result, nil
	case CreateDefaultInterfaceMonitor:
		return NewEventDrivenDarwinStream(h.id, func(ctx context.Context) (Update, error) {
			iface, e := h.backend.defaultInterface(ctx)
			return Update{Interface: iface}, e
		}, newPFRouteWakeSource(), 30*time.Second), nil
	case StartNeighborMonitor:
		return NewEventDrivenDarwinStream(h.id, func(ctx context.Context) (Update, error) {
			if e := ctx.Err(); e != nil {
				return Update{}, e
			}
			values, e := h.backend.neighbors()
			return Update{Neighbors: values}, e
		}, newPFRouteWakeSource(), 30*time.Second), nil
	case MyInterfaceAddress:
		all, e := net.Interfaces()
		if e != nil {
			return nil, e
		}
		var values []netip.Addr
		for _, iface := range all {
			n, e := control.InterfaceFromNet(iface)
			if e != nil {
				continue
			}
			for _, addr := range n.Addresses {
				unmapped := addr.Addr().Unmap()
				if unmapped.IsValid() {
					values = append(values, unmapped)
				}
			}
		}
		return values, nil
	case RequestPermissionForWIFIState:
		facts, e := h.backend.facts()
		if e != nil {
			return nil, e
		}
		if facts.WIFI.State != "observed" {
			return nil, fmt.Errorf("%w:%s:%s", ErrPermission, facts.WIFI.Permission, facts.WIFI.State)
		}
		return nil, nil
	case ReadWIFIState:
		facts, e := h.backend.facts()
		if e != nil {
			return nil, e
		}
		if facts.WIFI.State != "observed" || facts.WIFI.SSID == nil || facts.WIFI.BSSID == nil {
			return nil, fmt.Errorf("%w:%s:%s", ErrPermission, facts.WIFI.Permission, facts.WIFI.State)
		}
		return adapter.WIFIState{SSID: *facts.WIFI.SSID, BSSID: *facts.WIFI.BSSID}, nil
	case UsePlatformWIFIMonitor:
		// Polling is available after Initialize, without requesting permission.
		// Permission-required state is retained; no empty SSID success.
		if e := h.startWIFI(ctx); e != nil {
			return nil, e
		}
		return true, nil
	case FindConnectionOwner:
		req, ok := in.(*adapter.FindConnectionOwnerRequest)
		if !ok {
			return nil, ErrUnknown
		}
		value, proof, e := h.backend.owner(ctx, req)
		if e == nil {
			h.mu.Lock()
			if len(h.ownerProofs) == 64 {
				h.ownerProofs = h.ownerProofs[1:]
			}
			h.ownerProofs = append(h.ownerProofs, proof)
			h.mu.Unlock()
		}
		return value, e
	case LookupUser:
		name, ok := in.(string)
		if !ok {
			return nil, ErrUnknown
		}
		return nativeUser(name)
	case LookupSFTPServer:
		return sftpDiscovery()
	case TailscaleHostname:
		facts, e := h.backend.facts()
		if e != nil {
			return nil, e
		}
		if facts.LocalHostname == nil {
			return nil, ErrFieldUnknown
		}
		return *facts.LocalHostname, nil
	case ReadSystemSSHHostKey:
		return nil, ErrProtected
	case createListenerSystemProxy:
		return nil, ErrUnavailable
	case OpenInterface, ProcessPlatformOptions, ClearDNSCache, SendNotification, CancelNotification, OpenShellSession, CreateBridge:
		return h.effects.Handle(ctx, r, in)
	case UsePlatformShell:
		return true, nil // fixed SFTP callback gate; never permit the arbitrary native shell fallback
	case UsePlatformNotification:
		return true, nil
	case UsePlatformBridge, CheckPlatformShell:
		return false, nil
	default:
		return nil, ErrUnknown
	}
}
func (h *DarwinHost) OwnerProofs() []SelfOwnerProof {
	h.mu.Lock()
	defer h.mu.Unlock()
	return append([]SelfOwnerProof(nil), h.ownerProofs...)
}
func (h *DarwinHost) startWIFI(ctx context.Context) error {
	h.wifiLifecycle.Lock()
	defer h.wifiLifecycle.Unlock()
	h.mu.Lock()
	manager := h.manager
	gate := h.gate
	if h.closed {
		h.mu.Unlock()
		return ErrClosed
	}
	if h.wifi != nil {
		done := h.wifiDone
		h.mu.Unlock()
		select {
		case <-done:
			return ErrUnavailable
		default:
		}
		if gate == nil || !gate.Active() {
			return ErrClosed
		}
		return nil
	}
	h.mu.Unlock()
	if manager == nil || gate == nil || !gate.Active() {
		return ErrUnknown
	}
	facts, e := h.backend.facts()
	if e != nil {
		return e
	}
	if facts.WIFI.State != "observed" {
		return fmt.Errorf("%w:%s", ErrPermission, facts.WIFI.Permission)
	}
	stream := NewEventDrivenDarwinStream(h.id, func(ctx context.Context) (Update, error) {
		facts, e := h.backend.facts()
		if e != nil {
			return Update{}, e
		}
		if facts.WIFI.State != "observed" || facts.WIFI.SSID == nil || facts.WIFI.BSSID == nil {
			return Update{}, ErrPermission
		}
		state := adapter.WIFIState{SSID: *facts.WIFI.SSID, BSSID: *facts.WIFI.BSSID}
		return Update{WIFI: &state}, ctx.Err()
	}, newPFRouteWakeSource(), 15*time.Second)
	token := NewToken()
	if e = stream.Bind(h.id, token); e != nil {
		return e
	}
	done, first := make(chan struct{}), make(chan struct{})
	var firstOnce sync.Once
	h.mu.Lock()
	if h.wifi != nil {
		h.mu.Unlock()
		_ = stream.Close()
		return nil
	}
	h.wifi = stream
	h.wifiDone = done
	h.mu.Unlock()
	go func() {
		defer close(done)
		for {
			update, e := stream.Next(context.Background())
			if e != nil {
				if !stream.Stopped() {
					gate.MarkDirty("DarwinWIFIProducerFailed")
					gate.CloseAdmission()
				}
				return
			}
			if !gate.Active() || update.Identity != h.id || update.Token != token || update.WIFI == nil {
				gate.record(token, UsePlatformWIFIMonitor, "lateRejected", ErrStale)
				continue
			}
			firstOnce.Do(func() { close(first) })
			callbackCtx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
			manager.UpdateWIFIState(callbackCtx)
			cancel()
		}
	}()
	select {
	case <-first:
		return nil
	case <-done:
		e = ErrUnavailable
	case <-ctx.Done():
		e = ctx.Err()
	case <-time.After(3 * time.Second):
		e = errors.New("DarwinWIFIFirstStateDeadline")
	}
	cleanup := stream.Close()
	gate.MarkDirty("DarwinWIFIFirstStateFailed")
	gate.CloseAdmission()
	return errors.Join(e, cleanup)
}
func (h *DarwinHost) Close() error {
	h.wifiLifecycle.Lock()
	defer h.wifiLifecycle.Unlock()
	h.mu.Lock()
	h.closed = true
	stream, done := h.wifi, h.wifiDone
	h.mu.Unlock()
	if stream == nil {
		return h.effects.closeEffects()
	}
	err := errors.Join(stream.Close(), h.effects.closeEffects())
	select {
	case <-done:
		return err
	case <-time.After(5 * time.Second):
		return errors.Join(err, errors.New("DarwinWIFIJoinUnknown"))
	}
}

const pfRouteWakeStopIdent uint64 = 1

type pfRouteWakeSource struct {
	routeFD   int
	kq        int
	ch        chan struct{}
	done      chan struct{}
	closeOnce sync.Once
	closeErr  error
}

func newPFRouteWakeSource() DarwinWakeSource {
	routeFD, err := unix.Socket(unix.AF_ROUTE, unix.SOCK_RAW, unix.AF_UNSPEC)
	if err != nil {
		return nil
	}
	unix.CloseOnExec(routeFD)
	if err := unix.SetNonblock(routeFD, true); err != nil {
		_ = unix.Close(routeFD)
		return nil
	}
	kq, err := unix.Kqueue()
	if err != nil {
		_ = unix.Close(routeFD)
		return nil
	}
	unix.CloseOnExec(kq)
	reg := []unix.Kevent_t{
		{Ident: uint64(routeFD), Filter: unix.EVFILT_READ, Flags: unix.EV_ADD | unix.EV_ENABLE},
		{Ident: pfRouteWakeStopIdent, Filter: unix.EVFILT_USER, Flags: unix.EV_ADD | unix.EV_CLEAR},
	}
	if _, err := unix.Kevent(kq, reg, nil, nil); err != nil {
		_ = unix.Close(kq)
		_ = unix.Close(routeFD)
		return nil
	}
	src := &pfRouteWakeSource{
		routeFD: routeFD,
		kq:      kq,
		ch:      make(chan struct{}, 1),
		done:    make(chan struct{}),
	}
	go src.loop()
	return src
}

func (p *pfRouteWakeSource) C() <-chan struct{} { return p.ch }

func (p *pfRouteWakeSource) loop() {
	defer close(p.done)
	defer close(p.ch)
	var events [2]unix.Kevent_t
	var scratch [4096]byte
	for {
		n, err := unix.Kevent(p.kq, nil, events[:], nil)
		if err != nil {
			if errors.Is(err, unix.EINTR) {
				continue
			}
			return
		}
		signaled := false
		for i := 0; i < n; i++ {
			ev := events[i]
			if ev.Ident == pfRouteWakeStopIdent && ev.Filter == unix.EVFILT_USER {
				return
			}
			if ev.Ident == uint64(p.routeFD) && ev.Filter == unix.EVFILT_READ {
				for {
					rn, rerr := unix.Read(p.routeFD, scratch[:])
					if rn > 0 {
						signaled = true
						continue
					}
					if errors.Is(rerr, unix.EINTR) {
						continue
					}
					break
				}
			}
		}
		if signaled {
			select {
			case p.ch <- struct{}{}:
			default:
			}
		}
	}
}

func (p *pfRouteWakeSource) Close() error {
	p.closeOnce.Do(func() {
		trigger := []unix.Kevent_t{{
			Ident:  pfRouteWakeStopIdent,
			Filter: unix.EVFILT_USER,
			Fflags: unix.NOTE_TRIGGER,
		}}
		_, _ = unix.Kevent(p.kq, trigger, nil, nil)
		<-p.done
		p.closeErr = errors.Join(unix.Close(p.kq), unix.Close(p.routeFD))
	})
	return p.closeErr
}
