package platform

import (
	"context"
	"errors"
	"math"
	"net"
	"net/netip"
	"os"
	"sync"
	"time"

	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/control"
	"golang.org/x/sys/unix"
)

// SyntheticHost is linked only for the explicitly isolated engine. It does not
// claim to produce macOS DNS, interfaces, PID ownership, notifications or TUN.
// Full payloads, including non-zero PID/RuleIndex/RouteTable, are intentionally
// observable so loss through a bridge can be detected independently of OS work.
type SyntheticHost struct {
	mu      sync.Mutex
	id      Identity
	gate    *Gate
	ledger  *Ledger
	calls   map[Method]int
	inputs  map[Method]any
	streams []*PipeStream
	manager adapter.NetworkManager
	iface   adapter.NetworkInterface
}

func NewSyntheticHost(id Identity) *SyntheticHost {
	iface := adapter.NetworkInterface{Interface: control.Interface{Index: 1, MTU: 16384, Name: "lo0", HardwareAddr: net.HardwareAddr{2, 0, 0, 0, 0, 1}, Flags: net.FlagUp | net.FlagLoopback, Addresses: []netip.Prefix{netip.MustParsePrefix("127.0.0.1/8"), netip.MustParsePrefix("::1/128")}}, Type: C.InterfaceTypeOther, DNSServers: []string{"127.0.0.1", "::1"}, Gateways: []netip.Addr{netip.MustParseAddr("127.0.0.1"), netip.MustParseAddr("::1")}, Expensive: true, Constrained: true}
	return &SyntheticHost{id: id, ledger: NewLedger(id), calls: make(map[Method]int), inputs: make(map[Method]any), iface: iface}
}
func (h *SyntheticHost) ResourceLedger() *Ledger { return h.ledger }
func (h *SyntheticHost) BindGate(g *Gate)        { h.gate = g }
func (h *SyntheticHost) Calls() map[Method]int {
	h.mu.Lock()
	defer h.mu.Unlock()
	m := make(map[Method]int)
	for k, v := range h.calls {
		m[k] = v
	}
	return m
}
func (h *SyntheticHost) Input(m Method) any { h.mu.Lock(); defer h.mu.Unlock(); return h.inputs[m] }
func (h *SyntheticHost) Streams() []*PipeStream {
	h.mu.Lock()
	defer h.mu.Unlock()
	return append([]*PipeStream(nil), h.streams...)
}
func (h *SyntheticHost) stream(neighbor bool) (*PipeStream, error) {
	u := Update{Interface: &h.iface.Interface}
	if neighbor {
		u.Neighbors = []adapter.NeighborEntry{{Address: netip.MustParseAddr("192.0.2.4"), MACAddress: net.HardwareAddr{2, 0, 0, 0, 0, 4}, Hostname: "fixture-neighbor"}}
	}
	s, e := NewPipeStream(u)
	if e == nil {
		h.mu.Lock()
		h.streams = append(h.streams, s)
		h.mu.Unlock()
	}
	return s, e
}
func (h *SyntheticHost) Handle(ctx context.Context, r Request, in any) (any, error) {
	if r.Version != ContractVersion || r.Identity != h.id {
		return nil, ErrStale
	}
	if e := ctx.Err(); e != nil {
		return nil, e
	}
	h.mu.Lock()
	h.calls[r.Method]++
	h.inputs[r.Method] = in
	h.mu.Unlock()
	switch r.Method {
	case Initialize:
		payload, ok := in.(InitRequest)
		if !ok || payload.Manager == nil {
			return nil, ErrUnknown
		}
		h.mu.Lock()
		if h.manager != nil && h.manager != payload.Manager {
			h.mu.Unlock()
			return nil, ErrStale
		}
		h.manager = payload.Manager
		h.mu.Unlock()
		return struct{}{}, nil
	case UnderNetworkExtension, NetworkExtensionIncludeAllNetworks, UsePlatformWIFIMonitor:
		return false, nil
	case UsePlatformAutoDetectInterfaceControl, UsePlatformInterface, UsePlatformDefaultInterfaceMonitor, UsePlatformNetworkInterfaces, UsePlatformConnectionOwnerFinder, UsePlatformNotification, UsePlatformNeighborResolver, UsePlatformShell, UsePlatformBridge:
		return true, nil
	case AutoDetectInterfaceControl:
		b, ok := in.(BorrowedFD)
		if !ok {
			return nil, ErrUnknown
		}
		_, e := inspectFD(b.FD)
		return struct{}{}, e // borrow only; no duplicate/close/retention
	case OpenInterface:
		o, ok := in.(InterfaceRequest)
		if !ok || o.Options == nil {
			return nil, ErrUnknown
		}
		if o.Options.FileDescriptor != 0 {
			return nil, errors.New("foreignTunFDRejected")
		}
		if _, e := SnapshotOptions(o.Options); e != nil {
			return nil, e
		}
		return newDevice(h, "tun-fixture", o.Options)
	case ProcessPlatformOptions:
		if _, ok := in.(option.TunPlatformOptions); !ok {
			return nil, ErrUnknown
		}
		return struct{}{}, nil
	case CreateDefaultInterfaceMonitor:
		if _, ok := in.(DefaultMonitorRequest); !ok {
			return nil, ErrUnknown
		}
		return h.stream(false)
	case NetworkInterfaces:
		return []adapter.NetworkInterface{h.iface}, nil
	case ClearDNSCache:
		return struct{}{}, nil // synthetic request acknowledgement ONLY
	case RequestPermissionForWIFIState:
		return struct{}{}, nil // synthetic permission receipt ONLY
	case ReadWIFIState:
		return adapter.WIFIState{SSID: "B1-SYNTHETIC-SSID", BSSID: "02:00:00:00:00:01"}, nil
	case FindConnectionOwner:
		q, ok := in.(*adapter.FindConnectionOwnerRequest)
		if !ok || q == nil {
			return nil, ErrUnknown
		}
		return &adapter.ConnectionOwner{ProcessID: 4294967294, UserId: 501, UserName: "fixture-user", ProcessPath: "/fixture/process", AndroidPackageNames: []string{"fixture.package"}}, nil
	case SendNotification:
		if _, ok := in.(*adapter.Notification); !ok {
			return nil, ErrUnknown
		}
		return struct{}{}, nil
	case CancelNotification:
		if _, ok := in.(CancelNotificationRequest); !ok {
			return nil, ErrUnknown
		}
		return struct{}{}, nil
	case MyInterfaceAddress:
		return []netip.Addr{netip.MustParseAddr("192.0.2.1"), netip.MustParseAddr("2001:db8::1")}, nil
	case StartNeighborMonitor:
		if _, ok := in.(adapter.NeighborUpdateListener); !ok {
			return nil, ErrUnknown
		}
		return h.stream(true)
	case CloseNeighborMonitor:
		return nil, errors.New("listenerTokenRequired; close through owned registration")
	case CheckPlatformShell:
		return struct{}{}, nil
	case OpenShellSession:
		q, ok := in.(ShellRequest)
		if !ok || q.User == nil || q.Rows <= 0 || q.Cols <= 0 {
			return nil, ErrUnknown
		}
		if q.Command != "B1-fixture-no-exec" {
			return nil, errors.New("shellExecutionNotAuthorized")
		}
		d, e := newDevice(h, "shell-master", nil)
		if e != nil {
			return nil, e
		}
		return &SyntheticShell{device: d, gate: h.gate, exit: make(chan struct{})}, nil
	case LookupUser:
		s, ok := in.(string)
		if !ok || s != "fixture-user" {
			return nil, ErrUnavailable
		}
		return &adapter.PlatformUser{Username: s, Uid: 501, Gid: 20, HomeDir: "/fixture/home", Shell: "/fixture/no-exec", Groups: []int{20, 80}}, nil
	case LookupSFTPServer:
		return "/fixture/no-exec-sftp", nil
	case ReadSystemSSHHostKey:
		return nil, ErrProtected
	case TailscaleHostname:
		return "B1-SYNTHETIC-HOST", nil
	case CreateBridge:
		q, ok := in.(adapter.BridgeOptions)
		if !ok {
			return nil, ErrUnknown
		}
		d, e := newDevice(h, "bridge-session", nil)
		if e != nil {
			return nil, e
		}
		return &SyntheticBridge{device: d, gate: h.gate, options: q, consumerFD: -1}, nil
	default:
		return nil, ErrUnknown
	}
}

type Device struct {
	mu       sync.Mutex
	lease    *Lease
	original *os.File
	peer     *os.File
	options  *tun.Options
	gate     *Gate
	once     sync.Once
	err      error
	started  bool
}

func newDevice(h *SyntheticHost, kind string, o *tun.Options) (*Device, error) {
	fds, e := unix.Socketpair(unix.AF_UNIX, unix.SOCK_STREAM, 0)
	if e != nil {
		return nil, e
	}
	for _, fd := range fds {
		unix.CloseOnExec(fd)
	}
	original := os.NewFile(uintptr(fds[0]), kind)
	peer := os.NewFile(uintptr(fds[1]), kind+"-peer")
	lease, e := Duplicate(h.id, kind, original)
	if e != nil {
		_ = original.Close()
		_ = peer.Close()
		return nil, e
	}
	if e = h.ledger.Add(lease); e != nil {
		_ = lease.Close()
		_ = original.Close()
		_ = peer.Close()
		return nil, e
	}
	return &Device{lease: lease, original: original, peer: peer, options: o, gate: h.gate}, nil
}
func (d *Device) Name() (string, error) {
	if _, e := d.lease.FD(); e != nil {
		return "", e
	}
	return "B1-fixture-tun", nil
}
func (d *Device) Start() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if !d.gate.Active() {
		return ErrClosed
	}
	d.started = true
	return nil
}
func (d *Device) Read(b []byte) (int, error)  { return d.lease.File().Read(b) }
func (d *Device) Write(b []byte) (int, error) { return d.lease.File().Write(b) }
func (d *Device) UpdateRouteOptions(o tun.Options) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if !d.gate.Active() {
		return ErrClosed
	}
	d.options = &o
	return nil
}
func (d *Device) Close() error {
	d.once.Do(func() { d.err = errors.Join(d.lease.Close(), d.original.Close(), d.peer.Close()) })
	return d.err
}

var _ tun.Tun = (*Device)(nil)

// No GVisorTun/DarwinTUN claim. packetFlow, batch headers and gvisor endpoints
// remain required OS integration work and are not implemented by socketpair IO.
type SyntheticShell struct {
	mu       sync.Mutex
	device   *Device
	gate     *Gate
	exit     chan struct{}
	exitOnce sync.Once
	code     int32
	rows     int32
	cols     int32
	signal   int32
}

func (s *SyntheticShell) MasterFD() int32 {
	fd, e := s.device.lease.FD()
	if e != nil || fd > math.MaxInt32 {
		return -1
	}
	return int32(fd)
}
func (s *SyntheticShell) Resize(rows, cols int32) error {
	if !s.gate.Active() {
		return ErrClosed
	}
	if rows <= 0 || cols <= 0 {
		return ErrUnknown
	}
	s.mu.Lock()
	s.rows = rows
	s.cols = cols
	s.mu.Unlock()
	return nil
}
func (s *SyntheticShell) Signal(signal int32) error {
	if !s.gate.Active() {
		return ErrClosed
	}
	if signal < 1 || signal > 31 {
		return ErrUnknown
	}
	s.mu.Lock()
	s.signal = signal
	s.code = 42
	s.mu.Unlock()
	s.exitOnce.Do(func() { close(s.exit) })
	return nil
}
func (s *SyntheticShell) WaitExit() (int32, error) {
	timer := time.NewTimer(5 * time.Second)
	defer timer.Stop()
	select {
	case <-s.exit:
		s.mu.Lock()
		defer s.mu.Unlock()
		return s.code, nil
	case <-s.gate.ctx.Done():
		return -1, ErrClosed
	case <-timer.C:
		return -1, context.DeadlineExceeded
	}
}
func (s *SyntheticShell) Close() error {
	s.exitOnce.Do(func() { close(s.exit) })
	return s.device.Close()
}

var _ adapter.ShellSession = (*SyntheticShell)(nil)

// A bridge owns the session/master FD. FileDescriptor creates a different
// consumer FD. tun.New's consumer must close that duplicate; the session never
// attempts a second close. Missing close evidence is dirty and blocks restart.
type SyntheticBridge struct {
	mu               sync.Mutex
	device           *Device
	gate             *Gate
	options          adapter.BridgeOptions
	consumerFD       int
	consumerIdentity FDIdentity
	consumerClosed   bool
	egress           string
	closed           bool
	err              error
}

func (s *SyntheticBridge) FileDescriptor() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed || !s.gate.Active() {
		return -1
	}
	if s.consumerFD >= 0 {
		return s.consumerFD
	}
	fd, e := s.device.lease.FD()
	if e != nil {
		return -1
	}
	duplicate, e := unix.Dup(fd)
	if e != nil {
		return -1
	}
	unix.CloseOnExec(duplicate)
	identity, e := inspectFD(duplicate)
	if e != nil {
		_ = unix.Close(duplicate)
		return -1
	}
	s.consumerFD = duplicate
	s.consumerIdentity = identity
	return duplicate
}
func (s *SyntheticBridge) Name() string      { return s.options.BridgeName }
func (s *SyntheticBridge) Inet6Active() bool { return s.options.Inet6Port.IsValid() }
func (s *SyntheticBridge) SetEgress(name string) error {
	if !s.gate.Active() {
		return ErrClosed
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed {
		return ErrClosed
	}
	s.egress = name
	return nil
}
func (s *SyntheticBridge) Close() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed {
		return s.err
	}
	s.closed = true
	if s.consumerFD >= 0 {
		_, e := inspectFD(s.consumerFD)
		if errors.Is(e, unix.EBADF) {
			s.consumerClosed = true
		} else {
			s.err = errors.New("bridgeConsumerCloseUnconfirmed")
			s.gate.MarkDirty("bridgeConsumerCloseUnconfirmed")
		}
	}
	s.err = errors.Join(s.err, s.device.Close())
	return s.err
}
func (s *SyntheticBridge) ExtraFDReceipts() []FDReceipt {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.consumerFD < 0 {
		return nil
	}
	err := ""
	if s.closed && !s.consumerClosed {
		err = "bridgeConsumerCloseUnconfirmed"
	}
	return []FDReceipt{{Token: s.device.lease.r.Token + "-consumer", Owner: s.gate.id, Kind: "bridge-tun-consumer", Original: s.device.lease.r.Original, Duplicate: s.consumerIdentity, Disposition: "duplicateTransferredToTunConsumer; bridgeSessionNeverClosesConsumerFD", Closed: s.consumerClosed, CloseAttempts: 0, CloseError: err}}
}

var _ adapter.BridgeSession = (*SyntheticBridge)(nil)
