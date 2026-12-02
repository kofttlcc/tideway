# WP-11：Swift Release 體積優化旗標、簽署前 Strip、AppIcon 壓縮與死碼清除

| 欄位 | 內容 |
| :--- | :--- |
| **WP ID** | `WP-11` |
| **所屬階段 (Phase)** | Phase 3 — 二進位瘦身與產物契約整併 |
| **前置依賴 (Dependencies)** | `WP-06`（Swift 模組整理）、`WP-10`（單一核心 `NativeCoreWorker` 整併完成） |
| **下游依賴 (Downstream)** | `WP-12`（`.pkg` `pbzx` 與 AFSC）、`WP-13`（回歸測試）、`WP-14`（全面更名 Tideway） |
| **執行分支 (Branch)** | `feat/tideway-v21-upgrade` |
| **標準提交訊息 (Commit Message)** | `perf(build): enable Swift -Osize dead_strip, pre-sign strip, icon optimize, and prune dead legacy UI code` |
| **目前狀態 (Status)** | `DONE_REMOTE` |

---

## 1. 任務目標與設計原則

### 1.1 優化目標與預期效益
1. **Swift Release 體積旗標**：於 `Package.swift` 為所有 Swift target 加入 Release 專屬 `-Osize` 編譯旗標，並為 4 個可執行檔（`XiliuApp`、`NativeRuntimeAgent`、`NativeTUNHelper`、`ScriptWorker`）加上 `-Wl,-dead_strip` 連結旗標，預期縮減 Swift 二進位體積 **25%–40%**，同時保持 Debug 編譯與偵錯資訊不受影響。
2. **簽署前符號剝離（Pre-Sign Strip）**：在 `scripts/package_release_candidate.py` 複製 4 個 Swift 可執行檔進入 `.app` 之後、**任何 `codesign` 之前**，對這 4 個 Swift Mach-O 執行 `/usr/bin/strip -S -x`（剝離偵錯與非全域符號，保留動態連結與 Swift runtime 元資料），絕不對 Go 產出的 `NativeCoreWorker` 執行 Apple `strip`（Go 已於連結期使用 `-ldflags "-s -w"`）。
3. **`Resources/Branding/AppIcon.icns` 壓縮**：將目前高達 **1,462,229 bytes（1.39 MiB）** 的 `AppIcon.icns`（以及 `AppIcon-1024.png` 813 KiB）透過無損/視覺無損壓縮腳本縮減至 **~200 KiB**（節省 ~1.15 MiB），完整保留 Retina（`16x16`～`512x512@2x`）清晰度與合法 `b"icns"` 檔頭。
4. **清除舊 19 分頁與 Schema AST 表單死碼**：精準移除已於 2026-11-25 雙層架構切換後完全無呼叫者的死碼，**絕對保留**現役的 `evaluateEphemeralSchema` 與 CST/Overlay 相關能力。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 前置條件
- `WP-10` 已完成，`.app` 內僅有 5 個 Mach-O（4 個 Swift 可執行檔 + 1 個 Go `NativeCoreWorker`）。

### 2.2 必須保留的安全不變量
- **簽署順序鐵律**：`strip` **必須**在 `codesign_adhoc`（與 Xcode Apple Development 簽署）**之前**完成；任何 `codesign` 之後嚴禁再修改 Mach-O，否則會破壞 `LC_CODE_SIGNATURE` 與 `signing_policy.macho_body()` 檢核。
- **Mach-O arm64 結構相容**：`strip -S -x` 僅縮減 `__DWARF` 與局部符號表，不破壞 arm64 `LC_SEGMENT_64` / `__LINKEDIT` / Swift Reflection Metadata，且與後續 `codesign` 產生的尾端 `LC_CODE_SIGNATURE` 完全相容。
- **零功能退化**：
  - **嚴禁刪除** `Sources/XiliuNativeUI/Validation.swift` 中的 `evaluateEphemeralSchema(bytes:schemaBytes:)`（L143-L186）與 `TidewaySchemaDiagnostic`（L14-L19），該函式被 `Sources/XiliuApp/TidewayConfigTextEditorSheet.swift:579` 即時呼叫用於 JSONC 編輯器 Schema 診斷！
  - **嚴禁破壞** `Sources/XiliuApp/NativeAppOverlays.swift:292`（目前呼叫 `model.rows(for: try model.unique(patch.pointer)).count - 1`）；改動時須同步將該行替換為直接讀取陣列元素數，或保留 `rows(for:)`。
  - **嚴禁破壞舊版文件相容解碼**：`Sources/XiliuNativeDocument/NativeProductData.swift:37` 若移除 `NativeSubscriptionState`，需確認舊版已保存的 `metadata.json`（Swift `Codable` 會自動忽略未知 JSON 鍵，因此移除 optional 欄位不會造成舊檔 `JSONDecoder` 失敗，但仍須確認無任何 `verify(assets:)` 依賴）。

### 2.3 嚴禁更動邊界
- 本機 SwiftPM 為獨立根套件（無任何遠端上游套件依賴它），使用 `.unsafeFlags(..., .when(configuration: .release))` 完全合法；但**不可**在 Debug 模式加入 `-Osize` 或 `-dead_strip`，避免影響本機偵錯體驗與測試覆蓋。
- 不變更任何 `Xiliu` 命名至 `Tideway`（留待 `WP-14`）。

---

## 3. 逐檔逐程式碼區塊改動規格

### 3.1 `Package.swift`（L1-L33）：加入 Release `-Osize` 與 `-Wl,-dead_strip`

- **現況與跨包疊加紅線**（`Package.swift`）：在執行 `WP-11` 時，`Package.swift` **已包含 `WP-06` 拆出的 `TidewayDaemonCore`、`TidewayTUNCore`（含 `IOKit` 連結）與 `WP-08` 在 `XiliuCore` 加入的 `.linkedLibrary("sqlite3")`！嚴禁以舊版清單覆寫！**
- **改動規格**：在現有 `Package.swift` 頂部宣告共用的 Release 旗標常數，並以「增量補掛」方式套用至**所有** Swift library/executable targets（**包含 `WP-06` 新增的 `TidewayDaemonCore` 與 `TidewayTUNCore`**，不含純 C bridge targets 的 `swiftSettings`）：

```swift
// 1. 於 Package.swift 頂部（import PackageDescription 下方）新增：
let releaseSwiftSettings: [SwiftSetting] = [
    .unsafeFlags(["-Osize"], .when(configuration: .release)),
]
let releaseExecutableLinkerSettings: [LinkerSetting] = [
    .unsafeFlags(["-Wl,-dead_strip"], .when(configuration: .release)),
]

// 2. 增量套用規則（保留 WP-06 的 TidewayDaemonCore / TidewayTUNCore / IOKit 與 WP-08 的 sqlite3 不動！）：
//    - 所有 Swift library targets（TidewayDaemonCore, TidewayTUNCore, XiliuCore,
//      XiliuNativeDocument, XiliuNativeTransport, XiliuNativeValidation, XiliuNativeUI）
//      皆補上：swiftSettings: releaseSwiftSettings
//    - 所有 Swift executable targets（NativeRuntimeAgent, NativeTUNHelper, XiliuApp, ScriptWorker）
//      皆補上：swiftSettings: releaseSwiftSettings
//      並於既有 linkerSettings 串接 `+ releaseExecutableLinkerSettings`
//      （例如 ScriptWorker: [.linkedFramework("JavaScriptCore")] + releaseExecutableLinkerSettings）
//    - 純 C bridge targets（CurlBridge, ProcessIdentityBridge, NativeListenerBridge, NativeRouteBridge）
//      與 testTargets 不加 releaseSwiftSettings / releaseExecutableLinkerSettings。
```

- **邊界提醒**：
  - SwiftPM 的 `LinkerSetting.unsafeFlags` 會直接傳給 `clang` 連結驅動，因此傳 `["-Wl,-dead_strip"]`（而非 `["-Xlinker", "-dead_strip"]`，避免重複包層）；若改由命令列覆蓋建置，等價參數為 `swift build -c release -Xswiftc -Osize -Xlinker -dead_strip`。
  - 同時檢查 `scripts/package_release_candidate.py:440` 預設 `--products` 為 `.build/out/Products/Debug`；將預設改為 `.build/release`（或支援 `--configuration release` 優先、保留 `--products` 覆寫），防止打包時誤撿未優化的 Debug 產物！

---

### 3.2 簽署前 Strip 4 個 Swift 可執行檔

#### 3.2.1 `scripts/package_release_candidate.py`（L130-L152、L303-L345、L438-L458）

- **改動位置 1**：新增 `strip_swift_executable(target: Path) -> None` 輔助函式（置於 `copy_regular` 下方，約 L136）：

```python
def strip_swift_executable(target: Path) -> None:
    """Strip local & debug symbols from a Swift Mach-O executable BEFORE codesign.

    Uses `strip -S -x` which removes STABS/DWARF debug symbols and non-global
    symbols while preserving dynamic loader symbols and Swift runtime metadata.
    Must NEVER be called on Go binaries (already linked with `-s -w`) or after
    code signing (which would invalidate LC_CODE_SIGNATURE).
    """
    if target.is_symlink() or not target.is_file():
        raise ValueError(f"Expected regular Mach-O executable for strip: {target}")
    # Remove any linker ad-hoc signature first so strip succeeds cleanly on arm64 Mach-O
    subprocess.run(["/usr/bin/codesign", "--remove-signature", str(target)], capture_output=True, check=False)
    run_cmd("/usr/bin/strip", "-S", "-x", str(target))
```

  - **關鍵細節**：macOS arm64 上 SwiftPM `ld64` 會自動附帶 ad-hoc `LC_CODE_SIGNATURE`；直接對已帶簽名的 Mach-O 跑 `strip` 在部分 Xcode/macOS 版本會出現 `warning: changes being made to the file will invalidate the code signature` 或失敗。先執行 `/usr/bin/codesign --remove-signature` 再跑 `/usr/bin/strip -S -x`，接著再由原本的 `codesign_adhoc` 重新簽署，可確保 100% 乾淨且零警告，且產出的 `LC_CODE_SIGNATURE` 完全位於檔案尾端，滿足 `signing_policy.macho_body()`（L249 `begin + count == len(raw)`）的嚴格斷言！

- **改動位置 2**：在 `build_candidate` 複製完 4 個 Swift 可執行檔之後、`normalize_permissions` 與 `codesign_adhoc` 之前（約 L308 之後）插入：

```python
    if strip_swift_binaries:
        for swift_bin in (dst_app_bin, dst_helper, dst_agent_bin, dst_sw_bin):
            strip_swift_executable(swift_bin)
```

  - `build_candidate(...)` 新增參數 `strip_swift_binaries: bool = True`，`main()` 新增 `--no-strip` 除錯開關（預設開啟 strip）。
  - 確認 `dst_coreworker`（Go 編譯產物）**不在** strip 清單中。
  - 在 `package-receipt.json`（L397-L418）新增 `"swiftBinariesStripped": strip_swift_binaries` 紀錄欄位供審計。

#### 3.2.2 `scripts/prepare_xcode_signing_bundle.py` 與 `scripts/signing_workflow.py` 核對

- `prepare_xcode_signing_bundle.py` 消費的是已經由 `package_release_candidate.py` 完成 strip + ad-hoc 簽署的 `Candidate/XiliuApp.app`；因此 Xcode 簽署階段**絕不可**再執行 `strip`（否則會改寫 `macho_body` 導致 `signing_workflow.py:150` `non-signature component bytes changed` 失敗）。
- 檢查 `Packaging/AppleDevelopment/Common.xcconfig`（L13-L14）：維持 `COPY_PHASE_STRIP = NO` 與 `STRIP_INSTALLED_PRODUCT = NO`，確保 Xcode 簽署步驟不二度動到二進位本體。

---

### 3.3 `Resources/Branding/AppIcon.icns` 壓縮優化（1.39 MiB → ~0.2 MiB）

#### 3.3.1 新增壓縮工具腳本 `scripts/optimize_app_icon.py`

- **現況確認**：
  - `Resources/Branding/AppIcon-1024.png`：813,454 bytes（約 794 KiB）
  - `Resources/Branding/AppIcon.icns`：1,462,229 bytes（約 1.39 MiB）
  - `scripts/validate_signed_app.py:256-263` 檢查 `Contents/Resources/AppIcon.icns` 必須為一般非符號連結檔，且前 4 bytes 為 `b"icns"`。
  - `Sources/XiliuApp/XiliuBrandAssets.swift:8-20` 讀取 `AppIcon.icns`。
- **實作規格**：建立獨立可重複執行的 Python 腳本 `scripts/optimize_app_icon.py`（支援於本機 macOS 或 Linux ARM64 皆可重製壓縮 `AppIcon.icns`；純 Python stdlib `struct` + `zlib` 解析/重建標準 Apple ICNS PNG 區塊，不強制依賴外部工具，若有安裝 `pngquant` 或 `oxipng` / `zopflipng` 或 `sips` 則自動啟用最佳壓縮）：
  - **ICNS 結構規格**（macOS 13+ 完全原生支援 PNG-encoded ICNS chunks）：
    - `icp4` (`16x16`), `ic11` (`16x16@2x` = 32px)
    - `icp5` (`32x32`), `ic12` (`32x32@2x` = 64px)
    - `ic07` (`128x128`), `ic13` (`128x128@2x` = 256px)
    - `ic08` (`256x256`), `ic14` (`256x256@2x` = 512px)
    - `ic09` (`512x512`), `ic10` (`512x512@2x` = 1024px)
  - **壓縮策略**：
    1. 剔除所有舊式未壓縮 ARGB/RGB/Mask 區塊（`is32`/`s8mk`/`il32`/`l8mk`/`it32`/`t8mk` 等佔體積的點陣區塊），全面改用 PNG 區塊。
    2. 剔除所有 PNG 非必要輔助區塊（僅保留 `IHDR`、`PLTE`、`tRNS`、`IDAT`、`IEND`，去除 `iCCP`/`eXIf`/`tEXt`/`zTXt`/`pHYs`/`cHRM`/`gAMA`）。
    3. 對各尺寸 PNG 進行 256 色 RGBA 視覺無損量化（若系統有 `pngquant --quality=80-95 --speed=1 --strip`，或使用 Pillow `Image.quantize(colors=256, method=Image.Quantize.FASTOCTREE)` + `optimize=True, compress_level=9`），再以標準 8-byte header (`b"icns" + struct.pack(">I", total_size)`) 封裝回 `Resources/Branding/AppIcon.icns`。
    4. 驗證輸出檔大小 `<= 300 * 1024`（目標 ~180–250 KiB）、檔頭為 `b"icns"`、所有 10 個標準 Retina chunk 齊全且內嵌 PNG 皆具合法 `\x89PNG\r\n\x1a\n` 檔頭與 CRC。
- **程式碼骨架**（`scripts/optimize_app_icon.py`）：

```python
#!/usr/bin/env python3
"""Rebuild Resources/Branding/AppIcon.icns with stripped, compressed Retina PNG chunks (~200 KiB)."""
from __future__ import annotations

import argparse
import shutil
import struct
import subprocess
import tempfile
import zlib
from pathlib import Path

ICNS_CHUNKS: tuple[tuple[bytes, int], ...] = (
    (b"icp4", 16),
    (b"ic11", 32),
    (b"icp5", 32),
    (b"ic12", 64),
    (b"ic07", 128),
    (b"ic13", 256),
    (b"ic08", 256),
    (b"ic14", 512),
    (b"ic09", 512),
    (b"ic10", 1024),
)

KEEP_PNG_CHUNKS = {b"IHDR", b"PLTE", b"tRNS", b"IDAT", b"IEND"}


def strip_png_ancillary_chunks(raw: bytes) -> bytes:
    if not raw.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError("Invalid PNG header")
    out = bytearray(b"\x89PNG\r\n\x1a\n")
    pos = 8
    idat_payloads: list[bytes] = []
    ihdr_done = False
    while pos + 8 <= len(raw):
        length = struct.unpack(">I", raw[pos : pos + 4])[0]
        ctype = raw[pos + 4 : pos + 8]
        cdata = raw[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if ctype not in KEEP_PNG_CHUNKS:
            continue
        if ctype == b"IDAT":
            idat_payloads.append(cdata)
            continue
        if ctype == b"IEND" and idat_payloads:
            # Recompress merged IDAT stream with zlib level 9
            decompressed = zlib.decompress(b"".join(idat_payloads))
            recompressed = zlib.compress(decompressed, level=9)
            crc = zlib.crc32(b"IDAT" + recompressed) & 0xFFFFFFFF
            out += struct.pack(">I", len(recompressed)) + b"IDAT" + recompressed + struct.pack(">I", crc)
            idat_payloads.clear()
        crc = zlib.crc32(ctype + cdata) & 0xFFFFFFFF
        out += struct.pack(">I", len(cdata)) + ctype + cdata + struct.pack(">I", crc)
        if ctype == b"IHDR":
            ihdr_done = True
    if not ihdr_done:
        raise ValueError("PNG missing IHDR")
    return bytes(out)


def render_png_at_size(src_png: Path, size: int, workdir: Path) -> bytes:
    out_png = workdir / f"icon_{size}.png"
    if shutil.which("sips"):
        subprocess.run(
            ["/usr/bin/sips", "-z", str(size), str(size), "-s", "format", "png", str(src_png), "--out", str(out_png)],
            check=True,
            capture_output=True,
        )
    else:
        from PIL import Image  # type: ignore

        with Image.open(src_png) as img:
            resized = img.convert("RGBA").resize((size, size), Image.Resampling.LANCZOS)
            quantized = resized.quantize(colors=256, method=Image.Quantize.FASTOCTREE)
            quantized.save(out_png, format="PNG", optimize=True, compress_level=9)

    if shutil.which("pngquant"):
        q_png = workdir / f"icon_{size}_q.png"
        proc = subprocess.run(
            ["pngquant", "--force", "--quality=82-96", "--speed=1", "--strip", "--output", str(q_png), str(out_png)],
            capture_output=True,
        )
        if proc.returncode == 0 and q_png.is_file() and q_png.stat().st_size < out_png.stat().st_size:
            out_png = q_png

    return strip_png_ancillary_chunks(out_png.read_bytes())


def build_icns(src_png: Path, dst_icns: Path) -> int:
    with tempfile.TemporaryDirectory(prefix="xiliu-icns-") as tmp:
        workdir = Path(tmp)
        size_cache: dict[int, bytes] = {}
        body = bytearray()
        for tag, size in ICNS_CHUNKS:
            if size not in size_cache:
                size_cache[size] = render_png_at_size(src_png, size, workdir)
            png_bytes = size_cache[size]
            body += tag + struct.pack(">I", 8 + len(png_bytes)) + png_bytes
        icns_bytes = b"icns" + struct.pack(">I", 8 + len(body)) + bytes(body)
        dst_icns.write_bytes(icns_bytes)
        return len(icns_bytes)


def main() -> None:
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--src", type=Path, default=root / "Resources/Branding/AppIcon-1024.png")
    parser.add_argument("--dst", type=Path, default=root / "Resources/Branding/AppIcon.icns")
    parser.add_argument("--max-bytes", type=int, default=350 * 1024)
    args = parser.parse_args()
    before = args.dst.stat().st_size if args.dst.exists() else 0
    after = build_icns(args.src, args.dst)
    print(f"AppIcon.icns optimized: {before} -> {after} bytes ({after / 1024:.1f} KiB)")
    if after > args.max_bytes:
        raise SystemExit(f"AppIcon.icns still exceeds max-bytes ({after} > {args.max_bytes})")


if __name__ == "__main__":
    main()
```

- **遠端執行**：若 Linux ARM64 VPS 已安裝 Python Pillow（或 `pngquant`），可直接於遠端執行 `python3 scripts/optimize_app_icon.py` 產出新版 `Resources/Branding/AppIcon.icns`；若未安裝 Pillow，保留腳本並於本機 Mac 透過原生 `sips`（加上 `pngquant` 若有）或 Python Pillow 產出後提交。

---

### 3.4 清除舊 19 分頁與 Schema AST 表單死碼（逐檔逐行精準範圍）

#### 3.4.1 `Sources/XiliuNativeDocument/NativeDefaultOutputAuthorization.swift`（整檔刪除，L1-L86）
- **實證依據**：全專案 `grep` 證實 `NativeDefaultOutputProposal` 與 `NativeDefaultOutputAuthorization` 在 `Sources/` 與 `Tests/` 中 **0 處呼叫**（為舊 B5 ephemeral default cache 確認設計遺留）。
- **動作**：刪除 `Sources/XiliuNativeDocument/NativeDefaultOutputAuthorization.swift`。

#### 3.4.2 `Sources/XiliuNativeDocument/NativeSubscriptionState.swift`（整檔刪除，L1-L72）與 `Sources/XiliuNativeDocument/NativeProductData.swift`（L37、L49、L73-L78）
- **實證依據**：現行訂閱管理已全面切換至 `TidewaySubscriptionStore` + `TidewayCSTModel`，`NativeSubscriptionState`／`NativeSubscriptionRecord` 在整個 `Sources/` 與 `Tests/` 中僅掛載於 `NativeProductDataContext` 的 `var subscriptions: NativeSubscriptionState? = nil`（從未被設值或讀取）。
- **改動範圍**：
  1. 刪除 `Sources/XiliuNativeDocument/NativeSubscriptionState.swift`。
  2. `Sources/XiliuNativeDocument/NativeProductData.swift`：
     - 移除 L37：`package var subscriptions: NativeSubscriptionState? = nil`
     - 移除 L49：`try subscriptions?.verify(assets:assets)`
     - 移除 L73-L78：`for subscription in subscriptions?.sources ?? [] { ... }`
  3. **向後相容性**：Swift `JSONDecoder` 預設忽略 JSON 物件中未宣告的鍵，因此舊版 `metadata.json` 若含 `"subscriptions": null` 仍可無錯解碼。

#### 3.4.3 `Sources/XiliuNativeUI/Controller.swift`（精準刪除舊表單輸入與引用選擇死碼）

經全專案 `grep` 驗證，以下行區間在 `Sources/XiliuApp` 與 `Tests/` 均為 **0 處外部呼叫**，可安全移除：

| 行號範圍 | 符號清單 | 處置方式與注意點 |
| :--- | :--- | :--- |
| L7-L29 | `enum NativeFieldKind` | 刪除（先同步移除下方僅供它使用的 `formInputs`/`operationInputs`/`set`/`add`） |
| L36-L60 | `struct NativeDiffRow`、`NativeFormInput`、`NativeOperationInputID`、`NativeOperationInput` | 刪除（**保留** L30-L35 `NativeFormRow`，或同步改寫 `NativeAppOverlays.swift:292` 後再刪；建議同步改寫 `NativeAppOverlays.swift:292`！） |
| L80-L82 | `@Published package var validationBranchID`、`validationLocation`、`validationNavigationEpoch` | 刪除（舊 19 分頁驗證跳轉狀態） |
| L88-L91 | `formInputs`、`operationInputs`、`selectedAddKeys`、`inputDiscardEpoch` | 刪除；並將 `hasUnpreviewedInputs`（L404）簡化為 `false`（保留該計算屬性簽名或移除對應空判斷，確保 `NativeAppWorkspace` / `Controller` 內部呼叫點不需大幅異動） |
| L114-L115 | `pendingOperationInput`、`inputSerial` | 刪除 |
| L367-L403 | `input(_:)`、`stageInput(_:text:kind:stringToken:)`、`reconcileInputs()` | 刪除；並移除 `publish(_:owner:)` L364 的 `reconcileInputs()` 呼叫 |
| L440-L477 | `addKey(parent:)`、`selectAddKey(parent:key:)`、`addInputID(parent:key:)`、`operationInput(_:defaultKind:)`、`stageOperationInput(...)`、`previewOperationInput(...)`、`discardInputs()` | 刪除（若 `NativeAppWorkspace` 有引用 `discardInputs()` 先 `grep` 確認；實測為 0 處呼叫） |
| L589-L592 | `parentSelection()` | 刪除 |
| L656-L694 | `set(_:kind:text:)`、`add(_:key:kind:text:allowDuplicate:)`、`remove(_:)`、`rename(_:key:)`、`move(_:direction:)`、`diffRows` | **先對 `Sources/` 與 `Tests/` `grep` 確認**這 6 個方法有無被測試呼叫；僅刪除零呼叫者（其中 `setStringToken` L1029 被 `UITests.swift:58` 使用，**必須保留**！） |
| L926-L983 | `referenceRoots`、`referenceTags(kind:)`、`referenceDeclarationTag(...)`、`referenceChoices(kinds:)`、`referenceStatus(_:kinds:)`、`referenceDiagnostics(concrete:kinds:)` | 刪除（舊 Schema AST 引用下拉選單死碼，全專案 0 呼叫） |

- **同步輕量改寫 `Sources/XiliuApp/NativeAppOverlays.swift`（L292）**：
  - 原行：`payloadPointer=patch.pointer+"/"+String(model.rows(for:try model.unique(patch.pointer)).count-1)`
  - 改寫為直接從 `snapshot.value(ref)` 取陣列元素數，解除對 `NativeFormRow` 與 `rows(for:)` 的最後一處依賴：
    ```swift
    let arrayRef = try model.unique(patch.pointer)
    let arrayCount: Int = {
        guard case .array(let items) = try? model.snapshot?.value(arrayRef) else { return 1 }
        return max(1, items.count)
    }()
    payloadPointer = patch.pointer + "/" + String(arrayCount - 1)
    ```
  - 改寫完成後，即可連同 `NativeFormRow`（`Controller.swift:30-35`）與 `rows(for:)`（`Controller.swift:564-578`）一併安全清除！

#### 3.4.4 `Sources/XiliuNativeUI/Validation.swift`（L5-L12、L120-L141）

- **刪除項目**：
  - L5-L12：`package struct NativeValidationUILocation`（舊 19 分頁跳轉定位模型，全專案 0 呼叫）
  - L120-L141：`locateValidationDiagnostic(_:)` 與 `locateValidationBranch(_:)`（全專案 0 呼叫）
- **必須保留項目（紅線！）**：
  - L14-L19：`package struct TidewaySchemaDiagnostic`（現役 JSONC 編輯器診斷模型）
  - L22-L119：`fixedSchemaSHA256`、`fixedSchemaByteCount`、`preparedValidationSchemaSHA256`、`prepareSchemaValidation(...)`、`invalidateValidation()`、`cancelValidation()`、`validateCurrent(...)`、`currentValidationReport`、`validationSummary(...)`（被 `UITests.swift:50-53` 與 `Controller.swift` 內部呼叫）
  - **L143-L186：`evaluateEphemeralSchema(bytes:schemaBytes:)`（現役 JSONC 編輯器即時驗證核心，嚴禁刪除或變更簽名！）**

#### 3.4.5 同步檢查 `Sources/XiliuNativeUI/Controls.swift`
- 執行前請以 `grep` 檢查 `Controls.swift` 內的 SwiftUI 舊表單控制項是否仍有任何來自 `Sources/XiliuApp/` 或 `Tests/` 的引用；若完全 0 呼叫，一併刪除該檔並於提交說明中紀錄。

---

## 4. 遠端 Linux ARM64 靜態自檢指令

```bash
# 1. 驗證 Package.swift 語法配對與 Release 旗標存在
python3 -c '
src = open("Package.swift").read()
assert "-Osize" in src, "Missing -Osize in Package.swift"
assert "-Wl,-dead_strip" in src, "Missing -Wl,-dead_strip in Package.swift"
assert src.count("(") == src.count(")") and src.count("[") == src.count("]")
print("OK: Package.swift release size flags verified")
'

# 2. 驗證 Python 腳本語法
python3 -m py_compile scripts/package_release_candidate.py scripts/optimize_app_icon.py

# 3. 確認 package_release_candidate.py 在 codesign_adhoc 之前呼叫 strip_swift_executable
python3 -c '
src = open("scripts/package_release_candidate.py").read()
assert src.index("strip_swift_executable(") < src.index("codesign_adhoc("), "strip MUST happen before codesign"
assert "dst_coreworker" not in src.split("for swift_bin in")[1].split("):")[0], "Never strip Go NativeCoreWorker"
print("OK: Pre-sign strip ordering verified")
'

# 4. 確認 evaluateEphemeralSchema 完好保留，且已刪除死碼無孤兒呼叫
grep -rn 'func evaluateEphemeralSchema' Sources/XiliuNativeUI/Validation.swift
grep -rn --exclude-dir='.build' 'NativeDefaultOutputAuthorization\|NativeDefaultOutputProposal\|NativeSubscriptionState\|NativeValidationUILocation\|locateValidationDiagnostic\|locateValidationBranch\|referenceDiagnostics\|stageOperationInput' Sources/ Tests/ && exit 1 || echo "OK: zero dangling references to removed dead code"

# 5. 若遠端有 Pillow，執行 AppIcon 壓縮並檢核檔頭與體積
python3 -c '
p = "Resources/Branding/AppIcon.icns"
raw = open(p, "rb").read()
assert raw[:4] == b"icns", "Invalid ICNS magic"
print(f"Current AppIcon.icns size: {len(raw)} bytes ({len(raw)/1024:.1f} KiB)")
'
```

---

## 5. 本機 macOS 編譯與實機驗收清單

1. **Release 編譯與體積對照**：
   - 透過 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 執行 `swift build -c release`。
   - 紀錄 `.build/release/{XiliuApp,NativeRuntimeAgent,NativeTUNHelper,ScriptWorker}` 的檔案大小，確認較先前 Debug/未開 `-Osize` 顯著下降。
2. **全量單元測試**：
   - `swift test`（重點確認 `XiliuNativeDocumentTests`、`XiliuNativeUITests`、`XiliuAppTests` 全數綠燈，尤其是 `UITests.swift`、`M12EnhancedCSTTests.swift` 與 `TidewayM22SubscriptionAndGroupingTests.swift`）。
3. **AppIcon 壓縮與視覺檢查**：
   - 執行 `python3 scripts/optimize_app_icon.py`，確認 `Resources/Branding/AppIcon.icns` 降至 ~180–250 KiB（< 350 KiB），並於 Finder / Dock 預覽確認 Retina 清晰無鋸齒。
4. **組裝 + Pre-Sign Strip + 簽署 + 驗證**：
   - `python3 scripts/package_release_candidate.py --products .build/release`
   - 驗證 `package-receipt.json` 中 `"swiftBinariesStripped": true` 且 4 個 Swift 執行檔大小進一步縮小。
   - 執行 Xcode Apple Development 簽署與 `python3 scripts/validate_signed_app.py --mode signed --expected-team 6358D94W6V --app ...`，確認 0 errors（含 `codesign --verify --deep --strict`、`macho_body`、`AppIcon.icns` `b"icns"` 檢核）。

---

## 6. 完成交接與提交規範

- 確認 `git diff` 未誤刪 `evaluateEphemeralSchema` 或任何現役程式碼。
- 使用標準提交訊息：
  ```bash
  git add Package.swift Sources/ Resources/Branding/AppIcon.icns scripts/package_release_candidate.py scripts/optimize_app_icon.py
  git commit -m "perf(build): enable Swift -Osize dead_strip, pre-sign strip, icon optimize, and prune dead legacy UI code"
  ```
- 完成後於主進度表將 `WP-11` 狀態標記為 `DONE (REMOTE STATIC VERIFIED)`，並交棒給 `WP-12`。
