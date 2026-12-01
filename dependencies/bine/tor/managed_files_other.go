//go:build !darwin
// +build !darwin

package tor

import (
	"errors"
	"os"
)

type managedDirectory struct{}

func managedPlatform() error { return errors.New("managed Tor owned file lifecycle requires Darwin") }
func (t *ManagedTor) openDirectory(string) (*managedDirectory, error) { return nil, managedPlatform() }
func (t *ManagedTor) openOwnedFile(string, bool, bool, string) (*os.File, *managedFile, error) { return nil, nil, managedPlatform() }
func (t *ManagedTor) emptyTemporary(string, string) (string, error) { return "", managedPlatform() }
func (t *ManagedTor) ensureOwnedTorrc() error { return managedPlatform() }
func (t *ManagedTor) readOwned(string, string, int64) ([]byte, error) { return nil, managedPlatform() }
