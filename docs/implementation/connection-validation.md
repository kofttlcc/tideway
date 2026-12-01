# 活動連線與關閉驗證

更新：2026-09-11。對應 F28 與主方案「等待確認並回讀」；本批為 Runtime／核心的真實 TCP／UDP 驗證，沒有 GUI 點選或 TUN 驗收。

## 修正

固定 sing-box 1.14.0 的 SubscribeConnections 初始快照會把活動與已關閉歷史都標成 NEW，透過 Connection.closedAt 區分。原實作只排除 CLOSED 事件，因此已關閉項目會回到活動清單。現在同時排除 closedAt 非零的資料；活動清單與數量不再包含這些歷史項目。

CloseConnection 對不合法或不存在的 ID 也可能回成功。App 現在先驗證 UUID，正規化大小寫，再派送並回讀活動清單；已不存在的有效 ID 採可重複的「目標已不活動」語意。沒有把核心空回條當成已確認關閉。

CloseAllConnections 先記住派送前的活動 ID，派送後核對這些 ID 消失；不要求全域清單永久為零，因為其他客戶端可以在操作途中建立新連線。最多回讀五次，每次之間 50 ms；每次 API 請求仍有原本的網路期限。回讀失敗或仍存在時回傳未確認錯誤，不報成功。

## 真實證據

[TCP 回條](../evidence/connection-checks.json)／[輸出](../evidence/connection-checks.txt) 與 [UDP 回條](../evidence/udp-connection-checks.json)／[輸出](../evidence/udp-connection-checks.txt) 各有七項全部通過；下表適用兩種協定：

| 檢查 | 判斷依據 |
|---|---|
| 兩條活動連線 | 分開的 loopback echo 端點經 SOCKS CONNECT／UDP ASSOCIATE，具有不同核心 ID 與非零流量 |
| 過期 revision | Runtime 拒絕關閉，兩條連線均能再傳新的 nonce |
| 無效 ID | 明確拒絕，兩條連線均繼續傳輸 |
| 單條關閉 | A 的實際交換失敗；回應及後續清單移除 A；B 在相同 ID 下仍可傳新 nonce |
| 重複 operation | 沿用同一 operation ID，不誤關 B |
| 全部關閉 | B／C 實際交換均失敗，回應及後續清單移除所有原 ID |
| 關閉後新連線 | 同一核心 instance 接受 D 並完成新 nonce 往返，沒有靠重啟清除狀態 |

[修正前回條](../evidence/connection-checks-before.json) 保留三項失敗：無效 ID 未拒絕、單條及全部關閉後仍出現舊項目。底層 socket 當時已關閉，故清單錯誤不能當成核心未關閉。

每次交換使用新的 UUID 加 4096 bytes，避免靠舊緩衝資料判斷連線存活。TCP fixture 只允許一條 peer；UDP fixture 允許新的來源 peer，避免以端點拒絕新來源掩蓋核心重新建流。每次 socket 操作有期限，結束後關閉客戶端、listener 與 accepted peer，並等待取消回報；Runtime 自有核心也停止。完整產品回歸會執行此組，30 項 Product checks 中將 TCP／UDP 各七項分別算為一組，不重複加總。

## 重現與限制

```sh
.build/out/Products/Debug/ProductChecks /absolute/path/to/Xiliu.app/Contents/Resources/sing-box --connections
.build/out/Products/Debug/ProductChecks /absolute/path/to/Xiliu.app/Contents/Resources/sing-box --udp-connections
```

完整 ProductChecks 不加 --connections；此組須從專案根目錄執行，回條保存在 docs/evidence。最新 App 路徑見 product-package.json。

本批沒有新增 UI 原始碼，沿用原有表格／按鈕；未重新宣稱 GUI 互動通過。TUN 連線、100 條連線／大型規則負載、程序識別及完整原生 GUI 仍待驗。歷史流量保存屬 F29／P1，本批不把已關閉歷史混在活動表內。

来源：[固定 API 實作](https://github.com/SagerNet/sing-box/blob/v1.14.0/daemon/started_service.go) 的 buildInitialConnectionState／CloseConnection／CloseAllConnections，以及 [固定 protobuf](https://github.com/SagerNet/sing-box/blob/v1.14.0/daemon/started_service.proto) 的 Connection.closedAt 欄位 13。

## UDP association

新增七項 UDP 檢查沿用相同 Runtime 操作與確認條件。每個 fixture 保留 TCP 控制連線及獨立的 loopback UDP socket，SOCKS 回覆的 relay 地址必須為 loopback；每個回包核對 RSV／FRAG、ATYP、目的地址／埠和新的 nonce 全部 bytes。

單條／全部關閉後，除了目標 ID 消失，還要求 TCP 控制連線 EOF 或 reset、原 UDP 交換失敗、端點接收計數不再增加；另一 association 必須持續傳新資料。固定核心關閉後允許新 association 建立並通過新 nonce，這是結束現有連線，不是封鎖目的地。

UDP 測試與原 TCP 測試共用 fixture，因此本批完整重跑 30 項 Product checks，兩組共 14 項連線觀察通過；產品與 UI 原始碼未變，沿用前批 App。Native／DNS／規則及 GUI 證據沒有冒充本批重跑。UDP 傳輸僅 IPv4 loopback，IPv6 UDP、TUN、切網及高負載仍未驗。

固定核心依賴 sing v0.9.0-beta.4；其 [AssociatePacketConn.Close](https://github.com/SagerNet/sing/blob/v0.9.0-beta.4/protocol/socks/packet.go) 同時關閉資料 socket 與 underlying 控制連線。測試以實際 EOF／封包及端點計數覆核，不只依據來源推論。
