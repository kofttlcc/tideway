# macOS 代理 App 專案規則

## 目前範圍
- 本專案是以 sing-box 為底層的完整 macOS 圖形前端，供個人使用；原生配置與全部 macOS 可用核心能力為主，Surge Mac 作介面及操作流程參考。
- 原生配置採用雙層架構（2026-11-25 核准解除早期「不得以原始 JSON 編輯器代替完整 GUI」條款）：以「強化版外層 6 大分頁進階摺疊表單 ＋ 雙向無損 JSONC 文字編輯器（含單節點／單規則 JSON 片段抽屜）」完整操作 sing-box 原生配置，取代舊 19 分頁設定視窗與 Schema AST 表單；不得以有限自訂模型或單一品牌相容子集縮減原生能力。版本、平台界線及驗收依主方案 v3。
- 既有開發暫停點見 `docs/handoffs/2026-09-11-macos代理App開發交接.md`；2026-10-02 的計劃修訂不解除暫停，恢復開發須另有明確指示。
- 使用者已明確調整順序：先聯網核實 Surge Mac 樣式，完成產品介面與功能開發，Xcode／簽署問題最後處理。不得再以簽署 gate 阻止不依賴簽署的實作；真實 helper 安裝、系統接管與日常版驗收仍須對應實機證據。
- 2026-10-07 使用者更新為「先交付可用第一版，再依使用問題迭代」，並明確要求首版支援包含遊戲的 TUN 全流量。依主方案 7.1a 優先完成首版所需 S6 接管／恢復及交付；S5 未完成擴充與完整 v3 驗收仍保留，不再作首版的全部前置。
- 2026-10-08 使用者指出節點配置難懂、參數入口難找，並要求依 Surge 的方式全面優化其他板塊，讓普通人易讀、易理解、易配置。依主方案 3.5 先修復整體導覽及設定流程；完整原生能力保留，簽署與特權實機限制不阻擋此介面工作。
- 2026-10-08 使用者再確認現階段只在本機自用、暫不考慮開發者憑證。依主方案 7.1b，首版採不需 Developer ID／公證的本機安裝與固定程式信任路徑；不得再以會員、憑證或完整 Xcode 阻擋候選準備。管理員批准、受保護安裝、精確程序身分及真 TUN／恢復驗收保持，實際系統安裝與接管另依明確授權執行。
- 保存或修訂計劃不構成 App 實作、安裝 helper、啟動代理或修改系統代理、DNS、路由的授權；相關動作須有使用者明確授權且當輪模式允許。
- 2026-10-09 使用者已明確要求實作主方案 7.1c：先補齊完整功能並完成隔離驗證，再準備免費 Apple Development 簽署候選，最後另行授權實際安裝／TUN。此新順序取代 7.1a／7.1b 的首版優先排序，保留既有成果與完整 v3 必要驗收。
- 2026-10-16 使用者明確改採 `project-orchestrator`，要求新的 T1 繼續優化且不再使用 6.1 Sol 作為 Worker。T0 負責管理、設計與針對性驗收；新會話內 T1 明確指定 `gpt-6-astra`／`medium`／`fork_turns=none`，依工作包取得限定寫入權。舊 Sol handle 不再續派，其成果、FAIL／UNKNOWN、單次批准消耗及停止點保持。T1 可在另行分配額度內派一層預設繼承設定的子代理；全專案活躍角色合計最多 5，同檔及干擾資源單一 writer。T0 不自行切換當輪或全域設定；工具接受參數與實際 serving 分別記錄。分包所有權、整合責任與實際狀態沿用 `docs/implementation/README.md`。
- 2026-10-16 使用者再調整優先順序：先完成尚未開發／未接線的必要功能，全部功能實作完成後列出完整清單，再進行測試工作。已實作但未驗證不視為缺實作；此階段不推進 W2 負例、GUI／runtime 批次或測試框架準備。開發期只做必要來源審查與非產品啟動的編譯，仍標「實作完成、待測」；完整必要驗收全部通過才可宣告產品完成。既有 B SYSTEM STOP、GUI／C HOLD、私鑰及系統權限邊界保持；每小時回顧依新順序維持。
- 免費憑證建立及實際使用私鑰的簽署由使用者在 Xcode 完成；Agent 準備建置／封裝、操作說明並唯讀驗證成品。不得操作 Keychain 私鑰、暗中降級簽署、放寬 Team／identifier／精確內容／受保護路徑／XPC 對端驗證，或以免費憑證推定 Network Extension／System Extension 可用。
- 2026-11-20 使用者明確授權：本機既有 Apple Development 個人憑證之候選簽署（透過既定 `HumanSigning.xcodeproj`／`Sign-XiliuApp`／`xcode_sign_step.sh` 呼叫系統 `xcodebuild`／`codesign`）由 Agent 直接操作執行，後續需要簽署時亦同。免費憑證建立仍由使用者在 Xcode 完成；嚴禁讀取或匯出原始私鑰檔、繞過 Keychain 授權鎖定、暗中降級簽署、放寬 Team／identifier／精確內容／CDHash／受保護路徑／XPC 對端驗證，或以免費憑證推定 Network Extension／System Extension 可用；簽署後仍須以 `validate_signed_app.py` 唯讀驗證成品，實際系統安裝與網路接管仍不自動執行。
- 2026-11-22 使用者明確要求（永久工作流規則）：後續每次完成程式碼更新與測試後，必須直接完成 `NativeCoreWorker`／核心（若有改動）與 Swift 產品重編、封裝、以本機 Apple Development 憑證完成簽署、通過 `validate_signed_app.py` 唯讀驗證，並產出最終可供使用者安裝的本機交付包（`local-delivery-surge-...-pkg`），於回覆中直接提供最終可安裝檔案路徑與安裝指令，**禁止再詢問使用者是否需要簽署**。實際系統安裝與網路接管仍由使用者自行執行或另行授權。
- 2026-10-16 使用者另明確批准原B平台包的隔離源碼開發，限既有protected-broker-next-1設計及新隔離副本。此批准僅解除該來源工作的等待批准狀態：不編譯、不測試、不簽署、不啟動產品／helper、不變更系統網路、不合入App；不覆蓋系統安全限制，新拒絕仍保存並停止。既有B停止原件與C23隱式簽署失敗保留，GUI／C HOLD不解除。
- 2026-10-17 使用者在功能優先目標中加入程式碼精簡：查找並清除有具體依據的不合理、過度設計或多餘程式碼。保留必要產品能力、公開契約、資料保護、原錯誤與資源回收責任；不以行數或重複外觀判定冗餘，不擴成全面重寫。既有來源及備份／失敗證據保持；實體檔案刪除依通用保護規則處理。全部必要功能完成後先列清單再測試，每小時回顧及B隔離限制不變。
- 2026-10-17 使用者明確批准 Dashboard 首次下載／運行中更新所需的隔離源碼契約擴充：僅 B5 新版本化資源描述、lease 入場及 check／apply／rollback／回執的新分支；舊分支驗證保持，不改 XPC 方法簽名或 DB schema。此為已指明的控制語義例外，不擴及其他公開契約；仍不編譯、測試、啟動、實際下載、簽署或合入 App，原安全及資料保護邊界保持。具體設計與分工沿主方案7.1e及implementation README。
- 2026-10-17 使用者另明確批准主方案7.1e第10點：在新 `.build/full-v3-integration-2/staging` 以最新A完整來源為基底，整合已接受B5，補Dashboard重新確認後的版本恢復，以及正常原owner完整shutdown的新版歷史回執與必要原證據保留。此為限定來源整合與新恢復／回執分支的直接批准；舊格式與驗證保持，不改XPC方法簽名或DB schema，原A／B5／根目錄不覆寫。仍不編譯、測試、啟動、實際下載、簽署、安裝或改系統網路，不涵蓋真正Agent-loss及persistent not-admitted；原STOP／HOLD與受保護範圍保持。

- 2026-10-17 使用者明確批准主方案7.1e第11點：在新 `.build/full-v3-recovery-admission-1/staging` 實作版本恢復五種操作的持久化 admitted／明確 not-admitted 決策、固定原請求保存與恢復 consumer，並新增所需的獨立 archive format-3／source-role及checkpoint format-2。此為指定來源控制／回執契約例外；舊格式、原責任與限額保持，原integration-2／A／B5／根目錄不覆寫。仍不編譯、測試、啟動、下載、簽署、安裝、變更系統網路、XPC方法簽名、DB schema或操作私鑰，不涵蓋真正Agent-loss／helper crash／重開機恢復；具體範圍與完成條件沿主方案及README。

- 2026-10-17 使用者明確批准主方案7.1e第12點Tor生命週期與受控caller隔離來源包：僅於新`.build/full-v3-tor-lifecycle-1/staging`新增managed bine控制／程序責任及Tor專用bridge／relay API，接原outbound，保留部分啟動owner、唯一Wait、首次錯誤、檔案／reader／sender／雙copy的實得收尾與資料。此為本點限定的Go API及caller語義例外；舊API路徑保持，原Tor入場拒絕不解除。仍不編譯、parser、formatter、測試、執行、下載、簽署、安裝、改系統網路、DB schema、碰私鑰、刪既有檔案或合入root App；原STOP／HOLD及真正Agent-loss、Tor完整效果契約等未完成項保持。
- 2026-12-01（WP-01 ~ WP-14 v21 升級與品牌統一）：全專案英文品牌正式由 `Xiliu` 統一更名為 `Tideway`（中文顯示名稱維持「汐流」），Swift 套件／目錄／目標改為 `TidewayApp`、`TidewayCore`、`TidewayDaemonCore`、`TidewayTUNCore`、`TidewayNativeDocument`、`TidewayNativeTransport`、`TidewayNativeUI`、`TidewayNativeValidation`、`TidewayTestSupport`，Go 模組為 `local.tideway/nativeworker`，Bundle ID 與服務前綴統一為 `local.tideway.*`，PF Anchor 為 `com.apple/tideway.tun`，安裝目錄為 `/Library/Application Support/TidewayLocal`、`~/Library/Application Support/TidewayNativeEditor`，並以 `LegacyXiliuMigration.swift` 與 `preinstall` 隔離墊片維持舊版無損就地遷移。既有歷史日期條目保留原紀錄不覆寫。

## 規劃文件
- 主方案：`docs/plans/2026-09-10-macos代理App開發計劃.md`。規劃修訂沿用此檔，先讀取現況並保護使用者及並行修改。
- 保留完整功能矩陣、架構、配置與腳本契約、排程、驗證、來源、假設及未決事項，不以摘要取代正文。
- 新主題依 `docs/plans/YYYY-MM-DD-<主題>.md` 命名，遇同名文件不得直接覆寫。

## 驗證與保存
- 2026-10-12 使用者要求：遇到一般源碼與官方資料仍無法解決的問題時，使用 [reverse-engineer-anything](/Users/lijt/.agents/skills/reverse-engineer-anything/SKILL.md) 參照 Surge。依具體問題限定成品靜態分析或已獲授權的執行觀察，區分實際觀察、推論與 UNKNOWN；沿用背景測試及受保護範圍，工具缺件不擴大安裝、設定或目標執行授權。
- 2026-10-11 使用者要求後續 App 測試盡可能在背景執行，避免遊戲被切出。測試不得主動搶焦點、切換前景或彈出選單干擾使用者；啟動參數之外，也須檢查 App 內的 activate、視窗及快捷鍵操作。確實需要前景的 GUI 驗收延後到使用者方便的時段，保留未驗證狀態，不以背景斷言代替必要 GUI 證據；此規則只調整測試方式，不改正式產品的正常啟動行為。
- 文件保存後讀回，核對全文、章節、表格、程式碼區塊及來源連結；文件檢查不代表 App 或網路行為已驗證。
- Swift 6 原生程式置於 `Sources/`，受控測試置於 `Tests/` 與 `scripts/`；執行方式與驗收狀態見 `docs/implementation/README.md`。
- 簽署／helper／TUN 架構 gate 未通過時不得宣稱日常版可用；受控 loopback PoC 不等同實際網路接管驗收。
- 非 Git 目錄採可核對備份，不自行初始化 Git。
- 2026-11-19 PTY 輸出與磁碟保護規則：專案目錄以 `.antigravityignore` 排除 `.build/`、`.backups/`、`_cold_archive_20261114/`、`docs/evidence/`、`Vendor/go-modules/` 與靜態目錄檔；`native-catalog.json.zlib` 採 raw deflate 二進位資源避免 shell `grep` 吐出數十 MB 單行輸出；任何 `grep` 仍須加 `--exclude-dir='.build' --exclude-dir='Catalog' --exclude-dir='evidence' --exclude-dir='go-modules' --exclude='*.json'`（或限定 `--include='*.swift' --include='*.go'`）並搭配 `| head -n 100`；嚴禁對 `.system_generated/tasks/*.log` 與 `steps/*/output.txt` 執行無上限 `cat`／`tail`。大型狀態或目錄型別須維持 `CustomReflectable`（`@MainActor` 類別以 `nonisolated` 實作）避免 Swift Testing `Mirror` 展開暴吐；所有 `swift`/`go` 建置與測試指令一律透過 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 執行（內建檔案落盤與 PTY 64 KB 熔斷）。
