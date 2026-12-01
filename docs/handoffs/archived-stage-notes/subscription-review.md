# Subscriptions worker 候選覆核

只修改 staging 的 `NativeAppSubscriptions.swift`、`NativeSubscriptionsView.swift`；本目錄保存改前／改後副本、SHA-256、`subscriptions.patch` 和 `verification.json`。Root 的 `NativeFunctionCompletenessSubscriptionsChecks.swift`、dispatcher、版本 pack 接線、build/cache 與 GUI 均未修改或執行。

## 行為

- 「重新產生來源設定」只在已採用來源非空、沒有未採用候選且 coreCheck 已 joined 時啟用；GUI 另沿用 available 忙碌限制。模型入口同樣 guard，不會因按此鍵撤回或操作既有候選。行為仍是 `change(state)`，依已採用版本重產有效 metadata；沒有宣稱完成候選 check／review。
- select 的 hasUnsubmitted guard 保持在任何狀態變更之前；受阻時來源、格式、選項、輸入及候選保持原狀。
- `restoreSelectedSourceOptions()` 只用 selected.current 的 persisted format、pinImplicit、allowEmpty，並同步現有 rollback／route 顯示。同步區段 suppress 三個 didSet 的 invalidate，避免把被動 UI 還原誤當使用者重新解讀／取消 Task。
- select、成功 adopt、documentChanged 呼叫此同步。adopt 在正常安裝已採用版本與明確完成候選後，把選取指向實際 target；documentChanged 保留原本跨文件重置行為，再顯示新文件目前版本。
- originChanged 沿用現有輸入失效行為，不還原格式／flags。普通 regenerate 也不同步這些欄位，故使用者正在輸入新來源時的明確選项不會被目前舊來源覆寫。
- 不修改來源原件、版本 bytes、database schema、NativeTransport 或公開 API 簽名。

## root probe 覆核

現有入口 `NativeProductSelfCheck.fcSubscriptionsProbe(repaired: Bool)` 由 root 持有。預期：A configuration／false／false、B outboundsArray／true／true → A/B 選取各自還原 → nil candidate 的 regenerate 啟用且無 failure → 有 candidate 時停用且 candidate 完整保留 → discard → save/reopen 後 UI 等於 selected.current。

已向 root 建議增加 A flags false 的明確 assert，以及 B 新來源 originChanged 後手選格式／flags 不被 A 還原的 assert。另建議 candidate 存在時嘗試 select(A)，核對 selectedID、inputOrigin、format/flags、candidate ID／原 bytes 全部保持；root 可按現有 probe 增補，worker 未寫 probe 檔。

Root baseline `339486b4` 卡在尚未選取固定原生核心組合，兩個目標 bug 尚未由 baseline GUI 觀察。此處改前 pin 是來源基線，不代表原 GUI 已成功執行；版本清單／普通選取前置由 root 解決。

## 驗證

兩個分配檔案的 `swiftc -frontend -parse` exit 0；前後來源副本讀回相同，完整 diff 在同目錄。Swift 6 typecheck/build、版本選取前置及實際 A/B／regenerate／候選／save-reopen GUI 驗收尚由 root 執行。
