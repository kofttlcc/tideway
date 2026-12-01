package route

import (
	"context"
	"errors"
	"net/netip"
	"runtime"
	"strings"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/process"
)

type processCacheKey struct {
	Network     string
	Source      netip.AddrPort
	Destination netip.AddrPort
}

type processCacheEntry struct {
	result *adapter.ConnectionOwner
	err    error
}

func (r *Router) findProcessInfoCached(ctx context.Context, network string, source netip.AddrPort, destination netip.AddrPort) (*adapter.ConnectionOwner, error) {
	if runtime.GOOS == "darwin" {
		return process.FindProcessInfo(r.processSearcher, ctx, network, source, destination)
	}
	key := processCacheKey{
		Network:     network,
		Source:      source,
		Destination: destination,
	}
	if entry, ok := r.processCache.Get(key); ok {
		return entry.result, entry.err
	}
	result, err := process.FindProcessInfo(r.processSearcher, ctx, network, source, destination)
	r.processCache.Add(key, processCacheEntry{result: result, err: err})
	return result, err
}

func isPrincipalOrPermissionProcessError(err error) bool {
	if err == nil {
		return false
	}
	msg := strings.ToLower(err.Error())
	return strings.Contains(msg, "principal") ||
		strings.Contains(msg, "eperm") ||
		strings.Contains(msg, "eacces") ||
		strings.Contains(msg, "operation not permitted") ||
		strings.Contains(msg, "permission denied")
}

func (r *Router) searchProcessInfo(ctx context.Context, metadata *adapter.InboundContext) {
	if r.processSearcher == nil || metadata.ProcessInfo != nil || !r.isLocalSource(metadata.Source.Addr) {
		return
	}
	var originDestination netip.AddrPort
	lookupNetwork := metadata.Network
	if metadata.ProcessLookupDestination.IsIP() && (metadata.ProcessLookupNetwork == "tcp" || metadata.ProcessLookupNetwork == "udp") {
		originDestination = metadata.ProcessLookupDestination.AddrPort()
		lookupNetwork = metadata.ProcessLookupNetwork
	} else if metadata.OriginDestination.IsIP() {
		originDestination = metadata.OriginDestination.AddrPort()
	} else if metadata.Destination.IsIP() {
		originDestination = metadata.Destination.AddrPort()
	}
	processInfo, err := r.findProcessInfoCached(ctx, lookupNetwork, metadata.Source.AddrPort(), originDestination)
	if err != nil {
		if errors.Is(err, process.ErrNotFound) {
			r.logger.InfoContext(ctx, "failed to search process: ", err)
		} else if isPrincipalOrPermissionProcessError(err) {
			r.logger.ErrorContext(ctx, "failed to search process (principal/permission): ", err)
		} else {
			r.logger.WarnContext(ctx, "failed to search process: ", err)
		}
		return
	}
	metadata.ProcessInfo = processInfo
	if processInfo.ProcessPath != "" {
		if processInfo.UserName != "" {
			r.logger.InfoContext(ctx, "found process path: ", processInfo.ProcessPath, ", user: ", processInfo.UserName)
		} else if processInfo.UserId != -1 {
			r.logger.InfoContext(ctx, "found process path: ", processInfo.ProcessPath, ", user id: ", processInfo.UserId)
		} else {
			r.logger.InfoContext(ctx, "found process path: ", processInfo.ProcessPath)
		}
		return
	}
	if len(processInfo.AndroidPackageNames) > 0 {
		r.logger.InfoContext(ctx, "found package name: ", strings.Join(processInfo.AndroidPackageNames, ", "))
		return
	}
	if processInfo.UserId != -1 {
		if processInfo.UserName != "" {
			r.logger.InfoContext(ctx, "found user: ", processInfo.UserName)
		} else {
			r.logger.InfoContext(ctx, "found user id: ", processInfo.UserId)
		}
	}
}

func (r *Router) isLocalSource(source netip.Addr) bool {
	source = source.Unmap()
	if !source.IsValid() {
		return false
	}
	if source.IsLoopback() {
		return true
	}
	if r.platformInterface != nil {
		for _, addr := range r.platformInterface.MyInterfaceAddress() {
			if addr.Unmap() == source {
				return true
			}
		}
	}
	if r.network != nil && r.network.InterfaceFinder() != nil {
		for _, netInterface := range r.network.InterfaceFinder().Interfaces() {
			for _, prefix := range netInterface.Addresses {
				if prefix.Addr().Unmap() == source {
					return true
				}
			}
		}
	}
	return false
}
