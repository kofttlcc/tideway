package platform

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"sync"
	"time"
)

const (
	darwinStreamDefaultRetryDelay = 500 * time.Millisecond
	darwinStreamMaxConsecutiveErr = 15
)

// Actual OS polling source, distinct from PipeStream. Bounded snapshots and
// strict first-state/error/stop/join semantics; each source owns its goroutine.
type DarwinStream struct {
	mu               sync.Mutex
	expected         Identity
	snapshot         func(context.Context) (Update, error)
	cancel           context.CancelFunc
	events           chan Update
	done             chan struct{}
	started, stopped bool
	err              error
	token            string
	retryDelay       time.Duration
	maxConsecutive   int
}

func NewDarwinStream(id Identity, snapshot func(context.Context) (Update, error)) *DarwinStream {
	return &DarwinStream{expected: id, snapshot: snapshot, events: make(chan Update, 8), done: make(chan struct{})}
}

func isUnrecoverableStreamError(err error) bool {
	return errors.Is(err, ErrStale) ||
		errors.Is(err, ErrUnsupported) ||
		errors.Is(err, ErrPermission) ||
		errors.Is(err, ErrProtected) ||
		errors.Is(err, ErrClosed)
}

func (s *DarwinStream) Bind(id Identity, token string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if id != s.expected {
		return ErrStale
	}
	if s.started || s.stopped || len(token) != 32 {
		return ErrUnknown
	}
	ctx, cancel := context.WithCancel(context.Background())
	s.cancel = cancel
	s.started = true
	s.token = token
	go s.loop(ctx, id, token)
	return nil
}

func (s *DarwinStream) loop(ctx context.Context, id Identity, token string) {
	defer close(s.done)
	defer close(s.events)
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()

	retryDelay := s.retryDelay
	if retryDelay <= 0 {
		retryDelay = darwinStreamDefaultRetryDelay
	}
	maxConsecutive := s.maxConsecutive
	if maxConsecutive <= 0 {
		maxConsecutive = darwinStreamMaxConsecutiveErr
	}
	consecutiveErrs := 0

	var previous string
	for {
		if ctx.Err() != nil {
			return
		}
		readCtx, cancel := context.WithTimeout(ctx, 4*time.Second)
		update, err := s.snapshot(readCtx)
		cancel()
		if err != nil {
			if ctx.Err() != nil || s.Stopped() {
				return
			}
			if isUnrecoverableStreamError(err) {
				s.mu.Lock()
				if !s.stopped {
					s.err = err
				}
				s.mu.Unlock()
				return
			}
			consecutiveErrs++
			if consecutiveErrs >= maxConsecutive {
				s.mu.Lock()
				if !s.stopped {
					s.err = err
				}
				s.mu.Unlock()
				return
			}
			timer := time.NewTimer(retryDelay)
			select {
			case <-ctx.Done():
				timer.Stop()
				return
			case <-timer.C:
			}
			continue
		}
		consecutiveErrs = 0
		if ctx.Err() != nil {
			return
		}
		update.Identity = id
		update.Token = token
		bytes, err := json.Marshal(update)
		if err != nil || len(bytes) > 128*1024 {
			s.mu.Lock()
			s.err = errors.New("DarwinListenerSnapshotRejected")
			s.mu.Unlock()
			return
		}
		current := string(bytes)
		if previous != current {
			select {
			case s.events <- update:
				previous = current
			case <-ctx.Done():
				return
			default:
				s.mu.Lock()
				s.err = errors.New("DarwinListenerBackpressure")
				s.mu.Unlock()
				return
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}

func (s *DarwinStream) Next(ctx context.Context) (Update, error) {
	select {
	case <-ctx.Done():
		return Update{}, ctx.Err()
	case value, ok := <-s.events:
		if ok {
			return value, nil
		}
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.err != nil {
			return Update{}, s.err
		}
		return Update{}, io.EOF
	}
}

func (s *DarwinStream) Stop() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stopped {
		return nil
	}
	s.stopped = true
	if s.cancel != nil {
		s.cancel()
	} else {
		close(s.done)
		close(s.events)
	}
	return nil
}

func (s *DarwinStream) Join(ctx context.Context) error {
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-s.done:
		s.mu.Lock()
		defer s.mu.Unlock()
		return s.err
	}
}

func (s *DarwinStream) Close() error {
	err := s.Stop()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	return errors.Join(err, s.Join(ctx))
}

func (s *DarwinStream) Stopped() bool { s.mu.Lock(); defer s.mu.Unlock(); return s.stopped }

var _ Stream = (*DarwinStream)(nil)
