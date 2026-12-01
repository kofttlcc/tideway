# 來源 IP／來源埠分流與產品核心整合

更新：2026-09-11。F18 的來源規則已用實際 IPv4／IPv6、TCP／UDP client 驗證；**40 項全部通過**。原始官方核心在相同測試下有 6 個 UDP 來源埠失敗，已由本地 UDP 修正版修正並納入新的開發產品包。本文件主體保留當時 UDP-only 產品整合紀錄；最新 `process-owner.1` 核心的 [40 項來源回歸](../evidence/source-rules-process-integrated.json) 亦全部通過，程序修正與限制另見 [程序整合](process-owner-fallback.md)。

## 真流量矩陣

| Client source／transport | 官方原始核心 | 新產品包內核心 |
|---|---|---|
| 127.0.0.1／TCP | 10／10 通過 | 10／10 通過 |
| 127.0.0.1／UDP | 7／10 通過 | 10／10 通過 |
| ::1／TCP | 10／10 通過 | 10／10 通過 |
| ::1／UDP | 7／10 通過 | 10／10 通過 |

每組十個案例包含 SRC-IP exact／CIDR／不命中／不同位址族、SRC-PORT 命中／不命中／另一個 transport 的埠、來源位址與埠的 AND、NOT，以及先匹配規則的順序。IPv6 是 client 真正從 `::1` 連到 `::1` mixed 入口，不只是 request 裏的 IPv6 目的地字串。

測試先 bind 並保留 TCP、UDP 兩個真 socket，取得不同來源埠後才產生規則及啟動 core；probe 使用 `dup` 的同一 socket，不會先釋放埠再試著重新取得，也不向核心注入 source metadata。TCP 用實際 HTTP request 收到 A／B 終端代理的隨機 identity；UDP 向自有 echo endpoint 發送 nonce。

UDP 負例必須已完成 SOCKS 握手、實際送出一包、client 未取得正確 echo，且 endpoint 未收到封包。每項停止核心前還確認 core 仍存活及其認證 API 可回應；取消會中止，不把握手失敗、未送出或核心崩潰算成規則拒絕。每個自建 core、socket 與 endpoint 都由測試回收。

[官方基線](../evidence/source-rules-original.json) 與 [新產品結果](../evidence/source-rules-integrated.json) 記錄同一個 probe binary SHA、各自 core SHA、實際 TCP／UDP 來源埠、送出數、endpoint 計數、錯誤分類及核心健康。較早的 IPv4-only 對照保留於 `source-rules-ipv4-original.json`／`source-rules-ipv4-candidate.json`，不與最終 40 項混算。

原始核心的六個失敗為每個位址族各三項：UDP 的實際來源埠不命中、TCP 控制來源埠反而命中，以及來源 IP＋UDP 埠的 AND 不命中。修正將 handler 的來源改為首個 UDP sender，來源埠後續變更須新建 association；詳見 [UDP 修復與來源](udp-association-fix.md)。

## 產品選用與重現

當時 `Vendor/product-core.json` 明確選用 `sing-box-1.14.0+xiliu.udp-source.1`，目前已選入上述程序核心。官方 `Vendor/sing-box-1.14.0-darwin-arm64/sing-box` 保持原 bytes；本地版另存於 `Vendor/xiliu-core-1.14.0-udp-source.1/`。base version 仍為 1.14.0，不能把本地修正版稱為官方原版。

打包前核對 core／patch／build receipt／LICENSE／NOTICE 的 SHA、base commit、Go 版本、完整 build tags 與 CGO。缺檔或不符即失敗，不悄悄選回其他核心；複製後再次比對 SHA，才進行 ad-hoc 簽章。App 同時封裝 distribution manifest、patch、原授權、NOTICE 與 build receipt。「關於」頁顯示本地版識別字，見 [渲染及 metadata 核對](../evidence/product-udp-integrated-visual.json)。

[打包回條](../evidence/product-udp-integrated-package.json) 保存新 App 路徑、來源核心與簽署後核心 SHA；[核心選擇檢查](../evidence/product-core-selection-checks.txt) 有 9 項受控正反例，覆蓋 bytes／patch 改變、symlink、路徑逸出、錯誤回條、缺授權、feature tags 及未識別版本。這是 workspace 打包邊界，不是 root helper 的信任政策。

```sh
python3 scripts/test_product_core.py
python3 scripts/package_product.py
.build/out/Products/Debug/ProtocolChecks <packaged-app>/Contents/Resources/sing-box <source-receipt.json> --source-rules
```

重建核心仍使用 `scripts/build_patched_core.py`。它在新的 `.build` 目錄產生結果與收據，不改產品選用或覆寫 Vendor；如有新 patch，必須重新核對並更新明確的選用 manifest。

## 回歸與邊界

新產品包通過 [30 項 ProductChecks](../evidence/product-udp-integrated.txt) 及 [11 個協定案例＋2 項輔助檢查](../evidence/protocol-udp-integrated.txt)。TCP／UDP 關閉回條分別另存為 [TCP](../evidence/connection-udp-integrated.json)／[UDP](../evidence/udp-connection-udp-integrated.json)，保留既有官方核心的歷史回條。

本次只改產品核心選用、About 識別及驗證程式；DNS 實作沒有新改動，先前同 bytes 本地核心的 49 項 DNS 證據沿用其實際執行版本，未聲稱本批重跑。原生 117 項也沿用上一批未變更的邏輯與來源證據。

本矩陣使用 loopback client 與自有 endpoint。TUN、NAT64、跨主機／公網、UDP sender 遷移、GUI 點選及真系統接管仍未驗收；40 項不折算為整體 F18 或日常版完成。程序規則的原始正向預期保留；該 UDP-only 包當時的 63 項規則為 57 通過、六個程序正向失敗，退出碼 1。當時結果見 [原有規則回歸](../evidence/rules-udp-integrated.json) 與 [程序診斷](process-rule-validation.md)。
