// Package platform is private to NativeCoreWorker. It is not a replacement
// for any public sing-box, CoreAPI or product contract.
package platform

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"sync"
	"time"
)

const ContractVersion = 1

var ErrStale = errors.New("staleIdentity")
var ErrClosed = errors.New("admissionClosed")
var ErrUnknown = errors.New("unknownResource")
var ErrUnavailable = errors.New("platformProducerUnavailable")
var ErrProtected = errors.New("protectedPrivateKeyAccessDenied")
var ErrCapacity = errors.New("callbackCapacityExceeded")
var ErrPermission = errors.New("permissionRequiredNoPromptPerformed")
var ErrUnsupported = errors.New("DarwinCapabilityUnsupported")

const EventLimit = 256
const CallbackLimit = 64
const DirtyLimit = 16

// All identity components are compared before a producer is called. Revision
// alone is insufficient when an unrelated file or a new Box reuses it.
type Identity struct {
	Session         string `json:"session"`
	Generation      string `json:"generation"`
	Instance        string `json:"instance"`
	Revision        uint64 `json:"revision"`
	SourceDigest    string `json:"sourceDigest"`
	EffectiveDigest string `json:"effectiveDigest"`
	PlatformObject  string `json:"platformObject"`
}

func NewToken() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b[:])
}
func (i Identity) Validate() error {
	for _, s := range []string{i.Session, i.Generation, i.Instance, i.PlatformObject} {
		b, e := hex.DecodeString(s)
		if e != nil || len(b) != 16 {
			return errors.New("invalidIdentityToken")
		}
	}
	for _, s := range []string{i.SourceDigest, i.EffectiveDigest} {
		b, e := hex.DecodeString(s)
		if e != nil || len(b) != 32 {
			return errors.New("invalidDigest")
		}
	}
	if i.Revision == 0 {
		return errors.New("invalidRevision")
	}
	return nil
}

// There is no arbitrary-command, arbitrary-path or arbitrary-resource method.
// Commands in ShellRequest exist only because the native callback has them;
// the B1 producer rejects execution and uses a controlled session fixture.
type Method string

const (
	Initialize                            Method = "Initialize"
	UsePlatformAutoDetectInterfaceControl Method = "UsePlatformAutoDetectInterfaceControl"
	AutoDetectInterfaceControl            Method = "AutoDetectInterfaceControl"
	UsePlatformInterface                  Method = "UsePlatformInterface"
	OpenInterface                         Method = "OpenInterface"
	ProcessPlatformOptions                Method = "ProcessPlatformOptions"
	UsePlatformDefaultInterfaceMonitor    Method = "UsePlatformDefaultInterfaceMonitor"
	CreateDefaultInterfaceMonitor         Method = "CreateDefaultInterfaceMonitor"
	UsePlatformNetworkInterfaces          Method = "UsePlatformNetworkInterfaces"
	NetworkInterfaces                     Method = "NetworkInterfaces"
	UnderNetworkExtension                 Method = "UnderNetworkExtension"
	NetworkExtensionIncludeAllNetworks    Method = "NetworkExtensionIncludeAllNetworks"
	ClearDNSCache                         Method = "ClearDNSCache"
	RequestPermissionForWIFIState         Method = "RequestPermissionForWIFIState"
	ReadWIFIState                         Method = "ReadWIFIState"
	UsePlatformConnectionOwnerFinder      Method = "UsePlatformConnectionOwnerFinder"
	FindConnectionOwner                   Method = "FindConnectionOwner"
	UsePlatformWIFIMonitor                Method = "UsePlatformWIFIMonitor"
	UsePlatformNotification               Method = "UsePlatformNotification"
	SendNotification                      Method = "SendNotification"
	CancelNotification                    Method = "CancelNotification"
	MyInterfaceAddress                    Method = "MyInterfaceAddress"
	UsePlatformNeighborResolver           Method = "UsePlatformNeighborResolver"
	StartNeighborMonitor                  Method = "StartNeighborMonitor"
	CloseNeighborMonitor                  Method = "CloseNeighborMonitor"
	UsePlatformShell                      Method = "UsePlatformShell"
	CheckPlatformShell                    Method = "CheckPlatformShell"
	OpenShellSession                      Method = "OpenShellSession"
	LookupUser                            Method = "LookupUser"
	LookupSFTPServer                      Method = "LookupSFTPServer"
	ReadSystemSSHHostKey                  Method = "ReadSystemSSHHostKey"
	TailscaleHostname                     Method = "TailscaleHostname"
	UsePlatformBridge                     Method = "UsePlatformBridge"
	CreateBridge                          Method = "CreateBridge"
)

var NativeMethods = []Method{Initialize, UsePlatformAutoDetectInterfaceControl, AutoDetectInterfaceControl, UsePlatformInterface, OpenInterface, ProcessPlatformOptions, UsePlatformDefaultInterfaceMonitor, CreateDefaultInterfaceMonitor, UsePlatformNetworkInterfaces, NetworkInterfaces, UnderNetworkExtension, NetworkExtensionIncludeAllNetworks, ClearDNSCache, RequestPermissionForWIFIState, ReadWIFIState, UsePlatformConnectionOwnerFinder, FindConnectionOwner, UsePlatformWIFIMonitor, UsePlatformNotification, SendNotification, CancelNotification, MyInterfaceAddress, UsePlatformNeighborResolver, StartNeighborMonitor, CloseNeighborMonitor, UsePlatformShell, CheckPlatformShell, OpenShellSession, LookupUser, LookupSFTPServer, ReadSystemSSHHostKey, TailscaleHostname, UsePlatformBridge, CreateBridge}

const createListenerSystemProxy Method = "originalListenerSystemProxy"

func validMethod(m Method) bool {
 if m==createListenerSystemProxy{return true}
	for _, v := range NativeMethods {
		if m == v {
			return true
		}
	}
	return false
}

type Request struct {
	Version  int
	Identity Identity
	ID       string
	Method   Method
	Deadline time.Time
}
type Host interface {
	Handle(context.Context, Request, any) (any, error)
}
type closeable interface{ Close() error }
type Event struct {
	Request string `json:"request"`
	Method  Method `json:"method"`
	Outcome string `json:"outcome"`
	Code    string `json:"code,omitempty"`
}
type Gate struct {
	mu               sync.Mutex
	id               Identity
	host             Host
	ctx              context.Context
	cancel           context.CancelFunc
	closed           bool
	active           int
	drained          chan struct{}
	events           []Event
	eventHead        int
	eventTotal       uint64
	eventDropped     uint64
	callbackOverflow uint64
	dirty            []string
	dirtyDropped     uint64
}

func NewGate(id Identity, h Host) (*Gate, error) {
	if e := id.Validate(); e != nil {
		return nil, e
	}
	if h == nil {
		return nil, ErrUnavailable
	}
	ctx, c := context.WithCancel(context.Background())
	d := make(chan struct{})
	close(d)
	return &Gate{id: id, host: h, ctx: ctx, cancel: c, drained: d}, nil
}
func (g *Gate) Identity() Identity { return g.id }
func (g *Gate) begin(id Identity, m Method) (func(), error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if id != g.id {
		return nil, ErrStale
	}
	if !validMethod(m) {
		return nil, ErrUnknown
	}
	if g.closed {
		return nil, ErrClosed
	}
	if g.active >= CallbackLimit {
		g.callbackOverflow++
		return nil, ErrCapacity
	}
	if g.active == 0 {
		g.drained = make(chan struct{})
	}
	g.active++
	return func() {
		g.mu.Lock()
		g.active--
		if g.active == 0 {
			close(g.drained)
		}
		g.mu.Unlock()
	}, nil
}
func (g *Gate) record(id string, m Method, outcome string, err error) {
	code := ""
	if err != nil {
		switch {
		case errors.Is(err, ErrProtected):
			code = ErrProtected.Error()
		case errors.Is(err, ErrUnavailable):
			code = ErrUnavailable.Error()
		case errors.Is(err, ErrStale):
			code = ErrStale.Error()
		case errors.Is(err, context.DeadlineExceeded):
			code = "deadline"
		case errors.Is(err, context.Canceled):
			code = "cancelled"
		case errors.Is(err, ErrClosed):
			code = ErrClosed.Error()
		case errors.Is(err, ErrCapacity):
			code = ErrCapacity.Error()
		case errors.Is(err, ErrPermission):
			code = ErrPermission.Error()
		case errors.Is(err, ErrFieldUnknown):
			code = ErrFieldUnknown.Error()
		case errors.Is(err, ErrUnsupported):
			code = ErrUnsupported.Error()
		case errors.Is(err, ErrEffectAuthorization):
			code = ErrEffectAuthorization.Error()
		case errors.Is(err, ErrProducerCleanupUnknown):
			code = ErrProducerCleanupUnknown.Error()
		default:
			code = "callbackFailed"
		}
	}
	g.mu.Lock()
	if !validMethod(m) {
		m = "unknown"
	}
	ev := Event{id, m, outcome, code}
	g.eventTotal++
	if len(g.events) < EventLimit {
		g.events = append(g.events, ev)
	} else {
		g.events[g.eventHead] = ev
		g.eventHead = (g.eventHead + 1) % EventLimit
		g.eventDropped++
	}
	g.mu.Unlock()
}
func (g *Gate) MarkDirty(code string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	for _, v := range g.dirty {
		if v == code {
			return
		}
	}
	if len(g.dirty) < DirtyLimit {
		g.dirty = append(g.dirty, code)
	} else {
		g.dirtyDropped++
	}
}
func (g *Gate) Receipt() (int, []Event, []string) {
	g.mu.Lock()
	defer g.mu.Unlock()
	events := make([]Event, 0, len(g.events))
	events = append(events, g.events[g.eventHead:]...)
	events = append(events, g.events[:g.eventHead]...)
	return g.active, events, append([]string(nil), g.dirty...)
}

type GateCounts struct {
	EventLimit        int    `json:"eventLimit"`
	CallbackLimit     int    `json:"callbackLimit"`
	TotalEvents       uint64 `json:"totalEvents"`
	DroppedEvents     uint64 `json:"droppedEvents"`
	DroppedDirtyCodes uint64 `json:"droppedDirtyCodes"`
	CallbackOverflow  uint64 `json:"callbackOverflow"`
}

func (g *Gate) Counts() GateCounts {
	g.mu.Lock()
	defer g.mu.Unlock()
	return GateCounts{EventLimit, CallbackLimit, g.eventTotal, g.eventDropped, g.dirtyDropped, g.callbackOverflow}
}
func (g *Gate) CloseAdmission() { g.mu.Lock(); g.closed = true; g.cancel(); g.mu.Unlock() }
func (g *Gate) Join(ctx context.Context) error {
	g.mu.Lock()
	d := g.drained
	g.mu.Unlock()
	select {
	case <-d:
		g.mu.Lock()
		defer g.mu.Unlock()
		if len(g.dirty) > 0 {
			return errors.New("callbackCleanupUnknown")
		}
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}
func (g *Gate) Active() bool { g.mu.Lock(); defer g.mu.Unlock(); return !g.closed }

// Late output is never admitted. Owned output is compensated on the producer
// goroutine; Join waits for that cleanup even when the caller already canceled.
func (g *Gate) Call(ctx context.Context, id Identity, m Method, in any) (any, error) {
	finish, e := g.begin(id, m)
	if e != nil {
		g.record("", m, "refused", e)
		return nil, e
	}
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	stop := context.AfterFunc(g.ctx, cancel)
	if e = ctx.Err(); e != nil {
		stop()
		cancel()
		finish()
		g.record("", m, "refused", e)
		return nil, e
	}
	r := Request{ContractVersion, id, NewToken(), m, time.Now().Add(5 * time.Second)}
	if d, ok := ctx.Deadline(); ok {
		r.Deadline = d
	}
	type result struct {
		v any
		e error
	}
	ch := make(chan result)
	go func() {
		defer finish()
		defer stop()
		v, err := g.host.Handle(ctx, r, in)
		if err != nil && v != nil {
			if c, ok := v.(closeable); ok {
				if x := c.Close(); x != nil {
					g.MarkDirty("failedOutputCleanup")
				}
			}
			v = nil
		}
		select {
		case ch <- result{v, err}:
		case <-ctx.Done():
			if c, ok := v.(closeable); ok && c != nil {
				if x := c.Close(); x != nil {
					g.MarkDirty("lateOutputCleanup")
				}
			}
			g.record(r.ID, m, "lateRejected", ctx.Err())
		}
	}()
	select {
	case <-ctx.Done():
		g.record(r.ID, m, "cancelled", ctx.Err())
		return nil, ctx.Err()
	case x := <-ch:
		if e := ctx.Err(); e != nil {
			if c, ok := x.v.(closeable); ok && c != nil {
				if z := c.Close(); z != nil {
					g.MarkDirty("cancelledOutputCleanup")
				}
			}
			g.record(r.ID, m, "lateRejected", e)
			return nil, e
		}
		g.record(r.ID, m, "returned", x.e)
		return x.v, x.e
	}
}

// Borrowed raw-control FD stays inside its synchronous lifetime. Returning on
// a timer while a non-cooperative producer still holds the FD would be unsafe.
func (g *Gate) Borrow(ctx context.Context, id Identity, fd int) error {
	finish, e := g.begin(id, AutoDetectInterfaceControl)
	if e != nil {
		return e
	}
	defer finish()
	ctx, c := context.WithTimeout(ctx, 5*time.Second)
	defer c()
	stop := context.AfterFunc(g.ctx, c)
	defer stop()
	if fd < 0 {
		return ErrUnknown
	}
	if e = ctx.Err(); e != nil {
		return e
	}
	r := Request{ContractVersion, id, NewToken(), AutoDetectInterfaceControl, time.Now().Add(5 * time.Second)}
	_, e = g.host.Handle(ctx, r, BorrowedFD{fd})
	if ctx.Err() != nil {
		e = ctx.Err()
	}
	g.record(r.ID, r.Method, "returned", e)
	return e
}
func typed[T any](v any, e error) (T, error) {
	var z T
	if e != nil {
		return z, e
	}
	x, ok := v.(T)
	if !ok {
		return z, fmt.Errorf("payloadTypeMismatch: expected %T", z)
	}
	return x, nil
}
