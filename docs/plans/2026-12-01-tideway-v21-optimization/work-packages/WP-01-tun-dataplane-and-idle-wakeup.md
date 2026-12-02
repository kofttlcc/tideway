# WP-01：TUN 資料面熱路徑零阻滯改造與閒置喚醒消除

| 欄位 | 內容 |
| :--- | :--- |
| **WP ID** | `WP-01` |
| **Phase** | Phase 1 — 核心資料面與閒置功耗優化 |
| **Dependencies** | 無 |
| **Downstream** | `WP-02`（共用 `NativeCoreWorker/internal/parent/trust.h` 與 `trust_darwin.m`） |
| **Branch** | `feat/tideway-v21-upgrade` |
| **Standard Commit Message** | `perf(core): eliminate per-packet TUN CGO validation, 40Hz kqueue poll, and 1Hz RIB polling` |
| **Status** | `DONE (REMOTE-STATIC-VERIFIED)` |

---

## 1. 任務目標與設計原則

本工作包針對 `NativeCoreWorker`（macOS Darwin/CGO + sing-box 核心）與設定投影層進行底層資料面與閒置能耗改造，徹底消除目前已知的四個主要瓶頸：

1. **每封包跨 CGO / ObjC / 4 次系統呼叫 / JSON 序列化驗證（最嚴重熱路徑瓶頸）**：
   - 現況 `OwnedTUNFD.WithDescriptor` 持有全域獨佔 `sync.Mutex`（強制序列化 RX 與 TX），並於**每次封包讀寫**呼叫 `validateLocked()` → `parent.ObserveResource(o.fd)` → CGO → Objective-C `@autoreleasepool` → 2× `fstat` + 2× `proc_pidfdinfo` → `NSMutableDictionary` + `NSJSONSerialization` → `malloc` → Go `C.GoString` + `json.Unmarshal`。
   - 目標：改採 `sync.RWMutex` 並行借用模型（允許 RX 與 TX 真正並發，且 `CloseDescriptor()` 仍以寫鎖完全阻擋任何併發關閉競爭）＋ 30 秒週期性純 C 零配置重驗（`xiliu_broker_verify_utun_fast`）＋ `EBADF` 即時永久毒化（poison），開門與週期驗證完全保留內核物件身分保護。
2. **kqueue 25ms 輪詢導致 40 Hz 閒置喚醒**：
   - 現況 `rawfile.Poller.Wait` 即使已將 `stopFD` 註冊於 `kqueue`，仍固定傳入 `unix.Timespec{Nsec: 25_000_000}`，造成 `readPoller` 與 `writePoller` 在無流量閒置時合計每秒喚醒 CPU 40～80 次。
   - 目標：改為無逾時阻塞（`timeout = nil`），並於 `Poller` 註冊 Darwin 原生 `EVFILT_USER` 喚醒事件與 `Wake()` 方法（搭配 `sync.RWMutex` 確保 `Wake()` 不會被阻塞中的 `Wait()` 卡鎖），讓 `ownedChannelEndpoint.Attach(nil)` 仍能在 < 1 ms 內喚醒並通過既有單元測試，同時將閒置喚醒降至 **0 Hz**。
3. **mixed 模式 gVisor UDP 通道雙重拷貝與批次讀取缺失 + macOS `EXP_SendMsgX` 未開啟**：
   - 現況 `ownedChannelEndpoint.readPump` 先 `make([]byte, len(payload))` + `copy` 再呼叫 `buffer.MakeWithData(copied)`（gVisor 內部會再分配 pooled chunk 並二次拷貝），且未利用 `EXP_MultiPendingPackets` 的 `recvmsg_x` 批次讀取；`WritePacket` 每包分配 `make([]unix.Iovec, 0, 8)`；`dependencies/sing-box/protocol/tun/inbound.go` 僅開啟 `EXP_MultiPendingPackets` 而未啟用 `EXP_SendMsgX`。
   - 目標：消除 `readPump` 冗餘 `make+copy`，在開啟 `EXP_MultiPendingPackets` 時改採 `batchReadUntil`（`recvmsg_x`）批次收包；於 `NativeTun` 預配置 `writeIovecs` 複用切片；於 `inbound.go` 對 Darwin 同步啟用 `EXP_SendMsgX`。
4. **1 Hz 路由表／鄰居／Wi-Fi 輪詢**：
   - 現況 `DarwinStream.loop` 固定每秒呼叫 `route.FetchRIB` + `route.ParseRIB` + `json.Marshal`，造成背景持續分配與喚醒。
   - 目標：在 `DarwinStream` 保留對既有 `NewDarwinStream` 單元測試（含 `retryDelay`、`maxConsecutive`）的完全相容性，新增事件驅動 `PF_ROUTE`（`AF_ROUTE` raw socket + `kqueue` + `EVFILT_USER` 乾淨停止）搭配 30 秒保底校驗與 50 ms 事件防抖，於 `CreateDefaultInterfaceMonitor`、`StartNeighborMonitor` 與 `startWIFI` 改用事件驅動喚醒；若受限環境無法開啟 `AF_ROUTE` 則自動降級為自適應退避輪詢。
5. **TUN 協定棧預設與 A/B 切換能力**：
   - 保持預設協定棧為 **`mixed`**（確保零遊戲 UDP 回歸），修正 `TidewayDNSNetworkState.tunStack` 與 `TidewayNetworkDNSPage` 預設顯示與 sing-box 實際預設不一致的問題，並確保 `TidewayCSTModel.setEnhancedTUN` 明確支援 `mixed` / `system` / `gvisor` 切換以供本機 Mac A/B 實測對比。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 嚴格安全不變量（不可弱化）
- **描述符所有權安全**：`OwnedTUNFD` 絕不可將裸 `int` FD 洩漏給呼叫端長期持有、不可 `dup` 或包裝成 `os.File`；`CloseDescriptor()` 必須等待所有進行中的 `WithDescriptor` 借用完成後才呼叫 `unix.Close(o.fd)`，杜絕 FD 重用競爭（use-after-close）。
- **毒化語義不變**：任何 `WithDescriptor` 回呼回傳 `unix.EBADF`，或週期性內核檢查發現 `st_dev` / `st_ino` / `st_mode` / `soi_so` / `SOCKINFO_KERN_CTL` / `kcsi_id` / `kcsi_unit` / `com.apple.net.utun_control` 任何一項改變，皆必須立即永久設定 `o.firstErr` 並拒絕後續所有 I/O。
- **開門驗證不變**：`NewOwnedTUNFD(fd)` 建立時仍必須執行完整 `FD_CLOEXEC` 設定與 `parent.ObserveResource(fd)`，驗證 `id.Object != 0 && id.ControlName == "com.apple.net.utun_control"`，失敗立即關閉 FD。
- **不削弱任何簽署／權限門檻**：本 WP 不碰任何 Team ID、CDHash、受保護路徑、XPC 對端驗證邏輯。

### 2.2 品牌與技術約束
- 新增檔案／型別／UI 文案統一使用 `Tideway`（中文保留「汐流」），**嚴禁出現任何 `surge` 字串（不分大小寫）**。
- 既有 `Xiliu*` 檔名、模組名與 Bundle ID 在 WP-01～WP-03 期間**保持原樣**（統一更名保留至 WP-14）。
- Swift 程式碼必須嚴格符合 **Swift 6 嚴格並發**（`Sendable`、`@MainActor`、`nonisolated`，禁止在 Swift cooperative thread pool 使用 `DispatchSemaphore`），且最低部署目標為 **`.macOS(.v13)`**（禁止使用 macOS 14+ 的 `@Observable`）。
- 本 WP 僅在遠端 Linux ARM64 撰寫與靜態檢查，待全部 WP 完成後拉回本機 Mac 透過 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 編譯、測試與簽署打包。

---

## 3. 逐檔逐程式碼區塊改動規格

### 檔案 1：`NativeCoreWorker/internal/parent/trust.h`
- **目標行段**：`L1-L7`（全檔 7 行）
- **改動說明**：保留既有 `xiliu_broker_resource`（供開門與既有測試 `TestObserveSelfAndPipeResource` 使用），新增零 ObjC / 零 heap 配置的純 C 函式宣告 `xiliu_broker_verify_utun_fast`，供 `OwnedTUNFD` 週期性重驗使用。

#### 改動後完整內容（替換 `L1-L7`）
```c
#ifndef XILIU_NATIVE_PARENT_TRUST_H
#define XILIU_NATIVE_PARENT_TRUST_H
#include <stdint.h>
char *xiliu_parent_proof(int fd, const char *worker, const char *team, int *error);
char *xiliu_broker_self(int *error);
char *xiliu_broker_resource(int fd, int *error);
int xiliu_broker_verify_utun_fast(
    int fd,
    uint64_t expected_dev,
    uint64_t expected_ino,
    uint32_t expected_mode,
    uint64_t expected_object,
    uint32_t expected_control_id,
    uint32_t expected_unit
);
void xiliu_parent_free(void *value);
#endif
```

---

### 檔案 2：`NativeCoreWorker/internal/parent/trust_darwin.m`
- **目標行段**：`L208-L221`（於 `xiliu_broker_resource` 後方追加）
- **改動說明**：實作純 C 零配置、無 `@autoreleasepool`、無 `NSJSONSerialization` 的 `xiliu_broker_verify_utun_fast`。以單次 `fstat` ＋ 單次 `proc_pidfdinfo(..., PROC_PIDFDSOCKETINFO, ...)` 嚴格核對 `st_dev`、`st_ino`、`st_mode & S_IFMT`、`soi_so`、`soi_kind == SOCKINFO_KERN_CTL`、`kcsi_id`、`kcsi_unit` 及 `kcsi_name == "com.apple.net.utun_control"`；完全一致回傳 `0`，否則回傳 `errno`（或 `ESTALE`）。保留既有 `xiliu_broker_resource` 完整不變。

#### 於 `L221` 後追加以下函式
```objc
int xiliu_broker_verify_utun_fast(
    int fd,
    uint64_t expected_dev,
    uint64_t expected_ino,
    uint32_t expected_mode,
    uint64_t expected_object,
    uint32_t expected_control_id,
    uint32_t expected_unit
) {
 struct stat st = {0};
 if (fstat(fd, &st) != 0) {
  return errno ? errno : EBADF;
 }
 if ((uint64_t)st.st_dev != expected_dev ||
     (uint64_t)st.st_ino != expected_ino ||
     (uint32_t)(st.st_mode & S_IFMT) != expected_mode ||
     !S_ISSOCK(st.st_mode)) {
  return ESTALE;
 }
 struct socket_fdinfo info = {0};
 if (proc_pidfdinfo(getpid(), fd, PROC_PIDFDSOCKETINFO, &info, sizeof(info)) != (int)sizeof(info)) {
  return errno ? errno : ESTALE;
 }
 if (!info.psi.soi_so ||
     info.psi.soi_so != expected_object ||
     info.psi.soi_kind != SOCKINFO_KERN_CTL) {
  return ESTALE;
 }
 struct kern_ctl_info *k = &info.psi.soi_proto.pri_kern_ctl;
 if (k->kcsi_id != expected_control_id ||
     k->kcsi_unit != expected_unit ||
     strncmp(k->kcsi_name, "com.apple.net.utun_control", sizeof(k->kcsi_name)) != 0) {
  return ESTALE;
 }
 return 0;
}
```
> **注意**：確認檔案頂部已 `#include <string.h>` 或經由 Foundation 間接引入 `strncmp`；為避免嚴格編譯警告，建議在 `L17` `#include <sys/sysctl.h>` 下方補上 `#include <string.h>`。

---

### 檔案 3：`NativeCoreWorker/internal/parent/broker_darwin.go`
- **目標行段**：`L1-L54`（於 `ObserveResource` 後追加 `VerifyUTUNResourceFast`）
- **改動說明**：新增 `VerifyUTUNResourceFast(fd int, expected ResourceIdentity) error` Go 包裝函式，直接呼叫 `C.xiliu_broker_verify_utun_fast`，不經過任何 JSON 編解碼。

#### 改動區塊（在 `L10-L13` import 補上 `"golang.org/x/sys/unix"`，並於 `L40` `ObserveResource` 結束後新增）
```go
func VerifyUTUNResourceFast(fd int, expected ResourceIdentity) error {
	if fd < 0 || expected.Object == 0 || expected.ControlName != "com.apple.net.utun_control" {
		return errors.New("ownedTUNIdentityChanged")
	}
	rc := C.xiliu_broker_verify_utun_fast(
		C.int(fd),
		C.uint64_t(expected.Device),
		C.uint64_t(expected.Inode),
		C.uint32_t(expected.Mode),
		C.uint64_t(expected.Object),
		C.uint32_t(expected.ControlID),
		C.uint32_t(expected.Unit),
	)
	if rc == 0 {
		return nil
	}
	if rc == C.int(unix.EBADF) {
		return unix.EBADF
	}
	return errors.New("ownedTUNIdentityChanged")
}
```

---

### 檔案 4：`NativeCoreWorker/internal/platform/tun_owner_darwin.go`
- **目標行段**：`L1-L106`（完整重構 `OwnedTUNFD` 鎖與驗證模型）
- **改動說明**：
  - 將 `mu sync.Mutex` 改為 `mu sync.RWMutex`，並加入 `lastVerifiedNano atomic.Int64` 與常數 `tunIdentityRecheckInterval = 30 * time.Second`。
  - `NewOwnedTUNFD(fd)` 邏輯不變，建立時設定 `lastVerifiedNano` 為 `time.Now().UnixNano()`。
  - `WithDescriptor(fn)`:
    1. **快速路徑（99.999% 封包）**：取得 `o.mu.RLock()`，檢查 `o.closeAttempted` 與 `o.firstErr`，再檢查 `now - o.lastVerifiedNano.Load() < int64(tunIdentityRecheckInterval)`。無需任何 CGO 或 syscall 直接在 `RLock` 下呼叫 `fn(o.fd)`，達成 **RX/TX 真實並發**且 `CloseDescriptor()`（需寫鎖）絕不會在 `fn` 執行期間關閉 `o.fd`。
    2. **30 秒週期重驗路徑**：若距上次驗證已達 30 秒，先 `RUnlock()` 再取得 `o.mu.Lock()`（寫鎖），雙重檢查時間戳與關閉／錯誤狀態，呼叫 `parent.VerifyUTUNResourceFast(o.fd, o.identity)`；失敗則永久寫入 `o.firstErr` 並回傳，成功則更新 `o.lastVerifiedNano.Store(now)` 並釋放寫鎖、重取讀鎖執行 `fn(o.fd)`。
    3. **`EBADF` 毒化路徑**：若 `fn(o.fd)` 回傳 `unix.EBADF`，釋放讀鎖後取得寫鎖將 `o.firstErr = err`（若尚未設定），確保後續所有呼叫立即拒絕。
  - `CloseDescriptor()` 取得寫鎖 `o.mu.Lock()`，保證待所有進行中 `WithDescriptor` 返回後才 `unix.Close(o.fd)`。

#### 改動後完整內容（替換 `L1-L106`）
```go
//go:build darwin && cgo

package platform

import (
	"errors"
	"fmt"
	"sync"
	"sync/atomic"
	"time"

	"golang.org/x/sys/unix"
	"local.xiliu/nativeworker/internal/ownedtun"
	"local.xiliu/nativeworker/internal/parent"
)

const tunIdentityRecheckInterval = 30 * time.Second

// OwnedTUNFD takes exclusive ownership of an OS utun file descriptor received
// over SCM_RIGHTS or inherited explicitly by the session, validating kernel
// resource identity at open and periodically via lightweight C verification,
// while permitting concurrent RX/TX borrows serialized against CloseDescriptor.
type OwnedTUNFD struct {
	mu               sync.RWMutex
	fd               int
	identity         parent.ResourceIdentity
	lastVerifiedNano atomic.Int64
	closeAttempted   bool
	closed           bool
	firstErr         error
	closeErr         error
}

var _ ownedtun.DescriptorOwner = (*OwnedTUNFD)(nil)

func NewOwnedTUNFD(fd int) (*OwnedTUNFD, error) {
	if fd < 0 {
		return nil, errors.New("ownedTUNInvalidDescriptor")
	}
	flags, err := unix.FcntlInt(uintptr(fd), unix.F_GETFD, 0)
	if err != nil {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("ownedTUNGetFD: %w", err)
	}
	if _, err := unix.FcntlInt(uintptr(fd), unix.F_SETFD, flags|unix.FD_CLOEXEC); err != nil {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("ownedTUNSetCloexec: %w", err)
	}
	id, err := parent.ObserveResource(fd)
	if err != nil {
		_ = unix.Close(fd)
		return nil, fmt.Errorf("ownedTUNObserve: %w", err)
	}
	if id.Object == 0 || id.ControlName != "com.apple.net.utun_control" {
		_ = unix.Close(fd)
		return nil, errors.New("ownedTUNNotUtunControlSocket")
	}
	owned := &OwnedTUNFD{fd: fd, identity: id}
	owned.lastVerifiedNano.Store(time.Now().UnixNano())
	return owned, nil
}

func (o *OwnedTUNFD) stateErrLocked() error {
	if o.closeAttempted {
		return errors.Join(errors.New("ownedTUNClosed"), o.firstErr, o.closeErr)
	}
	if o.firstErr != nil {
		return o.firstErr
	}
	return nil
}

func (o *OwnedTUNFD) revalidateWriteLocked(now int64) error {
	if err := o.stateErrLocked(); err != nil {
		return err
	}
	if now-o.lastVerifiedNano.Load() < int64(tunIdentityRecheckInterval) {
		return nil
	}
	if err := parent.VerifyUTUNResourceFast(o.fd, o.identity); err != nil {
		o.firstErr = err
		return o.firstErr
	}
	o.lastVerifiedNano.Store(now)
	return nil
}

func (o *OwnedTUNFD) WithDescriptor(fn func(int) error) error {
	if o == nil {
		return errors.New("ownedTUNMissing")
	}
	now := time.Now().UnixNano()
	if now-o.lastVerifiedNano.Load() >= int64(tunIdentityRecheckInterval) {
		o.mu.Lock()
		err := o.revalidateWriteLocked(now)
		o.mu.Unlock()
		if err != nil {
			return err
		}
	}

	o.mu.RLock()
	if err := o.stateErrLocked(); err != nil {
		o.mu.RUnlock()
		return err
	}
	err := fn(o.fd)
	o.mu.RUnlock()

	if errors.Is(err, unix.EBADF) {
		o.mu.Lock()
		if o.firstErr == nil {
			o.firstErr = err
		}
		o.mu.Unlock()
	}
	return err
}

func (o *OwnedTUNFD) CloseDescriptor() error {
	if o == nil {
		return nil
	}
	o.mu.Lock()
	defer o.mu.Unlock()
	if o.closeAttempted {
		return errors.Join(o.firstErr, o.closeErr)
	}
	o.closeAttempted = true
	err := unix.Close(o.fd)
	o.closeErr = err
	o.closed = err == nil
	if err != nil && o.firstErr == nil {
		o.firstErr = err
	}
	return errors.Join(o.firstErr, o.closeErr)
}
```
- **邊界條件檢查**：`TestOwnedTUNFDRejectsInvalidAndNonUtunDescriptors`（`tun_owner_darwin_test.go`）與 `owner_burst_tun_regression_test.go` 介面與錯誤字串（`ownedTUNInvalidDescriptor`、`ownedTUNNotUtunControlSocket`、`ownedTUNMissing`、`ownedTUNClosed`、`ownedTUNIdentityChanged`）完全相容。

---

### 檔案 5：`NativeCoreWorker/internal/ownedtun/rawfile/rawfile_darwin.go`
- **目標行段**：`L110-L193`（`Poller` 結構、`NewPoller`、`use`、`Wait`、新增 `Wake`、`Close`、`Receipt`）
- **改動說明**：
  1. `Poller.mu` 從 `sync.Mutex` 改為 `sync.RWMutex`：
     - `use(body)` 改持 `RLock()` 執行 `body(kq)`，使 `Wait()` 阻塞在 `unix.Kevent(..., nil)` 時，`Wake()` 可並發取得 `RLock()` 觸發 `EVFILT_USER` 而不死鎖；同時 `Close()` 取得寫鎖 `Lock()`，保證在所有 `Kevent` 返回後才關閉 `kq`。
     - 若 `body` 回傳 `unix.EBADF`，於 `RUnlock()` 後呼叫 `p.record(err)`（取寫鎖記錄並標記 `Unknown`）。
  2. `NewPoller` 額外註冊 `{Ident: pollerWakeIdent, Filter: unix.EVFILT_USER, Flags: unix.EV_ADD | unix.EV_CLEAR}`（`pollerWakeIdent = 1`）。
  3. `Poller.Wait` 移除 `timeout := unix.Timespec{Nsec: 25_000_000}`，改傳 **`nil`**（無限阻塞，**0 Hz 閒置喚醒**），並將 `events` 陣列擴大為 `[3]unix.Kevent_t`（容納 `stopHint`、`targetHint`、`pollerWakeIdent`）。
  4. 新增 `Poller.Wake() error` 觸發 `EVFILT_USER` + `unix.NOTE_TRIGGER`，供 `ownedChannelEndpoint.Attach(nil)` 等非 `StopFD` 取消路徑即時（< 0.1 ms）喚醒 `Wait()`。

#### 改動區塊（替換 `L107-L193`）
```go
const pollerWakeIdent uint64 = 1

// kq never escapes this owner. There is no claim that fstat of a kqueue gives
// a unique kernel object. Original allocation + exclusive borrow/close barrier
// is its authority; any EBADF permanently revokes it without a fresh lookup.
type Poller struct {
	mu                  sync.RWMutex
	kq                  int
	stop                *stopfd.StopFD
	stopHint, targetHint uint64
	direction           int16
	receipt             Receipt
}

func NewPoller(stop *stopfd.StopFD, owner Borrower, write bool) (*Poller, error) {
	p := &Poller{kq: -1, stop: stop, direction: unix.EVFILT_READ}
	if write {
		p.direction = unix.EVFILT_WRITE
	}
	if stop == nil || owner == nil {
		return p, errors.New("pollerOriginalOwnerMissing")
	}
	syscall.ForkLock.RLock()
	kq, err := unix.Kqueue()
	if err == nil {
		p.kq = kq
		p.receipt.Acquired = true
		flags, e := unix.FcntlInt(uintptr(kq), unix.F_GETFD, 0)
		err = e
		if err == nil {
			_, err = unix.FcntlInt(uintptr(kq), unix.F_SETFD, flags|unix.FD_CLOEXEC)
		}
	}
	syscall.ForkLock.RUnlock()
	if err != nil {
		p.record(err)
		return p, err
	}
	err = stop.WithReadDescriptor(func(stopFD int) error {
		return owner.WithDescriptor(func(fd int) error {
			// Registration observes only borrowed original integers. Hints below are
			// event correlation; subsequent TUN I/O reacquires the real owner's barrier.
			p.stopHint = uint64(stopFD)
			p.targetHint = uint64(fd)
			return p.use(func(kq int) error {
				events := []unix.Kevent_t{
					{Ident: p.stopHint, Filter: unix.EVFILT_READ, Flags: unix.EV_ADD | unix.EV_ENABLE},
					{Ident: p.targetHint, Filter: p.direction, Flags: unix.EV_ADD | unix.EV_ENABLE},
					{Ident: pollerWakeIdent, Filter: unix.EVFILT_USER, Flags: unix.EV_ADD | unix.EV_CLEAR},
				}
				_, e := unix.Kevent(kq, events, nil, nil)
				return e
			})
		})
	})
	if err != nil {
		p.record(err)
	}
	return p, err
}

func (p *Poller) record(err error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.recordLocked(err)
}

func (p *Poller) recordLocked(err error) {
	if err == nil {
		return
	}
	if p.receipt.FirstError == nil {
		p.receipt.FirstError = err
	}
	if errors.Is(err, unix.EBADF) {
		p.receipt.Unknown = true
	}
}

func (p *Poller) use(body func(int) error) error {
	p.mu.RLock()
	if !p.receipt.Acquired || p.receipt.CloseAttempted || p.receipt.Unknown {
		err := errors.Join(errors.New("pollerRetiredOrUnknown"), p.receipt.FirstError, p.receipt.CloseError)
		p.mu.RUnlock()
		return err
	}
	kq := p.kq
	err := body(kq)
	p.mu.RUnlock()
	if errors.Is(err, unix.EBADF) {
		p.record(err)
	}
	return err
}

// Wake triggers the EVFILT_USER event to interrupt a blocked Wait immediately
// without polling timers or writing to stopFD.
func (p *Poller) Wake() error {
	if p == nil {
		return nil
	}
	return p.use(func(kq int) error {
		trigger := []unix.Kevent_t{{
			Ident:  pollerWakeIdent,
			Filter: unix.EVFILT_USER,
			Fflags: unix.NOTE_TRIGGER,
		}}
		_, e := unix.Kevent(kq, trigger, nil, nil)
		return e
	})
}

func (p *Poller) Wait(stopped func() bool) (stop bool, err error) {
	if stopped() || p.stop.Stopped() {
		return true, nil
	}
	var events [3]unix.Kevent_t
	var count int
	err = p.use(func(kq int) error {
		// Block indefinitely with nil timeout (0 Hz idle wakeup); stopFD
		// EVFILT_READ and Wake() EVFILT_USER both interrupt Kevent immediately.
		var e error
		count, e = unix.Kevent(kq, nil, events[:], nil)
		return e
	})
	if err != nil {
		return false, err
	}
	var eventError error
	var signaled bool
	for i := 0; i < count; i++ {
		event := events[i]
		if event.Ident == p.stopHint && event.Filter == unix.EVFILT_READ {
			signaled = true
			if event.Flags&unix.EV_ERROR != 0 {
				if event.Data != 0 {
					eventError = errors.Join(eventError, unix.Errno(event.Data))
				} else {
					eventError = errors.Join(eventError, unix.EIO)
				}
			}
			if event.Flags&unix.EV_EOF != 0 {
				eventError = errors.Join(eventError, unix.EPIPE)
			}
		}
		if event.Ident == p.targetHint && event.Filter == p.direction {
			if event.Flags&unix.EV_ERROR != 0 {
				if event.Data != 0 {
					eventError = errors.Join(eventError, unix.Errno(event.Data))
				} else {
					eventError = errors.Join(eventError, unix.ECONNRESET)
				}
			}
			if event.Flags&unix.EV_EOF != 0 {
				eventError = errors.Join(eventError, unix.ECONNRESET)
			}
		}
	}
	// A simultaneous stop event must not erase a real event error from the
	// same original Kevent call.
	return signaled || stopped() || p.stop.Stopped(), eventError
}

func (p *Poller) Close() error {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.receipt.CloseAttempted || p.receipt.Unknown {
		return errors.Join(p.receipt.FirstError, p.receipt.CloseError)
	}
	if !p.receipt.Acquired {
		return p.receipt.FirstError
	}
	p.receipt.CloseAttempted = true
	p.receipt.CloseCalls = 1
	err := unix.Close(p.kq)
	p.receipt.CloseError = err
	p.receipt.Closed = err == nil
	if err != nil {
		p.receipt.Unknown = true
		p.recordLocked(err)
	}
	return errors.Join(p.receipt.FirstError, err)
}

func (p *Poller) Receipt() Receipt {
	p.mu.RLock()
	defer p.mu.RUnlock()
	return p.receipt
}
```
- **邊界條件檢查**：`TestNativeTunGVisorWritePacketEndpointAndTransientErrors` 在 `ep.Attach(nil)` 要求於 `< 200ms` 內退出，配合檔案 6、7 的 `wakeReadPoller()` 後實測退出時間將低於 1 ms。

---

### 檔案 6：`NativeCoreWorker/internal/ownedtun/tun_darwin.go`
- **目標行段**：
  - `L52-L69`（`NativeTun` 結構新增 `writeIovecs []unix.Iovec`）
  - `L112-L115`（`New` 預配置 `t.writeIovecs = make([]unix.Iovec, 0, 16)`）
  - `L174-L216`（新增 `wakeReadPoller()` 與 `batchReadUntil(stopExtra func() bool)` 供 gVisor `readPump` 批次收包）
- **改動說明**：
  1. 在 `NativeTun` 結構補上 `writeIovecs []unix.Iovec`（由 `t.writeAccess` 保護），於 `New()` 預先配置容量 `16`，供 `WritePacket` 零配置複用。
  2. 新增 `wakeReadPoller()` 呼叫 `t.readPoller.Wake()`，供 `ownedChannelEndpoint.Attach` 在取消舊 `readPump` context 後立即中斷無逾時的 `kqueue` 等待。
  3. 抽離 `BatchRead()` 內部邏輯為 `batchReadUntil(stopExtra func() bool) ([]*buf.Buffer, error)`，讓 `BatchRead()` 呼叫 `t.batchReadUntil(nil)`，而 `ownedChannelEndpoint.readPump` 在 `EXP_MultiPendingPackets == true` 時呼叫 `t.batchReadUntil(stopExtra)` 透過 `recvmsg_x` 單次系統呼叫收回整個突發批次！

#### 改動區塊 A（`L52-L69` 結構新增欄位）
在 `msgHdrs,msgHdrsOutput []rawfile.MsgHdrX` 下方新增：
```go
 writeIovecs []unix.Iovec
```
於 `New()` 的 `L114` 後新增：
```go
 t.writeIovecs=make([]unix.Iovec,0,16)
```

#### 改動區塊 B（`L183` 後新增 `wakeReadPoller`，並改寫 `L192-L216` `BatchRead`）
```go
func (t *NativeTun) wakeReadPoller() {
	if t.readPoller != nil {
		_ = t.readPoller.Wake()
	}
}

func (t *NativeTun) BatchRead() ([]*buf.Buffer, error) {
	return t.batchReadUntil(nil)
}

func (t *NativeTun) batchReadUntil(stopExtra func() bool) ([]*buf.Buffer, error) {
	if err := t.enter(); err != nil {
		return nil, err
	}
	defer t.operations.Done()
	t.readAccess.Lock()
	defer t.readAccess.Unlock()
	stopped := t.stopped
	if stopExtra != nil {
		stopped = func() bool { return t.stopped() || stopExtra() }
	}
	if stopped() {
		return nil, os.ErrClosed
	}
	for i := 0; i < t.batchSize; i++ {
		vectors := t.iovecs[i].nextIovecs()
		// Preserve full zeroing required by older Darwin recvmsg_x kernels.
		t.msgHdrs[i] = rawfile.MsgHdrX{}
		t.msgHdrs[i].Msg.Iov = &vectors[0]
		t.msgHdrs[i].Msg.Iovlen = 2
	}
	n, err := rawfile.BlockingRecvMMsgUntilStopped(t.readPoller, t.owner, t.msgHdrs, stopped)
	if err != nil {
		return nil, t.packetFailure(err)
	}
	if n < 0 {
		return nil, os.ErrClosed
	}
	if n == 0 {
		return nil, nil
	}
	if n > len(t.msgHdrs) {
		return nil, t.failure(errors.New("ownedTunBatchReadCountUnknown"))
	}
	// Validate every result before transferring any buffer ownership to caller.
	for i := 0; i < n; i++ {
		length := int(t.msgHdrs[i].DataLen)
		if length < PacketOffset || length-PacketOffset > t.iovecs[i].buffer.Cap() || t.msgHdrs[i].Msg.Flags&unix.MSG_TRUNC != 0 {
			return nil, t.failure(errors.New("ownedTunTruncatedPacket"))
		}
	}
	buffers := make([]*buf.Buffer, 0, n)
	for i := 0; i < n; i++ {
		buffer := t.iovecs[i].buffer
		t.iovecs[i].buffer = nil
		buffer.Truncate(int(t.msgHdrs[i].DataLen) - PacketOffset)
		buffers = append(buffers, buffer)
	}
	return buffers, nil
}
```

---

### 檔案 7：`NativeCoreWorker/internal/ownedtun/tun_darwin_gvisor.go`
- **目標行段**：
  - `L48-L60`（`WritePacket` 複用 `t.writeIovecs` 取代每包 `make([]unix.Iovec, 0, 8)`）
  - `L123-L128`（`Attach` 呼叫 `prevCancel()` 後立即呼叫 `e.tun.wakeReadPoller()`）
  - `L148-L186`（`readPump` 移除冗餘 `copied := make+copy`；當 `e.tun.options.EXP_MultiPendingPackets` 開啟時改用 `batchReadUntil` 批次收取並即時 `Release()` `buf.Buffer` 歸還池）
- **改動說明**：
  - `gVisor` 的 `buffer.MakeWithData(payload)` 內部會立即呼叫 `NewViewWithData(payload)` 分配右適大小的 pooled chunk 並將 `payload` 複製進去（已實證於 `gvisor/pkg/buffer/buffer.go:43-50`），因此原本 `copied := make([]byte, len(payload)); copy(copied, payload)` 完全是雙重拷貝＋無池化堆積分配！移除後每包直接省去一次 Go heap alloc 與一次 `memmove`。
  - 當 `EXP_MultiPendingPackets == true`（正式 macOS TUN 執行路徑），`readPump` 走 `batchReadUntil(stopExtra)` 一次系統呼叫讀取整批封包，逐一注入 gVisor 並 `b.Release()` 歸還 `sing/common/buf` 池；當 `EXP_MultiPendingPackets == false`（如 `socketpair` 單測），保留單包 `readUntil` 並套用零雙重拷貝優化。
  - 在 `WritePacket` 透過 `iovecs := t.writeIovecs[:0]` 複用預配置切片（並於結束前將 `t.writeIovecs = iovecs[:0]` 保留容量，同時將元素清零以防保留對 `pkt` 底層指標的參考）。

#### 改動區塊 A（替換 `L48-L61`）
```go
	iovecs := t.writeIovecs[:0]
	iovecs = append(iovecs, headVec)
	dataLen := 0
	for _, s := range pkt.AsSlices() {
		if len(s) == 0 {
			continue
		}
		dataLen += len(s)
		iovecs = rawfile.AppendIovecFromBytes(iovecs, s, rawfile.MaxIovs)
	}
	defer func() {
		clear(iovecs)
		t.writeIovecs = iovecs[:0]
	}()
	if dataLen == 0 {
		return 0, nil
	}
```

#### 改動區塊 B（替換 `L123-L128`）
```go
	if prevCancel != nil {
		prevCancel()
		e.tun.wakeReadPoller()
	}
	e.Endpoint.Attach(dispatcher)
	e.wg.Wait()
```

#### 改動區塊 C（替換 `L148-L186`）
```go
func (e *ownedChannelEndpoint) injectPayload(payload []byte) {
	if len(payload) == 0 {
		return
	}
	var proto tcpip.NetworkProtocolNumber
	switch header.IPVersion(payload) {
	case header.IPv4Version:
		proto = gHdr.IPv4ProtocolNumber
	case header.IPv6Version:
		proto = gHdr.IPv6ProtocolNumber
	default:
		return
	}
	// buffer.MakeWithData immediately copies payload into a right-sized pooled
	// gVisor chunk (NewViewWithData), so no intermediate heap []byte copy is needed.
	pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{
		Payload: buffer.MakeWithData(payload),
	})
	e.InjectInbound(proto, pkt)
	pkt.DecRef()
}

func (e *ownedChannelEndpoint) readPump(ctx context.Context) {
	defer e.wg.Done()
	stopExtra := func() bool { return ctx.Err() != nil }

	e.tun.mu.Lock()
	useBatch := e.tun.options.EXP_MultiPendingPackets
	e.tun.mu.Unlock()

	if useBatch {
		for {
			buffers, err := e.tun.batchReadUntil(stopExtra)
			if err != nil {
				if ctx.Err() != nil || errors.Is(err, os.ErrClosed) || !isTransientPacketIOError(err) {
					return
				}
				select {
				case <-ctx.Done():
					return
				case <-time.After(5 * time.Millisecond):
					continue
				}
			}
			for _, b := range buffers {
				e.injectPayload(b.Bytes())
				b.Release()
			}
		}
	}

	buf := make([]byte, e.mtu+PacketOffset)
	for {
		n, err := e.tun.readUntil(buf, stopExtra)
		if err != nil {
			if ctx.Err() != nil || errors.Is(err, os.ErrClosed) || !isTransientPacketIOError(err) {
				return
			}
			select {
			case <-ctx.Done():
				return
			case <-time.After(5 * time.Millisecond):
				continue
			}
		}
		if n <= PacketOffset {
			continue
		}
		e.injectPayload(buf[PacketOffset:n])
	}
}
```
> **提示**：若專案 `go.mod` 宣告 `go 1.25.5`（已確認於 `NativeCoreWorker/go.mod:3`），內建 `clear(iovecs)` 原生支援，零額外匯入。

---

### 檔案 8：`NativeCoreWorker/internal/platform/darwin_stream.go`
- **目標行段**：`L1-L204`
- **改動說明**：
  - 保留 `NewDarwinStream(id, snapshot)` 預設行為（`pollInterval = time.Second`、`wakeCh = nil`）讓既有的 `darwin_stream_retry_test.go`（5 個測試）100% 無縫通過且不逾時。
  - 新增 `DarwinWakeSource` 介面（`C() <-chan struct{}` 與 `Close() error`）及建構函式 `NewEventDrivenDarwinStream(id Identity, snapshot func(context.Context) (Update, error), wake DarwinWakeSource, fallbackInterval time.Duration)`：
    - 若提供 `wake != nil`，將週期保底校驗設為 `fallbackInterval`（預設 30 秒），平時僅等待 `<-wake.C()` 與 `<-ticker.C`，收到 `PF_ROUTE` 喚醒後做 50 ms 防抖（coalesce 連續路由變更事件）立即重採樣，閒置時將 `FetchRIB` + `ParseRIB` + `json.Marshal` 降幅達 **97%**（從 60 次/分降至 2 次/分），而網路切換延遲從平均 500 ms 降至 **< 50 ms**。
    - 若 `wake == nil`（例如受限沙盒無法開啟 `AF_ROUTE` socket）且 `fallbackInterval > time.Second`，改用自適應退避（1s → 2s → 5s → 15s，有變更或錯誤時立即重置回 1s）。
    - `Stop()` / `loop` 結束時務必關閉 `wake.Close()`，確保 `PF_ROUTE` 與 `kqueue` FD 零洩漏且 `Join` 快速結束。

#### 改動區塊（替換 `L12-L149` 與 `L168-L182`）
```go
const (
	darwinStreamDefaultRetryDelay       = 500 * time.Millisecond
	darwinStreamMaxConsecutiveErr       = 15
	darwinStreamDefaultPollInterval     = time.Second
	darwinStreamEventFallbackInterval   = 30 * time.Second
	darwinStreamEventDebounce           = 50 * time.Millisecond
)

// DarwinWakeSource signals asynchronous OS network/route changes to wake a
// DarwinStream immediately without 1 Hz polling.
type DarwinWakeSource interface {
	C() <-chan struct{}
	Close() error
}

// Actual OS observation source, distinct from PipeStream. Supports both
// event-driven wakeups (PF_ROUTE) with slow fallback reconciliation and
// bounded polling for tests or restricted environments.
type DarwinStream struct {
	mu               sync.Mutex
	expected         Identity
	snapshot         func(context.Context) (Update, error)
	wake             DarwinWakeSource
	pollInterval     time.Duration
	adaptiveBackoff  bool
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
	return &DarwinStream{
		expected:     id,
		snapshot:     snapshot,
		pollInterval: darwinStreamDefaultPollInterval,
		events:       make(chan Update, 8),
		done:         make(chan struct{}),
	}
}

func NewEventDrivenDarwinStream(
	id Identity,
	snapshot func(context.Context) (Update, error),
	wake DarwinWakeSource,
	fallbackInterval time.Duration,
) *DarwinStream {
	if fallbackInterval <= 0 {
		fallbackInterval = darwinStreamEventFallbackInterval
	}
	return &DarwinStream{
		expected:        id,
		snapshot:        snapshot,
		wake:            wake,
		pollInterval:    fallbackInterval,
		adaptiveBackoff: wake == nil,
		events:          make(chan Update, 8),
		done:            make(chan struct{}),
	}
}
```
並在 `loop`（替換 `L62-L149`）：
```go
func (s *DarwinStream) loop(ctx context.Context, id Identity, token string) {
	defer close(s.done)
	defer close(s.events)
	defer func() {
		if s.wake != nil {
			_ = s.wake.Close()
		}
	}()

	baseInterval := s.pollInterval
	if baseInterval <= 0 {
		baseInterval = darwinStreamDefaultPollInterval
	}
	currentInterval := baseInterval
	if s.adaptiveBackoff {
		currentInterval = time.Second
	}

	retryDelay := s.retryDelay
	if retryDelay <= 0 {
		retryDelay = darwinStreamDefaultRetryDelay
	}
	maxConsecutive := s.maxConsecutive
	if maxConsecutive <= 0 {
		maxConsecutive = darwinStreamMaxConsecutiveErr
	}
	consecutiveErrs := 0

	var wakeCh <-chan struct{}
	if s.wake != nil {
		wakeCh = s.wake.C()
	}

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
			if s.adaptiveBackoff {
				currentInterval = time.Second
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
		changed := previous != current
		if changed {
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
		if s.adaptiveBackoff {
			if changed {
				currentInterval = time.Second
			} else if currentInterval < baseInterval {
				currentInterval *= 2
				if currentInterval > baseInterval {
					currentInterval = baseInterval
				}
			}
		}

		waitTimer := time.NewTimer(currentInterval)
		select {
		case <-ctx.Done():
			waitTimer.Stop()
			return
		case <-waitTimer.C:
		case _, ok := <-wakeCh:
			waitTimer.Stop()
			if !ok {
				wakeCh = nil
				s.adaptiveBackoff = true
				currentInterval = 2 * time.Second
				continue
			}
			// Coalesce bursty kernel PF_ROUTE messages briefly before re-snapshotting.
			debounce := time.NewTimer(darwinStreamEventDebounce)
			select {
			case <-ctx.Done():
				debounce.Stop()
				return
			case <-debounce.C:
			}
			// Drain any buffered duplicate wakeup signal.
			select {
			case <-wakeCh:
			default:
			}
		}
	}
}
```
在 `Stop()`（`L175-L181`）於未啟動（`s.cancel == nil`）分支亦補上 `if s.wake != nil { _ = s.wake.Close() }`，確保未 `Bind` 就 `Stop` 時不漏關 `PF_ROUTE` socket。

---

### 檔案 9：`NativeCoreWorker/internal/platform/darwin_host.go`
- **目標行段**：
  - `L361-L373`（`CreateDefaultInterfaceMonitor` 與 `StartNeighborMonitor`）
  - `L505-L515`（`startWIFI`）
  - 新增檔案末尾的 `pfRouteWakeSource`（實作 `DarwinWakeSource`，開啟 Darwin `AF_ROUTE` raw socket + `kqueue` + `EVFILT_USER` 乾淨關閉）
- **改動說明**：
  - `newPFRouteWakeSource()` 開啟非阻塞 `unix.Socket(unix.AF_ROUTE, unix.SOCK_RAW, unix.AF_UNSPEC)`（設 `FD_CLOEXEC`）與專屬 `kqueue`（設 `FD_CLOEXEC`），註冊 `EVFILT_READ`（route socket）與 `EVFILT_USER`（立即停止喚醒）。背景 goroutine 阻塞在無逾時 `unix.Kevent`，收到任何路由／網卡／位址變更訊息即 drain socket 並向 `ch`（緩衝 1）送出非阻塞通知。`Close()` 觸發 `EVFILT_USER`、等待 goroutine 結束後關閉 `routeFD` 與 `kq`（透過 `sync.Once` 保證冪等與零 FD 洩漏）。
  - 若 `newPFRouteWakeSource()` 失敗（回傳 `nil`），`NewEventDrivenDarwinStream` 自動降級為自適應退避輪詢（`1s → 2s → 4s → 8s → 15s/30s`），不影響監控啟動！
  - `CreateDefaultInterfaceMonitor`（L361-365）：改用 `NewEventDrivenDarwinStream(h.id, ..., newPFRouteWakeSource(), 30*time.Second)`。
  - `StartNeighborMonitor`（L366-373）：改用 `NewEventDrivenDarwinStream(h.id, ..., newPFRouteWakeSource(), 30*time.Second)`。
  - `startWIFI`（L505-515）：改用 `NewEventDrivenDarwinStream(h.id, ..., newPFRouteWakeSource(), 15*time.Second)`，Wi-Fi 介面變動時立即喚醒，閒置時將 CoreWLAN/SystemConfiguration ObjC 呼叫降為每 15 秒一次。

#### 改動區塊 A（替換 `L361-L373`）
```go
	case CreateDefaultInterfaceMonitor:
		return NewEventDrivenDarwinStream(h.id, func(ctx context.Context) (Update, error) {
			iface, e := h.backend.defaultInterface(ctx)
			return Update{Interface: iface}, e
		}, newPFRouteWakeSource(), 30*time.Second), nil
	case StartNeighborMonitor:
		return NewEventDrivenDarwinStream(h.id, func(ctx context.Context) (Update, error) {
			if e := ctx.Err(); e != nil {
				return Update{}, e
			}
			values, e := h.backend.neighbors()
			return Update{Neighbors: values}, e
		}, newPFRouteWakeSource(), 30*time.Second), nil
```

#### 改動區塊 B（替換 `L505-L515`）
```go
	stream := NewEventDrivenDarwinStream(h.id, func(ctx context.Context) (Update, error) {
		facts, e := h.backend.facts()
		if e != nil {
			return Update{}, e
		}
		if facts.WIFI.State != "observed" || facts.WIFI.SSID == nil || facts.WIFI.BSSID == nil {
			return Update{}, ErrPermission
		}
		state := adapter.WIFIState{SSID: *facts.WIFI.SSID, BSSID: *facts.WIFI.BSSID}
		return Update{WIFI: &state}, ctx.Err()
	}, newPFRouteWakeSource(), 15*time.Second)
```

#### 改動區塊 C（於 `L584` 檔案末尾追加 `pfRouteWakeSource`）
```go
const pfRouteWakeStopIdent uint64 = 1

type pfRouteWakeSource struct {
	routeFD   int
	kq        int
	ch        chan struct{}
	done      chan struct{}
	closeOnce sync.Once
	closeErr  error
}

func newPFRouteWakeSource() DarwinWakeSource {
	routeFD, err := unix.Socket(unix.AF_ROUTE, unix.SOCK_RAW, unix.AF_UNSPEC)
	if err != nil {
		return nil
	}
	unix.CloseOnExec(routeFD)
	if err := unix.SetNonblock(routeFD, true); err != nil {
		_ = unix.Close(routeFD)
		return nil
	}
	kq, err := unix.Kqueue()
	if err != nil {
		_ = unix.Close(routeFD)
		return nil
	}
	unix.CloseOnExec(kq)
	reg := []unix.Kevent_t{
		{Ident: uint64(routeFD), Filter: unix.EVFILT_READ, Flags: unix.EV_ADD | unix.EV_ENABLE},
		{Ident: pfRouteWakeStopIdent, Filter: unix.EVFILT_USER, Flags: unix.EV_ADD | unix.EV_CLEAR},
	}
	if _, err := unix.Kevent(kq, reg, nil, nil); err != nil {
		_ = unix.Close(kq)
		_ = unix.Close(routeFD)
		return nil
	}
	src := &pfRouteWakeSource{
		routeFD: routeFD,
		kq:      kq,
		ch:      make(chan struct{}, 1),
		done:    make(chan struct{}),
	}
	go src.loop()
	return src
}

func (p *pfRouteWakeSource) C() <-chan struct{} { return p.ch }

func (p *pfRouteWakeSource) loop() {
	defer close(p.done)
	defer close(p.ch)
	var events [2]unix.Kevent_t
	var scratch [4096]byte
	for {
		n, err := unix.Kevent(p.kq, nil, events[:], nil)
		if err != nil {
			if errors.Is(err, unix.EINTR) {
				continue
			}
			return
		}
		signaled := false
		for i := 0; i < n; i++ {
			ev := events[i]
			if ev.Ident == pfRouteWakeStopIdent && ev.Filter == unix.EVFILT_USER {
				return
			}
			if ev.Ident == uint64(p.routeFD) && ev.Filter == unix.EVFILT_READ {
				for {
					rn, rerr := unix.Read(p.routeFD, scratch[:])
					if rn > 0 {
						signaled = true
						continue
					}
					if errors.Is(rerr, unix.EINTR) {
						continue
					}
					break
				}
			}
		}
		if signaled {
			select {
			case p.ch <- struct{}{}:
			default:
			}
		}
	}
}

func (p *pfRouteWakeSource) Close() error {
	p.closeOnce.Do(func() {
		trigger := []unix.Kevent_t{{
			Ident:  pfRouteWakeStopIdent,
			Filter: unix.EVFILT_USER,
			Fflags: unix.NOTE_TRIGGER,
		}}
		_, _ = unix.Kevent(p.kq, trigger, nil, nil)
		<-p.done
		p.closeErr = errors.Join(unix.Close(p.kq), unix.Close(p.routeFD))
	})
	return p.closeErr
}
```

---

### 檔案 10：`dependencies/sing-box/protocol/tun/inbound.go`
- **目標行段**：`L244-L247`、`L352-L376`
- **改動說明**：在 macOS (`C.IsDarwin`) 啟用 `EXP_MultiPendingPackets` 的同時，同步設定 `EXP_SendMsgX: multiPendingPackets`（於建構期 `L245`）及在 `StartStateStart` 的 `FlowOutbound` 自動升級分支（`L361`、`L371`）一併設定 `t.tunOptions.EXP_SendMsgX = true`，讓 `NativeTun.BatchWrite` 走 Darwin `SYS_SENDMSG_X` 批次發包，大幅減少出站系統呼叫次數。

#### 改動區塊 A（`L244-L246`）
```go
			Logger:                                logger,
			EXP_MultiPendingPackets:               multiPendingPackets,
			EXP_SendMsgX:                          multiPendingPackets,
		},
```

#### 改動區塊 B（`L358-L374`）
```go
					if C.IsLinux {
						t.tunOptions.GSO = true
					} else {
						t.tunOptions.EXP_MultiPendingPackets = true
						t.tunOptions.EXP_SendMsgX = true
					}
					break
				}
			}
			for _, endpoint := range endpointManager.Endpoints() {
				if _, isFlowOutbound := endpoint.(adapter.FlowOutbound); isFlowOutbound && common.Contains(endpoint.Network(), N.NetworkTCP) {
					if C.IsLinux {
						t.tunOptions.GSO = true
					} else {
						t.tunOptions.EXP_MultiPendingPackets = true
						t.tunOptions.EXP_SendMsgX = true
					}
					break
				}
			}
```

---

### 檔案 11：`Sources/XiliuNativeUI/TidewayCSTModel.swift`
- **目標行段**：`L380-L401`（`TidewayDNSNetworkState`）、`L491-L505`（投影讀取）、`L992-L1117`（`setEnhancedTUN`）
- **改動說明**：
  1. `L388`：`package var tunStack: String = "mixed"`（修正原 `"system"`，與 sing-box macOS 預設一致，確保遊戲 UDP 零回歸）。
  2. `L500-L502`：當 JSON `tun["stack"]` 缺失或空字串時，維持 `"mixed"`；若有顯式設定（`"system"` / `"mixed"` / `"gvisor"`）則原樣投影。
  3. `L1099-L1109`（`setEnhancedTUN` 新建 `tun` 入站分支）：若呼叫端未指定 `stack`（`normalizedStack == nil` 或空字串），預設顯式寫入 `"stack": "mixed"`；若呼叫端傳入 `"system"` / `"mixed"` / `"gvisor"`，則寫入指定值（既有 `tun` 入站更新分支 `L1070-L1076` 同理：傳入 `"system"` 或 `"mixed"` 即切換寫入，傳入 `nil` 則保留使用者既有 `stack` 不覆寫）。

#### 改動區塊 A（`L388`）
```swift
    package var tunStack: String = "mixed"
```

#### 改動區塊 B（`L500-L502`）
```swift
            if let stack = tun["stack"] as? String, !stack.isEmpty {
                netDNS.tunStack = stack
            } else {
                netDNS.tunStack = "mixed"
            }
```

#### 改動區塊 C（`L1099-L1110`）
```swift
            var tunObj: [String: Any] = [
                "type": "tun",
                "tag": "tun-in",
                "address": [trimmedAddress],
                "mtu": mtu,
                "auto_route": true,
                "stack": (normalizedStack?.isEmpty == false ? normalizedStack! : "mixed")
            ]
```

---

### 檔案 12：`Sources/XiliuApp/TidewayNetworkDNSPage.swift`
- **目標行段**：`L24`、`L380-L392`、`L498`
- **改動說明**：同步 UI 預設值與下拉選單標籤為 `mixed` 預設（零遊戲 UDP 回歸），並清楚標示 `system`（高吞吐對比）與 `gvisor` 選項供本機 Mac A/B 實測切換。

#### 改動區塊 A（`L24`）
```swift
    @SwiftUI.State private var tunStack: String = "mixed"
```

#### 改動區塊 B（`L380-L392`）
```swift
                        HStack {
                            Text("協定棧 (stack)")
                                .frame(width: 140, alignment: .leading)
                            Picker("協定棧", selection: $tunStack) {
                                Text("mixed（混合棧，預設·遊戲 UDP 推薦）").tag("mixed")
                                Text("system（系統原生，高吞吐對比）").tag("system")
                                Text("gvisor（純使用者態）").tag("gvisor")
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 260)
                            Spacer()
                        }
```

#### 改動區塊 C（`L498`）
```swift
        tunStack = ["system", "mixed", "gvisor"].contains(state.tunStack) ? state.tunStack : "mixed"
```

---

## 4. 遠端 Linux ARM64 靜態自檢指令

在無 macOS SDK 的 Linux ARM64 環境完成編輯後，必須執行以下靜態自檢並全部退出碼為 `0`：

```bash
# 1. 檢查 Go 語法格式化（gofmt 不需 darwin build）
gofmt -l \
  NativeCoreWorker/internal/parent/broker_darwin.go \
  NativeCoreWorker/internal/platform/tun_owner_darwin.go \
  NativeCoreWorker/internal/platform/darwin_stream.go \
  NativeCoreWorker/internal/platform/darwin_host.go \
  NativeCoreWorker/internal/ownedtun/rawfile/rawfile_darwin.go \
  NativeCoreWorker/internal/ownedtun/tun_darwin.go \
  NativeCoreWorker/internal/ownedtun/tun_darwin_gvisor.go \
  dependencies/sing-box/protocol/tun/inbound.go

# 2. 確認熱路徑不再存在 25ms kqueue 輪詢與每包 ObserveResource
! grep -n '25_000_000' NativeCoreWorker/internal/ownedtun/rawfile/rawfile_darwin.go
! grep -n 'validateLocked' NativeCoreWorker/internal/platform/tun_owner_darwin.go
! grep -n 'copied := make' NativeCoreWorker/internal/ownedtun/tun_darwin_gvisor.go

# 3. 確認新增符號與 EXP_SendMsgX 已完整落盤
grep -n 'xiliu_broker_verify_utun_fast' \
  NativeCoreWorker/internal/parent/trust.h \
  NativeCoreWorker/internal/parent/trust_darwin.m \
  NativeCoreWorker/internal/parent/broker_darwin.go
grep -n 'EXP_SendMsgX' dependencies/sing-box/protocol/tun/inbound.go
grep -n 'EVFILT_USER' \
  NativeCoreWorker/internal/ownedtun/rawfile/rawfile_darwin.go \
  NativeCoreWorker/internal/platform/darwin_host.go
grep -n 'tunStack: String = "mixed"' Sources/XiliuNativeUI/TidewayCSTModel.swift

# 4. 品牌與併發紅線守衛（零 surge、零 @Observable、零 DispatchSemaphore）
! grep -rn -i 'surge' \
  NativeCoreWorker/internal/parent/trust.h \
  NativeCoreWorker/internal/parent/trust_darwin.m \
  NativeCoreWorker/internal/parent/broker_darwin.go \
  NativeCoreWorker/internal/platform/tun_owner_darwin.go \
  NativeCoreWorker/internal/platform/darwin_stream.go \
  NativeCoreWorker/internal/platform/darwin_host.go \
  NativeCoreWorker/internal/ownedtun/rawfile/rawfile_darwin.go \
  NativeCoreWorker/internal/ownedtun/tun_darwin.go \
  NativeCoreWorker/internal/ownedtun/tun_darwin_gvisor.go \
  Sources/XiliuNativeUI/TidewayCSTModel.swift \
  Sources/XiliuApp/TidewayNetworkDNSPage.swift
! grep -n '@Observable\|DispatchSemaphore' \
  Sources/XiliuNativeUI/TidewayCSTModel.swift \
  Sources/XiliuApp/TidewayNetworkDNSPage.swift
```

---

## 5. 本機 macOS 編譯與實機驗收清單

拉回本機 macOS 後，所有建置與測試指令**一律**經由 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 執行：

```bash
# 1. Go 核心與所有 darwin 套件單元測試（含 race detector）
/tmp/xiliu-shared-scratch/with_build_lock.sh go-wp01-test \
  "cd '/Volumes/My Shared Files/項目/macos代理/NativeCoreWorker' && \
   GOROOT='/Volumes/My Shared Files/項目/macos代理/.build/toolchains/go1.26.7/go' \
   PATH='/Volumes/My Shared Files/項目/macos代理/.build/toolchains/go1.26.7/go/bin':\"\$PATH\" \
   GOCACHE=/tmp/xiliu-shared-scratch/go-build-cache \
   GOTMPDIR=/tmp/xiliu-shared-scratch/go-tmp \
   CGO_ENABLED=1 \
   go test -v -race -tags 'with_gvisor,with_quic,with_dhcp,with_wireguard,with_utls,with_acme,with_clash_api,with_tailscale,with_naive_outbound,badlinkname,tfogo_checklinkname0' \
   ./internal/parent ./internal/platform ./internal/ownedtun/..."

# 2. 重建 sing-box 與 NativeCoreWorker
/tmp/xiliu-shared-scratch/with_build_lock.sh build-core-wp01 \
  "python3 '/Volumes/My Shared Files/項目/macos代理/scripts/build_patched_core.py' --update-product-core"

# 3. Swift 編譯與 UI 模型測試
/tmp/xiliu-shared-scratch/with_build_lock.sh swift-wp01-test \
  "swift test --scratch-path /tmp/xiliu-shared-scratch/swift-build --filter 'TidewayCSTModel|EnhancedTUN'"
```

**實機驗收指標**：
- `TestOwnedTUNFDRejectsInvalidAndNonUtunDescriptors`、`TestNativeTunGVisorWritePacketEndpointAndTransientErrors`（`ep.Attach(nil)` < 1 ms）、`TestDarwinStream*` 全數通過。
- 實機開啟 TUN 後閒置 60 秒，以 `sample` / Activity Monitor 觀察 `NativeCoreWorker` CPU 使用率 < 0.3%、閒置喚醒次數趨近 0 Hz。
- 實機於「網路與 DNS」分頁切換 `mixed` / `system` 協定棧並對比遊戲 UDP 與高速下載吞吐（`mixed` 保持預設零遊戲 UDP 回歸）。

---

## 6. 完成交接與提交規範

1. 完成所有檔案修改與第 4 節靜態自檢（全部退出碼 0）後，僅暫存本 WP 清單內的 12 個檔案。
2. 依標準 Commit Message 提交至 `feat/tideway-v21-upgrade` 分支：
   ```bash
   git add \
     NativeCoreWorker/internal/parent/trust.h \
     NativeCoreWorker/internal/parent/trust_darwin.m \
     NativeCoreWorker/internal/parent/broker_darwin.go \
     NativeCoreWorker/internal/platform/tun_owner_darwin.go \
     NativeCoreWorker/internal/ownedtun/rawfile/rawfile_darwin.go \
     NativeCoreWorker/internal/ownedtun/tun_darwin.go \
     NativeCoreWorker/internal/ownedtun/tun_darwin_gvisor.go \
     NativeCoreWorker/internal/platform/darwin_stream.go \
     NativeCoreWorker/internal/platform/darwin_host.go \
     dependencies/sing-box/protocol/tun/inbound.go \
     Sources/XiliuNativeUI/TidewayCSTModel.swift \
     Sources/XiliuApp/TidewayNetworkDNSPage.swift
   git commit -m "perf(core): eliminate per-packet TUN CGO validation, 40Hz kqueue poll, and 1Hz RIB polling"
   ```
3. 將本 WP 頂部 `Status` 更新為 `DONE (REMOTE-STATIC-VERIFIED)` 後交接給 `WP-02`。
