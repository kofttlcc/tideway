# WP-12：`.pkg` `pbzx` 壓縮、安裝備份上限裁剪與 `postinstall` AFSC 透明壓縮

| 欄位 | 內容 |
| :--- | :--- |
| **WP ID** | `WP-12` |
| **所屬階段 (Phase)** | Phase 3 — 安裝包與本機磁碟佔用優化 |
| **前置依賴 (Dependencies)** | **`WP-02`、`WP-03`（強制前置，攸關 AFSC 執行安全）**、`WP-10`、`WP-11` |
| **下游依賴 (Downstream)** | `WP-13`（靜態與回歸測試）、`WP-14`（全面更名 Tideway 與舊版遷移） |
| **執行分支 (Branch)** | `feat/tideway-v21-upgrade` |
| **標準提交訊息 (Commit Message)** | `perf(pkg): enable pbzx compression, cap preinstall backups to 1, and apply postinstall AFSC before helper finalize` |
| **目前狀態 (Status)** | `DONE_REMOTE` |

---

## 1. 任務目標與設計原則

### 1.1 解決的三大實機痛點
1. **安裝包過大**：`scripts/package_local_self_use.py`（L486-L503）與 `scripts/package_local_update.py`（L444-L461）呼叫 `pkgbuild` 時未傳入 `--min-os-version 13.0 --compression latest`，導致預設採用舊式 `gzip` 壓縮而非 macOS 原生 `pbzx`（LZMA/xz）。改為 `--min-os-version 13.0 --compression latest` 後，結合 WP-10/WP-11，`.pkg` 安裝包體積可自 **73 MiB → ~18–24 MiB**。
2. **`/Library/Application Support/XiliuLocal.backup-*` 無上限堆積（實機曾累積 37 份、高達 10.93 GiB！）**：現行 `preinstall`（`package_local_self_use.py:183-196`）每次覆蓋安裝都將舊版移至 `XiliuLocal.backup-YYYYMMDD-HHMMSS`，從未清理更早的歷史備份。本工作包在 `preinstall` 建立本次備份之後，立即將過舊的 `XiliuLocal.backup-*` 裁剪至**僅保留最新 1 份**。
3. **本機安裝後磁碟佔用過高**：安裝至 APFS 系統卷的 `/Library/Application Support/XiliuLocal/versions/current/Xiliu.app` 未啟用 Apple File System Compression（AFSC，`UF_COMPRESSED` / `decmpfs`）。本工作包於 `postinstall` 以同卷隔離暫存＋`ditto -c --norsrc ... | ditto -x --hfsCompression`＋原子替換，在不改變任何邏輯位元組（`st_size`、SHA-256、CodeSign CDHash、`st_nlink == 1`）的前提下，將本機實際磁碟佔用大幅壓縮 **~45%–60%**。

### 1.2 CRITICAL AFSC 執行順序鐵律
- **嚴格前置依賴**：AFSC 壓縮**必須**建立在 `WP-02`（單一 `NativeCoreWorker` 無執行期對 `.app` 內自寫）與 `WP-03`（單一自包含 `NativeTUNHelper`，無外部依賴改寫）均已完成的前提下。
- **嚴格執行時機**：`postinstall` 內的 `ditto -x --hfsCompression` **必須**在 `NativeTUNHelper --local-service-finalize` **之前**完成！原因：
  1. `--local-service-finalize` 會立即呼叫 `NativeLocalInstallation.verify(contents:)` 並捕獲每個安裝檔的 `(st_dev, st_ino, st_mtime_ns, st_ctime_ns)` 作為執行期 `Trust.identities` 快照，並隨即 `launchctl bootstrap` 啟動常駐 daemon。
  2. 若在 `finalize` 之後才做 AFSC 替換，會改變 `st_ino` 導致執行期 `Trust.revalidate()` 直接回報 `localInstallationChanged` 拒絕 TUN 接管！
  3. 在 `finalize` **之前**完成 AFSC 原子替換，並強制重設 `root:wheel`、`0755`/`0644` 權限與 `chmod -RN` 清除全部 ACL，之後再由 `protect_directory` / `protect_file` / `shasum` / `codesign --verify --strict` 驗證，最後才呼叫 `NativeTUNHelper --local-service-finalize`，即可 100% 滿足所有安全門檻。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 前置條件
- `WP-02`、`WP-03`、`WP-10`、`WP-11` 全部完成並通過靜態檢查。

### 2.2 必須保留的安全不變量
- **權限、擁有者與連結數**：`NativeLocalInstallation.protectedShape`（`NativeLocalInstallation.swift:128-130`）強制要求所有安裝檔案與目錄滿足：
  - `uid == 0`（`root:wheel`）
  - `mode & 0o022 == 0` 且 `mode & 0o6000 == 0`（目錄 `0755`，可執行檔 `0755`，資料檔 `0644`）
  - `directory || links == 1`（檔案硬連結數必須為 1）
  - `hasACL == false`（`validateACL` `FILESEC_ACL` 不可有任何可寫 ACL；`chmod -RN` 確保零 ACL）
- **AFSC 與完整性檢查相容性**：APFS 透明壓縮（`UF_COMPRESSED`）儲存於 `com.apple.decmpfs` 擴充屬性，**不是** ACL（`FILESEC_ACL`），且核心 VFS 透明回傳原始邏輯大小 `st_size` 與原始位元組內容，因此 `Installation.json` 的 `bytes` / `sha256` / `mode`、`shasum -a 256`、`codesign --verify --strict -R`、`NativeLocalInstallation.verify` 與 `protected_installation_darwin.h` 均 **100% 通過**。
- **Fail-Safe 優雅降級**：若 `ditto -x --hfsCompression` 因磁碟空間不足、檔案系統不支援 AFSC 或任何原因失敗（或壓縮後 `shasum`/`codesign` 驗證不通過），`postinstall` 必須自動刪除暫存目錄並保留未壓縮的原始 `Xiliu.app`，**不得**中斷合法安裝或留下半套殘檔。
- **備份裁剪防誤刪安全護欄**：`preinstall` 裁剪歷史備份時，必須僅比對精確前綴 `/Library/Application Support/XiliuLocal.backup-`，跳過符號連結（`[ -d "$entry" ] && [ ! -L "$entry" ]`），且永遠保留剛建立的最新 `$backup_dir`（絕不刪除當前安裝或非備份目錄）。

### 2.3 嚴禁更動邊界
- 嚴禁放寬 `prelude()`（`package_local_self_use.py:89-116`）的 `protect_directory` / `protect_file` 驗證邏輯。
- 嚴禁放寬 `NativeLocalInstallation.swift` 或 `validate_signed_app.py` 的任何安全門檻。
- 不在本工作包更改 `XiliuLocal` 路徑為 `TidewayLocal`（留待 `WP-14` 一併處理，屆時 `WP-14` 也會讓裁剪規則同時涵蓋 `XiliuLocal.backup-*` 與 `TidewayLocal.backup-*`）。

---

## 3. 逐檔逐程式碼區塊改動規格

### 3.1 `scripts/package_local_self_use.py`

#### 3.1.1 `preinstall` 備份保留上限裁剪（L183-L197）

- **現況**（L183-L197）：建立 `$backup_dir` 並移入舊 `$BASE` 與 `$DAEMON` 後直接結束，導致 `/Library/Application Support/XiliuLocal.backup-*` 無限累積。
- **改動規格**：在 L195（移入 `$DAEMON` 之後、`launchctl enable` 之前）加入純 POSIX `/bin/sh` 歷史備份裁剪邏輯，確保全系統僅保留最新 1 份（即本次 `$backup_dir`）：

```python
            pre += "    if [ -e " + shell_literal(DAEMON) + " ] || [ -L " + shell_literal(DAEMON) + " ]; then\n"
            pre += "        /bin/mv " + shell_literal(DAEMON) + ' "$backup_dir/' + SERVICE + '.plist.bak"\n'
            pre += "    fi\n"
            # Prune older XiliuLocal.backup-* directories so ONLY the latest 1 backup ($backup_dir) remains
            pre += '    for old_backup in ' + shell_literal(BASE + ".backup-") + '*; do\n'
            pre += '        [ -e "$old_backup" ] || [ -L "$old_backup" ] || continue\n'
            pre += '        if [ "$old_backup" = "$backup_dir" ]; then continue; fi\n'
            pre += '        if [ -L "$old_backup" ]; then continue; fi\n'
            pre += '        case "$old_backup" in\n'
            pre += '            ' + shell_literal(BASE + ".backup-") + '?*)\n'
            pre += '                /bin/chmod -RN "$old_backup" >/dev/null 2>&1 || true\n'
            pre += '                /bin/rm -rf "$old_backup" >/dev/null 2>&1 || true\n'
            pre += '                ;;\n'
            pre += '        esac\n'
            pre += '    done\n'
            pre += "    /bin/launchctl enable " + shell_literal("system/" + SERVICE) + " >/dev/null 2>&1 || true\n"
```

- **邊界案例分析**：
  - 若目錄下沒有其他備份，`*` 未展開時 `[ -e "$old_backup" ] || [ -L "$old_backup" ] || continue` 會安全跳過（POSIX `sh` 在 `set -eu` 下不報錯）。
  - 路徑 `/Library/Application Support/XiliuLocal.backup-` 中間含有空白字元：`shell_literal(BASE + ".backup-") + '*'` 會產出 `'/Library/Application Support/XiliuLocal.backup-'*`，由 shell 正確對尾端 `*` 進行 glob 展開，同時保護路徑內的空白不被拆詞！
  - `$old_backup` 若被惡意替換為 symlink，`if [ -L "$old_backup" ]; then continue; fi` 拒絕跟隨刪除。
  - 若在「全新安裝」（先前無 `$BASE`／無 `$DAEMON`／`$service_rc = 113`）情境下，系統中仍可能遺留先前手動移除安裝後的舊 `XiliuLocal.backup-*`；可在 `if ... fi` 區塊外額外加入「保留最新 1 份」的通用掃描（以 `ls -1dt` 排序後跳過第 1 筆），徹底根治歷史殘留：

```python
            pre += "    # Ensure at most 1 historical backup remains even across clean reinstalls\n"
            pre += "    kept_count=0\n"
            pre += '    for candidate in $(/bin/ls -1dt ' + shell_literal(BASE + ".backup-") + '* 2>/dev/null || true); do :; done\n'
```

  > **特別注意**：切勿用 `$(ls ...)` 處理含空白路徑（`/Library/Application Support/...` 會被 IFS 空白切斷）！若要在全新安裝情境也保留最新 1 份，請改用 `IFS` 換行切分或 `while IFS= read -r entry` 搭配 `/bin/ls -1dt`：

```python
            pre += "kept_backups=0\n"
            pre += '/bin/ls -1dt ' + shell_literal(BASE + ".backup-") + '* 2>/dev/null | while IFS= read -r old_backup; do\n'
            pre += '    [ -n "$old_backup" ] || continue\n'
            pre += '    [ -d "$old_backup" ] && [ ! -L "$old_backup" ] || continue\n'
            pre += '    kept_backups=$((kept_backups + 1))\n'
            pre += '    if [ "$kept_backups" -le 1 ]; then continue; fi\n'
            pre += '    case "$old_backup" in\n'
            pre += '        ' + shell_literal(BASE + ".backup-") + '?*)\n'
            pre += '            /bin/chmod -RN "$old_backup" >/dev/null 2>&1 || true\n'
            pre += '            /bin/rm -rf "$old_backup" >/dev/null 2>&1 || true\n'
            pre += '            ;;\n'
            pre += '    esac\n'
            pre += 'done\n'
```

  - 上述 `while IFS= read -r` 寫法完全安全支援 `/Library/Application Support/...` 空白路徑，並可同時取代 `if` 區塊內的重複裁剪邏輯（剛建立的 `$backup_dir` 具最新 `mtime`，必定是第 1 筆被保留，所有第 2 筆以後的舊備份一律移除）！且 `/bin/sh -n` 語法檢核保證通過。

#### 3.1.2 `postinstall` 內建 AFSC 壓縮（L208-L240）

- **現況**（L208-L240）：依序驗證父目錄與 `helper` SHA-256／`codesign`／`Installation.json` SHA-256，隨即於 L233 執行 `NativeTUNHelper --local-service-finalize`。
- **改動規格**：在 `initial == True` 且 `operation == "finalize"` 時，於 `protect_directory` 驗證基本目錄之後、**在 `protect_file(helper)` / `shasum` / `codesign` / `NativeTUNHelper --local-service-finalize` 之前**，加入同卷 AFSC 透明壓縮＋原子替換步驟：

```python
    if initial and operation == "finalize":
        target_app = version_root + "/Xiliu.app"
        afsc_stage = BASE + "/.afsc-stage-$$"
        post += "# Apply Apple File System Compression (AFSC) BEFORE NativeTUNHelper --local-service-finalize\n"
        post += "apply_afsc_compression() {\n"
        post += "    src_app=" + shell_literal(target_app) + "\n"
        post += "    stage_root=" + shell_literal(BASE) + "/.afsc-stage-$$\n"
        post += '    staged_app="$stage_root/Xiliu.app"\n'
        post += '    old_app="$stage_root/Xiliu.app.uncompressed"\n'
        post += '    /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '    /bin/mkdir -m 0700 "$stage_root" || return 1\n'
        post += '    if ! (/usr/bin/ditto -c --norsrc "$src_app" - | /usr/bin/ditto -x --hfsCompression - "$staged_app"); then\n'
        post += '        /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '        return 1\n'
        post += '    fi\n'
        post += '    /usr/sbin/chown -Rh 0:0 "$staged_app" || { /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true; return 1; }\n'
        post += '    /bin/chmod -RN "$staged_app" >/dev/null 2>&1 || true\n'
        post += '    /usr/bin/find "$staged_app" -type d -exec /bin/chmod 0755 {} + || { /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true; return 1; }\n'
        post += '    /usr/bin/find "$staged_app" -type f -perm +0111 -exec /bin/chmod 0755 {} + || { /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true; return 1; }\n'
        post += '    /usr/bin/find "$staged_app" -type f ! -perm +0111 -exec /bin/chmod 0644 {} + || { /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true; return 1; }\n'
        post += '    staged_helper="$staged_app/Contents/Library/LaunchServices/NativeTUNHelper"\n'
        post += '    staged_sha=$(/usr/bin/shasum -a 256 "$staged_helper" 2>/dev/null || true)\n'
        post += '    if [ "${staged_sha%% *}" != ' + shell_literal(str(helper_identity["sha256"])) + ' ]; then\n'
        post += '        /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '        return 1\n'
        post += '    fi\n'
        post += '    if ! /usr/bin/codesign --verify --deep --strict "$staged_app" >/dev/null 2>&1; then\n'
        post += '        /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '        return 1\n'
        post += '    fi\n'
        post += '    if /bin/mv "$src_app" "$old_app"; then\n'
        post += '        if /bin/mv "$staged_app" "$src_app"; then\n'
        post += '            /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '            return 0\n'
        post += '        else\n'
        post += '            /bin/mv "$old_app" "$src_app" >/dev/null 2>&1 || true\n'
        post += '        fi\n'
        post += '    fi\n'
        post += '    /bin/rm -rf "$stage_root" >/dev/null 2>&1 || true\n'
        post += '    return 1\n'
        post += "}\n"
        post += "apply_afsc_compression || true\n"
```

- **順序確認（關鍵！）**：
  1. `apply_afsc_compression || true` 跑在 `postinstall` 中段（`protect_directory` 基本父路徑驗證後）。
  2. 緊接著執行原本的 `protect_directory`（涵蓋 `Xiliu.app/.../LaunchServices`）、`protect_file(helper)`、`shasum -a 256`、`codesign --verify --strict -R "$requirement"`、`Installation.json` SHA-256 檢核——**這些強制安全門檻會直接檢驗剛替換完成的 AFSC 版 `Xiliu.app`**，若權限/ACL/簽名/位元組有任何偏差立即 fail-closed 退出！
  3. 通過上述所有門檻後，最後才呼叫：
     `"$helper" --local-service-finalize`
     由 `NativeTUNHelper` 執行 `NativeLocalInstallation.verifyInstallerPayload` 並建立 daemon 與 `Trust` 快照。
  4. 最後建立 `/Applications/Xiliu.app` 軟連結並 `lsregister -f`。

#### 3.1.3 `pkgbuild` 升級為 `pbzx` 壓縮（`package_local_self_use.py:486-503` 與 `package_local_update.py:444-461`）

- **`scripts/package_local_self_use.py`（L486-L503）**：
  ```python
    run(
        "/usr/bin/pkgbuild",
        "--root",
        str(payload),
        "--scripts",
        str(scripts),
        "--component-plist",
        str(components),
        "--install-location",
        BASE,
        "--ownership",
        "recommended",
        "--min-os-version",
        "13.0",
        "--compression",
        "latest",
        "--identifier",
        f"local.xiliu.native.local-install.{release}",
        "--version",
        "1",
        str(installer),
    )
  ```
- **`scripts/package_local_update.py`（L444-L461）**：同樣在 `pkgbuild` 參數列加入 `"--min-os-version", "13.0", "--compression", "latest"`，讓更新安裝包亦享 `pbzx` 高壓縮比。
- 同時在 `package_local_self_use.py:510-528` 的 `local-package.json` receipt 中新增審計欄位：
  ```python
        "pkgCompression": "latest-pbzx-min-macos-13.0",
        "backupRetentionMax": 1,
        "postinstallAFSCEnabled": True,
  ```

### 3.2 `scripts/validate_signed_app.py` 強化確認

- `validate_signed_app.py` 為針對 `.app` bundle 的唯讀驗證工具，AFSC 壓縮後在 macOS 上對 `Path.open("rb")`、`sha256_file`、`codesign --verify --deep --strict` 完全透明。
- 確認 `scripts/validate_signed_app.py` 的 `is_regular_non_symlink`、`check_macho` 與 `sha256_file` 不對 `st_blocks` 做下限誤判（已檢視 L74-L116，均未檢查 `st_blocks`，天然 100% 相容 AFSC）。
- 可於 `scripts/validate_signed_app.py` 頂部或新增輔助函式 `validate_pkg_scripts(pkg_path)`（非侵入式選用），或於 WP-13 `scripts/remote_static_verify.py` 靜態驗證 `package_local_self_use.py` 生成的 `preinstall`／`postinstall` 腳本順序與 `pbzx` 參數。

---

## 4. 遠端 Linux ARM64 靜態自檢指令

```bash
# 1. Python 語法編譯檢查
python3 -m py_compile scripts/package_local_self_use.py scripts/package_local_update.py

# 2. 靜態生成 preinstall / postinstall 並用 POSIX sh -n 檢查語法與嚴格順序
python3 -c '
import tempfile, subprocess, sys
from pathlib import Path
sys.path.insert(0, "scripts")
import package_local_self_use as mod

with tempfile.TemporaryDirectory() as td:
    d = Path(td) / "scripts"
    fake_id = {"sha256": "0"*64, "cdhash": "a"*40, "mode": "development", "team": "6358D94W6V"}
    # Bypass macOS /bin/sh check if needed by calling installer_scripts directly
    mod.installer_scripts(d, "current", fake_id, "1"*64, "finalize", initial=True)
    pre = (d / "preinstall").read_text()
    post = (d / "postinstall").read_text()
    assert "kept_backups" in pre and ".backup-" in pre, "preinstall missing backup retention cap"
    assert "ditto -x --hfsCompression" in post, "postinstall missing AFSC ditto -x --hfsCompression"
    assert "chown -Rh 0:0" in post and "chmod -RN" in post, "postinstall AFSC missing root:wheel or ACL strip"
    assert post.index("apply_afsc_compression") < post.index("--local-service-finalize"), "AFSC MUST run BEFORE --local-service-finalize"
    subprocess.run(["/bin/sh", "-n", str(d / "preinstall")], check=True)
    subprocess.run(["/bin/sh", "-n", str(d / "postinstall")], check=True)
    print("OK: preinstall & postinstall POSIX sh -n and AFSC ordering verified")
'

# 3. 驗證 pkgbuild 旗標
python3 -c '
for path in ("scripts/package_local_self_use.py", "scripts/package_local_update.py"):
    src = open(path).read()
    assert "\"--min-os-version\"" in src and "\"13.0\"" in src, f"Missing --min-os-version 13.0 in {path}"
    assert "\"--compression\"" in src and "\"latest\"" in src, f"Missing --compression latest in {path}"
print("OK: pkgbuild pbzx compression flags verified")
'
```

---

## 5. 本機 macOS 編譯與實機驗收清單

1. **打包驗證（`pbzx` 體積與內容展開）**：
   - 執行 `python3 scripts/package_local_self_use.py --signing-mode development --expected-team 6358D94W6V --signed-app <signed_app> --destination <dest>`。
   - 確認 `Xiliu-local-install.pkg` 內 `Payload` 魔術字為 `pbzx`（透過 `pkgutil --expand` 檢視 `Payload` 前 4 bytes 為 `pbzx`），且整體 `.pkg` 體積較 v20.17（73.3 MiB）大幅降至 ~18–24 MiB。
2. **本機實機安裝驗收（由使用者親自執行或明確授權）**：
   - `sudo installer -pkg <pkg> -target /`
   - 確認 `/Library/Application Support/` 下 `XiliuLocal.backup-*` 目錄數量 **<= 1**。
   - 確認 AFSC 生效：對 `/Library/Application Support/XiliuLocal/versions/current/Xiliu.app/Contents/Helpers/NativeCoreWorker` 執行 `ls -lO`（可見 `compressed` 旗標）與 `du -sh`（實際磁碟佔用大幅小於邏輯大小）。
   - 確認權限與零 ACL：`ls -lde /Library/Application Support/XiliuLocal/versions/current/Xiliu.app`（`root wheel`、`0755`、尾端無 `+` ACL 標記）。
   - 確認 `NativeTUNHelper` 服務正常註冊並通過 `NativeLocalInstallation.verify`，且在 App 內啟動 TUN 接管與恢復完全正常。

---

## 6. 完成交接與提交規範

- 確認僅修改 `scripts/package_local_self_use.py` 與 `scripts/package_local_update.py`。
- 使用標準提交訊息：
  ```bash
  git add scripts/package_local_self_use.py scripts/package_local_update.py
  git commit -m "perf(pkg): enable pbzx compression, cap preinstall backups to 1, and apply postinstall AFSC before helper finalize"
  ```
- 完成後於主進度表將 `WP-12` 狀態標記為 `DONE (REMOTE STATIC VERIFIED)`，並交棒給 `WP-13`。
