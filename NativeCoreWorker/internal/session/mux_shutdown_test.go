//go:build darwin && cgo

package session

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net"
	"sync"
	"testing"
	"time"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/option"
	singjson "github.com/sagernet/sing/common/json"
	M "github.com/sagernet/sing/common/metadata"
)

func buildAetherMuxTarpitConfig(tarpitPort int, selectorDefault string) []byte {
	priv, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		panic(err)
	}
	pub := base64.StdEncoding.EncodeToString(priv.PublicKey().Bytes())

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
				"tag":  "DIRECT",
			},
			{
				"type":        "socks",
				"tag":         "socks-tarpit",
				"server":      "127.0.0.1",
				"server_port": tarpitPort,
			},
			{
				"type":            "aether",
				"tag":             "aether-mux",
				"server":          "127.0.0.1",
				"server_port":     443,
				"password":        "mux-shutdown-regression-secret",
				"public_key":      pub,
				"detour":          "socks-tarpit",
				"connect_timeout": "15s",
				"multiplex": map[string]any{
					"enabled":  true,
					"protocol": "h2mux",
				},
			},
			{
				"type":      "selector",
				"tag":       "Proxy",
				"outbounds": []string{"aether-mux", "DIRECT"},
				"default":   selectorDefault,
			},
		},
		"route": map[string]any{
			"final": "Proxy",
		},
	}
	b, _ := json.Marshal(cfg)
	return b
}

func startLocalTarpitListener(t *testing.T) (port int, closeAll func()) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.Listen: %v", err)
	}
	var mu sync.Mutex
	var conns []net.Conn
	done := make(chan struct{})
	go func() {
		defer close(done)
		for {
			c, acceptErr := ln.Accept()
			if acceptErr != nil {
				return
			}
			mu.Lock()
			conns = append(conns, c)
			mu.Unlock()
			// Drain client bytes silently without ever replying so SOCKS5/aether/h2mux dial blocks.
			go func(conn net.Conn) {
				_, _ = io.Copy(io.Discard, conn)
			}(c)
		}
	}()
	return ln.Addr().(*net.TCPAddr).Port, func() {
		_ = ln.Close()
		<-done
		mu.Lock()
		for _, c := range conns {
			_ = c.Close()
		}
		mu.Unlock()
	}
}

func TestBoxCloseAetherH2MuxBlackholeUpstreamFastExit(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	tarpitPort, cleanupTarpit := startLocalTarpitListener(t)
	defer cleanupTarpit()

	raw := buildAetherMuxTarpitConfig(tarpitPort, "aether-mux")
	boxCtx, err := buildBoxContext(ctx, nil, t.TempDir(), true, nil)
	if err != nil {
		t.Fatalf("buildBoxContext: %v", err)
	}
	opts, err := singjson.UnmarshalExtendedContext[option.Options](boxCtx, raw)
	if err != nil {
		t.Fatalf("UnmarshalExtendedContext: %v", err)
	}
	instance, err := box.New(box.Options{
		Options: opts,
		Context: boxCtx,
	})
	if err != nil {
		t.Fatalf("box.New: %v", err)
	}
	if err := instance.Start(); err != nil {
		_ = instance.Close()
		t.Fatalf("instance.Start: %v", err)
	}

	aetherOut, ok := instance.Outbound().Outbound("aether-mux")
	if !ok {
		_ = instance.Close()
		t.Fatal("aether-mux outbound not found")
	}

	var dialWG sync.WaitGroup
	dialErrs := make(chan error, 8)
	for i := 0; i < 8; i++ {
		dialWG.Add(1)
		go func(idx int) {
			defer dialWG.Done()
			conn, dialErr := aetherOut.DialContext(boxCtx, "tcp", M.ParseSocksaddrHostPort("127.0.0.1", uint16(80+idx)))
			if conn != nil {
				_ = conn.Close()
			}
			dialErrs <- dialErr
		}(i)
	}
	time.Sleep(80 * time.Millisecond)

	closeStart := time.Now()
	if err := instance.Close(); err != nil {
		t.Fatalf("Box.Close: %v", err)
	}
	closeElapsed := time.Since(closeStart)
	if closeElapsed >= time.Second {
		t.Fatalf("Box.Close took too long with stalled aether+h2mux: %v", closeElapsed)
	}

	dialWG.Wait()
	close(dialErrs)
	for dialErr := range dialErrs {
		if dialErr == nil {
			t.Fatal("expected stalled dial to fail during Box.Close")
		}
	}
}

func TestAetherH2MuxBlackholeUpstreamFastStopAndReload(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	tarpitPort, cleanupTarpit := startLocalTarpitListener(t)
	defer cleanupTarpit()

	eng := NewHeadless()
	cfg1 := buildAetherMuxTarpitConfig(tarpitPort, "aether-mux")
	if err := eng.Start(ctx, cfg1, t.TempDir(), nil); err != nil {
		t.Fatalf("Start failed: %v", err)
	}

	eng.mu.Lock()
	aetherOut, ok := eng.active.core.Outbound().Outbound("aether-mux")
	eng.mu.Unlock()
	if !ok {
		t.Fatal("aether-mux outbound not found")
	}

	var dialWG sync.WaitGroup
	dialErrs := make(chan error, 8)
	for i := 0; i < 8; i++ {
		dialWG.Add(1)
		go func(idx int) {
			defer dialWG.Done()
			eng.mu.Lock()
			run := eng.active
			eng.mu.Unlock()
			if run == nil {
				return
			}
			conn, err := aetherOut.DialContext(run.ctx, "tcp", M.ParseSocksaddrHostPort("127.0.0.1", uint16(80+idx)))
			if conn != nil {
				_ = conn.Close()
			}
			dialErrs <- err
		}(i)
	}

	time.Sleep(80 * time.Millisecond)

	// Measure Engine.Stop() directly under stalled aether+h2mux dials: must exit < 1s.
	stopStart := time.Now()
	receipt1, err := eng.Stop(ctx)
	if err != nil || !receipt1.Confirmed {
		t.Fatalf("Stop failed: receipt=%+v err=%v", receipt1, err)
	}
	stopElapsed := time.Since(stopStart)
	t.Logf("Engine.Stop elapsed under stalled aether+h2mux: %v", stopElapsed)
	if stopElapsed >= time.Second {
		t.Fatalf("Stop took too long with stalled aether+h2mux: %v", stopElapsed)
	}

	dialWG.Wait()
	close(dialErrs)
	for err := range dialErrs {
		if err == nil {
			t.Fatal("expected stalled dial to abort with error during Stop")
		}
	}

	// Start again and verify Reload() with stalled dials completes swiftly (no 5s/15s/46s mux lockup).
	workDir := t.TempDir()
	if err := eng.Start(ctx, cfg1, workDir, nil); err != nil {
		t.Fatalf("Second Start failed: %v", err)
	}
	eng.mu.Lock()
	aetherOut2, ok := eng.active.core.Outbound().Outbound("aether-mux")
	run2 := eng.active
	eng.mu.Unlock()
	if !ok || run2 == nil {
		t.Fatal("second aether-mux outbound not found")
	}

	var reloadWG sync.WaitGroup
	for i := 0; i < 8; i++ {
		reloadWG.Add(1)
		go func(idx int) {
			defer reloadWG.Done()
			conn, _ := aetherOut2.DialContext(run2.ctx, "tcp", M.ParseSocksaddrHostPort("127.0.0.1", uint16(443+idx)))
			if conn != nil {
				_ = conn.Close()
			}
		}(i)
	}
	time.Sleep(80 * time.Millisecond)

	cfg2 := buildAetherMuxTarpitConfig(tarpitPort, "DIRECT")
	reloadStart := time.Now()
	if err := eng.Reload(ctx, cfg2, workDir, nil); err != nil {
		t.Fatalf("Reload with stalled aether+h2mux failed: %v", err)
	}
	reloadElapsed := time.Since(reloadStart)
	t.Logf("Engine.Reload elapsed under stalled aether+h2mux: %v", reloadElapsed)
	// Reload includes parseOptions + teardown + full replacement Box startup; ensure it avoids the 5s-46s mux deadlock.
	if reloadElapsed >= 3*time.Second {
		t.Fatalf("Reload took too long with stalled aether+h2mux: %v", reloadElapsed)
	}
	reloadWG.Wait()

	receipt2, err := eng.Stop(ctx)
	if err != nil || !receipt2.Confirmed {
		t.Fatalf("final Stop failed: receipt=%+v err=%v", receipt2, err)
	}
}

func TestEngineStopDirtyClearsActiveAndSecondStopReturnsImmediately(t *testing.T) {
	release := make(chan struct{})
	defer close(release)
	started := make(chan struct{})

	eng := NewHeadless()
	eng.mu.Lock()
	eng.state = StateRunning
	eng.active = &activeRun{
		stopping: make(chan struct{}),
		done:     make(chan struct{}),
		closeCore: func() error {
			close(started)
			<-release
			return nil
		},
	}
	eng.mu.Unlock()

	shortCtx, cancel := context.WithTimeout(context.Background(), 40*time.Millisecond)
	defer cancel()

	_, err := eng.Stop(shortCtx)
	if !errors.Is(err, ErrDirty) {
		t.Fatalf("expected ErrDirty on timed-out Stop, got: %v", err)
	}
	<-started

	st := eng.Status()
	if !st.Dirty || st.State != StateFailed {
		t.Fatalf("expected Dirty=true and StateFailed, got %+v", st)
	}

	// Second Stop must not wait another 15s on the same wedged activeRun.
	secondStart := time.Now()
	secondCtx, secondCancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer secondCancel()
	_, err2 := eng.Stop(secondCtx)
	if !errors.Is(err2, ErrDirty) {
		t.Fatalf("expected ErrDirty on second Stop, got: %v", err2)
	}
	if elapsed := time.Since(secondStart); elapsed >= 100*time.Millisecond {
		t.Fatalf("second Stop waited unexpectedly (%v), activeRun was not cleared", elapsed)
	}
}
