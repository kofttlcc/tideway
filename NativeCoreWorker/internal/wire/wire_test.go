//go:build darwin && cgo

package wire

import (
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"golang.org/x/sys/unix"
	"local.tideway/nativeworker/internal/parent"
	"local.tideway/nativeworker/internal/platform"
	"local.tideway/nativeworker/internal/session"
)

func socketPairUnixConns(t *testing.T) (*net.UnixConn, *net.UnixConn) {
	t.Helper()
	fds, err := unix.Socketpair(unix.AF_UNIX, unix.SOCK_STREAM, 0)
	if err != nil {
		t.Fatalf("Socketpair failed: %v", err)
	}
	makeConn := func(fd int, name string) *net.UnixConn {
		f := os.NewFile(uintptr(fd), name)
		c, err := net.FileConn(f)
		_ = f.Close()
		if err != nil {
			t.Fatalf("FileConn failed: %v", err)
		}
		uc, ok := c.(*net.UnixConn)
		if !ok {
			_ = c.Close()
			t.Fatalf("expected *net.UnixConn")
		}
		return uc
	}
	return makeConn(fds[0], "client"), makeConn(fds[1], "server")
}

func loopbackTestConfig(def string) []byte {
	cfg := map[string]any{
		"log": map[string]any{"disabled": true},
		"inbounds": []map[string]any{
			{"type": "socks", "tag": "socks-in", "listen": "127.0.0.1", "listen_port": 0},
		},
		"outbounds": []map[string]any{
			{"type": "direct", "tag": "direct-a"},
			{"type": "direct", "tag": "direct-b"},
			{"type": "selector", "tag": "proxy", "outbounds": []string{"direct-a", "direct-b"}, "default": def},
		},
		"route": map[string]any{"final": "proxy"},
	}
	b, _ := json.Marshal(cfg)
	return b
}

func roundTrip(t *testing.T, client *net.UnixConn, req Request) Response {
	t.Helper()
	if err := WriteFrame(client, req); err != nil {
		t.Fatalf("WriteFrame(%s) failed: %v", req.Method, err)
	}
	var resp Response
	fds, err := readUnixFrame(client, &resp)
	if err != nil {
		t.Fatalf("readUnixFrame(%s) failed: %v", req.Method, err)
	}
	if len(fds) != 0 {
		closeFDs(fds)
		t.Fatalf("unexpected response FDs")
	}
	return resp
}

func TestWireLifecycleAndTunFDRejection(t *testing.T) {
	client, server := socketPairUnixConns(t)
	defer client.Close()

	done := make(chan error, 1)
	go func() {
		done <- serve(server, nil)
	}()

	var seq uint64 = 1
	nextReq := func(method string) Request {
		r := Request{
			Version:          platform.ContractVersion,
			Sequence:         seq,
			Method:           method,
			DeadlineUnixNano: time.Now().Add(15 * time.Second).UnixNano(),
		}
		seq++
		return r
	}

	// 1. hello
	resp := roundTrip(t, client, nextReq("hello"))
	if !resp.OK || resp.Result != "hello" || resp.WorkerPID != os.Getpid() {
		t.Fatalf("hello failed: %+v", resp)
	}

	// 2. check
	req := nextReq("check")
	req.Configuration = loopbackTestConfig("direct-a")
	req.WorkingDir = t.TempDir()
	resp = roundTrip(t, client, req)
	if !resp.OK || resp.Result != "checked" || resp.SourceDigest == "" {
		t.Fatalf("check failed: %+v", resp)
	}

	// 3. Reject non-utun SCM_RIGHTS pipe FD on start with hasTunFD:true.
	rPipe, wPipe, err := os.Pipe()
	if err != nil {
		t.Fatalf("Pipe failed: %v", err)
	}
	defer rPipe.Close()
	defer wPipe.Close()

	badTunReq := nextReq("start")
	badTunReq.Configuration = loopbackTestConfig("direct-a")
	badTunReq.HasTunFD = true
	payload, _ := json.Marshal(badTunReq)
	frame := make([]byte, 4+len(payload))
	frame[0] = byte(len(payload) >> 24)
	frame[1] = byte(len(payload) >> 16)
	frame[2] = byte(len(payload) >> 8)
	frame[3] = byte(len(payload))
	copy(frame[4:], payload)
	oob := unix.UnixRights(int(rPipe.Fd()))
	if _, _, err := client.WriteMsgUnix(frame, oob, nil); err != nil {
		t.Fatalf("WriteMsgUnix failed: %v", err)
	}
	var tunReject Response
	if _, err := readUnixFrame(client, &tunReject); err != nil {
		t.Fatalf("readUnixFrame(badTunReq) failed: %v", err)
	}
	if tunReject.OK || tunReject.Error != "tunDescriptorRejected" {
		t.Fatalf("expected tunDescriptorRejected, got: %+v", tunReject)
	}

	// 4. Real start without utun FD.
	startReq := nextReq("start")
	startReq.Configuration = loopbackTestConfig("direct-a")
	startReq.WorkingDir = t.TempDir()
	resp = roundTrip(t, client, startReq)
	if !resp.OK || resp.Result != "started" || resp.Status.State != "running" {
		t.Fatalf("start failed: %+v", resp)
	}

	// 5. select
	selReq := nextReq("select")
	selReq.Group = "proxy"
	selReq.Member = "direct-b"
	resp = roundTrip(t, client, selReq)
	if !resp.OK || resp.Result != "direct-b" {
		t.Fatalf("select failed: %+v", resp)
	}

	// 6. reload
	reloadReq := nextReq("reload")
	reloadReq.Configuration = loopbackTestConfig("direct-a")
	reloadReq.WorkingDir = t.TempDir()
	resp = roundTrip(t, client, reloadReq)
	if !resp.OK || resp.Result != "reloaded" || resp.Status.BoxCreations != 2 || resp.Status.BoxCloses != 1 {
		t.Fatalf("reload failed: %+v", resp)
	}

	// 7. stop
	resp = roundTrip(t, client, nextReq("stop"))
	if !resp.OK || resp.Result != "stopped" || resp.Status.Stop == nil || !resp.Status.Stop.Confirmed {
		t.Fatalf("stop failed: %+v", resp)
	}

	// 8. shutdown
	resp = roundTrip(t, client, nextReq("shutdown"))
	if !resp.OK || resp.Result != "shutdown" {
		t.Fatalf("shutdown failed: %+v", resp)
	}

	if err := <-done; err != nil {
		t.Fatalf("serve returned error after clean shutdown: %v", err)
	}
}

func TestWireRejectsUnauthorizedPrincipalStartAndExposesStatus(t *testing.T) {
	client, server := socketPairUnixConns(t)
	defer client.Close()

	prevRevalidate := revalidateParent
	revalidateParent = func(parent.Proof, *net.UnixConn) error { return nil }
	defer func() { revalidateParent = prevRevalidate }()

	badProof := parent.Proof{
		Mode:      "development",
		Parent:    parent.Peer{PID: 1, UID: 0},
		Principal: parent.Peer{PID: 1, UID: 0},
	}
	done := make(chan error, 1)
	go func() {
		done <- serve(server, &badProof)
	}()

	hello := roundTrip(t, client, Request{
		Version:          platform.ContractVersion,
		Sequence:         1,
		RequestID:        "hello-bad-principal",
		Method:           "hello",
		DeadlineUnixNano: time.Now().Add(10 * time.Second).UnixNano(),
	})
	if !hello.OK || !hello.Status.HasParentProof || hello.Status.OwnerPrincipalAuthorized || hello.Status.PrincipalUID != 0 || !strings.Contains(hello.Status.OwnerPrincipalError, "kernelRequesterPrincipalAuthorizationRequired") {
		t.Fatalf("unexpected hello status for unauthorized principal: %+v", hello.Status)
	}

	startResp := roundTrip(t, client, Request{
		Version:          platform.ContractVersion,
		Sequence:         2,
		RequestID:        "start-bad-principal",
		Method:           "start",
		Configuration:    loopbackTestConfig("direct-a"),
		WorkingDir:       t.TempDir(),
		DeadlineUnixNano: time.Now().Add(10 * time.Second).UnixNano(),
	})
	if startResp.OK || startResp.Error != "ownerPrincipalUnauthorized" {
		t.Fatalf("expected ownerPrincipalUnauthorized on start, got %+v", startResp)
	}

	shut := roundTrip(t, client, Request{
		Version:          platform.ContractVersion,
		Sequence:         3,
		RequestID:        "shutdown-bad-principal",
		Method:           "shutdown",
		DeadlineUnixNano: time.Now().Add(10 * time.Second).UnixNano(),
	})
	if !shut.OK {
		t.Fatalf("shutdown failed: %+v", shut)
	}
	if err := <-done; err != nil {
		t.Fatalf("serve returned error after clean shutdown: %v", err)
	}
}

func TestWireTestOutboundAndCancel(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/slow" {
			select {
			case <-time.After(5 * time.Second):
			case <-r.Context().Done():
			}
			return
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	defer srv.Close()

	// Verify dynamic batch timeout calculation is not truncated at 30s and caps at 120s.
	fiveBatchTags := 5 * session.ConnectivityConcurrency
	if d := testOutboundDeadlineDuration(Request{
		Method:       "test_outbound",
		OutboundTags: make([]string, fiveBatchTags),
		TimeoutMs:    10000,
	}); d != 60*time.Second {
		t.Fatalf("expected 60s dynamic deadline for %d tags (5 batches @10s), got %v", fiveBatchTags, d)
	}
	if d := testOutboundDeadlineDuration(Request{
		Method:       "test_outbound",
		OutboundTags: make([]string, 12*session.ConnectivityConcurrency),
		TimeoutMs:    30000,
	}); d != MaxTestOutboundTimeout {
		t.Fatalf("expected %v cap, got %v", MaxTestOutboundTimeout, d)
	}

	client, server := socketPairUnixConns(t)
	defer client.Close()

	done := make(chan error, 1)
	go func() {
		done <- serve(server, nil)
	}()

	var seq uint64 = 1
	nextReq := func(method string) Request {
		r := Request{
			Version:          platform.ContractVersion,
			Sequence:         seq,
			Method:           method,
			DeadlineUnixNano: time.Now().Add(15 * time.Second).UnixNano(),
		}
		seq++
		return r
	}

	// 1. Invalid payloads must be rejected with methodPayloadRejected.
	badPayloads := []Request{
		func() Request { r := nextReq("test_outbound"); return r }(), // empty tags
		func() Request {
			r := nextReq("test_outbound")
			r.OutboundTags = []string{"direct-a"}
			r.TestURL = "ftp://example.com"
			return r
		}(),
		func() Request {
			r := nextReq("test_outbound")
			r.OutboundTags = []string{"direct-a"}
			r.TimeoutMs = 500
			return r
		}(),
		func() Request {
			r := nextReq("hello")
			r.OutboundTags = []string{"direct-a"}
			return r
		}(),
	}
	for _, bp := range badPayloads {
		resp := roundTrip(t, client, bp)
		if resp.OK || resp.Error != "methodPayloadRejected" {
			t.Fatalf("expected methodPayloadRejected for %+v, got %+v", bp, resp)
		}
	}

	// 2. test_outbound while idle returns sessionNotRunning.
	idleReq := nextReq("test_outbound")
	idleReq.OutboundTags = []string{"direct-a"}
	idleReq.TestURL = srv.URL + "/204"
	idleResp := roundTrip(t, client, idleReq)
	if idleResp.OK || idleResp.Error != "sessionNotRunning" {
		t.Fatalf("expected sessionNotRunning while idle, got %+v", idleResp)
	}

	// 3. Start core with direct + block outbounds.
	cfgBytes, _ := json.Marshal(map[string]any{
		"log": map[string]any{"disabled": true},
		"inbounds": []map[string]any{
			{"type": "socks", "tag": "socks-in", "listen": "127.0.0.1", "listen_port": 0},
		},
		"outbounds": []map[string]any{
			{"type": "direct", "tag": "direct-a"},
			{"type": "block", "tag": "reject-a"},
		},
		"route": map[string]any{"final": "direct-a"},
	})
	startReq := nextReq("start")
	startReq.Configuration = cfgBytes
	startReq.WorkingDir = t.TempDir()
	startResp := roundTrip(t, client, startReq)
	if !startResp.OK {
		t.Fatalf("start failed: %+v", startResp)
	}

	// 4. test_outbound over wire returns ordered OutboundTests and JSON contract fields.
	testReq := nextReq("test_outbound")
	testReq.OutboundTags = []string{"direct-a", "reject-a", "missing"}
	testReq.TestURL = srv.URL + "/204"
	testReq.TimeoutMs = 5000
	testResp := roundTrip(t, client, testReq)
	if !testResp.OK || testResp.Result != "tested" || len(testResp.OutboundTests) != 3 {
		t.Fatalf("unexpected test_outbound response: %+v", testResp)
	}
	if !testResp.OutboundTests[0].Reachable || !testResp.OutboundTests[0].ConnectionReused || testResp.OutboundTests[0].LatencyMs == nil {
		t.Fatalf("expected direct-a reachable with Keep-Alive reuse, got %+v", testResp.OutboundTests[0])
	}
	if testResp.OutboundTests[1].ErrorCode != "rejected" || testResp.OutboundTests[2].ErrorCode != "notFound" {
		t.Fatalf("unexpected block/missing results: %+v", testResp.OutboundTests)
	}

	// 5. Cancel an in-flight test_outbound via wire cancel method.
	slowReq := nextReq("test_outbound")
	slowReq.RequestID = "slow-probe-1"
	slowReq.OutboundTags = []string{"direct-a"}
	slowReq.TestURL = srv.URL + "/slow"
	slowReq.TimeoutMs = 5000
	if err := WriteFrame(client, slowReq); err != nil {
		t.Fatalf("WriteFrame(slowReq) failed: %v", err)
	}
	time.Sleep(40 * time.Millisecond)

	cancelReq := nextReq("cancel")
	cancelReq.RequestID = "cancel-slow-probe-1"
	cancelReq.CancelRequestID = "slow-probe-1"
	if err := WriteFrame(client, cancelReq); err != nil {
		t.Fatalf("WriteFrame(cancelReq) failed: %v", err)
	}

	replies := make(map[string]Response, 2)
	for range 2 {
		var r Response
		if _, err := readUnixFrame(client, &r); err != nil {
			t.Fatalf("readUnixFrame failed: %v", err)
		}
		replies[r.RequestID] = r
	}
	if cr := replies["cancel-slow-probe-1"]; !cr.OK || cr.Result != "cancelled" {
		t.Fatalf("unexpected cancel reply: %+v", cr)
	}
	if sr := replies["slow-probe-1"]; sr.OK || sr.Error != "cancelled" {
		t.Fatalf("expected slow-probe-1 cancelled, got %+v", sr)
	}

	shutResp := roundTrip(t, client, nextReq("shutdown"))
	if !shutResp.OK {
		t.Fatalf("shutdown failed: %+v", shutResp)
	}
	if err := <-done; err != nil {
		t.Fatalf("serve returned error after clean shutdown: %v", err)
	}
}
