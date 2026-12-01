package managedfile

import (
	"context"
	"errors"
	"io"
	"log"
	"os"
	"sync"

	"github.com/sagernet/bbolt"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/filemanager"
)

type bboltFileOwner interface {
	CloseManagedFile(*os.File) error
	RecordManagedFileFailure(*os.File, error) error
	WithManagedFileDescriptor(*os.File, func(int) error) error
}

type bboltOwnerLogger struct {
	bbolt.Logger
	owner bboltFileOwner
	access sync.Mutex
	file *os.File
	openAttempted bool
}

type failedBboltRecord struct {
	done chan struct{}
	result error
}

var failedBboltOwners = struct {
	sync.Mutex
	dbs map[*bbolt.DB]*failedBboltRecord
}{dbs: make(map[*bbolt.DB]*failedBboltRecord)}

// ConfigureBbolt affects only the protected context. Ordinary options are intact.
// Both OpenFile and the private Logger methods bind the same injected manager.
func ConfigureBbolt(ctx context.Context, options *bbolt.Options) error {
	if !ReadOnly(ctx) { return nil }
	manager := service.FromContext[filemanager.Manager](ctx)
	owner, ok := manager.(bboltFileOwner)
	if !ok { return errors.New("protected bbolt exact file owner unavailable") }
	logger := options.Logger
	if logger == nil { logger = &bbolt.DefaultLogger{Logger: log.New(io.Discard, "", 0)} }
	binding := &bboltOwnerLogger{Logger: logger, owner: owner}
	options.Logger = binding
	options.OpenFile = func(name string, flag int, mode os.FileMode) (*os.File, error) {
		binding.access.Lock()
		defer binding.access.Unlock()
		if binding.openAttempted { return nil, errors.New("protected bbolt original open must not be retried") }
		binding.openAttempted = true
		file, err := manager.OpenFile(name, flag, mode)
		binding.file = file // Preserve partial acquisition too.
		return file, err
	}
	return nil
}

func (l *bboltOwnerLogger) CloseManagedFile(file *os.File) error {
	l.access.Lock()
	exact := file != nil && l.file == file
	l.access.Unlock()
	if !exact { return errors.New("protected bbolt first close owner mismatch") }
	return l.owner.CloseManagedFile(file)
}

func (l *bboltOwnerLogger) RecordManagedFileFailure(file *os.File, prior error) error {
	l.access.Lock()
	exact := file != nil && l.file == file
	l.access.Unlock()
	if !exact { return errors.Join(prior, errors.New("protected bbolt failure owner mismatch")) }
	return l.owner.RecordManagedFileFailure(file, prior)
}

// FailBbolt is for an existing DB's external business/check failure. The exact
// DB and file are retained before closing; no path-based repair or fresh owner.
func FailBbolt(db *bbolt.DB, prior error) (result error) {
	if db == nil { return prior }
	binding, ok := db.Logger().(*bboltOwnerLogger)
	if !ok { return errors.Join(prior, errors.New("protected bbolt failure binding unavailable")) }
	failedBboltOwners.Lock()
	if original, exists := failedBboltOwners.dbs[db]; exists {
		failedBboltOwners.Unlock()
		<-original.done
		return original.result
	}
	record := &failedBboltRecord{done: make(chan struct{}), result: errors.Join(prior, errors.New("protectedBboltCleanupOutcomeUnknown"))}
	failedBboltOwners.dbs[db] = record
	failedBboltOwners.Unlock()
	completed := false
	defer func() {
		if completed { record.result = result }
		close(record.done)
	}()
	binding.access.Lock()
	file := binding.file
	binding.access.Unlock()
	observed := binding.RecordManagedFileFailure(file, prior)
	result = prior
	if observed != nil {
		if errors.Is(observed, prior) { result = observed } else { result = errors.Join(prior, observed) }
	}
	if closeErr := db.Close(); closeErr != nil { result = errors.Join(result, closeErr) }
	completed = true
	return result
}

func (l *bboltOwnerLogger) WithManagedFileDescriptor(file *os.File, operation func(int) error) error {
	l.access.Lock()
	exact := file != nil && l.file == file
	l.access.Unlock()
	if !exact { return errors.New("protected bbolt descriptor owner mismatch") }
	return l.owner.WithManagedFileDescriptor(file, operation)
}
