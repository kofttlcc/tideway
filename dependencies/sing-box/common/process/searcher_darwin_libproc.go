//go:build darwin && cgo

package process

/*
#cgo LDFLAGS: -lbsm
#include "socket_owner.h"
#include <sys/socket.h>
#include <sys/proc_info.h>
*/
import "C"

import (
	"bytes"
	"context"
	"net/netip"
	"sync"
	"time"
	"unsafe"

	"github.com/sagernet/sing-box/adapter"
	N "github.com/sagernet/sing/common/network"
)

const libprocInventoryTTL = 25 * time.Millisecond

type libprocCandidateKey struct {
	pid int32
	obj uint64
	gen uint64
}

type libprocSocketEntry struct {
	pid        int32
	fd         int32
	family     int32
	udp        bool
	vflag      uint8
	localPort  uint16
	remotePort uint16
	local4     [4]byte
	remote4    [4]byte
	local6     [16]byte
	remote6    [16]byte
	socketObj  uint64
	socketGen  uint64
}

type libprocSnapshot struct {
	seq        uint64
	startedAt  time.Time
	finishedAt time.Time

	pidCheckMu sync.Mutex
	lastPidChk time.Time

	mu     sync.RWMutex
	pids   []C.pid_t
	byPort map[uint16][]libprocSocketEntry
}

type libprocSweep struct {
	seq       uint64
	startedAt time.Time
	done      chan struct{}
	snap      *libprocSnapshot
	failed    bool
}

type libprocInventoryState struct {
	mu       sync.Mutex
	nextSeq  uint64
	latest   *libprocSnapshot
	inFlight *libprocSweep
}

var sharedLibprocInventory libprocInventoryState

func resetDarwinLibprocCache() {
	sharedLibprocInventory.mu.Lock()
	sharedLibprocInventory.latest = nil
	sharedLibprocInventory.mu.Unlock()
}

func appendLibprocEntries(byPort map[uint16][]libprocSocketEntry, ptr *C.xiliu_socket_entry, count int) {
	if ptr == nil || count <= 0 {
		return
	}
	slice := unsafe.Slice(ptr, count)
	for i := range slice {
		ce := &slice[i]
		var e libprocSocketEntry
		e.pid = int32(ce.pid)
		e.fd = int32(ce.fd)
		e.family = int32(ce.family)
		e.udp = ce.udp != 0
		e.vflag = uint8(ce.vflag)
		e.localPort = uint16(ce.local_port)
		e.remotePort = uint16(ce.remote_port)
		copy(e.local4[:], unsafe.Slice((*byte)(unsafe.Pointer(&ce.local4[0])), 4))
		copy(e.remote4[:], unsafe.Slice((*byte)(unsafe.Pointer(&ce.remote4[0])), 4))
		copy(e.local6[:], unsafe.Slice((*byte)(unsafe.Pointer(&ce.local6[0])), 16))
		copy(e.remote6[:], unsafe.Slice((*byte)(unsafe.Pointer(&ce.remote6[0])), 16))
		e.socketObj = uint64(ce.socket_object)
		e.socketGen = uint64(ce.socket_generation)
		byPort[e.localPort] = append(byPort[e.localPort], e)
	}
}

func (s *libprocSnapshot) refreshNewPIDs(budget time.Duration) {
	s.pidCheckMu.Lock()
	defer s.pidCheckMu.Unlock()

	if time.Since(s.lastPidChk) < 500*time.Microsecond {
		return
	}

	s.mu.RLock()
	knownPids := s.pids
	s.mu.RUnlock()

	var pidPtr *C.pid_t
	if len(knownPids) > 0 {
		pidPtr = &knownPids[0]
	}
	var outEntries *C.xiliu_socket_entry
	var outCount C.int
	var outAllPids *C.pid_t
	var outAllPidCount C.int
	var hadNew C.int

	ok := C.xiliu_scan_extra_pids(C.uint64_t(budget.Nanoseconds()), pidPtr, C.int(len(knownPids)), &outEntries, &outCount, &outAllPids, &outAllPidCount, &hadNew)
	if ok == 1 {
		s.lastPidChk = time.Now()
		if hadNew != 0 {
			var nextPids []C.pid_t
			if outAllPids != nil && outAllPidCount > 0 {
				rawPids := unsafe.Slice(outAllPids, int(outAllPidCount))
				nextPids = make([]C.pid_t, len(rawPids))
				copy(nextPids, rawPids)
			}
			s.mu.Lock()
			appendLibprocEntries(s.byPort, outEntries, int(outCount))
			s.pids = nextPids
			s.mu.Unlock()
		}
	}
	C.xiliu_free_inventory(outEntries, outAllPids)
}

func (s *libprocSnapshot) matchCandidates(udp bool, source, destination netip.AddrPort) []libprocSocketEntry {
	ipv6 := source.Addr().Is6()
	srcBytes := source.Addr().AsSlice()
	hasDst := destination.IsValid()
	var dstBytes []byte
	var dstPort uint16
	if hasDst {
		dstBytes = destination.Addr().AsSlice()
		dstPort = destination.Port()
	}
	var zero16 [16]byte
	size := 4
	if ipv6 {
		size = 16
	}

	s.mu.RLock()
	entries := s.byPort[source.Port()]
	var out []libprocSocketEntry
	var seen map[libprocCandidateKey]struct{}
	for _, e := range entries {
		if e.udp != udp {
			continue
		}
		if ipv6 {
			if e.family != C.AF_INET6 || (e.vflag&C.INI_IPV6) == 0 {
				continue
			}
			local := e.local6[:]
			remote := e.remote6[:]
			unconnected := udp && e.remotePort == 0 && bytes.Equal(remote, zero16[:16])
			if !bytes.Equal(local, srcBytes) && !(unconnected && bytes.Equal(local, zero16[:16])) {
				continue
			}
			if hasDst && (e.remotePort != dstPort || !bytes.Equal(remote, dstBytes)) && !unconnected {
				continue
			}
		} else {
			if (e.family != C.AF_INET && e.family != C.AF_INET6) || (e.vflag&C.INI_IPV4) == 0 {
				continue
			}
			local := e.local4[:]
			remote := e.remote4[:]
			unconnected := udp && e.remotePort == 0 && bytes.Equal(remote, zero16[:size])
			if !bytes.Equal(local, srcBytes) && !(unconnected && bytes.Equal(local, zero16[:size])) {
				continue
			}
			if hasDst && (e.remotePort != dstPort || !bytes.Equal(remote, dstBytes)) && !unconnected {
				continue
			}
		}
		key := libprocCandidateKey{pid: e.pid, obj: e.socketObj, gen: e.socketGen}
		if seen == nil {
			seen = make(map[libprocCandidateKey]struct{}, 2)
		}
		if _, dup := seen[key]; dup {
			continue
		}
		seen[key] = struct{}{}
		out = append(out, e)
	}
	s.mu.RUnlock()
	return out
}

func (c *libprocInventoryState) acquireSnapshot(ctx context.Context, minSeq uint64, deadline time.Time) (*libprocSnapshot, bool, error) {
	for {
		remaining := time.Until(deadline)
		if remaining <= 0 {
			return nil, false, ErrNotFound
		}
		if err := ctx.Err(); err != nil {
			return nil, false, err
		}

		c.mu.Lock()
		if c.latest != nil &&
			c.latest.seq > minSeq &&
			time.Since(c.latest.finishedAt) < libprocInventoryTTL {
			snap := c.latest
			c.mu.Unlock()
			snap.refreshNewPIDs(remaining)
			return snap, true, nil
		}

		if c.inFlight != nil {
			sweep := c.inFlight
			c.mu.Unlock()
			timer := time.NewTimer(remaining)
			select {
			case <-sweep.done:
				timer.Stop()
			case <-ctx.Done():
				timer.Stop()
				return nil, false, ctx.Err()
			case <-timer.C:
				return nil, false, ErrNotFound
			}
			if !sweep.failed && sweep.snap != nil && sweep.snap.seq > minSeq {
				return sweep.snap, false, nil
			}
			if sweep.failed && sweep.seq > minSeq {
				if minSeq == 0 && time.Until(deadline) > 0 {
					minSeq = sweep.seq
					continue
				}
				return nil, false, ErrNotFound
			}
			continue
		}

		c.nextSeq++
		seq := c.nextSeq
		sweep := &libprocSweep{
			seq:       seq,
			startedAt: time.Now(),
			done:      make(chan struct{}),
		}
		c.inFlight = sweep
		c.mu.Unlock()

		var outEntries *C.xiliu_socket_entry
		var outCount C.int
		var outPids *C.pid_t
		var outPidCount C.int
		const libprocSharedSweepBudget = 750 * time.Millisecond
		scanBudget := libprocSharedSweepBudget
		if rem := time.Until(deadline); rem > scanBudget {
			scanBudget = rem
		}
		ok := C.xiliu_socket_inventory(C.uint64_t(scanBudget.Nanoseconds()), &outEntries, &outCount, &outPids, &outPidCount)
		if ok == 1 {
			byPort := make(map[uint16][]libprocSocketEntry, int(outCount))
			appendLibprocEntries(byPort, outEntries, int(outCount))
			var pids []C.pid_t
			if outPids != nil && outPidCount > 0 {
				rawPids := unsafe.Slice(outPids, int(outPidCount))
				pids = make([]C.pid_t, len(rawPids))
				copy(pids, rawPids)
			}
			C.xiliu_free_inventory(outEntries, outPids)
			sweep.snap = &libprocSnapshot{
				seq:        seq,
				startedAt:  sweep.startedAt,
				finishedAt: time.Now(),
				lastPidChk: time.Now(),
				pids:       pids,
				byPort:     byPort,
			}
		} else {
			C.xiliu_free_inventory(outEntries, outPids)
			sweep.failed = true
		}

		c.mu.Lock()
		if sweep.snap != nil {
			c.latest = sweep.snap
		}
		if c.inFlight == sweep {
			c.inFlight = nil
		}
		close(sweep.done)
		c.mu.Unlock()

		if sweep.failed {
			return nil, false, ErrNotFound
		}
		return sweep.snap, false, nil
	}
}

// Coalesced singleflight kernel inventory + per-socket audit/generation verification.
func findDarwinLibprocOwner(ctx context.Context, network string, source, destination netip.AddrPort) (*adapter.ConnectionOwner, error) {
	network = N.NetworkName(network)
	if (network != "tcp" && network != "udp") || !source.IsValid() || source.Port() == 0 || source.Addr().Zone() != "" || destination.Addr().Zone() != "" {
		return nil, ErrNotFound
	}
	source = normalizeDarwinAddrPort(source)
	destination = normalizeDarwinAddrPort(destination)
	if destination.IsValid() && source.Addr().BitLen() != destination.Addr().BitLen() {
		return nil, ErrNotFound
	}
	budget := 1000 * time.Millisecond
	if ctxDeadline, ok := ctx.Deadline(); ok && time.Until(ctxDeadline) < budget {
		budget = time.Until(ctxDeadline)
	}
	if budget <= 0 {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		return nil, ErrNotFound
	}
	lookupStart := time.Now()
	deadline := lookupStart.Add(budget)

	udp := network == "udp"
	var q C.xiliu_socket_query
	if udp {
		q.udp = 1
	}
	if source.Addr().Is6() {
		q.ipv6 = 1
	}
	q.local_port = C.uint16_t(source.Port())
	copy(unsafe.Slice((*byte)(unsafe.Pointer(&q.local[0])), 16), source.Addr().AsSlice())
	if destination.IsValid() {
		q.destination = 1
		q.remote_port = C.uint16_t(destination.Port())
		copy(unsafe.Slice((*byte)(unsafe.Pointer(&q.remote[0])), 16), destination.Addr().AsSlice())
	}

	var minSeq uint64
	retriedFresh := false

	for {
		snap, fromCache, err := sharedLibprocInventory.acquireSnapshot(ctx, minSeq, deadline)
		if err != nil {
			return nil, err
		}
		cands := snap.matchCandidates(udp, source, destination)
		if len(cands) == 0 {
			if !retriedFresh && (fromCache || snap.startedAt.Before(lookupStart)) {
				minSeq = snap.seq
				retriedFresh = true
				continue
			}
			return nil, ErrNotFound
		}
		if len(cands) > 1 {
			if !retriedFresh {
				minSeq = snap.seq
				retriedFresh = true
				continue
			}
			var liveOwner *adapter.ConnectionOwner
			liveCount := 0
			for _, cand := range cands {
				rem := time.Until(deadline)
				if rem <= 0 {
					return nil, ErrNotFound
				}
				q.budget_ns = C.uint64_t(rem.Nanoseconds())
				var path [4096]C.char
				var uid C.uint32_t
				if C.xiliu_verify_socket_owner(&q, C.int32_t(cand.pid), C.int32_t(cand.fd), C.uint64_t(cand.socketObj), C.uint64_t(cand.socketGen), &path[0], &uid) == 1 {
					liveCount++
					if liveCount > 1 {
						return nil, ErrNotFound
					}
					liveOwner = &adapter.ConnectionOwner{UserId: int32(uid), ProcessPath: C.GoString(&path[0])}
				}
			}
			if liveCount == 1 {
				if err := ctx.Err(); err != nil {
					return nil, err
				}
				return liveOwner, nil
			}
			return nil, ErrNotFound
		}

		cand := cands[0]
		rem := time.Until(deadline)
		if rem <= 0 {
			return nil, ErrNotFound
		}
		q.budget_ns = C.uint64_t(rem.Nanoseconds())
		var path [4096]C.char
		var uid C.uint32_t
		if C.xiliu_verify_socket_owner(&q, C.int32_t(cand.pid), C.int32_t(cand.fd), C.uint64_t(cand.socketObj), C.uint64_t(cand.socketGen), &path[0], &uid) != 1 {
			if !retriedFresh {
				minSeq = snap.seq
				retriedFresh = true
				continue
			}
			return nil, ErrNotFound
		}
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		return &adapter.ConnectionOwner{UserId: int32(uid), ProcessPath: C.GoString(&path[0])}, nil
	}
}
