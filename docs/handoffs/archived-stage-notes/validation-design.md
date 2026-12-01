# 固定官方基線 registry 修復與整合驗證

2026-10-09。唯一產品來源為 `/Users/lijt/項目/macos代理/.build/function-completeness-1/staging`。本包完成五個分配檔案的修改，未執行 build、完整 package、App／agent 啟動、GUI、helper 安裝、TUN 或網路操作。root 負責最終 build／cache、普通 TUN 包封裝及 GUI 驗收。

普通 TUN 封裝現在經正式 `pack_fixed_baseline()` 產生單筆 `official-1.14.2` registry。entry 使用實際已寫入的 NativeRuntime.json；來源、已簽署 core bytes、build 字串、schema、catalog、政策及 reader manifest 都在產生前核對。此分支不讀取候選 receipt／patch，也不下載或選用替代核心。原 opt-in 雙筆 `pack()` 與既有 receipt／patch／來源／build pins 保留。

Transport 將兩種格式分開：單筆必須是普通官方基線，雙筆必須精確包含官方與既有本地候選。含 NativeTUN.json 的封裝只可載入單筆基線。`inspect()` 會再次對實際 bundle mode 與 manifest 驗證，保留 App／nested code seal、資源 digest、receipt／patch 及核心 SHA／CDHash 檢查。`load()` 在 TUN 封裝缺 registry 時拒絕。官方 entry 不可附 receipt 或 patch。

版本頁單筆模式如實顯示「固定官方基線」，提供選用／執行身分及相容資源詳情；替代選用、下載、切換與完整版本回復入口不提供。對應模型方法也在任何面板、下載、資料備份或選用操作前拒絕單筆模式。新資料根的 default／selected 來自已驗證正式 registry；保存選用狀態的未知 ID、digest 或單筆回復基準會拒絕並清空可用 registry／preferred composition，原狀態檔保留。既有精確選用 digest 規則保持，不做靜默遷移。

| 本包已做檢查 | 結果與證據界線 |
| --- | --- |
| 三個分配 Swift 檔 frontend parse | 通過；不是 typecheck／build |
| 兩個分配 Python 檔 py_compile | 通過；pyc 只寫本 review 目錄 |
| `official_entry()` 唯讀核對 candidate4 公開封裝及 stage 固定 Vendor | 通過；不寫 App、registry、config 或 store JSON |
| Python builder 拒絕十種更改後的 manifest 欄位 | 通過；僅記憶體參數的失敗檢查，不代替 Swift／seal／GUI 證據 |
| 原 public／package function signatures 與原核心／build／receipt／patch pins 比對 | 通過；before／after source 比對 |
| helper／NativeTUN 身分產生區塊比對 | 通過；該區塊沒有改動 |

完整記錄在 `before.json`、`after.json`、`static-checks.json`；五檔精確副本與差異在 `before/`、`after/`、`diff/`。root 及 staging 均無 `.git`，以副本與 SHA 保存，未初始化 Git 或建立 commit。

root 下一批必要驗證如下。目前全部為「未驗證」。

| 驗證面 | 使用實際最終候選的觀察與必要結果 |
| --- | --- |
| App／agent build | 共用 NativeTransport 同批重建 App 與 NativeRuntimeAgent，完成必要型別／編譯檢查；不得混用舊 agent |
| 普通 TUN package | 使用既有 exact helper binary、普通固定 core、無 fixture／version_candidate 封裝；registry entries 精確單筆、default official、manifest 與 NativeRuntime.json 完全一致；strict／nested codesign verify 通過 |
| helper／candidate 互斥 | helper + candidate 或 fixture 必須在建立目的 App 前拒絕；原後段 guard 也保持 |
| seal／pins | `NativeCompatibleRegistry.load()`／`inspect()` 在最終 seal 上成功；entry resources／policy／core SHA 與實際檔案一致；新 App／agent pin 及 manifest 身分對上 |
| 缺基線／未知 ID | 空 entries、未知 ID、重複 ID、錯 default、缺 TUN registry 一律拒絕；不提供 modules／subscriptions 可用 manifest |
| core／build／profile／schema | 改 entry core SHA、來源 SHA、build、相容 profile、schema／catalog、service／budget、fixture 身分必須拒絕；原件、worker、資料及 drafts 保留 |
| receipt／candidate 區隔 | 單筆附 receipt／patch 或在 TUN 包加入雙筆候選拒絕；單筆 `inspectReceipt()`／模型替代操作回傳 `compositionFixedBaseline`，不開面板、不下載、不寫選用／回復材料 |
| 封裝改 bytes | 對 owned 可覆核副本改 registry、runtime manifest、reader、policy、core／nested binary，應由 seal／pins 拒絕；此項不是以正常 source 重新封裝替代驗證 |
| 普通版本 GUI | 同一帶 helper 的最終 App 顯示「固定官方基線」與官方 selected；替代 target／import／download／confirm／preserve／rollback／open preserved App 控件不存在；實際 NSWindow capture／NSControl 紀錄 |
| App／agent 身分 | 普通 authenticated XPC hello／query／core check：App 與 agent 精確 SHA／CDHash、serviceName／manifestDigest 相符；未啟動 TUN 也能確認正常配對與 owned worker 回收 |
| modules 前置 | 沿用普通 GUI 與 owned 公開 module 來源，fetch／差異／adopt／regenerate／保存／重開正常；adapter 的 manifest、pin 及 composition basis 是 registry 正式官方 entry |
| subscriptions 前置 | 執行既有 `NativeProductSelfCheck.fcSubscriptionsProbe(repaired:true)`，兩公開來源由 `ncFactory`／`ncFinish`／`verifiedSave` 產生；不手寫產品 config／store JSON，不注入 versions.selected |
| Data history 回歸 | 執行既有 `fcDataHistoryGuardRegression()`／`fcDataCompletenessRegression()`：普通 module／subscription 前置可完成，未採用 drafts 在 restore 前拒絕，乾淨 saved history 可還原 |
| 保存選用負例 | 在 owned 根的選用檔給未知 ID／digest／單筆 basis：load 拒絕，原檔 SHA 保留，selected／preferred 不可作 adapters 可用基線；正常正式狀態重開保持官方 selected |
| 原双筆分支 | 既有 `NativeVersionsNegativeChecks` 的精確 packaged hash／receipt／patch／profile 拒絕契約仍成立；該 driver 明確要求 entries.count == 2，只能作原分支回歸，不能作普通 TUN 單筆驗收或替代本包 App |
| NativeTUN descriptor | 最終 NativeTUN.json core／helper SHA／CDHash保持 exact fixed bytes，agent SHA／CDHash／identifier 對應新 agent。helper 原始碼未變；舊 agent 信任證據不能替代新封裝身分核對 |

本包不改 helper 實作、固定 core/helper pins 或 NativeTUN schema。共享 Transport 會改 App／agent binary，封裝時必須重新取得新 agent 身分並簽署完整 App；helper 可沿用同一既有受控 binary。若最終驗收包括安裝／接管，新 App／agent pair 仍需 root 在已授權範圍另行取得對應實機證據，本包沒有操作已安裝 App／State／helper／TUN。
