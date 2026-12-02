package platform

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/option"
	"net/url"
	"strings"
	"sync"
	"time"
)

var ErrJournalBroker = errors.New("protectedJournalBrokerCapabilityUnavailable")

// The existing protected helper/journal owns reversible network effects.
// There is no string-command RPC or independent privileged installation path.
// A session may be used only by a kernel/code-validated broker lease, and its
// Restore must perform readback before the core arbiter may release ownership.
type NetworkEffectJournal interface {
	Revalidate(context.Context, Identity, string) error
	ProcessPlatformOptions(context.Context, option.TunPlatformOptions) error
	FlushDNS(context.Context) error
	CreateBridge(context.Context, adapter.BridgeOptions) (adapter.BridgeSession, error)
	RestoreAndReadback(context.Context) error
}
type ProductionEffects struct {
	closeErr           error
	closedDone         chan struct{}
	mu                 sync.Mutex
	active             sync.WaitGroup
	id                 Identity
	composition        string
	journal            NetworkEffectJournal
	notificationSubmit func(context.Context, *adapter.Notification) error
	notificationCancel func(context.Context, string) error
	shell              func(context.Context, ShellRequest) (adapter.ShellSession, error)
	notifications      map[string]string
	sessions           []closeable
	closed             bool
}

func productionEffects(id Identity, composition string, journal NetworkEffectJournal) *ProductionEffects {
	return &ProductionEffects{id: id, composition: composition, journal: journal, notificationSubmit: nativeNotificationSubmit, notificationCancel: nativeNotificationCancel, shell: openBoundedSFTP, notifications: map[string]string{}, closedDone: make(chan struct{})}
}
func (p *ProductionEffects) network(ctx context.Context) error {
	if p.journal == nil {
		return ErrJournalBroker
	}
	return p.journal.Revalidate(ctx, p.id, p.composition)
}
func notificationKey(n *adapter.Notification) string {
	return fmt.Sprintf("%s:%d", n.Identifier, n.TypeID)
}
func (p *ProductionEffects) Handle(ctx context.Context, r Request, in any) (any, error) {
	p.mu.Lock()
	closed := p.closed
	if !closed {
		p.active.Add(1)
	}
	p.mu.Unlock()
	if closed {
		return nil, ErrClosed
	}
	defer p.active.Done()
	if r.Identity != p.id {
		return nil, ErrStale
	}
	if e := ctx.Err(); e != nil {
		return nil, e
	}
	switch r.Method {
	case ProcessPlatformOptions:
		opts, ok := in.(option.TunPlatformOptions)
		if !ok {
			return nil, ErrUnknown
		}
		if opts.HTTPProxy == nil || !opts.HTTPProxy.Enabled {
			return nil, nil
		}
		if e := p.network(ctx); e != nil {
			return nil, e
		}
		return nil, p.journal.ProcessPlatformOptions(ctx, opts)
	case ClearDNSCache:
		if e := p.network(ctx); e != nil {
			return nil, e
		}
		return nil, p.journal.FlushDNS(ctx)
	case CreateBridge:
		opts, ok := in.(adapter.BridgeOptions)
		if !ok || opts.MTU == 0 || opts.MTU > 2016 || len(opts.BridgeName) > 64 || strings.ContainsAny(opts.BridgeName, "\x00/\n") || len(opts.Interface) > 64 || strings.ContainsAny(opts.Interface, "\x00/\n") {
			return nil, ErrUnknown
		}
		if e := p.network(ctx); e != nil {
			return nil, e
		}
		session, e := p.journal.CreateBridge(ctx, opts)
		if e != nil {
			if session != nil {
				if cleanup := session.Close(); cleanup != nil {
					e = errors.Join(e, cleanup, ErrProducerCleanupUnknown)
					p.mu.Lock()
					p.sessions = append(p.sessions, session)
					p.mu.Unlock()
				}
			}
			return nil, e
		}
		if session == nil {
			return nil, ErrUnknown
		}
		if session.FileDescriptor() < 0 {
			cleanup := session.Close()
			if cleanup != nil {
				p.mu.Lock()
				p.sessions = append(p.sessions, session)
				p.mu.Unlock()
				return nil, errors.Join(ErrUnknown, cleanup, ErrProducerCleanupUnknown)
			}
			return nil, ErrUnknown
		}
		p.mu.Lock()
		if p.closed {
			p.mu.Unlock()
			return nil, errors.Join(ErrClosed, session.Close())
		}
		p.sessions = append(p.sessions, session)
		p.mu.Unlock()
		return session, nil
	case SendNotification:
		n, ok := in.(*adapter.Notification)
		if !ok || n == nil {
			return nil, ErrUnknown
		}
		if len(n.Identifier) == 0 || len(n.Identifier) > 128 || len(n.Title) > 1024 || len(n.Subtitle) > 1024 || len(n.Body) > 16384 || len(n.OpenURL) > 2048 || strings.ContainsRune(n.Identifier, 0) {
			return nil, ErrUnknown
		}
		if n.OpenURL != "" {
			u, e := url.Parse(n.OpenURL)
			if e != nil || u.Scheme != "https" || u.Host == "" || u.User != nil {
				return nil, errors.New("notificationOpenURLRejected")
			}
		}
		original := notificationKey(n)
		copy := *n
		copy.Identifier = "local.tideway." + p.id.Session + "." + p.id.Instance + "." + effectKey(original)
		p.mu.Lock()
		if len(p.notifications) >= 64 && p.notifications[original] == "" {
			p.mu.Unlock()
			return nil, ErrCapacity
		}
		p.notifications[original] = copy.Identifier
		p.mu.Unlock()
		e := p.notificationSubmit(ctx, &copy)
		if e != nil {
			return nil, e
		}
		if ctx.Err() != nil {
			return nil, errors.Join(ErrProducerCleanupUnknown, ctx.Err())
		}
		return nil, nil
	case CancelNotification:
		n, ok := in.(CancelNotificationRequest)
		if !ok {
			return nil, ErrUnknown
		}
		key := fmt.Sprintf("%s:%d", n.Identifier, n.TypeID)
		p.mu.Lock()
		owned := p.notifications[key]
		p.mu.Unlock()
		if owned == "" {
			return nil, errors.New("notificationNotOwned")
		}
		if e := p.notificationCancel(ctx, owned); e != nil {
			return nil, e
		}
		p.mu.Lock()
		delete(p.notifications, key)
		p.mu.Unlock()
		return nil, nil
	case OpenShellSession:
		req, ok := in.(ShellRequest)
		if !ok {
			return nil, ErrUnknown
		}
		session, e := p.shell(ctx, req)
		if e != nil {
			if session != nil {
				if cleanup := session.Close(); cleanup != nil {
					e = errors.Join(e, cleanup, ErrProducerCleanupUnknown)
					p.mu.Lock()
					p.sessions = append(p.sessions, session)
					p.mu.Unlock()
				}
			}
			return nil, e
		}
		if session == nil {
			return nil, ErrUnknown
		}
		p.mu.Lock()
		if p.closed {
			p.mu.Unlock()
			return nil, errors.Join(ErrClosed, session.Close())
		}
		p.sessions = append(p.sessions, session)
		p.mu.Unlock()
		return session, nil
	default:
		return nil, ErrUnknown
	}
}
func effectKey(s string) string { b, _ := effectDigest(s); return b[:32] }
func (p *ProductionEffects) Close() error {
	p.mu.Lock()
	if p.closed {
		done := p.closedDone
		p.mu.Unlock()
		<-done
		p.mu.Lock()
		e := p.closeErr
		p.mu.Unlock()
		return e
	}
	p.closed = true
	p.mu.Unlock()
	p.active.Wait()
	p.mu.Lock()
	keys := []string{}
	for _, key := range p.notifications {
		keys = append(keys, key)
	}
	sessions := append([]closeable{}, p.sessions...)
	p.mu.Unlock()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	var errs []error
	for _, s := range sessions {
		errs = append(errs, s.Close())
	}
	for _, key := range keys {
		errs = append(errs, p.notificationCancel(ctx, key))
	}
	if p.journal != nil {
		errs = append(errs, p.journal.RestoreAndReadback(ctx))
	}
	p.mu.Lock()
	p.closeErr = errors.Join(errs...)
	e := p.closeErr
	close(p.closedDone)
	p.mu.Unlock()
	return e
}

// Audit projection carries no authority and never includes a private key.
func (p *ProductionEffects) Receipt() json.RawMessage {
	p.mu.Lock()
	defer p.mu.Unlock()
	b, _ := json.Marshal(map[string]any{"notificationsRetained": len(p.notifications), "sessionsRetained": len(p.sessions), "closed": p.closed, "journalBrokerPresent": p.journal != nil, "ordinaryEffectsAuthorized": false})
	return b
}
