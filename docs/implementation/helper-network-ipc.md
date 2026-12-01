# Helper 接管命令與 XPC 端點

更新：2026-09-11。`HelperNetworkWire`、`HelperNetworkCommandRouter`、`HelperNetworkPeerEndpoint` 已接到 [工作階段協調器](helper-network-session.md)。正式產品 helper listener 尚未接入；既有 `NetworkHelperPoC` 仍只提供 inspect。本批沒有服務註冊或系統代理／DNS／路由寫入。

## 命令與回覆

| 命令 | 內容 | 成功回覆 |
|---|---|---|
| status | request ID、interface version | helper instance、revision、狀態；不提供 owner lease |
| start | instance、operation、typed intent、service scope、config digest | 實際驗證成功後的 lease；revision 必須前進一 |
| heartbeat | lease、單調序列 | 同一 instance／lease revision，active 狀態 |
| stop | lease、operation | 復原成功後的 idle，或保留外部變更的 conflict；revision 前進一 |

請求沒有 connection ID、PID、owner、可執行路徑、任意 preference key、resolver port 或 ready／verified 布林值。connection ID 由 listener 在對端驗證後建立，存入該連線專用 endpoint；可信 runtime adapter 仍須將它綁到實際 peer／core 身分。wire 不提供 register、recover 或 tick。

frame 上限為請求 2 MiB、回覆 4 KiB。先用有深度限制的 parser 拒絕重複 key／escaped alias，再以 JSONDecoder 解碼，遞迴比對重新編碼的 schema，拒絕未知頂層或巢狀欄位。intent、scope、digest、interface／revision 及 heartbeat 序列另依既有契約驗證。超限、格式錯誤及未登記連線回覆空 Data，client 必須視為傳輸／協定失敗，不從無效資料抽取 request ID。

回覆不包含原始錯誤文字、配置、檔案內容或認證秘密。成功結果按命令核對 request ID、instance、revision、lease 與狀態；失敗結果不能攜帶 lease。失敗結果中的 instance／revision 只供重新查詢與協調，不能當成已套用證明。

start 回覆遺失或結果不明時，未來 persistent client 須關閉原 connection，讓 helper 撤回其可能已建立的 lease，再以新連線查詢。不得自動重播寫入；協調器仍會拒絕重複 operation。

## 序列化與失聯

Router 使用 MainActor 作單一 serial executor；最多登記 16 個 authenticated connections。每個 endpoint 只准一個已准入請求，忙碌時的新請求不排成無界隊列。endpoint 失聯立即禁止新准入，尚未進入 coordinator 的工作會再查有效性。

已進入同步 coordinator 的操作會先完成，disconnect 復原接著執行；invalidation 不會中斷同步 write／probe。若回復失敗，journal 與 `recoveryRequired` 保留；`invalidate()` 沒有回覆不代表網路已復原。實際 production adapter 仍須處理有期限 I/O、timer、失敗狀態發布及內部重試。

## 驗證

[原生檢查輸出](../evidence/native-helper-ipc-checks.txt) 為 **136 通過、0 失敗**：原有 117 項，加上本批 19 項。

- 11 項 typed wire／router 檢查：完整往返、未知欄位、重複 key／escape、命令／型別／版本／大小／scope／intent，未登記連線、啟動 reconcile、start→heartbeat→stop、lease 隔離、重播／stale revision、失敗補償及回覆關聯。
- 5 項真匿名 XPC 檢查：狀態傳輸、無效 frame、開始／heartbeat、第二 connection 不能繼承或停止 lease、owner 斷線回復。
- 3 項端點順序檢查：忙碌准入與失聯前取消排隊工作；已進入操作後失聯的完成／復原順序；回復失敗保持 pending，內部 retry 後解除。

匿名 listener／client 在同一個檢查程序內使用實際 NSXPCConnection，套用目前檢查程式的 CDHash requirement，listener 同時核對 kernel UID。它證明真 XPC 傳輸與 adapter 行為，**不證明 Apple Team production 身分、跨程序生命週期、root 執行或系統網路變更**。owner／worker／clock 為 fixture，偏好寫入使用記憶體 backend；journal 是本次私有暫存檔。

工具沙盒內匿名 XPC 曾回報 NSCocoaErrorDomain 4097；經正常工具審查後，同一簽署比對要求在一般使用者環境通過。沒有改低 requirement、註冊服務或使用其他接管路徑。首次測試 callback 的 MainActor 隔離警告已透過明確 Sendable callback 修正，最終輸出沒有該警告。

本批 full Swift build 通過。產品 App 沒有重新打包；DNS、Product、協定、規則、腳本與 GUI 沿用各自最近批次證據，不宣稱本批重跑。逐檔 SHA、實際執行檔與回條見 [彙整證據](../evidence/helper-ipc-validation.json)。

## 尚未接入

production 已簽署 listener／audit token、固定 root-owned 路徑及核心副本、可信 Agent/core/listener readiness 與 live probe、RuntimeAgent persistent client／heartbeat、helper timer／復原重試、真正系統 commit／apply、DNS 53、TUN／路由及服務安裝解除。這些仍保留在 [完整驗收矩陣](acceptance.md)，不能以本批匿名 XPC 取代。
