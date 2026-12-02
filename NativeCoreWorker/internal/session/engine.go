//go:build darwin && cgo

package session

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"runtime/debug"
	"sync"
	"time"

	mDNS "github.com/miekg/dns"
	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/group"
	"github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/filemanager"
	"local.tideway/nativeworker/internal/parent"
	"local.tideway/nativeworker/internal/platform"
)

const (
	StateIdle     = "idle"
	StateStarting = "starting"
	StateRunning  = "running"
	StateStopping = "stopping"
	StateStopped  = "stopped"
	StateFailed   = "failed"
)

var (
	ErrBusy                  = errors.New("sessionAlreadyOwnsCore")
	ErrDirty                 = errors.New("cleanupOutcomeUnknown")
	ErrInvalidConfig         = errors.New("nativeConfigurationRejected")
	ErrSelectorMissing       = errors.New("selectorMissing")
	ErrPrincipalUnauthorized = errors.New("ownerPrincipalUnauthorized")
)

type StopReceipt struct {
	BoxClosed         bool   `json:"boxClosed"`
	PlatformClosed    bool   `json:"platformClosed"`
	ResourcesReleased bool   `json:"resourcesReleased"`
	Confirmed         bool   `json:"confirmed"`
	Error             string `json:"error,omitempty"`
}

type Status struct {
	State                    string            `json:"state"`
	WorkerPID                int               `json:"workerPID"`
	HasParentProof           bool              `json:"hasParentProof"`
	ParentPID                int               `json:"parentPID,omitempty"`
	ParentMode               string            `json:"parentMode,omitempty"`
	PrincipalUID             uint32            `json:"principalUID,omitempty"`
	OwnerPrincipalAuthorized bool              `json:"ownerPrincipalAuthorized"`
	OwnerPrincipalError      string            `json:"ownerPrincipalError,omitempty"`
	HasTUNFD                 bool              `json:"hasTunFD"`
	WorkingDir               string            `json:"workingDir,omitempty"`
	SourceDigest             string            `json:"sourceDigest,omitempty"`
	BoxCreations             uint64            `json:"boxCreations"`
	BoxCloses                uint64            `json:"boxCloses"`
	Dirty                    bool              `json:"dirty"`
	FirstError               string            `json:"firstError,omitempty"`
	OwnerLookupMode          string            `json:"ownerLookupMode,omitempty"`
	Stop                     *StopReceipt      `json:"stop,omitempty"`
	Platform                 *platform.Receipt `json:"platform,omitempty"`
}

type activeRun struct {
	id           platform.Identity
	sourceDigest string
	workingDir   string
	hasTUNFD     bool
	ctx          context.Context
	core         *box.Box
	closeCore    func() error
	plat         *platform.Platform
	host         *platform.DarwinHost
	cancel       context.CancelFunc

	closeOnce sync.Once
	stopping  chan struct{}
	done      chan struct{}
	closeErr  error
	receipt   StopReceipt
}

func (r *activeRun) closeWait(ctx context.Context) (StopReceipt, error) {
	if ctx == nil {
		ctx = context.Background()
	}
	r.closeOnce.Do(func() {
		if r.stopping != nil {
			close(r.stopping)
		}
		go func() {
			defer close(r.done)
			drainCtx, drainCancel := context.WithTimeout(context.Background(), 15*time.Second)
			defer drainCancel()
			if r.plat != nil {
				r.plat.Gate.CloseAdmission()
			}
			if r.cancel != nil {
				r.cancel()
			}
			var coreErr, platErr error
			if r.closeCore != nil {
				coreErr = r.closeCore()
			} else if r.core != nil {
				coreErr = r.core.Close()
			}
			if r.plat != nil {
				platErr = r.plat.Close(drainCtx)
				if platErr == nil && !r.plat.Receipt().Drained {
					platErr = errors.New("platformResourcesNotDrained")
				}
			}
			combined := errors.Join(coreErr, platErr)
			r.receipt = StopReceipt{
				BoxClosed:         coreErr == nil,
				PlatformClosed:    platErr == nil,
				ResourcesReleased: combined == nil,
				Confirmed:         combined == nil,
			}
			if combined != nil {
				r.receipt.Error = combined.Error()
			}
			r.closeErr = combined
		}()
	})
	select {
	case <-r.done:
		return r.receipt, r.closeErr
	case <-ctx.Done():
		return StopReceipt{
			BoxClosed:         false,
			PlatformClosed:    false,
			ResourcesReleased: false,
			Confirmed:         false,
			Error:             ctx.Err().Error(),
		}, errors.Join(ErrDirty, ctx.Err())
	}
}

type Engine struct {
	parentProof   *parent.Proof
	fakeIPStorage *reloadableFakeIPStorage

	op sync.Mutex

	mu           sync.Mutex
	state        string
	active       *activeRun
	revision     uint64
	boxCreations uint64
	boxCloses    uint64
	dirty        bool
	firstErr     error
	lastStop     *StopReceipt
	lastDigest   string
	lastWorkDir  string
}

func New(proof *parent.Proof) *Engine {
	var copyProof *parent.Proof
	if proof != nil {
		p := *proof
		copyProof = &p
	}
	return &Engine{
		parentProof:   copyProof,
		fakeIPStorage: newReloadableFakeIPStorage(),
		state:         StateIdle,
	}
}

func NewHeadless() *Engine {
	return New(nil)
}

func Digest(b []byte) string {
	sum := sha256.Sum256(b)
	return hex.EncodeToString(sum[:])
}

func (e *Engine) recordFirstErrorLocked(err error) {
	if err != nil && e.firstErr == nil {
		e.firstErr = err
	}
}

func (e *Engine) newIdentityLocked(raw []byte) platform.Identity {
	e.revision++
	digest := Digest(raw)
	return platform.Identity{
		Session:         platform.NewToken(),
		Generation:      platform.NewToken(),
		Instance:        platform.NewToken(),
		Revision:        e.revision,
		SourceDigest:    digest,
		EffectiveDigest: digest,
		PlatformObject:  platform.NewToken(),
	}
}

func buildBoxContext(base context.Context, p *platform.Platform, workingDir string, createDir bool, fakeIP adapter.FakeIPStorage) (context.Context, error) {
	ctxCore := service.ContextWithDefaultRegistry(include.Context(base))
	if p != nil {
		ctxCore = service.ContextWith[adapter.PlatformInterface](ctxCore, p)
	}
	if fakeIP != nil {
		ctxCore = service.ContextWith[adapter.FakeIPStorage](ctxCore, fakeIP)
	}
	if workingDir != "" {
		if createDir {
			if err := os.MkdirAll(workingDir, 0o755); err != nil {
				return nil, fmt.Errorf("create working directory: %w", err)
			}
		}
		ctxCore = filemanager.WithDefault(ctxCore, workingDir, "", os.Getuid(), os.Getgid())
	}
	return ctxCore, nil
}

func parseOptions(ctx context.Context, raw []byte, workingDir string) (option.Options, error) {
	if len(raw) == 0 {
		return option.Options{}, fmt.Errorf("%w: empty configuration", ErrInvalidConfig)
	}
	ctxCheck, err := buildBoxContext(ctx, nil, workingDir, false, nil)
	if err != nil {
		return option.Options{}, fmt.Errorf("%w: %v", ErrInvalidConfig, err)
	}
	opts, err := json.UnmarshalExtendedContext[option.Options](ctxCheck, raw)
	if err != nil {
		return option.Options{}, fmt.Errorf("%w: %v", ErrInvalidConfig, err)
	}
	return opts, nil
}

// Check validates configuration JSON and constructs/closes an ephemeral Box
// without mutating any active session or touching real TUN resources.
func (e *Engine) Check(ctx context.Context, raw []byte, workingDir string) (string, error) {
	digest := Digest(raw)
	if len(raw) == 0 {
		return digest, fmt.Errorf("%w: empty configuration", ErrInvalidConfig)
	}
	id := platform.Identity{
		Session:         platform.NewToken(),
		Generation:      platform.NewToken(),
		Instance:        platform.NewToken(),
		Revision:        1,
		SourceDigest:    digest,
		EffectiveDigest: digest,
		PlatformObject:  platform.NewToken(),
	}
	host := platform.NewDarwinHost(id)
	p, err := platform.New(id, host)
	if err != nil {
		_ = host.Close()
		return digest, err
	}
	defer func() {
		_ = p.Close(context.Background())
	}()

	checkCtx, cancel := context.WithCancel(ctx)
	defer cancel()
	ctxCore, err := buildBoxContext(checkCtx, p, workingDir, false, nil)
	if err != nil {
		return digest, fmt.Errorf("%w: %v", ErrInvalidConfig, err)
	}
	opts, err := json.UnmarshalExtendedContext[option.Options](ctxCore, raw)
	if err != nil {
		return digest, fmt.Errorf("%w: %v", ErrInvalidConfig, err)
	}
	instance, err := box.New(box.Options{
		Options: opts,
		Context: ctxCore,
	})
	if err != nil {
		return digest, fmt.Errorf("%w: %v", ErrInvalidConfig, err)
	}
	if closeErr := instance.Close(); closeErr != nil {
		return digest, closeErr
	}
	return digest, nil
}

// Start launches sing-box with raw configuration JSON and optional owned utun FD.
// Any error closes tunOwner cleanly so no descriptor is leaked.
func (e *Engine) Start(ctx context.Context, raw []byte, workingDir string, tunOwner *platform.OwnedTUNFD) error {
	e.op.Lock()
	defer e.op.Unlock()

	return e.startLockedWithOptions(ctx, raw, workingDir, tunOwner, nil)
}

func (e *Engine) validatePrincipalLocked() error {
	if e.parentProof != nil {
		uid, rootAllowed, err := e.parentProof.OwnerPrincipal()
		if err != nil || uid == 0 || (os.Geteuid() == 0 && !rootAllowed) {
			if err == nil {
				err = errors.New("kernelRequesterPrincipalAuthorizationRequired")
			}
			return fmt.Errorf("%w: %v", ErrPrincipalUnauthorized, err)
		}
		return nil
	}
	if os.Geteuid() == 0 {
		return fmt.Errorf("%w: root worker session requires verified parent proof and non-zero principal", ErrPrincipalUnauthorized)
	}
	return nil
}

func (e *Engine) startLockedWithOptions(ctx context.Context, raw []byte, workingDir string, tunOwner *platform.OwnedTUNFD, preParsed *option.Options) error {
	closeUnowned := func() error {
		if tunOwner != nil {
			err := tunOwner.CloseDescriptor()
			tunOwner = nil
			return err
		}
		return nil
	}

	e.mu.Lock()
	if e.dirty {
		e.mu.Unlock()
		return errors.Join(ErrDirty, closeUnowned())
	}
	if e.active != nil {
		e.mu.Unlock()
		return errors.Join(ErrBusy, closeUnowned())
	}
	if err := e.validatePrincipalLocked(); err != nil {
		e.recordFirstErrorLocked(err)
		e.mu.Unlock()
		return errors.Join(err, closeUnowned())
	}
	id := e.newIdentityLocked(raw)
	e.state = StateStarting
	e.mu.Unlock()

	liveCtx, cancel := context.WithCancel(context.Background())
	host, err := platform.NewDarwinHostForSession(id, e.parentProof, tunOwner)
	if err != nil {
		cancel()
		var cleanup error
		if host != nil {
			cleanup = host.Close()
		} else {
			cleanup = closeUnowned()
		}
		combined := errors.Join(err, cleanup)
		e.mu.Lock()
		e.recordFirstErrorLocked(combined)
		if cleanup != nil {
			e.dirty = true
			e.state = StateFailed
		} else {
			e.state = StateStopped
		}
		e.mu.Unlock()
		return combined
	}
	hasTUNFD := tunOwner != nil
	// Ownership of tunOwner has transferred to host/EffectBroker.
	tunOwner = nil

	p, err := platform.New(id, host)
	if err != nil {
		cancel()
		cleanup := host.Close()
		combined := errors.Join(err, cleanup)
		e.mu.Lock()
		e.recordFirstErrorLocked(combined)
		if cleanup != nil {
			e.dirty = true
			e.state = StateFailed
		} else {
			e.state = StateStopped
		}
		e.mu.Unlock()
		return combined
	}

	failBeforeRun := func(cause error, checkCancel bool) error {
		cancel()
		if checkCancel && ctx.Err() != nil && cause == nil {
			cause = ctx.Err()
		}
		cleanup := p.Close(context.Background())
		combined := errors.Join(cause, cleanup)
		e.mu.Lock()
		e.recordFirstErrorLocked(combined)
		if cleanup != nil {
			e.dirty = true
			e.state = StateFailed
		} else {
			e.state = StateStopped
		}
		e.mu.Unlock()
		return combined
	}

	if err := ctx.Err(); err != nil {
		return failBeforeRun(err, false)
	}
	if err := e.fakeIPStorage.AttachWorkingDir(workingDir); err != nil {
		return failBeforeRun(fmt.Errorf("%w: %v", ErrInvalidConfig, err), false)
	}
	ctxCore, err := buildBoxContext(liveCtx, p, workingDir, true, e.fakeIPStorage)
	if err != nil {
		return failBeforeRun(fmt.Errorf("%w: %v", ErrInvalidConfig, err), false)
	}
	var opts option.Options
	if preParsed != nil {
		opts = *preParsed
	} else {
		opts, err = json.UnmarshalExtendedContext[option.Options](ctxCore, raw)
		if err != nil {
			return failBeforeRun(fmt.Errorf("%w: %v", ErrInvalidConfig, err), false)
		}
	}
	normalizeRuntimeOptions(&opts, hasTUNFD)
	if configUsesProcessMatchingRules(&opts) {
		host.SetOwnerLookupMode(platform.OwnerLookupStrict)
	} else {
		host.SetOwnerLookupMode(platform.OwnerLookupFastObservation)
	}
	instance, err := box.New(box.Options{
		Options: opts,
		Context: ctxCore,
	})
	if err != nil {
		var closeErr error
		if instance != nil {
			closeErr = instance.Close()
		}
		cancel()
		platErr := p.Close(context.Background())
		cleanup := errors.Join(closeErr, platErr)
		combined := errors.Join(fmt.Errorf("%w: %v", ErrInvalidConfig, err), cleanup)
		e.mu.Lock()
		e.recordFirstErrorLocked(combined)
		if cleanup != nil {
			e.dirty = true
			e.state = StateFailed
		} else {
			e.state = StateStopped
		}
		e.mu.Unlock()
		return combined
	}

	run := &activeRun{
		id:           id,
		sourceDigest: id.SourceDigest,
		workingDir:   workingDir,
		hasTUNFD:     hasTUNFD,
		ctx:          ctxCore,
		core:         instance,
		plat:         p,
		host:         host,
		cancel:       cancel,
		stopping:     make(chan struct{}),
		done:         make(chan struct{}),
	}

	e.mu.Lock()
	e.boxCreations++
	e.lastDigest = id.SourceDigest
	e.lastWorkDir = workingDir
	e.mu.Unlock()

	if err := ctx.Err(); err != nil {
		stopCtx, stopCancel := context.WithTimeout(context.Background(), 15*time.Second)
		stopReceipt, stopErr := run.closeWait(stopCtx)
		stopCancel()
		combined := errors.Join(err, stopErr)
		e.mu.Lock()
		if stopReceipt.BoxClosed {
			e.boxCloses++
		}
		e.recordFirstErrorLocked(combined)
		e.lastStop = &stopReceipt
		if stopErr != nil {
			e.dirty = true
			e.state = StateFailed
		} else {
			e.state = StateStopped
		}
		e.mu.Unlock()
		return combined
	}

	if err := instance.Start(); err != nil {
		stopCtx, stopCancel := context.WithTimeout(context.Background(), 15*time.Second)
		stopReceipt, stopErr := run.closeWait(stopCtx)
		stopCancel()
		combined := errors.Join(fmt.Errorf("boxStartFailed: %w", err), stopErr)
		e.mu.Lock()
		if stopReceipt.BoxClosed {
			e.boxCloses++
		}
		e.recordFirstErrorLocked(combined)
		e.lastStop = &stopReceipt
		if stopErr != nil {
			e.dirty = true
			e.state = StateFailed
		} else {
			e.state = StateStopped
		}
		e.mu.Unlock()
		return combined
	}

	if opts.Route != nil && len(opts.Route.RuleSet) > 0 && instance.Router() != nil {
		for i := range opts.Route.RuleSet {
			for _, tag := range opts.Route.RuleSet[i].Tag {
				rs, ok := instance.Router().RuleSet(tag)
				if !ok || rs == nil {
					continue
				}
				if rs.Metadata().ContainsProcessRule {
					host.SetOwnerLookupMode(platform.OwnerLookupStrict)
				} else {
					rs.RegisterCallback(func(updated adapter.RuleSet) {
						if updated != nil && updated.Metadata().ContainsProcessRule {
							host.SetOwnerLookupMode(platform.OwnerLookupStrict)
						}
					})
				}
			}
		}
	}

	e.mu.Lock()
	e.active = run
	e.state = StateRunning
	e.lastStop = nil
	e.mu.Unlock()
	return nil
}

// Reload validates the new configuration before tearing down any active Box via
// single-Wait shutdown, then launches the replacement instance.
func (e *Engine) Reload(ctx context.Context, raw []byte, workingDir string, tunOwner *platform.OwnedTUNFD) error {
	e.op.Lock()
	defer e.op.Unlock()

	closeUnowned := func() error {
		if tunOwner != nil {
			err := tunOwner.CloseDescriptor()
			tunOwner = nil
			return err
		}
		return nil
	}

	e.mu.Lock()
	dirty := e.dirty
	principalErr := e.validatePrincipalLocked()
	if principalErr != nil {
		e.recordFirstErrorLocked(principalErr)
	}
	e.mu.Unlock()
	if dirty {
		return errors.Join(ErrDirty, closeUnowned())
	}
	if principalErr != nil {
		return errors.Join(principalErr, closeUnowned())
	}

	parsedOpts, err := parseOptions(ctx, raw, workingDir)
	if err != nil {
		e.mu.Lock()
		e.recordFirstErrorLocked(err)
		e.mu.Unlock()
		return errors.Join(err, closeUnowned())
	}

	if _, err := e.stopLocked(ctx); err != nil {
		return errors.Join(err, closeUnowned())
	}
	if e.fakeIPStorage != nil {
		_ = e.fakeIPStorage.Flush()
	}
	debug.FreeOSMemory()

	err = e.startLockedWithOptions(ctx, raw, workingDir, tunOwner, &parsedOpts)
	debug.FreeOSMemory()
	return err
}

// Stop executes a single-Wait teardown of the active Box and platform host.
// It is idempotent when idle or already cleanly stopped.
func (e *Engine) Stop(ctx context.Context) (StopReceipt, error) {
	e.op.Lock()
	defer e.op.Unlock()

	receipt, err := e.stopLocked(ctx)
	if e.fakeIPStorage != nil {
		_ = e.fakeIPStorage.Flush()
	}
	debug.FreeOSMemory()
	return receipt, err
}

func (e *Engine) stopLocked(ctx context.Context) (StopReceipt, error) {
	e.mu.Lock()
	run := e.active
	dirty := e.dirty
	last := e.lastStop
	e.mu.Unlock()

	if run == nil {
		if dirty {
			var r StopReceipt
			if last != nil {
				r = *last
			}
			return r, errors.Join(ErrDirty, e.firstErr)
		}
		if last != nil {
			return *last, nil
		}
		r := StopReceipt{
			BoxClosed:         true,
			PlatformClosed:    true,
			ResourcesReleased: true,
			Confirmed:         true,
		}
		return r, nil
	}

	e.mu.Lock()
	e.state = StateStopping
	e.mu.Unlock()

	if ctx == nil {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
	} else if _, hasDeadline := ctx.Deadline(); !hasDeadline {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, 15*time.Second)
		defer cancel()
	}

	receipt, err := run.closeWait(ctx)
	e.mu.Lock()
	defer e.mu.Unlock()
	if receipt.BoxClosed {
		e.boxCloses++
	}
	e.lastStop = &receipt
	if err != nil {
		e.dirty = true
		e.state = StateFailed
		e.active = nil
		e.recordFirstErrorLocked(err)
		return receipt, errors.Join(ErrDirty, err)
	}
	e.active = nil
	e.state = StateStopped
	return receipt, nil
}

func (e *Engine) Select(tag, member string) (string, error) {
	e.mu.Lock()
	run := e.active
	state := e.state
	e.mu.Unlock()
	if run == nil || run.core == nil || state != StateRunning {
		return "", platform.ErrClosed
	}
	out, ok := run.core.Outbound().Outbound(tag)
	if !ok {
		return "", ErrSelectorMissing
	}
	switch target := out.(type) {
	case *group.Selector:
		if !target.SelectOutbound(member) {
			return "", errors.New("selectorMemberRejected")
		}
		return target.Now(), nil
	case *group.Fallback:
		if !target.SelectOutbound(member) {
			return "", errors.New("selectorMemberRejected")
		}
		return target.Now(), nil
	default:
		return "", errors.New("notASelector")
	}
}

func (e *Engine) Status() Status {
	e.mu.Lock()
	run := e.active
	st := Status{
		State:          e.state,
		WorkerPID:      os.Getpid(),
		HasParentProof: e.parentProof != nil,
		WorkingDir:     e.lastWorkDir,
		SourceDigest:   e.lastDigest,
		BoxCreations:   e.boxCreations,
		BoxCloses:      e.boxCloses,
		Dirty:          e.dirty,
	}
	if e.parentProof != nil {
		st.ParentPID = e.parentProof.Parent.PID
		st.ParentMode = e.parentProof.Mode
		uid, rootAllowed, err := e.parentProof.OwnerPrincipal()
		if err == nil && uid != 0 && (os.Geteuid() != 0 || rootAllowed) {
			st.PrincipalUID = uid
			st.OwnerPrincipalAuthorized = true
		} else {
			st.PrincipalUID = e.parentProof.Principal.UID
			st.OwnerPrincipalAuthorized = false
			if err != nil {
				st.OwnerPrincipalError = err.Error()
			} else {
				st.OwnerPrincipalError = "kernelRequesterPrincipalAuthorizationRequired"
			}
		}
	} else if os.Geteuid() == 0 {
		st.OwnerPrincipalAuthorized = false
		st.OwnerPrincipalError = "parentProofMissingForRootSession"
	} else {
		st.OwnerPrincipalAuthorized = false
		st.OwnerPrincipalError = "parentProofMissing"
	}
	if e.firstErr != nil {
		st.FirstError = e.firstErr.Error()
	}
	if e.lastStop != nil {
		copyStop := *e.lastStop
		st.Stop = &copyStop
	}
	e.mu.Unlock()

	if run != nil {
		st.HasTUNFD = run.hasTUNFD
		st.WorkingDir = run.workingDir
		st.SourceDigest = run.sourceDigest
		if run.host != nil {
			st.OwnerLookupMode = run.host.OwnerLookupMode().String()
		}
		if run.plat != nil {
			r := run.plat.Receipt()
			st.Platform = &r
		}
	}
	return st
}

func normalizeRuntimeOptions(opts *option.Options, managedTUN bool) {
	if opts == nil {
		return
	}
	hasFakeIP := false
	fakeIPTags := make(map[string]struct{})
	if opts.DNS != nil {
		for i := range opts.DNS.Servers {
			if opts.DNS.Servers[i].Type == C.DNSTypeFakeIP {
				hasFakeIP = true
				if opts.DNS.Servers[i].Tag != "" {
					fakeIPTags[opts.DNS.Servers[i].Tag] = struct{}{}
				}
			}
		}
	}

	if hasFakeIP && opts.Route != nil {
		normalizeSniffRules(opts.Route.Rules)
	}

	if !managedTUN {
		return
	}

	var sawTUN, tunHasIPv4, tunHasIPv6 bool
	for i := range opts.Inbounds {
		switch opts.Inbounds[i].Type {
		case C.TypeMixed, C.TypeHTTP:
			if httpOpts, ok := opts.Inbounds[i].Options.(*option.HTTPMixedInboundOptions); ok && httpOpts != nil {
				httpOpts.SetSystemProxy = false
			}
		case C.TypeTun:
			sawTUN = true
			if tunOpts, ok := opts.Inbounds[i].Options.(*option.TunInboundOptions); ok && tunOpts != nil {
				//nolint:staticcheck
				if len(tunOpts.Inet4Address) > 0 {
					tunHasIPv4 = true
				}
				//nolint:staticcheck
				if len(tunOpts.Inet6Address) > 0 {
					tunHasIPv6 = true
				}
				for _, prefix := range tunOpts.Address {
					if prefix.Addr().Is4() {
						tunHasIPv4 = true
					} else if prefix.Addr().Is6() {
						tunHasIPv6 = true
					}
				}
			}
		}
	}

	if sawTUN && tunHasIPv4 && !tunHasIPv6 && opts.DNS != nil && hasFakeIP {
		for i := range opts.DNS.Servers {
			if opts.DNS.Servers[i].Type != C.DNSTypeFakeIP {
				continue
			}
			if fakeOpts, ok := opts.DNS.Servers[i].Options.(*option.FakeIPDNSServerOptions); ok && fakeOpts != nil {
				fakeOpts.Inet6Range = nil
			}
		}
		opts.DNS.Rules = stripAAAAFromFakeIPDNSRules(opts.DNS.Rules, fakeIPTags, false)
	}
}

func normalizeSniffRules(rules []option.Rule) {
	for i := range rules {
		switch rules[i].Type {
		case "", C.RuleTypeDefault:
			if rules[i].DefaultOptions.RuleAction.Action == C.RuleActionTypeSniff {
				rules[i].DefaultOptions.RuleAction.SniffOptions.OverrideDestination = true
			}
		case C.RuleTypeLogical:
			if rules[i].LogicalOptions.RuleAction.Action == C.RuleActionTypeSniff {
				rules[i].LogicalOptions.RuleAction.SniffOptions.OverrideDestination = true
			}
			normalizeSniffRules(rules[i].LogicalOptions.Rules)
		}
	}
}

func dnsRuleTargetServer(action option.DNSRuleAction) string {
	switch action.Action {
	case "", C.RuleActionTypeRoute:
		return action.RouteOptions.Server
	case C.RuleActionTypeEvaluate:
		return action.EvaluateOptions.Server
	default:
		return ""
	}
}

func stripAAAAFromQueryType(queryTypes []option.DNSQueryType) (filtered []option.DNSQueryType, removed bool) {
	if len(queryTypes) == 0 {
		return queryTypes, false
	}
	filtered = make([]option.DNSQueryType, 0, len(queryTypes))
	for _, qt := range queryTypes {
		if uint16(qt) == mDNS.TypeAAAA {
			removed = true
			continue
		}
		filtered = append(filtered, qt)
	}
	return filtered, removed
}

func stripAAAAFromFakeIPDNSRules(rules []option.DNSRule, fakeIPTags map[string]struct{}, forceStrip bool) []option.DNSRule {
	if len(rules) == 0 {
		return rules
	}
	kept := make([]option.DNSRule, 0, len(rules))
	for i := range rules {
		r := rules[i]
		switch r.Type {
		case "", C.RuleTypeDefault:
			targetsFakeIP := forceStrip
			if !targetsFakeIP {
				server := dnsRuleTargetServer(r.DefaultOptions.DNSRuleAction)
				_, targetsFakeIP = fakeIPTags[server]
			}
			if targetsFakeIP {
				filtered, removed := stripAAAAFromQueryType(r.DefaultOptions.QueryType)
				if removed && len(filtered) == 0 {
					continue
				}
				if removed {
					r.DefaultOptions.QueryType = filtered
				}
			}
			kept = append(kept, r)
		case C.RuleTypeLogical:
			targetsFakeIP := forceStrip
			if !targetsFakeIP {
				server := dnsRuleTargetServer(r.LogicalOptions.DNSRuleAction)
				_, targetsFakeIP = fakeIPTags[server]
			}
			if targetsFakeIP {
				origCount := len(r.LogicalOptions.Rules)
				r.LogicalOptions.Rules = stripAAAAFromFakeIPDNSRules(r.LogicalOptions.Rules, fakeIPTags, true)
				if len(r.LogicalOptions.Rules) == 0 || (r.LogicalOptions.Mode == C.LogicalTypeAnd && len(r.LogicalOptions.Rules) < origCount) {
					continue
				}
			}
			kept = append(kept, r)
		default:
			kept = append(kept, r)
		}
	}
	return kept
}

func configUsesProcessMatchingRules(opts *option.Options) bool {
	if opts == nil {
		return false
	}
	if opts.Route != nil {
		if routeRulesUseProcess(opts.Route.Rules) {
			return true
		}
		for i := range opts.Route.RuleSet {
			rs := &opts.Route.RuleSet[i]
			if rs.Type == "" || rs.Type == C.RuleSetTypeInline {
				if headlessRulesUseProcess(rs.InlineOptions.Rules) {
					return true
				}
			}
		}
	}
	if opts.DNS != nil && dnsRulesUseProcess(opts.DNS.Rules) {
		return true
	}
	return false
}

func routeRulesUseProcess(rules []option.Rule) bool {
	for i := range rules {
		switch rules[i].Type {
		case "", C.RuleTypeDefault:
			r := &rules[i].DefaultOptions
			if len(r.ProcessName) > 0 || len(r.ProcessPath) > 0 || len(r.ProcessPathRegex) > 0 ||
				len(r.PackageName) > 0 || len(r.PackageNameRegex) > 0 ||
				len(r.User) > 0 || len(r.UserID) > 0 {
				return true
			}
		case C.RuleTypeLogical:
			if routeRulesUseProcess(rules[i].LogicalOptions.Rules) {
				return true
			}
		}
	}
	return false
}

func dnsRulesUseProcess(rules []option.DNSRule) bool {
	for i := range rules {
		switch rules[i].Type {
		case "", C.RuleTypeDefault:
			r := &rules[i].DefaultOptions
			if len(r.ProcessName) > 0 || len(r.ProcessPath) > 0 || len(r.ProcessPathRegex) > 0 ||
				len(r.PackageName) > 0 || len(r.PackageNameRegex) > 0 ||
				len(r.User) > 0 || len(r.UserID) > 0 {
				return true
			}
		case C.RuleTypeLogical:
			if dnsRulesUseProcess(rules[i].LogicalOptions.Rules) {
				return true
			}
		}
	}
	return false
}

func headlessRulesUseProcess(rules []option.HeadlessRule) bool {
	for i := range rules {
		switch rules[i].Type {
		case "", C.RuleTypeDefault:
			r := &rules[i].DefaultOptions
			if len(r.ProcessName) > 0 || len(r.ProcessPath) > 0 || len(r.ProcessPathRegex) > 0 ||
				len(r.PackageName) > 0 || len(r.PackageNameRegex) > 0 {
				return true
			}
		case C.RuleTypeLogical:
			if headlessRulesUseProcess(rules[i].LogicalOptions.Rules) {
				return true
			}
		}
	}
	return false
}
