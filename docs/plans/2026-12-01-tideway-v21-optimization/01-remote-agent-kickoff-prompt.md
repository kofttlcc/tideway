# 遠端 ARM64 Linux VPS Antigravity 啟動與續跑提示詞範本

> **使用說明**：本機專案推送至私有倉庫 `kofttlcc/tideway` 後，在遠端 ARM64 Linux VPS 上將倉庫 clone 下來，直接開啟 Antigravity 並複製貼上以下提示詞即可全自動依序施工。

---

## 一、首次開工提示詞（從 WP-01 開始）

```text
請接手本專案（Tideway / 汐流 macOS 客戶端）的第一、二階段效能／資源／體積大型升級與全專案英文品牌統一更名任務。

【執行環境與前提】
- 當前機器為 ARM64 Linux VPS，沒有 macOS Xcode / Swift Darwin SDK 編譯環境，無法編譯 Swift macOS 目標或執行 Darwin CGO 編譯與 Apple 簽署。
- 你的職責是：嚴格按照交接文件與工作包規格，依序完成 WP-01 到 WP-14 的全部源碼改寫、單元測試撰寫、遠端可執行的靜態自檢腳本驗證，每完成一個工作包就更新進度看板並做一次乾淨提交推送；全部 14 個工作包完成後會由維護者拉回本機 macOS 統一編譯除錯、實機測試、簽署與打包。
- 嚴禁執行 Phase 3（不得裁剪 Go 協議 build tags 如 with_tailscale / with_naive_outbound / with_acme / with_dhcp）。

【必讀交接文件（開始動手前務必先讀完）】
1. docs/plans/2026-12-01-tideway-v21-optimization/README.md
2. docs/plans/2026-12-01-tideway-v21-optimization/00-design-principles-and-guardrails.md
3. docs/plans/2026-12-01-tideway-v21-optimization/02-file-change-matrix.md

【嚴格施工紀律】
1. 先從 main 建立並切換至分支 `feat/tideway-v21-upgrade`（若已存在則直接續用）。
2. 嚴格依照 README.md 順序逐一執行：WP-01 → WP-02 → ... → WP-14。每次只領取一個工作包，先完整閱讀對應的 `work-packages/WP-XX-*.md` 以及該包涉及的所有目標源碼檔，再動手修改。
3. 嚴守 `00-design-principles-and-guardrails.md` 所有防呆紅線：
   - 維持 `.macOS(.v13)`，嚴禁使用 `@Observable` 等 macOS 14+ 專屬 API；
   - 遵守 Swift 6 嚴格並發（`Sendable`、`nonisolated CustomReflectable`、禁協作池 `DispatchSemaphore`、跨模組符號正確標註 `package`/`public`）；
   - 嚴守 Go Darwin CGO 標頭／型別／`@autoreleasepool`／記憶體釋放配對；
   - 不弱化任何簽署、Team ID、CDHash、受保護路徑、XPC 或 Library Validation 安全檢查，`NativeTUNHelper` 維持單檔自包含；
   - 全庫零 `surge` 字符；`WP-14` 執行全專案 `Xiliu` → `Tideway` 更名時完整保留中文「汐流」並實作舊資料與服務無損遷移。
4. 每完成一個工作包：
   - 必執行該工作包第 4 節的所有遠端 Linux 靜態自檢命令並確認退出碼為 0；
   - 更新 `README.md` 狀態看板為 `DONE_REMOTE` 並填寫 Commit 摘要（嚴禁填寫 `VERIFIED_LOCAL`）；
   - 依工作包指定訊息提交單一原子 Commit 並推送至 `origin feat/tideway-v21-upgrade`。
5. 當 WP-01 ~ WP-14 全部標記為 `DONE_REMOTE` 且推送完成後，執行 `python3 scripts/remote_static_verify.py --post-rebrand` 總檢，確認全數通過後向我彙報完整進度、所有 Commit 清單與任何需於本機 macOS 特別留意的編譯／驗證風險點。

請現在就讀取 README.md 與 00-design-principles-and-guardrails.md，建立分支並從 WP-01 開始執行！
```

---

## 二、中途斷線／開新對話續跑提示詞

```text
請從上次中斷的進度繼續執行 Tideway（汐流）v21 大型升級與品牌統一任務。

請先執行以下三個動作再繼續施工：
1. 確認當前在 `feat/tideway-v21-upgrade` 分支，並執行 `git status` 與 `git log --max-count=10 --oneline` 檢查工作區與已提交進度。
2. 讀取 `docs/plans/2026-12-01-tideway-v21-optimization/README.md` 的狀態看板與 `00-design-principles-and-guardrails.md` 的紅線規範。
3. 從看板上第一個狀態非 `DONE_REMOTE`（即 `IN_PROGRESS` 或 `PENDING`）的工作包繼續依序執行，直到 WP-14 全部完成、`python3 scripts/remote_static_verify.py --post-rebrand` 全數通過並推送至 `origin feat/tideway-v21-upgrade`。

所有防呆紅線（Swift 6 / macOS 13 / Go Darwin CGO / 安全契約不降級 / 1 WP = 1 Commit / 零 surge / 嚴禁做 Phase 3）皆與原規範一致。請立即檢查狀態並接續執行。
```
