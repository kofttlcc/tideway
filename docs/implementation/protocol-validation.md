# 常用代理協定的受控傳輸驗證

更新：2026-09-11。此文件對應 `ProtocolChecks` 及 `docs/evidence/protocol-checks.json`。只以成功回條列出的案例為通過；失敗執行不產生成功回條。

## 驗證鏈路與範圍

NativeProfile／ProfileCompiler → 真實 mixed HTTP／SOCKS5 入口 → 固定 sing-box 1.14.0 伺服器 → loopback nonce endpoint。HTTP、SOCKS5、Shadowsocks aes-128-gcm、VMess xudp、Trojan TLS、TUIC TLS、Hysteria2 TLS 為基本七種；另測 HTTP TLS、VMess TLS/xudp、Shadowsocks 2022-blake3-aes-128-gcm、VMess packetaddr，共 11 個案例。

每例以正確認證傳送 262180 bytes，再以錯誤認證確認 HTTP 不到 endpoint，最後恢復正確認證再次傳送同一 payload。非 HTTP 節點另經同一 SOCKS UDP association 傳 A→B→A，核對每包地址、埠、二進位 nonce 與兩個 endpoint 的計數；錯誤認證及關閉 UDP 均不得到達 endpoint。TLS 案例使用臨時自簽憑證和明確 `allowInsecure=true` 驗證傳輸，另改回 false，核對拒絕且 log 確實為 unknown authority。沒有修改系統 trust store。

TCP 伺服器路由只允許單一 loopback endpoint。UDP 經測試專用 SOCKS gate，每包限制 IPv4 127.0.0.1、FRAG=0 及恰為兩個 endpoint 埠；gate 只使用事先 connect 到這兩個 endpoint 的 socket 傳資料。另測未列入的第三個 loopback 埠不得收到資料。這個 gate 只屬 fixture，沒有加入 App 網路流量路徑。

SOCKS 探測採非阻塞 I/O、每次 association 共用 3 秒期限；取消 shutdown 自己持有的 socket，只有 worker 负责 close，以鎖避免誤關重用 descriptor。临時憑證生成有 15 秒期限、TERM／KILL／waitpid 清理。ManagedCore 以 POSIX_SPAWN_CLOEXEC_DEFAULT 僅繼承明確映射的 stdio；測試父程序故意保留非 CLOEXEC 的高號 descriptor，子程序驗證它沒有被繼承。

## VMess 修正與相容性

原本未指定 packet encoding 的 VMess UDP，實測同一 association 第二個目的埠被誤送至第一個目的埠。既有記錄的第二包預期 50031、收到 49991；不是只靠 schema 推論。固定核心未編碼分支使用初始 destination，xudp／packetaddr 分支可攜帶每包地址，見 [固定 outbound](https://github.com/SagerNet/sing-box/blob/v1.14.0/protocol/vmess/outbound.go)。

新增可選 `vmessPacketEncoding`：`none`、`xudp`、`packetaddr`。nil／none 且 UDP=true 時阻擋套用；選擇由使用者依伺服器能力決定。UDP=false 可保留未指定的舊 TCP 行為。未知值或非 VMess 節點攜帶此欄位也阻擋。原生 JSONC 保留原值／註解，可編輯及清除；sing-box 匯入匯出保留 packet_encoding。

Surge VMess 匯入保留來源的 UDP 語意並列差異，套用前須明確選編碼或關閉 UDP，不自動選 xudp。現行 Surge 子集匯出沒有已驗證的等價 packet encoding，也没有 VMess 停用 UDP 的等價映射，因此包含 VMess 的 Surge 匯出會阻擋；原生備份與 sing-box 匯出仍可使用。

packetaddr 僅支援 IP 目的地；網域名稱目的地會由固定核心拒絕。測試最初的 packetaddr timeout 是 fixture 路由限制：固定 inbound 會清除 association 的初始 destination，使原先 ip_cidr／port allow rule 無法匹配，不能當成 packetaddr 不支援的證據。現已使用上列逐包 gate，沒有以無限制 DIRECT 排除測試限制。來源：[固定 inbound](https://github.com/SagerNet/sing-box/blob/v1.14.0/protocol/vmess/inbound.go)、[固定路由與 PacketConn](https://github.com/SagerNet/sing-box/blob/v1.14.0/route/conn.go)。

## 證據限制

- 同版本 client/server 的 IPv4 loopback fixture，不代表第三方伺服器互通、公網、真實節點憑證、IPv6／TUN 或系統接管驗收。
- TLS 正向使用自簽憑證且明確允許不安全驗證；尚未驗證受信任 CA 正向鏈路。
- 沒有真實 token、服務註冊、helper 安裝、系統代理／DNS／路由寫入。
- 原生節點介面已渲染並檢視 `product-vmess-views/node-editor.png`：編碼選項及 IP-only 說明可見；picker 點選、捲動與 GUI → RuntimeAgent 尚未實測。

## 重現

```sh
.build/out/Products/Debug/ProtocolChecks Vendor/sing-box-1.14.0-darwin-arm64/sing-box docs/evidence/protocol-checks.json
```

第三個參數可選精確案例名稱，例如 `vmess/packetaddr`。測试管理自身核心，成功及失敗路徑均停止並回收。不得把受控測試結果當作常駐代理或日常版驗收。
