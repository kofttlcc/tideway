//go:build darwin && cgo

package session

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/sing-box/common/urltest"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing/service"
	"local.tideway/nativeworker/internal/platform"
)

func connectivityTestConfig(directTags []string, extraOutbounds []map[string]any, certPEM string) []byte {
	outbounds := make([]map[string]any, 0, len(directTags)+len(extraOutbounds)+1)
	for _, tag := range directTags {
		outbounds = append(outbounds, map[string]any{
			"type": "direct",
			"tag":  tag,
		})
	}
	outbounds = append(outbounds, extraOutbounds...)
	finalTag := "direct-a"
	if len(directTags) > 0 {
		finalTag = directTags[0]
	}
	cfg := map[string]any{
		"log": map[string]any{"disabled": true},
		"inbounds": []map[string]any{
			{
				"type":        "socks",
				"tag":         "socks-in",
				"listen":      "127.0.0.1",
				"listen_port": 0,
			},
		},
		"outbounds": outbounds,
		"route": map[string]any{
			"final": finalTag,
		},
	}
	if certPEM != "" {
		cfg["certificate"] = map[string]any{
			"store":       "none",
			"certificate": []string{certPEM},
		}
	}
	b, _ := json.Marshal(cfg)
	return b
}

func startLoopbackEngine(t *testing.T, cfg []byte) *Engine {
	t.Helper()
	eng := NewHeadless()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	if err := eng.Start(ctx, cfg, t.TempDir(), nil); err != nil {
		t.Fatalf("Engine.Start failed: %v", err)
	}
	t.Cleanup(func() {
		stopCtx, stopCancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer stopCancel()
		_, _ = eng.Stop(stopCtx)
	})
	return eng
}

func TestConnectivityInputValidationAndNotRunning(t *testing.T) {
	eng := NewHeadless()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	// Not running returns ErrClosed.
	_, err := eng.TestOutbounds(ctx, []string{"direct-a"}, "", 0)
	if !errors.Is(err, platform.ErrClosed) {
		t.Fatalf("expected ErrClosed when idle, got %v", err)
	}

	// Empty tags.
	if _, _, _, err := NormalizeConnectivityInput(nil, "", 0); !errors.Is(err, ErrInvalidConnectivityInput) {
		t.Fatalf("expected ErrInvalidConnectivityInput for empty tags, got %v", err)
	}
	// Too many tags (> 256).
	tooMany := make([]string, 257)
	for i := range tooMany {
		tooMany[i] = fmt.Sprintf("node-%d", i)
	}
	if _, _, _, err := NormalizeConnectivityInput(tooMany, "", 0); !errors.Is(err, ErrInvalidConnectivityInput) {
		t.Fatalf("expected ErrInvalidConnectivityInput for 257 tags, got %v", err)
	}
	// Empty / whitespace tag.
	if _, _, _, err := NormalizeConnectivityInput([]string{"direct-a", "   "}, "", 0); !errors.Is(err, ErrInvalidConnectivityInput) {
		t.Fatalf("expected ErrInvalidConnectivityInput for whitespace tag, got %v", err)
	}
	// Invalid URLs (scheme, userinfo, missing host, control chars, length).
	badURLs := []string{
		"ftp://example.com/204",
		"http://user:pass@example.com/204",
		"http://@example.com/204",
		"http:///generate_204",
		"http://example.com/\n204",
		"http://example.com/" + strings.Repeat("a", 2048),
	}
	for _, u := range badURLs {
		if _, _, _, err := NormalizeConnectivityInput([]string{"a"}, u, 5000); !errors.Is(err, ErrInvalidConnectivityInput) {
			t.Fatalf("expected ErrInvalidConnectivityInput for bad URL %q, got %v", u, err)
		}
	}
	// Out-of-range timeouts.
	for _, badTimeout := range []int{-1, 500, 999, 30001} {
		if _, _, _, err := NormalizeConnectivityInput([]string{"a"}, "", badTimeout); !errors.Is(err, ErrInvalidConnectivityInput) {
			t.Fatalf("expected ErrInvalidConnectivityInput for timeoutMs=%d, got %v", badTimeout, err)
		}
	}

	// Valid deduplication preserving order and defaults.
	tags, parsed, dur, err := NormalizeConnectivityInput([]string{"b", "a", "b", "c"}, "", 0)
	if err != nil {
		t.Fatalf("unexpected validation error: %v", err)
	}
	if strings.Join(tags, ",") != "b,a,c" {
		t.Fatalf("unexpected deduplicated order: %v", tags)
	}
	if parsed.String() != DefaultConnectivityTestURL || dur != 5*time.Second {
		t.Fatalf("unexpected defaults: url=%s dur=%v", parsed.String(), dur)
	}
}

func TestConnectivityDualRoundKeepAliveAndFallback(t *testing.T) {
	var roundCounter atomic.Int32
	keepAliveSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodHead {
			t.Errorf("expected HEAD request, got %s", r.Method)
		}
		if roundCounter.Add(1) == 1 {
			// Ensure round 1 is measurably distinct on fast loopback if desired,
			// while still sub-millisecond/few-ms.
			time.Sleep(15 * time.Millisecond)
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	defer keepAliveSrv.Close()

	closeSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Connection", "close")
		w.WriteHeader(http.StatusOK)
	}))
	defer closeSrv.Close()

	redirectSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "http://127.0.0.1:1/never-follow", http.StatusFound)
	}))
	defer redirectSrv.Close()

	cfg := connectivityTestConfig(
		[]string{"direct-a", "direct-b"},
		[]map[string]any{
			{"type": "block", "tag": "block-out"},
		},
		"",
	)
	eng := startLoopbackEngine(t, cfg)

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	// 1. Keep-Alive reuse path + deduplication + notFound + block rejected.
	results, err := eng.TestOutbounds(ctx, []string{"direct-b", "missing-node", "block-out", "direct-a", "direct-b"}, keepAliveSrv.URL+"/generate_204", 5000)
	if err != nil {
		t.Fatalf("TestOutbounds failed: %v", err)
	}
	if len(results) != 4 {
		t.Fatalf("expected 4 deduplicated results, got %d: %+v", len(results), results)
	}
	if results[0].Tag != "direct-b" || results[1].Tag != "missing-node" || results[2].Tag != "block-out" || results[3].Tag != "direct-a" {
		t.Fatalf("unexpected tag order: %+v", results)
	}

	rKeep := results[0]
	if !rKeep.Reachable || !rKeep.ConnectionReused || rKeep.HTTPStatus == nil || *rKeep.HTTPStatus != http.StatusNoContent {
		t.Fatalf("expected Keep-Alive 204 reuse result, got %+v", rKeep)
	}
	if rKeep.LatencyMs == nil || *rKeep.LatencyMs < 1 || rKeep.HandshakeMs == nil || rKeep.TCPHandshakeMs == nil || rKeep.Round1Ms == nil || rKeep.Round2Ms == nil {
		t.Fatalf("expected populated latency/handshake/round metrics, got %+v", rKeep)
	}
	if *rKeep.LatencyMs != max(1, *rKeep.Round2Ms) {
		t.Fatalf("expected latencyMs == max(1, round2Ms), got latency=%d round2=%d", *rKeep.LatencyMs, *rKeep.Round2Ms)
	}
	if rKeep.TLSHandshakeMs != nil {
		t.Fatalf("expected nil tlsHandshakeMs for plain HTTP, got %v", *rKeep.TLSHandshakeMs)
	}
	if rKeep.TestedAtUnixMs <= 0 || rKeep.TestURL != keepAliveSrv.URL+"/generate_204" {
		t.Fatalf("unexpected metadata: %+v", rKeep)
	}

	// Verify optional URLTestHistoryStorage was synced.
	eng.mu.Lock()
	runCtx := eng.active.ctx
	eng.mu.Unlock()
	if history := service.PtrFromContext[urltest.HistoryStorage](runCtx); history != nil {
		if entry := history.LoadURLTestHistory("direct-b"); entry == nil || int(entry.Delay) != *rKeep.LatencyMs {
			t.Fatalf("expected synced URLTestHistory delay=%d, got %+v", *rKeep.LatencyMs, entry)
		}
	}

	// Missing and block results.
	if results[1].Reachable || results[1].ErrorCode != "notFound" {
		t.Fatalf("expected notFound for missing-node, got %+v", results[1])
	}
	if results[2].Reachable || results[2].ErrorCode != "rejected" {
		t.Fatalf("expected rejected for block-out, got %+v", results[2])
	}

	// 2. Connection: close fallback to round 1.
	closeRes, err := eng.TestOutbounds(ctx, []string{"direct-a"}, closeSrv.URL, 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(closeSrv) failed: %v", err)
	}
	if len(closeRes) != 1 {
		t.Fatalf("expected 1 result, got %d", len(closeRes))
	}
	rc := closeRes[0]
	if !rc.Reachable || rc.ConnectionReused {
		t.Fatalf("expected reachable=true, connectionReused=false for Connection: close, got %+v", rc)
	}
	if rc.HTTPStatus == nil || *rc.HTTPStatus != http.StatusOK || rc.LatencyMs == nil || rc.Round1Ms == nil || *rc.LatencyMs != max(1, *rc.Round1Ms) {
		t.Fatalf("expected round1 fallback metrics, got %+v", rc)
	}

	// 3. Redirect is not followed (302 treated as reachable).
	redirRes, err := eng.TestOutbounds(ctx, []string{"direct-a"}, redirectSrv.URL, 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(redirectSrv) failed: %v", err)
	}
	if !redirRes[0].Reachable || redirRes[0].HTTPStatus == nil || *redirRes[0].HTTPStatus != http.StatusFound {
		t.Fatalf("expected 302 reachable without following redirect, got %+v", redirRes[0])
	}
}

func ephemeralSelfSignedCert(t *testing.T) tls.Certificate {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatalf("GenerateKey failed: %v", err)
	}
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(42),
		Subject:      pkix.Name{CommonName: "untrusted-test.local"},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		IPAddresses:  []net.IP{net.ParseIP("127.0.0.1")},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	if err != nil {
		t.Fatalf("CreateCertificate failed: %v", err)
	}
	certPEM := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	keyDER, err := x509.MarshalECPrivateKey(key)
	if err != nil {
		t.Fatalf("MarshalECPrivateKey failed: %v", err)
	}
	keyPEM := pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: keyDER})
	pair, err := tls.X509KeyPair(certPEM, keyPEM)
	if err != nil {
		t.Fatalf("X509KeyPair failed: %v", err)
	}
	return pair
}

func TestConnectivityHTTPSAndFailureClassification(t *testing.T) {
	// Trusted TLS loopback server via sing-box CertificateStore.
	tlsSrv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	defer tlsSrv.Close()

	certPEM := string(pem.EncodeToMemory(&pem.Block{
		Type:  "CERTIFICATE",
		Bytes: tlsSrv.Certificate().Raw,
	}))

	// Untrusted TLS server with a distinct ephemeral self-signed certificate.
	untrustedTLSSrv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	untrustedTLSSrv.TLS = &tls.Config{
		Certificates: []tls.Certificate{ephemeralSelfSignedCert(t)},
	}
	untrustedTLSSrv.StartTLS()
	defer untrustedTLSSrv.Close()

	// Mock SOCKS5 server that rejects authentication/methods to verify "proxy" classification.
	socksLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.Listen(socks) failed: %v", err)
	}
	defer socksLn.Close()
	go func() {
		for {
			c, acceptErr := socksLn.Accept()
			if acceptErr != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				var buf [8]byte
				_, _ = io.ReadAtLeast(conn, buf[:], 3)
				// Reply with SOCKS5 "no acceptable methods" (0x05, 0xFF).
				_, _ = conn.Write([]byte{0x05, 0xff})
			}(c)
		}
	}()
	socksPort := socksLn.Addr().(*net.TCPAddr).Port

	// Timeout server.
	slowSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case <-time.After(2 * time.Second):
			w.WriteHeader(http.StatusNoContent)
		case <-r.Context().Done():
		}
	}))
	defer slowSrv.Close()

	// EOF server (hijacks and closes immediately).
	eofSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if hj, ok := w.(http.Hijacker); ok {
			if conn, _, err := hj.Hijack(); err == nil {
				_ = conn.Close()
			}
		}
	}))
	defer eofSrv.Close()

	// Refused loopback port (bound then closed).
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.Listen failed: %v", err)
	}
	closedAddr := ln.Addr().String()
	_ = ln.Close()

	cfg := connectivityTestConfig(
		[]string{"direct-a"},
		[]map[string]any{
			{
				"type":        "socks",
				"tag":         "socks-bad",
				"server":      "127.0.0.1",
				"server_port": socksPort,
			},
		},
		certPEM,
	)
	eng := startLoopbackEngine(t, cfg)

	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	// Trusted HTTPS -> reachable + tlsHandshakeMs populated + connectionReused.
	tlsRes, err := eng.TestOutbounds(ctx, []string{"direct-a"}, tlsSrv.URL+"/generate_204", 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(tlsSrv) failed: %v", err)
	}
	if !tlsRes[0].Reachable || !tlsRes[0].ConnectionReused || tlsRes[0].TLSHandshakeMs == nil {
		t.Fatalf("expected reachable HTTPS with tlsHandshakeMs and connection reuse, got %+v", tlsRes[0])
	}

	// Untrusted HTTPS -> errorCode == "tls".
	badTLSRes, err := eng.TestOutbounds(ctx, []string{"direct-a"}, untrustedTLSSrv.URL, 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(untrustedTLSSrv) failed: %v", err)
	}
	if badTLSRes[0].Reachable || badTLSRes[0].ErrorCode != "tls" || len(badTLSRes[0].ErrorMessage) == 0 || len([]rune(badTLSRes[0].ErrorMessage)) > 240 {
		t.Fatalf("expected tls errorCode with bounded message, got %+v", badTLSRes[0])
	}

	// Proxy handshake failure -> errorCode == "proxy".
	proxyRes, err := eng.TestOutbounds(ctx, []string{"socks-bad"}, slowSrv.URL, 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(socks-bad) failed: %v", err)
	}
	if proxyRes[0].Reachable || proxyRes[0].ErrorCode != "proxy" {
		t.Fatalf("expected proxy errorCode, got %+v", proxyRes[0])
	}

	// Timeout -> errorCode == "timeout".
	timeoutRes, err := eng.TestOutbounds(ctx, []string{"direct-a"}, slowSrv.URL, 1000)
	if err != nil {
		t.Fatalf("TestOutbounds(slowSrv) failed: %v", err)
	}
	if timeoutRes[0].Reachable || timeoutRes[0].ErrorCode != "timeout" {
		t.Fatalf("expected timeout errorCode, got %+v", timeoutRes[0])
	}

	// EOF -> errorCode == "eof".
	eofRes, err := eng.TestOutbounds(ctx, []string{"direct-a"}, eofSrv.URL, 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(eofSrv) failed: %v", err)
	}
	if eofRes[0].Reachable || eofRes[0].ErrorCode != "eof" {
		t.Fatalf("expected eof errorCode, got %+v", eofRes[0])
	}

	// Refused -> errorCode == "refused".
	refusedRes, err := eng.TestOutbounds(ctx, []string{"direct-a"}, "http://"+closedAddr+"/204", 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(closedAddr) failed: %v", err)
	}
	if refusedRes[0].Reachable || refusedRes[0].ErrorCode != "refused" {
		t.Fatalf("expected refused errorCode, got %+v", refusedRes[0])
	}
}

func TestConnectivityBatchOrderConcurrencyCapAndStopCancel(t *testing.T) {
	var currentInFlight atomic.Int32
	var maxInFlight atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		cur := currentInFlight.Add(1)
		for {
			prev := maxInFlight.Load()
			if cur <= prev || maxInFlight.CompareAndSwap(prev, cur) {
				break
			}
		}
		time.Sleep(35 * time.Millisecond)
		currentInFlight.Add(-1)
		w.WriteHeader(http.StatusNoContent)
	}))
	defer srv.Close()

	tags := make([]string, 24)
	for i := range tags {
		tags[i] = fmt.Sprintf("direct-%02d", i)
	}
	cfg := connectivityTestConfig(tags, nil, "")
	eng := startLoopbackEngine(t, cfg)

	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	results, err := eng.TestOutbounds(ctx, tags, srv.URL, 5000)
	if err != nil {
		t.Fatalf("batch TestOutbounds failed: %v", err)
	}
	if len(results) != len(tags) {
		t.Fatalf("expected %d results, got %d", len(tags), len(results))
	}
	for i, tag := range tags {
		if results[i].Tag != tag || !results[i].Reachable {
			t.Fatalf("result[%d] mismatch: want tag=%s reachable=true, got %+v", i, tag, results[i])
		}
	}
	if gotMax := maxInFlight.Load(); gotMax > ConnectivityConcurrency {
		t.Fatalf("concurrency exceeded cap %d: observed max %d", ConnectivityConcurrency, gotMax)
	}

	// Verify Stop cancels an in-flight TestOutbounds immediately without op-lock deadlock.
	slowSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case <-time.After(5 * time.Second):
		case <-r.Context().Done():
		}
	}))
	defer slowSrv.Close()

	started := make(chan struct{}, 1)
	testDone := make(chan error, 1)
	// Wrap slow check using an outbound batch against slowSrv while Stop runs concurrently.
	go func() {
		select {
		case started <- struct{}{}:
		default:
		}
		_, err := eng.TestOutbounds(context.Background(), []string{"direct-00"}, slowSrv.URL, 5000)
		testDone <- err
	}()
	<-started
	time.Sleep(40 * time.Millisecond)

	stopCtx, stopCancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer stopCancel()
	if _, err := eng.Stop(stopCtx); err != nil {
		t.Fatalf("Stop during TestOutbounds failed: %v", err)
	}
	select {
	case testErr := <-testDone:
		if !errors.Is(testErr, platform.ErrClosed) {
			t.Fatalf("expected ErrClosed when core stops mid-test, got %v", testErr)
		}
	case <-time.After(2 * time.Second):
		t.Fatalf("TestOutbounds did not cancel promptly when Stop ran")
	}
}

type capturedLogEntry struct {
	level   log.Level
	message string
}

type capturePlatformLogWriter struct {
	mu      sync.Mutex
	entries []capturedLogEntry
}

func (w *capturePlatformLogWriter) WriteMessage(level log.Level, message string) {
	w.mu.Lock()
	w.entries = append(w.entries, capturedLogEntry{level: level, message: message})
	w.mu.Unlock()
}

func (w *capturePlatformLogWriter) snapshot() []capturedLogEntry {
	w.mu.Lock()
	defer w.mu.Unlock()
	out := make([]capturedLogEntry, len(w.entries))
	copy(out, w.entries)
	return out
}

func (w *capturePlatformLogWriter) reset() {
	w.mu.Lock()
	w.entries = nil
	w.mu.Unlock()
}

func reserveLoopbackTCPPort(t *testing.T) int {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("reserve loopback port: %v", err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	_ = ln.Close()
	return port
}

func aetherServerConfig(listenPort int, password string) []byte {
	cfg := map[string]any{
		"log": map[string]any{"disabled": true},
		"inbounds": []map[string]any{
			{
				"type":               "aether",
				"tag":                "aether-in",
				"listen":             "127.0.0.1",
				"listen_port":        listenPort,
				"password":           password,
				"heartbeat_interval": "15s",
				"multiplex": map[string]any{
					"enabled": true,
					"padding": true,
				},
			},
		},
		"outbounds": []map[string]any{
			{"type": "direct", "tag": "direct"},
		},
		"route": map[string]any{
			"final": "direct",
		},
	}
	b, _ := json.Marshal(cfg)
	return b
}

func aetherClientConfig(serverPort, deadPort int, password string) []byte {
	cfg := map[string]any{
		"log": map[string]any{
			"disabled": false,
			"level":    "warn",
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
				"type":               "aether",
				"tag":                "aether-h2mux",
				"server":             "127.0.0.1",
				"server_port":        serverPort,
				"cipher":             "auto",
				"password":           password,
				"heartbeat_interval": "15s",
				"udp_over_tcp":       true,
				"multiplex": map[string]any{
					"enabled":  true,
					"protocol": "h2mux",
					"padding":  true,
				},
			},
			{
				"type":               "aether",
				"tag":                "aether-dead",
				"server":             "127.0.0.1",
				"server_port":        deadPort,
				"cipher":             "auto",
				"password":           password,
				"heartbeat_interval": "15s",
				"udp_over_tcp":       true,
				"multiplex": map[string]any{
					"enabled":  true,
					"protocol": "h2mux",
					"padding":  true,
				},
			},
			{
				"type": "direct",
				"tag":  "direct",
			},
		},
		"route": map[string]any{
			"final": "direct",
		},
	}
	b, _ := json.Marshal(cfg)
	return b
}

func startAetherServerEngine(t *testing.T, port int, password string) *Engine {
	t.Helper()
	eng := NewHeadless()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	if err := eng.Start(ctx, aetherServerConfig(port, password), t.TempDir(), nil); err != nil {
		t.Fatalf("start Aether server engine on port %d: %v", port, err)
	}
	return eng
}

func stopEngineStrict(t *testing.T, eng *Engine) {
	t.Helper()
	stopCtx, stopCancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer stopCancel()
	if _, err := eng.Stop(stopCtx); err != nil {
		t.Fatalf("stop engine failed: %v", err)
	}
}

func TestConnectivityAetherH2MuxPaddingLoopbackRecoveryAndFailureLogs(t *testing.T) {
	const aetherPassword = "aether-loopback-secret-password-9f2a"
	const secretQueryToken = "secret-probe-token-xyz789"

	keepAliveSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodHead {
			t.Errorf("expected HEAD request, got %s", r.Method)
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	defer keepAliveSrv.Close()

	// Round-2 failure server: 1st request succeeds 204, 2nd request hijacks & closes connection.
	var r2DropCount atomic.Int32
	round2DropSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r2DropCount.Add(1) == 1 {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		if hj, ok := w.(http.Hijacker); ok {
			if conn, _, err := hj.Hijack(); err == nil {
				_ = conn.Close()
			}
		}
	}))
	defer round2DropSrv.Close()

	aetherPort := reserveLoopbackTCPPort(t)
	deadPort := reserveLoopbackTCPPort(t)

	srvEng := startAetherServerEngine(t, aetherPort, aetherPassword)
	srvRunning := true
	t.Cleanup(func() {
		if srvRunning && srvEng != nil {
			stopCtx, stopCancel := context.WithTimeout(context.Background(), 10*time.Second)
			defer stopCancel()
			_, _ = srvEng.Stop(stopCtx)
		}
	})

	clientEng := startLoopbackEngine(t, aetherClientConfig(aetherPort, deadPort, aetherPassword))

	logCapture := &capturePlatformLogWriter{}
	clientEng.mu.Lock()
	logFactory := clientEng.active.core.LogFactory()
	clientEng.mu.Unlock()
	if logFactory == nil {
		t.Fatal("expected non-nil LogFactory on running client engine")
	}
	logFactory.AttachPlatformWriter(logCapture)

	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	// 1. Dual-round Keep-Alive HEAD over Aether (h2mux + padding: true + udp_over_tcp: true).
	res1, err := clientEng.TestOutbounds(ctx, []string{"aether-h2mux"}, keepAliveSrv.URL+"/generate_204", 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(aether-h2mux initial) failed: %v", err)
	}
	if len(res1) != 1 || !res1[0].Reachable || !res1[0].ConnectionReused {
		t.Fatalf("expected initial Aether h2mux+padding probe reachable & reused, got %+v", res1)
	}
	if res1[0].HTTPStatus == nil || *res1[0].HTTPStatus != http.StatusNoContent {
		t.Fatalf("expected HTTP 204, got %+v", res1[0])
	}

	// 2. Restart upstream Aether server while mux session is cached -> sing-mux must rebuild session
	// and recover Reachable == true without getting stuck on a stale session.
	stopEngineStrict(t, srvEng)
	srvRunning = false
	srvEng = startAetherServerEngine(t, aetherPort, aetherPassword)
	srvRunning = true

	resRecovered, err := clientEng.TestOutbounds(ctx, []string{"aether-h2mux"}, keepAliveSrv.URL+"/generate_204", 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(aether-h2mux after restart) failed: %v", err)
	}
	if len(resRecovered) != 1 || !resRecovered[0].Reachable || !resRecovered[0].ConnectionReused {
		t.Fatalf("expected Aether h2mux+padding to auto-rebuild session after server restart, got %+v", resRecovered)
	}

	// 3. Probe failure against refused/closed Aether port with query token in URL:
	// must return expected ErrorCode and emit sanitized WARN log without leaking token or password.
	logCapture.reset()
	probeURLWithSecret := keepAliveSrv.URL + "/generate_204?token=" + secretQueryToken
	resDead, err := clientEng.TestOutbounds(ctx, []string{"aether-dead"}, probeURLWithSecret, 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(aether-dead) failed: %v", err)
	}
	if len(resDead) != 1 || resDead[0].Reachable {
		t.Fatalf("expected aether-dead unreachable, got %+v", resDead)
	}
	if resDead[0].ErrorCode != "refused" && resDead[0].ErrorCode != "proxy" {
		t.Fatalf("expected ErrorCode refused or proxy for closed Aether port, got %+v", resDead[0])
	}

	entries := logCapture.snapshot()
	foundWarn := false
	for _, entry := range entries {
		if entry.level == log.LevelWarn && strings.Contains(entry.message, "connectivity probe failed:") {
			foundWarn = true
			if !strings.Contains(entry.message, "tag=aether-dead") ||
				!strings.Contains(entry.message, "type=aether") ||
				!strings.Contains(entry.message, "code="+resDead[0].ErrorCode) {
				t.Fatalf("unexpected connectivity probe WARN log format: %q", entry.message)
			}
			if strings.Contains(entry.message, secretQueryToken) || strings.Contains(entry.message, aetherPassword) {
				t.Fatalf("connectivity probe WARN log leaked sensitive data: %q", entry.message)
			}
		}
	}
	if !foundWarn {
		t.Fatalf("expected WARN log containing 'connectivity probe failed:', captured=%+v", entries)
	}

	// 4. Server down -> probe fails + WARN log -> server restarts -> next probe recovers.
	logCapture.reset()
	stopEngineStrict(t, srvEng)
	srvRunning = false

	resDown, err := clientEng.TestOutbounds(ctx, []string{"aether-h2mux"}, probeURLWithSecret, 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(aether-h2mux while down) failed: %v", err)
	}
	if len(resDown) != 1 || resDown[0].Reachable {
		t.Fatalf("expected aether-h2mux unreachable while server stopped, got %+v", resDown)
	}
	foundDownWarn := false
	for _, entry := range logCapture.snapshot() {
		if entry.level == log.LevelWarn && strings.Contains(entry.message, "connectivity probe failed:") && strings.Contains(entry.message, "tag=aether-h2mux") {
			foundDownWarn = true
			if strings.Contains(entry.message, secretQueryToken) || strings.Contains(entry.message, aetherPassword) {
				t.Fatalf("connectivity probe WARN log leaked sensitive data: %q", entry.message)
			}
		}
	}
	if !foundDownWarn {
		t.Fatalf("expected WARN log for aether-h2mux failure while server stopped, captured=%+v", logCapture.snapshot())
	}

	srvEng = startAetherServerEngine(t, aetherPort, aetherPassword)
	srvRunning = true
	resBack, err := clientEng.TestOutbounds(ctx, []string{"aether-h2mux"}, keepAliveSrv.URL+"/generate_204", 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(aether-h2mux recovery) failed: %v", err)
	}
	if len(resBack) != 1 || !resBack[0].Reachable || !resBack[0].ConnectionReused {
		t.Fatalf("expected aether-h2mux recovery after outage, got %+v", resBack)
	}

	// 5. Round 2 failure emits sanitized WARN log while preserving Round 1 reachability fallback.
	logCapture.reset()
	resR2Drop, err := clientEng.TestOutbounds(ctx, []string{"direct"}, round2DropSrv.URL+"/generate_204?token="+secretQueryToken, 5000)
	if err != nil {
		t.Fatalf("TestOutbounds(direct round2 drop) failed: %v", err)
	}
	if len(resR2Drop) != 1 || !resR2Drop[0].Reachable || resR2Drop[0].ConnectionReused {
		t.Fatalf("expected Round 1 fallback reachable=true reused=false on Round 2 drop, got %+v", resR2Drop)
	}
	foundR2Warn := false
	for _, entry := range logCapture.snapshot() {
		if entry.level == log.LevelWarn &&
			strings.Contains(entry.message, "connectivity probe failed:") &&
			strings.Contains(entry.message, "tag=direct") &&
			strings.Contains(entry.message, "round2:") {
			foundR2Warn = true
			if strings.Contains(entry.message, secretQueryToken) {
				t.Fatalf("round2 WARN log leaked query token: %q", entry.message)
			}
		}
	}
	if !foundR2Warn {
		t.Fatalf("expected WARN log for Round 2 failure, captured=%+v", logCapture.snapshot())
	}
}

func TestConnectivityConcurrencyLimiterAndContextCancel(t *testing.T) {
	var inFlight atomic.Int32
	var maxInFlight atomic.Int32

	slowSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		cur := inFlight.Add(1)
		for {
			prev := maxInFlight.Load()
			if cur <= prev || maxInFlight.CompareAndSwap(prev, cur) {
				break
			}
		}
		defer inFlight.Add(-1)
		select {
		case <-time.After(3 * time.Second):
			w.WriteHeader(http.StatusNoContent)
		case <-r.Context().Done():
		}
	}))
	defer slowSrv.Close()

	tags := make([]string, 24)
	for i := range tags {
		tags[i] = fmt.Sprintf("direct-%02d", i)
	}
	eng := startLoopbackEngine(t, connectivityTestConfig(tags, nil, ""))

	ctx, cancel := context.WithTimeout(context.Background(), 120*time.Millisecond)
	defer cancel()

	start := time.Now()
	_, err := eng.TestOutbounds(ctx, tags, slowSrv.URL, 5000)
	elapsed := time.Since(start)
	if err == nil {
		t.Fatalf("expected context cancellation error from TestOutbounds")
	}
	if elapsed > 2*time.Second {
		t.Fatalf("TestOutbounds did not abort promptly on context cancel: elapsed=%v", elapsed)
	}
	if gotMax := maxInFlight.Load(); gotMax > ConnectivityConcurrency {
		t.Fatalf("concurrency exceeded cap %d: observed max=%d", ConnectivityConcurrency, gotMax)
	}
}
