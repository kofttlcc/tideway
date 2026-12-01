package dialer

import (
	"context"
	"net"
	"time"

	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/internal/torlifecycle"
	"github.com/sagernet/sing/common"
	"github.com/sagernet/sing/common/control"
	E "github.com/sagernet/sing/common/exceptions"
	N "github.com/sagernet/sing/common/network"
)

func (d *DefaultDialer) dialParallelInterface(ctx context.Context, dialer net.Dialer, network string, addr string, strategy C.NetworkStrategy, interfaceType []C.InterfaceType, fallbackInterfaceType []C.InterfaceType, fallbackDelay time.Duration) (net.Conn, bool, error) {
	managed := torlifecycle.Managed(ctx)
	primaryInterfaces, fallbackInterfaces := selectInterfaces(d.networkManager, strategy, interfaceType, fallbackInterfaceType)
	if len(primaryInterfaces)+len(fallbackInterfaces) == 0 {
		return nil, false, E.New("no available network interface")
	}
	defaultInterface := d.networkManager.InterfaceMonitor().DefaultInterface()
	if len(primaryInterfaces)+len(fallbackInterfaces) == 1 {
		var (
			iif     adapter.NetworkInterface
			primary bool
		)
		if len(primaryInterfaces) == 1 {
			iif = primaryInterfaces[0]
			primary = true
		} else {
			iif = fallbackInterfaces[0]
		}
		perNetDialer := dialer
		if defaultInterface == nil || iif.Index != defaultInterface.Index {
			perNetDialer.Control = control.Append(perNetDialer.Control, control.BindToInterface(nil, iif.Name, iif.Index))
		}
		conn, err := perNetDialer.DialContext(ctx, network, addr)
		if managed {
			// Preserve an acquired socket even when DialContext also reports an
			// error. Its original first Close belongs to this same Tor scope.
			conn = torlifecycle.OwnConn(ctx, conn)
			if err != nil && conn != nil { conn.Close() }
		}
		if err != nil {
			return nil, false, E.Cause(err, "dial ", iif.Name, " (", iif.Index, ")")
		}
		return conn, primary, nil
	}
	if fallbackDelay == 0 {
		fallbackDelay = N.DefaultFallbackDelay
	}
	returned := make(chan struct{})
	defer close(returned)
	type dialResult struct {
		net.Conn
		error
		primary bool
	}
	results := make(chan dialResult) // unbuffered
	startRacer := func(ctx context.Context, primary bool, iif adapter.NetworkInterface) {
		perNetDialer := dialer
		if defaultInterface == nil || iif.Index != defaultInterface.Index {
			perNetDialer.Control = control.Append(perNetDialer.Control, control.BindToInterface(nil, iif.Name, iif.Index))
		}
		conn, err := perNetDialer.DialContext(ctx, network, addr)
		if managed {
			// Preserve an acquired socket even when DialContext also reports an
			// error. Its original first Close belongs to this same Tor scope.
			conn = torlifecycle.OwnConn(ctx, conn)
			if err != nil && conn != nil { conn.Close() }
		}
		if err != nil {
			select {
			case results <- dialResult{error: E.Cause(err, "dial ", iif.Name, " (", iif.Index, ")"), primary: primary}:
			case <-returned:
			}
		} else {
			select {
			case results <- dialResult{Conn: conn, primary: primary}:
			case <-returned:
				conn.Close()
			}
		}
	}
	launchRacer := func(racerCtx context.Context, primary bool, iif adapter.NetworkInterface) bool {
		if !managed { go startRacer(racerCtx, primary, iif); return true }
		finish, admitted := torlifecycle.Begin(racerCtx)
		if !admitted { return false }
		// Register before the goroutine exists. Winning publication can return
		// early, but a losing dial and its original socket Close remain owned.
		go func() { defer finish(); startRacer(racerCtx, primary, iif) }()
		return true
	}
	primaryCtx, primaryCancel := context.WithCancel(ctx)
	defer primaryCancel()
	for _, iif := range primaryInterfaces {
		if !launchRacer(primaryCtx, true, iif) { return nil, false, context.Canceled }
	}
	var (
		fallbackTimer *time.Timer
		fallbackChan  <-chan time.Time
	)
	if len(fallbackInterfaces) > 0 {
		fallbackTimer = time.NewTimer(fallbackDelay)
		defer fallbackTimer.Stop()
		fallbackChan = fallbackTimer.C
	}
	var errors []error
	for {
		select {
		case <-fallbackChan:
			fallbackCtx, fallbackCancel := context.WithCancel(ctx)
			defer fallbackCancel()
			for _, iif := range fallbackInterfaces {
				if !launchRacer(fallbackCtx, false, iif) { return nil, false, context.Canceled }
			}
		case res := <-results:
			if res.error == nil {
				return res.Conn, res.primary, nil
			}
			errors = append(errors, res.error)
			if len(errors) == len(primaryInterfaces)+len(fallbackInterfaces) {
				return nil, false, E.Errors(errors...)
			}
			if res.primary && fallbackTimer != nil && fallbackTimer.Stop() {
				fallbackTimer.Reset(0)
			}
		}
	}
}

func (d *DefaultDialer) dialParallelInterfaceFastFallback(ctx context.Context, dialer net.Dialer, network string, addr string, strategy C.NetworkStrategy, interfaceType []C.InterfaceType, fallbackInterfaceType []C.InterfaceType, fallbackDelay time.Duration, resetFastFallback func(time.Time)) (net.Conn, bool, error) {
	managed := torlifecycle.Managed(ctx)
	primaryInterfaces, fallbackInterfaces := selectInterfaces(d.networkManager, strategy, interfaceType, fallbackInterfaceType)
	if len(primaryInterfaces)+len(fallbackInterfaces) == 0 {
		return nil, false, E.New("no available network interface")
	}
	defaultInterface := d.networkManager.InterfaceMonitor().DefaultInterface()
	if len(primaryInterfaces)+len(fallbackInterfaces) == 1 {
		var (
			iif     adapter.NetworkInterface
			primary bool
		)
		if len(primaryInterfaces) == 1 {
			iif = primaryInterfaces[0]
			primary = true
		} else {
			iif = fallbackInterfaces[0]
		}
		perNetDialer := dialer
		if defaultInterface == nil || iif.Index != defaultInterface.Index {
			perNetDialer.Control = control.Append(perNetDialer.Control, control.BindToInterface(nil, iif.Name, iif.Index))
		}
		conn, err := perNetDialer.DialContext(ctx, network, addr)
		if managed {
			// Preserve an acquired socket even when DialContext also reports an
			// error. Its original first Close belongs to this same Tor scope.
			conn = torlifecycle.OwnConn(ctx, conn)
			if err != nil && conn != nil { conn.Close() }
		}
		if err != nil {
			return nil, false, E.Cause(err, "dial ", iif.Name, " (", iif.Index, ")")
		}
		return conn, primary, nil
	}
	if fallbackDelay == 0 {
		fallbackDelay = N.DefaultFallbackDelay
	}
	returned := make(chan struct{})
	defer close(returned)
	type dialResult struct {
		net.Conn
		error
		primary bool
	}
	startAt := time.Now()
	results := make(chan dialResult) // unbuffered
	startRacer := func(ctx context.Context, primary bool, iif adapter.NetworkInterface) {
		perNetDialer := dialer
		if defaultInterface == nil || iif.Index != defaultInterface.Index {
			perNetDialer.Control = control.Append(perNetDialer.Control, control.BindToInterface(nil, iif.Name, iif.Index))
		}
		conn, err := perNetDialer.DialContext(ctx, network, addr)
		if managed {
			// Preserve an acquired socket even when DialContext also reports an
			// error. Its original first Close belongs to this same Tor scope.
			conn = torlifecycle.OwnConn(ctx, conn)
			if err != nil && conn != nil { conn.Close() }
		}
		if err != nil {
			select {
			case results <- dialResult{error: E.Cause(err, "dial ", iif.Name, " (", iif.Index, ")"), primary: primary}:
			case <-returned:
			}
		} else {
			select {
			case results <- dialResult{Conn: conn, primary: primary}:
			case <-returned:
				if primary && time.Since(startAt) <= fallbackDelay {
					resetFastFallback(time.Time{})
				}
				conn.Close()
			}
		}
	}
	launchRacer := func(racerCtx context.Context, primary bool, iif adapter.NetworkInterface) bool {
		if !managed { go startRacer(racerCtx, primary, iif); return true }
		finish, admitted := torlifecycle.Begin(racerCtx)
		if !admitted { return false }
		// Register before the goroutine exists. Winning publication can return
		// early, but a losing dial and its original socket Close remain owned.
		go func() { defer finish(); startRacer(racerCtx, primary, iif) }()
		return true
	}
	for _, iif := range primaryInterfaces {
		if !launchRacer(ctx, true, iif) { return nil, false, context.Canceled }
	}
	fallbackCtx, fallbackCancel := context.WithCancel(ctx)
	defer fallbackCancel()
	for _, iif := range fallbackInterfaces {
		if !launchRacer(fallbackCtx, false, iif) { return nil, false, context.Canceled }
	}
	var errors []error
	for res := range results {
		if res.error == nil {
			return res.Conn, res.primary, nil
		}
		errors = append(errors, res.error)
		if len(errors) == len(primaryInterfaces)+len(fallbackInterfaces) {
			return nil, false, E.Errors(errors...)
		}
	}
	return nil, false, E.Errors(errors...)
}

func (d *DefaultDialer) listenSerialInterfacePacket(ctx context.Context, listener net.ListenConfig, network string, addr string, strategy C.NetworkStrategy, interfaceType []C.InterfaceType, fallbackInterfaceType []C.InterfaceType, fallbackDelay time.Duration) (net.PacketConn, error) {
	primaryInterfaces, fallbackInterfaces := selectInterfaces(d.networkManager, strategy, interfaceType, fallbackInterfaceType)
	if len(primaryInterfaces)+len(fallbackInterfaces) == 0 {
		return nil, E.New("no available network interface")
	}
	defaultInterface := d.networkManager.InterfaceMonitor().DefaultInterface()
	var errors []error
	for _, primaryInterface := range primaryInterfaces {
		perNetListener := listener
		if defaultInterface == nil || primaryInterface.Index != defaultInterface.Index {
			perNetListener.Control = control.Append(perNetListener.Control, control.BindToInterface(nil, primaryInterface.Name, primaryInterface.Index))
		}
		conn, err := perNetListener.ListenPacket(ctx, network, addr)
		if err == nil {
			return conn, nil
		}
		errors = append(errors, E.Cause(err, "listen ", primaryInterface.Name, " (", primaryInterface.Index, ")"))
	}
	for _, fallbackInterface := range fallbackInterfaces {
		perNetListener := listener
		if defaultInterface == nil || fallbackInterface.Index != defaultInterface.Index {
			perNetListener.Control = control.Append(perNetListener.Control, control.BindToInterface(nil, fallbackInterface.Name, fallbackInterface.Index))
		}
		conn, err := perNetListener.ListenPacket(ctx, network, addr)
		if err == nil {
			return conn, nil
		}
		errors = append(errors, E.Cause(err, "listen ", fallbackInterface.Name, " (", fallbackInterface.Index, ")"))
	}
	return nil, E.Errors(errors...)
}

func selectInterfaces(networkManager adapter.NetworkManager, strategy C.NetworkStrategy, interfaceType []C.InterfaceType, fallbackInterfaceType []C.InterfaceType) (primaryInterfaces []adapter.NetworkInterface, fallbackInterfaces []adapter.NetworkInterface) {
	interfaces := networkManager.NetworkInterfaces()
	myInterfaces := networkManager.InterfaceMonitor().MyInterfaces()
	if len(myInterfaces) > 0 {
		interfaces = common.Filter(interfaces, func(it adapter.NetworkInterface) bool {
			return !common.Contains(myInterfaces, it.Name)
		})
	}
	switch strategy {
	case C.NetworkStrategyDefault:
		if len(interfaceType) == 0 {
			defaultIf := networkManager.InterfaceMonitor().DefaultInterface()
			if defaultIf != nil {
				for _, iif := range interfaces {
					if iif.Index == defaultIf.Index {
						primaryInterfaces = append(primaryInterfaces, iif)
					}
				}
			} else {
				primaryInterfaces = interfaces
			}
		} else {
			primaryInterfaces = common.Filter(interfaces, func(it adapter.NetworkInterface) bool {
				return common.Contains(interfaceType, it.Type)
			})
		}
	case C.NetworkStrategyHybrid:
		if len(interfaceType) == 0 {
			primaryInterfaces = interfaces
		} else {
			primaryInterfaces = common.Filter(interfaces, func(it adapter.NetworkInterface) bool {
				return common.Contains(interfaceType, it.Type)
			})
		}
	case C.NetworkStrategyFallback:
		if len(interfaceType) == 0 {
			defaultIf := networkManager.InterfaceMonitor().DefaultInterface()
			if defaultIf != nil {
				for _, iif := range interfaces {
					if iif.Index == defaultIf.Index {
						primaryInterfaces = append(primaryInterfaces, iif)
						break
					}
				}
			} else {
				primaryInterfaces = interfaces
			}
		} else {
			primaryInterfaces = common.Filter(interfaces, func(it adapter.NetworkInterface) bool {
				return common.Contains(interfaceType, it.Type)
			})
		}
		if len(fallbackInterfaceType) == 0 {
			fallbackInterfaces = common.Filter(interfaces, func(it adapter.NetworkInterface) bool {
				return !common.Any(primaryInterfaces, func(iif adapter.NetworkInterface) bool {
					return it.Index == iif.Index
				})
			})
		} else {
			fallbackInterfaces = common.Filter(interfaces, func(iif adapter.NetworkInterface) bool {
				return common.Contains(fallbackInterfaceType, iif.Type)
			})
		}
	}
	return primaryInterfaces, fallbackInterfaces
}
