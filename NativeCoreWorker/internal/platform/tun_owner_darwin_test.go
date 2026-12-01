//go:build darwin && cgo

package platform

import (
	"crypto/sha256"
	"encoding/hex"
	"os"
	"strings"
	"testing"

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
