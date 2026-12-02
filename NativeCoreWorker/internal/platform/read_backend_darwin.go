//go:build darwin && cgo

package platform

import (
	"context"
	"errors"
	"os"

	"github.com/sagernet/sing-box/adapter"
	boxroute "github.com/sagernet/sing-box/route"
	"github.com/sagernet/sing/common/control"
	"local.tideway/nativeworker/internal/parent"
)

// Only the private host constructor installs this backend. Wire values cannot
// replace OS reads, install a success producer, or provide an effect grant.
type DarwinReadBackend struct {
	facts            func() (NativeSystemFacts, error)
	observe          func(context.Context) (DarwinObservation, error)
	defaultInterface func(context.Context) (*control.Interface, error)
	neighbors        func() ([]adapter.NeighborEntry, error)
	owner            func(context.Context, *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, SelfOwnerProof, error)
}

func realDarwinBackend() DarwinReadBackend {
	return DarwinReadBackend{nativeFacts, ObserveDarwin, defaultDarwinInterface, boxroute.ReadNeighborEntries, nativeConnectionOwner}
}

type OwnerPrincipal struct {
	uid                      uint32
	verified, rootAuthorized bool
}

func (p OwnerPrincipal) validate(euid int) error {
	if !p.verified || p.uid == 0 || (euid == 0 && !p.rootAuthorized) || (euid != 0 && p.uid != uint32(euid)) {
		return errors.New("kernelRequesterPrincipalAuthorizationRequired")
	}
	return nil
}

func boolInt(v bool) int {
	if v {
		return 1
	}
	return 0
}

func NewDarwinHostForParent(id Identity, proof parent.Proof) (*DarwinHost, error) {
	return NewDarwinHostForSession(id, &proof, nil)
}

// NewDarwinHostForSession installs the live Darwin read/TUN host for a session.
// When proof is provided, FindConnectionOwner is strictly scoped to the verified
// requester UID; when tunOwner is non-nil, OpenInterface adopts that owned utun FD.
func NewDarwinHostForSession(id Identity, proof *parent.Proof, tunOwner *OwnedTUNFD) (*DarwinHost, error) {
	backend := realDarwinBackend()
	h := newDarwinHost(id, backend)
	if proof != nil {
		uid, rootAllowed, err := proof.OwnerPrincipal()
		if err != nil {
			h.backend.owner = func(context.Context, *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
				return nil, SelfOwnerProof{}, err
			}
		} else {
			scope := OwnerPrincipal{uid: uid, verified: true, rootAuthorized: rootAllowed}
			h.backend.owner = func(ctx context.Context, r *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
				return nativeOwnerForPrincipalMode(ctx, r, scope, h.OwnerLookupMode())
			}
		}
	} else {
		h.backend.owner = func(ctx context.Context, r *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
			scope := OwnerPrincipal{uid: uint32(os.Geteuid()), verified: os.Getuid() == os.Geteuid() && os.Geteuid() != 0}
			return nativeOwnerForPrincipalMode(ctx, r, scope, h.OwnerLookupMode())
		}
	}
	h.effects.tunOwner = tunOwner
	return h, nil
}
