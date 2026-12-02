# WP-07：程序來源辨識（`find_process`）分級雙路徑架構與設定開關

| 欄位 | 內容 |
| :--- | :--- |
| **WP ID** | `WP-07` |
| **所屬階段（Phase）** | Phase 2 — 核心熱路徑與系統開銷最佳化 |
| **前置依賴（Dependencies）** | `WP-01` |
| **下游依賴（Downstream）** | `WP-14`（品牌與識別重構）；與 `WP-08`（流量統計歸屬）協作 |
| **工作分支（Branch）** | `feat/tideway-v21-upgrade` |
| **標準提交訊息（Commit Message）** | `perf(process): implement tiered dual-path find_process and settings toggle` |
| **目前狀態（Status）** | `DONE_REMOTE` |

---

## 1. 任務目標與設計原則

### 1.1 問題根因與效能瓶頸
目前 `NativeCoreWorker` 在 macOS 上實作 `FindConnectionOwner` 時，無論設定檔是否包含程序分流規則（`process_name`、`process_path`、`process_path_regex`、`package_name`、`package_name_regex`、`user`、`user_id`），每一條新連線都一律走全量同 UID 行程掃描路徑（`xp3_socket_inventory` → `proc_listpids(PROC_UID_ONLY)` → 逐一 `PROC_PIDLISTFDS` + `PROC_PIDFDSOCKETINFO` + 每次查詢 `user.LookupId` + `proc_pidpath_audittoken`）。在高併發瀏覽或遊戲連線爆發時，即使使用者僅需要「即時連線／流量統計」介面的應用程式歸屬顯示，仍會觸發高頻核心態系統呼叫與 CPU 抖動。

此外，現有 Swift 層在開檔、匯入、還原、`setEnhancedTUN`、`syncAndReload`、`ensurePureTUNConfigurationAndStart` 等多個節點呼叫 `TidewayCSTModel.ensureDefaultFindProcessIfMissing`，雖然目前不會覆寫已明確寫入的 `"find_process": false`，但缺乏統一的使用者偏好連動與「汐流設定 (⌘,)」內的顯式開關，導致使用者難以在統一設定面板關閉程序識別或讓新設定檔預設繼承其關閉選擇。

### 1.2 分級雙路徑設計（Tiered Dual-Path）
本工作包在不犧牲安全邊界的前提下，將 `FindConnectionOwner` 拆分為兩條互補路徑，由 `Engine` 依據當前載入的 `sing-box` 設定與規則集動態切換：

1. **嚴格防冒用模式（`OwnerLookupStrict`）**
   - **觸發條件**：當有效 `option.Options` 的 `route.rules`、`dns.rules`、`route.rule_set`（含 inline 規則集，以及 `instance.Start()` 後載入之 local/remote 規則集 `Metadata().ContainsProcessRule` 或遠端更新回呼）**包含任何程序／使用者比對規則**時強制啟用；同時作為 `DarwinHost` 獨立測試的預設安全模式（Fail-Safe Default）。
   - **安全機制**：完整保留同 UID 全行程 FD 盤點（`xp3_socket_inventory` + `xp3_scan_extra_pids`）以偵測跨 PID 繼承 FD（inherited/shared socket）歧義並 Fail-Closed；同時疊加**零安全降級最佳化**：
     - `(pid, start_seconds, start_microseconds, execution_version) -> path` 256 筆 LRU 快取（僅在 `audit_token` 與 `proc_bsdinfo` 啟動時間戳與 `pidversion` 完全吻合時略過重複 `proc_pidpath_audittoken`）。
     - `uid -> username` 記憶體快取（避免每條連線重複呼叫 OpenDirectory / `user.LookupId`）。

2. **快速觀測模式（`OwnerLookupFastObservation`）**
   - **觸發條件**：當設定檔**完全沒有**任何程序／使用者分流規則（包含所有已載入規則集皆確認 `ContainsProcessRule == false`），僅為了「即時連線」與「流量統計」UI 顯示應用程式歸屬時啟用。
   - **查詢流程（單次連線延遲降低 50–100×）**：
     1. 透過純 Go `unix.SysctlRaw("net.inet.tcp.pcblist_n")` / `"net.inet.udp.pcblist_n"`（使用與 `dependencies/sing-box/common/process/searcher_darwin_shared.go` 相同且已驗證的 macOS 13+ / Darwin 22+ `408` 位元組結構位移，不依賴私有 XNU C 標頭檔）取得 50ms 合併快取的內核 PCB 快照並依 `localPort` 建索引。
     2. 以五元組（或未連線 UDP fallback）O(1) 取出候選 `(pid, uid)`，**嚴格校驗 `uint32(entry.uid) == scope.uid` 且 `entry.pid > 0`**（絕不洩漏 UID 0 或跨使用者程序）。
     3. 呼叫新增的 C 函式 `xp3_verify_pid_socket_owner(...)`，**僅掃描該單一 `candidate_pid` 的 FD 表**並完成 `task_name_for_pid` + `TASK_AUDIT_TOKEN` + `proc_bsdinfo` + 雙次 `proc_pidfdinfo` 核驗，配合 `(pid, start_time, pidversion) -> path` 256 筆 LRU 快取直接回傳 `ConnectionOwner`。
     4. 若 `so_last_pid` 因繼承 FD 轉移至子行程而導致單一 PID 核驗回傳 `ENOENT`，先強制刷新一次 `pcblist_n`；仍不命中且剩餘預算 > 50ms 時，才針對該極少數例外退回單次嚴格掃描，兼顧 99.9% 熱路徑極速與繼承 FD 準確性。

3. **使用者顯式開關與無聲覆寫防護**
   - 在 `TidewaySettingsSheet.swift` 新增「連線來源程序辨識」開關（預設啟用，白話說明分級雙路徑與關閉效果），並與 `TidewayNetworkDNSPage.swift` 雙向同步。
   - 新增持久化偏好 `tideway.defaultFindProcessForNewProfiles`（預設 `true`）：使用者主動關閉時寫入顯式 `"find_process": false` 並同步記錄偏好，確保重開、匯入、還原、開啟 TUN 或 `syncAndReload` **永遠不會**覆寫使用者已關閉的設定，同時保持舊版缺省設定檔預設補齊 `true` 的既有測試契約。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 前置條件
- 已完成 `WP-01`（分支 `feat/tideway-v21-upgrade` 就緒，基線檔案無衝突）。
- 本工作包在遠端 Linux ARM64 VPS 上僅執行原始碼編輯與靜態自檢；**禁止**在 Linux 上嘗試執行 `darwin && cgo` 編譯或修改 `go.mod` / `Package.swift` 平台版本。

### 2.2 安全不變量（MUST NOT VIOLATE）
1. **同 UID 主體邊界不可放寬**：不論嚴格模式或快速觀測模式，`principal_uid == 0`、`root` 未授權、或候選 Socket 擁有者 `uid != scope.uid` 一律 Fail-Closed 拒絕，不可跨使用者歸屬或洩漏 `UID 0` 系統程序路徑。
2. **禁止依賴 XNU 私有標頭檔**：macOS 公開 SDK（`MacOSX.sdk`）不包含 `struct xinpcb_n` / `struct xsocket_n`；`pcblist_n` 解析必須置於 Go 層以固定位移解析 `unix.SysctlRaw` 緩衝區，C 層僅使用公開 `<libproc.h>`、`<sys/proc_info.h>`、`<bsm/libbsm.h>`、`<mach/mach.h>`。
3. **動態規則集升級不可逆降級**：若遠端規則集更新後首次出現 `ContainsProcessRule == true`，必須透過原子操作立即升級至 `OwnerLookupStrict`（嚴禁靜默維持快速模式執行程序分流）。
4. **品牌與並發紅線**：
   - 新增符號／UI 文案使用 `Tideway` 與「汐流」；既有 `Xiliu*` 檔名、模組名、Bundle ID 維持不變（留待 `WP-14`）。
   - 全案嚴禁出現任何競品品牌字串。
   - Swift 6 嚴格並發：`@MainActor`、`Sendable` 合規，嚴禁在 Swift 協作執行緒池使用 `DispatchSemaphore`，嚴禁使用 macOS 14+ `@Observable`（最低目標 `.macOS(.v13)`）。
5. **既有測試契約相容**：
   - 保留 `xp3_verify_socket_owner` 原有 C 函式簽名與語義不變，確保所有既有平台測試與 `platform_test.go`、`owner_burst_tun_regression_test.go` 無痛通過。
   - 保留 `XiliuAppHeadlessTests.swift`（L1651、L1732）與 `Gap3Live2B5CF051AndStatsTests.swift`（L126）對「預設設定下，省略 `find_process` 之舊設定檔自動補齊 `true`、顯式 `false` 永久保留」的驗證。

### 2.3 嚴禁更動範圍
- 不可修改 `dependencies/sing-box/` 內任何上游檔案。
- 不可修改 `NativeCoreWorker/internal/parent/`、`NativeCoreWorker/internal/wire/` 權限憑證驗證邏輯。
- 不可重命名任何既有 `Xiliu*` 檔案或資料夾。

---

## 3. 逐檔逐程式碼區塊改動規格

### 3.1 `NativeCoreWorker/internal/platform/native_darwin.h`
- **目標行段**：`L35–L40`
- **改動說明**：保留既有 `xp3_verify_socket_owner` 簽名不變，新增 `xp3_verify_socket_owner_cached`（供嚴格模式跳過重複路徑查詢）與 `xp3_verify_pid_socket_owner`（供快速觀測模式僅掃描單一候選 PID 並核驗 audit token 與路徑快取）。

**改動後程式碼（替換 `L35–L40`）**：
```c
int xp3_connection_owner(int protocol,const char *source,int sport,const char *destination,int dport,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,XP2Owner *owner);
int xp3_socket_inventory(uint32_t principal_uid,int root_authorized,uint64_t budget_ns,XP3SocketEntry **out_entries,int *out_count,pid_t **out_pids,int *out_pid_count,int *out_stage);
int xp3_scan_extra_pids(uint32_t principal_uid,int root_authorized,uint64_t budget_ns,const pid_t *known_pids,int known_count,XP3SocketEntry **out_entries,int *out_count,pid_t **out_all_pids,int *out_all_pid_count,int *out_had_new_pids,int *out_stage);
void xp3_free_inventory(XP3SocketEntry *entries,pid_t *pids);
int xp3_verify_socket_owner(int protocol,const char *source,int sport,const char *destination,int dport,int32_t pid,int32_t fd,uint64_t socket_object,uint64_t socket_generation,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,XP2Owner *owner);
int xp3_verify_socket_owner_cached(int protocol,const char *source,int sport,const char *destination,int dport,int32_t pid,int32_t fd,uint64_t socket_object,uint64_t socket_generation,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,uint64_t cached_start_sec,uint64_t cached_start_usec,uint32_t cached_pidversion,int *out_path_cache_hit,XP2Owner *owner);
int xp3_verify_pid_socket_owner(int protocol,const char *source,int sport,const char *destination,int dport,int32_t candidate_pid,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,uint64_t cached_start_sec,uint64_t cached_start_usec,uint32_t cached_pidversion,int *out_path_cache_hit,XP2Owner *owner);
int xp2_user(const char *username, XP2User *user);
```

---

### 3.2 `NativeCoreWorker/internal/platform/connection_owner_darwin.c`
- **目標行段**：`L433–L482`
- **改動說明**：
  1. 新增內部輔助函式 `finalize_verified_owner(...)`：在已知 `(pid, fd, socket_object, socket_generation, first_token, task)` 通過雙次 `proc_pidfdinfo` 核驗後，先讀取 `PROC_PIDTBSDINFO` 與 `audit_token_to_pidversion(first)`；若呼叫端提供了非零快取鍵 `(cached_start_sec, cached_start_usec, cached_pidversion)` 且與當前 `bsd` + `pidversion` 完全吻合，且再次核驗 `token(task, pid, current, &last)` 與 `memcmp(&first, &last, sizeof(first)) == 0` 通過，則設 `*out_path_cache_hit = 1` 並**完全略過** `proc_pidpath_audittoken` 系統呼叫；否則執行完整 `proc_pidpath_audittoken` 並填入 `owner->path`。
  2. 重構 `xp3_verify_socket_owner` 委派至 `xp3_verify_socket_owner_cached(..., 0, 0, 0, NULL, owner)`。
  3. 新增 `xp3_verify_pid_socket_owner(...)`：
     - 驗證 `candidate_pid > 0`、`principal_uid`、`root_authorized` 與 `parse_socket_query`。
     - 僅對 `candidate_pid` 呼叫一次 `PROC_PIDTBSDINFO`（確認 `pbi_pid == candidate_pid && pbi_uid == current && pbi_status != SZOMB`）。
     - 使用初始容量 `256` 的小型陣列（超額時倍增至 `MAX_PID_FDS + 1`）呼叫 `PROC_PIDLISTFDS`，僅掃描該 PID 的 `PROX_FDTYPE_SOCKET` 描述子。
     - 找到第一個符合 `match(&info.psi, &query)` 且具備有效 `soi_so` 與 `insi_gencnt` 的 FD 後，立即取得 `task_name_for_pid`、`TASK_AUDIT_TOKEN` 並雙次 `proc_pidfdinfo` 確認未替換，最後交由 `finalize_verified_owner` 完成路徑快取判定與 Mach port 釋放。

**改動後程式碼（替換 `L433–L482`）**：
```c
static int finalize_verified_owner(
    task_name_t task,
    int32_t pid,
    int32_t fd,
    uint64_t socket_object,
    uint64_t socket_generation,
    uid_t current,
    uint64_t deadline,
    const audit_token_t *first,
    uint64_t cached_start_sec,
    uint64_t cached_start_usec,
    uint32_t cached_pidversion,
    int *out_path_cache_hit,
    XP2Owner *owner
) {
    if (out_path_cache_hit) *out_path_cache_hit = 0;
    struct proc_bsdinfo bsd = {0};
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) != sizeof(bsd) || bsd.pbi_uid != current) {
        return EPERM;
    }
    uint32_t pidversion = (uint32_t)audit_token_to_pidversion(*first);
    if (!pidversion) {
        return EPERM;
    }
    int can_skip_path = cached_pidversion != 0
        && cached_pidversion == pidversion
        && cached_start_sec == (uint64_t)bsd.pbi_start_tvsec
        && cached_start_usec == (uint64_t)bsd.pbi_start_tvusec;

    audit_token_t last = {{0}};
    if (can_skip_path) {
        if (!token(task, pid, current, &last) || memcmp(first, &last, sizeof(*first)) != 0 || expired(deadline)) {
            return expired(deadline) ? ETIMEDOUT : EPERM;
        }
        owner->path[0] = '\0';
        if (out_path_cache_hit) *out_path_cache_hit = 1;
    } else {
        int length = proc_pidpath_audittoken((audit_token_t *)first, owner->path, 4096);
        if (length <= 0 || length >= 4096 || owner->path[0] != '/' ||
            !token(task, pid, current, &last) || memcmp(first, &last, sizeof(*first)) != 0 || expired(deadline)) {
            return expired(deadline) ? ETIMEDOUT : EPERM;
        }
    }

    owner->pid = (uint32_t)pid;
    owner->uid = current;
    owner->gid = bsd.pbi_gid;
    owner->execution_version = (uint32_t)audit_token_to_pidversion(last);
    owner->start_seconds = bsd.pbi_start_tvsec;
    owner->start_microseconds = bsd.pbi_start_tvusec;
    owner->fd = fd;
    owner->socket_generation = socket_generation;
    owner->socket_object = socket_object;
    return 0;
}

int xp3_verify_socket_owner_cached(
    int protocol, const char *source, int sport,
    const char *destination, int dport,
    int32_t pid, int32_t fd, uint64_t socket_object, uint64_t socket_generation,
    uint64_t budget_ns, uint32_t principal_uid, int root_authorized,
    uint64_t cached_start_sec, uint64_t cached_start_usec, uint32_t cached_pidversion,
    int *out_path_cache_hit, XP2Owner *owner
) {
    if (out_path_cache_hit) *out_path_cache_hit = 0;
    if (!owner || pid <= 0 || fd < 0 || !socket_object || !socket_generation) return EINVAL;
    memset(owner, 0, sizeof(*owner));
    xiliu_socket_query query = {0};
    int perr = parse_socket_query(protocol, source, sport, destination, dport, budget_ns, principal_uid, root_authorized, &query);
    if (perr != 0) return perr;
    uid_t current = query.principal_uid;
    if (!current || (geteuid() == 0 ? !query.root_authorized : (getuid() != geteuid() || current != geteuid()))) return EPERM;
    uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (!start) return EIO;
    uint64_t deadline = start + (query.budget_ns ? query.budget_ns : SCAN_NS);
    task_name_t task = MACH_PORT_NULL;
    int stage = 4;
    int result = ENOENT;
    audit_token_t first = {{0}};
    struct socket_fdinfo check = {0};
    errno = 0;
    if (proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, &check, sizeof(check)) != sizeof(check)) {
        result = errno ? errno : ENOENT;
        goto done;
    }
    const struct in_sockinfo *matched = match(&check.psi, &query);
    if (!matched || check.psi.soi_so != socket_object || matched->insi_gencnt != socket_generation) {
        result = ENOENT;
        goto done;
    }
    stage = 5;
    if (task_name_for_pid(mach_task_self(), pid, &task) != KERN_SUCCESS || !token(task, pid, current, &first)) {
        result = EPERM;
        goto done;
    }
    stage = 6;
    errno = 0;
    memset(&check, 0, sizeof(check));
    if (proc_pidfdinfo(pid, fd, PROC_PIDFDSOCKETINFO, &check, sizeof(check)) != sizeof(check)) {
        result = errno ? errno : ESTALE;
        goto done;
    }
    const struct in_sockinfo *again = match(&check.psi, &query);
    if (!again || check.psi.soi_so != socket_object || again->insi_gencnt != socket_generation) {
        result = ESTALE;
        goto done;
    }
    stage = 7;
    result = finalize_verified_owner(
        task, pid, fd, socket_object, socket_generation, current, deadline, &first,
        cached_start_sec, cached_start_usec, cached_pidversion, out_path_cache_hit, owner
    );
 done:
    if (task != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), task);
    if (result != 0) { owner->fd = stage; }
    return result;
}

int xp3_verify_socket_owner(int protocol,const char *source,int sport,const char *destination,int dport,int32_t pid,int32_t fd,uint64_t socket_object,uint64_t socket_generation,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,XP2Owner *owner) {
    return xp3_verify_socket_owner_cached(protocol, source, sport, destination, dport, pid, fd, socket_object, socket_generation, budget_ns, principal_uid, root_authorized, 0, 0, 0, NULL, owner);
}

int xp3_verify_pid_socket_owner(
    int protocol, const char *source, int sport,
    const char *destination, int dport,
    int32_t candidate_pid, uint64_t budget_ns,
    uint32_t principal_uid, int root_authorized,
    uint64_t cached_start_sec, uint64_t cached_start_usec, uint32_t cached_pidversion,
    int *out_path_cache_hit, XP2Owner *owner
) {
    if (out_path_cache_hit) *out_path_cache_hit = 0;
    if (!owner || candidate_pid <= 0) return EINVAL;
    memset(owner, 0, sizeof(*owner));
    xiliu_socket_query query = {0};
    int perr = parse_socket_query(protocol, source, sport, destination, dport, budget_ns, principal_uid, root_authorized, &query);
    if (perr != 0) return perr;
    uid_t current = query.principal_uid;
    if (!current || (geteuid() == 0 ? !query.root_authorized : (getuid() != geteuid() || current != geteuid()))) return EPERM;
    uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (!start) return EIO;
    uint64_t deadline = start + (query.budget_ns ? query.budget_ns : SCAN_NS);

    int stage = 2;
    struct proc_bsdinfo bsd = {0};
    errno = 0;
    int bsd_bytes = proc_pidinfo(candidate_pid, PROC_PIDTBSDINFO, 1, &bsd, sizeof(bsd));
    if (bsd_bytes != sizeof(bsd)) {
        owner->fd = stage;
        return (bsd_bytes == 0 || transient_proc_err(errno)) ? ENOENT : (errno ? errno : EIO);
    }
    if (bsd.pbi_pid != (uint32_t)candidate_pid || bsd.pbi_uid != current || bsd.pbi_status == SZOMB) {
        owner->fd = stage;
        return ENOENT;
    }

    stage = 3;
    int fds_cap = 256;
    struct proc_fdinfo *fds = malloc((size_t)fds_cap * sizeof(*fds));
    if (!fds) {
        owner->fd = stage;
        return ENOMEM;
    }
    task_name_t task = MACH_PORT_NULL;
    int result = ENOENT;

    errno = 0;
    int bytes = proc_pidinfo(candidate_pid, PROC_PIDLISTFDS, 0, fds, fds_cap * (int)sizeof(*fds));
    if (bytes <= 0) {
        result = ((bytes == 0 && (!errno || transient_proc_err(errno))) || (bytes < 0 && transient_proc_err(errno))) ? ENOENT : (errno ? errno : EIO);
        goto done;
    }
    while (bytes >= fds_cap * (int)sizeof(*fds)) {
        if (fds_cap >= MAX_PID_FDS + 1 || expired(deadline)) {
            result = expired(deadline) ? ETIMEDOUT : EOVERFLOW;
            goto done;
        }
        int needed = proc_pidinfo(candidate_pid, PROC_PIDLISTFDS, 0, NULL, 0);
        int next_cap = fds_cap * 2;
        if (needed > 0) {
            int est = needed / (int)sizeof(*fds) + 64;
            if (est > next_cap) next_cap = est;
        }
        if (next_cap > MAX_PID_FDS + 1) next_cap = MAX_PID_FDS + 1;
        if (next_cap <= fds_cap) {
            result = EOVERFLOW;
            goto done;
        }
        struct proc_fdinfo *grown = realloc(fds, (size_t)next_cap * sizeof(*fds));
        if (!grown) {
            result = ENOMEM;
            goto done;
        }
        fds = grown;
        fds_cap = next_cap;
        errno = 0;
        bytes = proc_pidinfo(candidate_pid, PROC_PIDLISTFDS, 0, fds, fds_cap * (int)sizeof(*fds));
        if (bytes <= 0) {
            result = ((bytes == 0 && (!errno || transient_proc_err(errno))) || (bytes < 0 && transient_proc_err(errno))) ? ENOENT : (errno ? errno : EIO);
            goto done;
        }
    }
    if (bytes % (int)sizeof(*fds)) {
        result = EIO;
        goto done;
    }

    int count = bytes / (int)sizeof(*fds);
    for (int f = 0; f < count; f++) {
        if (expired(deadline)) {
            result = ETIMEDOUT;
            goto done;
        }
        if (fds[f].proc_fdtype != PROX_FDTYPE_SOCKET) continue;
        stage = 4;
        struct socket_fdinfo info = {0};
        errno = 0;
        int fd_bytes = proc_pidfdinfo(candidate_pid, fds[f].proc_fd, PROC_PIDFDSOCKETINFO, &info, sizeof(info));
        if (fd_bytes != sizeof(info)) {
            if (fd_bytes == 0 || transient_fd_err(errno)) { errno = 0; continue; }
            result = errno ? errno : EIO;
            goto done;
        }
        const struct in_sockinfo *matched = match(&info.psi, &query);
        if (!matched || !info.psi.soi_so || !matched->insi_gencnt) continue;

        int32_t matched_fd = fds[f].proc_fd;
        uint64_t matched_so = info.psi.soi_so;
        uint64_t matched_gen = matched->insi_gencnt;

        stage = 5;
        audit_token_t first = {{0}};
        if (task_name_for_pid(mach_task_self(), candidate_pid, &task) != KERN_SUCCESS || !token(task, candidate_pid, current, &first)) {
            result = EPERM;
            goto done;
        }
        stage = 6;
        struct socket_fdinfo check = {0};
        errno = 0;
        if (proc_pidfdinfo(candidate_pid, matched_fd, PROC_PIDFDSOCKETINFO, &check, sizeof(check)) != sizeof(check)) {
            result = errno ? errno : ESTALE;
            goto done;
        }
        const struct in_sockinfo *again = match(&check.psi, &query);
        if (!again || check.psi.soi_so != matched_so || again->insi_gencnt != matched_gen) {
            result = ESTALE;
            goto done;
        }
        stage = 7;
        result = finalize_verified_owner(
            task, candidate_pid, matched_fd, matched_so, matched_gen, current, deadline, &first,
            cached_start_sec, cached_start_usec, cached_pidversion, out_path_cache_hit, owner
        );
        goto done;
    }

 done:
    if (task != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), task);
    free(fds);
    if (result != 0) { owner->fd = stage; }
    return result;
}

// Private direct-Go adapter. This does not authenticate a process or expand root permissions.
int xp3_connection_owner(int protocol,const char *source,int sport,const char *destination,int dport,uint64_t budget_ns,uint32_t principal_uid,int root_authorized,XP2Owner *owner) {
    if(!owner)return EINVAL;
    memset(owner,0,sizeof(*owner)); xiliu_socket_query query={0};
    int perr=parse_socket_query(protocol,source,sport,destination,dport,budget_ns,principal_uid,root_authorized,&query);
    if(perr!=0)return perr;
    int result=find_owner(&query,owner);return result==1?0:(result<0?-result:ENOENT);
}
```

**邊界案例注意事項**：
- `xp3_verify_pid_socket_owner` 初始分配 `256 * sizeof(struct proc_fdinfo)`（約 4 KB），相較原全量掃描預設 `8193` 筆（約 131 KB）大幅減少記憶體分配；遇到 Chrome / Electron 等高 FD 行程會自動擴容至 `MAX_PID_FDS + 1`。
- 若 `candidate_pid` 在查詢瞬間退出或變為 Zombie，`transient_proc_err` 統一回傳 `ENOENT`，由 Go 層決定是否刷新快照或走 fallback。

---

### 3.3 `NativeCoreWorker/internal/platform/native_darwin.go`
- **目標行段**：`L16–L31`（imports）、`L125–L188`（快取結構）、`L449–L576`（查詢進入點）
- **改動說明**：
  1. 新增 `import ("container/list", "encoding/binary", "strconv", "syscall", "golang.org/x/sys/unix")`。
  2. 新增 `OwnerLookupMode` 列舉與字串輔助：
     - `OwnerLookupStrict uint32 = 0`（預設安全模式）
     - `OwnerLookupFastObservation uint32 = 1`（快速觀測模式）
  3. 新增 256 筆 `darwinExecPathLRU` 快取：以 `pid int32` 為鍵，儲存 `{startSec, startUsec, pidVersion, path}`，提供 `hint(pid)` 供 C 層判斷是否略過 `proc_pidpath_audittoken` 以及 `put(pid, startSec, startUsec, pidVersion, path)`。
  4. 新增 `darwinPCBListCache`：透過 `unix.SysctlRaw("net.inet.tcp.pcblist_n")` / `"net.inet.udp.pcblist_n"`（TTL `50ms`，支援單次 miss 強制刷新）建立依 `localPort` 索引之 `map[uint16][]darwinPCBEntry`，完整支援 IPv4、IPv6、未連線 UDP wildcard fallback 與 `scope.uid` 嚴格過濾。
  5. 新增 `nativeOwnerForPrincipalMode(ctx, req, scope, mode)`：
     - 當 `mode == OwnerLookupFastObservation` 時先走 `fastObservationOwner(...)`（`pcblist_n` + `xp3_verify_pid_socket_owner` + 路徑 LRU 快取）；僅在候選 PID 遺失（如繼承 FD 轉移）且剩餘預算 > 50ms 時回退單次嚴格盤點，絕不靜默錯誤歸屬。
     - 嚴格路徑 `strictOwnerForPrincipal(...)` 亦升級呼叫 `C.xp3_verify_socket_owner_cached(...)` 以共享 `darwinExecPathLRU` 快取並改用 `lookupUIDNameCached`。
  6. 保留 `nativeOwnerForPrincipal(ctx, req, scope)` 呼叫 `nativeOwnerForPrincipalMode(..., OwnerLookupStrict)`，確保所有既有單元測試預設行為零回歸。

**關鍵實作程式碼（插入於 `L125` 附近並更新 `L449–L576`）**：
```go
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
	ownerPathCacheCapacity = 256
	pcbListSnapshotTTL     = 50 * time.Millisecond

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

func resetDarwinOwnerInventoryCache() {
	ownerInventoryCache.mu.Lock()
	ownerInventoryCache.latest = nil
	ownerInventoryCache.mu.Unlock()
	ownerPCBListCache.reset()
	ownerExecPathCache.reset()
}
```

接著將 `nativeOwnerForPrincipal` 重構為支援 `mode` 的雙路徑分發：
```go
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
```
在 `strictOwnerForPrincipal(...)`（原 `L491–L575` 主迴圈）內：
- 兩處呼叫 `C.xp3_verify_socket_owner(...)`（原 `L522` 與 `L554`）統一改呼叫 `C.xp3_verify_socket_owner_cached(...)`，傳入 `ownerExecPathCache.hint(cand.pid)`，並改用 `resolveVerifiedOwnerResult(...)` 統一回填路徑快取與 `lookupUIDNameCached`。

---

### 3.4 `NativeCoreWorker/internal/platform/darwin_host.go` 與 `read_backend_darwin.go`
- **目標行段**：
  - `darwin_host.go`：`L5–L18`（加 `"sync/atomic"`）、`L53–L88`（`DarwinHost` 與 `lookupUIDNameCached`）
  - `read_backend_darwin.go`：`L52–L73`（`NewDarwinHostForSession`）
- **改動說明**：
  1. 在 `DarwinHost` 結構新增 `ownerLookupMode atomic.Uint32`（預設為 `uint32(OwnerLookupStrict)`），並新增：
     ```go
     func (h *DarwinHost) SetOwnerLookupMode(mode OwnerLookupMode) {
     	if h == nil {
     		return
     	}
     	h.ownerLookupMode.Store(uint32(mode))
     }

     func (h *DarwinHost) OwnerLookupMode() OwnerLookupMode {
     	if h == nil {
     		return OwnerLookupStrict
     	}
     	return OwnerLookupMode(h.ownerLookupMode.Load())
     }
     ```
  2. 在 `darwin_host.go` `L81–L87` 新增執行緒安全的 `uidNameCache`（上限 128 筆）：
     ```go
     var (
     	uidNameCacheMu sync.RWMutex
     	uidNameCache   = make(map[uint32]string, 16)
     )

     func lookupUIDNameCached(uid uint32) (string, error) {
     	uidNameCacheMu.RLock()
     	if name, ok := uidNameCache[uid]; ok {
     		uidNameCacheMu.RUnlock()
     		return name, nil
     	}
     	uidNameCacheMu.RUnlock()

     	name, err := lookupUIDName(uid)
     	if err != nil {
     		return "", err
     	}
     	uidNameCacheMu.Lock()
     	if len(uidNameCache) >= 128 {
     		clear(uidNameCache)
     	}
     	uidNameCache[uid] = name
     	uidNameCacheMu.Unlock()
     	return name, nil
     }
     ```
  3. 在 `read_backend_darwin.go` `L55–L73` 修改 `NewDarwinHostForSession`，將 `h := newDarwinHost(id, backend)` 先建立後再綁定 `h.backend.owner`，使其每次查詢直接讀取 `h.OwnerLookupMode()`（免鎖原子讀取）：
     ```go
     func NewDarwinHostForSession(id Identity, proof *parent.Proof, tunOwner *OwnedTUNFD) (*DarwinHost, error) {
     	backend := realDarwinBackend()
     	h := newDarwinHost(id, backend)
     	if proof != nil {
     		uid, rootAllowed, err := proof.OwnerPrincipal()
     		if err != nil {
     			h.backend.owner = func(context.Context, *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
     				return nil, SelfOwnerProof{}, err
     			}
     		} else {
     			scope := OwnerPrincipal{uid: uid, verified: true, rootAuthorized: rootAllowed}
     			h.backend.owner = func(ctx context.Context, r *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
     				return nativeOwnerForPrincipalMode(ctx, r, scope, h.OwnerLookupMode())
     			}
     		}
     	} else {
     		h.backend.owner = func(ctx context.Context, r *adapter.FindConnectionOwnerRequest) (*adapter.ConnectionOwner, SelfOwnerProof, error) {
     			scope := OwnerPrincipal{uid: uint32(os.Geteuid()), verified: os.Getuid() == os.Geteuid() && os.Geteuid() != 0}
     			return nativeOwnerForPrincipalMode(ctx, r, scope, h.OwnerLookupMode())
     		}
     	}
     	h.effects.tunOwner = tunOwner
     	return h, nil
     }
     ```

---

### 3.5 `NativeCoreWorker/internal/session/engine.go`
- **目標行段**：`L54–L90`（`Status` 與 `activeRun`）、`L420–L516`（`startLocked`）、`L662–L717`（`Status()`）、`L871` 尾端新增規則偵測函式
- **改動說明**：
  1. 在 `Status` 結構（`L54–L72`）新增 `OwnerLookupMode string \`json:"ownerLookupMode,omitempty"\``；在 `activeRun`（`L74–L90`）新增 `host *platform.DarwinHost`。
  2. 新增 `configUsesProcessMatchingRules(opts *option.Options) bool`（靜態掃描所有 `route.rules`、`dns.rules` 與 inline `route.rule_set`）：
     ```go
     func configUsesProcessMatchingRules(opts *option.Options) bool {
     	if opts == nil {
     		return false
     	}
     	if opts.Route != nil {
     		if routeRulesUseProcess(opts.Route.Rules) {
     			return true
     		}
     		for i := range opts.Route.RuleSet {
     			rs := &opts.Route.RuleSet[i]
     			if rs.Type == "" || rs.Type == C.RuleSetTypeInline {
     				if headlessRulesUseProcess(rs.InlineOptions.Rules) {
     					return true
     				}
     			}
     		}
     	}
     	if opts.DNS != nil && dnsRulesUseProcess(opts.DNS.Rules) {
     		return true
     	}
     	return false
     }

     func routeRulesUseProcess(rules []option.Rule) bool {
     	for i := range rules {
     		switch rules[i].Type {
     		case "", C.RuleTypeDefault:
     			r := &rules[i].DefaultOptions
     			if len(r.ProcessName) > 0 || len(r.ProcessPath) > 0 || len(r.ProcessPathRegex) > 0 ||
     				len(r.PackageName) > 0 || len(r.PackageNameRegex) > 0 ||
     				len(r.User) > 0 || len(r.UserID) > 0 {
     				return true
     			}
     		case C.RuleTypeLogical:
     			if routeRulesUseProcess(rules[i].LogicalOptions.Rules) {
     				return true
     			}
     		}
     	}
     	return false
     }

     func dnsRulesUseProcess(rules []option.DNSRule) bool {
     	for i := range rules {
     		switch rules[i].Type {
     		case "", C.RuleTypeDefault:
     			r := &rules[i].DefaultOptions
     			if len(r.ProcessName) > 0 || len(r.ProcessPath) > 0 || len(r.ProcessPathRegex) > 0 ||
     				len(r.PackageName) > 0 || len(r.PackageNameRegex) > 0 ||
     				len(r.User) > 0 || len(r.UserID) > 0 {
     				return true
     			}
     		case C.RuleTypeLogical:
     			if dnsRulesUseProcess(rules[i].LogicalOptions.Rules) {
     				return true
     			}
     		}
     	}
     	return false
     }

     func headlessRulesUseProcess(rules []option.HeadlessRule) bool {
     	for i := range rules {
     		switch rules[i].Type {
     		case "", C.RuleTypeDefault:
     			r := &rules[i].DefaultOptions
     			if len(r.ProcessName) > 0 || len(r.ProcessPath) > 0 || len(r.ProcessPathRegex) > 0 ||
     				len(r.PackageName) > 0 || len(r.PackageNameRegex) > 0 {
     				return true
     			}
     		case C.RuleTypeLogical:
     			if headlessRulesUseProcess(rules[i].LogicalOptions.Rules) {
     				return true
     			}
     		}
     	}
     	return false
     }
     ```
  3. 在 `startLocked` 中，`normalizeRuntimeOptions(&opts, hasTUNFD)`（`L423`）之後、`box.New` 之前設定初始模式：
     ```go
     if configUsesProcessMatchingRules(&opts) {
     	host.SetOwnerLookupMode(platform.OwnerLookupStrict)
     } else {
     	host.SetOwnerLookupMode(platform.OwnerLookupFastObservation)
     }
     ```
  4. 在 `instance.Start()` 成功之後（`L509` 之後、`e.active = run` 之前），檢查所有已載入的 local/remote `RuleSet` 並註冊動態升級回呼（防止遠端規則集後續新增程序規則時漏切嚴格模式）：
     ```go
     if opts.Route != nil && len(opts.Route.RuleSet) > 0 && instance.Router() != nil {
     	for i := range opts.Route.RuleSet {
     		for _, tag := range opts.Route.RuleSet[i].Tag {
     			rs, ok := instance.Router().RuleSet(tag)
     			if !ok || rs == nil {
     				continue
     			}
     			if rs.Metadata().ContainsProcessRule {
     				host.SetOwnerLookupMode(platform.OwnerLookupStrict)
     			} else {
     				rs.RegisterCallback(func(updated adapter.RuleSet) {
     					if updated != nil && updated.Metadata().ContainsProcessRule {
     						host.SetOwnerLookupMode(platform.OwnerLookupStrict)
     					}
     				})
     			}
     		}
     	}
     }
     ```
  5. 在 `activeRun` 記錄 `host: host`，並於 `Status()`（`L707–L715`）填入 `if run.host != nil { st.OwnerLookupMode = run.host.OwnerLookupMode().String() }`。

---

### 3.6 `Sources/XiliuNativeUI/TidewayCSTModel.swift`
- **目標行段**：`L771–L956`（`ensureBaseScaffolding`）、`L969–L991`（`setFindProcess`、`ensureDefaultFindProcessIfMissing`）
- **改動說明**：
  1. `ensureBaseScaffolding(_ editor: NativeEditorController, defaultFindProcess: Bool = true)`：
     - 將 `L827` 的 `"find_process": true` 改為 `"find_process": defaultFindProcess`；
     - 將 `L936–L938` 改為 `if route["find_process"] == nil { additions.append(try newMember("find_process", token: boolToken(defaultFindProcess))) }`。
     - 預設參數維持 `= true`，所有既有未傳參呼叫端與單測零破壞。
  2. `ensureDefaultFindProcessIfMissing(_ editor: NativeEditorController, preferredDefault: Bool = true) async throws -> Bool`（`L975–L990`）：
     ```swift
     @discardableResult
     package static func ensureDefaultFindProcessIfMissing(
         _ editor: NativeEditorController,
         preferredDefault: Bool = true
     ) async throws -> Bool {
         guard preferredDefault else { return false }
         if let route = decodeObject(editor, pointer: "/route") {
             // 嚴格尊重使用者顯式設定的 true 或 false，絕不覆寫
             guard route["find_process"] == nil || route["find_process"] is NSNull else { return false }
             try await patchObject(editor, pointer: "/route", updates: [("find_process", true)], removals: [])
             return true
         }
         if let rootDict = decodeObject(editor, pointer: ""), rootDict["route"] == nil {
             let rootRef = try editor.rootReference()
             try await commitStep(
                 editor,
                 edits: [.insertMembers(parent: rootRef, members: [try newMember("route", token: objectToken(["find_process": true]))])]
             )
             return true
         }
         return false
     }
     ```
  3. 同步調整 `setFindProcess(_ editor:, enabled:)`（`L969–L972`）：呼叫 `try await ensureBaseScaffolding(editor, defaultFindProcess: enabled)` 後寫入 `("find_process", enabled)`，避免在關閉 `find_process` 時先寫 `true` 再改 `false`。

---

### 3.7 `Sources/XiliuApp/NativeWorkspace.swift` 與 `Sources/XiliuApp/TidewayConfigCoordinator.swift`
- **目標行段**：
  - `NativeWorkspace.swift`：`L180–L194`（`reopenDocument`）、`L221–L230`（`restoreDataBackup`）、`L316–L323`（`loadImport`）
  - `TidewayConfigCoordinator.swift`：`L397–L411`（偏好屬性與 `init` 初始化）、`L834–L841`（`bootstrapBlankDocumentIfNeeded`）、`L1191–L1195`（`syncAndReload`）、`L1443–L1446`（`ensurePureTUNConfigurationAndStart`）、`L1646–L1664`（`setFindProcess`）、`L1700–L1702`（`setEnhancedTUN`）
- **改動說明**：
  1. 在 `TidewayConfigCoordinator` 新增持久化偏好：
     ```swift
     static let defaultFindProcessPreferenceKey = "tideway.defaultFindProcessForNewProfiles"

     @Published var defaultFindProcessForNewProfiles: Bool {
         didSet {
             connectivityDefaults.set(defaultFindProcessForNewProfiles, forKey: Self.defaultFindProcessPreferenceKey)
         }
     }
     ```
     在 `init` 中初始化：
     ```swift
     if connectivityDefaults.object(forKey: Self.defaultFindProcessPreferenceKey) == nil {
         self.defaultFindProcessForNewProfiles = true
     } else {
         self.defaultFindProcessForNewProfiles = connectivityDefaults.bool(forKey: Self.defaultFindProcessPreferenceKey)
     }
     ```
  2. 在 `TidewayConfigCoordinator.setFindProcess(_ enabled: Bool)`（`L1646–L1663`）：
     - 寫入 `TidewayCSTModel.setFindProcess(workspace.editor, enabled: enabled)` 並 `syncAndReload` 成功後，同步更新 `defaultFindProcessForNewProfiles = enabled`（若正在運行核心且使用者從設定面板切換，可提供 `applyToRunningCore: Bool = false` 參數，於 `TidewaySettingsSheet` 傳入 `applyToRunningCore: isEngineRunning` 讓開關即時生效，而 `TidewayNetworkDNSPage` 維持既有保存語義或一致套用）。
  3. 將全部 7 處呼叫 `TidewayCSTModel.ensureDefaultFindProcessIfMissing(...)` 改為顯式傳遞偏好：
     - `NativeWorkspace.swift` L184 / L223 / L317：傳入 `preferredDefault: tideway.defaultFindProcessForNewProfiles`（且 L223 備份還原前若 `_tideway` 尚未建立則讀取 `UserDefaults.standard` 或 `tideway.defaultFindProcessForNewProfiles`）。
     - `TidewayConfigCoordinator.swift` L835（`ensureBaseScaffolding(..., defaultFindProcess: defaultFindProcessForNewProfiles)`）、L838、L1192、L1443、L1700：全部傳入 `preferredDefault: defaultFindProcessForNewProfiles`。

---

### 3.8 `Sources/XiliuApp/TidewaySettingsSheet.swift` 與 `Sources/XiliuApp/TidewayNetworkDNSPage.swift`
- **目標行段**：
  - `TidewaySettingsSheet.swift`：`L32–L110`
  - `TidewayNetworkDNSPage.swift`：`L336–L354`
- **改動說明**：
  1. 在 `TidewaySettingsSheet.swift` 的 `menuBarAndTerminalCard` 內（`showSpeedInMenuBar` 下方、`終端機代理環境變數指令` 上方）新增「連線來源程序辨識」開關卡片項目：
     ```swift
     Divider()

     Toggle(isOn: Binding(
         get: { tideway.projection.networkDNS.findProcess },
         set: { newValue in
             guard newValue != tideway.projection.networkDNS.findProcess else { return }
             Task {
                 await tideway.setFindProcess(newValue, applyToRunningCore: tideway.isEngineRunning)
             }
         }
     )) {
         VStack(alignment: .leading, spacing: 2) {
             Text("連線來源程序辨識")
                 .font(.subheadline.weight(.medium))
             Text("辨識每條連線所屬應用程式以供「即時連線」與「流量統計」顯示。未設定程序分流規則時自動使用低開銷快速觀測路徑；存在程序分流規則時自動切換為嚴格防冒用驗證模式。")
                 .font(.caption)
                 .foregroundStyle(.secondary)
         }
     }
     .toggleStyle(.switch)
     .disabled(tideway.isSyncing)
     .accessibilityIdentifier("tideway-settings-find-process-toggle")
     ```
  2. 更新 `TidewayNetworkDNSPage.swift` `L338–L343` 的說明文字，與上述分級雙路徑行為保持一致。

---

## 4. 遠端 Linux ARM64 靜態自檢指令

在 Linux ARM64 VPS 上完成編輯後執行以下純靜態檢核（無需 macOS 編譯器）：

```bash
# 1. 確認沒有殘留競品品牌字串
grep -rn -i 's[u]rge' NativeCoreWorker/internal/platform NativeCoreWorker/internal/session Sources/XiliuNativeUI/TidewayCSTModel.swift Sources/XiliuApp/TidewaySettingsSheet.swift Sources/XiliuApp/TidewayConfigCoordinator.swift Sources/XiliuApp/NativeWorkspace.swift && exit 1 || echo "OK: brand clean"

# 2. 確認 C 標頭檔與 C 實作簽名一一對應，且未引入私有 XNU 標頭檔
grep -n 'xp3_verify_pid_socket_owner\|xp3_verify_socket_owner_cached' NativeCoreWorker/internal/platform/native_darwin.h NativeCoreWorker/internal/platform/connection_owner_darwin.c NativeCoreWorker/internal/platform/native_darwin.go
grep -n 'in_pcb\.h\|socketvar\.h' NativeCoreWorker/internal/platform/connection_owner_darwin.c && exit 1 || echo "OK: no private XNU headers in C"

# 3. 確認 Engine 已接線靜態規則偵測與 RuleSet 動態升級回呼
grep -n 'configUsesProcessMatchingRules\|SetOwnerLookupMode\|ContainsProcessRule\|OwnerLookupFastObservation\|OwnerLookupStrict' NativeCoreWorker/internal/session/engine.go NativeCoreWorker/internal/platform/darwin_host.go NativeCoreWorker/internal/platform/read_backend_darwin.go

# 4. 確認全部 7 處 ensureDefaultFindProcessIfMissing 呼叫均已傳遞偏好，且設定頁開關已接線
grep -n 'ensureDefaultFindProcessIfMissing\|defaultFindProcessForNewProfiles\|tideway-settings-find-process-toggle' Sources/XiliuNativeUI/TidewayCSTModel.swift Sources/XiliuApp/NativeWorkspace.swift Sources/XiliuApp/TidewayConfigCoordinator.swift Sources/XiliuApp/TidewaySettingsSheet.swift

# 5. 確認未違規引入 @Observable 或 DispatchSemaphore
grep -n '@Observable\|DispatchSemaphore' Sources/XiliuApp/TidewaySettingsSheet.swift Sources/XiliuApp/TidewayConfigCoordinator.swift Sources/XiliuNativeUI/TidewayCSTModel.swift && exit 1 || echo "OK: concurrency/macOS13 clean"

# 6. Go 語法快速檢查（不需 cgo/darwin）
gofmt -l NativeCoreWorker/internal/platform/native_darwin.go NativeCoreWorker/internal/platform/darwin_host.go NativeCoreWorker/internal/platform/read_backend_darwin.go NativeCoreWorker/internal/session/engine.go
```

---

## 5. 本機 macOS 編譯與實機驗收清單

拉回本機 macOS 後，所有 Go 與 Swift 建置／測試一律透過 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 執行：

1. **Go 平台與核心單元測試（含雙路徑與防冒用回歸）**：
   ```bash
   /tmp/xiliu-shared-scratch/with_build_lock.sh bash -lc 'cd NativeCoreWorker && go test -v -count=1 ./internal/platform -run "TestDarwinHostFindConnectionOwner|TestBreakMixedDeadline64SocketBurst|TestBurstWithNewChildProcessWarmCache|TestOwnerPrincipalValidateMatrix"'
   /tmp/xiliu-shared-scratch/with_build_lock.sh bash -lc 'cd NativeCoreWorker && go test -v -count=1 ./internal/session -run "TestEngine"'
   ```
   - 需補齊並通過新增單測：
     - `TestDarwinHostFastObservationLookupAndPathCacheHit`：驗證 `OwnerLookupFastObservation` 下回環 TCP/UDP 正確歸屬目前測試程序，且第 2 次查詢命中 `pathCacheHit == 1`，同時拒絕 `UID 0`／跨使用者查詢。
     - `TestEngineOwnerLookupModeAutoSwitching`：無程序規則設定檔啟動後 `Status().OwnerLookupMode == "fast_observation"`；含 `process_name` / `process_path` / inline `rule_set` 或載入含程序規則的本地 `.json` rule_set 時，自動切換為 `"strict"`。
2. **Swift 單元測試（開關與缺省回填回歸）**：
   ```bash
   /tmp/xiliu-shared-scratch/with_build_lock.sh swift test --scratch-path /tmp/xiliu-shared-scratch/swift-build --filter "XiliuAppHeadlessTests|Gap3Live2B5CF051AndStatsTests"
   ```
   - 驗證：
     - 預設偏好（`true`）下，缺省舊檔重開／匯入仍自動補齊 `"find_process": true`。
     - 使用者於「汐流設定」關閉「連線來源程序辨識」後，設定檔寫入顯式 `"find_process": false`，重開、切換 TUN、`syncAndReload` 均保持 `false` 不被覆寫。
3. **實機效能與行為核驗**：
   - 無程序規則設定檔運行下開啟網頁高併發連線，觀察 `NativeCoreWorker` CPU 佔用大幅下降，且「即時連線」仍正確顯示瀏覽器應用程式名稱。
   - 新增一條 `PROCESS-NAME` 規則熱重載後，確認 `Status().OwnerLookupMode` 切換為 `strict` 且分流生效。

---

## 6. 完成交接與提交規範

1. 完成所有改動並通過第 4 節靜態自檢後，確認 `git status` 僅包含本工作包清單內檔案。
2. 依標準訊息提交：
   ```bash
   git add NativeCoreWorker/internal/platform/native_darwin.h \
           NativeCoreWorker/internal/platform/connection_owner_darwin.c \
           NativeCoreWorker/internal/platform/native_darwin.go \
           NativeCoreWorker/internal/platform/darwin_host.go \
           NativeCoreWorker/internal/platform/read_backend_darwin.go \
           NativeCoreWorker/internal/session/engine.go \
           Sources/XiliuNativeUI/TidewayCSTModel.swift \
           Sources/XiliuApp/NativeWorkspace.swift \
           Sources/XiliuApp/TidewayConfigCoordinator.swift \
           Sources/XiliuApp/TidewaySettingsSheet.swift \
           Sources/XiliuApp/TidewayNetworkDNSPage.swift
   git commit -m "perf(process): implement tiered dual-path find_process and settings toggle"
   ```
3. 將本文件頂部表格 `Status` 更新為 `DONE_REMOTE_PENDING_MAC_VERIFY`，再進入下一個工作包 `WP-08`。
