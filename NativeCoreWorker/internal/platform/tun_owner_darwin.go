//go:build darwin && cgo

package platform

import (
	"errors"
	"fmt"
	"sync"

	"golang.org/x/sys/unix"
	"local.xiliu/nativeworker/internal/ownedtun"
	"local.xiliu/nativeworker/internal/parent"
)

// OwnedTUNFD takes exclusive ownership of an OS utun file descriptor received
// over SCM_RIGHTS or inherited explicitly by the session, validating kernel
// resource identity before use and poisoning on EBADF or identity change.
type OwnedTUNFD struct {
	mu             sync.Mutex
	fd             int
	identity       parent.ResourceIdentity
	closeAttempted bool
	closed         bool
	firstErr       error
	closeErr       error
}

var _ ownedtun.DescriptorOwner = (*OwnedTUNFD)(nil)

func NewOwnedTUNFD(fd int) (*OwnedTUNFD, error) {
	if fd < 0 {
		return nil, errors.New("ownedTUNInvalidDescriptor")
	}
	flags, err := unix.FcntlInt(uintptr(fd), unix.F_GETFD, 0)
	if err != nil {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("ownedTUNGetFD: %w", err)
	}
	if _, err := unix.FcntlInt(uintptr(fd), unix.F_SETFD, flags|unix.FD_CLOEXEC); err != nil {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("ownedTUNSetCloexec: %w", err)
	}
	id, err := parent.ObserveResource(fd)
	if err != nil {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("ownedTUNObserve: %w", err)
	}
	if id.Object == 0 || id.ControlName != "com.apple.net.utun_control" {
		_ = unix.Close(fd)
		return nil, errors.New("ownedTUNNotUtunControlSocket")
	}
	return &OwnedTUNFD{fd: fd, identity: id}, nil
}

func (o *OwnedTUNFD) validateLocked() error {
	if o.closeAttempted {
		return errors.Join(errors.New("ownedTUNClosed"), o.firstErr, o.closeErr)
	}
	if o.firstErr != nil {
		return o.firstErr
	}
	actual, err := parent.ObserveResource(o.fd)
	if err != nil || actual != o.identity {
		if err == nil {
			err = errors.New("ownedTUNIdentityChanged")
		}
		o.firstErr = err
		return o.firstErr
	}
	return nil
}

func (o *OwnedTUNFD) WithDescriptor(fn func(int) error) error {
	if o == nil {
		return errors.New("ownedTUNMissing")
	}
	o.mu.Lock()
	defer o.mu.Unlock()
	if err := o.validateLocked(); err != nil {
		return err
	}
	err := fn(o.fd)
	if errors.Is(err, unix.EBADF) && o.firstErr == nil {
		o.firstErr = err
	}
	return err
}

func (o *OwnedTUNFD) CloseDescriptor() error {
	if o == nil {
		return nil
	}
	o.mu.Lock()
	defer o.mu.Unlock()
	if o.closeAttempted {
		return errors.Join(o.firstErr, o.closeErr)
	}
	o.closeAttempted = true
	err := unix.Close(o.fd)
	o.closeErr = err
	o.closed = err == nil
	if err != nil && o.firstErr == nil {
		o.firstErr = err
	}
	return errors.Join(o.firstErr, o.closeErr)
}
