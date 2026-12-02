# WP-06：背景程序徹底移除 AppKit／UserNotifications 與精簡模組拆分

| 欄位 | 內容 |
|---|---|
| **Work Package ID** | `WP-06` |
| **所屬階段** | Phase 2 — 背景程序瘦身與架構邊界淨化 |
| **前置依賴 (Dependencies)** | `WP-03`（核心生命週期清理收斂）、建議於 `WP-05` 之後執行以減少 `NativeTUN*` 檔案移動衝突 |
| **下游依賴 (Downstream)** | `WP-13`（本機編譯與連結驗證）、`WP-14`（品牌重命名） |
| **開發分支** | `feat/tideway-v21-upgrade` |
| **標準 Commit Message** | `refactor(architecture): replace AppKit sleep observer with IOKit, decouple UserNotifications, and split lean daemon targets (WP-06)` |
| **當前狀態** | `DONE_REMOTE` |

---

## 1. 任務目標與設計原則

經全庫 `import` 與連結依賴盤點，目前三個背景常駐／沙盒執行檔（`NativeTUNHelper`、`NativeRuntimeAgent`、`ScriptWorker`）存在嚴重且完全不必要的框架與程式碼膨脹：

1. **僅因 12 行休眠監聽拉入整套 AppKit 圖形堆疊**：
   - `Sources/XiliuNativeTransport/NativeScriptAutomationDriver.swift:2` 是整個背景層**唯一**的 `import AppKit`（僅供 L442–L454 `NativeScriptSleepObserver` 監聽 `NSWorkspace.willSleepNotification` / `didWakeNotification`）。
   - 由於 `NativeTUNHelper`（root LaunchDaemon）與 `NativeRuntimeAgent`（背景 XPC）皆依賴 `XiliuNativeTransport`，此單一 `import AppKit` 迫使 macOS 連結器將 `AppKit`、`Metal`、`QuartzCore`、`CoreImage`、`CoreText`、`HIToolbox`、`SkyLight` 等全套 GUI 框架載入兩個無視窗背景程序。
2. **`XiliuCore` 耦合 `UserNotifications`**：
   - `Sources/XiliuCore/ScriptNotification.swift:2` 與 `Sources/XiliuCore/ScriptHost.swift:2` 直接 `import UserNotifications`；背景 `.xpc` 與 LaunchDaemon 依法規與系統安全邊界絕不應連結或呼叫 `UNUserNotificationCenter`。
3. **`ScriptWorker` 存在冗餘 `XiliuCore` 依賴**：
   - `Sources/ScriptWorker/main.swift:4` 宣告 `import XiliuCore`，但全文 999 行**零使用**任何 `XiliuCore` 符號，卻導致每個短生命週期 JS 沙盒行程靜態連結整份 `XiliuCore`、`CurlBridge`（`libcurl`）、`ProcessIdentityBridge`（`libbsm`）與 `UserNotifications`。
4. **`NativeTUNHelper` 單一執行檔拉入大量非 TUN 程式碼**：
   - 目前 `NativeTUNHelper` 直接依賴整個 `XiliuNativeTransport` -> `XiliuCore` + `XiliuNativeDocument`（JSONC CST 編輯器、訂閱解析器、流量統計庫、`CurlBridge`/`libcurl`、`CoreWLAN`、`ScriptHost`/`ScriptSupervisor`、`ClashAPIObserver`、`NativeAPIHub` 等完全與 root TUN 無關的模組）。

本工作包將完成以下四項精準重構：
- 以純 `IOKit`（`IORegisterForSystemPower`）取代 `NativeScriptAutomationDriver.swift` 中的 `AppKit` 休眠監聽。
- 將 `UserNotifications` 從 `XiliuCore` 徹底剝離，移至 `XiliuApp/NativeProductNotificationBridge.swift`（背景 `ScriptHost` 預設採無 UI 抑制實作並透過 XPC `notificationForwarder` 轉發至主 App）。
- 移除 `ScriptWorker` 對 `XiliuCore` 的冗餘依賴。
- 於 `Package.swift` 拆分出兩個**靜態**（SwiftPM 預設靜態連結，絕不產生外部 `.dylib`）精簡背景底層模組：`TidewayDaemonCore` 與 `TidewayTUNCore`，並透過 `@_exported import` 保持 `XiliuCore` / `XiliuNativeTransport` 對上游 `XiliuApp` 與全部測試目標 100% 無縫相容。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 RSI 高危不變量（必須 100% 維持）
1. **`NativeTUNHelper` 必須維持單一自包含二進位（Single-Binary Self-Contained）**：
   - `TidewayDaemonCore` 與 `TidewayTUNCore` **只能**宣告為一般 `.target(...)`（SwiftPM 靜態連結進執行檔），**嚴禁**宣告為 `.library(type: .dynamic)` 或讓 `NativeTUNHelper` 載入任何 `@rpath/*.dylib`，以完整維護 Library Validation、Hardened Runtime、`NativeLocalInstallation` 清單結構與特權安全邊界。
2. **背景程序零 GUI／零通知／零登入 Keychain 依賴**：
   - `NativeTUNHelper`、`NativeRuntimeAgent`、`ScriptWorker` 三者皆不得連結 `AppKit`、`SwiftUI`、`Metal`、`QuartzCore`、`CoreImage`、`UserNotifications`。
   - `NativeTUNHelper` 另不得連結 `libcurl`（`CurlBridge`）或 `CoreWLAN`，亦不得包含 `XiliuNativeDocument` JSONC CST 編輯器或 `TidewayTrafficStatsStore` / `TidewaySubscriptionImporter` 符號。
3. **IOKit 電源回呼必答 `IOAllowPowerChange`**：
   - `IORegisterForSystemPower` 收到 `kIOMessageCanSystemSleep` 與 `kIOMessageSystemWillSleep` 時，**必須**於回呼中立即呼叫 `IOAllowPowerChange(rootPort, Int(bitPattern: messageArgument))`，否則 macOS 系統休眠會被阻塞 30 秒。
4. **LaunchDaemon 優先權與既有安全閘門不變**：
   - `Sources/NativeTUNHelper/main.swift` 的 `setpriority(PRIO_DARWIN_PROCESS, 0, 0)`、路徑白名單檢查、`NativeLocalServiceAdmin` 與 `NativeTUNServiceListener` 行為完全不變。
   - `NativeTUNService` 對上傳設定檔的「僅允許遠端 rule-set URL、拒絕非受控本機檔案／輸出／程式引用（`rootMaterialBridgeRequired`）」安全檢查，在移除 `XiliuNativeDocument` 依賴後必須以純 `JSONCDocument` 等價實作（`NativeTUNResourceGuard.swift`）100% 保留所有 key 與 policyID 規則。
5. **Swift 6 嚴格併發與 `.macOS(.v13)`**：
   - 所有跨執行緒 C 回呼橋接皆須符合 Swift 6 `Sendable` 檢查且無資料競爭。

---

## 3. 逐檔逐程式碼區塊改動規格

### 3.1 `Sources/XiliuNativeTransport/NativeScriptAutomationDriver.swift`（L1–L5, L305, L415, L442–L454）

**改動目的**：徹底移除 `import AppKit`，以 `IOKit` `IORegisterForSystemPower` 實作零 AppKit 系統休眠／喚醒監聽。

1. **檔案頂部（L1–L5）**：
   ```swift
   import Foundation
   import IOKit
   import IOKit.pwr_mgt
   import XiliuCore
   import XiliuNativeDocument
   ```
2. **`startIfEnabled()`（L305）與 `stopSources()`（L415）**：
   - L305（移除 `await MainActor.run`）：
     ```swift
     sleepObserver = NativeScriptSleepObserver { [weak self] asleep in
         Task { await self?.sleepChanged(asleep, lifetime: token) }
     }
     ```
   - L415（移除 `await MainActor.run`）：
     ```swift
     let observer = sleepObserver; sleepObserver = nil; observer?.stop()
     ```
3. **替換 `NativeScriptSleepObserver`（L442–L454）**：
   ```swift
   private final class NativeScriptSleepObserver: @unchecked Sendable {
       private let lock = NSLock()
       private let queue = DispatchQueue(label: "local.xiliu.tideway.script.powerobserver", qos: .utility)
       private let handler: @Sendable (Bool) -> Void
       private var rootPort: io_connect_t = 0
       private var notifyPort: IONotificationPortRef?
       private var notifier: io_object_t = 0
       private var selfBox: Unmanaged<NativeScriptSleepObserver>?
       private var live = true

       init(_ handler: @escaping @Sendable (Bool) -> Void) {
           self.handler = handler
           var port: IONotificationPortRef?
           var object: io_object_t = 0
           let retained = Unmanaged.passRetained(self)
           let conn = IORegisterForSystemPower(
               retained.toOpaque(),
               &port,
               NativeScriptSleepObserver.powerCallback,
               &object
           )
           guard conn != 0, let port else {
               retained.release()
               return
           }
           lock.withLock {
               self.rootPort = conn
               self.notifyPort = port
               self.notifier = object
               self.selfBox = retained
           }
           IONotificationPortSetDispatchQueue(port, queue)
       }

       private static let powerCallback: IOServiceInterestCallback = { refCon, _, messageType, messageArgument in
           guard let refCon else { return }
           let observer = Unmanaged<NativeScriptSleepObserver>.fromOpaque(refCon).takeUnretainedValue()
           observer.handlePowerMessage(type: messageType, argument: messageArgument)
       }

       private func handlePowerMessage(type messageType: UInt32, argument: UnsafeMutableRawPointer?) {
           // IOKit 電源常數（於 Swift 中以數值明確對應，避免巨集展開差異）
           // kIOMessageCanSystemSleep = 0xe0000270
           // kIOMessageSystemWillSleep = 0xe0000280
           // kIOMessageSystemHasPoweredOn = 0xe0000300
           let kCanSleep: UInt32 = 0xe000_0270
           let kWillSleep: UInt32 = 0xe000_0280
           let kHasPoweredOn: UInt32 = 0xe000_0300

           let (isLive, conn) = lock.withLock { (live, rootPort) }
           switch messageType {
           case kCanSleep:
               if conn != 0 {
                   IOAllowPowerChange(conn, Int(bitPattern: argument))
               }
           case kWillSleep:
               if isLive {
                   handler(true)
               }
               if conn != 0 {
                   IOAllowPowerChange(conn, Int(bitPattern: argument))
               }
           case kHasPoweredOn:
               if isLive {
                   handler(false)
               }
           default:
               break
           }
       }

       func stop() {
           let resources = lock.withLock { () -> (io_connect_t, IONotificationPortRef?, io_object_t, Unmanaged<NativeScriptSleepObserver>?) in
               live = false
               let captured = (rootPort, notifyPort, notifier, selfBox)
               rootPort = 0
               notifyPort = nil
               notifier = 0
               selfBox = nil
               return captured
           }
           if resources.0 != 0 {
               var notifierRef = resources.2
               IODeregisterForSystemPower(&notifierRef)
               IOServiceClose(resources.0)
           }
           if let port = resources.1 {
               IONotificationPortSetDispatchQueue(port, nil)
               IONotificationPortDestroy(port)
           }
           if let retained = resources.3 {
               // 等候 queue 上進行中的回呼結束後再釋放，避免與 powerCallback 競爭
               queue.async {
                   retained.release()
               }
           }
       }

       deinit {
           stop()
       }
   }
   ```

---

### 3.2 徹底將 `UserNotifications` 從 `XiliuCore` 剝離

1. **`Sources/XiliuCore/ScriptNotification.swift`（L1–L41）**：
   - **刪除** `import UserNotifications` 與 `SystemScriptNotificationPresenter`。
   - 保留純 Foundation 契約並提供無 GUI 的預設抑制實作 `DaemonSuppressedNotificationPresenter`：
     ```swift
     import Foundation

     /// Trusted host creates the identifier; scripts supply only the basic text.
     public struct ScriptNotification: Codable, Sendable, Equatable {
         public let title: String?, subtitle: String?, body: String?
         public let identifier: String
         public init(title: String?, subtitle: String?, body: String?) {
             self.title = title.map { String($0.prefix(12000)) }
             self.subtitle = subtitle.map { String($0.prefix(12000)) }
             self.body = body.map { String($0.prefix(12000)) }
             identifier = UUID().uuidString
         }
         public var eventData: [String: String] {
             ["title": title, "subtitle": subtitle, "body": body, "identifier": identifier].compactMapValues { $0 }
         }
     }

     public protocol ScriptNotificationPresenter: Sendable {
         func authorized() async -> Bool
         func present(_ notification: ScriptNotification) async throws
     }

     /// Default non-UI presenter for daemon, XPC, and headless contexts.
     /// Never touches UNUserNotificationCenter; ScriptHost automatically routes
     /// notifications through `notificationForwarder` when installed.
     public struct DaemonSuppressedNotificationPresenter: ScriptNotificationPresenter {
         public init() {}
         public func authorized() async -> Bool { false }
         public func present(_ notification: ScriptNotification) async throws {}
     }
     ```
2. **`Sources/XiliuCore/ScriptHost.swift`（L1–L36）**：
   - **刪除** L2 `import UserNotifications`。
   - 更新建構子（L26–L30）：
     ```swift
     public init(root: URL, vault: any SecretVault) throws {
         try self.init(root: root, vault: vault, notificationPresenter: DaemonSuppressedNotificationPresenter())
     }
     public init(root: URL, vault: any SecretVault, notificationPresenter: any ScriptNotificationPresenter) throws {
     ```
3. **`Sources/XiliuApp/NativeProductNotificationBridge.swift`（文末新增）**：
   - 如未來 App 主程序有本地 `ScriptHost` 需要直接呈現通知，於此檔提供 `AppScriptNotificationPresenter: ScriptNotificationPresenter`（`import XiliuCore` 並使用此檔既有的 `UserNotifications`），讓 `UNUserNotificationCenter` 嚴格限定於 `XiliuApp` target 內。
4. **同步更新 `XiliuCoreTests` 中 5 處舊名稱引用**：
   - `Tests/XiliuCoreTests/ModuleScriptTests.swift`（L1381–L1390）：將 `SystemScriptNotificationPresenter()` 改為 `DaemonSuppressedNotificationPresenter()`。
   - `Tests/XiliuCoreTests/V20StabilityAndScriptHostTests.swift`（L436、L603、L669、L700–L708）：將 `SystemScriptNotificationPresenter(isAppBundle: { false })` 改為 `DaemonSuppressedNotificationPresenter()`。

---

### 3.3 `Sources/ScriptWorker/main.swift`（L1–L5）

**改動目的**：移除從未使用的 `import XiliuCore`，使 `ScriptWorker` 徹底脫離 `XiliuCore` / `CurlBridge` / `ProcessIdentityBridge`。

**修改後（L1–L4）**：
```swift
import Foundation
import JavaScriptCore
import Darwin
```
（刪除原 L4 `import XiliuCore`。）

---

### 3.4 模組精簡拆分總表：`TidewayDaemonCore`、`TidewayTUNCore` 與 `Package.swift`

下表精確列出**每一個檔案的移動、拆分與 `import` 更新**，確保在 macOS 上一次編譯通過零缺漏。

#### A. 新建靜態目標 `Sources/TidewayDaemonCore/`（僅依賴 `ProcessIdentityBridge`）

| 檔案（位於 `Sources/TidewayDaemonCore/`） | 來源與處理方式 | `import` 需求 |
|---|---|---|
| `Contracts.swift` | 由 `Sources/XiliuCore/Contracts.swift` 完整搬移 | `Foundation`, `CryptoKit` |
| `IPNetwork.swift` | 由 `Sources/XiliuCore/IPNetwork.swift` 完整搬移 | `Foundation`, `Darwin` |
| `JSONC.swift` | 由 `Sources/XiliuCore/JSONC.swift` 完整搬移 | `Foundation` |
| `ProtectedFiles.swift` | 由 `Sources/XiliuCore/ProtectedFiles.swift` 完整搬移（將 `ProtectedDirectory` 改為 `package final class` 以便 `XiliuCore` 內既有用法續用） | `Foundation`, `Darwin`, `CryptoKit` |
| `ProcessExecutionObservation.swift` | 由 `Sources/XiliuCore/ProcessExecutionObservation.swift` 完整搬移 | `Foundation`, `Darwin`, `Security`, `CryptoKit`, `ProcessIdentityBridge` |
| `DaemonDurableFile.swift` | 從 `Sources/XiliuCore/Journal.swift` 抽離 `WorkerIdentity`（L25–L34）與 `DurableFile`（L48–L86）；原 `Journal.swift` 刪除該兩段（保留 `NetworkSettingValue`、`NetworkMutation`、`NetworkJournal`、`ExternalOperation`、`ExternalOperationLedger`） | `Foundation`, `Darwin` |
| `DaemonPreferenceEntity.swift` | 從 `Sources/XiliuCore/NetworkPreferences.swift` 抽離 `PreferenceValue`、`PreferenceField`、`PreferenceEntity`（L6–L50）；原 `NetworkPreferences.swift` 刪除該段 | `Foundation`, `CoreFoundation` |
| `DaemonPeerRequirement.swift` | 從 `Sources/XiliuCore/CoreNetworkHelpers.swift` 抽離 `PeerRequirement`（L958–L998）與 `ProductIdentity`（L1060–L1076）；原 `CoreNetworkHelpers.swift` 刪除該兩段 | `Foundation`, `Security` |

- **於 `Sources/XiliuCore/` 新增 1 行轉出檔 `Sources/XiliuCore/DaemonCoreReexport.swift`**：
  ```swift
  @_exported import TidewayDaemonCore
  ```
  - 效果：所有既有 `import XiliuCore` 的模組（`XiliuApp`、`XiliuNativeTransport`、`XiliuCoreTests`、`XiliuAppTests`、`XiliuE2ESuite`）皆自動可見全部 `TidewayDaemonCore` 公開型別，**零呼叫端破壞**。

#### B. 新建靜態目標 `Sources/TidewayTUNCore/`（僅依賴 `TidewayDaemonCore`、`ProcessIdentityBridge`、`NativeListenerBridge`、`NativeRouteBridge`）

> **關鍵檢查**：`TidewayTUNCore` **不依賴** `XiliuCore`、`XiliuNativeDocument`、`CurlBridge`、`AppKit`、`UserNotifications`、`CoreWLAN`。

| 檔案（位於 `Sources/TidewayTUNCore/`） | 來源與處理方式 | `import` 變更 |
|---|---|---|
| `DaemonWireContracts.swift` | 從 `Sources/XiliuNativeTransport/Contracts.swift` 抽離與 `XiliuNativeDocument` 無關之基礎契約：`NativeWire`（L5–L26 + L346 延伸）、`NativeRuntimeFailure`（L28–L32）、`NativeRuntimeManifest`（L34–L76）、`NativeRuntimeRevision`（L78–L88）、`NativeDirectoryPin`（L89–L94）、`NativeListenerExpectation`（L104–L107）、`NativeNodeConnectivityRequest` / `NativeNodeConnectivityResult`（L175–L250）、`NativeProcessReceipt`（L275–L301）、`NativeRuntimeCancellation`（文末）；原 `Contracts.swift` 保留依賴 `XiliuNativeDocument` 的 `NativeRuntimeAsset`、`NativeComposedConfigurationProof`、`NativeSnapshotDescriptor`、`NativeControl`、`NativeRuntimeReceipt`、`NativeDocumentXPC` | `Foundation`, `CryptoKit`（**無** `XiliuNativeDocument`） |
| `Identity.swift` | 由 `Sources/XiliuNativeTransport/Identity.swift` 搬移（L1–L221）；將原本 L222–L256 的 `NativeFiles.verifyAssets(...)` 移至 `Sources/XiliuNativeTransport/NativeSnapshotAssetVerification.swift` 作為 `extension NativeFiles` | 移除 `import XiliuNativeDocument`；`import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeExecutionBinding.swift` | 由 `XiliuNativeTransport` 完整搬移 | 無變更（或 `import TidewayDaemonCore`） |
| `NativeDevelopmentTeam.swift` | 由 `XiliuNativeTransport` 完整搬移 | 無變更 |
| `NativeSigningPolicy.swift` | 由 `XiliuNativeTransport` 完整搬移 | `import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeCompositionSigningLayout.swift` | 由 `XiliuNativeTransport` 完整搬移 | 無變更 |
| `NativeCompatibleComposition.swift` | 由 `XiliuNativeTransport` 完整搬移 | 移除未使用的 `import XiliuNativeDocument` |
| `NativeOwnedListener.swift` | 由 `XiliuNativeTransport` 完整搬移 | 保留 `NativeListenerBridge` |
| `NativeAPIConnectionProof.swift` | 由 `XiliuNativeTransport` 完整搬移 | 無變更 |
| `NativeWorker.swift` | 由 `XiliuNativeTransport` 完整搬移 | 無變更 |
| `NativeCoreArbiter.swift` | 由 `XiliuNativeTransport` 完整搬移 | 無變更 |
| `NativeCorePreparation.swift` | 由 `XiliuNativeTransport` 完整搬移 | `import XiliuCore` -> `import TidewayDaemonCore`（如有） |
| `NativeCoreProcess.swift` | 由 `XiliuNativeTransport` 完整搬移 | `import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeStartupCleanup.swift` | 搬移 L1–L30（`NativeOwnedChildCleanup`、`NativeStartupCleanup`、`NativeRuntimeStartupFailure`、`NativeWorkerStartFailure`）；將 L31–L46 `NativeWorkerStartup.official`（使用 `NativeSnapshotDescriptor`）移至 `Sources/XiliuNativeTransport/NativeWorkerStartup.swift` | `Foundation` |
| `CoreLifecycleCoordinator.swift` | 搬移 L1–L1251 與 L1411–L1530（完整 `CoreWire*`、`CoreWorkerSession`、`CoreLifecycleCoordinator`、`runWorkerCheckCLI`、`resolveWorkerPin`）；將使用 `NativeSnapshotDescriptor` 的 3 個封裝方法（L1253–L1410：`preflightCheck`、`startWorker`、`reloadWorker`）移至 `Sources/XiliuNativeTransport/CoreLifecycleDescriptorBridge.swift`（`extension CoreLifecycleCoordinator`；注意將 `CoreLifecycleCoordinator` 的 `checks` 與 `activeCancellations` 改為 `package var` 供同 package 延伸存取） | 移除未使用的 `import XiliuNativeDocument`；`import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeTUNResourceGuard.swift` | **新建檔案**：純 `JSONCDocument` 實作 `NativeTUNResourceGuard.ensureOnlyRemoteURLs(_ bytes: Data) throws`，完整等價於原 `NativeDataAssetInspection.locations`（L17–L147）＋ `NativeRuntimeResources.locations`（L13–L26）的 key／pointer／disposition 檢查，不依賴 `XiliuNativeDocument`（詳見下方 3.4.C 程式碼） | `Foundation`, `TidewayDaemonCore` |
| `NativeAgentLossRecovery.swift` | 由 `XiliuNativeTransport` 完整搬移 | 移除未使用的 `import XiliuNativeDocument`；`import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeLocalInstallation.swift` | 由 `XiliuNativeTransport` 完整搬移 | `import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeLocalDaemonExchange.swift` | 由 `XiliuNativeTransport` 完整搬移 | `import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeLocalServiceAdmin.swift` | 由 `XiliuNativeTransport` 完整搬移 | `import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeTUNAdmission.swift` | 由 `XiliuNativeTransport` 完整搬移 | 無變更 |
| `NativeTUNLink.swift` | 由 `XiliuNativeTransport` 完整搬移 | 移除未使用的 `import XiliuNativeDocument`；`import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeTUNNetwork.swift` | 由 `XiliuNativeTransport` 完整搬移 | `import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeTUNPackage.swift` | 由 `XiliuNativeTransport` 完整搬移 | `import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeTUNPlan.swift` | 由 `XiliuNativeTransport` 完整搬移 | `import XiliuCore` -> `import TidewayDaemonCore` |
| `NativeTUNRPC.swift` | 由 `XiliuNativeTransport` 完整搬移 | 無變更 |
| `NativeTUNService.swift` | 由 `XiliuNativeTransport` 完整搬移；L1290 與 L1560 的 `NativeRuntimeResources.locations(input.bytes)` 改呼叫 `try NativeTUNResourceGuard.ensureOnlyRemoteURLs(input.bytes)` | `import XiliuCore` -> `import TidewayDaemonCore` |

- **於 `Sources/XiliuNativeTransport/` 新增 1 行轉出檔 `Sources/XiliuNativeTransport/TUNCoreReexport.swift`**：
  ```swift
  @_exported import TidewayTUNCore
  ```
- **更新 `Sources/NativeTUNHelper/main.swift`（L4）**：
  ```swift
  import TidewayTUNCore
  ```
  （將 `import XiliuNativeTransport` 替換為 `import TidewayTUNCore`！）

#### C. `Sources/TidewayTUNCore/NativeTUNResourceGuard.swift` 完整實作規格
```swift
import Foundation
import TidewayDaemonCore

/// Pure JSONC resource boundary guard for the root `NativeTUNHelper` daemon.
/// Mirrors `NativeDataAssetInspection.locations` + `NativeRuntimeResources.locations`
/// without pulling in `XiliuNativeDocument`'s full CST editor target.
package enum NativeTUNResourceGuard {
    private static let fileKeys: Set<String> = [
        "path", "ca_path", "certificate_path", "key_path", "client_certificate_path", "client_key_path",
        "root_path", "database_path", "geoip_path", "geosite_path", "binary_path", "executable_path",
        "wrapper_path", "output", "cache_path", "private_key_path", "public_key_path"
    ]
    private static let directoryKeys: Set<String> = [
        "directory", "data_directory", "state_directory", "store_directory", "cache_directory",
        "root_directory", "taildrop_directory", "working_directory"
    ]

    package static func ensureOnlyRemoteURLs(_ bytes: Data) throws {
        let jsonData: Data
        do {
            jsonData = try JSONCDocument(bytes).jsonData()
        } catch {
            throw NativeRuntimeFailure("assetDiscoveryUnavailable", "原生來源尚不能結構化判讀；內容仍保留")
        }
        guard let root = try? JSONSerialization.jsonObject(with: jsonData, options: [.fragmentsAllowed]) else {
            throw NativeRuntimeFailure("assetDiscoveryUnavailable", "原生來源尚不能結構化判讀；內容仍保留")
        }

        func hasNonEmptyLocalString(_ value: Any) -> Bool {
            if let s = value as? String {
                return !s.isEmpty && s != "stdin"
            }
            if let arr = value as? [Any] {
                return arr.contains(where: hasNonEmptyLocalString)
            }
            return false
        }

        func reject() throws -> Never {
            throw NativeRuntimeFailure(
                "rootMaterialBridgeRequired",
                "原生本機材料／輸出／程式引用保留；root 不讀寫非受控 caller 路徑"
            )
        }

        func walk(_ node: Any, path: [String], parentObject: [String: Any]?) throws {
            if let dict = node as? [String: Any] {
                for (key, value) in dict {
                    let childPath = path + [key]
                    let siblingType = dict["type"] as? String

                    if childPath == ["log", "output"] && hasNonEmptyLocalString(value) { try reject() }
                    if childPath == ["experimental", "cache_file", "path"] && hasNonEmptyLocalString(value) { try reject() }
                    if (key == "ssm_cache" || key == "cache_path") && hasNonEmptyLocalString(value) { try reject() }

                    // 唯一允許通過的遠端規則集 URL
                    if childPath.count == 4, childPath[0] == "route", childPath[1] == "rule_set",
                       key == "url", siblingType == "remote" {
                        continue
                    }

                    if (key == "netns" || key == "network_namespace" || key == "pid_file") && hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    if key.contains("socket") && hasNonEmptyLocalString(value) { try reject() }
                    if siblingType == "tailscale", (key == "state_directory" || key == "taildrop_directory"), hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    if siblingType == "tor", (key == "executable_path" || key == "data_directory"), hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    if (key == "wrapper_path" || key == "wrapper_files"), childPath.contains("openconnect"), hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    if childPath.first == "certificate", (key == "data_directory" || key == "store_directory"), hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    if (directoryKeys.contains(key) || key.hasSuffix("_directory")) && hasNonEmptyLocalString(value) {
                        try reject()
                    }
                    let isHTTPTransportOrDoHPath = key == "path" && (
                        (childPath.count == 4 && childPath[0] == "dns" && childPath[1] == "servers" && ["https", "h3"].contains(siblingType ?? ""))
                        || childPath.dropLast().last == "transport"
                    )
                    if !isHTTPTransportOrDoHPath && (fileKeys.contains(key) || key.hasSuffix("_path")) && hasNonEmptyLocalString(value) {
                        try reject()
                    }

                    try walk(value, path: childPath, parentObject: dict)
                }
            } else if let arr = node as? [Any] {
                for (idx, item) in arr.enumerated() {
                    try walk(item, path: path + [String(idx)], parentObject: nil)
                }
            }
        }

        try walk(root, path: [], parentObject: nil)
    }
}
```

#### D. 修改後完整 `Package.swift`（L1–L33）
```swift
// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Xiliu", platforms: [.macOS(.v13)],
    products: [
        .library(name: "XiliuCore", targets: ["XiliuCore"]),
        .library(name: "XiliuTestSupport", targets: ["XiliuTestSupport"]),
        .executable(name: "XiliuApp", targets: ["XiliuApp"]),
        .executable(name: "NativeRuntimeAgent", targets: ["NativeRuntimeAgent"]),
        .executable(name: "NativeTUNHelper", targets: ["NativeTUNHelper"]),
        .executable(name: "ScriptWorker", targets: ["ScriptWorker"]),
    ],
    targets: [
        .target(name: "CurlBridge", publicHeadersPath: "include", linkerSettings: [.linkedLibrary("curl")]),
        .target(name: "ProcessIdentityBridge", publicHeadersPath: "include", linkerSettings: [.linkedLibrary("bsm")]),
        .target(name: "NativeListenerBridge", publicHeadersPath: "include"),
        .target(name: "NativeRouteBridge", publicHeadersPath: "include"),
        .target(name: "TidewayDaemonCore", dependencies: ["ProcessIdentityBridge"]),
        .target(name: "XiliuCore", dependencies: ["TidewayDaemonCore", "CurlBridge", "ProcessIdentityBridge"]),
        .target(name: "XiliuNativeDocument"),
        .target(
            name: "TidewayTUNCore",
            dependencies: ["TidewayDaemonCore", "ProcessIdentityBridge", "NativeListenerBridge", "NativeRouteBridge"],
            linkerSettings: [.linkedFramework("SystemConfiguration"), .linkedFramework("CoreFoundation")]
        ),
        .target(
            name: "XiliuNativeTransport",
            dependencies: ["TidewayTUNCore", "XiliuCore", "XiliuNativeDocument", "NativeListenerBridge", "NativeRouteBridge"],
            linkerSettings: [.linkedFramework("SystemConfiguration"), .linkedFramework("CoreFoundation"), .linkedFramework("IOKit")]
        ),
        .executableTarget(name: "NativeRuntimeAgent", dependencies: ["XiliuNativeTransport"]),
        .executableTarget(name: "NativeTUNHelper", dependencies: ["TidewayTUNCore"]),
        .target(name: "XiliuNativeValidation", dependencies: ["XiliuNativeDocument"]),
        .target(name: "XiliuNativeUI", dependencies: ["XiliuNativeDocument", "XiliuNativeValidation"]),
        .executableTarget(name: "XiliuApp", dependencies: ["XiliuCore", "XiliuNativeUI", "XiliuNativeDocument", "XiliuNativeTransport"]),
        .executableTarget(
            name: "ScriptWorker",
            dependencies: [],
            linkerSettings: [.linkedFramework("JavaScriptCore")]
        ),
        .target(name: "XiliuTestSupport", path: "Tests/XiliuTestSupport"),
        .testTarget(name: "XiliuNativeDocumentTests", dependencies: ["XiliuNativeDocument"]),
        .testTarget(name: "XiliuNativeValidationTests", dependencies: ["XiliuNativeValidation", "XiliuNativeDocument"]),
        .testTarget(name: "XiliuCoreTests", dependencies: ["XiliuCore", "TidewayDaemonCore", "XiliuTestSupport"]),
        .testTarget(name: "XiliuNativeUITests", dependencies: ["XiliuNativeUI", "XiliuNativeDocument", "XiliuNativeValidation", "XiliuTestSupport"]),
        .testTarget(
            name: "XiliuNativeTransportTests",
            dependencies: ["XiliuNativeTransport", "TidewayTUNCore", "TidewayDaemonCore", "XiliuCore", "XiliuNativeDocument", "ProcessIdentityBridge", "NativeRouteBridge", "NativeListenerBridge", "XiliuTestSupport"]
        ),
        .testTarget(
            name: "XiliuAppTests",
            dependencies: ["XiliuApp", "XiliuCore", "TidewayDaemonCore", "TidewayTUNCore", "XiliuNativeUI", "XiliuNativeDocument", "XiliuNativeTransport", "XiliuTestSupport"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
```

---

## 4. 遠端 Linux ARM64 靜態自檢指令

```bash
# 1. 確認全部背景模組與執行檔 ZERO AppKit / SwiftUI / UserNotifications / Metal / QuartzCore / CoreImage
grep -rn --include='*.swift' '^import ' \
  Sources/TidewayDaemonCore Sources/TidewayTUNCore Sources/XiliuCore \
  Sources/XiliuNativeTransport Sources/NativeTUNHelper Sources/NativeRuntimeAgent Sources/ScriptWorker \
  | grep -E 'AppKit|SwiftUI|UserNotifications|Cocoa|Metal|QuartzCore|CoreImage|WebKit' \
  && echo "FAIL: UI/Notification framework leaked into daemon layer" && exit 1 \
  || echo "OK: zero UI/Notification imports in daemon targets"

# 2. 確認 TidewayDaemonCore 與 TidewayTUNCore 零反向依賴 XiliuCore / XiliuNativeDocument / CurlBridge / CoreWLAN
grep -rn --include='*.swift' '^import ' Sources/TidewayDaemonCore Sources/TidewayTUNCore Sources/NativeTUNHelper \
  | grep -E 'XiliuCore|XiliuNativeDocument|XiliuNativeTransport|CurlBridge|CoreWLAN' \
  && echo "FAIL: heavy dependency leaked into TUN daemon" && exit 1 \
  || echo "OK: TidewayDaemonCore & TidewayTUNCore dependency boundary clean"

# 3. 確認 ScriptWorker 不再匯入 XiliuCore
grep -n 'XiliuCore' Sources/ScriptWorker/main.swift && echo "FAIL: ScriptWorker still imports XiliuCore" && exit 1 || echo "OK: ScriptWorker standalone"

# 4. 確認 NativeScriptSleepObserver 已改用 IOKit 且有 IOAllowPowerChange
grep -n 'IORegisterForSystemPower\|IOAllowPowerChange\|IODeregisterForSystemPower' Sources/XiliuNativeTransport/NativeScriptAutomationDriver.swift

# 5. 確認 Package.swift 無 .dynamic library 宣告且目標數與依賴正確
grep -n 'type: \.dynamic' Package.swift && echo "FAIL: dynamic library forbidden for NativeTUNHelper" && exit 1 || echo "OK: static targets only"
grep -n 'TidewayDaemonCore\|TidewayTUNCore' Package.swift

# 6. 確認無重複定義檔名（搬移後原路徑已清除）
for f in Contracts.swift IPNetwork.swift JSONC.swift ProtectedFiles.swift ProcessExecutionObservation.swift; do
  [ -f "Sources/XiliuCore/$f" ] && echo "FAIL: duplicate $f in XiliuCore" && exit 1
done
for f in NativeTUNService.swift NativeTUNNetwork.swift NativeTUNLink.swift NativeLocalInstallation.swift NativeLocalServiceAdmin.swift CoreLifecycleCoordinator.swift Identity.swift; do
  [ -f "Sources/XiliuNativeTransport/$f" ] && echo "FAIL: duplicate $f in XiliuNativeTransport" && exit 1
done
echo "OK: no duplicate moved files"

# 7. 確認新增檔案零 surge 字樣
grep -rni 'surge' Sources/TidewayDaemonCore Sources/TidewayTUNCore/NativeTUNResourceGuard.swift Sources/XiliuNativeTransport/NativeScriptAutomationDriver.swift Sources/XiliuCore/ScriptNotification.swift && echo "FAIL: forbidden brand" && exit 1 || echo "OK: clean brand"
```

---

## 5. 本機 macOS 編譯與實機驗收清單

拉回本機 macOS 後，透過 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 執行以下驗證：

1. **全工作區 Swift 6 編譯與全量測試**：
   - `swift build`（確認 `XiliuApp`、`NativeRuntimeAgent`、`NativeTUNHelper`、`ScriptWorker` 一次編譯全過，零隱式符號缺漏）。
   - `swift test --filter XiliuCoreTests`（確認 `DaemonSuppressedNotificationPresenter` 與 `ScriptHost` 通知轉發全部通過）。
   - `swift test --filter XiliuNativeTransportTests`（確認 `NativeTUNResourceGuard` 與所有 TUN／核心／腳本測試全部通過）。
   - `swift test --filter XiliuAppTests`（確認 `XiliuApp` 與 `AppScriptNotificationPresenter` 全過）。
2. **二進位動態連結與單檔自包含查核（`otool -L` / `nm`）**：
   ```bash
   for bin in NativeTUNHelper NativeRuntimeAgent ScriptWorker; do
     echo "== otool -L $bin =="
     otool -L ".build/debug/$bin"
     otool -L ".build/debug/$bin" | grep -E 'AppKit|Metal|QuartzCore|CoreImage|UserNotifications|HIToolbox|SkyLight|@rpath' && echo "FAIL: forbidden dylib in $bin" && exit 1
   done
   otool -L ".build/debug/NativeTUNHelper" | grep -E 'libcurl|CoreWLAN' && echo "FAIL: curl/CoreWLAN in NativeTUNHelper" && exit 1
   nm -gU ".build/debug/NativeTUNHelper" | grep -E 'NativeDocumentParser|TidewayTrafficStatsStore|TidewaySubscriptionImporter|ScriptHost' && echo "FAIL: non-TUN symbols in NativeTUNHelper" && exit 1
   echo "PASS: all 3 daemons verified clean & self-contained"
   ```
3. **實機常駐記憶體（RSS）與休眠喚醒驗證**：
   - `NativeTUNHelper`、`NativeRuntimeAgent` 與 `ScriptWorker` 皆無 `AppKit` / `CoreImage` / `Metal` 記憶體映射；`NativeTUNHelper` RSS 預期明顯下降。
   - 觸發一次 macOS 休眠與喚醒：確認 `NativeScriptSleepObserver` 收到 `kIOMessageSystemWillSleep` 並立即呼叫 `IOAllowPowerChange`（休眠無 30s 延遲），喚醒後收到 `kIOMessageSystemHasPoweredOn` 並正常觸發腳本自動化喚醒流程。
4. **重新封裝、本機簽署與 `validate_signed_app.py` 唯讀核驗**：
   - 依專案永久工作流完成完整 App 封裝、Apple Development 簽署與 `validate_signed_app.py` 核驗，確認 `NativeTUNHelper` 仍為單一簽署二進位且所有 CDHash／entitlements 檢查通過。

---

## 6. 完成交接與提交規範

1. 完成所有檔案移動、拆分、修改並通過第 4 節全部靜態檢查。
2. 於分支 `feat/tideway-v21-upgrade` 建立單一原子提交（使用 `git add -A` 前先以 `git status` 人工覆核僅含本工作包檔案移動與修改）：
   ```bash
   git status --short
   git add Package.swift \
           Sources/TidewayDaemonCore \
           Sources/TidewayTUNCore \
           Sources/XiliuCore \
           Sources/XiliuNativeTransport \
           Sources/NativeTUNHelper/main.swift \
           Sources/ScriptWorker/main.swift \
           Sources/XiliuApp/NativeProductNotificationBridge.swift \
           Tests/XiliuCoreTests/ModuleScriptTests.swift \
           Tests/XiliuCoreTests/V20StabilityAndScriptHostTests.swift
   git commit -m "refactor(architecture): replace AppKit sleep observer with IOKit, decouple UserNotifications, and split lean daemon targets (WP-06)"
   ```
3. 將本工作包狀態更新為 `READY_FOR_MAC_VERIFY`，準備由本機 macOS 進行編譯、連結查核與完整實機回歸驗收。
