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
	"path/filepath"
	"reflect"
	"sync"
	"syscall"
	"unsafe"

	"golang.org/x/sys/unix"
)

// ExpectedTeam can be populated at link time via
// -ldflags "-X local.tideway/nativeworker/internal/parent.ExpectedTeam=TEAMID".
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

type watchedFileStat struct {
	path      string
	dev       int32
	ino       uint64
	size      int64
	mode      uint16
	mtimeSec  int64
	mtimeNsec int64
	ctimeSec  int64
	ctimeNsec int64
}

func captureWatchedFileStat(path string) (watchedFileStat, bool) {
	if path == "" {
		return watchedFileStat{}, false
	}
	var st unix.Stat_t
	if err := unix.Lstat(path, &st); err != nil {
		return watchedFileStat{}, false
	}
	return watchedFileStat{
		path:      path,
		dev:       st.Dev,
		ino:       st.Ino,
		size:      st.Size,
		mode:      st.Mode,
		mtimeSec:  st.Mtimespec.Sec,
		mtimeNsec: st.Mtimespec.Nsec,
		ctimeSec:  st.Ctimespec.Sec,
		ctimeNsec: st.Ctimespec.Nsec,
	}, true
}

func (w watchedFileStat) unchanged() bool {
	cur, ok := captureWatchedFileStat(w.path)
	return ok && cur == w
}

func collectWatchedFiles(p Proof) []watchedFileStat {
	candidates := make([]string, 0, 7)
	if exe, err := os.Executable(); err == nil && exe != "" {
		candidates = append(candidates, exe)
	}
	if p.Parent.Path != "" {
		candidates = append(candidates, p.Parent.Path)
	}
	if p.Principal.Path != "" && p.Principal.Path != p.Parent.Path {
		candidates = append(candidates, p.Principal.Path)
	}
	if p.Contents != "" && p.Mode != "local-dev-unbundled" {
		candidates = append(candidates, filepath.Join(p.Contents, "Resources/NativeParentTrust.json"))
		profiles := filepath.Join(p.Contents, "Resources/NativeWorkerProfiles.json")
		if _, err := os.Lstat(profiles); err == nil {
			candidates = append(candidates, profiles)
		}
		if p.Mode == "development" {
			versionDir := filepath.Dir(filepath.Dir(p.Contents))
			candidates = append(candidates,
				filepath.Join(versionDir, "Installation.json"),
				"/Library/LaunchDaemons/local.tideway.native.tunhelper.plist",
			)
		}
	}
	out := make([]watchedFileStat, 0, len(candidates))
	for _, path := range candidates {
		snap, ok := captureWatchedFileStat(path)
		if !ok {
			return nil
		}
		out = append(out, snap)
	}
	return out
}

func peerMatchesFast(fd int, expected Peer, requirePPID bool) bool {
	if expected.PID <= 0 || expected.ExecutionVersion == 0 || expected.StartSeconds == 0 || expected.BootID == "" {
		return false
	}
	bootC := C.CString(expected.BootID)
	defer C.free(unsafe.Pointer(bootC))
	reqPPID := C.int(0)
	if requirePPID {
		reqPPID = 1
	}
	rc := C.tideway_parent_peer_matches(
		C.int(fd),
		C.int(expected.PID),
		C.uint32_t(expected.UID),
		C.uint32_t(expected.ExecutionVersion),
		C.uint64_t(expected.StartSeconds),
		C.uint64_t(expected.StartMicroseconds),
		bootC,
		reqPPID,
	)
	return rc == 0
}

// One responsibility scope is shared by all copies of a captured proof.
// raw.Control uses net.UnixConn's own descriptor barrier, including Close.
type proofOwner struct {
	mu           sync.Mutex
	raw          syscall.RawConn
	watchedFiles []watchedFileStat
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
	p.owner = &proofOwner{
		raw:          raw,
		watchedFiles: collectWatchedFiles(p),
	}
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
	value := C.tideway_parent_proof(C.int(fd), workerC, teamC, &code)
	if value == nil {
		return p, fmt.Errorf("trustedParentKernelCodePathUnavailable:stage:%d", int(code))
	}
	defer C.tideway_parent_free(unsafe.Pointer(value))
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

func (p Proof) fastRevalidateHeld(held int) bool {
	if p.owner == nil || len(p.owner.watchedFiles) == 0 {
		return false
	}
	curObj, err := ObserveResource(held)
	if err != nil || curObj != p.channelObject {
		return false
	}
	if !peerMatchesFast(held, p.Parent, true) {
		return false
	}
	if os.Geteuid() == 0 && !peerMatchesFast(4, p.Principal, false) {
		return false
	}
	for _, w := range p.owner.watchedFiles {
		if !w.unchanged() {
			return false
		}
	}
	return true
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
	var fastOK bool
	e := p.owner.raw.Control(func(held uintptr) {
		if int(held) != fd || fd != p.channelFD {
			inner = errors.New("controlOwnerMismatch")
			return
		}
		if p.fastRevalidateHeld(int(held)) {
			fastOK = true
			return
		}
		next, inner = Capture(int(held))
	})
	e = errors.Join(e, inner)
	if e != nil {
		return e
	}
	if fastOK {
		return nil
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
