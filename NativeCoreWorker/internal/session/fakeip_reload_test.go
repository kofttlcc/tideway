//go:build darwin && cgo

package session

import (
	"context"
	"crypto/tls"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	mDNS "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/dns/transport/fakeip"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	"github.com/sagernet/sing/service"
)

func fakeIPTestConfig(cidr string, defaultOutbound string) []byte {
	return []byte(fmt.Sprintf(`{
		"log": {"level": "error"},
		"dns": {
			"servers": [
				{"tag": "local", "type": "local"},
				{"tag": "fakeip-dns", "type": "fakeip", "inet4_range": %q}
			],
			"final": "local",
			"rules": [
				{"action": "route", "query_type": ["A", "AAAA"], "server": "fakeip-dns"}
			]
		},
		"inbounds": [],
		"outbounds": [
			{"type": "direct", "tag": "DIRECT"},
			{"type": "block", "tag": "BLOCK"},
			{"type": "selector", "tag": "Proxy", "outbounds": ["DIRECT", "BLOCK"], "default": %q}
		]
	}`, cidr, defaultOutbound))
}

func TestFakeIPFirstAllocationSkipsReservedFirst24AndWrapAround(t *testing.T) {
	t.Run("Slash15SkipsFirstSlash24", func(t *testing.T) {
		ctx := service.ContextWith[adapter.FakeIPStorage](context.Background(), newReloadableFakeIPStorage())
		store := fakeip.NewStore(ctx, logger.NOP(), netip.MustParsePrefix("198.18.0.0/15"), netip.Prefix{})
		if err := store.Start(); err != nil {
			t.Fatalf("Store.Start: %v", err)
		}
		defer func() { _ = store.Close() }()

		addr1, err := store.Create("first.example.com", false)
		if err != nil {
			t.Fatalf("Create 1: %v", err)
		}
		if addr1 != netip.MustParseAddr("198.18.1.1") {
			t.Fatalf("expected first 198.18.0.0/15 FakeIP to be 198.18.1.1 (skipping 198.18.0.0/24 & 198.18.0.2), got %v", addr1)
		}
		addr2, err := store.Create("second.example.com", false)
		if err != nil {
			t.Fatalf("Create 2: %v", err)
		}
		if addr2 != netip.MustParseAddr("198.18.1.2") {
			t.Fatalf("expected second FakeIP to be 198.18.1.2, got %v", addr2)
		}
	})

	t.Run("Slash24AndSlash28SkipDot012", func(t *testing.T) {
		for _, cidr := range []string{"198.18.0.0/24", "198.18.0.0/28"} {
			ctx := service.ContextWith[adapter.FakeIPStorage](context.Background(), newReloadableFakeIPStorage())
			store := fakeip.NewStore(ctx, logger.NOP(), netip.MustParsePrefix(cidr), netip.Prefix{})
			if err := store.Start(); err != nil {
				t.Fatalf("Store.Start(%s): %v", cidr, err)
			}
			addr, err := store.Create("small.example.com", false)
			_ = store.Close()
			if err != nil {
				t.Fatalf("Create(%s): %v", cidr, err)
			}
			if addr != netip.MustParseAddr("198.18.0.3") {
				t.Fatalf("expected first FakeIP for %s to skip .0/.1/.2 and be 198.18.0.3, got %v", cidr, addr)
			}
		}
	})

	t.Run("WrapAroundAndOldMetadataCursorAdvance", func(t *testing.T) {
		storage := newReloadableFakeIPStorage()
		prefix := netip.MustParsePrefix("198.18.0.0/15")
		legacyAddr := netip.MustParseAddr("198.18.0.5")
		if err := storage.FakeIPStore(legacyAddr, "legacy.example.com"); err != nil {
			t.Fatalf("FakeIPStore legacy: %v", err)
		}
		if err := storage.FakeIPSaveMetadata(&adapter.FakeIPMetadata{
			Inet4Range:   prefix,
			Inet4Current: legacyAddr,
		}); err != nil {
			t.Fatalf("FakeIPSaveMetadata: %v", err)
		}

		ctx := service.ContextWith[adapter.FakeIPStorage](context.Background(), storage)
		store := fakeip.NewStore(ctx, logger.NOP(), prefix, netip.Prefix{})
		if err := store.Start(); err != nil {
			t.Fatalf("Store.Start: %v", err)
		}
		// Existing old IPv4 lookup must remain intact.
		if dom, ok := store.Lookup(legacyAddr); !ok || dom != "legacy.example.com" {
			t.Fatalf("expected legacy IPv4 %v lookup to survive Start(), got (%q, %v)", legacyAddr, dom, ok)
		}
		// Next allocation must jump past reserved first /24 to 198.18.1.1.
		nextAddr, err := store.Create("fresh.example.com", false)
		if err != nil {
			t.Fatalf("Create after legacy cursor: %v", err)
		}
		if nextAddr != netip.MustParseAddr("198.18.1.1") {
			t.Fatalf("expected allocation after legacy cursor to jump to 198.18.1.1, got %v", nextAddr)
		}
		_ = store.Close()

		// Test wrap-around from 198.19.255.254 (right before broadcast 198.19.255.255).
		wrapStorage := newReloadableFakeIPStorage()
		_ = wrapStorage.FakeIPSaveMetadata(&adapter.FakeIPMetadata{
			Inet4Range:   prefix,
			Inet4Current: netip.MustParseAddr("198.19.255.254"),
		})
		wrapCtx := service.ContextWith[adapter.FakeIPStorage](context.Background(), wrapStorage)
		wrapStore := fakeip.NewStore(wrapCtx, logger.NOP(), prefix, netip.Prefix{})
		if err := wrapStore.Start(); err != nil {
			t.Fatalf("wrap Store.Start: %v", err)
		}
		wrappedAddr, err := wrapStore.Create("wrapped.example.com", false)
		_ = wrapStore.Close()
		if err != nil {
			t.Fatalf("Create wrap-around: %v", err)
		}
		if wrappedAddr != netip.MustParseAddr("198.18.1.1") {
			t.Fatalf("expected wrap-around to land on 198.18.1.1 instead of reserved 198.18.0.x, got %v", wrappedAddr)
		}
	})
}

func TestEngineReloadPreservesFakeIPMappingsAndDiskPersistsAcrossEngines(t *testing.T) {
	ctx := context.Background()
	workDir := t.TempDir()
	eng := NewHeadless()

	cfg1 := fakeIPTestConfig("198.18.0.0/15", "DIRECT")
	if err := eng.Start(ctx, cfg1, workDir, nil); err != nil {
		t.Fatalf("Start failed: %v", err)
	}

	getStore := func(e *Engine) adapter.FakeIPStore {
		e.mu.Lock()
		defer e.mu.Unlock()
		return service.FromContext[adapter.DNSTransportManager](e.active.ctx).FakeIP().Store()
	}

	store1 := getStore(eng)

	addr1, err := store1.Create("daily-cloudcode-pa.googleapis.com", false)
	if err != nil {
		t.Fatalf("Create addr1 failed: %v", err)
	}
	if addr1 != netip.MustParseAddr("198.18.1.1") {
		t.Fatalf("expected first FakeIP to skip 198.18.0.0/24 and start at 198.18.1.1, got %v", addr1)
	}
	addr2, err := store1.Create("aicode.googleapis.com", false)
	if err != nil {
		t.Fatalf("Create addr2 failed: %v", err)
	}
	if addr1 == addr2 || addr2 != netip.MustParseAddr("198.18.1.2") {
		t.Fatalf("expected addr2=198.18.1.2 distinct from addr1=%v, got %v", addr1, addr2)
	}

	// Check() and parseOptions() with a different FakeIP CIDR must not disturb live FakeIP mappings.
	if _, err := eng.Check(ctx, fakeIPTestConfig("198.19.0.0/16", "BLOCK"), workDir); err != nil {
		t.Fatalf("Check failed: %v", err)
	}
	if _, err := parseOptions(ctx, fakeIPTestConfig("198.19.0.0/16", "BLOCK"), workDir); err != nil {
		t.Fatalf("parseOptions failed: %v", err)
	}
	if domain, ok := store1.Lookup(addr1); !ok || domain != "daily-cloudcode-pa.googleapis.com" {
		t.Fatalf("Check/parseOptions corrupted live FakeIP mapping: ok=%v domain=%q", ok, domain)
	}

	// Reload with same FakeIP CIDR (e.g. selector default changed): mappings must survive intact.
	cfg2 := fakeIPTestConfig("198.18.0.0/15", "BLOCK")
	if err := eng.Reload(ctx, cfg2, workDir, nil); err != nil {
		t.Fatalf("Reload(same CIDR) failed: %v", err)
	}

	store2 := getStore(eng)

	if domain, ok := store2.Lookup(addr1); !ok || domain != "daily-cloudcode-pa.googleapis.com" {
		t.Fatalf("after Reload, Lookup(%v) = (%q, %v); want daily-cloudcode-pa.googleapis.com", addr1, domain, ok)
	}
	if domain, ok := store2.Lookup(addr2); !ok || domain != "aicode.googleapis.com" {
		t.Fatalf("after Reload, Lookup(%v) = (%q, %v); want aicode.googleapis.com", addr2, domain, ok)
	}
	addr1Again, err := store2.Create("daily-cloudcode-pa.googleapis.com", false)
	if err != nil {
		t.Fatalf("Create(existing) after Reload failed: %v", err)
	}
	if addr1Again != addr1 {
		t.Fatalf("expected stable FakeIP %v after Reload, got %v", addr1, addr1Again)
	}
	addr3, err := store2.Create("play.googleapis.com", false)
	if err != nil {
		t.Fatalf("Create(new) after Reload failed: %v", err)
	}
	if addr3 == addr1 || addr3 == addr2 || addr3 != netip.MustParseAddr("198.18.1.3") {
		t.Fatalf("expected addr3=198.18.1.3 without collision, got %v (addr1=%v addr2=%v)", addr3, addr1, addr2)
	}

	// Stop must flush state to <workingDir>/tideway-fakeip-state.json (mode 0600) and retain mappings.
	if _, err := eng.Stop(ctx); err != nil {
		t.Fatalf("Stop failed: %v", err)
	}
	if domain, ok := eng.fakeIPStorage.FakeIPLoad(addr3); !ok || domain != "play.googleapis.com" {
		t.Fatalf("expected Stop to retain and flush FakeIP mappings, got (%q, %v)", domain, ok)
	}
	statePath := filepath.Join(workDir, fakeIPStateFileName)
	info, statErr := os.Stat(statePath)
	if statErr != nil {
		t.Fatalf("expected persisted state file %s: %v", statePath, statErr)
	}
	if perm := info.Mode().Perm(); perm != 0o600 {
		t.Fatalf("expected state file permissions 0600, got %o", perm)
	}

	// Start a brand-new Engine (simulating process restart after SIGTERM/Stop) on the same workingDir.
	engRestarted := NewHeadless()
	if err := engRestarted.Start(ctx, cfg1, workDir, nil); err != nil {
		t.Fatalf("Restarted Engine Start failed: %v", err)
	}
	storeRestarted := getStore(engRestarted)
	for expectedAddr, expectedDomain := range map[netip.Addr]string{
		addr1: "daily-cloudcode-pa.googleapis.com",
		addr2: "aicode.googleapis.com",
		addr3: "play.googleapis.com",
	} {
		if dom, ok := storeRestarted.Lookup(expectedAddr); !ok || dom != expectedDomain {
			t.Fatalf("restarted Engine Lookup(%v) = (%q, %v), want %q", expectedAddr, dom, ok, expectedDomain)
		}
	}
	// Cursor must advance cleanly past recovered entries.
	addr4, err := storeRestarted.Create("recovered-next.googleapis.com", false)
	if err != nil {
		t.Fatalf("Create after restart recovery failed: %v", err)
	}
	if addr4 != netip.MustParseAddr("198.18.1.4") {
		t.Fatalf("expected next FakeIP after disk recovery to be 198.18.1.4, got %v", addr4)
	}

	// Reload with a changed FakeIP CIDR must cleanly reset old mappings.
	cfg3 := fakeIPTestConfig("198.19.0.0/16", "DIRECT")
	if err := engRestarted.Reload(ctx, cfg3, workDir, nil); err != nil {
		t.Fatalf("Reload(changed CIDR) failed: %v", err)
	}
	store3 := getStore(engRestarted)
	if _, ok := store3.Lookup(addr1); ok {
		t.Fatalf("expected old FakeIP %v to be cleared after CIDR change", addr1)
	}
	addrNewCIDR, err := store3.Create("newcidr.example.com", false)
	if err != nil {
		t.Fatalf("Create after CIDR change failed: %v", err)
	}
	if addrNewCIDR != netip.MustParseAddr("198.19.1.1") {
		t.Fatalf("expected 198.19.0.0/16 first IP 198.19.1.1, got %v", addrNewCIDR)
	}
	_, _ = engRestarted.Stop(ctx)
}

func TestFakeIPStorageSecurityDebounceEvictionAndCorruptRecovery(t *testing.T) {
	// 1. Corrupt state file must not block startup.
	corruptDir := t.TempDir()
	corruptPath := filepath.Join(corruptDir, fakeIPStateFileName)
	if err := os.WriteFile(corruptPath, []byte("{broken json"), 0o600); err != nil {
		t.Fatalf("write corrupt file: %v", err)
	}
	eng := NewHeadless()
	if err := eng.Start(context.Background(), fakeIPTestConfig("198.18.0.0/15", "DIRECT"), corruptDir, nil); err != nil {
		t.Fatalf("Engine.Start should ignore corrupt FakeIP state file, got: %v", err)
	}
	_, _ = eng.Stop(context.Background())

	// 2. Symlinked state file must be ignored safely on read (O_NOFOLLOW) and replaced atomically on write.
	symDir := t.TempDir()
	decoyTarget := filepath.Join(t.TempDir(), "decoy.json")
	if err := os.WriteFile(decoyTarget, []byte(`{"version":1,"inet4Range":"198.18.0.0/15","inet4Current":"198.18.1.9","entries":[{"address":"198.18.1.9","domain":"decoy.example"}]}`), 0o600); err != nil {
		t.Fatalf("write decoy: %v", err)
	}
	symStatePath := filepath.Join(symDir, fakeIPStateFileName)
	if err := os.Symlink(decoyTarget, symStatePath); err != nil {
		t.Fatalf("symlink: %v", err)
	}
	s := newReloadableFakeIPStorage()
	s.persistDebounce = 25 * time.Millisecond
	if err := s.AttachWorkingDir(symDir); err != nil {
		t.Fatalf("AttachWorkingDir(symDir): %v", err)
	}
	if _, loaded := s.FakeIPLoad(netip.MustParseAddr("198.18.1.9")); loaded {
		t.Fatalf("expected O_NOFOLLOW to reject symlinked FakeIP state file")
	}

	// 3. Debounced background persist & concurrent store/flush safety under -race.
	realDir := t.TempDir()
	// Also exercise symlinked parent directory (like /tmp -> /private/tmp on macOS).
	parentLink := filepath.Join(t.TempDir(), "tmp-like-link")
	if err := os.Symlink(realDir, parentLink); err != nil {
		t.Fatalf("symlink dir: %v", err)
	}
	s2 := newReloadableFakeIPStorage()
	s2.persistDebounce = 30 * time.Millisecond
	if err := s2.AttachWorkingDir(parentLink); err != nil {
		t.Fatalf("AttachWorkingDir(symlinked dir): %v", err)
	}
	s2.FakeIPSaveMetadataAsync(&adapter.FakeIPMetadata{
		Inet4Range:   netip.MustParsePrefix("198.18.0.0/15"),
		Inet4Current: netip.MustParseAddr("198.18.1.2"),
	})
	s2.FakeIPStoreAsync(netip.MustParseAddr("198.18.1.1"), "debounced1.example.com", logger.NOP())
	s2.FakeIPStoreAsync(netip.MustParseAddr("198.18.1.2"), "debounced2.example.com", logger.NOP())

	// Wait for debounce timer to flush automatically without calling Flush().
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if _, err := os.Stat(filepath.Join(realDir, fakeIPStateFileName)); err == nil {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if _, err := os.Stat(filepath.Join(realDir, fakeIPStateFileName)); err != nil {
		t.Fatalf("expected debounced async persist to create state file: %v", err)
	}
	if err := s2.Close(); err != nil {
		t.Fatalf("s2.Close: %v", err)
	}

	// Verify fresh storage recovers debounced state from disk.
	s2Reloaded := newReloadableFakeIPStorage()
	if err := s2Reloaded.AttachWorkingDir(parentLink); err != nil {
		t.Fatalf("s2Reloaded.AttachWorkingDir: %v", err)
	}
	if dom, ok := s2Reloaded.FakeIPLoad(netip.MustParseAddr("198.18.1.2")); !ok || dom != "debounced2.example.com" {
		t.Fatalf("expected debounced entry to recover from disk, got (%q, %v)", dom, ok)
	}
	_ = s2Reloaded.Close()

	// 4. Capacity bound (65,536 entries) evicts oldest entries cleanly.
	sCap := newReloadableFakeIPStorage()
	sCap.persistDebounce = time.Hour
	baseVal := uint32(198)<<24 | uint32(18)<<16 | uint32(1)<<8 | uint32(1)
	for i := 0; i < maxFakeIPMappings+4; i++ {
		v := baseVal + uint32(i)
		addr := netip.AddrFrom4([4]byte{byte(v >> 24), byte(v >> 16), byte(v >> 8), byte(v)})
		_ = sCap.FakeIPStore(addr, fmt.Sprintf("host-%d.example", i))
	}
	sCap.mu.RLock()
	totalStored := len(sCap.addressCache)
	sCap.mu.RUnlock()
	if totalStored != maxFakeIPMappings {
		t.Fatalf("expected capacity cap %d, got %d", maxFakeIPMappings, totalStored)
	}
	if _, ok := sCap.FakeIPLoad(netip.MustParseAddr("198.18.1.1")); ok {
		t.Fatalf("expected oldest entry 198.18.1.1 to be evicted when capacity exceeded")
	}
	lastV := baseVal + uint32(maxFakeIPMappings+3)
	lastAddr := netip.AddrFrom4([4]byte{byte(lastV >> 24), byte(lastV >> 16), byte(lastV >> 8), byte(lastV)})
	if _, ok := sCap.FakeIPLoad(lastAddr); !ok {
		t.Fatalf("expected newest entry %v to remain retained", lastAddr)
	}
	_ = sCap.Close()
}

func TestNormalizeRuntimeOptionsManagedTUNAndStrictJSON(t *testing.T) {
	// 1. Confirm sing-box strict JSON parsing still rejects "override_destination" in JSON (Ruling #58).
	badSniffJSON := []byte(`{
		"route": {
			"rules": [
				{"action": "sniff", "override_destination": true}
			]
		}
	}`)
	ctxCheck, err := buildBoxContext(context.Background(), nil, "", false, nil)
	if err != nil {
		t.Fatalf("buildBoxContext: %v", err)
	}
	if _, err := json.UnmarshalExtendedContext[option.Options](ctxCheck, badSniffJSON); err == nil {
		t.Fatalf("expected sing-box strict JSON parser to reject override_destination in JSON")
	}

	// 2. Managed TUN + IPv4-only TUN + Mixed/HTTP SetSystemProxy + FakeIP + Sniff (default + logical).
	raw := []byte(`{
		"log": {"level": "error"},
		"dns": {
			"servers": [
				{"tag": "local", "type": "local"},
				{"tag": "fakeip-dns", "type": "fakeip", "inet4_range": "198.18.0.0/15", "inet6_range": "fc00::/18"}
			],
			"final": "local",
			"rules": [
				{"action": "route", "query_type": ["A", "AAAA"], "server": "fakeip-dns"},
				{"action": "route", "query_type": ["AAAA"], "server": "fakeip-dns"},
				{"action": "route", "query_type": ["A", "AAAA"], "server": "local"}
			]
		},
		"inbounds": [
			{"type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890, "set_system_proxy": true},
			{"type": "http", "tag": "http-in", "listen": "127.0.0.1", "listen_port": 7891, "set_system_proxy": true},
			{"type": "tun", "tag": "tun-in", "address": ["198.18.0.1/24"], "mtu": 1500}
		],
		"outbounds": [
			{"type": "direct", "tag": "DIRECT"}
		],
		"route": {
			"rules": [
				{"action": "sniff"},
				{"type": "logical", "mode": "or", "rules": [{"port": [443]}, {"port": [8443]}], "action": "sniff"}
			],
			"final": "DIRECT"
		}
	}`)
	origDigest := Digest(raw)
	rawCopy := append([]byte(nil), raw...)

	opts, err := json.UnmarshalExtendedContext[option.Options](ctxCheck, rawCopy)
	if err != nil {
		t.Fatalf("UnmarshalExtendedContext: %v", err)
	}
	normalizeRuntimeOptions(&opts, true)

	if Digest(rawCopy) != origDigest {
		t.Fatalf("runtime normalization must never mutate raw config digest")
	}
	if mixedOpts := opts.Inbounds[0].Options.(*option.HTTPMixedInboundOptions); mixedOpts.SetSystemProxy {
		t.Fatalf("expected mixed SetSystemProxy to be cleared under managed TUN")
	}
	if httpOpts := opts.Inbounds[1].Options.(*option.HTTPMixedInboundOptions); httpOpts.SetSystemProxy {
		t.Fatalf("expected http SetSystemProxy to be cleared under managed TUN")
	}
	fakeOpts := opts.DNS.Servers[1].Options.(*option.FakeIPDNSServerOptions)
	if fakeOpts.Inet6Range != nil {
		t.Fatalf("expected Inet6Range to be cleared for IPv4-only TUN, got %v", fakeOpts.Inet6Range)
	}
	// First fakeip rule had ["A", "AAAA"] -> should now be ["A"]; second rule had only ["AAAA"] -> dropped; third ("local") keeps ["A", "AAAA"].
	if len(opts.DNS.Rules) != 2 {
		t.Fatalf("expected 2 DNS rules after dropping AAAA-only fakeip rule, got %d", len(opts.DNS.Rules))
	}
	if got := opts.DNS.Rules[0].DefaultOptions.QueryType; len(got) != 1 || uint16(got[0]) != mDNS.TypeA {
		t.Fatalf("expected fakeip rule query_type to become [A], got %v", got)
	}
	if got := opts.DNS.Rules[1].DefaultOptions.QueryType; len(got) != 2 {
		t.Fatalf("expected local DNS rule query_type [A, AAAA] to remain intact, got %v", got)
	}
	if !opts.Route.Rules[0].DefaultOptions.RuleAction.SniffOptions.OverrideDestination {
		t.Fatalf("expected default sniff rule OverrideDestination=true when FakeIP enabled")
	}
	if !opts.Route.Rules[1].LogicalOptions.RuleAction.SniffOptions.OverrideDestination {
		t.Fatalf("expected logical sniff rule OverrideDestination=true when FakeIP enabled")
	}

	// 3. Dual-stack TUN must preserve Inet6Range and AAAA.
	rawDual := []byte(`{
		"dns": {
			"servers": [
				{"tag": "local", "type": "local"},
				{"tag": "fakeip-dns", "type": "fakeip", "inet4_range": "198.18.0.0/15", "inet6_range": "fc00::/18"}
			],
			"rules": [
				{"action": "route", "query_type": ["A", "AAAA"], "server": "fakeip-dns"}
			]
		},
		"inbounds": [
			{"type": "tun", "tag": "tun-in", "address": ["198.18.0.1/24", "fdfe:dcba:9876::1/126"], "mtu": 1500}
		]
	}`)
	optsDual, err := json.UnmarshalExtendedContext[option.Options](ctxCheck, rawDual)
	if err != nil {
		t.Fatalf("Unmarshal dual: %v", err)
	}
	normalizeRuntimeOptions(&optsDual, true)
	if optsDual.DNS.Servers[1].Options.(*option.FakeIPDNSServerOptions).Inet6Range == nil {
		t.Fatalf("expected dual-stack TUN to preserve FakeIP Inet6Range")
	}
	if len(optsDual.DNS.Rules[0].DefaultOptions.QueryType) != 2 {
		t.Fatalf("expected dual-stack TUN to preserve AAAA in fakeip rule")
	}
}

func startRecordingSOCKS5Server(t *testing.T) (port int, received chan string, closeFn func()) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.Listen socks sink: %v", err)
	}
	received = make(chan string, 16)
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		for {
			c, acceptErr := ln.Accept()
			if acceptErr != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				// Read SOCKS5 greeting: VER, NMETHODS, METHODS...
				var hdr [2]byte
				if _, err := io.ReadFull(conn, hdr[:]); err != nil {
					return
				}
				methods := make([]byte, hdr[1])
				if _, err := io.ReadFull(conn, methods); err != nil {
					return
				}
				_, _ = conn.Write([]byte{5, 0}) // No auth

				// Read SOCKS5 request: VER, CMD, RSV, ATYP
				var reqHdr [4]byte
				if _, err := io.ReadFull(conn, reqHdr[:]); err != nil {
					return
				}
				var target string
				switch reqHdr[3] {
				case 1: // IPv4
					var ip [4]byte
					var portB [2]byte
					_, _ = io.ReadFull(conn, ip[:])
					_, _ = io.ReadFull(conn, portB[:])
					target = fmt.Sprintf("%s:%d", netip.AddrFrom4(ip), binary.BigEndian.Uint16(portB[:]))
				case 3: // Domain
					var n [1]byte
					_, _ = io.ReadFull(conn, n[:])
					dom := make([]byte, n[0])
					var portB [2]byte
					_, _ = io.ReadFull(conn, dom)
					_, _ = io.ReadFull(conn, portB[:])
					target = fmt.Sprintf("%s:%d", string(dom), binary.BigEndian.Uint16(portB[:]))
				case 4: // IPv6
					var ip [16]byte
					var portB [2]byte
					_, _ = io.ReadFull(conn, ip[:])
					_, _ = io.ReadFull(conn, portB[:])
					target = fmt.Sprintf("[%s]:%d", netip.AddrFrom16(ip), binary.BigEndian.Uint16(portB[:]))
				}
				received <- target
				// Reply SOCKS5 success (0x00)
				_, _ = conn.Write([]byte{5, 0, 0, 1, 127, 0, 0, 1, 0, 0})
				_, _ = io.Copy(io.Discard, conn)
			}(c)
		}
	}()
	return ln.Addr().(*net.TCPAddr).Port, received, func() {
		_ = ln.Close()
		wg.Wait()
	}
}

func TestEngineUnmappedFakeIPSNIRescueAndFailClosed(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	sinkPort, receivedTargets, cleanupSink := startRecordingSOCKS5Server(t)
	defer cleanupSink()

	cfg := []byte(fmt.Sprintf(`{
		"log": {"level": "error"},
		"dns": {
			"servers": [
				{"tag": "local", "type": "local"},
				{"tag": "fakeip-dns", "type": "fakeip", "inet4_range": "198.18.0.0/15"}
			],
			"final": "local",
			"rules": [
				{"action": "route", "query_type": ["A"], "server": "fakeip-dns"}
			]
		},
		"inbounds": [],
		"outbounds": [
			{"type": "direct", "tag": "DIRECT"},
			{"type": "socks", "tag": "sink-socks", "server": "127.0.0.1", "server_port": %d}
		],
		"route": {
			"rules": [
				{"action": "sniff"},
				{"domain": ["blocked-fake.example.com"], "action": "reject"},
				{"domain": ["rescued.example.com"], "action": "route", "outbound": "sink-socks"}
			],
			"final": "sink-socks"
		}
	}`, sinkPort))

	eng := NewHeadless()
	if err := eng.Start(ctx, cfg, t.TempDir(), nil); err != nil {
		t.Fatalf("Engine.Start: %v", err)
	}
	defer func() { _, _ = eng.Stop(ctx) }()

	eng.mu.Lock()
	router := eng.active.core.Router()
	boxCtx := eng.active.ctx
	eng.mu.Unlock()

	// 1. Unmapped FakeIP (198.18.1.99:443) sending TLS ClientHello with SNI rescued.example.com must succeed and dial FQDN!
	c1, s1 := net.Pipe()
	done1 := make(chan struct{})
	go func() {
		defer close(done1)
		defer s1.Close()
		_ = router.RouteConnection(boxCtx, s1, adapter.InboundContext{
			Inbound:     "tun-in",
			InboundType: C.TypeTun,
			Destination: M.ParseSocksaddrHostPort("198.18.1.99", 443),
		})
	}()
	tlsClient := tls.Client(c1, &tls.Config{
		ServerName:         "rescued.example.com",
		InsecureSkipVerify: true,
	})
	// Handshake won't finish because sink-socks discards bytes after SOCKS5 reply, so set short deadline.
	_ = c1.SetDeadline(time.Now().Add(400 * time.Millisecond))
	_ = tlsClient.Handshake()
	_ = c1.Close()

	select {
	case target := <-receivedTargets:
		if target != "rescued.example.com:443" {
			t.Fatalf("expected SNI rescue to route FQDN rescued.example.com:443, got %q", target)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for SNI-rescued connection to reach sink-socks")
	}
	<-done1

	// 2. Unmapped FakeIP (198.18.1.100:443) with non-sniffable garbage must NOT reach sink-socks!
	c2, s2 := net.Pipe()
	errCh2 := make(chan error, 1)
	go func() {
		defer s2.Close()
		errCh2 <- router.RouteConnection(boxCtx, s2, adapter.InboundContext{
			Inbound:     "tun-in",
			InboundType: C.TypeTun,
			Destination: M.ParseSocksaddrHostPort("198.18.1.100", 443),
		})
	}()
	_ = c2.SetDeadline(time.Now().Add(500 * time.Millisecond))
	_, _ = c2.Write([]byte("RAW_NON_TLS_UNPARSEABLE_BYTES"))
	_ = c2.Close()
	select {
	case routeErr := <-errCh2:
		if routeErr == nil {
			t.Fatal("expected unmapped non-sniffable FakeIP to fail with missing fakeip record")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for unmapped non-sniffable FakeIP rejection")
	}

	// 3. Unmapped FakeIP matching reject rule must reject cleanly without reaching sink-socks.
	c3, s3 := net.Pipe()
	errCh3 := make(chan error, 1)
	go func() {
		defer s3.Close()
		errCh3 <- router.RouteConnection(boxCtx, s3, adapter.InboundContext{
			Inbound:     "tun-in",
			InboundType: C.TypeTun,
			Destination: M.ParseSocksaddrHostPort("198.18.1.101", 443),
		})
	}()
	_ = c3.SetDeadline(time.Now().Add(500 * time.Millisecond))
	_ = tls.Client(c3, &tls.Config{ServerName: "blocked-fake.example.com", InsecureSkipVerify: true}).Handshake()
	_ = c3.Close()
	select {
	case routeErr := <-errCh3:
		if routeErr == nil {
			t.Fatal("expected reject rule to reject connection")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for reject rule")
	}

	select {
	case unexpected := <-receivedTargets:
		t.Fatalf("expected no leaked connections to sink-socks, got %q", unexpected)
	default:
	}
}

func TestFakeIPStorageDebounceCoalescingAndCleanFlush(t *testing.T) {
	dir := t.TempDir()
	storage := newReloadableFakeIPStorage()
	storage.persistDebounce = 250 * time.Millisecond
	storage.maxPersistDelay = 2 * time.Second

	if err := storage.AttachWorkingDir(dir); err != nil {
		t.Fatalf("AttachWorkingDir failed: %v", err)
	}

	statePath := filepath.Join(dir, fakeIPStateFileName)
	for i := 0; i < 500; i++ {
		addr := netip.AddrFrom4([4]byte{198, 18, byte(1 + i/250), byte(1 + i%250)})
		domain := fmt.Sprintf("host-%03d.v21.test", i)
		if err := storage.FakeIPStore(addr, domain); err != nil {
			t.Fatalf("FakeIPStore(%d): %v", i, err)
		}
	}

	// Within the 250ms debounce window, writes should coalesce and not yet flush synchronously.
	if _, err := os.Stat(statePath); err == nil {
		t.Fatalf("expected debounce window to defer immediate disk write before Flush/Close")
	}

	// Close must flush cleanly with zero data loss.
	if err := storage.Close(); err != nil {
		t.Fatalf("storage.Close failed: %v", err)
	}
	if _, err := os.Stat(statePath); err != nil {
		t.Fatalf("expected persisted fakeip state file after Close, got: %v", err)
	}

	reloaded := newReloadableFakeIPStorage()
	if err := reloaded.AttachWorkingDir(dir); err != nil {
		t.Fatalf("reloaded AttachWorkingDir failed: %v", err)
	}
	defer func() { _ = reloaded.Close() }()

	for i := 0; i < 500; i++ {
		addr := netip.AddrFrom4([4]byte{198, 18, byte(1 + i/250), byte(1 + i%250)})
		want := fmt.Sprintf("host-%03d.v21.test", i)
		got, ok := reloaded.FakeIPLoad(addr)
		if !ok || got != want {
			t.Fatalf("reloaded FakeIPLoad(%v) = (%q, %v), want (%q, true)", addr, got, ok, want)
		}
	}
}
