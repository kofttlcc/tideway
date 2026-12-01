# 逐鍵能力目錄（產品實作與驗證邊界）

> **2026-10-02 範圍更新：** 本表保留原有實作能力與驗證邊界，不代表 sing-box 全部功能。依[主計劃 v3](../plans/2026-09-10-macos代理App開發計劃.md)，後續須在本目錄補齊固定版本原生類型、欄位、條件分支、OS／build／平台適配、GUI 與 runtime 證據；現有白名單及未映射拒絕不能作為新版完成率分母。此輪未修改程式或新增執行證據。

基準：Surge Mac 6.9.0/12250 語意；sing-box 1.14.0 固定 binary/schema；本機 macOS 27。**目前没有 root 配置提交介面，任何匯入內容均不能送入 root 核心。** 下表的「支援」只限所列驗證層級；產品已有 GUI／IR／compiler／runtime，正式 helper 與 GUI 常駐互動 gate 尚未通過。更新於 2026-09-11。

## 模組與來源合成

| 鍵／語法 | 本批支援／預設 | 轉換與診斷 | 測試定位 |
|---|---|---|---|
| JSONC object/array/string/number/bool/null | CST、原文及 value span；註解、trailing comma可讀 | leaf edit只改對應bytes；重複鍵/無效JSON/超深/UTF8錯拒絕；未知鍵保留 | native: lossless JSONC / malformed grammar |
| `#!arguments`／`{{{name}}}` | 字母/數字/底線、case sensitive、預設值 | 單次代換後重新parse；缺參數/多行值/再次插值拒絕 | native: module replacement |
| `#!name/desc/category/author/arguments-desc` | 保留來源metadata | 不授予執行權限 | native: source preservation |
| `#!system` | `mac` | 非mac阻擋；不冒充Surge環境 | ModuleCompiler |
| REQUIREMENT／inline `#!`／`//!`、未知directive/include | 保留原文，阻擋 | evaluator未完成，不先當註解刪除；CORE_VERSION不填sing-box版本 | native: platform directives / requirements |
| `[General] skip-proxy`／`dns-server` | EffectiveProfile 合成並映射 DNS／代理例外模型 | 單一前置%APPEND%/%INSERT%或覆寫；空值/混合operator阻擋；保留原/新來源 | native: module list operators |
| `[General] ipv6` | source Boolean覆寫 | 只接受true/false；未轉為已驗證TUN能力 | ModuleCompiler |
| 其他General鍵 | 保留，阻擋 | 未列入此批能力 | ModuleCompiler |
| `[Host]` | exact ASCII hostname→literal IPv4/IPv6清單的source合成 | wildcard/alias/resolver/block不冒充domain_suffix；Host 映射進 core DNS；真核心命中無上游查詢已驗 | native: Host literal / IP boundaries |
| `[Rule] DOMAIN/DOMAIN-SUFFIX/DOMAIN-KEYWORD/IP-CIDR/IP-CIDR6` | module source解析/置頂，保持順序 | 已產生 route IR；module policy 僅允許 DIRECT/REJECT | native: rule insertion / external policy |
| Rule `no-resolve` | 預設阻擋 | po0fw必要範圍擴充待答覆、受控DNS/路由驗證未做 | fixtures/po0fw/po0-firewall-whitelist.sgmodule |
| `REJECT-TINYGIF`、其他policy、Proxy/Proxy Group、CA、MITM/Rewrite/其他section | 本批阻擋整個module | 不偷偷套用已認得部分 | native: unsupported module atomic |
| 多模組同位置 | 預設阻擋歧義 | 使用者明確選nativeExplicit時依陣列順序逐個前置（後者優先），標App差異；不宣稱Surge優先序 | native: multiple module ambiguity |
| Host/Script/Panel同名衝突 | 明確阻擋 | 未任意選勝者或刪來源；Host不區分DNS大小寫，Script名保留大小寫 | ModuleComposer |
| `[Panel]` in module | 預設阻擋 | 原Surge module支援待驗；本App擴充待使用者答覆 | ModuleCompiler.panelExtension=false |

## Script 宣告、執行與時間

| API／欄位 | 已實作層級 | 差異／未完成 | 測試定位 |
|---|---|---|---|
| type cron/event/generic | parser、worker注入由host提供 | 已有 GUI 與 runtime scheduler；其他 hook 阻擋，真實所有事件未驗 | ModuleCompiler / JSC fixture |
| script-path | 必填、加密來源與固定 SHA；有效快取才可編譯 | 本機／URL 候選、手動採用、固定主／子腳本成組回復已接入；GUI 點選待驗 | fixtures/po0fw/provenance.json |
| engine=jsc/auto/webview | jsc; auto明示固定JSC；webview拒絕 | 無fetch/crypto/DOM/require；不是WebView | JSC absent APIs |
| timeout | 預設5秒；宣告0<秒≤300 | App限制；外部supervisor終止同步無限迴圈 | JSC infinite loop / no done |
| wake-system | false差異提示；true阻擋 | iOS-only，不新增Mac喚醒 | po0fw declaration |
| `$argument` | 未給時不存在；字串/物件可透過host輸入 | 原生 argumentRef／模組 secretArguments 已由 vault 讀取組裝 | JSC absent globals / po0fw |
| `$script`/`$network`/`$event`/`$input`/`$trigger`/`$cronexp` | 限定可注入globals；真實po0fw fixture | 事件 shape／menu trigger 已接；真實事件未全部驗收，不注入虛構 $event.data | JSC po0fw / observer |
| `$done` | 第一個結果生效，後续done/throw不覆蓋 | worker結果不代表外部操作成功 | JSC done first / done then throw |
| console.log | child→supervisor，bounded output | 原生回傳前遮罩及有界保留；全面敏感資料負例／長期輪替待驗 | output protocol |
| setTimeout | function callback，context內計時，最多4096pending | clearTimeout／setInterval不宣稱Surge JSC契約；timer上限300秒 | JSC promise timer |
| `$httpClient.get/post/put/delete/head/options/patch` | RPC＋broker；兩策略真core路徑PoC | system libcurl production transport 已接，TLS／redirect／cookie／encoding 全面行為待驗 | core-poc / parallel policy callbacks |
| HTTP options url/headers/body/timeout/policy/auto-redirect/auto-cookie | typed 校驗及 libcurl transport，未知 option 拒絕 | body16MiB、timeout≤300s為App限制；不能把mock當redirect/cookie實作證據 | script_supervisor.py |
| 指定policy | 只接受broker已知策略；auth_user認證保留在broker/core | 不透過改global selector實現；未驗所有協定/公網出口 | core-poc 兩並行出口 |
| persistentStore read/write | 同source默认key、explicit共用key、null刪除 | Python PoC 為記憶體；原生 encrypted store 已持久化並驗證重啟還原 | JSC shared/default store |
| notification.post | hostRPC；notification context 強制阻擋再通知；基本文字觸發本 App notification event | 真核心／沙盒 worker 驗證內容、FIFO、容量拒絕及睡眠清理；顯示 presenter 為測試替身，真可見通知待驗；額外非 undefined 參數拒絕，options／附件延後 | [notification-events.md](notification-events.md) |
| `$surge` | 策略／模式／Logbook 與非同步重測已映射；重測等固定核心完成、回 availablePolicyNames；停止／執行版變更取消 | 重測只驗 flat select/url-test；select 要求 HTTPS；nested unsupported、busy 空值與接近期限為 unknown；不是 Surge 相同演算法 | product-checks 真 HEAD／busy／cancel／11-member deadline；native-script-checks callback／timer／done／固定錯誤碼 |
| cron 5/6欄、名稱、range/list/step | Swift時間模型 | DOM/DOW同時限制採AND，明示App差異；runtime scheduler 已接，常駐 LaunchAgent 互動未驗 | native cron tests |
| DST／sleep／restart | 不存在時間略過、重複civil time一次；skip或catchup一次；clock rollback highwater | runtime 保存後 dispatch，正常 tick／取消已測；真睡眠／重啟長測未驗 | native DST/sleep/rollback/sparse |
| Panel cache/update interval | 開menu時可呼叫needsRefresh；失敗保留成功值和時間 | AppKit 子選單／按鈕已實作；開啟時按間隔更新，真選單互動未驗 | native Panel cache |

## 核心／IPC／網路模型

| 欄位／能力 | 本批證據 | 上線 gate |
|---|---|---|
| mixed listen/users/set_system_proxy=false | loopback authenticatedHTTP；拒絕錯密碼 | system proxy實際writer未完成 |
| services.api listen/secret/dashboard=false | 僅loopback；Bearer在memory | 原生 CoreAPI／ManagedCore 已實作；root helper 結構驗證未完成 |
| experimental.clash_api.default_mode | API mode必需；沒有external_controller | route／DNS compiler 已實作；Direct 模式快取真核心驗證，全面等價矩陣待驗 |
| route.auth_user/action/outbound、selector | 真core並行指定出口/選擇回讀 | 其他protocol與全面rules/DNS驗收待實作 |
| StartedService GetVersion/SelectOutbound/GetClashModeStatus/SetClashMode/SubscribeGroups/SubscribeLog/SubscribeConnections/CloseAllConnections | 固定protobuf字段/gRPC-Web實測 | 原生 gRPC-Web stream、錯誤與 UI 接線已有程式；GUI 全鏈路／持續 stream 待驗 |
| operation.interfaceVersion/id/expectedRevision | 版本1、UUID、revision核對；真XPCstale拒絕 | GUI／RuntimeAgent 已接；完整產品 XPC／helper 全鏈路未驗 |
| XPC peer identity | cdhash PoC＋EUID；不同code identity被kernel listener拒絕 | 正式Apple team/identifier、SMAppService授權/更新未驗 |
| NetworkCondition interfaceType/interfaceName/router/SSID/BSSID/address/subnet | 三態；未知NOT仍未知；IPv4/IPv6prefix | 真網路切換與授權WiFi資料未驗 |
| networkEpoch | 最後相關變化穩定2s、最新pending、過期completion忽略 | production取消/就緒/自我通知全鏈路未驗 |
| journal before/written/current+service/location | 恢復/保留外部變更/錯網路判斷，dirfd原子寫 | 偏好故障注入／session 啟動 reconcile 已於隔離後端驗；helper 真實崩潰／系統寫入未驗 |
| external operation ledger | submitted→unknown on restart，拒絕未知重送 | 原生持久 ledger 已接 HTTP；真外部不確定結果／重啟端到端待驗 |
| TUN auto_route=false/dns_mode=disabled | NativeTUN 與接管設定頁；明確 route_exclude_address 雙 catch-all；兩種固定核心 check 通過 | 未 Start；kernel 隱含路由／Close DNS、helper 路由編譯及寫入未驗 |

來源：[Surge Modules](https://manual.nssurge.com/profile/module.html)、[Script API](https://manual.nssurge.com/scripting/api.html)、[Events](https://manual.nssurge.com/scripting/event.html)、[Cron](https://manual.nssurge.com/scripting/cron.html)、[Panel](https://manual.nssurge.com/tools/panel.html)、[固定StartedService](https://github.com/SagerNet/sing-box/blob/v1.14.0/daemon/started_service.proto)。此目錄只聲明已列明的層級；不以欄位名稱存在等同相容。

## 新增原生能力與明確限制

| 能力 | 目前實作與證據 | 限制 |
|---|---|---|
| 七種基本代理協定 | http／socks／shadowsocks／vmess／trojan／tuic／hysteria2 表單、vault、固定核心 check | 11 案例已驗同版本 loopback TCP／UDP／TLS 拒絕；第三方公網、雙棧、受信任 CA 正向未驗 |
| 原生邏輯規則 | AND／OR／NOT 递迴括號，compiler 產生 logical tree | depth 16、來源 8 MiB、20000 子項上限；巢狀內不接受 FINAL／RULE-SET 或內嵌 action |
| RULE-SET | 本地／遠端明確下載、候選覆核／10 份回復、hash 固定；保留規則 ID／順序／策略／啟用，apply 展開同 snapshot | 只接受 TYPE,value 子集，禁止額外 policy／flags；不在 apply 時下載 |
| VMess vmessPacketEncoding | nil／none 啟用 UDP 時阻擋；xudp／packetaddr 明確選擇；JSONC 與 sing-box 往返保留 | packetaddr 僅 IP 目的地；Surge 匯入要求選擇，VMess Surge 匯出阻擋；詳見 protocol-validation.md |
| 基本節點訂閱 | Surge Proxy 清單、namespace＋name 穩定 ID、手動候選／差異／採用／回復、停止追蹤 | 跨來源同名拒絕；完整格式、排程及配額為後續範圍；loopback HTTP 下載、核心候選 check、回復與失敗保留已驗；GUI 點選待驗 |
| DNS 上游／分域 | system／udp／tcp／tls／https／quic／h3；domain／suffix 第一命中、Host 最先；專用 TLS 信任與期限／快取 | 49 項 DNS 回歸及 54 項 SOCKS／HTTP detour、拒絕、IPv6 上游通過；公網／hostname detour bootstrap／策略組／洩漏待驗 |
| DIRECT DNS 橋接 | 私有 loopback TCP direct inbound → hijack-dns；DIRECT 的 domain_resolver 指向同核心 | 保留 DNS 名稱／query／mode，不保留原程序／來源 metadata；不是系統 DNS 接管 |
| 完整加密備份 | 91 項原生檢查涵蓋往返、vault 失敗補償、目的地 race、wrong password、no overwrite、缺來源、過大檔案拒絕 | 48 MiB raw＋secrets；128 MiB archive；4096 entries／refs；還原到新目錄；停止後切換、重啟沿用、返回前資料及損壞拒絕已實測；GUI 按鈕互動待驗 |
| 加密與恢復 | 隨機 32-byte salt、PBKDF2-HMAC-SHA256 600000 次、AES-GCM；路徑白名單、hash、排他 rename、目錄 fsync | 不是任意其他檔案備份；不合作的外部 Keychain 修改缺乏原子 compare-delete；斷電耐久性未實機注入 |
| 本地覆寫 | 獨立欄位；nil 沿用、空清單取代；原生編輯／差異、合成先於模組、runtime 入口與模式實測 | P0 模式、入口、DNS、日誌子集；進階節點／規則覆寫屬 P1；GUI 點選未驗 |
| 匯出／匯入 | 原生 JSONC、加密來源匯出、Surge／sing-box 子集互轉；sing-box 檔無 App API／broker；固定核心往返及 4 MiB 代理通過 | Surge App 實際載入未驗；unsupported 欄位阻擋，認證先暫存，報告通過後提交 |
| sing-box route／DNS 轉換 | destination 同组 OR、其餘欄位 AND；DNS final 缺省採原第一 server；自有 bridge 精確辨識 | IP 解析與 DIRECT resolver 語意不一致即阻擋；未指定日誌時間戳、介面自動偵測、位址策略會提示原生差異 |
| FakeIP 持久化 | Runtime 產生私有 per-profile 路徑，拒絕 symlink／hard link／寬權限；固定核心反序 A/AAAA 正常重啟保留 | 突發終止不保證；快取屬衍生資料，不納入設定備份或匯出；系統 DNS／TUN 待驗 |
| 非執行資料套用 | 相同核心 bytes、腳本執行定義及控制狀態時沿用核心與工作；實際 4 MiB 傳輸、舊 revision 腳本控制與 Panel 完成 | 執行設定變更仍受控重啟；GUI 點選待驗 |
| 成功設定歷史 | 最近 10 份成功套用來源；profile ID、revision、digest 讀取與覆核；恢復為當前 revision 草稿 | 保存才增加 revision，核心不自動切換；controls 持久化失敗不得列成功；歷史保存失敗另顯警告；本機檔不是防竄改紀錄 |

最新測試與實際頁面證據見 [README](README.md)。本表不把保留但未執行的來源視為已支援。

URL Test 的間隔 10–1800 秒、容差 1–50000 ms；原生 0 阻擋，sing-box 來源 0 按既有核心語意轉 50 並列差異。6 項真核心驗證初始／定時／容差／故障選路及啟動邊界；不把 HEAD 的 HTTP 狀態碼當作網站健康。詳見 [group-validation.md](group-validation.md)。

規則語意：DOMAIN／SUFFIX 的大小寫與 hostname 尾點、KEYWORD 小寫正規化、IP／目的埠／Protocol 的 TCP／UDP loopback 命中已有實測。AND／OR／NOT 只在求值抵達 destination-IP 時解析，同請求沿用成功答案；含 IP 的 RULE-SET 保留整组 DNS 要求。自家 sing-box 匯出／回匯驗證相同 guard，未知 eager resolve 不靜默改寫。新產品本地核心的 63 項規則全部通過，另有 16 項 IPv4／IPv6 真 client 程序名稱／路徑正反例及 40 項來源規則。程序查詢有同 effective UID、完整掃描、100 ms 間隔與 200 ms 上游快取限制；burst 可能暫時不匹配，GUI／TUN 尚未驗收。見 [程序整合](process-owner-fallback.md)、[保留的早期診斷](process-rule-validation.md) 與 [rule-validation.md](rule-validation.md)。

加密 DNS 設定、受限 DoH 路徑、原生 JSONC 清除與 sing-box 往返契約見 [dns-validation.md](dns-validation.md)。快取開關對應 P0 查詢語意，未提前實作 P1 的查詢／清除診斷器。

CoreAPI 活動連線排除 Connection.closedAt 非零的初始歷史；單條關閉驗證 UUID 並回讀，全部關閉確認派送前的 ID 消失。TCP／UDP 各七項真實 Runtime 檢查見 [connection-validation.md](connection-validation.md)，IPv6 UDP／TUN／GUI 仍待驗。

Helper session 的 instance／revision／operation、owner v2 journal、heartbeat sequence、期限及保守復原已做隔離檢查；尚未接到 production helper，詳見 [helper-network-session.md](helper-network-session.md)。

`SRC-IP`／`SRC-PORT` 已追加 40 項 IPv4／IPv6 client、TCP／UDP 真流量；產品明確選用本地 UDP source 修正版，官方比較 binary 保留。完整證據及限制見 [source-rule-validation.md](source-rule-validation.md)。

Helper 已有 typed wire／單連線命令 router／endpoint，連到 owner/session 協調器；136 項原生檢查含真匿名 XPC 與失聯復原。正式簽署 listener、可信 runtime adapter 與系統 writer 尚未接入，見 [helper-network-ipc.md](helper-network-ipc.md)。


## 2026-10-02 v3 S0-A：固定來源與原生能力結構基線

本節是獨立 Desktop T1 S0-A 的來源／結構交付；前文保留為舊產品實作與驗證歷史，不能作為新版功能上限。T0 驗收另行記錄；R01–R13、全量 GUI、core check 與實際接管均未宣告通過。

工作包 `01a0fb0d-f41b-7242-bf34-6298353c76db`；T0 `01a08a03-f256-7903-b167-b2fe4c1d0c4b`。建立要求值為 `gpt-6.1-sol`／`max`，工具未提供實際執行模型／推理欄位；child 額度 0。工作流、來源及離線重建見 [S0-A 重建說明](../evidence/v3-s0-a/REPRODUCE.md)。

### 固定版本與實測身分

目標 [sing-box v1.14.2 release](https://github.com/SagerNet/sing-box/releases/tag/v1.14.2)，固定 commit `af6e64c3b69e6132ebaee0e1a3d24e93903f6709`。官方 darwin-arm64 archive SHA256 `925c5382eca8492b0150f868a6db20b18290a38700e621724b3703fd453e032d`，candidate binary SHA256 `d652879eed7e38b866fa980bc2e119dcdb13968fe5e6583670293a258686d0e7`。實測 `1.14.2`、`go1.26.8 darwin/arm64`、CGO enabled；Revision 相符。

實際 tags：`with_gvisor,with_quic,with_dhcp,with_wireguard,with_utls,with_acme,with_clash_api,with_tailscale,with_ccm,with_ocm,with_cloudflared,with_naive_outbound,with_usbip,with_openvpn,with_openconnect,badlinkname,tfogo_checklinkname0`。Go 版本及 OS／arch 同時用於 build constraint 判讀，不假設未存在的 compiler feature。

candidate 與現有 `sing-box-1.14.0+xiliu.process-owner.1` 的實際 build schema 同為 444,895 bytes，SHA256 `15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47`。**相同 schema 不能證明兩個版本／本地補丁的來源與 runtime 等價。** 1.14.0 的身分／tags／schema 是實測；將 1.14.2 registry 投射到其 tags 僅是推論，未標成已知 active registration。

候選來源、binary 與 schemas 只放在 `Vendor/candidates/sing-box-1.14.2/`；未切換 `product-core.json`，未改現有 core／patch。來源按 commit→root tree→Git blob SHA1 核對，再列 SHA256，共 679 個上游檔與 25 個選定 sing 依賴檔。來源排除與待補文件語意保留，不從欄位分母消失。

### U／M／B 目錄與使用方法

完整 [機器目錄](../../Vendor/candidates/sing-box-1.14.2/catalog.json) 以 JSON Pointer pattern、type／composition 分支及 ref chain 區分 occurrence，保存約束、局部 required／nullable、來源、tag references、文件條件、敏感性／影響提示、GUI 結構化入口提議與分層驗證狀態。[C01–C16 索引](../../Vendor/candidates/sing-box-1.14.2/catalog-index.json) 供查找及後續表單掛接；來源符號不能代替逐位置覆蓋，原始 JSON 編輯器不能抵充結構化 GUI。

- U 結構基線：13 個根域與 `$schema`、72 個有效 registry 類型、93 個 schema definitions／4,790 個 schema nodes、8,948 個 schema property occurrences、3,924 個 composition branch occurrences；全部 schema nodes 可達，沒有未解 ref／未覆蓋 registry／source field。
- 295 個 option 類型、1,454 個 Go 宣告欄位均有具體位置／內部動態／遷移／外部 rule-set 格式的 disposition。全部 schema property occurrences 有實際 Go type context 或外部 `auth.User` 來源，沒有以同名候選當作已解來源。
- 52 個 schema 省略符號獨立分類；8 個仍有效的棄用欄位及其子樹展開為 558 個 source-only occurrences，包括 inline ACME 的 alidns／cloudflare／acmedns 子分支。44 個已移除或 legacy no-effect 符號不計有效 U，仍保留解析相容／遷移診斷。
- 三個 logical-rule recursion edges 保存 template 與 source-only 掛接；每個深度重新實例化相同模板，沒有固定深度截斷。scalar／array、inline／reference、default／空字串 alias、Snell 版本及 USBIP provider 分支均保留。
- M：registry 層有 69 個 macOS 條件候選，TProxy 入站與 resolved DNS／service 的 Linux 限制有固定來源。schema 欄位中 432 個有固定正向平台文件條件，565 個有固定非 macOS／建構拒絕依據；其餘 7,951 個保持 `M=null` 的來源推論候選。558 個 source-only occurrences 的每位置平台語意也待補。候選不是 runtime 通過，不以預設 true 消除未分類。
- B：actual binary identity／tags、來源 active／stub registration、schema presence、core check 與 runtime 分別保存。`with_v2ray_api`、`with_grpc`、`with_embedded_tor` 未出現在兩個 build 的實測 tags；不得據此刪除 U／M。lite gRPC 與 external Tor 另有來源路徑。

schema 欄位與 source-only 欄位合計 9,506 個 finite property occurrences，內含重複使用及條件位置，**不是 9,506 個不同鍵名或已通過 GUI 的項目**。根域索引包含根容器本身；C15／C16 重疊根域，不能相加當總數。預設／必填／互斥／副作用無法可靠由 schema 單獨證明時明示未知、保留來源條件；不從 Go pointer 推斷核心必填，也不將省略、null、零值及空集合合併。

| ID | 域／範圍 | finite property occurrences | 新版狀態 |
|---|---|---|---|
| C01 | `log` | 5 | 未實作 v3 GUI；runtime 未驗證 |
| C02 | `dns` | 697 | 未實作 v3 GUI；runtime 未驗證 |
| C03 | `ntp` | 35 | 未實作 v3 GUI；runtime 未驗證 |
| C04 | `certificate` | 5 | 未實作 v3 GUI；runtime 未驗證 |
| C05 | `certificate_providers` | 216 | 未實作 v3 GUI；runtime 未驗證 |
| C06 | `http_clients` | 80 | 未實作 v3 GUI；runtime 未驗證 |
| C07 | `network_namespaces` | 7 | 未實作 v3 GUI；runtime 未驗證 |
| C08 | `inbounds` | 3846 | 未實作 v3 GUI；runtime 未驗證 |
| C09 | `outbounds` | 1295 | 未實作 v3 GUI；runtime 未驗證 |
| C10 | `endpoints` | 437 | 未實作 v3 GUI；runtime 未驗證 |
| C11 | `route` | 407 | 未實作 v3 GUI；runtime 未驗證 |
| C12 | `services` | 2441 | 未實作 v3 GUI；runtime 未驗證 |
| C13 | `experimental` | 34 | 未實作 v3 GUI；runtime 未驗證 |
| C14 | `$schema and document layer` | 1 | 未實作 v3 GUI；runtime 未驗證 |
| C15 | `shared/embedded fields` | 6644 | 未實作 v3 GUI；runtime 未驗證 |
| C16 | `TUN/platform fields` | 47 | 未實作 v3 GUI；runtime 未驗證 |

### 全類型來源基線

| Registry family | 有效類型數 | 類型 |
|---|---|---|
| `certificate_providers` | 3 | `acme`, `cloudflare-origin-ca`, `tailscale` |
| `dns.servers` | 15 | `dhcp`, `fakeip`, `h3`, `hosts`, `https`, `local`, `mdns`, `openconnect`, `openvpn`, `quic`, `resolved`, `tailscale`, `tcp`, `tls`, `udp` |
| `endpoints` | 5 | `openconnect`, `openvpn-client`, `openvpn-server`, `tailscale`, `wireguard` |
| `inbounds` | 19 | `anytls`, `cloudflared`, `direct`, `http`, `hysteria`, `hysteria2`, `mixed`, `naive`, `redirect`, `shadowsocks`, `shadowtls`, `snell`, `socks`, `tproxy`, `trojan`, `tuic`, `tun`, `vless`, `vmess` |
| `outbounds` | 20 | `anytls`, `block`, `bridge`, `direct`, `http`, `hysteria`, `hysteria2`, `naive`, `selector`, `shadowsocks`, `shadowtls`, `snell`, `socks`, `ssh`, `tor`, `trojan`, `tuic`, `urltest`, `vless`, `vmess` |
| `services` | 10 | `api`, `ccm`, `derp`, `hysteria-realm`, `ocm`, `oom-killer`, `resolved`, `ssm-api`, `usbip-client`, `usbip-server` |

另保留 ShadowsocksR inbound／outbound 與舊 WireGuard outbound 的 removed stubs；不當成有效類型。固定 deprecated 文件說 special outbounds 已移除，但此 commit 的 `block` 仍有完整 [registration／constructor](https://github.com/SagerNet/sing-box/blob/af6e64c3b69e6132ebaee0e1a3d24e93903f6709/protocol/block/outbound.go#L19)；目錄保留來源衝突，未因舊導覽或泛稱淘汰而刪除 `block`。

### Schema 未提供的有效棄用欄位

| Source symbol | 根欄位 use occurrences | 分類 |
|---|---|---|
| `AbstractDNSRouteActionOptions.Strategy` | 6 | valid_deprecated_until_1.16；runtime 未驗證 |
| `AbstractDialerOptions.DomainStrategy` | 97 | valid_deprecated_doc_removal_conflict；runtime 未驗證 |
| `CacheFileOptions.StoreRDRC` | 1 | valid_deprecated_until_1.16；runtime 未驗證 |
| `DNSClientOptions.IndependentCache` | 1 | valid_deprecated_until_1.16；runtime 未驗證 |
| `InboundTLSOptions.ACME` | 16 | valid_deprecated_until_1.16；runtime 未驗證 |
| `RawDefaultDNSRule.Outbound` | 2 | valid_deprecated；runtime 未驗證 |
| `RawDefaultDNSRule.RuleSetIPCIDRAcceptEmpty` | 2 | valid_deprecated_until_1.16；runtime 未驗證 |
| `RemoteRuleSet.DownloadDetour` | 1 | valid_deprecated_until_1.16；runtime 未驗證 |

固定 [deprecated 文件](https://github.com/SagerNet/sing-box/blob/af6e64c3b69e6132ebaee0e1a3d24e93903f6709/docs/deprecated.md) 與實際 constructor 共同判讀：`domain_strategy` 有文件移除日與仍消費的來源衝突；`rule_set_ip_cidr_accept_empty` 的 stale source comment 與 1.16 遷移文件衝突，且僅在 legacy DNS mode 有條件作用；`independent_cache` 是仍接受的棄用 no-op。都保留 evidence，不把 parser acceptance 當行為成功。

52 個非金鑰合成配置只執行 stdin `format`：45 接受、7 拒絕。已確認舊 inbound／direct override 被 parser 拒絕；Clash 舊 cache fields、GeoIP／Geosite、舊 rule_set_ipcidr 拼法可被解析但建構時有拒絕條件；ECH／TUN／Hysteria 舊欄位按固定來源區分 no-effect／removed，不因 format 成功回填有效 U。來源標記、每個合成輸入與輸出保存在 [S0-A 證據包](../evidence/v3-s0-a/REPRODUCE.md)。

### O01–O07 與配置工具

[CLI／操作目錄](../../Vendor/candidates/sing-box-1.14.2/cli-inventory.json) 保存 O01 身分、O02 生命週期、O03 工具、O04 動態控制、O05 觀察、O06 候選升級／回滾、O07 文件／資產的來源與待驗層級。版本／help／schema／build-info 共 28 個 static probes 全部 exit 0；每個配置子命令有精確 help 與 source，未執行 run／check／金鑰 generate。

| 工具 | 輸入 | 輸出 | 本包證據 |
|---|---|---|---|
| `check` | configuration files/directories/stdin | exit status and error diagnostic | not executed |
| `format` | configuration files/directories/stdin | JSON formatted stdout; --write overwrites input | 52 synthetic stdin parse probes only |
| `merge` | configuration files/directories + output path | merged JSON output file | not executed |
| `schema` | no positional arguments; --output optional | JSON Schema stdout/file | executed to stdout |
| `rule-set compile` | source JSON path or stdin; --output | SRS binary file (&lt;name&gt;.srs by default) | help only |
| `rule-set convert` | AdGuard filter path/stdin; --type adguard; --output | SRS output file | help only |
| `rule-set decompile` | SRS path/stdin; --output | source JSON output file (&lt;name&gt;.json by default) | help only |
| `rule-set format` | source JSON path/stdin | formatted source stdout; --write overwrites | help only |
| `rule-set match` | rule-set path/stdin and IP/domain; --format source\|binary | matched rule diagnostics via stderr println | help only |
| `rule-set merge` | rule-set files/directories and output path | merged JSON output file | help only |
| `rule-set upgrade` | source path/stdin | upgraded JSON stdout; --write overwrites | help only |
| `generate rand` | length; --base64 or --hex | random bytes or encoded string | help only |
| `generate uuid` | no positional arguments | UUID string stdout | help only |
| `generate tls-keypair` | server_name; --months default 1 | private/public PEM stdout | help only; blocked action |
| `generate ech-keypair` | plain_server_name | ECH config and private ECH material stdout | help only; blocked action |
| `generate vapid-keypair` | no positional arguments | public/private Base64url stdout | help only; blocked action |
| `generate wg-keypair` | no positional arguments | private/public base64 stdout | help only; blocked action |
| `generate reality-keypair` | no positional arguments | private/public RawURL Base64 stdout | help only; blocked action |

`format` 使用 Omitempty／comment encoder，會正規化內容，不能作為 S1 lossless document engine 的往返證明。`check` 建構 `box.New` 後 Close，可能讀取引用資源；`merge` 會讀入 private-key／certificate／SSH 路徑材料。這些操作與實際 private-key generate 均未執行；圖形化工具須保留受保護界線與原文／差異預覽。

另保存固定 StartedService 的 42 個方法、輸入／輸出／stream 與 source，以及 Clash route fragments／父路由待解析標記。宣告存在不證明有可用 API、授權或 App 掛接；Tailscale／USBIP／OpenConnect／OpenVPN 流程仍須對應後續產品驗證。遠端主機／任意檔案管理不因 proto 盤點而擴入 O01–O07。

### 平台後端、build 與原補丁

[平台與 backend 盤點](../../Vendor/candidates/sing-box-1.14.2/platform-backends.json) 固定官方 27 個 PlatformInterface 簽名與檔案 hash；`v3-s0-a-platform-1` 僅是 adapter 提議，尚無 bindings／編譯／runtime 證據。S4 先以同版官方 libbox＋原生平台實作做最小 binding spike，再固定 backend 選擇；每份設定只有一個 active core 責任，candidate executable 保留作工具與比較。簽署最後處理，不阻擋獨立產品／GUI 工作。

需要補足的具體綁定包括 TUN fd、default/interface monitor、network cost／Wi-Fi／network strategy、local DNS／cache、neighbor／bridge、程序歸屬與 notification；USBIP dynamic、VPN challenge、Tailscale 可選 client workflows 另需同版 API 掛接。`ReadSystemSSHHostKey` 僅盤點宣告，未讀取材料。

- Apple TLS／HTTP 源碼有 darwin＋cgo 實作，不能泛稱 executable 都不支援而永久刪除；HTTP `engine=apple` 的特定 unsupported 欄位依固定文件保留條件。
- TUN `route_address_set` 有 Linux nftables 與替代 CLI／Apple route 模式，不能取其中一段 Linux 說明把整個欄位排除。
- `kernel_tx/rx` 的固定 constructor 會拒絕非 Linux；Windows TLS engine、network namespace、TProxy 與 resolved 的其他 OS 資料仍可編輯／匯出。
- USBIP default exporting 的固定文件要求 CGO／elevated privilege／SIP 條件；未變更 SIP、未安裝 helper。runtime 受阻原因保留於 U／M。

[補丁差異與必要回歸](../../Vendor/candidates/sing-box-1.14.2/patch-regression.json)：sing 依賴已固定到 `87c33f17688fe3dd80eeabef7c3f7a69152ccd42`。新的 handshake 已傳遞真 UDP sender；舊 patch 的 peer/IP 鎖定及 error resource 釋放仍須回歸。候選有上游 Darwin snapshot／PID finder，沒有本地 libproc fallback／ProcessLookup tuple 欄位；不可直接套回舊 patch 或推定不再需要。保留原正向預期，後續需對候選執行來源 40、程序 physical-transport 16、原規則 63 與新增 peer／shared-holder／cache／IPv6／錯誤負例；本包未啟動代理或重跑歷史 runtime。

### 包級驗證與未驗證事項

[驗收條件](../evidence/v3-s0-a/acceptance-contract.json) 及最終 [交付回條](../evidence/v3-s0-a/delivery-receipt.json)／[manifest](../evidence/v3-s0-a/manifest.json) 留存所有 fixed source／產物 hash。最後 30 個檢查全部通過，包括 offline byte 重現、逐 occurrence 子節點、全部來源及 10 個反例；早期失敗與修復保留，不混算通過。

[M 後續清單](../../Vendor/candidates/sing-box-1.14.2/M-follow-up.json) 按域與 source／schema context 留存待判項目的精確 IDs、缺文件、後端／build 條件與必要測試。這份來源／結構成果可供 T0 接受與 S1／S2 消費；M 語意補證、GUI、constructor check、真實流量、helper／TUN／系統接管及 R01–R13 仍為未驗證。

本包只保存和增補指定路徑。現有 product manifest／binary／patch、主計劃、AGENTS 保持原值；Package.swift 的原 baseline 保留，T0 已指定另一 T1 為 S1-DOC-1 writer，其可能的並行差異在回條單列，不回寫或 rebaseline。非 Git 目錄以 capabilities 完整原文備份交付，未初始化 Git／commit。

## v3 S0-A2 — 來源語意補證與 G03（2026-10-02）

本節追加於已固定的 S0-A 時間點，原 catalog／schema／metadata／scripts／receipts／manifest 不改寫。完整基線、結果、來源、重現方法與界線見 [S0-A2 證據包](../evidence/v3-s0-a2/REPRODUCE.md)。這是來源及受控配置工具證據；App GUI、constructor、platform bindings、真實流量、helper／系統接管及 R01–R13 均未驗證。

### 原 M 待判 ID 的補證

原 8,509 個 M 待判 occurrence 全數保留於 [M-refinement](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/M-refinement.json)，並保留原 U 分母。下表只計這批原待判 ID，不表示 runtime M 或全 GUI 分母已驗收。

| A2 來源狀態 | 原待判 IDs | 證據層級 |
|---|---:|---|
| `M_source=True` | 7,799 | 固定來源有條件適用；各 branch／build／adapter／資源／validator 條件另存 |
| `M_source=False` | 2 | TUN `include_package`／`exclude_package` 的 Android 限制；U 仍保留 |
| `M_source=None` | 708 | 精確 source symbol、declaration／consumer 與待補證據；未改列 unsupported |

全部原 ID 均有條件證據或具體缺口，按 197 個來源家族保存；708 個 source gaps 在 [refined follow-up](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/M-follow-up-refined.json) 按 61 組列出完整 IDs。已知官方 callback 未掛接時保留為整合缺口，source／candidate build／adapter／runtime 分開；nested certificate provider 另保存其自己的 registry／feature 條件，不只沿用外層 inbound／service。

Go typed AST consumer 證據涵蓋 581 個 production source files、1,136 個 source symbols，保留 build predicates 及 if condition／arm；direct、embedded、alias、receiver／wrapper 與 lexical shadowing 已處理，未解析的 index／隱式 range／lambda flow 不猜測。新增 63 個固定 commit 公開 production sources 均核對 Git blob SHA1 與 SHA-256；這不證明依賴的 Darwin 效果或 core constructor 已成功。

T0 授權的 [source／reference refinement](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/source-resolution-reference-refinement.json) 只對原兩個 CCM／OCM `Detour` ID 生效：直接欄位遮蔽 `ListenOptions.Detour`，有效 reference 為 `outbound`；原 source candidates 與 `inbound,outbound` union 保留於 overlay。後續 consumer M／GUI reference resolver 須先套此有效來源修正，原 catalog 不變。

[Sensitivity refinement](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/sensitivity-refinement.json) 覆蓋全部 9,506 field IDs，區分秘密葉／reference（534）、普通葉或結構（8,885）與任意 payload 待審查（87）。VMess／VLESS／TUIC outbound UUID 與各 inbound user UUID 共六個認證葉依 consumer 證據預設遮罩；一般文件／sidecar UUID 維持普通識別。公開憑證／public key、`domain_strategy`、`key_type`／`key_direction`、容器及秘密子葉分別註記，修正 3,702 個原祖先 regex 假陽性，原 flags 保留。這些註解不授權私鑰操作，也未實作 GUI 遮罩流程。

T0 對接 DOC-3 發現的四個 reference 漏標已依確切 owner／leaf 修正：CCM／OCM `credential_path` 指向 OAuth credentials；DERP `config_path` 的 target 可含 `PrivateKey`；SSM API `cache_path` 可保存使用者 PSK。路徑 string 本身不宣稱含 token 或私鑰，target 分類為 protected authentication／secret asset，預設遮罩且不是一般可讀資產。`usages_path` 依統計用途維持非秘密；所有普通葉的分類亦不自動授權檔案／Keychain 讀取。

[有限宣告盤點](../evidence/v3-s0-a2/secret-reference-declaration-audit.json) 記錄 160 個 source fields、四個真 occurrence、固定 consumer／docs、反例及原 ID／base flags。父容器 propagation 已重新計算，未泛化所有 `*_path`，未 resolve／讀取任何真 credential defaults、私鑰、Keychain 或 cache。本次只重跑受影響 annotation／reproduction 與封存核對；G03、selector、consumer scan 與 gate 保留既有結果。

### G03 固定工具語意

同一候選 core 執行 102 次 `format`、21 次 `merge`，合計 123 次：82 接受、41 拒絕。110 個固定預期中 103 符合、7 不符合，另 13 個 exploratory。141 個 raw inputs 與 263 個 stdout／stderr／merge outputs 均保存 byte files、base64、hash、argv、cwd、exit 與 pre-gate；未重寫原預期或原 receipt。

[16 個 G03 facts 與 123 case explanations](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/g03-semantics.json) 及 [兩個 duplicate-tag phase refinements](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/g03-phase-refinement.json) 區分 syntax、typed option/check、merged typed tag check、serialization 與工具完成。結果包括 `#`／其他 comments、trailing comma、BOM、Unicode replacement、duplicates／case-fold／exact map keys、omitted／null／zero／empty、merge path ordering／array append／tag rejection 及安全公開 asset 的相對 cwd 讀取；來源重編碼不能作 lossless 證明。

數值結論僅適用 [精確 witness](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/g03-claim-boundaries.json)：`http_clients[0].max_concurrent_streams`、`version=2` 經固定 HTTP custom codec／format，`9007199254740993` 變為 `9007199254740992`。`ntp.server_port` 的 uint16 token 約束有不同結果；其他 field、check／run、所有 core parser 及產品 core 均未有此實測結論。

原 7 個預期差異保留為未通過：2 個 trailing-comma grammar 假設被實測推翻；5 個原預期成功的 HTTP/1 case 在 typed decode 後因 nil variant 發生 marshal failure，最小 HTTP/1 follow-up 也確認此缺陷。未修 core，保留來源有效的 `version=1` 與原配置 bytes。`independent_cache` 則屬仍接受的合法棄用 no-op，與 U／M 及 runtime 效果分開。

### A2 包級驗證及界線

目前 `s0-a2-gate-3` 的 14 個 gate-only cases 通過，拒絕案例全部 `asset_bytes_read=[]`、core invocation 0；path array 每個元素及 lexical path components 的 symlink 身分均在任何 asset bytes 讀取前檢查。141 個既有 inputs 通過 gate 重審，原 123 次 core probes 未重跑。私鑰／秘密欄位及參照、既有資產、`--write`、`check`／`run`／`generate` 仍不在本包操作內。

另有 selector 8 項（295 個真實 option types／2 碰撞）、consumer scan 8 項、annotation 41 項（含 16 個故意錯標反例與四份 overlay 的 offline byte 重現），合計 71 targeted checks 通過。最初 annotation 檢查的 167 列 declaration-anchor 缺漏與修復另有 [失敗紀錄](../evidence/v3-s0-a2/annotation-failure-1.json)。完整 scope、來源 blobs、prefix/readback、hash 及並行 Package.swift drift 見 [validation](../evidence/v3-s0-a2/validation.json)、[manifest](../evidence/v3-s0-a2/manifest.json) 與 [交付回條](../evidence/v3-s0-a2/delivery-receipt.json)。

本包達到來源補證與受控工具證據的交付條件，待 T0 覆核；708 個 source gaps、全部 runtime／GUI／bindings／日常版及 R01–R13 仍未驗證，HTTP/1 工具缺陷與原 7 個預期差異未通過。capabilities 追加前原文已備份，舊 S0-A receipt 不 rebaseline。現有產品與主計劃／AGENTS／patch 保留；Package.swift 的授權並行變更另列。沒有實際私鑰或 Keychain 操作、代理啟動、系統接管、SIP 變更、部署或 S2／S4 自行啟動。
