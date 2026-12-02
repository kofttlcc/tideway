//go:build darwin && cgo

package session

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"strings"
	"testing"
	"time"

	"local.tideway/nativeworker/internal/parent"
)

func loopbackConfig(selectorDefault string) []byte {
	cfg := map[string]any{
		"log": map[string]any{
			"disabled": true,
		},
		"inbounds": []map[string]any{
			{
				"type":        "socks",
				"tag":         "socks-in",
				"listen":      "127.0.0.1",
				"listen_port": 0,
			},
		},
		"outbounds": []map[string]any{
			{
				"type": "direct",
				"tag":  "direct-a",
			},
			{
				"type": "direct",
				"tag":  "direct-b",
			},
			{
				"type":      "selector",
				"tag":       "proxy",
				"outbounds": []string{"direct-a", "direct-b"},
				"default":   selectorDefault,
			},
		},
		"route": map[string]any{
			"final": "proxy",
		},
	}
	b, _ := json.Marshal(cfg)
	return b
}

func TestEngineCheckStartReloadStopFirstError(t *testing.T) {
	eng := NewHeadless()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	cfgA := loopbackConfig("direct-a")
	cfgB := loopbackConfig("direct-b")
	badCfg := []byte(`{"inbounds":[{"type":"nonexistent-protocol"}]}`)

	digestA, err := eng.Check(ctx, cfgA, t.TempDir())
	if err != nil {
		t.Fatalf("Check valid config failed: %v", err)
	}
	if digestA != Digest(cfgA) {
		t.Fatalf("unexpected digest: got %s want %s", digestA, Digest(cfgA))
	}
	if _, err := eng.Check(ctx, badCfg, ""); !errors.Is(err, ErrInvalidConfig) {
		t.Fatalf("expected ErrInvalidConfig for bad Check, got %v", err)
	}
	if st := eng.Status(); st.FirstError != "" || st.State != StateIdle {
		t.Fatalf("stateless Check should not mutate state/firstError: %+v", st)
	}

	if err := eng.Start(ctx, cfgA, t.TempDir(), nil); err != nil {
		t.Fatalf("Start failed: %v", err)
	}
	st := eng.Status()
	if st.State != StateRunning || st.BoxCreations != 1 || st.BoxCloses != 0 {
		t.Fatalf("unexpected running status: %+v", st)
	}

	// Second Start while running must fail with ErrBusy and retain first error.
	if err := eng.Start(ctx, cfgB, "", nil); !errors.Is(err, ErrBusy) {
		t.Fatalf("expected ErrBusy on double Start, got %v", err)
	}

	sel, err := eng.Select("proxy", "direct-b")
	if err != nil || sel != "direct-b" {
		t.Fatalf("Select failed: sel=%q err=%v", sel, err)
	}

	// Invalid Reload must leave active core running and retain firstError.
	if err := eng.Reload(ctx, badCfg, "", nil); !errors.Is(err, ErrInvalidConfig) {
		t.Fatalf("expected ErrInvalidConfig on bad Reload, got %v", err)
	}
	st = eng.Status()
	if st.State != StateRunning || st.BoxCreations != 1 || st.FirstError == "" {
		t.Fatalf("invalid Reload altered running core or dropped firstError: %+v", st)
	}

	// Valid Reload stops previous instance via single-Wait teardown and starts replacement.
	if err := eng.Reload(ctx, cfgB, t.TempDir(), nil); err != nil {
		t.Fatalf("valid Reload failed: %v", err)
	}
	st = eng.Status()
	if st.State != StateRunning || st.BoxCreations != 2 || st.BoxCloses != 1 || st.SourceDigest != Digest(cfgB) {
		t.Fatalf("unexpected post-Reload status: %+v", st)
	}
	// FirstError from earlier failed op remains retained.
	if st.FirstError == "" {
		t.Fatalf("expected firstError to remain retained across clean Reload")
	}

	receipt, err := eng.Stop(ctx)
	if err != nil || !receipt.Confirmed || !receipt.BoxClosed || !receipt.PlatformClosed {
		t.Fatalf("Stop failed: receipt=%+v err=%v", receipt, err)
	}
	// Idempotent second Stop.
	receipt2, err := eng.Stop(ctx)
	if err != nil || !receipt2.Confirmed {
		t.Fatalf("repeat Stop failed: receipt=%+v err=%v", receipt2, err)
	}
	st = eng.Status()
	if st.State != StateStopped || st.BoxCloses != 2 || st.Dirty {
		t.Fatalf("unexpected final status: %+v", st)
	}
}

func TestEngineRejectsUnauthorizedPrincipalAndExposesStatus(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	badProof := parent.Proof{
		Mode:      "development",
		Parent:    parent.Peer{PID: 1, UID: 0},
		Principal: parent.Peer{PID: 1, UID: 0},
	}
	eng := New(&badProof)
	st := eng.Status()
	if !st.HasParentProof || st.OwnerPrincipalAuthorized || st.PrincipalUID != 0 || !strings.Contains(st.OwnerPrincipalError, "kernelRequesterPrincipalAuthorizationRequired") {
		t.Fatalf("unexpected unauthorized principal status: %+v", st)
	}

	cfg := loopbackConfig("direct-a")
	err := eng.Start(ctx, cfg, t.TempDir(), nil)
	if !errors.Is(err, ErrPrincipalUnauthorized) {
		t.Fatalf("expected ErrPrincipalUnauthorized from Start, got %v", err)
	}
	if err := eng.Reload(ctx, cfg, t.TempDir(), nil); !errors.Is(err, ErrPrincipalUnauthorized) {
		t.Fatalf("expected ErrPrincipalUnauthorized from Reload, got %v", err)
	}
	if stAfter := eng.Status(); stAfter.BoxCreations != 0 || stAfter.FirstError == "" {
		t.Fatalf("unexpected status after principal rejection: %+v", stAfter)
	}

	// Headless check continues to work in non-root mode for validation without launching core.
	if os.Geteuid() != 0 {
		if _, err := eng.Check(ctx, cfg, t.TempDir()); err != nil {
			t.Fatalf("Check failed: %v", err)
		}
	}
}

func TestActiveRunCloseWaitHonorsContextDeadline(t *testing.T) {
	// Genuinely exercise closeWait's own closeOnce.Do goroutine with a blocking core closer:
	// a caller with a tight context deadline must return ErrDirty + DeadlineExceeded promptly
	// instead of blocking indefinitely, while the background teardown finishes cleanly once unblocked.
	releaseTeardown := make(chan struct{})
	closeStarted := make(chan struct{})
	run := &activeRun{
		stopping: make(chan struct{}),
		done:     make(chan struct{}),
		closeCore: func() error {
			close(closeStarted)
			<-releaseTeardown
			return nil
		},
	}

	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()

	start := time.Now()
	receipt, err := run.closeWait(ctx)
	elapsed := time.Since(start)
	if !errors.Is(err, ErrDirty) || !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("expected ErrDirty + DeadlineExceeded, got receipt=%+v err=%v", receipt, err)
	}
	if receipt.Confirmed {
		t.Fatalf("expected unconfirmed receipt on deadline, got %+v", receipt)
	}
	if elapsed > 2*time.Second {
		t.Fatalf("closeWait exceeded context deadline by too much: %v", elapsed)
	}

	// Ensure closeWait actually started our blocking closer inside its own closeOnce.Do.
	select {
	case <-closeStarted:
	case <-time.After(1 * time.Second):
		t.Fatalf("closeWait did not invoke closeCore")
	}

	// Once teardown actually completes, a subsequent closeWait must observe the completed receipt.
	close(releaseTeardown)
	doneCtx, doneCancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer doneCancel()
	finalReceipt, finalErr := run.closeWait(doneCtx)
	if finalErr != nil || !finalReceipt.Confirmed {
		t.Fatalf("expected confirmed receipt after teardown completion, got receipt=%+v err=%v", finalReceipt, finalErr)
	}
}

func TestEngineFallbackGroupStartPinAndUnpin(t *testing.T) {
	eng := NewHeadless()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	cfgBytes, _ := json.Marshal(map[string]any{
		"log": map[string]any{"disabled": true},
		"inbounds": []map[string]any{
			{"type": "socks", "tag": "socks-in", "listen": "127.0.0.1", "listen_port": 0},
		},
		"outbounds": []map[string]any{
			{"type": "direct", "tag": "primary-node"},
			{"type": "direct", "tag": "backup-node"},
			{
				"type":                        "fallback",
				"tag":                         "fb-group",
				"outbounds":                   []string{"primary-node", "backup-node"},
				"interval":                    "180s",
				"idle_timeout":                "30m",
				"max_delay":                   800,
				"fail_times":                  2,
				"recover_times":               2,
				"interrupt_exist_connections": true,
			},
		},
		"route": map[string]any{"final": "fb-group"},
	})

	if _, err := eng.Check(ctx, cfgBytes, t.TempDir()); err != nil {
		t.Fatalf("Check fallback config failed: %v", err)
	}
	if err := eng.Start(ctx, cfgBytes, t.TempDir(), nil); err != nil {
		t.Fatalf("Start fallback config failed: %v", err)
	}
	defer func() {
		_, _ = eng.Stop(ctx)
	}()

	// Pin to backup-node.
	sel, err := eng.Select("fb-group", "backup-node")
	if err != nil || sel != "backup-node" {
		t.Fatalf("Select pin failed: sel=%q err=%v", sel, err)
	}
	// Unpin with empty string returns to primary-node.
	sel, err = eng.Select("fb-group", "")
	if err != nil || sel != "primary-node" {
		t.Fatalf("Select unpin failed: sel=%q err=%v", sel, err)
	}
}

func TestEngineSingleParseReloadPreservesOptionsAndStats(t *testing.T) {
	eng := NewHeadless()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	cfgA := loopbackConfig("direct-a")
	cfgB := loopbackConfig("direct-b")

	if err := eng.Start(ctx, cfgA, t.TempDir(), nil); err != nil {
		t.Fatalf("Start failed: %v", err)
	}
	defer func() {
		_, _ = eng.Stop(ctx)
	}()

	// Invalid config must be rejected before stopping the active instance.
	if err := eng.Reload(ctx, []byte(`{"inbounds":[{"type":"invalid-proto"}]}`), t.TempDir(), nil); !errors.Is(err, ErrInvalidConfig) {
		t.Fatalf("expected ErrInvalidConfig for invalid Reload, got: %v", err)
	}
	st := eng.Status()
	if st.State != StateRunning || st.BoxCreations != 1 || st.SourceDigest != Digest(cfgA) {
		t.Fatalf("invalid Reload mutated active instance: %+v", st)
	}

	// Valid single-parse Reload must swap cleanly and update SourceDigest.
	if err := eng.Reload(ctx, cfgB, t.TempDir(), nil); err != nil {
		t.Fatalf("single-parse Reload failed: %v", err)
	}
	st = eng.Status()
	if st.State != StateRunning || st.BoxCreations != 2 || st.BoxCloses != 1 || st.SourceDigest != Digest(cfgB) {
		t.Fatalf("unexpected post-Reload status: %+v", st)
	}
}
