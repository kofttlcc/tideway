package group

import (
	"context"
	"errors"
	"io"
	"maps"
	"net"
	"net/netip"
	"os"
	"slices"
	"sync"
	"sync/atomic"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/common/dialer"
	"github.com/sagernet/sing-box/common/interrupt"
	"github.com/sagernet/sing-box/common/urltest"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common"
	"github.com/sagernet/sing/common/batch"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/bufio"
	E "github.com/sagernet/sing/common/exceptions"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/common/x/list"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/pause"
)

const (
	defaultFallbackFailTimes         uint8 = 2
	defaultFallbackRecoverTimes      uint8 = 2
	defaultFallbackProbeTimeout            = 5 * time.Second
	defaultFallbackFastVerifyTimeout       = 3 * time.Second
	maxFallbackRescueAttempts              = 2
)

func RegisterFallback(registry *outbound.Registry) {
	outbound.Register[option.FallbackOutboundOptions](registry, C.TypeFallback, NewFallback)
}

var (
	_ adapter.OutboundGroup              = (*Fallback)(nil)
	_ adapter.DialerOutboundGroup        = (*Fallback)(nil)
	_ adapter.URLTestGroup               = (*Fallback)(nil)
	_ adapter.InterfaceUpdateListener    = (*Fallback)(nil)
	_ adapter.ConnectionHandler          = (*Fallback)(nil)
	_ adapter.PacketConnectionHandler    = (*Fallback)(nil)
	_ N.Dialer                           = (*Fallback)(nil)
	_ N.ParallelDialer                   = (*Fallback)(nil)
	_ dialer.ParallelNetworkDialer       = (*Fallback)(nil)
	_ dialer.PacketDialerWithDestination = (*Fallback)(nil)
)

type Fallback struct {
	outbound.Adapter
	ctx                          context.Context
	outbound                     adapter.OutboundManager
	connection                   adapter.ConnectionManager
	logger                       log.ContextLogger
	tags                         []string
	link                         string
	interval                     time.Duration
	idleTimeout                  time.Duration
	maxDelay                     uint16
	failTimes                    uint8
	recoverTimes                 uint8
	interruptExternalConnections bool
	group                        *FallbackGroup
	checkAccess                  sync.Mutex
}

func NewFallback(ctx context.Context, router adapter.Router, logger log.ContextLogger, tag string, options option.FallbackOutboundOptions) (adapter.Outbound, error) {
	interruptExternal := true
	if options.InterruptExistConnections != nil {
		interruptExternal = *options.InterruptExistConnections
	}
	failTimes := options.FailTimes
	if failTimes == 0 {
		failTimes = defaultFallbackFailTimes
	}
	recoverTimes := options.RecoverTimes
	if recoverTimes == 0 {
		recoverTimes = defaultFallbackRecoverTimes
	}
	fb := &Fallback{
		Adapter:                      outbound.NewAdapter(C.TypeFallback, tag, []string{N.NetworkTCP, N.NetworkUDP}, options.Outbounds),
		ctx:                          ctx,
		outbound:                     service.FromContext[adapter.OutboundManager](ctx),
		connection:                   service.FromContext[adapter.ConnectionManager](ctx),
		logger:                       logger,
		tags:                         options.Outbounds,
		link:                         options.URL,
		interval:                     time.Duration(options.Interval),
		idleTimeout:                  time.Duration(options.IdleTimeout),
		maxDelay:                     options.MaxDelay,
		failTimes:                    failTimes,
		recoverTimes:                 recoverTimes,
		interruptExternalConnections: interruptExternal,
	}
	if len(fb.tags) == 0 {
		return nil, E.New("missing tags")
	}
	for i, memberTag := range fb.tags {
		if slices.Contains(fb.tags[:i], memberTag) {
			return nil, E.New("duplicate tag: ", memberTag)
		}
	}
	return fb, nil
}

func (s *Fallback) Start() error {
	outbounds := make([]adapter.Outbound, 0, len(s.tags))
	for i, tag := range s.tags {
		detour, loaded := s.outbound.Outbound(tag)
		if !loaded {
			return E.New("outbound ", i, " not found: ", tag)
		}
		outbounds = append(outbounds, detour)
	}
	g, err := NewFallbackGroup(
		s.ctx,
		s.outbound,
		s.logger,
		outbounds,
		s.link,
		s.interval,
		s.idleTimeout,
		s.maxDelay,
		s.failTimes,
		s.recoverTimes,
		s.interruptExternalConnections,
	)
	if err != nil {
		return err
	}
	s.group = g
	return nil
}

func (s *Fallback) PostStart() error {
	if s.group != nil {
		s.group.PostStart()
	}
	return nil
}

func (s *Fallback) Close() error {
	return common.Close(
		common.PtrOrNil(s.group),
	)
}

func (s *Fallback) DialByGroup() bool {
	return true
}

func (s *Fallback) Now() string {
	if s.group == nil {
		if len(s.tags) > 0 {
			return s.tags[0]
		}
		return ""
	}
	return s.group.Now()
}

func (s *Fallback) All() []string {
	return s.tags
}

func (s *Fallback) URLTest(ctx context.Context) (map[string]uint16, error) {
	if s.group == nil {
		return make(map[string]uint16), nil
	}
	return s.group.URLTest(ctx)
}

func (s *Fallback) CheckOutbounds() {
	if s.group == nil {
		return
	}
	s.group.CheckOutbounds(s.group.ctx, true)
}

func (s *Fallback) PerformUpdateCheck() {
	if s.group == nil {
		return
	}
	s.group.PerformUpdateCheck()
}

func (s *Fallback) SelectOutbound(tag string) bool {
	if s.group == nil {
		return false
	}
	return s.group.SelectOutbound(tag)
}

func (s *Fallback) IsPinned() bool {
	if s.group == nil {
		return false
	}
	return s.group.IsPinned()
}

func (s *Fallback) PinnedTag() string {
	if s.group == nil {
		return ""
	}
	return s.group.PinnedTag()
}

func (s *Fallback) InterfaceUpdated(ctx context.Context) {
	g := s.group
	if g == nil {
		return
	}
	if g.pause != nil && (g.pause.IsDevicePaused() || g.pause.IsNetworkPaused()) {
		return
	}
	go func() {
		s.checkAccess.Lock()
		defer s.checkAccess.Unlock()
		if ctx.Err() != nil {
			g.scheduleRetryIfInitialIncomplete()
			return
		}
		_, _ = g.urlTestInternal(ctx, true, false, false)
	}()
}

type fallbackDialActiveKey struct{}

func (s *Fallback) unwrapGroupCandidate(candidate adapter.Outbound, network string) (adapter.Outbound, []adapter.Outbound) {
	var intermediates []adapter.Outbound
	visited := map[string]bool{candidate.Tag(): true}
	cur := candidate
	for range 16 {
		if dialerGroup, ok := cur.(adapter.DialerOutboundGroup); ok && dialerGroup.DialByGroup() {
			break
		}
		var next adapter.Outbound
		switch g := cur.(type) {
		case *Selector:
			next = g.selected.Load()
		case *URLTest:
			if g.group != nil {
				if network == N.NetworkUDP {
					next = g.group.selectedOutboundUDP
				} else {
					next = g.group.selectedOutboundTCP
				}
				if next == nil {
					next, _ = g.group.Select(network)
				}
			}
		case adapter.OutboundGroup:
			if s.outbound != nil {
				next, _ = s.outbound.Outbound(g.Now())
			}
		default:
			return cur, intermediates
		}
		if next == nil || visited[next.Tag()] {
			break
		}
		visited[next.Tag()] = true
		intermediates = append(intermediates, cur)
		cur = next
	}
	return cur, intermediates
}

func wrapIntermediateConn(conn net.Conn, intermediates []adapter.Outbound, isExternal bool) net.Conn {
	for i := len(intermediates) - 1; i >= 0; i-- {
		switch g := intermediates[i].(type) {
		case *Selector:
			conn = g.interruptGroup.NewConn(conn, isExternal)
		case *URLTest:
			if g.group != nil {
				g.group.Touch()
				conn = g.group.interruptGroup.NewConn(conn, isExternal)
			}
		}
	}
	return conn
}

func wrapIntermediatePacketConn(conn net.PacketConn, intermediates []adapter.Outbound, isExternal bool) net.PacketConn {
	for i := len(intermediates) - 1; i >= 0; i-- {
		switch g := intermediates[i].(type) {
		case *Selector:
			conn = g.interruptGroup.NewPacketConn(conn, isExternal)
		case *URLTest:
			if g.group != nil {
				g.group.Touch()
				conn = g.group.interruptGroup.NewPacketConn(conn, isExternal)
			}
		}
	}
	return conn
}

func (s *Fallback) wrapDialedConn(conn net.Conn, member *fallbackMember, intermediates []adapter.Outbound, pinned bool, isExternal bool) net.Conn {
	if !N.NeedHandshakeForWrite(conn) && !N.NeedHandshakeForRead(conn) {
		member.consecutiveDialFail.Store(0)
		conn = wrapIntermediateConn(conn, intermediates, isExternal)
		return member.tcpInterruptGroup.NewConn(conn, isExternal)
	}
	var tracked net.Conn = newFallbackTrackedConn(conn, s.group, member, pinned)
	tracked = wrapIntermediateConn(tracked, intermediates, isExternal)
	return member.tcpInterruptGroup.NewConn(tracked, isExternal)
}

func (s *Fallback) dialWithRescue(ctx context.Context, network string, dialFn func(dialCtx context.Context, candidate adapter.Outbound) (net.Conn, error)) (net.Conn, error) {
	if s.group == nil {
		return nil, E.New("fallback group not started")
	}
	activeDials, _ := ctx.Value(fallbackDialActiveKey{}).(map[*Fallback]bool)
	if activeDials[s] {
		return nil, E.New("routing loop in fallback group: ", s.Tag())
	}
	nextActive := make(map[*Fallback]bool, len(activeDials)+1)
	maps.Copy(nextActive, activeDials)
	nextActive[s] = true
	ctx = context.WithValue(ctx, fallbackDialActiveKey{}, nextActive)

	s.group.Touch()
	netName := N.NetworkName(network)
	if netName != N.NetworkTCP && netName != N.NetworkUDP {
		return nil, E.Extend(N.ErrUnknownNetwork, network)
	}
	primary, pinned, rescues := s.group.dialCandidates(netName)
	if primary == nil {
		return nil, E.New("missing supported outbound")
	}
	isExternal := interrupt.IsExternalConnectionFromContext(ctx)
	primaryLeaf, primaryIntermediates := s.unwrapGroupCandidate(primary.outbound, netName)
	conn, err := dialFn(ctx, primaryLeaf)
	if err == nil {
		return s.wrapDialedConn(conn, primary, primaryIntermediates, pinned, isExternal), nil
	}
	s.logger.ErrorContext(ctx, err)
	if ctx.Err() != nil || pinned {
		return nil, err
	}
	s.group.onDialFailure(primary)
	for _, backup := range rescues {
		if ctx.Err() != nil {
			break
		}
		rescueLeaf, rescueIntermediates := s.unwrapGroupCandidate(backup.outbound, netName)
		rescueConn, rescueErr := dialFn(ctx, rescueLeaf)
		if rescueErr == nil {
			return s.wrapDialedConn(rescueConn, backup, rescueIntermediates, false, isExternal), nil
		}
		s.logger.DebugContext(ctx, "fallback rescue via ", backup.tag, " failed: ", rescueErr)
		if ctx.Err() == nil {
			s.group.onDialFailure(backup)
		}
	}
	return nil, err
}

func (s *Fallback) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	return s.dialWithRescue(ctx, network, func(dialCtx context.Context, candidate adapter.Outbound) (net.Conn, error) {
		return candidate.DialContext(dialCtx, network, destination)
	})
}

func (s *Fallback) DialParallel(ctx context.Context, network string, destination M.Socksaddr, destinationAddresses []netip.Addr) (net.Conn, error) {
	return s.dialWithRescue(ctx, network, func(dialCtx context.Context, candidate adapter.Outbound) (net.Conn, error) {
		return N.DialSerial(dialCtx, candidate, network, destination, destinationAddresses)
	})
}

func (s *Fallback) DialParallelNetwork(ctx context.Context, network string, destination M.Socksaddr, destinationAddresses []netip.Addr, strategy *C.NetworkStrategy, interfaceType []C.InterfaceType, fallbackInterfaceType []C.InterfaceType, fallbackDelay time.Duration) (net.Conn, error) {
	return s.dialWithRescue(ctx, network, func(dialCtx context.Context, candidate adapter.Outbound) (net.Conn, error) {
		return dialer.DialSerialNetwork(dialCtx, candidate, network, destination, destinationAddresses, strategy, interfaceType, fallbackInterfaceType, fallbackDelay)
	})
}

func (s *Fallback) listenPacketWithRescue(ctx context.Context, listenFn func(listenCtx context.Context, candidate adapter.Outbound) (net.PacketConn, netip.Addr, error)) (net.PacketConn, netip.Addr, error) {
	if s.group == nil {
		return nil, netip.Addr{}, E.New("fallback group not started")
	}
	activeDials, _ := ctx.Value(fallbackDialActiveKey{}).(map[*Fallback]bool)
	if activeDials[s] {
		return nil, netip.Addr{}, E.New("routing loop in fallback group: ", s.Tag())
	}
	nextActive := make(map[*Fallback]bool, len(activeDials)+1)
	maps.Copy(nextActive, activeDials)
	nextActive[s] = true
	ctx = context.WithValue(ctx, fallbackDialActiveKey{}, nextActive)

	s.group.Touch()
	primary, pinned, rescues := s.group.dialCandidates(N.NetworkUDP)
	if primary == nil {
		return nil, netip.Addr{}, E.New("missing supported outbound")
	}
	isExternal := interrupt.IsExternalConnectionFromContext(ctx)
	primaryLeaf, primaryIntermediates := s.unwrapGroupCandidate(primary.outbound, N.NetworkUDP)
	conn, addr, err := listenFn(ctx, primaryLeaf)
	if err == nil {
		primary.consecutiveDialFail.Store(0)
		conn = wrapIntermediatePacketConn(conn, primaryIntermediates, isExternal)
		return primary.udpInterruptGroup.NewPacketConn(conn, isExternal), addr, nil
	}
	s.logger.ErrorContext(ctx, err)
	if ctx.Err() != nil || pinned {
		return nil, netip.Addr{}, err
	}
	s.group.onDialFailure(primary)
	for _, backup := range rescues {
		if ctx.Err() != nil {
			break
		}
		rescueLeaf, rescueIntermediates := s.unwrapGroupCandidate(backup.outbound, N.NetworkUDP)
		rescueConn, rescueAddr, rescueErr := listenFn(ctx, rescueLeaf)
		if rescueErr == nil {
			backup.consecutiveDialFail.Store(0)
			rescueConn = wrapIntermediatePacketConn(rescueConn, rescueIntermediates, isExternal)
			return backup.udpInterruptGroup.NewPacketConn(rescueConn, isExternal), rescueAddr, nil
		}
		s.logger.DebugContext(ctx, "fallback UDP rescue via ", backup.tag, " failed: ", rescueErr)
		if ctx.Err() == nil {
			s.group.onDialFailure(backup)
		}
	}
	return nil, netip.Addr{}, err
}

func (s *Fallback) ListenPacket(ctx context.Context, destination M.Socksaddr) (net.PacketConn, error) {
	conn, _, err := s.listenPacketWithRescue(ctx, func(listenCtx context.Context, candidate adapter.Outbound) (net.PacketConn, netip.Addr, error) {
		pc, listenErr := candidate.ListenPacket(listenCtx, destination)
		return pc, netip.Addr{}, listenErr
	})
	return conn, err
}

func (s *Fallback) ListenPacketWithDestination(ctx context.Context, destination M.Socksaddr) (net.PacketConn, netip.Addr, error) {
	return s.listenPacketWithRescue(ctx, func(listenCtx context.Context, candidate adapter.Outbound) (net.PacketConn, netip.Addr, error) {
		if packetDialer, ok := candidate.(dialer.PacketDialerWithDestination); ok {
			return packetDialer.ListenPacketWithDestination(listenCtx, destination)
		}
		pc, listenErr := candidate.ListenPacket(listenCtx, destination)
		return pc, netip.Addr{}, listenErr
	})
}

func (s *Fallback) ListenSerialNetworkPacket(ctx context.Context, destination M.Socksaddr, destinationAddresses []netip.Addr, strategy *C.NetworkStrategy, interfaceType []C.InterfaceType, fallbackInterfaceType []C.InterfaceType, fallbackDelay time.Duration) (net.PacketConn, netip.Addr, error) {
	return s.listenPacketWithRescue(ctx, func(listenCtx context.Context, candidate adapter.Outbound) (net.PacketConn, netip.Addr, error) {
		return dialer.ListenSerialNetworkPacket(listenCtx, candidate, destination, destinationAddresses, strategy, interfaceType, fallbackInterfaceType, fallbackDelay)
	})
}

func (s *Fallback) NewConnection(ctx context.Context, conn net.Conn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	if s.group == nil {
		N.CloseOnHandshakeFailure(conn, onClose, E.New("fallback group not started"))
		return
	}
	ctx = interrupt.ContextWithIsExternalConnection(ctx)
	s.connection.NewConnection(ctx, s, conn, metadata, onClose)
}

func (s *Fallback) NewPacketConnection(ctx context.Context, conn N.PacketConn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	if s.group == nil {
		N.CloseOnHandshakeFailure(conn, onClose, E.New("fallback group not started"))
		return
	}
	ctx = interrupt.ContextWithIsExternalConnection(ctx)
	s.connection.NewPacketConnection(ctx, s, conn, metadata, onClose)
}

type fallbackTrackedConn struct {
	N.ExtendedConn
	rawConn net.Conn
	group   *FallbackGroup
	member  *fallbackMember
	pinned  bool
	closed  atomic.Bool
	settled atomic.Bool
}

var (
	_ N.ExtendedConn                  = (*fallbackTrackedConn)(nil)
	_ N.EarlyWriter                   = (*fallbackTrackedConn)(nil)
	_ N.EarlyReader                   = (*fallbackTrackedConn)(nil)
	_ adapter.HandshakeResultObserver = (*fallbackTrackedConn)(nil)
)

func newFallbackTrackedConn(conn net.Conn, group *FallbackGroup, member *fallbackMember, pinned bool) *fallbackTrackedConn {
	return &fallbackTrackedConn{
		ExtendedConn: bufio.NewExtendedConn(conn),
		rawConn:      conn,
		group:        group,
		member:       member,
		pinned:       pinned,
	}
}

func (c *fallbackTrackedConn) Read(p []byte) (int, error) {
	n, err := c.ExtendedConn.Read(p)
	c.observeReadResult(n, err)
	return n, err
}

func (c *fallbackTrackedConn) ReadBuffer(buffer *buf.Buffer) error {
	beforeLen := buffer.Len()
	err := c.ExtendedConn.ReadBuffer(buffer)
	c.observeReadResult(buffer.Len()-beforeLen, err)
	return err
}

func (c *fallbackTrackedConn) Write(p []byte) (int, error) {
	n, err := c.ExtendedConn.Write(p)
	c.observeWriteResult(len(p) == 0, err)
	return n, err
}

func (c *fallbackTrackedConn) WriteBuffer(buffer *buf.Buffer) error {
	wasEmpty := buffer.IsEmpty()
	err := c.ExtendedConn.WriteBuffer(buffer)
	c.observeWriteResult(wasEmpty, err)
	return err
}

func (c *fallbackTrackedConn) observeReadResult(n int, err error) {
	if c.settled.Load() {
		return
	}
	if n > 0 {
		c.OnHandshakeSuccess()
		return
	}
	if err != nil && !errors.Is(err, io.EOF) && !E.IsClosedOrCanceled(err) && !E.IsTimeout(err) {
		c.OnHandshakeFailure(err)
	}
}

func (c *fallbackTrackedConn) observeWriteResult(emptyProbe bool, err error) {
	if err == nil || c.settled.Load() {
		return
	}
	if emptyProbe && (E.IsMulti(err, os.ErrInvalid, os.ErrDeadlineExceeded, context.DeadlineExceeded) || E.IsTimeout(err)) {
		return
	}
	if !E.IsClosedOrCanceled(err) {
		c.OnHandshakeFailure(err)
	}
}

func (c *fallbackTrackedConn) Close() error {
	c.closed.Store(true)
	return c.ExtendedConn.Close()
}

func (c *fallbackTrackedConn) NeedHandshakeForWrite() bool {
	return N.NeedHandshakeForWrite(c.rawConn)
}

func (c *fallbackTrackedConn) NeedHandshakeForRead() bool {
	return N.NeedHandshakeForRead(c.rawConn)
}

func (c *fallbackTrackedConn) FrontHeadroom() int {
	if h, ok := c.rawConn.(interface{ FrontHeadroom() int }); ok {
		return h.FrontHeadroom()
	}
	return 0
}

func (c *fallbackTrackedConn) RearHeadroom() int {
	if h, ok := c.rawConn.(interface{ RearHeadroom() int }); ok {
		return h.RearHeadroom()
	}
	return 0
}

func (c *fallbackTrackedConn) WriterMTU() int {
	if h, ok := c.rawConn.(interface{ WriterMTU() int }); ok {
		return h.WriterMTU()
	}
	return 0
}

func (c *fallbackTrackedConn) ReaderReplaceable() bool {
	return c.settled.Load()
}

func (c *fallbackTrackedConn) WriterReplaceable() bool {
	return c.settled.Load()
}

func (c *fallbackTrackedConn) Upstream() any {
	return c.rawConn
}

func (c *fallbackTrackedConn) OnHandshakeSuccess() {
	if c.closed.Load() || !c.settled.CompareAndSwap(false, true) {
		return
	}
	c.member.consecutiveDialFail.Store(0)
}

func (c *fallbackTrackedConn) OnHandshakeFailure(err error) {
	if c.closed.Load() || c.pinned || c.group.ctx.Err() != nil {
		return
	}
	if !c.settled.CompareAndSwap(false, true) {
		return
	}
	c.group.onDialFailure(c.member)
}

type fallbackMember struct {
	tag                 string
	outbound            adapter.Outbound
	healthy             bool
	degraded            bool
	consecutiveSuccess  uint8
	lastDelay           uint16
	lastHistoryTime     time.Time
	demoteGen           uint64
	tcpInterruptGroup   *interrupt.Group
	udpInterruptGroup   *interrupt.Group
	consecutiveDialFail atomic.Uint32
	verifying           atomic.Bool
}

type fallbackProbeOutcome struct {
	ok          bool
	delay       uint16
	timestamp   time.Time
	cancelled   bool
	reusedCache bool
	startGen    uint64
}

type fallbackActiveGroupsKey struct{}

type FallbackGroup struct {
	ctx                          context.Context
	cancel                       context.CancelFunc
	outbound                     adapter.OutboundManager
	pause                        pause.Manager
	pauseCallback                *list.Element[pause.Callback]
	logger                       log.Logger
	members                      []*fallbackMember
	memberByTag                  map[string]*fallbackMember
	link                         string
	interval                     time.Duration
	idleTimeout                  time.Duration
	maxDelay                     uint16
	failTimes                    uint8
	recoverTimes                 uint8
	history                      *urltest.HistoryStorage
	interruptGroup               *interrupt.Group
	interruptExternalConnections bool

	stateMu             sync.RWMutex
	pinnedTag           string
	selectedOutboundTCP adapter.Outbound
	selectedOutboundUDP adapter.Outbound
	coldStartDone       bool

	access     sync.Mutex
	ticker     *time.Ticker
	close      chan struct{}
	closed     bool
	started    bool
	lastActive common.TypedValue[time.Time]

	checkMu              sync.Mutex
	checkRunning         bool
	checkWaitCh          chan struct{}
	pendingRecheck       bool
	pendingForce         bool
	pendingBypassRecover bool
	lastBatchDelays      map[string]uint16
}

func NewFallbackGroup(
	ctx context.Context,
	outboundManager adapter.OutboundManager,
	logger log.Logger,
	outbounds []adapter.Outbound,
	link string,
	interval time.Duration,
	idleTimeout time.Duration,
	maxDelay uint16,
	failTimes uint8,
	recoverTimes uint8,
	interruptExternalConnections bool,
) (*FallbackGroup, error) {
	if interval == 0 {
		interval = C.DefaultURLTestInterval
	}
	if idleTimeout == 0 {
		idleTimeout = C.DefaultURLTestIdleTimeout
	}
	if interval > idleTimeout {
		return nil, E.New("interval must be less or equal than idle_timeout")
	}
	if failTimes == 0 {
		failTimes = defaultFallbackFailTimes
	}
	if recoverTimes == 0 {
		recoverTimes = defaultFallbackRecoverTimes
	}
	history := service.PtrFromContext[urltest.HistoryStorage](ctx)
	if history == nil {
		return nil, E.New("missing URL test history storage")
	}
	groupCtx, groupCancel := context.WithCancel(ctx)
	members := make([]*fallbackMember, 0, len(outbounds))
	memberByTag := make(map[string]*fallbackMember, len(outbounds))
	for _, detour := range outbounds {
		m := &fallbackMember{
			tag:               detour.Tag(),
			outbound:          detour,
			healthy:           true,
			tcpInterruptGroup: interrupt.NewGroup(),
			udpInterruptGroup: interrupt.NewGroup(),
		}
		members = append(members, m)
		memberByTag[m.tag] = m
	}
	g := &FallbackGroup{
		ctx:                          groupCtx,
		cancel:                       groupCancel,
		outbound:                     outboundManager,
		pause:                        service.FromContext[pause.Manager](ctx),
		logger:                       logger,
		members:                      members,
		memberByTag:                  memberByTag,
		link:                         link,
		interval:                     interval,
		idleTimeout:                  idleTimeout,
		maxDelay:                     maxDelay,
		failTimes:                    failTimes,
		recoverTimes:                 recoverTimes,
		history:                      history,
		interruptGroup:               interrupt.NewGroup(),
		interruptExternalConnections: interruptExternalConnections,
		close:                        make(chan struct{}),
	}
	g.selectedOutboundTCP, _ = g.selectLocked(N.NetworkTCP)
	g.selectedOutboundUDP, _ = g.selectLocked(N.NetworkUDP)
	return g, nil
}

func (g *FallbackGroup) PostStart() {
	g.access.Lock()
	if g.closed {
		g.access.Unlock()
		return
	}
	g.started = true
	g.lastActive.Store(time.Now())
	g.access.Unlock()
	go func() {
		_, _ = g.urlTest(g.ctx, true, true)
	}()
}

func (g *FallbackGroup) Touch() {
	g.access.Lock()
	defer g.access.Unlock()
	if !g.started || g.closed {
		return
	}
	now := time.Now()
	prevActive := g.lastActive.Load()
	g.lastActive.Store(now)
	if g.ticker != nil {
		return
	}
	wakeImmediate := !prevActive.IsZero() && now.Sub(prevActive) >= g.interval
	ticker := time.NewTicker(g.interval)
	g.ticker = ticker
	if g.pause != nil {
		g.pauseCallback = pause.RegisterTicker(g.pause, ticker, g.interval, nil)
	}
	go g.loopCheck(ticker, g.close, wakeImmediate)
}

func (g *FallbackGroup) ensureDegradedTicker() {
	if !g.shouldKeepProbingWhileIdle() {
		return
	}
	g.access.Lock()
	defer g.access.Unlock()
	if !g.started || g.closed || g.ticker != nil {
		return
	}
	ticker := time.NewTicker(g.interval)
	g.ticker = ticker
	if g.pause != nil {
		g.pauseCallback = pause.RegisterTicker(g.pause, ticker, g.interval, nil)
	}
	go g.loopCheck(ticker, g.close, false)
}

func (g *FallbackGroup) Close() error {
	g.cancel()
	g.access.Lock()
	if g.closed {
		g.access.Unlock()
		return nil
	}
	g.closed = true
	if g.ticker != nil {
		g.ticker.Stop()
		g.ticker = nil
	}
	if g.pause != nil && g.pauseCallback != nil {
		g.pause.UnregisterCallback(g.pauseCallback)
		g.pauseCallback = nil
	}
	close(g.close)
	g.access.Unlock()
	return nil
}

func (g *FallbackGroup) Now() string {
	g.stateMu.RLock()
	defer g.stateMu.RUnlock()
	if g.pinnedTag != "" {
		return g.pinnedTag
	}
	if g.selectedOutboundTCP != nil {
		return g.selectedOutboundTCP.Tag()
	}
	if g.selectedOutboundUDP != nil {
		return g.selectedOutboundUDP.Tag()
	}
	if len(g.members) > 0 {
		return g.members[0].tag
	}
	return ""
}

func (g *FallbackGroup) IsPinned() bool {
	g.stateMu.RLock()
	defer g.stateMu.RUnlock()
	return g.pinnedTag != ""
}

func (g *FallbackGroup) PinnedTag() string {
	g.stateMu.RLock()
	defer g.stateMu.RUnlock()
	return g.pinnedTag
}

func (g *FallbackGroup) SelectOutbound(tag string) bool {
	g.stateMu.Lock()
	if tag == "" {
		g.pinnedTag = ""
	} else {
		if _, ok := g.memberByTag[tag]; !ok {
			g.stateMu.Unlock()
			return false
		}
		g.pinnedTag = tag
	}
	changed, toInterrupt := g.updateSelectionLocked()
	keepProbing := g.shouldKeepProbingWhileIdleRLocked()
	g.stateMu.Unlock()

	if changed {
		g.interruptDeselected(toInterrupt)
	}
	g.notifyUpdated()
	if keepProbing {
		g.ensureDegradedTicker()
	}
	return true
}

func (g *FallbackGroup) interruptDeselected(groups []*interrupt.Group) {
	for _, ig := range groups {
		ig.Interrupt(g.interruptExternalConnections)
	}
}

func (g *FallbackGroup) Select(network string) (adapter.Outbound, bool) {
	g.stateMu.RLock()
	defer g.stateMu.RUnlock()
	return g.selectLocked(network)
}

func (g *FallbackGroup) isUsableRLocked(m *fallbackMember) bool {
	if !m.healthy {
		return false
	}
	if g.maxDelay > 0 && m.lastDelay > g.maxDelay {
		return false
	}
	return true
}

func (g *FallbackGroup) selectLocked(network string) (adapter.Outbound, bool) {
	if g.pinnedTag != "" {
		if m, ok := g.memberByTag[g.pinnedTag]; ok && common.Contains(m.outbound.Network(), network) {
			return m.outbound, true
		}
		return nil, false
	}
	for _, m := range g.members {
		if !common.Contains(m.outbound.Network(), network) {
			continue
		}
		if g.isUsableRLocked(m) {
			return m.outbound, true
		}
	}
	// Safety net: fall back to the highest-priority outbound supporting this network (#1).
	for _, m := range g.members {
		if common.Contains(m.outbound.Network(), network) {
			return m.outbound, false
		}
	}
	return nil, false
}

func (g *FallbackGroup) updateSelectionLocked() (bool, []*interrupt.Group) {
	var changedTCP, changedUDP bool
	nextTCP, _ := g.selectLocked(N.NetworkTCP)
	if nextTCP != g.selectedOutboundTCP {
		if g.selectedOutboundTCP != nil {
			changedTCP = true
		}
		g.selectedOutboundTCP = nextTCP
	}
	nextUDP, _ := g.selectLocked(N.NetworkUDP)
	if nextUDP != g.selectedOutboundUDP {
		if g.selectedOutboundUDP != nil {
			changedUDP = true
		}
		g.selectedOutboundUDP = nextUDP
	}
	if !changedTCP && !changedUDP {
		return false, nil
	}
	toInterrupt := []*interrupt.Group{g.interruptGroup}
	for _, m := range g.members {
		if changedTCP && m.outbound != nextTCP {
			toInterrupt = append(toInterrupt, m.tcpInterruptGroup)
		}
		if changedUDP && m.outbound != nextUDP {
			toInterrupt = append(toInterrupt, m.udpInterruptGroup)
		}
	}
	return true, toInterrupt
}

func (g *FallbackGroup) shouldKeepProbingWhileIdle() bool {
	g.stateMu.RLock()
	defer g.stateMu.RUnlock()
	return g.shouldKeepProbingWhileIdleRLocked()
}

func (g *FallbackGroup) shouldKeepProbingWhileIdleRLocked() bool {
	if g.pinnedTag != "" {
		return false
	}
	if !g.coldStartDone {
		return true
	}
	var primaryTCP, primaryUDP *fallbackMember
	for _, m := range g.members {
		if primaryTCP == nil && common.Contains(m.outbound.Network(), N.NetworkTCP) {
			primaryTCP = m
		}
		if primaryUDP == nil && common.Contains(m.outbound.Network(), N.NetworkUDP) {
			primaryUDP = m
		}
		if primaryTCP != nil && primaryUDP != nil {
			break
		}
	}
	if primaryTCP != nil && (!g.isUsableRLocked(primaryTCP) || g.selectedOutboundTCP != primaryTCP.outbound) {
		return true
	}
	if primaryUDP != nil && (!g.isUsableRLocked(primaryUDP) || g.selectedOutboundUDP != primaryUDP.outbound) {
		return true
	}
	return false
}

func (g *FallbackGroup) onDialFailure(member *fallbackMember) {
	if member == nil {
		return
	}
	if fails := member.consecutiveDialFail.Add(1); fails >= uint32(g.failTimes) {
		g.triggerFastVerify(member)
	}
}

func (g *FallbackGroup) dialCandidates(network string) (primary *fallbackMember, pinned bool, rescues []*fallbackMember) {
	g.stateMu.RLock()
	defer g.stateMu.RUnlock()

	pinned = g.pinnedTag != ""
	var selected adapter.Outbound
	switch network {
	case N.NetworkTCP:
		selected = g.selectedOutboundTCP
	case N.NetworkUDP:
		selected = g.selectedOutboundUDP
	}
	if selected == nil && !pinned {
		selected, _ = g.selectLocked(network)
	}
	if selected == nil {
		return nil, pinned, nil
	}
	primary = g.memberByTag[selected.Tag()]
	if primary == nil {
		for _, m := range g.members {
			if m.outbound == selected {
				primary = m
				break
			}
		}
	}
	if primary == nil || pinned {
		return primary, pinned, nil
	}

	rescues = make([]*fallbackMember, 0, maxFallbackRescueAttempts)
	// First collect healthy backups in strict priority order.
	for _, m := range g.members {
		if m == primary || !common.Contains(m.outbound.Network(), network) {
			continue
		}
		if g.isUsableRLocked(m) {
			rescues = append(rescues, m)
			if len(rescues) >= maxFallbackRescueAttempts {
				return primary, false, rescues
			}
		}
	}
	// If fewer than maxFallbackRescueAttempts healthy backups exist, include remaining backups.
	for _, m := range g.members {
		if m == primary || !common.Contains(m.outbound.Network(), network) {
			continue
		}
		if g.isUsableRLocked(m) {
			continue
		}
		rescues = append(rescues, m)
		if len(rescues) >= maxFallbackRescueAttempts {
			break
		}
	}
	return primary, false, rescues
}

func (g *FallbackGroup) loopCheck(ticker *time.Ticker, closeChan <-chan struct{}, wakeImmediate bool) {
	probedSinceWake := false
	if wakeImmediate {
		_, _ = g.urlTestInternal(g.ctx, true, false, false)
		probedSinceWake = true
	}
	for {
		select {
		case <-closeChan:
			return
		case <-ticker.C:
		}
		if probedSinceWake && time.Since(g.lastActive.Load()) >= g.idleTimeout && !g.shouldKeepProbingWhileIdle() {
			g.access.Lock()
			if g.ticker == ticker {
				g.ticker.Stop()
				g.ticker = nil
				if g.pause != nil && g.pauseCallback != nil {
					g.pause.UnregisterCallback(g.pauseCallback)
					g.pauseCallback = nil
				}
			}
			g.access.Unlock()
			return
		}
		// [P1-4]: Always pass force=true on interval ticks so healthy #1 is probed every interval.
		_, _ = g.urlTestInternal(g.ctx, true, false, false)
		probedSinceWake = true
	}
}

func (g *FallbackGroup) scheduleRetryIfInitialIncomplete() {
	g.access.Lock()
	started := g.started && !g.closed
	g.access.Unlock()
	if !started || g.ctx.Err() != nil {
		return
	}
	g.stateMu.RLock()
	done := g.coldStartDone
	g.stateMu.RUnlock()
	if done {
		return
	}
	go func() {
		_, _ = g.urlTestInternal(g.ctx, true, true, false)
	}()
}

func (g *FallbackGroup) CheckOutbounds(ctx context.Context, force bool) {
	_, _ = g.urlTestInternal(ctx, force, force, false)
}

func (g *FallbackGroup) URLTest(ctx context.Context) (map[string]uint16, error) {
	return g.urlTestInternal(ctx, true, true, true)
}

func (g *FallbackGroup) urlTest(ctx context.Context, force bool, bypassRecover bool) (map[string]uint16, error) {
	return g.urlTestInternal(ctx, force, bypassRecover, bypassRecover)
}

func (g *FallbackGroup) urlTestInternal(ctx context.Context, force bool, bypassRecover bool, waitIfBusy bool) (map[string]uint16, error) {
	if g == nil {
		return make(map[string]uint16), nil
	}
	if ctx == nil {
		ctx = g.ctx
	}
	if activeMap, ok := ctx.Value(fallbackActiveGroupsKey{}).(map[*FallbackGroup]bool); ok && activeMap[g] {
		return make(map[string]uint16), nil
	}
	if g.ctx.Err() != nil {
		return make(map[string]uint16), g.ctx.Err()
	}
	if ctx.Err() != nil {
		g.scheduleRetryIfInitialIncomplete()
		if waitIfBusy {
			return make(map[string]uint16), ctx.Err()
		}
		return make(map[string]uint16), nil
	}

	g.checkMu.Lock()
	if g.checkRunning {
		g.pendingRecheck = true
		if force {
			g.pendingForce = true
		}
		if bypassRecover {
			g.pendingBypassRecover = true
		}
		waitCh := g.checkWaitCh
		g.checkMu.Unlock()
		if !waitIfBusy || waitCh == nil {
			return make(map[string]uint16), nil
		}
		select {
		case <-waitCh:
			g.checkMu.Lock()
			res := maps.Clone(g.lastBatchDelays)
			g.checkMu.Unlock()
			if res == nil {
				res = make(map[string]uint16)
			}
			return res, nil
		case <-ctx.Done():
			return make(map[string]uint16), ctx.Err()
		case <-g.ctx.Done():
			return make(map[string]uint16), g.ctx.Err()
		}
	}
	g.checkRunning = true
	g.checkWaitCh = make(chan struct{})
	g.checkMu.Unlock()

	res := g.runCheckLoop(ctx, force, bypassRecover)
	if waitIfBusy && ctx.Err() != nil {
		return res, ctx.Err()
	}
	return res, nil
}

func (g *FallbackGroup) runCheckLoop(ctx context.Context, force bool, bypassRecover bool) map[string]uint16 {
	var latest map[string]uint16
	for {
		res, completed := g.executeSingleProbeBatch(ctx, force, bypassRecover)
		if completed {
			latest = res
		}
		g.checkMu.Lock()
		if completed {
			g.lastBatchDelays = maps.Clone(res)
		}
		g.stateMu.RLock()
		needInitialRetry := !completed && !g.coldStartDone && g.ctx.Err() == nil
		g.stateMu.RUnlock()
		if needInitialRetry {
			g.pendingRecheck = true
			g.pendingForce = true
			g.pendingBypassRecover = true
		}
		if !g.pendingRecheck || g.ctx.Err() != nil {
			g.pendingRecheck = false
			g.pendingForce = false
			g.pendingBypassRecover = false
			g.checkRunning = false
			waitCh := g.checkWaitCh
			g.checkWaitCh = nil
			if latest == nil && g.lastBatchDelays != nil {
				latest = maps.Clone(g.lastBatchDelays)
			}
			g.checkMu.Unlock()
			if waitCh != nil {
				close(waitCh)
			}
			if latest == nil {
				return make(map[string]uint16)
			}
			return latest
		}
		force = g.pendingForce
		bypassRecover = g.pendingBypassRecover
		g.pendingRecheck = false
		g.pendingForce = false
		g.pendingBypassRecover = false
		if ctx != g.ctx && ctx.Err() != nil {
			nextForce := force
			nextBypass := bypassRecover
			if latest == nil && g.lastBatchDelays != nil {
				latest = maps.Clone(g.lastBatchDelays)
			}
			g.checkMu.Unlock()
			go g.runCheckLoop(g.ctx, nextForce, nextBypass)
			if latest == nil {
				return make(map[string]uint16)
			}
			return latest
		}
		ctx = g.ctx
		g.checkMu.Unlock()
	}
}

func (g *FallbackGroup) executeSingleProbeBatch(ctx context.Context, force bool, bypassRecover bool) (map[string]uint16, bool) {
	if ctx.Err() != nil || g.ctx.Err() != nil {
		return make(map[string]uint16), false
	}
	parentActive, _ := ctx.Value(fallbackActiveGroupsKey{}).(map[*FallbackGroup]bool)
	nextActive := make(map[*FallbackGroup]bool, len(parentActive)+1)
	maps.Copy(nextActive, parentActive)
	nextActive[g] = true

	batchCtx, batchCancel := context.WithCancel(context.WithValue(g.ctx, fallbackActiveGroupsKey{}, nextActive))
	var stopCaller func() bool
	if ctx != g.ctx {
		stopCaller = context.AfterFunc(ctx, batchCancel)
	}
	defer func() {
		if stopCaller != nil {
			stopCaller()
		}
		batchCancel()
	}()

	b, _ := batch.New(batchCtx, batch.WithConcurrencyNum[any](10))
	var resMu sync.Mutex
	result := make(map[string]uint16, len(g.members))
	outcomes := make(map[string]fallbackProbeOutcome, len(g.members))

	for _, member := range g.members {
		m := member
		g.stateMu.RLock()
		currentlyHealthy := m.healthy
		startGen := m.demoteGen
		g.stateMu.RUnlock()

		b.Go(m.tag, func() (any, error) {
			outcome, nestedDelays := g.probeMember(batchCtx, m, force, bypassRecover, currentlyHealthy, startGen)
			resMu.Lock()
			outcomes[m.tag] = outcome
			if outcome.ok {
				result[m.tag] = outcome.delay
			}
			if len(nestedDelays) > 0 {
				maps.Copy(result, nestedDelays)
			}
			resMu.Unlock()
			return nil, nil
		})
	}
	b.Wait()

	if ctx.Err() != nil || g.ctx.Err() != nil {
		return result, false
	}
	g.evaluateProbeResults(outcomes, bypassRecover)
	return result, true
}

func (g *FallbackGroup) probeMember(ctx context.Context, m *fallbackMember, force bool, bypassRecover bool, currentlyHealthy bool, startGen uint64) (fallbackProbeOutcome, map[string]uint16) {
	detour := m.outbound
	tag := m.tag

	switch nested := detour.(type) {
	case *URLTest:
		var nestedRes map[string]uint16
		if nested.group != nil {
			nestedRes, _ = nested.group.urlTest(ctx, force)
		}
		if ctx.Err() != nil {
			return fallbackProbeOutcome{cancelled: true, startGen: startGen}, nestedRes
		}
		h := g.history.LoadURLTestHistory(RealTag(g.outbound, nested))
		if h == nil {
			return fallbackProbeOutcome{ok: false, startGen: startGen}, nestedRes
		}
		return fallbackProbeOutcome{ok: true, delay: h.Delay, timestamp: h.Time, startGen: startGen}, nestedRes
	case *Fallback:
		var nestedRes map[string]uint16
		if nested.group != nil {
			nestedRes, _ = nested.group.urlTest(ctx, force, bypassRecover)
		}
		if ctx.Err() != nil {
			return fallbackProbeOutcome{cancelled: true, startGen: startGen}, nestedRes
		}
		h := g.history.LoadURLTestHistory(RealTag(g.outbound, nested))
		if h == nil {
			return fallbackProbeOutcome{ok: false, startGen: startGen}, nestedRes
		}
		return fallbackProbeOutcome{ok: true, delay: h.Delay, timestamp: h.Time, startGen: startGen}, nestedRes
	case adapter.OutboundGroup:
		members := common.FilterNotNil(common.Map(nested.All(), func(it string) adapter.Outbound {
			if g.outbound == nil {
				return nil
			}
			out, _ := g.outbound.Outbound(it)
			return out
		}))
		nestedRes := URLTestOutbounds(ctx, g.outbound, g.history, g.logger, members, g.link, g.interval, force)
		if ctx.Err() != nil {
			return fallbackProbeOutcome{cancelled: true, startGen: startGen}, nestedRes
		}
		h := g.history.LoadURLTestHistory(RealTag(g.outbound, nested))
		if h == nil {
			return fallbackProbeOutcome{ok: false, startGen: startGen}, nestedRes
		}
		return fallbackProbeOutcome{ok: true, delay: h.Delay, timestamp: h.Time, startGen: startGen}, nestedRes
	default:
		if !force && currentlyHealthy {
			if h := g.history.LoadURLTestHistory(tag); h != nil && time.Since(h.Time) < g.interval {
				return fallbackProbeOutcome{ok: true, delay: h.Delay, timestamp: h.Time, reusedCache: true, startGen: startGen}, nil
			}
		}
		delay, err := g.probeOutbound(ctx, detour, defaultFallbackProbeTimeout)
		if err != nil {
			if ctx.Err() != nil {
				return fallbackProbeOutcome{cancelled: true, startGen: startGen}, nil
			}
			if g.logger != nil {
				g.logger.Debug("fallback outbound ", tag, " unavailable: ", err)
			}
			g.history.DeleteURLTestHistory(tag)
			return fallbackProbeOutcome{ok: false, startGen: startGen}, nil
		}
		now := time.Now()
		if g.logger != nil {
			g.logger.Debug("fallback outbound ", tag, " available: ", delay, "ms")
		}
		g.history.StoreURLTestHistory(tag, &adapter.URLTestHistory{
			Time:  now,
			Delay: delay,
		})
		return fallbackProbeOutcome{ok: true, delay: delay, timestamp: now, startGen: startGen}, nil
	}
}

func (g *FallbackGroup) probeOutbound(ctx context.Context, detour adapter.Outbound, timeout time.Duration) (uint16, error) {
	testCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	testChan := make(chan urlTestResult, 1)
	go func() {
		delay, testErr := urltest.URLTest(testCtx, g.link, detour)
		testChan <- urlTestResult{delay: delay, err: testErr}
	}()
	select {
	case res := <-testChan:
		return res.delay, res.err
	case <-testCtx.Done():
		return 0, testCtx.Err()
	}
}

func (g *FallbackGroup) evaluateProbeResults(outcomes map[string]fallbackProbeOutcome, bypassRecover bool) {
	g.stateMu.Lock()
	if !g.coldStartDone {
		bypassRecover = true
		g.coldStartDone = true
	}
	var anyHealthyTCPBefore, anyHealthyUDPBefore bool
	for _, m := range g.members {
		if !g.isUsableRLocked(m) {
			continue
		}
		if common.Contains(m.outbound.Network(), N.NetworkTCP) {
			anyHealthyTCPBefore = true
		}
		if common.Contains(m.outbound.Network(), N.NetworkUDP) {
			anyHealthyUDPBefore = true
		}
	}
	var promotedTCP, promotedUDP bool

	for _, m := range g.members {
		outcome, exists := outcomes[m.tag]
		if !exists || outcome.cancelled || outcome.startGen != m.demoteGen {
			continue
		}
		withinDelay := outcome.ok && (g.maxDelay == 0 || outcome.delay <= g.maxDelay)
		if !withinDelay {
			m.healthy = false
			m.degraded = true
			m.consecutiveSuccess = 0
			if outcome.ok {
				m.lastDelay = outcome.delay
				m.lastHistoryTime = outcome.timestamp
			} else {
				m.lastDelay = 0
				m.lastHistoryTime = time.Time{}
			}
			continue
		}
		alreadyCounted := !outcome.timestamp.IsZero() && outcome.timestamp.Equal(m.lastHistoryTime)
		m.lastDelay = outcome.delay
		if !outcome.timestamp.IsZero() {
			m.lastHistoryTime = outcome.timestamp
		}
		m.consecutiveDialFail.Store(0)
		if m.healthy {
			m.degraded = false
			m.consecutiveSuccess = 0
			continue
		}
		supportsTCP := common.Contains(m.outbound.Network(), N.NetworkTCP)
		supportsUDP := common.Contains(m.outbound.Network(), N.NetworkUDP)
		safetyNetImmediate := (!anyHealthyTCPBefore && !promotedTCP && supportsTCP) ||
			(!anyHealthyUDPBefore && !promotedUDP && supportsUDP)
		if bypassRecover || safetyNetImmediate {
			m.healthy = true
			m.degraded = false
			m.consecutiveSuccess = 0
			if supportsTCP {
				promotedTCP = true
			}
			if supportsUDP {
				promotedUDP = true
			}
			continue
		}
		if !outcome.reusedCache && !alreadyCounted {
			m.consecutiveSuccess++
			if m.consecutiveSuccess >= g.recoverTimes {
				m.healthy = true
				m.degraded = false
				m.consecutiveSuccess = 0
			}
		}
	}
	changed, toInterrupt := g.updateSelectionLocked()
	keepProbing := g.shouldKeepProbingWhileIdleRLocked()
	g.stateMu.Unlock()

	if changed {
		g.interruptDeselected(toInterrupt)
	}
	g.notifyUpdated()
	if keepProbing {
		g.ensureDegradedTicker()
	}
}

func (g *FallbackGroup) triggerFastVerify(member *fallbackMember) {
	if member.verifying.Swap(true) {
		return
	}
	go func() {
		defer member.verifying.Store(false)
		if g.ctx.Err() != nil {
			return
		}
		delay, err := g.probeOutbound(g.ctx, member.outbound, defaultFallbackFastVerifyTimeout)
		if g.ctx.Err() != nil {
			return
		}
		now := time.Now()
		realTag := member.tag
		if g.outbound != nil {
			if rt := RealTag(g.outbound, member.outbound); rt != "" {
				realTag = rt
			}
		}
		withinDelay := err == nil && (g.maxDelay == 0 || delay <= g.maxDelay)
		if err != nil {
			g.history.DeleteURLTestHistory(realTag)
		} else {
			g.history.StoreURLTestHistory(realTag, &adapter.URLTestHistory{
				Time:  now,
				Delay: delay,
			})
		}

		g.stateMu.Lock()
		member.consecutiveDialFail.Store(0)
		if !withinDelay {
			member.demoteGen++
			member.healthy = false
			member.degraded = true
			member.consecutiveSuccess = 0
			if err == nil {
				member.lastDelay = delay
				member.lastHistoryTime = now
			} else {
				member.lastDelay = 0
				member.lastHistoryTime = time.Time{}
			}
		} else {
			member.lastDelay = delay
			member.lastHistoryTime = now
		}
		changed, toInterrupt := g.updateSelectionLocked()
		keepProbing := g.shouldKeepProbingWhileIdleRLocked()
		g.stateMu.Unlock()

		if changed {
			g.interruptDeselected(toInterrupt)
			g.notifyUpdated()
		}
		if keepProbing {
			g.ensureDegradedTicker()
		}
	}()
}

func (g *FallbackGroup) PerformUpdateCheck() {
	g.stateMu.Lock()
	var anyHealthyTCPBefore, anyHealthyUDPBefore bool
	for _, m := range g.members {
		if !g.isUsableRLocked(m) {
			continue
		}
		if common.Contains(m.outbound.Network(), N.NetworkTCP) {
			anyHealthyTCPBefore = true
		}
		if common.Contains(m.outbound.Network(), N.NetworkUDP) {
			anyHealthyUDPBefore = true
		}
	}
	var promotedTCP, promotedUDP bool

	for _, m := range g.members {
		realTag := m.tag
		if g.outbound != nil {
			if rt := RealTag(g.outbound, m.outbound); rt != "" {
				realTag = rt
			}
		}
		h := g.history.LoadURLTestHistory(realTag)
		if h == nil {
			if !m.lastHistoryTime.IsZero() || m.lastDelay > 0 {
				m.healthy = false
				m.degraded = true
				m.consecutiveSuccess = 0
				m.lastDelay = 0
				m.lastHistoryTime = time.Time{}
			}
			continue
		}
		if h.Time.Equal(m.lastHistoryTime) {
			continue
		}
		m.lastDelay = h.Delay
		m.lastHistoryTime = h.Time
		if g.maxDelay > 0 && h.Delay > g.maxDelay {
			m.healthy = false
			m.degraded = true
			m.consecutiveSuccess = 0
			continue
		}
		if m.healthy {
			m.degraded = false
			m.consecutiveSuccess = 0
			continue
		}
		supportsTCP := common.Contains(m.outbound.Network(), N.NetworkTCP)
		supportsUDP := common.Contains(m.outbound.Network(), N.NetworkUDP)
		safetyNetImmediate := (!anyHealthyTCPBefore && !promotedTCP && supportsTCP) ||
			(!anyHealthyUDPBefore && !promotedUDP && supportsUDP)
		if safetyNetImmediate {
			m.healthy = true
			m.degraded = false
			m.consecutiveSuccess = 0
			if supportsTCP {
				promotedTCP = true
			}
			if supportsUDP {
				promotedUDP = true
			}
			continue
		}
		m.consecutiveSuccess++
		if m.consecutiveSuccess >= g.recoverTimes {
			m.healthy = true
			m.degraded = false
			m.consecutiveSuccess = 0
		}
	}
	changed, toInterrupt := g.updateSelectionLocked()
	keepProbing := g.shouldKeepProbingWhileIdleRLocked()
	g.stateMu.Unlock()

	if changed {
		g.interruptDeselected(toInterrupt)
		g.notifyUpdated()
	}
	if keepProbing {
		g.ensureDegradedTicker()
	}
}

func (g *FallbackGroup) notifyUpdated() {
	if g.history != nil {
		g.history.NotifyUpdated()
	}
}
