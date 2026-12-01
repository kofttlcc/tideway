# PoC 決策與來源

主計劃為唯一產品範圍；下列只記實作查核與待決事項。

## 已依證據處理

- **CORE-API-01：** 1.14.0 `StartedService` 支援 selector／模式／連線與日誌。本批走 gRPC-Web；control secret 留在記憶體。`experimental.clash_api.default_mode` 必須存在才能讀寫 mode，但沒有設定 `external_controller`，不額外開啟 Clash listener。實測首次缺此欄位收到 `clash mode not available`，修正後回讀通過。來源：[固定版 started_service.go](https://github.com/SagerNet/sing-box/blob/v1.14.0/daemon/started_service.go)、[API service](https://github.com/SagerNet/sing-box/blob/v1.14.0/service/api/server.go)。
- **CORE-RESTART-01：** 以固定 byte buffer 同時 check 與 stdin start；受控停止、重新建立 pipe 及 worker。沒有採用 stdin SIGHUP reload。來源：[cmd_run.go](https://github.com/SagerNet/sing-box/blob/v1.14.0/cmd/sing-box/cmd_run.go)、[cmd_check.go](https://github.com/SagerNet/sing-box/blob/v1.14.0/cmd/sing-box/cmd_check.go)。
- **BROKER-01：** `mixed.users`＋route `auth_user` 在兩個並行 loopback HTTP proxy outbounds 實測成立；native sandboxed JSC 經 Python PoC broker 可指定策略，不改全域 selector。尚未延伸為公網出口、UDP 或所有協定互通證據。來源：[Mixed](https://sing-box.sagernet.org/configuration/inbound/mixed/)、[auth_user](https://sing-box.sagernet.org/configuration/route/rule/#auth_user)。
- **XPC-01：** `NSXPCListenerEndpoint` 不可一般 NSKeyedArchiver 序列化。已改為暫時 user LaunchAgent Mach service，依公開 NSXPCConnection／NSXPCListener code signing requirement 驗證。測試後 bootout。來源：[NSXPCConnection signing requirement](https://developer.apple.com/documentation/foundation/nsxpcconnection/setcodesigningrequirement(_:))、本機 macOS 27 SDK `NSXPCConnection.h`。
- **SCRIPT-01：** 通知上下文在 host 初始化固定，broker 也依可信執行 context 拒絕 notification recursion；不信任可寫 `$event`。`$done` 後的例外不覆蓋已接受結果；pending timers 不再執行。來源：[Surge Event](https://manual.nssurge.com/scripting/event.html)、[Surge JavaScript API](https://manual.nssurge.com/scripting/api.html)。
- **SCRIPT-02：** supervisor stdin 改 nonblocking partial-write queue，避免大 HTTP reply 令監護卡住。慢 transport 的回收與 script deadline 分開；本批 Python transport 不構成 production 可取消 HTTP broker。新負面測試均有實際子程序證據。
- **PARSE-01：** 未支援 inline requirement、平台／include／未知 directive 一律保留原文並阻擋，不能先當普通 comment 刪掉；模組未支援 section 導致整體停用。來源：[Surge Profile Format](https://manual.nssurge.com/profile/format.html)、[Requirements](https://manual.nssurge.com/profile/requirement.html)、[Modules](https://manual.nssurge.com/profile/module.html)。
- **TUN-01：** 原定 `auto_route=false`、`dns_mode=disabled`、helper 唯一 writer 的決策維持。已讀固定 Darwin 實作對路由衝突的刪除／重加路徑；尚未執行 TUN。來源：[固定 sing-tun Darwin](https://github.com/SagerNet/sing-tun/blob/v0.9.0-beta.4/tun_darwin.go)、[固定 TUN 配置](https://github.com/SagerNet/sing-box/blob/v1.14.0/docs/configuration/inbound/tun.md)。

## 等待使用者決策／外部條件

- **SMAPP-01：** 本機 `SMAppService.h` 明訂包含 LaunchDaemon 的 App 須公證，比主計劃把公證放在公開分發路徑的假設更嚴格。本機開發例外未經實測；保留原計劃正文並將此列為新的 gate 缺口，不宣稱 Apple Team identity 已足夠。原生測試 App、inspect-only Agent/helper 與 ad-hoc 拒絕／渲染已完成，真正 Apple 簽署下的三段 XPC、批准／撤回／更新／取消註冊未驗。詳見 [helper-poc.md](helper-poc.md)。

- 使用者已指定 po0fw module，並表示會在 Xcode 設定既有 Apple 開發身分。沒有要求重新取得付費身分，也沒有替使用者接受任何開發者條款。
- 待答覆：是否將 literal IP `no-resolve` 的受控 DNS/路由驗證與明示的本 App module Panel 擴充納入必要相容 PoC。現行預設仍阻擋，沒有偷偷排除原 module 內容或宣稱 Surge module Panel 等價。
- 沒有把 Apple ad-hoc sandbox PoC 當成有效 Apple 開發身分、SMAppService／root helper 安裝 gate。

## 尚未採用

沒有 fork sing-box、嵌入 libbox、降低 XPC 身分條件、讓 GUI／腳本以 root 執行、修改 SIP、使用 auto_route 強行覆蓋既有路由，或提前啟用 MITM／Rewrite／逐請求脚本。

---

## 2026-10-02 v3 新決策：S0-B 原生文件與相容契約（設計交付）

角色 **Desktop T1 / S0-B**；工作流 macOS sing-box v3 / project-orchestrator-6-1-sol；任務 01a0fb0e-8e49-7f62-8dd0-1c084a0bf4fc。T0：01a08a03-f256-7903-b167-b2fe4c1d0c4b。主方案 SHA-256：a99117ff10f8fae7de6ec7e21eb246fd40cea2c25d8c83f5fe2c56febeebd7f7。本包依本輪明確授權做設計、原始碼分析及非秘密案例；沒有新引擎／GUI／runtime 實作。

前面26行歷史決策逐byte保留。歷史 **TUN-01** 固定關閉原生選項，是舊模型／相容模板行為，**不再限制v3原生配置**；auto_route/dns_mode/set_system_proxy保存／GUI能力依主方案4.4。單項資源仍須明確owner及後期實機驗收。這不變更舊public compiler/runtime輸出，也沒有實際啟用TUN或系統代理；1.14.0的歷史API結論不冒充1.14.2已驗證。

### 共同邊界與本包設計

| 決策 | 設計／保護界線 | 證據與狀態 |
|---|---|---|
| V3-DOC-01（T0已固定） | 新XiliuNativeDocument target，同package用package可見性，沒有對外library product；不把原生配置塞回NativeProfile | [文件契約](../evidence/v3-s0-b/native-document-contract.md)；實際編譯／引擎留待S1 |
| V3-LEGACY-01 | JSONCDocument／RevisionMerge、NativeProfileDocument／ProfileStore、import/compiler、ProductRequest/Response/XPC、runtime未知拒絕保持；不放大舊限額 | [L01–L16](../evidence/v3-s0-b/legacy-contracts.md)靜態分析；沒有呼叫秘密／runtime |
| V3-TOKEN-01 | 原UTF-8 token/span、有序members/elements、number token；省略與null/false/0/空值分開；精確patch及明確branch archive | B/N/V/O/A/T規格；真引擎未驗證 |
| V3-POINTER-01（T0補充） | duplicate decoded keys完整保留；Pointer歧義明示，NodeRef/ancestorEntryIDs/generation/occurrence+digest精確定位；不以字典或Unicode正規化合併 | D/P/U/I案例；core接受與編輯定位分判 |
| V3-STORE-01（按T0覆核修正） | 外部可改work copy、immutable history blob、single current manifest分開；internalCommit及workCopySync各自回條；已核對的完全no-op=unchanged+unchanged→saveComplete，不建立revision；history被改→integrityFailure保留 | 文件契約第7節、S01–S07／M01–M08；沒有跨檔atomic聲明，S1崩潰／race待驗 |
| V3-ASSET-01 | 明確workDirectory，相對lexeme/來源/基準保留；source/generated/overlay可追溯；不覆寫readonly來源、不替代native remote/cache語意 | W/X/E；非秘密asset有SHA，真材料／core merge另驗 |
| V3-COPY-01 | 舊原件/ID/revision/來源/歷史保留；新document明確副本；固定compiler注入列可見兼容overlay候選，全關無hidden橋接/Global/API/broker | L01/E01/E02；adapter未實作，Agent不調vault，不宣稱舊執行等價 |
| V3-TRANSPORT-01（G05提議） | S1/S2進程內session；S4獨立身分校驗版本通道，小control+raw chunks、length/SHA/IDs/revision/cancel；check/start同snapshot/cwd/資產 | [傳輸契約](../evidence/v3-s0-b/native-transport-contract.md)；真XPC/core未驗，舊20/24MiB不改 |
| V3-OWNER-01（G04未解） | 新NativeRuntimeOwner單一worker/backend/session及每項系統資源單一owner；舊ProductRuntime private core與public apply/stop仍有獨立權力，不能起雙owner | 傳輸第5節精確衝突／active composition提議；T0須核定 |
| V3-CORE-INPUT-01（G05提議） | 舊ManagedCore沒有cwd参数、check/stdin固定10s，不改public契約；新package NativeCoreProcess/adapter處理scoped cwd/stream/cancel/join | L16／傳輸第4節；不改parent全域cwd，真子程序待S4 |

### 待決及可派 S1 的範圍

- **G01**：T0指定Package.swift單一writer與新checks target；核定獨立XiliuNativeLegacyAdapter target及落地順序，文件target不反向依賴XiliuCore。
- **G02**：work/history/current與保存回條已依T0修正，設計方向可採；S1實作仍需真CAS／崩潰／完整性驗證，不能以文件代替。
- **G03**：S0-A固定v1.14.2 type/branch/build/platform、JSONC/BOM/surrogate/duplicate/core merge。錯誤候選留草稿／負例，另建有效fixture，不捏造core通過。
- **G04**：舊service與新native的single owner／active composition可用性邊界；若要求兩邊同時可apply，現況無法兼得不改舊行為與單一owner，須明確契約處理。
- **G05**：S4新transport／NativeCoreProcess／workDirectory及後期服務簽署入口；本包不註冊、安裝、啟動或改網路。

T0接受後可派文件領域S1：迭代CST/number→Pointer/occurrence/最小patch→draft/revision→CAS/merge/work/history→非秘密legacy副本／來源追溯。新target操作以package邊界落地；必要檢查B/N/V/P/D/U/I/O/A/T/C/M/S/W/L及[大型生成規格](../evidence/v3-s0-b/generated-case-specs.json)。S0-A語意只阻擋相依案例；S4 owner/channel/signing gate不阻擋進程內S1/S2。不得以旧全面runtime suite代替本包必要證據。

### 驗收關聯與界線

| ID | 本包準備 | 狀態 |
|---|---|---|
| R03 | 原文/精確diff/值狀態/順序/number/Pointer/occurrence、merge及保存/歷史完整性 | 資料／文件可檢查，真往返引擎未驗證；不標通過 |
| R09 | 原件保護、副本/來源/overlay/相對資產/歷史與回復 | 轉換/升降版/真恢復未驗證；私鑰／DB schema未操作 |
| R10 | 專用/通用表單共用session及draft/receipt、S2真流程 | 真Mac互動未驗證，模型／渲染不抵充 |
| R13 | 從空清單GUI新增vless/endpoint切片、完整TLS/Dial／引用 | type分母待A、逐typeGUI及M通訊未驗證；不能以匯入/JSON代替 |

原生session metadata已觀察model=gpt-6.1-sol、effort=max；建立要求／T0工具接受紀錄／實際欄位分列於[execution-context.json](../evidence/v3-s0-b/execution-context.json)，不是引擎／GUI／核心成功證據。

完整入口：[S0-B README](../evidence/v3-s0-b/README.md)；[73案規格](../evidence/v3-s0-b/cases.json)、[SHA manifest](../evidence/v3-s0-b/artifact-manifest.json)、[檢查回條](../evidence/v3-s0-b/verification.json)。原decisions已作不覆寫before/after備份；未初始化Git／刪檔／改程式／主方案／AGENTS／交接／總manifest或DB schema。README總進度由T0並行維護，本包不覆寫。

---

## 2026-10-02 v3 S1-DOC-1：進程內原生文件引擎（實作交付）

T0已接受凍結S0-B，manifest SHA-256 1befc5e2aed848da637e025f3a031cbb931c8a0f402d87e8d312192172b5f815；G01/G02設計已接受。依明確派包授權新增XiliuNativeDocument／NativeDocumentChecks targets（package access，無library product／XiliuCore依賴），Package.swift僅此兩target additions。完整證據：[S1-DOC-1 README](../evidence/v3-s1-doc-1/README.md)、[75項回條](../evidence/v3-s1-doc-1/check-results.json)、[驗證](../evidence/v3-s1-doc-1/verification.json)。本段前的S0-B／歷史正文逐byte保留。

| 決策 | 本包實作與狀態 |
|---|---|
| V3-DOC-02 | immutable Data/相對UTF-8 spans、迭代flat CST/token/ordered members/elements、exact number、strict UTF-8/escape/JSONC、duplicate/Unicode-code-unit/BOM診斷；無Double/NSNumber/JSON字典重建，沒有16MiB/128 policy |
| V3-PATCH-02 | guarded NodeRef/ancestor/occurrence、Pointer歧義；local leaf/key/atom/delimiter edits、move/reorder及equal atom身分；nonoverlap batch/atomic preview-commit；comments原bytes保留，必要 // 換行列syntaxSupport |
| V3-BRANCH-02 | caller分類discriminator/retained/archive/new/missing；連續removal delimiter合併、多欄insert單次聚合；type/archive需ack，原atom存進程內archive。Schema自動化S2，非core分支已接受證明 |
| V3-SESSION-02 | raw/form共用draftGeneration；savedRevision/source/sidecar/asset基準保持。invalid/resource/cancel raw完整保存及last valid CST，form阻擋。structuredIncomplete不被raw no-op／未分類syntax改動清掉；需明確reclassifyDraft |
| V3-SESSION-03 | source-identical操作不升draftGeneration；equal atom排序或caller分類狀態變化升identityGeneration，阻擋旧editor。語法與分類成功不等於core checked/effective/saved |
| V3-LIFECYCLE-01 | 默認maxPendingPreviews=4（caller可調，非file/depth上限）；discardPreview／token失效釋放候選強引用，same-payload可retry，不同payload UUID拒絕。已commit ledger僅保留固定NativeCommitReceipt摘要/afterRevision/archive refs；NativeCommitResult.snapshot為返回時當前session view，不保留每次commit的完整歷史bytes。已提交op的preview回operationAlreadyCommitted，可讀committedReceipt或retry commit handle |
| V3-RESOURCE-02 | 顯式budget計入current/saved/lastValid source+CST/diagnostics、pending/patch/archive、compact ledger，估計不冒稱RSS；caller外部handles自行釋放。完整incoming raw保存優先，解析資源不足標resourceUnavailable；partial arena釋放，rawTokens以opaque完整保留，不當核心不支援。releaseArchive只釋放明確進程內undo payload，digest/receipt保留，不刪文件 |

本包75/75 Swift checks通過，包括43項凍結B/N/V/P/D/U/I/O/A/T/C、17MiB/32MiB正向no-op/edit/digest、depth128/129/1024、非0 startIndex Data、32MiB奇數offset多位元字串解析中取消、資源不足、12輪32MiB preview/discard與compact retry、multi-field branch/comment/ack、revision races／failure isolation。失敗及修正回條保留：SwiftPM正常沙箱拒絕後走權限審查、checks actor isolation、inline // 搬移71/72→修正通過。所有build/cache/input/output在.build/v3-s1-doc-1，未跑舊runtime suite。

S1-DOC-2的store/work-history-current/dual save receipts/CAS/merge/crash/legacy adapter、S2/S3 catalog與GUI、多窗口真互動、S4 XPC/core/check-start/helper/TUN/system takeover仍未驗證；R03/R09/R10/R13不能因本包通過宣告全專案完成。保護路徑/備份/hash/readback另見本包manifest，未改README/主方案/AGENTS/舊交接/舊API，未操作private keys、真配置、Keychain或DB schema，未啟動服務/代理/改網路/發布/刪檔。專案非Git，採已核對before/after備份，不初始化Git。

---

## 2026-10-02 v3 S1-DOC-2：文件 store／merge／recovery（實作交付）

T0 明確續派且 DOC-1 已接受凍結。本包新增 package-only Metadata/SafeFileIO/Merge/WorkspaceStore，Package.swift 只加 NativeStoreChecks；Session 僅接受 confirmed complete store saved basis，原晚到draft/CST/classification不覆蓋。完整 [DOC-2 README](../evidence/v3-s1-doc-2/README.md)、[固定D2-01–11對照](../evidence/v3-s1-doc-2/coverage.md)、[62項真store回條](../evidence/v3-s1-doc-2/check-results.json)、[35項受影響DOC-1回歸](../evidence/v3-s1-doc-2/affected-doc1-results.json)。本段之前14,898 bytes含所有既有DOC-1/S0文字原樣保留。

| 決策 | 實作／驗證與界線 |
|---|---|
| V3-STORE-01 | work/config.jsonc、immutable revision config/metadata/commit、current.json唯一本地內部提交；metadata-only commit精確sourceRevisionID重用，work不寫，沒有history-work hardlink或刪除/prune |
| V3-SAVE-01 | dual internalCommit/workCopySync；source＋canonical sidecar bytes exact no-op（NFC/NFD metadata不靠Swift equality）；committed+pending/conflict不能saveComplete；sync-only新op能恢復已提交內容但不新增同內容rev；append-only sync proofs核對source/commit/observedguard |
| V3-GUARD-01 | descriptor各段no-follow、regular/nlink/inode/hash/readback、actor＋flock合作鎖、RENAME_SWAP/EXCL保留displaced；不宣稱任意external writers被排除、原子compare-digest或current/work跨檔atomic。history hash drift integrityFailure；過時caller也不得把較新committed blob損壞當external edit |
| V3-MERGE-01 | M01–M08真files；M04唯一disjoint leaf真成功、member insertion＋leaf真成功，branch patches精確重現及candidate再parse；caller分類reference boundaries，未知/duplicate/overlap/trivia/array/invalid external保留conflict。新UUIDbundle完整三方source/sidecars/assets/diag；新合作提交的sidecar/assets保留，common base不更新成external；解決/rollback新op/revision |
| V3-RECOVERY-01 | stage/journal/hash/fsync/current與work獨立交換；九cut子進程SIGKILL＋new-process reopen/retry，無重複rev；opUUID+payload持久。rename後throw不能推論未寫入，回recovery/pending並核對。SWAP-IO兩名稱實際同一post-rename/pre-sync注入點，不稱兩種syscall fault；斷電/F_FULLFSYNC未驗證 |
| V3-METADATA-01 | source/core/workDirectory recordedUnverified；unknown asset明示；只有傳入非秘密snapshot可verifiedSuppliedSnapshot並驗digest/bytes。explicit rawInvalid/structuredIncomplete原狀保存，不抬成checked/effective；實體assets/legacy/overlay續DOC-3 |
| V3-SESSION-04 | compact保存receipt與current filesystem view分列；historical/partial/較舊結果不能ack。真正complete才能推savedRevision/base/sidecar/assets，保留當前draft generation/source/CST/tokens/diagnostics/classification。四反例與晚到draft正向均通過 |
| V3-JSONC-HASH-01 | T0覆核candidate1.14.2 hash-comment format個案與同commit contextjson/comment.go後，最小補#行註解，共用lineComment身分並保留bytes。8項hash parse/edit/store checks＋受影響35項舊comment/session/resource checks通過；DOC-1歷史75項回條/manifest不改 |

最終62/62 store、35/35相關回歸，build/check0；32MiB真正保存/重開/no-op正向、解析中取消/顯式資源、兩實例、link/FIFO/replacement/current競爭、meta-only/Unicode、partial同步、history tamper、bundle resolution/rollback與9個跨進程cuts通過。原三次compile/sandbox失敗及56→60→61→62回條保留；T0回報的模型容量中斷與本地checks結果分開。保護路徑15項與凍結證據hash核對；只附錄decisions，不改T0 README、主方案、AGENTS、舊交接、A檔案、舊runtime API或DB schema；無private keys/Keychain/真配置、服務/core/helper/網路/發布/刪檔。非Git專案採before/after備份，不初始化Git。

R03/R09/R10/R13保持partial，S1-DOC-3 legacy/asset/overlay/effective、S2/S3完整GUI/catalog及S4 core/XPC/helper/TUN/signing/日常版均未驗證；本包不是全S1或App完成宣告。

---

## 2026-10-02 v3 S1-DOC-3：legacy 複本／provenance／asset／overlay candidate

T0 已接受凍結 DOC-2，明確續派。Package.swift 只加 NativeImportChecks，沿用 XiliuNativeDocument package-only 內部實作且無 Core dependency。Metadata 只加可省略 documentContext；原 canonical nil context精確兼容。原本段之前19,053 bytes（含所有既有 S0/DOC-1/DOC-2）原樣保留。完整 [DOC-3 README](../evidence/v3-s1-doc-3/README.md)、[固定D3-01–10對照](../evidence/v3-s1-doc-3/coverage.md)、[39項回條](../evidence/v3-s1-doc-3/check-results.json)、[manifest](../evidence/v3-s1-doc-3/artifact-manifest.json)。

| 決策 | 實作／直接驗證及界線 |
|---|---|
| V3-LEGACY-01 | 新 documentID/copy draft＋original exact bytes/SHA/id/revision/opaque refs/archive；17 owner stored fields逐欄 present/absent/unknown/來源span分類。七protocol只限制legacy reader，native其他type完全保留；不調vault/舊compiler/Runtime。認證與TUIC UUID為userMaterialRequired。Listener/selector/urltest明示 disabled candidates；DNS bridge/mode/Global/API/broker/cache/DIRECT為可見但未完成等效的disabled proposals，unmapped內容保留 |
| V3-PROVENANCE-01 | original/generated/patch/candidate SHA/path/input span/output span/rule/version；generated一對多、overlay transitive legacy origin。full coverage與每exact-copy byte驗證；删除的input在change trace保留。native全關與撤回exact bytes，不canonical rewrite，不改large numbers/Unicode/order/unknown/native auto flags |
| V3-METADATA-02 | optional versioned context nil省略key，新decoder拒絕未知context版本。真正凍結DOC-2 check process在DOC-3新store寫format1，新reader roundtrip exact/hash不變；新增context metadata-only rev2不複製/改舊source，舊sidecar不改，無DB schema/migration |
| V3-ASSET-01 | explicit workDirectory與metadata/context一致；原lexeme/Pointer/NodeRef/base identity/target proposal/status。ordinary annotation須再有exact single-item非秘密能力，../以cross-base consent處理；absolute/URL原文保留，remote/cache mutable不下載；真正A/B bytes與混搭拒絕、重新解析正向 |
| V3-ASSET-02 | 固定 CCM/OCM credential_path、DERP config_path、SSM API cache_path 精確owner/leaf讀前排除，ordinary標記/grant不豁免；不一概禁止其他config/cache names。metadata preview後actual read descriptor第一次payload read前核对expected與named身份，post-read再guard/hash。確定gap replacement：hook1/payload0；兩非秘密fixtures保留，新preview正向。SafeFileIO舊契約不變 |
| V3-PATH-01 | lexical normalization只是proposal，不能冒稱filesystem proof。原 traversal所有directory段nofollow核實：real/../正向，link/../／missing/../／regular/../精確拒絕；normal ../ consent保留。固定sing BasePath relative Join/Clean與Agent更嚴的讀取能力界線分列於path-semantics，不改nativelexeme，不宣稱core實機行為 |
| V3-OVERLAY-01 | native→explicit local→enabled module→enabled runtime extension，獨立candidate session；enable/order/source/definition/patch id、original/effective/windows/provenance/impacts可覆核，不執行scripts/modules。全關無DIRECT/Global/selector/API/broker/cache注入；候選固定candidateUnvalidated，材料／未知effects gates明列 |
| V3-VECTOR-01 | source/revision/identity/sidecar/core(tag/commit/binary/build/schema/adapter/evidence)/asset(狀態、SHA、身份、ref、basis)/overlays/order/enables/work vector。A asset/B work、metadata/context/build mismatch、replaced base inode拒絕；absolute不強制依賴base；生成中真正late edit使staleVector、source9保留。生成／保存不是checked/applied/effective |

最終39/39 Swift6檢查、build/check exit0；凍結DOC-2 writer SHA核對、DOC-1晚到編輯與DOC-2 raw/metadata/asset/partial ack/immutable historical receipt＋新sync-only相應回歸。先前sandbox/compile及32/33、35/36失敗按原契約修正且全部保留，不降必要判準；logical budgets不冒稱RSS/所有IO faults，preview/read hooks有限時序不冒稱任意external writer被鎖住。固定source/dependency/Go primary readback及原source/test/artifact/protection hashes另見本包。

R03/R09/R10/R13與完整S1保持partial；真正GUI、core check/start、S4 transport/helper/TUN/system takeover、S5 execution/signing及日常版仍未驗證，完整legacy等效模板未完成。專案非Git採before/after備份，不初始化／commit；未刪檔、不改公開API/Core/App/RuntimeAgent、README/AGENTS/主方案/交接/A檔案、真配置/private keys/Keychain/DB schema、服務/代理/DNS/routes/TUN/發布。模型gpt-6.1-sol/max、child0，無模型/Fast修改。

### DOC-3 最後讀取審查：absolute 尾斜線

T0 覆核先前39/39後指出：fixed core BasePath對absolute原name返回，不能把`/regular-file/`字面去掉slash後當有效regular target。只補`checkTraversal`的absolute末端directory責任：最後component亦以O_DIRECTORY/nofollow核對；relative仍按fixed Join/Clean，正常`regular-file/`正向snapshot，原lexeme不改。新建非秘密fixture直接反例：absolute unsafeLinkOrType／snapshot invalidAuthorization（非ready preview）／payload0，relative snapshotReady且read完整bytes，source與target不改。

已保存先前26項source／舊check binary／39項回條的[指紋](../evidence/v3-s1-doc-3/pre-trailing-slash-proof.json)。只執行ASSET-ABSOLUTE-TRAILING-SLASH targeted1/1；0/1初次測試錯誤與修正回條保留。合計40/40 unique必要checks＝舊完整39/39＋最後1/1，不宣稱最後code重跑整套40。先前正文及第一份DOC-3附錄不改，仍為append-only。完整source/artifact readback重新封存；R03/R09/R10/R13、GUI/core/runtime/日常版仍partial／未驗證。


## 2026-10-03 — S2-UI-1 共用原生結構化表单（B包自驗）

- 授權恢復限UI共用package、新preview/checks/scripts/evidence/build及Package三個internal targets；NativeDocument／已接受DOC-3/CATALOG-2／舊App/Core/RuntimeAgent只讀。非Gitbefore/after備份，child0，未改模型／推理／Fast。
- 完成CST primitive／巢状／unknown／duplicate／exact-number、全量固定U inspector、72最小factory草稿controller保存重開、conditional required、namespace引用、type archive acknowledgement、lazy recursive與revision/document輸入及異步结果fences。實際popup保留重復title的獨立IDs；operation buffers按document/node/field/concrete context隔离並恢復遮罩。
- 最终controller `1888ffdf-9415-47a4-9905-a5bf4771986b` 26/26、build0/check0；hostbuild `ef5cc1af-8d0d-4495-aa60-526ac6cf2879`；nativewindow `4b14c1b8-4c25-4241-9879-122a332e691b` host0/semantic true/runner0、314events、18PNG已view_image检视。與最终四份UIsource pins一致，binary/results/PNG關系封存於 `docs/evidence/v3-s2-ui-1/source-result-linkage.json` 與artifact-manifest。
- 原736protected hashes與舊decisions24937bytes前缀保留，所有初次失敗保留；T0 rootdocs另記authorized lineage，A Legacy/Validation未接入。
- 證據界线：固定1280×800 visible NSWindow hosted-view缓存及本地native target/action；无physical screen／人類認可／全字段GUI／NSOpenPanel真實選擇／最小resize／VoiceOver證明。source閉合不等於runtime；未check/start/apply/core/helper/network/system/sign/install/publish/delete。仅UI01–UI07包內自驗通過，T0整包acceptance待覆核；完整R02/R10/R13/S1/S2/S3/S4和日常版另驗。
- 阅讀入口：`docs/evidence/v3-s2-ui-1/README.md`、coverage、visual-qa、verification-history及final-readback；保留已有原始碼／記錄／失敗，不重設baseline。


## 2026-10-04 — S2-FORMS-1 目前已核實的表單索引與原生 driver 行為

- 固定目錄path／field-parent採內部UTF-8 Data-key索引，保留原ordinal順序、wildcard/map與精確Unicode；遞迴掛接每次仍從目前document/context取值，不快取mask、branch/type或reference結果。39/39 Forms及26/26 UI1 controller checks已驗真；完整逐ID GUI另驗。
- 原生registry以固定primitive輸入從空白文件操作。驗證既有type不準備context、不修改bytes；必要typed context不跳過。首次明確object-member寫入若早被context插入，透過既有可見相鄰移動／preview／commit實現primitive順序，每步驗keys和value bytes不變；陣列不由此規則排序。入站／出站Snell七項實際保存與fresh-process精確順序已通過，原兩次失敗保存。
- Forms測試driver只對實際NativeAction.Coordinator使用NSButton既有target/selector的sendAction；stateful／其他NSButton保留performClick。Apple [sendAction](https://developer.apple.com/documentation/appkit/nscontrol/sendaction(_:to:)) 說明receiver作sender，失敗回傳false；[performClick](https://developer.apple.com/documentation/appkit/nscontrol/performclick(_:)) 為cell click模擬。產品controls/controller公開契約未改。同七項新build回歸保存bytes與fresh資料鏈通過；這七項未觸發stateful fallback，該runtime驗證留原全304的multiplex案例。
- 原始baseline、before／diff、固定operations／expectations、失敗及binary全保留；native cached PNG、physical Desktop觀察及完整F01–F08分別按直接證據記錄，七項通過不宣稱全量完成。Computer Use此次讀取逾時未取得新Desktop畫面，未以其他工具重試。詳細來源／回條見docs/evidence/v3-s2-forms-1/progress.md及continuation-a/eb1e91d2-c750-4062-8157-48e4abe7c63c。


### 2026-10-04 原生registry驅動器保留缺失引用草稿

第303固定樣本要求保留NON_SECRET_TEST_VALUE，沒有reference_relation；前置tailscale endpoint tag為另一個值。產品已提供typed scalar與缺失引用狀態，故修正測試驅動器的不當選單命中前提，不改產品、固定樣本或Validation。真正required relation缺target仍停止；存在target仍用原生搜尋／選擇／使用。非relation未解析scalar走原生typed preview/commit，保存與fresh必須保留精確token、namespace／status、實際referenceLookup診斷及原生定位，coreChecked/canApply維持false。失敗c0f53171的302保存不算通過，原資料完整保留；修正驗證尚待新build與定向三項結果。


### 2026-10-04 來源引用前置限制與 untouched 字串 token

- 固定 v1.14.2 options admission 與 manager lookup 分列：Options.UnmarshalJSONContext → checkOptions → checkOutbounds 先拒絕共同 outbound／endpoint 重複 tag，不能由 manager map replacement 推論重複配置可執行；舊推論明確撤回。表單來源補充保留原 NativeValidation／duplicateTag，不改固定 policies／expected。Service notCovered 與 Linux／macOS 執行未知各保留原界線。
- 現存 string 若使用者尚未 stage 新輸入且無 explicit reference override，typedSet preview／commit 保留原 value span exact token bytes，包含正常 escaped 字串與無法投影 Unicode scalar 的字串；明確新 scalar／引用選取仍確實替換。typed status 對後者顯示引用查找未知，核心／套用未驗證。公開契約、NativeDocument、DB schema 未更動。
- 最終 Forms46／46、受影響 UI1 26／26、Preview146 pins 及同 binary 七案例 actual native create／save／新process reopen 通過其限定範圍。七案例69PNG以42本次direct＋27exact舊通過pixels判讀；69layouts／2084controls無水平裁切。保留舊60圖index35顯示失敗、ff6fd057字串preview失敗、原始binary／inputs／expectations；修正不降低判準。
- 七案例原六預期不變，第七顯式scalar edit另建自有workspace，不能替代原未配對token保留案例或固定21引用／全量17,957。完整304同一binary仍在進行；589資源roles／全F07與F08及physical Desktop另驗。無核心／helper／網路／系統設定／簽署／發布／刪檔，沒有增加tasks或agents。詳見 docs/evidence/v3-s2-forms-1/progress.md 與 visual-audits/52465fad-0350-4ac0-9193-827d043c14f1/completion-scoped-pass-v2.json。

### 2026-10-05 原生引用選單比對區分前置型別與consumer契約

Catalog operation 的targetProfile.requiredType只指定測試前置目標型別。generic DNS引用必須涵蓋同一namespace所有可投影的唯一tag及缺省陣列索引；只有固定specific consumer policy明確限制collection／type時才篩選。不得以固定兩個已建tag清單或contains取代實際完整候選順序比對。Preview oracle從當前自建source及pinned consumer policy推導候選，不調用product reference-choice helper；actual native menu、source snapshot、alternative namespace／profile-only對照均另存。

失敗原first64／diagnostic guard保持未通過與原始產物。修正後原第39項及原slice0:64均native保存／newPID fresh通過限定資料回讀；第39項五PNG有直接像素證據，first64全148與full304全1585圖片仍依各自QA進度，不相互代替。產品來源／NativeDocument／Validation／固定operation／expected／policy／完整分母不改，既有46/46 Forms、26/26 UI1及七案例驗證不因只有測試driver更動而重跑。新唯讀inspect_catalog_run.py嚴格核對自建stores的full bytes、scalar token與引用全清單，不推定container重建為整個parent literal-empty。詳見docs/evidence/v3-s2-forms-1/progress.md及continuation-a/b38aa1ca-9cf6-49ee-9749-f50ed2af8544。
