package openconnect

import (
	"context"
	"os"

	E "github.com/sagernet/sing/common/exceptions"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/filemanager"
)

// Public certificates only. The original protected admission still rejects
// private keys and secrets; their native loaders never call this function.
// Requires the B5 filemanager overlay: its ReadFile returns read AND original
// owner close failures. This sparse overlay is not installed into the module.
func loadPublicMaterial(ctx context.Context, material Material) ([]byte, error) {
	// A nil context was irrelevant to the native loader. Do not introduce a
	// service.FromContext(nil) panic for the unchanged ordinary path.
	if ctx == nil {
		return loadMaterial(material)
	}
	manager := service.FromContext[filemanager.Manager](ctx)
	marker, managed := manager.(interface{ ManagedMaterialReadOnly() bool })
	if !managed || !marker.ManagedMaterialReadOnly() {
		return loadMaterial(material)
	}
	if err := material.Validate("material"); err != nil {
		return nil, err
	}
	if len(material.Content) > 0 {
		return append([]byte(nil), material.Content...), nil
	}
	if material.Path == "" {
		return nil, nil
	}
	// Check the complete existing owner contract BEFORE opening a path. The
	// generic filemanager's ordinary fallback cannot establish protected close.
	if _, ok := manager.(interface {
		CloseManagedFile(*os.File) error
		RecordManagedFileFailure(*os.File, error) error
	}); !ok {
		return nil, E.Cause(E.New("protected public material original close/failure owner unavailable"), "read openconnect material")
	}
	content, err := filemanager.ReadFile(ctx, material.Path)
	if err != nil {
		return nil, E.Cause(err, "read openconnect material")
	}
	return content, nil
}
