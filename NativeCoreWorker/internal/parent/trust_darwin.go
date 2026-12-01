//go:build darwin && cgo

package parent

/*
#cgo CFLAGS: -fobjc-arc -fblocks -Wno-deprecated-declarations
#cgo LDFLAGS: -framework Foundation -framework Security -lbsm
#include "trust.h"
#include <stdlib.h>
*/
import "C"
import (
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"reflect"
	"sync"
	"syscall"
	"unsafe"
)

// ExpectedTeam can be populated at link time via
// -ldflags "-X local.xiliu/nativeworker/internal/parent.ExpectedTeam=TEAMID".
// Empty means validate against the sealed outer App / component TeamIdentifier
// in development mode instead of pinning a placeholder constant.
var ExpectedTeam = ""

type Peer struct {
	PID               int     `json:"pid"`
	UID               uint32  `json:"uid"`
	GID               uint32  `json:"gid"`
	ExecutionVersion  uint32  `json:"executionVersion"`
	StartSeconds      uint64  `json:"startSeconds"`
	StartMicroseconds uint64  `json:"startMicroseconds"`
	Path              string  `json:"path"`
	SHA256            string  `json:"sha256"`
	CDHash            string  `json:"cdhash"`
	Identifier        string  `json:"identifier"`
	BootID            string  `json:"bootID"`
	Team              *string `json:"team"`
}

type Binding struct {
	Profile              string `json:"profile"`
	ProfileDigest        string `json:"profileDigest"`
	CompositionDigest    string `json:"compositionDigest"`
	SourceMetadataDigest string `json:"sourceMetadataDigest"`
}

type Proof struct {
	Parent, Principal                              Peer
	Mode, Contents, ManifestSHA256, ProfilesSHA256 string
	Bindings                                       []Binding
	NoWireGrants                                   bool
	verified                                       bool
	channelFD                                      int
	channelObject                                  ResourceIdentity
	owner                                          *proofOwner
}

// One responsibility scope is shared by all copies of a captured proof.
// raw.Control uses net.UnixConn's own descriptor barrier, including Close.
type proofOwner struct {
	mu  sync.Mutex
	raw syscall.RawConn
}

func CaptureChannel(channel *net.UnixConn) (Proof, error) {
	var p Proof
	if channel == nil {
		return p, errors.New("parentChannelMissing")
	}
	raw, err := channel.SyscallConn()
	if err != nil {
		return p, err
	}
	var inner error
	err = raw.Control(func(fd uintptr) { p, inner = Capture(int(fd)) })
	if err != nil || inner != nil {
		return p, errors.Join(err, inner)
	}
	p.owner = &proofOwner{raw: raw}
	return p, nil
}

func Capture(fd int) (Proof, error) {
	var p Proof
	path, e := os.Executable()
	if e != nil {
		return p, e
	}
	workerC := C.CString(path)
	teamC := C.CString(ExpectedTeam)
	defer func() {
		C.free(unsafe.Pointer(workerC))
		C.free(unsafe.Pointer(teamC))
	}()
	var code C.int
	value := C.xiliu_parent_proof(C.int(fd), workerC, teamC, &code)
	if value == nil {
		return p, fmt.Errorf("trustedParentKernelCodePathUnavailable:stage:%d", int(code))
	}
	defer C.xiliu_parent_free(unsafe.Pointer(value))
	if e = json.Unmarshal([]byte(C.GoString(value)), &p); e != nil {
		return p, e
	}
	p.verified = true
	p.channelFD = fd
	p.channelObject, e = ObserveResource(fd)
	if e != nil {
		return Proof{}, e
	}
	return p, nil
}

func (p Proof) Revalidate(fd int) error {
	if !p.verified {
		return errors.New("trustedParentNotVerified")
	}
	if p.owner == nil {
		return errors.New("controlOwnerRequired")
	}
	var next Proof
	var inner error
	e := p.owner.raw.Control(func(held uintptr) {
		if int(held) != fd || fd != p.channelFD {
			inner = errors.New("controlOwnerMismatch")
			return
		}
		next, inner = Capture(int(held))
	})
	e = errors.Join(e, inner)
	if e != nil {
		return e
	}
	next.owner = p.owner
	if !reflect.DeepEqual(p, next) {
		return errors.New("trustedParentKernelCodePathChanged")
	}
	return nil
}

func (p Proof) OriginalControlDescriptor() (int, error) {
	if !p.verified {
		return -1, errors.New("trustedParentNotVerified")
	}
	if e := p.Revalidate(p.channelFD); e != nil {
		return -1, e
	}
	return p.channelFD, nil
}

func (p Proof) Binding(profile, composition string) (Binding, error) {
	if !p.verified {
		return Binding{}, errors.New("trustedParentNotVerified")
	}
	for _, b := range p.Bindings {
		if b.Profile == profile && b.CompositionDigest == composition {
			return b, nil
		}
	}
	return Binding{}, errors.New("trustedParentCompositionRejected")
}

func (p Proof) OwnerPrincipal() (uint32, bool, error) {
	if !p.verified || p.Principal.UID == 0 || p.Principal.ExecutionVersion == 0 || p.Principal.StartSeconds == 0 {
		return 0, false, errors.New("kernelRequesterPrincipalAuthorizationRequired")
	}
	return p.Principal.UID, p.Mode == "development" && p.Parent.UID == 0, nil
}
