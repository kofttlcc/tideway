//go:build darwin && cgo

package platform

/*
#cgo CFLAGS: -fobjc-arc -fblocks
#cgo LDFLAGS: -framework Foundation -framework CoreWLAN -framework CoreLocation -framework Network -framework SystemConfiguration -lbsm
#include "native_darwin.h"
#include <stdlib.h>
#include <errno.h>
#include <sys/socket.h>
#include <sys/proc_info.h>
*/
import "C"

import (
	"bytes"
	"container/list"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"os"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/process"
	"golang.org/x/sys/unix"
)

var ErrProducerCleanupUnknown = errors.New("DarwinProducerCleanupUnknown")

type NativeSystemFacts struct {
	Origin           string                                `json:"origin"`
	InterfaceTypes   map[string]string                     `json:"interfaceTypes"`
	Services         map[string]map[string]json.RawMessage `json:"services"`
	Global4, Global6 map[string]json.RawMessage
	LocalHostname    *string `json:"localHostname"`
	WIFI             struct {
		State              string  `json:"state"`
		Permission         string  `json:"permission"`
		PermissionPrompted bool    `json:"permissionPrompted"`
		Interface          *string `json:"interface"`
		Power              *bool   `json:"power"`
		SSID, BSSID        *string
	} `json:"wifi"`
}
type NativePathFacts struct {
	Status       int    `json:"status"`
	Expensive    bool   `json:"expensive"`
	Constrained  bool   `json:"constrained"`
	CancelJoined bool   `json:"cancelJoined"`
	CostScope    string `json:"costScope"`
	Interfaces   []struct {
		Name  string
		Index int
		Type  int
	} `json:"interfaces"`
}

func nativeFacts() (NativeSystemFacts, error) {
	var value NativeSystemFacts
	var code C.int
	raw := C.xp2_system_facts(&code)
	if raw == nil {
		return value, fmt.Errorf("DarwinSystemReadFailed:%d", int(code))
	}
	defer C.xp2_free(unsafe.Pointer(raw))
	err := json.Unmarshal([]byte(C.GoString(raw)), &value)
	return value, err
}
func nativePath() (NativePathFacts, error) {
	var value NativePathFacts
	var code C.int
	raw := C.xp2_path_facts(&code)
	if raw == nil {
		if code == C.EBUSY {
			return value, fmt.Errorf("%w:NetworkPathCancelJoin", ErrProducerCleanupUnknown)
		}
		return value, fmt.Errorf("DarwinPathReadOrJoinFailed:%d", int(code))
	}
	defer C.xp2_free(unsafe.Pointer(raw))
	err := json.Unmarshal([]byte(C.GoString(raw)), &value)
	return value, err
}

type SelfOwnerProof struct {
	PID               uint32 `json:"pid"`
	UID               uint32 `json:"uid"`
	StartSeconds      uint64 `json:"startSeconds"`
	StartMicroseconds uint64 `json:"startMicroseconds"`
	ExecutionVersion  uint32 `json:"executionVersion"`
	FD                int    `json:"fd"`
	SocketGeneration  uint64 `json:"socketGeneration"`
	SocketObject      uint64 `json:"socketObject"`
	Path              string `json:"path"`
	Scope             string `json:"scope"`
}

func nativeSelfOwner(req *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
	var proof SelfOwnerProof
	if req == nil || strings.ContainsRune(req.SourceAddress, 0) || strings.ContainsRune(req.DestinationAddress, 0) {
		return nil, proof, ErrUnknown
	}
	source := C.CString(req.SourceAddress)
	destination := C.CString(req.DestinationAddress)
	defer C.free(unsafe.Pointer(source))
	defer C.free(unsafe.Pointer(destination))
	var value C.XP2Owner
	code := C.xp2_self_owner(C.int(req.IpProtocol), source, C.int(req.SourcePort), destination, C.int(req.DestinationPort), &value)
	if code != 0 {
		return nil, proof, fmt.Errorf("selfConnectionOwnerUnavailable:%d", int(code))
	}
	if uint64(value.uid) > 2147483647 {
		return nil, proof, fmt.Errorf("nativeOwnerUIDOutsideContract:%d", uint32(value.uid))
	}
	proof = SelfOwnerProof{uint32(value.pid), uint32(value.uid), uint64(value.start_seconds), uint64(value.start_microseconds), uint32(value.execution_version), int(value.fd), uint64(value.socket_generation), uint64(value.socket_object), C.GoString(&value.path[0]), "self-owned exact tuple only; audit execution/start/socket rechecked"}
	user, err := lookupUIDName(uint32(value.uid))
	if err != nil {
		return nil, proof, err
	}
	return &adapter.ConnectionOwner{ProcessID: uint32(value.pid), UserId: int32(value.uid), UserName: user, ProcessPath: proof.Path, AndroidPackageNames: nil}, proof, nil
}
type OwnerLookupMode uint32

const (
	OwnerLookupStrict          OwnerLookupMode = 0
	OwnerLookupFastObservation OwnerLookupMode = 1
)

func (m OwnerLookupMode) String() string {
	switch m {
	case OwnerLookupFastObservation:
		return "fast_observation"
	default:
		return "strict"
	}
}

const (
	ownerInventoryTTL        = 25 * time.Millisecond
	ownerPathCacheCapacity   = 256
	pcbListSnapshotTTL       = 50 * time.Millisecond
	darwinXinpgenSize        = 24
	darwinXsocketOffset      = 104
	darwinXinpcbForeignPort  = 16
	darwinXinpcbLocalPort    = 18
	darwinXinpcbVFlag        = 44
	darwinXinpcbForeignAddr  = 48
	darwinXinpcbLocalAddr    = 64
	darwinXinpcbIPv4Addr     = 12
	darwinXsocketUID         = 64
	darwinXsocketLastPID     = 68
	darwinTCPExtraStructSize = 208
)

var darwinPCBBaseStructSize = func() int {
	value, _ := syscall.Sysctl("kern.osrelease")
	major, _, _ := strings.Cut(value, ".")
	n, _ := strconv.ParseInt(major, 10, 64)
	if n >= 22 {
		return 408
	}
	return 384
}()

type darwinPathCacheEntry struct {
	pid        int32
	startSec   uint64
	startUsec  uint64
	pidVersion uint32
	path       string
}

type darwinExecPathLRU struct {
	mu      sync.Mutex
	maxSize int
	list    *list.List
	byPID   map[int32]*list.Element
}

func newDarwinExecPathLRU(maxSize int) *darwinExecPathLRU {
	return &darwinExecPathLRU{
		maxSize: maxSize,
		list:    list.New(),
		byPID:   make(map[int32]*list.Element, maxSize),
	}
}

func (c *darwinExecPathLRU) hint(pid int32) (startSec, startUsec uint64, pidVersion uint32, path string, ok bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	elem, exists := c.byPID[pid]
	if !exists {
		return 0, 0, 0, "", false
	}
	c.list.MoveToFront(elem)
	entry := elem.Value.(*darwinPathCacheEntry)
	return entry.startSec, entry.startUsec, entry.pidVersion, entry.path, true
}

func (c *darwinExecPathLRU) put(pid int32, startSec, startUsec uint64, pidVersion uint32, path string) {
	if pid <= 0 || pidVersion == 0 || path == "" {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if elem, exists := c.byPID[pid]; exists {
		entry := elem.Value.(*darwinPathCacheEntry)
		entry.startSec = startSec
		entry.startUsec = startUsec
		entry.pidVersion = pidVersion
		entry.path = path
		c.list.MoveToFront(elem)
		return
	}
	entry := &darwinPathCacheEntry{
		pid:        pid,
		startSec:   startSec,
		startUsec:  startUsec,
		pidVersion: pidVersion,
		path:       path,
	}
	elem := c.list.PushFront(entry)
	c.byPID[pid] = elem
	for c.list.Len() > c.maxSize {
		back := c.list.Back()
		if back == nil {
			break
		}
		old := back.Value.(*darwinPathCacheEntry)
		delete(c.byPID, old.pid)
		c.list.Remove(back)
	}
}

func (c *darwinExecPathLRU) reset() {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.list.Init()
	clear(c.byPID)
}

var ownerExecPathCache = newDarwinExecPathLRU(ownerPathCacheCapacity)

type darwinPCBEntry struct {
	localAddr  netip.Addr
	remoteAddr netip.Addr
	localPort  uint16
	remotePort uint16
	pid        int32
	uid        uint32
}

type darwinPCBSnapshot struct {
	createdAt time.Time
	byPort    map[uint16][]darwinPCBEntry
}

type darwinPCBListCache struct {
	mu        sync.Mutex
	snapshots map[bool]darwinPCBSnapshot // false=tcp, true=udp
}

var ownerPCBListCache = &darwinPCBListCache{
	snapshots: make(map[bool]darwinPCBSnapshot, 2),
}

func (c *darwinPCBListCache) reset() {
	c.mu.Lock()
	defer c.mu.Unlock()
	clear(c.snapshots)
}

func (c *darwinPCBListCache) load(udp bool, forceRefresh bool) (darwinPCBSnapshot, bool, error) {
	c.mu.Lock()
	if !forceRefresh {
		if snap, ok := c.snapshots[udp]; ok && time.Since(snap.createdAt) < pcbListSnapshotTTL {
			c.mu.Unlock()
			return snap, true, nil
		}
	}
	c.mu.Unlock()

	spath := "net.inet.tcp.pcblist_n"
	itemSize := darwinPCBBaseStructSize + darwinTCPExtraStructSize
	if udp {
		spath = "net.inet.udp.pcblist_n"
		itemSize = darwinPCBBaseStructSize
	}
	raw, err := unix.SysctlRaw(spath)
	if err != nil {
		return darwinPCBSnapshot{}, false, err
	}
	byPort := parseDarwinPCBSnapshot(raw, itemSize)
	snap := darwinPCBSnapshot{createdAt: time.Now(), byPort: byPort}

	c.mu.Lock()
	c.snapshots[udp] = snap
	c.mu.Unlock()
	return snap, false, nil
}

func parseDarwinPCBSnapshot(buf []byte, itemSize int) map[uint16][]darwinPCBEntry {
	if len(buf) <= darwinXinpgenSize || itemSize <= darwinXsocketOffset {
		return nil
	}
	est := (len(buf) - darwinXinpgenSize) / itemSize
	byPort := make(map[uint16][]darwinPCBEntry, est)
	soLen := darwinPCBBaseStructSize - darwinXsocketOffset
	for i := darwinXinpgenSize; i+itemSize <= len(buf); i += itemSize {
		inp := buf[i : i+darwinXsocketOffset]
		so := buf[i+darwinXsocketOffset : i+darwinXsocketOffset+soLen]
		if len(so) < darwinXsocketLastPID+4 {
			continue
		}
		lport := binary.BigEndian.Uint16(inp[darwinXinpcbLocalPort : darwinXinpcbLocalPort+2])
		if lport == 0 {
			continue
		}
		fport := binary.BigEndian.Uint16(inp[darwinXinpcbForeignPort : darwinXinpcbForeignPort+2])
		pid := int32(binary.NativeEndian.Uint32(so[darwinXsocketLastPID : darwinXsocketLastPID+4]))
		uid := binary.NativeEndian.Uint32(so[darwinXsocketUID : darwinXsocketUID+4])
		flag := inp[darwinXinpcbVFlag]

		var entry darwinPCBEntry
		entry.localPort = lport
		entry.remotePort = fport
		entry.pid = pid
		entry.uid = uid

		switch {
		case flag&0x1 != 0:
			entry.remoteAddr = netip.AddrFrom4([4]byte(inp[darwinXinpcbForeignAddr+darwinXinpcbIPv4Addr : darwinXinpcbForeignAddr+darwinXinpcbIPv4Addr+4]))
			entry.localAddr = netip.AddrFrom4([4]byte(inp[darwinXinpcbLocalAddr+darwinXinpcbIPv4Addr : darwinXinpcbLocalAddr+darwinXinpcbIPv4Addr+4]))
		case flag&0x2 != 0:
			entry.remoteAddr = netip.AddrFrom16([16]byte(inp[darwinXinpcbForeignAddr : darwinXinpcbForeignAddr+16]))
			entry.localAddr = netip.AddrFrom16([16]byte(inp[darwinXinpcbLocalAddr : darwinXinpcbLocalAddr+16]))
		default:
			continue
		}
		byPort[lport] = append(byPort[lport], entry)
	}
	return byPort
}

func matchDarwinPCBCandidate(entries []darwinPCBEntry, udp bool, srcAddr, dstAddr netip.Addr, srcPort, dstPort uint16, scopeUID uint32) (pid int32, exact bool, ok bool) {
	var localFallback int32
	var wildcardFallback int32
	for _, e := range entries {
		if e.localPort != srcPort || e.uid != scopeUID || e.pid <= 0 || srcAddr.BitLen() != e.localAddr.BitLen() {
			continue
		}
		if e.localAddr == srcAddr && e.remotePort == dstPort && e.remoteAddr == dstAddr {
			return e.pid, true, true
		}
		if !udp {
			continue
		}
		unconnected := e.remotePort == 0 && e.remoteAddr.IsUnspecified()
		if unconnected && localFallback == 0 && e.localAddr == srcAddr {
			localFallback = e.pid
		}
		if unconnected && wildcardFallback == 0 && e.localAddr.IsUnspecified() {
			wildcardFallback = e.pid
		}
	}
	if localFallback > 0 {
		return localFallback, false, true
	}
	if wildcardFallback > 0 {
		return wildcardFallback, false, true
	}
	return 0, false, false
}

type ownerCandidateKey struct {
	pid int32
	obj uint64
	gen uint64
}

type darwinSocketEntry struct {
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

type darwinSocketSnapshot struct {
	seq        uint64
	uid        uint32
	rootAuth   bool
	startedAt  time.Time
	finishedAt time.Time

	pidCheckMu sync.Mutex
	lastPidChk time.Time

	mu     sync.RWMutex
	pids   []C.pid_t
	byPort map[uint16][]darwinSocketEntry
}

type darwinInventorySweep struct {
	seq       uint64
	uid       uint32
	rootAuth  bool
	startedAt time.Time
	done      chan struct{}
	snap      *darwinSocketSnapshot
	errCode   C.int
	errStage  C.int
}

type darwinInventoryState struct {
	mu       sync.Mutex
	nextSeq  uint64
	latest   *darwinSocketSnapshot
	inFlight *darwinInventorySweep
}

var ownerInventoryCache darwinInventoryState

func resetDarwinOwnerInventoryCache() {
	ownerInventoryCache.mu.Lock()
	ownerInventoryCache.latest = nil
	ownerInventoryCache.mu.Unlock()
	ownerPCBListCache.reset()
	ownerExecPathCache.reset()
}

func appendEntriesToMap(byPort map[uint16][]darwinSocketEntry, ptr *C.XP3SocketEntry, count int) {
	if ptr == nil || count <= 0 {
		return
	}
	slice := unsafe.Slice(ptr, count)
	for i := range slice {
		ce := &slice[i]
		var e darwinSocketEntry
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

func (s *darwinSocketSnapshot) refreshNewPIDs(scope OwnerPrincipal, budget time.Duration) error {
	s.pidCheckMu.Lock()
	defer s.pidCheckMu.Unlock()

	if time.Since(s.lastPidChk) < 500*time.Microsecond {
		return nil
	}

	s.mu.RLock()
	knownPids := s.pids
	s.mu.RUnlock()

	var pidPtr *C.pid_t
	if len(knownPids) > 0 {
		pidPtr = &knownPids[0]
	}
	var outEntries *C.XP3SocketEntry
	var outCount C.int
	var outAllPids *C.pid_t
	var outAllPidCount C.int
	var hadNew C.int
	var stage C.int

	rootAuth := C.int(boolInt(scope.rootAuthorized))
	rc := C.xp3_scan_extra_pids(C.uint32_t(scope.uid), rootAuth, C.uint64_t(budget.Nanoseconds()), pidPtr, C.int(len(knownPids)), &outEntries, &outCount, &outAllPids, &outAllPidCount, &hadNew, &stage)
	if rc != 0 {
		C.xp3_free_inventory(outEntries, outAllPids)
		return fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:%d", int(rc), int(stage))
	}
	s.lastPidChk = time.Now()
	if hadNew != 0 {
		var nextPids []C.pid_t
		if outAllPids != nil && outAllPidCount > 0 {
			rawPids := unsafe.Slice(outAllPids, int(outAllPidCount))
			nextPids = make([]C.pid_t, len(rawPids))
			copy(nextPids, rawPids)
		}
		s.mu.Lock()
		appendEntriesToMap(s.byPort, outEntries, int(outCount))
		s.pids = nextPids
		s.mu.Unlock()
	}
	C.xp3_free_inventory(outEntries, outAllPids)
	return nil
}

func (s *darwinSocketSnapshot) matchCandidates(udp bool, srcAddr, dstAddr netip.Addr, srcPort, dstPort uint16) []darwinSocketEntry {
	ipv6 := !srcAddr.Is4()
	srcBytes := srcAddr.AsSlice()
	dstBytes := dstAddr.AsSlice()
	var zero16 [16]byte
	size := 4
	if ipv6 {
		size = 16
	}

	s.mu.RLock()
	entries := s.byPort[srcPort]
	var out []darwinSocketEntry
	var seen map[ownerCandidateKey]struct{}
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
			if (e.remotePort != dstPort || !bytes.Equal(remote, dstBytes)) && !unconnected {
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
			if (e.remotePort != dstPort || !bytes.Equal(remote, dstBytes)) && !unconnected {
				continue
			}
		}
		key := ownerCandidateKey{pid: e.pid, obj: e.socketObj, gen: e.socketGen}
		if seen == nil {
			seen = make(map[ownerCandidateKey]struct{}, 2)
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

func (c *darwinInventoryState) acquireSnapshot(ctx context.Context, scope OwnerPrincipal, minSeq uint64, deadline time.Time) (*darwinSocketSnapshot, bool, error) {
	const ownerSharedSweepBudget = 750 * time.Millisecond
	const ownerRefreshBudget = 250 * time.Millisecond
	retriedTimedOutSweep := false
	for {
		remaining := time.Until(deadline)
		if remaining <= 0 {
			return nil, false, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:0", int(C.ETIMEDOUT))
		}
		if err := ctx.Err(); err != nil {
			return nil, false, err
		}

		c.mu.Lock()
		if c.latest != nil &&
			c.latest.seq > minSeq &&
			c.latest.uid == scope.uid &&
			c.latest.rootAuth == scope.rootAuthorized &&
			time.Since(c.latest.finishedAt) < ownerInventoryTTL {
			snap := c.latest
			c.mu.Unlock()
			_ = snap.refreshNewPIDs(scope, ownerRefreshBudget)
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
				return nil, false, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:0", int(C.ETIMEDOUT))
			}
			if sweep.errCode == 0 &&
				sweep.snap != nil &&
				sweep.snap.seq > minSeq &&
				sweep.snap.uid == scope.uid &&
				sweep.snap.rootAuth == scope.rootAuthorized {
				return sweep.snap, false, nil
			}
			if sweep.errCode != 0 && sweep.uid == scope.uid && sweep.rootAuth == scope.rootAuthorized && sweep.seq > minSeq {
				if sweep.errCode == C.ETIMEDOUT && !retriedTimedOutSweep && time.Until(deadline) > 0 {
					retriedTimedOutSweep = true
					minSeq = sweep.seq
					continue
				}
				return nil, false, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:%d", int(sweep.errCode), int(sweep.errStage))
			}
			continue
		}

		c.nextSeq++
		seq := c.nextSeq
		sweep := &darwinInventorySweep{
			seq:       seq,
			uid:       scope.uid,
			rootAuth:  scope.rootAuthorized,
			startedAt: time.Now(),
			done:      make(chan struct{}),
		}
		c.inFlight = sweep
		c.mu.Unlock()

		var outEntries *C.XP3SocketEntry
		var outCount C.int
		var outPids *C.pid_t
		var outPidCount C.int
		var stage C.int
		scanBudget := ownerSharedSweepBudget
		if rem := time.Until(deadline); rem > scanBudget {
			scanBudget = rem
		}
		rc := C.xp3_socket_inventory(C.uint32_t(scope.uid), C.int(boolInt(scope.rootAuthorized)), C.uint64_t(scanBudget.Nanoseconds()), &outEntries, &outCount, &outPids, &outPidCount, &stage)
		if rc == 0 {
			byPort := make(map[uint16][]darwinSocketEntry, int(outCount))
			appendEntriesToMap(byPort, outEntries, int(outCount))
			var pids []C.pid_t
			if outPids != nil && outPidCount > 0 {
				rawPids := unsafe.Slice(outPids, int(outPidCount))
				pids = make([]C.pid_t, len(rawPids))
				copy(pids, rawPids)
			}
			C.xp3_free_inventory(outEntries, outPids)
			sweep.snap = &darwinSocketSnapshot{
				seq:        seq,
				uid:        scope.uid,
				rootAuth:   scope.rootAuthorized,
				startedAt:  sweep.startedAt,
				finishedAt: time.Now(),
				lastPidChk: time.Now(),
				pids:       pids,
				byPort:     byPort,
			}
		} else {
			C.xp3_free_inventory(outEntries, outPids)
			sweep.errCode = rc
			sweep.errStage = stage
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

		if sweep.errCode != 0 {
			return nil, false, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:%d", int(sweep.errCode), int(sweep.errStage))
		}
		return sweep.snap, false, nil
	}
}

func normalizeDarwinOwnerAddr(raw string) (netip.Addr, error) {
	addr, err := netip.ParseAddr(raw)
	if err != nil || !addr.IsValid() || addr.Zone() != "" {
		return netip.Addr{}, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:0", int(C.EINVAL))
	}
	return addr.Unmap(), nil
}

func nativeConnectionOwner(ctx context.Context, req *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
	return nativeOwnerForPrincipal(ctx, req, OwnerPrincipal{uid: uint32(os.Geteuid()), verified: os.Getuid() == os.Geteuid() && os.Geteuid() != 0})
}
func nativeOwnerForPrincipal(ctx context.Context, req *adapter.FindConnectionOwnerRequest, scope OwnerPrincipal) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
	return nativeOwnerForPrincipalMode(ctx, req, scope, OwnerLookupStrict)
}

func nativeOwnerForPrincipalMode(ctx context.Context, req *adapter.FindConnectionOwnerRequest, scope OwnerPrincipal, mode OwnerLookupMode) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
	var proof SelfOwnerProof
	if er := scope.validate(os.Geteuid()); er != nil {
		return nil, proof, er
	}
	if req == nil || strings.ContainsRune(req.SourceAddress, 0) || strings.ContainsRune(req.DestinationAddress, 0) {
		return nil, proof, ErrUnknown
	}
	if err := ctx.Err(); err != nil {
		return nil, proof, err
	}
	if req.SourcePort <= 0 || req.SourcePort > 65535 || req.DestinationPort <= 0 || req.DestinationPort > 65535 || (req.IpProtocol != 6 && req.IpProtocol != 17) {
		return nil, proof, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:0", int(C.EINVAL))
	}
	srcAddr, err := normalizeDarwinOwnerAddr(req.SourceAddress)
	if err != nil {
		return nil, proof, err
	}
	dstAddr, err := normalizeDarwinOwnerAddr(req.DestinationAddress)
	if err != nil {
		return nil, proof, err
	}
	if srcAddr.Is4() != dstAddr.Is4() {
		return nil, proof, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:0", int(C.EINVAL))
	}
	budget := 1000 * time.Millisecond
	if deadline, ok := ctx.Deadline(); ok && time.Until(deadline) < budget {
		budget = time.Until(deadline)
	}
	if budget <= 0 {
		return nil, proof, context.DeadlineExceeded
	}
	lookupStart := time.Now()
	deadline := lookupStart.Add(budget)
	source := C.CString(srcAddr.String())
	destination := C.CString(dstAddr.String())
	defer C.free(unsafe.Pointer(source))
	defer C.free(unsafe.Pointer(destination))

	udp := req.IpProtocol == 17
	if mode == OwnerLookupFastObservation {
		if owner, fastProof, ok, fastErr := fastObservationOwner(ctx, req, scope, udp, srcAddr, dstAddr, source, destination, deadline); ok {
			return owner, fastProof, fastErr
		}
		// Fallback to strict scan only if sufficient budget remains (e.g. inherited FD where so_last_pid exited/transferred).
		if time.Until(deadline) < 50*time.Millisecond {
			return nil, proof, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:1: %w", int(C.EIO), process.ErrNotFound)
		}
	}

	return strictOwnerForPrincipal(ctx, req, scope, udp, srcAddr, dstAddr, source, destination, lookupStart, deadline)
}

func resolveVerifiedOwnerResult(
	value C.XP2Owner,
	pathCacheHit C.int,
	hintPath string,
	scopeDesc string,
) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
	var proof SelfOwnerProof
	if uint64(value.uid) > 2147483647 {
		return nil, proof, fmt.Errorf("nativeOwnerUIDOutsideContract:%d", uint32(value.uid))
	}
	resolvedPath := hintPath
	if pathCacheHit == 0 || resolvedPath == "" {
		resolvedPath = C.GoString(&value.path[0])
		ownerExecPathCache.put(
			int32(value.pid),
			uint64(value.start_seconds),
			uint64(value.start_microseconds),
			uint32(value.execution_version),
			resolvedPath,
		)
	}
	proof = SelfOwnerProof{
		PID:               uint32(value.pid),
		UID:               uint32(value.uid),
		StartSeconds:      uint64(value.start_seconds),
		StartMicroseconds: uint64(value.start_microseconds),
		ExecutionVersion:  uint32(value.execution_version),
		FD:                int(value.fd),
		SocketGeneration:  uint64(value.socket_generation),
		SocketObject:      uint64(value.socket_object),
		Path:              resolvedPath,
		Scope:             scopeDesc,
	}
	user, err := lookupUIDNameCached(uint32(value.uid))
	if err != nil {
		return nil, proof, err
	}
	return &adapter.ConnectionOwner{
		ProcessID:           uint32(value.pid),
		UserId:              int32(value.uid),
		UserName:            user,
		ProcessPath:         proof.Path,
		AndroidPackageNames: nil,
	}, proof, nil
}

func fastObservationOwner(
	ctx context.Context,
	req *adapter.FindConnectionOwnerRequest,
	scope OwnerPrincipal,
	udp bool,
	srcAddr, dstAddr netip.Addr,
	source, destination *C.char,
	deadline time.Time,
) (*adapter.ConnectionOwner, SelfOwnerProof, bool, error) {
	var zeroProof SelfOwnerProof
	for attempt := range 2 {
		if err := ctx.Err(); err != nil {
			return nil, zeroProof, true, err
		}
		rem := time.Until(deadline)
		if rem <= 0 {
			return nil, zeroProof, true, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:0", int(C.ETIMEDOUT))
		}
		snap, fromCache, err := ownerPCBListCache.load(udp, attempt > 0)
		if err != nil {
			return nil, zeroProof, false, nil
		}
		pid, exact, matched := matchDarwinPCBCandidate(snap.byPort[uint16(req.SourcePort)], udp, srcAddr, dstAddr, uint16(req.SourcePort), uint16(req.DestinationPort), scope.uid)
		if !matched {
			if fromCache && attempt == 0 {
				continue
			}
			return nil, zeroProof, false, nil
		}
		if fromCache && !exact && attempt == 0 {
			continue
		}
		hStartSec, hStartUsec, hPidVer, hPath, _ := ownerExecPathCache.hint(pid)
		var value C.XP2Owner
		var pathHit C.int
		code := C.xp3_verify_pid_socket_owner(
			C.int(req.IpProtocol), source, C.int(req.SourcePort),
			destination, C.int(req.DestinationPort),
			C.int32_t(pid), C.uint64_t(rem.Nanoseconds()),
			C.uint32_t(scope.uid), C.int(boolInt(scope.rootAuthorized)),
			C.uint64_t(hStartSec), C.uint64_t(hStartUsec), C.uint32_t(hPidVer),
			&pathHit, &value,
		)
		if err := ctx.Err(); err != nil {
			return nil, zeroProof, true, err
		}
		if code == 0 {
			owner, proof, resErr := resolveVerifiedOwnerResult(
				value, pathHit, hPath,
				"kernel-verified requester UID scope; pcblist_n fast observation + single-PID audit/socket rechecked; observation only",
			)
			return owner, proof, true, resErr
		}
		if (code == C.ENOENT || code == C.ESTALE || code == C.EBADF) && fromCache && attempt == 0 {
			continue
		}
		// Let caller fall back to strict scan if candidate PID did not hold the socket (e.g. inherited FD).
		return nil, zeroProof, false, nil
	}
	return nil, zeroProof, false, nil
}

func strictOwnerForPrincipal(
	ctx context.Context,
	req *adapter.FindConnectionOwnerRequest,
	scope OwnerPrincipal,
	udp bool,
	srcAddr, dstAddr netip.Addr,
	source, destination *C.char,
	lookupStart, deadline time.Time,
) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
	var proof SelfOwnerProof
	const strictScopeDesc = "kernel-verified requester UID scope; coalesced inventory + live audit/socket rechecked; observation only"
	var minSeq uint64
	retriedFresh := false

	type verifiedLiveCandidate struct {
		value   C.XP2Owner
		pathHit C.int
		hPath   string
	}

	for {
		snap, fromCache, err := ownerInventoryCache.acquireSnapshot(ctx, scope, minSeq, deadline)
		if err != nil {
			return nil, proof, err
		}
		cands := snap.matchCandidates(udp, srcAddr, dstAddr, uint16(req.SourcePort), uint16(req.DestinationPort))
		if len(cands) == 0 {
			if !retriedFresh && (fromCache || snap.startedAt.Before(lookupStart)) {
				minSeq = snap.seq
				retriedFresh = true
				continue
			}
			return nil, proof, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:1: %w", int(C.EIO), process.ErrNotFound)
		}
		if len(cands) > 1 {
			if !retriedFresh {
				minSeq = snap.seq
				retriedFresh = true
				continue
			}
			var liveValues []verifiedLiveCandidate
			for _, cand := range cands {
				rem := time.Until(deadline)
				if rem <= 0 {
					return nil, proof, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:4", int(C.ETIMEDOUT))
				}
				hStartSec, hStartUsec, hPidVer, hPath, _ := ownerExecPathCache.hint(cand.pid)
				var val C.XP2Owner
				var pathHit C.int
				code := C.xp3_verify_socket_owner_cached(
					C.int(req.IpProtocol), source, C.int(req.SourcePort),
					destination, C.int(req.DestinationPort),
					C.int32_t(cand.pid), C.int32_t(cand.fd),
					C.uint64_t(cand.socketObj), C.uint64_t(cand.socketGen),
					C.uint64_t(rem.Nanoseconds()), C.uint32_t(scope.uid), C.int(boolInt(scope.rootAuthorized)),
					C.uint64_t(hStartSec), C.uint64_t(hStartUsec), C.uint32_t(hPidVer),
					&pathHit, &val,
				)
				if code == 0 {
					liveValues = append(liveValues, verifiedLiveCandidate{value: val, pathHit: pathHit, hPath: hPath})
					if len(liveValues) > 1 {
						return nil, proof, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:4", int(C.EIO))
					}
				}
			}
			if len(liveValues) == 1 {
				if err := ctx.Err(); err != nil {
					return nil, proof, err
				}
				return resolveVerifiedOwnerResult(liveValues[0].value, liveValues[0].pathHit, liveValues[0].hPath, strictScopeDesc)
			}
			return nil, proof, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:4", int(C.EIO))
		}

		cand := cands[0]
		rem := time.Until(deadline)
		if rem <= 0 {
			return nil, proof, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:4", int(C.ETIMEDOUT))
		}
		hStartSec, hStartUsec, hPidVer, hPath, _ := ownerExecPathCache.hint(cand.pid)
		var value C.XP2Owner
		var pathHit C.int
		code := C.xp3_verify_socket_owner_cached(
			C.int(req.IpProtocol), source, C.int(req.SourcePort),
			destination, C.int(req.DestinationPort),
			C.int32_t(cand.pid), C.int32_t(cand.fd),
			C.uint64_t(cand.socketObj), C.uint64_t(cand.socketGen),
			C.uint64_t(rem.Nanoseconds()), C.uint32_t(scope.uid), C.int(boolInt(scope.rootAuthorized)),
			C.uint64_t(hStartSec), C.uint64_t(hStartUsec), C.uint32_t(hPidVer),
			&pathHit, &value,
		)
		if err := ctx.Err(); err != nil {
			return nil, proof, err
		}
		if code != 0 {
			if (code == C.ENOENT || code == C.ESTALE || code == C.EBADF) && !retriedFresh {
				minSeq = snap.seq
				retriedFresh = true
				continue
			}
			return nil, proof, fmt.Errorf("sameUserConnectionOwnerUnavailable:%d:stage:%d", int(code), int(value.fd))
		}
		return resolveVerifiedOwnerResult(value, pathHit, hPath, strictScopeDesc)
	}
}
func nativeUser(name string) (*adapter.PlatformUser, error) {
	if name == "" || len(name) > 255 || strings.ContainsRune(name, 0) {
		return nil, ErrUnknown
	}
	username := C.CString(name)
	defer C.free(unsafe.Pointer(username))
	var value C.XP2User
	if code := C.xp2_user(username, &value); code != 0 {
		return nil, fmt.Errorf("DarwinUserUnavailable:%d", int(code))
	}
	groups := make([]int, int(value.group_count))
	for i := range groups {
		groups[i] = int(value.groups[i])
	}
	return &adapter.PlatformUser{Username: C.GoString(&value.username[0]), Uid: int(value.uid), Gid: int(value.gid), HomeDir: C.GoString(&value.home[0]), Shell: C.GoString(&value.shell[0]), Groups: groups}, nil
}
