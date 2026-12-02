# WP-13：遠端靜態驗證閘門與 Go / Swift 完整回歸測試套件

| 欄位 | 內容 |
| :--- | :--- |
| **WP ID** | `WP-13` |
| **所屬階段 (Phase)** | Phase 4 — 靜態品質門檻與雙端回歸測試覆蓋 |
| **前置依賴 (Dependencies)** | `WP-07`、`WP-08`、`WP-09`、`WP-10`、`WP-11`、`WP-12`（所有核心、傳輸、App 優化與打包改動完成） |
| **下游依賴 (Downstream)** | `WP-14`（全面更名 Tideway 與 `--post-rebrand` 靜態門檻啟用） |
| **執行分支 (Branch)** | `feat/tideway-v21-upgrade` |
| **標準提交訊息 (Commit Message)** | `test(v21): add remote static verifier and Go/Swift regression test suites for v21 optimizations` |
| **目前狀態 (Status)** | `DONE_REMOTE` |

---

## 1. 任務目標與設計原則

### 1.1 雙層驗證架構
由於遠端 Linux ARM64 VPS 無 macOS SDK 與 Swift/darwin cgo 編譯器，本工作包建立「**遠端零編譯靜態閘門 + 本機 macOS 完整 Go/Swift 回歸測試**」雙層防線：
1. **新增 `scripts/remote_static_verify.py`**：可在 Linux ARM64 VPS 直接以 Python 3 stdlib 執行，毫秒級攔截語法錯誤、macOS 14+ 禁用 API（`@Observable` / `import Observation`）、async 語境禁用 `DispatchSemaphore`、無頭守護程序誤引入 `AppKit`/`UserNotifications`、殘留 `surge` 字樣、`Package.swift` 目標缺漏、`.plist`/JSON 格式錯誤、跨檔案 Manifest 與 `preinstall`/`postinstall` 契約漂移，並預留 `--post-rebrand` 參數供 `WP-14` 啟用零 `xiliu` 掃描。
2. **Go 回歸測試補齊（`NativeCoreWorker/**/*_test.go`）**：為 WP-01..WP-10 所有 Go 核心優化補齊確定性單元測試，覆蓋 `tun_owner_darwin`、`rawfile` poller、`trust_darwin` 去重快取、`fakeip_storage` debounce 持久化、`engine` 單次解析 reload、`connectivity` 並發上限、`NativeCoreWorker --mode cli` 全子命令分派與 `find_process` 雙路徑歸屬。
3. **Swift Testing 回歸測試補齊（`Tests/**/*Tests.swift`）**：沿用專案 Swift 6 `import Testing`（`@Suite` / `@Test` / `#expect` / `#require`）與 `APFSCoWTestSupport` 規範，補齊觀測批次化 + >32 MiB 環形緩衝與單調序號壓測、Watchdog 事件驅動 + 連續雙重套用／回復釋放鎖測試、`WorkspaceStore` 批次保存與歷史上限測試、CST 批次訂閱更新測試，並同步對齊 WP-10 單一核心 `Helpers/NativeCoreWorker` 測試夾具。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 測試隔離與磁碟保護紅線（必須嚴格遵守）
- **APFS CoW 零寫入與退出即焚**：所有涉及複製 `NativeCoreWorker`、`ScriptWorker.app` 或 `.app` bundle 的 Swift 測試**一律必須**透過 `Tests/XiliuTestSupport/APFSCoWTestSupport.swift` 的 `APFSCoWTestSupport.makeIsolatedTempDir(suite:label:)` 與 `cloneExecutable` / `cloneFile` 執行（禁止手動 `FileManager.copyItem` 複製大型二進位或呼叫 `fsync`），且每個測試函式皆須在首行綁定：
  ```swift
  let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "...", label: "...")
  defer { APFSCoWTestSupport.removeTreeForce(dir) }
  ```
- **背景無干擾規則**：所有測試一律 headless 執行，**絕不**呼叫 `NSApp.activate`、彈出視窗或修改本機系統代理／DNS／路由／`/Library` 路徑。
- **Swift Testing 防 `Mirror` 反射暴吐**：測試斷言大型狀態物件（如 `NativeAppWorkspace`、`NativeEditorController`）前，**必須**先將待斷言純量值（`Int`、`Bool`、`String`、`UUID`）抽成區域變數再傳入 `#expect(...)`，禁止直接把整個 controller/workspace 放進 `#expect` 表達式。
- **平台目標底線**：`Package.swift` 固定 `.macOS(.v13)`，所有測試與產品碼均嚴禁使用 macOS 14+ API（`@Observable`、`import Observation` 等）。

### 2.2 嚴禁更動邊界
- 本工作包仍維持 `Xiliu*` target 與目錄名稱（待 `WP-14` 全面更名 `Tideway*`）；新增的獨立測試檔與型別名稱可使用 `V21*` 或 `TidewayV21*` 命名。
- 不修改任何已通過的現有安全負例斷言。

---

## 3. 逐檔逐程式碼區塊改動規格

### 3.1 新增遠端靜態驗證工具：`scripts/remote_static_verify.py`

建立可於 Linux ARM64 與 macOS 雙端執行的獨立 Python 3 stdlib 驗證腳本 `scripts/remote_static_verify.py`，退出碼 `0` 代表全數通過、非 `0` 代表任一門檻失敗（並支援 `--json` 與 `--post-rebrand`）：

```python
#!/usr/bin/env python3
"""Cross-platform static verification gate runnable on Linux ARM64 VPS and macOS.

Checks:
1. Python syntax (`py_compile`) across all `scripts/**/*.py`.
2. JSON and XML `.plist` / `.entitlements` syntax across `Packaging/`, `Resources/`, `Vendor/`.
3. `Package.swift` target/directory existence and macOS 13.0 platform floor.
4. Forbidden macOS 14+ APIs (`@Observable`, `import Observation`) in `Sources/` & `Tests/`.
5. Forbidden `DispatchSemaphore` usage inside `async` Swift functions/actors.
6. Forbidden GUI imports (`import AppKit`, `import SwiftUI`, `import UserNotifications`) in headless targets
   (`NativeRuntimeAgent`, `NativeTUNHelper`, `ScriptWorker`, `XiliuCore`/`TidewayCore`, `XiliuNativeDocument`/`TidewayNativeDocument`, `XiliuNativeTransport`/`TidewayNativeTransport`).
7. Zero `surge` brand references across `Sources/`, `Tests/`, `NativeCoreWorker/`, `scripts/`, `Packaging/`.
8. Cross-file packaging & manifest consistency (no duplicate `Resources/native-sing-box`, `pbzx` flags,
   AFSC before `--local-service-finalize`, backup cap, `ProcessType=Interactive`, no `disable-library-validation`).
9. Optional `--post-rebrand` gate (enabled in WP-14): zero `xiliu`/`Xiliu` references outside the
   explicit legacy-migration shim, historical docs, and upgrade-migration tests.
"""
from __future__ import annotations

import argparse
import json
import plistlib
import py_compile
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SKIP_DIRS = {".git", ".build", ".backups", "_cold_archive_20261114", "go-modules", "evidence", "__pycache__"}

HEADLESS_SOURCE_TARGETS = {
    "NativeRuntimeAgent",
    "NativeTUNHelper",
    "ScriptWorker",
    "XiliuCore",
    "TidewayCore",
    "XiliuNativeDocument",
    "TidewayNativeDocument",
    "XiliuNativeValidation",
    "TidewayNativeValidation",
    "XiliuNativeTransport",
    "TidewayNativeTransport",
}

FORBIDDEN_GUI_IMPORTS_RE = re.compile(r"^\s*import\s+(AppKit|SwiftUI|UserNotifications)\b", re.MULTILINE)
FORBIDDEN_MACOS14_RE = re.compile(r"(^\s*import\s+Observation\b|@Observable\b)", re.MULTILINE)
SURGE_RE = re.compile(r"\bsurge\b", re.IGNORECASE)
XILIU_RE = re.compile(r"xiliu", re.IGNORECASE)

# Explicit allowlist for --post-rebrand legacy migration shim and tests
POST_REBRAND_ALLOW_SUBSTRINGS = (
    "LegacyXiliuMigration.swift",
    "LegacyXiliuMigrationTests.swift",
    "remote_static_verify.py",
)


def iter_files(base: Path, suffixes: tuple[str, ...]) -> list[Path]:
    if not base.exists():
        return []
    out: list[Path] = []
    for path in sorted(base.rglob("*")):
        if any(part in SKIP_DIRS for part in path.parts):
            continue
        if path.is_file() and path.suffix in suffixes:
            out.append(path)
    return out


def check_python_scripts(errors: list[str]) -> int:
    files = iter_files(ROOT / "scripts", (".py",))
    for f in files:
        try:
            py_compile.compile(str(f), doraise=True)
        except py_compile.PyCompileError as exc:
            errors.append(f"py_compile failed for {f.relative_to(ROOT)}: {exc}")
    return len(files)


def check_json_and_plists(errors: list[str]) -> tuple[int, int]:
    json_count = 0
    for directory in ("Packaging", "Resources", "Vendor"):
        for f in iter_files(ROOT / directory, (".json",)):
            json_count += 1
            try:
                json.loads(f.read_text(encoding="utf-8"))
            except Exception as exc:
                errors.append(f"Invalid JSON {f.relative_to(ROOT)}: {exc}")

    plist_count = 0
    for f in iter_files(ROOT / "Packaging", (".plist", ".entitlements")):
        plist_count += 1
        try:
            data = plistlib.loads(f.read_bytes())
        except Exception as exc:
            errors.append(f"Invalid plist {f.relative_to(ROOT)}: {exc}")
            continue
        if f.name.endswith("tunhelper.plist"):
            if data.get("ProcessType") != "Interactive":
                errors.append(f"{f.relative_to(ROOT)} ProcessType must be 'Interactive', got {data.get('ProcessType')!r}")
        if f.suffix == ".entitlements" and "com.apple.security.cs.disable-library-validation" in data:
            errors.append(f"Forbidden disable-library-validation in {f.relative_to(ROOT)}")
    return json_count, plist_count


def check_package_swift(errors: list[str]) -> None:
    pkg_path = ROOT / "Package.swift"
    if not pkg_path.is_file():
        errors.append("Missing Package.swift")
        return
    text = pkg_path.read_text(encoding="utf-8")
    if ".macOS(.v13)" not in text:
        errors.append("Package.swift must keep platforms: [.macOS(.v13)]")
    if "-Osize" not in text or "-Wl,-dead_strip" not in text:
        errors.append("Package.swift missing Release -Osize or -Wl,-dead_strip settings")

    # Verify every declared target has an existing source directory
    for match in re.finditer(r'\.(?:target|executableTarget|testTarget)\s*\(\s*name:\s*"([^"]+)"([^)]*)\)', text, re.DOTALL):
        name, body = match.group(1), match.group(2)
        path_match = re.search(r'path:\s*"([^"]+)"', body)
        if path_match:
            target_dir = ROOT / path_match.group(1)
        elif ".testTarget" in match.group(0):
            target_dir = ROOT / "Tests" / name
        else:
            target_dir = ROOT / "Sources" / name
        if not target_dir.is_dir():
            errors.append(f"Package.swift target {name!r} directory missing: {target_dir.relative_to(ROOT)}")


def check_swift_invariants(errors: list[str]) -> int:
    swift_files = iter_files(ROOT / "Sources", (".swift",)) + iter_files(ROOT / "Tests", (".swift",))
    for f in swift_files:
        rel = f.relative_to(ROOT).as_posix()
        text = f.read_text(encoding="utf-8", errors="replace")
        if FORBIDDEN_MACOS14_RE.search(text):
            errors.append(f"Forbidden macOS 14+ Observation/@Observable API in {rel}")

        # Headless target GUI import check
        parts = f.relative_to(ROOT).parts
        if len(parts) >= 2 and parts[0] == "Sources" and parts[1] in HEADLESS_SOURCE_TARGETS:
            m = FORBIDDEN_GUI_IMPORTS_RE.search(text)
            if m:
                errors.append(f"Forbidden GUI import {m.group(1)!r} in headless target file {rel}")

        # Conservative check: DispatchSemaphore inside async function body (only flag in Sources/)
        if parts[0] == "Sources" and "DispatchSemaphore" in text:
            for m in re.finditer(r"func\s+[A-Za-z0-9_]+\s*\([^)]*\)\s*(?:async\s*(?:throws\s*)?)->|func\s+[A-Za-z0-9_]+\s*\([^)]*\)\s*async\b", text):
                # Inspect up to 120 lines after async func header (heuristic boundary)
                snippet = text[m.start() : m.start() + 3000]
                if "async" in m.group(0) and "DispatchSemaphore" in snippet and ".wait(" in snippet:
                    errors.append(f"Potential DispatchSemaphore.wait inside async function in {rel}")
                    break
    return len(swift_files)


def check_zero_surge(errors: list[str]) -> None:
    scan_roots = ("Sources", "Tests", "NativeCoreWorker", "scripts", "Packaging")
    exts = (".swift", ".go", ".h", ".m", ".c", ".py", ".plist", ".entitlements", ".xcconfig")
    for root_name in scan_roots:
        for f in iter_files(ROOT / root_name, exts):
            rel = f.relative_to(ROOT).as_posix()
            if rel == "scripts/remote_static_verify.py":
                continue
            text = f.read_text(encoding="utf-8", errors="replace")
            for idx, line in enumerate(text.splitlines(), 1):
                if SURGE_RE.search(line):
                    errors.append(f"Forbidden 'surge' reference at {rel}:{idx}")
                    break


def check_manifest_and_pkg_consistency(errors: list[str]) -> None:
    # 1. Verify no duplicate Resources/native-sing-box in active runtime/signing specs
    for rel in (
        "scripts/package_release_candidate.py",
        "scripts/prepare_xcode_signing_bundle.py",
        "scripts/package_local_self_use.py",
        "Sources/XiliuNativeTransport/Server.swift",
        "Sources/TidewayNativeTransport/Server.swift",
    ):
        p = ROOT / rel
        if p.is_file() and "Resources/native-sing-box" in p.read_text(encoding="utf-8"):
            errors.append(f"Stale Resources/native-sing-box reference remains in {rel}")

    # 2. Verify pbzx flags & AFSC/backup-cap ordering in package_local_self_use.py
    pkg_script = ROOT / "scripts/package_local_self_use.py"
    if pkg_script.is_file():
        src = pkg_script.read_text(encoding="utf-8")
        for token in ('"--min-os-version"', '"13.0"', '"--compression"', '"latest"', "ditto -x --hfsCompression", "kept_backups"):
            if token not in src:
                errors.append(f"scripts/package_local_self_use.py missing required WP-12 token: {token}")
        if "apply_afsc_compression" in src and "--local-service-" in src:
            if src.index("apply_afsc_compression") > src.index('"--local-service-" + operation'):
                errors.append("AFSC compression block must appear BEFORE --local-service-finalize in package_local_self_use.py")


def check_post_rebrand(errors: list[str]) -> None:
    scan_roots = ("Package.swift", "Sources", "Tests", "NativeCoreWorker", "scripts", "Packaging")
    exts = (".swift", ".go", ".mod", ".h", ".m", ".c", ".py", ".plist", ".entitlements", ".xcconfig")
    files: list[Path] = []
    for item in scan_roots:
        p = ROOT / item
        if p.is_file():
            files.append(p)
        else:
            files.extend(iter_files(p, exts))

    # Reject any remaining Xiliu* directory under Sources/ or Tests/
    for parent in ("Sources", "Tests"):
        p = ROOT / parent
        if p.is_dir():
            for child in sorted(p.iterdir()):
                if child.is_dir() and "xiliu" in child.name.lower():
                    errors.append(f"Legacy Xiliu directory still exists: {child.relative_to(ROOT)}")

    for f in files:
        rel = f.relative_to(ROOT).as_posix()
        if any(rel.endswith(allow) for allow in POST_REBRAND_ALLOW_SUBSTRINGS):
            continue
        text = f.read_text(encoding="utf-8", errors="replace")
        # Allow explicit legacy migration lines inside preinstall (package_local_self_use.py) and fakeip_storage.go fallback
        for idx, line in enumerate(text.splitlines(), 1):
            if not XILIU_RE.search(line):
                continue
            if rel == "scripts/package_local_self_use.py" and ("LEGACY_" in line or "legacy_" in line or "XiliuLocal" in line and "pre" in line):
                continue
            if rel == "NativeCoreWorker/internal/session/fakeip_storage.go" and "legacyFakeIPStateFileName" in line:
                continue
            errors.append(f"Post-rebrand leftover 'xiliu' at {rel}:{idx}: {line.strip()[:120]}")
            break


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--post-rebrand", action="store_true", help="Enable WP-14 strict zero-xiliu gate")
    parser.add_argument("--json", action="store_true", help="Emit JSON report")
    args = parser.parse_args()

    errors: list[str] = []
    py_count = check_python_scripts(errors)
    json_count, plist_count = check_json_and_plists(errors)
    check_package_swift(errors)
    swift_count = check_swift_invariants(errors)
    check_zero_surge(errors)
    check_manifest_and_pkg_consistency(errors)
    if args.post_rebrand:
        check_post_rebrand(errors)

    report = {
        "passed": len(errors) == 0,
        "postRebrand": args.post_rebrand,
        "checked": {
            "pythonScripts": py_count,
            "jsonFiles": json_count,
            "plistFiles": plist_count,
            "swiftFiles": swift_count,
        },
        "errorCount": len(errors),
        "errors": errors,
    }
    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        status = "PASS" if report["passed"] else "FAIL"
        print(f"[{status}] remote_static_verify.py (post_rebrand={args.post_rebrand}) checked={report['checked']}")
        for e in errors:
            print(f"  ERROR: {e}")
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
```

---

### 3.2 Go 回歸單元測試補齊（`NativeCoreWorker/`）

以下逐一對應既有測試檔的 package 與慣例，補上針對 v21 所有 Go 優化與 WP-10 CLI 合併的單元測試：

| 目標檔案 | 新增測試函式 | 驗證內容與邊界案例 |
| :--- | :--- | :--- |
| `NativeCoreWorker/cmd/NativeCoreWorker/main_test.go` | `TestExtractCLIModeArgsAndCLISubcommands` | 驗證 `--mode cli version`、`--mode=cli generate uuid`、`--mode cli --disable-color merge ...` 均正確攔截而不觸發 `flag.NewFlagSet` exit 64；驗證 `singboxcli.Execute([]string{"generate", "uuid"})` 與 `singboxcli.Execute([]string{"format", ...})` 成功執行並產出有效結果；驗證 `--mode unknown` 仍回絕。 |
| `NativeCoreWorker/internal/platform/tun_owner_darwin_test.go` | `TestTUNOwnerSingleTransferAndZeroLeakOnAbort` | 驗證 WP-01/WP-02 的 TUN FD 所有權移交、重複關閉冪等、錯誤路徑不洩漏 FD 與 `tun_owner_darwin` 關閉後不再回報活動狀態。 |
| `NativeCoreWorker/internal/ownedtun/rawfile/rawfile_darwin_test.go` | `TestRawfilePollerBatchWakeupAndStopLatency` | 驗證 `rawfile` poller 在高頻寫入＋即時 stop 訊號（`stopfd`）下能於 < 50ms 內無遺漏結束阻塞讀取，零 busy-spin CPU 空轉。 |
| `NativeCoreWorker/internal/parent/trust_darwin_test.go` | `TestTrustDarwinRevalidateCacheDedupAndTamperInvalidation` | 驗證 WP-02 `trust_darwin` 短 TTL／in-flight 去重快取在並發重驗下僅觸發單次核驗，且當檔 stat/FD 改變時立即失效拒絕（fail-closed）。 |
| `NativeCoreWorker/internal/session/fakeip_reload_test.go` | `TestFakeIPStorageDebounceCoalescingAndCleanFlush` | 擴充既有 `TestFakeIPStorageSecurityDebounceEvictionAndCorruptRecovery`，驗證連續 500 次寫入於 250ms debounce 視窗內合併為單次原子落盤，且 `Stop()` 強制同步刷新零資料遺失。 |
| `NativeCoreWorker/internal/session/engine_test.go` | `TestEngineSingleParseReloadPreservesOptionsAndStats` | 驗證 `engine.Reload()` 單次解析 JSON（不再重複 `Unmarshal` 兩次），並確認無效設定在切換前即拒收且原活動 instance 毫髮無傷。 |
| `NativeCoreWorker/internal/session/connectivity_test.go` | `TestConnectivityConcurrencyLimiterAndContextCancel` | 驗證高批次節點測速嚴格遵守並發工作池上限、無 goroutine 洩漏，且中途取消 context 時所有連線即時中止。 |
| `NativeCoreWorker/internal/platform/platform_test.go` | `TestFindProcessDualPathAttributionFallback` | 驗證 `find_process` 雙路徑（快取 socket inventory 快速路徑 + `xp3_connection_owner` 即時回退路徑）在目標 PID 命中、短生命週期程序與未授權 UID 下皆回傳正確歸屬或受控錯誤。 |

---

### 3.3 Swift Testing 回歸單元測試補齊與 WP-10 夾具同步

#### 3.3.1 更新現有引用 `Resources/native-sing-box` 的 4 支測試檔（對齊 WP-10）
- `Tests/XiliuAppTests/V20AppAndCatalogTests.swift`（L112）：`"Resources/native-sing-box"` → `"Helpers/NativeCoreWorker"`
- `Tests/XiliuAppTests/AppReloadAndLogbookTests.swift`（L1452）：`resources.appendingPathComponent("native-sing-box")` → `contents.appendingPathComponent("Helpers/NativeCoreWorker")`
- `Tests/XiliuNativeTransportTests/V20NodeConnectivityTests.swift`（L49）：同上
- `Tests/XiliuNativeTransportTests/V20TransportHotReloadAndScriptTests.swift`（L951、L1689）：同上（所有複製均維持使用 `APFSCoWTestSupport.cloneExecutable`！）

#### 3.3.2 新增 4 支精準回歸測試套件（均採用 Swift 6 `import Testing` + `APFSCoWTestSupport` + `defer removeTreeForce`）

1. **`Tests/XiliuAppTests/V21ObservationBatchingAndRingBufferTests.swift`**
   - `@Suite("V21 Observation Batching, >32 MiB Ring Buffer & Monotonic Sequence Stress")`
   - `@Test` 1（批次化合併）：於 16ms 內連續推送 1,000 筆連線/流量快照事件，驗證主執行緒 `@Published` 更新次數被壓縮至 `<= 5` 次，且最終狀態等價於最後一筆事件。
   - `@Test` 2（>32 MiB 環形緩衝與單調序號壓測）：連續寫入總計超過 `34 MiB` 的日誌／事件封包至觀測緩衝區，驗證駐留記憶體嚴格封頂在 `<= 32 MiB`、無 OOM、且所有留存項目的 `sequence` 嚴格遞增（`prev < curr`），絕不發生序號回捲或重複。
   - `@Test` 3（重連無重複排程）：模擬斷線風暴驗證觀測自動重連僅保留單一活躍重連任務。

2. **`Tests/XiliuAppTests/V21WatchdogEventDrivenLockTests.swift`**
   - `@Suite("V21 Event-Driven Watchdog & Continuous Double Apply/Rollback Lock Release")`
   - `@Test` 1（事件驅動零空轉）：在無網路變更、無睡眠喚醒時驗證 Watchdog 採事件驅動（`NWPathMonitor` / 系統通知），無高頻定時器輪詢。
   - `@Test` 2（連續雙重 Apply / Rollback 鎖釋放）：連續發起兩次快速 `apply` → 模擬失敗 `rollback` → 再次 `apply`，驗證操作互斥鎖在 `defer` 路徑 100% 釋放、絕不卡死在 `busy` 狀態，且所有臨時工作目錄於 `defer` 清除。

3. **`Tests/XiliuNativeDocumentTests/V21WorkspaceStoreBatchSaveTests.swift`**
   - `@Suite("V21 WorkspaceStore Batched Save & History Retention")`
   - `@Test` 1（批次保存合併與無損讀回）：透過 `APFSCoWTestSupport.makeIsolatedTempDir(suite: "doc", label: "v21-batch")` 建立隔離目錄（附 `defer { APFSCoWTestSupport.removeTreeForce(dir) }`），連續提交多次 CST 變更批次保存，確認僅產生單一原子提交版本且 JSONC 註解／鍵順序／空白 100% 無損。
   - `@Test` 2（歷史版本上限裁剪與備份還原）：連續保存超過歷史保留上限的版本數，驗證舊歷史快照依配額自動回收、磁碟檔案數受控，且保留視窗內任一版本皆可透過 `historicalVersion` 完整還原並通過 SHA-256 校驗。

4. **`Tests/XiliuNativeUITests/V21CSTBatchSubscriptionTests.swift`**
   - `@Suite("V21 CST Batched Subscription Update & Performance Guard")`
   - `@Test` 1（批次更新 200+ 節點單次 CST 重建）：模擬訂閱匯入／更新 250 個節點與分組引用，驗證走單次批次編輯（single `prepare` + `confirm`）而非逐節點 N 次重解析，保留所有使用者自訂頂層 JSONC 註解與 `x-*` 擴充鍵。
   - `@Test` 2（與 `evaluateEphemeralSchema` 連動）：批次更新後呼叫 `evaluateEphemeralSchema`，確認 0 個誤報錯誤且診斷 span 準確對應 UTF-8 位移。

5. **`Tests/XiliuNativeTransportTests/V21UnifiedCoreWorkerCLITests.swift`**
   - `@Suite("V21 Unified NativeCoreWorker CLI Tool Dispatch")`
   - 透過 `APFSCoWTestSupport.makeIsolatedTempDir` + `APFSCoWTestSupport.cloneExecutable` 複製 `NativeCoreWorker` 至隔離測試沙盒（附 `defer { APFSCoWTestSupport.removeTreeForce(dir) }`），透過 `NativeToolOwner` 執行 `.uuid`、`.schema`、`.format`、`.ruleCompile`，驗證 argv 自動前綴 `--mode cli`、輸出 SHA-256 與 receipt 完整、子程序完全 reap（`childrenJoined == true`）。

---

## 4. 遠端 Linux ARM64 靜態自檢指令

```bash
# 1. 執行新建的遠端靜態驗證總閘門（WP-13 階段先不加 --post-rebrand）
python3 scripts/remote_static_verify.py

# 2. 驗證所有新增 Swift 測試檔皆正確使用 APFSCoWTestSupport + defer 清理，且無直接斷言巨大物件
python3 -c '
from pathlib import Path
for rel in (
    "Tests/XiliuAppTests/V21ObservationBatchingAndRingBufferTests.swift",
    "Tests/XiliuAppTests/V21WatchdogEventDrivenLockTests.swift",
    "Tests/XiliuNativeDocumentTests/V21WorkspaceStoreBatchSaveTests.swift",
    "Tests/XiliuNativeUITests/V21CSTBatchSubscriptionTests.swift",
    "Tests/XiliuNativeTransportTests/V21UnifiedCoreWorkerCLITests.swift",
):
    p = Path(rel)
    assert p.is_file(), f"Missing test file: {rel}"
    txt = p.read_text(encoding="utf-8")
    assert "import Testing" in txt, f"Must use Swift Testing in {rel}"
    if "makeIsolatedTempDir" in txt:
        assert "defer {" in txt and "removeTreeForce" in txt, f"Missing defer removeTreeForce in {rel}"
print("OK: All V21 Swift test files present and follow APFS CoW cleanup invariants")
'

# 3. 檢查 Go 測試檔語法（Linux 上可用 gofmt -e 做純語法檢查而不需 darwin cgo）
if command -v gofmt >/dev/null 2>&1; then
    gofmt -e NativeCoreWorker/ >/dev/null && echo "OK: gofmt syntax check passed"
fi
```

---

## 5. 本機 macOS 編譯與實機驗收清單

拉回本機 Mac 後由本機代理透過 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 執行：

1. **遠端靜態腳本本機複驗**：`python3 scripts/remote_static_verify.py` 回傳 `[PASS]`（exit 0）。
2. **Go 全量測試**：
   `cd NativeCoreWorker && go test -v -count=1 ./cmd/NativeCoreWorker/... ./internal/...`
   - 確認 8 項新增/擴充 Go 回歸測試全數綠燈，零 race（加跑關鍵套件 `-race`）與零暫存殘留。
3. **Swift 全量測試**：
   `swift test`
   - 確認 5 支新建 `V21*Tests.swift` 與全專案既有測試全數通過。
   - 測試結束後確認 `ls ~/Library/Caches/ | grep -i xiliu` 為空（零測試暫存洩漏），且本機磁碟寫入量維持極低（APFS CoW 生效）。

---

## 6. 完成交接與提交規範

- 確認 `python3 scripts/remote_static_verify.py` 退出碼為 0。
- 使用標準提交訊息：
  ```bash
  git add scripts/remote_static_verify.py NativeCoreWorker/ Tests/
  git commit -m "test(v21): add remote static verifier and Go/Swift regression test suites for v21 optimizations"
  ```
- 完成後於主進度表將 `WP-13` 狀態標記為 `DONE (REMOTE STATIC VERIFIED)`，並交棒給最終原子更名包 `WP-14`。
