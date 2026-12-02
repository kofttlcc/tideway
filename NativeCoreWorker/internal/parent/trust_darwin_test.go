//go:build darwin && cgo

package parent

import (
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"golang.org/x/sys/unix"
)

func TestObserveSelfAndPipeResource(t *testing.T) {
	self, err := ObserveSelf()
	if err != nil {
		t.Fatalf("ObserveSelf failed: %v", err)
	}
	if self.PID != os.Getpid() || self.Path == "" {
		t.Fatalf("unexpected self peer: %+v", self)
	}

	r, w, err := os.Pipe()
	if err != nil {
		t.Fatalf("Pipe failed: %v", err)
	}
	defer r.Close()
	defer w.Close()

	res, err := ObserveResource(int(r.Fd()))
	if err != nil {
		t.Fatalf("ObserveResource(pipe) failed: %v", err)
	}
	if res.Object == 0 || res.ControlName != "" {
		t.Fatalf("unexpected pipe resource identity: %+v", res)
	}
	if _, err := ObserveResource(-1); err == nil {
		t.Fatalf("expected error for fd -1")
	}
}

func TestProofOwnerPrincipalMatrix(t *testing.T) {
	validPrincipal := Peer{
		PID:              4242,
		UID:              501,
		GID:              20,
		ExecutionVersion: 7,
		StartSeconds:     1700000000,
	}

	tests := []struct {
		name         string
		proof        Proof
		wantUID      uint32
		wantRootAuth bool
		wantErr      string
	}{
		{
			name:    "unverified_proof_rejected",
			proof:   Proof{Mode: "development", Parent: Peer{UID: 0}, Principal: validPrincipal, verified: false},
			wantErr: "kernelRequesterPrincipalAuthorizationRequired",
		},
		{
			name:    "zero_principal_uid_rejected",
			proof:   Proof{Mode: "development", Parent: Peer{UID: 0}, Principal: Peer{PID: 1, UID: 0, ExecutionVersion: 1, StartSeconds: 1}, verified: true},
			wantErr: "kernelRequesterPrincipalAuthorizationRequired",
		},
		{
			name:    "zero_execution_version_rejected",
			proof:   Proof{Mode: "development", Parent: Peer{UID: 0}, Principal: Peer{PID: 1, UID: 501, ExecutionVersion: 0, StartSeconds: 1}, verified: true},
			wantErr: "kernelRequesterPrincipalAuthorizationRequired",
		},
		{
			name:    "zero_start_seconds_rejected",
			proof:   Proof{Mode: "development", Parent: Peer{UID: 0}, Principal: Peer{PID: 1, UID: 501, ExecutionVersion: 1, StartSeconds: 0}, verified: true},
			wantErr: "kernelRequesterPrincipalAuthorizationRequired",
		},
		{
			name:         "development_root_parent_grants_root_authorized",
			proof:        Proof{Mode: "development", Parent: Peer{UID: 0}, Principal: validPrincipal, verified: true},
			wantUID:      501,
			wantRootAuth: true,
		},
		{
			name:         "production_root_parent_denies_root_authorized",
			proof:        Proof{Mode: "production", Parent: Peer{UID: 0}, Principal: validPrincipal, verified: true},
			wantUID:      501,
			wantRootAuth: false,
		},
		{
			name:         "development_non_root_parent_denies_root_authorized",
			proof:        Proof{Mode: "development", Parent: Peer{UID: 501}, Principal: validPrincipal, verified: true},
			wantUID:      501,
			wantRootAuth: false,
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			uid, rootAuth, err := tc.proof.OwnerPrincipal()
			if tc.wantErr != "" {
				if err == nil || !strings.Contains(err.Error(), tc.wantErr) {
					t.Fatalf("expected error containing %q, got %v", tc.wantErr, err)
				}
				if uid != 0 || rootAuth {
					t.Fatalf("expected zero uid and rootAuth=false on error, got (%d, %v)", uid, rootAuth)
				}
				return
			}
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if uid != tc.wantUID || rootAuth != tc.wantRootAuth {
				t.Fatalf("got (%d, %v), want (%d, %v)", uid, rootAuth, tc.wantUID, tc.wantRootAuth)
			}
		})
	}
}

func TestCaptureRejectsClosedSocketpairAndInvalidFD(t *testing.T) {
	fds, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_STREAM, 0)
	if err != nil {
		t.Fatalf("Socketpair failed: %v", err)
	}
	_ = unix.Close(fds[0])
	f := os.NewFile(uintptr(fds[1]), "closed-peer-sock")
	conn, err := net.FileConn(f)
	_ = f.Close()
	if err != nil {
		t.Fatalf("FileConn failed: %v", err)
	}
	defer conn.Close()

	uc := conn.(*net.UnixConn)
	if _, err := CaptureChannel(uc); err == nil || !strings.Contains(err.Error(), "trustedParentKernelCodePathUnavailable:stage:112") {
		t.Fatalf("expected stage:112 when peer socket is closed (ENOTCONN), got %v", err)
	}
	if _, err := Capture(-1); err == nil {
		t.Fatalf("expected error for invalid descriptor -1")
	}
}

func TestTrustDarwinRevalidateCacheDedupAndTamperInvalidation(t *testing.T) {
	dir := t.TempDir()
	watchedPath := filepath.Join(dir, "manifest.json")
	if err := os.WriteFile(watchedPath, []byte(`{"format":1}`), 0o600); err != nil {
		t.Fatalf("write watched file: %v", err)
	}

	snap, ok := captureWatchedFileStat(watchedPath)
	if !ok {
		t.Fatalf("captureWatchedFileStat failed for %s", watchedPath)
	}
	if !snap.unchanged() {
		t.Fatalf("expected freshly captured watchedFileStat to report unchanged")
	}

	// Mutating the watched file must immediately invalidate the fast stat check.
	if err := os.WriteFile(watchedPath, []byte(`{"format":1,"tampered":true}`), 0o600); err != nil {
		t.Fatalf("overwrite watched file: %v", err)
	}
	if snap.unchanged() {
		t.Fatalf("expected tampered watchedFileStat to report changed (fail-closed)")
	}

	// Unverified proof and invalid FD must always fail closed.
	var unverified Proof
	if err := unverified.Revalidate(-1); err == nil {
		t.Fatalf("expected unverified Proof.Revalidate(-1) to fail closed")
	}
	synthetic := Proof{
		verified: true,
		owner: &proofOwner{
			watchedFiles: []watchedFileStat{snap},
		},
	}
	if synthetic.fastRevalidateHeld(-1) {
		t.Fatalf("expected fastRevalidateHeld(-1) with tampered file to return false")
	}
}
