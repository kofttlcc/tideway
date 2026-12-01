# DNS detour 與 IPv6 上游驗證

更新：2026-09-11。對應主計劃 F23；本批補齊受控代理出站證據，產品配置及核心未修改。

## 結果與判定

[54 項實測回條](../evidence/dns-detour-process-integrated.json) 全部通過；[可讀輸出](../evidence/dns-detour-process-integrated.txt) 保留每項結果。所有案例使用目前產品包的本地 `process-owner.1` 核心（保留 UDP 修復），SHA-256 `f922dd2c1db1f065337175b59b85f2c02c44c13fbad08e826c8d7e97990c0b9c`。每種情況分別以 `127.0.0.1`、`::1` 執行。

| 情況 | 每個位址家族 | 判定 |
|---|---:|---|
| DIRECT 六種傳輸 | 6 | 宣告端點 A 回覆 192.0.2.1；B 與代理無查詢／事件 |
| SOCKS 六種傳輸 | 6 | 代理收到宣告 A，固定轉送 B；得到 B 的 192.0.2.2，A 零查詢，代理雙向 bytes |
| HTTP CONNECT TCP／DoT／DoH | 3 | 同樣以 B 的不同答案及精確目的地址證明 CONNECT 路徑 |
| HTTP UDP／DoQ／DoH3 不相容 | 3 | 核心保持健康，完整查詢送出後 TCP 被關閉；A、B、代理均無查詢或事件，未改用 TCP |
| SOCKS 明確拒絕 | 6 | 代理紀錄的協定、傳輸、目的地址及 A 埠精確匹配；A／B 零查詢 |
| HTTP CONNECT 明確拒絕 | 3 | 同樣核對精確拒絕目的及零上游查詢 |
| 合計 | 27 × 2 = 54 | 30 個成功、24 個受控失敗案例均符合預期 |

代理使用臨時認證，只允許固定 loopback A→B 埠映射；不從客戶端任意目的地址建立出站。TCP 轉送有期限及 byte 上限，UDP 有期限及 datagram 上限。TLS 使用 B 的端點專用臨時根；不修改系統信任。原始 DNS wire、TLS／HTTP 事件、代理目標及 bytes 都保存在回條，認證資料未寫入回條。

負例不是把任意例外當成功。本次 24 個負例實際均為完整 DNS 查詢送出後、回覆長度欄位之前收到 TCP EOF；回條以 `closedBeforeResponse` 記錄，沒有假稱收到 SERVFAIL。核心在查詢後經認證 API 健康檢查，然後停止回收。拒絕案例另要求精確代理 denial；HTTP 不相容案例要求零代理事件。逾時、一般 socket 錯誤、取消及核心崩潰不滿足此判定。

TCP／DoT 保留三個精確查詢的要求，包含核心 A／AAAA 連線重用探測；在停止核心前有期限地等待證據。其他四種傳輸為一個查詢。所有查詢的名稱及傳輸均核對，額外未知查詢不會被過濾後當成通過。

[第一輪回條](../evidence/dns-detour-initial.json) 保留測試假設失敗：原先誤要求負例必回 SERVFAIL，並在 DoT 背景探測完成前停止核心。後續依實際 TCP EOF 與有期限的完整探測修正判定，沒有調低端點查詢數。

## 回歸與回收

共用 fixture 新增 IPv6 與不隨呼叫端取消而中斷的 cleanup，因此重跑 [既有 49 項 DNS 檢查](../evidence/dns-detour-regression.json)，全部通過；[文字結果](../evidence/dns-detour-regression.txt)。`Process.run()` 成功到 handle 交付之間的錯誤也進行有期限 cleanup。正常測試的自有核心、代理及 DNS fixture 全部回收；本批沒有另做取消注入驗收。

本批僅修改驗證工具，沒有重新打包 App，也沒有重跑不受影響的 native／Product／協定／規則／GUI 檢查。各批版本與限制仍以 [驗收矩陣](acceptance.md) 及 [實作清單](../evidence/implementation-manifest.json) 為準。

## 邊界與重現

- IPv6 證明核心→代理、代理→上游，以及 DIRECT→上游使用 `::1`；測試客戶端到核心本地 DNS bridge 仍是 IPv4。
- DNS 上游均為 IP literal。本批未新增 hostname＋detour bootstrap、selector／urltest 選擇、公網 CA／伺服器、NAT64、system resolver、物理介面洩漏、TUN、切網或 QUIC 遷移證據。
- 本批沒有驗證 `node.udp=false` 在 DNS detour 中的完整強制語意。固定核心 SOCKS 的 `network` 能力宣告與直接 `DialContext("udp")` 路徑不同，不能只凭編譯欄位宣稱阻擋成功；也沒有自行禁止含 HTTP 的整個混合策略組。

```sh
.build/out/Products/Debug/ProtocolChecks .build/Xiliu-20260911-065439-346406.app/Contents/Resources/sing-box docs/evidence/dns-detour.json --dns-detour
.build/out/Products/Debug/ProtocolChecks .build/Xiliu-20260911-065439-346406.app/Contents/Resources/sing-box docs/evidence/dns-detour-regression.json --dns-quic
```

依賴沿用 [DNS 驗證文件](dns-validation.md) 的固定 aioquic 環境。來源：`Sources/ProtocolChecks/DNSDetourChecks.swift`、`DNSFixtures.swift`、`scripts/fixtures/dns_proxy.py`；逐檔 SHA、測試執行檔與回條對應見 [本批彙整](../evidence/dns-detour-validation.json)。
