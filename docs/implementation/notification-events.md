# 腳本通知事件

使用者於 2026-09-11 14:13 明確要求繼續開發。本批補足 F34 的本 App 通知事件；11:30 交接文檔保留為先前暫停時點的歷史快照。

## 行為

`$notification.post` 經 ScriptHost 將基本文字提交給 ProductRuntime，再由沙盒 event worker 收到 `$event.name=notification` 與 `$event.data`。資料包含實際提供的 title／subtitle／body，以及 host 產生的 UUID identifier；未提供的文字欄位省略。單欄最多保留 12000 個 Swift Character。

事件接收不取決於 macOS 通知顯示權限。權限不足時回覆 presentation=suppressed；取得授權且系統 add 請求完成時回覆 submitted，不宣稱通知已可見。取消發生在等待權限期間時，不再送出顯示請求。已接受的事件或已送出的系統請求無法保證撤銷。

每個 handler 保留訊息 FIFO，同一腳本不重入，全 runtime 最多兩個 worker。待派送上限為 64 個 handler 工作，並非 64 則廣播；多 handler 的一則訊息先核對整組容量，滿時整則拒絕，不只接受部分 handler。通知不套用 network-changed 的最新訊息合併。

sleep、shutdown、核心／執行語意切換使用原有取消流程清除通知佇列；純 metadata 更新沿用執行語意並更新 queued revision。handler 禁止產生通知，worker 與 host 各自拒絕；修改 JavaScript 的事件物件不能繞過 host。編輯器 mock 不送通知、不派送事件，但同樣檢查參數。

首版只接受前三個基本文字參數；任何額外非 undefined 參數均明確拒絕，不靜默忽略 options。進階 script-options／附件維持延後。一般 Logbook 記錄沒有因此變成系統通知；目前產品的通知產生入口是腳本 API。

## 證據及邊界

[通知回條](../evidence/notification-runtime.json) 使用真產品核心、真沙盒 JavaScript worker、加密 persistentStore 與執行歷史，檢查顯示抑制、host 防循環、mock 選項、取消期間拒絕顯示、事件內容與缺省值、FIFO、唯一 identifier、worker 防循環／額外參數、70 則突發容量拒絕、睡眠取消與佇列不重播、核心回收。

顯示端使用內部注入的 presenter，正式 public runtime 保持 SystemScriptNotificationPresenter。授權／提交測試不代表 macOS Notification Center 可見、系統權限互動或常駐 GUI 全鏈路驗收。睡眠直接呼叫 runtime 方法，不代表實際睡眠或 NSWorkspace 通知投遞。

必要回歸與最終包、probe、來源 SHA 以 [本批執行清單](../evidence/notification-integrated-run.json) 及 [驗證總表](../evidence/notification-validation.json) 為準。沿用先前核心的 DNS／規則／協定流量證據，不宣稱本批重跑；helper、TUN、實際通知與日常版仍待完成。

## 來源

2026-09-11 查核 [Surge Event Script 官方契約](https://manual.nssurge.com/scripting/event.html)：通知即使停用顯示仍交給 handler；事件含可選文字及 identifier；handler 不可再次 post。本 App 依主計劃只提供基本文字子集，未支援的 options 明確拒絕。
