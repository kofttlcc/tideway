//go:build darwin && cgo

package session

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"math"
	"net"
	"net/http"
	"net/http/httptrace"
	"net/url"
	"os"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
	"unicode"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/urltest"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/protocol/group"
	M "github.com/sagernet/sing/common/metadata"
	"github.com/sagernet/sing/common/ntp"
	"github.com/sagernet/sing/service"
	"local.tideway/nativeworker/internal/platform"
)

const (
	DefaultConnectivityTestURL   = "http://cp.cloudflare.com/generate_204"
	DefaultConnectivityTimeoutMs = 5000
	MinConnectivityTimeoutMs     = 1000
	MaxConnectivityTimeoutMs     = 30000
	MaxConnectivityTags          = 256
	MaxConnectivityURLLength     = 2048
	ConnectivityConcurrency      = 16
	maxErrorMessageRunes         = 240
)

// ErrInvalidConnectivityInput indicates rejected test_outbound parameters.
var ErrInvalidConnectivityInput = errors.New("invalidConnectivityInput")

// OutboundTestResult captures dual-round HTTP HEAD keep-alive benchmark metrics
// and categorized failure state for a single sing-box outbound tag.
type OutboundTestResult struct {
	Tag              string `json:"tag"`
	Reachable        bool   `json:"reachable"`
	LatencyMs        *int   `json:"latencyMs,omitempty"`
	HandshakeMs      *int   `json:"handshakeMs,omitempty"`
	TCPHandshakeMs   *int   `json:"tcpHandshakeMs,omitempty"`
	TLSHandshakeMs   *int   `json:"tlsHandshakeMs,omitempty"`
	Round1Ms         *int   `json:"round1Ms,omitempty"`
	Round2Ms         *int   `json:"round2Ms,omitempty"`
	HTTPStatus       *int   `json:"httpStatus,omitempty"`
	ConnectionReused bool   `json:"connectionReused"`
	TestURL          string `json:"testURL"`
	TestedAtUnixMs   int64  `json:"testedAtUnixMs"`
	ErrorCode        string `json:"errorCode,omitempty"`
	ErrorMessage     string `json:"errorMessage,omitempty"`
}

// NormalizeConnectivityInput validates and normalizes tags (1..256 non-empty,
// deduplicated preserving input order), testURL, and timeoutMs.
func NormalizeConnectivityInput(tags []string, testURL string, timeoutMs int) ([]string, *url.URL, time.Duration, error) {
	if len(tags) == 0 || len(tags) > MaxConnectivityTags {
		return nil, nil, 0, fmt.Errorf("%w: outboundTags must contain 1..%d entries", ErrInvalidConnectivityInput, MaxConnectivityTags)
	}

	deduped := make([]string, 0, len(tags))
	seen := make(map[string]struct{}, len(tags))
	for _, tag := range tags {
		if tag == "" || strings.TrimSpace(tag) == "" || hasControlRune(tag) {
			return nil, nil, 0, fmt.Errorf("%w: outbound tag must be non-empty and free of control characters", ErrInvalidConnectivityInput)
		}
		if _, exists := seen[tag]; exists {
			continue
		}
		seen[tag] = struct{}{}
		deduped = append(deduped, tag)
	}

	if testURL == "" {
		testURL = DefaultConnectivityTestURL
	}
	if len(testURL) > MaxConnectivityURLLength {
		return nil, nil, 0, fmt.Errorf("%w: testURL exceeds %d bytes", ErrInvalidConnectivityInput, MaxConnectivityURLLength)
	}
	if hasControlRune(testURL) || strings.ContainsAny(testURL, " \t\r\n") {
		return nil, nil, 0, fmt.Errorf("%w: testURL contains whitespace or control characters", ErrInvalidConnectivityInput)
	}

	parsed, err := url.Parse(testURL)
	if err != nil || parsed == nil {
		return nil, nil, 0, fmt.Errorf("%w: invalid testURL", ErrInvalidConnectivityInput)
	}
	scheme := strings.ToLower(parsed.Scheme)
	if scheme != "http" && scheme != "https" {
		return nil, nil, 0, fmt.Errorf("%w: testURL scheme must be http or https", ErrInvalidConnectivityInput)
	}
	if parsed.Opaque != "" || parsed.User != nil || parsed.Hostname() == "" {
		return nil, nil, 0, fmt.Errorf("%w: testURL must include host and omit userinfo", ErrInvalidConnectivityInput)
	}
	if portStr := parsed.Port(); portStr != "" {
		portNum, convErr := strconv.Atoi(portStr)
		if convErr != nil || portNum < 1 || portNum > 65535 {
			return nil, nil, 0, fmt.Errorf("%w: testURL port out of range", ErrInvalidConnectivityInput)
		}
	}

	if timeoutMs == 0 {
		timeoutMs = DefaultConnectivityTimeoutMs
	}
	if timeoutMs < MinConnectivityTimeoutMs || timeoutMs > MaxConnectivityTimeoutMs {
		return nil, nil, 0, fmt.Errorf("%w: timeoutMs must be within %d..%d", ErrInvalidConnectivityInput, MinConnectivityTimeoutMs, MaxConnectivityTimeoutMs)
	}

	return deduped, parsed, time.Duration(timeoutMs) * time.Millisecond, nil
}

// TestOutbounds probes the given outbound tags concurrently (up to 16 workers)
// using a dual-round HTTP HEAD keep-alive benchmark without acquiring
// Engine.op. It aborts immediately if ctx is canceled or the active core stops.
func (e *Engine) TestOutbounds(ctx context.Context, tags []string, testURL string, timeoutMs int) ([]OutboundTestResult, error) {
	dedupTags, parsedURL, timeout, err := NormalizeConnectivityInput(tags, testURL, timeoutMs)
	if err != nil {
		return nil, err
	}
	if ctx == nil {
		ctx = context.Background()
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}

	e.mu.Lock()
	run := e.active
	state := e.state
	e.mu.Unlock()
	if run == nil || run.core == nil || state != StateRunning {
		return nil, fmt.Errorf("%w: core session is not running", platform.ErrClosed)
	}

	batchCtx, batchCancel := context.WithCancel(ctx)
	defer batchCancel()

	var stopReason atomic.Value
	probeDone := make(chan struct{})
	watcherDone := make(chan struct{})
	go func() {
		defer close(watcherDone)
		select {
		case <-probeDone:
			return
		case <-run.stopping:
			stopReason.Store(fmt.Errorf("%w: core stopping during connectivity test", platform.ErrClosed))
			batchCancel()
		case <-run.done:
			stopReason.Store(fmt.Errorf("%w: core stopped during connectivity test", platform.ErrClosed))
			batchCancel()
		case <-ctx.Done():
			batchCancel()
		}
	}()

	rawURL := parsedURL.String()
	results := make([]OutboundTestResult, len(dedupTags))
	workerCount := min(ConnectivityConcurrency, len(dedupTags))
	var nextIdx atomic.Int64
	var wg sync.WaitGroup
	wg.Add(workerCount)
	for range workerCount {
		go func() {
			defer wg.Done()
			for {
				if batchCtx.Err() != nil {
					return
				}
				idx := int(nextIdx.Add(1) - 1)
				if idx >= len(dedupTags) {
					return
				}
				results[idx] = probeSingleOutbound(batchCtx, run, dedupTags[idx], parsedURL, rawURL, timeout)
			}
		}()
	}
	wg.Wait()
	close(probeDone)
	<-watcherDone

	if reason, ok := stopReason.Load().(error); ok && reason != nil {
		return nil, reason
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	return results, nil
}

type round1TraceState struct {
	mu             sync.Mutex
	connectStart   time.Time
	connectStarted bool
	connectErr     error
	tcpHandshakeMs *int
	tlsStart       time.Time
	tlsStarted     bool
	tlsErr         error
	tlsHandshakeMs *int
}

func (s *round1TraceState) trace() *httptrace.ClientTrace {
	return &httptrace.ClientTrace{
		ConnectStart: func(network, addr string) {
			s.mu.Lock()
			s.connectStarted = true
			s.connectStart = time.Now()
			s.mu.Unlock()
		},
		ConnectDone: func(network, addr string, err error) {
			s.mu.Lock()
			s.connectErr = err
			if s.connectStarted && err == nil && s.tcpHandshakeMs == nil {
				ms := int(time.Since(s.connectStart).Milliseconds())
				s.tcpHandshakeMs = &ms
			}
			s.mu.Unlock()
		},
		TLSHandshakeStart: func() {
			s.mu.Lock()
			s.tlsStarted = true
			s.tlsStart = time.Now()
			s.mu.Unlock()
		},
		TLSHandshakeDone: func(_ tls.ConnectionState, err error) {
			s.mu.Lock()
			s.tlsErr = err
			if s.tlsStarted && err == nil && s.tlsHandshakeMs == nil {
				ms := int(time.Since(s.tlsStart).Milliseconds())
				s.tlsHandshakeMs = &ms
			}
			s.mu.Unlock()
		},
	}
}

func (s *round1TraceState) snapshot() (tcpMs *int, tlsMs *int, connectErr error, tlsStarted bool, tlsErr error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.tcpHandshakeMs, s.tlsHandshakeMs, s.connectErr, s.tlsStarted, s.tlsErr
}

func probeSingleOutbound(
	batchCtx context.Context,
	run *activeRun,
	tag string,
	parsedURL *url.URL,
	rawURL string,
	timeout time.Duration,
) OutboundTestResult {
	outboundMgr := run.core.Outbound()
	out, ok := outboundMgr.Outbound(tag)
	if !ok || out == nil {
		errMsg := sanitizeErrorText("outbound not found: " + tag)
		logConnectivityProbeFailure(run, tag, "unknown", "notFound", errMsg)
		return OutboundTestResult{
			Tag:            tag,
			Reachable:      false,
			TestURL:        rawURL,
			TestedAtUnixMs: time.Now().UnixMilli(),
			ErrorCode:      "notFound",
			ErrorMessage:   errMsg,
		}
	}

	outType := strings.ToLower(strings.TrimSpace(out.Type()))
	if isRejectPolicyOutbound(outboundMgr, out, outType) {
		const errMsg = "outbound is a block/reject policy"
		logConnectivityProbeFailure(run, tag, outType, "rejected", errMsg)
		return OutboundTestResult{
			Tag:            tag,
			Reachable:      false,
			TestURL:        rawURL,
			TestedAtUnixMs: time.Now().UnixMilli(),
			ErrorCode:      "rejected",
			ErrorMessage:   errMsg,
		}
	}

	targetHost, targetPort := targetHostPort(parsedURL)
	destAddr := net.JoinHostPort(targetHost, targetPort)

	nodeCtx, nodeCancel := context.WithTimeout(batchCtx, timeout)
	defer nodeCancel()

	// Strip httptrace from outDialCtx so sing-box's internal net.Dialer does not
	// double-fire ConnectStart/ConnectDone during parallel IPv4/IPv6 dials, while
	// preserving the core service registry (CertificateStore, NTP, etc.).
	baseDialCtx := nodeCtx
	var tlsCfg *tls.Config
	if run.ctx != nil {
		if reg := service.RegistryFromContext(run.ctx); reg != nil {
			baseDialCtx = service.ContextWithRegistry(baseDialCtx, reg)
		}
		tlsCfg = &tls.Config{
			Time:    ntp.TimeFuncFromContext(run.ctx),
			RootCAs: adapter.RootPoolFromContext(run.ctx),
		}
	}

	var stopsMu sync.Mutex
	var afterStops []func() bool
	defer func() {
		stopsMu.Lock()
		stops := afterStops
		afterStops = nil
		stopsMu.Unlock()
		for _, stop := range stops {
			stop()
		}
	}()

	transport := &http.Transport{
		DialContext: func(dialCtx context.Context, network, addr string) (net.Conn, error) {
			trace := httptrace.ContextClientTrace(dialCtx)
			if trace != nil && trace.ConnectStart != nil {
				trace.ConnectStart("tcp", destAddr)
			}
			outDialCtx, cancelOut := context.WithCancel(baseDialCtx)
			stop := context.AfterFunc(dialCtx, cancelOut)
			stopsMu.Lock()
			afterStops = append(afterStops, stop)
			stopsMu.Unlock()

			conn, dialErr := out.DialContext(outDialCtx, "tcp", M.ParseSocksaddrHostPortStr(targetHost, targetPort))
			if trace != nil && trace.ConnectDone != nil {
				trace.ConnectDone("tcp", destAddr, dialErr)
			}
			if dialErr != nil {
				cancelOut()
				return nil, dialErr
			}
			return conn, nil
		},
		TLSClientConfig:     tlsCfg,
		DisableKeepAlives:   false,
		MaxIdleConns:        2,
		MaxIdleConnsPerHost: 1,
		ForceAttemptHTTP2:   true,
	}
	defer transport.CloseIdleConnections()

	client := &http.Client{
		Transport: transport,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}

	// Round 1: cold connection (TCP/proxy dial + optional TLS + HTTP HEAD).
	var r1Trace round1TraceState
	req1, err := http.NewRequestWithContext(httptrace.WithClientTrace(baseDialCtx, r1Trace.trace()), http.MethodHead, rawURL, nil)
	if err != nil {
		logConnectivityProbeFailure(run, tag, outType, "http", sanitizeConnectivityLogError(err))
		return OutboundTestResult{
			Tag:            tag,
			Reachable:      false,
			TestURL:        rawURL,
			TestedAtUnixMs: time.Now().UnixMilli(),
			ErrorCode:      "http",
			ErrorMessage:   sanitizeErrorText(err.Error()),
		}
	}

	r1Start := time.Now()
	resp1, err1 := client.Do(req1)
	if err1 != nil {
		tcpMs, _, connectErr, tlsStarted, tlsErr := r1Trace.snapshot()
		if connectErr != nil {
			tcpMs = nil
		}
		errCode := classifyConnectivityError(err1, connectErr, tlsStarted, tlsErr, outType, nodeCtx, batchCtx)
		logConnectivityProbeFailure(run, tag, outType, errCode, sanitizeConnectivityLogError(err1))
		return OutboundTestResult{
			Tag:            tag,
			Reachable:      false,
			TCPHandshakeMs: tcpMs,
			TestURL:        rawURL,
			TestedAtUnixMs: time.Now().UnixMilli(),
			ErrorCode:      errCode,
			ErrorMessage:   sanitizeErrorText(err1.Error()),
		}
	}
	_, _ = io.Copy(io.Discard, resp1.Body)
	_ = resp1.Body.Close()

	r1Ms := int(time.Since(r1Start).Milliseconds())
	handshakeMs := r1Ms
	httpStatus := resp1.StatusCode
	tcpMs, tlsMs, _, _, _ := r1Trace.snapshot()

	// Round 2: warm Keep-Alive HEAD RTT on the same client.
	var r2Mu sync.Mutex
	r2Reused := false
	trace2 := &httptrace.ClientTrace{
		GotConn: func(info httptrace.GotConnInfo) {
			r2Mu.Lock()
			r2Reused = info.Reused
			r2Mu.Unlock()
		},
	}

	var round2MsPtr *int
	reused := false
	req2, err2 := http.NewRequestWithContext(httptrace.WithClientTrace(baseDialCtx, trace2), http.MethodHead, rawURL, nil)
	if err2 == nil {
		r2Start := time.Now()
		var resp2 *http.Response
		resp2, err2 = client.Do(req2)
		if err2 == nil {
			_, _ = io.Copy(io.Discard, resp2.Body)
			_ = resp2.Body.Close()
			r2Ms := int(time.Since(r2Start).Milliseconds())
			round2MsPtr = &r2Ms
			r2Mu.Lock()
			reused = r2Reused
			r2Mu.Unlock()
		}
	}
	if err2 != nil {
		errCode2 := classifyConnectivityError(err2, nil, false, nil, outType, nodeCtx, batchCtx)
		logConnectivityProbeFailure(run, tag, outType, errCode2, "round2: "+sanitizeConnectivityLogError(err2))
	}

	var latencyVal int
	connectionReused := false
	if err2 == nil && reused && round2MsPtr != nil {
		connectionReused = true
		latencyVal = max(1, *round2MsPtr)
	} else {
		latencyVal = max(1, r1Ms)
	}

	testedAt := time.Now().UnixMilli()
	if run.ctx != nil {
		if _, isGroup := out.(adapter.OutboundGroup); !isGroup {
			if history := service.PtrFromContext[urltest.HistoryStorage](run.ctx); history != nil {
				delay := uint16(min(latencyVal, int(math.MaxUint16)))
				history.StoreURLTestHistory(tag, &adapter.URLTestHistory{
					Time:  time.UnixMilli(testedAt),
					Delay: delay,
				})
			}
		}
	}

	return OutboundTestResult{
		Tag:              tag,
		Reachable:        true,
		LatencyMs:        &latencyVal,
		HandshakeMs:      &handshakeMs,
		TCPHandshakeMs:   tcpMs,
		TLSHandshakeMs:   tlsMs,
		Round1Ms:         &r1Ms,
		Round2Ms:         round2MsPtr,
		HTTPStatus:       &httpStatus,
		ConnectionReused: connectionReused,
		TestURL:          rawURL,
		TestedAtUnixMs:   testedAt,
	}
}

func isRejectPolicyOutbound(mgr adapter.OutboundManager, out adapter.Outbound, outType string) bool {
	if outType == C.TypeBlock || outType == "reject" {
		return true
	}
	if _, isGroup := out.(adapter.OutboundGroup); isGroup && mgr != nil {
		realTag := group.RealTag(mgr, out)
		if realOut, ok := mgr.Outbound(realTag); ok && realOut != nil {
			realType := strings.ToLower(strings.TrimSpace(realOut.Type()))
			if realType == C.TypeBlock || realType == "reject" {
				return true
			}
		}
	}
	return false
}

func targetHostPort(parsed *url.URL) (string, string) {
	host := parsed.Hostname()
	port := parsed.Port()
	if port == "" {
		if strings.EqualFold(parsed.Scheme, "https") {
			port = "443"
		} else {
			port = "80"
		}
	}
	return host, port
}

func classifyConnectivityError(
	err error,
	connectErr error,
	tlsStarted bool,
	tlsErr error,
	outType string,
	nodeCtx context.Context,
	batchCtx context.Context,
) string {
	msg := err.Error()

	// Distinguish per-node timeout from batch cancellation first.
	if errors.Is(err, context.DeadlineExceeded) ||
		errors.Is(err, os.ErrDeadlineExceeded) ||
		(nodeCtx.Err() == context.DeadlineExceeded && batchCtx.Err() == nil) ||
		isNetTimeoutError(err) ||
		containsAnyFold(msg, "i/o timeout", "timed out", "deadline exceeded") {
		return "timeout"
	}
	if errors.Is(err, context.Canceled) || batchCtx.Err() != nil {
		return "cancelled"
	}
	if errors.Is(err, syscall.EPERM) && outType == C.TypeBlock {
		return "rejected"
	}
	if isDNSError(err, msg) {
		return "dns"
	}
	if errors.Is(err, syscall.ECONNREFUSED) || containsAnyFold(msg, "connection refused") {
		return "refused"
	}
	if isTLSError(err, tlsStarted, tlsErr, msg) {
		return "tls"
	}
	if outType != C.TypeDirect && connectErr != nil {
		return "proxy"
	}
	if isEOFError(err, msg) {
		return "eof"
	}
	if outType != C.TypeDirect && containsAnyFold(msg, "proxy", "socks", "authentication", "407", "handshake") {
		return "proxy"
	}
	return "http"
}

func isNetTimeoutError(err error) bool {
	var netErr net.Error
	return errors.As(err, &netErr) && netErr.Timeout()
}

func isDNSError(err error, msg string) bool {
	var dnsErr *net.DNSError
	if errors.As(err, &dnsErr) {
		return true
	}
	return containsAnyFold(msg, "no such host", "server misbehaving", "nodename nor servname")
}

func isTLSError(err error, tlsStarted bool, tlsErr error, msg string) bool {
	var (
		recErr     tls.RecordHeaderError
		certVerErr *tls.CertificateVerificationError
		echErr     *tls.ECHRejectionError
		alertErr   tls.AlertError
		invCert    x509.CertificateInvalidError
		unkAuth    x509.UnknownAuthorityError
		hostErr    x509.HostnameError
		sysRoots   x509.SystemRootsError
	)
	if errors.As(err, &recErr) ||
		errors.As(err, &certVerErr) ||
		errors.As(err, &echErr) ||
		errors.As(err, &alertErr) ||
		errors.As(err, &invCert) ||
		errors.As(err, &unkAuth) ||
		errors.As(err, &hostErr) ||
		errors.As(err, &sysRoots) {
		return true
	}
	if containsAnyFold(msg, "tls:", "x509:", "certificate", "handshake failure") {
		return true
	}
	if tlsStarted && tlsErr != nil && !isEOFError(tlsErr, tlsErr.Error()) {
		return true
	}
	return false
}

func isEOFError(err error, msg string) bool {
	if errors.Is(err, io.EOF) ||
		errors.Is(err, io.ErrUnexpectedEOF) ||
		errors.Is(err, syscall.ECONNRESET) ||
		errors.Is(err, syscall.EPIPE) ||
		errors.Is(err, net.ErrClosed) {
		return true
	}
	return containsAnyFold(msg, "eof", "connection reset by peer", "broken pipe", "closed network connection")
}

func hasControlRune(s string) bool {
	for _, r := range s {
		if r < 0x20 || r == 0x7f || unicode.IsControl(r) {
			return true
		}
	}
	return false
}

func containsAnyFold(haystack string, needles ...string) bool {
	lower := strings.ToLower(haystack)
	for _, needle := range needles {
		if strings.Contains(lower, needle) {
			return true
		}
	}
	return false
}

func sanitizeErrorText(raw string) string {
	var b strings.Builder
	b.Grow(len(raw))
	for _, r := range raw {
		if r < 0x20 || r == 0x7f || unicode.IsControl(r) {
			b.WriteByte(' ')
		} else {
			b.WriteRune(r)
		}
	}
	cleaned := strings.Join(strings.Fields(b.String()), " ")
	runes := []rune(cleaned)
	if len(runes) > maxErrorMessageRunes {
		return string(runes[:maxErrorMessageRunes-3]) + "..."
	}
	return cleaned
}

func logConnectivityProbeFailure(run *activeRun, tag, outType, code, errText string) {
	if run == nil || run.core == nil {
		return
	}
	logFactory := run.core.LogFactory()
	if logFactory == nil {
		return
	}
	if outType == "" {
		outType = "unknown"
	}
	logFactory.NewLogger("connectivity").Warn(fmt.Sprintf(
		"connectivity probe failed: tag=%s type=%s code=%s err=%s",
		sanitizeErrorText(tag),
		sanitizeErrorText(outType),
		sanitizeErrorText(code),
		sanitizeErrorText(errText),
	))
}

func sanitizeConnectivityLogError(err error) string {
	if err == nil {
		return ""
	}
	var urlErr *url.Error
	if errors.As(err, &urlErr) && urlErr.Err != nil {
		return sanitizeErrorText(stripURLSensitiveParts(urlErr.Err.Error()))
	}
	return sanitizeErrorText(stripURLSensitiveParts(err.Error()))
}

func stripURLSensitiveParts(s string) string {
	lower := strings.ToLower(s)
	if !strings.Contains(lower, "http://") && !strings.Contains(lower, "https://") {
		return s
	}
	var b strings.Builder
	b.Grow(len(s))
	i := 0
	for i < len(s) {
		remLower := lower[i:]
		idxHTTP := strings.Index(remLower, "http://")
		idxHTTPS := strings.Index(remLower, "https://")
		next := -1
		if idxHTTP >= 0 && (idxHTTPS < 0 || idxHTTP < idxHTTPS) {
			next = idxHTTP
		} else if idxHTTPS >= 0 {
			next = idxHTTPS
		}
		if next < 0 {
			b.WriteString(s[i:])
			break
		}
		b.WriteString(s[i : i+next])
		urlStart := i + next
		urlEnd := urlStart
		for urlEnd < len(s) {
			ch := s[urlEnd]
			if ch <= ' ' || ch == '"' || ch == '\'' || ch == ')' || ch == ']' || ch == '>' || ch == ',' {
				break
			}
			urlEnd++
		}
		rawToken := s[urlStart:urlEnd]
		if parsed, err := url.Parse(rawToken); err == nil && parsed.Host != "" {
			parsed.User = nil
			parsed.RawQuery = ""
			parsed.Fragment = ""
			b.WriteString(parsed.String())
		} else {
			if q := strings.IndexAny(rawToken, "?#"); q >= 0 {
				rawToken = rawToken[:q]
			}
			b.WriteString(rawToken)
		}
		i = urlEnd
	}
	return b.String()
}
