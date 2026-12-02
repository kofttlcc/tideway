//go:build darwin && cgo

package platform

import (
	"errors"
	"fmt"
	"sync"
	"sync/atomic"
	"time"

	"golang.org/x/sys/unix"
	"local.tideway/nativeworker/internal/ownedtun"
	"local.tideway/nativeworker/internal/parent"
)

const tunIdentityRecheckInterval = 30 * time.Second

// OwnedTUNFD takes exclusive ownership of an OS utun file descriptor received
// over SCM_RIGHTS or inherited explicitly by the session, validating kernel
// resource identity at open and periodically via lightweight C verification,
// while permitting concurrent RX/TX borrows serialized against CloseDescriptor.
type OwnedTUNFD struct {
	mu               sync.RWMutex
	fd               int
	identity         parent.ResourceIdentity
	lastVerifiedNano atomic.Int64
	closeAttempted   bool
	closed           bool
	firstErr         error
	closeErr         error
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
	owned := &OwnedTUNFD{fd: fd, identity: id}
	owned.lastVerifiedNano.Store(time.Now().UnixNano())
	return owned, nil
}

func (o *OwnedTUNFD) stateErrLocked() error {
	if o.closeAttempted {
		return errors.Join(errors.New("ownedTUNClosed"), o.firstErr, o.closeErr)
	}
	if o.firstErr != nil {
		return o.firstErr
	}
	return nil
}

func (o *OwnedTUNFD) revalidateWriteLocked(now int64) error {
	if err := o.stateErrLocked(); err != nil {
		return err
	}
	if now-o.lastVerifiedNano.Load() < int64(tunIdentityRecheckInterval) {
		return nil
	}
	if err := parent.VerifyUTUNResourceFast(o.fd, o.identity); err != nil {
		o.firstErr = err
		return o.firstErr
	}
	o.lastVerifiedNano.Store(now)
	return nil
}

func (o *OwnedTUNFD) WithDescriptor(fn func(int) error) error {
	if o == nil {
		return errors.New("ownedTUNMissing")
	}
	now := time.Now().UnixNano()
	if now-o.lastVerifiedNano.Load() >= int64(tunIdentityRecheckInterval) {
		o.mu.Lock()
		err := o.revalidateWriteLocked(now)
		o.mu.Unlock()
		if err != nil {
			return err
		}
	}

	o.mu.RLock()
	if err := o.stateErrLocked(); err != nil {
		o.mu.RUnlock()
		return err
	}
	err := fn(o.fd)
	o.mu.RUnlock()

	if errors.Is(err, unix.EBADF) {
		o.mu.Lock()
		if o.firstErr == nil {
			o.firstErr = err
		}
		o.mu.Unlock()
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
