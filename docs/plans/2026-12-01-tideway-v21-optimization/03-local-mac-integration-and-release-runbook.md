# 本機 macOS 整合編譯、存量遷移驗證、簽署與發佈操作手冊

> **使用時機**：遠端 ARM64 Linux VPS 上的 Antigravity 已完成 `WP-01` ~ `WP-14` 並推送至 `origin/feat/tideway-v21-upgrade` 後，回到本機 macOS（`/Volumes/My Shared Files/項目/macos代理`）執行本手冊，完成最終編譯排錯、實機驗證、Apple Development 簽署與可安裝 `.pkg` 交付。

---

## 0. 前置保護與離線快取檢查（絕對優先）

拉取遠端分支前，確認本機保留的離線快取與既有安裝包完好無損：

```bash
cd '/Volumes/My Shared Files/項目/macos代理'
git fetch origin
git status --short
ls -ld Vendor/go-modules Vendor/xiliu-core-1.14.2 Xiliu-local-install-v20.17.pkg
```

切換並檢出遠端完成之分支（`.gitignore` 已保護 `Vendor/go-modules/` 等離線快取不被覆蓋或刪除）：

```bash
git checkout -B feat/tideway-v21-upgrade origin/feat/tideway-v21-upgrade
git log --max-count=20 --oneline
```

核對 `docs/plans/2026-12-01-tideway-v21-optimization/README.md` 中 `WP-01` ~ `WP-14` 皆為 `DONE_REMOTE`，先跑一次快速總靜態掃描：

```bash
python3 scripts/remote_static_verify.py --post-rebrand
```

---

## 1. 編譯與本機除錯（全數透過建置鎖與 APFS 暫存執行）

> **硬性紀律**：本專案位於 VirtioFS 共享掛載，**所有 `go` 與 `swift` 建置／測試一律經由建置鎖腳本執行**（自動落盤至本機 APFS 並截斷 PTY 輸出，防範 `language_server` `O(N²)` 磁碟寫入風暴）。
> 若 `WP-14` 已將 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 同步相容或移至 `/tmp/tideway-shared-scratch/with_build_lock.sh`，請使用實際存在之鎖腳本路徑（以下以 `LOCK_SH` 表示）。

```bash
LOCK_SH="/tmp/tideway-shared-scratch/with_build_lock.sh"
[ -x "$LOCK_SH" ] || LOCK_SH="/tmp/xiliu-shared-scratch/with_build_lock.sh"
```

### 1.1 編譯 Go `NativeCoreWorker`（含 CLI 合併與全部 Darwin CGO）

```bash
"$LOCK_SH" python3 scripts/build_patched_core.py
```

驗證重點：
- `NativeCoreWorker` 成功編出且 `NativeCoreWorker --version`、`NativeCoreWorker --mode cli version` 正常回傳。
- 不再需要重複的 `native-sing-box` 執行檔（由 `WP-10` 合併）。
- 若有任何 CGO / Objective-C（`trust_darwin.m`、`protected_installation_darwin.h`、`connection_owner_darwin.c`）編譯誤差，優先逐一核對 `WP-01`、`WP-02`、`WP-07`、`WP-10`、`WP-14` 的單一 Commit（可快速 `git show <sha>` 定位）。

### 1.2 編譯 Swift 6 全產品目標（Release 含 `-Osize` / `-dead_strip`）

```bash
"$LOCK_SH" swift build --scratch-path /tmp/tideway-swift-build -c release
```

編譯通過後立即執行 Mach-O 依賴紅線核檢（確認無頭守護進程徹底擺脫 `AppKit` / `Metal` / `QuartzCore` / `UserNotifications`）：

```bash
for bin in NativeTUNHelper NativeRuntimeAgent ScriptWorker; do
  echo "=== otool -L $bin ==="
  otool -L "/tmp/tideway-swift-build/release/$bin" | grep -E 'AppKit|Metal|QuartzCore|CoreImage|UserNotifications' || echo "CLEAN: no GUI frameworks"
done
```

預期：`NativeTUNHelper`、`NativeRuntimeAgent`、`ScriptWorker` 全部回報 **`CLEAN: no GUI frameworks`**，且 `NativeTUNHelper` 不依賴任何非系統 `.dylib`。

---

## 2. 單元測試、競態檢查與壓力測試

### 2.1 Go 單元測試（遵守單次 `-race` I/O 預算）

先針對改動子套件快速驗證無 `-race` 測試，全部綠燈後定稿單次執行 `-race -ldflags=-w`：

```bash
"$LOCK_SH" bash -lc 'cd NativeCoreWorker && go test ./internal/platform/... ./internal/ownedtun/... ./internal/parent/... ./internal/session/... ./internal/wire/...'
"$LOCK_SH" bash -lc 'cd NativeCoreWorker && go test -race -ldflags=-w ./internal/platform/... ./internal/ownedtun/... ./internal/parent/... ./internal/session/... ./internal/wire/...'
```

### 2.2 Swift 6 單元測試（含 >32 MiB 串流壓測與雙次 Apply/Rollback 測試）

```bash
"$LOCK_SH" swift test --scratch-path /tmp/tideway-swift-build
```

確認必過專項：
- `SubscribeLog` 與已關閉連線環形緩衝上限（≤ 4 MiB / 3,000–4,000 筆）、修剪前流量守恆結算、單調序號與 >32 MiB 壓測。
- 交易式 `apply` 失敗回滾、pre-dispatch 異常釋放 `pending`/`tunCoreClaim`、連續二次 `apply` 與看門狗自癒測試。
- `LegacyXiliuMigration`（`XiliuNativeEditor` → `TidewayNativeEditor` 與 `xiliu-fakeip-state.json` → `tideway-fakeip-state.json`）無損遷移測試。
- 確認所有測試暫存目錄於退出後自動清理（零殘留 `/tmp` 垃圾）。

---

## 3. 真實存量資料 `/tmp` 副本升級遷移與完整啟動管線實測

> **嚴禁以空白目錄測試代替存量升級實測（RSI 高危先驗卡）**！

1. 將本機真實 `~/Library/Application Support/XiliuNativeEditor` 複製至 `/tmp/tideway-stateful-upgrade-test`（APFS `cp -cR` 零放大寫入，結束後移除）。
2. 在隔離測試環境指向該 `/tmp` 副本，完整跑完：
   - 首次啟動自動非破壞性遷移 `XiliuNativeEditor` → `TidewayNativeEditor`；
   - 驗證原本的配置檔、節點、訂閱、流量統計與規則集 100% 保留；
   - 完整跑通實際啟動協調入口：`ensurePureTUNConfigurationAndStart` → `syncAndReload` → `check` → `apply`（含 provenance / digest 校驗與跨 `st_dev` 變更路徑）。

---

## 4. 封裝、本機 Apple Development 簽署與唯讀驗證（永久工作流規則）

依 `AGENTS.md`（2026-11-22 永久規則），測試全綠後直接完成封裝、本地 Apple Development 憑證簽署、`validate_signed_app.py` 唯讀驗證，產出最終可安裝 `Tideway-local-install-*.pkg`：

```bash
# 1. 產出待簽署 Bundle（含 strip、圖示最佳化、無 duplicate native-sing-box）
"$LOCK_SH" python3 scripts/prepare_xcode_signing_bundle.py

# 2. 本機 Apple Development 憑證簽署（透過既有簽署流程，不讀取原始私鑰）
"$LOCK_SH" bash scripts/xcode_sign_step.sh

# 3. 唯讀嚴格驗簽（Team ID / Bundle ID / CDHash / Library Validation / 零 surge / 無多餘 binary）
"$LOCK_SH" python3 scripts/validate_signed_app.py

# 4. 封裝最終本機交付 .pkg（pbzx LZMA + preinstall 備份保留 1 份 + 舊 Xiliu 服務卸載 + postinstall AFSC）
"$LOCK_SH" python3 scripts/package_local_self_use.py
```

驗證成品：
- 確認產出 `Tideway-local-install-v*.pkg` 存在且體積顯著縮減（預期 ~18–24 MiB，對比舊 `v20.17` 69.9 MiB）。
- 確認 `.pkg` 內 `preinstall` 包含卸載舊 `local.xiliu.native.tunhelper`、清理舊 `com.apple/xiliu.tun` PF anchor 與保留最新 1 份備份邏輯；`postinstall` 於 `--local-service-finalize` 前執行 `ditto -x --hfsCompression`。
- **實際系統安裝（`sudo installer -pkg ... -target /`）與系統網路接管由使用者親自執行或另行授權**。

---

## 5. 使用者實機安裝後之前後實測對照表（填寫驗證結果）

安裝新 `.pkg` 並啟動 Tideway（汐流）後，於本機終端機執行以下唯讀觀測命令，與優化前基線對照：

```bash
# 1. 四進程 CPU 與 RSS（關窗待機 60 秒後量測）
ps -axo pid,ppid,user,%cpu,rss,vsz,time,comm | grep -E 'Tideway|NativeCoreWorker|NativeTUNHelper|NativeRuntimeAgent' | grep -v grep

# 2. 實際磁碟佔用（含 AFSC 實體區塊與備份目錄）
du -sh /Library/Application\ Support/TidewayLocal* /Library/Application\ Support/XiliuLocal* 2>/dev/null
du -sh ~/Library/Application\ Support/TidewayNativeEditor* 2>/dev/null

# 3. 確認舊 Xiliu LaunchDaemon 已卸載、新 Tideway 服務正常且 ProcessType=Interactive
sudo launchctl print system/local.xiliu.native.tunhelper 2>&1 | head -n 5
sudo launchctl print system/local.tideway.native.tunhelper 2>&1 | grep -E 'state|pid|ProcessType'

# 4. 確認無每 8 秒 /sbin/pfctl spawn 與真實實體記憶體（phys_footprint）
footprint $(pgrep -f 'TidewayApp|NativeCoreWorker|NativeTUNHelper|NativeRuntimeAgent' | tr '\n' ' ')
```

全部指標驗證通過後，更新 `README.md` 所有工作包為 `VERIFIED_LOCAL`，將 `feat/tideway-v21-upgrade` 合併回 `main` 並推送，再視實測體感決定是否開啟 Phase 3！
