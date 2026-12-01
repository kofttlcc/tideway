# 睡眠與喚醒期間的腳本派送

更新：2026-09-11。對應主計劃的 F34／F35：睡眠期間不執行排程；錯過的 cron 預設跳過，明確選擇 catch-up-once 才補一次。本次修正已接入產品 `ProductRuntime` 及 `NativeScriptSupervisor`，產品包為 `Xiliu-20260911-111240-433875.app`。實體睡眠、NSWorkspace 通知投遞、系統網路恢復仍未驗收。

## 已確認的問題與修正

修正前 `willSleep()` 只要求取消脚本，沒有持續的睡眠派送限制，也沒有等待已擁有的 worker 完成回收。[原始失敗回條](../evidence/sleep-baseline.json) 在兩個真實沙盒 worker 已啟動、第三個 event 排隊後，確認睡眠方法返回時取消／回收尚未全部完成。該輪在第二项失敗即停止，未把後續情境當作已觀察到的失敗。

現在先同步設定 sleeping、更新 power generation、固定需等待的 task 集合，再取消所有既有 token、retest 與排隊工作；逐一取消 host RPC，最後等待已捕獲的 task。重複或並行睡眠通知仍各自等待其捕獲集合。喚醒後的新工作不會被較早的睡眠清理重新捕獲或取消。

手動執行、編輯器 mock、事件、Panel、cron 與 queue drain 共用睡眠限制。核心保持運行；睡眠不主動改系統代理、DNS 或路由。網路 observer 可保留最新資料，睡眠中的 tick 不消耗網路 baseline 或 cron checkpoint。喚醒後依既有 skipMissed／catchUpOnce 設定繼續，shutdown 的永久關閉狀態不會被 wake 撤銷。

排程、事件及 queue 迴圈保存 power generation，跨 await 返回後核對世代、有效 profile 與生命週期狀態。即使中途完整發生「sleep → wake」、sleeping 已再次為 false，舊 tick 也不能更新後續 cron checkpoint 或消耗新 wake 標記。

## 取消與控制邊界

腳本 task 在任何 control setup／readiness actor 等待前先登記；睡眠與 shutdown 因此也能等待剛被接受、尚未建立 worker 的工作。啟動前重新檢查取消與睡眠世代。`ScriptCancellation` 以同一把鎖序列化最後的取消檢查及 `Process.run()`，保證 cancel 返回後不會再啟動該舊 worker；若 launch 已經開始，cancel 必須等待該同步呼叫返回，再由既有 supervisor 回收 child。這不是對 OS 同步呼叫最壞等待時間的硬上限證明。

腳本 mode/select 在進入一般請求處理後、讀結果快取及執行寫入前，重新確認原 run 仍 active、未取消、profile/revision 仍有效及核心狀態允許。這拒絕睡前尚未送出、跨睡眠才恢復的控制請求。groups/retest 的 await 回覆亦需重新檢查取消狀態。取消後的 Panel 結果不可更新 cache，late RPC 不得寫持久資料。

睡眠前已送出的 HTTP、mode/select 或其他外部操作仍可能已產生效果；取消不代表撤回，也不自動重送。既有 unknown outcome／ledger 語意保留。本次沒有證明所有外部 callback 在 willSleep 返回前完全靜止。

## 驗證與證據

[最終執行清單](../evidence/sleep-integrated-run.json) 綁定實際產品包、核心／worker 與 probe SHA；[睡眠 JSON](../evidence/sleep-runtime.json) 及 [文字結果](../evidence/sleep-runtime.txt) 記錄 15 項通過：

| 情境 | 觀察 |
|---|---|
| 啟動／排隊 | 兩個真 worker 寫加密 store，第三個 event 未啟動 |
| 睡眠返回 | 兩個 worker 已 cancelled 並 childReaped，核心仍運行 |
| 手動與 editor | 睡眠中兩者都拒絕建立 worker |
| Event／Panel／network tick | 睡眠中無新 history、持久寫入或排隊重啟 |
| cron checkpoint | 睡眠 tick 不推進已保留 checkpoint |
| 喚醒策略 | catchUpOnce 補一次，skipMissed 不補，待處理網路事件執行 |
| 重複 tick | 同一喚醒時間不重複 cron／network 工作 |
| 正常排程恢復 | 下一個正常五秒格點兩種 cron 均按時執行 |
| 手動／Panel 恢復 | 喚醒後真 worker 可執行並完成 |
| 舊 tick 跨 sleep/wake | 被延遲的舊 tick 不改 checkpoint |
| 新 wake 標記 | 舊 tick 不消耗新世代 catch-up |
| 並行 sleep 與快速 wake | 兩個舊 sleep 尚未 join 時啟動的新 worker 不被取消或加入舊等待集合 |
| 重複睡眠／舊 queue | 六個長任務完成取消／回收，第三個舊 event 與 late write 沒有復活 |
| 延遲控制 | 真 JSC 發出模式切換，睡眠取消並回收後才放行；請求拒絕，模式仍 Rule，late store 沒有寫入 |
| 永久 shutdown | wake 不重新開啟已停止 runtime |

本批必要回歸：[Swift build](../evidence/sleep-build.txt)、[167 項原生](../evidence/native-sleep-checks.txt)、[30 項產品](../evidence/product-sleep-regression.txt)、[十項退出生命週期](../evidence/core-exit-sleep-regression.json)、[九項沙盒腳本](../evidence/script-sleep-regression.txt)。產品回歸另有 [TCP](../evidence/connection-sleep-regression.json)／[UDP](../evidence/udp-connection-sleep-regression.json) 各七項連線結果，已包含在 30 項之內。

第一次產品回歸因隔離工作目錄未建立 `docs/evidence` 而無法保存連線回條，[原始錯誤](../evidence/product-sleep-fixture-error.txt) 已保留；補足測試目錄後重跑產品回歸及尚未執行的退出／腳本組，沒有修改預期結果。

sing-box 核心 SHA 保持 `f922dd2c1db1f065337175b59b85f2c02c44c13fbad08e826c8d7e97990c0b9c`，本批未重跑前批的 DNS 49＋54、規則 63、程序 transport 16、來源 40、協定 11＋2。前批回條和其 probe hash 保留，不改作本批新執行。也未重新跑先前 trusted-core／process-listener 專用模式、GroupChecks 或 GUI 渲染。

## 證據限制與剩餘驗收

- 真核心／沙盒 worker、加密 store、history、child 回收使用產品流程；sleep/wake 方法由測試直接呼叫，沒有讓電腦實際睡眠。
- cron 使用 2030-01-01 的明確 UTC 測試時刻；網路 snapshot 使用 fixture。內部 checkpoint 只控制 tick、sleep join、控制請求的 continuation 次序，不偽造核心／worker 結果；public runtime composition 不提供 checkpoint。
- 單次 cancellation 計時只記錄本輪觀察，不等同物理睡眠、切網或 deadline 效能門檻。
- 真 NSWorkspace 通知順序、readiness／真 HTTP 跨物理睡眠矩陣、Captive Portal、正式 Agent 常駐／GUI 操作及系統網路恢復仍需驗收；F34／F35 維持部分完成。
- 系統 helper、TUN、正式簽署、公證及日常長時間使用仍未完成；沿用使用者指定的產品功能優先、Xcode／簽署最後順序。
