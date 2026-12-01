package openvpn

import (
	"context"
	"errors"
	"os"

	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/filemanager"
)

// Public certificate and CRL bytes use the existing context material owner.
// Private-key and other material loaders retain their native paths.
func loadPublicMaterial(ctx context.Context, material Material) ([]byte, error) {
	if err := material.Validate("material"); err != nil {
		return nil, err
	}
	if len(material.Content) > 0 {
		return append([]byte(nil), material.Content...), nil
	}
	if material.Path == "" {
		return nil, nil
	}
	return readPublicMaterialFile(ctx, material.Path)
}

// Keep path reads distinct from Material's empty-value handling: a direct
// read of an empty path retains os.ReadFile's original failure.
func readPublicMaterialFile(ctx context.Context, path string) ([]byte, error) {
	managed, err := publicMaterialManaged(ctx)
	if err != nil {
		return nil, err
	}
	if !managed || path == "" {
		return os.ReadFile(path)
	}
	return filemanager.ReadFile(ctx, path)
}

func statPublicMaterialFile(ctx context.Context, path string) (os.FileInfo, error) {
	managed, err := publicMaterialManaged(ctx)
	if err != nil {
		return nil, err
	}
	if !managed {
		return os.Stat(path)
	}
	return filemanager.Stat(ctx, path)
}

// Check the existing private owner contract before either path can open.
// Nil-context native callers retain their ordinary filesystem behavior.
func publicMaterialManaged(ctx context.Context) (bool, error) {
	if ctx == nil {
		return false, nil
	}
	manager := service.FromContext[filemanager.Manager](ctx)
	owner, managed := manager.(interface{ ManagedMaterialReadOnly() bool })
	if !managed || !owner.ManagedMaterialReadOnly() {
		return false, nil
	}
	if _, ok := manager.(interface {
		CloseManagedFile(*os.File) error
		RecordManagedFileFailure(*os.File, error) error
	}); !ok {
		return false, errors.New("managed public certificate material owner lacks close/failure contract")
	}
	return true, nil
}
