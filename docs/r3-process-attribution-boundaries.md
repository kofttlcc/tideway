# R3 macOS 應用程式識別（Process Attribution）與 `PROCESS-NAME` 支援邊界

本文件記錄「汐流」（Xiliu）在 macOS 平台實作 R3（應用程式／行程識別與 `PROCESS-NAME` 分流規則）的實際架構、支援模式矩陣、macOS 核心權限邊界及規則編譯語義。所有邊界均依據 `dependencies/sing-box`、`NativeCoreWorker`、`Sources/XiliuNativeTransport`、`Sources/XiliuCore` 與 `Packaging` 實作確認。

---

## 1. 支援模式矩陣（System Proxy vs. Enhanced TUN）

| 代理模式／入站 | 傳輸協定 | 程序識別支援 | 核心機制與條件 |
|---|---|---|---|
| **系統代理 `mixed`（預設）** | HTTP `CONNECT`、明文 HTTP、SOCKS4/SOCKS5 TCP | **支援** | `dependencies/sing-box/protocol/mixed/inbound.go` 於 `newConnection`／`newUserConnection` 設定 `metadata.ProcessLookupDestination = conn.LocalAddr()` 及 `ProcessLookupNetwork = "tcp"`，使 `route/process_cache.go` 依本機連線本地埠精確反查用戶端 socket 所屬程序（支援網域與純 IP 目標）。 |
| **系統代理 `mixed`／`socks`** | SOCKS5 UDP Associate | **支援** | `mixed/inbound.go` (`streamUserPacketConnection`) 與 `socks/inbound.go` 設定 `OriginDestination` 與 `ProcessLookupDestination` 為本機 UDP socket 位址（`"udp"`）。 |
| **系統代理 `http`** | HTTP TCP | **支援** | `http/inbound.go` 於 TCP 連線設定 `ProcessLookupDestination`；純 HTTP 入站不提供原始 UDP 中繼。 |
| **Allow LAN（遠端區域網裝置）** | TCP / UDP | **不支援（僅限本機）** | `dependencies/sing-box/route/process_cache.go` (`isLocalSource`) 僅對本機來源 IP 執行程序查詢；來自區網其他主機的連線不會歸屬為本機 App，顯示為未歸屬。 |
| **未走系統代理的 App（如遊戲／CLI 未讀環境變數）** | TCP / UDP | **需啟用 Enhanced TUN** | 系統代理僅能攔截遵守 macOS `scutil` Proxy 或顯式設定代理埠的連線；不遵守系統代理的應用程式須啟用 Enhanced TUN。 |
| **Enhanced TUN（`tun-in`）** | TCP 與 UDP 全流量 | **支援（須具備 `FD 4`）** | `protocol/tun/inbound.go` (`NewConnectionEx` / `NewPacketConnectionEx`) 透過 TUN 封包五元組查詢連線擁有者。`NativeTUNHelper`（`euid == 0`）啟動 `NativeCoreWorker` 時，必須同時透過 `FD 4` 傳遞來自 `NativeRuntimeAgent`（非 root 使用者身分）的 `AF_UNIX` peer socket（`originAgent`），由 `trust_darwin.m` (`peer(4)`) 驗證並提升 `OwnerPrincipal()`；缺少 `FD 4` 或直接以 `root` 執行獨立 `sing-box`（`socket_owner.c`）時，程序查詢會 fail-closed 停用。 |

---

## 2. macOS 核心安全與執行邊界

### 2.1 同使用者 UID（`PROC_UID_ONLY`）限制
- `NativeCoreWorker/internal/platform/connection_owner_darwin.c` 呼叫 `proc_listpids(PROC_UID_ONLY, current, ...)` 並核對 `bsd.pbi_uid == current` 與 `audit_token_to_euid == uid`，查詢範圍**嚴格限定為 `principal_uid`（目前登入的桌面使用者 UID）**。
- **Root（`UID 0`）與其他系統角色帳號程序**（例如 `mDNSResponder`、`_nsurlsessiond`、`launchd`、`softwareupdated` 等）不在同 UID 掃描範圍內，會由 `NativeProcessIdentityResolver` 明確歸類為 **系統邊界（`.systemBoundary`／`.unattributed`）**，而非偽造或空白顯示。
- **為何不放寬為跨使用者／全系統掃描**：現行架構刻意保持最小權限（`Unprivileged UI-origin traffic only`）；`NativeCoreWorker` 不持有 `task_for_pid-allow`，僅透過 `task_name_for_pid` (`TASK_AUDIT_TOKEN`) 與 `proc_pidpath_audittoken` 取得程序執行檔路徑與稽核權杖（Audit Token）。

### 2.2 `FD 4` (`originAgent`) 與 `NativeParentTrust.json` 綁定
- 當 `NativeTUNService`（`NativeTUNHelper`，`UserName = root`）接受來自 `NativeRuntimeAgent` 的 XPC 連線後，`NativeTUNLink.connect` 會建立 `AF_UNIX` `socketpair`，保留使用者端 `sv[0]` 於 `NativeRuntimeAgent` 整個生命週期，並透過 `NativeTUNXPC.registerOriginAgentSocket` 將對端 `FileHandle` 傳遞至 `NativeTUNHelper`。
- `NativeTUNService` 啟動 `NativeCoreWorker` 時透過 `CoreWorkerSession.spawn(..., originAgentFD:)` 將該 socket 複製至子程序 **`FD 4`**（控制通道維持 `FD 3`）。
- `NativeCoreWorker` 在每次 `hello`／`start`／`reload`／`stop`／`shutdown` 皆會重驗 `peer(4)`（`getsockopt(4, SOL_LOCAL, LOCAL_PEERTOKEN / LOCAL_PEERPID)` + `SecCodeCopyGuestWithAttributes` 嚴格比對 `NativeParentTrust.json` 的 `originAgent` `path`、`sha256`、`cdhash`、`identifier` 與非零 UID），確保 root helper 無法冒用其他使用者或任意程序發起特權程序歸屬查詢。

### 2.3 Socket 狀態與掃描資源上限
- **TCP / UDP 條件**：TCP 僅匹配 `TSI_S_ESTABLISHED` 狀態；UDP 匹配 `SOCK_DGRAM`（已連線四元組或未連線 `laddr:lport`）。
- **極短生命週期或繼承／重複 FD**：若連線在 `sing-box` 收到首包後極短時間內即已關閉，或多個行程共同持有相同 socket FD 導致歸屬歧義，核心查詢會安全失敗並回傳未歸屬。
- **掃描預算**：單次查詢設有 `MAX_PIDS = 4096`、`MAX_FDS = 8192`、`MAX_TOTAL_FDS = 65536` 與 `SCAN_NS = 100ms`（逾時回傳 `ETIMEDOUT`）保護，避免高負載時拖慢封包轉發；在 Darwin 上 `findProcessInfoCached` 直接對即時核心狀態查詢而不沿用過時快取。

### 2.4 Hardened Runtime 與 Entitlements
- 主 App 與 Helper 建置設定為 `ENABLE_HARDENED_RUNTIME = YES`、`ENABLE_APP_SANDBOX = NO`（`Packaging/AppleDevelopment/Common.xcconfig`），且 `Minimal.entitlements` 為空 `<dict/>`（不含 `NetworkExtension`、`SystemExtension`、`task_for_pid-allow`）。
- `ScriptWorker` 單獨啟用 `com.apple.security.app-sandbox = true`（`Packaging/ScriptWorker.entitlements`），僅負責沙盒化 JavaScript 腳本執行，不參與連線或程序查詢。

---

## 3. `find_process` 設定傳遞與開關行為

- `SurgeCSTModel.ensureBaseScaffolding` 與 `SurgeImport.convert` 預設會在 `/route` 寫入 `"find_process": true`。
- 使用者可在「DNS 與網路設定」的「應用程式與程序識別 (`find_process`)」切換開關，或於原檔明確設定 `"find_process": false`（`ensureBaseScaffolding` 會保留顯式 `false` 不予覆寫）。
- 注意：依 `sing-box` `route/router.go` 行為，若設定中已包含任一程序規則（`process_name`、`process_path`、`process_path_regex`），核心仍會為規則比對啟用 `processSearcher`；關閉 `find_process` 且無程序規則時，所有連線將不進行程序掃描以節省系統開銷。

---

## 4. Surge `PROCESS-NAME` 三種模式與 macOS `.app` Helper 細節

`sing-box` 1.14.2 支援 `process_name`、`process_path` 與 `process_path_regex`（**不支援** `process_name_regex`，且所有比對均**區分大小寫**、正則採未錨定 Go RE2）。「汐流」於 `CoreNetworkHelpers.ruleMatch`、`SurgeImport`、`ConfigurationExport.surge` 與 `SurgeCSTModel` 統一採用以下對應：

1. **模式 1a — 精確執行檔名（無 `/`，不含 `*`/`?`）**
   - 範例：`PROCESS-NAME,Safari,Proxy`
   - 編譯：`{"process_name": "Safari"}`（比對 `filepath.Base(ProcessPath)`）。
   - 注意：macOS 應用程式常將網路請求委派給內部 Helper（例如 `Google Chrome` 與 `Google Chrome Helper`、`Safari` 與 `com.apple.WebKit.Networking`）。純 `process_name` 僅比對執行檔本身，不會自動包含名稱不同的 Helper。
2. **模式 1b — 萬用字元執行檔名（無 `/`，含 `*` 或 `?`）**
   - 範例：`PROCESS-NAME,Google Chrome*,Proxy`、`PROCESS-NAME,probe_?,Proxy`
   - 編譯：`{"process_path_regex": "(^|/)Google Chrome[^/]*$"}`（`*` → `[^/]*`、`?` → `[^/]`，其餘 RE2 特殊字元自動跳脫）。
   - 使用 `process_path_regex` 的 `(^|/)...$` 錨點可確保只匹配執行檔檔名，不誤匹配上層目錄名稱。
3. **模式 2 — 完整執行檔路徑（以 `/` 開頭、不以 `/` 結尾）**
   - 範例：`PROCESS-NAME,/usr/bin/curl,DIRECT`（亦支援 `PROCESS-PATH,/usr/bin/curl,DIRECT`）
   - 編譯：`{"process_path": "/usr/bin/curl"}`（不含Leading `/` 的相對路徑如 `foo/bar` 會被拒絕）。
4. **模式 3 — `.app` 套件／目錄前綴（同時以 `/` 開頭且以 `/` 結尾）**
   - 範例：`PROCESS-NAME,/Applications/Google Chrome.app/,Proxy`
   - 編譯：`{"process_path_regex": "^/Applications/Google Chrome\\.app/"}`
   - 此模式是 macOS 最穩健的整套 App 分流方式，可同時涵蓋 `.app` 套件內的主程式與所有嵌套 Helper 可執行檔。
   - **例外說明**：Safari 等部分系統內建 App 會透過系統共享 XPC service（如 `/System/Library/Frameworks/WebKit.framework/.../com.apple.WebKit.Networking.xpc`）發起網路請求，因其二進位檔位於 `/System/Library/` 而非 `/Applications/Safari.app/` 內，須針對該 XPC 執行檔名稱額外匹配。

### UI 顯示識別強化（`NativeProcessIdentity`）
- 針對嵌套 Helper（如 `/Applications/Google Chrome.app/Contents/Frameworks/.../Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper`），`NativeProcessIdentityResolver` 會截取**最外層 `.app`** 解析顯示名稱（`Google Chrome`）、`Bundle ID` 與圖示，同時在連線列次標題與明細抽屜保留實際 `executableName`（`Google Chrome Helper`），方便使用者區分何時應使用 `exe` 或 `.app/` 前綴建立規則。
