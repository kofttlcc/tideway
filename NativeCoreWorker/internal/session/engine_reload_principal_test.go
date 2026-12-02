//go:build darwin && cgo

package session

import (
	"context"
	"errors"
	"testing"
	"time"

	"local.tideway/nativeworker/internal/parent"
)

func TestEngineReloadRejectsUnauthorizedPrincipal(t *testing.T) {
	// Zero-value parent.Proof is unverified / uid=0: both Start and Reload must reject with ErrPrincipalUnauthorized.
	eng := New(&parent.Proof{})
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	cfg := loopbackConfig("direct-a")
	if err := eng.Start(ctx, cfg, t.TempDir(), nil); !errors.Is(err, ErrPrincipalUnauthorized) {
		t.Fatalf("expected Start ErrPrincipalUnauthorized, got %v", err)
	}
	if err := eng.Reload(ctx, cfg, t.TempDir(), nil); !errors.Is(err, ErrPrincipalUnauthorized) {
		t.Fatalf("expected Reload ErrPrincipalUnauthorized, got %v", err)
	}
	st := eng.Status()
	if !st.HasParentProof || st.OwnerPrincipalAuthorized || st.PrincipalUID != 0 || st.OwnerPrincipalError == "" {
		t.Fatalf("expected unauthorized principal status fields, got %+v", st)
	}
}
