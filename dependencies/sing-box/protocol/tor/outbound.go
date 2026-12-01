package tor

import (
	"context"
	"errors"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/common/dialer"
	"github.com/sagernet/sing-box/common/proxybridge"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common"
	E "github.com/sagernet/sing/common/exceptions"
	F "github.com/sagernet/sing/common/format"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/protocol/socks"
	"github.com/sagernet/sing/service/filemanager"

	"github.com/cretz/bine/control"
	"github.com/cretz/bine/tor"
)

func RegisterOutbound(registry *outbound.Registry) {
	outbound.Register[option.TorOutboundOptions](registry, C.TypeTor, NewOutbound)
}

type Outbound struct {
	outbound.Adapter
	ctx         context.Context
	logger      logger.ContextLogger
	dialer      N.Dialer
	proxy       *proxybridge.ManagedBridge
	startConf   *tor.StartConf
	options     map[string]string
	events      *control.ManagedSubscription
	instance    *tor.ManagedTor
	socksClient *socks.Client
	mu sync.Mutex
	started, closing bool
	startDone, closeDone, recvDone chan struct{}
	startCancel context.CancelFunc
	closeOnce sync.Once
	firstError, cleanupError error
	closeReceipt outboundCloseReceipt
}

func NewOutbound(ctx context.Context, router adapter.Router, logger log.ContextLogger, tag string, options option.TorOutboundOptions) (adapter.Outbound, error) {
	err := adapter.CheckSecurityFeature(ctx, "Tor outbound")
	if err != nil {
		return nil, err
	}
	if options.Detour != "" || options.NetNs != "" {
		return nil, E.New("managed Tor does not yet support detour or network namespace")
	}
	var startConf tor.StartConf
	startConf.DataDir = os.ExpandEnv(options.DataDirectory)
	if startConf.DataDir != "" {
		startConf.DataDir = filemanager.BasePath(ctx, startConf.DataDir)
	}
	startConf.TempDataDirBase = filemanager.TempPath(ctx)
	if startConf.DataDir != "" {
		dataDirAbs, _ := filepath.Abs(startConf.DataDir)
		geoIPPath := filepath.Join(dataDirAbs, "geoip")
		geoIPInfo, err := filemanager.Stat(ctx, geoIPPath)
		if err == nil && !geoIPInfo.IsDir() && !common.Contains(options.ExtraArgs, "--GeoIPFile") {
			options.ExtraArgs = append(options.ExtraArgs, "--GeoIPFile", geoIPPath)
		}
		geoIP6Path := filepath.Join(dataDirAbs, "geoip6")
		geoIP6Info, err := filemanager.Stat(ctx, geoIP6Path)
		if err == nil && !geoIP6Info.IsDir() && !common.Contains(options.ExtraArgs, "--GeoIPv6File") {
			options.ExtraArgs = append(options.ExtraArgs, "--GeoIPv6File", geoIP6Path)
		}
		torrcFile := filepath.Join(startConf.DataDir, "torrc")
		torrcInfo, err := filemanager.Stat(ctx, torrcFile)
		if err != nil && !os.IsNotExist(err) {
			return nil, err
		} else if err == nil && torrcInfo.IsDir() {
			return nil, E.New("Tor configuration path is a directory: ", torrcFile)
		}
		startConf.TorrcFile = torrcFile
	}
	for _, key := range []string{"Socks5Proxy", "Socks5ProxyUsername", "Socks5ProxyPassword"} {
		if _, exists := options.Options[key]; exists {
			return nil, E.New("managed Tor owns upstream proxy option: ", key)
		}
	}
	startConf.ExtraArgs = options.ExtraArgs
	if options.ExecutablePath != "" {
		startConf.ExePath = options.ExecutablePath
		startConf.ProcessCreator = nil
		startConf.UseEmbeddedControlConn = false
	}
	outboundDialer, err := dialer.New(ctx, options.DialerOptions, false)
	if err != nil {
		return nil, err
	}
	return &Outbound{
		Adapter:   outbound.NewAdapterWithDialerOptions(C.TypeTor, tag, []string{N.NetworkTCP}, options.DialerOptions),
		ctx:       ctx,
		logger:    logger,
		dialer:    outboundDialer,
		startConf: &startConf,
		options:   options.Options,
		startDone: make(chan struct{}), closeDone: make(chan struct{}),
	}, nil
}

func (t *Outbound) Start(stage adapter.StartStage) error {
	if stage != adapter.StartStateStart { return nil }
	t.mu.Lock()
	if t.started || t.closing { t.mu.Unlock(); return E.New("managed Tor outbound already started or closing") }
	t.started = true
	ctx, cancel := context.WithCancel(t.ctx)
	t.startCancel = cancel
	t.mu.Unlock()
	err := t.start(ctx)
	t.mu.Lock()
	if err != nil && t.firstError == nil { t.firstError = err }
	t.mu.Unlock()
	close(t.startDone)
	if err != nil {
		// Preserve the exact startup error. Close owns and retains all additional
		// cleanup results; an incomplete close never erases the original owner.
		t.Close()
	}
	return err
}

var torLogEvents = []control.EventCode{
	control.EventCodeLogDebug,
	control.EventCodeLogErr,
	control.EventCodeLogInfo,
	control.EventCodeLogNotice,
	control.EventCodeLogWarn,
}

func (t *Outbound) start(ctx context.Context) error {
	if err := ctx.Err(); err != nil { return err }
	proxy, err := proxybridge.NewManaged(ctx, t.logger, "proxy", t.dialer)
	t.mu.Lock(); t.proxy = proxy; t.mu.Unlock()
	if err != nil { return err }
	if err = proxy.Start(); err != nil { return err }
	torInstance, err := tor.StartManaged(ctx, t.startConf)
	t.mu.Lock(); t.instance = torInstance; t.mu.Unlock()
	if err != nil { return err }
	if torInstance == nil || torInstance.Controller() == nil { return E.New("managed Tor start has no controller owner") }
	controller := torInstance.Controller()
	events, err := controller.Subscribe(ctx, torLogEvents...)
	t.mu.Lock(); t.events = events; t.mu.Unlock()
	if err != nil { return err }
	if events == nil { return E.New("managed Tor subscription has no owner") }
	t.mu.Lock(); t.recvDone = make(chan struct{}); recvDone := t.recvDone; t.mu.Unlock()
	go func() {
		defer close(recvDone)
		t.recvLoop(events.Events())
		// Unexpected sender termination is an owned shutdown trigger. Do not
		// wait for this same receiver from inside its own goroutine.
		t.beginClose()
	}()
	proxyPort := "127.0.0.1:" + F.ToString(proxy.Port())
	t.logger.Trace("created upstream proxy at ", proxyPort)
	confOptions := []*control.KeyVal{
		control.NewKeyVal("Socks5Proxy", proxyPort),
		control.NewKeyVal("Socks5ProxyUsername", proxy.Username()),
		control.NewKeyVal("Socks5ProxyPassword", proxy.Password()),
	}
	if err = controller.ResetConf(ctx, confOptions...); err != nil { return err }
	for key, value := range t.options {
		if err = controller.SetConf(ctx, control.NewKeyVal(key, value)); err != nil { return err }
	}
	if err = torInstance.EnableNetwork(ctx, true); err != nil { return err }
	info, err := controller.GetInfo(ctx, "net/listeners/socks")
	if err != nil { return err }
	if len(info) != 1 || info[0].Key != "net/listeners/socks" { return E.New("get socks proxy address") }
	t.logger.Trace("obtained tor socks5 address ", info[0].Val)
	client := socks.NewClient(N.SystemDialer, M.ParseSocksaddr(info[0].Val), socks.Version5, "", "")
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.closing { return context.Canceled }
	t.socksClient = client
	return nil
}

func (t *Outbound) recvLoop(events <-chan control.Event) {
	for rawEvent := range events {
		switch event := rawEvent.(type) {
		case *control.LogEvent:
			switch event.Severity {
			case control.EventCodeLogDebug, control.EventCodeLogInfo:
				t.logger.Trace(event.Raw)
			case control.EventCodeLogNotice:
				if strings.Contains(strings.ToLower(event.Raw), "disablenetwork") || strings.Contains(strings.ToLower(event.Raw), "socks listener") {
					t.logger.Trace(event.Raw)
					continue
				}
				t.logger.Info(event.Raw)
			case control.EventCodeLogWarn:
				t.logger.Warn(event.Raw)
			case control.EventCodeLogErr:
				t.logger.Error(event.Raw)
			}
		}
	}
}

type outboundCloseReceipt struct {
	StartJoined, ReceiveJoined bool
	Proxy proxybridge.ManagedCloseReceipt
	Tor tor.ManagedCloseReceipt
	Subscription control.ManagedSubscriptionCloseReceipt
}

func (t *Outbound) beginClose() {
	t.closeOnce.Do(func() {
		t.mu.Lock()
		t.closing = true
		cancel, instance := t.startCancel, t.instance
		t.mu.Unlock()
		// A published process owner must get its original bounded HALT/close
		// sequence before its parent context can kill the child. If acquisition
		// is still pending, cancel startup and retain any late returned owner.
		if instance == nil && cancel != nil { cancel() }
		go t.closeOwned()
	})
}

func (t *Outbound) Close() error {
	t.beginClose()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	var waitErr error
	select {
	case <-t.closeDone:
	case <-ctx.Done(): waitErr = ctx.Err()
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	return errors.Join(t.firstError, t.cleanupError, waitErr)
}

func (t *Outbound) closeOwned() {
	defer close(t.closeDone)
	t.mu.Lock()
	started := t.started
	earlyProxy, earlyInstance := t.proxy, t.instance
	t.mu.Unlock()
	// Signal already-published owners before joining startup: a blocked start
	// must not keep its previously acquired upstream listener alive. These
	// calls only initiate/read each owner's same original close; the final
	// calls below join those original workers and collect retained results.
	stopCtx, stopCancel := context.WithCancel(context.Background())
	stopCancel()
	var signals sync.WaitGroup
	for _, signal := range []func(){
		func() { if earlyProxy != nil { earlyProxy.Close(stopCtx) } },
		func() { if earlyInstance != nil { earlyInstance.Close(stopCtx) } },
	} {
		signals.Add(1)
		go func(f func()) { defer signals.Done(); f() }(signal)
	}
	if started { <-t.startDone }
	signals.Wait()
	t.mu.Lock()
	t.closeReceipt.StartJoined = true
	proxy, instance, events, recvDone := t.proxy, t.instance, t.events, t.recvDone
	t.mu.Unlock()
	// All original owners receive close independently. A stuck process or
	// socket cannot defer the shutdown request to another acquired resource.
	var owners sync.WaitGroup
	owners.Add(2)
	go func() {
		defer owners.Done()
		if proxy == nil { return }
		receipt, err := proxy.Close(context.Background())
		if !receipt.ListenerClosed || !receipt.AcceptJoined || !receipt.ConnectionsJoined || !receipt.WatcherJoined { err = errors.Join(err, E.New("managed Tor proxy cleanup incomplete")) }
		t.mu.Lock(); t.closeReceipt.Proxy = receipt; t.cleanupError = errors.Join(t.cleanupError, err); t.mu.Unlock()
	}()
	go func() {
		defer owners.Done()
		if instance == nil { return }
		receipt, err := instance.Close(context.Background())
		if !receipt.ProcessJoined || !receipt.ControlJoined || !receipt.FilesClosed { err = errors.Join(err, E.New("managed Tor owner cleanup incomplete")) }
		t.mu.Lock(); t.closeReceipt.Tor = receipt; t.cleanupError = errors.Join(t.cleanupError, err); t.mu.Unlock()
	}()
	owners.Wait()
	// Controller shutdown owns stopping its senders. Unsubscribing before that
	// point would issue SETEVENTS and race HALT; a canceled context would turn
	// that into a real command failure rather than a mere close signal.
	if events != nil {
		receipt, err := events.Close(context.Background())
		if !receipt.SenderJoined || !receipt.ChannelClosed { err = errors.Join(err, E.New("managed Tor subscription cleanup incomplete")) }
		t.mu.Lock()
		t.closeReceipt.Subscription = receipt
		if t.firstError == nil { t.firstError = receipt.FirstError }
		t.cleanupError = errors.Join(t.cleanupError, err)
		t.mu.Unlock()
	}
	if recvDone != nil { <-recvDone }
	t.mu.Lock(); t.closeReceipt.ReceiveJoined = true; cancel := t.startCancel; t.mu.Unlock()
	if cancel != nil { cancel() }
}

func (t *Outbound) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	t.logger.InfoContext(ctx, "outbound connection to ", destination)
	t.mu.Lock(); client, closing := t.socksClient, t.closing; t.mu.Unlock()
	if closing || client == nil { return nil, E.New("managed Tor outbound is not ready") }
	return client.DialContext(ctx, network, destination)
}

func (t *Outbound) ListenPacket(ctx context.Context, destination M.Socksaddr) (net.PacketConn, error) {
	return nil, os.ErrInvalid
}
