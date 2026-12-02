//go:build darwin && cgo

package parent

/*
#include "trust.h"
*/
import "C"
import (
	"encoding/json"
	"errors"
	"unsafe"

	"golang.org/x/sys/unix"
)

type ResourceIdentity struct {
	Device      uint64 `json:"device"`
	Inode       uint64 `json:"inode"`
	Mode        uint32 `json:"mode"`
	Object      uint64 `json:"object"`
	SocketKind  int    `json:"socketKind,omitempty"`
	Family      int    `json:"family,omitempty"`
	SocketType  int    `json:"socketType,omitempty"`
	ControlID   uint32 `json:"controlID,omitempty"`
	Unit        uint32 `json:"unit,omitempty"`
	ControlName string `json:"controlName,omitempty"`
}

func ObserveResource(fd int) (ResourceIdentity, error) {
	var r ResourceIdentity
	var code C.int
	x := C.tideway_broker_resource(C.int(fd), &code)
	if x == nil {
		return r, errors.New("brokerResourceKernelObjectUnavailable")
	}
	defer C.tideway_parent_free(unsafe.Pointer(x))
	if err := json.Unmarshal([]byte(C.GoString(x)), &r); err != nil {
		return r, err
	}
	return r, nil
}

func VerifyUTUNResourceFast(fd int, expected ResourceIdentity) error {
	if fd < 0 || expected.Object == 0 || expected.ControlName != "com.apple.net.utun_control" {
		return errors.New("ownedTUNIdentityChanged")
	}
	rc := C.tideway_broker_verify_utun_fast(
		C.int(fd),
		C.uint64_t(expected.Device),
		C.uint64_t(expected.Inode),
		C.uint32_t(expected.Mode),
		C.uint64_t(expected.Object),
		C.uint32_t(expected.ControlID),
		C.uint32_t(expected.Unit),
	)
	if rc == 0 {
		return nil
	}
	if rc == C.int(unix.EBADF) {
		return unix.EBADF
	}
	return errors.New("ownedTUNIdentityChanged")
}

func ObserveSelf() (Peer, error) {
	var p Peer
	var code C.int
	x := C.tideway_broker_self(&code)
	if x == nil {
		return p, errors.New("brokerSelfKernelExecutionUnavailable")
	}
	defer C.tideway_parent_free(unsafe.Pointer(x))
	if err := json.Unmarshal([]byte(C.GoString(x)), &p); err != nil {
		return p, err
	}
	return p, nil
}
