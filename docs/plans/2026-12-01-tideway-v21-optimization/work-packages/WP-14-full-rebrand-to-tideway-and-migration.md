# WP-14：全面品牌更名至 `Tideway` 與舊版 `Xiliu` 無損就地升級遷移

| 欄位 | 內容 |
| :--- | :--- |
| **WP ID** | `WP-14` |
| **所屬階段 (Phase)** | Phase 5 — 品牌統一（`Xiliu` → `Tideway`）與舊版平滑遷移 |
| **前置依賴 (Dependencies)** | `WP-13`（所有 v21 優化與靜態／回歸測試全部就位） |
| **下游依賴 (Downstream)** | 無（為遠端 Linux ARM64 階段最後一個工作包；完成後拉回本機 Mac 編譯、測試、簽署、打包交付） |
| **執行分支 (Branch)** | `feat/tideway-v21-upgrade` |
| **標準提交訊息 (Commit Message)** | `refactor(brand): complete atomic rebrand from Xiliu to Tideway with safe legacy upgrade and data migration` |
| **目前狀態 (Status)** | `DONE_REMOTE` |

---

## 1. 任務目標與設計原則

### 1.1 全面更名原則（零歧義對照）
- **英文品牌統一為 `Tideway` / `tideway`**：徹底清除全程式碼庫（約 **279 個檔案**，含目錄、`Package.swift`、Swift targets/imports/符號、App 名稱、Go module、C/ObjC 函式與巨集、macOS Bundle ID / XPC / LaunchDaemon / LaunchAgent / PF Anchor、安裝路徑、使用者資料目錄、APFS CoW 快取目錄與 `.pkg` 檔名）中的所有 `Xiliu`／`xiliu` 識別字串。
- **中文品牌「汐流」100% 完整保留**：所有介面中文顯示名（`CFBundleDisplayName = "汐流"`、視窗標題「汐流」、About 面板「汐流（Tideway）」、狀態列選單「汐流狀態列」、警告視窗與使用者提示中文）**一律原封保留「汐流」**，不得將中文改為英文。
- **零 `surge` 字樣**：全倉維持 0 處 `surge` 參考。
- **安全無損就地升級與資料遷移**：從已安裝的舊版 `Xiliu`（v20.17 及以前）直接安裝新版 `Tideway-local-install-*.pkg` 並啟動 `Tideway.app` 時，**必須**：
  1. 系統層（`preinstall`）：乾淨停用並卸載舊版 `system/local.xiliu.native.tunhelper`、清除舊 PF anchor（同時嘗試 flush `xiliu.tun` 與 `com.apple/xiliu.tun`）、移走 `/Library/LaunchDaemons/local.xiliu.native.tunhelper.plist` 與 `/Library/Application Support/XiliuLocal` 至備份目錄，並將 `XiliuLocal.backup-*` 與 `TidewayLocal.backup-*` **合併裁剪至僅留最新 1 份**！
  2. 使用者層（`LegacyXiliuMigration.swift` 隔離墊片）：於 `TidewayApp` 首次啟動、`NativeProductApplication.run()` 建立單實例鎖**之前**，以原子無損方式將 `~/Library/Application Support/XiliuNativeEditor` 遷移至 `~/Library/Application Support/TidewayNativeEditor`（僅當目標不存在時），同時遷移 `UserDefaults` 鍵、`~/Library/LaunchAgents/local.xiliu.app.autostart.plist` → `local.tideway.app.autostart.plist`，以及在 Go `fakeip_storage.go` 與 Swift `NativeDataBackup.swift` 保留舊檔向下相容讀取能力。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 前置條件
- `WP-01`～`WP-13` 均已完成並通過 `python3 scripts/remote_static_verify.py`（未加 `--post-rebrand`）全綠。

### 2.2 必須保留的安全不變量
- **簽署與身分不變量**：所有新 Identifier（`local.tideway.*`）維持 100% 精確對齊（Team ID、Hardened Runtime `0x10000`、CDHash、SHA-256、無 `disable-library-validation`、`ScriptWorker` App Sandbox）。
- **LaunchDaemon 參數不變**：`Packaging/AppleDevelopment/local.tideway.native.tunhelper.plist` 維持 `ProcessType = Interactive`、`UserName = root`、`Umask = 63`（`0o077`）、無 `BundleProgram`。
- **歷史文檔與已歸檔證據不動**：不修改 `docs/handoffs/`、`docs/evidence/`、`.backups/`、`_cold_archive_20261114/`、`Vendor/go-modules/` 與 `dependencies/` 中的上游第三方碼；僅更新活躍原始碼、測試、打包腳本、Plist、`Package.swift` 與 `AGENTS.md`（若提及現行路徑）。
- **舊版相容遷移代碼嚴格隔離**：所有為相容舊 `Xiliu` 而保留的字串**只能**存在於以下 3 處白名單位置：
  1. `Sources/TidewayApp/LegacyXiliuMigration.swift`（獨立遷移墊片）
  2. `scripts/package_local_self_use.py` 的 `preinstall` 舊版清理常數區塊（`LEGACY_BASE` / `LEGACY_SERVICE` / `LEGACY_DAEMON` / `LEGACY_PF_ANCHORS`）
  3. `NativeCoreWorker/internal/session/fakeip_storage.go` 的 `legacyFakeIPStateFileName = "xiliu-fakeip-state.json"` 單次遷移回退常數（以及對應單元測試 `Tests/TidewayAppTests/LegacyXiliuMigrationTests.swift`）

---

## 3. 逐層逐檔機械式改動規格（6 大步驟原子執行）

### 步驟 1：目錄與 Swift Package Target 全面更名（`git mv`）

1. **原始碼目錄（`Sources/`）**：
   ```bash
   git mv Sources/XiliuApp Sources/TidewayApp
   git mv Sources/XiliuCore Sources/TidewayCore
   git mv Sources/XiliuNativeDocument Sources/TidewayNativeDocument
   git mv Sources/XiliuNativeTransport Sources/TidewayNativeTransport
   git mv Sources/XiliuNativeUI Sources/TidewayNativeUI
   git mv Sources/XiliuNativeValidation Sources/TidewayNativeValidation
   git mv Sources/TidewayApp/XiliuBrandAssets.swift Sources/TidewayApp/TidewayBrandAssets.swift
   ```
2. **測試目錄（`Tests/`）**：
   ```bash
   git mv Tests/XiliuAppTests Tests/TidewayAppTests
   git mv Tests/XiliuCoreTests Tests/TidewayCoreTests
   git mv Tests/XiliuE2ESuite Tests/TidewayE2ESuite
   git mv Tests/XiliuNativeDocumentTests Tests/TidewayNativeDocumentTests
   git mv Tests/XiliuNativeTransportTests Tests/TidewayNativeTransportTests
   git mv Tests/XiliuNativeUITests Tests/TidewayNativeUITests
   git mv Tests/XiliuNativeValidationTests Tests/TidewayNativeValidationTests
   git mv Tests/XiliuTestSupport Tests/TidewayTestSupport
   git mv Tests/TidewayAppTests/XiliuAppHeadlessTests.swift Tests/TidewayAppTests/TidewayAppHeadlessTests.swift
   ```
3. **Plist 與 Vendor 目錄**：
   ```bash
   git mv Packaging/AppleDevelopment/local.xiliu.native.tunhelper.plist Packaging/AppleDevelopment/local.tideway.native.tunhelper.plist
   git mv Packaging/AppleDevelopment/local.xiliu.native.runtime.development.plist Packaging/AppleDevelopment/local.tideway.native.runtime.development.plist
   ```
   - `Vendor/xiliu-core-1.14.2`（若納入版控或於本機重編）：於 `scripts/build_patched_core.py` 改為 `Vendor/tideway-core-1.14.2`，並在 `Vendor/product-core.json` 同步路徑（實機重編時自動刷新 SHA-256）。
4. **`Package.swift`（含 WP-06 拆分模組、WP-08 `sqlite3`、WP-11 Release flags）**：
   - `name: "Xiliu"` → `name: "Tideway"`
   - 所有剩餘 `Xiliu*` products 與 targets：`XiliuCore` → `TidewayCore`、`XiliuTestSupport` → `TidewayTestSupport`、`XiliuApp` → `TidewayApp`、`XiliuNativeDocument` → `TidewayNativeDocument`、`XiliuNativeTransport` → `TidewayNativeTransport`、`XiliuNativeValidation` → `TidewayNativeValidation`、`XiliuNativeUI` → `TidewayNativeUI`，以及所有 `Xiliu*Tests` → `Tideway*Tests`、`path: "Tests/TidewayTestSupport"`。
   - **完整保留 `WP-06` 的 `TidewayDaemonCore` / `TidewayTUNCore` / `IOKit`、`WP-08` 於 `TidewayCore` 加入的 `.linkedLibrary("sqlite3")`，以及 `WP-11` 的 `releaseSwiftSettings` (`-Osize`) 與 `releaseExecutableLinkerSettings` (`-Wl,-dead_strip`)**。
5. **所有 Swift 檔案 `import` 與型別符號替換**：
   - `import XiliuCore` → `import TidewayCore`
   - `import XiliuNativeDocument` → `import TidewayNativeDocument`
   - `import XiliuNativeTransport` → `import TidewayNativeTransport`
   - `import XiliuNativeUI` → `import TidewayNativeUI`
   - `import XiliuNativeValidation` → `import TidewayNativeValidation`
   - `import XiliuTestSupport` → `import TidewayTestSupport`
   - `@testable import XiliuApp` → `@testable import TidewayApp`（及上述各模組 `@testable import`）
   - `Sources/TidewayCore/Contracts.swift:4`：`public enum XiliuError` → `public enum TidewayError`（全倉 100% 替換引用）
   - `Sources/TidewayApp/TidewayBrandAssets.swift:5,143`：`enum XiliuBrandAssets` → `enum TidewayBrandAssets`、`struct XiliuBrandMarkView` → `struct TidewayBrandMarkView`
   - `Sources/TidewayApp/NativeProductApplication.swift:8,74,192,633`：`enum XiliuAboutInfo` → `enum TidewayAboutInfo`，並更新 `fallbackShortVersion = "21.0"`（對應 v21 釋出）。
   - `Sources/TidewayApp/NativeAppTools.swift:570-633`：副檔名 `.xiliu-result` → `.tideway-result`（讀取端透過 `LegacyXiliuMigration` 同時接受 `.xiliu-result` 舊檔）。
   - `Sources/TidewayApp/NativeDataBackup.swift:207`：新加密輸出使用 `"TidewayNativeData-v1"` / `"TidewayNativeSelectedToolOutput-v1"`，解密讀取若遇到舊檔自動以 `LegacyXiliuMigration.legacyBackupDomainSeparators` 回退驗證解密，確保使用者既有加密備份 100% 可還原！
   - `Sources/TidewayApp/NativeAppScriptBroker.swift:13,159,228`：`"Xiliu/script-broker-setup/v1/"` → `"Tideway/script-broker-setup/v1/"`，`"xiliu-script-broker-v1-"` → `"tideway-script-broker-v1-"`。
   - `Sources/TidewayApp/NativeProductNotificationBridge.swift:57`：`"xiliu-\(UUID().uuidString)"` → `"tideway-\(UUID().uuidString)"`。
   - `Sources/ScriptWorker/main.swift:488-974`：`__xiliu_args` → `__tideway_args`、`__xiliuWrapAsync` → `__tidewayWrapAsync`、`__xiliuWrapAsyncPromise` → `__tidewayWrapAsyncPromise`、`xiliu-script://selected-version` → `tideway-script://selected-version`。
   - C Bridge header include guards：
     - `Sources/ProcessIdentityBridge/include/ProcessIdentityBridge.h:1-2`：`XILIU_PROCESS_IDENTITY_BRIDGE_H` → `TIDEWAY_PROCESS_IDENTITY_BRIDGE_H`
     - `Sources/CurlBridge/include/CurlBridge.h:1-2`：`XILIU_CURL_BRIDGE_H` → `TIDEWAY_CURL_BRIDGE_H`
     - `Sources/NativeListenerBridge/include/NativeListenerBridge.h:1-2`：`XILIU_NATIVE_LISTENER_BRIDGE_H` → `TIDEWAY_NATIVE_LISTENER_BRIDGE_H`
   - `Tests/TidewayTestSupport/APFSCoWTestSupport.swift:17,73`：`"/private/tmp/xiliu-apfs-cow-cache"` → `"/private/tmp/tideway-apfs-cow-cache"`、`"xiliu-tmp-"` → `"tideway-tmp-"`；同步更新 `scripts/_apfs_cow.py:27` 環境變數 `TIDEWAY_APFS_COW_CACHE` 預設 `"/private/tmp/tideway-apfs-cow-cache"`。

---

### 步驟 2：App、安裝包與介面英文全面更名（保留中文「汐流」）

| 項目 | 改動前 | 改動後 | 涉及檔案（已核對實檔行號） |
| :--- | :--- | :--- | :--- |
| App Bundle 名稱 | `Xiliu.app` / `XiliuApp.app` | `Tideway.app` / `TidewayApp.app` | `scripts/package_release_candidate.py`、`scripts/prepare_xcode_signing_bundle.py`、`scripts/package_local_self_use.py`、`scripts/package_local_update.py`、`scripts/signing_workflow.py`、`scripts/validate_signed_app.py`、`Sources/TidewayNativeTransport/NativeLocalInstallation.swift`、`NativeCoreWorker/internal/parent/protected_installation_darwin.h` |
| 主可執行檔名 | `XiliuApp` | `TidewayApp` | `Package.swift`、`Info.plist`、`Server.swift:138`、`NativeSigningPolicy.swift:49,96`、`NativeLocalInstallation.swift:334`、`TidewayLaunchAgentManager.swift:81`、全部打包／簽署腳本 |
| `CFBundleName` | `"Xiliu"` | `"Tideway"` | `scripts/package_release_candidate.py:259` |
| `CFBundleDisplayName` | `"汐流"` | **`"汐流"`（保持不變！）** | `scripts/package_release_candidate.py:253`、`scripts/prepare_xcode_signing_bundle.py:341` |
| Info.plist 自訂鍵 | `XiliuComposition` / `XiliuTUNInstallationMode` / `XiliuCoreDistribution` | `TidewayComposition` / `TidewayTUNInstallationMode` / `TidewayCoreDistribution` | `scripts/package_release_candidate.py:266-268`、`scripts/prepare_xcode_signing_bundle.py:338-344`、`scripts/validate_signed_app.py:249-252`、`scripts/signing_workflow.py:101`、`scripts/package_local_self_use.py:373`、`scripts/package_local_update.py:331`、`Sources/TidewayNativeTransport/NativeLocalInstallation.swift:27`、`Sources/TidewayApp/NativeAppRuntime.swift:63` |
| Xcode Scheme / 簽署變數 | `Sign-XiliuApp.xcscheme`、`XILIU_SIGN_IDENTITY`、`XILIU_HUMAN_IDENTITY` | `Sign-TidewayApp.xcscheme`、`TIDEWAY_SIGN_IDENTITY`、`TIDEWAY_HUMAN_IDENTITY` | `scripts/prepare_xcode_signing_bundle.py`、`scripts/prepare_xcode_signing.py` |
| `.pkg` 交付檔名 | `Xiliu-local-install.pkg` / `Xiliu-local-install-v20.17.pkg` / `Xiliu-local-update.pkg` / `Xiliu-local-service-*.pkg` | `Tideway-local-install.pkg` / `Tideway-local-install-v21.*.pkg` / `Tideway-local-update.pkg` / `Tideway-local-service-*.pkg` | `scripts/package_local_self_use.py`、`scripts/package_local_update.py`、`Sources/TidewayApp/NativeTUNControls.swift:19-20` |
| UI 英文文字 | `Xiliu`（英文文案、提示路徑） | `Tideway`（保留中文「汐流」！） | `Sources/TidewayApp/NativeTUNControls.swift:109,190,206`、`NativeProductApplication.swift:20,23` |

---

### 步驟 3：Go Module 與 C / Objective-C 符號全面更名

1. **`NativeCoreWorker/go.mod`（L1）**：
   - `module local.xiliu/nativeworker` → `module local.tideway/nativeworker`
   - 批次更新 `NativeCoreWorker/**/*.go`（含所有 `*_test.go`）中全部 `"local.xiliu/nativeworker/..."` import 路徑為 `"local.tideway/nativeworker/..."`。
   - 同步更新 `scripts/build_patched_core.py`（L33-L34、L88、L134、L196-L201）：
     - `DISTRIBUTION = f"sing-box-{VERSION}+tideway.local.1"`
     - `BUILD_REVISION = f"tideway-{VERSION}"`
     - `-X local.tideway/nativeworker/internal/platform.CoreCommit=...`
     - `-X local.tideway/nativeworker/internal/platform.BuildRevision=...`
     - `-X local.tideway/nativeworker/internal/platform.SourceKind=local-vendor`
     - `-X local.tideway/nativeworker/internal/parent.ExpectedTeam=...`
2. **C / Objective-C 符號與 Header 巨集更名**：
   - `NativeCoreWorker/internal/parent/trust.h`（L1-L7）：
     - `XILIU_NATIVE_PARENT_TRUST_H` → `TIDEWAY_NATIVE_PARENT_TRUST_H`
     - `xiliu_parent_proof` → `tideway_parent_proof`
     - `xiliu_broker_self` → `tideway_broker_self`
     - `xiliu_broker_resource` → `tideway_broker_resource`
     - `xiliu_parent_free` → `tideway_parent_free`
   - 同步更新呼叫端與定義端：`NativeCoreWorker/internal/parent/trust_darwin.m`（L82、L201、L205、L208）、`trust_darwin.go`（L25、L101、L105）、`broker_darwin.go`（L31、L35、L45、L49）。
   - `NativeCoreWorker/internal/parent/protected_installation_darwin.h`（L6、L82-L86、L94、L99-L148）：
     - `XiliuProtectedVersionsRoot` → `TidewayProtectedVersionsRoot = @"/Library/Application Support/TidewayLocal/versions/"`
     - 所有 `Xiliu.app` → `Tideway.app`、`XiliuApp` → `TidewayApp`、`local.xiliu.*` → `local.tideway.*`
   - `NativeCoreWorker/internal/platform/native_darwin.h`（L1-L2）：`XILIU_B1B_NATIVE_DARWIN_H` → `TIDEWAY_B1B_NATIVE_DARWIN_H`。
   - `NativeCoreWorker/internal/platform/connection_owner_darwin.c`（L4、L32、L70、L148、L202）：`xiliu_socket_query` → `tideway_socket_query`。
   - `NativeCoreWorker/internal/platform/native_darwin.m`（L56、L116）：`CFSTR("local.tideway.native.readonly")`、`"local.tideway.native.path"`。
   - `NativeCoreWorker/internal/platform/production_effects.go`（L149）：`"local.tideway." + p.id.Session + ...`。
   - `NativeCoreWorker/internal/session/fakeip_storage.go`（L22、L45、L250）：
     - `fakeIPStateFileName = "tideway-fakeip-state.json"`
     - 新增 `legacyFakeIPStateFileName = "xiliu-fakeip-state.json"`：載入時若 `tideway-fakeip-state.json` 不存在但 `xiliu-fakeip-state.json` 存在，優先讀取舊檔並於下次原子落盤（`os.CreateTemp(dir, ".tideway-fakeip-state-*.tmp")`）寫入 `tideway-fakeip-state.json` 後安全移除舊檔，達成零斷流遷移！

---

### 步驟 4：macOS 系統識別碼、Plist、PF Anchor 與路徑全面切換

| 類別 | 舊值（`Xiliu`） | 新值（`Tideway`） | 主要位置 |
| :--- | :--- | :--- | :--- |
| App Bundle ID | `local.xiliu.app.native.development` | `local.tideway.app.native.development` | `NativeTUNPackage.swift:9`、`signing_policy.py:30`、`validate_signed_app.py:55`、`trust_darwin.m:147`、`protected_installation_darwin.h:101` |
| XPC Agent ID | `local.xiliu.native.runtime.development` | `local.tideway.native.runtime.development` | `Packaging/AppleDevelopment/local.tideway.native.runtime.development.plist`、`Contracts.swift:66` (`hasPrefix("local.tideway.native.runtime.")`)、`NativeSigningPolicy.swift:50,100` |
| CoreWorker ID | `local.xiliu.native.coreworker` | `local.tideway.native.coreworker` | `NativeWorkerProfiles.swift:139`、`NativeSigningPolicy.swift:53,99`、`trust_darwin.m:62,124,145`、`protected_installation_darwin.h` |
| TUN Helper LaunchDaemon | `local.xiliu.native.tunhelper` | `local.tideway.native.tunhelper` | `Packaging/AppleDevelopment/local.tideway.native.tunhelper.plist`、`NativeTUNPackage.swift:7`、`NativeLocalInstallation.swift:21`、`package_local_self_use.py:26` |
| ScriptWorker ID | `local.xiliu.scriptworker` | `local.tideway.scriptworker` | `NativeSigningPolicy.swift:54,102`、`validate_signed_app.py:60`、`package_release_candidate.py:286` |
| User LaunchAgent (Autostart) | `local.xiliu.app.autostart` | `local.tideway.app.autostart` | `Sources/TidewayApp/TidewayLaunchAgentManager.swift:80` |
| Daemon Exchange 暫存檔 | `^\.xiliu-daemon-exchange-[0-9A-Fa-f-]{36}$` | `^\.tideway-daemon-exchange-[0-9A-Fa-f-]{36}$` | `NativeLocalInstallation.swift:450`、`NativeLocalServiceAdmin.swift:99`、`NativeLocalDaemonExchange.swift:52` |
| PF Anchor | `xiliu.tun`（舊實作）/ `com.apple/xiliu.tun` | **`com.apple/tideway.tun`** | `Sources/TidewayNativeTransport/NativeTUNNetwork.swift:342`（`package static let pfAnchorName = "com.apple/tideway.tun"`） |
| 系統受保護安裝根目錄 | `/Library/Application Support/XiliuLocal` | `/Library/Application Support/TidewayLocal` | `NativeLocalInstallation.swift:11`、`TidewayLaunchAgentManager.swift:81`、`package_local_self_use.py:25`、`package_local_update.py:29`、`validate_signed_app.py:64`、`Packaging/AppleDevelopment/local.tideway.native.tunhelper.plist:9` |
| Root 舊狀態檢查路徑 | `/Library/Application Support/Xiliu/NativeTUN` | `/Library/Application Support/Tideway/NativeTUN` | `NativeTUNPackage.swift:51`、`NativeLocalServiceAdmin.swift:21`、`package_local_self_use.py:146` |
| 使用者資料根目錄 | `~/Library/Application Support/XiliuNativeEditor` | `~/Library/Application Support/TidewayNativeEditor` | `Sources/TidewayApp/NativeProductEnvironment.swift:88`、`scripts/verify_tideway_overhaul_e2e.py:38` |
| OSLog / DispatchQueue / Notification / Keychain | `local.xiliu.*` | `local.tideway.*` | `NativeRuntimeOwner.swift:35,48`、`TidewayConfigCoordinator.swift:339-340`、`TidewayNetworkAwareness.swift:341`、`TidewayTUNWatchdogCoordinator.swift:1593`、`TidewaySingleInstanceGate.swift:16`、`ProfileStore.swift:15`、`EncryptedValues.swift:17`、`CoreNetworkHelpers.swift:1061`、`NativeNetworkOSCaptureSource.swift:35,59`、`NativeNetworkObservationProducer.swift:14` |
| UserDefaults Keys | `xiliu.tideway.nodeConnectivity.*` | `tideway.nodeConnectivity.*` | `Sources/TidewayApp/TidewayNodeConnectivity.swift:35-36` |
| `/Applications` 軟連結 | `/Applications/Xiliu.app` | `/Applications/Tideway.app` | `scripts/package_local_self_use.py:231`（並在 `postinstall` 若 `/Applications/Xiliu.app` 為指向 `XiliuLocal` 的舊 symlink 一併移除！） |

---

### 步驟 5：安全無損舊版 `Xiliu` → `Tideway` 就地升級與資料遷移

#### 5.1 系統安裝層：`scripts/package_local_self_use.py` `preinstall` 舊版 `Xiliu` 清理與統一備份裁剪

在 `package_local_self_use.py` 頂部集中宣告僅供遷移使用的常數：
```python
BASE = "/Library/Application Support/TidewayLocal"
SERVICE = "local.tideway.native.tunhelper"
DAEMON = "/Library/LaunchDaemons/" + SERVICE + ".plist"

LEGACY_BASE = "/Library/Application Support/XiliuLocal"
LEGACY_SERVICE = "local.xiliu.native.tunhelper"
LEGACY_DAEMON = "/Library/LaunchDaemons/" + LEGACY_SERVICE + ".plist"
LEGACY_APP_LINK = "/Applications/Xiliu.app"
```

在 `installer_scripts(..., initial=True)` 生成的 `preinstall` 中，於既有 `TidewayLocal` 升級邏輯之前加入舊版 `Xiliu` 遷移清理區塊（完全符合 POSIX `sh` 與 `set -eu`）：

```sh
# === Safe Legacy Xiliu -> Tideway In-Place Upgrade Cleanup ===
legacy_base='/Library/Application Support/XiliuLocal'
legacy_service='local.xiliu.native.tunhelper'
legacy_daemon='/Library/LaunchDaemons/local.xiliu.native.tunhelper.plist'
legacy_helper="$legacy_base/versions/current/Xiliu.app/Contents/Library/LaunchServices/NativeTUNHelper"
legacy_state="$legacy_base/State"

set +e
legacy_svc_out=$(/bin/launchctl print "system/$legacy_service" 2>&1)
legacy_svc_rc=$?
set -e

if [ -e "$legacy_base" ] || [ -L "$legacy_base" ] || [ -e "$legacy_daemon" ] || [ -L "$legacy_daemon" ] || [ "$legacy_svc_rc" != 113 ]; then
    # 1. Gracefully stop running legacy XiliuApp processes
    /usr/bin/pkill -TERM -f '^/Library/Application Support/XiliuLocal/.*/Contents/MacOS/XiliuApp$' 2>/dev/null || true
    wait_tries=0
    while [ "$wait_tries" -lt 25 ]; do
        if ! /usr/bin/pgrep -f '^/Library/Application Support/XiliuLocal/.*/Contents/MacOS/XiliuApp$' >/dev/null 2>&1; then break; fi
        /bin/sleep 0.2
        wait_tries=$((wait_tries + 1))
    done

    # 2. Cleanly disable/bootout legacy system/local.xiliu.native.tunhelper (triggers TUN network restore if active)
    if [ -d "$legacy_state" ] && [ ! -L "$legacy_state" ] && [ -f "$legacy_helper" ] && [ ! -L "$legacy_helper" ] && [ "$(/usr/bin/stat -f %u "$legacy_helper")" = 0 ]; then
        "$legacy_helper" --local-service-disable >/dev/null 2>&1 || /bin/launchctl bootout "system/$legacy_service" >/dev/null 2>&1 || true
    else
        /bin/launchctl bootout "system/$legacy_service" >/dev/null 2>&1 || true
    fi

    # 3. Flush legacy PF anchors if present (cover both v20.17 'xiliu.tun' and 'com.apple/xiliu.tun')
    /sbin/pfctl -a 'xiliu.tun' -F all >/dev/null 2>&1 || true
    /sbin/pfctl -a 'com.apple/xiliu.tun' -F all >/dev/null 2>&1 || true

    # 4. Move legacy XiliuLocal & legacy LaunchDaemon plist into timestamped backup (non-destructive)
    legacy_backup="/Library/Application Support/XiliuLocal.backup-$(/bin/date +%Y%m%d-%H%M%S)"
    if [ -e "$legacy_backup" ] || [ -L "$legacy_backup" ]; then
        idx=1
        while [ -e "${legacy_backup}-${idx}" ] || [ -L "${legacy_backup}-${idx}" ]; do idx=$((idx + 1)); done
        legacy_backup="${legacy_backup}-${idx}"
    fi
    /bin/mkdir -m 0755 "$legacy_backup"
    if [ -e "$legacy_base" ] || [ -L "$legacy_base" ]; then
        /bin/mv "$legacy_base" "$legacy_backup/XiliuLocal"
    fi
    if [ -e "$legacy_daemon" ] || [ -L "$legacy_daemon" ]; then
        /bin/mv "$legacy_daemon" "$legacy_backup/local.xiliu.native.tunhelper.plist.bak"
    fi
fi

# Remove stale /Applications/Xiliu.app ONLY if it is a symlink (never touch a user-copied real bundle)
if [ -L '/Applications/Xiliu.app' ]; then
    /bin/rm -f '/Applications/Xiliu.app' >/dev/null 2>&1 || true
fi
```

- **合併備份上限裁剪（`XiliuLocal.backup-*` + `TidewayLocal.backup-*` 合併僅保留最新 1 份！）**：
  ```sh
  kept_backups=0
  /bin/ls -1dt '/Library/Application Support/TidewayLocal.backup-'* '/Library/Application Support/XiliuLocal.backup-'* 2>/dev/null | while IFS= read -r old_backup; do
      [ -n "$old_backup" ] || continue
      [ -d "$old_backup" ] && [ ! -L "$old_backup" ] || continue
      kept_backups=$((kept_backups + 1))
      if [ "$kept_backups" -le 1 ]; then continue; fi
      case "$old_backup" in
          '/Library/Application Support/TidewayLocal.backup-'?*|'/Library/Application Support/XiliuLocal.backup-'?*)
              /bin/chmod -RN "$old_backup" >/dev/null 2>&1 || true
              /bin/rm -rf "$old_backup" >/dev/null 2>&1 || true
              ;;
      esac
  done
  ```
- **安全保證**：上述腳本保證舊版使用者從 v20.17 直接點擊新版 `Tideway-local-install-*.pkg` 即可一次完成無痛切換，不殘留衝突的舊 LaunchDaemon、不殘留孤兒 PF 規則、不殘留雙份 `/Applications` 入口，且系統裡最多只保留最新 1 份備份！

#### 5.2 使用者資料層：新增隔離墊片 `Sources/TidewayApp/LegacyXiliuMigration.swift`

建立獨立單檔 `Sources/TidewayApp/LegacyXiliuMigration.swift`，集中收納所有使用者層舊版 `Xiliu` 遷移邏輯，並於 `NativeProductApplication.run()`（`Sources/TidewayApp/NativeProductApplication.swift:30`，取得 `dataRoot` 與建立 `TidewaySingleInstanceGate` **之前**）同步呼叫一次：

```swift
import Darwin
import Foundation

/// Isolated one-shot non-destructive migration shim from legacy `Xiliu` user state
/// (`~/Library/Application Support/XiliuNativeEditor`, UserDefaults, user LaunchAgent,
/// and legacy backup/tool file markers) to `Tideway`.
///
/// This file is the SOLE Swift source file allowed to reference `Xiliu`/`xiliu`
/// after WP-14 rebrand (enforced by `scripts/remote_static_verify.py --post-rebrand`).
enum LegacyXiliuMigration {
    static let legacyDataRootName = "XiliuNativeEditor"
    static let legacyAutostartLabel = "local.xiliu.app.autostart"
    static let legacyToolResultExtension = ".xiliu-result"
    static let legacyDocumentBackupDomain = Data("XiliuNativeData-v1".utf8)
    static let legacyToolOutputBackupDomain = Data("XiliuNativeSelectedToolOutput-v1".utf8)

    private static let legacyUserDefaultsKeyMap: [(oldKey: String, newKey: String)] = [
        ("xiliu.tideway.nodeConnectivity.timeoutSeconds", "tideway.nodeConnectivity.timeoutSeconds"),
        ("xiliu.tideway.nodeConnectivity.sortNodesByLatency", "tideway.nodeConnectivity.sortNodesByLatency"),
    ]

    struct Result: Equatable, Sendable {
        var migratedDataRoot: Bool = false
        var migratedUserDefaultsCount: Int = 0
        var cleanedLegacyLaunchAgent: Bool = false
    }

    @discardableResult
    static func migrateIfNeeded(
        appSupportDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true),
        launchAgentsDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true),
        defaults: UserDefaults = .standard,
        runLaunchctl: Bool = true
    ) -> Result {
        var result = Result()
        let fm = FileManager.default
        let legacyRoot = appSupportDirectory.appendingPathComponent(legacyDataRootName, isDirectory: true)
        let targetRoot = appSupportDirectory.appendingPathComponent("TidewayNativeEditor", isDirectory: true)

        // 1. Atomic same-volume rename of user data root ONLY when target does not yet exist.
        //    Refuse symlink sources; never overwrite or delete an existing TidewayNativeEditor.
        var legacyStat = stat()
        var targetStat = stat()
        let hasLegacy = lstat(legacyRoot.path, &legacyStat) == 0 && (legacyStat.st_mode & S_IFMT) == S_IFDIR
        let hasTarget = lstat(targetRoot.path, &targetStat) == 0
        if hasLegacy && !hasTarget {
            do {
                try fm.moveItem(at: legacyRoot, to: targetRoot)
                result.migratedDataRoot = true
            } catch {
                // Non-destructive fallback: leave legacyRoot untouched so no user data is ever lost.
            }
        }

        // 2. Migrate legacy UserDefaults keys only if new key is unset.
        for (oldKey, newKey) in legacyUserDefaultsKeyMap {
            if defaults.object(forKey: newKey) == nil, let oldValue = defaults.object(forKey: oldKey) {
                defaults.set(oldValue, forKey: newKey)
                result.migratedUserDefaultsCount += 1
            }
        }

        // 3. Migrate legacy per-user autostart LaunchAgent plist if present.
        let legacyPlist = launchAgentsDirectory.appendingPathComponent("\(legacyAutostartLabel).plist")
        var plistStat = stat()
        if lstat(legacyPlist.path, &plistStat) == 0 && (plistStat.st_mode & S_IFMT) == S_IFREG {
            if runLaunchctl {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
                proc.arguments = ["bootout", "gui/\(getuid())/\(legacyAutostartLabel)"]
                proc.standardOutput = Pipe()
                proc.standardError = Pipe()
                try? proc.run()
                proc.waitUntilExit()
            }
            try? fm.removeItem(at: legacyPlist)
            result.cleanedLegacyLaunchAgent = true
        }

        return result
    }
}
```

- **掛接點（`Sources/TidewayApp/NativeProductApplication.swift:29-31`）**：
  ```swift
  @MainActor enum NativeProductApplication {
      static func run() {
          LegacyXiliuMigration.migrateIfNeeded()
          let dataRoot = NativeProductEnvironment.dataRoot
          // ... 後續單實例鎖與 App 啟動完全不變 ...
  ```
- **新增遷移單元測試 `Tests/TidewayAppTests/LegacyXiliuMigrationTests.swift`**（採 `APFSCoWTestSupport.makeIsolatedTempDir` + `defer removeTreeForce`，完全不碰真實 `~/Library`）：
  1. 當舊 `XiliuNativeEditor` 存在且新 `TidewayNativeEditor` 不存在時，驗證原子搬移成功且內部文件／歷史快照 100% 完整保留。
  2. 當新 `TidewayNativeEditor` 已存在時，驗證**絕不覆寫**也不刪除舊目錄（`migratedDataRoot == false`）。
  3. 當舊 `XiliuNativeEditor` 是符號連結時，驗證拒絕跟隨搬移（安全不變量）。
  4. 驗證舊 `UserDefaults` 鍵無損搬移至新鍵（且不覆蓋使用者已在 `Tideway` 設定的新值）。
  5. 驗證舊 `local.xiliu.app.autostart.plist` 在 `runLaunchctl: false` 隔離模式被乾淨移除。

---

### 步驟 6：啟用 `--post-rebrand` 嚴格靜態門檻與更新 `AGENTS.md`

1. 執行 `python3 scripts/remote_static_verify.py --post-rebrand`，針對任何殘留的 `xiliu`/`Xiliu`（白名單外）逐一清理直至 0 errors！
2. 確認 `scripts/verify_tideway_overhaul_e2e.py`、`scripts/configure_development_team.py`、`scripts/prepare_development_candidate.py`、`scripts/package_core_candidate.py`、`scripts/product_core.py`、`scripts/refresh_tun_signing_pins.py` 等輔助腳本中的路徑、檔名與 Bundle ID 也已全數切換為 `Tideway` / `local.tideway.*`。
3. 確認 `AGENTS.md` 若有指明現行常駐規則路徑（如 `Xiliu.app` → `Tideway.app`、`local-delivery-surge-...` 歷史備註維持原歷史日期記錄不改歷史事實，新段落加註 2026-12-01 已正式更名 `Tideway`）。

---

## 4. 遠端 Linux ARM64 靜態自檢指令

```bash
# 1. 執行終極 --post-rebrand 全倉靜態門檻（零 xiliu 殘留 + 零 surge + 全腳本語法 + 全 plist/JSON + Package.swift）
python3 scripts/remote_static_verify.py --post-rebrand

# 2. 驗證中文品牌「汐流」完好保留於 Info.plist 生成與主視窗／About 面板
grep -rn '汐流' Sources/TidewayApp/NativeProductApplication.swift scripts/package_release_candidate.py scripts/prepare_xcode_signing_bundle.py

# 3. 驗證 preinstall / postinstall（含舊 Xiliu 升級清理 + 合併備份裁剪 + AFSC）POSIX sh -n 語法與順序
python3 -c '
import tempfile, subprocess, sys
from pathlib import Path
sys.path.insert(0, "scripts")
import package_local_self_use as mod

with tempfile.TemporaryDirectory() as td:
    d = Path(td) / "scripts"
    fake_id = {"sha256": "0"*64, "cdhash": "a"*40, "mode": "development", "team": "6358D94W6V"}
    mod.installer_scripts(d, "current", fake_id, "1"*64, "finalize", initial=True)
    pre = (d / "preinstall").read_text()
    post = (d / "postinstall").read_text()
    assert "local.xiliu.native.tunhelper" in pre, "preinstall must cleanly bootout legacy Xiliu daemon"
    assert "com.apple/xiliu.tun" in pre and "xiliu.tun" in pre, "preinstall must flush legacy PF anchors"
    assert "TidewayLocal.backup-" in pre and "XiliuLocal.backup-" in pre, "preinstall must prune combined legacy+new backups"
    assert "Tideway.app" in post and "/Applications/Tideway.app" in post
    assert post.index("apply_afsc_compression") < post.index("--local-service-finalize")
    subprocess.run(["/bin/sh", "-n", str(d / "preinstall")], check=True)
    subprocess.run(["/bin/sh", "-n", str(d / "postinstall")], check=True)
    print("OK: Tideway installer scripts & legacy Xiliu migration verified")
'

# 4. 確認 Go module 已更名為 local.tideway/nativeworker 且無舊 module 匯入殘留
head -n 3 NativeCoreWorker/go.mod
grep -rn 'local\.xiliu/nativeworker' NativeCoreWorker/ scripts/ && exit 1 || echo "OK: Go module completely rebranded"
```

---

## 5. 本機 macOS 編譯與實機驗收清單

拉回本機 Mac 後由本機代理執行完整端對端建置、測試、簽署與交付（所有建置與測試一律透過 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 或改名後鎖腳本執行）：

1. **靜態閘門複檢**：`python3 scripts/remote_static_verify.py --post-rebrand` 回傳 `[PASS]`。
2. **重編統一 Go 核心（`local.tideway/nativeworker`）**：
   `python3 scripts/build_patched_core.py --team 6358D94W6V --update-product-core`
   - 驗證 `Vendor/tideway-core-1.14.2/NativeCoreWorker` 可執行 `--version` 與 `--mode cli version`，且 `go test ./...` 全數通過。
3. **重編 Swift Release 與全量單元測試**：
   - `swift build -c release`（確認 `-Osize` + `-Wl,-dead_strip` 生效，`TidewayApp`/`NativeRuntimeAgent`/`NativeTUNHelper`/`ScriptWorker` 皆編譯成功）。
   - `swift test`（全部 6 個 `Tideway*Tests` target，含 `LegacyXiliuMigrationTests` 與 WP-13 所有 `V21*Tests`，100% 綠燈）。
4. **封裝、Pre-Sign Strip、Apple Development 簽署與唯讀驗證**：
   - `python3 scripts/package_release_candidate.py --products .build/release --app-version 21.0`
   - `python3 scripts/prepare_xcode_signing_bundle.py --overwrite`
   - 呼叫本機 Xcode Apple Development 憑證執行 6 步循序簽署（`Sign-TidewayApp`）。
   - `python3 scripts/validate_signed_app.py --mode signed --expected-team 6358D94W6V --app ...` 回傳 `PASS`（0 errors，確認 5 個元件皆為 `local.tideway.*`、無 `native-sing-box`、Hardened Runtime 全綠、無 `disable-library-validation`）。
5. **產出最終可安裝本機 `.pkg` 交付包**：
   - `python3 scripts/package_local_self_use.py --signing-mode development --expected-team 6358D94W6V --signed-app <signed_app> --destination <delivery_dir>`
   - 產出 `Tideway-local-install-v21.0.pkg`（驗證 `pbzx` 壓縮與體積 ~18–24 MiB）。
6. **使用者本機就地升級實機驗收（由使用者親自執行或另行授權）**：
   - 確認舊版 `Xiliu` 安裝與 `~/Library/Application Support/XiliuNativeEditor` 存在時，執行 `sudo installer -pkg Tideway-local-install-v21.0.pkg -target /`。
   - 確認 `local.xiliu.native.tunhelper` 已卸載、`local.tideway.native.tunhelper` 正常運作、`/Library/Application Support/` 下 `*.backup-*` 總數 <= 1、AFSC 生效、`Tideway.app` 啟動後無痛接管既有節點／訂閱／規則配置、TUN 啟停與 PF Anchor `com.apple/tideway.tun` 全部正常、介面中文仍顯示「汐流」。

---

## 6. 完成交接與提交規範

- 確認 `python3 scripts/remote_static_verify.py --post-rebrand` 退出碼為 0 且 `git status` 無未追蹤雜檔。
- 使用標準提交訊息：
  ```bash
  git add -A
  git commit -m "refactor(brand): complete atomic rebrand from Xiliu to Tideway with safe legacy upgrade and data migration"
  ```
- 完成後於主進度表將 `WP-14` 狀態標記為 `DONE (REMOTE STATIC VERIFIED — READY FOR LOCAL MAC PULL & RELEASE)`，通知協調器進行本機 Mac 拉取、編譯、全量測試、Apple Development 簽署與 `Tideway-local-install-v21.0.pkg` 交付。
