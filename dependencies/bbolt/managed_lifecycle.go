package bbolt

import (
	"errors"
	"fmt"
	"os"
	"sync"
)

// Private structural contract carried only by the isolated Logger adapter.
// Neither the public Logger nor Options interfaces are extended.
type managedFileOwner interface {
	CloseManagedFile(*os.File) error
	RecordManagedFileFailure(*os.File, error) error
	WithManagedFileDescriptor(*os.File, func(int) error) error
}

type managedLifecycle struct {
	owner managedFileOwner
	firstFailure error
	failures []error
	closeAttempted bool
	closeResult error
	mappingGeneration uint64
	unmapAttempted bool
	unmapResult error
}

// Failed DBs retain their original file/mapping owner, including UNKNOWN close
// and unmap outcomes. Successful DBs are never added to this shelf.
var managedFailures = struct {
	sync.Mutex
	dbs map[*DB]struct{}
}{dbs: make(map[*DB]struct{})}

func (db *DB) initManagedLifecycle() {
	if owner, ok := db.logger.(managedFileOwner); ok {
		db.managed = &managedLifecycle{owner: owner}
	}
}

func (db *DB) recordManagedFailure(prior error) error {
	if prior == nil { return nil }
	state := db.managed
	if state == nil { return prior }
	result := prior
	if db.file != nil {
		observed := state.owner.RecordManagedFileFailure(db.file, prior)
		if observed != nil {
			if errors.Is(observed, prior) { result = observed } else { result = errors.Join(prior, observed) }
		}
	}
	if state.firstFailure == nil { state.firstFailure = result }
	state.failures = append(state.failures, result)
	managedFailures.Lock()
	managedFailures.dbs[db] = struct{}{}
	managedFailures.Unlock()
	return result
}

func (db *DB) finishManagedOpen(prior error) error {
	prior = db.recordManagedFailure(prior)
	cleanup := db.close()
	if cleanup == nil { return prior }
	return errors.Join(prior, cleanup)
}

// Caller owns the existing DB close/mmap locks. No descriptor is retried.
func (db *DB) closeManaged() (result error) {
	state := db.managed
	if state.closeAttempted { return state.closeResult }
	state.closeAttempted = true
	state.closeResult = errors.New("protectedDBCloseOutcomeUnknown")
	completed := false
	defer func() {
		if !completed { db.recordManagedFailure(state.closeResult) }
	}()
	db.opened = false
	db.freelist = nil
	db.ops.writeAt = nil
	var cleanup []error
	if err := db.munmap(); err != nil { cleanup = append(cleanup, err) }
	if db.file != nil {
		if !db.readOnly {
			if err := funlock(db); err != nil {
				cleanup = append(cleanup, db.recordManagedFailure(fmt.Errorf("bolt.Close(): funlock error: %w", err)))
			}
		}
		// munmap/funlock failures have already reached the exact owner before
		// its first physical close; they cannot be retired as a clean file.
		if err := state.owner.CloseManagedFile(db.file); err != nil {
			cleanup = append(cleanup, db.recordManagedFailure(fmt.Errorf("db file close: %w", err)))
		}
	}
	state.closeResult = errors.Join(cleanup...)
	if state.firstFailure == nil && state.closeResult == nil {
		db.file = nil
		db.path = ""
	}
	completed = true
	return state.closeResult
}
