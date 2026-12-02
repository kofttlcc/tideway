# WP-04：UI 響應式風暴消除、遙測狀態拆分與選單列待機模式

| 欄位 | 內容 |
|---|---|
| **Work Package ID** | `WP-04` |
| **所屬階段** | Phase 2 — UI 響應式效能與低功耗待機 |
| **前置依賴 (Dependencies)** | 無 |
| **下游依賴 (Downstream)** | `WP-13`（本機驗證與壓測）、`WP-14`（品牌與識別重命名） |
| **開發分支** | `feat/tideway-v21-upgrade` |
| **標準 Commit Message** | `perf(ui): eliminate reactive storms, split telemetry store, and add menu-bar standby mode (WP-04)` |
| **當前狀態** | `DONE_REMOTE` |

---

## 1. 任務目標與設計原則

本工作包針對 `XiliuApp` 主介面與 `ClashAPIObserver` / `NativeAPIHub` 觀察管線中已實證的多層高頻 CPU 與記憶體浪費，完成一次性根治：

1. **消除 `NativeAppObservation` 觀察風暴**：
   - `SubscribeConnections` 單幀內原本於迴圈逐筆寫入 `@Published connections[id] = ...`，導致 200 條連線一次推送觸發 200 次 `ObservableObject.objectWillChange` 與 200 個排隊 `Task`；改為局部暫存字典整批組裝後單次寫回，並維護 $O(1)$ 的 `activeConnectionCount`。
   - 200ms `poll()` 原本無條件重設 `stdout`、`stdoutAt`、`activeStreams`、`status`，改為嚴格等值守衛（僅在實際值變更時才寫入 `@Published`）。
   - `SubscribeLog` 逐行正規表示式（`NSRegularExpression`）清除 ANSI 色碼改為零配置 UTF-8 位元組掃描器（無 `0x1B` 時 $O(N)$ 快速直通零拷貝）。
2. **消除 XPC 每 200ms 重送 128 KiB 未變更 `diagnostics` 字串**：
   - 於 `NativeWorker` 新增單調遞增 `diagnosticsRevision: UInt64`，於 `NativeAPIRequest` / `NativeAPIReply` 攜帶 `lastDiagnosticsRevision` / `diagnosticsRevision`；`ClashAPIObserver` 僅在 revision 變化時才於 `poll` 回覆攜帶 `stdout`。
3. **拆分高頻 1Hz 遙測狀態至獨立 macOS 13 相容 `TidewayTelemetryStore`**：
   - 將 `TidewayConfigCoordinator` 內 10 個高頻 `@Published` 遙測屬性遷移至獨立的 `TidewayTelemetryStore: ObservableObject`（遵循 `.macOS(.v13)` 最低系統版本，**嚴禁使用 macOS 14+ `@Observable`**）。
   - 於 `TidewayConfigCoordinator` 保留非 `@Published` 轉發唯讀屬性，確保所有既有測試與非 View 呼叫點零破壞；`TidewayNavigationShell`、策略頁、規則頁、網路 DNS 頁、設定視窗從此完全不再隨 1Hz 流量跳動整頁重繪。
   - 合併 `syncObservationTraffic()` 觸發並移除雙重 `activeConnectionCount` 寫入及 $O(N \log N)$ 的 `obs.activeConnections.count` 呼叫。
4. **最佳化連線列表與總覽頁渲染開銷**：
   - `TidewayConnectionsPage` 以 `(connectionsRevision, isActive, filter)` 快取篩選與排序結果；`selectedConnection` 改為 $O(1)$ 字典查找；`closedConnectionsList` 直接過濾 `closedAt > 0` 不再呼叫 `activeConnections`。
   - `TidewayOverviewPage` 與 `TidewayConnectionsPage` 將多達 25+ 個 `GeometryReader` 進度條改為無幾何回饋迴圈的 `scaleEffect(x:y:anchor:)` 輕量佈局。
5. **狀態列更新去重與主視窗關閉後選單列待機模式**：
   - 合併 `NativeProductCoordinator.bindStatusItemUpdates()` 的 5 條 Combine 訂閱（移除全量 `tideway.objectWillChange`），以 `Equatable` 狀態 + `.removeDuplicates()` + 字串等值守衛保護 `button.attributedTitle`。
   - 主視窗隱藏進入待機（或由 LaunchAgent 背景啟動未開窗）時，釋放 `window.contentView`（拆除 SwiftUI `NSHostingView` 與 Metal/CoreAnimation 畫布快取），並通知 `NativeAPIHub` 進入待機串流設定檔（暫停 `SubscribeConnections`、`SubscribeLog`、`SubscribeGroups`，若狀態列網速顯示亦關閉則一併暫停 `SubscribeStatus`）；重開視窗時無縫還原。
   - 將 `NativeAPIHub.byteBudget` 從 `32 MiB` 調降至 `8 MiB`，同時維持既有超限錯誤語義與單元測試相容。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 品牌與相容性約束
- **新增檔案與型別命名**：本工作包新增型別（如 `TidewayTelemetryStore`、`TidewayConnectionsListCache`、`TidewayANSIScanner`）一律使用 `Tideway` 品牌字首，介面文案維持繁體中文「汐流」。
- **既有檔案路徑不動**：所有既有 `Xiliu*` 路徑、Target 名稱、Bundle ID 保持不變（統一於 `WP-14` 原子重命名）。**嚴禁**在任何新增程式碼或註解中出現 `surge` 字串。
- **平台與併發鐵律**：
  - 嚴格符合 Swift 6 (`swiftLanguageModes: [.v6]`)：`Sendable`、`@MainActor` 隔離正確，**嚴禁**於 Swift Cooperative Pool 使用 `DispatchSemaphore`。
  - 最低目標版本 `.macOS(.v13)`：**嚴禁**使用 `@Observable` / `@Bindable` / `Observation` 框架。
  - 所有新增或既有的大型狀態物件（含 `TidewayTelemetryStore`、`NativeAppObservation`、`TidewayConfigCoordinator`）皆須實作 `Swift.CustomReflectable`（`@MainActor` 類別須標註 `nonisolated var customMirror: Mirror { Mirror(self, children: EmptyCollection(), displayStyle: .class) }`），防止 Swift Testing 斷言失敗時透過 `Mirror` 展開導致 PTY 日誌爆炸。

### 2.2 RSI 高危不變量（必須完整保留）
1. **日誌與已關閉連線環形緩衝上限與單調序號**：
   - `SubscribeLog` 必須繼續透過 `TidewayLogPruner.appendAndPrune` 維持 `<= 4 MiB` / `3,000–4,000` 筆上限，且 `logBaseSequence` 必須於每次修剪與 reset 時嚴格單調遞增。
   - `SubscribeConnections` 必須**先呼叫 `onConnectionsUpdated?(deltaBatch)` 將累積流量結算入 `TidewayTrafficStatsStore`，之後才執行 `pruneClosedConnectionsIfNeeded()`**（軟上限 `4,000`、修剪目標 `3,000`），嚴禁在結算前裁切已關閉連線。
2. **禁止靜默吞嚥異常串流終止**：
   - `NativeAPIHub` 區分「待機模式主動暫停（`pausedByStandby`）」與「非預期串流結束 / 錯誤」：只有明確列入 `pausedByStandby` 的串流取消時不發送 `apiDisconnected`；任何非待機狀態下的 `persistentCoreStreams` 結束或連線中斷仍必須呼叫 `failed(...)`，保留 `NativeAppObservation.isRecoverableChannelDisconnect` / `isRecoverableStreamDisconnect` 區分可恢復重連（含自動退避 + 看門狗恢復）與不可重試設定錯誤（如 `grpc16`、`apiAmbiguous`）。
3. **預算超限不可靜默截斷**：
   - `NativeAPIHub.publish` 與 `NativeAppObservation.ingest` 達到 `NativeAPIHub.byteBudget` 時仍必須拋出 `NativeRuntimeFailure("resourceUnavailable", ...)` 使通道顯式失效，絕不靜默丟棄事件。

### 2.3 嚴禁更動邊界
- 本工作包**不修改** Go `NativeCoreWorker`、LaunchDaemon `NativeTUNService`、`NativeTUNNetwork`、`Package.swift` target 結構或簽署打包腳本。

---

## 3. 逐檔逐程式碼區塊改動規格

### 3.1 `Sources/XiliuNativeTransport/NativeWorker.swift`（L4–L21）

**改動目的**：於 `NativeWorker` 協定新增 `diagnosticsRevision: UInt64`，並提供預設實作避免既有測試 mock（如 `Tests/XiliuNativeTransportTests/NativeTUNSleepAndHealthTests.swift:60`）編譯失敗。

**現行程式碼（L4–L20）**：
```swift
package protocol NativeWorker: Sendable {
    var instanceID: UUID { get }
    var running: Bool { get }
    var cleanupConfirmed: Bool { get }
    var diagnostics:String {get}
    ...
}
extension NativeWorker {
    package func executionBinding()->NativeExecutionBinding {.unknown(receipt(),reason:"backend has not supplied a kernel executionVersion")}
}
```

**修改後規格**：
```swift
package protocol NativeWorker: Sendable {
    var instanceID: UUID { get }
    var running: Bool { get }
    var cleanupConfirmed: Bool { get }
    var diagnostics: String { get }
    var diagnosticsRevision: UInt64 { get }
    func receipt() -> NativeProcessReceipt
    func executionBinding() -> NativeExecutionBinding
    func stop() async -> NativeProcessReceipt
    func ownedTCPListeners() async throws -> [NativeOwnedTCPSocket]
    func verifyOwnedListener(_ listener: NativeOwnedTCPSocket) async throws
    func acceptedAPIPeer(listener: NativeOwnedTCPSocket, localHost: String, localPort: UInt16, remoteHost: String) async throws -> NativeOwnedTCPSocket
    func verifyOwnedAPIPeer(listener: NativeOwnedTCPSocket, peer: NativeOwnedTCPSocket) async throws
    func apiOwnershipProofs() async throws -> [NativeAPIConnectionProof]
}
extension NativeWorker {
    package var diagnosticsRevision: UInt64 { 0 }
    package func executionBinding() -> NativeExecutionBinding {
        .unknown(receipt(), reason: "backend has not supplied a kernel executionVersion")
    }
}
```

---

### 3.2 `Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift`（L335–L348, L503–L566）

**改動目的**：追蹤 `CoreWorkerSession` 輸出緩衝區版本號，使 `ClashAPIObserver` 在 200ms `poll` 時以 $O(1)$ 整數比對跳過 128 KiB UTF-8 解碼與 XPC 傳輸。

**具體修改**：
1. 在 `CoreWorkerSession` 儲存屬性區（L337–L346 `outputBuffer` / `firstErrorMessage` 旁）新增：
   ```swift
   private var _diagnosticsRevision: UInt64 = 1
   ```
2. 在 `outputBuffer.append(chunk)` 處（L507–L510）於鎖內累加版本：
   ```swift
   outputBuffer.append(chunk)
   if outputBuffer.count > 128 * 1024 {
       outputBuffer.removeFirst(outputBuffer.count - 128 * 1024)
   }
   _diagnosticsRevision &+= 1
   ```
3. 在 `recordFirstErrorLocked(_ message: String)`（L518–L522）寫入 `firstErrorMessage` 時同步遞增版本：
   ```swift
   private func recordFirstErrorLocked(_ message: String) {
       if firstErrorMessage == nil && !message.isEmpty {
           firstErrorMessage = message
           _diagnosticsRevision &+= 1
       }
   }
   ```
4. 在 `diagnostics` 屬性旁（L557–L565）新增：
   ```swift
   package var diagnosticsRevision: UInt64 {
       lock.withLock { _diagnosticsRevision }
   }
   ```

---

### 3.3 `Sources/XiliuNativeTransport/NativeCoreProcess.swift`（L29, L129–L152）與 `Sources/XiliuNativeTransport/NativeTUNLink.swift`（L599–L603, L668–L702）

**改動目的**：讓所有真實 `NativeWorker` 實作皆提供精確遞增的 `diagnosticsRevision`。

1. **`Sources/XiliuNativeTransport/NativeCoreProcess.swift`**：
   - 於 L29 鎖保護狀態旁新增 `private var _diagnosticsRevision: UInt64 = 1`。
   - 於 L146–L150 `text.append(chunk)` 鎖內遞增 `_diagnosticsRevision &+= 1`。
   - 於 L130 `diagnostics` 旁新增：
     ```swift
     package var diagnosticsRevision: UInt64 { lock.withLock { _diagnosticsRevision } }
     ```
2. **`Sources/XiliuNativeTransport/NativeTUNLink.swift`**（`NativeTUNWorker`）：
   - 於 L599 `private var cachedDiagnostics: String?` 旁新增 `private var _diagnosticsRevision: UInt64 = 1`。
   - 於 L670–L673（`maintenance()`）及 L689–L691（`refreshDiagnostics()`）及 L682–L684（`failure` 更新）僅當 `diag != cachedDiagnostics`（或 `failure` 改變）時遞增 `_diagnosticsRevision &+= 1`。
   - 於 L697–L701 `diagnostics` 旁新增：
     ```swift
     package var diagnosticsRevision: UInt64 { lock.withLock { _diagnosticsRevision } }
     ```

---

### 3.4 `Sources/XiliuNativeTransport/NativeAPIContracts.swift`（L25–L49）

**改動目的**：擴充向後相容的選填 Codable 欄位，支援「條件式 `diagnostics` 傳輸」與「待機串流設定檔切換」。

**修改後程式碼（L25–L49）**：
```swift
package enum NativeAPIStreamProfile: String, Codable, Sendable, Equatable {
    case full
    case statusOnly
    case paused
}

package struct NativeAPIRequest: Codable, Sendable {
    package let sessionID: UUID
    package var id = UUID(), command: String
    package var binding: NativeAPIBinding?, choice: String?, channel: UUID?, eventID: UUID?, offset: Int?
    package var method: String?, message: Data?, originalID: UUID?
    package var userConfirmedSensitive = false
    package var listenerID: String?, discoveryDigest: String?, connectionOptions: NativeAPIConnectionOptions?
    package var lastDiagnosticsRevision: UInt64? = nil
    package var streamProfile: NativeAPIStreamProfile? = nil
    package init(_ command: String, sessionID: UUID) { self.command = command; self.sessionID = sessionID }
}
package struct NativeAPIEvent: Codable, Sendable, Identifiable {
    package let id: UUID, method: String, length: Int, digest: String, at: Date, sequence: UInt64
    package var code: String?
    package var operationID: UUID?
}
package struct NativeAPIReply: Codable, Sendable {
    package var sessionID: UUID, id: UUID
    package var originalID: UUID?, currentBinding: NativeAPIBinding?, acknowledged = false, originalWorkerRetired = false
    package var binding: NativeAPIBinding?, choices: [NativeAPIChoice] = [], channel: UUID?
    package var events: [NativeAPIEvent] = [], data: Data?, nextOffset: Int?, complete = false
    package var code: String?, message: String?, stdout: String?
    package var diagnosticsRevision: UInt64? = nil
    package var specialized: NativeSpecializedReceipt?
    package var listeners: [NativeAPIListenerChoice] = [], discoveryDigest: String?, selectedListener: NativeAPIListenerChoice?
    package var activeStreams = 0, retainedBytes = 0, byteBudget = NativeAPIHub.byteBudget
    package var successful: Bool { code == nil }
}
```

---

### 3.5 `Sources/XiliuNativeTransport/ClashAPIObserver.swift`（L100–L195）

**改動目的**：
1. 在 `poll` 時僅於 `request.lastDiagnosticsRevision == nil || request.lastDiagnosticsRevision != worker.diagnosticsRevision` 才序列化並附帶 `result.stdout`，大幅降低 5Hz XPC 序列化與記憶體拷貝量。
2. 支援 `"setStreamProfile"` 指令轉發至 `NativeAPIHub.setStreamProfile(_:)`。

**修改後片段（替換 L100–L107）**：
```swift
if request.command == "discover" {
    if let tunWorker = context.worker as? NativeTUNWorker {
        await tunWorker.refreshDiagnostics()
    }
    result.stdout = context.worker?.diagnostics ?? ""
    result.diagnosticsRevision = context.worker?.diagnosticsRevision
} else if request.command == "poll" {
    let currentRev = context.worker?.diagnosticsRevision ?? 0
    result.diagnosticsRevision = currentRev
    if request.lastDiagnosticsRevision == nil || currentRev == 0 || request.lastDiagnosticsRevision != currentRev {
        result.stdout = context.worker?.diagnostics ?? ""
    } else {
        result.stdout = nil
    }
}
```

**於 `switch request.command`（L147–L195，`case "mutate":` 之後）新增分支**：
```swift
case "setStreamProfile":
    let targetProfile = request.streamProfile ?? .full
    await hub.setStreamProfile(targetProfile)
    result.activeStreams = await hub.activeStreamCount()
    result.complete = true
```

---

### 3.6 `Sources/XiliuNativeTransport/NativeAPIHub.swift`（L4–L134）

**改動目的**：
1. 將 `byteBudget` 從 `32 * 1024 * 1024` 調降至 `8 * 1024 * 1024`（8 MiB），同步更新錯誤訊息為 `"觀察佇列達 8 MiB／4096 訊息；請明確重連，沒有截斷列表"`，同時保留超限立即使通道失效、不靜默截斷資料之契約。
2. 實作 `setStreamProfile(_ profile: NativeAPIStreamProfile)`，使主視窗進入選單列待機模式時，可精確暫停高耗能串流（`SubscribeConnections`、`SubscribeLog`、`SubscribeGroups`、必要時連同 `SubscribeStatus`），並在視窗重開時即時重啟串流，**且不誤發 `apiDisconnected` 錯誤**。

**具體修改設計**：
- L5：`package static let byteBudget = 8 * 1024 * 1024`
- 新增 actor 狀態與靜態分組常數：
  ```swift
  private static let allStreamingMethods = [
      "SubscribeServiceStatus", "SubscribeLog", "SubscribeStatus",
      "SubscribeGroups", "SubscribeClashMode", "SubscribeConnections"
  ]
  private static let statusOnlyAllowedStreams: Set<String> = [
      "SubscribeServiceStatus", "SubscribeStatus", "SubscribeClashMode"
  ]
  private var streamProfile: NativeAPIStreamProfile = .full
  private var pausedByStandby: Set<String> = []
  private var streamTokens: [String: UUID] = [:]
  ```
- 將單一串流啟動抽取為輔助函式 `private func startStream(_ method: String)`：
  ```swift
  private func startStream(_ method: String) {
      guard !closed, tasks[method] == nil else { return }
      pausedByStandby.remove(method)
      let token = UUID()
      streamTokens[method] = token
      let request = ["SubscribeStatus", "SubscribeConnections"].contains(method)
          ? ProtoMessage.field(1, UInt64(1_000_000_000))
          : Data()
      tasks[method] = Task { [weak self, endpoint] in
          guard let self else { return }
          do {
              try await NativeAPIWire.run(endpoint, method: method, message: request, streaming: true) { data in
                  try await self.publish(method, data: data)
              }
              if Self.persistentCoreStreams.contains(method), !Task.isCancelled {
                  await self.failed(
                      method,
                      error: NativeRuntimeFailure("apiDisconnected", "原生即時串流已結束，觀察資料已過期"),
                      callerCancelled: Task.isCancelled,
                      token: token
                  )
              }
          } catch {
              await self.failed(method, error: error, callerCancelled: Task.isCancelled, token: token)
          }
          await self.ended(method, token: token)
      }
  }
  ```
- 新增 `setStreamProfile(_ profile: NativeAPIStreamProfile)` 與 `activeStreamCount()`：
  ```swift
  package func setStreamProfile(_ profile: NativeAPIStreamProfile) async {
      guard !closed, profile != streamProfile else { return }
      streamProfile = profile
      let desired: Set<String>
      switch profile {
      case .full:
          desired = Set(Self.allStreamingMethods)
      case .statusOnly:
          desired = Self.statusOnlyAllowedStreams
      case .paused:
          desired = ["SubscribeServiceStatus"]
      }

      // 1. 先標記並取消需暫停之串流，防止 failed() 誤判為異常斷線
      var toCancel: [Task<Void, Never>] = []
      for method in Self.allStreamingMethods where !desired.contains(method) {
          pausedByStandby.insert(method)
          streamTokens.removeValue(forKey: method)
          if let task = tasks.removeValue(forKey: method) {
              task.cancel()
              toCancel.append(task)
          }
      }
      // 丟棄已暫停串流尚未被 App 讀取之過時佇列事件，釋放記憶體
      let pausedMethods = pausedByStandby
      if !pausedMethods.isEmpty {
          events.removeAll { item in
              guard pausedMethods.contains(item.0.method), item.0.code == nil else { return false }
              bytes = max(0, bytes - (item.1.count + 512))
              return true
          }
      }
      for task in toCancel {
          await task.value
      }

      // 2. 重啟恢復所需之串流
      guard !closed else { return }
      for method in Self.allStreamingMethods where desired.contains(method) {
          startStream(method)
      }
  }

  package func activeStreamCount() async -> Int {
      tasks.count + (await specialized?.activeCount() ?? 0)
  }
  ```
- 更新 `failed(_ method: String, error: Error, callerCancelled: Bool = false, token: UUID? = nil)` 與 `ended(_ method: String, token: UUID? = nil)`：
  - 若 `pausedByStandby.contains(method)` 或 `(token != nil && streamTokens[method] != token)`，直接 `return`，**不發送**錯誤事件（確保舊 token 或主動待機取消不會汙染新狀態）。
  - 保留 `reportFailureForTesting(_:error:callerCancelled:)` 簽名不變（內部傳入 `token: nil`）。

---

### 3.7 `Sources/XiliuApp/NativeAppObservation.swift`（L43–L156, L214–L220, L245–L319, L337–L419）

**改動目的**：
1. 批次更新 `connections` 並維護 $O(1)$ `activeConnectionCount`。
2. `poll()` 等值守衛 `stdout`/`stdoutAt`/`activeStreams`/`status` 並傳送 `lastDiagnosticsRevision`。
3. 零正規表示式 UTF-8 位元組掃描清除 ANSI 色碼。
4. 支援待機串流設定檔與降頻輪詢（全速 `200ms`，待機有網速 `1000ms`，待機無網速 `2000ms` 僅維持輕量健康偵測）。

**具體修改**：
1. **屬性區（L48–L56, L101–L105）**：
   - 新增 `@Published private(set) var activeConnectionCount: Int = 0`（與 `connections` 同步維護，確保 $O(1)$ 讀取）。
   - 新增私有欄位：
     ```swift
     private var lastDiagnosticsRevision: UInt64?
     private(set) var currentStreamProfile: NativeAPIStreamProfile = .full
     ```
2. **重置路徑（`close()` L151、`invalidateValues()` L216、`ingest` 錯誤分支 L349）**：
   - 在 `connections = [:]` 同時設 `activeConnectionCount = 0`；於 `close()` 與 `open()` 重置 `lastDiagnosticsRevision = nil`。
3. **新增零配置 ANSI SGR 清除輔助函式（靜態 `nonisolated`）**：
   ```swift
   nonisolated static func stripANSISGR(_ input: String) -> String {
       let utf8 = input.utf8
       guard utf8.contains(0x1B) else { return input }
       var out: [UInt8] = []
       out.reserveCapacity(utf8.count)
       var i = utf8.startIndex
       let end = utf8.endIndex
       while i < end {
           let b = utf8[i]
           if b == 0x1B {
               let next = utf8.index(after: i)
               if next < end, utf8[next] == 0x5B { // '['
                   var scan = utf8.index(after: next)
                   while scan < end {
                       let c = utf8[scan]
                       if (c >= 0x30 && c <= 0x39) || c == 0x3B { // '0'..'9' or ';'
                           scan = utf8.index(after: scan)
                       } else {
                           break
                       }
                   }
                   if scan < end, utf8[scan] == 0x6D { // 'm'
                       i = utf8.index(after: scan)
                       continue
                   }
               }
           }
           out.append(b)
           i = utf8.index(after: i)
       }
       return String(decoding: out, as: UTF8.self)
   }
   ```
   - 替換 L379：
     ```swift
     let lines = try value.bytes(1).map {
         let p = try ProtoMessage($0)
         return "[\(p.number(1))] " + Self.stripANSISGR(p.string(2))
     }
     ```
   - 更新 L383 錯誤訊息字串以反映 `NativeAPIHub.byteBudget`（`guard rawLogBytes <= NativeAPIHub.byteBudget else { throw NativeRuntimeFailure("resourceUnavailable", "日誌顯示已達 \(NativeAPIHub.byteBudget / (1024 * 1024)) MiB；請清除日誌或重新連線，未截斷內容") }`）。
4. **批次化 `SubscribeConnections`（替換 L384–L405）**：
   ```swift
   case "SubscribeConnections":
       let isReset = value.number(2) != 0
       var nextConnections = isReset ? [:] : connections
       var nextActiveCount = isReset ? 0 : activeConnectionCount
       if isReset { connectionResetEpoch &+= 1 }
       var touchedIDs: [String] = []
       var touchedSet: Set<String> = []
       let rawItems = value.bytes(1)
       touchedIDs.reserveCapacity(rawItems.count)
       for raw in rawItems {
           let p = try ProtoMessage(raw), id = p.string(2)
           if let body = p.bytes(3).first {
               let connection = try NativeAPIConnection.read(body, at: event.at)
               let prevWasActive = nextConnections[connection.id]?.closedAt == 0
               let nowIsActive = connection.closedAt == 0
               if !prevWasActive && nowIsActive { nextActiveCount += 1 }
               else if prevWasActive && !nowIsActive { nextActiveCount = max(0, nextActiveCount - 1) }
               nextConnections[connection.id] = connection
               if touchedSet.insert(connection.id).inserted { touchedIDs.append(connection.id) }
           } else if let current = nextConnections[id] {
               let updated = current.update(up: p.number(4), down: p.number(5), closed: p.number(6), at: event.at)
               if current.closedAt == 0 && updated.closedAt != 0 {
                   nextActiveCount = max(0, nextActiveCount - 1)
               } else if current.closedAt != 0 && updated.closedAt == 0 {
                   nextActiveCount += 1
               }
               nextConnections[id] = updated
               if touchedSet.insert(id).inserted { touchedIDs.append(id) }
           }
       }
       // 必須先結算累積流量再執行 closed 修剪（保留 RSI 不變量）
       let deltaBatch = isReset ? Array(nextConnections.values) : touchedIDs.compactMap { nextConnections[$0] }
       TidewayConnectionPruner.pruneClosedIfNeeded(
           connections: &nextConnections,
           softCap: 4_000,
           targetCap: 3_000,
           isClosed: { $0.closedAt > 0 },
           sortTimestamp: { max($0.closedAt, $0.createdAt) },
           id: \.id
       )
       connections = nextConnections
       if activeConnectionCount != nextActiveCount {
           activeConnectionCount = nextActiveCount
       }
       connectionsRevision &+= 1
       onConnectionsUpdated?(deltaBatch)
       guard connections.count * 1024 <= NativeAPIHub.byteBudget else {
           throw NativeRuntimeFailure("resourceUnavailable", "連線顯示預算已滿，未截斷列表；請明確重連")
       }
   ```
   > **邊界注意**：`deltaBatch` 在 `pruneClosedIfNeeded` 之前快照產生，因此即使該批同時關閉並被修剪，所有剛關閉連線的最終流量仍 100% 傳給 `onConnectionsUpdated?(deltaBatch)` 寫入 `TidewayTrafficStatsStore`！且迴圈中不觸碰 `@Published connections`，僅在結尾**單次**賦值 `connections = nextConnections`。
5. **`poll()` 等值守衛與條件式 `diagnostics`（L278–L319）**：
   - 送出 `poll` 請求前附帶 `var pollReq = try request("poll"); pollReq.lastDiagnosticsRevision = lastDiagnosticsRevision`。
   - 收到 `result` 後：
     ```swift
     if let rev = result.diagnosticsRevision {
         lastDiagnosticsRevision = rev
     }
     if let freshStdout = result.stdout, freshStdout != stdout {
         stdout = freshStdout
         stdoutAt = Date()
     }
     if activeStreams != result.activeStreams {
         activeStreams = result.activeStreams
     }
     ```
   - L304：`let connectedStatus = "原生 API 已連接 · 各項時間與可用性見下方"; if live && status != connectedStatus { status = connectedStatus }`。
   - L255 輪詢休眠間隔依 `currentStreamProfile` 動態調整：
     ```swift
     let idleSleepMs: Int
     switch self?.currentStreamProfile ?? .full {
     case .full: idleSleepMs = 200
     case .statusOnly: idleSleepMs = 1_000
     case .paused: idleSleepMs = 2_000
     }
     try? await Task.sleep(for: .milliseconds(hasMore ? 20 : idleSleepMs))
     ```
6. **新增待機切換 API（於 `open()` 之後新增）**：
   ```swift
   func setStandbyMode(_ standby: Bool, keepStatusStream: Bool) async {
       let target: NativeAPIStreamProfile = standby ? (keepStatusStream ? .statusOnly : .paused) : .full
       currentStreamProfile = target
       guard live, let client else { return }
       let expected = epoch
       do {
           var req = try request("setStreamProfile")
           req.streamProfile = target
           let reply = try await client.observe(req)
           guard expected == epoch, reply.successful else { return }
           if activeStreams != reply.activeStreams {
               activeStreams = reply.activeStreams
           }
       } catch {
           // 通道斷線時交由既有 poll 錯誤恢復路徑處理，不重複重連
       }
   }
   ```
   - 在 `open()` 成功建立 `self.channel = channel` 後（L244 後），若 `currentStreamProfile != .full`，立即套用一次 `setStreamProfile` 使背景啟動（`launchedByAgent == true`）時也不開啟多餘串流。

---

### 3.8 新增 `Sources/XiliuApp/TidewayTelemetryStore.swift` 與改動 `Sources/XiliuApp/TidewayConfigCoordinator.swift`

**改動目的**：將 1Hz 跳動的遙測資料與低頻設定協調器徹底隔離，防止全 App View 樹每秒重繪。

#### A. 新增檔案：`Sources/XiliuApp/TidewayTelemetryStore.swift`
```swift
import Foundation
import Combine
import XiliuCore

/// High-frequency (1Hz) runtime telemetry store isolated from `TidewayConfigCoordinator`
/// so shell navigation, policy, rules, DNS, and settings views never re-render on traffic ticks.
/// Compatible with macOS 13 (`ObservableObject`, no `@Observable`).
@MainActor
final class TidewayTelemetryStore: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated var debugDescription: String {
        "TidewayTelemetryStore(\(ObjectIdentifier(self)))"
    }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    @Published private(set) var trafficHistory: [TidewayTrafficSample] = []
    @Published private(set) var currentUpSpeed: UInt64 = 0
    @Published private(set) var currentDownSpeed: UInt64 = 0
    @Published private(set) var totalUpBytes: UInt64 = 0
    @Published private(set) var totalDownBytes: UInt64 = 0
    @Published private(set) var sessionTotalUpBytes: UInt64 = 0
    @Published private(set) var sessionTotalDownBytes: UInt64 = 0
    @Published private(set) var statsSnapshot: TidewayTrafficStatsSnapshot = .empty(window: .cumulative)
    @Published private(set) var activeConnectionCount: Int = 0
    @Published private(set) var memoryBytes: UInt64 = 0

    func updateLiveRates(
        upSpeed: UInt64,
        downSpeed: UInt64,
        memoryBytes: UInt64,
        activeConnectionCount: Int,
        sampleDate: Date?,
        lastTimestamp: inout Date?
    ) {
        if self.currentUpSpeed != upSpeed { self.currentUpSpeed = upSpeed }
        if self.currentDownSpeed != downSpeed { self.currentDownSpeed = downSpeed }
        if self.memoryBytes != memoryBytes { self.memoryBytes = memoryBytes }
        if self.activeConnectionCount != activeConnectionCount { self.activeConnectionCount = activeConnectionCount }
        if let sampleDate, lastTimestamp != sampleDate {
            lastTimestamp = sampleDate
            var next = trafficHistory
            next.append(TidewayTrafficSample(timestamp: sampleDate, upBytesPerSec: upSpeed, downBytesPerSec: downSpeed))
            if next.count > 60 {
                next.removeFirst(next.count - 60)
            }
            trafficHistory = next
        }
    }

    func updateActiveConnectionCount(_ count: Int) {
        if activeConnectionCount != count {
            activeConnectionCount = count
        }
    }

    func resetLiveRates(resetConnections: Bool = false) {
        if currentUpSpeed != 0 { currentUpSpeed = 0 }
        if currentDownSpeed != 0 { currentDownSpeed = 0 }
        if memoryBytes != 0 { memoryBytes = 0 }
        if resetConnections && activeConnectionCount != 0 {
            activeConnectionCount = 0
        }
    }

    func updateStats(
        windowSnapshot: TidewayTrafficStatsSnapshot,
        sessionUp: UInt64,
        sessionDown: UInt64
    ) {
        statsSnapshot = windowSnapshot
        if totalUpBytes != windowSnapshot.totalUploadBytes { totalUpBytes = windowSnapshot.totalUploadBytes }
        if totalDownBytes != windowSnapshot.totalDownloadBytes { totalDownBytes = windowSnapshot.totalDownloadBytes }
        if sessionTotalUpBytes != sessionUp { sessionTotalUpBytes = sessionUp }
        if sessionTotalDownBytes != sessionDown { sessionTotalDownBytes = sessionDown }
    }

    func clearStats(window: TidewayTrafficTimeWindow) {
        statsSnapshot = .empty(window: window)
        if totalUpBytes != 0 { totalUpBytes = 0 }
        if totalDownBytes != 0 { totalDownBytes = 0 }
        if sessionTotalUpBytes != 0 { sessionTotalUpBytes = 0 }
        if sessionTotalDownBytes != 0 { sessionTotalDownBytes = 0 }
    }
}
```

#### B. 修改 `Sources/XiliuApp/TidewayConfigCoordinator.swift`（L380–L390, L439, L722–L741, L843–L965, L1035–L1057, L1501–L1589）
1. **替換 L380–L390 的 10 個 `@Published` 欄位**為 `let telemetry = TidewayTelemetryStore()` 與非 `@Published` 唯讀轉發屬性（確保既有單元測試如 `XiliuAppHeadlessTests.swift:1007,2217-2241` 與背景邏輯零修改即通過編譯與測試）：
   ```swift
   let telemetry = TidewayTelemetryStore()
   var trafficHistory: [TidewayTrafficSample] { telemetry.trafficHistory }
   var currentUpSpeed: UInt64 { telemetry.currentUpSpeed }
   var currentDownSpeed: UInt64 { telemetry.currentDownSpeed }
   var totalUpBytes: UInt64 { telemetry.totalUpBytes }
   var totalDownBytes: UInt64 { telemetry.totalDownBytes }
   var sessionTotalUpBytes: UInt64 { telemetry.sessionTotalUpBytes }
   var sessionTotalDownBytes: UInt64 { telemetry.sessionTotalDownBytes }
   var statsSnapshot: TidewayTrafficStatsSnapshot { telemetry.statsSnapshot }
   var activeConnectionCount: Int { telemetry.activeConnectionCount }
   var memoryBytes: UInt64 { telemetry.memoryBytes }
   ```
   （保留 `@Published private(set) var statsRecoveryWarning: String? = nil` 在 `TidewayConfigCoordinator`，因其屬於罕見一次性警示。）
2. **合併 `syncObservationTraffic()` 排程（L439, L734–L740）**：
   - 新增私有欄位 `private var pendingTrafficSyncScheduled = false`。
   - 替換 L734–L740 原本對 `observation.objectWillChange` 的無差別訂閱，改為精準訂閱相關欄位並經由 `scheduleObservationTrafficSync()` 單次合併：
     ```swift
     let obs = workspace.runtime.observation
     Publishers.Merge4(
         obs.$trafficAt.map { _ in () }.eraseToAnyPublisher(),
         obs.$connectionsRevision.map { _ in () }.eraseToAnyPublisher(),
         obs.$channel.map { _ in () }.eraseToAnyPublisher(),
         obs.$groups.map { _ in () }.eraseToAnyPublisher()
     )
     .sink { [weak self] _ in
         self?.scheduleObservationTrafficSync()
     }
     .store(in: &rootCancellables)
     ```
     ```swift
     private func scheduleObservationTrafficSync() {
         guard !pendingTrafficSyncScheduled else { return }
         pendingTrafficSyncScheduled = true
         Task { @MainActor [weak self] in
             guard let self else { return }
             self.pendingTrafficSyncScheduled = false
             self.syncObservationTraffic()
         }
     }
     ```
3. **重構 `syncObservationTraffic()`（L923–L964）**：
   - 移除原本 L925 `activeConnectionCount = obs.activeConnections.count` 的 $O(N \log N)$ 排序與後續 L952 的雙重寫入。
   - 改為單次計算最終 `resolvedActiveCount` 後一次性呼叫 `telemetry.updateLiveRates(...)`：
     ```swift
     private func syncObservationTraffic() {
         let obs = workspace.runtime.observation
         syncStatsSessionIfNeeded()
         if obs.connectionsRevision != lastIngestedConnectionsRevision {
             ingestConnectionsSynchronously(Array(obs.connections.values))
         }
         if statsNeedsRefresh {
             refreshTrafficStatsSnapshot()
         }

         let running = isEngineRunning
         guard running, obs.live else {
             telemetry.resetLiveRates(resetConnections: !running)
             return
         }
         syncLiveFallbackPinStates()

         let observedActiveCount = obs.activeConnectionCount
         if obs.trafficCurrent, let traffic = obs.traffic, traffic.number(5) != 0 {
             let upRate = traffic.number(6)
             let downRate = traffic.number(7)
             let mem = traffic.number(1)
             let reportedCount = Int(traffic.number(3))
             let resolvedCount = (reportedCount > 0 || observedActiveCount == 0) ? reportedCount : observedActiveCount
             telemetry.updateLiveRates(
                 upSpeed: upRate,
                 downSpeed: downRate,
                 memoryBytes: mem,
                 activeConnectionCount: resolvedCount,
                 sampleDate: obs.trafficAt ?? Date(),
                 lastTimestamp: &lastTrafficTimestamp
             )
         } else {
             telemetry.updateActiveConnectionCount(observedActiveCount)
         }
     }
     ```
4. **更新清零與統計刷新寫入點**：
   - `syncRuntimeMetrics()`（L855–L860）：將 `currentUpSpeed = 0 ... memoryBytes = 0` 改為 `telemetry.resetLiveRates(resetConnections: true)`；**移除無條件 `objectWillChange.send()`**，僅在 `isEngineRunning` 狀態或 `isCheckingOrApplying` 實際變化（比對前一次快取布林值）時才觸發 `objectWillChange.send()`。
   - `refreshTrafficStatsSnapshot()`（L1035–L1057）：改呼叫 `telemetry.clearStats(window: selectedStatsWindow)` 與 `telemetry.updateStats(windowSnapshot: windowSnapshot, sessionUp: sessionSnap.totalUploadBytes, sessionDown: sessionSnap.totalDownloadBytes)`。
   - L1501–L1502、L1533–L1534、L1588–L1589：統一改為 `telemetry.resetLiveRates(resetConnections: true)`。

---

### 3.9 `Sources/XiliuApp/TidewayConnectionsPage.swift`（L143–L192, L227–L286, L404–L438, L519–L580, L835–L848, L1171–L1185）

**改動目的**：
1. 隔離 1Hz 遙測頂欄為獨立子視圖，避免每秒重繪整張連線表。
2. 快取篩選與排序清單，避免同一 render pass 重複計算 2–3 次。
3. 修正 $O(N \log N)$ 的 `closedConnectionsList`、`selectedConnection`、`isStillActive` 與「斷開全部」按鈕狀態判斷。
4. 移除統計列表中的 `GeometryReader`。

**具體修改**：
1. **新增檔案內私有快取物件 `TidewayConnectionsListCache`**（放置於 `TidewayConnectionsObserverView` 旁）：
   ```swift
   @MainActor
   private final class TidewayConnectionsListCache {
       private struct Key: Equatable {
           let revision: UInt64
           let isActive: Bool
           let filter: TidewayTrafficFilterCriteria
       }
       private var activeKey: Key?
       private var activeResult: [NativeAPIConnection] = []
       private var closedKey: Key?
       private var closedResult: [NativeAPIConnection] = []

       func resolved(
           observation: NativeAppObservation,
           tideway: TidewayConfigCoordinator,
           isActive: Bool
       ) -> [NativeAPIConnection] {
           let key = Key(revision: observation.connectionsRevision, isActive: isActive, filter: tideway.connectionsFilter)
           if isActive, activeKey == key { return activeResult }
           if !isActive, closedKey == key { return closedResult }

           let source: [NativeAPIConnection] = observation.connections.values.filter { conn in
               isActive ? (conn.closedAt == 0) : (conn.closedAt > 0)
           }
           let filter = tideway.connectionsFilter
           let filtered = source.filter { conn in
               let sample = tideway.cachedTrafficSample(from: conn)
               let normalized = TidewayTrafficNormalizer.normalize(sample)
               return filter.matchesNormalized(
                   normalized,
                   extraSearchFields: [
                       conn.id,
                       conn.destination,
                       conn.source,
                       conn.outbound,
                       conn.userName ?? "",
                       conn.processID.map(String.init) ?? ""
                   ]
               )
           }
           let sorted = TidewayConnectionsPage.sortConnections(filtered, isActive: isActive, order: filter.sortOrder, tideway: tideway)
           if isActive {
               activeKey = key
               activeResult = sorted
           } else {
               closedKey = key
               closedResult = sorted
           }
           return sorted
       }
   }
   ```
   - 在 `TidewayConnectionsObserverView` 新增 `@SwiftUI.State private var listCache = TidewayConnectionsListCache()`。
   - 替換 L519–L555：`filteredActiveConnections` 與 `filteredClosedConnections` 直接呼叫 `listCache.resolved(observation: observation, tideway: tideway, isActive: true / false)`。
2. **修正 $O(1)$ 查找（L416, L573–L579, L1179）**：
   - L416：`.disabled(!observation.canMutate || observation.activeConnectionCount == 0)`
   - L573–L579：
     ```swift
     private var selectedConnection: NativeAPIConnection? {
         guard let id = selectedConnectionID else { return nil }
         return observation.connections[id]
     }
     ```
   - L1179：`let isStillActive = observation.connections[conn.id]?.closedAt == 0`
3. **拆分 1Hz 頂部遙測欄（L227–L286）**：
   - 抽取 `@MainActor private struct TidewayConnectionsTelemetryBar: View`，接收 `@ObservedObject var telemetry: TidewayTelemetryStore`、`@ObservedObject var tideway: TidewayConfigCoordinator` 與 `@Binding var showResetStatsAlert: Bool`，讀取 `telemetry.currentUpSpeed` / `telemetry.currentDownSpeed` / `telemetry.totalUpBytes` / `telemetry.totalDownBytes`。
4. **移除統計列 `GeometryReader`（替換 L835–L848）**：
   ```swift
   VStack(alignment: .leading, spacing: 2) {
       let clampedRatio = min(1.0, max(0.02, ratio))
       ZStack(alignment: .leading) {
           Capsule().fill(Color.primary.opacity(0.08))
           Capsule()
               .fill(Color.accentColor.opacity(0.8))
               .scaleEffect(x: clampedRatio, y: 1.0, anchor: .leading)
       }
       .frame(height: 5)
       .clipShape(Capsule())
       Text(String(format: "%.1f%%", sharePct))
           .font(.system(size: 10, design: .monospaced))
           .foregroundColor(.secondary)
   }
   .frame(width: 140, alignment: .leading)
   ```

---

### 3.10 `Sources/XiliuApp/TidewayOverviewPage.swift`（L19–L38, L510–L843）

**改動目的**：
1. 將 `trafficChartCard`、`statsControlsBar`（本次執行副標）、`summaryMetricsGrid`、`multiDimensionSummarySection` 抽為獨立子視圖，僅這些子視圖觀察 `@ObservedObject var telemetry: TidewayTelemetryStore`；上方控制卡片與看門狗卡片不再隨 1Hz 遙測重繪。
2. 將 `dimensionSummaryCard`（L779–L789）多達 25 個（5 維度 × 5 項目）`GeometryReader` 進度條替換為零幾何回饋的 `scaleEffect` 進度條。
3. 修正 `drillDownFromOverview`（L827）不再呼叫 $O(N \log N)$ 排序的 `obs.activeConnections`。

**具體修改**：
1. 在 `TidewayOverviewPage.body`（L28–L35）將相關區段委派給觀察 `tideway.telemetry` 的私有子視圖：
   - `TidewayOverviewTrafficChartCard(telemetry: tideway.telemetry)`（對應原 L510–L557）
   - `TidewayOverviewStatsSection(workspace: workspace, tideway: tideway, telemetry: tideway.telemetry, showResetStatsAlert: $showResetStatsAlert)`（對應原 L582–L842，包含 `statsControlsBar`、`summaryMetricsGrid`、`multiDimensionSummarySection`）
2. 替換 L779–L789 的 `GeometryReader`：
   ```swift
   let ratio = min(1.0, max(0.02, Double(entry.totalBytes) / Double(windowTotal)))
   ZStack(alignment: .leading) {
       Capsule()
           .fill(Color.primary.opacity(0.07))
       Capsule()
           .fill(dimensionColor(dimension).opacity(0.75))
           .scaleEffect(x: ratio, y: 1.0, anchor: .leading)
   }
   .frame(height: 4)
   .clipShape(Capsule())
   ```
3. 替換 L826–L832：
   ```swift
   let obs = workspace.runtime.observation
   let hasActiveMatch = obs.connections.values.contains { conn in
       conn.closedAt == 0 && filter.matches(sample: tideway.cachedTrafficSample(from: conn))
   }
   ```

---

### 3.11 `Sources/XiliuApp/NativeProductApplication.swift`（L53–L103, L205–L267, L479–L484, L589–L592, L653–L677, L741–L749）

**改動目的**：
1. 合併狀態列標題訂閱並去重，消除每次 `tideway.objectWillChange` 與未變更字串重設 `button.attributedTitle` 造成的 AppKit 版面重算。
2. 實作主視窗關閉／背景啟動時的「選單列待機模式」：釋放 `NSHostingView` 回收視窗記憶體，並暫停背景不需要的即時串流；重開主視窗時重建視圖並立即恢復全量串流。

**具體修改**：
1. **在 `NativeProductCoordinator` 新增狀態欄位（L63–L66 旁）**：
   ```swift
   private struct StatusItemTitleState: Equatable {
       let isRunning: Bool
       let showSpeed: Bool
       let upSpeed: UInt64
       let downSpeed: UInt64
       let phasePrefix: String
   }
   private var lastRenderedStatusText: String?
   private var lastRenderedStatusUsedSpeedFont: Bool?
   private var isInMenuBarStandby: Bool = false
   ```
2. **重寫 `bindStatusItemUpdates()`（替換 L205–L242）與 `updateStatusItemTitle()`（替換 L244–L267）**：
   ```swift
   private func currentStatusItemState() -> StatusItemTitleState {
       let tideway = workspace.tideway
       let phase = tideway.watchdog.phase
       let phasePrefix: String
       if phase.isDegraded {
           phasePrefix = "⚠ "
       } else if phase.isRecovering {
           phasePrefix = "↻ "
       } else {
           phasePrefix = ""
       }
       let running = tideway.isEngineRunning
       let showSpeed = running && tideway.showSpeedInMenuBar
       return StatusItemTitleState(
           isRunning: running,
           showSpeed: showSpeed,
           upSpeed: showSpeed ? tideway.telemetry.currentUpSpeed : 0,
           downSpeed: showSpeed ? tideway.telemetry.currentDownSpeed : 0,
           phasePrefix: phasePrefix
       )
   }

   private func bindStatusItemUpdates() {
       let tideway = workspace.tideway
       let telemetry = tideway.telemetry
       let runtime = workspace.runtime

       Publishers.MergeMany([
           telemetry.$currentUpSpeed.map { _ in () }.eraseToAnyPublisher(),
           telemetry.$currentDownSpeed.map { _ in () }.eraseToAnyPublisher(),
           tideway.$showSpeedInMenuBar.map { _ in () }.eraseToAnyPublisher(),
           tideway.watchdog.$phase.map { _ in () }.eraseToAnyPublisher(),
           runtime.$receipt.map { _ in () }.eraseToAnyPublisher()
       ])
       .map { [weak self] _ in
           self?.currentStatusItemState()
       }
       .removeDuplicates()
       .sink { [weak self] state in
           guard let self, let state else { return }
           self.applyStatusItemTitle(state)
       }
       .store(in: &cancellables)

       tideway.$showSpeedInMenuBar
           .dropFirst()
           .removeDuplicates()
           .sink { [weak self] showSpeed in
               guard let self, self.isInMenuBarStandby else { return }
               Task { @MainActor [weak self] in
                   guard let self, self.isInMenuBarStandby else { return }
                   await self.workspace.runtime.observation.setStandbyMode(true, keepStatusStream: showSpeed)
               }
           }
           .store(in: &cancellables)
   }

   private func updateStatusItemTitle() {
       applyStatusItemTitle(currentStatusItemState())
   }

   private func applyStatusItemTitle(_ state: StatusItemTitleState) {
       guard let button = statusItem?.button else { return }
       if state.showSpeed {
           let speedText = TidewayFormatters.compactMenuBarSpeed(up: state.upSpeed, down: state.downSpeed)
           let rendered = " " + state.phasePrefix + speedText
           guard lastRenderedStatusText != rendered || lastRenderedStatusUsedSpeedFont != true else { return }
           let attrs: [NSAttributedString.Key: Any] = [
               .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
           ]
           button.attributedTitle = NSAttributedString(string: rendered, attributes: attrs)
           lastRenderedStatusText = rendered
           lastRenderedStatusUsedSpeedFont = true
       } else {
           let rendered = state.phasePrefix + "汐流"
           guard lastRenderedStatusText != rendered || lastRenderedStatusUsedSpeedFont != false else { return }
           button.font = NSFont.menuBarFont(ofSize: 0)
           button.title = rendered
           lastRenderedStatusText = rendered
           lastRenderedStatusUsedSpeedFont = false
       }
   }
   ```
3. **新增待機切換輔助方法（置於 `openMainWindow()` 附近）**：
   ```swift
   private func attachMainWindowContentIfNeeded() {
       guard window != nil, window.contentView == nil else { return }
       let hosting = NSHostingView(rootView: NativeProductRoot(workspace: workspace))
       hosting.sizingOptions = []
       window.contentView = hosting
   }

   private func enterMenuBarStandby() {
       isInMenuBarStandby = true
       workspace.tideway.flushTrafficStats()
       window.orderOut(nil)
       window.contentView = nil
       let keepStatus = workspace.tideway.showSpeedInMenuBar
       Task { @MainActor [weak self] in
           guard let self, self.isInMenuBarStandby else { return }
           await self.workspace.runtime.observation.setStandbyMode(true, keepStatusStream: keepStatus)
       }
   }

   private func exitMenuBarStandby() {
       let wasStandby = isInMenuBarStandby
       isInMenuBarStandby = false
       attachMainWindowContentIfNeeded()
       if wasStandby {
           Task { @MainActor [weak self] in
               guard let self, !self.isInMenuBarStandby else { return }
               await self.workspace.runtime.observation.setStandbyMode(false, keepStatusStream: true)
           }
       }
   }
   ```
4. **接線至生命週期入口**：
   - `applicationDidFinishLaunching`（L85–L94）：若 `launchedByAgent == true`，延後建立 `NSHostingView` 並直接將 `isInMenuBarStandby = true`、呼叫 `workspace.runtime.observation.setStandbyMode(true, keepStatusStream: workspace.tideway.showSpeedInMenuBar)`；僅在 `!launchedByAgent` 時立即呼叫 `attachMainWindowContentIfNeeded()` 並顯示視窗。
   - `openMainWindow()`（L479–L483）：呼叫 `exitMenuBarStandby()` -> `workspace.resumeWindow()` -> `window.makeKeyAndOrderFront(nil)` -> `NSApp.activate(ignoringOtherApps: true)`。
   - `windowShouldClose(_:)`（L657–L661）：將原本 `workspace.tideway.flushTrafficStats(); sender.orderOut(nil); return false` 替換為 `enterMenuBarStandby(); return false`。
   - `applicationShouldHandleReopen(_:hasVisibleWindows:)`（L741–L749）：在 `workspace.resumeWindow()` 前先呼叫 `self.exitMenuBarStandby()`。

---

## 4. 遠端 Linux ARM64 靜態自檢指令

遠端 Linux ARM64 VPS 無 macOS 編譯器，完成本工作包所有檔案修改後，必須執行以下靜態核驗並確認全數通過（退出碼 0）：

```bash
# 1. 確認無任何 macOS 14+ @Observable 或 surge 品牌殘留
grep -rn --include='*.swift' '@Observable\|import Observation' Sources/XiliuApp Sources/XiliuNativeTransport && echo "FAIL: macOS 14+ Observation used" && exit 1 || echo "OK: macOS 13 compatible"
grep -rni --include='*.swift' 'surge' Sources/XiliuApp/TidewayTelemetryStore.swift Sources/XiliuApp/NativeAppObservation.swift Sources/XiliuApp/TidewayConfigCoordinator.swift Sources/XiliuApp/TidewayConnectionsPage.swift Sources/XiliuApp/TidewayOverviewPage.swift Sources/XiliuApp/NativeProductApplication.swift && echo "FAIL: forbidden brand string" && exit 1 || echo "OK: zero forbidden brand strings"

# 2. 確認熱路徑已消除 NSRegularExpression ANSI、GeometryReader 進度條與 O(N log N) activeConnections.count
grep -n 'regularExpression' Sources/XiliuApp/NativeAppObservation.swift && echo "FAIL: regex still in observation" && exit 1 || echo "OK: regex removed"
grep -n 'GeometryReader' Sources/XiliuApp/TidewayOverviewPage.swift Sources/XiliuApp/TidewayConnectionsPage.swift && echo "FAIL: GeometryReader still in progress bars" && exit 1 || echo "OK: GeometryReader removed"
grep -n 'activeConnections\.count\|activeConnections\.first\|activeConnections\.contains\|activeConnections\.map' Sources/XiliuApp/TidewayConfigCoordinator.swift Sources/XiliuApp/TidewayConnectionsPage.swift Sources/XiliuApp/TidewayOverviewPage.swift && echo "FAIL: O(N log N) activeConnections call remains" && exit 1 || echo "OK: O(1) activeConnectionCount/dictionary used"

# 3. 確認 CustomReflectable 在 TidewayTelemetryStore 與 NativeAppObservation 皆已正確實作
grep -n 'nonisolated var customMirror' Sources/XiliuApp/TidewayTelemetryStore.swift Sources/XiliuApp/NativeAppObservation.swift

# 4. 確認無 DispatchSemaphore 與關鍵 API 符號皆到位
grep -rn --include='*.swift' 'DispatchSemaphore' Sources/XiliuApp/TidewayTelemetryStore.swift Sources/XiliuApp/NativeAppObservation.swift Sources/XiliuNativeTransport/ClashAPIObserver.swift Sources/XiliuNativeTransport/NativeAPIHub.swift && echo "FAIL: DispatchSemaphore found" && exit 1 || echo "OK: no DispatchSemaphore"
grep -n 'diagnosticsRevision' Sources/XiliuNativeTransport/NativeWorker.swift Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift Sources/XiliuNativeTransport/NativeAPIContracts.swift Sources/XiliuNativeTransport/ClashAPIObserver.swift
grep -n 'setStandbyMode\|setStreamProfile' Sources/XiliuApp/NativeAppObservation.swift Sources/XiliuApp/NativeProductApplication.swift Sources/XiliuNativeTransport/ClashAPIObserver.swift Sources/XiliuNativeTransport/NativeAPIHub.swift
```

---

## 5. 本機 macOS 編譯與實機驗收清單

拉回本機 macOS 後，透過 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 執行以下驗證：

1. **Swift 6 嚴格編譯與既有單元測試**：
   - `swift test --filter XiliuAppTests.V2011ObservationResilienceTests`（驗證 `>48 MiB` 連續日誌、單調 `logBaseSequence`、新 `8 MiB` `byteBudget` 邊界與 `SubscribeConnections` 流量結算後修剪皆全綠）。
   - `swift test --filter XiliuAppTests.XiliuAppHeadlessTests`（驗證 `TidewayConfigCoordinator` 轉發屬性與 `TidewayTelemetryStore` 統計一致）。
   - `swift test --filter XiliuNativeTransportTests`（驗證 `diagnosticsRevision` 條件式回傳與 `NativeAPIHub.setStreamProfile` 不誤發 `apiDisconnected`）。
2. **新增單元測試覆蓋**：
   - 測試 `NativeAppObservation.stripANSISGR`（含純文字直通、多組 `\u{1B}[31;1m`、不完整 ESC 序列邊界）。
   - 測試 `SubscribeConnections` 單幀 200 筆連線僅觸發有限次 `objectWillChange`（`<= 4` 次而非 `>= 200` 次）且 `activeConnectionCount` 精確。
   - 測試 `TidewayTelemetryStore` 更新時 `TidewayConfigCoordinator.objectWillChange` 觸發次數為 `0`。
   - 測試 `NativeAPIHub.setStreamProfile(.statusOnly)` / `.paused` -> `.full` 不產生 `apiDisconnected` 錯誤且可正常恢復事件流。
3. **實機功耗與響應驗證（macOS Activity Monitor / Instruments）**：
   - 開啟主視窗停留在策略頁／規則頁時，每秒 `XiliuApp` CPU 使用率相較改前明顯下降（預期 `< 2%`）。
   - 關閉主視窗進入選單列待機模式後：`window.contentView == nil`，`XiliuApp` 記憶體下降且在關閉網速顯示時背景 CPU 接近 `0%`；重新點擊狀態列「開啟主視窗」後，連線／日誌／總覽頁在 1 秒內無縫恢復即時更新。

---

## 6. 完成交接與提交規範

1. 完成所有改動並通過第 4 節全部靜態檢查後，執行 `git status` 與 `git diff --stat` 確認**僅更動本工作包列舉之檔案**。
2. 於分支 `feat/tideway-v21-upgrade` 建立單一原子提交：
   ```bash
   git add Sources/XiliuNativeTransport/NativeWorker.swift \
           Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift \
           Sources/XiliuNativeTransport/NativeCoreProcess.swift \
           Sources/XiliuNativeTransport/NativeTUNLink.swift \
           Sources/XiliuNativeTransport/NativeAPIContracts.swift \
           Sources/XiliuNativeTransport/ClashAPIObserver.swift \
           Sources/XiliuNativeTransport/NativeAPIHub.swift \
           Sources/XiliuApp/NativeAppObservation.swift \
           Sources/XiliuApp/TidewayTelemetryStore.swift \
           Sources/XiliuApp/TidewayConfigCoordinator.swift \
           Sources/XiliuApp/TidewayConnectionsPage.swift \
           Sources/XiliuApp/TidewayOverviewPage.swift \
           Sources/XiliuApp/NativeProductApplication.swift
   git commit -m "perf(ui): eliminate reactive storms, split telemetry store, and add menu-bar standby mode (WP-04)"
   ```
3. 將本工作包狀態更新為 `READY_FOR_MAC_VERIFY` 並於交接紀錄寫明任何未涵蓋之實機驗證項目。
