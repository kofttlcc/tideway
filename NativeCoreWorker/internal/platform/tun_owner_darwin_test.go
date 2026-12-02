//go:build darwin && cgo

package platform

import (
	"crypto/sha256"
	"encoding/hex"
	"os"
	"strings"
	"testing"
	"time"

	"golang.org/x/sys/unix"
)

func TestOwnedTUNFDRejectsInvalidAndNonUtunDescriptors(t *testing.T) {
	if _, err := NewOwnedTUNFD(-1); err == nil || !strings.Contains(err.Error(), "ownedTUNInvalidDescriptor") {
		t.Fatalf("expected ownedTUNInvalidDescriptor for -1, got: %v", err)
	}

	r, w, err := os.Pipe()
	if err != nil {
		t.Fatalf("os.Pipe: %v", err)
	}
	defer r.Close()

	// Transfer pipe write FD to NewOwnedTUNFD; it must reject non-utun FD and close it.
	rawFD := int(w.Fd())
	// Duplicate so os.File finalizer doesn't double-close rawFD after NewOwnedTUNFD closes dupFD.
	dupFD, err := unix.Dup(rawFD)
	if err != nil {
		_ = w.Close()
		t.Fatalf("dup pipe fd: %v", err)
	}
	_ = w.Close()

	if _, err := NewOwnedTUNFD(dupFD); err == nil || !strings.Contains(err.Error(), "ownedTUNNotUtunControlSocket") {
		t.Fatalf("expected ownedTUNNotUtunControlSocket for pipe fd, got: %v", err)
	}
	if _, err := unix.FcntlInt(uintptr(dupFD), unix.F_GETFD, 0); err == nil {
		_ = unix.Close(dupFD)
		t.Fatalf("expected NewOwnedTUNFD to close rejected non-utun fd")
	}

	var nilOwned *OwnedTUNFD
	if err := nilOwned.WithDescriptor(func(int) error { return nil }); err == nil {
		t.Fatalf("expected nil OwnedTUNFD WithDescriptor to return error")
	}
	if err := nilOwned.CloseDescriptor(); err != nil {
		t.Fatalf("expected nil OwnedTUNFD CloseDescriptor to return nil, got: %v", err)
	}
}

func TestBuildMetadataAndContractIdentityValidation(t *testing.T) {
	meta := BuildMetadata()
	if meta.CoreVersion == "" || meta.SourceKind == "" {
		t.Fatalf("unexpected empty BuildMetadata fields: %+v", meta)
	}
	digest := BuildMetadataDigest()
	if len(digest) != 64 {
		t.Fatalf("expected 64-char sha256 hex digest, got len=%d (%q)", len(digest), digest)
	}

	zeroDigest := hex.EncodeToString(make([]byte, sha256.Size))
	validID := Identity{
		Session:         NewToken(),
		Generation:      NewToken(),
		Instance:        NewToken(),
		Revision:        1,
		SourceDigest:    zeroDigest,
		EffectiveDigest: zeroDigest,
		PlatformObject:  NewToken(),
	}
	if err := validID.Validate(); err != nil {
		t.Fatalf("expected valid Identity, got error: %v", err)
	}

	badRev := validID
	badRev.Revision = 0
	if err := badRev.Validate(); err == nil {
		t.Fatalf("expected revision=0 Identity validation failure")
	}

	badDigest := validID
	badDigest.SourceDigest = "not-hex"
	if err := badDigest.Validate(); err == nil {
		t.Fatalf("expected invalid SourceDigest failure")
	}

	badToken := validID
	badToken.Session = "deadbeef"
	if err := badToken.Validate(); err == nil {
		t.Fatalf("expected short Session token failure")
	}
}

func TestTUNOwnerSingleTransferAndZeroLeakOnAbort(t *testing.T) {
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatalf("os.Pipe: %v", err)
	}
	defer r.Close()

	dupFD, err := unix.Dup(int(w.Fd()))
	_ = w.Close()
	if err != nil {
		t.Fatalf("unix.Dup: %v", err)
	}

	owned := &OwnedTUNFD{fd: dupFD}
	owned.lastVerifiedNano.Store(time.Now().UnixNano())
	var observedFD int
	if err := owned.WithDescriptor(func(fd int) error {
		observedFD = fd
		return nil
	}); err != nil {
		t.Fatalf("WithDescriptor failed: %v", err)
	}
	if observedFD != dupFD {
		t.Fatalf("WithDescriptor observed fd=%d, want %d", observedFD, dupFD)
	}

	// First close releases descriptor; second close must be idempotent.
	if err := owned.CloseDescriptor(); err != nil {
		t.Fatalf("first CloseDescriptor failed: %v", err)
	}
	if err := owned.CloseDescriptor(); err != nil {
		t.Fatalf("second CloseDescriptor failed: %v", err)
	}

	// Verify zero FD leak after close.
	if _, err := unix.FcntlInt(uintptr(dupFD), unix.F_GETFD, 0); err == nil {
		_ = unix.Close(dupFD)
		t.Fatalf("descriptor %d remained open after CloseDescriptor", dupFD)
	}

	// Subsequent WithDescriptor must report closed state.
	if err := owned.WithDescriptor(func(int) error { return nil }); err == nil {
		t.Fatalf("expected error from WithDescriptor after CloseDescriptor")
	}

	// Separately verify expired revalidation interval fails closed on mismatched kernel identity.
	r2, w2, err := os.Pipe()
	if err != nil {
		t.Fatalf("os.Pipe 2: %v", err)
	}
	defer r2.Close()
	dupFD2, err := unix.Dup(int(w2.Fd()))
	_ = w2.Close()
	if err != nil {
		t.Fatalf("unix.Dup 2: %v", err)
	}
	expiredOwned := &OwnedTUNFD{fd: dupFD2}
	if err := expiredOwned.WithDescriptor(func(int) error { return nil }); err == nil || !strings.Contains(err.Error(), "ownedTUNIdentityChanged") {
		_ = expiredOwned.CloseDescriptor()
		t.Fatalf("expected ownedTUNIdentityChanged on expired revalidation of non-utun fd, got: %v", err)
	}
	_ = expiredOwned.CloseDescriptor()
	if _, err := unix.FcntlInt(uintptr(dupFD2), unix.F_GETFD, 0); err == nil {
		_ = unix.Close(dupFD2)
		t.Fatalf("descriptor %d remained open after expired CloseDescriptor", dupFD2)
	}
}
