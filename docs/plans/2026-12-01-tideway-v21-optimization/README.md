# Tideway（汐流）macOS 客戶端 v21 效能／資源／體積大型升級與品牌統一交接總覽

> **適用對象**：遠端 ARM64 Linux VPS 上的 Antigravity 實作代理，以及後續拉回本機 macOS 執行編譯、驗證、簽署與打包交付之本機整合代理／維護者。  
> **倉庫目標**：`kofttlcc/tideway`（GitHub 私有倉庫）  
> **英文品牌統一**：`Tideway`（保留中文品牌「汐流」，全庫零 `surge` 字符）  
> **本輪執行範圍**：**Phase 1 ＋ Phase 2 ＋ 收尾全專案品牌統一（`WP-01` ~ `WP-14`）**。**嚴禁私自執行 Phase 3**（裁剪 `with_tailscale` / `with_naive_outbound` / `with_acme` / `with_dhcp` 或架構重寫）；Phase 3 須待本機實測完本輪成品後由使用者另行決策。

---

## 1. 必讀文件索引（請依序閱讀）

| 順序 | 文件 | 用途 |
|---:|---|---|
| 1 | [README.md](./README.md)（本檔） | 總覽、量化目標、工作包依賴圖、即時狀態看板與提交紀律 |
| 2 | [00-design-principles-and-guardrails.md](./00-design-principles-and-guardrails.md) | 設計原則、Swift 6／macOS 13／Go CGO 編譯防呆、安全驗簽邊界與品牌更名紅線 |
| 3 | [01-remote-agent-kickoff-prompt.md](./01-remote-agent-kickoff-prompt.md) | 遠端 Linux VPS Antigravity 首次開工與中途斷線續跑之標準啟動提示詞 |
| 4 | [02-file-change-matrix.md](./02-file-change-matrix.md) | 全部受影響檔案之逐檔改動矩陣與 `WP-14` 目錄／路徑更名總表 |
| 5 | `work-packages/WP-01-*.md` ~ `WP-14-*.md` | 14 份可直接領取執行之原子工作包（每包含精確行號、Before/After 程式碼區塊、遠端靜態自檢與本機驗收命令） |
| 6 | [03-local-mac-integration-and-release-runbook.md](./03-local-mac-integration-and-release-runbook.md) | 拉回本機 macOS 後之編譯除錯、單元測試、真實存量資料遷移驗證、Apple Development 簽署與 `.pkg` 產出操作手冊 |

---

## 2. 本輪升級目標與實測基線對照

| 指標維度 | 優化前本機實測基線（`v20.17`） | 本輪完成預期目標（待本機實測驗證） | 主要貢獻工作包 |
|---|---|---|---|
| **背景待機 CPU** | 4 進程合計 ~12%–22%（`XiliuApp` 單核燒 15–20%、`NativeCoreWorker` 1.4–1.7%、看門狗每 8s spawn root `pfctl`） | 4 進程待機合計 **< 0.5%**（`XiliuApp` 待機 < 0.2%，降 **100×+**） | WP-01, WP-04, WP-05 |
| **背景駐留記憶體（RSS）** | 4 進程合計 ~360–370 MB（`NativeTUNHelper` / `NativeRuntimeAgent` 各 ~30 MB 誤拉 `AppKit`/`Metal`） | 關窗背景待機降至 **~55–95 MB**（守護進程各壓至 ~6–12 MB，核心 ~35–55 MB） | WP-02, WP-04, WP-06 |
| **冷啟動與熱重載 I/O** | 啟動跨進程重讀驗簽 **~8–12+ GiB** ＋ 同步重播 32.6 MiB 日誌；熱重載重讀 **~4.2 GiB** | 驗簽 I/O 降至 **< 0.15 GiB（降 50×–100×）**；啟動移出日誌／流量同步阻塞；熱重載免 4 GB 重讀 | WP-02, WP-03, WP-09 |
| **TUN 資料面與建連速度** | 逐封包全域鎖＋CGO+ObjC+4 syscalls+JSON；25ms `kevent` 空醒；`find_process` 新連線全 UID 暴力掃描 | 移除逐封包 CGO+JSON 與鎖爭搶、零 25ms 空醒、優化 `mixed` UDP 批次＋`EXP_SendMsgX`；純觀測 `find_process` 快 **50×–100×** | WP-01, WP-07 |
| **日常操作流暢度** | 存檔 25+ 檔／~55 `fsync`；100 節點訂閱重解析 200+ 次；URLTest 6 批串行＋3 次探測；FakeIP 每 250ms `fsync` | 存檔合併提交、訂閱單次批次 CST＋平行抓、URLTest 16–24 併發、FakeIP 20s 防抖、規則集 `.srs` 預編譯 | WP-08, WP-09 |
| **安裝包與本機磁碟佔用** | `.pkg` 69.9 MiB（gzip）；單份展開 210 MiB；本機實佔 **11.21 GiB**（37 份未清舊備份） | `.pkg` **~18–24 MiB**（`pbzx`）；AFSC 實佔 **~45–55 MiB**（對比本機 11.21 GiB 縮 **200×+**） | WP-10, WP-11, WP-12 |
| **英文品牌統一與無損遷移** | `Xiliu` 與 `Tideway` 混用 | 全專案目錄、Target、App、介面英文、識別字統一為 **`Tideway`**（保留中文「汐流」），舊 `Xiliu` 無損平滑遷移 | WP-14 |

---

## 3. 工作包相依關係圖（DAG）

```mermaid
flowchart TD
    WP01["WP-01: TUN 資料面與空醒根除"] --> WP02["WP-02: Core 驗簽去重與 Go GC"]
    WP02 --> WP03["WP-03: Swift 驗簽快取與啟動解鎖"]
    WP03 --> WP05["WP-05: Watchdog 去 8s pfctl 與事件化"]
    WP03 --> WP06["WP-06: 守護進程去 AppKit 與模組拆分"]
    WP04["WP-04: UI 刷新風暴根除與關窗待機"] --> WP08["WP-08: 流量統計/存檔/FakeIP 優化"]
    WP01 --> WP07["WP-07: find_process 分級雙路徑"]
    WP02 --> WP09["WP-09: 重載/訂閱/URLTest/規則集"]
    WP03 --> WP09
    WP04 --> WP09
    WP02 --> WP10["WP-10: 合併 native-sing-box 進 Worker"]
    WP06 --> WP10
    WP06 --> WP11["WP-11: Swift -Osize/strip/圖示/死碼"]
    WP10 --> WP11
    WP02 --> WP12["WP-12: pkgbuild pbzx + 備份保留 + AFSC"]
    WP03 --> WP12
    WP10 --> WP12
    WP11 --> WP12
    WP07 --> WP13["WP-13: 單元測試/壓測/遠端靜態驗證腳本"]
    WP08 --> WP13
    WP09 --> WP13
    WP12 --> WP13
    WP13 --> WP14["WP-14: 全庫更名 Tideway + 舊 Xiliu 無損遷移"]
```

---

## 4. 遠端接手執行紀律（強制遵守）

1. **工作分支**：從 `main` 建立單一長程整合分支 `feat/tideway-v21-upgrade`（所有工作包依嚴格拓撲順序提交於此分支）。
2. **嚴守 1 Work Package = 1 Atomic Commit**：
   - 領取工作包前，先將下方看板該列狀態改為 `IN_PROGRESS`。
   - 嚴格依工作包規格修改檔案，**不得擅自擴大範圍、不得偷做後續工作包、不得執行 Phase 3**。
   - 完成該工作包所有「第 4 節：遠端 Linux ARM64 靜態自檢指令」，確認全數通過（退出碼為 0）。
   - 將看板該列狀態改為 `DONE_REMOTE`，填入 Commit SHA 與精簡備註，並依各工作包規定的標準 Commit 訊息提交並 `git push origin feat/tideway-v21-upgrade`。
3. **無 macOS 編譯器誠實原則**：遠端 Linux VPS 無法編譯 Swift macOS 與 Darwin CGO，因此看板只可標註 `DONE_REMOTE`，**嚴禁在未經本機 macOS 實機編譯與實測前標註為 `VERIFIED_LOCAL`**。
4. **交接斷點續跑**：若遠端會話中斷或重開新對話，新會話只需讀取本檔看板，找到第一個非 `DONE_REMOTE` 的工作包即可無縫接續。

---

## 5. Work Package 即時狀態看板（Status Ledger）

> 狀態定義：`PENDING`（待領取）｜`IN_PROGRESS`（進行中）｜`DONE_REMOTE`（遠端實作與靜態自檢完成、已提交，待本機 macOS 驗證）｜`VERIFIED_LOCAL`（本機 macOS 編譯、測試與實機驗證通過）

| WP | 階段 | 工作包文件 | 前置依賴 | 狀態 | Commit SHA | 備註／遠端自檢摘要 |
|---|---|---|---|---|---|---|
| WP-01 | Phase 1 | [WP-01-tun-dataplane-and-idle-wakeup.md](./work-packages/WP-01-tun-dataplane-and-idle-wakeup.md) | 無 | `DONE_REMOTE` | `53c3bb3` | 12 檔改動；TUN 純 C 複驗/去 25ms kqueue/gVisor 批次讀/EXP_SendMsgX/PF_ROUTE 事件化/mixed 預設自檢全過，待本機 macOS 編譯與實機驗證 |
| WP-02 | Phase 1 | [WP-02-core-verification-dedup-and-gc.md](./work-packages/WP-02-core-verification-dedup-and-gc.md) | WP-01 | `DONE_REMOTE` | `eb86b27` | 9 檔改動；父程序驗簽單次去重/純 C 快速重驗/WorkerSHA256 串流/Go GC 112MiB+FreeOSMemory 自檢全過，待本機 macOS 編譯與實機驗證 |
| WP-03 | Phase 1 | [WP-03-swift-verification-and-startup-unblock.md](./work-packages/WP-03-swift-verification-and-startup-unblock.md) | WP-02 | `DONE_REMOTE` | `59aada6` | 11 檔改動；零拷貝 SHA-256/並行驗簽/單次 Trust 透傳/WorkerPinCache/Logbook Checkpoint+自動輪轉/異步統計載入自檢全過，待本機 macOS 編譯與實機驗證 |
| WP-04 | Phase 1 | [WP-04-ui-reactive-storm-and-standby.md](./work-packages/WP-04-ui-reactive-storm-and-standby.md) | 無 | `DONE_REMOTE` | `31dd853` | 13 檔改動；批次 connections+O(1) activeCount/零正則 ANSI/diagnosticsRevision/TidewayTelemetryStore 拆分/去 GeometryReader/選單列待機+8MiB 預算自檢全過，待本機 macOS 編譯與實機驗證 |
| WP-05 | Phase 1 | [WP-05-watchdog-pfctl-and-daemon-event-loop.md](./work-packages/WP-05-watchdog-pfctl-and-daemon-event-loop.md) | WP-03 | `DONE_REMOTE` | `fd1b95d` | 14 檔改動；看門狗預設 60s/PF 300s 快取/kqueue EVFILT_PROC+PF_ROUTE/Trust.revalidate openat 優化/Agent 5s 自檢全過，待本機 macOS 編譯與實機驗證 |
| WP-06 | Phase 1 | [WP-06-daemon-appkit-removal-and-module-split.md](./work-packages/WP-06-daemon-appkit-removal-and-module-split.md) | WP-03 | `DONE_REMOTE` | `d1bfc08` | 背景層零 AppKit/UserNotifications；IOKit 電源休眠監聽+IOAllowPowerChange；ScriptWorker 去 XiliuCore；靜態拆分 TidewayDaemonCore/TidewayTUNCore+NativeTUNResourceGuard 自檢全過，待本機 macOS 編譯與實機驗證 |
| WP-07 | Phase 2 | [WP-07-find-process-tiered-dual-path.md](./work-packages/WP-07-find-process-tiered-dual-path.md) | WP-01 | `DONE_REMOTE` | `1b7e986` | 11 檔改動；find_process 分級雙路徑（pcblist_n 快速觀測+單 PID 核驗/256 筆路徑 LRU/UID 快取/動態規則集自動升級）與設定面板開關+7 處偏好透傳自檢全過，待本機 macOS 編譯與實機驗證 |
| WP-08 | Phase 2 | [WP-08-traffic-stats-and-workspace-save.md](./work-packages/WP-08-traffic-stats-and-workspace-save.md) | WP-04 | `DONE_REMOTE` | `8bb886b` | 9 檔改動；流量統計 SQLite WAL 背景增量落盤+v1 遷移+O(1) totals+可見性閘門+256 筆 LRU/工作區批次 fsync+history-floor 留存修剪/FakeIP 20s 防抖+60s 上限+Reload 刷盤自檢全過，待本機 macOS 編譯與實機驗證 |
| WP-09 | Phase 2 | [WP-09-reload-subscription-urltest-ruleset.md](./work-packages/WP-09-reload-subscription-urltest-ruleset.md) | WP-02, WP-03, WP-04 | `DONE_REMOTE` | `b9f82e0` | 12 檔改動；Reload 單次解析+TUN check 重用/CST mutateElements 批次訂閱更新+4 路並行/16 併發滑動測速去第 3 輪 URLTest/compile-ruleset .srs 編譯+副檔名預檢/O(N) UTF-8 行索引與背景格式化自檢全過，待本機 macOS 編譯與實機驗證 |
| WP-10 | Phase 2 | [WP-10-merge-native-sing-box-into-worker.md](./work-packages/WP-10-merge-native-sing-box-into-worker.md) | WP-02, WP-06 | `DONE_REMOTE` | `c0abaa2` | 抽出 singboxcli 套件並接入 NativeCoreWorker --mode cli（保留 WP-02 記憶體策略與 WP-09 compile-ruleset）；全量 Swift 執行期與 9 支建置/打包/簽署/驗證腳本統一對齊 Helpers/NativeCoreWorker 並顯式禁止 Resources/native-sing-box 回流；待本機 macOS 編譯與實機驗證 |
| WP-11 | Phase 2 | [WP-11-swift-size-flags-strip-and-icon.md](./work-packages/WP-11-swift-size-flags-strip-and-icon.md) | WP-06, WP-10 | `DONE_REMOTE` | `ac4af9f` | Package.swift Release -Osize/-Wl,-dead_strip（保留 WP-06/WP-08 設定）；package_release_candidate.py 簽署前 strip Swift 執行檔與預設 Release 產物路徑；新增 optimize_app_icon.py（遠端無 Pillow，待 macOS sips 執行壓縮）；刪除舊表單死碼並完整保留 evaluateEphemeralSchema 與 Controls.swift；待本機 macOS 編譯與實機驗證 |
| WP-12 | Phase 2 | [WP-12-pkg-pbzx-backup-retention-and-afsc.md](./work-packages/WP-12-pkg-pbzx-backup-retention-and-afsc.md) | WP-02, WP-03, WP-10, WP-11 | `DONE_REMOTE` | `fb74c5d` | package_local_self_use.py 與 package_local_update.py 啟用 pkgbuild pbzx（--min-os-version 13.0 --compression latest）；preinstall 備份上限裁剪至最新 1 份；postinstall 於 --local-service-finalize 前執行 AFSC ditto -x --hfsCompression 與 root:wheel/chmod -RN 驗證；POSIX sh -n 通過，待本機 macOS 實機驗證 |
| WP-13 | Phase 2 | [WP-13-remote-static-and-regression-tests.md](./work-packages/WP-13-remote-static-and-regression-tests.md) | WP-07 ~ WP-12 | `DONE_REMOTE` | `be908c6` | 新增 scripts/remote_static_verify.py（支援 --post-rebrand）；補齊 8 組 Go 回歸測試與 5 組 Swift Testing V21 回歸/壓測套件（均採 APFSCoWTestSupport 與 defer 清理）；同步 4 支既有測試至 Helpers/NativeCoreWorker；remote_static_verify.py 全綠通過，待本機 macOS 編譯與實測 |
| WP-14 | Rebrand | [WP-14-full-rebrand-to-tideway-and-migration.md](./work-packages/WP-14-full-rebrand-to-tideway-and-migration.md) | WP-13 | `DONE_REMOTE` | `HEAD` | 全專案目錄/Package/Swift/Go/C/Plist/腳本原子更名 Xiliu→Tideway（100% 保留中文「汐流」）；新增 LegacyXiliuMigration.swift 與 6 項遷移單元測試、加密備份/工具結果/FakeIP 舊檔相容讀取、preinstall 舊服務/PF Anchor 清理與合併備份裁剪；remote_static_verify.py --post-rebrand 全綠通過，待本機 macOS 編譯/簽署/實機驗證 |

---

## 6. 建議線性執行順序（單一遠端代理順序領取用）

`WP-01` → `WP-02` → `WP-03` → `WP-04` → `WP-05` → `WP-06` → `WP-07` → `WP-08` → `WP-09` → `WP-10` → `WP-11` → `WP-12` → `WP-13` → `WP-14`
