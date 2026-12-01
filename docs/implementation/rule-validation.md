# 規則分流與 DNS 求值驗證

更新：2026-09-11。固定 sing-box 1.14.0；原生設定 → EffectiveProfile → ProfileCompiler → 實際核心 mixed 入口。這是受控 loopback 驗證，未操作 GUI、註冊服務或修改系統代理、DNS、路由。

## 本次修正

1. DOMAIN-KEYWORD 將條件轉小寫，配合核心的小寫 hostname；DOMAIN／DOMAIN-SUFFIX 同時匹配普通 hostname 與尾端 root dot 形式。前後順序、停用狀態與策略保持原值。
2. 含 destination IP 的規則只在有序 AND／OR／NOT 求值確實抵達 IP 條件時解析。前置 guard 排除已有任意 IPv4／IPv6 位址的 metadata，使後續 IP 規則沿用同一成功解析結果。
3. RULE-SET 含 IP 時仍保留整組先解析的契約。有效副本以前置 IP 恆真條件與原集合 AND 組合；原始設定、規則位置與 UUID 不變。純 domain 集合不增加解析。
4. sing-box 自家匯出再匯入識別相同的解析 guard、尾點匹配對與單子項 NOT；來源缺 guard 或使用無條件 eager resolve 時明確阻擋，避免靜默改寫 DNS 行為。

解析 guard 依序計算 `need(child) OR (continue(child) AND need(rest))`。AND 的 continue 為子條件本身，OR 為其反轉，NOT 不改變子項的求值順序。常數化簡不生成空 logical／反轉空 basic 規則。遇第一個必須解析的 IP 條件便停止展開後項；連續 domain 前綴批次合併。生成條件限制為深度 64／50,000 節點，超限阻擋並要求拆分；此為編譯資源限制。

10,000 個 domain 前綴及包含 10,000 個 domain 的混合規則集已通過原生編譯檢查，來源 UUID 保留。這不是計劃中「1 萬規則、100 連線」記憶體或延遲效能測量。

## 真流量結果

[修正前 JSON](../evidence/rule-checks-before.json)／[文字](../evidence/rule-checks-before.txt)：30 項觀察有 7 項失敗，分別為 exact root dot、suffix root dot、大寫 keyword、OR 已真、AND 已假、NOT 包住已假的 AND、同一請求重複 DNS。輪替 TTL=0 回答的最後一例查了兩次並落到錯誤 FINAL 出口。

[先前 53 項 JSON](../evidence/rule-checks-baseline-53.json)／[文字](../evidence/rule-checks-baseline-53.txt)：**當次 53 項全部通過**，包括後續補入的 UDP、IPv6 與模式切換。每項保存預期／實際出口、DNS 計數及 pass 狀態；程式失敗時 exit 1。

| 範圍 | 驗證內容 | 觀察方式 |
|---|---|---|
| Domain | exact、大小寫、尾點、suffix 根域／子域／邊界、大寫 keyword | 終端 HTTP 代理 A／B 各自回覆 UUID；不向要求的 hostname 發出連線 |
| IP／Port／Protocol | TCP 的目的埠、TCP／UDP 條件；IPv4 literal；IPv6 literal metadata | 實際出口識別碼、拒絕時兩出口均無請求 |
| 有序求值 | 首匹配、調換順序、停用忽略、OR／AND／NOT 短路 | 不必要解析為 0 次；需要解析且 NXDOMAIN 時確實失敗 |
| DNS 沿用 | TTL=0，第一答 127.0.0.1、第二答 127.0.0.2 | 只查 1 次，兩條 IP 規則均以第一答求值並走 A |
| RULE-SET | 純 domain、混合 IP 且 DNS 失敗／成功 | 純 domain 0 查詢；混合集合先查詢，失敗拒絕、成功走 A |
| UDP | Domain／suffix／keyword、IP、埠、Protocol、AND／OR／NOT、首匹配 | 非 HTTP 隨機 nonce echo；逐包核對完整 SOCKS 目的位址／埠／fragment 與 payload，負例 endpoint 計數不增 |
| IPv6 | ::1 的真 TCP／UDP 命中及 ::2/128 負例 | 獨立綁定 ::1 endpoint，核對 payload 與請求計數 |
| 即時模式 | 同一核心 Rule → Direct → Global → Rule | 每次建立新連線，實際 A → DIRECT → B → A |

DNS fixture 僅綁 127.0.0.1，以 TTL=0 回覆受控 A 或 NXDOMAIN。UDP domain 測試使用原生 Host 映射到 127.0.0.1；因此不把 DIRECT 出站所需的解析誤當成規則預先解析。IPv6 僅使用 ::1。fixture 有期限、descriptor 所有權與自身核心回收；沒有公網目的地、真認證或系統信任庫變更。

早期擴充程序規則後為 57 通過／6 失敗，原始 [JSON](../evidence/rule-checks.json)／[文字](../evidence/rule-checks.txt) 與 [失敗診斷](process-rule-validation.md) 保留。目前本地程序核心的 [63 項回歸](../evidence/rules-process-integrated.json) 全部通過，原正向預期未放寬；另有 16 項 IPv4／IPv6 程序分流，見 [整合及剩餘限制](process-owner-fallback.md)。

## 回歸與限制

原規則修正當時的 93 項原生檢查與 28 項 ProductChecks 通過；後續其他批次達 97／30，非本次程序診斷重跑。擴充 SOCKS UDP 測試工具支援 domain／IPv6 後，原有 11 個協定案例及 2 個支援檢查亦通過。這 11 案例仍僅驗 IPv4；最後一次編譯優化只改 destination-IP 解析條件，協定案例使用 FINAL，不經此分支。協定回歸執行時的 executable SHA 未捕捉，不以之後重新編譯的 hash 代替。

ProductChecks 首次在外層工作區沙盒內執行時，Panel 的 JSC worker 回報 worker-exited；經工具審查允許在外層沙盒之外重跑後，28 項通過。worker 仍是附 App Sandbox entitlement 的測試包。此成功不代表 LaunchAgent 或 helper 已註冊。

另有 [40 項來源規則](source-rule-validation.md) 及 [程序正向](process-owner-fallback.md) 後續證據。仍未涵蓋所有巢狀組合、程序 burst／GUI／TUN、公網／NAT64、系統代理／TUN、GUI 點選、1 萬規則 100 連線效能。`no-resolve`／`dns-failed` 等 P1 特殊旗標仍依原範圍阻擋；沒有藉本次修正提前啟用。

## 依據與重現

Surge 明確規定首匹配、每請求至多一次解析、邏輯短路，以及含 IP 規則集的 DNS 要求：[規則求值](https://manual.nssurge.com/rules/overview.html)、[邏輯規則](https://manual.nssurge.com/rules/logical.html)、[RULE-SET](https://manual.nssurge.com/rules/ruleset.html)。網域匹配含大小寫與尾點要求：[Domain Rules](https://manual.nssurge.com/rules/domain.html)。核心實作對照固定版本的 [route](https://github.com/SagerNet/sing-box/blob/v1.14.0/route/route.go)、[CIDR matcher](https://github.com/SagerNet/sing-box/blob/v1.14.0/route/rule/rule_item_cidr.go)。相容性結論限於本文件明列的觀察。

```sh
.build/out/Products/Debug/ProtocolChecks Vendor/sing-box-1.14.0-darwin-arm64/sing-box docs/evidence/rule-checks.json --rules
```
