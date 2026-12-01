package platform

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"sync"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/control"
	"github.com/sagernet/sing/common/x/list"
)

type Update struct {
	Identity  Identity                `json:"identity"`
	Token     string                  `json:"token"`
	Interface *control.Interface      `json:"interface,omitempty"`
	Flags     int                     `json:"flags"`
	Neighbors []adapter.NeighborEntry `json:"neighbors,omitempty"`
	WIFI      *adapter.WIFIState      `json:"wifi,omitempty"`
}
type ListenerReceipt struct {
	Token    string `json:"token"`
	Stopped  bool   `json:"stopped"`
	Joined   bool   `json:"joined"`
	Applied  int    `json:"applied"`
	Rejected int    `json:"rejected"`
	Error    string `json:"error,omitempty"`
}
type Stream interface {
	Bind(Identity, string) error
	Next(context.Context) (Update, error)
	Stop() error
	Join(context.Context) error
	Close() error
}

// PipeStream is a controlled producer. It is deliberately named and reported as
// synthetic, not an NWPath/CoreWLAN/DNS or real interface producer.
type PipeStream struct {
	mu       sync.Mutex
	writer   *os.File
	reader   *os.File
	events   chan Update
	done     chan struct{}
	once     sync.Once
	closeErr error
	readErr  error
	first    Update
	id       Identity
	token    string
}

func NewPipeStream(first Update) (*PipeStream, error) {
	r, w, e := os.Pipe()
	if e != nil {
		return nil, e
	}
	s := &PipeStream{reader: r, writer: w, events: make(chan Update, 8), done: make(chan struct{}), first: first}
	go s.read()
	return s, nil
}
func (s *PipeStream) read() {
	defer close(s.done)
	defer close(s.events)
	scan := bufio.NewScanner(s.reader)
	scan.Buffer(make([]byte, 4096), 128*1024)
	for scan.Scan() {
		var u Update
		if err := json.Unmarshal(scan.Bytes(), &u); err != nil {
			s.mu.Lock()
			s.readErr = errors.New("listenerMalformedUpdate")
			s.mu.Unlock()
			return
		}
		select {
		case s.events <- u:
		default:
			s.mu.Lock()
			s.readErr = errors.New("listenerBackpressure")
			s.mu.Unlock()
			return
		}
	}
	if e := scan.Err(); e != nil && !errors.Is(e, os.ErrClosed) {
		s.mu.Lock()
		s.readErr = e
		s.mu.Unlock()
	}
}
func (s *PipeStream) Bind(id Identity, token string) error {
	s.mu.Lock()
	if s.token != "" {
		s.mu.Unlock()
		return ErrUnknown
	}
	s.id = id
	s.token = token
	u := s.first
	u.Identity = id
	u.Token = token
	s.mu.Unlock()
	return s.Emit(u)
}
func (s *PipeStream) Emit(u Update) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	b, e := json.Marshal(u)
	if e != nil {
		return e
	}
	_, e = s.writer.Write(append(b, '\n'))
	return e
}
func (s *PipeStream) Next(ctx context.Context) (Update, error) {
	select {
	case <-ctx.Done():
		return Update{}, ctx.Err()
	case u, ok := <-s.events:
		if !ok {
			s.mu.Lock()
			e := s.readErr
			s.mu.Unlock()
			if e != nil {
				return Update{}, e
			}
			return Update{}, io.EOF
		}
		return u, nil
	}
}
func (s *PipeStream) Stop() error {
	s.once.Do(func() { s.closeErr = errors.Join(s.writer.Close(), s.reader.Close()) })
	return s.closeErr
}
func (s *PipeStream) Join(ctx context.Context) error {
	select {
	case <-s.done:
		s.mu.Lock()
		defer s.mu.Unlock()
		return s.readErr
	case <-ctx.Done():
		return ctx.Err()
	}
}
func (s *PipeStream) Close() error {
	e := s.Stop()
	ctx, c := context.WithTimeout(context.Background(), 5*time.Second)
	defer c()
	return errors.Join(e, s.Join(ctx))
}

type DefaultMonitor struct {
	mu        sync.Mutex
	gate      *Gate
	stream    Stream
	token     string
	callbacks list.List[tun.DefaultInterfaceUpdateCallback]
	current   *control.Interface
	my        []string
	started   bool
	closing   bool
	cancel    context.CancelFunc
	done      chan struct{}
	first     chan struct{}
	firstOnce sync.Once
	r         ListenerReceipt
	closeOnce sync.Once
	closeErr  error
}

func NewDefaultMonitor(g *Gate, s Stream) *DefaultMonitor {
	token := NewToken()
	return &DefaultMonitor{gate: g, stream: s, token: token, done: make(chan struct{}), first: make(chan struct{}), r: ListenerReceipt{Token: token}}
}
func (m *DefaultMonitor) Start() error {
	m.mu.Lock()
	if m.closing || m.started || !m.gate.Active() {
		m.mu.Unlock()
		return ErrClosed
	}
	m.started = true
	ctx, c := context.WithCancel(context.Background())
	m.cancel = c
	m.mu.Unlock()
	if e := m.stream.Bind(m.gate.id, m.token); e != nil {
		c()
		close(m.done)
		return e
	}
	go m.loop(ctx)
	ctxWait, cWait := context.WithTimeout(context.Background(), 3*time.Second)
	defer cWait()
	select {
	case <-m.first:
		return nil
	case <-m.done:
		return ErrUnavailable
	case <-ctxWait.Done():
		_ = m.Close()
		return ctxWait.Err()
	}
}
func (m *DefaultMonitor) loop(ctx context.Context) {
	defer close(m.done)
	for {
		u, e := m.stream.Next(ctx)
		if e != nil {
			m.mu.Lock()
			unexpected := !m.closing && ctx.Err() == nil
			if unexpected {
				m.r.Error = "listenerProducerFailed"
			}
			m.mu.Unlock()
			if unexpected {
				m.gate.MarkDirty("defaultListenerProducerFailed")
				m.gate.CloseAdmission()
			}
			return
		}
		m.mu.Lock()
		if m.closing || !m.gate.Active() || u.Identity != m.gate.id || u.Token != m.token || u.Interface == nil {
			m.r.Rejected++
			m.mu.Unlock()
			continue
		}
		copyIF := *u.Interface
		copyIF.Addresses = append(copyIF.Addresses[:0:0], u.Interface.Addresses...)
		m.current = &copyIF
		m.r.Applied++
		cs := m.callbacks.Array()
		m.firstOnce.Do(func() { close(m.first) })
		m.mu.Unlock()
		for _, f := range cs {
			f(&copyIF, u.Flags)
		}
	}
}
func (m *DefaultMonitor) Close() error {
	m.closeOnce.Do(func() {
		m.mu.Lock()
		m.closing = true
		started := m.started
		c := m.cancel
		m.mu.Unlock()
		if c != nil {
			c()
		}
		e := m.stream.Stop()
		ctx, done := context.WithTimeout(context.Background(), 5*time.Second)
		defer done()
		join := m.stream.Join(ctx)
		if started {
			select {
			case <-m.done:
			case <-ctx.Done():
				join = errors.Join(join, ctx.Err())
			}
		}
		m.mu.Lock()
		m.r.Stopped = e == nil
		m.r.Joined = join == nil
		if e != nil || join != nil {
			m.r.Error = "listenerCleanupUnknown"
		}
		m.mu.Unlock()
		m.closeErr = errors.Join(e, join)
		if m.closeErr != nil {
			m.gate.MarkDirty("defaultListenerCleanupUnknown")
		}
	})
	return m.closeErr
}
func (m *DefaultMonitor) DefaultInterface() *control.Interface {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.current == nil {
		return nil
	}
	c := *m.current
	c.Addresses = append(c.Addresses[:0:0], m.current.Addresses...)
	return &c
}
func (m *DefaultMonitor) OverrideAndroidVPN() bool { return false }
func (m *DefaultMonitor) AndroidVPNEnabled() bool  { return false }
func (m *DefaultMonitor) RegisterCallback(f tun.DefaultInterfaceUpdateCallback) *list.Element[tun.DefaultInterfaceUpdateCallback] {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.closing {
		return nil
	}
	return m.callbacks.PushBack(f)
}
func (m *DefaultMonitor) UnregisterCallback(e *list.Element[tun.DefaultInterfaceUpdateCallback]) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if e != nil && e.List() == &m.callbacks {
		m.callbacks.Remove(e)
	}
}
func (m *DefaultMonitor) RegisterMyInterface(s string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.closing {
		m.my = append(m.my, s)
	}
}
func (m *DefaultMonitor) MyInterfaces() []string {
	m.mu.Lock()
	defer m.mu.Unlock()
	return append(m.my[:0:0], m.my...)
}
func (m *DefaultMonitor) Receipt() ListenerReceipt { m.mu.Lock(); defer m.mu.Unlock(); return m.r }

var _ tun.DefaultInterfaceMonitor = (*DefaultMonitor)(nil)

type NeighborMonitor struct {
	mu        sync.Mutex
	gate      *Gate
	stream    Stream
	listener  adapter.NeighborUpdateListener
	token     string
	closing   bool
	cancel    context.CancelFunc
	done      chan struct{}
	first     chan struct{}
	firstOnce sync.Once
	r         ListenerReceipt
	closeOnce sync.Once
	closeErr  error
}

func NewNeighborMonitor(g *Gate, s Stream, l adapter.NeighborUpdateListener) (*NeighborMonitor, error) {
	if l == nil {
		return nil, ErrUnknown
	}
	token := NewToken()
	if e := s.Bind(g.id, token); e != nil {
		return nil, e
	}
	ctx, c := context.WithCancel(context.Background())
	m := &NeighborMonitor{gate: g, stream: s, listener: l, token: token, cancel: c, done: make(chan struct{}), first: make(chan struct{}), r: ListenerReceipt{Token: token}}
	go m.loop(ctx)
	select {
	case <-m.first:
		return m, nil
	case <-m.done:
		_ = m.Close()
		return nil, ErrUnavailable
	case <-time.After(3 * time.Second):
		_ = m.Close()
		return nil, errors.New("neighborFirstStateDeadline")
	}
}
func (m *NeighborMonitor) loop(ctx context.Context) {
	defer close(m.done)
	for {
		u, e := m.stream.Next(ctx)
		if e != nil {
			m.mu.Lock()
			unexpected := !m.closing && ctx.Err() == nil
			if unexpected {
				m.r.Error = "listenerProducerFailed"
			}
			m.mu.Unlock()
			if unexpected {
				m.gate.MarkDirty("neighborListenerProducerFailed")
				m.gate.CloseAdmission()
			}
			return
		}
		m.mu.Lock()
		if m.closing || !m.gate.Active() || u.Identity != m.gate.id || u.Token != m.token {
			m.r.Rejected++
			m.mu.Unlock()
			continue
		}
		m.r.Applied++
		m.firstOnce.Do(func() { close(m.first) })
		m.mu.Unlock()
		m.listener.UpdateNeighborTable(u.Neighbors)
	}
}
func (m *NeighborMonitor) Close() error {
	m.closeOnce.Do(func() {
		m.mu.Lock()
		m.closing = true
		m.mu.Unlock()
		m.cancel()
		e := m.stream.Stop()
		ctx, c := context.WithTimeout(context.Background(), 5*time.Second)
		defer c()
		join := m.stream.Join(ctx)
		select {
		case <-m.done:
		case <-ctx.Done():
			join = errors.Join(join, ctx.Err())
		}
		m.mu.Lock()
		m.r.Stopped = e == nil
		m.r.Joined = join == nil
		if e != nil || join != nil {
			m.r.Error = "listenerCleanupUnknown"
		}
		m.mu.Unlock()
		m.closeErr = errors.Join(e, join)
		if m.closeErr != nil {
			m.gate.MarkDirty("neighborListenerCleanupUnknown")
		}
	})
	return m.closeErr
}
func (m *NeighborMonitor) Receipt() ListenerReceipt { m.mu.Lock(); defer m.mu.Unlock(); return m.r }
