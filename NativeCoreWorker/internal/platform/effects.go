//go:build darwin && cgo

package platform

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"sync"

	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-tun"
	"golang.org/x/sys/unix"
	"local.tideway/nativeworker/internal/ownedtun"
)

var ErrEffectAuthorization = errors.New("systemEffectAuthorizationRequired")

type EffectBroker struct {
	Identity  Identity
	mu        sync.Mutex
	closed    bool
	raw       func(*tun.Options) (tun.Tun, error)
	tunOwner  *OwnedTUNFD
	markDirty func(string)
	producers *ProductionEffects
}

func (b *EffectBroker) isClosed() bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.closed
}

func (b *EffectBroker) takeTUNOwner() (*OwnedTUNFD, bool) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.closed {
		return nil, true
	}
	owner := b.tunOwner
	b.tunOwner = nil
	return owner, false
}

func (b *EffectBroker) Handle(ctx context.Context, r Request, in any) (any, error) {
	if r.Identity != b.Identity {
		return nil, ErrStale
	}
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	if b.isClosed() {
		return nil, ErrClosed
	}
	switch r.Method {
	case OpenInterface:
		req, ok := in.(InterfaceRequest)
		if !ok || req.Options == nil {
			return nil, ErrUnknown
		}
		owner, closed := b.takeTUNOwner()
		if closed {
			return nil, ErrClosed
		}
		if owner != nil {
			var actualName string
			if nameErr := owner.WithDescriptor(func(fd int) error {
				var e error
				actualName, e = unix.GetsockoptString(fd, 2, 2)
				return e
			}); nameErr != nil {
				cleanup := owner.CloseDescriptor()
				if cleanup != nil && b.markDirty != nil {
					b.markDirty("ownedTUNNameLookupCleanupUnknown")
				}
				return nil, errors.Join(nameErr, cleanup)
			}
			if actualName != "" {
				req.Options.Name = actualName
			}
			opts := *req.Options
			hooks := ownedtun.Hooks{
				Start: func() error {
					var ifName string
					err := owner.WithDescriptor(func(fd int) error {
						var e error
						ifName, e = unix.GetsockoptString(fd, 2, 2)
						return e
					})
					if err != nil {
						return err
					}
					if !opts.EXP_ExternalConfiguration && opts.InterfaceMonitor != nil && ifName != "" {
						opts.InterfaceMonitor.RegisterMyInterface(ifName)
					}
					return nil
				},
				UpdateRouteOptions: func(tun.Options) error {
					return nil
				},
				CloseEffects: func() error {
					return nil
				},
			}
			nt, e := ownedtun.New(opts, owner, hooks)
			if e != nil {
				var cleanup error
				if nt != nil {
					cleanup = nt.Close()
				} else {
					cleanup = owner.CloseDescriptor()
				}
				e = errors.Join(e, cleanup)
				if cleanup != nil && b.markDirty != nil {
					b.markDirty("ownedTUNConstructorCleanupUnknown")
				}
				return nil, e
			}
			return &ownedDarwinTUN{DarwinTUN: nt}, nil
		}
		if b.raw == nil {
			return nil, errors.New("rawDarwinTUNProducerNotEnabled")
		}
		value, e := b.raw(req.Options)
		if e != nil {
			if value != nil {
				cleanup := value.Close()
				e = errors.Join(e, cleanup)
				if cleanup != nil && b.markDirty != nil {
					b.markDirty("rawTUNConstructorCleanupUnknown")
				}
			}
			return nil, e
		}
		if value == nil {
			return nil, ErrUnknown
		}
		darwin, ok := value.(tun.DarwinTUN)
		if !ok {
			cleanup := value.Close()
			if cleanup != nil && b.markDirty != nil {
				b.markDirty("rawTUNCapabilityCleanupUnknown")
			}
			return nil, errors.Join(errors.New("DarwinTUNBatchCapabilityMissing"), cleanup)
		}
		return &ownedDarwinTUN{DarwinTUN: darwin}, nil
	case ProcessPlatformOptions:
		opts, ok := in.(option.TunPlatformOptions)
		if !ok {
			return nil, ErrUnknown
		}
		if opts.HTTPProxy == nil || !opts.HTTPProxy.Enabled {
			return nil, nil
		}
		if b.producers == nil {
			return nil, ErrUnavailable
		}
		return b.producers.Handle(ctx, r, in)
	case ClearDNSCache, CreateBridge, OpenShellSession, SendNotification, CancelNotification:
		if b.producers == nil {
			return nil, ErrUnavailable
		}
		value, e := b.producers.Handle(ctx, r, in)
		if errors.Is(e, ErrProducerCleanupUnknown) && b.markDirty != nil {
			b.markDirty("effectProducerCleanupUnknown")
		}
		return value, e
	default:
		return nil, ErrUnknown
	}
}

func effectDigest(in any) (string, error) {
	bytes, e := json.Marshal(in)
	if e != nil {
		return "", e
	}
	hash := sha256.Sum256(bytes)
	return hex.EncodeToString(hash[:]), nil
}

func rawDarwinConstructor(options *tun.Options) (tun.Tun, error) { return tun.New(*options) }

type ownedDarwinTUN struct {
	tun.DarwinTUN
	err  error
	once sync.Once
}

func (t *ownedDarwinTUN) Close() error {
	t.once.Do(func() { t.err = t.DarwinTUN.Close() })
	return t.err
}

var _ tun.DarwinTUN = (*ownedDarwinTUN)(nil)

func (b *EffectBroker) closeEffects() error {
	b.mu.Lock()
	b.closed = true
	owner := b.tunOwner
	b.tunOwner = nil
	b.mu.Unlock()

	var ownerErr error
	if owner != nil {
		ownerErr = owner.CloseDescriptor()
	}
	var prodErr error
	if b.producers != nil {
		prodErr = b.producers.Close()
	}
	return errors.Join(ownerErr, prodErr)
}
