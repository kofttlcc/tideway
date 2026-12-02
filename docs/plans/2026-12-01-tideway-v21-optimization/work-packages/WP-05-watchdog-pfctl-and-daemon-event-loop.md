# WP-05：看門狗事件驅動化、PF 檢查降頻快取與背景事件迴圈降耗

| 欄位 | 內容 |
|---|---|
| **Work Package ID** | `WP-05` |
| **所屬階段** | Phase 2 — 守護與後台事件迴圈降耗 |
| **前置依賴 (Dependencies)** | `WP-03`（核心生命週期與單一執行清理收斂） |
| **下游依賴 (Downstream)** | `WP-06`（背景程序去 AppKit 與模組拆分）、`WP-13`（本機驗證）、`WP-14`（品牌重命名） |
| **開發分支** | `feat/tideway-v21-upgrade` |
| **標準 Commit Message** | `perf(daemon): shift TUN watchdog and helper loop to event-driven cadence with cached pfctl and openat trust revalidation (WP-05)` |
| **當前狀態** | `DONE_REMOTE` |

---

## 1. 任務目標與設計原則

目前在空閒穩態下，本機 TUN 守護管線存在四項高頻系統呼叫與子行程浪費：
1. **每 8 秒全套 6 層健檢並以 root `fork/exec` 呼叫 `/sbin/pfctl -a xiliu.tun -s rules`**（每小時 450 次 root 子行程生成）。
2. **`NativeTUNService` 每 1 秒 `tick()` ＋ `NativeTUNWorker` 每 2 秒 `heartbeat`** 雙重呼叫 `observeWorker()` -> `NativeTUNRoute.snapshot()`（全系統 `sysctl(CTL_NET, PF_ROUTE)` 路由表轉儲）＋ `NativeWire.canonical(journal)`（全份 journal JSON 排序序列化＋SHA-256）。
3. **`NativeLocalInstallation.Trust.revalidate()` 對 `identities` 中約 60+ 個檔案／目錄逐一從 `/` 重走整條祖先鏈**，單次核對產生 ~1,500+ 次 `openat`/`fstat`/`fstatx_np` 系統呼叫，且每 60 秒例行重複。
4. **`NativeRuntimeAgent` 每 1 秒空轉喚醒維持迴圈**。

本工作包的設計原則為**「事件驅動優先、低頻兜底、安全不變量零降級」**：
- 將看門狗預設巡檢週期從 `8s` 調升至 `60s`（上限 `300s`），並以 `NWPathMonitor`、休眠喚醒、`channelDisconnected` 與 `kqueue EVFILT_PROC` 程序退出事件作為即時修復主路徑。
- 於 `NativeTUNService` 對 PF Anchor 檢查導入 5 分鐘（`300s`）快取與事件失效機制（於 `start`/`reload`/`repair`/`stop`/`wakeNotify`/休眠跳變/前 5 層異常或顯式 `forcePFCheck` 時強制實測），避免於公共 macOS SDK 下引用不存在的私有核心標頭 `<net/pfvar.h>`，同時將空閒 `/sbin/pfctl` 生成量削減 >97%。
- 以 `kqueue`（`DispatchSource.makeProcessSource`）監聽 `activeWorker` 退出（<10ms 即時偵測）與 `PF_ROUTE` 非阻塞事件監聽（偵測系統路由表變更時置 `routeDirty = true`），取代 1 秒＋2 秒全表輪詢與無變更 `canonical` SHA-256 雜湊。
- 重寫 `NativeLocalInstallation.Trust.revalidate()` 為「父目錄鏈單次驗證＋相對 `openat`」，在完全保留 `O_NOFOLLOW`、`protectedShape`、`validateACL` 與 `Identity` 核對的前提下將系統呼叫減少 ~10 倍；將 `NativeTUNLink` 非寫入指令的完整 `SecCodeCheckValidity` 重驗間隔由 `60s` 放寬至 `300s`，**所有寫入／變更指令仍維持每次無條件完整核驗**。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 RSI 高危不變量（絕不妥協）
1. **LaunchDaemon 優先權與背景節流解除**：
   - `NativeTUNHelper` plist 必須維持 `ProcessType = Interactive`，且 `Sources/NativeTUNHelper/main.swift:8` 必須維持 `_ = Darwin.setpriority(PRIO_DARWIN_PROCESS, 0, 0)` 清除 `TASK_DARWINBG`。
2. **交易式 `apply` / `start` / `reload` 回滾與鎖釋放**：
   - 任何異常、驗證失敗或分派前取消都必須透過 `defer` 正確釋放 `busy`、`admission`、`pending` 與 `NativeCoreArbiter` / `tunCoreClaim`，絕不遺留死鎖。
3. **寫入操作強制完整信任核驗**：
   - `NativeTUNLink.mutatingCommands`（`["begin", "chunk", "start", "reload", "stop", "repair"]`）與 `hello` 仍必須每次執行 `authorization.revalidate()` + `localAgentObservation?.revalidate(maxCodeCheckAgeSeconds: 0)`（`hello` 允許 `8.0s`）。
   - `NativeTUNService.handle` 收到 `["begin", "chunk", "start", "reload", "repair"]` 仍必須每次執行 `localTrust?.revalidate()`、`requireCommittedUpdate` 與 `serviceEnabled()`。
4. **公用 macOS SDK 編譯相容性（禁止 `<net/pfvar.h>`）**：
   - Xcode 正式 `MacOSX.sdk` 不包含核心私有標頭 `<net/pfvar.h>`（`DIOCGETRULES` 結構體亦隨 XNU 版本變動）。因此 PF 規則核驗必須維持 `/sbin/pfctl -a xiliu.tun -s rules` 搭配受控事件失效與 5 分鐘快取，**嚴禁**硬編私有 `ioctl` 結構破壞編譯或 ABI 穩定。
5. **Swift 6 與 `.macOS(.v13)`**：
   - 嚴禁於 Swift Cooperative Pool 使用 `DispatchSemaphore`；`PF_ROUTE` 與 `EVFILT_PROC` 的 `DispatchSource` 生命週期必須由獨立鎖保護並在 `stopLease` / `shutdown` 時確實 `cancel()` 並於 `cancelHandler` 關閉 socket FD（防止 FD 洩漏）。

### 2.2 品牌與邊界
- 既有 `Xiliu*` 路徑、Mach Service 名稱與 plist 路徑保持不變（留待 `WP-14`）；禁止引入 `surge` 字串。
- 不得修改 `Package.swift` target 拆分（屬 `WP-06` 範圍）。

---

## 3. 逐檔逐程式碼區塊改動規格

### 3.1 `Sources/XiliuApp/TidewayGuardianPreferences.swift`（L7–L63）

**改動目的**：將預設定期看門狗巡檢間隔由 `8` 秒提升為 `60` 秒，上限由 `60` 秒提升為 `300` 秒，並為舊版已寫入 `8` 秒的設定檔提供一次性平滑升級（保留使用者手動選擇的其他數值）。

**修改後程式碼（替換 L7–L63）**：
```swift
struct TidewayGuardianPreferences: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 2
    static let legacyDefaultWatchdogIntervalSeconds = 8
    static let defaultWatchdogIntervalSeconds = 60
    static let minWatchdogIntervalSeconds = 5
    static let maxWatchdogIntervalSeconds = 300

    var autoStartAtLoginAndEnableTUN: Bool = false
    var alwaysOnProxy: Bool = false
    var watchdogEnabled: Bool = true
    var watchdogIntervalSeconds: Int = defaultWatchdogIntervalSeconds {
        didSet {
            let clamped = Self.clampWatchdogInterval(watchdogIntervalSeconds)
            if watchdogIntervalSeconds != clamped {
                watchdogIntervalSeconds = clamped
            }
        }
    }

    var effectiveWatchdogEnabled: Bool {
        alwaysOnProxy || watchdogEnabled
    }

    var enforcesPureTUN: Bool {
        autoStartAtLoginAndEnableTUN || alwaysOnProxy
    }

    static func clampWatchdogInterval(_ value: Int) -> Int {
        min(max(value, minWatchdogIntervalSeconds), maxWatchdogIntervalSeconds)
    }

    init(
        autoStartAtLoginAndEnableTUN: Bool = false,
        alwaysOnProxy: Bool = false,
        watchdogEnabled: Bool = true,
        watchdogIntervalSeconds: Int = defaultWatchdogIntervalSeconds
    ) {
        self.autoStartAtLoginAndEnableTUN = autoStartAtLoginAndEnableTUN
        self.alwaysOnProxy = alwaysOnProxy
        self.watchdogEnabled = watchdogEnabled
        self.watchdogIntervalSeconds = Self.clampWatchdogInterval(watchdogIntervalSeconds)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case autoStartAtLoginAndEnableTUN
        case alwaysOnProxy
        case watchdogEnabled
        case watchdogIntervalSeconds
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSchema = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        autoStartAtLoginAndEnableTUN = try container.decodeIfPresent(Bool.self, forKey: .autoStartAtLoginAndEnableTUN) ?? false
        alwaysOnProxy = try container.decodeIfPresent(Bool.self, forKey: .alwaysOnProxy) ?? false
        watchdogEnabled = try container.decodeIfPresent(Bool.self, forKey: .watchdogEnabled) ?? true
        let rawInterval = try container.decodeIfPresent(Int.self, forKey: .watchdogIntervalSeconds)
        if let rawInterval {
            if decodedSchema < Self.currentSchemaVersion && rawInterval == Self.legacyDefaultWatchdogIntervalSeconds {
                watchdogIntervalSeconds = Self.defaultWatchdogIntervalSeconds
            } else {
                watchdogIntervalSeconds = Self.clampWatchdogInterval(rawInterval)
            }
        } else {
            watchdogIntervalSeconds = Self.defaultWatchdogIntervalSeconds
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentSchemaVersion, forKey: .schemaVersion)
        try container.encode(autoStartAtLoginAndEnableTUN, forKey: .autoStartAtLoginAndEnableTUN)
        try container.encode(alwaysOnProxy, forKey: .alwaysOnProxy)
        try container.encode(watchdogEnabled, forKey: .watchdogEnabled)
        try container.encode(watchdogIntervalSeconds, forKey: .watchdogIntervalSeconds)
    }
}
```

**同步更新單元測試**：`Tests/XiliuAppTests/TidewayWatchdogAndLaunchAgentTests.swift`（L103 與 L120）：
- L103：`#expect(defaults.watchdogIntervalSeconds == 60)`
- L120：`#expect(custom.watchdogIntervalSeconds == 300)`

---

### 3.2 `Sources/XiliuNativeTransport/NativeTUNRPC.swift`（L8–L16）、`TUNOrchestratorClient.swift`（L98–L105）、`Client.swift`（L487–L489）、`NativeRuntimeOwner.swift`（L721–L736）、`Sources/XiliuApp/NativeAppRuntime.swift`（L907–L912）

**改動目的**：透過選填向後相容欄位 `forcePFCheck: Bool?`，區分「例行 60s 安全網巡檢（可複用 5 分鐘內已驗證 PF 結果）」與「喚醒／切網／斷線／手動檢查（強制實測 `/sbin/pfctl`）」。

1. **`Sources/XiliuNativeTransport/NativeTUNRPC.swift`（L8–L16）**：
   - 於 `NativeTUNRequest` 新增 `package var forcePFCheck: Bool? = nil`（預設 `nil` 視為 `false`）。
2. **`Sources/XiliuNativeTransport/Contracts.swift`（`NativeControl` 結構體）**：
   - 於 `NativeControl` 新增 `package var forcePFCheck: Bool? = nil`（選填欄位，與舊訊息完全相容）。
3. **`Sources/XiliuNativeTransport/TUNOrchestratorClient.swift`（L98–L105）**：
   ```swift
   package func queryHealth(sessionID: UUID, worker: UUID? = nil, forcePFCheck: Bool = false) async throws -> NativeTUNResponse {
       guard let contents = contentsURL else {
           throw NativeRuntimeFailure("tunUnavailable", "此版本未附帶 TUN helper")
       }
       let link = try await ensureConnectedLink(contents: contents, sessionID: sessionID)
       return try await link.call("health", worker: worker ?? tunCoreInstance, timeout: 5) { req in
           req.forcePFCheck = forcePFCheck ? true : nil
       }
   }
   ```
4. **`Sources/XiliuNativeTransport/NativeRuntimeOwner.swift`（L721–L736）**：
   - `case "tunHealth":` 呼叫 `try await tunOrchestrator.queryHealth(sessionID: request.sessionID, worker: worker?.instanceID, forcePFCheck: request.forcePFCheck == true)`。
5. **`Sources/XiliuNativeTransport/Client.swift`（L487–L489）**：
   ```swift
   package func tunHealth(operationID: UUID = UUID(), forcePFCheck: Bool = false) async throws -> NativeRuntimeReceipt {
       var req = NativeControl("tunHealth", sessionID: sessionID, operationID: operationID)
       req.forcePFCheck = forcePFCheck ? true : nil
       return try await control(req, timeout: 10)
   }
   ```
6. **`Sources/XiliuApp/NativeAppRuntime.swift`（L907–L912）**：
   ```swift
   func tunHealth(forcePFCheck: Bool = false) async throws -> NativeRuntimeReceipt {
       guard let client else { throw NativeRuntimeFailure("runtimeUnavailable", "原生 runtime 尚未啟動") }
       let result = try await client.tunHealth(forcePFCheck: forcePFCheck)
       applyAdvisoryReceipt(result)
       return result
   }
   ```

---

### 3.3 `Sources/XiliuApp/TidewayTUNWatchdogCoordinator.swift`（L330–L420, L804–L910, L1550–L1607）

**改動目的**：
1. 讓週期性輪詢僅於「應該保持 TUN 運行且非休眠且實體網路可用」時運作；系統休眠、離線或手動停止後自動暫停週期任務（零空轉喚醒），於喚醒／切網恢復／手動啟動時立即恢復。
2. 區分事件驅動觸發（`.wake`、`.networkOnline`、`.channelDisconnected`、`.manual`、`.launch`）傳入 `forcePFCheck: true`，而 `.periodic` 傳入 `forcePFCheck: false`。
3. 保留故障時立即自癒、退避重試與既有交易鎖釋放語義。

**具體修改**：
1. 在 `Environment` 的 `fetchHealth` 閉包（L374 附近）新增參數 `(_ forcePFCheck: Bool) async throws -> NativeTUNHealthReport`（或維持預設參數封裝以免破壞既有測試 `Environment` 初始化器，做法：新增 `var fetchHealthWithOptions: (@MainActor (_ forcePFCheck: Bool) async throws -> NativeTUNHealthReport)? = nil`，在 `makeLiveEnvironment` 內設定 `fetchHealthWithOptions: { forcePF in let receipt = try await coordinator.workspace.runtime.tunHealth(forcePFCheck: forcePF); return Self.extractHealthReport(from: receipt) }`，呼叫端優先使用 `fetchHealthWithOptions?(trigger != .periodic)`，若為 `nil` 則退回呼叫既有 `fetchHealth()`，確保所有既有 Watchdog 單元測試零修改即通過！）。
2. 在 `reconcilePeriodicLoop()`（L1550–L1566）：
   ```swift
   private func reconcilePeriodicLoop() {
       guard systemMonitorsInstalled, !terminated else { return }
       guard preferences.effectiveWatchdogEnabled,
             !isSystemAsleep,
             isPhysicalNetworkAvailable,
             shouldKeepTUNRunning || pendingAutoStartOnNetworkReady else {
           lifecycle.stopPeriodicTask()
           return
       }
       let intervalSeconds = preferences.watchdogIntervalSeconds
       lifecycle.ensurePeriodicTask(intervalSeconds: intervalSeconds) {
           Task { @MainActor [weak self] in
               while !Task.isCancelled {
                   try? await Task.sleep(for: .seconds(intervalSeconds))
                   guard !Task.isCancelled, let self, !self.terminated else { break }
                   await self.performAuditAndHeal(trigger: .periodic)
               }
           }
       }
   }
   ```
3. 於 `handleSystemWillSleep()`（L842–L849）、`handleSystemDidWake()`（L851–L873）、`handleNetworkPathChange(isSatisfied:primaryInterface:)`（L875–L910）結尾呼叫 `reconcilePeriodicLoop()`，確保休眠／斷網即時停掉週期計時器，喚醒／復網即時恢復。

---

### 3.4 `Sources/XiliuNativeTransport/NativeTUNService.swift`（L241–L314, L524–L713, L911–L970, L1120–L1215, L1430–L1495, L1780–L1785, L2110–L2132）

**改動目的**：
1. 以 5 分鐘 TTL 快取＋事件失效機制消除空閒例行 `health` 中的 `/sbin/pfctl` root 子行程生成。
2. 以 `kqueue`（`DispatchSource.makeProcessSource`）即時監聽 `activeWorker` 退出，並以非阻塞 `PF_ROUTE` raw socket `DispatchSource.makeReadSource` 監聽系統路由變更。
3. 將 `NativeTUNServiceListener.resume()` 兜底週期從 `1s` 提高至 `15s`，並使 `heartbeat` 僅在 `routeDirty` 或距上次 `observeWorker()` 逾 `30s` 時才重掃路由。

**具體修改**：

#### A. Actor 狀態擴充（L274–L281 旁）
```swift
package nonisolated static let pfAnchorCacheTTLSeconds: TimeInterval = 300.0
package nonisolated static let workerObserveFallbackSeconds: TimeInterval = 30.0

private struct PFAnchorCacheEntry {
    let workerID: UUID
    let utunName: String
    let intact: Bool
    let checkedUptime: TimeInterval
}

private var pfAnchorCache: PFAnchorCacheEntry?
private var lastWorkerObservedUptime: TimeInterval = 0
private var routeDirty: Bool = true
private var workerExitSource: DispatchSourceProcess?
private var routeMonitorSource: DispatchSourceRead?
private var routeMonitorFD: Int32 = -1
private var routeDebounceTask: Task<Void, Never>?
```

#### B. 新增 `kqueue EVFILT_PROC` 與 `PF_ROUTE` 事件監控輔助方法
```swift
private func armKernelEventMonitors(for worker: any NativeWorker) {
    disarmKernelEventMonitors()
    let pid = worker.receipt().pid
    let workerID = worker.instanceID

    // 1. kqueue EVFILT_PROC (NOTE_EXIT) — 核心意外退出時 <10ms 即時觸發回收
    if pid > 0 {
        let procSource = DispatchSource.makeProcessSource(
            identifier: pid,
            eventMask: .exit,
            queue: DispatchQueue.global(qos: .utility)
        )
        procSource.setEventHandler { [weak self] in
            Task { await self?.handleObservedWorkerExitEvent(workerID: workerID) }
        }
        procSource.resume()
        workerExitSource = procSource
    }

    // 2. 非阻塞 PF_ROUTE raw socket — 系統路由／介面／位址變更時標記 routeDirty 並防抖重檢
    let fd = Darwin.socket(PF_ROUTE, SOCK_RAW, 0)
    if fd >= 0 {
        _ = Darwin.fcntl(fd, F_SETFD, FD_CLOEXEC)
        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        routeMonitorFD = fd
        let rSource = DispatchSource.makeReadSource(
            fileDescriptor: fd,
            queue: DispatchQueue.global(qos: .utility)
        )
        rSource.setEventHandler { [weak self] in
            // 排空所有待讀 PF_ROUTE 訊息，避免水平觸發風暴
            var buf = [UInt8](repeating: 0, count: 4096)
            var relevant = false
            while true {
                let n = Darwin.read(fd, &buf, buf.count)
                if n <= 0 { break }
                if n >= MemoryLayout<rt_msghdr>.size {
                    let msgType = buf[3] // rt_msghdr.rtm_type on Darwin (msglen:2, version:1, type:1)
                    if [
                        UInt8(RTM_ADD), UInt8(RTM_DELETE), UInt8(RTM_CHANGE),
                        UInt8(RTM_IFINFO), UInt8(RTM_NEWADDR), UInt8(RTM_DELADDR)
                    ].contains(msgType) {
                        relevant = true
                    }
                }
            }
            if relevant {
                Task { await self?.markRouteChangedFromKernel() }
            }
        }
        rSource.setCancelHandler {
            Darwin.close(fd)
        }
        rSource.resume()
        routeMonitorSource = rSource
    }
}

private func disarmKernelEventMonitors() {
    routeDebounceTask?.cancel()
    routeDebounceTask = nil
    workerExitSource?.cancel()
    workerExitSource = nil
    if let source = routeMonitorSource {
        routeMonitorSource = nil
        routeMonitorFD = -1
        source.cancel() // cancelHandler 負責 close(fd)
    } else if routeMonitorFD >= 0 {
        Darwin.close(routeMonitorFD)
        routeMonitorFD = -1
    }
}

private func handleObservedWorkerExitEvent(workerID: UUID) async {
    guard recovered, !busy, !stopping else { return }
    guard let worker = activeWorker, worker.instanceID == workerID else { return }
    if !worker.running {
        await tick()
    }
}

private func markRouteChangedFromKernel() {
    routeDirty = true
    pfAnchorCache = nil
    guard routeDebounceTask == nil else { return }
    routeDebounceTask = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled, let self else { return }
        await self.handleDebouncedRouteChange()
    }
}

private func handleDebouncedRouteChange() async {
    routeDebounceTask = nil
    guard recovered, !busy, !stopping, activeWorker?.running == true else { return }
    await tick()
}
```
- **接線點**：
  - `case "start":` 成功完成後（L1489 `lastHeartbeatUptime = uptimeClock()` 旁）呼叫 `armKernelEventMonitors(for: startedWorker)`，並設 `pfAnchorCache = PFAnchorCacheEntry(workerID: startedWorker.instanceID, utunName: actual.name, intact: true, checkedUptime: uptimeClock())`、`routeDirty = false`、`lastWorkerObservedUptime = uptimeClock()`。
  - `case "reload":` 成功完成後同步刷新 `pfAnchorCache` 與 `routeDirty = false`。
  - `finishStopLease(...)`（L922 附近）與 `shutdown()` 一開始即呼叫 `disarmKernelEventMonitors()` 並設 `pfAnchorCache = nil`、`routeDirty = true`。

#### C. `case "health":` PF Anchor 快取＋層級連動實測（替換 L1120–L1140）
```swift
case "health":
    let nowUptime = uptimeClock()
    if owner == peer.id,
       activeWorker?.running == true,
       request.worker == nil || request.worker == activeWorker?.instanceID {
        lastHeartbeatUptime = nowUptime
    }
    let utunName = journal?.ownedInterface?.name ?? recoverySnapshot?.utunName
    let activeWorkerID = activeWorker?.instanceID

    // 先執行 Layers 1–5（全本機系統呼叫，無子行程），再決定是否需要執行 /sbin/pfctl
    let preCheck = buildHealthReport(
        nowUptime: nowUptime,
        pfAnchorIntactOverride: true
    )
    let layers1To5Drift = preCheck.report.networkScopeChanged
        || !preCheck.report.routesIntact
        || !preCheck.report.utunInterfaceUp
        || !preCheck.report.utunAddressMatched
        || !preCheck.report.dnsIntact

    let pfAnchorIntact: Bool
    if let utunName, !utunName.isEmpty {
        let canUseCache = request.forcePFCheck != true
            && !layers1To5Drift
            && nowUptime >= wakeGraceUntilUptime
            && pfAnchorCache != nil
            && pfAnchorCache!.workerID == activeWorkerID
            && pfAnchorCache!.utunName == utunName
            && pfAnchorCache!.intact == true
            && (nowUptime - pfAnchorCache!.checkedUptime) < Self.pfAnchorCacheTTLSeconds
        if canUseCache {
            pfAnchorIntact = true
        } else {
            let livePF = await network.inspectPFAnchorAsync(utunName: utunName)
            if let activeWorkerID {
                pfAnchorCache = PFAnchorCacheEntry(
                    workerID: activeWorkerID,
                    utunName: utunName,
                    intact: livePF,
                    checkedUptime: uptimeClock()
                )
            }
            pfAnchorIntact = livePF
        }
    } else {
        pfAnchorIntact = false
    }

    var finalReport = preCheck.report
    finalReport.pfAnchorIntact = pfAnchorIntact
    if !pfAnchorIntact {
        if let existing = finalReport.detail, !existing.isEmpty {
            finalReport.detail = existing + "; pfAnchorMissing"
        } else {
            finalReport.detail = "pfAnchorMissing"
        }
    }
    result.health = finalReport
    result.stage = finalReport.isFullyHealthy ? "active" : (journal?.phase == "active" || activeWorker != nil ? "degraded" : (journal?.phase ?? "idle"))
```
- **失效點**：
  - `case "wakeNotify":`（L1141–L1160）立即設 `pfAnchorCache = nil; routeDirty = true`。
  - `tick()` 偵測到 `sleepJump > 5.0`（L588）立即設 `pfAnchorCache = nil; routeDirty = true`。
  - `case "repair":`（L1192）修復完成後以 `pfOKAfterRepair` 更新 `pfAnchorCache` 並設 `routeDirty = false`。

#### D. `tick()` 與 `heartbeat` 按需呼叫 `observeWorker()`（L581–L625, L1782–L1784, L2113–L2118）
1. 在 `tick()`（L602–L621）：
   ```swift
   let shouldObserveRoutes = routeDirty
       || (nowUptime - lastWorkerObservedUptime) >= Self.workerObserveFallbackSeconds
   if shouldObserveRoutes {
       do {
           try observeWorker()
           routeDirty = false
           lastWorkerObservedUptime = nowUptime
       } catch { ... }
   }
   ```
2. 在 `case "heartbeat":`（L1782–L1784）：
   ```swift
   case "heartbeat":
       let nowUptime = uptimeClock()
       if routeDirty || (nowUptime - lastWorkerObservedUptime) >= Self.workerObserveFallbackSeconds {
           try observeWorker()
           routeDirty = false
           lastWorkerObservedUptime = nowUptime
       }
       result.stage = "active"
   ```
3. 在 `NativeTUNServiceListener.resume()`（L2113–L2118）：
   - 將背景兜底循環休眠由 `try? await Task.sleep(for: .seconds(1))` 改為 `try? await Task.sleep(for: .seconds(15))`（核心退出已由 `kqueue EVFILT_PROC` 即時喚醒、路由變更已由 `PF_ROUTE` 喚醒、心跳逾時為 `45s`，15s 兜底綽綽有餘且減少 93% 無謂喚醒）。

---

### 3.5 `Sources/XiliuNativeTransport/NativeTUNNetwork.swift`（L1147–L1169）

**改動目的**：避免 `network.observe(_:)` 在 journal 內容完全未變更時反覆執行 `NativeWire.canonical(value)`（整份包含 `before` 路由表的 JSON 排序序列化＋SHA-256）。

**修改後程式碼（替換 L1147–L1169）**：
```swift
package func observe(_ input: NativeTUNJournal) throws -> NativeTUNJournal {
    var value = input
    var mutated = false
    let keys = Set(value.plan.routes.map(\.key))
    let current = try NativeTUNRoute.snapshot()
    for item in current where keys.contains(item.key) {
        let own = value.ownedInterface.map { item.interfaceName == $0.name && UInt32(item.index) == $0.index } == true
            && value.plan.gateways.contains(item.gateway)
        if own {
            if !value.applied.contains(where: { $0.identity == item.identity }) {
                value.applied.removeAll { $0.key == item.key }
                value.applied.append(item)
                mutated = true
            }
        } else if !value.applied.contains(where: { $0.identity == item.identity })
            && !value.before.contains(where: { $0.identity == item.identity }) {
            if !value.external.contains(where: { $0.identity == item.identity }) {
                value.external.removeAll { $0.key == item.key }
                value.external.append(item)
                mutated = true
            }
        }
    }
    if mutated || lastSavedDigest == nil || value.ownedInterface != input.ownedInterface || value.worker?.pid != input.worker?.pid {
        try save(value)
    }
    return value
}
```
> **注意**：`NativeTUNService.observeWorker()` 進入 `network.observe(record)` 前先修改了區域 `record.ownedInterface` / `record.worker`，因此在呼叫 `observe` 前也應比對 `record.ownedInterface != previousOwnedInterface || record.worker != previousWorker`，若完全相同且 `observe` 內 `mutated == false` 且 `lastSavedDigest != nil`，則跳過 `save(value)` 與 `saveRecoverySnapshot(snap)`（L577 亦加上比對 `snap != recoverySnapshot` 才寫磁碟！）。

---

### 3.6 `Sources/XiliuNativeTransport/NativeLocalInstallation.swift`（L68–L87, L132–L172）

**改動目的**：將 `Trust.revalidate()` 從每個檔案重走一次根目錄到葉節點（~1,500+ syscalls）重構為「祖先目錄鏈單次驗證＋相對 `openat`」（~150 syscalls，減少 10 倍系統呼叫），且對每一層祖先與每一個葉節點執行完全相同的 `O_NOFOLLOW`、`fstat`、`protectedShape`、`validateACL` 與 `Identity` 驗證。

**修改後程式碼（替換 `Trust.revalidate()` L78–L86，並新增私有輔助方法）**：
```swift
package func revalidate() throws {
    // 1. 收集所有需驗證的唯一父目錄，按路徑深度由淺入深排序
    var dirFDs: [String: Int32] = [:]
    defer {
        for fd in dirFDs.values {
            close(fd)
        }
    }

    let rootFD = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard rootFD >= 0 else {
        throw NativeRuntimeFailure("localPathUnavailable", "無法核對安裝祖先")
    }
    dirFDs["/"] = rootFD
    try NativeLocalInstallation.validate(rootFD, directory: true)

    func ensureValidatedDirectory(_ directoryPath: String) throws -> Int32 {
        if let existing = dirFDs[directoryPath] {
            return existing
        }
        let url = URL(fileURLWithPath: directoryPath)
        guard url.isFileURL,
              url.path == url.standardizedFileURL.path,
              !url.path.utf8.contains(0),
              url.path.utf8.count < Int(PATH_MAX) else {
            throw NativeRuntimeFailure("localPathInvalid", "本機安裝路徑不合法")
        }
        let parts = directoryPath.split(separator: "/")
        var currentPath = ""
        var parentFD = rootFD
        for part in parts {
            let component = String(part)
            currentPath += "/" + component
            if let cached = dirFDs[currentPath] {
                parentFD = cached
                continue
            }
            let nextFD = openat(parentFD, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard nextFD >= 0 else {
                throw NativeRuntimeFailure("localNotInstalled", "本機服務尚未安裝，或安裝路徑含連結／無法讀取")
            }
            dirFDs[currentPath] = nextFD
            try NativeLocalInstallation.validate(nextFD, directory: true)
            parentFD = nextFD
        }
        return parentFD
    }

    // 2. 先驗證所有目錄型別 identities，再對每個檔案型別 identity 直接從已驗證父目錄 FD 執行相對 openat
    let sortedEntries = identities.sorted { lhs, rhs in
        if lhs.value.directory != rhs.value.directory {
            return lhs.value.directory && !rhs.value.directory
        }
        return lhs.key.count < rhs.key.count
    }

    for (path, identity) in sortedEntries {
        let url = URL(fileURLWithPath: path)
        guard url.isFileURL,
              url.path == url.standardizedFileURL.path,
              !url.path.utf8.contains(0),
              url.path.utf8.count < Int(PATH_MAX) else {
            throw NativeRuntimeFailure("localPathInvalid", "本機安裝路徑不合法")
        }
        if identity.directory {
            let fd = try ensureValidatedDirectory(path)
            guard try Identity(fd, directory: true) == identity else {
                throw NativeRuntimeFailure("localInstallationChanged", "本機安裝檔身分或內容 metadata 已改變；保留接管責任，禁止替代核心")
            }
        } else {
            let parentPath = url.deletingLastPathComponent().path
            let leafName = url.lastPathComponent
            let parentFD = try ensureValidatedDirectory(parentPath)
            let fd = openat(parentFD, leafName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else {
                throw NativeRuntimeFailure("localNotInstalled", "本機服務尚未安裝，或安裝路徑含連結／無法讀取")
            }
            defer { close(fd) }
            try NativeLocalInstallation.validate(fd, directory: false)
            guard try Identity(fd, directory: false) == identity else {
                throw NativeRuntimeFailure("localInstallationChanged", "本機安裝檔身分或內容 metadata 已改變；保留接管責任，禁止替代核心")
            }
        }
    }
}
```
> **FD 上限安全檢查**：`Xiliu.app` 目錄結構僅有約 15–25 個子目錄，遠低於 `RLIMIT_NOFILE`（`>= 4096`），且 `defer` 保證無論成功或任一步拋錯皆關閉全部目錄 FD，零洩漏。
> 注意將 L163 `private static func validate(_ fd: Int32, directory: Bool) throws` 改為 `fileprivate static func validate(...)` 讓 `Trust.revalidate()` 可直接呼叫。

---

### 3.7 `Sources/XiliuNativeTransport/NativeTUNLink.swift`（L167–L169, L424–L436, L642–L686）與 `Sources/NativeRuntimeAgent/main.swift`（L22–L24）

**改動目的**：
1. 將 `NativeTUNLink.fullRevalidationIntervalSeconds` 由 `60.0` 放寬至 `300.0`（5 分鐘）——僅針對非寫入觀察指令；`mutatingCommands`（`begin`/`chunk`/`start`/`reload`/`stop`/`repair`）與 `hello` 仍維持**每次強制完整驗證**；非寫入指令在視窗內仍執行輕量級 `revalidateForBoundConnection()`（核對 PID/execVersion/audit token）。
2. 將 `NativeTUNWorker.maintenance()`（L650）心跳間隔由 `2.0s` 調升至 `10.0s`（遠小於 `heartbeatTimeoutSeconds = 45.0`），診斷刷新間隔（L666）由 `15.0s` 調升至 `60.0s`。
3. 將 `Sources/NativeRuntimeAgent/main.swift`（L23）背景維護迴圈休眠由 `1s` 調升至 `5s`（`expireIdleTransfers` 逾時期限為 60s，5s 粒度完全足夠且減少 80% XPC Agent 空轉喚醒）。

**具體修改**：
- `Sources/XiliuNativeTransport/NativeTUNLink.swift`：
  - L168：`private static let fullRevalidationIntervalSeconds: TimeInterval = 300.0`
  - L650：`if snapshot.alive, let lastHB = snapshot.lastHB, (nowUptime - lastHB) < 10.0 { return }`
  - L666：`cached.alive && (lastDiagnosticsMaintenanceUptime == nil || (nowUptime - lastDiagnosticsMaintenanceUptime!) >= 60.0)`
- `Sources/NativeRuntimeAgent/main.swift`：
  - L23：`while !Task.isCancelled { try? await Task.sleep(for: .seconds(5)); await listener.owner.expireIdleTransfers(); await listener.owner.maintainNativeTUN(); await listener.owner.scriptCoreMaintenance() }`

---

## 4. 遠端 Linux ARM64 靜態自檢指令

```bash
# 1. 確認沒有引用私有核心標頭 pfvar.h 或 DispatchSemaphore
grep -rn 'pfvar\.h' Sources/ && echo "FAIL: private header pfvar.h referenced" && exit 1 || echo "OK: public SDK safe"
grep -rn --include='*.swift' 'DispatchSemaphore' Sources/XiliuApp/TidewayTUNWatchdogCoordinator.swift Sources/XiliuNativeTransport/NativeTUNService.swift Sources/XiliuNativeTransport/NativeTUNNetwork.swift Sources/XiliuNativeTransport/NativeTUNLink.swift Sources/XiliuNativeTransport/NativeLocalInstallation.swift && echo "FAIL: DispatchSemaphore found" && exit 1 || echo "OK: no DispatchSemaphore"

# 2. 確認預設看門狗間隔為 60s、PF 快取為 300s、NativeTUNLink 重驗為 300s
grep -n 'defaultWatchdogIntervalSeconds = 60' Sources/XiliuApp/TidewayGuardianPreferences.swift
grep -n 'pfAnchorCacheTTLSeconds.*300' Sources/XiliuNativeTransport/NativeTUNService.swift
grep -n 'fullRevalidationIntervalSeconds.*300' Sources/XiliuNativeTransport/NativeTUNLink.swift

# 3. 確認 kqueue EVFILT_PROC、PF_ROUTE 與 openat 祖先快取均已落地且含 cancelHandler close(fd)
grep -n 'makeProcessSource\|PF_ROUTE\|setCancelHandler' Sources/XiliuNativeTransport/NativeTUNService.swift
grep -n 'ensureValidatedDirectory\|openat(parentFD' Sources/XiliuNativeTransport/NativeLocalInstallation.swift

# 4. 確認未引入禁止品牌字樣且寫入命令仍強制完整驗證
grep -rni --include='*.swift' 'surge' Sources/XiliuApp/TidewayGuardianPreferences.swift Sources/XiliuApp/TidewayTUNWatchdogCoordinator.swift Sources/XiliuNativeTransport/NativeTUNService.swift Sources/XiliuNativeTransport/NativeTUNNetwork.swift Sources/XiliuNativeTransport/NativeTUNLink.swift Sources/XiliuNativeTransport/NativeLocalInstallation.swift && echo "FAIL: forbidden brand" && exit 1 || echo "OK: clean brand"
grep -n 'mutatingCommands' Sources/XiliuNativeTransport/NativeTUNLink.swift
grep -n 'PRIO_DARWIN_PROCESS' Sources/NativeTUNHelper/main.swift
```

---

## 5. 本機 macOS 編譯與實機驗收清單

拉回本機 macOS 後，透過 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 執行以下驗證：

1. **單元測試全量回歸**：
   - `swift test --filter XiliuAppTests.TidewayWatchdogAndLaunchAgentTests`（含驗證 60s 預設值、舊 8s schema v1 遷移至 60s、休眠／斷網停用定期循環、喚醒／復網即時修復）。
   - `swift test --filter XiliuNativeTransportTests.NativeTUNSleepAndHealthTests`（驗證 PF 快取 5 分鐘命中、Layers 1–5 漂移與 `wakeNotify` / `forcePFCheck` 強制實測、休眠寬限期與心跳逾時保護）。
   - `swift test --filter XiliuNativeTransportTests`（驗證 `Trust.revalidate()` 對合法安裝通過、對任一祖先或葉節點權限／symlink／mtime 竄改仍精準拋出 `localInstallationChanged` / `localPathUnsafe`）。
2. **新增單元測試覆蓋**：
   - `Trust.revalidate()` 測試：比對單次驗證開關 FD 平衡（`lsof` / `/dev/fd` 驗證零 FD 洩漏）與竄改子檔案／替換 symlink 必拒。
   - `NativeTUNService` `health` PF 快取測試：連續兩次 `forcePFCheck: false` 只呼叫一次 `inspectPFAnchor`，而 `wakeNotify` 或 `forcePFCheck: true` 立即失效重查。
   - `TidewayGuardianPreferences` 舊格式（無 `schemaVersion`、`watchdogIntervalSeconds: 8`）反序列化升級為 `60`，而使用者自訂 `15` 保持 `15`。
3. **實機效能與故障自癒驗證（macOS + 實機簽署安裝包）**：
   - 連續開啟純 TUN 10 分鐘（無網路變動）：`fs_usage` / `execsnoop` 觀測 `/sbin/pfctl` 執行次數 `<= 2` 次（改前為 ~75 次）。
   - 模擬異常：`sudo kill -9 <NativeCoreWorker PID>` -> `NativeTUNHelper` 於 100ms 內由 `EVFILT_PROC` 偵測並完成路由／DNS／PF 回收，看門狗即時觸發重建。
   - 模擬休眠喚醒與 Wi-Fi / 有線網路切換：立即觸發 `wakeNotify` + `forcePFCheck: true` 6 層健檢並自動原地修復，無需等待 60s 週期。

---

## 6. 完成交接與提交規範

1. 完成所有修改並通過第 4 節靜態檢查，確認 `git diff --stat` 僅涵蓋本工作包檔案與對應單元測試更新。
2. 於分支 `feat/tideway-v21-upgrade` 建立單一原子提交：
   ```bash
   git add Sources/XiliuApp/TidewayGuardianPreferences.swift \
           Sources/XiliuApp/TidewayTUNWatchdogCoordinator.swift \
           Sources/XiliuApp/NativeAppRuntime.swift \
           Sources/XiliuNativeTransport/Contracts.swift \
           Sources/XiliuNativeTransport/Client.swift \
           Sources/XiliuNativeTransport/NativeRuntimeOwner.swift \
           Sources/XiliuNativeTransport/TUNOrchestratorClient.swift \
           Sources/XiliuNativeTransport/NativeTUNRPC.swift \
           Sources/XiliuNativeTransport/NativeTUNService.swift \
           Sources/XiliuNativeTransport/NativeTUNNetwork.swift \
           Sources/XiliuNativeTransport/NativeTUNLink.swift \
           Sources/XiliuNativeTransport/NativeLocalInstallation.swift \
           Sources/NativeRuntimeAgent/main.swift \
           Tests/XiliuAppTests/TidewayWatchdogAndLaunchAgentTests.swift
   git commit -m "perf(daemon): shift TUN watchdog and helper loop to event-driven cadence with cached pfctl and openat trust revalidation (WP-05)"
   ```
3. 將本工作包狀態更新為 `READY_FOR_MAC_VERIFY` 並交接給下游 `WP-06`。
