# Tideway（汐流）v21 大型升級設計原則與不可違背工程紅線

本文件為 `WP-01` ~ `WP-14` 的最高設計憲法。由於遠端執行環境為 **ARM64 Linux VPS（無 macOS Xcode / Swift Darwin SDK / Apple 憑證環境）**，所有遠端改動會在全數完成後一次拉回本機 macOS 編譯與驗證，因此每條原則同時肩負「架構正確性」與「拉回本機一次編過、零安全退步」的雙重防呆職責。

---

## 1. 總體架構設計原則

### 原則 1：事件驅動取代定時空轉（Zero Idle Polling）
- 任何在無流量或關窗待機時會定時喚醒的迴圈皆視為缺陷：
  - TUN 讀取 `kqueue` 已註冊 `stopFD`，嚴禁以 25 ms 超時輪詢喚醒。
  - 網路介面／路由變更應採 `PF_ROUTE` / `NWPathMonitor` / `SCDynamicStore` 事件驅動，而非 1 Hz `route.FetchRIB` 或 1s/2s 全路由表快照雜湊。
  - Watchdog 應以網路切換、系統喚醒、通道斷線與 `kqueue EVFILT_PROC` 為主要觸發源，例行定時巡檢退為低頻保底（≥60s），禁止每 8 秒以 root `posix_spawn("/sbin/pfctl")`。
  - GUI 端所有輪詢／串流更新必做**版本／值相等性短路**與**同批聚合寫入**；關閉主視窗即卸載視窗內容並暫停高頻明細串流，進入極簡選單列待機模式。

### 原則 2：資料面熱路徑零鎖爭搶、零跨語言序列化、零不必要拷貝
- TUN 每個封包收發路徑（RX/TX）**嚴禁**：
  - 全域互斥鎖將 RX 與 TX 串行化；
  - 逐封包呼叫 CGO → Objective-C `@autoreleasepool` → `proc_pidfdinfo` → `NSJSONSerialization` → Go `json.Unmarshal`；
  - 無條件逐封包 `make([]byte, n)` + `copy`。
- 預設維持 `mixed` TUN 協定棧以確保遊戲 UDP Full-Cone 相容性零退步，同時優化 gVisor UDP 批次與緩衝池、啟用 `EXP_SendMsgX`，並提供切換至 `system` 協定棧的設定入口供使用者本機實測比較。

### 原則 3：信任校驗單遍串流＋元資料快取，嚴禁減弱安全契約
- 減輕啟動（~8–12 GiB）與熱重載（~4.2 GiB）驗證風暴的手段是**去重（Deduplication）與 inode/dev/ctime/size 元資料快速複檢**，絕不是跳過或放寬簽署檢查：
  - 單次信任校驗對每個檔案僅做 **1 次**串流 SHA-256（禁止 `os.ReadFile` 整檔載入 62 MiB 進堆或逐 64 KB `Data(...)` 堆拷貝）與 **1 次** `SecStaticCodeCheckValidity`。
  - 禁止放寬 Team ID、Bundle Identifier、CDHash、`root:wheel` 受保護路徑、`links == 1`、無可寫權限、無 ACL、`validate_signed_app.py` 規則或 XPC 對端程式碼簽署需求。
  - 嚴禁開啟 `disable-library-validation`；`NativeTUNHelper` 必須維持單檔自包含，不載入任何外部 `.dylib`。

### 原則 4：無頭守護進程徹底與 GUI 框架隔離
- `NativeTUNHelper`（root LaunchDaemon）、`NativeRuntimeAgent`（XPC Service）與 `ScriptWorker` 皆為無頭背景進程：
  - 嚴禁引入 `AppKit`、`SwiftUI`、`Metal`、`QuartzCore`、`CoreImage`、`UserNotifications` 或 UI 層 JSONC CST 編輯器。
  - 系統休眠／喚醒監聽必須使用 `IOKit`（`IORegisterForSystemPower`），絕不可為 12 行休眠通知而 `import AppKit`。
  - 背景 `.xpc` 與 `LaunchDaemon` 禁止無條件依賴登入 Keychain（維持 `0o600` 專用私密檔金鑰庫）或呼叫 `UNUserNotificationCenter`。

### 原則 5：持久化與啟動路徑嚴格分離主執行緒與磁碟同步節奏
- 啟動主視窗前禁止在 `@MainActor` 同步重播 32.6 MiB 日誌或同步解碼 1.1 MiB 流量統計。
- 單次使用者存檔禁止觸發 25+ 個小檔與 55+ 次 `fsync`；FakeIP 落盤防抖不得短至 250 ms；所有操作紀錄、日誌分段與升級舊備份（`*.backup-*`）皆須具備**有界容量／自動輪轉／保留上限**。

### 原則 6：AFSC 透明壓縮之嚴格時序相依
- `postinstall` 執行 `ditto -x --hfsCompression`（AFSC）可大幅壓低磁碟實佔，但存在兩條鐵律：
  1. **必須在 `WP-02` 與 `WP-03` 完全根除啟動／熱重載多 GB 重讀後才能啟用**，否則會引發數 GB 的 CPU zlib 解壓風暴。
  2. **必須在 `NativeTUNHelper --local-service-finalize` 之前完成**，且確保目標目錄樹維持 `root:wheel`、`0755`/`0644`、`links == 1` 與零 ACL（`chmod -N`）。

### 原則 7：英文品牌統一 `Tideway`（保留中文「汐流」）＋ 無損升級遷移
- `WP-01` ~ `WP-13` 中凡**新建**檔案、型別與 UI 英文文字一律命名為 `Tideway`（中文維持「汐流」），原有 `Xiliu*` 目錄與系統識別字暫保持原貌以維持精確行號對應。
- **`WP-14`** 作為最後一包執行原子級全專案更名（目錄、Swift Targets、`Package.swift`、Go Module、C/ObjC 符號、App/Bundle/XPC/LaunchDaemon/PF Anchor、安裝與使用者資料目錄、介面英文與 `.pkg` 檔名），同時實作「舊版 `local.xiliu.native.tunhelper` 卸載＋舊 PF anchor 清理＋舊 `XiliuNativeEditor` 與 `xiliu-fakeip-state.json` 原子非破壞性遷移」。
- **全庫零 `surge` 字符**：所有程式碼、檔名、選單、設定與註解嚴禁出現任何 `surge`（不分大小寫）字樣。

---

## 2. 遠端 Linux ARM64（無 macOS 編譯器）編譯防呆紅線清單

由於遠端 VPS 無法執行 `swift build` 或 `GOOS=darwin CGO_ENABLED=1 go build`，實作每個工作包時**必須**逐條人工與腳本自檢以下高危編譯陷阱：

### A. Swift 6.0 嚴格並發與 macOS 13.0 相容性紅線
1. **禁止 macOS 14+ 專屬 API**（`Package.swift` 為 `.macOS(.v13)`）：
   - ❌ 禁止 `import Observation`、`@Observable`、`@Bindable`、`.onChange(of:) { old, new in }`（macOS 14 雙參數版；macOS 13 僅支援單參數 `.onChange(of:) { newValue in }`）、`ContentUnavailableView`、`Inspector`、`KeyFrameAnimator`。
   - ✅ 高頻狀態拆分請使用多個獨立 `ObservableObject`（如 `TidewayTelemetryStore`），並僅由需要該數據的子視圖 `@ObservedObject` 訂閱。
2. **Swift 6 嚴格並發（`swiftLanguageModes: [.v6]`）**：
   - 跨執行緒／Actor 傳遞的 `struct` / `enum` 必標註 `: Sendable`；受內部鎖保護的參考型別必標註 `final class ...: @unchecked Sendable`。
   - `@MainActor` 類別實作 `CustomReflectable` 時，**必須**寫為 `nonisolated public var customMirror: Mirror { Mirror(self, children: EmptyCollection()) }`（否則 Swift 6 報主隔離錯誤，且未實作會導致 Swift Testing 展開巨型狀態樹暴吐 PTY 日誌！）。
   - 嚴禁在 Swift `async` 協作執行緒池中使用 `DispatchSemaphore.wait()` 阻塞執行緒。
   - 修改 `Package.swift` 拆出新模組後，跨模組呼叫的型別、屬性、初始化器與方法必須標註 `package` 或 `public`（Swift 預設 `internal` 跨 Target 必編譯失敗！）。
3. **Import 與型別對齊**：
   - 使用 `IOKit`（`IORegisterForSystemPower` / `IOAllowPowerChange` / `IONotificationPortCreate`）時，必須 `import IOKit` 與 `import IOKit.pwr_mgt`，且在 `Package.swift` 對應 Target 的 `linkerSettings` 加入 `.linkedFramework("IOKit")`。
   - 使用 `libsqlite3` 時，必須 `import SQLite3` 並在 `linkerSettings` 加入 `.linkedLibrary("sqlite3")`。
   - 使用 `Darwin` 系統呼叫（`openat`、`fstat`、`kqueue`、`sysctlbyname`、`ioctl`）時必確認 `import Darwin`。

### B. Go 1.25.5 / Darwin CGO / Objective-C 紅線
1. **Build Tags 保持完整**：`NativeCoreWorker` 相關 Darwin 檔案須保留 `//go:build darwin && cgo`（以及 gVisor 檔案保留 `//go:build darwin && cgo && with_gvisor`）。
2. **C / Objective-C 橋接一致性**：
   - CGO 註解區塊（`/* #include ... */ import "C"`）與 `import "C"` 之間**不得有任何空行**。
   - 修改 `.h` / `.m` / `.c` 函式原型時，必同步核對所有 Go 端 `C.<func>(...)` 的參數型別（如 `C.int32_t`、`C.uint64_t`、`*C.char`）與 `defer C.free(unsafe.Pointer(...))` 釋放配對。
   - Objective-C 函式內所有 Cocoa/Foundation 物件（`NSDictionary`/`NSData`/`NSString`）皆須位於 `@autoreleasepool { ... }` 內。
3. **Go 標準庫相容性**：`debug.SetMemoryLimit`、`debug.SetGCPercent`、`debug.FreeOSMemory` 位於 `runtime/debug`，跨平台皆可編譯。

### C. 既有系統／安全／觀測高危紅線（來自 RSI 先驗卡）
1. **LaunchDaemon 排程紅線**：`Packaging/AppleDevelopment/local.*.tunhelper.plist` 必保留 `ProcessType = Interactive`；helper 啟動時必維持清除 `TASK_DARWINBG`。
2. **交易式 Apply / Rollback 紅線**：任何 pre-dispatch 異常或失敗回滾路徑必須釋放 `pending` 與 `tunCoreClaim`，並能承受連續兩次 `apply` 與看門狗自癒。
3. **觀測串流環形緩衝紅線**：`SubscribeLog`（≤ 4 MiB）與已關閉連線（3,000–4,000 筆）必維持環形緩衝上限與單調遞增序號，修剪前必先結算累積流量確保統計守恆；持久串流異常中斷禁止靜默吞錯，必須區分「可恢復中斷（退避重連＋看門狗接回）」與「不可重試配置錯誤」。
4. **遠端規則集副檔名預檢紅線**：保存遠端規則集前必驗證副檔名（`.srs` / `.json`）與格式相容性。
5. **測試 APFS COW 與防 PTY 暴吐紅線**：所有涉及二進位複製的測試必沿用 `/tmp/<brand>-apfs-cow-cache` ＋ `Darwin.clonefile` / `cp -cR` 並綁定 `defer` 清理，禁止對測試二進位呼叫 `fsync`；大型狀態型別必維持 `CustomReflectable`。
6. **UI 品牌與極簡體驗紅線**：關於頁僅顯示產品自身版本號、點擊啟動代理直接啟動免確認彈窗、設定頁維持精簡直覺。

---

## 3. 每個工作包的必備自檢輸出格式

遠端代理每完成一個工作包（`WP-XX`），必須在 Commit 前執行該工作包第 4 節的所有遠端靜態自檢指令，並在 `README.md` 狀態看板填寫：
- 狀態：`DONE_REMOTE`
- Commit SHA（7 碼短雜湊）
- 備註：實際修改檔數、已通過的遠端靜態自檢項目、以及明確註記「待本機 macOS 編譯與實機驗證」。
