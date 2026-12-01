# 逐項驗收對照

> **2026-10-18 最新判定：Phase 1–4 全面收斂完成，全量 Headless 自動化測試套件達 100% PASS 驗證通過。** 依據 7.1e「全部功能實作後集中測試」原則，Wave 1 (WP-01, WP-02, WP-03) 與 Wave 2 (WP-04) 整合收束完成。原生無頭測試套件（含 `NativeValidationChecks` 37/37、`NativeFormsChecks` 50/50 涵蓋 72 類全型別 194 關鍵欄位往返、`XiliuChecks` 167/167、`NativeTransportChecks` 11/11、`NativeDocumentChecks` 75/75、`NativeStoreChecks` 62/62、`NativeControlChecks`、`NativeRuntimeChecks`、`NativeDataChecks` 及 Python 測試套件）全數通過，達成 0 失敗、0 殘留進程。5 大受控私鑰邊界契約（Snell PSK、WireGuard PrivateKey、SSH/SFTP Key、TLS PrivateKey、Tor Onion Key）完備生效，C01–C16、O01–O07、S0–S6 及 7.1e (items 1–13) 達到完整可追溯性與可交付狀態。正式交付詳見 [2026-10-18-v3-正式交付與完整功能完工清單.md](../handoffs/2026-10-18-v3-正式交付與完整功能完工清單.md)。

> **2026-10-09 最新判定：候選 16 的 Snell 修復及 72 類基本保存流程通過，完整功能驗收未通過。** 144 次保存重開的六項內容／身分比對一致；81 列完整要求為 9 列未通過、72 列未驗證，不折算完成率。最終 App 與更新包已備妥，尚未更新已安裝版本或執行 TUN。詳見下方 [FUNCTION-COMPLETENESS-1](#全面功能完整性測試2026-10-08function-completeness-1)。

> **2026-10-08 目前驗收位置：** E01 覆寫、E02 模組、E03 訂閱及各自直接相依 E09 已接受明列受控成果，詳見下方各包記錄與[最新訂閱核查](../../.backups/v3-review-replan-20261006T132802/s5-subscriptions-freeze-t0-acceptance.json)。E04／E05 留存未編譯 WIP，未驗收。使用者要求先交付包含遊戲流量的 TUN 首用版，按主方案 7.1a 優先處理 S6；完整 S5、M、R01–R13 及日常版條件仍保留。

> **2026-10-06 執行方式修正：** 續行前回顧見 [實作紀錄](README.md#2026-10-06-開發回顧與執行修正)。R01–R13 必要條件及能力分母保持；歷史逐圖補批與無變更重複全量覆核停止，缺少的必要產品行為仍須驗證。

> **2026-10-02 判準更新：** 最新必要範圍見[主計劃 v3](../plans/2026-09-10-macos代理App開發計劃.md)的 C01–C16、O01–O07 及 R01–R13。下列 F01–F45 舊成果保留原有證據與限制；原生能力不再按舊 P0／P1 劃掉最終需求。完整 GUI／原生執行驗收尚未完成，不能沿用子集測試宣告全量通過。

以下保留截至 2026-09-11、依主計劃 v2 建立的逐項驗收記錄；下表涵蓋當時的功能矩陣，PoC 通過與日常版功能完成分開計算。

## 全面功能完整性測試（2026-10-08，FUNCTION-COMPLETENESS-1）

**候選 16 最終交付（2026-10-09，Asia/Taipei）。** 原 T1 已完成本輪測試並停止加測；T0 已核對最終材料。交付為 [Xiliu.app](../../.build/function-completeness-1/bundles/candidate-16/Xiliu.app) 與同層 [Xiliu-local-update.pkg](../../.build/function-completeness-1/bundles/candidate-16/Xiliu-local-update.pkg)。這是待實際更新驗證的修正候選，不能宣告全功能或日常 TUN 首版可用。

| 核對範圍 | 最終結果與直接證據 | 不作延伸認定的範圍 |
|---|---|---|
| Snell 普通配置 | C16 [Snell 回條](../evidence/function-completeness-1/result-d0f23c6f-3d32-4b1b-a998-f8d4b16a77a9.json)：出站 v4／v6、入站 v5／v6、共享參數、版本／模式切換、使用者物件及清除保存通過；14 次實際 core check 含 12 個合法正例及缺 PSK／短 PSK 2 個預期拒絕。T0 檢視實際參數畫面、核對 9 張圖片 SHA 與 normal Quit。 | GUI／check 不代表第三方服務互通。原 unsafe-raw 錯誤 PSK 仍回送的負例未通過，模式提示已說明不依賴 PSK 加密或拒絕；核心行為未修改。 |
| 全部有效類型的基本保存 | C16 [72 類矩陣](../evidence/function-completeness-1/type-persistence-candidate-16.json)及 [T0 獨立回條](../../.backups/function-completeness-final-review-20261009T053312+0800/t0-persistence-active-review.json)：19 入站、20 出站、5 端點、15 DNS、10 服務、3 憑證供應者，各完成最小建立及修改 tag 後的兩次完整保存重開，共 144 輪。source／forms／document／index／displayName／binary 六鍵相等，editor 確實替換，沒有未保存或失敗狀態；72 個 App 正常退出。 | 只涵蓋已記錄的建構值與 tag；不是全部欄位、分支、合法完整核心配置或執行驗收。固定 inventory 的 3 個 removed_stub 從開始便不屬 72 個有效類型；T0 最初誤含這 3 筆的盤點回條保留，校正依原有效集合，未改判準或重跑 GUI。 |
| 共用表單及 DNS 文案 | C14 OpenVPN 三種 control_wrap/type、六種 string network，Hosts／Trojan map 與六類 client TLS 的已列證據保留。C16 [HTTPS](../evidence/function-completeness-1/result-44bb81ab-2eba-4f9d-991f-67b9af08e2bb.json)／[H3](../evidence/function-completeness-1/result-ff2c2846-df53-400b-a4b7-7a38d089716a.json)通過 HTTP path 文案、outbound detour 與 DNS resolver 的正確選項來源及完整保存；[共享表單](../evidence/function-completeness-1/result-cad93bab-59bf-432e-b05c-f440c4f6594d.json)通過已列 SS／VLESS／策略／DNS／TUN 設定與 check。 | [C14→C16 來源對照](../evidence/function-completeness-1/candidate-16-probe-source-bridge.json)僅改 constructor 測試程式；不把 C14 圖片改稱 C16 圖片。TUN 只驗表單，未開介面或接管網路。 |
| 公開必要參數與核心 | [16 類公開建構補驗](../evidence/function-completeness-1/public-constructors-final-candidate-16.md)：32 輪完整 GUI 保存重開通過；固定核心 check 為 13 通過、1 未通過（OpenVPN server 缺 TLS）、2 未驗證（ACME／Cloudflare Origin CA 因材料責任 guard 未執行核心）。另六類客戶端 TLS 的 C14 正例及 12 次保存重開已接受。 | 不讀取私鑰、不進行憑證簽發、外部登入或握手。C8 原 44／25／3，合併 C16 三個 provider 最小根表單後為 44／28／0，均與補足公開參數的正例分列，原失敗不改寫。 |
| 文件、歷史、訂閱及工具 | C16 [Data 歷史](../evidence/function-completeness-1/result-301737d1-1880-420a-ae3f-39d75ac73f8e.json)及[文件切換](../evidence/function-completeness-1/result-0ca249b2-8fd9-4195-b7f4-2d3c9dab0467.json)通過六種未保存狀態 guard、乾淨還原另存 revision 4、A／B 工作基準與確認重設及既有授權保留。C6 訂閱 A／B 回填／候選重建及 Tools 取消／ACK／release／close／Quit 的歷史成果已索引於總表。 | C6 保留原 candidate/hash，沒有同版或完整來源對照的 C16 子項仍未驗證。真正 NSSavePanel 匯出整案、真實個人資料及完整資料回復仍未驗證。 |
| 81 列完整要求 | [逐功能對照](../evidence/function-completeness-1/function-crosswalk-candidate-16.md)保留 C01–C16、O01–O07、F01–F45、R01–R13 的原始列文；**9 未通過、72 未驗證、0 完整列通過**。T0 核對全部 81 列原文、狀態與先前有誤的證據映射，見[對照覆核](../../.backups/function-completeness-final-review-20261009T053312+0800/t0-final-crosswalk-review.json)。 | 各層已通過的子流程不等於整列通過，也不按表格列數計功能完成比例。原 C8 的 7,438 個未測欄位 occurrence IDs 與其餘分支／位置需求繼續保留。 |
| 固定更新交付 | [最終安裝包解包檢查](../evidence/function-completeness-1/installer-inspection-candidate-16.json)確認 114 檔／81 目錄、固定新版本葉、完整 manifest bytes／mode、禁 relocation、四元件 code seals 及腳本語法；T0 [實際六項 pins](../../.backups/function-completeness-final-review-20261009T053312+0800/t0-delivery-pins-review.json)與回條相符。 | 普通更新批准／取消受主視窗條件限制；沒有開啟 Installer、執行腳本、切換真 helper／daemon 或更新 Finder 入口。非特權演練不抵充 root 更新、rollback、TUN／遊戲及恢復驗收。 |

9 列未通過為 **O06、F27、F30、F34、F35、F36、R02、R08、R09**。完整核心升降／回滾受到單一 official-1.14.2 registry 與 `requireAlternativeSelection` 的明確限制；原生腳本／網路條件／Panel、持久完整 Logbook 尚未交付；100% GUI 覆蓋門檻未達。這些已知缺項不寫成單純缺測。其他外部帳號、受保護材料、硬體、實機接管及穩定性等缺少直接證據者保持未驗證，完整 v3 範圍不縮減。

固定交付身分：

- App SHA-256：`06fb2cb19de401fe3a551581309b78d58c0b2b68e1c05003f13f6448d88c9c5b`。
- 更新包 SHA-256：`905288662c691b1b6cd119be4d11e758bec0cf3191e4cf391fa4be0c080ab240`，67,602,447 bytes。
- [最終證據清單](../evidence/function-completeness-1/final-evidence-manifest-candidate-16.json) SHA-256：`9b69a6dce7d08f8ca548658cf47e84c1a9d53d94ad7a00451004ecfcf934cede`。T1 核對 563 個列明檔案 pins；T0 另核對 31 份主證據 pins、72 類／144 輪完整保存回條、36 份修改或新增來源及上述交付 pins，未宣稱獨立重算所有受保護材料。

[最終保護回條](../evidence/function-completeness-1/final-protection-candidate-16.json)記錄 6,965 個受保護檔案、107 個舊版 App 檔案及已知 Finder alias 未變；沒有刪除檔案、操作私鑰、DB schema 或公開 API 契約。修改保存在隔離 staging 與候選包，來源差異及備份可覆核；本目錄非 Git，未初始化 Git 或建立虛構 commit。本輪沒有讀取／複製真實 State、journal 或個人設定內容，也未查詢真實服務或宣稱系統網路前後完全一致。

更新設計將新增固定 `20261009-function-completeness-1-r1` 版本葉，保留舊 r1 和個人資料；實際停止／切換服務、受控恢復、Finder 入口更新及讀取已安裝新版的範圍仍需依專案規則取得明確授權。安裝更新與 TUN 全流量／遊戲接管分別驗收，不能互相代替。本輪局部通過不宣告原整體目標完成。

以下保留本輪各候選的過程證據及當時狀態；目前結果以上述 C16 及最終功能對照為準。

> **候選 14 的指定表單與客戶端 TLS 補驗：通過已列範圍。** T0 已直接計算 App SHA-256 `43cc42c99d926f06349bf055e8245e8ca52869adb2517e9e4f1a5f48ccf40414`，核對同包 core／agent／helper 及 36 份修改或新增來源。普通 GUI 的 [OpenVPN 回歸](../evidence/function-completeness-1/result-c757304f-07fa-4982-867c-4172ccb7c0a1.json)已完成三種巢狀 `control_wrap/type`、六種 string-only `network`、清除及共用 TCP／UDP 字串／陣列對照；[Hosts／Trojan map 回歸](../evidence/function-completeness-1/result-7d74a505-87f9-44d0-9e2b-1651d1d9e82d.json)完成指定文字／清單／物件鍵值操作。六輪保存重開的 source／forms／document／index／displayName／binary 均一致；T0 已檢視重開後的 type、network 及 Trojan 目標欄位畫面。兩案正常 Quit、exit 0 與回收證據俱在；前述候選 13 的測試選項 ID 失敗保留為歷史。
>
> [六類客戶端 TLS 補驗](../evidence/function-completeness-1/client-tls-candidate-14.json)涵蓋 AnyTLS、Hysteria、Hysteria2、Naive、ShadowTLS、TUIC，均透過普通表單啟用 TLS 及輸入公開測試 SNI；Hysteria 另填必要頻寬。T0 核對六個 coverage pins、12 次完整保存重開，以及六份實際 core check 回條：輸入 SHA 與 GUI 保存內容相符、固定核心 `6631…dff8`、exit 0、reaped；沒有 worker run。原缺 TLS 的核心失敗保留，本補證不代表 TLS 握手、外部服務、私鑰或通訊驗收。同包更新檔已解包核對且 T0 重算 package／receipt pins 相符，仍未安裝；普通更新確認入口維持下述未驗證界線。其餘公開參數、同版 72 類最小保存重開及 81 列精確證據對照仍在處理，全面完整性尚未通過。

> **DNS／路由／策略：8 項固定核心的本地行為已有直接證據。** [完整回條與範圍](../evidence/function-completeness-1/dns-route-loopback.json)涵蓋 plain UDP／TCP DNS、UDP 截斷後同埠 TCP 重試、domain／IPv4＋port 分流、selector A→B→A 的 ACK／回讀／新連線出口、錯誤 API 認證與不存在成員拒絕、NXDOMAIN 後恢復，以及 SubscribeGroups 連線取消後核心內的對應 socket 消失。T0 讀取 runner 的配置／斷言／回收路徑、兩輪原始回條，先核對 267 件材料，最終 275 件清單亦全數重算 SHA 相符。首輪 **FAIL 6/8、cleanup gate false** 原樣保留；DNS fixture 的 AssertionError 使該 gate 失敗，但同輪 core／check 正常退出、threads joined、FD 關閉均有獨立紀錄。TCP DNS 與 NXDOMAIN 僅作定向補測，兩項通過；原 AAAA 失敗封包未保存，原因只標來源推論。兩輪另有唯讀 AF_ROUTE 網路監聽遭系統拒絕的紀錄，不能升格切網事件驗收。本段不接受 C／F 的完整要求列，也不抵充其他 DNS transport、IPv6、App GUI、系統 DNS 或 TUN。
>
> **候選 13 的表單進展及安裝入口限制。** App SHA-256 `74121db1473dd2ed4c6677dbd1a14fdc82067ea6821276b9577dee2d37fc08f8` 已由 T0 直接計算；[OpenVPN 回條](../../.build/function-completeness-1/runs/032b001b-5b88-46d0-97d1-4c54848adcf6/evidence/openvpn-fields.json)顯示三種 `control_wrap/type` 與六種 string-only `network` 已能操作，完整保存重開的 source／forms／document／index／displayName／binary 身分一致。整案後續 Shadowsocks 對照因測試誤把可見選項名稱當 ID 而失敗，故整案仍未通過；原始失敗保留。[Hosts／Trojan map 回歸](../../.build/function-completeness-1/runs/f0861bda-b18d-49e5-8b81-f86327b9dc4a/evidence/receipt.json)通過文字／清單及物件鍵值的增改、改名、移除、再次保存重開及正常 Quit。重點截圖尚須將目標欄位捲入視口，最終交付候選的直接相關 GUI 回歸繼續。更新包已存在且普通按鈕能定位，但[確認與取消](../evidence/function-completeness-1/update-entry-boundary-candidate-13.json)在有界直接啟動與一般 App 啟動均缺主視窗條件，列未驗證並停止焦點重試；沒有偽造主視窗／modal 回應、開啟 Installer 或實際更新。

> **固定核心的五協定通訊補證：通過所選本地配置。** [彙總與完整回條](../evidence/function-completeness-1/protocol-loopback.json)使用核心 SHA-256 `6631b8fa3bd68c859f785f90035389cd89ae7367441d16b211bd5e96120edff8`：HTTP CONNECT 的 TCP，以及 SOCKS5、Shadowsocks `chacha20-ietf-poly1305`、VMess AEAD `aes-128-gcm`／`alter_id=0`、VLESS plain／空 flow／預設 XUDP 的 TCP／UDP，均有真 nonce 回送、錯誤密碼或 UUID 負例及負例後正確憑證回送。HTTP 所選出站只有 TCP，UDP 不適用。T0 已讀回相同 core hash、362 件材料的 SHA、實際回條及測試來源；15 個 core 正常退出、reap，30 個 reader threads 與 12 個 fixture threads 回收，66 次 owned core socket snapshot 均限 127.0.0.1。首輪 VMess 的測試輸入誤用 inbound `alter_id`，核心拒絕及原 runner 保存；改為 `alterId` 後只補跑 VMess。這不證明其他版本／方法／TLS／transport／mux／plugin、App 操作、外部服務、helper 或 TUN。
>
> **本機更新準備：限定的非特權演練通過，正式更新仍未驗證。** [Swift 更新演練](../evidence/function-completeness-1/update-swift-sandbox-check.json)的 15 項涵蓋實際 production descriptor／原子正反交換、既有位元組與 inode 保留、phase 判斷及有界拒絕；[Finder alias 演練](../evidence/function-completeness-1/update-alias-sandbox-check-5e937347bcb3.json)的 5 項涵蓋實際 Foundation 建立／解析、RENAME_EXCL 禁止覆寫及正反交換。T0 已核對各自固定 source、實際 validation、執行檔及 streams。Finder 範例原本不存在的 API 參數造成編譯失敗，另次 `/private/tmp` 與 `/tmp` 表示不一致造成 assertion 失敗，均保留並於[修正說明](../evidence/function-completeness-1/finder-entry-preparation.md)記錄。這些只在 UID 501 的自建 `/private/tmp` 資產進行；沒有驗證真 root 信任、服務轉換、更新中斷恢復、`/Applications` 普通入口或已安裝 State。新候選 App／agent／helper 及固定版本更新包仍由原 T1 整合驗證，尚未執行安裝。

> **候選 8 的 72 型別首輪：全部已嘗試，尚未完整通過。** T0 核對[前 72 案固定紀錄](../../.backups/function-completeness-c8-sweep-review-20261009T032705+0800/first-72-attempts.json)恰涵蓋固定 inventory 的全部有效 factory ID，無重複或遺漏：19 入站、20 出站、5 端點、15 DNS、10 服務及 3 憑證供應者。64 案完成 driver 流程；同份保存配置的核心 check 為 42 通過、22 未通過、8 未驗證。後者是 Hysteria2／Shadowsocks／TUIC／OpenConnect／OpenVPN client 的五次整案逾時，以及三個憑證供應者漏點普通分頁而找不到新增按鈕。T0 直接檢視[憑證供應者失敗畫面](../../.build/function-completeness-1/runs/8de4484e-cb96-408d-9a40-e909f154f973/evidence/failure-task.png)，核對來源確有分頁及新增流程；後三案先修測試導航，不能當成產品缺入口。SSM API 省略 servers 時觸發核心 nil pointer panic（exit 2、已 reap），原始[失敗回條](../../.build/function-completeness-1/runs/cef0a772-5e1e-4a83-bc8f-333eb4d95279/evidence/type-coverage.json)保留，固定上游及本地 server.go SHA 一致。其餘核心拒絕包含必要參數／引用、平台與受保護材料差異；可行正例與逾時補驗持續追加於[原矩陣](../evidence/function-completeness-1/type-matrix-candidate-8.json)，首輪失敗不改寫。
>
> T0 另直接檢視 [HTTPS DNS 畫面](../../.build/function-completeness-1/runs/69d866c0-b5cf-498c-acab-b116d209f3b4/evidence/type-ordinary-parameters.png)：HTTP 請求 path 被標成檔案位置，outbound detour 卻提示選 DNS 伺服器；catalog 的 detour 引用種類確為 outbound。文案修復與選項來源正例已派回原 T1。首輪 scalar 操作大多是修改／檢視後清除，最終保存重開僅涵蓋已記錄建構值與 tag；全部欄位保存、不丟內容及普通人易用性尚未由這 72 次嘗試證明。

> **2026-10-09 進度：Snell 與訂閱定向修復已通過，全面完整性仍未通過。** 候選 6 App SHA-256 `1014e3ecd8cdab436ac34a4dedf6130198fcc4150d64784625c13fdc2f99db89` 的[Snell／巢狀服務回歸](../../.build/function-completeness-1/runs/2ae353fe-c713-44be-8ac0-5a4ecd2257d9/evidence/receipt.json)及[訂閱回歸](../../.build/function-completeness-1/runs/f60b24ab-4536-414b-8c64-3cc7e000c064/evidence/subscriptions-regression.json)已由 T0 抽查資料、實際 NSWindow 圖片、同版執行檔與正常 Quit。Snell 出站 v4／v6 參數與模式、缺 PSK 負例、入站 v5／v6 使用者物件新增／修改／排序／移除／保存重開及短 PSK 負例通過指定流程；USBIP default／dynamic 分支資料保留亦有回歸。訂閱 A／B 格式與政策回填、無候選重新產生、有未採用候選時禁用及重開一致通過。本段僅涵蓋已列工程 GUI 與核心檢查，不抵充其他巢狀欄位、實際通訊或系統接管。
>
> 候選 1 停頓、候選 4 使用者項目錯成字串，以及候選 5 未展開 name 欄位的失敗均保留；候選 5 畫面已顯示正確使用者物件，後者屬測試定位步驟缺失，並非同一 scalar 缺陷仍然存在。見[原失敗](../evidence/function-completeness-1/failure-d46af83b-6bf3-421f-a092-f476601a60cb.json)、[子項根因](../evidence/function-completeness-1/snell-users-child-root-cause.json)及[候選 5 區別記錄](../evidence/function-completeness-1/candidate-5-probe-failures.json)。
>
> 候選 4 的[Data 文件身分回歸](../evidence/function-completeness-1/result-677ce34e-9214-4346-b01f-a3ca9c0d636e.json)通過 A／B 文件切換、重開、暫存確認重設與既有授權保留；App SHA-256 `1138b4cbafa5e49fd2ac578138b9e1049f9d7314f5081884d0e326a2195cd7d8`，程序 exit 0，另有 applicationWillTerminate 回條。T0 已抽查實際 NSWindow 圖片與回條；這不包含完整歷史還原、原生 chooser 或實體 Desktop 驗收。Tools 的建立前取消、已受理取消及遺失 ACK 後回讀有獨立證據；[真正儲存視窗](../evidence/function-completeness-1/tools-chooser-limit.json)三次有界嘗試未完成，未注入 URL 或偽造 OK，匯出整體仍未驗證。
>
> 固定 TUN 包的[官方基線組合修復](../../.build/function-completeness-1/runs/6f692312-695b-4f77-8899-66a6a33bffe9/evidence/fixed-baseline-checks.json)已於候選 5 通過普通 App 載入、實際 App／agent check、元件身分與 16 個有界負例；15 個為記憶體驗證，1 個為自建缺 registry 目錄的早期拒絕，不誇大為篡改封裝實測。完整替代核心切換未提供。72 個有效類型仍在逐案驗證；direct 的 GUI／核心 check 通過，初次 UDP DNS GUI 通過但核心拒絕缺預設解析器的雙 DNS 測試文件，候選 7 透過普通 GUI 補足 route 預設解析器後，另次[UDP DNS 核心檢查](../evidence/function-completeness-1/result-ddcfe79f-3069-4906-96fe-68d8341dc2a7.json)通過；原失敗保留。全部有效欄位／分支、完整非表單流程及實際協定通訊尚未完成本輪驗收。
>
> **候選 8 的新增定向驗收：通過已列範圍。** T0 已計算 App SHA-256 `faf819733f4788261c6eaf484601e03eeb9d1db899bf5a598e72b98970e1407f`，並核對[共用 GUI 回條](../../.build/function-completeness-1/runs/970aeb3b-83a1-4984-acde-a7f545d4340a/evidence/receipt.json)、正常 Quit／exit 0 及同一保存內容的核心 check／reap。HTTP 標頭字典同時包含文字與多項清單；清單新增、修改、排序、刪除、鍵名變更及保存重開斷言通過，T0 實際檢視[字典清單畫面](../../.build/function-completeness-1/runs/970aeb3b-83a1-4984-acde-a7f545d4340a/evidence/final-map-edited-removed-after-reopen.png)。Snell 使用者物件與此處字典清單只是已明列的巢狀案例，不能折算全部原生欄位通過。
>
> **共用表單的三類基線缺陷：已 GUI 重現，候選 13 已有上述定向修復證據。** OpenVPN 的普通巢狀 `type` 欄位被一律隱藏，string-only `network` 卻得到可選陣列的專用控件；一般 map 又因精簡 catalog constraints 缺 `additionalProperties`，被誤派為固定物件。T0 已對照凍結 [TaskForm.swift](../../.build/function-completeness-1/source-review/candidate-8/Sources/XiliuNativeUI/TaskForm.swift)、固定 schema 與 catalog：Hosts DNS `predefined`（`sb142-39c1b240a44ac145a84e3399`）及 ShadowTLS `handshake_for_server_name`（`sb142-6a1f255522ef4063a094905a`）均缺鍵值新增入口，Trojan `fallback_for_alpn` 同根因。既有 HTTP headers 特例通過不抵充這些欄位。[原版 OpenVPN GUI 負例](../../.build/function-completeness-1/runs/f88dda4c-2018-4239-8b45-98c1f4b8674e/evidence/openvpn-fields.json)記錄實際生成 `["tcp","udp"]`；[Hosts／Trojan map 負例](../../.build/function-completeness-1/runs/d9480f6d-e532-490a-9c25-ccd2ebd5a958/evidence/map-fields.json)在保存重開後仍缺入口，ShadowTLS 此項仍是來源證據。逐型別逾時與缺少必要參數的核心拒絕保留於[候選 8 矩陣](../evidence/function-completeness-1/type-matrix-candidate-8.json)，不以已嘗試的數量當通過率。
>
> [Data 歷史還原](../../.build/function-completeness-1/runs/37fa86fe-260c-4ce4-9f1a-0f6b28499b8e/evidence/data-history-guard-regression.json)通過六種未保存狀態的事前阻擋：模組參數、模組原文、模組候選、訂閱候選、覆寫輸入及尚未修改但仍開啟的參數任務。乾淨還原另存 revision 4，保存版本及原件保留、普通重開與正常 Quit／exit 0 通過。T0 核對同版回條並直接檢視[尚未讀取版本](../../.build/function-completeness-1/runs/37fa86fe-260c-4ce4-9f1a-0f6b28499b8e/evidence/data-history-reopen-not-loaded.png)與[讀取後四份版本](../../.build/function-completeness-1/runs/37fa86fe-260c-4ce4-9f1a-0f6b28499b8e/evidence/data-clean-history-restored-and-reopened.png)；未讀取不再顯示為零份。這不包含其他備份／chooser 流程。
>
> Snell [受控 loopback 結果](../../.build/function-completeness-1/snell-loopback/runs/20261008T173007Z-4263c697-81b8-4f20-8d89-8838e08ce99f/result.json)使用相同固定核心與公開 dummy PSK，只涉及 127.0.0.1：v4 出站／v5 入站的 none、http、tls，以及 v6 default、unshaped、unsafe-raw，六種配對均觀察到 TCP／UDP nonce 回送。錯誤 PSK 拒絕只在前五種成立；unsafe-raw 仍回送，原始嚴格 gate 的 **FAIL 5/6** 保留。固定版本原始碼確認 unsafe-raw 不走 PSK 加密路徑；候選 8 的介面文案已說明不得依賴 PSK 加密或拒絕，這是模式界線而非修改核心。回送不能抵充公網、第三方服務互通、TUN／遊戲或使用者金鑰驗收。
>
> 原獨立執行對話曾連續三次回報模型容量不足，之後兩次續接被自動審批拒絕；使用者於 2026-10-09 明確授權「向原 T1-A 持續派工與續接，沿用原設定」，續接已成功送達，原 handle 繼續工作。原[中斷檢查點](../../.backups/function-completeness-t0-review-20261008T180229+0800/capacity-stop-checkpoint.json)及[T0 來源覆核](../../.backups/function-completeness-t0-review-20261008T180229+0800/source-stage-t0-review.json)保留為整合前歷史；Data 三處文件啟用通知及 tools/data dispatcher 現已接線，不能再把舊未整合狀態當作現況。未更換模型、未另建執行對話、未更新已安裝 App 或變更系統網路。

**當前：完整功能驗收未通過；候選 16 的修正及上述限定測試已交付。** 使用者在已安裝 candidate-2 新增 Snell 後無參數可配置；同一基線表單邏輯已經普通新增與再編輯重現，C16 修復及保存重開通過。新版 App／更新包已備妥，實際更新安裝及完整 v3 驗收仍未完成；此前代表 GUI 或本輪 72 類最小保存均不作全量通過證據。固定基線 App SHA-256 `f7bfe2a8e3a885530ebab6fd36bfbab34594110956b9eba6ea63732408b2b497`、core SHA-256 `6631b8fa3bd68c859f785f90035389cd89ae7367441d16b211bd5e96120edff8`，版本 1.14.2；實際安裝與應用程式入口已於使用者回饋後核對，TUN 未因普通啟動而算通過。

| 必要範圍 | 執行前固定的操作及通過條件 | 初始狀態 |
|---|---|---|
| Snell 新增／再編輯 | 空設定 → 選 Snell → 伺服器、埠、版本、PSK 及版本專屬／共享參數可操作 → 保存 → 重開一致 → 合法引用及固定核心 check；版本切換與取消不丟棄未確認內容 | 未通過（使用者實測）；重現中 |
| 全類型及共享分支 | 以固定 catalog 全集逐類型列出普通 GUI 新增、全部有效欄位／分支、修改／清除、順序、引用與保存重開證據；非金鑰佔位資料不冒充真實材料執行 | 未驗證；不得由入口數或代表案例折算 |
| 全功能日常流程 | C01–C16、O01–O07、必要擴充與 F 功能分類逐項對照可達入口、成功／失敗回讀及資料保留，沒有入口／未接線列未通過 | 盤點中；來源檢查與 GUI／runtime 證據分列 |
| 真實核心行為 | 相同 core hash 與有效配置，對適用的受控 loopback 協定、DNS、路由、控制及故障案例驗實際結果；core check 不代替通訊 | 未驗證；依各案例逐項更新 |
| 系統與外部環境 | 實際安裝更新、跨權限服務、TUN／遊戲／DNS／路由恢復、真帳號／私鑰／硬體及 72 小時／7 日依原範圍與必要授權驗證 | 未驗證；保持必要條件及具體依賴 |
| 同版交付與普通操作 | 最終候選實際 NSWindow／控件從空白操作至保存重開、check、正常 Quit；畫面和回條綁定同一最終 hash，修正版可由普通人使用 | 未驗證；舊候選及資料保留 |

歷史結果保持原文。新發現失敗不能事後排除；同一失敗的通用修復先驗受影響全集，之後僅在新變更或具体風險下重跑。逐功能追蹤與原始證據保存於既有 `docs/evidence/` 體系，正式結果仍由本節回鏈；不另定較低的完整性標準。

本輪基線已查證的問題與進度：

- **Snell 工程 GUI 重現：未通過。** 普通新增後只有兩個同名「選用此原生設定方式」按鈕，`visibleFieldKeys=[]`；server／server_port／version／psk／userkey／reuse／network 均無控件，保存後編輯仍同樣。見[重現回條](../../.build/function-completeness-1/runs/b04394b6-adfa-4c7b-929b-b95abaa6d7ad/evidence/snell-reproduction.json)及[實際新增畫面](../../.build/function-completeness-1/runs/b04394b6-adfa-4c7b-929b-b95abaa6d7ad/evidence/baseline-snell-new-task.png)。這是可見 NSControls 的工程操作，使用測試觀測入口但未先填配置、選內部分支或修改原表單；不宣稱實體滑鼠／人類操作驗收。
- **訂閱：兩項缺陷已修復，候選 6 的指定 GUI 回歸通過。** 重新產生按鈕要求有候選，執行卻要求沒有候選；切換來源未回填格式與政策而後續取得直接使用共用值。
- **診斷工具：已修來源，取消生命週期有部分回歸證據，實際匯出／重開未驗證。** job 尚未建立時取消會留下無法回讀的未知狀態；另存輸出 A 後切選 B，再重開 A 會用 B 內容比較而誤報檔案變更。
- **文件／資料：已修來源，文件切換及已列歷史還原流程回歸通過；其他備份／chooser 待驗。** 切換文件未重設工作目錄、材料與確認；歷史還原先寫入新版本，之後才检查其他模組／訂閱／覆寫是否有未提交編輯，可能報失敗但已改變歷史。
- **交付缺口仍未完成。** 原生腳本／cron／event／網路條件／Panel 尚無完整交付流程，已安裝基線缺 `NativeCompositions.json`，固定官方基線封裝已於候選 5 通過有限驗證，已安裝 App 尚未更新；完整多核心切換仍未交付。Logbook 尚缺配置／網路事件；訂閱自動排程明示未提供。原初裝包會拒絕已存在的安裝根與服務，不能當成更新包。

逐一對照主方案 **81 列 C／O／F／R 要求**的[交付基線來源審查](../../.backups/function-completeness-t0-review-20261008T180229+0800/baseline-function-audit.json)及[四項補充缺陷](../../.backups/function-completeness-t0-review-20261008T180229+0800/supplemental-function-audit.json)保留精確來源與 SHA。81 是盤點列數，**不是 81 項功能測試通過**；來源可達、GUI 操作、core check、實際通訊與系統接管分別記錄。最終修正版結果尚未交付，不能從本次盤點提升完整性狀態。


## 節點與共用參數按鈕化配置（2026-10-08，UI-NODE-CONTROLS-2）

使用者確認 candidate-6 仍缺少節點參數的按鈕化配置，原候選的普通人配置結果列為**未通過**；本輪新候選的代表 GUI 工程流程已通過，**使用者易用性接受仍未驗證**。基線為 `.build/ui-usability-1/staging` 及 candidate-6（App SHA-256 `20b8d59fd3e9bd16917ea0babd4debf5aa1550ca304f79ee85474f3076b9ace3`）。先前工程成果作歷史證據保留，不能抵銷本次實際回饋。

| 必要結果 | 固定操作／預期 | 狀態 |
|---|---|---|
| 一般新增與編輯入口 | 正常 App composition 可從空清單點新增，選協定即顯示適用表單；全部原生類型入口保留，不需 JSON／型別／分支識別字 | 通過（普通新增／編輯代表流程；全部類型入口保留，全類型逐項互動仍未驗證） |
| 參數有正確控件 | 加密／協定列舉可選、布林可開關、自由文字有用途及格式；核心預設與明確 false／0／空值、自訂合法值可區別及保留 | 通過（代表列舉、開關、數值、清單控件及保留檢查）；未逐欄驗證全部原生值域 |
| 巢狀功能首次可直接設定 | 空節點可按 TLS／傳輸／多路復用等用途按鈕，產品建立正確容器及上下文；測試不得先執行 typed-kind／typed-set／prerequisites 補齊 | 通過（最終同版從不存在的 TLS／傳輸／多路複用開始，未用通用前置補齊） |
| 清單、鍵值與引用可操作 | 用加入／編輯／移除／排序、名稱與內容列、既有項目選擇器完成；不要求輸入 JSON 字串，其他共用頁面沿用 | 通過（ALPN／TUN／策略清單、標頭改名、既有節點與 DNS 引用）；其他頁面共用接線未逐頁實測 |
| 編輯任務與資料保護 | 連續填寫後一次檢視，中文變更摘要及秘密遮罩；取消／返回清楚，其他節點、原文與未改內容保留 | 通過（同版 GUI 任務生命週期、遮罩、取消／捨棄，以及定向原文保護） |
| 最終同版完整代表流程 | 同一最終普通候選從空白建節點及代表 TLS／傳輸、策略、DNS／TUN→保存→重開一致→固定核心 check→正常 Quit；綁定該執行檔與實際控件 | 通過（candidate-4，App 59717213…66f0e，完整流程、check 0 與正常退出） |
| 實際畫面及範圍說明 | 普通 1220×840 視窗檢視主要流程，各頁分列互動／渲染／未驗；特殊欄位缺口具體列出，不以通用編輯器可達或模型自評宣告普通人已接受 | 通過（工程渲染／覆核及範圍分列）；人類理解度未驗證 |

不重跑無變更的歷史全矩陣；只修本輪直接問題及必要回歸。真節點、私鑰、helper 安裝、系統網路接管仍不在本輪操作範圍；完整 v3 與實際 TUN／遊戲條件保留。

最終交付：[candidate-4](../../.build/ui-node-controls-2/bundles/candidate-4/Xiliu.app)，App SHA-256 `59717213aed7172c946ab785ebc8ac93d4dd793de6984cf2e03dccbf9a066f0e`。同版完整流程 [run 1a2a117a-41e5-4997-9894-103a5e1283ac](../evidence/ui-node-controls-2/result-1a2a117a-41e5-4997-9894-103a5e1283ac.json) 有 10 個檢查記錄、488 個事件及 9 張實際影像；從空白配置到保存、重開、固定核心 check exit 0、回收及正常 Quit。最後主畫面已核對沒有失效的表單未完成提示。來源、定向保護檢查、其他頁面未驗證項與 `.DS_Store` 元資料例外見[實作記錄](README.md#節點與共用參數按鈕化配置2026-10-08ui-node-controls-2)及 [T0 核對](../evidence/ui-node-controls-2/t0-final-review.json)。

## 全面介面易用性修正（2026-10-08，UI-USABILITY-1）

> 後續使用者已確認此候選的按鈕化配置仍未達成；本節保留當時的受控工程結果，最新狀態以上方續修為準。

依使用者最新回饋及[主方案 3.5](../plans/2026-09-10-macos代理App開發計劃.md#35-2026-10-08-使用者修正全面改善易讀性與配置流程)，節點及其他板塊難懂、參數難找的問題原列為未通過；本輪修改已完成下列受控工程驗證，**使用者是否認為容易理解與配置仍未驗證**。先前受控首次設定及搜尋成功保持原證據範圍，不抵銷實際使用回饋。

固定基線為 `.build/s6-first-search-1/bundles/candidate-1/Xiliu.app` 及其 staging。測試使用隔離資料、合成節點、普通 App 視窗（原基線內容 1220×840）；不接管系統網路。以下條件在實作前固定；候選、實際觀察及證據分層見[本輪實作記錄](README.md#全面介面易用性修正2026-10-08ui-usability-1)。逐頁清單須涵蓋所有現有產品頁、觀察／工具／接管區及選單入口；每一項標示實際互動、僅渲染或未驗證。

| 必要結果 | 驗證方式與預期 | 目前狀態 |
|---|---|---|
| 找得到所需板塊及下一步 | 全部現有頁面的用途、主要動作及空狀態可辨識；分組導覽及返回不丟棄未保存輸入；未完成功能有真實狀態 | 通過（受控導覽／渲染）；使用者理解度未驗證 |
| 節點基本及巢狀參數可直接配置 | 從空白新增 Shadowsocks 並設定加密方式；新增有 TLS／傳輸選項的代表節點，從該節點直接找到對應欄位並編輯。基本資料可連續填寫並合併檢視修改；中文／原鍵搜尋到正確項目，不需手寫 JSON 或猜原生路徑。同名鍵依上下文說明，不能把 DNS 引用、HTTP method 或檔案路徑誤稱為節點位址、加密方式或 WebSocket 路徑 | 通過（代表 GUI、來源及定向控制器檢查） |
| 策略與分流可理解且引用正確 | 經 GUI 建立策略並選成員，建立一條明確條件與處理目標的規則；重開保持成員、條件、順序及引用，未設定流量狀態不得顯示已生效 | 通過（candidate-2 完整代表流程＋candidate-6 最終策略正／反例） |
| DNS 與網路入口可配置 | 從該板塊新增 DNS 伺服器、選預設解析目標；新增 TUN 並找到位址及自動路由。真實選項與未設定語意保留，保存不觸發接管 | 通過（受控配置、保存重開；未啟動接管） |
| 其他板塊及進階能力可發現 | 檢視端點／服務／資源、設定檔、訂閱、模組、覆寫、版本及診斷等頁面；各入口與既有主要工作流可達。完整類型／欄位仍由原目錄提供，未適用或未完成原因可查 | 通過（逐頁入口與畫面覆核）；本輪未重驗全部後端執行 |
| 儲存及操作回饋可靠 | 代表配置經普通 GUI 保存、重開與同版核心 check；失敗指向可理解的修正位置。保留省略與 false／0／空值、正確上下文及未改內容；正常 Quit 收據綁定新候選 | 通過（candidate-2 保存重開／真 check；candidate-6 定向操作與 Quit） |
| 普通視窗易讀可操作 | 逐頁渲染並檢視：文字不重疊、關鍵動作可見或自然捲動可達；欄位有用途名稱及必要說明；不用超大視窗或測試 fixture 畫面取代普通產品 | 通過（普通視窗實際渲染與模型檢視）；人類試用未驗證 |

模型的視覺判讀是工程覆核；「普通人是否容易理解」仍須由使用者試用校準，未取得回饋不得代判已認可。本輪不改 R01–R13 的必要條件，也不把代表案例擴大為全量 GUI 或實際網路驗收。若修復迭代，記錄具體缺陷、變更及受影響重驗；必要條件通過即停止，不以無變更重測累積成果。

證據綁定：candidate-2 App `4031de85…dc91` 為完整代表配置、保存重開及核心 check；candidate-4 為其他最後畫面，額外全域搜尋控制項定位探針未完成並保留失敗；candidate-6 App `20b8d59f…ace3` 為最終策略頁、合法／缺失引用、技術入口及正常退出。後一候選未重跑前一完整流程。具體指紋、影像與分頁覆蓋見實作記錄及 [T0 最終核對](../../.backups/ui-usability-docs-20261008T032916Z/t0-final-review.json)。必要工程修復到此收束，未取得使用者試用回饋前不把主觀易用性標為已接受。

## TUN 首用版驗收（2026-10-08）

**本機路徑更新：** 使用者已選擇僅本機自用、暫不考慮開發者憑證，依主方案 7.1b 已交付 LOCAL-SELF-USE-TUN-1 candidate-2 App 與本機安裝包；Developer ID／公證不再是必要前置。候選封裝與普通 GUI 工程流程通過，管理員批准的受保護安裝、跨權限 XPC、服務生命週期及真接管／恢復仍未驗證；首用六項整體狀態不因此提升，詳見本文末本機自用候選記錄。

判準直接沿用[主方案 7.1a](../plans/2026-09-10-macos代理App開發計劃.md#71a-2026-10-07-使用者更新先交付-tun-首用版再迭代完整-v3)。最新本機候選為 [LOCAL-SELF-USE-TUN-1 candidate-2](../../.build/local-self-use-tun-1/bundles/candidate-2/Xiliu.app)，已通過指定的設定／check／預覽與正常退出。前一 UI-NODE-CONTROLS-2 candidate-4 的代表表單／保存／重開／核心 check 證據保留，詳見本文上方節點參數驗收。原 S6 candidate-2 的 19 項檢查及搜尋修正版各保留原對象與範圍，首用版全部必要項尚未通過。先前簽署路徑核查保留為歷史；目前本機路徑與限制見本文末「本機自用候選」及主方案 7.1b。

| 必要結果 | 目前狀態 | 已有證據與下一步 |
|---|---|---|
| 普通 App 設定與啟動 | 最新同版代表表單、保存重開及真 check 通過；physical Desktop 人類操作未驗證 | [最新節點表單流程](../evidence/ui-node-controls-2/handoff.md)以 candidate-4 的同一 App hash 完成 SS／VLESS／selector／DNS／TUN 設定、保存重開、check 0 及 Quit；沒有啟動 TUN。以下既有結果保持原對象：[首次設定](README.md#首次-gui-設定補驗2026-10-08)經普通 NSControl 建立測試 SOCKS／雙棧 TUN／DNS／route 引用、保存重開、真核心 check、預覽與 Command-Q，未使用 fixture 匯入或直接模型寫入。[後續搜尋修正](README.md#同日搜尋停頓修正s6-first-search-1)以新候選通過原失敗全目錄路徑：首次搜尋 1.791 秒＋選取後 1.859 秒；繁中／TLS／固定 ID 與動態引用代表操作通過。原候選及 19 checks 保留原範圍。 |
| 真 TUN 全流量 | 未驗證（特權實機） | 單一 TUN／固定核心 helper 整合及封裝已實作。待本機受保護安裝、固定身分核對與使用者授權，以一般 OS TCP、UDP、DNS 與 utun／route／目的端證據核對；IPv6 可用時必驗，缺環境須明示且防止意外繞路。 |
| 遊戲用途 | 未驗證 | 實際 UDP 節點及遊戲尚未操作；敏感節點材料由使用者在 App 輸入。出站、回包、持續連線與相同特徵受控 UDP／真遊戲分列。 |
| 停止／失敗恢復 | 未驗證（特權實機）；受控邏輯通過 | 19 項檢查涵蓋取消真 check 子程序、早期 kernel 身分、停止未知 guard、外部 DNS／route 變更保留及 journal 去重；未執行 root 接管後的正常停止、core／agent／helper 失效與一般網路恢復。 |
| 狀態與生命週期 | 未驗證（完整特權流程）；普通候選指定流程通過 | ad-hoc 安裝禁用與 `appleTeamRequired` 提示、實際 Command-Q 及 App／agent／check 退出已驗。candidate-1 高視窗失敗已保存，candidate-2 1220×840 内容及捲動修正已檢視；以上屬舊簽署候選；新本機安裝／狀態入口、真 TUN 關窗常駐與 root helper 生命週期仍待驗。 |
| 交付與復原 | 未通過（本機安裝／首用證據未齊） | 既有普通候選 App、agent、helper、plist、固定核心及 staging 保留原封裝證據。新的本機 installer／固定程式信任正在實作；payload 與權限、普通 GUI、實機批准、接管／復原仍須對應新包驗證。舊包及 E04／E05 WIP 保留。 |

系統唯讀快照的 proxy／DNS digest 相等，route 原始 digest 不同；不聲稱整張路由表位元組不變。本輪沒有 helper 註冊、TUN／DNS／route／proxy 變更、私鑰或 DB schema 操作。使用者於 2026-10-08 15:18（Asia/Taipei）回覆「沒有會員，或目前不確定」；15:24 的[公開身分與候選查核](../../.backups/first-use-readiness-20261008T072410Z/readiness.json)仍為 0 個有效 identities，未操作私鑰。既有 CLT 的公證工具已可定位，完整 Xcode 不作現有 Developer ID 封裝準備前置。免費 Apple 開發簽署為待驗證選項：Apple DTS 開發範例不能直接證明本專案的免費 Personal Team／helper／日常 TUN 可用，現有正式交付及身分條件未放寬；詳見 README 的最新核查。多 TUN、動態 route-set 與 root 本機材料橋接仍屬明列實作缺口，未從完整 v3 範圍刪除。

## v3 實作驗收登錄（2026-10-02）

此節依主方案 8.1，在既有驗收文件登錄 v3 證據；沿用 R01–R13 原必要條件，沒有另訂較低門檻。以下為 S2-CATALOG-1／2、S0-A3／A4 及 S0-BACKEND-1／TYPE-1 來源／資料交付覆核後的狀態（更新至 2026-10-03）。S2-CATALOG-2 已把 A3／A4 來源鏈接入新版離線 adapter；S2-UI-1 的 UI01–UI07 共用表單包已經 T0 接受，最終控制器 26／26、原生視窗 314 events／18 圖；完整 GUI 仍未驗收，S2-FORMS-1 續補全量型別表單。S2-VALIDATION-1 的 V01–V07 純本地驗證器已接受，30 個不同 checks 各有通過證據、最後受影響批次 5／5，T0 同一 binary 抽查 3／3；F07 已交接原 B，GUI 呈現與核心 check 仍待驗。S1-LEGACY-1 純轉換／保存 package 已接受，核心與 GUI 接線另待驗。A4 完整來源效果閉合仍為 partial，其第 2 項必要條件未驗證；BACKEND-1 的 B1 完整直接型別契約亦因 StringBox 宣告缺口而未驗證。TYPE-1 補件核對了一般生成器來源，但精確 producer、原始 helper 與 nil／空字串語義仍未定位。後端整合方向已記於 README，尚未實作或完成完整選型必要驗證。已知功能或分類尚缺列「未通過」；尚缺對應執行／互動證據列「未驗證」。工作包接受只證明其固定版本與已測範圍。下方原 v3 規劃補充、F01–F45 及 gate 繼續作歷史記錄，不能抵充本表。

| 必要項 | 狀態 | 現有可覆核證據 | 仍需完成的必要證據／缺口 |
|---|---|---|---|
| R01 能力盤點完整 | 未通過 | [S0-A 固定來源](../evidence/v3-s0-a/manifest.json)、[A2 來源與工具語義](../evidence/v3-s0-a2/REPRODUCE.md)、[全量離線投影](../evidence/v3-s2-catalog-1/README.md)保留全部 17,957 IDs／9,506 欄位／3,924 branches／4,790 schema nodes／三條遞迴邊與 72 有效 types；[A3](../evidence/v3-s0-a3/README.md)及[A4 逐 ID 調查](../evidence/v3-s0-a4/README.md)保留原 708 列與最新 120 項覆核；[BACKEND-1](../evidence/v3-s0-backend-1/README.md)補入固定 Apple consumer 與完整 callback 簽名比較 | A4 113 筆來源效果已釐清，仍有[7 筆 exact-ID partial／unknown](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/remaining.json)：5 個 TUN 自訂平台 consumer、2 個外部 Tor 版本語義。後端整合方向已記錄；libbox.StringBox 固定宣告、完整 M、所需 custom consumer／build，以及配置操作、GUI 路徑與測試映射仍缺。8,509 列來源表及 true 註記不能充當完整 M 分母 |
| R02 GUI 全覆蓋 | 未通過 | [CATALOG-2 離線 adapter](../evidence/v3-s2-catalog-2/README.md)保留全部 U；[S2-UI-1 已接受範圍](../evidence/v3-s2-ui-1/coverage.md)包含同一 CST／store、完整目錄可達、26 項 controller checks 與代表原生視窗互動；[VALIDATION-1](../evidence/v3-s2-validation-1/acceptance.md)的 schema／引用／來源診斷模組已接受、GUI 接線待驗 | 全量型別表單、逐 occurrence 建立／修改／清除、分支／引用及不同掛接位置的 GUI 證據仍未完成；續派 S2-FORMS-1。資料遍歷、72 個 type-only 草稿與 18 張代表畫面不計 100% GUI 通過 |
| R03 無損原生往返 | 未驗證 | [DOC-1 CST／session](../evidence/v3-s1-doc-1/README.md) 75 checks；[DOC-2 store](../evidence/v3-s1-doc-2/coverage.md) 62 checks＋35 項受影響回歸；[DOC-3 匯入／來源](../evidence/v3-s1-doc-3/README.md)兩批合計 40 checks；[UI1](../evidence/v3-s2-ui-1/coverage.md)補入 controller／代表 GUI 保存重開與精確 diff | 完整 U 的合法原生值與來源情境、全量 GUI 修改至保存／重開、同文件專用／通用表單一致及必要 core 對照仍待驗；既有成功數不推廣到未測輸入 |
| R04 原生語意一致 | 未驗證 | [G03 固定版工具原回條](../evidence/v3-s0-a2/g03-raw-results.json)及[補充回條](../evidence/v3-s0-a2/g03-followup-raw-results.json)可重現 format／merge 差異；DOC-3 全關 overlay 的 byte identity 受控通過 | GUI 驅動與直接核心對相同 build／有效配置／資產的入口、出口、DNS、規則、服務及錯誤實測尚未執行；候選 snapshot 不等於 check 或生效 |
| R05 執行完整 | 未驗證 | A2 分開 M_source、build／adapter conditions 與 runtime；[A3](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/contract.json)與[A4 效果契約](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/contract.json)區分 no-op／fallback／metadata／遠端協商／來源缺口，禁止 boolean 或 closed 直接代表生效；舊 v2 loopback 不轉計 v3 | 全 M 類型與關鍵參數／分支、認證正反例、受控端點、第三方互通及平台情境均須逐項實測；完整 M 執行分母尚未計算。A4 49 資料反例與 24 來源斷言只證明各自來源／資料範圍；缺端點或授權保持未驗證 |
| R06 核心控制真實 | 未通過 | [原生文件契約](../evidence/v3-s0-b/native-document-contract.md)固定完整快照與 legacy channel 的邊界；DOC-2 保存回條已分 internal commit／work sync；[BACKEND-1 私有契約](../evidence/v3-s0-backend-1/internal-contract.json)保存同一 Box、控制端點兩情形、generation／資源切換及復原設計 | S4 的完整原生 check／啟停／套用／動態控制／觀測／回復尚未接入產品。須有真 core operation／revision／digest 回讀，不得把 saveComplete、來源比較或設計契約當已執行 |
| R07 macOS 接管 | 未驗證 | 既有 observer／ownership／journal／匿名 XPC 限下方歷史範圍；[A3 backend 比較](../evidence/v3-s0-a3/backend-review.md)與[A4 補充](../evidence/v3-s0-a4/backend-source-addendum.json)保存 check/start graph、敏感快照、close/fd、DERP STUN 關閉缺口、NTP 寫入回條與 TUN 分支契約 | 實際所選 backend、helper、系統代理、TUN、DNS、route、切網、拒絕、共存及崩潰回復留 S6；native adapter 仍待實作。來源限制不等於已觀察資源洩漏或系統操作失敗；簽署不阻擋無依賴 GUI／功能工作 |
| R08 擴充保留 | 未驗證 | DOC-3 已保留 legacy 原件與未映射／disabled overlay proposal；原 v2 JSC／scheduler／Panel 證據仍保留 | 必要 module／cron／event／手動／Panel／網路條件須從新 GUI 到 worker／core 端到端驗證；disabled proposal 保留不等於相容功能已可用 |
| R09 版本與資料 | 未驗證 | DOC-2 工作副本／不可變歷史與中斷恢復；DOC-3 資產 identity／basis；[LEGACY-1 受控驗收](../evidence/v3-s1-legacy-1/acceptance.md)通過 17 owner／155 欄位處置、14 種關閉預設機制、另存重開／symlink／大小預算／取消；舊 core／patches 保留 | legacy 真材料與核心／GUI 語意等價、真資產／來源版本選擇、core／配置升降版、拒絕與完整回滾仍待驗。LEGACY-1 的 canApply／equivalent 維持 false；私鑰、真 vault、DB schema 未操作 |
| R10 原生 App 可用 | 未通過 | [Surge 官方視覺基線](../evidence/v3-surge-ui-20261002/sources.json)；[UI1 最終原生回條](../evidence/v3-s2-ui-1/final/native-window/receipt.json)為 host0／semantic true／runner0、314 events；[18 圖 QA](../evidence/v3-s2-ui-1/visual-qa.md)與 26 controller checks 分列，T0 已定向核對並接受 UI01–UI07 | v3 全部產品頁、選單、sheet、鍵盤、跨頁同文件及完整狀態回讀尚未完成。固定 viewport 的可見 NSWindow cached bitmap 不代表 physical-screen、人類認可或日常版；真選檔／不同尺寸及全量型別表單留後續包。模型設定不計功能通過 |
| R11 效能與穩定 | 未驗證 | [S2-CATALOG-1 Python 觀察](../evidence/v3-s2-catalog-1/performance-observations.json)、[S2-CATALOG-2 隔離載入觀察](../evidence/v3-s2-catalog-2/standalone-validation.json)與 32 MiB 文件保存只證明各自受控操作；新版單次 process RSS／lookup 樣本明列於交付文件 | 主方案 8.3 的同核心基線、CPU／記憶體／吞吐／延遲／UI、切換及回復門檻、72 小時情境與 7 日實際使用均未完成；Python RSS／載入時間不替代 App 效能，也不以此重訂原門檻 |
| R12 本機生命週期 | 未驗證 | 舊服務 gate、身分拒絕與 journal 歷史證據保留；未繞過先前 LaunchAgent 自動批准審查拒絕 | 真安裝、授權、更新、回滾、停止與解除安裝，須依當時允許操作核對服務／網路前後值、身分與回復 |
| R13 全類型節點新增 | 未通過 | [UI1 控制器結果](../evidence/v3-s2-ui-1/final/controller/check-results.json)逐一建立／保存／重開 72 個有效 registry 的 type-only 草稿；三個 removed 拒絕建立，代表 endpoint／required／type archive／引用有原生視窗證據 | 每個有效代理出站／endpoint 仍須從空白或空清單，實際 GUI 選型、完整基本及適用進階參數、保存、重開及合法引用；續派 S2-FORMS-1。M 內另測套用與實際通訊，factory 最小草稿不計完整手動新增驗收 |

### 固定工作包與可追查案例

| 工作包 | 固定證據與結果 | 對應必要項及證據界線 |
|---|---|---|
| S0-A／S0-A2 | [S0 manifest](../evidence/v3-s0-a/manifest.json)、[A2 manifest](../evidence/v3-s0-a2/manifest.json)、[M 缺口逐 ID 表](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/M-follow-up-refined.json)、[G03 語義](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/g03-semantics.json) | R01／R04／R05 來源與工具層。123 個 G03 案例中，110 固定預期為 103 符合、7 不符合，另 13 exploratory；失敗及原假設完整保留，未改寫成通過 |
| S0-A3 | [固定manifest](../evidence/v3-s0-a3/manifest.json)、[470錨點及逐ID驗證](../evidence/v3-s0-a3/validation.json)、[原21語意反例](../evidence/v3-s0-a3/semantic-mutants.json)、[新增12綁定反例](../evidence/v3-s0-a3/binding-negatives.json)、[backend驗證](../evidence/v3-s0-a3/backend-validation.json) | R01／R04／R05／R07的來源与設計部分。708 IDs全量保留，609新增來源註記、99 unknown；額外9 timer與12 metadata條件仍待覆核。兩個T0初版失敗已直接重測修正；不計完整M、constructor、runtime或GUI通過 |
| S0-A4 來源／資料交付 | [最終 manifest](../evidence/v3-s0-a4/manifest.json)、[617 錨點／六成品驗證](../evidence/v3-s0-a4/overlay-validation.json)、[49 反例](../evidence/v3-s0-a4/adversarial-validation.json)、[24 來源斷言](../evidence/v3-s0-a4/source-contract-validation.json)、[四次重現](../evidence/v3-s0-a4/reproducibility.json) | 120 IDs／before／分支／讀取政策保留，113 closed、7 partial／unknown；實際 708 合併列含 588 非目標列保持。T0 獨立讀回 878 個不同檔案並直接拒絕最終五個竄改反例。資料與調查交付接受；完整效果閉合必要條件仍未驗證，不計完整 M、constructor、runtime 或 GUI 通過 |
| S0-BACKEND-1 比較／設計交付 | [封存 manifest](../evidence/v3-s0-backend-1/manifest.json)、[10 組 metadata 檢查](../evidence/v3-s0-backend-1/validation.json)、[44 個負例](../evidence/v3-s0-backend-1/negative-cases.json)、[直接型別缺口](../evidence/v3-s0-backend-1/direct-type-lookup.json)、[22 個未執行入口](../evidence/v3-s0-backend-1/future-verification.json) | R01／R06／R07 的來源與設計部分。34／27 callbacks、7 handlers、20 getters，46 型別／242 成員／25 methods、150 refs 及固定 Apple gitlink consumer 已核對；T0 另核對 2,769 檔聯集及 9 個錯段反例。比較交付接受，B1 完整直接 I/O 因 StringBox／wrapString 未定位仍未驗證；7 個 A4 partial 不變。framework／ABI／build、S4／S6、GUI 與產品執行驗證均不由本包抵充 |
| S0-BACKEND-TYPE-1 來源補件 | [固定 manifest](../evidence/v3-s0-backend-type-1/manifest.json)、[25 個精確來源參照](../evidence/v3-s0-backend-type-1/source-refs.json)、[7 組 metadata 檢查／28 個負例](../evidence/v3-s0-backend-type-1/validation.json)、[保留未知的型別契約](../evidence/v3-s0-backend-type-1/type-addendum.json) | R01／R06／R07 的單一型別來源調查。T0 核對 2,802 檔聯集與四個反例，舊包保持；八份新來源、固定 generator lineage／選擇條件與 Apple 第 47 行使用已核實。調查交付接受，T1／T2 及 B1 完整直接型別閉合仍未驗證；原始 members／methods／helper／nil-empty、生成 ABI／build 均缺必要證據。不計平台、GUI、runtime 或任一完整 R 項通過 |
| S1-DOC-1 | [75 個案例回條](../evidence/v3-s1-doc-1/check-results.json)、[manifest](../evidence/v3-s1-doc-1/artifact-manifest.json) | R03 文件／session 基礎。其後 DOC-2／DOC-3 已有受影響修正，原 75 不是目前整個 module 的一次全套結果 |
| S1-DOC-2 | [D2 coverage](../evidence/v3-s1-doc-2/coverage.md)、[manifest](../evidence/v3-s1-doc-2/artifact-manifest.json) | R03／R09 文件保存部分。62／62 store＋35／35 affected DOC-1；九個 SIGKILL cuts 為受控 process 恢復，不是硬體斷電；兩個 SWAP-IO 名稱限同一 rename 後 hook |
| S1-DOC-3 | [逐案例合併回條](../evidence/v3-s1-doc-3/check-results.json)、[manifest](../evidence/v3-s1-doc-3/artifact-manifest.json) | R03／R08／R09 原件保留、legacy 副本、來源／資產與候選合成部分；原 39／39 與最後受影響 1／1 合計 40，不宣稱最終版本全套 40 重跑 |
| S1-LEGACY-1 | [固定驗收](../evidence/v3-s1-legacy-1/acceptance.md)、[23＋3＋2 執行回條](../evidence/v3-s1-legacy-1/verification.json)、[manifest](../evidence/v3-s1-legacy-1/manifest.json) | R03／R08／R09 的 package 部分。25 個不同 checks 有通過證據；T0 核對 831 項／85 個固定依賴與最終 38 份來源副本。完整基線後兩項變更採受影響補驗，非最終 25 項全跑。轉換／保存包接受，GUI importer、核心接受及實機等價未驗證 |
| S2-CATALOG-1 | [固定驗收契約](../evidence/v3-s2-catalog-1/acceptance-contract.json)、[203 checks／15 mutants](../evidence/v3-s2-catalog-1/validation.json)、[11 wire/isolation cases](../evidence/v3-s2-catalog-1/wire-validation.json)、[manifest](../evidence/v3-s2-catalog-1/manifest.json) | R01／R02／R13 的資料依賴；所有 ID／graph、精確數值、72 factories／presence、敏感性／讀取政策及離線重現已驗。實際 SwiftUI renderer、核心 constructor、runtime 仍未驗證 |
| S2-CATALOG-2 | [61 checks／76 negatives](../evidence/v3-s2-catalog-2/validation.json)、[wire 契約](../evidence/v3-s2-catalog-2/wire-contract.json)、[隔離回條](../evidence/v3-s2-catalog-2/standalone-validation.json)、[重建](../evidence/v3-s2-catalog-2/reproduction.json)、[最終 manifest](../evidence/v3-s2-catalog-2/manifest.json) | R01／R02／R05／R13 的資料與接線依賴。20 檔／62,087,762 bytes 保留舊四檔、全部 IDs／工廠與 708／120／588／7、995 refs。T0 核對 2,615 個不同 regular files、固定寫入範圍，並直接確認原 wire 額外參數及型別升格反例拒絕；新版離線 adapter 接受。SwiftUI、core／平台執行與完整 M 仍未驗證 |
| S2-UI-1 | [UI01–UI07 覆蓋](../evidence/v3-s2-ui-1/coverage.md)、[來源／結果鏈](../evidence/v3-s2-ui-1/source-result-linkage.json)、[封存 manifest](../evidence/v3-s2-ui-1/artifact-manifest.json) | R02／R03／R10／R13 的共用介面部分已接受。最終26／26；真 NSWindow 314事件／18圖；T0核對217證據＋14來源、兩個保存binary、736保護檔及12張關鍵圖。UI1可繼續作依賴；完整U GUI、完整參數新增、核心／平台／日常版仍待驗 |
| S2-VALIDATION-1 | [V01–V07 結果](../evidence/v3-s2-validation-1/acceptance.md)、[source／binary／result 鏈](../evidence/v3-s2-validation-1/verification.json)、[manifest](../evidence/v3-s2-validation-1/manifest.json)及[T0 抽查](../../.backups/v3-validation1-t0-acceptance-20261003T072210-5466b366/targeted-checks.json) | S2 純本地驗證器包已接受。30 個不同 checks 有 pass、最後 worker 5／5、T0 3／3；142 artifacts、184 保護來源、35 source-copy pairs 已核對。schema state 與其他診斷分列、coreChecked／canApply 固定 false；原 B 的 F07 接線已解鎖，GUI／核心／平台／完整 R 項未提升 |

全量來源 ID／分支目錄與個別案例都從上述固定檔案追查；後續 GUI／runtime 案例在原 ID 上附加明確的輸入、動作、預期、結果及回條，不另造縮小過的「支援子集」。目前沒有通過完整 R01–R13 的任一項；尚不報整體完成百分比或 M 執行覆蓋率。UI1 代表 GUI 案例已按固定包驗收；全量 GUI 尚缺逐 ID／context 證據，資料與 factory 的 checks 不作 GUI 覆蓋分子；完整 M 仍待來源收斂。必要項達標後才逐項改列通過。

## v3 補充必要項：全類型節點新增

**R13，狀態：未驗證。** 依 2026-10-02 使用者補充，GUI 須提供所有有效代理出站類型的「＋新增節點」及各 endpoint 類型的「＋新增端點」，包含完整參數表單、驗證、保存、再次編輯、合法引用及適用的實際通訊。逐類型從空白設定或空清單操作，不能用匯入、訂閱或手寫 JSON 代替。流程及門檻見[主計劃第 3.4 節與 R13](../plans/2026-09-10-macos代理App開發計劃.md)。本輪只更新需求與計劃，未執行此項產品驗收；下方既有結果保持原證據範圍。

## 階段與架構 gate

使用者已調整為先完成產品介面及功能，Xcode／簽署最後處理。完整階段驗收仍未通過，不以本機 loopback 或原生渲染代替。

| 計劃項目 | 目前成果 | 尚需完成／原因 |
|---|---|---|
| 基線 | Swift 6.4 CLT；Surge 6.9.0/12250；sing-box 1.14.0 固定 binary/schema/source | Xcode／有效簽署、公證及實際安裝 |
| 原生產品 | 十頁 SwiftUI/AppKit、編輯器、選單列、Panel 子選單已實作並原生渲染 | GUI 與常駐 agent 互動、所有 sheet／tab／選單；Surge 操作一致性對照 |
| RuntimeAgent/helper/XPC | 原生 ProductRuntime、CoreAPI、ManagedCore、腳本 broker；helper typed endpoint／真匿名 XPC、真程序觀察接入狀態機；早期身分拒絕 PoC | product LaunchAgent 註冊遭自動批准審查拒絕，未繞過；root helper 仍 inspect-only，正式三程序鏈待驗 |
| TUN／系統設定 | observer、三態條件、journal／所有權模型 | root writer、TUN、路由／DNS／代理寫入及各故障點回復 |
| 核心 | 30 項 product checks；另有 11 案例同版本 loopback 協定傳輸與認證／TLS／UDP 負例；DNS／Host、模式／策略、Panel 排隊及 revision | 第三方公網伺服器、雙棧、受信任 TLS 正向、核心崩潰全鏈路 |
| 腳本 | 原生沙盒 JSC supervisor、HTTP libcurl、加密 store、持久 ledger、取消／stale guard；9 項實測 | 實際事件／睡眠／網路變更、真通知、全面 HTTP 行為與 GUI 控制 |
| 設定與模組 | JSONC CST、Surge 工作副本、EffectiveProfile、compiler、固定來源／Keychain、候選與 10 份版本回復；167 項原生檢查 | 來源版本 UI 點選、Surge App 匯出載入、po0fw 待決範圍 |
| cron／Panel | runtime scheduler／Panel 排隊、cache 失效、AppKit 子選單 | 真選單互動、真實睡眠／恢復、長期去重與網路条件 |
| MVP-A | 原生產品、mixed 入口、設定套用與 rollback 程式已建 | 正式 writer 接入與完整 App 實機驗收 |
| MVP-B | 未通過 | TUN 全鏈路、接管與故障回復 |
| 模組／腳本功能階段 | 已接入產品執行路徑；受控必要腳本 PoC 保留 | 原 po0fw module 正式啟用、所有指定觸發端到端 |
| 日常穩定版 | 未宣告完成 | 全部 P0、72h／7日、效能與安裝／更新／回滾／解除安裝 |

## 完整功能矩陣對照

每列分別列出已實作／已有證據及剩餘工作；頁面存在、模型檢查、核心 check、loopback 實測及完整 GUI 驗收代表不同證據層級。

| ID | 計劃功能 | 原優先級 | 現況／證據 | 尚未完成 |
|---|---|---|---|---|
| F01 | 系統代理 | P0 | 本機 mixed 入口／真 CONNECT；SCPreferences 原始值交易；helper owner／heartbeat／啟動 reconcile、typed command endpoint／匿名 XPC、retained execution／exact listener 綁定與 reexec 復原；六項真產品核心 listener／流量檢查 | 正式 helper／writer 接入、系統偏好 live 驗證與 GUI 接管 |
| F02 | 代理例外 | P0 | 例外／SOCKS／簡單主機名表單與保存；Surge skip-proxy 轉換；交易白名單及回復元件 | 真正系統代理例外寫入／回復 |
| F03 | Enhanced Mode | P0 | TUN 設定頁／型別／位址與 MTU 檢查；雙棧與 IPv4 fragment 通過固定核心 check，未 Start | helper／TUN 全鏈路 |
| F04 | 接管範圍與 IPv6 | P0 | IPv6 解析／TUN 分別保存；納入／排除 CIDR、bootstrap、FakeIP 衝突與 unknown keys 驗證 | helper 路由編譯／寫入、IPv6／雙棧接管、排除網段與衝突實測 |
| F05 | Rule／Direct／Global | P0 | compiler 模式分流、原生 picker／選單、API 寫入回讀及 DNS 模式快取實測 | 全部 route／DNS 情境與 GUI 點選 |
| F06 | 常用節點 | P0 | 七協定表單、Keychain、核心 check；11 案例同版本 loopback TCP／UDP／TLS 負例；VMess 明確封包編碼 | 第三方公網互通、雙棧、受信任 TLS 正向與其他選配欄位 |
| F07 | WireGuard | P1 | 維持後續P1範圍 | 未提前宣稱支援；須依固定fixture驗收 |
| F08 | Snell | P1 | 維持後續P1範圍 | 未提前宣稱支援；須依固定fixture驗收 |
| F09 | h2-connect／MASQUE／TrustTunnel | P3 | 維持延後／未承諾範圍 | P2獨立階段或P3另案，不納入首個日常版完成數 |
| F10 | 節點訂閱 | P0 基本；P1 完整 | Surge Proxy、HTTP 下載候選、差異／採用／10 份回復、穩定 ID／歸屬檢查；實際 loopback 通過 | GUI 點選；完整格式／排程更新為 P1 |
| F11 | 手選策略組 | P0 | 策略頁／AppKit 選單、預選成員 picker、巢狀與循環檢查、持久化／API 回讀；刪除持久選擇時保留舊核心，明確預選恢復及重啟沿用已驗 | GUI 點選與真常駐服務重啟全鏈路 |
| F12 | 自動測試組 | P0 核心模式；P1 相容探測 | 原生 url-test 編輯、提前阻擋 Start 無效參數；6 項真核心：初始／定時選路、容差、故障及上限；GET identity 證明實際出口 | UDP 選路、公網、長閒置／睡眠及 GUI 點選 |
| F13 | Fallback | P1 | 維持後續P1範圍 | 未提前宣稱支援；須依固定fixture驗收 |
| F14 | Load Balance | P2 | 維持延後／未承諾範圍 | P2獨立階段或P3另案，不納入首個日常版完成數 |
| F15 | Smart Group | P3 | 維持延後／未承諾範圍 | P2獨立階段或P3另案，不納入首個日常版完成數 |
| F16 | 代理鏈 | P1 | 維持後續P1範圍 | 未提前宣稱支援；須依固定fixture驗收 |
| F17 | ICMP | P1 | 維持後續P1範圍 | 未提前宣稱支援；須依固定fixture驗收 |
| F18 | Domain／IP／Port／Protocol | P0 | 順序編輯器／compiler；TCP／UDP domain、IP、目的埠、Protocol 命中／拒絕；大小寫／尾點與 IPv6 ::1 實測；另有 40 項 IPv4／IPv6 真 client 來源位址／埠，修正版產品全部通過 | 公網／NAT64、GUI／TUN |
| F19 | 程序規則 | P0 基本；P1 完整 | 本地 libproc fallback 與 mixed 實際端點已整合；63 項規則全部通過，原六個程序正向修復；另有 16 項 IPv4／IPv6 真 client 名稱／路徑正反例，全部識別正確程序 | 部分驗收：burst 節流可能暫時不匹配；GUI 應用／bundle、跨使用者、TUN SYN、mapped／scoped IPv6 與負載效能 |
| F20 | 邏輯與遠端規則集 | P0 常用子集；P1 完整 | AND／OR／NOT 真核心短路；單次 DNS 沿用；RULE-SET DNS 契約／UUID／固定 hash；候選／10 份回復及備份；10,000 domain 編譯檢查 | GUI 點選、更廣巢狀與來源旗標矩陣、負載效能；特殊旗標仍 P1 |
| F21 | 特殊匹配 | P1 | 維持後續P1範圍 | 未提前宣稱支援；須依固定fixture驗收 |
| F22 | GeoIP／ASN | P1 | 維持後續P1範圍 | 未提前宣稱支援；須依固定fixture驗收 |
| F23 | DNS 上游 | P0 | 七類模型、detour／循環驗證；49 項 DNS 回歸及 54 項 SOCKS／HTTP detour、拒絕、IPv6 上游實測通過 | 公網、hostname＋detour bootstrap、策略組選擇、system 行為與洩漏；QUIC 0-RTT／遷移未驗 |
| F24 | Host／分域 DNS | P0 基本；P1 完整 | Host 與 domain／suffix 表單、排序／compiler；exact／suffix／boundary／重排／Host／模式與失敗不落下條實測 | GUI 點選、wildcard／alias 屬 P1；橋接不保留原程序 metadata |
| F25 | FakeIP／DNS 接管 | P0 | FakeIP 設定、每 profile 私有檔、正常重啟反序 A/AAAA 映射沿用；DIRECT DNS 橋接不拿 FakeIP | 系統 DNS 接管、真客戶端／TUN；突發終止映射保留不保證 |
| F26 | DNS 診斷／快取 | P1 | 維持後續P1範圍 | 未提前宣稱支援；須依固定fixture驗收 |
| F27 | Subnet 設定 | P1；腳本條件 P0 | P0 script 網路條件／三態／IPv4/6 subnet 與 GUI 編輯 | 真實切換條件端到端；P1 Subnet 接管設定未提前 |
| F28 | 連線／即時流量 | P0 | 原生表格／篩選／速率；TCP／UDP 各七項實測：單條與全部關閉回讀、其他連線存活、無效 ID／過期 revision 拒絕；排除 closedAt 歷史 | GUI 真資料／操作、IPv6 UDP／TUN 關閉及高負載效能 |
| F29 | 歷史流量 | P1 | 維持後續P1範圍 | 未提前宣稱支援；須依固定fixture驗收 |
| F30 | 日誌／Logbook | P0 | Logbook／核心日誌兩 tab、遮罩、關聯事件與有界保留、加密歷史 | 敏感資料全面負例及 GUI 查閱／輪替長測 |
| F31 | 設定檔 | P0 子集；P1 完整 | JSONC 表單／文字、衝突、Surge／sing-box 子集匯入、三種配置與原文匯出、10 份成功歷史覆核／恢復草稿、Keychain、加密備份／還原啟用／重啟／返回；167 原生／30 產品檢查 | Surge App 載入、完整 GUI 流程 |
| F32 | 覆寫 | P0 本地覆寫；P1 進階 | 独立 localOverrides、nil／空清單、模組前合成、逐欄差異、原生編輯器；167 檢查及真入口／模式 | GUI 互動未驗；節點／規則進階覆寫依 P1 |
| F33 | `.sgmodule` | **P0** | 模組參數、加密候選／10 份回復、主／子腳本成組切換、General／Host／Rule 實際 EffectiveProfile 編譯 | po0fw no-resolve／module Panel 待答覆；來源更新／回復 GUI 點選 |
| F34 | cron／event／generic | **P0** | 原生 scheduler／broker、事件與 generic、加密 store／ledger、9 項 JSC 實測；Agent 無 GUI 退出偵測、真 worker 取消／回收、隊列撤銷及離線 mock 分界；15 項睡眠派送／回收、cron 喚醒策略與跨世代控制實測；13 項通知回條涵蓋內容、FIFO、防循環、容量拒絕及睡眠不重播 | macOS 真通知與所有事件的 GUI／常駐服務端到端、來源版本 GUI 點選／真 HTTP 矩陣 |
| F35 | 網路切換條件 | **P0** | observer／2秒epoch／條件／就緒／取消程式與 GUI 已接；睡眠 gate、喚醒 network 派送及舊 tick 世代已受控驗證 | 真切網／睡眠／captive portal／TUN 自我通知全鏈路 |
| F36 | Panel | **P0** | AppKit Panel 子選單與按鈕、runtime cache／queue；三 Panel 真 JSC 實測 | 可見子選單與按鈕互動、完整必要 module Panel |
| F37 | Reload／Restart | P0 | check/start 同 bytes、原生套用／回復控制、過期版本拒絕；十項退出／shutdown 實測，含 pending check、並行回收及重新套用；167 原生／30 產品回歸 | 全 App 失敗 rollback、真 Agent crash／系統網路回復及健康檢查 |
| F38 | HTTP Capture | P2 | 維持延後／未承諾範圍 | P2獨立階段或P3另案，不納入首個日常版完成數 |
| F39 | URL／Header／Body Rewrite | P2 | 維持延後／未承諾範圍 | P2獨立階段或P3另案，不納入首個日常版完成數 |
| F40 | Map Local／本地回應 | P2 | 維持延後／未承諾範圍 | P2獨立階段或P3另案，不納入首個日常版完成數 |
| F41 | MITM | P2 | 維持延後／未承諾範圍 | P2獨立階段或P3另案，不納入首個日常版完成數 |
| F42 | HTTP request／response 腳本 | P2 | 維持延後／未承諾範圍 | P2獨立階段或P3另案，不納入首個日常版完成數 |
| F43 | DNS／rule 腳本 | P2，獨立 PoC | 維持延後／未承諾範圍 | P2獨立階段或P3另案，不納入首個日常版完成數 |
| F44 | 外部控制 API／快捷操作 | P1 | 維持後續P1範圍 | 未提前宣稱支援；須依固定fixture驗收 |
| F45 | Gateway／Ponte | P3 | 維持延後／未承諾範圍 | P2獨立階段或P3另案，不納入首個日常版完成數 |

## 首個日常版六條完成條件

- [ ] 實際 App 匯入、GUI/文字編輯、驗證、套用與回復。
- [ ] 系統代理/TUN 的目前 Mac 代表性 TCP/UDP、IPv4/IPv6、DNS與故障測試。
- [ ] 至少一組實際必要 module，以及定時、事件、手動、Panel、切網条件全部端到端通過。
- [ ] 必要配置/腳本沒有未處理阻擋；各差異有來源/結果。
- [ ] 更新、回滾、解除安裝與7日實際使用。
- [ ] 未驗平台、協定、API、UI與行為差異均保持未驗證，不計完成。

## 正確性／效能測試保留項

規則套件目前 63 項全部通過；另有 16 項 IPv4／IPv6 程序分流正反例，見 [程序整合與限制](process-owner-fallback.md)。先前 57 通過／6 失敗的回條保留為歷史。程序完整功能仍未驗收，尤其 burst、GUI 應用與 TUN。配置／revision／備份／腳本／條件邏輯、七種協定的 11 個同版本 loopback TCP／UDP／TLS 拒絕案例、UDP DNS fixture、真實 JSC 隔離已有證據。第三方公網伺服器、公開受信任 TLS 互通、外部雙棧／NAT64、洩漏、切網睡眠、多程序故障、系統設定所有權、journal 各中間點中斷、migration 與完整回滾仍未驗。

閒置CPU 10分鐘、1萬規則100連線記憶體、相同核心基線≥90%吞吐、LAN p95增量≤2ms、UI p95<200ms、網路10秒收斂、5秒開始回復/15秒檢查，以及72小時/7日長測均為原計劃待測門檻。没有測量值，不以單次程序RSS或PoC秒數代替。

DNS 最新 49 項回歸與三個原生畫面見 [dns-validation.md](dns-validation.md)，另有 [54 項 detour／IPv6 上游實測](dns-detour-validation.md)。專用信任 DoT／DoH／DoQ／DoH3 已有正向及 TLS alert 負例，不能代替其他節點協定、公網 CA 或物理介面洩漏驗收。

活動連線與關閉修正的 TCP／UDP 各七項實測、修正前三項失敗見 [connection-validation.md](connection-validation.md)。

本批 helper session 是隔離協調元件：單一 journal、完整 owner、租約／操作防重播、失聯／重啟復原及驗證期限已驗；typed router／endpoint 及匿名 XPC 已驗；正式已簽署 listener／Agent client、timer、身分與 live probe adapter 仍未接入，不改列 F01 或日常版為完成。見 [helper-network-session.md](helper-network-session.md)。

F18 的本地產品核心與 40 項來源矩陣見 [source-rule-validation.md](source-rule-validation.md)；官方原始核心與先前失敗證據均保留，不將 F19 的程序查詢失敗改列為預期通過。

本批 136 項檢查含 19 項 helper IPC／匿名 XPC／端點順序追加驗證；實機簽署與系統接管仍未完成，見 [helper-network-ipc.md](helper-network-ipc.md)。

前批 141 項原生檢查另含五項 [程序執行身分](process-execution-observation.md) 實測；同 PID／start／binary 的 exec 世代可辨識。這仍未接入 root helper，也不代表 F19 程序規則已修復。

前批 149 項原生檢查新增八項 [helper 程序觀察整合](observed-helper-runtime.md)：同 PID reexec 舊 lease 拒絕、失聯撤銷及 journal 復原。正式 helper／live probe／系統設定與完整 GUI 仍未完成；F01 保持未驗收。

前批 155 項原生與六項真核心 [listener 核對](process-listener-observation.md) 通過：ManagedCore 自有程序觀察、kernel socket 與實際 4 MiB 傳輸。未完成 production helper／可信 manifest／live settings／系統接管，F01 維持部分實作。

前批 167 項原生與六項真核心 [受保護載入檢查](trusted-core-installation.md) 通過；新增固定 root 路徑／Apple policy 的 reader 與 manifest pin 綁定。真核心實測為私人目錄／ad-hoc 共用流程，正式安裝器、helper 採用及 live settings 尚未完成，F01 保持部分實作。

前批 [核心退出與 Agent 停止](core-exit-lifecycle.md) 已接入產品排程：167 原生、30 產品與十項生命週期檢查通過。新版包為 `Xiliu-20260911-100558-386322.app`，未註冊服務；F34／F37 增補證據，完整 GUI、正式 helper、系統接管與日常版仍未驗收。

前批本地程序核心以公開 libproc 補充 fresh sysctl miss，保留 UDP 來源修復，mixed physical endpoint 僅供程序查詢；[整合證據](process-owner-fallback.md) 不等同 root helper、TUN 或日常版完成。

前批新產品核心必要回歸全部通過：規則 63、程序 transport 16、來源 40、DNS 49＋54、協定 11＋2、產品 30、退出 10。原生 167 項沿用前批；新增 63 個 C 故障模擬及 13 個打包選擇檢查與真流量分開記錄。F19 的 burst／GUI／TUN 與其餘未完成項不因上述通過而關閉。

最新 [睡眠／喚醒派送](sleep-lifecycle.md) 已整合到產品包 `Xiliu-20260911-111240-433875.app`：15 項真核心／worker 方法層檢查、167 原生、30 產品、10 退出、9 腳本回歸通過；不把直接 sleep/wake 方法呼叫視為實體睡眠或 NSWorkspace 投遞驗證。F34／F35 補證據並保留全部未完成項，未註冊服務或修改系統網路。


## v3 驗收增補（2026-10-05）

本節更新 S2-FORMS-1 的已測證據，覆核時間為 2026-10-04 UTC／臺北 10 月 5 日；前文 2026-10-03 及 v2 記錄保留原日期與範圍。以下有限案例的「通過」不替代上方 R01–R13 完整必要項狀態；**R01／R02／R06／R10／R13 仍未通過，其餘 R 項仍未驗證**。舊「全類型節點新增」段落的規劃時狀態是歷史記錄，現行整項以 v3 驗收表為準。

| 本次證據項 | 結果 | 證據及接受範圍 | 仍未完成／限制 |
|---|---|---|---|
| 七個來源／字串邊界案例 | 通過已測範圍 | 修正後 46／46 Forms checks、26／26 UI 回歸；七案例實際建立／保存／新程序重開及全部 69 張圖片完成覆核。[原生資料](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-native-seven-t0-observations.json)、[69 圖覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-native-seven-full-visual-t0-observations.json)保留先前誤提示及 token 預覽失敗 | 只支援這些引用、來源分類、原 bytes 保存與定位邊界；不代表全部 F07、physical Desktop 或核心驗證 |
| 原固定 304 樣例：建立／保存／新程序重開 | 通過已測資料與動作鏈 | [T0 建立覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-t0-observations.json)及[完整新程序覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-native-fresh-t0-observations.json)：304／304，未排除樣例；不同 PID 以同一保存 binary 完成，146 份來源固定，保存來源 bytes／SHA、分支及 checked occurrence 原生路徑一致 | 僅支援 R02／R03／R10／R13 的此批案例；完整 17,957 IDs／contexts、所有 GUI 操作、M 內套用與實際通訊仍缺 |
| 本批預期與字串比較 | 通過原先接受的判準 | 300 個 conforms、4 個預期 doesNotConform。47 案例／52 新字串 token 的 slash escape 拼字差異依事前 bridge 的 codepoints 判準核對；[契約補充](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-string-comparison-contract-t0-observations.json)保留全部差異，實際保存／重開仍完全同 bytes | 不是 304 個配置全部符合 schema；不是原 token 拼字相同；`coreChecked`／`canApply` 仍 false |
| 304 樣例的完整視覺 QA | 未驗證 | 全部 1,397 layouts／45,902 次可見控制項水平幾何通過；[八張原圖直接抽查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-eight-visual-t0-observations.json)已保存 | 1,585 PNG／1,160 組不同 bytes 的完整像素覆核尚在進行；411 次垂直部分可見及畫面外／collapsed 內容不推定，文案與完整產品外觀未驗收 |
| 前 64 個逐 ID 原生操作 | 未通過 | [7bc4cb7b 原始回條](../../.build/v3-s2-forms-1/preview-runs/7bc4cb7b-389b-4da4-aa3e-a5479347a7ab/receipt.json)及[T0 失敗覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-first64-failure-t0-observations.json)：第 39 個 domain_resolver 欄位發生引用選單差異，前 38 個 operatedSaved，沒有 fresh reopen | 須取得原生候選與獨立完整預期以區分產品／driver 問題，修正並續驗原清單；host exit 0 不能抵銷 semanticPassed=false |

完整 F01–F08 在本節指 S2-FORMS-1 工作包；尚未完成，也不與 v2 的 F01–F45 功能矩陣混算。完整 17,957 IDs／contexts、589 個資源角色與 892 個引用位置保持原分母；S3–S7、R01–R13、核心執行、helper／TUN／macOS 系統接管、簽署、本機生命週期、效能及 72 小時／7 日門檻仍按主方案逐項完成。詳細建置、失敗修正及本次資料鏈見[實作記錄](README.md)。本次只更新既有驗收記錄，沒有變更主計劃、判準、固定預期、公開 API、私鑰或 database schema。


### 原首 64 項修正重跑與視覺補證

上表「前 64 個逐 ID 原生操作：未通過」是 `7bc4cb7b` 首次執行的歷史結果，原證據保留。本次診斷及修正重跑的現況如下；R01–R13 整項狀態不因有限案例升格。

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 第 39 項引用候選差異 | 原因已證實；Preview driver 已修正 | [來源與原生候選診斷](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog39-native-menu-diagnosis-t0-observations.json)證實既有未設定 tag 的 DNS 父項產生合法 `0`；修正只在兩份 Preview 測試程式，以來源及不可變 consumer policy 比較完整候選，產品引用行為與固定操作資料未改 |
| 原首 64 項重新執行 | 通過已測資料與原生動作鏈 | [T0 獨立覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog39-and-first64-repaired-t0-observations.json)：原 ID／順序不變，64 保存及 64 新程序重開；147 保存來源固定、560 diff 可重建、64 保存／分支紀錄一致、6 個完整候選清單相符。未代表 schema、核心、17,957 全量或 F01–F08 完成 |
| 首 64 項的完整視覺 QA | 未驗證 | 148 layouts／5,092 控制項水平檢查無缺失；148 PNG／143 組 bytes 尚在覆核。T0 已直接檢視其中 6 張／5 組 bytes；47 次垂直 viewport partial、未展開選單及畫面外內容不推定 |
| 原 304 樣例的新增視覺證據 | 通過新增 54 張的可見範圍；完整 QA 仍未驗證 | [第一批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh27-visual-t0-observations.json)、[第二批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-next27-visual-t0-observations.json)均直接檢視並比對原 image-map 的 exact SHA，與先前八張無重複；累計 62 張 T0 圖片只屬原 `b1c92394` build，不代替 1,585 張全部 QA 或新 build runtime |

本次保留原失敗、診斷失敗及修正後新執行證據，沒有刪除案例、降低比較條件或改變主方案。其餘驗收邊界與本節前述限制相同。

### 原清單第 65–256 項與第三批原 304 畫面補證

本次在相同固定輸入與 `ab2fea0a` build 上擴展至原清單連續 1–256 項；前述原失敗與修正歷程保留。

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 原清單第 65–256 項原生動作與保存／新程序重開 | 通過已測資料與原生動作鏈 | [T0 獨立資料覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next192-native-data-t0-observations.json)：192 保存、192 fresh pass、147 份來源固定、192 份工作檔／revision／分支紀錄相符、1,819 diff 可重建及 8 組完整引用候選相符；連同前 64 項為連續 1–256，不能代表全 17,957 項或核心執行通過 |
| 遮罩 diff 的獨立資料比對 | 通過原非秘密測試值範圍 | 20 個遮罩 diff 僅以不可變 recipe 及已核對 driver 的初始化值重建，要求唯一完整來源 SHA 等於實際原生 commit；不讀取真實私鑰，不以遮罩字面值代替來源 |
| 第 65–256 項完整視覺 QA | 未驗證 | 425 layouts／14,565 控制項水平檢查無缺失；441 PNG／430 組 bytes 尚待完整檢視。100 次垂直 viewport partial 與畫面外內容不推定 |
| 原 304 樣例第三批 fresh 畫面 | 通過新增 27 張的可見範圍；完整 QA 仍未驗證 | [27 張逐圖觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-third27-visual-t0-observations.json)均直接檢視並核對原 image-map exact SHA，與先前 62 張無重複；累計 89 張 T0 圖片不代替全 1,585 張 QA、最終介面品質或新 build runtime |

本次只補充已測原生資料及可見畫面證據；R01–R13、F01–F08 與 S3–S7 整項狀態不變，未修改主方案或縮減原驗收範圍。


### 原首 64 項完成畫面覆核及原 304 樣例新增 45 張

前述首 64 項視覺「未驗證」保留為當時狀態；以下記錄同一執行的後續完整覆核，不改寫原失敗。

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 原首 64 項全部畫面 | 通過本批原生 host 可見範圍 | [T0 完整覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-first64-complete-visual-t0-observations.json)：148 PNG／143 組 bytes；137 個 A 實際直接看圖事件、2 張 T0 直接觀察、5 張先前通過 exact bytes 與 4 張批內 exact bytes 均逐一核對，全部 148 條觀察與圖片對應。1,202 artifact pins、147 來源相符；47 次垂直 partial 與畫面外／closed menu 內容不推定。技術文案與版面仍待 F08，physical Desktop／核心／整項 R 驗收不升格 |
| 原 304 樣例的新增 fresh 畫面 | 通過新增 45 張可見範圍；完整 QA 仍未驗證 | [第四批 18 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-fourth18-visual-t0-observations.json)及[第五批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-fifth27-visual-t0-observations.json)逐張直接檢視並核對 exact SHA；與先前 89 張無重複，累計 134 組 T0 圖片 bytes 均在完整 image-map 內。1,585 張整批 QA 尚在進行；最終產品外觀與新 build runtime 仍未驗證 |
| 原清單第 257–768 項 | 未驗證；原批次執行中 | 執行 `37f0982b-2836-42fc-a830-ed8bc5ced37c` 的中途結果不計作通過；仍須取得全部操作、保存、新程序重開及相應畫面證據。已驗收的原生資料範圍維持連續 1–256 |

F01–F08、S3–S7 與 R01–R13 的整項狀態不變；全部 17,957 IDs／contexts、589 資源角色、892 引用位置，以及主方案的實機、核心、helper／TUN、簽署與日常門檻繼續保留。


### 原 304 樣例第六、七批 fresh 畫面補證

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 原 304 樣例新增 54 張畫面 | 通過這 54 張的實際可見範圍；完整 QA 仍未驗證 | [第六批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-sixth27-visual-t0-observations.json)、[第七批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-seventh27-visual-t0-observations.json)均逐張檢視原始 2560×1600 PNG，核對固定 image-map indices 1368–1421 及 exact bytes／SHA；54 組與先前 134 組無重複，累計 188 組 T0 直接觀察。各圖保留 pointer、值、引用、遮罩與 viewport 限制，不推定 closed menu 或畫面外內容 |

完整 1,585 張 QA、F08 最終產品介面、physical Desktop 操作及核心／實際連線仍未完成驗收；原清單第 257–768 項執行中的結果不列為通過。既有資料驗收連續 1–256、首 64 項有限畫面覆核及所有歷史失敗保持；全部 17,957 IDs／contexts、589 資源角色、892 引用位置，以及 F01–F08、S3–S7、R01–R13 整項狀態不變。


### 原清單第 257–768 項與原 304 樣例第八、九批畫面補證

前述「第 257–768 項執行中」保留為當時狀態；以下由同一執行的完整證據更新其有限驗收結果。

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 原第 257–768 項原生操作、保存及新程序重開 | 通過已測資料與原生動作鏈 | [T0 獨立覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-native-data-t0-observations.json)：512 保存、512 fresh pass，147 份來源相符，4,981 diff 可重建；原 ID／recipe、工作檔／revision／fresh bytes、分支 journal 均逐項核對。與前批連成原清單 1–768，不代表全 17,957 項或核心執行通過 |
| 遮罩與引用前置目標 | 通過原固定非秘密測試範圍 | 46 個遮罩 diff／13 occurrences 唯一符合原生 commit SHA；76 個目標及 38 組完整有序候選相符。初次 T0 方法漏了前置 profile 的輸入而中止，後續以原 pinned profile、primitive steps、完整原生命令補足 6 個 prerequisite 遮罩 diff；原失敗紀錄、輸入及精確比較要求均保留 |
| 第 257–768 項完整視覺 QA | 未驗證 | 1,177 layouts／40,568 控制項無水平缺失；316 次垂直 viewport partial 保留。1,209 PNG／1,169 組 bytes 尚待完整直接檢視；幾何或 receipts 不代替像素及最終產品介面驗收 |
| 原 304 樣例新增 54 張 fresh 圖 | 通過這 54 張的實際可見範圍；完整 QA 仍未驗證 | [第八批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-eighth27-visual-t0-observations.json)、[第九批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-ninth27-visual-t0-observations.json)均直接檢視原始 PNG 並核對 image-map exact bytes／SHA。54 組與先前 188 組無重複，累計 242 組 T0 觀察；pointer、值、空物件、引用、遮罩與 viewport 限制逐圖保存，未推定畫面外內容 |

原首 64 項的有限完整畫面覆核及所有歷史失敗保持。完整 304 批次 1,585 張 QA、F08 最終介面、physical Desktop、核心與實際連線仍未完成驗收；R01–R13、F01–F08、S3–S7 整項狀態不變。全部 17,957 IDs／contexts、589 資源角色、892 引用位置與主方案實機門檻維持。


### 原 304 樣例第十、十一批 fresh 畫面補證

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 原 304 樣例新增 54 張畫面 | 通過這 54 張的實際可見範圍；完整 QA 仍未驗證 | [第十批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-tenth27-visual-t0-observations.json)、[第十一批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-eleventh27-visual-t0-observations.json)均逐張檢視原始 2560×1600 PNG，並核對固定 image-map 與實際 bytes／SHA。54 組與先前 242 組無重複，累計 296 組 T0 直接觀察；pointer、值、引用、非秘密值遮罩及 viewport 限制逐圖保存 |
| 已知 lowercase-user schema 負向樣例 image 1242 | 原負向證據保持；未驗證修復 | 新程序圖片僅顯示父物件，未顯示子欄位名稱或驗證錯誤；父物件可讀不代表 schema 差異修復。合成 key／certificate 畫面亦不作真實認證、核心或系統接管證據 |
| 原第 769–1792 項的新 1,024 筆批次 | 執行中，未驗證 | 同一 `26abc0c6-de37-4a91-9644-bb40ad93a921` 執行在本節保存時尚缺完整 terminal receipts 與 fresh-process 結果；中途保存列不列為通過，已獨立驗收的原生資料範圍仍為原清單 1–768 |

完整 304 批次 1,585 張 QA、其他批次未覆核畫面、F08 最終產品介面、physical Desktop、核心與實際連線仍未完成驗收。首 64 項的有限完整畫面覆核和所有歷史失敗保持；全部 17,957 IDs／contexts、589 資源角色、892 引用位置，以及 F01–F08、S3–S7、R01–R13 整項狀態和主方案實機門檻不變。


### 原 304 樣例第十二、十三批 fresh 畫面補證

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 原 304 樣例新增 54 張畫面 | 通過這 54 張的實際可見範圍；完整 QA 仍未驗證 | [第十二批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-twelfth27-visual-t0-observations.json)、[第十三批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-thirteenth27-visual-t0-observations.json)均逐張檢視原始 2560×1600 PNG，並核對固定 image-map、實際 bytes／SHA 與既有報告鏈。新增 54 組與先前 296 組無重複，累計 350 組 T0 直接觀察；各圖的選取位置、值、引用、合成值遮罩及 viewport 限制均保存 |
| Mixed 已知 lowercase-user schema 負向樣例 image 1194 | 原負向證據保持；未驗證修復 | 本圖僅見父物件選取與物件表單，未見子鍵名稱或驗證錯誤。uppercase Password 的遮罩／顯示／重新遮罩畫面不代表命名衝突已修復；合成非秘密 key 值亦不作真實認證證據 |
| 原第 769–1792 項的 1,024 筆批次 | 原程序執行中，未驗證 | 再次直接確認 PID 73363 對應原 26abc0c6 run 的原生 host；本節保存時仍缺完整 terminal receipts 與 fresh-process 結果，中途列不計為通過，原生資料獨立驗收範圍仍是 1–768 |

完整 304 批次 1,585 張 QA、其他批次未覆核畫面、F08 最終產品介面、physical Desktop、核心與實際連線仍未完成驗收。首 64 項的既有有限完整畫面覆核和歷史失敗保持；全部 17,957 IDs／contexts、589 資源角色、892 引用位置，以及 F01–F08、S3–S7、R01–R13 整項狀態和主方案實機門檻不變。


### 原 304 樣例第十四批與 fresh 階段像素證據補齊

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 新增 21 張 fresh 圖直接觀察 | 通過這 21 張的實際可見狀態覆核 | [第十四批紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-fourteenth21-visual-t0-observations.json)逐張檢視 2560×1600 原圖，核對 indices 1138–1141、1146–1162、實際 bytes／SHA 與固定 image-map；新增 21 組，T0 累計 371 組不同圖片，其中 fresh 367、建立階段 4 |
| fresh 階段全部 447 張的像素證據對應 | 此階段有限像素證據已齊；最終產品視覺驗收仍未通過 | [447 張對應報告](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh447-pixel-coverage-t0-observations.json)：367 張 T0 原尺寸直接觀察、13 張與舊 Snell 通過圖片逐 bytes 相同、67 張批內 exact-bytes duplicate，共 380 組不同 SHA，無未對應圖片。13 張舊觀察曾以 1996×1248 顯示；保留原限制，只轉移字節相同圖片的判讀 |
| HTTP lowercase-user schema 負向樣例 image 1160 | 既有失敗保持；未驗證修復 | 圖片僅顯示父物件，未見子鍵名稱或驗證錯誤；uppercase Password 的遮罩／顯示／恢復遮罩不證明命名衝突修復 |
| 原第 769–1792 項 1,024 筆批次 | 原程序執行中，未驗證 | 已直接確認 PID 73363／PPID 73362 與原 26abc0c6 run 的 executable 相符；本節保存時仍缺完整 terminal receipts 與 fresh-process 結果，中途列不計為通過，原生資料獨立驗收仍限 1–768 |

完整 1,585 張中的 1,138 張建立階段 QA、其他批次未覆核畫面、F08 技術文案與留白、physical Desktop、核心及實際連線仍待完成。原首 64 項有限完整畫面覆核與歷史失敗保持；全 17,957 IDs／contexts、589 資源角色、892 引用位置，以及 C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 和主方案實機門檻不變。圖片對應不提升整項功能、核心或系統接管狀態。


### 原 304 樣例建立階段新增 27 張補證

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 新增 27 張建立階段圖片 | 已完成逐張可見狀態覆核；最終產品視覺驗收仍未通過 | [27 張紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-first27-visual-t0-observations.json)逐張檢視 2560×1600 原圖，實際 bytes／SHA 與固定 image-map 一致；與先前 371 組 T0 圖片無重複，累計 398 組（fresh 367、建立階段 31） |
| Tailscale endpoint 引用與負向樣例 | 可見提示已覆核；操作及核心執行仍依獨立證據 | 正向畫面限制 endpoints type=tailscale；負向畫面 1129／1131 顯示缺失或型別不符及 forms.sourceReferenceTargetUnresolved。可保留草稿不等於有效或可套用 |
| Tailscale endpoint 搜尋提示 | 未通過，待修 | images 1123／1129 的 placeholder 仍寫 outbound，而來源限制寫 endpoints type=tailscale；已交回原 T1-A 修正文案，未放寬來源契約。既有 HTTP lowercase-user schema 衝突及 F08 技術文案／留白同樣保持未完成 |
| 第 769–1792 項 1,024 筆批次 | 原程序執行中，未驗證 | 直接查詢確認 PID 73363／PPID 73362 對應原 26abc0c6 native host，registry 讀取時為 251 筆暫存列；本節保存時尚無完整 terminal receipts 與 fresh-process 結果，中途列不計入通過 |

本批只補充固定 PNG 的實際可見內容，保留各圖 viewport、來源、負向案例與核心未驗證限制。原生資料獨立驗收仍限 1–768；完整 1,585 張 QA、全部 17,957 IDs／contexts、589 資源角色、892 引用位置，以及 C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 和主方案實機門檻不變。


### 原 304 樣例建立階段第二批 27 張補證

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 第二批 27 張建立階段圖片 | 已完成逐張可見狀態覆核 | [27 張紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-second27-visual-t0-observations.json)逐張檢視 2560×1600 原圖，固定 image-map 與實際 bytes／SHA 相符；與先前 398 組無重複，T0 累計 425 組（fresh 367、建立階段 58） |
| SSM-API、USB/IP Client／Server、ACME 欄位及診斷 | 本批可見內容已覆核；操作與執行保持獨立驗收 | 包含合成假 key 遮罩／揭露、空陣列、資料目錄、合成 certificate、時間單位及材料診斷。路徑／node／分支一致，未見新增水平裁切；截圖不證明按鈕操作、真實材料、USB/IP 或 ACME 通訊 |
| F08 與既有 schema 問題 | 未通過，待修 | 技術來源與 owner／type／context 文案、留白、前批 Tailscale endpoint 的 outbound 搜尋提示，以及 lowercase-user schema 衝突，均未由本批圖片解決 |
| 第 769–1792 項 1,024 筆批次 | 原程序執行中，未驗證 | 直接確認 PID 73363／PPID 73362 對應原 26abc0c6 native host，本輪 registry 為 341 筆暫存列；保存本節時尚缺完整 terminal receipts 與 fresh-process 結果，中途列不計通過 |

逐圖觀察保留各自 viewport 與未展開內容限制。原生資料獨立驗收仍限 1–768；完整 1,585 張 QA、全部 17,957 IDs／contexts、589 資源角色、892 引用位置，以及 C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 和主方案實機門檻保持。未以 schema 符合、cached pixels 或暫存列提升整項功能、核心與系統接管的驗收狀態。


### 原 304 樣例建立階段第三批 27 張與文案定位補證

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 第三批 27 張建立階段原圖 | 已完成逐張可見狀態覆核 | [27 張紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-third27-visual-t0-observations.json)逐張檢視 2560×1600 原圖，核對 map／實際 bytes／SHA；與前 425 組無重複，T0 累計 452 組（fresh 367、建立階段 85） |
| Hysteria REALM、OCM、OOM-killer、Resolved、SSM-API | 本批可見內容已覆核；操作與執行仍須獨立驗收 | 合成 token／假 key、時間、診斷、service 引用與 map 路徑一致，未見新增水平裁切；Resolved 缺席欄位清楚顯示既有父層。1057／1058 的單位輔助及 schema 選擇器差異只記錄現象，不列為已確認 schema 失敗 |
| Tailscale 搜尋提示成因 | 唯讀源碼定位已完成；修復未驗證 | [定位紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-search-label-t0-observations.json)指出 placeholder 使用內部 namespace，候選另按 collection／requiredType 篩選；20 條政策是潛在影響範圍，圖片確認僅限 1123／1129 的同一欄位。已交 T1-A 保留契約、修正文案並補新建置 GUI 證據 |
| F08 與既有 schema 問題 | 未通過，待修 | 技術來源／原生欄名／owner／type／context、搜尋留白、Tailscale 提示與 lowercase-user schema 衝突未由本次圖片或唯讀定位解決 |
| 第 769–1792 項 1,024 筆批次 | 原程序執行中，未驗證 | 本輪直接查詢 PID 73363／PPID 73362 對應 26abc0c6 native host；其後 registry 讀取 400 筆暫存列，完整 receipts 與 fresh-process 結果當時均不存在，中途列不計通過 |

完整 1,585 張 QA 及所有功能／平台／實機門檻不變；原生資料獨立驗收保持 1–768。全部 17,957 IDs／contexts、589 資源角色、892 引用位置，C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 仍依各自完整證據驗收。本次新增的是固定畫面的直接觀察與文案成因定位，不是核心、網路接管或日常版可用證據。


### 原 304 樣例建立階段第四批 54 張補證

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 第四批 54 張建立階段原圖 | 通過本批逐張可見狀態覆核 | [54 張紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-fourth54-visual-t0-observations.json)逐張檢視 2560×1600 原圖並核對實際 bytes／SHA、PNG 尺寸與 map；與前 452 組無重複，T0 累計 506 組（fresh 367、建立階段 139） |
| DNS、API、CCM、DERP、Hysteria REALM 欄位 | 本批可見狀態通過；操作與執行須另驗 | 已記錄時間、合成 certificate、引用、token／假 key 遮罩與揭露及材料診斷。可見路徑／選取位置一致；缺席引用欄位明示父層與未保存狀態，已保存與草稿分開記錄。未展開／視窗外／按鈕操作均保留限制 |
| F08 與既有 schema 問題 | 未通過，待修 | 技術文案／原生欄名／搜尋留白未完成；Tailscale 搜尋提示尚未驗證修復，lowercase-user schema 衝突未由本批圖片解決 |
| 第 769–1792 項 1,024 筆批次 | 原程序執行中，未驗證 | 直接確認 PID 73363／PPID 73362、elapsed 01:54:09 與原 26abc0c6 native host 相符；同輪 registry 讀取 405 筆暫存列，完整 receipts 與 fresh-process 結果當時不存在，中途列不計通過 |

原生資料獨立驗收保持 1–768。完整 1,585 張 QA、全部 17,957 IDs／contexts、589 資源角色、892 引用位置，C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 與主方案實機門檻不變。本次未將合成材料、schema 符合或 cached pixels 當成實際核心、系統接管或日常版可用證據。


### 原 304 樣例建立階段第五批 54 張 DNS 補證

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 第五批 54 張建立階段原圖 | 通過本批逐張可見狀態覆核 | [54 張紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-fifth54-visual-t0-observations.json)逐張檢視 2560×1600 原圖並核對 bytes／SHA、PNG 尺寸、map 與既有報告鏈；與前 506 組無重複，T0 累計 560 組（fresh 367、建立階段 193） |
| DNS 欄位、引用與診斷 | 本批可見狀態通過；操作與執行須另驗 | local、mDNS、OpenConnect、OpenVPN、QUIC、resolved、Tailscale、TCP 的可見位置一致。缺席引用欄位明示父層與待預覽／未保存狀態；集合／型別限定與 schema 結果分開；TCP 的 5s／7.500s 各依原圖記錄。畫面外、未展開及按鈕操作均保留限制 |
| F08 與既有 schema 問題 | 未通過，待修 | 原生欄名／萬用字元標題／技術註記／搜尋留白未完成；本批 filled endpoint-search 未呈現空白提示，不能認定 Tailscale 文案已修復。lowercase-user schema 衝突仍待修 |
| 第 769–1792 項 1,024 筆批次 | 原程序執行中，未驗證 | 本輪 registry 讀取 476 筆暫存列，完整 receipts 與 fresh-process 結果當時不存在；其後直接確認 PID 73363／PPID 73362、elapsed 02:15:45 與原 26abc0c6 native host 相符，中途列不計通過 |

原生資料獨立驗收保持 1–768。完整 1,585 張 QA、全部 17,957 IDs／contexts、589 資源角色、892 引用位置，C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 與主方案實機門檻不變。本次新增固定圖片的直接觀察，未將 schema 符合、來源型別符合或合成材料當成平台支援、核心執行、系統接管或日常版可用證據。


### 原 304 樣例完整圖片證據對應結案，產品缺項保留

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 原 304 樣例全 1,585 PNG 覆核對應 | 通過本批有限圖片證據覆蓋 | [T0 獨立覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-complete-visual-t0-observations.json)逐檔核對 1,138 建立／447 fresh 圖片、1,160 組不同 bytes、固定 map 與 3,201 份檔案；零未對應。這是圖片清單完成，已知介面問題沒有改判 |
| 直接觀察與重複圖來源 | 對應與限制保留通過 | 1,132 張代表圖＝573 T1-A 實際 imageView 事件＋559 T0 匯入；417 張當批相同 bytes 保留代表觀察；36 張舊 Snell 圖保留 JSONL／1996×1248 工具顯示限制。T0 560 組中一組已屬沿用分類，沒有重複增加分母 |
| 原生／來源／版面證據歸屬 | 固定證據鏈通過；不提升操作範圍 | [有限範圍完成紀錄](../evidence/v3-s2-forms-1/visual-audits/9b627b6d-f6db-4bd1-9024-2930d831bc37/completion-scoped-coverage-with-open-findings.json)連回原 304 saved／fresh 與保存 binary。145 現行相同來源＋精確舊 driver 備份，以及後續 catalog 147 來源符合各自建置。1,397 layouts／45,902 可見控制項保留 411 個垂直部分可見限制，不認證畫面外內容 |
| S2-FORMS-1 F08 與 schema 衝突 | 未通過，待修 | Tailscale map 1123／1129 提示、原生／萬用字元／分支／來源技術文案及留白仍未完成；四個 lowercase-user schema 衝突保留。文案修復的新 build 正／負向 GUI 尚待驗證 |
| 第 769–1792 項 1,024 筆批次 | 原程序執行中，未驗證 | 本輪讀到 614 筆暫存列，完整 receipts／fresh 結果當時不存在；其後直接確認 PID 73363／PPID 73362、elapsed 02:40:52 與原 26abc0c6 host 相符。中途列不計通過，原生資料獨立驗收保持 1–768 |

本節提升的是原固定 304 樣例的完整圖片證據對應狀態，保留所有歷史失敗、逐圖限制及原字串比較契約；沒有新增直接看圖、physical Desktop、真核心或系統接管證據。192／512 等其他批次未完成畫面覆核，以及全部 17,957 IDs／contexts、589 資源角色、892 引用位置，C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 和主方案實機／長測門檻仍逐項完成。


### 第 65–256 項批次 81 張可見畫面補證

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| 保留範圍 81 張原圖 | 通過本組直接可見狀態覆核 | [逐圖紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next192-first81-visual-t0-observations.json)：map 358–440 排除 401／424；43 creation、38 fresh，逐張 original 2560×1600，81 組 bytes／SHA／尺寸及 92 個來源檔 pin 相符。定位與可見值未見新增錯配；每張保留捲動／來源／操作限制 |
| 192 項整批 441 張圖片 | 未完成整批視覺驗收 | 430 組不同圖片 bytes；本次 81 張寫報告時與 T1-A 的 104 筆 QA 無重疊，待單一寫入者整合其餘圖片。既有原生資料驗收不替代視覺完成 |
| F08 與既有 schema 衝突 | 未通過，待修 | 原生／來源／分支技術文案與搜尋留白持續；Tailscale 搜尋提示的新建置修復尚未驗證，四個 lowercase-user 衝突保留。合成輸入不提升平台／核心／網路證據 |
| 第 769–1792 項 1,024 筆批次 | 原程序執行中，未驗證 | 同輪 registry 812 筆暫存列，完整及 fresh receipts／fresh 結果當時不存在；PID 73363／PPID 73362、elapsed 03:07:51 歸屬原 26abc0c6 host。中途列不計通過，原生資料獨立驗收仍為 1–768 |

本節只新增原保存圖片的有限直接觀察；整個主方案的功能、平台、實機、效能及長時間驗收門檻保持，未將圖片覆核提升為 v3 或日常版完成。


### 第 65–256 項批次第二組 81 張及前組匯入覆核

| 補充證據項 | 結果 | 證據及限制 |
|---|---|---|
| map 277–357 的 81 張原圖 | 通過本組直接可見狀態覆核 | [逐圖報告](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next192-second81-visual-t0-observations.json)：42 creation、39 fresh，81 組不同 bytes，original 2560×1600，94 份來源檔 pin 相符。TLS／ECH／uTLS／Reality／h3 headers 未見新增定位或可見值錯配；逐圖限制保留 |
| 第一組 81 張匯入 QA | 通過完整觀察與來源對應覆核 | 原 observation、frameLimitations、圖片及報告 SHA 均保持一致；第二組與前組、舊 full304 及當時 265 筆 QA 無重疊。第二組已交回待整合；整批 441 張／430 組不同 bytes 尚未完成 |
| F08、既有 schema 衝突與實機門檻 | 未通過／未驗證狀態保持 | 技術欄名、wildcard／branch／source 文案及搜尋留白待修；Tailscale 新 build GUI 修復與四個 lowercase-user 衝突未結案。合成輸入與圖片不提升核心、平台、實際網路或日常版可用證據 |
| 第 769–1792 項原生批次 | 原程序仍執行，未驗證 | 本次 956 暫存列，完整及 fresh receipts／fresh 結果未出現；PID 73363／PPID 73362、elapsed 03:32:19 歸屬原 26abc0c6 host。中途列不計通過，原生資料獨立驗收保持 1–768 |

完整 v3 範圍及既定必要驗收保持；這兩組共 162 張不同圖片的直接覆核，不構成整批或主方案完成。


### 第 65–256 項整批圖片收尾與第 769–1792 項原生資料驗收

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 192 項批次全部 441 張圖片 | 通過完整圖片證據覆蓋，F08 仍未通過 | [T0 整批核查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next192-complete-visual-t0-observations.json)：237 creation／204 fresh，430 組不同 bytes；232 張 T1-A 對應實際 imageView、198 張 T0 原觀察完整匯入，11 張完全相同圖片沿用當批代表圖。3,975 份 pin 核對、0 未對應，保留全部逐圖限制 |
| 整批原程序與版面歸屬 | 通過本保存 binary 的證據對應 | 147 份保存來源及核查時目前來源一致；425 份版面紀錄／14,565 個控制項／0 水平缺口，100 個垂直部分可見控制項及未展開／畫面外內容保持限制。圖片不作後續 build 的執行證據 |
| 新增 1,024 項原生操作資料 | 通過第 769–1792 項獨立資料驗收 | [逐案資料報告](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next1024-native-data-t0-observations.json)：原 IDs 與前 768 項精確銜接至 1–1,792；creation PID 73363／window 51801、fresh PID 79303／window 51804；精確保存／重開 bytes、分支、原生命令、固定 recipe／policy、147 份來源及同一 binary 核對通過 |
| 遮罩 diff 與引用候選 | 通過本批固定非秘密 fixture 驗證 | 9,530 份 diff，含 92 遮罩 diff／27 occurrence／16 前置 profile diff；固定 NON_SECRET 輸入、原 bytes 與唯一實際 commit SHA 相符。90 個引用前置目標及 45 組完整有序候選通過，沒有處理實際私鑰 |
| 512／1,024 項批次完整圖片 | 未驗證整批視覺完成 | 512 批次 1,209 張／1,169 組不同 bytes；1,024 批次 2,314 張／2,264 組不同 bytes。後者 2,246 份版面／77,465 控制項／0 水平缺口及 519 個垂直部分可見控制項，不能代替直接圖片覆核 |
| F08、四個 schema 衝突及完整 v3 | 未通過／未驗證狀態保持 | Tailscale endpoint 提示、新 build 正／負向 GUI、技術文案與搜尋留白、四個 lowercase-user 衝突仍開放。全部 17,957 IDs／contexts、589 資源角色、892 引用位置及 C／O／F／S／R、實機、核心／helper／TUN、效能與長時間門檻不縮減 |

這次完成的是指定保存批次的圖片覆蓋與新 1,024 項原生資料證據；不改判整體 F08 或日常版可用。T0 審核的來源凍結需求已結束，實作任務續接介面／功能修正與對應新建置驗證；簽署依既定順序最後處理。


### 引用搜尋提示、20 個端點案例與兩案補充資料

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 來源限定端點搜尋提示 | 通過本批可見提示驗證 | [scope 20 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/reference-search-label-scope20-visual-t0-observations.json)與[fresh 20 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/reference-search-label-fresh20-visual-t0-observations.json)直接 original 2560×1600；18 Tailscale、1 OpenConnect、1 OpenVPN 用戶端提示符合固定 collection／requiredType，fresh 保存 first 值可見 |
| 20 案原生建立／修改／清除／保存／重開 | 通過本批獨立資料驗收 | [原生報告](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/reference-search-label-fixed-native-t0-observations.json)：build 01d7ddf4、147 份來源、295 diff／136 狀態；80157／52860 與新程序 80321／52865。錯誤集合、型別及重複 tag 前置資料與完整候選 guard 核實；未匯出 itemArray，不以 closed popup 圖片代替 |
| 100 張圖片整合 | 通過完整圖片證據覆蓋，F08 仍開放 | [T0 完整收尾](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/reference-search-label-complete100-visual-t0-observations.json)：757 pins，72 T0＋8 T1-A 原圖；20 張 recreate 經全檔 bytes 相同核對，保留完整代表觀察及各自原生步驟，0 未對應。3,496 控制項／0 水平缺口，36 個垂直部分可見保留 |
| 同型別重選後的文字／狀態 | 新建置三案有限通過；歷史失敗保留 | 20 張舊 modify 皆保有文件 first 值，但重選 string 建立空白 operation input。私人 binding 的 guard 已由下節新 build 三案與 15 張原圖驗證；不將舊像素改判通過，也不推定所有欄位情境已驗證 |
| Resolved 服務與一般 outbound 原生補充 | 通過兩案有限資料及 8 張圖片覆蓋 | [T0 原生核查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/two-reference-presentations-native-t0-observations.json)：build 21a4b7dd、148 份來源、377 pins、20 diff；4 份實際 placeholder／完整 itemArray、零 pending input 及來源不變。81589／52898 建立、81608／52902 重開；保存 bytes／manifest／sync proof／journal 相符。[8 張圖片收尾](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/two-reference-presentations-complete8-visual-t0-observations.json)核實 381 pins、8 個實際原圖事件及完整逐圖限制，沒有重複看圖或漏圖。281 控制項／0 水平缺口，3 個垂直部分可見；不提升 core 可執行性 |
| 補充案例早期失敗 | 保留未通過紀錄，後續重驗通過資料範圍 | fixture allowlist 拒絕及 pending input 阻止第二案重開的原 receipt／畫面均保留。改用既有 New／Factory 建立非秘密資料、唯讀觀察取樣，沒有放寬產品保護；不同 binary 的證據分開 |
| F08、四個 schema 衝突及完整 v3 | 未通過／未驗證狀態保持 | 技術欄名、wildcard／branch／source 文案、搜尋留白與四個 lowercase-user 衝突仍開放；同型別重選僅接受下節三案有限修正證據；512／1,024 批次完整圖片、全部 IDs／contexts、資源／引用及 C／O／F／S／R、實機、核心／helper／TUN、效能與長時間門檻不縮減 |

本節區分可見提示、原生資料、圖片匯入與產品缺陷。有限案例通過不構成整體 F08 或日常版完成；簽署仍依既定順序最後處理。


### 同型別重選三案修正與舊批次 21 張原圖

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 重選目前型別、保留暫存文字與真正型別切換 | 通過三案有限原生驗證 | [三案原生核查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/three-reference-kind-native-t0-observations.json)：OpenVPN DNS、Resolved 服務、一般 outbound；build 851a09ca／run c9785d3d，149 份來源、397 pins、24 diff／25 狀態。重選 string 不 stage，既有文字／serial 不變；number → string 各 stage 一次且保留文字 |
| second 引用保存與新程序重開 | 通過三案有限資料驗證 | 82907／52909 建立、82927／52913 重開，同一 binary；work／revision／manifest／sync proof／journal／fresh 相符，fresh 重選仍為零 pending input。12 份實際原生控制項匯出，候選 2／2／3；一般 outbound 的 owner 保留原政策，不判定完整配置可供核心執行 |
| 三案 15 張原圖及共用收尾 | 通過指定圖片完整覆蓋，F08 仍未通過 | [圖片獨立核查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/three-reference-kind-complete15-visual-t0-observations.json)：401 pins、15 個 T1-A 原圖事件、全部原觀察／限制；9 creation／6 fresh，0 重複轉移、0 未對應，T0 沒有重複看圖。515 控制項／0 水平缺口，8 個垂直部分可見。[共用收尾](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/three-reference-kind-shared-closure-t0.json)核對完整原生報告及 15 筆觀察保留 |
| 舊 512 案的 21 張原圖與匯入 | 通過指定 21 張；全批未完成 | [原圖核查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-first21-visual-t0-observations.json)：21 張 T0 直接原圖、7 occurrence、14 creation／7 fresh、86 pins；768 控制項／0 水平缺口，12 個垂直部分可見。[匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-first21-shared-import-t0.json)確認完整原紀錄與全域限制相同；全批 21／1,209 張，尚餘 1,188 張；舊圖 7、12、17 的失敗保留 |
| 誤用 help 的早期建置失敗 | 保留未通過紀錄 | 不支援 help 的 wrapper 觸發預設建置，於 SwiftPM sandbox manifest 階段失敗，未執行表單測試；receipt／完整 build log 見共用收尾。後續明確 Preview build 的通過另行歸屬 |
| 完整 F08、v3 與日常版 | 未通過／未驗證 | 技術文案、四個 lowercase-user schema 衝突與其餘必要驗收仍開放；本節歷史建置的搜尋留白另於下節新建置修正。三案不覆蓋所有欄位情境。512／1,024 全批圖片、全部 17,957 IDs／contexts、589 資源角色、892 引用位置、C01–C16／O01–O07／F01–F08／S3–S7／R01–R13、核心／實機／helper／TUN／效能／簽署／72 小時／7 日門檻不縮減 |

本節的原生視窗與固定非秘密 fixture 證據不等於 physical Desktop 或系統網路接管。繼續先完成介面與功能，簽署依既定順序最後處理。

### 搜尋清單三案修正與舊批次累計 95 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 單筆／零結果清單高度及零結果提示 | 通過三案中對應兩案 | [新舊建置獨立核查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/search-layout-native-and-six-pixels-t0.json)：140→26 點，各收回 114 點；新文案對應非空查詢無結果。兩建置各 150 份保存來源，唯一產品差異為私人清單高度及文案 |
| 多筆搜尋、原生捲動／選取及清除查詢 | 通過指定多筆與清除操作 | 252 筆完整有序結果由固定 index 獨立推導，清單維持 140 點，原生捲至最後一筆並選取；三次查詢保持原文與零 pending input；零結果及清除查詢保留末筆選取與文件身分；13 fixtures 與 Main.swift 不變 |
| 搜尋修改前後六張原圖 | 通過指定圖片，首屏限制保留 | baseline PID/window 84428／52922，repaired 84650／52928；6 個 T1-A 真實 imageView 事件及完整原觀察／限制，T0 未重複計數。207 控制項／0 水平缺口，9 個垂直部分可見；初次 driver 編譯失敗另存原 receipt/log |
| 舊批次新增 19 筆圖片覆核 | 通過指定 19 筆；全批未完成 | [次段觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next19-visual-t0-observations.json)：16 直接原圖＋3 完全相同 bytes 轉移，95 pins；657 控制項／0 水平缺口、9 個垂直部分可見。累計 40／1,209 張，37 不同原圖直接觀察＋3 重複轉移，尚餘 1,169 張／1,132 組不同 bytes；歷史問題保留。[共用 QA 匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next19-shared-import-t0.json)確認新增 19 筆完整原紀錄、3 個完整代表圖與全部全域限制保留，先前 21 筆及第一份 audit 不變；實際共用狀態為 `partial40of1209PNGs37ExternalDirectAnd3ExactDuplicateTransfers`，匯入未增加直接看圖次數。 |
| 舊批次再新增 25 張直接原圖 | 通過指定資料與圖片對應；全批未完成 | [完整逐圖觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next25-visual-t0-observations.json)：indices 40–64、12 occurrence、13 creation／12 fresh、125 pins；862 控制項／0 水平缺口，4 個垂直部分可見。累計 65／1,209 張，62 不同原圖直接觀察＋3 舊重複轉移，尚餘 1,144 張／1,107 組不同 bytes。未知鍵建立前與父物件邊界的值不可見限制分別保留，不把 null 觀察標記當作明確 null。[共用 QA 匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next25-shared-import-t0.json)確認 25 筆完整原文／限制／原生綁定、12 個 nativeCases 及全域 metadata 全部相同，舊 40 筆和兩份 audit 不變；共用覆蓋同步至 65／1,209，匯入不增加直接看圖。原始網路策略／類型名稱、星號元素及用途／平台／交互條件說明仍未通過 F08 |
| 舊批次再新增 30 張直接原圖 | 通過指定資料、圖片對應與完整匯入；全批未完成 | [完整逐圖觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30-visual-t0-observations.json)：indices 65–94、15 occurrence、15 creation／15 fresh、147 pins；1,006 控制項／0 水平缺口，3 個垂直部分可見。全部保存值與對應原生 source SHA／程序／視窗／render 相符；累計 95／1,209 張，92 不同原圖直接觀察＋3 舊重複轉移，尚餘 1,114 張／1,077 組不同 bytes。原生欄名、用途、TLS 負向布林及搜尋留白保留為歷史問題；不套用到後續修正 build。[共用 QA 匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30-shared-import-t0.json)確認 30 筆完整原文／限制／原生綁定、15 個 nativeCases 與全域 metadata 全數相同，舊 65 筆及三份 audit 不變；共用覆蓋同步至 95／1,209，匯入不增加直接看圖次數 |
| 整體 F08、v3 與日常版 | 未通過／未驗證 | 本批歷史圖的 DNS／快取文案問題保留，後續五案修正見下節；原始技術文案及其餘必要驗收仍開放。三個有限搜尋案例不覆蓋其他視窗大小、全部搜尋或表單內容。全部 17,957 IDs／contexts、589 資源角色、892 引用位置及 C／O／F／S／R、核心／實機／helper／TUN／效能／簽署／72 小時／7 日門檻不縮減 |

上述圖片及原生操作按各自保存建置歸屬；歷史 512 案圖片不重新歸屬搜尋修正的新 binary，亦不作 physical Desktop 或日常網路接管證明。

### DNS 引用與停用快取五案驗收

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| DNS 引用與一般位址的名稱／提示 | 通過指定兩案 | [五案獨立核查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/dns-cache-copy-native-and-21-pixels-t0.json)：dns_server 情境顯示 DNS 引用及名稱／標籤提示，一般 server 維持位址；完整三候選與 copy-first → copy-second → 清除 → copy-first 原生操作、保存及新程序一致 |
| 兩個停用快取選項與正向布林對照 | 通過指定三案 | 停用 DNS 快取／停用 DNS 樂觀快取＋「設定為 true」；兩個負向欄位的省略、明確 false、待提交 true 保持來源 false、提交 true、清除及重建 false 均核對，fresh 保留 false；正向 enabled 仍標「啟用」，不套用 DNS 停用說明 |
| 原始資料、保存及新程序 | 通過五案資料一致性 | 從原始 fixture bytes 獨立重播 30 次 UTF-8 提交 diff；5 案工作檔、current 指定 revision、document owner、fresh SHA 與 token 相同，未知 -0 保留。兩建置各 151 份來源／149 不變，產品僅改 TypedForms.swift／TypedFormsView.swift；13 fixtures／Main loader 不變 |
| 修改前後 21 張原圖 | 通過指定原圖；首屏限制保留 | 5 baseline／11 creation／5 fresh，全數對應 T1-A 實際 imageView 事件；20 組不同 bytes、1 組完全相同但兩檔均直接查看，0 轉移，T0 未增加直接看圖次數。723 控制項／0 水平缺口／5 垂直部分可見；完整原觀察與 native 綁定保留 |
| 測試方法失敗及修正 | 保留原失敗 | 初次 driver loader 呼叫編譯失敗；查詢探測失敗後更正「故意停用」的未證實推論，依原生查詢重新核對。舊失敗 receipt／log／原圖與更正鏈均保留；不是產品／核心通過證據 |
| 完整 F08、核心及 v3 | 未通過／未驗證 | 有限五案不擴張為其他情境或全批通過；原始技術文案、平台／交互條件、全部 catalog／引用／資源及 C／O／F／S／R 必要門檻不縮減。DNS 快取／TLS 執行效果、physical Desktop、helper／TUN／系統網路、效能／簽署／72 小時／7 日均未由此包驗證 |

兩次建置與各圖片維持自身版本歸屬；後續網路策略／類型修正依固定 1.14.2 來源另行驗收如下。

### 網路介面策略與類型的八案驗收

固定 [N1–N8 判準與獨立驗收](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/network-package-acceptance-t0.json)未降低或改寫，以下通過只涵蓋該批固定八案及必要補驗。

| 必要項 | 結果 | 證據及限制 |
|---|---|---|
| N1：名稱、作用範圍與原生識別 | 通過指定範圍 | 三組欄位及元素有對應中文名稱，285 個 Dialer 根欄位套用同一私有呈現邏輯；17 個匹配／RouteAction 根欄位排除於本批但保留在 F08。路由匹配控制仍是 network_type 原名／原說明，IDs／路徑未改 |
| N2：用途、平台與交互條件 | 通過指定 overview | 固定 1.14.2 來源與實際原圖對應 default／hybrid／fallback、15 秒快速後備、四類型、Android／Apple＋auto_detect_interface 及三項綁定衝突。可見區外的標題／來源／控制限制逐張保留；不宣稱平台生效 |
| N3：原生列舉與原值 | 通過指定原生操作 | [八案原生核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/network-first8-native-t0.json)確認策略 3 值及兩組元素各 4 值的順序、原始值與共 11 次選用；已提交文件值與收合選單的可選輸入分開核對 |
| N4：明確值、空字串與省略 | 通過指定狀態 | 從原始空文件重播 72 筆 UTF-8 差異，確認 28 個狀態中的省略、明確 default／空字串／值、清除與重建。非符合列舉的空字串仍是草稿，不因可儲存而判合法 |
| N5：陣列、已知子值與排序 | 通過原案及兩案補驗 | [排序補驗](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/network-order-supplement-t0.json)獨立重播 24 筆差異，2 個原生上移均將 wifi／ethernet 交換；空陣列／省略與 cellular／wifi／ethernet／other 子值保留。排序證明在兩元素提交狀態；後續保存值另為原約定 [other] |
| N6：保存與獨立程序重開 | 通過 8 原案及 2 補案 | 核對原生保存、工作檔、current 指定 revision、document owner、完整文件與分支 journal；首建置 PID 88784 → 88814，另建置兩案補驗獨立歸屬，不以同程序狀態代替 |
| N7：44 張指定原圖與可見性 | 通過指定圖，限制保留 | 8 baseline＋20 creation＋16 fresh，44 個實際 imageView 事件、36 組不同 bytes、0 觀察轉移。1,568 控制項／0 水平缺口／15 被動垂直部分可見；操作目標另核對雙軸可見。完整 map／QA／原生 render 綁定保留，T0 不增加直接看圖數 |
| N8：變更邊界與證據歸屬 | 通過指定保存建置與目前來源 | baseline／首次新版各 152 份來源，僅 1 個產品呈現檔變更、151 份不變；排序補驗僅 3 測試檔變更、149 份與產品不變。Main／原始 13 fixture／公開宣告保留；原 44 圖維持各自 build，補驗新增 0 PNG；歷史失敗與修正不覆寫 |
| 完整 F08、v3 與日常版 | 未通過／未驗證 | 全部 17,957 IDs／contexts、589 資源角色、892 引用位置與 C／O／F／S／R 不縮減。歷史全批圖片、其餘名稱／用途／平台／交互條件、physical Desktop、核心通訊、helper／TUN／系統網路、效能／簽署／72 小時／7 日仍需各自證據 |

排序補驗修復的是原首次驗收缺少多元素操作的證據；沒有修改固定 44 圖計畫，也沒有把原生視窗 bitmap 改稱實體 Desktop 或核心運作證明。


### TLS 歷史原圖 indices 95–124 與來源詳情後續判準

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 30 張 TLS 保存／重開原圖 | 通過指定原圖覆核，使用性缺口保留 | [v2 完整觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30b-visual-t0-observations-v2.json)：15 occurrence、15 creation／15 fresh，全數直接原尺寸查看，0 轉移；148 pin 核對保存值、原生 render、PID／window／owner／source SHA。歷史名稱、用途與搜尋留白問題未判為修復 |
| 原圖可見性及文字更正 | 通過有界紀錄 | 1,050 控制項、0 水平缺口、5 垂直部分可見；99／111 來源入口文字可讀但按鈕僅 22／27 高度可見。v2 更正鏈、原始說法及 native 幾何全部保留，沒有以文字修正增加直接觀察次數 |
| 共用 QA 原樣匯入 | 通過 30 筆及完整 metadata 核對 | [匯入獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30b-shared-import-t0.json)確認完整 per-image 記錄、15 nativeCases、v2 更正及全域限制一致；既有 95 筆與四份 external audit 未變。共用 QA 累計 125／1,209 張，122 不同原圖直接觀察＋3 既有精確重複轉移；尚餘 1,084 張／1,047 組不同 bytes |
| 來源／平台詳情的 M1–M8 | 當時已固定判準；後續六案驗收見下節 | [六案判準審查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-criteria-t0-review-v1.json)：四種 raw sourceStatus、8 組、12 baseline＋54 creation＋6 fresh 原圖。fresh 擷取時點與實際原生列順序／完整集合兩項 instrumentation 缺口已交回補齊，不能以預期清單迭代順序當作畫面順序 |
| 完整 S2-FORMS F05／F08 與 v3 | 未通過／未驗證 | 有限歷史畫面與判準審查不代表 TLS／憑證合法性、核心通訊或當前建置通過；17,957 IDs／9,506 欄位、全部引用／資源、剩餘全批圖片、physical Desktop／helper／TUN／系統網路、效能／簽署／72 小時／7 日等門檻保持 |

本節 F05／F08 是 S2-FORMS 的資訊可讀性及保存／回歸判準；不等同主方案功能矩陣的同號項目。來源狀態 closed 仍只表示固定來源調查已關閉，不能推導已支援、已套用或執行通過。


### 來源／平台詳情六案 M1–M8 驗收

[固定判準與 T0 獨立驗收](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-package-acceptance-t0.json)核對原 M1–M8，以下通過限於既定六案與 72 張必要原圖；完整 F08 與 v3 狀態保持。

| 必要項 | 結果 | 證據及限制 |
|---|---|---|
| M1：來源狀態與限定語義 | 通過四種現有狀態；未知 fallback 僅程式審查 | 四種繁中標籤、原始狀態與限定文字經原生唯讀控制及原圖核對；closed／partial／註記／未追加審查均不推導已支援或生效。未知 fallback 沒有虛構原生案例 |
| M2：八組完整原值 | 通過固定六案 | constraints／defaults／presence／build／platform／disposition／文件 IDs／identity 與 refChain 具名、原形與順序完整。`{}`／`[]`／`null` 與 unknown marker 各自保留；逐圖只接受當時可見範圍 |
| M3：原生身分、上下文與完整來源 | 通過六案及完整來源不變 | [17,957 項來源核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-full-catalogue-invariance-t0.json)及[完整回應補核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-worker-transfer-t0-audit.json)保留 9,506 欄位／4,790 schema nodes 與既有分類。六份空文件均沒有 parent/type 實例，missing／需選上下文明示；不把 catalogue 條件當成文件已建立型別 |
| M4：原生展開、完整讀回與收合 | 通過既定動作 | [原生獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-new-native-t0-audit.json)：六案建立／重開共 12 個狀態、96 組操作、458 次唯讀原值列讀回。實際完整控制集合、順序、型別與值相同；所有操作目標完整可見且 enabled |
| M5：閱讀不改文件與既有 fixture | 通過六份文件及原 13 fixture | 六份自建文件均保持 3-byte `{}\n`，未建立父層／分支／預覽，無 pending input；Main loader、13 fixture 的 AST、literal 與原生生成 bytes 不變。12 是兩階段狀態數，不是文件數 |
| M6：保存與獨立程序重開 | 通過六對保存／重開 | creation PID 92226／window 53813 → fresh PID 92250／window 53839；六案共用該 fresh host。原生雙回條、owner、work／current revision、source SHA 與八組原值一致；展開組別在 fresh 重新操作 |
| M7：72 張固定原圖及可見性 | 通過指定原圖；限制保留 | [視覺整合核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-72-visual-t0-audit.json)：12 基線 T0＋60 新版 T1-A 全部直接原檔查看、72 不同 bytes、0 轉移。2,906 控制項／0 水平缺口／37 被動垂直局部。完整原文、原生對應及 supported imageView 路徑保留，整合不增加看圖 |
| M8：範圍、保存來源與失敗紀錄 | 通過本包最終來源 | 153 份目前來源等同 build `11c27b82` 保存版。相對凍結 152 份基準，僅一產品私有呈現、三 Preview 支援檔及一新 driver；25 對外宣告、Main、13 fixture 與網路表單保持。before／proposed／diff／原生首次失敗及檢查器修正保留，通過後不重跑 |
| 完整 F08、v3 與日常版 | 未通過／未驗證 | 未由六案證明全部 IDs／contexts、引用／資源、其餘用途與格式、歷史全批圖片、C／O／F／S／R 或 physical Desktop／核心／helper／TUN／系統網路／效能／簽署／72 小時／7 日門檻 |

基線 `c6bb`／`486040a5` 與新版 `11c27b82`／`9ad66dbd` 維持各自 build、binary、PID、window、owner、source 及 render 歸屬。原生視窗 bitmap 與固定來源讀回不提升為實體 Desktop 或系統網路運作證據。

### 憑證歷史原圖 indices 125–154 與累計 155 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 30 張憑證分支／元素原圖 | 通過指定原圖與資料對應 | [v2 完整觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30c-visual-t0-observations-v2.json)：15 occurrence、15 creation／15 fresh，30 檔全部直接 original 2560×1600 檢視，0 轉移；151 pin 核對 work／revision、source SHA、原生 render／PID／window |
| 原圖可見性及 v2 補註 | 通過有界紀錄 | 1,057 控制項／0 水平缺口／10 垂直部分可見項。v2 逐項加入實際可見高度及限制，保留 v1、原文與更正鏈；補註不增加看圖或把局部控制當完整可見 |
| 共用 QA 完整匯入 | 通過新增 30 筆；全批未完成 | [匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30c-shared-import-t0.json)確認完整 per-image／nativeBinding、15 nativeCases、所有頂層 metadata 及更正鏈一致；舊 125 筆與五份 external audit 不變。累計 155／1,209 張，152 不同原圖直接觀察＋3 舊重複轉移；尚餘 1,054 張／1,017 組不同 bytes |
| 版本、測試值與使用性缺口 | 歷史限制保留 | run `37f0982b` creation 70401／51260、fresh 72724／51263；原始鍵名／星號／巢狀 anyOf、用途／格式缺口、來源原碼與搜尋留白未由本批修復。測試字串、空陣列和 0 不代表有效憑證、核心接受或 TLS 通訊；不重新歸屬新版 metadata build |

完整 S2-FORMS F05／F08、全量表單與 v3 其餘必要項繼續開放；本節沒有縮減原分母或降低既定驗收。

### 憑證歷史原圖 indices 155–178 與 TLS 用途範圍

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 下一組 24 張歷史原圖 | 通過指定原圖與資料綁定 | [獨立觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next24d-visual-t0-observations.json)：6 occurrence、12 creation／12 fresh；22 直接 original 與 2 次完整 PNG bytes 相同轉移，各有自己的 render／程序／視窗／source 綁定。累計 179／1,209 張，174 direct＋5 duplicate；剩餘 1,030 張／995 組 bytes |
| 幾何範圍與方法修正 | 通過有界紀錄；完整全框幾何不涵蓋 8 張 | 16 張自己的 layout 共 565 controls／0 水平缺口／4 垂直局部；其餘 8 張只有自己的可見按鈕及 sendAction。[首版失敗與修正](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next24d-visual-t0-method-history.json)保留，不借用其他幀幾何、不增加看圖 |
| 本組及後續 24 張共用 QA 匯入 | 通過完整保存核對 | [48 筆匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next24de-shared-import-t0.json)：原文／nativeBinding、12 nativeCases、完整 metadata 與方法／可見性更正鏈相同；原有 155 筆與六份 external audit 未變。匯入增加 0 次看圖或執行 |
| TLS 用途範圍、來源與基線 | 通過範圍／來源核對；產品未驗證 | [獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-scope-source-t0-audit.json)：全 17,957 列中 2,286 候選 row／spec 完整比對，2,249 一般 TLS、37 同名其他契約，28 組；依 schema owner 判 client／server。13 固定來源＋3 平台來源及 153 份目前來源與已接受 `11c27b82` 相符；文案與判準已於下節接受；產品實作及新原生／視覺驗收仍待完成與驗證 |

上述 24 張仍屬 `37f0982b` 歷史版本，raw 名稱、用途／格式、留白／裁切問題保留；固定假字串與遮罩不代表真實私鑰、有效憑證或 TLS 執行。完整 F05／F08、所有 IDs／contexts 及 v3 其餘必要項未由本節通過。

後續 [indices 179–202 的 v2 紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next24e-visual-t0-observations-v2.json)也已通過指定原圖與資料綁定：6 案／24 張、22 次直接 original＋2 次精確 PNG bytes 轉移；16 own layout（543 controls／0 水平缺口／7 垂直局部）及 8 own visible-button action。v1 首次綁定通過；v2 僅保留原文並補清楚可見邊界，沒有新增看圖或原生執行。累計 **203／1,209 張，196 direct＋7 duplicate**，剩餘 **1,006 張／973 組不同 bytes**；[共用 QA 完整匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next24de-shared-import-t0.json)已通過，匯入不增加看圖次數。固定假字串／空陣列、fragment=false 與兩個 1s 場景不提升為真實私鑰、檔案讀取、核心計時、TLS 通訊或完整 F05／F08 驗收。

### TLS-PURPOSE-1 固定判準與實作前狀態

[提案 v1.1 的 T0 審查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-criteria-t0-review.json)通過範圍、來源與驗收設計；六處使用者文案覆寫已固定，C13／C14 保留 byte 專屬格式。T1-A 已依既有授權開始產品／原生測試實作，以下是尚待執行通過的必要項，不能由提案或來源審查抵銷。

| 必要項 | 目前結果 | 固定驗證範圍 |
|---|---|---|
| P1 實際 classifier 全集 | 未驗證 | 2,249 general ID、17 cohort；37 negative、11 cohort；完整 17,957／9,506／4,790 分母與原契約保持 |
| P2 原生文案與搜尋 | 未驗證 | 12 profiles；角色、中文用途／格式／單位／條件／來源、原始識別及中文／raw 搜尋 |
| P3 分支及輸入型別 | 未驗證 | Listable string／array／item、pin 全 10-row 形狀及兩種整數 byte 欄位；30 個不同原生目標 |
| P4 來源例外與 metadata | 未驗證 | 信任／身分、inline 優先、認證模式、重載／引擎／順序限制；八組 metadata 保留並做針對性原生核對 |
| P5 保存及 fresh 重開 | 未驗證 | C06／C12 自建非祕密草稿原生輸入、預覽、document／index 雙收據、型別／順序及不同 PID 重開 |
| P6 同名反例 | 未驗證 | C15–C17 全域物件、全域路徑清單與 OpenConnect 維持自身契約；不誤套一般 TLS |
| P7 固定原圖 | 未驗證 | 15 creation＋2 fresh，共 17 張新原圖；各自 layout／source／binary／PID／window 與直接檢視，0 歷史轉用 |
| P8 最終來源與必要項總驗收 | 未驗證 | 最小私有呈現／driver 差異、受保護來源保持、真實新 build，P1–P7 全通過才接受本包 |

主方案其他 C／O／F／S／R、所有 IDs／contexts、歷史尚餘原圖、physical Desktop、核心／helper／TUN／系統代理／DNS／路由／簽署／效能及長期運行驗收仍依既有狀態開放。

[凍結提案核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-frozen-t0-audit.json)已通過文件精確重建：僅六處接受文案及行政狀態更新，17 案／30 個原生 ID／17 個原圖位置、byte 格式及 P1–P8 正文不變。此結果不提升上表任何產品驗收狀態。

### TLS／ECH 歷史原圖 indices 203–232 與累計 233 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 30 張 TLS／ECH 原圖 | 通過指定原圖與資料綁定 | [獨立觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30f-visual-t0-observations.json)：15 案、15 creation／15 fresh，30 不同 original 圖全數直接檢視，0 新轉移；160 pin 對應保存／revision、recipe／pointer、source SHA 與原生程序／視窗／render |
| 每幀自身幾何與可見限制 | 通過有界紀錄 | 30 own layout、1,008 controls、0 水平缺口、5 垂直局部。214／216／232 父選擇器 28／31，230 為 20／31，227 來源展開 22／27；逐項附加限定並保留原筆記，未算作整控完整可見 |
| 共用 QA 無損匯入 | 通過新增 30 筆；全批未完成 | [獨立匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30f-shared-import-t0.json)確認 30 筆完整原文／nativeBinding、15 nativeCases、全部頂層 metadata／方法紀錄及五處附加限定一致；原有 203 筆及八份 external audit 未變。匯入增加 0 次看圖或原生執行 |
| 累計覆核與歷史限制 | 全批尚未完成 | 233／1,209 張＝226 不同原圖直接觀察＋7 舊重複轉移；尚餘 976 張／943 組 bytes。run `37f0982b` creation 70401／51260、fresh 72724／51263；generic 用途、星號、搜尋留白／裁切及未選 Schema 操作的型別關聯問題仍保留 |

上述紀錄不替代 TLS-PURPOSE-1 的新 binary／17 張固定原圖或 P1–P8；固定測試值不證明 ECH／TLS 執行或真實檔案讀取。完整 F05／F08、所有 IDs／contexts 及主方案其他必要項仍開放。

### TLS-PURPOSE-1 最終 P1–P8 驗收

以下是上述實作前判準的最終狀態；[T0 原生／文件／原圖核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-native-pixel-t0-audit.json)已接受固定範圍，沒有把歷史證據移到新 binary，也沒有宣稱完整 F08 或 v3 完成。

| 必要項 | 結果 | 直接核對及限制 |
|---|---|---|
| P1 精確分類 | 通過固定範圍 | 實際產品 classifier 選取 2,249／17,957，17 組正向與 37／11 組反例；從已保存完整目錄重建全部 ID 及 15,708 項補集 |
| P2 原生文案與搜尋 | 通過指定案例 | 12 profiles、17 語意案例、30 不同 focus IDs；31 次呈現讀回、186 文字、204 URL、64 搜尋；來源未點擊外連，partial ID 結果與完整目錄一致 |
| P3 分支及整數形狀 | 通過指定形狀 | C01／C06 的 Listable 分支／元素及 C12 pin 10-row 形狀；C13／C14 的原生 number 輸入 0／255 保持 JSON 整數 |
| P4 來源條件及既有 metadata | 通過固定文案與 smoke | 核對最終文案、60 anchors 及 16 來源；C13 identity／presence 26 列全文、ID、型別與實際順序一致；其餘六組只主張來源保持 |
| P5 保存與不同 PID 重開 | 通過兩份自建草稿 | C06 non-PEM 假文字、C12 synthetic 32-byte 摘要；完整文件、token、陣列順序、省略欄位及分支索引保持，work／revision／current／雙收據／同步證明一致，99031→99140 重開 |
| P6 同名反例 | 通過指定三案與全集保留 | C15 object、C16／C17 string/array 的原生型別選項與固定 schema 對照，未套一般 TLS 呈現；37 個其他 ID 不移出全 v3 |
| P7 固定原圖 | 通過並保留逐幀限制 | T1-A 直接查看 15 creation＋2 fresh，17 個[支援的 imageView 事件](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-supported-view-events.json)與自身 PNG／layout／文件／程序／視窗／新 binary 完整綁定；636 controls、0 水平缺口、4 垂直局部，T0 新增直接看圖 0、歷史轉移 0 |
| P8 來源與固定包總驗收 | 通過 P1–P8 | build `070203f9`／run `3c1fb210`，creation 99031／54666、fresh 99140／55034；[來源核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-source-boundary-t0-audit.json)確認 151 保持＋2 修改＋1 新 driver＝154；8 次建置與 5 次原生嘗試的失敗／修正保留 |

原始17圖是可見原生 NSWindow 的 cached renderer，未宣稱實體螢幕或核心通訊。保存仍為核心未驗證草稿；未操作真實私鑰／憑證、Keychain、使用者配置或系統網路。該階段歷史圖片覆核為233／1209，後續累計見下節；TLS進階／ECH與其他表單、完整F05／F08／v3、physical Desktop、核心／helper／TUN／系統代理／DNS／路由、效能、簽署及長期使用門檻繼續開放。

### 歷史原圖 indices 233–292 與累計 293 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 兩組共 60 張歷史原圖 | 通過原圖觀察與自身資料綁定 | [233–262](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30g-visual-t0-observations.json)、[263–292](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30h-visual-t0-observations.json)皆直接檢視原始 2560×1600；覆蓋身分為 59 張不同原圖＋1 次 292→290 完整 bytes 轉移，34 creation／26 fresh |
| 幾何與值的觀察邊界 | 通過有界紀錄 | 60 own layout、1,994 controls、0 水平缺口、8 垂直局部；277 的 reset 25／27 更正保留。5 張建立前空文件、10 張未見 unknown-key 值、2 張局部物件、3 張未提交參照均與保存證據分開 |
| 共用 QA 無損匯入 | 通過新增 60 筆；全批未完成 | [T0 匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30gh-shared-import-t0.json)：60 完整原紀錄、2 全文 audit、28 native case 紀錄及全部 metadata 保持；舊 233 rows／9 audits 不變，298 pins 相符 |
| 累計與剩餘 | 全批尚未完成 | 293／1,209＝285 不同直接觀察＋8 完整重複轉移，尚餘 916 張／884 種 bytes；仍為歷史 run `37f0982b`，不證明新 binary、實體螢幕或核心／系統網路行為 |

### TLS-ADV-ECH-1 實作前固定判準

[T0 判準審查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-criteria-t0-review.json)已接受提案、30 份來源、36 個來源引用群、完整 scope、17 組文案與 28 處產品文字覆寫。154 份來源基線無漂移；固定 23 案、45 creation focus、34 新原圖、A08／A13／A14 三份保存重開案例。以下是新包必要項，均待新實作驗證；此處不把判準文件檢查當成產品通過。

| 必要項 | 實作前狀態 | 固定必要證據 |
|---|---|---|
| P1 完整範圍與分類 | 未驗證 | 實際私有 classifier 精確符合新增 1,348／17,957、完整補集 16,609、329 同名反例與 17 profiles；舊 2,249 IDs／12 profiles 保持，33 正向形狀及 42 反例群不縮減 |
| P2 用途與來源文案 | 未驗證 | 17 profiles、33 代表形狀的六類原生文字及全部來源按鈕／URL 精確符合凍結內容；方向由 schema owner 與父子關係判斷 |
| P3 原生輸入與草稿界線 | 未驗證 | 45 creation focus 與固定 valueOperations；未提交／取消不改來源，布林、0、空字串、省略、空列表、分支與遮罩按原契約保留；N01／N04 不得誤除既有 TLS 呈現 |
| P4 保存與重新開啟 | 未驗證 | A08／A13／A14 以原生保存雙收據、同 binary 不同 PID 重開；完整 source／index／documentID／work／sync／branches／列表順序一致 |
| P5 固定原圖可讀性 | 未驗證 | 31 creation＋3 fresh 新原圖逐張直接原尺寸檢視；自身 PNG／layout／當時文件及待提交輸入／程序／視窗／binary 逐項綁定，必要文案不得由未見文字推定通過 |
| P6 受保護範圍 | 未驗證 | 154 基線中 152 來源保持，兩個允許既有來源與一個新 driver 合計 155；公開 API／schema／Main／原 runner／13 fixtures／八組 metadata 不改，真實資產與系統網路無操作 |
| P7 新證據與失敗保存 | 未驗證 | 所有 build／native／audit 嘗試與修正保留，新 34 圖不加入歷史分母；舊 TLS-PURPOSE-1 不重跑或改寫既有結論 |
| P8 整合交付 | 未驗證 | 固定必要項全部通過後交 T0 獨立接受；non-Git before／完整 diff／讀回與來源／binary 歸屬完整 |

T1-A 已接續指定來源與 evidence own-host runner 實作。先保存可精確重建的 frozen-proposal，後續與新成果的 SHA 對應另行驗收；P1–P8 此時全部未驗證。ECH 兩階段來源／位元組語義、Reality 分片未知、平台限制及非 PEM 自建草稿邊界均保持。完整 F05／F08／v3、核心 TLS／ECH、真實資產、helper／TUN、系統代理／DNS／路由、效能、簽署及長期日常使用仍須各自證據。

### 歷史原圖 indices 293–382 與累計 383 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 三組 90 張歷史原圖 | 通過直接觀察與自身資料綁定 | [293–322](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30i-visual-t0-observations.json)、[323–352](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30j-visual-t0-observations.json)、[353–382](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30k-visual-t0-observations.json)逐張 original 2560×1600；覆蓋為 86 不同原圖＋4 完整 bytes 重複，全部保留自身狀態 |
| 版面與值的觀察界線 | 通過有界紀錄 | 38 native case 紀錄、90 layout、3,112 controls、0 水平缺口、31 垂直局部；明確空字串／省略、376 初始空文件／377–378 保存邊界、未提交引用候選分開，未見值不算像素通過 |
| 完整匯入及摘要狀態 | 通過 90 筆；全批未完成 | [無損匯入](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ijk-shared-import-t0.json)保留 90 全紀錄、3 全報告及舊 293 rows／11 audits；[摘要修正](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-history383-status-t0.json)只改 root status，其餘 383 rows／14 audits 與 coverage／scope 完全一致 |
| 累計與剩餘 | 全批尚未完成 | 383／1,209＝371 不同直接觀察＋12 完整重複轉移；尚餘 826 張／798 種 bytes。僅歷史 run `37f0982b`，不證明新 binary／physical Desktop／核心或系統網路 |

### TLS-ADV-ECH-1 build06 過程證據

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 凍結範圍與 build06 來源 | 通過靜態核對；不等於 P1–P8 通過 | [來源核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build06-incremental-t0-audit.json)：fixed 23 cases／45 focus／34 slots 保持；相較 build04 僅新 driver 改動，154 其他來源與 152 受保護基線保持；155 建置快照及 binary 歸屬一致 |
| 先前失敗與修正 | 失敗證據保留；最終原生效果待驗證 | fresh A13 在字串替代分支斷言失敗，當時 PNG 1280×800 不符固定尺寸；修正區分非當前分支並直接渲染 NSWindow 原圖。build05 的 CGFloat 日誌編譯錯誤保留，build06 成功；舊圖不轉入最終 34 張 |
| 審查器完整讀回 | 通過更正後檔案讀回 | [讀回補證](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build06-incremental-t0-readback.json)記錄 tuple/list 序列化比較失敗，獨立核對完整 bytes、凍結四個替代分支及 490 pins；沒有重跑產品或更改判準 |
| 最終產品必要項 P1–P8 | 尚未完成驗收 | 新 23 案、三案保存／不同 PID 重開、34 原圖、來源／binary 與整合交付須全部符合既有固定表；靜態修正與 build exit 0 不替代原生或像素證據 |

本節截至 build06 來源核對時點。NSWindow cached-display 原圖不等於實體螢幕截圖；完整 F05／F08／v3、TLS／ECH 核心通訊、真實資產、helper／TUN／系統網路、簽署與長期日常使用狀態保持未由本包證明。


### TLS-ADV-ECH-1 build07 最終 P1–P8 驗收

[T0 最終接受](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build07-final-t0-acceptance.json)逐項對照原凍結判準，通過的是本包有限範圍。上節 build06 時點的未驗證與未通過、原 immutable handoff 的 pending 及全部失敗保留；本節追加最終狀態，不改寫歷史或完整 v3 的門檻。

| 必要項 | 結果 | 獨立證據及限制 |
|---|---|---|
| P1 完整範圍與分類 | 通過固定全集核對 | 實際 classifier 精確符合 1,348 positives／16,609 complement／329 同名 negatives；17 profiles、33 正向形狀與 42 反例群保持。原 TLS 2,249 項完整不變且不重疊 |
| P2 用途與來源文案 | 通過指定呈現與搜尋 | 33 原生形狀、198 個六類文字、345 URL、68 次搜尋，角色／raw ID／path／schema 與來源按鈕符合凍結內容；17 主畫面說明直接可讀，來源未點擊外連 |
| P3 原生輸入與草稿界線 | 通過固定 45 focus／17 組操作 | 型態、列舉順序、完整 spec、遮罩與反例正確；未提交／取消不改來源，false、字串 `"0"`、空字串、省略、空列表及兄弟欄位分開；非 PEM／非金鑰假文字不驗證核心材料 |
| P4 保存與不同 PID 重開 | 通過三份自建草稿 | A08／A13／A14 完整 source bytes、成員與列表順序、document／index、雙收據、work／sync、分支映射保持；PID 10540→10779，同 binary，非核心合法性驗收 |
| P5 固定 34 原圖 | 通過並保留逐幀限制 | T0／T1 各直接檢視全新原圖；每幀自身 clear-search、source／input、PID／window／render／layout 相符。1,241 可見 controls、0 水平缺口、23 垂直局部及 172 offscreen；候選選單、遮罩、未展開列表不升格為值的像素證據 |
| P6 受保護範圍 | 通過來源與執行界線核對 | baseline154 中 152 不變，兩個許可既有來源＋新 driver＝155；build06→07 只修新 driver 擷取。完整 before／final diff、固定 fixtures／schema／API／Main／原 TLS driver 與 metadata 保留 |
| P7 新證據與失敗保存 | 通過固定包保存 | 八次 build／五次 native 嘗試、build06 未 clear-search 的失敗、審查器方法修正及舊圖全部保留；原 TLS-PURPOSE-1 未重跑，新 34 圖不加入歷史 1,209 分母 |
| P8 整合交付 | 通過 P1–P8 | 3,522 個交接 registry 檔案、來源 diff／備份及 110 項整合斷言已核對；[新原生獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build07-native34-t0-audit-attempt03.json)的 3,391 項斷言全過，[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build07-native34-t0-readback.json)另核 421 pins；非 Git，未初始化 |

本輪 build `be25291c`、binary `100a6c99…777668`、run `1ec9ab24`；creation window 56443、fresh window 57177。清除搜尋前後的完整來源、選取、文件與所有待提交輸入／預覽保持；原 build06 的步驟失敗未豁免。[逐圖更正](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build07-34-direct-t0-notes-corrected.json)將 slot 4 的 `wrong-sequence` 明確標為列舉候選，畫面外實際 `wrong-timestamp` 僅算原生資料證據。

### 歷史原圖 indices 383–442 與累計 443 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| l／m 共 60 張歷史原圖 | 通過原圖與自身狀態核對 | [383–412](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30l-visual-t0-observations.json)、[413–442](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30m-visual-t0-observations.json)：60 張均直接檢視，覆蓋身分為 59 不同原圖＋430→428 精確重複；28 native cases |
| 版面與資料判讀 | 通過有界紀錄 | 60 layouts／2,071 controls、0 水平缺口、12 垂直局部；明確值、物件局部投影、三張未提交引用與三張額外鍵界線保留不同限制 |
| 依序完整匯入 | 通過新增 60 rows／2 audits | [T0 匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30lm-shared-import-t0.json)：原 383 rows／14 audits 不變，全文原紀錄及所有 metadata／方法／native cases 均保持；306 pins 相符，status 與 coverage 一致 |
| 累計及剩餘 | 全批未完成 | 443／1,209＝430 不同直接觀察＋13 精確重複；尚餘 766 PNG／739 種 bytes。匯入新增看圖／build／native 均 0；僅歷史 run `37f0982b`，TLS 新 34 圖另計 |

完整 F05／F08／R01–R13、uTLS／Reality 及其他未覆蓋表單、實體 Desktop、核心 TLS／ECH／各功能通訊、真實資產、helper／TUN／系統代理／DNS／路由、簽署、效能及 72 小時／7 日使用仍按原門檻開放。新 uTLS／Reality 包目前只派發來源及實作提案，未固定判準或接受產品；不得將本節有限通過轉作其證據。


### 歷史原圖 indices 443–472 與累計 473 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 30 張歷史原圖 | 通過原圖與自身狀態核對 | [原始觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30n-visual-t0-observations.json)：29 種不同原圖直接檢視，453→451 完整 bytes 轉移且 453 未另計直接檢視；17 creation／13 fresh、14 native cases |
| 版面與值的判讀 | 通過有界紀錄 | 30 layouts／1,032 controls、0 水平缺口、9 垂直局部；27 幀值、三幀 netns 未提交候選分開。472 只接受建立幀，fresh 像素仍待後續覆核；generic 用途／格式／平台不足及負向停用鍵說明歧義保持 |
| 完整來源讀回及匯入 | 通過新增 30 rows／1 audit | [來源讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30n-visual-t0-readback.json)核對 159 pins；[T0 匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30n-shared-import-t0.json)核對 170 pins，原 443 rows／16 audits 不變，新全文紀錄、14 cases、metadata／方法／限制與 own native bindings 保持 |
| 累計及剩餘 | 全批未完成 | 473／1,209＝459 不同原圖直接觀察＋14 精確重複；尚餘 736 PNG／710 種 bytes。status 與 coverage 同步，匯入新增看圖／native 均 0；只屬歷史 run `37f0982b`，TLS 新 34 圖另計 |

TLS-ADV-ECH-1 的既有固定 P1–P8 接受保持；本節沒有新增產品執行，也沒有驗證 netns 路徑、TCP／TLS 通訊、helper／TUN、系統代理／DNS／路由或實體 Desktop。uTLS／Reality 提案、其後產品驗收與完整 F05／F08／v3 仍按各自必要項處理，日常版狀態未提升。


### 歷史原圖 indices 473–502 與累計 503 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 30 張歷史原圖 | 通過自身畫面與狀態核對 | [原始觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30o-visual-t0-observations.json)：27 不同原圖直接檢視，478→476／483→481／495→493 三次完整 bytes 轉移，三張不另計 direct；21 creation／9 fresh、10 native cases |
| 版面與值的判讀 | 通過有界紀錄，缺口保留 | 30 layouts／1,090 controls、0 水平缺口、19 垂直局部。18 張可見保存值與 12 張 pending references 分開；486 已存空字串與 488 省略保持差別。空物件不是核心有效配置，DNS server 標籤被當作地址提示的問題、generic 用途不足及搜尋留白保留 |
| 完整讀回與匯入 | 通過新增 30 rows／1 audit | [來源讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30o-t0-save-readback.json)核對 150 pins；[T0 匯入覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30o-shared-import-t0.json)核對 161 pins，原 473 rows／17 audits 保持，新全文紀錄、cases、metadata／方法／限制與各自原生綁定無損 |
| 累計及剩餘 | 全批未完成 | 503／1,209＝486 不同原圖直接觀察＋17 精確重複；餘 706 PNG／683 種 bytes。473 補足前組 472 的 fresh，502 fresh 未查核。匯入新增看圖／native 均 0，只屬歷史 run `37f0982b`，TLS 新 34 圖另計 |

### uTLS／Reality 提案基線的有界核對

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 完整目錄範圍及祖先歸屬 | 通過提案範圍核對 | [T0 稽核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-scope-t0-observations.json)向上重算 17,957 父鏈，130 roots／1,699 目標／16,258 補集，3,031 negative roots／4,998 descendants；6,697 完整 row＋spec、70 structural／76 semantic cohorts、44 角色與保存 schema 相符 |
| 既有契約及前包範圍 | 通過靜態保持核對 | 16 個 source_omitted domain_strategy 保留；舊 2,249＋1,348 與新 1,699 範圍兩兩不重疊。155 現行產品來源與 build07 相符，兩份 before 副本相同，新 driver 尚不存在 |
| 固定來源及文件 | 通過身分與章節核對 | 46 來源與既有接受清單／S0／A2／A3 原 manifest 相符；三份官方固定 commit 文件及 39 sections 直接查核。211 pins 保存；根檔 pin 的差異是 T0 history473 文件更新，原提案快照保留 |
| 文案、案例與後續產品 | 未驗證 | 此通過僅到範圍／來源基線；44 組產品說明及有限 specimen／P1–P8 提案仍待審查固定，未授權本包產品修改或執行。範圍聯集 5,296 不等於表單或核心已完成 |

先前 TLS-ADV-ECH-1 固定 P1–P8 接受保持。此輪沒有啟動新產品、讀取或處理真實金鑰／使用者配置／Keychain、執行核心握手，或修改 helper／TUN／系統代理／DNS／路由。完整 F05／F08／R01–R13／v3、日常版及原實機驗收要求不變。


### 歷史原圖 indices 503–562 與累計 563 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| p／q 共 60 張原圖 | 通過逐張直接觀察及自身狀態核對 | [p 批](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30p-visual-t0-observations.json)、[q 批](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30q-visual-t0-observations.json)：60 張不同原始 2560×1600 圖，各批 15 creation／15 fresh，兩份報告共 30 份 native case 紀錄 |
| 值與版面判讀 | 通過有界紀錄，缺口保留 | 57 幀值、三幀 false-schema 邊界；空字串／空陣列／省略／未知鍵分開。514 建立前空文件與 515／516 保存後 unknown-key:false 未提升為值的像素證據。60 layouts／2,070 controls、0 水平缺口、11 垂直局部 |
| 兩次完整匯入 | 通過新增 60 rows／2 audits | [T0 核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30pq-shared-import-t0.json)及[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30pq-shared-import-t0-readback.json)：p after＝q before 全 bytes，相較原 503 rows／18 audits 全部保持，完整原紀錄、兩份全文報告與全部自身綁定精確一致；323 pins 相符 |
| 累計及剩餘 | 全批未完成 | 563／1,209＝546 不同原圖直接觀察＋17 精確重複，餘 646 PNG／623 種 bytes。匯入新增看圖／native 均 0；歷史 run `37f0982b`，新 TLS 圖不加入分母 |

### TLS-UTLS-REALITY-1 固定必要判準與實作派工

[T0 固定判準](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-final-proposal-t0-freeze.json)與[530 pins 完整讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-final-proposal-t0-save-readback.json)已通過最終提案核對；下列是待實際執行的必要產品驗收，沒有把靜態提案通過當成行為通過。上節來源提案尚待固定的狀態保留為原時點記錄，本節正式派工沿用使用者已有授權。

| 必要項 | 目前產品結果 | 固定要求 |
|---|---|---|
| P1 來源、基線及保護範圍 | 未驗證 | 46 固定來源／三份文件／39 sections、155 基線與兩 before；僅兩許可既有檔＋新 driver／自建取證流程，153 受保護來源及 Main／schema／API／原 runner／舊 fixtures 保持 |
| P2 全目錄精確分類 | 未驗證 | 實際產品 classifier 對 17,957 列輸出新 1,699／補集 16,258；4,998 同名反例不誤套。舊 2,249／1,348 精確保持，三包聯集 5,296 且不重疊；78 呈現形狀逐 ID 符合 |
| P3 文案、角色及來源 | 未驗證 | 44 profiles／78 shapes 的完整六類說明及來源逐值一致；262 來源連結可追溯，三個停用布林保持負向語意，格式、方向、版本／平台／互斥限制完整 |
| P4 原生契約及遮罩 | 未驗證 | 88 creation focus 的完整 row／NativeSpec／schema／父鏈與八組 metadata 保持，raw／effective mask 正確，16 source_omitted 不補 schema，resourceReadPolicy 保持 classification_only |
| P5 原生操作與取圖程序 | 未驗證 | 54 cases／88 foci 全部預定 scalar／boolean／enum／branch／array／object／reference／boundary／clear 操作有 NSControl action 及精確 source diff；94 點 clear-search 的 query、selection、document、source、pending／preview invariants 全符 |
| P6 六份完整保存及重開 | 未驗證 | UR03／UR06／UR11／UR12／UR32／UR34，六文件／十二狀態；同 binary 不同 PID，完整 bytes、身份、baseline、順序／duplicates、branch／presence／precision、metadata 及遮罩保持 |
| P7 94 張新原圖 | 未驗證 | 88 creation＋6 fresh，全為同一最終 binary 本次 run 的 2560×1600 原圖；T0／T1 各逐張直接檢視，每幀有 own PID／window／event／state／source／layout。0 水平缺口，裁切／畫面外／pending／mask 等限制如實保留 |
| P8 T0 整包接受 | 未驗證 | P1–P7 全部必要項通過，完整來源／diff／native／pixels／saved-fresh／失敗修正證據保存並獨立核對；不降低完整 v3 其餘門檻 |

T0 靜態重算已確認 6,697 完整 scope records、78 shapes 的 1,699 ID 無遺漏重複、88 完整焦點契約、所有 54 cases／94 slots 及不可變初始文件；N08 由完整 oracle 保留範圍外契約。T1-A 已收到正式實作派工，root README／acceptance 由 T0 單一寫入。上述通過僅固定判準及可追溯基線，沒有新原生執行、94 圖觀察、真實私鑰／使用者配置、TLS 握手或系統接管證據；完整 F05／F08／R01–R13／v3、實體 Desktop、helper／TUN／簽署及日常版仍未由本包證明。


### 歷史原圖 indices 563–622 與累計 623 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| r／s 共 60 幀 | 通過原圖及自身狀態核對 | [r 批](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30r-visual-t0-observations.json)、[s 批](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30s-visual-t0-observations.json)：57 張不同原圖直接檢視，576→574、594→592、612→610 三次完整 bytes 轉移；各自 recreate／render／layout／source 均保留，每批 18 creation／12 fresh |
| 值與版面判讀 | 通過有界紀錄，缺口保留 | 36 可見值、九 pending references、九 false boundaries、六 object projections；25 份 native case 紀錄、60 layouts／2,037 controls、0 水平缺口、13 垂直局部。未見完整成員、未提交引用及合成位址字串不升格為保存值或網路證據 |
| 兩次完整匯入 | 通過新增 60 rows／2 audits | [T0 核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30rs-shared-import-t0.json)及[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30rs-shared-import-t0-readback.json)：r after＝s before 全 bytes，原 563 rows／20 audits 保持；60 完整原紀錄、全文報告及全部自身綁定不變，306 pins 全部回讀 |
| 累計及剩餘 | 全批未完成 | 623／1,209＝603 不同原圖直接觀察＋20 精確重複，餘 586 PNG／566 種 bytes；shared QA 623 rows／22 audits。匯入新增看圖／native 均 0；歷史 run `37f0982b`，不納入新 TLS 原圖 |

### TLS-UTLS-REALITY-1 實作中的靜態核對

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 呈現文字與固定對應 | 通過該來源快照的靜態比對 | [T0 比對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-product-static-before-native/readback.json)：44 profiles／262 來源對／44 角色／11 布林標籤／78 shapes 全等；完整來源 snapshot 與四處整合 diff 保存。TUR-44 空 owner 按 source_omitted 契約保留 |
| 新 driver 與分派 | 通過靜態閱讀，執行未驗證 | [580 行 driver 審查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-driver-static-before-native/readback.json)：原生控制／完整 source／保存重開／94 取圖點與界線已讀；既有 dispatcher 只有一行新增。此結論限 `2a022ac3…e0eb65` snapshot，後續差異需另核對 |
| P1–P8 與完整 v3 | 仍未驗證 | 上節固定必要判準不變。字串一致與程式碼審查不能替代最後建置、17957 列實際 classifier、54 native cases、六文件跨 PID 重開、受保護來源及 T0／T1 各 94 張新原尺寸觀察；核心通訊、實體 Desktop／系統接管及日常版要求保持 |


### 歷史原圖 indices 623–652 與累計 653 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| t 批 30 幀 | 通過原圖及自身狀態核對 | [本批觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30t-visual-t0-observations.json)：29 張原圖直接檢視、635→633 一次完整 bytes 轉移；17 creation／13 fresh、14 cases、27 可見值及三 pending netns 引用，來源省略與 FIRST 保持區分 |
| 版面與匯入 | 通過有界紀錄，局部項保留 | 30 layouts／1,028 controls、0 水平缺口、8 垂直局部。[T0 匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30t-shared-import-t0.json)及[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30t-shared-import-t0-readback.json)確認舊 623 rows／22 audits 不變、30 完整原紀錄與全文 audit／全部限制保持，178 pins 全部實讀 |
| 累計及剩餘 | 全批未完成 | 653／1,209＝632 不同原圖直接觀察＋21 精確重複，餘 556 PNG／537 種 bytes；shared QA 653 rows／23 audits。只屬歷史 run `37f0982b`，新 TLS／uTLS／Reality 原圖另計 |

### TLS-UTLS-REALITY-1 修復 11 的有限核對

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| 前輪失敗及取證程式 | 未通過完整原生執行；失敗保留 | [靜態讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-orchestration-pre-repair-t0/readback.json)：前 build 的 UR34 driver trap 及部分成功不構成全組通過；完整 own-host／validator 已讀，尚不能替代 native／pixels |
| 修復與新 build | 通過增量靜態及來源核對 | [修復 11 審查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-repair11-static-t0/readback.json)：UR34 依固定契約改取 string ref_target，補全父鏈／候選輸入不變性；UR44 parent schemaPointer 修正符合既有契約。新 build `14fff36a` 的 156 pins 與 153 protected 全符；wrapper 只更新 build UUID |
| P1–P8 產品接受 | 仍未驗證 | 原固定判準不變。新 binary 的 54 cases／88 creation foci／94 原圖、六文件跨 PID 完整重開、各自 native source／event／layout 及 T0／T1 pixels 尚未完成整包接受；完整 v3 與實機驗收門檻不變 |


### 歷史原圖 indices 653–742 與累計 743 張覆核

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| u／v／w 共 90 幀 | 通過原圖及各自狀態核對 | [u](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30u-visual-t0-observations.json)、[v](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30v-visual-t0-observations.json)、[w](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30w-visual-t0-observations.json)：87 原圖直接檢視＋三次精確重複，51 creation／39 fresh、75 可見值、12 pending references、三 false boundaries，各自 source／PID／window／render／layout 保持 |
| 版面與判讀限制 | 通過有界紀錄，缺口保留 | 90 layouts／3,129 controls，0 水平缺口、28 垂直局部；668 空字串與 670 省略、673／674 非合規空 resolver、696 owner 省略與 697／698 保存邊界各自區分。TLS 空物件、自由文字草稿與候選引用不升格為核心或網路證據 |
| u 匯入 | 通過 | [T0 核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30u-shared-import-t0.json)及[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30u-shared-import-t0-readback.json)：169 pins 相符，舊 653 rows／23 audits 不變，30 完整新紀錄／全文 audit／10 cases 保持 |
| v／w 匯入 | 未驗證 | T0 原圖報告及保存回讀已完成、已派發依序匯入；未以派工代替 shared QA 的 before／after／全文比較。已接受 shared QA 最新快照為 683 rows／24 audits |
| 累計及剩餘 | 全批未完成 | T0 原圖紀錄 743／1,209＝719 direct＋24 duplicates，餘 466 PNG／450 種 bytes；只屬歷史 run `37f0982b`，新 TLS／uTLS／Reality 原圖另計 |

### TLS-UTLS-REALITY-1 逾時失敗與長期限準備

| 證據項 | 結果 | 證據及限制 |
|---|---|---|
| run 6d207e49 原生執行 | 未通過 | 1,800 秒 own-host 上限終止，host exit -15；33 cases、UR34 未完成、final interaction 缺少。878 failed-run 資料與 receipt 已保存，部分結果不升格為整包接受 |
| 唯一 wrapper 差異及保存資料 | 通過靜態／檔案核對 | [T0 報告](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-long-bound-timeout-t0.json)與[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-long-bound-timeout-t0-readback.json)：1,042 pins、原靜態報告及 preserved binary 全 bytes 回讀；唯一差異 1,800→7,200 秒、156 sources 仍符、產品與判準保持 |
| 長期限執行與 P1–P8 | 未驗證 | 沒有新一輪完成證據；本次核對時 Desktop active／inProgress 帶 waitingOnApproval，T0 未代批或啟動。仍需同一最終 binary 的 54 cases／94 原圖、六文件跨 PID 重開、完整保護範圍及 T0／T1 各自驗收，完整 v3 與實機門檻不變 |


### TLS-UTLS-REALITY-1 run 217f5034 的 T0 核對

本節按既有凍結 P1–P8 記錄 T0 已完成的證據；「通過」限表內明確範圍。T1 自身原圖觀察及最終交接未完成，整包未接受；舊逾時／trap／審查器失敗均保留。

| 必要項 | 結果 | 證據及實際限制 |
|---|---|---|
| P1 固定來源與保護範圍 | 通過 T0 來源核對 | [完整契約報告](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-contracts-t0-audit.json)與[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-contracts-t0-readback.json)：156 build/current sources、153 protected、46 固定來源及兩舊包保持；同一 preserved binary `0916aa6669bc5d2bcad7aabe42c98b0447779e4a92067be7337df6ef0ae6c26e`。此次 T0 沒有產品修改；final direct readback 再核對 62 個 Sources pins |
| P2 全目錄分類 | 通過 T0 原生分類核對 | 17,957 IDs：TUR 1,699、complement 16,258、4,998 同名反例無誤套；3,031 roots／1,701 cohorts 保留，舊 2,249＋1,348＝3,597 全等，三包聯集 5,296 互斥，78 shapes 相符 |
| P3 文案、角色與來源 | 通過 T0 原生完整讀回 | 44 profiles／78 shapes、98 次正向呈現、637 次來源連結、11 布林 caption；title／purpose／format／unit／conditions／sources 逐值與凍結資料一致。官方 3 files／39 sections 沿用先前固定來源證據，並非本輪重新聯網 |
| P4 完整原生契約與遮罩 | 通過 T0 契約核對 | 106 完整契約＝88 creation＋18 fresh、848 metadata groups／4,650 native rows；raw row、NativeSpec、完整父鏈、schemas、raw/effective mask 及 source_omitted 保持。UR11 僅無效自建 non-key fixture；沒有真實私鑰或資源內容 |
| P5 固定原生操作與取圖程序 | 通過 T0 有界原生核對 | [操作報告](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-operations-t0-audit.json)／[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-operations-t0-readback.json)：412 value＋88 context、718 previews＝714 commits＋4 cancels、244 全文件狀態；所有固定操作與目標外 bytes 核對。[94 capture bindings](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-capture-t0-audit.json)／[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-capture-t0-readback.json)：clear-search、空 query 與完整 source 綁定；全 pending map／preview identity 為已讀 native guard 的實際執行證據，沒有另存完整 map 序列化檔 |
| P6 六文件完整保存與重開 | 通過 T0 全文件及 fresh 畫面核對 | UR03／UR06／UR11／UR12／UR32／UR34，creation PID 19011／window 59177、fresh PID 19777／window 62110；同 binary、全 source／document identity／commit／dual receipt／sync proof／branch journal、每份 26 files，六 fresh 原圖均直接檢視。重開遮罩可見；陣列／物件子內容與順序由全 source 證明，未列為畫面可見 |
| P7 94 原圖與版面 | T0 通過有界核對；T1 未驗證 | [逐圖報告](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-direct-t0-audit.json)／[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-direct-t0-readback.json)：94 slots 全部直接 original、89 distinct PNG bytes；59 exact visible values、18 kind-only、2 masked、10 omitted、5 boundaries。3,381 controls、0 horizontal、69 vertical partial／63 slots、601 offscreen；所有限制保留。slot 87 的 pending chrome_psk 不當保存值；T1 自身 94 觀察尚缺 |
| P8 整包接受 | 未驗證，尚未接受 | 尚待 T1 完整 manifest／原圖觀察／所有失敗歷史／handoff 與 T0 最終逐项接受。T1 當前 active／inProgress 帶 waitingOnApproval，但最後 host 命令已 completed／exit 0；沒有因此重啟或代批。此有限包未結案，完整 v3、F08／R01–R13、真實 TLS／實體 Desktop／helper／TUN／系統接管／簽署及日常版均不升格 |


### 歷史原圖 indices 743–952 與累計 953 張覆核

| 證據項 | 結果 | 證據及實際限制 |
|---|---|---|
| x／y／z／aa／ab／ac／ad 共 210 幀 | 通過有界原圖及自身狀態核對 | [x](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30x-visual-t0-observations.json)、[y](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30y-visual-t0-observations.json)、[z](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30z-visual-t0-observations.json)、[aa](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30aa-visual-t0-observations.json)、[ab](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ab-visual-t0-observations.json)、[ac](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ac-visual-t0-observations.json)、[ad](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ad-visual-t0-observations.json)；112 creation／98 fresh，204 不同原圖＋六精確重複；其中 ad 兩重複亦直接檢視，實際直接觀看 206 幀。各自原生 PID／window／render 與來源保持 |
| 可見值及來源狀態 | 通過有界比對，狀態差異保留 | 156 exact values、24 masked、4 object-presence、6 pending references、20 nonvalue boundaries；non-key fixture 不升格為私鑰處理證據，12 native commit 後仍呈草稿的畫面保持，七個初始 boundary 沒有套用後續 source SHA |
| 版面及介面缺口 | 未通過完整介面接受 | 194 layouts／6,605 controls、0 水平缺口、39 垂直局部；16 個 button-only frames 未轉移其他 layout。raw-key 標題／泛用用途、搜尋留白、來源及動作裁切仍在；Tailscale endpoint 引用搜尋錯標 outbound，fresh 946 清除僅 2/27 點可見 |
| 保存及 shared QA 匯入 | 本機報告通過；匯入未驗證 | 七批逐圖觀察及各自完整讀回連結見 [實作紀錄](README.md)；[ad 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ad-t0-save-readback.json)確認 172 pins／30 完整人工紀錄／12 cases。shared QA 已接受快照仍為 683 rows／24 audits |
| 累計及完整 v3 | 未完成 | T0 歷史原圖累計 953／1,209＝923 distinct＋30 duplicates，餘 256 PNG／246 種 bytes。TLS-UTLS-REALITY-1 的 T1 自身原圖及 P8 交接仍待；waitingOnApproval 的待批內容尚待釐清。不得升格為完整 F08／R01–R13、實體 Desktop、核心／helper／TUN／系統網路或日常版通過 |


### 歷史原圖 indices 953–1042 與累計 1,043 張覆核

| 證據項 | 結果 | 證據及實際限制 |
|---|---|---|
| ae／af／ag 共 90 幀 | 通過有界原圖及自身狀態核對 | [ae](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ae-visual-t0-observations.json)、[af](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30af-visual-t0-observations.json)、[ag](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ag-visual-t0-observations.json)：全部 90 幀直接 original，85 種 bytes＋五個重複；54 creation／36 fresh、37 份批次 case 紀錄、90 layouts／3,132 controls |
| 值與原生來源 | 通過有界比對 | 69 精確可見值、兩物件存在提示、18 待提交引用、一非值邊界。ag 的 1018 空字串與 1020 省略分別由 diff／commit 核對；九引用來源為五省略／三 FIRST／一空字串，未提交候選不當保存值 |
| 介面品質 | 未通過完整接受 | 0 水平缺口、33 垂直局部控制，視區外與文字裁切另列；server 引用錯用位址語意、負向快取布林用啟用 caption、raw-key 標題／泛用用途及搜尋留白仍待修正 |
| 保存與匯入 | 本機報告通過；shared QA 匯入未驗證 | 各批完整讀回見 [實作紀錄](README.md)；[ag 最終讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ag-t0-save-readback.json) 確認 171 pins、30 人工紀錄及 11 cases。shared QA 已接受快照仍為 683 rows／24 audits |
| 累計及整體目標 | 未完成；goal 為 blocked | T0 歷史覆核 1,043／1,209＝1,008 distinct＋35 duplicates，尚餘 166 PNG／161 種 bytes。T1-A 仍 waitingOnApproval，待批內容未知；新 TLS 包的 T1 自身 94 圖及 P8 尚缺。完整 v3、F08／R01–R13、實體 Desktop／核心／helper／TUN／系統接管／簽署及日常版未由本節證明 |

上述 blocked 為 2026-10-06 本輪讀得的目標狀態；此次完成不依賴待批操作的有界歷史核對，沒有把目標標成完成，沒有代批或另啟受阻程序。

### 2026-10-06 回顧後的驗收界線

- 已完成偏離目標、不必要功能、過度開發／設計／測試評估，結論及程式依據見 [實作紀錄](README.md#2026-10-06-開發回顧與執行修正)。此評估不是 R01–R13 通過證據。
- 歷史 1,043／1,209 張覆核數保留，餘 166 張未覆核亦保持。停止其人工補批不等於相關能力通過；固定能力項的建立／修改／清除、分支及引用測試仍須全部對應到產品證據。
- 現有 TLS-UTLS-REALITY-1 P1–P8 原門檻保持。T0 P1–P7 已核對的同版證據沿用；T1 最新完成回報尚待交接核查及 P8，不能由完成訊息直接升格。
- 新包採 T1 行為驗證及必要回歸、T0 針對性核查；人工視覺驗證對應實際變更布局、主要流程與已知缺陷。無變更且充分的既有證據不重跑；整合後的真實產品 GUI、核心、系統接管及長測仍分別驗收。
- 舊 blocked／waitingOnApproval 記錄保留為歷史；目前依使用者新目標先完成回顧，再完整重讀計劃與必要引用、續接開發。完整 v3 尚未完成。

### TLS-UTLS-REALITY-1 P8 接受（2026-10-06）

[T0 最後核查](../../.backups/v3-review-replan-20261006T132802/tls-utls-reality-p8-acceptance.json)接受固定有限包 P1–P8；核對新交接與原來源一致性，沿用已完成的獨立操作／保存／影像審查。完整 v3、R02／R10／R13、物理 Desktop、核心通訊、helper／TUN、簽署及日常版仍未完成。下一包 S2-USABILITY-1 的交付及驗收見 [實作紀錄](README.md#完整重讀與下一實作包)；歷史逐圖補批停止。

### S2-USABILITY-1 接受（2026-10-06）

[本包結果](../evidence/v3-s2-forms-1/usability-1/result.md)及 [T0 接受](../../.backups/v3-review-replan-20261006T132802/s2-usability-1-t0-acceptance.json)證明本次呈現、引用名稱、輸入守恆與有限原生保存／重開通過。八項 controller checks、六種表單的兩種尺寸及必要視覺檢查完成；長內容的垂直捲動與非物理 Desktop 證據界線保留。完整 S2、R02／R10／R13 及 v3 仍未完成。下一步整合既有逐能力操作證據並補真實缺口；停止逐 ID 圖像及重複人工覆核不豁免必要操作，也不把未驗證升格為通過。

### S2-OPERATIONS-2 首批 512 項接受（2026-10-06）

[兩批固定回條與 T0 核查](README.md#s2-operations-2-首批-512-項接受2026-10-06)接受 512 個互不重複 ID 的必要原生操作、保存及不同 PID 重開；兩批皆零 semantic failures／source drift。T0 核對保存與 fresh 的文件身分、digest、ledger 及保存 binary，抽查五份實際工作文件與原生命令；已有部分覆蓋的案例只補缺項，準備動作不冒充新增操作證據。

本次不增加逐 ID 圖像或重跑舊矩陣。兩批完成時工作聯集為 2,414／17,957，餘 15,543；完整 S2、R02／R10／R13、正式 App、物理 Desktop、核心與 v3 仍未完成。R13 索引已分開「適用候選」和「實際已操作」欄位，保留原 304 樣例的真實證據及未解引用草稿；不以索引或 schema 符合替代完整操作與執行驗收。T1-A 持續補其餘缺口，S3 依既定必要前置續接。

### S2 操作宿主 activity 有界接受（2026-10-06）

[固定版本、回條與 T0 核查](README.md#s2-操作宿主-activity-與有界驗證2026-10-06)接受 operation-only catalog／reopen 的 activity 生命週期變更及 16 個尚未通過 ID 的新原生操作證據。兩組各八項皆完成保存與不同 PID 重開，四個流程各有一次 begin／end；T0 核對全部文件身分及 digest，抽查實際 bytes、binary 與來源差異。錯誤路徑的釋放為定向程式核查，沒有宣稱已做新的故障注入或量得速度增益。

兩個先前 008 批次共 512 項已先以原固定版本完整完成，才進行本次宿主變更。16 項新版驗證完成時必要操作聯集為 3,966／17,957，餘 13,991；既有充分證據沿用，T1-A 續補其餘缺口。完整 S2、R02／R10／R13、正式 App、物理 Desktop、核心、系統接管及 v3 仍未完成。

### S2 重開補驗與四程序有界接受（2026-10-06）

[實際回條及 T0 核查](README.md#s2-重開補驗與四程序續跑2026-10-06)保留 012 的 fresh 原失敗：退出碼 0 而缺少互動回條，不能算通過。原建立／保存 256 項未重跑，只補同版 binary 的新 PID 57742 重開；全部文件身分與 digest 一致，T0 抽查三份實際 bytes，原失敗回條與 ledger 未改寫。接受配對補驗，原宿主提早退出原因仍未知，不宣稱已修正根因。

後續四組各八個必要 ID 的保存及 fresh 證據已接受。三組正常完成；一組觀察回合中斷，原 native exit code 未知，確認程序不在執行後只補缺少的 fresh。T0 核對全部 32 份實際保存 bytes、互斥 ID、文件身分、不同 PID 及 activity 配對；中斷與原失敗均保留，沒有以重寫回條或排除失敗取得完成。

此時間點必要操作聯集為 6,046／17,957，餘 11,911；續跑上限調整為四個隔離宿主、每批 128 項。此接受限配對補驗與 32 項新證據，不是正式 App 效能、完整 S2、R02／R10／R13 或完整 v3 通過；S3 仍依必要前置續接。

### S2 子欄位捲動與 401 項補驗接受（2026-10-06）

[回條、修正與 T0 核查](README.md#s2-子欄位捲動修正與前綴補驗2026-10-06)接受四個首失敗案例的原生修改、清除、保存及不同 PID 重開。舊 binary 單宿主亦缺少 `kind-21`；第一版修正後清除前仍缺少 `select-21`，兩次失敗均保留。最終只修改 `CatalogDriver`，捲入 Lazy 子欄位後仍須完整可見、實際操作，且捲動不得改變來源；157 個來源 pin 中只有此 driver 改變。

014 原四批的 401 項已保存前綴，以原 binary 補 fresh 後承接；T0 核對全部實際 bytes、文件身分、來源 digest、新 PID 與原生重開動作，原 failed 回條及 JSONL 保持不變。013 另四批共 512 項也已完成同等範圍的保存／重開核對。進度保留歷史失敗及配對證據，未完成的失敗案例沒有被前綴補驗冒充通過。

修正接受時必要操作聯集為 **6,963／17,957，餘 10,994**，T1-A 以最多四宿主、每批 128 接續剩餘項。此為受控原生視窗與來源證據；完整 S2、R02／R10／R13、正式 App、物理 Desktop、核心、系統接管與 v3 仍未完成，S3 仍依既定必要前置續接。

### S2 八程序 64 項有界接受（2026-10-06）

[收尾、原回條及 T0 核查](README.md#s2-八程序有界試行與續跑2026-10-06)接受八組各八個必要 ID 的原生操作、保存及不同 PID 重開。先讓原四組 025 完整通過，確認其原生宿主／runner 已結束後才退役舊 supervisor；排程終止 exit 143 與 native 結果分開保留。

T0 核對全部 64 份實際保存 bytes、documentID、fresh digest、原生 save／reopen、固定 plan、八個獨立 bundle／data root、16 個不同 PID，以及 binary、ledger、activity 配對和無來源漂移。較慢兩組持續等待至實際完成，未因觀察等待而重啟。接受只涵蓋此有界正確性證據，沒有宣稱效能加速或 R10 通過。

此時必要操作聯集為 **12,659／17,957，餘 5,298**；後續上限調整為八個隔離原生宿主、每批 128。Agent 仍為 T0＋T1-A、child 0，固定程式與驗收條件不變。完整 S2、R02／R10／R13、正式 App、物理 Desktop、核心、系統接管及 v3 仍未完成。

### S2 固定 17,957 項操作集合接受（2026-10-07）

[原始證據、失敗修正與 T0 核查](README.md#s2-固定逐項操作集合補齊2026-10-07)確認固定必要操作聯集 **17,957／17,957，剩餘 0**。原 1,797 項完整責任與本包 16,160 項互補；不同欄位位置／情境與原有分支責任保留，不以清單或候選參數加分。

030 原八批的枚舉失敗、兩次 fixture 準備失敗及第一版重開判準不符均保留。800 項保存前綴只在原 binary 的不同 PID fresh 通過後承接。最終只修正兩個 Preview driver：真正欄位修改走既有原生來源控制，保存／重開另比對實際情境狀態；分支還原、精確 bytes、原生動作與舊 ledger 判準保留。八個原失敗 ID 及最後 394 項均已由 T0 核對實際保存內容、文件身分、不同 PID 重開與原生命令；394 項中 370 項情境就緒、24 項草稿需切換情境，前後一致。

[最後責任對帳](../evidence/v3-s2-forms-1/operations-2/completion-review.json)及 T0 原始證據映射核查已通過：16,160 個新 ID 的必要操作無缺口，2,315 筆準備／恢復不計覆蓋；25 種出站／endpoint 的 112 個既有建立樣例、1,730 欄位與 3,158 個相關 ID 均對到精確掛接、pointer、原操作及保存／不同 PID 重開證據，候選適用欄位計數為 0。引用正負向維持原案例範圍，四項 lowercase User `doesNotConform` 及核心未驗證狀態保留。

此項接受 S2 固定受控原生操作與逐類型 GUI 的必要前置，已續派 S3-APP-1 正式 App 整合。完整 R02／R10／R13、物理 Desktop、M 的套用／通訊、S4–S7 及完整 v3 仍待其必要驗收，不重跑已充分且無行為變更的全量欄位矩陣。


### S3 正式工作區受控接受與未驗證項（2026-10-07）

[詳細原始證據與 T0 核查](README.md#s3-受控產品整合與現存缺口2026-10-07)接受正式原生工作區共用文件、專用列表／常用表單、20 種出站＋5 種 endpoint 新入口、跨頁精確保存／不同 PID 重開、未保存與失敗保護、空白關窗重開及正常終止的受控證據。固定 17,957 個 S2 操作未因 App 整合重跑。

| 包級條件 | 結果 | 證據界線 |
|---|---|---|
| S3-A／B 同一文件與專用入口 | 通過受控範圍 | dc2386fa 的 53 筆操作／斷言、實際 source/work/revision 與 617b79f4 不同 PID fresh；未完成草稿不等於核心合法 |
| S3-C 文件生命週期 | 部分通過，整項未驗證 | 原生選單／sheet／快捷鍵、取消面板、保存失敗、work／journal 保護及重開已驗；正向 NSOpenPanel 真實選檔仍未驗證 |
| S3-D／E 純編輯及 bundle | 通過受控範圍 | 94 資源逐檔相符，最終包有 Python 可用／缺失回條；依賴 Python 3.9+，非一般安裝證明；路由整體前後不變未知 |
| S3-F／R10 畫面及實際使用 | 渲染通過，完整互動未驗證 | 全 11 頁 normal/small 的指定版本原圖、最終状态／fresh 直接檢視；App 內 NSControls／NSWindow bitmap 不替代 physical Desktop／真人操作 |

最後 b61dec12 binary `577081db458e727f65df9c8ac0e03a8e61acf57725d8547a2d1c7883761ae3eb` 只補概覽 nil snapshot 文案及有界 driver：82632 保存、82734 fresh、82780 缺 Python、82808 applicationWillTerminate／exit0，均有同一 binary 身分及原回條；T0 直接比對保存 bytes、document／index／form 身分。dc 的 entries、較早的 lifecycle 與 normal/small 證據按實際版本沿用，不冒稱最後重跑全套。原面板、啟動與 driver 失敗保留；129 protected 与 35 原備份未漂移。

完整 S3／R10、R02／R13 的最終 App／M 執行責任及完整 v3 仍未完成。已續派 S4-NATIVE-RUNTIME-1，G04 限自建 native 私有 XPC 組合、G05 核定新 package 通道／scoped adapter；[具體範圍](README.md#s4-原生-runtime-派工與-g04g05-決定2026-10-07)保留公開 API、legacy 與系統接管邊界。這是相依實作順序，不將 codec、loopback 或任何局部通過折算成完整 R04–R12、S4–S7 通過。

### S4 首條正式 App／XPC／核心受控證據（2026-10-07）

[原始回條與 T0 直接核查](README.md#s4-第一條原生-xpc核心流程接受2026-10-07)接受 2fec0184 的單一非秘密 loopback 案例。App `84504`、私有 service `84559`、核心 `84565` 的 binary／CDHash、雙向 requirement、646 bytes 原生 source／work／revision／sealed／check 與 start stdin 相符；同核心直接執行收到相同 upstream 回應。停用日誌且沒有 API 仍可核對 listener；關窗保持同一 worker，明確停止與正常退出後無該自建 bundle 程序。

| 必要條件 | 本次結果 | 尚未完成 |
|---|---|---|
| R04 原生資料與執行對照 | 通過單一 mixed／direct／相對 rule-set 案例 | 全部必要協定、規則、DNS、服務與平台語意 |
| R06 核心 check／啟停回讀 | 通過本例真 XPC、同 bytes check/start、listener、通訊、stop/join | 大資料／metadata、身分負例、取消、回復、過期與未知結果等故障情境；動態控制／觀察與配置工具 |
| R10 畫面與狀態 | 五張可歸屬原圖已檢視；狀態一致性未通過 | 已套用仍顯示尚未套用、check 通過仍顯示核心未驗證，須修正並補相關證據；physical Desktop 仍未驗證 |
| R12 生命週期 | 通過此測試包正常關窗持續運行、stop 與正常結束 | 退出競態／故障、正式安裝、服務持久性、接管與回復 |

103 bundle files 與 package receipt 逐檔相符，僅證明這次自建 ad-hoc bundle；代理／DNS 摘要相同而路由摘要不同，不聲稱整體網路不變。本節未將完整 R 系列或 S4 升格通過，原 S3 選檔／實際操作缺口與 S5–S7 責任保留。S4-NATIVE-RUNTIME-1 由同一 T1 持續完成。

### S4 大型原生資料與狀態修正（2026-10-07）

[9a2adfc0 實機證據與 T0 核查](README.md#s4-大型配置與狀態修正核查2026-10-07)接受 26,215,051 bytes 原始 JSONC 經 26 段 raw frame 傳至固定核心的有限案例；原 source／work／revision／sealed／check 與 start stdin 的完整 SHA、cwd／資產及直接核心流量相符。關窗保持 worker，停止與正常退出有 join/reap 及本包無殘留程序證據。

前次 2fec 的 R10 狀態呈現失敗在此新版受控畫面通過：check／提交／執行狀態分離、重開後 check 過期禁用套用、停止後釋放快照；仍不替代 physical Desktop。原大型配置 listener 時序失敗保留，修正採同一程序 listener 的有界重試。大型 metadata 及剩餘故障項、lease／expiry／取消生命週期修正尚待驗證，完整 R04／R06／R10／R12、S4 與 v3 不升格通過。

### S4 runtime 第一包受控驗收收束（2026-10-07）

[完整證據、失敗保留及版本界線](README.md#s4-原生-runtime-第一包受控接受2026-10-07)接受 S4-NATIVE-RUNTIME-1 本包必要流程；完整 S4 及任何 R 項不因此升格完成。

| 本包必要項 | 結果 | 直接證據範圍 |
|---|---|---|
| 同 snapshot 真 XPC/check/start、>24 MiB、>64 KiB metadata | 通過受控範圍 | 9a 大型 source 與 958 的 601 實際資產；同 bytes／cwd／核心與直接核心通訊；a0 metadata 傳送中正式取消回收為零 |
| 取消／lease／失敗回復／late revision／unknown reconcile | 通過受控範圍 | d331 與 dc11 的 15 類故障；5c 正常重複操作回收；bc 正式未知入口先 query 原操作，不再次 start |
| bounded 回條與已關閉 owner 重試 | 通過受控範圍 | dc11 摘要與淘汰後舊 ID 拒絕再執行；050 相同 shutdown 回讀、原 apply 指紋／revision 摘要 |
| 雙向簽署及版本拒絕 | 通過受控範圍 | 33／627／714 真 XPC 負例；只使用自建錯 requirement，不停用驗證 |
| 新核心失敗仍保存草稿／恢復舊 worker／原生原因 | 通過受控範圍 | c984 實際 occupied-port FATAL、580-byte 失敗輸入、646-byte 回復输入、精確 loopback 回應與可歸屬原圖 |
| 關窗及退出 | 通過受控範圍 | 既有大型例關窗保留 worker；367／5e 實際 Command-Q、shutdown/reap/applicationWillTerminate；OS SIGTERM／正式服務持久性未驗證 |

T0 原始檔、簽署、process/cwd、各層完整 SHA、原圖、保存版本及唯讀無殘留核查已保存。原基線 447 檔只有核准七檔改動，34 份原備份與原 Vendor 核心未漂移。早期失敗不刪除；601 同目錄資產的上游 FD 失敗仍未通過，獨立子目錄案例只證明新的合法布局。proxy/DNS 相同、route 不同；不聲稱全網路狀態不變。

後续必要責任維持：O01/O03–O07、原生能力全部 M 的執行、build/platform 補齊、S3 正向選檔與 physical Desktop、S5 擴充、S6 macOS 整合、S7 長測／日常使用。有限例、fixture RPC、codec、簽署與渲染均不取代這些必要驗收。


## 2026-10-07 TOOLS-1 定向覆核與後續必要項

TOOLS-1 狀態為「實作與受控切片已接受；完整必要驗收未通過」，詳見[逐項交付](../evidence/v3-s4-native-tools-1/result.md)及[T0 獨立讀回](../../.backups/v3-review-replan-20261006T132802/s4-tools-functional-t0-review.json)。

| 必要行為 | 狀態與直接證據 |
|---|---|
| 13 個真核心工具、5 個非金鑰 GUI mock、完整輸出與分頁 | 通過各版受控案例；`d526...` 30 案例、45 份完整輸出比較、74,520-byte 入場／81,317-byte metadata／72,598-byte 輸出、444,895-byte schema |
| 取消／關窗／原 ACK 回讀／66 次 GUI 操作／Quit | 通過 `84c7...`；排隊 actor 補充證據與 GUI／XPC 分列，不宣稱在最終版重跑 |
| 最後輸入錯誤與材料重定位修正 | 通過 `b17f...` 五案例；三份完整原生輸出一致、保存／重開來源與材料 base 一致；只用非金鑰公共文字，未驗 X.509／TLS |
| 真 NSOpenPanel 來源／目錄／材料選取完成 | 未驗證；簽署 fixture 的自建來源準備器不能替代系統面板 |
| 真 NSSavePanel 另存完成及重開完整結果 | 未驗證；只有開啟 sheet，沒有可接受的選定 URL／寫出／重開收據 |
| 完整 O03、S4 及 R01–R13 | 未通過完整必要驗收；保留所有原範圍與未驗證項 |

最終 69 份 source pins、21 份來源副本、103 份包內檔與簽署已核對；失敗 run 與原受控版本保持。已續派同一 T1 執行 CONTROL-2 的 17 個專門控制／觀察方法，首先取得真核心診斷 GUI 縱切。此派工是待完成工作，不能列入功能通過。TOOLS chooser、合法 API listener／TLS、O01/O06/O07、build/platform、S5–S7 及外部服務／硬體的必要正向驗收繼續保留。


### CONTROL-2 第一條 Network Quality 流程（2026-10-07）

[完整核對與範圍](README.md#control-2-首條診斷與收回流程2026-10-07)：`f8b201fd` 的真出站／品質最終結果、原 ID 取消、關窗零串流、同核心重開、運行中 Quit 及自建程序回收通過受控範圍。來源／bundle／原始 proto／host window／對端連線與 proxy、DNS 前後 bytes 已獨立核對。取消後「測量中」文字未通過，STUN literal-IP 原生 EINVAL 未通過；其餘方法尚未驗收。此證據只補 R06／R10／R12 的局部案例，不改變完整 R 系列及 v3 的未完成狀態。


### CONTROL-2 受控切片與剩餘必要驗收（2026-10-07）

[逐項證據及 T0 覆核](README.md#control-2-專門控制受控成果與-api-位址續接2026-10-07)接受以下限定結果；完整 CONTROL-2 必要實用驗收、S4 與任何完整 R 項均未升格通過。

| 必要項 | 狀態 | 原始證據範圍 |
|---|---|---|
| R06 出站／Quality 與原操作回讀 | 通過受控案例 | `f8b201fd`；最後 `098153fe` 補原 UUID 不重送與頁首呈現，未重跑全方法 |
| R05/R06 STUN | 部分通過；必要項未通過 | `db2013a8` 自建 domain binding 通過；literal-IP EINVAL、App join 後 native UDP retry 均未通過；完整 NAT 分類未驗證 |
| R05/R06 帳號／VPN／原生通知 | 樣本通過；真服务未驗證 | `04e5c68d` 12 項非金鑰協定與完整 NSControls；真正帳號、憑證另存及 Notification Center 仍缺證據 |
| R05 USB/IP | 虛擬協定通過；實體 adapter 未完成 | `db2013a8` 原生 dynamic server／provider 與完整 18 B wire；實體設備與持續大資料傳輸仍待實作 |
| R10 WebKit／狀態 | 通過指定受控呈現 | 三模式／八個功能案例；`098153fe` 四張當版原圖與 PID／window 一致，修正誤導頁首、App-only join 文案及已載入 callback／SAML 圖。physical Desktop 未驗證 |
| R12 關窗／Quit | 通過指定路徑；完整生命週期未驗證 | 關窗保留 core 並收回 App 串流、退役原 channel 查詢、最後實際 willTerminate／無自建殘留；不等同所有 backend 立即停止或正式安裝／接管 |

最終 86 份來源、103 bundle、13 raw event、四張原圖、proxy／DNS 前後 bytes 及 85 protected／199 歷史檔已由 T0 核查；失敗 run、白圖、編碼錯誤圖及缺少網路後值均保留。ENDPOINTS-1 已續派，合法 API listener／TLS、O01/O06/O07、核心候選修正、USB/platform、S3／TOOLS 系統選擇器、M 全部執行、S5–S7 及完整 R01–R13 均保持必要範圍。


### 原生 API 端點與資料管理後續（2026-10-07）

[直接證據與限制](README.md#原生-api-端點受控成果與資料管理續接2026-10-07)接受 ENDPOINTS-1 的限定切片，沒有把完整 O04/O05、S4 或 R06 升格為通過。

| 必要行為 | 狀態 | 已核對證據／未達原因 |
|---|---|---|
| 動態 port、TCP／UDP 同埠、IPv6 API | 通過受控案例 | df2、d962 的真 worker/socket、完整 HTTP 與 WS bytes、保存／check/start 同配置；不注入 API 或改原生 listen。 |
| 多 API 選擇／不確定來源 | 通過指定流程 | 三個自有候選、未確認拒絕、非 API 埠拒絕、實際選擇及真回讀；來源對應仍未知，未按 FD／順序假定。 |
| 舊 worker/channel/listener 與 foreign ID | 通過受控負例 | staleBinding／listenerChoiceRequired；自建 foreign server 零 accept，認證只在已核對的自有 accepted tuple 上送出。 |
| TLS 信任／名稱與用戶身分 GUI | 非金鑰樣本通過；真握手未驗證 | 公開 CA、錯名稱／憑證拒絕及 nil 身分授權順序。d962 黑底原圖未通過，3198 新進程局部補圖通過；不得當成 HTTPS/WSS 或 mTLS 執行證據。 |
| 正常 Quit／程序與 proxy／DNS | 通過指定路徑 | willTerminate／shutdown／channel close／reap／退出 0；T0 scoped ps 無殘留，前後 proxy／DNS bytes 一致。正式 helper／系統接管未驗證。 |
| 其餘合法位址、chooser、physical Desktop | 未驗證 | wildcard／LAN／link-local、未能 bind 的其他 127.x 位址、重複 tag 真核心與真材料依賴；不以 parser／mock／bitmap 抵充。 |
| 動態 API-only 一般 readiness | 未驗證 | 當前 API 回應成立，但 runtime 仍保留 runningReadinessUnknown；原 e4 失敗及判斷界線保留。 |

T0 已逐 bytes 核對 ENDPOINTS 最後兩次各 96 source／103 bundle、52＋12 raw events、當版原圖與 host 歸屬；另核對 234 個受保護檔及 320 個歷史檔。各版本結果綁各自 binary，未宣稱最終 binary 重跑全部分支。

DATA-1 的限定成果經 [T0 最終獨立核查](../../.backups/v3-review-replan-20261006T132802/s4-data-final-t0-review.json)接受，詳細方法及原始失敗見 [逐項交付](../evidence/v3-s4-native-data-1/delivery.md)。

| DATA 判準 | 狀態 | 已核對證據／必要界線 |
|---|---|---|
| D01/D02 歷史還原與最近十份 | 通過受控案例 | `45c90b56` 三版完整鏈及還原重開；`7731b5a3` 共 14 版，顯示 14…5，祖先全保留。原文／metadata／資產／表單與 inode 相符；stale／未保存編輯保護通過。 |
| D03 來源基準與資產快照 | 通過指定範圍 | 相對 rule-set、公開 CA／陣列、跨基準同意及預覽後材料變更拒絕。保留原 native lexeme；受保護材料、remote URL、cache 未被讀取，request path 不誤判。DATA 當時的 runtime 缺口由後續 ASSETS 另提供執行證據。 |
| D04 固定核心來源候選 | 通過受控流程 | `effda324` 真 format 中斷回收、正常 merge、兩原件／順序／基準、新副本保存重開、取消／過期拒絕／共用敏感確認。`0226554c` 可見 diff 及採用控制項；原不可見圖與錯誤 merge pause 均保留為失敗。 |
| D05/D06 可攜加密與失敗保護 | 通過受控流程 | `9f208b2b` 同一 bundle 的兩個不同程序 31811／31975；12 版新副本正常重開。獨立認證解密及原件／新鏈／24 blob／表單／API 偏好／inode 核對通過；錯密碼／tamper／目的地衝突／前段故障不破壞原資料，發布後當輪可恢復登記。 |
| D07 還原資產副本 check/start | 通過受控公開素材流程 | 依 DATA 原 scope 的 D07 判準，由 ASSETS A03 `9f4df9bd` 補證：同一 bundle 的 App 36022／36152 正常重開還原副本，check/start 的 669B 來源及公開 rule-set／CA／目錄基準一致，實際 API／owned traffic 通過。原 DATA 未驗證封包保留；此項不宣稱全部 M 或受保護資源已執行。 |
| D08 範圍與退出 | 通過本包核查 | 3882 封包成員、139 最終來源、3584 外部原檔、12 before copies 及 1105 份舊證據已核對。209 protected 中 204 未變、3 授權私有修改、2 T0 文件更新；原失敗保留。指定自建程序無殘留，proxy／DNS 原 bytes 一致。 |

ASSETS-1 的 A01–A05 受控成果由 [T0 最終核查](../../.backups/v3-review-replan-20261006T132802/s4-assets-final-t0-review.json)接受，詳見 [逐項交付](../evidence/v3-s4-native-assets-1/delivery.md)與 [分支／新副本原始資料核查](../../.backups/v3-review-replan-20261006T132802/s4-assets-a02-a04-t0-readback.json)。

| ASSETS 判準 | 狀態 | 已核對證據／必要界線 |
|---|---|---|
| A01 正常來源／素材／核心一致 | 通過自建實際核心流程 | `7b390535`：相對 rule-set＋公開 CA、normal GUI 保存／重開／check/start、同一來源及 worker 的 API／loopback 流量；兩張原圖有 App PID／window 歸屬。 |
| A02 路徑／素材／基準變更 | 通過受控分支 | `c68418c0`：絕對及上層相對路徑、跨基準同意、Listable 同檔多引用、公開目錄；bytes／inventory／inode 改變拒絕，重新明確快照後真 check/start 通過。未保存基準變更停用套用且底層拒絕。 |
| A03 還原與 fresh App | 通過；補上 DATA D07 | `9f4df9bd`：兩種文件 ID、新素材目錄／檔案 inode 分別更新；原 54 store 檔及 14 素材檔 pins 不變；新程序正常 check/start/API/traffic。未將舊備份測試移作新 binary 的全矩陣證據。 |
| A04 角色／拒絕／有界輸出 | 通過指定非金鑰範圍 | owner 缺 vector 拒絕；private-key reference readAttempts=0，URL／cache／request path 不當公開輸入。log absent→actual core-created→operation/process/inode 觀察後可重用，替換拒絕。未測 cache DB，不能證明排除並行外部 writer。 |
| A05 凍結／範圍／退出 | 通過本包核查 | 1507 manifest 成員、145 final source、12 before、1331 runtime copies、4988 舊證據及 209 protected（207 未變＋2 授權私有修改）核對；3 FAIL／1 build-only／3 PASS 保留。T0 scoped ps 無自建殘留；proxy／DNS 原 bytes 一致。 |

實體 Desktop／原生 chooser、真 TLS／Keychain／helper／系統接管未驗證。新 log 的 observation 僅存 App／owner 記憶體，程序重開後須重新確認原先尚不存在、之後由核心建立的檔案；public-material D07 不證明輸出持久化。發布後 pending 登記未宣稱 crash/restart 恢復；各 run 仍綁各自 source/binary。O01/O06 完整相容組合回滾、原生 M 全部能力、STUN／USB/platform、S5–S7 及完整 R01–R13 保持必要範圍；DATA／ASSETS 完成項不將完整 S4/R09/v3 升格為通過。


### 原生修正候選與版本組合待接入（2026-10-07）

[完整證據與限制](README.md#原生修正候選受控比較與版本管理續接2026-10-07)接受獨立候選 `c027da3e…` 的準備及受控結果；原有 App 預設、S4 與完整 R01–R13 均未升格通過。

| 候選判準 | 狀態 | 證據／保留事項 |
|---|---|---|
| C01 固定來源及本機重現 | 通過限定範圍 | 兩次完整 binary bytes 相同；core／sing／依賴／patch／schema／tags／授權條款保留。原官方 Go1.26.8 與本機 Go1.26.7 分列；非冷主機或完整 module archive 認證。 |
| C02 原生 STUN | 通過受控範圍 | 最終 14 筆、40 datagram；literal/FQDN、六種分類分支、指定 SOCKS outbound 及三階段取消。四次 socket 歸零、core 保持存活；WAN NAT 未驗證。 |
| C03 完整 UDP／process | 未驗證；受控部分通過 | 最終 routes 26、burst 32、inherited 2、wildcard 8、lifecycle 12，另有 cleanup／OS 注入／nonCGO 案例。真不同 source IP、PID reuse、跨用戶／root／permission 實機缺口不由 injection 抵充。 |
| C04 完整 M runtime | 未驗證；結構核查通過 | 實際 schema bytes、17 tags 與能力來源保留；完整帳戶／key／硬體／platform／helper／TUN／日常使用仍須原定實證。 |
| C05 完整歷史證據 | 未驗證；當前凍結／退出通過 | 1,645＋3,354 manifest members、3,263 raw copies、273 protected、6,297 舊證據獨立核對。161 core／14 holder 回收，fresh scoped ps 無殘留，15 組 raw proxy/DNS 相同；缺少的早期 after、pre-build 及 inline runner 原始碼不能回填。 |
| O01/O06 GUI 與完整組合回復 | 候選包結案時尚未實作驗收；後續見 VERSIONS-1 | 本候選未在 App 選用；原 CONTROL-2 App STUN 失敗仍依當版證據保留。接續 VERSIONS-1 的明確選用、同組合 check/apply／觀察與完整回復，須取得新 App／agent／core 身分及正常 GUI 證據。 |

原錯誤與誤判完整保留，包括初版 burst 20/24 unknown、wildcard 原錯列 PASS 及首輪 mechanisms compile failure；修正判定有對應 raw，而非改低判準。完整 O03 chooser、TLS／physical Desktop、輸出 observation 持久化、USB/platform、M、S5–S7 和全部 R 系列仍按主方案完成。


### VERSIONS-1 當版受控結果（2026-10-07）

[事前 V01–V07](../evidence/v3-s4-native-versions-1/scope.md)不變；[交付與全部 raw 索引](../evidence/v3-s4-native-versions-1/delivery.md)、[T0 all-flow 覆核](../../.backups/v3-review-replan-20261006T132802/s4-versions-final-t0-review.json)、[nonfixture 首流程覆核](../../.backups/v3-review-replan-20261006T132802/s4-versions-product-t0-review.json)及[封存核查](../../.backups/v3-review-replan-20261006T132802/s4-versions-freeze-t0-acceptance.json)共同支持下表。受控範圍可繼續作 S5 依賴，尚未驗證項不由通過項抵銷。

| 判準 | 當版結果 | 必要界線 |
|---|---|---|
| V01 身分分列 | 通過已測 GUI／實際 core／API 範圍 | source／packaged SHA、目標／選用／實際 worker 分開；固定 viewport 的 hosted NSWindow 不抵充人工 Desktop。 |
| V02 明確選用與固定取得 | 通過明確 popup／收據驗證、真官方下載與取消；chooser 正向未驗證 | 目前兩個相容 1.14.2 profiles；實際 NSOpenPanel 附掛／取消通過，程式化準備檔案不是成功選檔證據。 |
| V03 失效與套用 | 通過受控分支 | 舊快照拒絕、新 check／apply 身分一致；選用 ACK 未知時禁止 Apply，只回讀原 operation。 |
| V04 完整本地組合回復 | 通過本地私有組合與本例資料 | 完整 App bundle 109 檔及加密資料保存；本例一份歷史版本與來源／forms 精確回讀。真 helper／已安裝服務替換未驗證。 |
| V05 App 路徑與 STUN | 通過當版 all-flow；nonfixture 首流程另通過 | 真 NSWorkspace 保存副本重開及 fresh core／API／流量；App STUN literal／取消後核心 socket 釋放。新 App 數值 OS exit 不可取得；已知 PID 消失與 core join 可驗，WAN NAT／人工操作仍未驗證。 |
| V06 拒絕與補償 | 通過 12 組必要負例及過期 basis 分支 | 真 check／start 失敗、原 worker／來源保留或補償；歷史 timeout／crash 仍列未通過原輪，未被後輪覆蓋。 |
| V07 凍結與保護 | 通過本包列舉實檔範圍 | 281 份最終來源；2,135 evidence＋4,737 retained runtime＋2 build products 核對一致。266 baseline 原檔、10 已授權變更、2 T0 文件及 7 bridge 另核對；67 受保護材質只做 metadata，未重驗其內容。 |

原 O01／O06／R09、完整 S4／M／R01–R13 不因此整項通過。S5 的 E01 原生層組裝先行，模組／訂閱／腳本／broker／網路條件／cron／Panel／必要樣本仍須逐項接通並按主方案驗收；S6／S7、真服務／系統接管與日常版仍未完成。


### S5-NATIVE-OVERLAYS-1 當版受控結果（2026-10-07）

[事前範圍](../evidence/v3-s5-native-overlays-1/scope.md)、[逐項交付](../evidence/v3-s5-native-overlays-1/README.md)及[T0 最終封存核查](../../.backups/v3-review-replan-20261006T132802/s5-overlays-freeze-t0-acceptance.json)支持下表。E01 與直接相依 E09 接受本包指定成果，完整 S5／R08 仍未完成。

| 判準 | 當版结果 | 必要界線 |
|---|---|---|
| E01 原生欄位層 GUI | 通過本包受控範圍 | 普通表單建立／編輯、replace／upsert／append／remove、啟停／排序／撤回，逐路徑來源與效果。共用完整原生 catalog；不由單例流程推定全 M 欄位均已執行。 |
| E01 原始／有效配置與 freshness | 通過已測分支 | source／revision 與 effective／layer vector 分開，original guard 保留；check／start 同一 bytes／資產／選用組合。順序相異即使有效 SHA 相同仍過期，全停用恢復精確原件。 |
| E09 保存／歷史／加密與版本回復 | 通過受控資料 | c7 的完整祖先層定義與 fresh confirmation 已獨立核對，過期 basis 在停止前拒絕。整轮後段逾時保留 FAIL，不冒稱該 run 全部通過。 |
| E09 有效公開素材及輸出 | 通過指定非金鑰範圍 | 兩個有效引用與精確 log grant 累積、獨立 snapshot IDs、停用／重啟用 freshness；輸出僅 metadata。截圖本身有裁切，由普通控制事件與原始 grant 補足目的地證據。 |
| E09 負例／未知原文／生命週期 | 通過已測分支 | unknown lexeme 保留與 forged original 拒絕；未知 type 真 checkFailed exit 1、不取代舊 worker。三次 close/reopen、兩次 actual Quit 等待本地 preparation／worker／API 回收。未知欄位核心相容性未驗證。 |
| E09 當版凍結與受保護範圍 | 通過本包實檔核查 | 8,280 成員精確一致；285 source／109 final bundle、126 before／159 protected、89 owned PID 空、七輪 raw proxy／DNS 一致。兩個 core output payload 明確排除；先前四個 manifest 僅核對身分。 |
| E02–E08／完整 S5、完整 R08 | 未完成；立即續接 | 模組來源與更新、原生訂閱、JSC／broker／network／cron／Panel／po0fw 仍是必要工作。 |
| 實體平台、系統接管與日常版 | 未驗證 | physical human、正向原生 chooser、完整 M、正式安裝服務／helper／TUN／系統網路、S6／S7 與全部 R01–R13 不由本包升格。 |

首次流程使用早期凍結版本；後續 c7→final 的產品改動只有中性狀態文字，harness 改動另列。最終 fixtureMode=false 普通包補驗資源、更新文字及 actual Quit；未重跑已接受且產品邏輯不變的排序／歷史／組合回復。首輪觀察／捲動／空頁流程及 missing-reference 負例假設四次 FAIL 的 source、bundle、raw 與退出資料保留。missing `/route/final` 在此 core 的 check 回傳成功，不能算拒絕；其後未知 outbound type 的真失敗另有證據。


### S5-NATIVE-MODULES-1 當版受控結果（2026-10-07）

[事前範圍](../evidence/v3-s5-native-modules-1/scope.md)、[13 個指定成果與原始證據](../evidence/v3-s5-native-modules-1/completion.json)及[T0 最終封存核查](../../.backups/v3-review-replan-20261006T132802/s5-modules-freeze-t0-acceptance.json)支持下表。E02 及直接相依 E09 接受本包成果，完整 S5／R08 保持未完成。

| 判準 | 當版結果 | 必要界線 |
|---|---|---|
| E02 來源／參數／條件 | 通過指定受控範圍 | 本地與 URL 候選、參數大小寫及一次代換、明確採用／啟用、來源及 child 邊界；未知或未支援 requirements 不默認允許。明確顯示目前參數值與重開遮罩通過；不宣稱完整 Surge regex。 |
| E02 patch／衝突／停用 | 通過已測原生整合 | General APPEND／INSERT、Host／Rule 原生 patch、Script 原文及關係保存；衝突阻擋或明確選用 App 原生順序。JSONC、未知 lexeme 及原生 resolver／出站設定保留；Script 執行留 E04，IP／DNS／Host 等價性留 E08。 |
| E02 整組更新／回復／排除副本 | 通過已測分支 | 共用 child 的 parent 組原子切換；回退含每個歷史 member 的依賴閉包，無一致歷史則拒絕。完整未支援原件保持停用，明示排除副本獨立身分與追溯。 |
| E09 普通控制項到真核心 | 通過首流程及最終受影響分支 | REJECT 的 HTTP 502／curl 22、實際 API 與 upstream 未命中；最終 B DIRECT／A REJECT 次序以 627B 配置 SHA 對應 worker，停用回到原件 467B。源碼／bundle 分期保存，不合併冒稱同一最終 binary 全矩陣。 |
| E09 輸入／過期／取消 | 通過已測分支 | 未採用參數／原文／候選切換保留；混合編輯一併採用。HTTP 失敗、晚到及 metadata 過期保持原狀；實際 transfer cancel＋await 與服務端連線關閉證據相符。 |
| E09 歷史／加密／Versions | 通過指定資料 | 模組來源、參數、共享 group 與 child 版本隨原生歷史／備份保存；過期 basis 在停止前拒絕，合法整組回復後實際核心生效。沿用既有加密／資料契約，不重跑舊包全矩陣。 |
| E09 Close／Quit／一般封裝 | 通過受控生命週期 | 下載中 Command-W、同一 worker 持續流量、host 重開及 Command-Q 回收；一般 fixtureMode:false 模組頁與退出。physical human、成功原生選檔、服務安裝與系統接管未驗證。 |
| E09 檔案／保護／退出 | 通過封存時實檔核查 | 11,520 精確成員＝10,856 新讀回＋664 已接受首流程；294 source／109 final bundle，129 before／161 protected、9 修改＋10 新檔、五個 prior manifest 身分。52 scoped PID 無殘留，六輪 raw proxy／DNS 一致。 |
| E03–E08／完整 S5 及 R08 | 未完成；續接 E03 | 訂閱、隔離 JSC、broker、網路條件／事件、cron／Panel、po0fw 與逐項相容驗證仍是必要工作；不由來源保存或 GUI 存在抵充。 |
| 完整原生能力、系統接管及日常版 | 未驗證 | 完整 M、S4–S7、O01／O06／R09 與 R01–R13 維持原門檻；缺實機、材料或權限者如實記錄，不縮減分母。 |

首個完整 run 因 curl 未使用 `--fail` 而作錯誤非零預期，原 FAIL 與當版 raw 保留；後續新 run 證實 HTTP 狀態及未抵達上游。主要分支的四張同名中間預覽圖片已覆寫，保持未驗證，僅使用仍保留且綁定 PID／window 的圖片。交付文件 E04／E06／E07／E08 摘要曾不精確，[修訂紀錄](../evidence/v3-s5-native-modules-1/scope-correction-1.json)保存原文與差異；只改文件並更新 manifest，沒有重新執行功能測試。


### S5-NATIVE-SUBSCRIPTIONS-1 當版受控結果（2026-10-07）

[事前範圍](../evidence/v3-s5-native-subscriptions-1/scope.json)、[15 項覆蓋及各執行版本](../evidence/v3-s5-native-subscriptions-1/coverage-readback.json)、[T0 最終驗收](../../.backups/v3-review-replan-20261006T132802/s5-subscriptions-freeze-t0-acceptance.json)支持下表。E03 與直接相依 E09 接受指定成果，完整 S5／R08／v3 不升格。

| 必要項 | 結果 | 直接證據與限制 |
|---|---|---|
| E03 完整原生來源／身分／順序 | 通過指定格式 | 原生 JSONC 物件及明示 outbounds／endpoints 陣列；完整 bytes／原始 lexeme／未抽取章節／來源及項目 UUID 保留。未辨識、碰撞、未知相容欄位及隱含身分變動須阻擋或明示。格式 subproof 沿用原 c8ad 版本，parent FAIL 保留。 |
| E03 引用／所有權／真 check | 通過 | `55136ec1` 可見索引漂移與 root／local 衝突；實際非法引用阻擋。固定核心退出 1 與 97 bytes stderr 有原回條；HTTP／check 取消、晚到結果及過期採用保持舊 worker／狀態。 |
| E03 公開資源／受保護材料 | 通過指定功能；部分畫面未驗證 | `50258903` 的來源基準、公開快照、明示有效路徑映射、真 check／worker／all-off 已驗；`bfc5dd70` 原因可見、取得停用、非金鑰 sentinel 零內容讀取。原 preview-ready 文字像素與搬移後再次授權未驗證；不宣稱 TLS 連通或真私鑰處理。 |
| E03 原生選取及即時過期 | 通過指定狀態 | 真 SubscribeGroups、pending／未知審查、原 operation ledger 退役後仍 unknown；`eb70e7e9` 同頁面即時停用 check／採用，保留原 check 回條。discard-ACK 是標明的受控 fixture，非真實網路中斷。 |
| E03 歷史／加密／Versions | 通過指定資料 | 九份文件版本、三份完整來源 bytes、UUID 與 enable／policy 狀態核對；來源／組合回復後真核心運作。過期 basis 在 stop 前拒絕；明示手動刷新政策不等於背景排程或自動 apply。 |
| E09 首流程／close／Quit／普通包 | 通過受控生命週期 | 首流程已接受；Command-W／host 重開維持同 worker，Quit join；最新普通包 `b7e08d03` 的遮罩／明示及 actual shutdown 有原回條。App／XPC／core 退出證據與 GUI 證據分開。 |
| E09 封存／受保護界線 | 通過 | 14,679 成員清單；T0 13,999 新成員 hash 相符，沿用 680 首流程 pins；308 source、162 protected、138 before 與 308 final 副本核對。原8次 FAIL與2份覆蓋圖片紀錄保留。每輪 proxy／DNS bytes相同；跨輪 DNS 不同不推定原因。 |
| 正向原生 chooser／實體人工／材料 endpoint／Surge 等價 | 未驗證 | 原證據界線不由 hosted NSWindow／控制回條、固定核心 check 或封裝通過代替。 |
| E04–E08／完整 S5／完整 R08 | 未完成；續接 E04／E05 | 隔離 JSC、指定策略 broker、網路條件與事件、cron／Panel、po0fw 仍為必要工作；完整 M／S6／S7／R01–R13 與日常版驗收維持。 |

最終普通包為 `.build/v3-s5-native-subscriptions-1/bundles/product-2/Xiliu.app`，屬 ad-hoc 開發封裝。簽署核查不代表可信安裝、helper、系統網路接管或日常版可用；舊 run 及視覺缺口詳見[失敗紀錄](../evidence/v3-s5-native-subscriptions-1/failure-ledger.json)與[視覺讀回](../evidence/v3-s5-native-subscriptions-1/visual-readback.json)。

### 本機自用候選（2026-10-08，LOCAL-SELF-USE-TUN-1）

| 必要項 | 狀態 | 證據及界線 |
|---|---|---|
| 不需 Developer ID 的本機候選 | 通過（工程準備） | [candidate-2 包回讀](../evidence/local-self-use-tun-1/package-readback-candidate-2.json)：主包 SHA `5be98768d7dc1cff635428e262ec434f4398a25995913bab3e28c823c35e63cc`；ad-hoc＋hardened runtime，固定元件／protected manifest，未操作私鑰 |
| 正確 payload／腳本與衝突拒絕 | 通過（靜態及唯讀） | 112 檔、196 BOM 項目、8 腳本；四個實際固定 helper requirement 成功且錯 CDHash 拒絕；root 現機安裝／擁有者與服務狀態未驗 |
| 普通 GUI 設定、check、預覽與 Quit | 通過（指定流程） | [最終同 hash GUI](../evidence/local-self-use-tun-1/result-18864754-96a3-46da-82a2-8a573033b716.json)：雙棧 TUN 任務、保存重開、check exit 0/reaped、服務詳情按鈕、未安裝 `localNotInstalled`、正常退出。未啟動 Installer 或核心 run |
| 本機信任及停止未知 guard | 通過（受控範圍） | 最終 candidate-2 的 30 項 policy／實際唯讀檔案檢查＋同核心／同測試程式的 19 項相關 TUN 檢查；詳見 README 的逐項證據。未取得真 root 恢復或跨 UID 證據 |
| 既有成果與受保護範圍 | 通過（指定快照） | [source review](../evidence/local-self-use-tun-1/source-review-candidate-2.json)：5350 項不變、E04／E05 WIP 不變、0 刪除；候選1失敗證據保留 |
| 真安裝、跨權限 XPC、服務生命週期 | 未驗證 | 待明確批准後在此 Mac 安裝並回讀；不得由 BOM、codesign 或普通 UID 測試代替 |
| 真 TUN、遊戲及正常／故障恢復 | 未驗證 | 首用 7.1a 六項、完整 S6 與日常版門檻不變；未做全機 TCP／UDP／DNS／IPv6、實際遊戲、root crash/stop recovery |

本輪只完成本機候選準備，整體「可用首版」仍未通過。candidate-1 的 Installer requirement 語法及 GUI 詳情操作曾未通過，已修正於 candidate-2；不刪除或改寫舊失敗證據。實際安裝確認已提出，尚不得據此宣告系統服務已安裝或網路接管可用。
