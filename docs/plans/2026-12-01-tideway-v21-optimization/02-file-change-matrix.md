# 全專案逐檔改動總覽矩陣與跨工作包合併指引

本文件彙整 `WP-01` ~ `WP-14` 觸及的全部源碼、設定、腳本與測試檔案，標示各工作包修改順序、關鍵行號（以 `main` 基線核對）以及**多工作包共用檔案的合併守則**，防止遠端連續施工時覆寫彼此改動。

---

## 1. 高頻共用檔案之跨工作包疊加守則（必讀！）

以下檔案會被 2 個以上工作包依序修改；施工時**嚴禁覆蓋前序工作包的成果**：

| 共用檔案 | 依序修改工作包 | 疊加合併守則 |
|---|---|---|
| `NativeCoreWorker/cmd/NativeCoreWorker/main.go` | `WP-02` → `WP-09` → `WP-10` → `WP-14` | `WP-02` 加 `configureWorkerMemoryPolicy()`；`WP-09` 加 `--mode compile-ruleset`；`WP-10` 加 `--mode cli`（**必保留 `WP-09` 的 `--mode compile-ruleset` 與 `WP-02` 的記憶體策略**）；`WP-14` 更名模組與識別字。 |
| `NativeCoreWorker/internal/parent/trust_darwin.m` & `trust.h` | `WP-01` → `WP-02` → `WP-14` | `WP-01` 加純 C `xiliu_broker_verify_utun_fast`；`WP-02` 去重 `xiliu_parent_proof` 並加 `xiliu_parent_peer_matches`；`WP-14` 同步將新舊函式前綴全數更名為 `tideway_*`。 |
| `NativeCoreWorker/internal/parent/protected_installation_darwin.h` | `WP-02` → `WP-10` → `WP-14` | `WP-02` 加去重快取函式；`WP-10` 移除必填 `Resources/native-sing-box`、升格 `Helpers/NativeCoreWorker`；`WP-14` 更名路徑與 Bundle ID 為 `Tideway.app` / `local.tideway.*`。 |
| `NativeCoreWorker/internal/session/engine.go` | `WP-02` → `WP-07` → `WP-08` → `WP-09` → `WP-14` | `WP-02` 加 `FreeOSMemory()`；`WP-07` 加程序規則偵測與雙路徑切換；`WP-08` 加 FakeIP `Flush()`；`WP-09` 改單次 JSON 解析 `startLockedWithOptions`；`WP-14` 更名常數／路徑。 |
| `Package.swift` | `WP-06` → `WP-08` → `WP-11` → `WP-14` | `WP-06` 拆出 `TidewayDaemonCore` / `TidewayTUNCore`；`WP-08` 在 `XiliuCore` 加 `.linkedLibrary("sqlite3")`；`WP-11` 對**全部 Swift Target（含 `TidewayDaemonCore`、`TidewayTUNCore`）**加 Release `-Osize` 與執行檔 `-Wl,-dead_strip`；`WP-14` 將其餘 `Xiliu*` Target 與套件名統一改為 `Tideway*`。 |
| `Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift` | `WP-02` → `WP-03` → `WP-04` → `WP-10` → `WP-14` | `WP-02` 注入 `GOGC`/`GOMEMLIMIT`；`WP-03` 加 `WorkerPinCache`；`WP-04` 加 `_diagnosticsRevision`；`WP-10` 移除 `native-sing-box` 參考；`WP-14` 更名目錄與符號。 |
| `Sources/XiliuNativeTransport/NativeLocalInstallation.swift` | `WP-03` → `WP-05` → `WP-10` → `WP-14` | `WP-03` 並行單遍驗簽；`WP-05` 最佳化 `Trust.revalidate()` 相對目錄 `openat`；`WP-10` 改綁定 `coreworker`；`WP-14` 更名 `TidewayLocal` / `local.tideway.*`。 |
| `Sources/XiliuNativeTransport/NativeTUNService.swift` | `WP-03` → `WP-05` → `WP-09` → `WP-14` | `WP-03` 透傳單次 `verifiedLocalTrust`；`WP-05` 加 PF 300s 快取與 `kqueue`/`PF_ROUTE`；`WP-09` 複用 `canReuseVerifiedCheck`；`WP-14` 更名識別字。 |
| `Sources/XiliuCore/TidewayTrafficStatsStore.swift` | `WP-03` → `WP-08` → `WP-14` | `WP-03` 加 `deferDiskLoad` 與 `hydrateFromDiskIfNeeded()`；`WP-08` 疊加 `TidewayTrafficStatsPersistenceActor`（`libsqlite3` WAL）與 O(1) 總計；`WP-14` 隨目錄移至 `Sources/TidewayCore/`。 |
| `Sources/XiliuApp/TidewayConfigCoordinator.swift` | `WP-03` → `WP-04` → `WP-07` → `WP-08` → `WP-09` → `WP-14` | 依序疊加：異步載統計（WP-03）→ `TidewayTelemetryStore` 拆分與合併同步（WP-04）→ `defaultFindProcessForNewProfiles` 開關（WP-07）→ 統計快照可見性閘控與 LRU 256（WP-08）→ URLTest 滑動視窗／規則集預檢／訂閱批次更新（WP-09）→ 目錄與符號更名（WP-14）。 |
| `Sources/XiliuNativeUI/TidewayCSTModel.swift` | `WP-01` → `WP-07` → `WP-09` → `WP-14` | `WP-01` 明確支援 `mixed`/`system`/`gvisor` 切換；`WP-07` 參數化 `defaultFindProcess` 不覆寫明確 `false`；`WP-09` 批次訂閱 CST 編輯；`WP-14` 移至 `Sources/TidewayNativeUI/`。 |
| `scripts/package_local_self_use.py` | `WP-10` → `WP-12` → `WP-14` | `WP-10` 去 `native-sing-box`；`WP-12` 加 `pbzx`＋備份保留 1 份＋`postinstall` AFSC；`WP-14` 更名 `Tideway` 並於 `preinstall` 加入舊 `local.xiliu.native.tunhelper` 卸載、舊 PF anchor 清理與合併清理舊 `XiliuLocal.backup-*`。 |

---

## 2. 逐目錄全檔案改動總表（`WP-01` ~ `WP-13`）

### A. Go 核心與 C／Objective-C 橋接（`NativeCoreWorker/` & `dependencies/`）
| 檔案路徑 | 所屬 WP | 核對行段／變更類型 | 核心改動摘要 |
|---|---|---|---|
| `dependencies/sing-box/protocol/tun/inbound.go` | WP-01 | `L244-L246`, `L358-L374` [MODIFY] | Darwin 同步啟用 `EXP_SendMsgX` |
| `dependencies/sing-box/cmd/singboxcli/*` + `cmd/sing-box/main.go` | WP-10 | `L1-L11` [NEW/MODIFY] | 抽出可匯入的 `singboxcli` 套件供 `NativeCoreWorker --mode cli` 呼叫 |
| `NativeCoreWorker/cmd/NativeCoreWorker/main.go` | WP-02, WP-09, WP-10 | `L1-L73` [MODIFY] | Go GC 策略、`--mode compile-ruleset`、`--mode cli` 子命令分派 |
| `NativeCoreWorker/internal/parent/trust.h` | WP-01, WP-02 | `L1-L18` [MODIFY] | 宣告 `xiliu_broker_verify_utun_fast`、`xiliu_parent_peer_matches` |
| `NativeCoreWorker/internal/parent/trust_darwin.m` | WP-01, WP-02 | `L17`, `L121-L221` [MODIFY] | 純 C UTUN 驗證、單次 `signing(app,YES)` 與去重 `trustInstallationCached` |
| `NativeCoreWorker/internal/parent/protected_installation_darwin.h` | WP-02, WP-10 | `L63-L149` [MODIFY] | 單次元件雜湊與驗簽去重；移除 `native-sing-box`、升格 `coreworker` |
| `NativeCoreWorker/internal/parent/broker_darwin.go` | WP-01 | `L10-L40` [MODIFY] | 新增 `VerifyUTUNResourceFast` |
| `NativeCoreWorker/internal/parent/trust_darwin.go` | WP-02 | `L63-L144` [MODIFY] | `proofOwner` 以 stat + peer 快速複驗取代每次 3.8 GiB 重算 |
| `NativeCoreWorker/internal/platform/tun_owner_darwin.go` | WP-01 | `L1-L106` [MODIFY] | `sync.RWMutex` 並行借用＋30s 純 C 複驗＋`EBADF` 毒化 |
| `NativeCoreWorker/internal/ownedtun/rawfile/rawfile_darwin.go` | WP-01 | `L107-L193` [MODIFY] | 移除 25ms `kevent` 輪詢、新增 `EVFILT_USER` + `Wake()` |
| `NativeCoreWorker/internal/ownedtun/tun_darwin.go` | WP-01 | `L52-L69`, `L112-L115`, `L183-L216` [MODIFY] | 複用 `writeIovecs`、`wakeReadPoller()`、`batchReadUntil` |
| `NativeCoreWorker/internal/ownedtun/tun_darwin_gvisor.go` | WP-01 | `L48-L61`, `L123-L128`, `L148-L186` [MODIFY] | 移除 gVisor UDP 逐包 `make+copy`、啟用批次讀與複用緩衝 |
| `NativeCoreWorker/internal/platform/darwin_stream.go` | WP-01 | `L12-L182` [MODIFY] | 新增 `DarwinWakeSource` 與事件驅動 `NewEventDrivenDarwinStream` |
| `NativeCoreWorker/internal/platform/darwin_host.go` | WP-01, WP-07 | `L5-L88`, `L361-L373`, `L505-L515`, `L584+` [MODIFY] | `pfRouteWakeSource` 事件喚醒；`ownerLookupMode` 與 `uidNameCache` |
| `NativeCoreWorker/internal/platform/native_darwin.h` | WP-07 | `L35-L40` [MODIFY] | 宣告 `xp3_verify_socket_owner_cached`、`xp3_verify_pid_socket_owner` |
| `NativeCoreWorker/internal/platform/connection_owner_darwin.c` | WP-07 | `L433-L482` [MODIFY] | 路徑快取跳過與單 PID 複驗實作 |
| `NativeCoreWorker/internal/platform/native_darwin.go` | WP-07 | `L16-L31`, `L125-L188`, `L449-L576` [MODIFY] | 分級雙路徑、`pcblist_n` 快速查詢與 256 筆路徑 LRU |
| `NativeCoreWorker/internal/platform/read_backend_darwin.go` | WP-07 | `L52-L73` [MODIFY] | 接入 `h.OwnerLookupMode()` |
| `NativeCoreWorker/internal/wire/wire.go` | WP-02 | `L128-L139` [MODIFY] | `WorkerSHA256()` 改 64 KiB 串流雜湊 |
| `NativeCoreWorker/internal/session/engine.go` | WP-02, WP-07, WP-08, WP-09 | `L5-L90`, `L295-L572`, `L662-L717`, `L871+` [MODIFY] | `FreeOSMemory()`、程序規則偵測與動態升級、FakeIP `Flush()`、單次解析 `Reload()` |
| `NativeCoreWorker/internal/session/fakeip_storage.go` | WP-08 | `L21-L67`, `L163-L180`, `L395-L432` [MODIFY] | 防抖 250ms → 20s（60s 上限）＋停機／重載強制刷盤 |
| `NativeCoreWorker/internal/session/connectivity.go` | WP-09 | `L36-L45`, `L127` [MODIFY] | `ConnectivityConcurrency` 6 → 16 |

### B. Swift 基礎層、文件層與傳輸層（`Package.swift`、`Sources/XiliuCore/`、`XiliuNativeDocument/`、`XiliuNativeTransport/`、守護進程）
| 檔案路徑 | 所屬 WP | 核對行段／變更類型 | 核心改動摘要 |
|---|---|---|---|
| `Package.swift` | WP-06, WP-08, WP-11 | `L1-L33` [MODIFY] | 拆 `TidewayDaemonCore`/`TidewayTUNCore`、連 `sqlite3`、加 Release `-Osize`/`-Wl,-dead_strip` |
| `Sources/XiliuCore/ProcessExecutionObservation.swift` | WP-03 | `L162-L170` [MODIFY] | `fileDigest` 零拷貝串流雜湊 |
| `Sources/XiliuCore/NativeDurableLogbook.swift` | WP-03 | `L35-L75`, `L124-L286`, `L379-L608` [MODIFY] | 尾段 `checkpoint-v1.json` 快速驗證＋自動分段輪轉 |
| `Sources/XiliuCore/TidewayTrafficStatsStore.swift` | WP-03, WP-08 | `L1-L3`, `L431-L496`, `L949-L1909` [MODIFY] | `deferDiskLoad`、O(1) 總計、`libsqlite3` WAL 背景持久化與 v1 無損遷移 |
| `Sources/XiliuCore/ScriptNotification.swift` & `ScriptHost.swift` | WP-06 | `L1-L41` [MODIFY] | 移除 `import UserNotifications`、改用無頭預設呈現器 |
| `Sources/XiliuCore/TidewaySubscriptionImporter.swift` | WP-09 | `L68-L95`, `L269-L292`, `L382-L389` [MODIFY] | 新增 `Sendable` `TidewayParsedNodeToken` 去重覆 JSON 編解碼 |
| `Sources/XiliuCore/TidewayRuleSetConverter.swift` | WP-09 | `L33-L151` [MODIFY] | 遠端副檔名預檢與 `.srs` 預編譯（含降級 `.json`） |
| `Sources/XiliuNativeDocument/SafeFileIO.swift` | WP-08 | `L105-L152` [MODIFY] | 分級 durability 旗標與 `O_NOFOLLOW` 清理助手 |
| `Sources/XiliuNativeDocument/WorkspaceStore.swift` | WP-08 | `L66-L72`, `L143-L232`, `L327-L599`, `L712-L824` [MODIFY] | 消除 9 處多餘 staging 拷貝、~55 → ~9–11 `fsync`、歷史保留上限與 `history-floor.json` |
| `Sources/XiliuNativeDocument/Edits.swift` | WP-09 | `L30-L43`, `L175-L187`, `L408+` [MODIFY] | `NativeEdit.mutateElements` 單遍批次刪增陣列元素 |
| `Sources/XiliuNativeDocument/NativeDefaultOutputAuthorization.swift` & `NativeSubscriptionState.swift` | WP-11 | 全檔 [DELETE] | 刪除已核實零引用之舊死碼（同步清理 `NativeProductData.swift` L37/49/73-78） |
| `Sources/XiliuNativeTransport/Identity.swift` | WP-03 | `L116-L141`, `L206-L214` [MODIFY] | 單次 `SecStaticCodeCheckValidity`＋零拷貝雜湊 |
| `Sources/XiliuNativeTransport/NativeLocalInstallation.swift` | WP-03, WP-05, WP-10 | `L1-L5`, `L68-L87`, `L132-L172`, `L247-L430` [MODIFY] | 並行單遍驗簽、相對目錄 `openat` 複檢、改綁 `coreworker` |
| `Sources/XiliuNativeTransport/NativeTUNPackage.swift` | WP-03, WP-10 | `L32-L38`, `L58-L80` [MODIFY] | 透傳 `verifiedLocalTrust`；指向 `Helpers/NativeCoreWorker` |
| `Sources/XiliuNativeTransport/NativeTUNService.swift` | WP-03, WP-05, WP-09 | `L241-L365`, `L524-L713`, `L911-L970`, `L1120-L1603`, `L1780-L2132` [MODIFY] | 單次 `verify()`、300s PF 快取、`kqueue`/`PF_ROUTE`、複用 `canReuseVerifiedCheck` |
| `Sources/XiliuNativeTransport/NativeTUNNetwork.swift` | WP-05 | `L1147-L1169` [MODIFY] | `observe()` 無異動時跳過 `NativeWire.canonical` + SHA-256 `save()` |
| `Sources/XiliuNativeTransport/NativeTUNLink.swift` | WP-04, WP-05 | `L167-L169`, `L424-L436`, `L599-L702` [MODIFY] | `_diagnosticsRevision`、300s 完整重驗、心跳 10s／診斷 60s |
| `Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift` | WP-02, WP-03, WP-04, WP-10 | `L335-L348`, `L451-L566`, `L1253-L1254`, `L1413-L1466` [MODIFY] | Go GC 環境變數、`WorkerPinCache`、`_diagnosticsRevision`、去 `native-sing-box` |
| `Sources/XiliuNativeTransport/NativeWorker.swift` & `NativeCoreProcess.swift` | WP-04 | `L4-L21` / `L29`, `L129-L152` [MODIFY] | `diagnosticsRevision` 協定與追蹤 |
| `Sources/XiliuNativeTransport/NativeAPIContracts.swift`, `ClashAPIObserver.swift`, `NativeAPIHub.swift` | WP-04 | 見 WP-04 [MODIFY] | 條件式 `stdout`、`NativeAPIStreamProfile` 待機模式、`byteBudget = 8 MiB` |
| `Sources/XiliuNativeTransport/NativeTUNRPC.swift`, `Contracts.swift`, `TUNOrchestratorClient.swift`, `NativeRuntimeOwner.swift`, `Client.swift` | WP-05 | 見 WP-05 [MODIFY] | 傳遞可選 `forcePFCheck: Bool?` |
| `Sources/XiliuNativeTransport/NativeScriptAutomationDriver.swift` | WP-06 | `L1-L5`, `L305`, `L415`, `L442-L454` [MODIFY] | 移除 `import AppKit`，以 `IOKit` `IORegisterForSystemPower`（必調 `IOAllowPowerChange`）取代 |
| `Sources/XiliuNativeTransport/NativeToolOwner.swift`, `Server.swift`, `NativeSigningPolicy.swift`, `NativeCompatibleComposition.swift`, `NativeCompositionSigningLayout.swift`, `NativeWorkerProfiles.swift` | WP-03, WP-10 | 見 WP-03/WP-10 [MODIFY] | `skipCoreBinaryInspect` 選項、工具箱改走 `NativeCoreWorker --mode cli`、去 `native-sing-box` |
| `Sources/NativeTUNHelper/main.swift`, `Sources/NativeRuntimeAgent/main.swift`, `Sources/ScriptWorker/main.swift` | WP-05, WP-06 | `L1-L27` [MODIFY] | Agent 迴圈 5s、`NativeTUNHelper` 改 `import TidewayTUNCore`、`ScriptWorker` 去冗餘 `import XiliuCore` |

### C. UI 層與應用程式層（`Sources/XiliuNativeUI/` & `Sources/XiliuApp/`）
| 檔案路徑 | 所屬 WP | 核對行段／變更類型 | 核心改動摘要 |
|---|---|---|---|
| `Sources/XiliuNativeUI/TidewayCSTModel.swift` | WP-01, WP-07, WP-09 | `L388`, `L500-L502`, `L771-L1110`, `L1404-L1507`, `L2307-L2326` [MODIFY] | TUN stack 切換、`defaultFindProcess` 參數化、單遍批次訂閱 CST 編輯 |
| `Sources/XiliuNativeUI/Controller.swift` & `Validation.swift` | WP-11 | 見 WP-11 [MODIFY] | 刪除舊 19 分頁死碼（保留 `evaluateEphemeralSchema`）；同步移除 `NativeAppOverlays.swift:292` 單一呼叫 |
| `Sources/XiliuApp/TidewayTelemetryStore.swift` | WP-04 | [NEW] | macOS 13 相容 `@MainActor ObservableObject` + `nonisolated CustomReflectable` |
| `Sources/XiliuApp/NativeAppObservation.swift` | WP-04 | `L43-L419` [MODIFY] | 批次更新 `connections`、O(1) 活躍計數、相等性短路、零正則 ANSI 剝離、待機降頻 |
| `Sources/XiliuApp/TidewayConfigCoordinator.swift` | WP-03, WP-04, WP-07, WP-08, WP-09 | 全檔多區段 [MODIFY] | 異步統計載入、委託 `TidewayTelemetryStore`、`find_process` 開關、快照閘控＋LRU 256、URLTest／規則集／訂閱優化 |
| `Sources/XiliuApp/TidewayConnectionsPage.swift` & `TidewayOverviewPage.swift` | WP-04, WP-08 | 見 WP-04/WP-08 [MODIFY] | 快取過濾排序、O(1) 選取查詢、去 25 個 `GeometryReader`、隔離遙測子視圖 |
| `Sources/XiliuApp/NativeProductApplication.swift` | WP-04 | `L53-L103`, `L205-L267`, `L479-L749` [MODIFY] | 狀態列 Combine 合併去重、關窗卸載視窗內容並進出極簡待機模式 |
| `Sources/XiliuApp/NativeWorkspace.swift` | WP-03, WP-07, WP-10 | `L71`, `L94-L132`, `L180-L323` [MODIFY] | 非阻塞 `logbookStartTask`、傳遞 `defaultFindProcessForNewProfiles`、去 `native-sing-box` |
| `Sources/XiliuApp/TidewayGuardianPreferences.swift` & `TidewayTUNWatchdogCoordinator.swift` | WP-05 | 見 WP-05 [MODIFY] | 預設 60s（v2 遷移）、事件優先、`forcePFCheck: trigger != .periodic` |
| `Sources/XiliuApp/NativeAppRuntime.swift`, `NativeProductEnvironment.swift`, `NativeProductNotificationBridge.swift` | WP-05, WP-06, WP-10 | 見各 WP [MODIFY] | 透傳 `forcePFCheck`、通知橋接保留於 App 層、去 `native-sing-box` |
| `Sources/XiliuApp/TidewaySettingsSheet.swift`, `TidewayNetworkDNSPage.swift`, `TidewayConfigTextEditorSheet.swift` | WP-01, WP-07, WP-09 | 見各 WP [MODIFY] | `mixed`/`system` 說明、`find_process` 開關、O(N) 索引與非同步 `formatJSONC` |

### D. 建置、封裝、簽署、資源與測試（`scripts/`、`Resources/`、`Tests/`）
| 檔案路徑 | 所屬 WP | 變更摘要 |
|---|---|---|
| `scripts/build_patched_core.py` | WP-02, WP-10 | `NativeCoreWorker` 補 `GODEBUG`；停止獨立編譯重複 `native-sing-box` |
| `scripts/package_release_candidate.py` | WP-10, WP-11 | 去 `native-sing-box`；簽署前對 4 支 Swift 執行檔 `strip -S -x` |
| `scripts/prepare_xcode_signing_bundle.py`, `validate_signed_app.py`, `signing_policy.py`, `signing_workflow.py`, `signing_compositions.py` | WP-10 | 7 步驟 → 6 步驟；移除 `Resources/native-sing-box` 並加入負向禁存在斷言 |
| `scripts/package_local_self_use.py` & `package_local_update.py` | WP-10, WP-12 | `pkgbuild --min-os-version 13.0 --compression latest`、`preinstall` 備份保留 1 份、`postinstall` AFSC |
| `scripts/optimize_app_icon.py` [NEW] & `Resources/Branding/AppIcon.icns` | WP-11 | 1.39 MiB → ~180–250 KiB（保留全部 10 組 Retina PNG） |
| `scripts/remote_static_verify.py` [NEW] | WP-13, WP-14 | Linux ARM64 遠端總靜態自檢腳本（含 `--post-rebrand` 閘門） |
| `NativeCoreWorker/**/*_test.go` & `Tests/**/*Tests.swift` | WP-05, WP-06, WP-13 | 同步對齊既有測試斷言並補齊全套 Go/Swift 單元測試與壓測 |

---

## 3. `WP-14` 全專案品牌統一更名對照總表（`Xiliu` → `Tideway`，中文「汐流」保留）

| 類別 | 改名前（`WP-01` ~ `WP-13`） | 改名後（`WP-14` 收尾） | 備註／無損遷移保護 |
|---|---|---|---|
| GitHub 倉庫 | — | `kofttlcc/tideway`（私有） | 已於推送階段直接採用 |
| App 與安裝包 | `Xiliu.app` / `XiliuApp` / `Xiliu-local-install-*.pkg` | `Tideway.app` / `TidewayApp` / `Tideway-local-install-*.pkg` | `CFBundleDisplayName` 中文「汐流」保留；移除 `/Applications/Xiliu.app` 舊軟連結 |
| Swift 套件與目錄 | `Package(name: "Xiliu")`, `Sources/Xiliu*`, `Tests/Xiliu*` | `Package(name: "Tideway")`, `Sources/Tideway*`, `Tests/Tideway*` | `TidewayDaemonCore` / `TidewayTUNCore` 維持不變 |
| Go Module 與 C/ObjC | `local.xiliu/nativeworker`, `xiliu_*` | `local.tideway/nativeworker`, `tideway_*` | 含 `WP-01`/`WP-02` 新增之 C 函式 |
| Bundle ID / XPC / LaunchDaemon | `local.xiliu.*` | `local.tideway.*` | `preinstall` 先停用並卸載舊 `system/local.xiliu.native.tunhelper` |
| PF Anchor | `"xiliu.tun"` / `"com.apple/xiliu.tun"` | `"com.apple/tideway.tun"` | `preinstall` 同時清空舊 `"xiliu.tun"` 與 `"com.apple/xiliu.tun"` |
| 系統安裝目錄 | `/Library/Application Support/XiliuLocal` | `/Library/Application Support/TidewayLocal` | `preinstall` 搬移舊目錄並對 `XiliuLocal.backup-*` + `TidewayLocal.backup-*` 合併保留最新 1 份 |
| 使用者資料與狀態檔 | `~/Library/Application Support/XiliuNativeEditor`, `xiliu-fakeip-state.json` | `~/Library/Application Support/TidewayNativeEditor`, `tideway-fakeip-state.json` | `Sources/TidewayApp/LegacyXiliuMigration.swift` 首次啟動原子非破壞性遷移＋舊備份 AEAD 容錯相容 |
| 品牌與禁字紅線 | 零 `surge` | 零 `surge`、除顯式遷移相容層與歷史文件外零 `xiliu`/`Xiliu` | 由 `python3 scripts/remote_static_verify.py --post-rebrand` 強制把關 |
