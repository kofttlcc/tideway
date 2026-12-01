//go:build !windows && !plan9 && !solaris && !aix && !android

package bbolt

import (
	stdErrors "errors"
	"fmt"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/unix"

	"github.com/sagernet/bbolt/errors"
	"github.com/sagernet/bbolt/internal/common"
)

// flock acquires an advisory lock on a file descriptor.
func flock(db *DB, exclusive bool, timeout time.Duration) error {
	var t time.Time
	if timeout != 0 {
		t = time.Now()
	}
	var fd uintptr
	if db.managed == nil { fd = db.file.Fd() }
	flag := syscall.LOCK_NB
	if exclusive {
		flag |= syscall.LOCK_EX
	} else {
		flag |= syscall.LOCK_SH
	}
	for {
		// Attempt to obtain an exclusive lock.
		var err error
		if db.managed != nil {
			err = db.managed.owner.WithManagedFileDescriptor(db.file, func(originalFD int) error {
				return syscall.Flock(originalFD, flag)
			})
		} else {
			err = syscall.Flock(int(fd), flag)
		}
		if err == nil {
			return nil
		}
		if db.managed != nil {
			if !stdErrors.Is(err, syscall.EWOULDBLOCK) { return err }
		} else if err != syscall.EWOULDBLOCK {
			return err
		}

		// If we timed out then return an error.
		if timeout != 0 && time.Since(t) > timeout-flockRetryTimeout {
			return errors.ErrTimeout
		}

		// Wait for a bit and try again.
		time.Sleep(flockRetryTimeout)
	}
}

// funlock releases an advisory lock on a file descriptor.
func funlock(db *DB) error {
	if db.managed != nil {
		return db.managed.owner.WithManagedFileDescriptor(db.file, func(originalFD int) error {
			return syscall.Flock(originalFD, syscall.LOCK_UN)
		})
	}
	return syscall.Flock(int(db.file.Fd()), syscall.LOCK_UN)
}

// mmap memory maps a DB's data file.
func mmap(db *DB, sz int) error {
	if db.managed != nil { return mmapManaged(db, sz) }
	// Map the data file to memory.
	b, err := unix.Mmap(int(db.file.Fd()), 0, sz, syscall.PROT_READ, syscall.MAP_SHARED|db.MmapFlags)
	if err != nil {
		return err
	}

	// Advise the kernel that the mmap is accessed randomly.
	err = unix.Madvise(b, syscall.MADV_RANDOM)
	if err != nil && err != syscall.ENOSYS {
		// Ignore not implemented error in kernel because it still works.
		return fmt.Errorf("madvise: %s", err)
	}

	// Save the original byte slice and convert to a byte array pointer.
	db.dataref = b
	db.data = (*[common.MaxMapSize]byte)(unsafe.Pointer(&b[0]))
	db.datasz = sz
	return nil
}

// munmap unmaps a DB's data file from memory.
func munmap(db *DB) error {
	if db.managed != nil { return munmapManaged(db) }
	// Ignore the unmap if we have no mapped data.
	if db.dataref == nil {
		return nil
	}

	// Unmap using the original byte slice.
	err := unix.Munmap(db.dataref)
	db.dataref = nil
	db.data = nil
	db.datasz = 0
	return err
}

func munmapManaged(db *DB) (result error) {
	state := db.managed
	if state.unmapAttempted { return state.unmapResult }
	if db.dataref == nil { return nil }
	state.unmapAttempted = true
	state.unmapResult = fmt.Errorf("protectedMunmapOutcomeUnknown")
	completed := false
	defer func() {
		if !completed { db.recordManagedFailure(state.unmapResult) }
	}()
	state.unmapResult = unix.Munmap(db.dataref)
	completed = true
	if state.unmapResult != nil { return state.unmapResult }
	db.dataref = nil
	db.data = nil
	db.datasz = 0
	return nil
}

func mmapManaged(db *DB, sz int) error {
	if db.managed.firstFailure != nil { return db.managed.firstFailure }
	var originalMapping []byte
	err := db.managed.owner.WithManagedFileDescriptor(db.file, func(originalFD int) error {
		var mapErr error
		originalMapping, mapErr = unix.Mmap(originalFD, 0, sz, syscall.PROT_READ, syscall.MAP_SHARED|db.MmapFlags)
		if mapErr != nil { return mapErr }
		// Register before the borrow's post-identity check can fail. Retain the
		// mapping, never the borrowed descriptor integer.
		db.dataref = originalMapping
		db.data = (*[common.MaxMapSize]byte)(unsafe.Pointer(&originalMapping[0]))
		db.datasz = sz
		db.managed.mappingGeneration++
		db.managed.unmapAttempted = false
		db.managed.unmapResult = nil
		return nil
	})
	if err != nil { return err }
	if err = unix.Madvise(originalMapping, syscall.MADV_RANDOM); err != nil && err != syscall.ENOSYS {
		return fmt.Errorf("madvise: %w", err)
	}
	return nil
}
