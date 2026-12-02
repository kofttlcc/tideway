//go:build darwin && cgo

package session

import (
	"container/list"
	"encoding/json"
	"errors"
	"io"
	"net/netip"
	"os"
	"path/filepath"
	"sync"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing/common/logger"
	"golang.org/x/sys/unix"
)

const (
	fakeIPStateFileName       = "tideway-fakeip-state.json"
	legacyFakeIPStateFileName = "xiliu-fakeip-state.json"
	maxFakeIPMappings         = 65536
	maxFakeIPStateBytes       = 16 * 1024 * 1024
	fakeIPPersistDebounce     = 20 * time.Second
	fakeIPMaxPersistDelay     = 60 * time.Second
)

var _ adapter.FakeIPStorage = (*reloadableFakeIPStorage)(nil)

type fakeIPDiskEntry struct {
	Address string `json:"address"`
	Domain  string `json:"domain"`
}

type fakeIPDiskState struct {
	Version      int               `json:"version"`
	Inet4Range   string            `json:"inet4Range,omitempty"`
	Inet6Range   string            `json:"inet6Range,omitempty"`
	Inet4Current string            `json:"inet4Current,omitempty"`
	Inet6Current string            `json:"inet6Current,omitempty"`
	Entries      []fakeIPDiskEntry `json:"entries,omitempty"`
}

// reloadableFakeIPStorage is an adapter.FakeIPStorage retained by Engine across
// in-place Reload() calls and atomically persisted to <workingDir>/tideway-fakeip-state.json
// so active TUN/FakeIP mappings survive Stop/Start and worker restarts.
// When the FakeIP CIDR changes, sing-box's fakeip.Store.Start() detects the metadata
// mismatch and calls FakeIPReset() cleanly.
type reloadableFakeIPStorage struct {
	persistMu sync.Mutex

	mu              sync.RWMutex
	attachedDir     string
	loaded          bool
	closed          bool
	dirty           bool
	firstDirtyAt    time.Time
	seq             uint64
	timer           *time.Timer
	persistDebounce time.Duration
	maxPersistDelay time.Duration

	metadata     *adapter.FakeIPMetadata
	addressCache map[netip.Addr]string
	domainCache4 map[string]netip.Addr
	domainCache6 map[string]netip.Addr
	entryList    *list.List
	entryNodes   map[netip.Addr]*list.Element
}

func newReloadableFakeIPStorage() *reloadableFakeIPStorage {
	return &reloadableFakeIPStorage{
		persistDebounce: fakeIPPersistDebounce,
		maxPersistDelay: fakeIPMaxPersistDelay,
		addressCache:    make(map[netip.Addr]string),
		domainCache4:    make(map[string]netip.Addr),
		domainCache6:    make(map[string]netip.Addr),
		entryList:       list.New(),
		entryNodes:      make(map[netip.Addr]*list.Element),
	}
}

func resolveWorkingDir(workingDir string) (string, error) {
	if workingDir == "" {
		return "", nil
	}
	if err := os.MkdirAll(workingDir, 0o755); err != nil {
		return "", err
	}
	resolved, err := filepath.EvalSymlinks(workingDir)
	if err != nil {
		return "", err
	}
	info, err := os.Lstat(resolved)
	if err != nil {
		return "", err
	}
	if !info.IsDir() {
		return "", errors.New("workingDirNotDirectory")
	}
	return resolved, nil
}

func (s *reloadableFakeIPStorage) resetInMemoryLocked() {
	s.metadata = nil
	s.addressCache = make(map[netip.Addr]string)
	s.domainCache4 = make(map[string]netip.Addr)
	s.domainCache6 = make(map[string]netip.Addr)
	s.entryList = list.New()
	s.entryNodes = make(map[netip.Addr]*list.Element)
}

func (s *reloadableFakeIPStorage) storeLocked(address netip.Addr, domain string) {
	if !address.IsValid() || domain == "" {
		return
	}
	if prevDomain, existed := s.addressCache[address]; existed && prevDomain != domain {
		if address.Is4() {
			if mapped, ok := s.domainCache4[prevDomain]; ok && mapped == address {
				delete(s.domainCache4, prevDomain)
			}
		} else {
			if mapped, ok := s.domainCache6[prevDomain]; ok && mapped == address {
				delete(s.domainCache6, prevDomain)
			}
		}
	}
	s.addressCache[address] = domain
	if address.Is4() {
		s.domainCache4[domain] = address
	} else {
		s.domainCache6[domain] = address
	}

	if elem, ok := s.entryNodes[address]; ok {
		s.entryList.MoveToBack(elem)
	} else {
		elem := s.entryList.PushBack(address)
		s.entryNodes[address] = elem
	}

	for len(s.addressCache) > maxFakeIPMappings {
		front := s.entryList.Front()
		if front == nil {
			break
		}
		oldestAddr := front.Value.(netip.Addr)
		s.entryList.Remove(front)
		delete(s.entryNodes, oldestAddr)
		oldDomain, existed := s.addressCache[oldestAddr]
		delete(s.addressCache, oldestAddr)
		if existed {
			if oldestAddr.Is4() {
				if mapped, ok := s.domainCache4[oldDomain]; ok && mapped == oldestAddr {
					delete(s.domainCache4, oldDomain)
				}
			} else {
				if mapped, ok := s.domainCache6[oldDomain]; ok && mapped == oldestAddr {
					delete(s.domainCache6, oldDomain)
				}
			}
		}
	}
}

func (s *reloadableFakeIPStorage) schedulePersistLocked() {
	now := time.Now()
	if !s.dirty {
		s.firstDirtyAt = now
	}
	s.dirty = true
	s.seq++
	if s.attachedDir == "" || s.closed {
		return
	}
	delay := s.persistDebounce
	if delay <= 0 {
		delay = fakeIPPersistDebounce
	}
	maxDelay := s.maxPersistDelay
	if maxDelay <= 0 {
		maxDelay = fakeIPMaxPersistDelay
	}
	// 若持續瀏覽導致首次變髒已接近上限，不再無限重置計時器
	if maxDelay > delay && !s.firstDirtyAt.IsZero() {
		remainingCeiling := maxDelay - now.Sub(s.firstDirtyAt)
		if remainingCeiling <= 0 {
			delay = time.Millisecond
		} else if remainingCeiling < delay {
			delay = remainingCeiling
		}
	}
	if s.timer == nil {
		s.timer = time.AfterFunc(delay, func() {
			_ = s.Flush()
		})
	} else {
		s.timer.Reset(delay)
	}
}

func (s *reloadableFakeIPStorage) snapshotLocked() fakeIPDiskState {
	state := fakeIPDiskState{
		Version: 1,
		Entries: make([]fakeIPDiskEntry, 0, s.entryList.Len()),
	}
	if s.metadata != nil {
		if s.metadata.Inet4Range.IsValid() {
			state.Inet4Range = s.metadata.Inet4Range.String()
		}
		if s.metadata.Inet6Range.IsValid() {
			state.Inet6Range = s.metadata.Inet6Range.String()
		}
		if s.metadata.Inet4Current.IsValid() {
			state.Inet4Current = s.metadata.Inet4Current.String()
		}
		if s.metadata.Inet6Current.IsValid() {
			state.Inet6Current = s.metadata.Inet6Current.String()
		}
	}
	for elem := s.entryList.Front(); elem != nil; elem = elem.Next() {
		addr := elem.Value.(netip.Addr)
		domain, ok := s.addressCache[addr]
		if !ok {
			continue
		}
		state.Entries = append(state.Entries, fakeIPDiskEntry{
			Address: addr.String(),
			Domain:  domain,
		})
	}
	return state
}

func readFakeIPStateFile(dir string) (*fakeIPDiskState, bool) {
	if dir == "" {
		return nil, false
	}
	statePath := filepath.Join(dir, fakeIPStateFileName)
	fd, err := unix.Open(statePath, unix.O_RDONLY|unix.O_NOFOLLOW|unix.O_CLOEXEC, 0)
	if err != nil {
		legacyPath := filepath.Join(dir, legacyFakeIPStateFileName)
		fd, err = unix.Open(legacyPath, unix.O_RDONLY|unix.O_NOFOLLOW|unix.O_CLOEXEC, 0)
		if err != nil {
			return nil, false
		}
		statePath = legacyPath
	}
	file := os.NewFile(uintptr(fd), statePath)
	defer func() { _ = file.Close() }()

	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() <= 0 || info.Size() > maxFakeIPStateBytes {
		return nil, false
	}
	raw, err := io.ReadAll(io.LimitReader(file, maxFakeIPStateBytes+1))
	if err != nil || len(raw) > maxFakeIPStateBytes {
		return nil, false
	}
	var state fakeIPDiskState
	if err := json.Unmarshal(raw, &state); err != nil || state.Version != 1 {
		return nil, false
	}
	return &state, true
}

func writeFakeIPStateAtomic(dir string, state fakeIPDiskState) error {
	if dir == "" {
		return nil
	}
	payload, err := json.Marshal(state)
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".tideway-fakeip-state-*.tmp")
	if err != nil {
		return err
	}
	tmpPath := tmp.Name()
	cleanupTmp := true
	defer func() {
		if cleanupTmp {
			_ = os.Remove(tmpPath)
		}
	}()
	if err := tmp.Chmod(0o600); err != nil {
		_ = tmp.Close()
		return err
	}
	if _, err := tmp.Write(payload); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	targetPath := filepath.Join(dir, fakeIPStateFileName)
	if err := os.Rename(tmpPath, targetPath); err != nil {
		return err
	}
	cleanupTmp = false
	_ = os.Remove(filepath.Join(dir, legacyFakeIPStateFileName))
	return nil
}

func removeFakeIPStateFile(dir string) error {
	if dir == "" {
		return nil
	}
	_ = os.Remove(filepath.Join(dir, legacyFakeIPStateFileName))
	err := os.Remove(filepath.Join(dir, fakeIPStateFileName))
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	return err
}

func (s *reloadableFakeIPStorage) AttachWorkingDir(workingDir string) error {
	resolvedDir, err := resolveWorkingDir(workingDir)
	if err != nil {
		return err
	}

	s.persistMu.Lock()
	defer s.persistMu.Unlock()

	s.mu.Lock()
	if s.attachedDir == resolvedDir && s.loaded {
		s.closed = false
		s.mu.Unlock()
		return nil
	}
	if s.timer != nil {
		s.timer.Stop()
	}
	var prevDir string
	var prevSnap fakeIPDiskState
	var needFlushPrev bool
	if s.attachedDir != "" && s.attachedDir != resolvedDir && s.dirty {
		prevDir = s.attachedDir
		prevSnap = s.snapshotLocked()
		needFlushPrev = true
	}
	s.resetInMemoryLocked()
	s.attachedDir = resolvedDir
	s.loaded = true
	s.closed = false
	s.dirty = false
	s.firstDirtyAt = time.Time{}
	s.seq++
	s.mu.Unlock()

	if needFlushPrev {
		_ = writeFakeIPStateAtomic(prevDir, prevSnap)
	}
	if resolvedDir == "" {
		return nil
	}

	diskState, ok := readFakeIPStateFile(resolvedDir)
	if !ok {
		return nil
	}

	var meta *adapter.FakeIPMetadata
	parsedMeta := &adapter.FakeIPMetadata{}
	if diskState.Inet4Range != "" {
		p, pErr := netip.ParsePrefix(diskState.Inet4Range)
		if pErr != nil {
			return nil
		}
		parsedMeta.Inet4Range = p
	}
	if diskState.Inet6Range != "" {
		p, pErr := netip.ParsePrefix(diskState.Inet6Range)
		if pErr != nil {
			return nil
		}
		parsedMeta.Inet6Range = p
	}
	if diskState.Inet4Current != "" {
		a, aErr := netip.ParseAddr(diskState.Inet4Current)
		if aErr != nil {
			return nil
		}
		parsedMeta.Inet4Current = a
	}
	if diskState.Inet6Current != "" {
		a, aErr := netip.ParseAddr(diskState.Inet6Current)
		if aErr != nil {
			return nil
		}
		parsedMeta.Inet6Current = a
	}
	if parsedMeta.Inet4Range.IsValid() || parsedMeta.Inet6Range.IsValid() {
		meta = parsedMeta
	}

	s.mu.Lock()
	if s.attachedDir == resolvedDir {
		s.metadata = meta
		startIdx := 0
		if len(diskState.Entries) > maxFakeIPMappings {
			startIdx = len(diskState.Entries) - maxFakeIPMappings
		}
		for _, entry := range diskState.Entries[startIdx:] {
			addr, aErr := netip.ParseAddr(entry.Address)
			if aErr != nil || entry.Domain == "" {
				continue
			}
			s.storeLocked(addr, entry.Domain)
		}
		s.dirty = false
	}
	s.mu.Unlock()
	return nil
}

func (s *reloadableFakeIPStorage) Flush() error {
	s.persistMu.Lock()
	defer s.persistMu.Unlock()

	s.mu.Lock()
	if s.timer != nil {
		s.timer.Stop()
	}
	if !s.dirty || s.attachedDir == "" {
		s.mu.Unlock()
		return nil
	}
	targetDir := s.attachedDir
	seq := s.seq
	snap := s.snapshotLocked()
	s.mu.Unlock()

	if err := writeFakeIPStateAtomic(targetDir, snap); err != nil {
		return err
	}

	s.mu.Lock()
	if s.seq == seq && s.attachedDir == targetDir {
		s.dirty = false
		s.firstDirtyAt = time.Time{}
	}
	s.mu.Unlock()
	return nil
}

func (s *reloadableFakeIPStorage) Close() error {
	s.mu.Lock()
	s.closed = true
	if s.timer != nil {
		s.timer.Stop()
	}
	s.mu.Unlock()
	return s.Flush()
}

func (s *reloadableFakeIPStorage) FakeIPMetadata() *adapter.FakeIPMetadata {
	s.mu.RLock()
	defer s.mu.RUnlock()
	if s.metadata == nil {
		return nil
	}
	copied := *s.metadata
	return &copied
}

func (s *reloadableFakeIPStorage) FakeIPSaveMetadata(metadata *adapter.FakeIPMetadata) error {
	s.mu.Lock()
	if metadata == nil {
		s.metadata = nil
	} else {
		copied := *metadata
		s.metadata = &copied
	}
	s.schedulePersistLocked()
	s.mu.Unlock()
	return nil
}

func (s *reloadableFakeIPStorage) FakeIPSaveMetadataAsync(metadata *adapter.FakeIPMetadata) {
	_ = s.FakeIPSaveMetadata(metadata)
}

func (s *reloadableFakeIPStorage) FakeIPStore(address netip.Addr, domain string) error {
	s.mu.Lock()
	s.storeLocked(address, domain)
	s.schedulePersistLocked()
	s.mu.Unlock()
	return nil
}

func (s *reloadableFakeIPStorage) FakeIPStoreAsync(address netip.Addr, domain string, _ logger.Logger) {
	_ = s.FakeIPStore(address, domain)
}

func (s *reloadableFakeIPStorage) FakeIPLoad(address netip.Addr) (string, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	domain, loaded := s.addressCache[address]
	return domain, loaded
}

func (s *reloadableFakeIPStorage) FakeIPLoadDomain(domain string, isIPv6 bool) (netip.Addr, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	if !isIPv6 {
		address, loaded := s.domainCache4[domain]
		return address, loaded
	}
	address, loaded := s.domainCache6[domain]
	return address, loaded
}

func (s *reloadableFakeIPStorage) FakeIPReset() error {
	s.mu.Lock()
	s.resetInMemoryLocked()
	targetDir := s.attachedDir
	if s.timer != nil {
		s.timer.Stop()
	}
	s.dirty = false
	s.firstDirtyAt = time.Time{}
	s.seq++
	s.mu.Unlock()

	if targetDir != "" {
		s.persistMu.Lock()
		s.mu.Lock()
		stillEmpty := s.metadata == nil && len(s.addressCache) == 0 && s.attachedDir == targetDir
		s.mu.Unlock()
		if stillEmpty {
			_ = removeFakeIPStateFile(targetDir)
		}
		s.persistMu.Unlock()
	}
	return nil
}
