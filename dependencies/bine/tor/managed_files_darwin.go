//go:build darwin
// +build darwin

package tor

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"syscall"

	"golang.org/x/sys/unix"
)

type managedDirectory struct {
	file *os.File
	path string
	identity os.FileInfo
}

func managedPlatform() error { return nil }

func (t *ManagedTor) openDirectory(path string) (*managedDirectory, error) {
	abs, err := filepath.Abs(path)
	if err != nil { return nil, err }
	fd, err := unix.Open(abs, unix.O_RDONLY|unix.O_DIRECTORY|unix.O_NOFOLLOW|unix.O_CLOEXEC, 0)
	if err != nil { return nil, err }
	f := os.NewFile(uintptr(fd), abs)
	owner := t.ownFile("data-directory", abs, f)
	dir := &managedDirectory{file: f, path: abs}
	info, err := f.Stat()
	if err == nil {
		st, ok := info.Sys().(*syscall.Stat_t)
		if !ok || !info.IsDir() || st.Uid != uint32(os.Geteuid()) { err = errors.New("Tor data directory identity/owner is unsupported") }
	}
	if err != nil { owner.fail(err); return dir, err }
	dir.identity = info
	return dir, dir.check()
}

func (d *managedDirectory) check() error {
	if d == nil || d.identity == nil { return errors.New("Tor data directory has no verified identity") }
	current, err := os.Lstat(d.path)
	if err != nil { return err }
	if !current.IsDir() || !os.SameFile(d.identity, current) { return errors.New("Tor data directory pathname identity changed") }
	current, err = d.file.Stat()
	if err != nil { return err }
	if !os.SameFile(d.identity, current) { return errors.New("Tor data directory descriptor identity changed") }
	return nil
}

func (t *ManagedTor) openOwnedFile(name string, write, exclusive bool, role string) (*os.File, *managedFile, error) {
	if err := t.ctx.Err(); err != nil { return nil, nil, err }
	if name == "" || name == "." || name == ".." || filepath.Base(name) != name { return nil, nil, errors.New("invalid Tor owned basename") }
	t.mu.Lock(); dir := t.dir; t.mu.Unlock()
	if err := dir.check(); err != nil { return nil, nil, err }
	flags := unix.O_RDONLY|unix.O_NOFOLLOW|unix.O_CLOEXEC|unix.O_NONBLOCK
	if write { flags = unix.O_WRONLY|unix.O_CREAT|unix.O_NOFOLLOW|unix.O_CLOEXEC|unix.O_NONBLOCK }
	if exclusive { flags |= unix.O_EXCL }
	// The directory descriptor remains owned and open until startup and every
	// managed operation return. Close never recycles this numeric FD mid-openat.
	fd, err := unix.Openat(int(dir.file.Fd()), name, flags, 0600)
	if err != nil { return nil, nil, err }
	path := filepath.Join(dir.path, name)
	f := os.NewFile(uintptr(fd), path)
	owner := t.ownFile(role, path, f)
	info, err := f.Stat()
	if err == nil {
		st, ok := info.Sys().(*syscall.Stat_t)
		if !ok || !info.Mode().IsRegular() || st.Uid != uint32(os.Geteuid()) || st.Nlink != 1 { err = errors.New("Tor owned file must be a regular, single-link file owned by the current user") }
	}
	if err == nil { err = dir.check() }
	// Truncate only after validating the acquired file; never through a link.
	if err == nil && write { err = f.Truncate(0) }
	if err != nil { owner.fail(err); _ = owner.finish(t.ctx); return f, owner, err }
	return f, owner, nil
}

func (t *ManagedTor) emptyTemporary(prefix, role string) (string, error) {
	for i := 0; i < 10; i++ {
		var random [12]byte
		if _, err := rand.Read(random[:]); err != nil { return "", err }
		name := prefix+hex.EncodeToString(random[:])
		_, owner, err := t.openOwnedFile(name, true, true, role)
		if errors.Is(err, os.ErrExist) { continue }
		if err != nil { return "", err }
		if err = owner.finish(t.ctx); err != nil { return "", err }
		t.mu.Lock(); path := filepath.Join(t.dataDir, name); t.mu.Unlock()
		return path, nil
	}
	return "", errors.New("Tor temporary file name collision limit reached")
}

func (t *ManagedTor) ensureOwnedTorrc() error {
	// O_EXCL leaves existing torrc contents untouched, including on EEXIST.
	_, owner, err := t.openOwnedFile("torrc", true, true, "torrc")
	if errors.Is(err, os.ErrExist) {
		_, owner, err = t.openOwnedFile("torrc", false, false, "torrc-existing")
	}
	if err != nil { return err }
	return owner.finish(t.ctx)
}

func (t *ManagedTor) readOwned(name, role string, limit int64) ([]byte, error) {
	f, owner, err := t.openOwnedFile(name, false, false, role)
	if err != nil { return nil, err }
	contents, readErr := io.ReadAll(io.LimitReader(f, limit+1))
	if readErr == nil && int64(len(contents)) > limit { readErr = fmt.Errorf("Tor %s file exceeds %d bytes", role, limit) }
	if readErr == nil && role == "cookie" && len(contents) != 32 { readErr = errors.New("Tor cookie must contain exactly 32 bytes") }
	owner.fail(readErr)
	closeErr := owner.finish(t.ctx)
	if readErr != nil { return nil, readErr }
	if closeErr != nil { return nil, closeErr }
	return contents, nil
}
