# 核心退出與 RuntimeAgent 停止流程

更新：2026-09-11。本批修改已整合進 `ProductRuntime`／`ManagedCore`，並打包為 `Xiliu-20260911-100558-386322.app`。RuntimeAgent 沿用每 500 ms 呼叫 `tick()` 的既有迴圈，不依賴 GUI 查詢才處理核心退出。正式服務註冊與完整 GUI 操作仍未驗收。

## 行為與修正

先前核心意外退出主要由 `snapshot()` 更新狀態；`tick()` 在核心停止時直接返回，因此一般腳本及排隊工作可能持續存在。本批由 Agent tick、請求入口及 snapshot 共用退出處理：已提交核心的 API 仍存在、核心已不在運行時，撤銷 API／broker 與可接受的 execution revisions，清除即時連線、策略、流量、取樣時間及 Panel cache，取消所有工作 token、host RPC 與待派送工作，再記錄一次退出事件。保留前一設定供使用者檢查及明確重新套用，不自動重送腳本。

一般 mutation 與 controlled core transition 分開：下載、匯入等待不阻止退出清理；apply 的 stop/start/rollback 與明確 stop 由自身流程清理。退出處理期間禁止新的寫入操作。一般腳本要求核心運行；編輯器 mock 仍可離線執行。

snapshot 在核心切換期間不發起取樣。既有 API 請求的成功或失敗回覆，都必須仍符合取樣時的 generation、core instance 與 lifecycle 狀態，才可更新即時資料。這防止舊核心回覆覆蓋新核心；本批核對了程式分支，尚未以可控制的延遲 API 回覆逐一重演所有 interleaving。

## 關閉與程序所有權

`ProductRuntime.shutdown()` 永久關閉工作入口；事件、tick、腳本及後續請求不能重啟工作。正在 await 的 apply 在 check、啟動前、readiness／控制回復後重新核對關閉狀態，關閉期間不再 rollback 啟動。保留的 script task 可供 shutdown 等待，`setControl` 返回後也重查取消狀態。

`ManagedCore` 的 start/check 檢查與 spawn 登記共用鎖。新增永久 `shutdown()`，保留暫時 `stop()` 的可重新啟動語意。所有 check 子程序及停止中的 run 都保留在所有權 registry，直到 reap 完成；停止中的 run 尚未回收時禁止另一個 start。並行 stop/shutdown 都能等候同一個未回收 child。signal 與 waitpid 沿用同一 child lock，已 reap 的 PID 不再發送訊號。

這處理本批驗到的兩個關閉缺口：等待中的 check 不再漏收；`stop()` 先清空目前 process 指標時，`shutdown()` 仍可找到停止中的 child。同步 waitpid／kernel API 的最壞等待時間並非本批已證明的硬上限。

## 最終驗證

- [Swift build](../evidence/core-exit-build.txt) 通過。
- [167 項原生檢查](../evidence/native-core-exit-checks.txt) 全部通過，涵蓋既有 helper／程序觀察／ACL 載入檢查。
- [十項生命週期檢查](../evidence/core-exit-runtime.json) 全部通過，文字回條見 [core-exit-runtime.txt](../evidence/core-exit-runtime.txt)。
- [完整 30 項產品回歸](../evidence/product-core-exit-regression.txt) 使用本批產品包核心與 ScriptWorker；TCP／UDP 連線回條分別見 [TCP](../evidence/connection-core-exit-regression.json)、[UDP](../evidence/udp-connection-core-exit-regression.json)。

| 生命週期檢查 | 實際證據 |
|---|---|
| 工作啟動與排隊 | 兩個真 ScriptWorker 寫入加密 store，第三個 event 保持排隊 |
| 無 GUI 的退出處理 | 從 runtime 外停止測試自有核心；只讀加密 history，確認 tick 取消且 reap 兩個 worker |
| 一般操作等待 | `fetchAsset` 的 internal transport 回覆保持暫停，直到取消／reap 已落盤才放行；沒有對外下載 |
| 失效資料與隊列 | 退出後即時資料清空、退出事件只記一次，第三個工作及延後寫入均未發生 |
| 離線腳本界線 | 一般腳本被拒絕，編輯器 mock 真沙盒執行成功 |
| 明確重新套用 | 新 core instance 啟動，舊排隊工作沒有重送 |
| 明確停止 | 不新增意外退出事件 |
| Agent shutdown | 再啟動兩個真 worker 後 shutdown；累計四個 worker cancelled/reaped，之後 apply／事件不能啟動工作 |
| 等待中的 apply | 獨立診斷 check 子程序暫停，shutdown 將它 reap；apply 失敗，已關閉 supervisor 的 start/check 均拒絕 |
| 並行關閉 | 診斷 run 忽略 SIGTERM，stop 進行中呼叫兩次 shutdown；兩者返回後先核對 kernel observation 失效，再 join 原 stop task |

本次退出到讀得 cancelled/reaped 的觀測約 436 ms，包含測試端 50 ms 輪詢；不是回復期限、GUI p95 或長期效能保證。生命週期前段使用真正 sing-box 與已簽 App Sandbox worker；兩項 supervisor 邊界另用 C fixture，具有 12 秒自限。sing-box 是由測試持有的 supervisor 停止，未將此說成產品核心 SIGKILL crash；強制回收只發生於忽略 SIGTERM 的診斷 run。

## 產品與未完成範圍

新包的核心 bytes 與前包相同，仍為本地 UDP 修正版 sing-box 1.14.0；本批更新的是原生 RuntimeAgent／共享程式與 package。package receipt 保持 `registered=false`。沒有啟動一般 GUI、註冊服務或修改系統代理、DNS、路由及 TUN。之前十頁畫面仍是其原包的渲染證據，本批沒有聲稱新 GUI 互動驗收。

真實 Agent 強制退出、系統 helper 撤回接管、物理切網／睡眠、TUN、DNS 洩漏、全部晚回覆時序與日常 72 小時／7 日驗收仍待完成。程序分流的六個既有正向失敗未在本批修復。原生及完整產品回歸之外的 DNS、協定、規則、來源、長時間及 GUI 套件，本批未重跑。逐項需求見 [驗收矩陣](acceptance.md)；來源／執行檔／回條 SHA 見 [彙整證據](../evidence/core-exit-validation.json)。

```sh
.build/out/Products/Debug/ProductChecks .build/Xiliu-20260911-100558-386322.app/Contents/Resources/sing-box --core-exit
```

## 後續睡眠修正回歸

`Xiliu-20260911-111240-433875.app` 把 control setup 移入已登記的 script task，使 sleep／shutdown 可等待所有已接受工作，另在 supervisor 啟動時以 cancellation lock 序列化。本文十項退出測試已在該包 [重新通過](../evidence/core-exit-sleep-regression.json)，167 原生、30 產品及9腳本亦重跑通過；詳見 [睡眠生命週期](sleep-lifecycle.md)。本文較早回條仍保留原包／probe 身分。
