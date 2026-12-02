//go:build darwin && cgo

package wire

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net"
	"os"
	"sync"
	"time"

	C "github.com/sagernet/sing-box/constant"
	"golang.org/x/sys/unix"
	"local.tideway/nativeworker/internal/parent"
	"local.tideway/nativeworker/internal/platform"
	"local.tideway/nativeworker/internal/session"
)

const (
	MaxFrame               = 8 * 1024 * 1024
	OperationLimit         = 8
	DefaultTimeout         = 30 * time.Second
	MaxTestOutboundTimeout = 120 * time.Second
)

var (
	ErrInFlight = errors.New("inFlightCapacityExceeded")
	ErrPeer     = errors.New("channelPeerRejected")
)

type Request struct {
	Version          int      `json:"version"`
	Sequence         uint64   `json:"sequence"`
	RequestID        string   `json:"requestID,omitempty"`
	Method           string   `json:"method"`
	DeadlineUnixNano int64    `json:"deadlineUnixNano,omitempty"`
	Configuration    []byte   `json:"configuration,omitempty"`
	WorkingDir       string   `json:"workingDir,omitempty"`
	HasTunFD         bool     `json:"hasTunFD,omitempty"`
	Group            string   `json:"group,omitempty"`
	Member           string   `json:"member,omitempty"`
	CancelRequestID  string   `json:"cancelRequestID,omitempty"`
	OutboundTags     []string `json:"outboundTags,omitempty"`
	TestURL          string   `json:"testURL,omitempty"`
	TimeoutMs        int      `json:"timeoutMs,omitempty"`
}

type ProtocolReceipt struct {
	LastSequence  uint64 `json:"lastSequence"`
	InFlight      int    `json:"inFlight"`
	InFlightLimit int    `json:"inFlightLimit"`
	Accepted      uint64 `json:"accepted"`
	Rejected      uint64 `json:"rejected"`
	Overflow      uint64 `json:"overflow"`
}

type Response struct {
	Version              int                          `json:"version"`
	Sequence             uint64                       `json:"sequence"`
	RequestID            string                       `json:"requestID"`
	OK                   bool                         `json:"ok"`
	Error                string                       `json:"error,omitempty"`
	ErrorDetail          string                       `json:"errorDetail,omitempty"`
	Result               string                       `json:"result,omitempty"`
	SourceDigest         string                       `json:"sourceDigest,omitempty"`
	WorkerPID            int                          `json:"workerPID"`
	WorkerSHA256         string                       `json:"workerSHA256,omitempty"`
	CoreVersion          string                       `json:"coreVersion"`
	CoreCommit           string                       `json:"coreCommit"`
	SourceMetadata       platform.SourceMetadata      `json:"sourceMetadata"`
	SourceMetadataDigest string                       `json:"sourceMetadataDigest"`
	ParentTrustMode      string                       `json:"parentTrustMode,omitempty"`
	Protocol             ProtocolReceipt              `json:"protocol"`
	Status               session.Status               `json:"status"`
	Observation          *platform.DarwinObservation  `json:"observation,omitempty"`
	OutboundTests        []session.OutboundTestResult `json:"outboundTests,omitempty"`
}

func InheritedChannel() (*net.UnixConn, error) {
	return InheritedChannelFD(3)
}

func InheritedChannelFD(fd int) (*net.UnixConn, error) {
	if fd < 0 {
		return nil, platform.ErrUnknown
	}
	var st unix.Stat_t
	if err := unix.Fstat(fd, &st); err != nil {
		return nil, err
	}
	if st.Mode&unix.S_IFMT != unix.S_IFSOCK {
		return nil, platform.ErrUnknown
	}
	cred, err := unix.GetsockoptXucred(fd, unix.SOL_LOCAL, unix.LOCAL_PEERCRED)
	if err != nil || cred.Uid != uint32(os.Geteuid()) {
		return nil, ErrPeer
	}
	f := os.NewFile(uintptr(fd), "control-channel")
	if f == nil {
		return nil, platform.ErrUnknown
	}
	c, err := net.FileConn(f)
	closeErr := f.Close()
	if err != nil {
		return nil, err
	}
	if closeErr != nil {
		_ = c.Close()
		return nil, closeErr
	}
	uc, ok := c.(*net.UnixConn)
	if !ok {
		_ = c.Close()
		return nil, errors.New("parentChannelMustBeUnixSocket")
	}
	return uc, nil
}

func WorkerSHA256() (string, error) {
	exe, err := os.Executable()
	if err != nil {
		return "", err
	}
	f, err := os.Open(exe)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	buf := make([]byte, 64*1024)
	if _, err := io.CopyBuffer(h, f, buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

func closeFDs(fds []int) {
	for _, fd := range fds {
		if fd >= 0 {
			_ = unix.Close(fd)
		}
	}
}

func readUnixExact(conn *net.UnixConn, buf []byte, fds *[]int) error {
	oob := make([]byte, unix.CmsgSpace(8*4))
	off := 0
	for off < len(buf) {
		n, oobn, flags, _, err := conn.ReadMsgUnix(buf[off:], oob)
		if oobn > 0 {
			msgs, parseErr := unix.ParseSocketControlMessage(oob[:oobn])
			if parseErr != nil {
				return parseErr
			}
			for _, msg := range msgs {
				gotFDs, fdErr := unix.ParseUnixRights(&msg)
				if fdErr != nil {
					return fdErr
				}
				for _, fd := range gotFDs {
					unix.CloseOnExec(fd)
				}
				*fds = append(*fds, gotFDs...)
			}
		}
		if flags&unix.MSG_CTRUNC != 0 {
			return errors.New("controlMessageTruncated")
		}
		if n > 0 {
			off += n
		}
		if err != nil {
			return err
		}
		if n == 0 {
			return io.EOF
		}
	}
	return nil
}

func readUnixFrame(conn *net.UnixConn, v any) ([]int, error) {
	var hdr [4]byte
	var fds []int
	if err := readUnixExact(conn, hdr[:], &fds); err != nil {
		closeFDs(fds)
		return nil, err
	}
	size := binary.BigEndian.Uint32(hdr[:])
	if size == 0 || size > MaxFrame {
		closeFDs(fds)
		return nil, errors.New("frameSizeRejected")
	}
	body := make([]byte, size)
	if err := readUnixExact(conn, body, &fds); err != nil {
		closeFDs(fds)
		return nil, err
	}
	dec := json.NewDecoder(bytes.NewReader(body))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		closeFDs(fds)
		return nil, errors.New("protocolPayloadRejected")
	}
	if err := dec.Decode(&struct{}{}); err != io.EOF {
		closeFDs(fds)
		return nil, errors.New("trailingPayloadRejected")
	}
	return fds, nil
}

func WriteFrame(w io.Writer, v any) error {
	b, err := json.Marshal(v)
	if err != nil {
		return err
	}
	if len(b) == 0 || len(b) > MaxFrame {
		return errors.New("frameSizeRejected")
	}
	var hdr [4]byte
	binary.BigEndian.PutUint32(hdr[:], uint32(len(b)))
	frame := make([]byte, 4+len(b))
	copy(frame[:4], hdr[:])
	copy(frame[4:], b)
	_, err = w.Write(frame)
	return err
}

func errorCode(err error) string {
	switch {
	case err == nil:
		return ""
	case errors.Is(err, session.ErrInvalidConfig):
		return "configurationRejected"
	case errors.Is(err, session.ErrInvalidConnectivityInput):
		return "methodPayloadRejected"
	case errors.Is(err, session.ErrBusy):
		return "sessionAlreadyOwnsCore"
	case errors.Is(err, session.ErrDirty):
		return "cleanupOutcomeUnknown"
	case errors.Is(err, session.ErrSelectorMissing):
		return "selectorMissing"
	case errors.Is(err, session.ErrPrincipalUnauthorized):
		return "ownerPrincipalUnauthorized"
	case errors.Is(err, ErrInFlight):
		return "inFlightCapacityExceeded"
	case errors.Is(err, platform.ErrClosed):
		return "sessionNotRunning"
	case errors.Is(err, platform.ErrPermission):
		return "permissionRequiredNoPromptPerformed"
	case errors.Is(err, platform.ErrUnsupported):
		return "DarwinCapabilityUnsupported"
	case errors.Is(err, platform.ErrUnavailable):
		return "platformProducerUnavailable"
	case errors.Is(err, platform.ErrUnknown):
		return "unknownResourceOrOperation"
	case errors.Is(err, context.DeadlineExceeded):
		return "deadline"
	case errors.Is(err, context.Canceled):
		return "cancelled"
	default:
		return "operationFailed"
	}
}

func validatePayload(req Request) error {
	if len(req.RequestID) > 128 || len(req.WorkingDir) > 4096 || len(req.Group) > 256 || len(req.Member) > 256 || len(req.CancelRequestID) > 128 {
		return errors.New("methodPayloadRejected")
	}
	hasConnectivityFields := len(req.OutboundTags) > 0 || req.TestURL != "" || req.TimeoutMs != 0
	switch req.Method {
	case "hello", "status", "observe", "stop", "shutdown":
		if len(req.Configuration) > 0 || req.WorkingDir != "" || req.HasTunFD || req.Group != "" || req.Member != "" || req.CancelRequestID != "" || hasConnectivityFields {
			return errors.New("methodPayloadRejected")
		}
	case "check":
		if len(req.Configuration) == 0 || req.HasTunFD || req.Group != "" || req.Member != "" || req.CancelRequestID != "" || hasConnectivityFields {
			return errors.New("methodPayloadRejected")
		}
	case "start", "reload":
		if len(req.Configuration) == 0 || req.Group != "" || req.Member != "" || req.CancelRequestID != "" || hasConnectivityFields {
			return errors.New("methodPayloadRejected")
		}
	case "select":
		if req.Group == "" || len(req.Configuration) > 0 || req.WorkingDir != "" || req.HasTunFD || req.CancelRequestID != "" || hasConnectivityFields {
			return errors.New("methodPayloadRejected")
		}
	case "cancel":
		if req.CancelRequestID == "" || len(req.Configuration) > 0 || req.WorkingDir != "" || req.HasTunFD || req.Group != "" || req.Member != "" || hasConnectivityFields {
			return errors.New("methodPayloadRejected")
		}
	case "test_outbound":
		if len(req.Configuration) > 0 || req.WorkingDir != "" || req.HasTunFD || req.Group != "" || req.Member != "" || req.CancelRequestID != "" {
			return errors.New("methodPayloadRejected")
		}
		if _, _, _, err := session.NormalizeConnectivityInput(req.OutboundTags, req.TestURL, req.TimeoutMs); err != nil {
			return errors.New("methodPayloadRejected")
		}
	default:
		return errors.New("methodPayloadRejected")
	}
	return nil
}

type operation struct {
	cancel context.CancelFunc
}

type Server struct {
	engine      *session.Engine
	conn        *net.UnixConn
	parentProof *parent.Proof
	workerSHA   string

	mu           sync.Mutex
	writing      sync.Mutex
	ops          map[string]operation
	lastSequence uint64
	accepted     uint64
	rejected     uint64
	overflow     uint64
	stopping     bool
	wg           sync.WaitGroup
}

func Serve(conn *net.UnixConn) error {
	if conn == nil {
		return errors.New("nilControlChannel")
	}
	proof, err := parent.CaptureChannel(conn)
	if err != nil {
		_ = conn.Close()
		return err
	}
	return serve(conn, &proof)
}

func serve(conn *net.UnixConn, proof *parent.Proof) (serveErr error) {
	sha, _ := WorkerSHA256()
	s := &Server{
		engine:      session.New(proof),
		conn:        conn,
		parentProof: proof,
		workerSHA:   sha,
		ops:         make(map[string]operation),
	}

	defer func() {
		s.mu.Lock()
		s.stopping = true
		for _, op := range s.ops {
			op.cancel()
		}
		s.mu.Unlock()
		s.wg.Wait()
		_, stopErr := s.engine.Stop(context.Background())
		closeErr := conn.Close()
		serveErr = errors.Join(serveErr, stopErr, closeErr)
	}()

	for {
		var req Request
		fds, err := readUnixFrame(conn, &req)
		if err != nil {
			if errors.Is(err, io.EOF) {
				return nil
			}
			return err
		}

		if req.RequestID == "" {
			req.RequestID = fmt.Sprintf("seq-%d", req.Sequence)
		}

		rejectCode, tunOwner := s.admit(req, fds)
		if rejectCode != "" {
			_ = s.respond(req, false, rejectCode, "", "", "", nil)
			continue
		}

		if s.parentProof != nil {
			switch req.Method {
			case "start", "reload", "stop", "shutdown":
				if err := revalidateParent(*s.parentProof, conn); err != nil {
					if tunOwner != nil {
						_ = tunOwner.CloseDescriptor()
					}
					_ = s.respond(req, false, "parentTrustRevalidationFailed", err.Error(), "", "", nil)
					return err
				}
			}
		}

		opCtx, opCancel := requestContext(req)

		switch req.Method {
		case "cancel":
			opCancel()
			found := s.cancelRequest(req.CancelRequestID)
			res := "notFound"
			if found {
				res = "cancelled"
			}
			if err := s.respond(req, true, "", "", res, "", nil); err != nil {
				return err
			}

		case "shutdown":
			s.mu.Lock()
			s.stopping = true
			for _, op := range s.ops {
				op.cancel()
			}
			s.mu.Unlock()
			s.wg.Wait()

			receipt, stopErr := s.engine.Stop(opCtx)
			opCancel()
			if stopErr != nil {
				_ = s.respond(req, false, errorCode(stopErr), stopErr.Error(), "shutdownDirty", "", nil)
				return stopErr
			}
			if !receipt.Confirmed {
				err := session.ErrDirty
				_ = s.respond(req, false, errorCode(err), err.Error(), "shutdownUnconfirmed", "", nil)
				return err
			}
			return s.respond(req, true, "", "", "shutdown", "", nil)

		case "stop":
			// Never blocked by regular OperationLimit slots.
			s.wg.Add(1)
			go func(r Request, ctx context.Context, cancel context.CancelFunc) {
				defer s.wg.Done()
				defer cancel()
				receipt, err := s.engine.Stop(ctx)
				if err != nil {
					_ = s.respond(r, false, errorCode(err), err.Error(), "", "", nil)
					return
				}
				res := "stopped"
				if !receipt.Confirmed {
					res = "unconfirmed"
				}
				_ = s.respond(r, receipt.Confirmed, "", "", res, "", nil)
			}(req, opCtx, opCancel)

		default:
			if err := s.reserve(req.RequestID, opCancel); err != nil {
				opCancel()
				if tunOwner != nil {
					_ = tunOwner.CloseDescriptor()
				}
				_ = s.respond(req, false, errorCode(err), err.Error(), "", "", nil)
				continue
			}
			s.wg.Add(1)
			go func(r Request, ctx context.Context, cancel context.CancelFunc, owner *platform.OwnedTUNFD) {
				defer s.wg.Done()
				defer cancel()
				defer s.release(r.RequestID)
				s.execute(r, ctx, owner)
			}(req, opCtx, opCancel, tunOwner)
		}
	}
}

func requestContext(req Request) (context.Context, context.CancelFunc) {
	if req.DeadlineUnixNano > 0 {
		return context.WithDeadline(context.Background(), time.Unix(0, req.DeadlineUnixNano))
	}
	if req.Method == "test_outbound" {
		return context.WithTimeout(context.Background(), testOutboundDeadlineDuration(req))
	}
	return context.WithTimeout(context.Background(), DefaultTimeout)
}

func testOutboundDeadlineDuration(req Request) time.Duration {
	timeoutMs := req.TimeoutMs
	if timeoutMs <= 0 {
		timeoutMs = session.DefaultConnectivityTimeoutMs
	}
	tagCount := len(req.OutboundTags)
	if tags, _, _, err := session.NormalizeConnectivityInput(req.OutboundTags, req.TestURL, req.TimeoutMs); err == nil && len(tags) > 0 {
		tagCount = len(tags)
	}
	if tagCount <= 0 {
		tagCount = 1
	}
	batches := (tagCount + session.ConnectivityConcurrency - 1) / session.ConnectivityConcurrency
	batchTimeout := time.Duration(batches) * time.Duration(timeoutMs) * time.Millisecond
	desired := max(DefaultTimeout, batchTimeout+10*time.Second)
	return min(MaxTestOutboundTimeout, desired)
}

func (s *Server) admit(req Request, fds []int) (string, *platform.OwnedTUNFD) {
	s.mu.Lock()
	defer s.mu.Unlock()

	if req.Version != platform.ContractVersion {
		closeFDs(fds)
		s.rejected++
		return "protocolVersionRejected", nil
	}
	if req.Sequence == 0 || req.Sequence <= s.lastSequence || s.lastSequence == math.MaxUint64 || req.Sequence != s.lastSequence+1 {
		closeFDs(fds)
		s.rejected++
		return "sequenceRejected", nil
	}
	s.lastSequence = req.Sequence

	if err := validatePayload(req); err != nil {
		closeFDs(fds)
		s.rejected++
		return "methodPayloadRejected", nil
	}
	if req.DeadlineUnixNano > 0 && !time.Unix(0, req.DeadlineUnixNano).After(time.Now()) {
		closeFDs(fds)
		s.rejected++
		return "deadline", nil
	}
	if _, exists := s.ops[req.RequestID]; exists {
		closeFDs(fds)
		s.rejected++
		return "duplicateRequestID", nil
	}

	var tunOwner *platform.OwnedTUNFD
	if req.HasTunFD {
		if len(fds) != 1 {
			closeFDs(fds)
			s.rejected++
			return "tunDescriptorRejected", nil
		}
		owner, err := platform.NewOwnedTUNFD(fds[0])
		if err != nil {
			s.rejected++
			return "tunDescriptorRejected", nil
		}
		tunOwner = owner
	} else if len(fds) > 0 {
		closeFDs(fds)
		s.rejected++
		return "unexpectedDescriptorRejected", nil
	}

	s.accepted++
	return "", tunOwner
}

func (s *Server) reserve(requestID string, cancel context.CancelFunc) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stopping {
		return errors.New("workerShuttingDown")
	}
	if len(s.ops) >= OperationLimit {
		s.overflow++
		s.rejected++
		return ErrInFlight
	}
	s.ops[requestID] = operation{cancel: cancel}
	return nil
}

func (s *Server) release(requestID string) {
	s.mu.Lock()
	delete(s.ops, requestID)
	s.mu.Unlock()
}

func (s *Server) cancelRequest(requestID string) bool {
	s.mu.Lock()
	op, ok := s.ops[requestID]
	s.mu.Unlock()
	if ok {
		op.cancel()
	}
	return ok
}

func (s *Server) protocol() ProtocolReceipt {
	s.mu.Lock()
	defer s.mu.Unlock()
	return ProtocolReceipt{
		LastSequence:  s.lastSequence,
		InFlight:      len(s.ops),
		InFlightLimit: OperationLimit,
		Accepted:      s.accepted,
		Rejected:      s.rejected,
		Overflow:      s.overflow,
	}
}

func (s *Server) execute(req Request, ctx context.Context, tunOwner *platform.OwnedTUNFD) {
	switch req.Method {
	case "hello":
		_ = s.respond(req, true, "", "", "hello", "", nil)
	case "status":
		_ = s.respond(req, true, "", "", "status", "", nil)
	case "check":
		digest, err := s.engine.Check(ctx, req.Configuration, req.WorkingDir)
		if err != nil {
			_ = s.respond(req, false, errorCode(err), err.Error(), "", digest, nil)
			return
		}
		_ = s.respond(req, true, "", "", "checked", digest, nil)
	case "start":
		err := s.engine.Start(ctx, req.Configuration, req.WorkingDir, tunOwner)
		if err != nil {
			_ = s.respond(req, false, errorCode(err), err.Error(), "", session.Digest(req.Configuration), nil)
			return
		}
		_ = s.respond(req, true, "", "", "started", session.Digest(req.Configuration), nil)
	case "reload":
		err := s.engine.Reload(ctx, req.Configuration, req.WorkingDir, tunOwner)
		if err != nil {
			_ = s.respond(req, false, errorCode(err), err.Error(), "", session.Digest(req.Configuration), nil)
			return
		}
		_ = s.respond(req, true, "", "", "reloaded", session.Digest(req.Configuration), nil)
	case "select":
		selected, err := s.engine.Select(req.Group, req.Member)
		if err != nil {
			_ = s.respond(req, false, errorCode(err), err.Error(), "", "", nil)
			return
		}
		_ = s.respond(req, true, "", "", selected, "", nil)
	case "observe":
		obs, err := platform.ObserveDarwin(ctx)
		if err != nil {
			_ = s.respond(req, false, errorCode(err), err.Error(), "", "", &obs)
			return
		}
		_ = s.respond(req, true, "", "", "observed", "", &obs)
	case "test_outbound":
		results, err := s.engine.TestOutbounds(ctx, req.OutboundTags, req.TestURL, req.TimeoutMs)
		if err != nil {
			_ = s.respondWithTests(req, false, errorCode(err), err.Error(), "", "", nil, nil)
			return
		}
		_ = s.respondWithTests(req, true, "", "", "tested", "", nil, results)
	}
}

func (s *Server) respond(req Request, ok bool, errCode, errDetail, result, sourceDigest string, obs *platform.DarwinObservation) error {
	return s.respondWithTests(req, ok, errCode, errDetail, result, sourceDigest, obs, nil)
}

func (s *Server) respondWithTests(
	req Request,
	ok bool,
	errCode, errDetail, result, sourceDigest string,
	obs *platform.DarwinObservation,
	outboundTests []session.OutboundTestResult,
) error {
	s.writing.Lock()
	defer s.writing.Unlock()

	_ = s.conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	defer func() { _ = s.conn.SetWriteDeadline(time.Time{}) }()

	var trustMode string
	if s.parentProof != nil {
		trustMode = s.parentProof.Mode
	}

	return WriteFrame(s.conn, Response{
		Version:              platform.ContractVersion,
		Sequence:             req.Sequence,
		RequestID:            req.RequestID,
		OK:                   ok,
		Error:                errCode,
		ErrorDetail:          errDetail,
		Result:               result,
		SourceDigest:         sourceDigest,
		WorkerPID:            os.Getpid(),
		WorkerSHA256:         s.workerSHA,
		CoreVersion:          C.Version,
		CoreCommit:           platform.CoreCommit,
		SourceMetadata:       platform.BuildMetadata(),
		SourceMetadataDigest: platform.BuildMetadataDigest(),
		ParentTrustMode:      trustMode,
		Protocol:             s.protocol(),
		Status:               s.engine.Status(),
		Observation:          obs,
		OutboundTests:        outboundTests,
	})
}

var revalidateParent = func(proof parent.Proof, conn *net.UnixConn) error {
	raw, err := conn.SyscallConn()
	if err != nil {
		return err
	}
	var inner error
	if err := raw.Control(func(fd uintptr) { inner = proof.Revalidate(int(fd)) }); err != nil {
		return err
	}
	return inner
}
