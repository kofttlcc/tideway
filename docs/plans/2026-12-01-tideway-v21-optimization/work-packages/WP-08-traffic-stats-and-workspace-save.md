# WP-08：流量統計離主執行緒持久化、工作區保存寫入收斂與 FakeIP 防暴寫

| 欄位 | 內容 |
| :--- | :--- |
| **WP ID** | `WP-08` |
| **所屬階段（Phase）** | Phase 2 — 磁碟 I/O、主執行緒卡頓與儲存膨脹治理 |
| **前置依賴（Dependencies）** | `WP-04` |
| **下游依賴（Downstream）** | `WP-14` |
| **工作分支（Branch）** | `feat/tideway-v21-upgrade` |
| **標準提交訊息（Commit Message）** | `perf(storage): offload traffic stats to sqlite wal, compact workspace save, debounce fakeip` |
| **目前狀態（Status）** | `DONE_REMOTE` |

---

## 1. 任務目標與設計原則

### 1.1 問題根因與量測熱點
1. **流量統計主執行緒重計算與 1.1 MiB 同步落盤**：
   - `TidewayConfigCoordinator.refreshTrafficStatsSnapshot()`（`L1035–L1057`）在每次連線資料更新時，無論使用者目前是否在「概覽」或「即時連線 → 流量統計」頁籤，都會在 `@MainActor` 上連續執行兩次全量 `store.snapshot(...)`（一次為 `selectedStatsWindow`，一次為 `.session` 僅為了讀兩個整數 `sessionTotalUpBytes` / `sessionTotalDownBytes`！）。
   - `TidewayTrafficStatsStore.ingest(...)` 在自動落盤門檻到期時，直接在呼叫端（`@MainActor`）同步序列化約 `1.1 MiB` 完整 JSON 並 `fsync`，造成 UI 明顯掉幀。
   - `TidewayConfigCoordinator.processIdentityCache`（`L440, L1066–L1074`）以 `4096` 筆為上限，滿載時直接 `removeAll()` 造成快取懸崖與記憶體浪費。
2. **工作區單次保存寫入 25+ 檔案與 ~55 次 `fsync`，且 `documents/` 無上限膨脹至 21+ MiB**：
   - `SafeFileIO.swift`（`L106–L126`）每一次 `writeNew` 皆重複執行 `checkAttached()`（整段路徑逐層 `openat`）+ `fsync(file)` + `fsync(dir)` + 重新 `read()` 校驗（內含第二次 `checkAttached()`）。
   - `WorkspaceStore.swift`（`L343–L543`）即使在完全無外部衝突的正常保存路徑下，仍在 `operations/<opID>/` 寫入 18 個重複快照檔（含 `base.*`、`local.*`、`external.*`）且從未清理過期 `operations/`、`revisions/`、`sync-proofs/` 與置換後殘留的 `*.swap.*` 檔案。
3. **FakeIP 狀態檔每 250ms 全量重寫 `fsync`**：
   - `NativeCoreWorker/internal/session/fakeip_storage.go`（`L25`）將 `fakeIPPersistDebounce` 設為 `250 * time.Millisecond`。瀏覽網頁時每秒可觸發高達 4 次全量（最多 65,536 筆）JSON 序列化 + `tmp.Sync()` + `os.Rename`，造成嚴重的 SSD 寫入放大與鎖競爭。

### 1.2 核心最佳化設計
1. **流量統計引擎三層減負**：
   - **O(1) 總量查詢**：新增 `quickTotals(window:at:)` 直接讀取桶頭累加器，徹底消除為取得 `sessionTotalUpBytes` / `sessionTotalDownBytes` 而呼叫 `store.snapshot(window: .session)` 的全量排序與聚合。
   - **頁面可見性閘門（Visibility Gating）與 1s 節流**：僅當 `selectedTab == .overview || (selectedTab == .connections && connectionsSubTab == .stats)` 時才重建完整五維度 `statsSnapshot`；其餘頁籤僅更新 O(1) 頂部總量，切回統計頁籤時立即補刷新。
   - **背景 Actor + macOS 系統 `libsqlite3` WAL 增量持久化（相容 v1 JSON 無痛遷移）**：
     - 保留完整記憶體累加器（毫秒級查詢 + 零改動五維度守恆演算法），將磁碟持久層升級為 macOS 內建 `libsqlite3`（`PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;`），透過專屬 `actor TidewayTrafficStatsPersistenceActor` 移出 `@MainActor`，每次自動刷寫僅 `UPSERT` 異動的髒 tuple、metadata 與 watermark（寫入量由 1.1 MiB 驟降至數 KB）。
     - 啟動時自動偵測既有 `tideway-traffic-stats-v1.json`，完整匯入 SQLite WAL 後將舊檔安全更名為 `.migrated`；若舊檔或 DB 損毀，完整保留既有隔離（quarantine）與 `lastRecoveryWarning` 契約。
   - **`processIdentityCache` 收斂為 256 筆真 LRU 快取**（`TidewayBoundedLRUCache`）。
2. **工作區保存批次提交與自動留存修剪**：
   - `SafeFileIO.swift` 支援 `writeNew(..., syncFile:syncDirectory:verifyReadback:skipAttachCheck:)` 與階段式屏障同步，直接在已開啟 FD 上以 `fstat` 計算 `NativeFileGuard`（消除多餘回讀與重複路徑遍歷）。
   - `WorkspaceStore.swift` 在乾淨保存路徑下略過重複寫入 `operations/<opID>/{local,base,external}.*`（衝突時由 `persistConflict` 直接從記憶體與既定 revision 寫出），將單次保存由 **25+ 檔案 / ~55 次 `fsync`** 壓縮至 **~10 檔案 / ~9–11 次 `fsync`**，並**100% 保留** `current-ready.json`、`work-confirmed.json`、`sync-proofs/<revID>/<opID>.json` 與所有 `NativeStoreCut` 測試掛鉤。
   - 新增自動留存修剪（`maxRetainedOperations = 16`、`maxRetainedRevisions = 20`），清理已完成的舊 `operations/`、過期 `*.swap.*`、孤兒 revision 與超額歷史版本；針對超額歷史版本寫入防竄改 `history-floor.json` 錨點並於 `verifyHistory` 驗證，兼顧防竄改完整性與硬碟空間上限。
3. **FakeIP 防抖升級與關機／重載顯式刷盤**：
   - `fakeIPPersistDebounce` 由 `250ms` 調升為 `20s`，並增加 `fakeIPMaxPersistDelay = 60s`（避免持續瀏覽時 debounce 永遠被重置），同時確保 `Close()`、`Stop()` 與 `Reload()` 前顯式 `Flush()`。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 前置條件
- 已完成 `WP-04`（連線觀察資料流與重繪管線已整理完畢）。
- 本工作包須確保 `Package.swift` 中 `XiliuCore` 正確連結系統 `sqlite3`（macOS 13+ 內建 `/usr/lib/libsqlite3.tbd`，不引入任何第三方套件）。

### 2.2 安全與一致性不變量（MUST NOT VIOLATE）
1. **五維度精確守恆與 `UInt64.max` 飽和加法**：`TidewayTrafficStatsStore.snapshot(...)` 的 `isConserved`、`policyChain` 隔離、`l7Protocol` 不洩漏、reset rebase 防復活、`0o700/0o755` 目錄權限檢查、損毀檔案隔離等全部 15+ 項既有單測契約（`TidewayTrafficStatsStoreTests.swift`）必須 100% 通過。
2. **工作區當機安全與防竄改**：
   - `WorkspaceStore.save()` 必須維持 `NativeStoreCut` 全部 9 個切點順序與語義。
   - `operations/<opID>/current-ready.json`、`operations/<opID>/work-confirmed.json`、`sync-proofs/<revID>/<opID>.json` 的檔名、目錄結構與 JSON Schema 不可變更（`NativeDocumentTests.swift` `L237–L335` 直接測試跨重開機 `st_dev` 偏移與竄改偵測）。
   - `StoreDirectory.checkAttached()` 必須於取得鎖、建立目錄與執行 `exchange` 關鍵屏障前維持執行，絕不跟隨符號連結（`O_NOFOLLOW`）。
   - 自動留存修剪絕不可刪除當前 head revision、當前 `commonBaseID`、或任何保留 revision 仍透過 `sourceRevisionID` 參照的共享來源 revision。
3. **Swift 6 並發與 macOS 13 相容**：
   - 不可在 `@MainActor` 或 Swift 協作執行緒池上呼叫 `DispatchSemaphore.wait()`；SQLite 背景寫入須在專屬 `actor` 內執行。
   - 不得使用 macOS 14+ API（如 `@Observable`）。
4. **品牌與潔淨度**：新增型別統一以 `Tideway` 前綴命名，嚴禁競品字串，既有 `Xiliu*` 檔名不動。

### 2.3 嚴禁更動範圍
- 不可修改 `WorkspaceStore.swift` 的 `NativeSaveReceipt`、`NativeStoreView`、`NativeStoreBasis` 公開結構欄位。
- 不可刪除 `TidewayTrafficStatsStore` 既有同步公開方法簽名（`init`、`ingest`、`flush`、`reset`、`snapshot`、`startNewSession`）。

---

## 3. 逐檔逐程式碼區塊改動規格

### 3.1 `Package.swift`
- **目標行段**：`L15`
- **改動說明**：為 `XiliuCore` 明確宣告系統 `sqlite3` 連結，確保 `import SQLite3` 在所有 SwiftPM 工具鏈與簽署建置下穩定連結。

**改動後程式碼（替換 `L15`）**：
```swift
              .target(name: "XiliuCore", dependencies: ["CurlBridge", "ProcessIdentityBridge"],
                linkerSettings: [.linkedLibrary("sqlite3")]),
```

---

### 3.2 `Sources/XiliuCore/TidewayTrafficStatsStore.swift`
- **目標行段**：`L1–L3`（imports）、`L431–L496`（新增 `TidewayTrafficTotals`）、`L949–L1909`（`TidewayTrafficStatsStore` 實作）
- **改動說明**：
  1. 檔案頂部（`L1–L3`）加入 `import SQLite3`。
  2. 新增 `public struct TidewayTrafficTotals: Equatable, Sendable`：
     ```swift
     public struct TidewayTrafficTotals: Equatable, Sendable {
         public let uploadBytes: UInt64
         public let downloadBytes: UInt64
         public let connectionCount: Int

         public var totalBytes: UInt64 {
             let (sum, overflow) = uploadBytes.addingReportingOverflow(downloadBytes)
             return overflow ? UInt64.max : sum
         }

         public init(uploadBytes: UInt64, downloadBytes: UInt64, connectionCount: Int) {
             self.uploadBytes = uploadBytes
             self.downloadBytes = downloadBytes
             self.connectionCount = connectionCount
         }

         public static let zero = TidewayTrafficTotals(uploadBytes: 0, downloadBytes: 0, connectionCount: 0)
     }
     ```
  3. 在 `TidewayTrafficStatsStore` 新增 O(1) 總量查詢方法：
     ```swift
     public func sessionTotals() -> TidewayTrafficTotals {
         lock.lock()
         defer { lock.unlock() }
         return TidewayTrafficTotals(
             uploadBytes: sessionBucket.uploadBytes,
             downloadBytes: sessionBucket.downloadBytes,
             connectionCount: sessionBucket.connectionCount
         )
     }

     public func quickTotals(window: TidewayTrafficTimeWindow, at now: Date = Date()) -> TidewayTrafficTotals {
         lock.lock()
         defer { lock.unlock() }
         switch window {
         case .session:
             return TidewayTrafficTotals(
                 uploadBytes: sessionBucket.uploadBytes,
                 downloadBytes: sessionBucket.downloadBytes,
                 connectionCount: sessionBucket.connectionCount
             )
         case .today:
             let key = dayKeyString(for: now)
             guard let bucket = dailyBuckets[key] else { return .zero }
             return TidewayTrafficTotals(
                 uploadBytes: bucket.uploadBytes,
                 downloadBytes: bucket.downloadBytes,
                 connectionCount: bucket.connectionCount
             )
         case .thisMonth:
             return monthTotalsLocked(monthKeyString(for: now))
         case .lastMonth:
             let lastMonthDate = calendar.date(byAdding: .month, value: -1, to: startOfMonth(for: now)) ?? now
             return monthTotalsLocked(monthKeyString(for: lastMonthDate))
         case .cumulative:
             return TidewayTrafficTotals(
                 uploadBytes: allTimeBucket.uploadBytes,
                 downloadBytes: allTimeBucket.downloadBytes,
                 connectionCount: allTimeBucket.connectionCount
             )
         }
     }

     private func monthTotalsLocked(_ monthPrefix: String) -> TidewayTrafficTotals {
         var up: UInt64 = 0
         var down: UInt64 = 0
         var conns = 0
         if let archived = archivedMonthlyBuckets[monthPrefix] {
             up = Self.saturatingAdd(up, archived.uploadBytes)
             down = Self.saturatingAdd(down, archived.downloadBytes)
             conns += archived.connectionCount
         }
         let dayPrefix = monthPrefix + "-"
         for (dayKey, bucket) in dailyBuckets where dayKey.hasPrefix(dayPrefix) {
             up = Self.saturatingAdd(up, bucket.uploadBytes)
             down = Self.saturatingAdd(down, bucket.downloadBytes)
             conns += bucket.connectionCount
         }
         return TidewayTrafficTotals(uploadBytes: up, downloadBytes: down, connectionCount: conns)
     }
     ```
  4. 實作 SQLite3 WAL 持久化引擎與背景 `actor TidewayTrafficStatsPersistenceActor`：
     - 資料庫路徑：`sqliteURL` 由 `persistenceURL` 衍生（預設 `dataRoot/tideway-traffic-stats-v2.sqlite`；自訂 `fileName` 則為 `<stem>.sqlite`）。
     - 資料表結構（於開啟時自動 `CREATE TABLE IF NOT EXISTS` 並設定 `PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA busy_timeout = 5000;`）：
       - `store_meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)`：儲存 `schema_version = '2'`、`updated_at`（ISO8601）。
       - `bucket_headers(scope TEXT NOT NULL, period_key TEXT NOT NULL, upload_u64 TEXT NOT NULL, download_u64 TEXT NOT NULL, connection_count INTEGER NOT NULL, PRIMARY KEY(scope, period_key))`：注意 `UInt64` 以十進位字串或雙位元儲存，**防止 SQLite 有號 `INT64` 在 `UInt64.max` 測試（`TidewayTrafficStatsStoreTests.swift:1018`）溢位！**
       - `bucket_tuples(scope TEXT NOT NULL, period_key TEXT NOT NULL, tuple_hash TEXT NOT NULL, tuple_json BLOB NOT NULL, upload_u64 TEXT NOT NULL, download_u64 TEXT NOT NULL, connection_count INTEGER NOT NULL, PRIMARY KEY(scope, period_key, tuple_hash))`：預聚合每日／已歸檔月／累計桶明細。
       - `dimension_meta(kind TEXT NOT NULL, dim_key TEXT NOT NULL, payload_json BLOB NOT NULL, PRIMARY KEY(kind, dim_key))`：`kind IN ('process', 'policy', 'protocol')`。
       - `watermarks(seen_key TEXT PRIMARY KEY, payload_json BLOB NOT NULL, is_closed INTEGER NOT NULL, last_touched REAL NOT NULL)`：保留與原 `boundedWatermarksForPersistence()` 完全一致的上限（open 4,000 + closed 512）。
     - 增量髒集追蹤：在 `TidewayTrafficStatsStore` 新增 `private struct PersistenceBatch: Sendable`（包含 `isFullRewrite: Bool`、`updatedAt: Date`、髒 bucket headers、髒 tuple 列表、髒 metadata、受限 watermarks、已歸檔需移除之過期 `dayKey` 集合），以及 `private let persistenceActor: TidewayTrafficStatsPersistenceActor`：
       ```swift
       private actor TidewayTrafficStatsPersistenceActor {
           private let dbURL: URL
           private let dataRoot: URL
           private var db: OpaquePointer?

           init(dataRoot: URL, dbURL: URL) {
               self.dataRoot = dataRoot
               self.dbURL = dbURL
           }

           deinit {
               if let db { sqlite3_close_v2(db) }
           }

           func commit(_ batch: TidewayTrafficStatsStore.PersistenceBatch) throws {
               try TidewayTrafficStatsStore.ensurePrivateDirectory(dataRoot)
               try openIfNeeded()
               try TidewayTrafficStatsSQLiteBridge.applyBatch(batch, db: db!)
           }

           private func openIfNeeded() throws {
               if db != nil { return }
               db = try TidewayTrafficStatsSQLiteBridge.openDatabase(at: dbURL)
           }
       }
       ```
     - **v1 JSON 無痛遷移與損毀隔離**：
       - 在 `loadFromDisk(at now: Date)`（`L1586–L1615`）：
         1. 若 `sqliteURL` 存在：先以 `TidewayTrafficStatsSQLiteBridge.loadAll(from: sqliteURL)` 載入並跑 `PRAGMA quick_check`；若損毀則將 `.sqlite`、`-wal`、`-shm` 一併移至 `.corrupt-<ms>` 隔離並設定 `_lastRecoveryWarning`。
         2. 若 `persistenceURL`（`tideway-traffic-stats-v1.json`）存在且（`sqliteURL` 不存在，或 v1 JSON 內容尚未遷移）：執行既有 `JSONDecoder` 解碼（損毀則依既有 `quarantineCorruptFile(at: now)` 隔離並設定 `_lastRecoveryWarning`），將資料載入記憶體後立即透過 `TidewayTrafficStatsSQLiteBridge.writeFullSnapshot(...)` 寫入 `sqliteURL`，並嘗試將已遷移的 v1 JSON 更名為 `tideway-traffic-stats-v1.json.migrated`。
         3. 若兩者皆不存在：初始化空白狀態。
     - **非阻塞背景自動刷寫 vs 顯式同步刷寫**：
       - 修改 `ingest(...)`（`L1320–L1322`）：
         - 當 `flushImmediately == true`：保持同步提交（透過 `TidewayTrafficStatsSQLiteBridge` 直接在當前執行緒完成毫秒級增量 WAL 交易，確保既有同步單元測試立即落盤可重讀）。
         - 當 `flushImmediately == false && isDirty && shouldAutoFlush(at: now)`：**絕不在呼叫端（`@MainActor`）同步寫檔！** 僅在 `lock` 內擷取 `let batch = takePersistenceBatchLocked(at: now)`，釋放 `lock` 後以 `Task.detached(priority: .utility)` 呼叫 `await persistenceActor.commit(batch)`（失敗時重新標記 `isDirty = true; needsFullRewrite = true` 供下次重試）。
       - 新增 `public func flushAsync(at now: Date = Date()) async throws` 供 `TidewayConfigCoordinator` 離主執行緒刷盤使用；保留 `public func flush(at now: Date = Date()) throws` 供同步呼叫端與 App 退出收尾使用。

**關鍵細節警示**：
- 務必使用 `sqlite3_bind_text(..., -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))`（即 `SQLITE_TRANSIENT`）綁定所有 Swift `String` 與 `Data` 欄位，避免懸空指標造成記憶體損毀！
- 所有 `UInt64` 欄位在 SQLite 一律以十進位字串儲存（`String(uploadBytes)` / `UInt64(str) ?? 0`），確保 `UInt64.max` 飽和測試（`18446744073709551615`）零精度損失。
- `reset(...)` 設 `needsFullRewrite = true`，清空 SQLite 全部資料表並寫入新的 rebase watermarks。

---

### 3.3 `Sources/XiliuApp/TidewayConfigCoordinator.swift` 與 `Sources/XiliuApp/TidewayConnectionsPage.swift`
- **目標行段**：
  - `TidewayConfigCoordinator.swift`：`L357–L373`（`selectedTab` / `connectionsSubTab`）、`L439–L441`（快取屬性）、`L880–L940`（`syncStatsSessionIfNeeded` / `ingestConnectionsSynchronously` / `syncObservationTraffic`）、`L995–L1076`（`refreshTrafficStatsSnapshot` / `cachedProcessIdentity`）
  - `TidewayConnectionsPage.swift`：`L696–L698`（`currentStatsSnapshot`）
- **改動說明**：
  1. 新增 256 筆真 LRU 快取型別 `TidewayBoundedLRUCache<Key: Hashable, Value>`（內部使用雙向鏈結陣列索引或 `order: [Key]` + `dict: [Key: Value]`，256 筆下操作為常數級且零引用循環），取代 `TidewayConfigCoordinator.swift` `L440` 的無界 4096 字典：
     ```swift
     private struct TidewayBoundedLRUCache<Key: Hashable, Value> {
         private final class Node {
             let key: Key
             var value: Value
             var prev: Node?
             var next: Node?
             init(key: Key, value: Value) {
                 self.key = key
                 self.value = value
             }
         }

         let capacity: Int
         private var map: [Key: Node] = [:]
         private var head: Node?
         private var tail: Node?

         init(capacity: Int) {
             self.capacity = max(1, capacity)
             self.map.reserveCapacity(self.capacity)
         }

         mutating func value(forKey key: Key) -> Value? {
             guard let node = map[key] else { return nil }
             moveToFront(node)
             return node.value
         }

         mutating func setValue(_ value: Value, forKey key: Key) {
             if let existing = map[key] {
                 existing.value = value
                 moveToFront(existing)
                 return
             }
             let node = Node(key: key, value: value)
             map[key] = node
             insertAtFront(node)
             if map.count > capacity, let lru = tail {
                 removeNode(lru)
                 map.removeValue(forKey: lru.key)
             }
         }

         private mutating func insertAtFront(_ node: Node) {
             node.prev = nil
             node.next = head
             head?.prev = node
             head = node
             if tail == nil { tail = node }
         }

         private mutating func moveToFront(_ node: Node) {
             guard head !== node else { return }
             removeNode(node)
             insertAtFront(node)
         }

         private mutating func removeNode(_ node: Node) {
             node.prev?.next = node.next
             node.next?.prev = node.prev
             if head === node { head = node.next }
             if tail === node { tail = node.prev }
             node.prev = nil
             node.next = nil
         }
     }
     ```
     在 `TidewayConfigCoordinator` 改為 `private var processIdentityCache = TidewayBoundedLRUCache<ProcessIdentityCacheKey, NativeProcessIdentity>(capacity: 256)`，並於 `cachedProcessIdentity(for:)`（`L1059–L1075`）直接存取。
  2. 新增可見性判斷與節流狀態：
     ```swift
     private var lastFullStatsSnapshotAt: ContinuousClock.Instant? = nil
     private static let fullStatsSnapshotMinInterval: Duration = .seconds(1)

     private var isStatsBreakdownVisible: Bool {
         selectedTab == .overview || (selectedTab == .connections && connectionsSubTab == .stats)
     }
     ```
  3. 在 `selectedTab` `didSet`（`L357–L368`）與 `connectionsSubTab` `didSet`（`L369`）中，當進入 `isStatsBreakdownVisible == true` 且 `statsNeedsRefresh == true` 時立即呼叫 `refreshTrafficStatsSnapshot(forceFullBreakdown: true)`。
  4. 重構 `refreshTrafficStatsSnapshot(forceFullBreakdown: Bool = false)`（`L1035–L1057`）：
     ```swift
     private func refreshTrafficStatsSnapshot(forceFullBreakdown: Bool = false) {
         guard let store = trafficStatsStore else {
             statsNeedsRefresh = false
             statsSnapshot = .empty(window: selectedStatsWindow)
             totalUpBytes = 0
             totalDownBytes = 0
             sessionTotalUpBytes = 0
             sessionTotalDownBytes = 0
             return
         }

         // 1. O(1) 頂部與本次執行總量更新（無 tuple 遍歷、無排序）
         let sessionTotals = store.sessionTotals()
         if sessionTotalUpBytes != sessionTotals.uploadBytes {
             sessionTotalUpBytes = sessionTotals.uploadBytes
         }
         if sessionTotalDownBytes != sessionTotals.downloadBytes {
             sessionTotalDownBytes = sessionTotals.downloadBytes
         }
         let windowTotals = store.quickTotals(window: selectedStatsWindow)
         if totalUpBytes != windowTotals.uploadBytes {
             totalUpBytes = windowTotals.uploadBytes
         }
         if totalDownBytes != windowTotals.downloadBytes {
             totalDownBytes = windowTotals.downloadBytes
         }

         if statsRecoveryWarning == nil, let warning = store.lastRecoveryWarning {
             statsRecoveryWarning = warning
         }

         // 2. 五維度明細快照僅於統計畫面可見時計算，且串流期間至少間隔 1 秒
         guard forceFullBreakdown || isStatsBreakdownVisible else {
             statsNeedsRefresh = true
             return
         }
         let nowInstant = ContinuousClock.now
         if !forceFullBreakdown,
            let lastAt = lastFullStatsSnapshotAt,
            lastAt.duration(to: nowInstant) < Self.fullStatsSnapshotMinInterval {
             statsNeedsRefresh = true
             return
         }

         statsNeedsRefresh = false
         lastFullStatsSnapshotAt = nowInstant
         statsSnapshot = store.snapshot(window: selectedStatsWindow)
     }
     ```
     - 在 `setStatsWindow(_:)`（`L998`）、`resetTrafficStats()`（`L1015`）與 `shouldStartNewSession`（`L883`）呼叫 `refreshTrafficStatsSnapshot(forceFullBreakdown: true)`。
     - 在 `ingestConnectionsSynchronously`（`L916`）與 `syncObservationTraffic`（`L932`）呼叫 `refreshTrafficStatsSnapshot(forceFullBreakdown: false)`。
     - 在 `flushTrafficStats()`（`L1022–L1029`）保留同步 `try store.flush()` 供 App 終止與測試，並新增 `flushTrafficStatsInBackground()`（於 `wasRunning && !running` 時以 `Task` 呼叫 `try? await store.flushAsync()`，不阻塞主執行緒）。
  5. 在 `TidewayConnectionsPage.swift` `L696–L698`：
     ```swift
     private var currentStatsSnapshot: TidewayTrafficStatsSnapshot {
         if tideway.connectionsFilter.isEmpty && tideway.statsSnapshot.window == tideway.selectedStatsWindow {
             return tideway.statsSnapshot
         }
         return tideway.statsSnapshot(for: tideway.selectedStatsWindow, filter: tideway.connectionsFilter)
     }
     ```
     避免在無篩選條件時於 SwiftUI `body` 重複執行一次 `store.snapshot(...)`！

---

### 3.4 `Sources/XiliuNativeDocument/SafeFileIO.swift`
- **目標行段**：`L105–L152`
- **改動說明**：
  1. 擴充 `writeNew` 支援階段式批次寫入參數（預設維持原行為，100% 向下相容）：
     - `syncFile: Bool = true`
     - `syncDirectory: Bool = true`
     - `verifyReadback: Bool = true`
     - `skipAttachCheck: Bool = false`
     - 當 `verifyReadback == false` 時，直接在已開啟且已完成 `fchmod` 的檔案描述子 `d` 上呼叫 `fstat(d, &st)`，搭配記憶體內 `NativeDigest.hash(data).hex` 構造 `NativeFileGuard`，徹底省去重開、重讀與重複 `checkAttached()` 路徑遍歷。
  2. 新增安全清理輔助方法 `removeIfPresent(_ name:)` 與 `removeSubdirectoryRecursive(_ name:)`（皆以 `openat(..., O_NOFOLLOW | O_DIRECTORY)` + `unlinkat` 實作，只刪除一般檔案與空子目錄，絕不跟隨符號連結，遇 `0o400` 唯讀檔先 `fchmodat` 還原可刪權限再 `unlinkat`）。

**改動後程式碼（替換 `L105–L132`）**：
```swift
    @discardableResult
    func writeNew(
        _ name: String,
        data: Data,
        immutable: Bool = true,
        syncFile: Bool = true,
        syncDirectory: Bool = true,
        verifyReadback: Bool = true,
        skipAttachCheck: Bool = false,
        cancellation: NativeCancellation? = nil
    ) throws -> NativeFileGuard {
        try component(name)
        if !skipAttachCheck { try checkAttached() }
        try storeCheckpoint(cancellation)
        let d = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard d >= 0 else { throw NativeStoreFailure.io("create \(name)", errno) }
        defer { close(d) }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                try storeCheckpoint(cancellation)
                let n = Darwin.write(d, bytes.baseAddress!.advanced(by: offset), min(65536, bytes.count - offset))
                if n < 0 { if errno == EINTR { continue }; throw NativeStoreFailure.io("write \(name)", errno) }
                guard n > 0 else { throw NativeStoreFailure.io("zero write", EIO) }
                offset += n
            }
        }
        if immutable, fchmod(d, 0o400) != 0 { throw NativeStoreFailure.io("chmod \(name)", errno) }
        if syncFile {
            guard fsync(d) == 0 else { throw NativeStoreFailure.io("fsync \(name)", errno) }
        }
        if syncDirectory {
            try sync()
        }
        if verifyReadback {
            guard let captured = try read(name), captured.data == data else { throw NativeStoreFailure.changedFile(name) }
            return captured.guardValue
        }
        var st = stat()
        guard fstat(d, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size == Int64(data.count) else {
            throw NativeStoreFailure.io("fstat \(name)", errno)
        }
        return NativeFileGuard(identity: .init(st), digest: NativeDigest.hash(data).hex)
    }

    func sync() throws { guard fsync(fd) == 0 else { throw NativeStoreFailure.io("fsync directory", errno) } }

    func removeIfPresent(_ name: String) throws {
        try component(name); try checkAttached()
        var st = stat()
        if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return }
            throw NativeStoreFailure.io("stat \(name)", errno)
        }
        guard st.st_mode & S_IFMT == S_IFREG else { return }
        _ = fchmodat(fd, name, 0o600, AT_SYMLINK_NOFOLLOW)
        if unlinkat(fd, name, 0) != 0, errno != ENOENT {
            throw NativeStoreFailure.io("unlink \(name)", errno)
        }
    }

    func removeSubdirectoryRecursive(_ name: String) throws {
        try component(name); try checkAttached()
        let childFD = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard childFD >= 0 else {
            if errno == ENOENT { return }
            throw NativeStoreFailure.io("open prune dir \(name)", errno)
        }
        let child = try StoreDirectory(fd: childFD, path: path + "/" + name)
        for entry in try child.names() {
            var st = stat()
            if fstatat(child.fd, entry, &st, AT_SYMLINK_NOFOLLOW) != 0 {
                if errno == ENOENT { continue }
                throw NativeStoreFailure.io("stat \(entry)", errno)
            }
            if st.st_mode & S_IFMT == S_IFDIR {
                try child.removeSubdirectoryRecursive(entry)
            } else {
                _ = fchmodat(child.fd, entry, 0o600, AT_SYMLINK_NOFOLLOW)
                if unlinkat(child.fd, entry, 0) != 0, errno != ENOENT {
                    throw NativeStoreFailure.io("unlink \(entry)", errno)
                }
            }
        }
        if unlinkat(fd, name, AT_REMOVEDIR) != 0, errno != ENOENT {
            throw NativeStoreFailure.io("rmdir \(name)", errno)
        }
    }
```

---

### 3.5 `Sources/XiliuNativeDocument/WorkspaceStore.swift`
- **目標行段**：`L66–L72`（`NativeStorePolicy`）、`L143–L155`（新增 `StoreHistoryFloor`）、`L182–L232`（`history` / `portableDocument`）、`L327–L599`（`save` / `finish` / `finishUnchanged` / `publishSyncProof` / `syncWork`）、`L712–L724`（`verifyHistory`）、`L809–L824`（`ensure`）
- **改動說明**：
  1. 在 `NativeStorePolicy`（`L66–L72`）新增留存上限欄位（帶預設值，完全向下相容）：
     ```swift
     package struct NativeStorePolicy: Sendable {
         package let maximumSourceBytes: Int?
         package let maximumOperationBytes: Int?
         package let maxRetainedOperations: Int
         package let maxRetainedRevisions: Int
         package init(
             maximumSourceBytes: Int? = nil,
             maximumOperationBytes: Int? = nil,
             maxRetainedOperations: Int = 16,
             maxRetainedRevisions: Int = 20
         ) {
             self.maximumSourceBytes = maximumSourceBytes
             self.maximumOperationBytes = maximumOperationBytes
             self.maxRetainedOperations = max(2, maxRetainedOperations)
             self.maxRetainedRevisions = max(5, maxRetainedRevisions)
         }
     }
     ```
  2. 新增防竄改歷史修剪錨點結構 `StoreHistoryFloor`（檔案位於 `root/history-floor.json`）：
     ```swift
     struct StoreHistoryFloor: Codable, Equatable {
         let format: Int
         let documentID: UUID
         let floorRevisionID: UUID
         let floorRevision: UInt64
         let floorCommitDigest: String
     }
     ```
  3. **壓縮正常保存檔案數與 `fsync` 次數（由 ~55 次降至 ~9–11 次）**：
     - 更新 `ensure(_ directory:, _ name:, _ bytes:, _ cancellation:, syncFile: Bool = false, syncDirectory: Bool = false)`：內部呼叫 `directory.writeNew(name, data: bytes, syncFile: syncFile, syncDirectory: syncDirectory, verifyReadback: false, skipAttachCheck: true, cancellation: cancellation)`。
     - **Phase 1（`save` `L343–L383`）**：
       - `op/request.json` 與 `op/work-basis.json` 使用 `syncFile: false, syncDirectory: false, verifyReadback: false` 寫入。
       - **乾淨快速路徑（無外部編輯衝突）不寫入 9 個冗餘副本**（`local.config.jsonc`、`local.metadata.json`、`local.assets.json`、`base.config.jsonc`、`base.metadata.json`、`base.assets.json`、`base.current.json`、`external.config.jsonc`、`external.metadata.json`、`external.assets.json`）。僅當 `before.work?.bytes != before.committed?.source.bytes`（發生真實外部變更需要三路合併時）才寫入這組三路快照備份，同時 `persistConflict`（`L745–L756`）原本即已具備 `?? view.commonBase / request.source / view.work` 完整回退邏輯。
     - **Phase 2（`save` `L430–L449`）**：
       - `dir/config.jsonc`、`dir/metadata.json`、`dir/asset.*.bin`、`dir/commit.json` 皆以 `syncFile: true, syncDirectory: false, verifyReadback: false` 寫入，最後僅執行一次 `try dir.sync()` + 一次 `try revisions.sync()`。
       - `op/revision-ready.json` 以 `syncFile: true, syncDirectory: true, verifyReadback: false` 寫入（一次屏障把整個 Phase 1+2 的 `op/` 檔案與目錄一起刷盤！）。
     - **Phase 3（`finish` `L466–L500`）**：
       - `root/current.swap.<opID>.json`：`writeNew(..., syncFile: true, syncDirectory: false, verifyReadback: false)`。
       - `op/current-ready.json`：`writeNew(..., syncFile: true, syncDirectory: true, verifyReadback: false)`（**完整保留 `current-ready.json` 結構與路徑**）。
       - `root.exchange(...)`（內建一次 `root.sync()`）。
       - `op/current-confirmed.json`：`writeNew(..., syncFile: false, syncDirectory: false, verifyReadback: false)`（與下一屏障合併刷盤）。
     - **Phase 4（`syncWork` + `publishSyncProof` + `result.json` `L517–L599`）**：
       - `work/config.swap.<opID>.jsonc`：`writeNew(..., immutable: false, syncFile: true, syncDirectory: false, verifyReadback: false)`。
       - `op/work-ready.json`：`writeNew(..., syncFile: false, syncDirectory: true, verifyReadback: false)`。
       - `work.exchange(...)`（內建一次 `work.sync()`）。
       - `op/work-confirmed.json`：`writeNew(..., syncFile: false, syncDirectory: false, verifyReadback: false)`（**完整保留 `work-confirmed.json`**）。
       - `sync-proofs/<revID>/<opID>.json`：`ensure(..., syncFile: true, syncDirectory: false)` + 一次 `syncProofs.sync()`（**完整保留 `sync-proofs`**）。
       - `op/result.json`：`writeNew(..., syncFile: true, syncDirectory: true, verifyReadback: false)`（收尾一次 `op.sync()` 把 `current-confirmed`、`work-confirmed`、`result.json` 一併落盤！）。
  4. **自動留存修剪（`pruneRetentionIfNeeded`）**：
     - 在 `finish`（`L519`）與 `finishUnchanged`（`L533`）寫完 `result.json` 後，若 `receipt.status == .saveComplete` 呼叫 `try? pruneRetention(head: candidate, headOperationID: request.operationID)`（best-effort 不影響已完成的保存回執）：
       1. **修剪 `revisions/`**：沿 `head` 往回走訪祖先鏈；若總鏈長超過 `policy.maxRetainedRevisions`：
          - 收集 `keptRevisions`（最新 `maxRetainedRevisions` 個 revision ID）、`commonBaseID` 及所有 `keptRevisions` 參照到的 `sourceRevisionID`。
          - 找出最新保留鏈中最舊的節點 `floorCommit`（`floorRevisionID`, `floorRevision`, `floorCommitDigest`），先以 `root.writeNew("history-floor.swap.<opID>.json", ...)` + `root.exchange(..., "history-floor.json", expected: existingFloorGuard)` 原子發布 `history-floor.json`！
          - 確認 `history-floor.json` 落盤後，安全刪除不在 `keptRevisions` 內的 `revisions/<oldID>` 目錄及對應 `sync-proofs/<oldID>` 目錄。
       2. **修剪 `operations/` 與殘留 swap 檔**：
          - 保留 `headOperationID` + 所有保留 revision 對應的 `commit.operationID` + 最近 `policy.maxRetainedOperations` 個已含 `result.json` 的已完成操作目錄；刪除其餘已完成操作目錄（未含 `result.json` 的進行中／中斷操作絕不刪除）。
          - 刪除已被修剪操作對應的 `root/current.swap.<oldOpID>.json` 與 `work/config.swap.<oldOpID>.jsonc`（確保非當前 head 與非活躍 swap）。
  5. **更新 `verifyHistory`（`L712–L724`）、`history`（`L187–L192`）與 `portableDocument`（`L223–L230`）**：
     - 讀取可選 `root/history-floor.json`（若存在且解碼失敗或 `format != 1` 直接拋出 `integrityFailure("history floor")`）。
     - 在 `verifyHistory` 迴圈中，當 `current.revisionID == floor.floorRevisionID` 時，驗證 `current.documentID == floor.documentID && current.revision == floor.floorRevision && currentCommitDigest == floor.floorCommitDigest`，全部符合即合法終止驗證；若無 `history-floor.json` 則維持原有 `current.parentCommitDigest == nil && current.revision == 1` 嚴格檢查！
     - `history(limit:)` 與 `portableDocument()` 走到已驗證的 `floor.floorRevisionID` 時即停止往下載入已修剪的父節點。

---

### 3.6 `NativeCoreWorker/internal/session/fakeip_storage.go` 與 `engine.go`
- **目標行段**：
  - `fakeip_storage.go`：`L21–L26`、`L49–L67`、`L163–L180`、`L395–L432`
  - `engine.go`：`L520–L572`
- **改動說明**：
  1. 在 `fakeip_storage.go` `L21–L26` 調升常數並加入最大延遲上限：
     ```go
     const (
     	fakeIPStateFileName   = "xiliu-fakeip-state.json"
     	maxFakeIPMappings     = 65536
     	maxFakeIPStateBytes   = 16 * 1024 * 1024
     	fakeIPPersistDebounce = 20 * time.Second
     	fakeIPMaxPersistDelay = 60 * time.Second
     )
     ```
  2. 在 `reloadableFakeIPStorage`（`L49–L67`）新增 `firstDirtyAt time.Time` 與 `maxPersistDelay time.Duration`（於 `newReloadableFakeIPStorage` 設預設值 `fakeIPMaxPersistDelay`）。
  3. 更新 `schedulePersistLocked()`（`L163–L180`）：
     ```go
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
     ```
  4. 在 `Flush()`（`L416–L420`）成功寫入後，於 `s.seq == seq && s.attachedDir == targetDir` 內同步清空 `s.firstDirtyAt = time.Time{}`；於 `FakeIPReset()`（`L498`）同步清空 `s.firstDirtyAt = time.Time{}`。
  5. 在 `engine.go` `Reload()`（`L554–L558`）：在 `stopLocked` 成功之後、`startLocked` 之前新增 `if e.fakeIPStorage != nil { _ = e.fakeIPStorage.Flush() }`，確保重載當下所有未落盤的 FakeIP 映射均已安全寫入磁碟（`Stop()` `L568–L570` 與 `Close()` `fakeip_storage.go:424–432` 亦保留顯式刷盤）。

---

## 4. 遠端 Linux ARM64 靜態自檢指令

```bash
# 1. 品牌與違禁 API 檢查
grep -rn -i 's[u]rge' Package.swift Sources/XiliuCore/TidewayTrafficStatsStore.swift Sources/XiliuApp/TidewayConfigCoordinator.swift Sources/XiliuApp/TidewayConnectionsPage.swift Sources/XiliuNativeDocument/SafeFileIO.swift Sources/XiliuNativeDocument/WorkspaceStore.swift NativeCoreWorker/internal/session/fakeip_storage.go && exit 1 || echo "OK: brand clean"
grep -rn '@Observable\|DispatchSemaphore' Sources/XiliuCore/TidewayTrafficStatsStore.swift Sources/XiliuApp/TidewayConfigCoordinator.swift Sources/XiliuNativeDocument/WorkspaceStore.swift && exit 1 || echo "OK: Swift 6 / macOS 13 clean"

# 2. 確認 Package.swift 已連結 sqlite3，且 SQLite 綁定使用 SQLITE_TRANSIENT 與字串化 UInt64
grep -n 'linkedLibrary("sqlite3")' Package.swift
grep -n 'import SQLite3\|TidewayTrafficTotals\|quickTotals\|sessionTotals\|TidewayTrafficStatsPersistenceActor\|PRAGMA journal_mode = WAL' Sources/XiliuCore/TidewayTrafficStatsStore.swift

# 3. 確認 Coordinator 已閘門 statsSnapshot、使用 O(1) totals 與 256 筆 LRU
grep -n 'isStatsBreakdownVisible\|sessionTotals()\|quickTotals(\|TidewayBoundedLRUCache\|capacity: 256' Sources/XiliuApp/TidewayConfigCoordinator.swift

# 4. 確認 WorkspaceStore 保留關鍵測試檔名並具備留存修剪與 history-floor 驗證
grep -n 'current-ready\.json\|work-confirmed\.json\|sync-proofs\|history-floor\.json\|maxRetainedOperations\|maxRetainedRevisions\|pruneRetention' Sources/XiliuNativeDocument/WorkspaceStore.swift

# 5. 確認 FakeIP debounce 為 20s 並於 Reload/Stop/Close 刷盤
grep -n 'fakeIPPersistDebounce\|fakeIPMaxPersistDelay\|firstDirtyAt' NativeCoreWorker/internal/session/fakeip_storage.go
grep -n 'fakeIPStorage\.Flush()' NativeCoreWorker/internal/session/engine.go
gofmt -l NativeCoreWorker/internal/session/fakeip_storage.go NativeCoreWorker/internal/session/engine.go
```

---

## 5. 本機 macOS 編譯與實機驗收清單

```bash
# 1. 流量統計與遷移單測（含 15+ 既有守恆/飽和/損毀隔離/v1 JSON 遷移測試 + 新增 SQLite WAL & O(1) totals 測試）
/tmp/xiliu-shared-scratch/with_build_lock.sh swift test --scratch-path /tmp/xiliu-shared-scratch/swift-build --filter "TidewayTrafficStatsStoreTests|TidewayTrafficStatsBridgingTests"

# 2. 工作區儲存、防竄改與自動留存修剪單測
/tmp/xiliu-shared-scratch/with_build_lock.sh swift test --scratch-path /tmp/xiliu-shared-scratch/swift-build --filter "XiliuNativeDocumentTests"

# 3. FakeIP 持久與重載單測
/tmp/xiliu-shared-scratch/with_build_lock.sh bash -lc 'cd NativeCoreWorker && go test -v -count=1 ./internal/session -run "TestFakeIP|TestEngineReloadPreservesFakeIP"'
```

**必須新增並驗證之測試項目**：
1. `TidewayTrafficStatsStoreTests`：
   - 既有 v1 JSON（含 `UInt64.max` 與多維度資料）自動遷移至 SQLite WAL 後可重開讀取且原 v1 檔轉為 `.migrated`；損毀 v1 JSON 或損毀 `.sqlite` 均自動隔離並寫入 `lastRecoveryWarning`。
   - `quickTotals(window:)` 與 `snapshot(window:)` 數值在全部 5 種時間窗口完全一致。
   - `ingest(..., flushImmediately: false)` 觸發背景 Actor 刷寫後不阻塞主執行緒且 `flushAsync()` 完整落盤。
2. `XiliuNativeDocumentTests`：
   - 既有 `st_dev` 偏移與 `current-ready.json` 竄改偵測全部通過。
   - 連續執行 30 次保存後，驗證 `operations/` 數量受 `maxRetainedOperations` 控制、`revisions/` 受 `maxRetainedRevisions` 控制、重開 `store.open()` 通過 `history-floor.json` 驗證，且竄改 `history-floor.json` 必觸發 `integrityFailure`。
3. 實機觀測驗收：
   - 切換至「規則」或「策略」分頁瀏覽網頁，以 Instruments / Time Profiler 確認 `refreshTrafficStatsSnapshot()` 不再於 `@MainActor` 排序 5 維度統計表，且自動落盤期間主執行緒零 1.1 MiB JSON 編碼尖峰。
   - 觀察 `xiliu-fakeip-state.json` 修改時間戳間隔 ≥ 20 秒（不再每 250ms 改寫），且停止／重載核心時立即落盤。

---

## 6. 完成交接與提交規範

1. 確認所有第 4 節靜態自檢通過且無多餘暫存檔。
2. 依標準提交訊息提交：
   ```bash
   git add Package.swift \
           Sources/XiliuCore/TidewayTrafficStatsStore.swift \
           Sources/XiliuApp/TidewayConfigCoordinator.swift \
           Sources/XiliuApp/TidewayConnectionsPage.swift \
           Sources/XiliuNativeDocument/SafeFileIO.swift \
           Sources/XiliuNativeDocument/WorkspaceStore.swift \
           NativeCoreWorker/internal/session/fakeip_storage.go \
           NativeCoreWorker/internal/session/engine.go
   git commit -m "perf(storage): offload traffic stats to sqlite wal, compact workspace save, debounce fakeip"
   ```
3. 將本文件頂部表格 `Status` 更新為 `DONE_REMOTE_PENDING_MAC_VERIFY`，接著執行 `WP-09`。
