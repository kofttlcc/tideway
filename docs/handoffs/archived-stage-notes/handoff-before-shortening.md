# UI-USABILITY-1 交接 — 2026-10-08

最終介面候選為 [candidate-6／Xiliu.app](/Users/lijt/項目/macos代理/.build/ui-usability-1/bundles/candidate-6/Xiliu.app)。本輪依主方案 3.5 修正節點參數難找、欄位用途難懂及其他板塊導覽問題；固定七項必要工程結果已按代表操作與逐頁圖審收束。普通人是否容易理解、是否容易配置仍待使用者試用，未標為人類已接受。這份交接不宣告完整 v3 或真 TUN／遊戲驗收通過。

全部實作在 [隔離 staging](/Users/lijt/項目/macos代理/.build/ui-usability-1/staging)；沒有回寫根目錄 Sources，沒有取代先前候選。共用 README、acceptance、主方案與介面參考由 T0 維護，本交接只記錄本包的來源、候選及實際證據。

介面依用途整理日常操作、配置及工具，覆蓋 15 個現有產品頁及觀察／工具／TUN／選單入口。常用欄位以用途名稱與說明呈現，名稱、伺服器、埠、TLS 開關及 SNI 等排在適當位置；DNS 引用、分流目標與不同上下文的 method／path 分開解釋。TLS、uTLS、transport、共用設定及其他巢狀參數可從所選項目進入，中文或原始鍵搜尋保持目前項目的實際位置。完整目錄、原生鍵、內部 ID、來源及遞迴掛接能力保留，未改成白名單或原始 JSON 輸入流程。Surge 官方圖片及工作流與本 App 設計推論的界線沿用 [介面參考](/Users/lijt/項目/macos代理/docs/implementation/ui-reference.md)；未取得 Surge 節點對話框的直接觀察，未宣稱逐畫面複製。

常用基本資料可連續填寫，再合併檢視與一次確認；返回其他頁或取消預覽時保留輸入。批次編輯沿用原文件交易與差異預覽，保留省略、false、0、空值及未修改內容。新增的內部 insertMembers 編輯聚合不觸發類型分支重設，不要求通用共用設定具有 type。敏感輸入的合成案例以安全欄位及遮罩摘要呈現；沒有讀取或使用真私鑰。

最終策略頁以成員清單、既有節點選擇及逐項引用狀態為主；通用形狀與完整技術表單預設收合，仍可展開操作。新呈現共用原 typedReferenceChoices／typedUseReference 及預覽契約。選中候選本身不加入、不改來源；確認預覽後才加入。每個引用以實際成員值檢查，不再把「3 個元素」等摘要當成引用名稱。合法成員與缺失成員的提示分別驗證，沒有把可保存草稿顯示為已生效。

**交付包與指紋。** 下表指紋是各包的 Contents/MacOS/XiliuApp，並非整個 App 目錄的單一雜湊。所有成員的完整指紋及 bytes 見 [bundle-readback.json](/Users/lijt/項目/macos代理/docs/evidence/ui-usability-1/bundle-readback.json)。

| 對象 | bytes | SHA-256 |
|---|---:|---|
| candidate-2 App：完整代表流程 | 63,025,520 | 4031de85347073b6de97529e03ccb15a0516e37170b9cd42d05a8bf5dfd2dc91 |
| candidate-4 App：其他最後畫面及未完成探針 | 63,335,936 | c99a9704d3cd395919ea761067f8036dc1ceaf4c0ba93598d0e47a4a523009cf |
| candidate-6 App：最終交付 | 63,596,480 | 20b8d59fd3e9bd16917ea0babd4debf5aa1550ca304f79ee85474f3076b9ace3 |

candidate-6 由 raw App `09bd38b8c0493b54c7e4dbb40b4ca3dee02d1e3b43a86d029395978b8d538377`（63,596,944 bytes）封裝。raw agent／helper 沿用 first-setup 產物及未變來源，指紋分別為 `00d8ca6dcd166765fffe0bd154bf49b48e092877c98a58d6c9db9176c781420d`／`36ff1289d037b9ffee29cf750ce1f7f67ac6b03496abfae10a100177d0471b36`。封裝後 agent 為 `b045b7c4b95618f213b46b38cefa05e4e6f365efc0c5fd9356cdc0482a67e7a3`，因包內獨立 private XPC service identifier 與 ad-hoc 簽章而與 raw 不同；封裝 helper 為 `ff5c5ec863b03b4b087c8a74d292db77aebf0c7a6a1fa94e1e7cd2d896aa0b29`。實際 build 路徑與包內身分見 [completion.json](/Users/lijt/項目/macos代理/docs/evidence/ui-usability-1/completion.json) 的 rawBuildProvenance／nativeTUNIdentity。

固定核心仍為 sing-box 1.14.2、go1.26.8 darwin/arm64，fixtureMode=false；原核心 SHA-256 為 `d652879eed7e38b866fa980bc2e119dcdb13968fe5e6583670293a258686d0e7`，包內核心為 `6631b8fa3bd68c859f785f90035389cd89ae7367441d16b211bd5e96120edff8`。schema、catalog、build tags、私有 XPC 身分及 helper/core CDHash 均記錄在 completion／封裝收據，沒有更換核心或縮減目錄。

candidate-6 封裝內實際 106 個檔案與 [package.json](/Users/lijt/項目/macos代理/.build/ui-usability-1/bundles/candidate-6/package.json) 成員集合及 SHA-256 全部一致，`codesign --verify --deep --strict` exit 0。這是 ad-hoc 封裝檢查，正式簽署、公證、helper 安裝與系統接管仍未驗證。

**三輪證據分別綁定。** 後一候選沒有重跑前一候選的全部流程；各輪成功與失敗保留原對象。

| 候選／run | 實際達成 | 限制及收據 |
|---|---|---|
| candidate-2／a4b6f0ea-6479-4d98-9dc5-9f207649ff3f | 空白 `{}` 開始，由實際普通 NSControls 建立 SS／VLESS／Trojan、TLS／uTLS／WS／gRPC、策略成員及分流、DNS／TUN 雙棧位址，基本輸入導航／取消／確認保留，中文／原鍵到正確 VLESS SNI，保存重開精確相同，真固定核心 check exit 0 且回收，普通 Command-Q | 完整代表配置／保存重開／core check 只綁 candidate-2。App 9082、agent 9152、check 9153 均已退出；[結果](/Users/lijt/項目/macos代理/docs/evidence/ui-usability-1/result-a4b6f0ea-6479-4d98-9dc5-9f207649ff3f.json)、[原始 receipt](/Users/lijt/項目/macos代理/.build/ui-usability-1/runs/a4b6f0ea-6479-4d98-9dc5-9f207649ff3f/evidence/receipt.json) |
| candidate-4／40e1da32-b2aa-42aa-8f6f-76ed3ce939ce | SS／TLS／WS 最後排序及用途提示、DNS／route 引用名稱、檢查／版本頁真實狀態、逐項合法引用提示已操作並渲染；T0 與主代理已圖審 | 額外全域 SNI 路徑探針回傳結果後，所需 LazyVStack 控制項尚未實例化，測試停於 `native control missing: typed-open-sb142-5f3f00bea9c56d6bc7658bcb`。沒有成功 receipt，也未完成此全域 GUI 探針。失敗與部分成果保留；App 9823 正常 Quit，wrapper 因探針失敗 exit 1。[失敗紀錄](/Users/lijt/項目/macos代理/docs/evidence/ui-usability-1/failure-40e1da32-b2aa-42aa-8f6f-76ed3ce939ce.json) |
| candidate-6／6914d6d2-f66f-4c1f-922c-62e1730bba36 | 最終策略主列表與既有選擇器、選中不加、三個合法引用、第 4 個缺失引用、進階表單真實 enabled typed-set 可達、展開不改來源，以及普通 Command-Q 全部通過 | 只驗受影響策略操作與 Quit。App 11036 已退出；agent／check PID 均 -1，沒有 core check、core RUN 或套用；最後缺失成員是故意建立的合成反例。[結果](/Users/lijt/項目/macos代理/docs/evidence/ui-usability-1/result-6914d6d2-f66f-4c1f-922c-62e1730bba36.json)、[原始 receipt](/Users/lijt/項目/macos代理/.build/ui-usability-1/runs/6914d6d2-f66f-4c1f-922c-62e1730bba36/evidence/receipt.json) |

candidate-2 與 candidate-6 的 actual applicationWillTerminate 收據均記錄 activeEditorReleased、nativeRuntimeStopped、runtimeLocalJoined、nativeAPIChannelClosed=true；最終讀回確認各自已知的 owned PID 不存在。c2 receipt 為 451,963 bytes／`722f7fa39c8a59908a21950352c00fb998771a6634f11ec720c9fb6315efdac9`；c6 receipt 為 37,959 bytes／`3c7b50c87ff717ffe4c99ee65b9465ee12229be5a3c2fae03360272f0ead0f3d`。

定向控制器檢查通過 [兩個遞迴掛接實例](/Users/lijt/項目/macos代理/.build/ui-usability-1/targeted/recursive/check-results.json) 及 [批次原子性／值存在語意](/Users/lijt/項目/macos代理/.build/ui-usability-1/targeted/batch/check-results.json)：同 catalog ID 不同實際位置、選擇／rebase、取消及輸入 serial、重複成員失敗時原子保持、false／空值／0／省略、註解及精確數值 token 均有對應斷言。這兩項是控制器／文件層證據，未當作 GUI 操作；相關 Tests binary 的原 build 與指紋保留，不因最後純呈現修正重跑歷史全矩陣。

普通內容視窗為 1220×840 points、欄位 sheet 為 820×700，沒有人工放大視窗。15 頁、觀察四入口、工具兩入口及 TUN 入口已實際渲染與圖審，具體每頁「實際互動／僅導航與渲染」沿用 [page-evidence.json](/Users/lijt/項目/macos代理/.build/ui-usability-1/runs/a4b6f0ea-6479-4d98-9dc5-9f207649ff3f/evidence/page-evidence.json)；影像 bytes／SHA-256、逐頁狀態及三輪圖審限制見 [visual-review.json](/Users/lijt/項目/macos代理/docs/evidence/ui-usability-1/visual-review.json)。最終三圖為 [合法成員主畫面](/Users/lijt/項目/macos代理/.build/ui-usability-1/runs/6914d6d2-f66f-4c1f-922c-62e1730bba36/evidence/strategy-members-valid.png)、[技術表單](/Users/lijt/項目/macos代理/.build/ui-usability-1/runs/6914d6d2-f66f-4c1f-922c-62e1730bba36/evidence/strategy-technical-access.png)、[缺失成員提示](/Users/lijt/項目/macos代理/.build/ui-usability-1/runs/6914d6d2-f66f-4c1f-922c-62e1730bba36/evidence/strategy-members-missing.png)。模型圖審與程式驅動的實際 NSControl 操作不等於 physical Desktop 真人輸入或主觀接受。

訂閱／模組頁只驗合成來源輸入、導航及捨棄，未取得或採用新遠端來源；覆寫只驗建立／命名／既有目標選擇／開啟／取消及 disabled empty sidecar 保存，沒有有效 patch 套用。端點、服務、完整設定樹及多個其他頁只有導航與渲染。觀察未取得 live API 資料，工具入口有選擇／輸入但未執行；TUN 只預覽影響。不能把既有後端歷史接受或畫面入口當成本輪全部後端操作通過。版本切換等未完成功能顯示真實原因，沒有透過文案宣告已完成。

**來源保存與受保護範圍。** [source-review-final.json](/Users/lijt/項目/macos代理/docs/evidence/ui-usability-1/source-review-final.json) 記錄 accepted search staging 的 705 檔基線與目前 709 檔：23 修改、4 新增，並逐檔提供 beforePath／afterPath／diff。備份在 before-final／after-final／diffs-final，來源與差異已讀回核對。較早的 source-review.json／before／after／diffs 是最後策略修正之前的 23 修改、3 新增快照，完整保留，不能當作最終來源。

主要改動在 NativeDedicatedPage／CommonFieldsView／Controller／WorkspaceFacade／TypedFormsView；NativeDocument 的 Edits／Fingerprint 支援原交易的基本資料聚合。新增 NativeProductPresentation、ConfigurationPresentation 與 ReferencePickerView 提供用途文案及原引用選擇器共用呈現。NativeUsability 與 Tests 的受控操作／斷言提供本包證據；全部 27 檔實際差異以 source-review-final 的逐檔索引為準。

根目錄 688 檔、先前已接受候選／來源／證據 1,180 檔與 E04／E05 WIP 檢查點均與基線一致。WIP checkpoint 為 16,001 bytes／`4110c3f402e5bd486b3d86b2d0bc314b177cadd452630fc2b07836a084fcf08a`。沒有刪除、初始化 Git、修改公開 API 契約、DB schema、全域設定或真使用者資料。此專案非 Git，commit 為 null，採可核對來源快照；復原可回用保留的 accepted staging／舊候選，根目錄來源尚不需回復。

本輪沒有註冊／安裝 helper、啟動核心 RUN、開啟 TUN 或主動修改系統 proxy／DNS／route。完整流程與最終流程的唯讀 proxy／DNS digest 各自相等，route digest 不同，原因未知，未歸因於 App，也未宣稱整張路由表逐位元相同；沒有保存私人位址。

失敗證據均保留：[build.json](/Users/lijt/項目/macos代理/docs/evidence/ui-usability-1/build.json) 包含編譯失敗與修正後成功；[sandbox 啟動失敗](/Users/lijt/項目/macos代理/docs/evidence/ui-usability-1/launch-sandbox-abort.json) 記錄 AppKit bootstrap abort；[早期 sheet 生命週期失敗](/Users/lijt/項目/macos代理/docs/evidence/ui-usability-1/failure-7171adc8-d1c6-4b3e-8c04-780422f24567.json) 已修正並由 candidate-2 完整流程覆核；candidate-4 額外全域探針仍為未完成。candidate-3／5 曾封裝但沒有啟動，不能視為 GUI 通過；既有搜尋包及歷史全矩陣保持原 hash 與原範圍。

目前明確未驗證為：使用者理解度與真人 Desktop 操作、全部原生類型與完整 v3 矩陣、新來源取得／採用、正式簽署／公證／helper 安裝、特權 TUN 接管及故障恢復、真實遊戲／UDP。後續以使用者實際試用的具體問題迭代；真 TUN 首用版的其餘條件沿用原驗收，不因本輪 UI 修復省略。

最終機器可讀記錄為 completion.json（15,763 bytes／`acd850c26e9f119a55513f49a48b429bd7b307509d6fa9d98d5292c0bda57434`）、source-review-final.json（140,672 bytes／`c1eed9823962ad71c5aaadc018969666349e7faf774edcfbde77e57df2dadae8`）、bundle-readback.json（23,871 bytes／`51864f5c2a871bde5905b2cba553bb0730ca188f4f4404891b5dff7a608be2db`）及 visual-review.json（25,575 bytes／`8b26dc83575d1b497e39f179aa14b1c655bc7150bd484539fcbbe16ecc2391df`）。[最終讀回紀錄](/Users/lijt/項目/macos代理/docs/evidence/ui-usability-1/delivery-readback.json) 另綁這份交接本身，避免自我雜湊。
