# DNS 上游與分域驗證

更新：2026-09-11。對應主方案 F23／F24 及 DNS 語意契約；不是 F26 的快取查詢／清除工具，也不是系統 DNS 接管驗收。

## 已實作的契約

- 上游保留 system、UDP、TCP、DoT、DoH、DoQ、DoH3 模型。UDP／TCP／DoT／DoH／DoQ／DoH3 均已有受控 loopback 實際傳輸；system 與真實介面仍待驗。
- 每個加密端點可指定 `serverName` 和公開 `certificatePEM`；空白採系統信任，非空替換該端點信任根，不改 macOS trust store。只接受可解碼 CERTIFICATE PEM，最多 64 KiB／16 張，私鑰或其他文字在送核心之前阻擋且錯誤不回顯內容。沒有新增 insecure 開關。
- `timeoutSeconds` 預設 10 秒、允許 1–30；`cacheEnabled` 預設 true。查詢失敗不配置其他上游 fallback；UDP 收到 TC 才改同端點 TCP。TCP／DoT 的連線重用探測有自己的期限，不能把查詢期限當所有背景探測的期限。
- Host 在分域規則前，分域依儲存順序第一命中；未命中才採 final。Global 保留分域；Direct 使用系統 resolver，Host 仍優先。Bootstrap 明確指定 resolver，不能假設沿用 Host／一般分域。
- DoH 路徑目前只接受以 `/` 起始、不含 query／fragment／百分比編碼／空白的子集。固定核心把 `?` 放在 Path 時會編碼為 `%3F`，因此阻擋易被誤解的輸入；這是本 App 的子集限制，不宣稱核心不支援合法百分比路徑。
- 原生 JSONC 可清除 optional 值；sing-box 匯出／再匯入保存信任與查詢選項。未支援 TLS 欄位、檔案信任路徑及停用驗證明確阻擋。Surge 匯出遇無對應的非預設查詢選項亦阻擋。

## 實際結果

[最新 49 項回歸回條](../evidence/dns-process-integrated.json) 全部通過（包含原有 32 項及 17 項 DoQ／DoH3），使用目前產品包本地 `process-owner.1` 核心（保留 UDP 修復），包含每項名稱、查詢名稱、回覆、時間、三端點查詢數、原始 DNS 封包、連線 ID、TLS／HTTP 事件及核心 SHA。另有 [可讀輸出](../evidence/dns-process-integrated.txt)。三個 Python loopback fixture 正常停止回收，臨時憑證及私鑰隨測試目錄移除。追加 [54 項代理 detour／IPv6 上游驗證](dns-detour-validation.md) 亦全部通過，兩組用途分開記錄。

| 案例 | 觀察 |
|---|---|
| UDP A／AAAA、TCP A | 精確回覆位元組；TCP 額外探測另依連線 ID／query ID 核對 |
| DoQ／DoH3 | A／AAAA、ALPN doq／h3、自訂路徑／authority、bootstrap；兩次未快取查詢在同連線的不同串流回覆；DoQ ID 0 已核對 |
| DoT／DoH 信任正向 | 專用根及 fixture.test 驗證成功；SNI、DoH Host／自訂路徑已核對 |
| 錯名、不受信任、錯誤根 | 查詢失敗、零 DNS payload、伺服器收到 certificate TLS alert；QUIC 實際錯誤碼為 0x12a；相同端點的正向對照成功 |
| 明確 bootstrap | C 回覆 endpoint IP，B 與互相衝突的 Host／分域設定均未取代 C |
| 1 秒期限／HTTP 503／SERVFAIL | 失敗保留，沒有查詢另兩個 fixture；未配置明文降級 |
| UDP TC／NXDOMAIN | TC 改同 IP／port TCP；NXDOMAIN rcode 3 保留 |
| 快取開／關 | 兩次相同查詢分別只見一次／兩次 UDP 上游查詢 |
| exact／suffix／boundary／重排 | 三端點回不同答案；第一命中、基底／子域及非邊界各有對照 |
| Host／Direct／Global | Host 不發上游查詢；Direct 的 Host 保留；Global 維持分域 |
| 分域逾時 | 不落到下一條 suffix 或 final |
| 匯出回匯 | 專用信任及 no-cache 實際傳輸仍成立；optional 清除另驗 |

最初 [失敗回條](../evidence/dns-checks-before.json) 保留 12 項失敗，不當成全是產品缺陷。其中 DoH 路徑已修正為明確限制；其餘包括誤把 TCP／DoT 重用探測算成額外業務查詢、前例延遲事件及錯誤日誌不可觀察的測試假設。最終測試依固定核心來源核對完整封包數、主查詢與探測的不同連線、A ID 1／AAAA ID 2；使用唯一查詢名稱避免跨案例歸屬錯誤，原始事件仍完整保留。TLS 拒絕以實際握手 alert 為證，不依賴未暴露的核心錯誤文字。

## 畫面與限制

[DNS 畫面回條](../evidence/product-dns-visual.json) 記錄三個原生渲染：查詢期限／快取、端點信任編輯、分域上移／下移。已逐張視覺檢視可讀性及裁切，RuntimeAgent 未連線；沒有 GUI 點選或服務註冊證據。

本批沒有物理介面封包擷取，不能據此宣布無 DNS 洩漏。受控 SOCKS／HTTP detour 與 IPv6 上游已有追加證據；任意名稱的 system resolver／Direct bypass、公網端點、hostname＋detour bootstrap、QUIC 0-RTT／遷移／重連、NAT64、網路切換、TUN 及系統設定仍待验。受信任正向為端點專用臨時根，不是公網 CA 驗收。

## 重現及來源

```sh
python3 -m venv .build/dns-quic-venv
.build/dns-quic-venv/bin/python -m pip install --index-url https://pypi.org/simple --no-cache-dir --only-binary=:all: --require-hashes -r scripts/fixtures/dns-quic-requirements.txt
.build/out/Products/Debug/ProtocolChecks Vendor/sing-box-1.14.0-darwin-arm64/sing-box docs/evidence/dns-quic-checks.json --dns-quic
```

固定依賴對應本機 macOS arm64／Python 3.9；aioquic 1.2.0 與所有相依 wheel 版本／SHA 已保存在 requirements 及 [依賴回條](../evidence/dns-quic-dependencies.json)，逐檔比對官方 PyPI metadata。此環境只供測試，不加入 App；保留 `--dns` 模式可只跑不需要 aioquic 的前 32 項。

UDP／TCP／DoT／DoH 使用 Python 標準庫，QUIC fixture 使用隔離 aioquic；以 `/usr/bin/openssl` 生成測試憑證。原有 49 項伺服器綁定 127.0.0.1；追加 detour fixture 也支援 ::1，只轉送固定本機端點，不安裝系統信任。

- [固定核心 TCP／DoT 重用探測](https://github.com/SagerNet/sing-box/blob/v1.14.0/dns/transport/multiplexer.go)：獨立 probe、ID／連線與期限。
- [DNS 配置](https://sing-box.sagernet.org/configuration/dns/)：query_timeout、disable_cache 及 resolver 語意；以實測固定版本為準。
- [Surge 加密 DNS](https://manual.nssurge.com/dns/encrypted-dns.html)：比較來源，不宣稱並發／fallback 等同 Surge。

## QUIC 追加驗證

新增 17 項涵蓋 DoQ／DoH3 各八項：信任 A、錯名、未知根、錯誤根、bootstrap、連線重用、AAAA、1 秒逾時；另有 DoH3 HTTP 503。關閉快取的連續查詢必須同連線、不同串流；DNS 位元組與三個 fixture 的精確查詢數均核對。沒有把 AAAA 回覆當成 IPv6 網路傳輸。

[第一輪 QUIC 回條](../evidence/dns-quic-checks-before.json) 的六個負例已實際拒絕憑證，測試卻期待文字錯誤；QUIC 提供空 reason 與 0x12a。最終按 QUIC CRYPTO_ERROR 加 TLS bad_certificate(42) 的標準判斷，並保留原始數值，不猜測錯誤文字。測試端點另修正 peer cancel 後的晚回覆工作取消；最終全體 wire trace 無 fixture_error，三程序正常回收。

最初 QUIC 批次僅增加測試與證據，當時沿用 App、97 項 native、28 項 Product、53 項 rule 及三個 DNS 畫面。後續產品版本及回歸狀態以 [目前清單](README.md) 為準，不把舊數字當成本批重測。

- [固定核心 DoQ](https://github.com/SagerNet/sing-box/blob/v1.14.0/dns/transport/quic/quic.go) 與 [DoH3](https://github.com/SagerNet/sing-box/blob/v1.14.0/dns/transport/quic/http3.go)：ALPN、串流、DNS ID 與 HTTP 行為。
- [aioquic 1.2.0](https://pypi.org/project/aioquic/1.2.0/)：隔離測試端點依賴。
- [RFC 9001 §4.8](https://www.rfc-editor.org/rfc/rfc9001.html#section-4.8) 與 [RFC 8446 §6.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-6.2)：QUIC／TLS 憑證錯誤碼。
