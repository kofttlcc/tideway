package group_test

import (
	"bytes"
	"context"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/daemon"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/group"
	"github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/service"
	"google.golang.org/protobuf/proto"
)

type miniSOCKS5Node struct {
	id         string
	tcpLn      net.Listener
	udpConn    *net.UDPConn
	rejectAll  atomic.Bool
	tcpHandled atomic.Int32

	mu        sync.Mutex
	activeTCP []net.Conn
}

func startMiniSOCKS5Node(t *testing.T, id string) *miniSOCKS5Node {
	t.Helper()
	tcpLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen tcp: %v", err)
	}
	udpAddr, err := net.ResolveUDPAddr("udp", "127.0.0.1:0")
	if err != nil {
		_ = tcpLn.Close()
		t.Fatalf("resolve udp: %v", err)
	}
	udpConn, err := net.ListenUDP("udp", udpAddr)
	if err != nil {
		_ = tcpLn.Close()
		t.Fatalf("listen udp: %v", err)
	}
	n := &miniSOCKS5Node{id: id, tcpLn: tcpLn, udpConn: udpConn}
	t.Cleanup(func() {
		_ = tcpLn.Close()
		_ = udpConn.Close()
		n.closeActive()
	})
	go n.serveTCP()
	go n.serveUDP()
	return n
}

func (n *miniSOCKS5Node) port() uint16 {
	return uint16(n.tcpLn.Addr().(*net.TCPAddr).Port)
}

func (n *miniSOCKS5Node) setDown(down bool) {
	n.rejectAll.Store(down)
	if down {
		n.closeActive()
	}
}

func (n *miniSOCKS5Node) closeActive() {
	n.mu.Lock()
	conns := n.activeTCP
	n.activeTCP = nil
	n.mu.Unlock()
	for _, c := range conns {
		_ = c.Close()
	}
}

func (n *miniSOCKS5Node) serveTCP() {
	for {
		conn, err := n.tcpLn.Accept()
		if err != nil {
			return
		}
		if n.rejectAll.Load() {
			_ = conn.Close()
			continue
		}
		go n.handleConn(conn)
	}
}

func (n *miniSOCKS5Node) handleConn(conn net.Conn) {
	defer conn.Close()
	hdr := make([]byte, 2)
	if _, err := io.ReadFull(conn, hdr); err != nil || hdr[0] != 0x05 {
		return
	}
	if _, err := io.ReadFull(conn, make([]byte, int(hdr[1]))); err != nil {
		return
	}
	_, _ = conn.Write([]byte{0x05, 0x00})
	req := make([]byte, 4)
	if _, err := io.ReadFull(conn, req); err != nil || req[0] != 0x05 {
		return
	}
	var host string
	switch req[3] {
	case 0x01:
		ip := make([]byte, 4)
		if _, err := io.ReadFull(conn, ip); err != nil {
			return
		}
		host = net.IP(ip).String()
	case 0x03:
		lb := make([]byte, 1)
		if _, err := io.ReadFull(conn, lb); err != nil {
			return
		}
		dom := make([]byte, int(lb[0]))
		if _, err := io.ReadFull(conn, dom); err != nil {
			return
		}
		host = string(dom)
	case 0x04:
		ip := make([]byte, 16)
		if _, err := io.ReadFull(conn, ip); err != nil {
			return
		}
		host = net.IP(ip).String()
	default:
		return
	}
	pb := make([]byte, 2)
	if _, err := io.ReadFull(conn, pb); err != nil {
		return
	}
	port := binary.BigEndian.Uint16(pb)
	if n.rejectAll.Load() {
		return
	}
	switch req[1] {
	case 0x01:
		up, err := net.DialTimeout("tcp", net.JoinHostPort(host, fmt.Sprintf("%d", port)), 2*time.Second)
		if err != nil {
			_, _ = conn.Write([]byte{0x05, 0x05, 0, 0x01, 0, 0, 0, 0, 0, 0})
			return
		}
		defer up.Close()
		n.tcpHandled.Add(1)
		n.mu.Lock()
		n.activeTCP = append(n.activeTCP, conn)
		n.mu.Unlock()
		if _, err := conn.Write([]byte{0x05, 0x00, 0, 0x01, 127, 0, 0, 1, 0, 0}); err != nil {
			return
		}
		done := make(chan struct{}, 2)
		go func() { _, _ = io.Copy(up, conn); _ = up.Close(); done <- struct{}{} }()
		go func() { _, _ = io.Copy(conn, up); _ = conn.Close(); done <- struct{}{} }()
		<-done
	case 0x03:
		uPort := uint16(n.udpConn.LocalAddr().(*net.UDPAddr).Port)
		_, _ = conn.Write([]byte{0x05, 0x00, 0, 0x01, 127, 0, 0, 1, byte(uPort >> 8), byte(uPort)})
		n.mu.Lock()
		n.activeTCP = append(n.activeTCP, conn)
		n.mu.Unlock()
		_, _ = io.Copy(io.Discard, conn)
	}
}

func (n *miniSOCKS5Node) serveUDP() {
	buf := make([]byte, 4096)
	for {
		nr, addr, err := n.udpConn.ReadFromUDP(buf)
		if err != nil {
			return
		}
		if n.rejectAll.Load() || nr < 10 || buf[3] != 0x01 {
			continue
		}
		out := append([]byte(nil), buf[:10]...)
		out = append(out, []byte(n.id+":")...)
		out = append(out, buf[10:nr]...)
		_, _ = n.udpConn.WriteToUDP(out, addr)
	}
}

func TestMacBoxEndToEndSelectorFallbackInterruptRescueAndFailback(t *testing.T) {
	probeSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))
	defer probeSrv.Close()

	echoLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen echo: %v", err)
	}
	defer echoLn.Close()
	go func() {
		for {
			c, err := echoLn.Accept()
			if err != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				_, _ = io.Copy(conn, conn)
			}(c)
		}
	}()
	echoPort := echoLn.Addr().(*net.TCPAddr).Port

	primaryNode := startMiniSOCKS5Node(t, "primary")
	backupNode := startMiniSOCKS5Node(t, "backup")

	tmpLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("reserve port: %v", err)
	}
	inPort := tmpLn.Addr().(*net.TCPAddr).Port
	_ = tmpLn.Close()

	rawCfg := fmt.Sprintf(`{
  "log": { "level": "error" },
  "inbounds": [
    { "type": "socks", "tag": "socks-in", "listen": "127.0.0.1", "listen_port": %d }
  ],
  "outbounds": [
    {
      "type": "selector",
      "tag": "top-sel",
      "outbounds": ["auto-fb", "direct-out"],
      "default": "auto-fb",
      "interrupt_exist_connections": true
    },
    {
      "type": "fallback",
      "tag": "auto-fb",
      "outbounds": ["node-primary", "node-backup"],
      "url": %q,
      "interval": "80ms",
      "idle_timeout": "5s",
      "fail_times": 2,
      "recover_times": 2,
      "interrupt_exist_connections": true
    },
    { "type": "socks", "tag": "node-primary", "server": "127.0.0.1", "server_port": %d },
    { "type": "socks", "tag": "node-backup", "server": "127.0.0.1", "server_port": %d },
    { "type": "direct", "tag": "direct-out" }
  ],
  "route": { "final": "top-sel" }
}`, inPort, probeSrv.URL, primaryNode.port(), backupNode.port())

	ctx := include.Context(context.Background())
	opts, err := json.UnmarshalExtendedContext[option.Options](ctx, []byte(rawCfg))
	if err != nil {
		t.Fatalf("UnmarshalExtendedContext: %v", err)
	}
	instance, err := box.New(box.Options{
		Context: ctx,
		Options: opts,
	})
	if err != nil {
		t.Fatalf("box.New: %v", err)
	}
	if err := instance.Start(); err != nil {
		_ = instance.Close()
		t.Fatalf("instance.Start: %v", err)
	}
	defer instance.Close()

	outMgr := service.FromContext[adapter.OutboundManager](ctx)
	fbRaw, _ := outMgr.Outbound("auto-fb")
	fb := fbRaw.(*group.Fallback)
	selRaw, _ := outMgr.Outbound("top-sel")
	sel := selRaw.(*group.Selector)

	dialSOCKS := func() (net.Conn, error) {
		c, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", inPort), 2*time.Second)
		if err != nil {
			return nil, err
		}
		_, _ = c.Write([]byte{0x05, 0x01, 0x00})
		if _, err := io.ReadFull(c, make([]byte, 2)); err != nil {
			_ = c.Close()
			return nil, err
		}
		_, _ = c.Write([]byte{0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, byte(echoPort >> 8), byte(echoPort)})
		rep := make([]byte, 10)
		if _, err := io.ReadFull(c, rep); err != nil || rep[1] != 0x00 {
			_ = c.Close()
			return nil, fmt.Errorf("connect failed: err=%v rep=%v", err, rep)
		}
		return c, nil
	}

	// 1. Verify [P0-1.4]: Switching parent Selector interrupts active connection routed through child Fallback!
	cSel, err := dialSOCKS()
	if err != nil {
		t.Fatalf("dial via Selector->Fallback failed: %v", err)
	}
	defer cSel.Close()
	_, _ = cSel.Write([]byte("ping"))
	got := make([]byte, 4)
	if _, err := io.ReadFull(cSel, got); err != nil || string(got) != "ping" {
		t.Fatalf("echo failed: err=%v got=%q", err, got)
	}
	if !sel.SelectOutbound("direct-out") {
		t.Fatalf("Selector.SelectOutbound(direct-out) failed")
	}
	_ = cSel.SetReadDeadline(time.Now().Add(1 * time.Second))
	if _, err := cSel.Read(make([]byte, 1)); err == nil {
		t.Fatalf("expected Selector switch to interrupt active connection delegated to Fallback")
	}
	sel.SelectOutbound("auto-fb")

	// 2. Passive rescue + fail_times=2 demotion + UDP routing + recover_times=2 failback interrupt!
	primaryNode.setDown(true)
	c1, err := dialSOCKS()
	if err != nil {
		t.Fatalf("expected 1st connection rescued onto backup: %v", err)
	}
	_ = c1.Close()

	cBackup, err := dialSOCKS()
	if err != nil {
		t.Fatalf("expected 2nd connection rescued onto backup: %v", err)
	}
	defer cBackup.Close()

	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) && fb.Now() != "node-backup" {
		time.Sleep(15 * time.Millisecond)
	}
	if fb.Now() != "node-backup" {
		t.Fatalf("expected demotion to node-backup, got %s", fb.Now())
	}

	// Verify UDP over SOCKS5 associate on backup.
	uCtrl, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", inPort), 2*time.Second)
	if err != nil {
		t.Fatalf("udp ctrl dial: %v", err)
	}
	defer uCtrl.Close()
	_, _ = uCtrl.Write([]byte{0x05, 0x01, 0x00})
	_, _ = io.ReadFull(uCtrl, make([]byte, 2))
	_, _ = uCtrl.Write([]byte{0x05, 0x03, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
	uRep := make([]byte, 10)
	if _, err := io.ReadFull(uCtrl, uRep); err != nil || uRep[1] != 0x00 {
		t.Fatalf("udp associate failed: err=%v rep=%v", err, uRep)
	}
	uRelay := binary.BigEndian.Uint16(uRep[8:10])
	uConn, err := net.DialUDP("udp", nil, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: int(uRelay)})
	if err != nil {
		t.Fatalf("dial udp: %v", err)
	}
	defer uConn.Close()
	_ = uConn.SetDeadline(time.Now().Add(2 * time.Second))
	_, _ = uConn.Write(append([]byte{0, 0, 0, 0x01, 198, 51, 100, 9, 0, 53}, []byte("udp-ok")...))
	uBuf := make([]byte, 256)
	un, err := uConn.Read(uBuf)
	if err != nil || !bytes.Contains(uBuf[:un], []byte("backup:udp-ok")) {
		t.Fatalf("unexpected udp reply: err=%v data=%q", err, uBuf[:un])
	}

	// Restore primary -> automatic failback + interrupt cBackup.
	primaryNode.setDown(false)
	deadline = time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) && fb.Now() != "node-primary" {
		time.Sleep(20 * time.Millisecond)
	}
	if fb.Now() != "node-primary" {
		t.Fatalf("expected automatic failback to node-primary, got %s", fb.Now())
	}
	_ = cBackup.SetReadDeadline(time.Now().Add(1 * time.Second))
	if _, err := cBackup.Read(make([]byte, 1)); err == nil {
		t.Fatalf("expected cBackup closed by bidirectional failback interrupt")
	}

	// 3. Verify daemon.Group protobuf Pinned + PinSupported descriptor & wire round-trip.
	fb.SelectOutbound("node-backup")
	pbGroup := &daemon.Group{
		Tag:          fb.Tag(),
		Type:         fb.Type(),
		Selectable:   true,
		Selected:     fb.Now(),
		Pinned:       fb.PinnedTag(),
		PinSupported: true,
	}
	raw, err := proto.Marshal(pbGroup)
	if err != nil {
		t.Fatalf("proto.Marshal: %v", err)
	}
	var decoded daemon.Group
	if err := proto.Unmarshal(raw, &decoded); err != nil {
		t.Fatalf("proto.Unmarshal: %v", err)
	}
	if decoded.GetPinned() != "node-backup" || !decoded.GetPinSupported() {
		t.Fatalf("unexpected decoded pin fields: pinned=%q pinSupported=%v", decoded.GetPinned(), decoded.GetPinSupported())
	}
	if desc := decoded.ProtoReflect().Descriptor(); desc.Fields().ByName("pinned") == nil || desc.Fields().ByName("pinSupported") == nil {
		t.Fatalf("ProtoReflect descriptor missing pinned / pinSupported fields")
	}
}
