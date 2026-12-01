// Package managedfile is private to this isolated sing-box source overlay.
package managedfile

import (
	"context"
	"errors"
	"net/http"
	"os"
	"sync"
	"path"
	"path/filepath"
	"strings"

	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/filemanager"
)

func HasCloseOwner(ctx context.Context) bool {
	_, ok := service.FromContext[filemanager.Manager](ctx).(interface { CloseManagedFile(*os.File) error })
	return ok && ReadOnly(ctx)
}

func Close(ctx context.Context, file *os.File) error {
	if owner, ok := service.FromContext[filemanager.Manager](ctx).(interface { CloseManagedFile(*os.File) error }); ok && ReadOnly(ctx) {
		return owner.CloseManagedFile(file)
	}
	return file.Close()
}

// FinishRead preserves the old ignored-close behavior only on ordinary paths.
// Managed failures retain the original read error and the original close error.
func FinishRead(ctx context.Context, file *os.File, primary error) error {
	if primary != nil && HasCloseOwner(ctx) {
		recorder, ok := service.FromContext[filemanager.Manager](ctx).(interface { RecordManagedFileFailure(*os.File, error) error })
		if !ok {
			failure := errors.Join(primary, errors.New("protected read failure owner unavailable; first close not attempted"))
			unrecordedManagedFailures.Store(file, failure)
			return failure
		}
		if recorded := recorder.RecordManagedFileFailure(file, primary); recorded != nil {
			primary = errors.Join(primary, recorded)
		}
	}
	closeErr := Close(ctx, file)
	if !HasCloseOwner(ctx) || closeErr == nil { return primary }
	if primary == nil { return closeErr }
	return errors.Join(primary, closeErr)
}

func ReadOnly(ctx context.Context) bool {
	owner, ok := service.FromContext[filemanager.Manager](ctx).(interface { ManagedMaterialReadOnly() bool })
	return ok && owner.ManagedMaterialReadOnly()
}

func RejectMutation(ctx context.Context) error {
	if ReadOnly(ctx) {
		return errors.New("protected public material is read-only: dashboard download/archive/update producer is not implemented")
	}
	return nil
}

type filesystem struct {
	ctx context.Context
	root string
	ordinary http.FileSystem
}

func FileSystem(ctx context.Context, root string, ordinary http.FileSystem) http.FileSystem {
	return &filesystem{ctx: ctx, root: root, ordinary: ordinary}
}

func (f *filesystem) Open(name string) (http.File, error) {
	manager := service.FromContext[filemanager.Manager](f.ctx)
	if owner, ok := manager.(interface { OpenManagedFile(string) (http.File, error) }); ok && ReadOnly(f.ctx) {
		// Match http.Dir URL cleaning while keeping the exact root. The owner
		// verifies inventory/path identity and owns the returned HTTP Close.
		if strings.ContainsRune(name, 0) { return nil, os.ErrInvalid }
		local := filepath.FromSlash(strings.TrimPrefix(path.Clean("/"+name), "/"))
		return owner.OpenManagedFile(filepath.Join(f.root, local))
	}
	if ReadOnly(f.ctx) {
		return nil, errors.New("protected HTTP material owner is unavailable")
	}
	return f.ordinary.Open(name)
}

// Cold is the original lease's preflight flag, separate from public material
// read-only policy and from explicit live output proofs.
func Cold(ctx context.Context) bool {
	owner, ok := service.FromContext[filemanager.Manager](ctx).(interface { ManagedMaterialCold() bool })
	return ReadOnly(ctx) && ok && owner.ManagedMaterialCold()
}

// A missing private failure contract must not release an UNKNOWN original file
// to the GC finalizer or guess its first Close. Only this failure enters here.
var unrecordedManagedFailures sync.Map
