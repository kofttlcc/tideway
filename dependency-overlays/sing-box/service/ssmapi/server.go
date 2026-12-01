package ssmapi

import (
	"context"
	"errors"
	"net"
	"net/http"
	"sync"
	"time"

	"github.com/sagernet/sing-box/adapter"
	boxService "github.com/sagernet/sing-box/adapter/service"
	"github.com/sagernet/sing-box/common/listener"
	"github.com/sagernet/sing-box/common/tls"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/internal/managedfile"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common"
	E "github.com/sagernet/sing/common/exceptions"
	N "github.com/sagernet/sing/common/network"
	aTLS "github.com/sagernet/sing/common/tls"
	"github.com/sagernet/sing/service"

	"github.com/go-chi/chi/v5"
	"golang.org/x/net/http2"
)

func RegisterService(registry *boxService.Registry) {
	boxService.Register[option.SSMAPIServiceOptions](registry, C.TypeSSMAPI, NewService)
}

type Service struct {
	boxService.Adapter
	ctx            context.Context
	cancel         context.CancelFunc
	logger         log.ContextLogger
	listener       *listener.Listener
	tlsConfig      tls.ServerConfig
	httpServer     *http.Server
	traffics       map[string]*TrafficManager
	users          map[string]*UserManager
	cachePath      string
	saveTicker     *time.Ticker
	lastSavedCache []byte
	cacheMutex     sync.Mutex
	managedAccess sync.Mutex
	managedStartAttempted bool
	managedStarted bool
	managedClosing bool
	managedFailure error
	managedErrors []error
	managedWorkers sync.WaitGroup
	managedHandlers sync.WaitGroup
	managedCloseOnce sync.Once
	managedCloseResult error
	managedListenerCloseOnce sync.Once
	managedListenerCloseResult error
}

func NewService(ctx context.Context, logger log.ContextLogger, tag string, options option.SSMAPIServiceOptions) (adapter.Service, error) {
	ctx, cancel := context.WithCancel(ctx)
	chiRouter := chi.NewRouter()
	s := &Service{
		Adapter: boxService.NewAdapter(C.TypeSSMAPI, tag),
		ctx:     ctx,
		cancel:  cancel,
		logger:  logger,
		listener: listener.New(listener.Options{
			Context: ctx,
			Logger:  logger,
			Network: []string{N.NetworkTCP},
			Listen:  options.ListenOptions,
		}),
		httpServer: &http.Server{
			Handler: chiRouter,
		},
		traffics:  make(map[string]*TrafficManager),
		users:     make(map[string]*UserManager),
		cachePath: options.CachePath,
	}
	if managedfile.ReadOnly(ctx) { s.httpServer.Handler = s.managedHandler(chiRouter) }
	inboundManager := service.FromContext[adapter.InboundManager](ctx)
	if options.Servers == nil || options.Servers.Size() == 0 {
		return nil, E.New("missing servers")
	}
	for i, entry := range options.Servers.Entries() {
		inbound, loaded := inboundManager.Get(entry.Value)
		if !loaded {
			return nil, E.New("parse SSM server[", i, "]: inbound ", entry.Value, " not found")
		}
		managedServer, isManaged := inbound.(adapter.ManagedSSMServer)
		if !isManaged {
			return nil, E.New("parse SSM server[", i, "]: inbound/", inbound.Type(), "[", inbound.Tag(), "] is not a SSM server")
		}
		traffic := NewTrafficManager()
		managedServer.SetTracker(traffic)
		user := NewUserManager(managedServer, traffic)
		chiRouter.Route(entry.Key, NewAPIServer(logger, traffic, user).Route)
		s.traffics[entry.Key] = traffic
		s.users[entry.Key] = user
	}
	if options.TLS != nil {
		tlsConfig, err := tls.NewServer(ctx, logger, common.PtrValueOrDefault(options.TLS))
		if err != nil {
			return nil, err
		}
		s.tlsConfig = tlsConfig
	}
	return s, nil
}

func (s *Service) Start(stage adapter.StartStage) error {
	if stage != adapter.StartStateStart {
		return nil
	}
	if managedfile.ReadOnly(s.ctx) { return s.startManaged() }
	err := s.loadCache()
	if err != nil {
		s.logger.Error(E.Cause(err, "load cache"))
	}
	s.saveTicker = time.NewTicker(1 * time.Minute)
	go s.loopSaveCache()
	if s.tlsConfig != nil {
		err = s.tlsConfig.Start()
		if err != nil {
			return E.Cause(err, "create TLS config")
		}
	}
	tcpListener, err := s.listener.ListenTCP()
	if err != nil {
		return err
	}
	if s.tlsConfig != nil {
		if !common.Contains(s.tlsConfig.NextProtos(), http2.NextProtoTLS) {
			s.tlsConfig.SetNextProtos(append([]string{"h2"}, s.tlsConfig.NextProtos()...))
		}
		tcpListener = aTLS.NewListener(tcpListener, s.tlsConfig)
	}
	go func() {
		err = s.httpServer.Serve(tcpListener)
		if err != nil && !errors.Is(err, http.ErrServerClosed) {
			s.logger.Error("serve error: ", err)
		}
	}()
	return nil
}

func (s *Service) loopSaveCache() {
	for {
		select {
		case <-s.ctx.Done():
			return
		case <-s.saveTicker.C:
			err := s.saveCache()
			if err != nil {
				s.logger.Error(E.Cause(err, "save cache"))
			}
		}
	}
}

func (s *Service) Close() error {
	if managedfile.ReadOnly(s.ctx) { return s.closeManaged() }
	if s.cancel != nil {
		s.cancel()
	}
	if s.saveTicker != nil {
		s.saveTicker.Stop()
	}
	err := s.saveCache()
	if err != nil {
		s.logger.Error(E.Cause(err, "save cache"))
	}
	return common.Close(
		common.PtrOrNil(s.httpServer),
		common.PtrOrNil(s.listener),
		s.tlsConfig,
	)
}

// Failed/UNKNOWN protected services retain their original goroutines, listener,
// and first results. Successful or cold no-op closes do not enter this shelf.
var managedSSMFailures = struct {
	sync.Mutex
	services map[*Service]struct{}
}{services: make(map[*Service]struct{})}

func (s *Service) retainManagedFailure() {
	managedSSMFailures.Lock()
	managedSSMFailures.services[s] = struct{}{}
	managedSSMFailures.Unlock()
}

// Caller holds managedAccess. The first failure remains the save/retry barrier.
func (s *Service) recordManagedFailureLocked(err error) {
	if err == nil { return }
	if s.managedFailure == nil { s.managedFailure = err }
	s.managedErrors = append(s.managedErrors, err)
	s.retainManagedFailure()
}

func (s *Service) recordManagedFailure(err error) {
	s.managedAccess.Lock()
	s.recordManagedFailureLocked(err)
	s.managedAccess.Unlock()
}

func (s *Service) startManaged() (result error) {
	s.managedAccess.Lock()
	defer s.managedAccess.Unlock()
	if s.managedFailure != nil { return s.managedFailure }
	if s.managedClosing { return errors.New("protected SSM is closing") }
	if s.managedStartAttempted { return errors.New("protected SSM original start must not be retried") }
	s.managedStartAttempted = true
	completed := false
	defer func() {
		if result != nil { s.recordManagedFailureLocked(result) } else if !completed {
			s.recordManagedFailureLocked(errors.New("protectedSSMStartOutcomeUnknown"))
		}
	}()
	if managedfile.Cold(s.ctx) { return errors.New("protected cold SSM preflight cannot start the live service") }
	if err := s.ctx.Err(); err != nil { return err }
	if err := s.loadCache(); err != nil { return err }
	if s.tlsConfig != nil {
		if err := s.tlsConfig.Start(); err != nil { return E.Cause(err, "create TLS config") }
	}
	tcpListener, err := s.listener.ListenTCP()
	if err != nil { return err }
	// The original Listener owner closes once, including HTTP's deferred Close.
	tcpListener = &managedSSMListener{Listener: tcpListener, closeOriginal: s.closeManagedListener}
	if s.tlsConfig != nil {
		if !common.Contains(s.tlsConfig.NextProtos(), http2.NextProtoTLS) {
			s.tlsConfig.SetNextProtos(append([]string{"h2"}, s.tlsConfig.NextProtos()...))
		}
		tcpListener = aTLS.NewListener(tcpListener, s.tlsConfig)
	}
	if err := s.ctx.Err(); err != nil { return err }
	s.saveTicker = time.NewTicker(1 * time.Minute)
	s.managedStarted = true
	// Add is under the same admission lock used by Close, before either spawn.
	s.managedWorkers.Add(2)
	go func() {
		defer s.managedWorkers.Done()
		s.loopManagedSaveCache()
	}()
	go func() {
		defer s.managedWorkers.Done()
		serveErr := s.httpServer.Serve(tcpListener)
		if serveErr != nil && !errors.Is(serveErr, http.ErrServerClosed) {
			s.recordManagedFailure(serveErr)
			s.cancel()
		}
	}()
	completed = true
	return nil
}

type managedSSMListener struct {
	net.Listener
	closeOriginal func() error
}

func (l *managedSSMListener) Close() error { return l.closeOriginal() }

func (s *Service) closeManagedListener() error {
	s.managedListenerCloseOnce.Do(func() {
		s.managedListenerCloseResult = errors.New("protectedSSMListenerCloseOutcomeUnknown")
		defer func() {
			if s.managedListenerCloseResult != nil { s.recordManagedFailure(s.managedListenerCloseResult) }
		}()
		if s.listener == nil { s.managedListenerCloseResult = nil; return }
		s.managedListenerCloseResult = s.listener.Close()
	})
	return s.managedListenerCloseResult
}

func (s *Service) managedHandler(next http.Handler) http.Handler {
	return http.HandlerFunc(func(writer http.ResponseWriter, request *http.Request) {
		s.managedAccess.Lock()
		if s.managedClosing || s.managedFailure != nil {
			s.managedAccess.Unlock()
			http.Error(writer, "service unavailable", http.StatusServiceUnavailable)
			return
		}
		s.managedHandlers.Add(1)
		s.managedAccess.Unlock()
		defer s.managedHandlers.Done()
		next.ServeHTTP(writer, request)
	})
}

func (s *Service) loopManagedSaveCache() {
	for {
		select {
		case <-s.ctx.Done(): return
		case <-s.saveTicker.C:
			if s.ctx.Err() != nil { return }
			if err := s.saveCache(); err != nil {
				s.recordManagedFailure(err)
				s.cancel()
				return
			}
		}
	}
}

func (s *Service) closeManaged() error {
	s.managedCloseOnce.Do(func() {
		s.managedCloseResult = errors.New("protectedSSMCloseOutcomeUnknown")
		completed := false
		defer func() {
			if !completed { s.recordManagedFailure(s.managedCloseResult) }
		}()
		if s.cancel != nil { s.cancel() }
		s.managedAccess.Lock()
		s.managedClosing = true
		if s.saveTicker != nil { s.saveTicker.Stop() }
		s.managedAccess.Unlock()
		// Stop HTTP/listener first so the original Serve worker can finish.
		var httpErr error
		if s.httpServer != nil { httpErr = s.httpServer.Close() }
		if httpErr != nil { s.recordManagedFailure(httpErr) }
		// The shared first-close helper already records a listener failure.
		_ = s.closeManagedListener()
		s.managedWorkers.Wait()
		s.managedHandlers.Wait()
		tlsErr := common.Close(s.tlsConfig)
		if tlsErr != nil { s.recordManagedFailure(tlsErr) }
		s.managedAccess.Lock()
		shouldSave := s.managedStarted && s.managedFailure == nil && !managedfile.Cold(s.ctx)
		s.managedAccess.Unlock()
		if shouldSave {
			if saveErr := s.saveCache(); saveErr != nil { s.recordManagedFailure(saveErr) }
		}
		s.managedAccess.Lock()
		allErrors := append([]error(nil), s.managedErrors...)
		s.managedAccess.Unlock()
		s.managedCloseResult = errors.Join(allErrors...)
		if s.managedCloseResult != nil { s.retainManagedFailure() }
		completed = true
	})
	return s.managedCloseResult
}
