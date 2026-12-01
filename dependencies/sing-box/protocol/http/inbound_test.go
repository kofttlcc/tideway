package http_test

import (
	"bufio"
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/pem"
	"io"
	"math/big"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/process"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	boxhttp "github.com/sagernet/sing-box/protocol/http"
	"github.com/sagernet/sing/common/auth"
	"github.com/sagernet/sing/common/json/badoption"
	N "github.com/sagernet/sing/common/network"
)

type capturedRoute struct {
	isPacket bool
	metadata adapter.InboundContext
	owner    *adapter.ConnectionOwner
	ownerErr error
}

type recordingProcessRouter struct {
	adapter.Router
	searcher process.Searcher
	ch       chan capturedRoute
}

func newRecordingProcessRouter(t *testing.T) *recordingProcessRouter {
	t.Helper()
	searcher, err := process.NewSearcher(process.Config{
		Logger: log.NewNOPFactory().NewLogger("http-process-test"),
	})
	if err != nil {
		t.Fatalf("process.NewSearcher: %v", err)
	}
	t.Cleanup(func() { _ = searcher.Close() })
	return &recordingProcessRouter{
		searcher: searcher,
		ch:       make(chan capturedRoute, 16),
	}
}

func (r *recordingProcessRouter) lookup(ctx context.Context, metadata adapter.InboundContext) (*adapter.ConnectionOwner, error) {
	if !metadata.ProcessLookupDestination.IsIP() || metadata.ProcessLookupNetwork == "" {
		return nil, process.ErrNotFound
	}
	return process.FindProcessInfo(
		r.searcher,
		ctx,
		metadata.ProcessLookupNetwork,
		metadata.Source.AddrPort(),
		metadata.ProcessLookupDestination.AddrPort(),
	)
}

func (r *recordingProcessRouter) RouteConnectionEx(ctx context.Context, conn net.Conn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	owner, err := r.lookup(ctx, metadata)
	r.ch <- capturedRoute{isPacket: false, metadata: metadata, owner: owner, ownerErr: err}
	_ = conn.Close()
	if onClose != nil {
		onClose(nil)
	}
}

func (r *recordingProcessRouter) RoutePacketConnectionEx(ctx context.Context, conn N.PacketConn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	owner, err := r.lookup(ctx, metadata)
	r.ch <- capturedRoute{isPacket: true, metadata: metadata, owner: owner, ownerErr: err}
	_ = conn.Close()
	if onClose != nil {
		onClose(nil)
	}
}

func reserveTCPPort(t *testing.T) uint16 {
	t.Helper()
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("reserveTCPPort: %v", err)
	}
	port := uint16(ln.Addr().(*net.TCPAddr).Port)
	_ = ln.Close()
	return port
}

func itoa(v uint16) string {
	var buf [8]byte
	i := len(buf)
	n := int(v)
	if n == 0 {
		return "0"
	}
	for n > 0 {
		i--
		buf[i] = byte('0' + n%10)
		n /= 10
	}
	return string(bytes.Clone(buf[i:]))
}

func normalizedExe(t *testing.T) string {
	t.Helper()
	exe, err := os.Executable()
	if err != nil {
		t.Fatalf("os.Executable: %v", err)
	}
	if resolved, err := filepath.EvalSymlinks(exe); err == nil {
		return resolved
	}
	return exe
}

func waitRoute(t *testing.T, r *recordingProcessRouter) capturedRoute {
	t.Helper()
	select {
	case rec := <-r.ch:
		return rec
	case <-time.After(5 * time.Second):
		t.Fatal("timed out waiting for routed connection")
		return capturedRoute{}
	}
}

func assertResolvedSelf(t *testing.T, rec capturedRoute, wantTag string, wantDstPort uint16, wantUser string) {
	t.Helper()
	if rec.metadata.Inbound != wantTag {
		t.Fatalf("expected Inbound=%q, got %q", wantTag, rec.metadata.Inbound)
	}
	if rec.metadata.InboundType != "http" {
		t.Fatalf("expected InboundType=http, got %q", rec.metadata.InboundType)
	}
	if rec.metadata.User != wantUser {
		t.Fatalf("expected User=%q, got %q", wantUser, rec.metadata.User)
	}
	if rec.metadata.ProcessLookupNetwork != N.NetworkTCP {
		t.Fatalf("expected ProcessLookupNetwork=tcp, got %q", rec.metadata.ProcessLookupNetwork)
	}
	if !rec.metadata.ProcessLookupDestination.IsIP() {
		t.Fatalf("expected IP ProcessLookupDestination, got %v", rec.metadata.ProcessLookupDestination)
	}
	if wantDstPort != 0 && rec.metadata.ProcessLookupDestination.Port != wantDstPort {
		t.Fatalf("expected ProcessLookupDestination port %d, got %d", wantDstPort, rec.metadata.ProcessLookupDestination.Port)
	}
	if rec.ownerErr != nil {
		t.Fatalf("expected process lookup to succeed, got error: %v", rec.ownerErr)
	}
	if rec.owner == nil || rec.owner.ProcessPath == "" {
		t.Fatalf("expected non-empty ConnectionOwner, got %+v", rec.owner)
	}
	gotPath := rec.owner.ProcessPath
	if resolved, err := filepath.EvalSymlinks(gotPath); err == nil {
		gotPath = resolved
	}
	wantPath := normalizedExe(t)
	if gotPath != wantPath {
		t.Fatalf("expected ProcessPath %q, got %q", wantPath, gotPath)
	}
}

func generateSelfSignedCertPEM(t *testing.T) (certPEM, keyPEM string) {
	t.Helper()
	priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatalf("ecdsa.GenerateKey: %v", err)
	}
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: "127.0.0.1"},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
		KeyUsage:     x509.KeyUsageKeyEncipherment | x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		IPAddresses:  []net.IP{net.IPv4(127, 0, 0, 1)},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &priv.PublicKey, priv)
	if err != nil {
		t.Fatalf("x509.CreateCertificate: %v", err)
	}
	keyDER, err := x509.MarshalECPrivateKey(priv)
	if err != nil {
		t.Fatalf("x509.MarshalECPrivateKey: %v", err)
	}
	certBlock := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	keyBlock := pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: keyDER})
	return string(certBlock), string(keyBlock)
}

func TestHTTPInboundProcessLookupAndAuth(t *testing.T) {
	ctx := context.Background()
	logger := log.NewNOPFactory().NewLogger("http-inbound-test")
	listenIP := badoption.Addr(netip.MustParseAddr("127.0.0.1"))

	t.Run("PlainHTTP_CONNECT_IP_Domain_and_Upgrade", func(t *testing.T) {
		router := newRecordingProcessRouter(t)
		port := reserveTCPPort(t)
		in, err := boxhttp.NewInbound(ctx, router, logger, "http-in", option.HTTPMixedInboundOptions{
			ListenOptions: option.ListenOptions{
				Listen:     &listenIP,
				ListenPort: port,
			},
		})
		if err != nil {
			t.Fatalf("http.NewInbound: %v", err)
		}
		if err := in.Start(adapter.StartStateStart); err != nil {
			t.Fatalf("http.Start: %v", err)
		}
		defer in.Close()

		addr := net.JoinHostPort("127.0.0.1", itoa(port))

		// 1. Plain HTTP GET
		c1, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		_, _ = io.WriteString(c1, "GET http://example.com/hello HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n")
		assertResolvedSelf(t, waitRoute(t, router), "http-in", port, "")
		_ = c1.Close()

		// 2. Domain CONNECT
		c2, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		_, _ = io.WriteString(c2, "CONNECT example.com:443 HTTP/1.1\r\nHost: example.com:443\r\n\r\n")
		assertResolvedSelf(t, waitRoute(t, router), "http-in", port, "")
		_ = c2.Close()

		// 3. IP literal CONNECT
		c3, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		_, _ = io.WriteString(c3, "CONNECT 93.184.216.34:443 HTTP/1.1\r\nHost: 93.184.216.34:443\r\n\r\n")
		rec3 := waitRoute(t, router)
		assertResolvedSelf(t, rec3, "http-in", port, "")
		if rec3.metadata.Destination.String() != "93.184.216.34:443" {
			t.Fatalf("expected destination 93.184.216.34:443, got %v", rec3.metadata.Destination)
		}
		_ = c3.Close()

		// 4. Connection: Upgrade
		c4, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		_, _ = io.WriteString(c4, "GET http://example.com/ws HTTP/1.1\r\nHost: example.com\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n")
		assertResolvedSelf(t, waitRoute(t, router), "http-in", port, "")
		_ = c4.Close()
	})

	t.Run("AuthenticatedHTTPInboundRejectsBadAndResolvesValidUser", func(t *testing.T) {
		router := newRecordingProcessRouter(t)
		port := reserveTCPPort(t)
		in, err := boxhttp.NewInbound(ctx, router, logger, "http-auth", option.HTTPMixedInboundOptions{
			ListenOptions: option.ListenOptions{
				Listen:     &listenIP,
				ListenPort: port,
			},
			Users: []auth.User{
				{Username: "alice", Password: "secret"},
			},
		})
		if err != nil {
			t.Fatalf("http.NewInbound: %v", err)
		}
		if err := in.Start(adapter.StartStateStart); err != nil {
			t.Fatalf("http.Start: %v", err)
		}
		defer in.Close()

		addr := net.JoinHostPort("127.0.0.1", itoa(port))

		// Unauthenticated request must receive 407 and not route
		cBad, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		_, _ = io.WriteString(cBad, "CONNECT example.com:443 HTTP/1.1\r\nHost: example.com:443\r\n\r\n")
		statusLine, err := bufio.NewReader(cBad).ReadString('\n')
		if err != nil {
			t.Fatalf("read 407: %v", err)
		}
		if !strings.Contains(statusLine, "407") {
			t.Fatalf("expected 407 Proxy Authentication Required, got %q", statusLine)
		}
		_ = cBad.Close()
		select {
		case unexpected := <-router.ch:
			t.Fatalf("unexpected routed connection for unauthenticated client: %+v", unexpected)
		case <-time.After(50 * time.Millisecond):
		}

		// Valid Basic auth succeeds and records metadata.User + ProcessLookupDestination
		cGood, err := net.Dial("tcp4", addr)
		if err != nil {
			t.Fatalf("dial: %v", err)
		}
		cred := base64.StdEncoding.EncodeToString([]byte("alice:secret"))
		_, _ = io.WriteString(cGood, "CONNECT example.com:443 HTTP/1.1\r\nHost: example.com:443\r\nProxy-Authorization: Basic "+cred+"\r\n\r\n")
		assertResolvedSelf(t, waitRoute(t, router), "http-auth", port, "alice")
		_ = cGood.Close()
	})

	t.Run("HTTPSInboundWithTLSResolvesLocalProcessOwner", func(t *testing.T) {
		certPEM, keyPEM := generateSelfSignedCertPEM(t)
		router := newRecordingProcessRouter(t)
		port := reserveTCPPort(t)
		in, err := boxhttp.NewInbound(ctx, router, logger, "https-in", option.HTTPMixedInboundOptions{
			ListenOptions: option.ListenOptions{
				Listen:     &listenIP,
				ListenPort: port,
			},
			InboundTLSOptionsContainer: option.InboundTLSOptionsContainer{
				TLS: &option.InboundTLSOptions{
					Enabled:         true,
					Certificate:     badoption.Listable[string]{certPEM},
					Key:             badoption.Listable[string]{keyPEM},
					ServerName:      "127.0.0.1",
				},
			},
		})
		if err != nil {
			t.Fatalf("http.NewInbound TLS: %v", err)
		}
		if err := in.Start(adapter.StartStateStart); err != nil {
			t.Fatalf("http.Start TLS: %v", err)
		}
		defer in.Close()

		addr := net.JoinHostPort("127.0.0.1", itoa(port))
		conn, err := tls.Dial("tcp4", addr, &tls.Config{InsecureSkipVerify: true})
		if err != nil {
			t.Fatalf("tls.Dial: %v", err)
		}
		_, _ = io.WriteString(conn, "CONNECT example.org:443 HTTP/1.1\r\nHost: example.org:443\r\n\r\n")
		assertResolvedSelf(t, waitRoute(t, router), "https-in", port, "")
		_ = conn.Close()
	})
}
