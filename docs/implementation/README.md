# 汐流：實作與驗收狀態

> **2026-11-14 SOP 重整開發推進狀態（Phase A–E1.1）：去毒可攜、架構瘦身（13 正式 Targets／5 Products）、背景無頭測試 100% 通過與未簽署預封裝候選就緒；前景 GUI 與實機 TUN 仍待驗證／簽署授權。**
> - **已完成編譯與無頭實測**：`swift build` 通過；5 個隔離 `.testTarget` 背景無頭執行 **22 / 22 PASS**；`NativeCoreWorker` Go 離線測試 **8 / 8 套件（11 / 11 Tests）PASS**；未簽署預封裝 `.build/release-candidate/XiliuApp.app` 通過純唯讀 [validate_signed_app.py](../../scripts/validate_signed_app.py) `--allow-unsigned` 結構／清單／Catalog／無測試旗標檢查（零 Keychain／私鑰存取）。
> - **交付清單與手簽指引**：[2026-11-14-開發推進完成清單與Xcode簽署指引.md](2026-11-14-開發推進完成清單與Xcode簽署指引.md)（涵蓋 Step E1.2 免費 Apple Development 手簽與 Step E2 操作順序）。
> - **尚未驗證／待授權項目**：[2026-11-14-前景GUI與實機TUN待驗收清單.md](2026-11-14-前景GUI與實機TUN待驗收清單.md)（前景互動 GUI 均標 `UNVERIFIED`；特權安裝、系統代理／DNS、`utun` 遊戲 UDP 與 `Agent-loss`／重開機復原均標 `PENDING_USER_XCODE_SIGNING_AND_EXPLICIT_AUTH`）。

> **2026-10-16 最新：revision 199，使用者已明確批准 B 平台包隔離源碼續作。** 四個Astra T1在新B5副本分工Go可信入場／FD所有權、Swift資料與啟動接線、安裝／snapshot驗證及原caller來源通道；T0統一管理與來源審查，同檔單一writer。本次不編譯、不測試、不簽署、不執行產品或系統操作、不合入App；系統限制仍優先。原B停止證據與C23隱式簽署邊界失敗保持。功能完成後再列清單測試，每小時回顧延續。

> **2026-10-16 最新：revision 197，W2 running-success 的一次背景真流程已限定通過。** 新Astra T1依使用者直接批准完成候選／隔離根及唯一一案；T0讀回新CAS與apply均1→2、空lifecycle pending解除、official-1.14.1真核心回讀及completed checkpoint。App20522／runner20521原wait0，未逾時／重試；readiness UNKNOWN及lifecycleCoreUnknown保持。Agent自身OS exit仍UNKNOWN，舊FAIL不回填。本次single-use grant已消耗，兩新T1均已完成目前工作包；普通GUI、其餘W2／完整v3及P6/P7未完成。

> **2026-10-16 最新：revision 196，Astra 修復與固定執行配方均已接受，等待新一次實際準備／執行批准。** 新T1完成三檔來源修復、最終App／Agent編譯及75項純值檢查；T0再接受新候選的固定spec與三腳本。原runtime FAIL保持，新產品流程尚未執行。已提出一次條件式批准：新候選及隔離根準備通過T0核對後，只跑一次背景running-success；未收到批准前不封裝、簽署或啟動。兩新Astra T1均已完成目前工作包，舊Sol不再續派。

> **2026-10-16 最新：revision 195，新的 Astra T1 已完成 W2 空批次來源修復。** T0已核對三檔最小diff、最終App／Agent原compile wait0、75項產品helper純值檢查及來源／object pins。核心readiness仍UNKNOWN；只在原批次、kernel身分及無腳本責任全部可證時解除該pending。舊missing-CAS FAIL保持，實際新W2流程未驗證。同一Astra T1接續準備固定spec／封裝及單案腳本的未執行副本，尚未封裝、簽署或啟動產品。舊Sol不再續派；GUI／B／C停止點與P6/P7保持。

> **2026-10-16 最新：revision 194，已改由新的 Astra T1 繼續優化。** 依使用者最新要求，新建會話內 `/root/w2_lifecycle_closure` 與 `/root/w2_readiness_cause`，兩者工具明確接受 `gpt-6-astra`／`medium`／`fork_turns=none`，actual-serving 未驗證。前者的零項 lifecycle 收束設計已由 T0 核定，正實作三檔最小修正與必要純值測試／App及Agent編譯；後者的唯讀診斷已接受，確認無listener的正式路徑可合法維持readiness UNKNOWN。原 Sol A completed／idle99，不再續派；T0＋兩 T1=3、child0。來源修正及非啟動檢查已獲續行授權，新封裝／簽署／產品執行、既有 GUI／B／C 停止範圍仍未解鎖。原 revision 193 FAIL 與原始證據保持。

> **2026-10-16 最新：revision 193，單案診斷完成，直接阻擋原因已確認，產品仍FAIL。** 新觀察回條實證lifecyclePreparationRetained；pending精確指向第一次apply的count=0／outcomeUnknownNoReplay腳本批次，後續apply request及CAS皆1→1。App14918／runner14917原wait均1、約25.44秒，沒有逾時或重試；原A已completed／idle99，本次single-use grant已消耗。初始readiness UNKNOWN原因未查明，未修碼；舊FAIL／UNKNOWN、後兩案未驗證、完整W2/v3、GUI及P6/P7缺項保持。

> **2026-10-15 最新：revision 173 候選3的一次背景完整輸出流程已限定通過。** 固定四案與50項檢查通過，App58401／runner58400原wait0；前三成功Worker原exit0，第四output-limit負例原exit9、37-byte診斷marker及收尾保持。候選與保存後來源的55,080-byte日誌／71,432-byte結果逐byte一致，包含BOM／Unicode／CRLF／尾段。本次single-use grant已消耗，原A completed／idle182；無重試。Agent自身OS exit仍UNKNOWN；普通GUI、重開、races、完整P5/v3與P6/P7未完成，舊候選FAIL不回填。

> **最新執行方向：2026-10-16 使用者更新（非排程補記）**。先完成尚未開發或未整合的必要功能，全部完成後列完整清單再測試。W2 remaining-cases已停止且新包零寫入／零執行；本次完成C23來源整合，未啟動測試支線。每小時automation已讀回ACTIVE並同步功能優先。來源盤點不等於全功能完成；原B安全停止仍阻擋平台、原Agent異常消失／not-admitted及相依初裝／更新。C23的SwiftPM隱式ad-hoc簽署已保存更正，後續不可再將product build概稱無簽署；不重編／清理掩蓋。完整目標保持未完成。

> **2026-10-14 目前進度：完整 v3 尚未形成新的完整交付版。** 已接受的表單、訂閱排程、版本升降／回復及 DATA／P2 限定成果保持。替代 T1-A 已完成原三程序收束；候選 6 第一 App 的事件／Panel／Logbook 已限定接受，舊 FAIL／UNKNOWN 保留。**候選 11 已在同一自建資料根完成背景跨 App 初載、原 tail 補讀（60→71 筆）、去重及 pending Task／caller 正常 await；實際不顯示視窗、不啟用 App，原 App wait 0、15 項收尾通過。原 runner 仍為 FAIL：新增正常退出 archive 的完整原始回條沒有保存，receipt SHA 尚不能獨立核對。** T0 已接受上述背景產品流程與資料保留的限定結果，未宣告整包通過。第二 App 普通 GUI 依使用者避免遊戲干擾的要求延後；副本／portable 準備支線已停止，不重跑已接受 worker。完整逐能力 GUI、P3、P4 真崩潰與其餘恢復、P5 其餘驗收、C master256／boundary review hold、B SYSTEM 停止、P6 使用者免費 Apple Development 簽署與 P7 另授安裝／TUN 仍未完成。最近有變更的實際回顧為 10-14 13:50 +08（revision 146）；期間無變更心跳已核對且未追加重複文件；原定13:31及17:31未準時執行，18:43至21:43沒有按時回顧證據。10 月 11 日 19:09／20:09／21:09 及10月12日01:13–11:13缺按時回顧證據，不補記為完成。10-13 15:14／16:14／17:14／18:14缺按時回顧證據，不補記完成。19:46、20:53及22:57心跳已完成核對；21:57已回顧產品修正。先前原定23:57，實際於10-14 00:13完成剩餘結果回顧，不補記為準時；下一筆預定10-14 14:50 +08。候選 11 結果見 revision 91；revision 93 已接受正式真時鐘 cron → 真 JSC → 停用及正常收尾的限定無視窗結果，binding／control 仍為注入，Core／XPC／GUI 與完整 P5 不因此通過。revision 94 已確認並派修模組到腳本的產品接線缺口，尚未驗收。revision 96 已保存兩檔未編譯變更與已接受設計；使用者於 23:29 批准新的替代 T1-A 及持續派工，revision 97 已建立並確認實際執行；revision 98 的六檔模組／腳本接線與最終編譯已核對，專用背景入口修正後的四產品編譯已通過；revision 101 的 candidate-2 背景整合測試為 FAIL：17 項本地資料／守門檢查通過，啟用流程在腳本上傳所需 XPC 握手收到 outcomeUnknown，尚未到 freshness／真核心／JSC；原 App wait 1 與完整回條已保存。revision 102 的獨立純握手診斷在 NSApplication 初始化／RegisterApplication 階段 SIGABRT，原 wait −6、沒有 hello／shutdown；精確 crash 已保存，註冊失敗具體原因仍 UNKNOWN。revision 103 已接受同一純握手候選在正式權限流程下的 hello／同 Agent shutdown／背景邊界，App wait 0；這支持執行環境影響前置，不回填兩個舊 FAIL。revision 104 的原 candidate-2 新隔離整合仍為 FAIL：authenticated XPC、未套用 freshness 負例與真核心 check 已走通，19 項通過；driver 把 script-only 的 original-jsonc 也要求 composedProof 而失敗。運行中核心有 kernelObservedCurrent，原 shutdown 已回收 child；新舊腳本、來源範圍停止及共享回退尚未走到。revision 105 已接受修正後 candidate-3 的一次背景整合：67 項檢查通過、原 App wait 0，精確原始配置與含 native patch 配置均有真核心身分及輸入證據；六個真 ScriptWorker、更新／移除／改名、來源範圍停止與共享回退通過。所有舊 FAIL 保留，普通 GUI、live partial-stop 與完整 P5 仍未驗證。revision108已接受腳本連線策略candidate-2的一次背景產品流程：49項檢查、指定policy的真GET/CONNECT、關閉前後Core/listener及原文恢復通過，原App wait0。candidate-1 FAIL保留，普通GUI與完整P5未驗證；revision109已限定接受網路條件／readiness與cron時區／睡眠表單的背景產品流程：54項檢查、兩個真syntax children及原App wait0；runner因讀取未序列化的joined計算屬性仍保留FAIL。revision114已限定接受原生生命週期candidate-2：48項檢查與原App wait0；三次READY Core均使用指定264-byte配置且listener實證對應，四個真event、舊版本、empty/UNKNOWN不補發及原owner joins通過。兩個cold worker退出狀態9保留，不稱四者自然exit0；candidate-1原PASS及必要fixture缺口不改寫。普通GUI、真切網／睡眠與完整P5仍未驗證。revision117已限定接受module Panel原生接線：18項純資料檢查與42項一次背景流程、App89500原wait0／runner成功；三個真JSC工作的兩次成功與預期exception、舊active／新current及同Agent收束通過。po0fw只做靜態解析／編譯，GUI及完整P5仍未驗證；revision119已限定接受普通獨立Panel編輯流程：54項背景檢查、三個真syntax children、原App95486 wait0及收束通過；普通GUI仍未驗證；revision121已接受原owner正常退役封存的有限設計；revision125已核對候選2第一App真實執行FAIL：原wait1、正常收尾與owner封存有直接證據，第二App未啟；失敗定位為checker混淆原始來源與外部資產，revision126已接受局部checker修正、四產品build及候選3固定入口準備，候選2原FAIL保留；revision127已執行新直接批准的一次候選3流程：第一App／原owner封存與第二App新Agent歷史CAS限定接受，第二App配置恢復因rollbackContextChanged失敗；本次批准已用完，revision128已核對錯誤model基準並派兩檔局部修正；revision130已依使用者新批准完成候選4一次背景流程：兩App原wait0，原owner正常封存、新Agent歷史CAS與原配置／非空資產恢復限定通過；本次批准已用完，真crash／wasRunning=true恢復與完整P4仍未驗證。revision131的四檔修正、最終App編譯與固定候選保持；revision132已執行使用者批准的一次前景驗證，在配置匯入的系統路徑欄位發生中文字遺失後停止，App原wait0正常退出。模組與加密結果等8項必要案例未完成，此次GUI驗證未通過。revision133已依新一次批准完成導航式重驗並正常退出：完整中文來源定位、模組採用／配置變更／重新產生與候選拒絕有有限GUI及保存資料證據；原文輸入持續缺少標點，第一項未通過、其餘七項未執行，format為0。原失敗保留，此次單次授權已消耗。revision135已依「只接受自動輸入」核實Cua setValue公開介面，停止人工方案及不能直接複製的文件庫支線；原T1-A的全自動GUI在工具前置停止，八項未執行、App／輸入／format0；工具宣告與巢狀清單已分開釐清。revision139的前置程序查詢失敗保留。使用者再批准後，revision140已啟動唯一普通App，但首次匯入點擊被Cua狀態守門攔下而停止；原App wait0正常退出，App1／文字輸入0／format0，八項仍未執行。未自動重試，工具觸發原因UNKNOWN。revision142已執行新一次直接批准：首次匯入沒有觸發守門例外；參數撤回後仍顯示pending-owned.invalid，第一項未通過、其餘七項未執行，format0。Cua正常Quit回報App quit，但原App85378仍在、原Popen wait未返回；收尾及UI對原PID連結未驗證，沒有新增整項GUI通過。revision143已完成12:50方向回顧及限定源碼／堆疊查核；使用者另批准的原PID正常收尾在System Events讀選單時被macOS輔助使用拒絕（-25211），沒有點擊退出，原wait仍待結。未重啟或重試GUI。revision144的三檔明確撤回同步修正及XiliuApp編譯已由T0限定接受，原build wait0；本包App／GUI／測試0，未建立新bundle，普通聚焦撤回／IME及舊GUI根因仍未驗證，revision145已收到原App85378於13:21:31退出0的原child.wait，退出原因與logical joins仍UNKNOWN／未驗證；新candidate-A-module-discard-reset-1已通過T0靜態核對，產品執行0；下一輪單次前景方案已準備但尚未獲准，須先核對原PID／單一候選程序／Logbook隔離root，才可輸入或開始八項案例。下方 C16 為先前已交付候選。

> **2026-10-09 最新交付：候選 16 已修復 Snell 缺少參數的問題，72 類基本新增／修改／保存重開通過。** 144 輪完整內容與文件身分比對一致，72 個測試 App 正常退出；OpenVPN、一般 map、DNS 文案、Data 歷史與文件切換的限定修復／回歸亦有對應證據。完整 81 列要求仍為 **9 未通過、72 未驗證**；Script／Panel／網路條件、完整 Logbook、核心升降／回滾與全 GUI 覆蓋仍有缺口，真 TUN／遊戲與恢復未驗證。

交付：[C16 App](../../.build/function-completeness-1/bundles/candidate-16/Xiliu.app) · [C16 本機更新包](../../.build/function-completeness-1/bundles/candidate-16/Xiliu-local-update.pkg) · [81 列功能對照](../evidence/function-completeness-1/function-crosswalk-candidate-16.md) · [本輪驗收及證據界線](acceptance.md#全面功能完整性測試2026-10-08function-completeness-1)。App SHA-256 為 `06fb2cb19de401fe3a551581309b78d58c0b2b68e1c05003f13f6448d88c9c5b`；更新包為 `905288662c691b1b6cd119be4d11e758bec0cf3191e4cf391fa4be0c080ab240`。已安裝版本尚未更新；本輪使用隔離資料，沒有執行系統接管。實際更新與 TUN 操作仍按專案規則另取明確授權。

以下帶日期的區塊保留過程與歷史證據，當時的「進行中／尚未交付」不代替上述最新狀態。

> **候選 14 的定向補驗通過，全面完整性仍未通過（2026-10-09）。** OpenVPN type／六種 network、Hosts／Trojan map 的指定普通 GUI 操作及六輪完整保存重開已由 T0 核對；六類客戶端 TLS 的 12 次保存重開與實際核心 check 亦通過，沒有進行外部握手。固定核心 DNS／路由／selector 的 8 項本地行為及最終 275 件材料已核對。72 類最終最小保存重開與 81 列證據對照繼續收尾，更新確認入口、正式更新與 TUN 仍未驗證；詳見[本輪結果與限制](acceptance.md#全面功能完整性測試2026-10-08function-completeness-1)。

> **固定核心通訊與更新準備已有新增證據（2026-10-09）。** HTTP、SOCKS5、Shadowsocks、VMess、VLESS 的所選 loopback 配置通過適用的 TCP／UDP、錯誤憑證負例及正常回收；T0 已核對固定核心及 362 件材料。非特權 Swift 更新演練 15 項、Finder alias 演練 5 項通過，原失敗保留；新 App／agent／helper 與固定更新包整合仍在進行。這些不抵充最終 App GUI、正式安裝、真 root 服務、普通應用程式入口及 TUN 驗收，詳見[本輪限定結果](acceptance.md#全面功能完整性測試2026-10-08function-completeness-1)。

> **72 型別首輪已測試，修復與補驗持續進行（2026-10-09）。** 固定候選 8 的前 72 案恰覆蓋全部有效 factory：42 份配置通過核心 check、22 未通過、8 未走到核心檢查；後者包含五次整案逾時和三次憑證供應者測試導航缺步驟。新確認的 OpenVPN／map 控制項與 DNS 文案缺陷、SSM API 缺值觸發的核心 panic，以及合法參數／引用正例均按原失敗逐項處理。這些數字不代表所有欄位或日常功能已通過；詳見[本輪驗收與固定首輪紀錄](acceptance.md#全面功能完整性測試2026-10-08function-completeness-1)。

> **FUNCTION-COMPLETENESS-1（2026-10-09）：Snell、訂閱、Data 歷史還原及共用字典清單的定向修復已通過，全面完整性仍未通過。** 候選 6 的 Snell／訂閱及候選 8 的歷史 guard、乾淨還原、字典內清單、保存重開與正常 Quit 均有指定工程 GUI 證據。72 個有效型別的逐項普通 GUI 與核心檢查進行中；新查出 OpenVPN 普通 type／network 及一般 map 控制分派缺陷，待 GUI 重現與修復。Tools 真正儲存視窗及全部巢狀分支仍未完成。Snell 六種 loopback 配對均有 TCP／UDP 回送，但 unsafe-raw 不以 PSK 加密或拒絕，原錯誤 PSK gate 的 FAIL 5/6 保留。詳見[本輪狀態與保留失敗](acceptance.md#全面功能完整性測試2026-10-08function-completeness-1)。已安裝 App 尚未更新，真實資料保持，未執行系統網路接管。

> **2026-10-08 使用者實測：Snell 新增後沒有參數可配置，全面完整性未通過。** 已啟動 FUNCTION-COMPLETENESS-1，從已安裝 candidate-2 的普通操作重現並修復，同時逐類型、逐功能核對；此前代表 GUI／core check 不作全功能完成證據。使用者已自行安裝，應用程式入口已修補；真 TUN／遊戲與恢復仍未驗證。範圍與進展見[全面功能完整性驗收](acceptance.md#全面功能完整性測試2026-10-08function-completeness-1)。

> **2026-10-08 本機自用候選已交付，實際安裝與接管尚未驗證。** LOCAL-SELF-USE-TUN-1 [candidate-2 App](../../.build/local-self-use-tun-1/bundles/candidate-2/Xiliu.app) 與[本機安裝包](../../.build/local-self-use-tun-1/bundles/candidate-2/Xiliu-local-install.pkg) 不需 Developer ID／公證。已通過最終安裝包靜態核對及同一 App 的普通 GUI 設定、check、影響預覽與退出；已修正候選1的安裝腳本與服務詳情操作失敗。5350項受保護內容保持。管理員安裝、跨權限 XPC、真 TUN／遊戲及恢復仍未驗證，不能宣告可用首版；詳見本文末本機自用候選記錄及[驗收](acceptance.md#本機自用候選2026-10-08local-self-use-tun-1)。

> **2026-10-08 節點參數表單新版已交付，代表 GUI 工程流程通過。** [UI-NODE-CONTROLS-2 最新 App](../../.build/ui-node-controls-2/bundles/candidate-4/Xiliu.app) 已把協定、加密、TLS、傳輸、多路複用、清單、鍵值及引用接到連續任務表單，最後一次檢視並確認。最終同一候選已從空白配置完成 SS／VLESS、策略、DNS／TUN、保存、重開、固定核心 check 與正常退出。使用者對易用性的接受仍未驗證，完整原生類型逐項驗收與實際 TUN／遊戲流量也未提升；詳見本文末本輪記錄及[最新驗收](acceptance.md#節點與共用參數按鈕化配置2026-10-08ui-node-controls-2)。

> **2026-10-08 首次 GUI 設定與搜尋停頓修正已通過受控流程，TUN 首用驗收仍未完成。** [前一搜尋修正版 App](../../.build/s6-first-search-1/bundles/candidate-1/Xiliu.app) 已包含從空白建立配置的 GUI 流程及全目錄搜尋修正；本機實測首次搜尋約 1.79 秒、選取後約 1.86 秒可操作，兩段合計約 3.65 秒。候選仍為 ad-hoc，尚未正式簽署／公證、註冊 helper 或實測 TUN／遊戲流量，不能稱為可用首版。原 S6 candidate-2 與其 19 項受控檢查、E04／E05 WIP 均保留；新 App 的 GUI 證據與舊包 runtime 證據分列。依[主方案 7.1a](../plans/2026-09-10-macos代理App開發計劃.md#71a-2026-10-07-使用者更新先交付-tun-首用版再迭代完整-v3)繼續；詳見本文末首次設定與搜尋修正記錄。

> **2026-10-07 目前開發位置：** [S5-NATIVE-SUBSCRIPTIONS-1](../evidence/v3-s5-native-subscriptions-1/completion.json) 的 E03 與直接相依 E09 已接受明列的受控成果：完整原生訂閱來源／身分／排序、引用與衝突、公開材料映射、歷史與組合回復、即時選取過期及 close／Quit。E01 覆寫層、E02 模組與 S4 DATA／ASSETS／VERSIONS 保留各自證據範圍。E04 隔離 JSC 與 E05 指定策略 HTTP broker 已留存未編譯 WIP；E06 網路條件／事件、E07 cron／Panel、E08 po0fw 與相容差異仍須完成，優先於它們交付 TUN 首用版。原生 chooser 正向、physical Desktop、完整 M、O01／O06／R09、完整 S4–S7 與 R01–R13、系統接管及日常版均未宣告通過。

> **2026-10-06 續行前回顧：** 已完成使用者要求的偏離目標／不必要功能／過度開發、設計及測試評估，見本文末「2026-10-06 開發回顧與執行修正」。主要問題是驗證工作過重及產品整合落後；停止把歷史逐圖覆核當成開發前置，完整 v3 範圍與 R01–R13 保持。舊 blocked／waitingOnApproval 敘述是原時點記錄，不代表目前仍受同一限制。

> **2026-10-02 v3 已恢復開發：** 已依使用者明確指示啟動 [主計劃 v3](../plans/2026-09-10-macos代理App開發計劃.md)，並建立兩個獨立 Desktop T1 執行 S0。當前狀態以本文「2026-10-02 v3 恢復與多任務分工」及派發記錄為準。下文 2026-09-11 的實作與測試記錄保留為歷史；有限模型、子集匯入及固定關閉的原生選項屬待調整差距，不是新版功能上限。v3 產品實作及 R01–R13 尚未宣告通過。

更新：2026-09-11，Asia/Hong_Kong。規格來源：[主計劃](../plans/2026-09-10-macos代理App開發計劃.md)。使用者已調整順序為先完成产品介面及功能，最後處理 Xcode／簽署；完整 P0 與日常版驗收標準仍然保留。

**原生 App、RuntimeAgent、配置編譯與腳本執行已實作，正在補齊功能及端到端驗收。系統代理、TUN 與日常穩定版尚未完成。**

## 目前實作

- SwiftUI／AppKit 產品有總覽、策略、規則、DNS、連線、模組、腳本、設定檔、Logbook、偏好設定十頁；提供表單／文字編輯、策略選取、來源匯入、腳本參數與網路條件、加密備份還原，以及 AppKit 選單列／Panel 子選單。前一產品包已渲染十頁，後續變更另有針對性渲染；當時 RuntimeAgent 未連線，不能代替按鈕操作驗收。
- 原生 JSONC 保留註解、未知鍵與來源，表單及文字共用文件模型；外部修改衝突保留雙方版本。ProfileStore 有 revision、歷史、原子交換、加密來源快照及 Keychain 引用。未知執行欄位列阻擋報告。成功版本頁可讀取最近 10 份歷史，覆核後恢復至草稿，保留當前 ID／revision，保存建立新 revision；核心維持原狀。歷史檔 ID／revision 或覆核 digest 不符即拒絕。
- ProfileCompiler 產生固定 sing-box 1.14.0 配置。HTTP、SOCKS、Shadowsocks、VMess、Trojan、TUIC、Hysteria2 已通過固定核心 check，並以同版本 loopback 真伺服器驗證 11 個 TCP／UDP／TLS 案例；未涵蓋第三方公網伺服器。select／url-test、Rule／Direct／Global、基本 domain/IP/port/protocol/process、AND/OR/NOT、固定快取 RULE-SET、DNS 與 Host 已有映射。
- Surge 專用 parser 轉換 Proxy、Proxy Group、General、Host、Rule 子集及已快取 Script，形成原生工作副本。存在阻擋項時不建立可套用設定。EffectiveProfile 將模組參數、General 清單、ipv6、Host、Rule、固定腳本來源接入實際編譯；多模組歧義、未支援區段與來源雜湊改變仍阻擋。
- 基本節點訂閱有新增、手動更新及停止追蹤，只接受 Surge Proxy 清單；URL 加密保存，節點 ID 由訂閱命名空間及名稱穩定產生。更新先解析為候選，覆核增刪改後替換自有節點；保留 10 份先前來源與節點引用，可回復。跨來源同名或 ID／所有權衝突拒絕，失效策略引用由 compiler 阻擋。實際 loopback HTTP 下載、穩定 ID、候選核心 check、回復及失敗保留已驗。
- 模組與腳本支援本地／URL 匯入、加密候選、雙欄原文與有限逐行差異、捨棄、採用及最近 10 份回復。新程式碼採用後停用；模組主來源與固定子腳本成組回復。腳本本地編輯保留原遠端下載網址。候選／歷史只作 metadata，不自動套用或執行；備份核對其來源及認證引用。
- ManagedCore 使用 posix_spawn 管理自身 sing-box，check／start 使用同一份記憶體 bytes 經 stdin 傳入；CLOEXEC_DEFAULT 僅繼承明確映射的 stdio，實測無關非 CLOEXEC descriptor 不會傳給子核心。CoreAPI 固定 protobuf/gRPC-Web，模式、策略、重測、連線、流量與日誌已接入 runtime；真實 CONNECT 驗證非零速率及累計。
- DIRECT 目的地解析經同核心的私有 TCP DNS 入口返回 DNS router，避免 selector 的 DIRECT 分支略過自訂上游。真核心驗證 Host 命中不查上游、FakeIP 啟用時 DIRECT 使用自訂真 DNS、Direct 模式不沿用外層快取。橋接不保留原連線的程序、來源或認證 metadata，只聲明 domain／query／mode 類 DNS 條件。系統 DNS 接管未完成。
- NativeScriptSupervisor 使用獨立 App Sandbox JSC worker，ScriptHost 有受控 HTTP、加密 persistentStore、通知及已映射控制 API。system libcurl 明確指定 DIRECT 或 broker 代理，具取消、timeout、redirect、cookie、大小限制；不同 policy 不靠改全域 selector。持久 external-operation ledger 拒絕自動重送 unknown 操作。
- RuntimeAgent 已接 cron／event／generic／Panel、網路條件及 epoch，最多兩個脚本；Panel 超容量排隊。profile／revision 更換及取消使舊結果無效。cron 正常 timer 跨 tick 只觸發一次，重啟／睡眠依 skip／catchup-once；Panel 開啟子選單才按間隔檢查。實際切網、睡眠及 GUI 常駐全鏈路待驗。
- 加密備份保存允許的 App 資料及秘密引用，採 PBKDF2-HMAC-SHA256 600000 次、隨機 salt、AES-GCM。先以隔離 vault／新目錄驗證，拒絕覆寫，失敗回收本次新增秘密。原始資料加秘密上限 48 MiB、4096 檔案／引用、封裝上限 128 MiB，讀入即限額。已提供停止後切換還原資料、重啟沿用及返回前一份資料；切前檢查原檔清單、解密與認證，保留未知外部操作及排程高水位。還原資料被修改、密文損壞或防重試紀錄損壞時拒絕切換／啟動。資料根指標不隨備份轉移。
- sing-box JSONC 子集匯入轉為原生工作副本，完整來源加密保存；不轉送任意原始 JSON。固定核心 check 後建立設定檔，operation ID 防止重複匯入。匯入憑證先進記憶體暫存，阻擋時不提交；vault 部分提交失敗會補償。若設定檔提交已可能完成而 fsync 報錯，保留憑證避免破壞已寫入設定，可能留下待清理引用。
- 匯出選單支援原生 JSONC、原始來源、可執行 sing-box 1.14.0 與明確差異的 Surge 子集。先顯示報告，再選擇保存位置。sing-box 檔不含 App API／broker；原始認證保留，實際匯出及再匯入檔均完成 4 MiB loopback 代理傳輸。Surge 文字往返通過，不代表 Surge App 接受或執行驗證。
- 本地覆寫以獨立 `localOverrides` 欄位保存，支援模式／Global 策略／IPv6／日誌／入口／略過清單／DNS final、位址策略與 FakeIP。nil 沿用、空清單取代；工作副本 → 本地覆寫 → 模組。差異逐欄列出、未知鍵及無效結果阻擋。真 runtime 已核對覆寫後入口與模式；UI 點選尚未驗。
- Agent 的既有 500 ms tick 已接入核心退出清理，撤銷 API／腳本／隊列及失效即時資料。shutdown 永久關閉派送、等待 ScriptWorker，並回收 ManagedCore 的 run／check／停止中子程序；新版包與實測見 [核心退出與停止](core-exit-lifecycle.md)。
- root helper 仍為 inspect-only PoC；沒有系統設定 writer、TUN 或正式安裝器。observer、journal／所有權模型的測試不代表實際接管成功。

## 實測證據

| 驗證 | 證據 | 結果與邊界 |
|---|---|---|
| 原生邏輯 | [native-sleep-checks.txt](../evidence/native-sleep-checks.txt) | 167 項通過；涵蓋既有配置、helper、程序觀察及受保護核心載入 |
| 核心退出／Agent 停止 | [core-exit-sleep-regression.json](../evidence/core-exit-sleep-regression.json) | 新包十項通過；无 GUI polling 的退出取消、一般下載等待、四個真 worker 回收、pending check 與並行 shutdown；見 [生命週期界線](core-exit-lifecycle.md) |
| 睡眠／喚醒腳本派送 | [sleep-runtime.json](../evidence/sleep-runtime.json) | 新包 15 項通過：睡眠拒絕派送、worker 回收、cron skip／catch-up、舊 tick 世代、並行 sleep／wake 及延遲控制；直接方法呼叫，非實體睡眠，見 [驗證界線](sleep-lifecycle.md) |
| 產品核心可信載入／程序 | [core-trusted-installation.json](../evidence/core-trusted-installation.json) | 前版核心六項通過；當時私人副本由 manifest 綁定真程序及三個 listener，修改後拒絕重新授權，停止後失效；非 root／Apple 安裝證據 |
| 產品核心 listener／程序 | [core-process-listener.json](../evidence/core-process-listener.json) | 前版核心六項通過；當時包內核心持有 mixed／API／DNS TCP listener，完成 4 MiB 代理傳輸並在停止後失效；沒有系統 DNS 53 或正式 helper 接管 |
| DNS 真實查詢 | [49 項回歸](../evidence/dns-process-integrated.json)／[54 項 detour](../evidence/dns-detour-process-integrated.json) | 目前產品包核心兩組全部通過：既有加密／bootstrap／分域，加上 SOCKS／HTTP 路徑、拒絕與 IPv6 上游；見 [detour 邊界](dns-detour-validation.md)，不是系統洩漏驗收 |
| 協定回歸 | [protocol-process-integrated.json](../evidence/protocol-process-integrated.json) | 新包 11 個 TCP／UDP／TLS 案例與 2 項輔助檢查通過；同版本 loopback，非公網第三方互通 |
| 規則真流量 | [63 項規則](../evidence/rules-process-integrated.json)／[16 項程序 transport](../evidence/process-transport-process-integrated.json) | 新包全部通過，原六個程序正向修復；[40 項來源規則](../evidence/source-rules-process-integrated.json) 亦通過。程序 burst／GUI／TUN 仍未驗收，見 [整合與限制](process-owner-fallback.md) |
| 原生核心與 runtime | [product-sleep-regression.txt](../evidence/product-sleep-regression.txt) | 本批睡眠修正產品包 30 項通過：七協定 check、真核心模式／策略、4 MiB CONNECT、非零流量、DNS fixture、Panel 排隊／快取失效、過期 revision、還原啟用／重啟／返回與密文損壞拒絕 |
| 連線關閉 | [TCP](../evidence/connection-sleep-regression.json)／[UDP](../evidence/udp-connection-sleep-regression.json) | 本批產品包 TCP／UDP 各七項活動／關閉檢查通過；見 [連線驗證](connection-validation.md) |
| AppModel 編輯及併發 | app-draft-checks.txt、app-source-model-checks.txt | 實際 AppModel 檢查 raw/form 交替、註解、無效 JSONC／ID 拒絕、延遲訂閱回應不復活已移除項目；傳輸 fixture，非 XPC／GUI 點選 |
| 成功版本歷史 | product-history-visual.json | 三個原生 view 已檢視；真 runtime 成功歷史讀取、恢復保存而核心不變、控制狀態寫入失敗不污染歷史均通過；GUI 點選待驗 |
| 來源版本畫面 | product-version-visual.json | 模組／腳本／訂閱控制及雙欄覆核，四個原生 view 已檢視；RuntimeAgent 未連線 |
| 原生腳本 | [script-sleep-regression.txt](../evidence/script-sleep-regression.txt) | 本批 9 項通過：重測 callback／timer／done／固定錯誤碼、真沙盒 JSC、timeout/reap、加密持久化、通知循環、HTTP mock RPC、late RPC、begin 前取消 |
| 匯入／匯出細節畫面 | [product-import-export-visual.json](../evidence/product-import-export-visual.json) | 四個原生 view 渲染：VMess 編輯、匯出報告、訂閱空狀態、設定頁；渲染非點選驗證 |
| 本地覆寫畫面 | [product-override-visual.json](../evidence/product-override-visual.json) | 原生編輯、沿用選項及來源差異可見；另檢視設定頁五個分頁無重疊 |
| 原生頁面 | [本地核心識別](../evidence/product-udp-integrated-visual.json)／[先前十頁審查](../evidence/product-visual-review.json) | 前包已渲染十頁，當時檢視設定／About；連線 false，GUI 互動未驗。本批生命週期包未重新渲染或一般啟動 |
| 打包 | [product-package.json](../evidence/product-package.json) | ad-hoc App＋RuntimeAgent＋沙盒 worker＋固定核心及逐檔 SHA；不是正式簽署／公證或服務註冊 |
| 早期 PoC | core-poc.json、script-worker-poc.json、sandbox-poc.json、xpc-poc.json | 歷史受控 9／16／沙盒／3 項證據，保留當時 worker hash；不當作最新產品完整回歸 |
| Helper／觀察器 | helper-preflight.json、network-observer.json | ad-hoc 拒絕註冊／預覽與真實唯讀網路 snapshot；有效簽署及切網未驗 |
| 必要 module | ../../fixtures/po0fw/provenance.json | 原始 module/script 快照及 hash；沒有真實 Po0 token 或更新請求 |

VMess 新增明確 UDP 封包編碼選項；未指定且啟用 UDP 的舊設定會阻擋套用，以免同一 association 的後續目的被誤送到第一目的。可選伺服器支援的 xudp／packetaddr，或關閉 UDP；不自動遷移。packetaddr 僅接受 IP 目的地，Surge VMess 匯出目前阻擋，完整說明及受控驗證見 [protocol-validation.md](protocol-validation.md)。原生選項畫面見 [product-vmess-visual.json](../evidence/product-vmess-visual.json)。

| 本批追加證據 | 結果 | 邊界 |
|---|---|---|
| [protocol-udp-integrated.json](../evidence/protocol-udp-integrated.json) | 新包 11 案例通過，含真 TCP、A→B→A UDP、錯誤認證、停用 UDP、不受信任憑證拒絕 | 同版本 IPv4 loopback；TLS 正向明確允許自簽；非 TUN／公網驗收 |
| [protocol-udp-integrated.txt](../evidence/protocol-udp-integrated.txt) | 另驗證無關 descriptor 不繼承、UDP gate 未列入埠拒絕 | 測試 gate 逐包限制兩個已接 loopback endpoint |

## 未完成與限制

完整 45 項矩陣在 [acceptance.md](acceptance.md)，逐鍵能力在 [capabilities.md](capabilities.md)。未驗證項目不折算為完成比例。

1. GUI → 常駐 RuntimeAgent → core 的本機互動未驗。自動批准審查曾拒絕 launchctl LaunchAgent 註冊，之後未重試或繞過。一般啟動目前會嘗試註冊 agent，故未一般啟動验收；--render 不註冊服務。
2. Xcode／有效 Apple 身分及公證按使用者指示最後處理，仍須實測 SMAppService 接受／拒絕、握手、更新與解除安裝。
3. 系統代理、例外、IPv6 接管、TUN、root writer、journal 中間點回復、網路所有權、雙棧／UDP／QUIC／NAT64／DNS 洩漏未完成。
4. po0fw 的 no-resolve 屬原計劃 P1，module Panel 為待決 App 擴充；澄清尚未答覆，預設關閉，完整 module 仍阻擋。受控原腳本通過不等於 module 生效。
5. 備份啟用／返回已通過原生 runtime 檢查，完整 GUI 互動仍未驗；來源版本與基本订閱回復已補齊，完整 GUI 點選仍未驗。sing-box 匯入／匯出已通過受控往返與流量驗證；Surge 子集匯出尚須 Surge Mac 實際載入。
6. 閒置 CPU、記憶體、吞吐、延遲、GUI p95、10 秒收斂、5／15 秒回復及 72 小時／7 日驗收未完成。
7. Keychain 補償比對／刪除是兩次 Security API，不能承諾抵抗另一個有權修改同項目的不合作寫入者。已實作目錄同步，一般往返測試不等於斷電持久性實測。

## 重現

網路接管新增一般／接管分頁，可保存 SOCKS／簡單主機名、TUN 位址、MTU、IPv6、接管路由及 bootstrap 偏好。舊設定相容、未知鍵拒絕與固定核心 IPv4／雙棧 fragment check 已驗證，沒有啟動 TUN。完整限制及下一階段見 [TUN 設定契約](tun-configuration.md)；root writer、實際接管及故障回復仍未完成。

以下由 Codex Desktop 工作區執行，屬工程驗證，不能替代 GUI 互動證據。

```sh
CLANG_MODULE_CACHE_PATH="$PWD/.build/clang" SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/cache" swift build --scratch-path .build --cache-path .build/swiftpm
.build/out/Products/Debug/XiliuChecks
python3 scripts/package_product.py
```

ProductChecks 參數為已打包 App 的 `Contents/Resources/sing-box` 路徑，依其相鄰目錄尋找沙盒 worker；ScriptChecks 參數為帶 sandbox entitlement 的 `ScriptWorker.app/Contents/MacOS/ScriptWorker` 路徑。它們管理自己的 loopback 核心及 worker，測後回收，不写系統代理、DNS 或路由。本機 CLT 缺 XCTest，採失敗 exit 1 的 executable checks；當前輸出為 .build/out/Products/Debug，工具鏈變動時須重新核對。

巢狀 sandbox、程序管理及渲染走正常工具審查，不關閉系統防護。此目錄不是 Git checkout，沒有 git init；原計劃、文件及成果採不覆寫備份與 SHA 清單保存。

還原介面證據：[product-backup-visual.json](../evidence/product-backup-visual.json)。該包的原生視圖已檢視；未操作真實開檔對話框／切換按鈕。切换準備若已寫入安全狀態但選擇指標未提交，保持目前資料；待切換目錄須重新還原後再試。

成功歷史提交在核心健康與必要控制狀態持久化之後。控制狀態失敗會回復舊核心且不新增成功歷史；核心已提交後若僅歷史保存失敗，維持新核心並顯示警告，不因歷史裁剪失敗而回復。歷史來源可供覆核，但不將本機可修改檔案當成防竄改證明。

規則集來源也可建立候選、雙欄覆核及回復最近 10 份來源；採用保留規則的位置、策略與啟用狀態，未保存／套用前核心不變。新的來源 hash 會在展開前驗證，舊格式沒有 hash 的規則仍相容。候選和歷史來源納入加密備份。窄側欄與覆核視圖已原生渲染並檢視，見 [規則集畫面證據](../evidence/product-ruleset-visual.json)，尚未進行 GUI 點選。

相同生效核心 bytes、腳本執行定義及控制狀態的 metadata 套用會更新 revision／歷史而保留核心程序、待執行事件、在途腳本與 Panel。真核心檢查涵蓋 4 MiB 傳輸持續完成、舊 revision 腳本完成控制／Panel 回報；日誌等執行配置變更仍會重啟。

FakeIP 使用 Runtime 管理的 `CoreCache/sing-box-1.14.0/<profile UUID>/fakeip.db`，目錄 0700、檔案 0600，拒絕符號／硬連結與寬鬆權限。固定核心已通過正常停止後反序查詢 A／AAAA 保留映射，以及不同 profile 獨立分配；此測試用獨立 loopback DNS 入口，並非系統 DNS 接管。快取為衍生資料，不複製開啟中的資料庫，不納入設定備份；獨立 sing-box 匯出移除 App 快取路徑。

固定版 FakeIP bucket 不經 cache_id 隔離，因此每個 profile 必須有不同檔案；其 metadata 在啟動讀取時刪除、建立映射後延遲保存，正常 Close 同步保存。突發終止可能重設映射，尚未做 SIGKILL／斷電實測，不承諾崩潰持久性。來源：[固定 cachefile 實作](https://github.com/SagerNet/sing-box/blob/v1.14.0/experimental/cachefile/fakeip.go)、[FakeIP store 生命週期](https://github.com/SagerNet/sing-box/blob/v1.14.0/dns/transport/fakeip/store.go)、[保存延遲常數](https://github.com/SagerNet/sing-box/blob/v1.14.0/constant/timeout.go)。

### 腳本策略組重測

`$surge.retestGroup` 經沙盒 worker 的非同步控制回呼，Runtime 等固定核心 `/group/{name}/delay` 完成後，回傳 `{availablePolicyNames:[...]}`。同組 single-flight、全 runtime 最多兩組；停止、版本執行語意改變或腳本結束會取消，晚回條不得寫回。手選群組的測試 URL 也屬執行語意，修改後套用會取消舊測試。

目前驗證 flat select／url-test 群組。巢狀群組先回明確 unsupported；select 測試端點須為 HTTPS，以避免核心把 HTTP 改成預設網址。url-test 空結果可能是核心忙碌，判為 completion unknown；整份回條耗時達 2.9 秒，也不把核心 3 秒期限可能截斷的批次當完整結果。這些錯誤記錄固定碼，不回傳 Foundation failing URL。沒有把延遲或成功清單宣稱為 Surge 相同演算法。

實測涵蓋真正 HEAD 探測、沙盒 callback 與 timer、busy 空回條、停止取消、11 成員超過 10 個並行槽的截斷拒絕，以及全部立即連線失敗後的空清單。私有 Clash 控制入口只綁 loopback、使用随机認證；預覽隱藏 secret，獨立匯出移除入口與 secret。來源：[固定核心 handler](https://raw.githubusercontent.com/SagerNet/sing-box/v1.14.0/experimental/clashapi/api_meta_group.go)、[固定核心 probe batch](https://raw.githubusercontent.com/SagerNet/sing-box/v1.14.0/protocol/group/urltest.go)。這些為 loopback 核心／worker 證據，並非 GUI 點選或公網品質驗收。

系統代理／DNS 的原始偏好交易、私有journal及保守回復元件已實作，已知失敗與外部修改在隔離backend驗證。production adapter要求root且尚未接到helper／XPC；目前沒有系統寫入證據。契約與剩餘接入見 [network-preferences.md](network-preferences.md)。

自動策略組新增 6 項真核心驗證：初始選路、容差內保持、定時切換、故障成員移除、check／Start 間隔差異及支援參數上限。間隔限制 10–1800 秒、容差 1–50000 ms，0 的來源語意明確處理；手選群組可直接修正失效預選成員。契約、來源及限制見 [group-validation.md](group-validation.md)。

手選群組的失效持久選擇有明確恢復動作：一般套用阻擋且保留舊核心；使用者選擇「採用設定檔預選並套用」後按草稿預選重建選擇，保留正常模式語意。真 runtime 驗證成功及重啟沿用，GUI 選單點選仍待驗。

規則分流修正與證據見 [rule-validation.md](rule-validation.md)：修正前 7 個負例已重現；修正後 53 項真流量觀察通過。匯出再匯入保留 guarded resolve／NOT，無對應解析契約的來源明確阻擋。10,000 domain 編譯檢查不當作負載效能驗收。

Helper 單一 owner、工作階段、heartbeat 防重播及啟動 reconcile 已完成隔離實作與故障檢查，尚未接 production XPC／timer／live probe；journal v2 將 owner 與偏好變更一同保存。期限與實機邊界见 [helper-network-session.md](helper-network-session.md)。

產品核心現由 `Vendor/product-core.json` 選用 `sing-box-1.14.0+xiliu.process-owner.1`；官方與先前 UDP-only binary 保留。新增同 UID libproc fallback 與 mixed physical endpoint 程序查詢，63 項規則及 16 項 IPv4／IPv6 程序 transport 通過；見 [程序整合、來源與限制](process-owner-fallback.md)。

前批僅新增核心 patch、產品核心選用及驗證程式，App／RuntimeAgent／helper 的 Swift 實作未改；原生 167 項沿用前批實際回條，未聲稱重跑。新包的規則 63、程序 transport 16、來源 40、DNS 49＋54、協定 11＋2、ProductChecks 30、退出 10 均已實際通過，見 [執行清單](../evidence/process-integrated-run.json)。頁面渲染仍屬前版，新包未做 GUI 點選／服務註冊。

最新睡眠修正包為 `Xiliu-20260911-111240-433875.app`：RuntimeAgent 的 worker admission、cron 世代、取消／回收及延遲控制已補強，15 睡眠、167 原生、30 產品、10 退出、9 腳本檢查通過，見 [睡眠流程](sleep-lifecycle.md)。核心 bytes 與前批相同；上述 DNS／規則／協定回條沿用前批實測版本，並非本批重跑。GUI／服務註冊與實體睡眠仍未驗。

## 2026-10-02 v3 恢復與多任務分工

此節是 v3 的當前總進度入口，由目前任務 T0 統一維護。前文為歷史實作記錄；2026-09-11 的最後通知批次及產品包以 [交接增補](../handoffs/2026-09-11-macos代理App開發交接.md) 為準，前文睡眠包不是整個專案的最新包。歷史通過數不能折算為 v3 完成比例。

需求依 [主方案 v3](../plans/2026-09-10-macos代理App開發計劃.md)，本次讀取 SHA-256 為 `a99117ff10f8fae7de6ec7e21eb246fd40cea2c25d8c83f5fe2c56febeebd7f7`。已收到依 v3 開始開發的目標及明確選用 `project-orchestrator-6-1-sol` 的指示。主方案內「本輪僅修訂規劃」描述其編製時授權，並非本輪的新工作指示。原 9 月交接原文不改寫。

### 角色、設定與容量

- 工作流：macOS sing-box v3／project-orchestrator-6-1-sol。T0 為目前 Desktop 任務 `01a08a03-f256-7903-b167-b2fe4c1d0c4b`，只負責管理、設計、派工與針對性驗收。要求值 Astra／xhigh；本輪工具未提供可核實的實際設定，不宣稱已切換。
- T1 要求獨立 Desktop 任務，建立請求必須指定 `model=gpt-6.1-sol`、`thinking=max`；會話內子代理不充當獨立 T1。使用者已明確授權建立這兩個獨立 Desktop T1，並在 v3 範圍內持續派工、返工與續接；沿用此授權，不再逐包重問。
- 本輪查得專案 ID `68162857-9947-404d-b34e-450386763d6b`，路徑 `/Users/lijt/項目/macos代理`，非 Git；使用 local checkout，不建 worktree 或 git init。
- 目前會話代理查詢只有 T0 running；首批規劃 T0＋兩個 T1，各 T1 子代理額度 0，合計 3。派發前再次確認活躍數與 slot；預留 2 個名額不代表已佔用或已授權建任務。總上限 5，取當輪更低工具限制。
- T1 不另建 Desktop 任務，不改總管進度文件；返工送原 T1，後續工作沿用該領域 T1。全面測試、程式整合及修復均由 T1 執行，T0 不接管。

### 首批可派工作包

| 包 | 角色與目標 | 單一寫入範圍／資源 | 驗收與交付 | 目前狀態 |
|---|---|---|---|---|
| S0-A | 核心能力與來源：固定 v1.14.2 完整 commit、候選 binary／build／schema；展開 U／M／B 及 C01–C16、O01–O07；核對 platform backend 與原本補丁 | 新增 `Vendor/candidates/sing-box-1.14.2/`、`scripts/catalog/`、`docs/evidence/v3-s0-a/`；更新 `capabilities.md`；獨立 `.build/v3-s0-a/`，不改 product-core.json 或既有 binary／patch | 官方固定來源＋hash，類型／欄位／ref／分支機器目錄及生成器、平台與 build 差異、CLI 配置工具盤點、缺口與來源；未分類與缺 feature 不從分母移除；不得把 schema 或 check 當 runtime 通過 | 來源／結構包已接受；M／G03 續 S0-A2，ID 見派發記錄 |
| S0-B | 原生文件與相容邊界：依現有 CST、NativeProfile、import/compiler、runtime、XPC 確定新內部文件契約及轉換責任 | 更新 `decisions.md`；新增 `docs/evidence/v3-s0-b/` 下非秘密文件樣例及契約分析；不改 A 路徑、程式、Package.swift 或全域檔 | 既有公開簽名／行為清單與不可變更界線、精確 token／JSON Pointer／revision／sidecar／資產基準契約、舊模型副本轉換與 overlay 路徑、S1 有效／無效／外部衝突案例；列出全部阻塞與替代設計 | 設計／資料包已通過 T0 驗收；S1-DOC-1 已派發、實作中 |

兩包均先讀主方案、AGENTS.md 與交接，保留現有成果。A 若需本地建置只用其獨立 build/cache，不啟動代理或系統接管；B 為本輪設計／資料契約包，不跑全面產品回歸。官方 URL 直接讀取，來源不足再搜尋。必要工具缺失按正常審查處理，不修改全域工具設定或擴大權限。

### 共用契約與後續依賴

1. 能力識別至少由固定 tag／commit、配置 JSON Pointer pattern、type 分支及 schema ref 組成。不能只以欄位名稱去重；共享欄位在不同位置與分支保留覆蓋責任。來源、GUI 編輯、check、runtime 四層證據分列，未知明示。
2. 原生文件保存原 bytes 與數字 token，不經有限 NativeProfile 重建；App metadata 放獨立 sidecar。無修改保存 byte-identical；結構化 patch 使用預期 revision，增刪／排序／type 切換不得靜默遺失未選分支。省略與 null／false／0／空值區分。這是新內部契約設計，不更動既有公開 API。
3. 既有 JSONCDocument 有 16 MiB／128 層限制；不得直接把該上限當 v3 合法配置上限，也不得直接改公開行為。B 須提出保持公開契約的內部 parser／編輯引擎路徑與大型文件驗證設計，再由 T0 核定。
4. 固定來源／目錄結構及 B 的文件契約可供核對後，按真依賴放行 S1：文件領域 T1 先處理不依賴平台判定的 parser／編輯 session，再接非秘密 fixture、保存及衝突驗證。A 的平台分類與 R01 缺口繼續由原 T1 補足，不當作 S0 全數通過；其未決項不阻擋 UTF-8／token／bytes 操作。之後由 GUI T1 負責 S2/S3 全量表單及節點新增。實際 Swift 模組可見性、Package.swift、共享 build 與整合版本在 S1 派工前固定單一 writer，不能讓不同 T1 自行新增相互衝突的 public 介面。
5. 垂直切片依主方案包含多入站、舊模型未映射類型、TLS／Dial 分支、DNS／route 順序與 TUN 原生選项保存。完整目標仍為 U 的 GUI 全覆蓋與 M 的實際生效，切片成功不替代 R01–R13。
6. 禁止操作任何實際私鑰、修改 DB schema 或既有公開契約；文件 fixture 只用非金鑰佔位值。不得批量掃描／複製可能含私鑰的使用者配置或舊測試材料。新增候選不切換現行核心；服務註冊、helper、系統代理／DNS／路由及清理另循授權邊界。

### 驗收及續行

T1 交付固定來源／產物 hash、實際檢查、未通過／未驗證與限制；T0 抽查來源和必要斷言後記 accepted 或返工，完成訊息與 idle 不算通過。A／B 可先後驗收，不等整批齊；只解鎖已有前置與授權的下一包。共用文件寫入只由指定 owner，歷史回條不覆寫。

當前 S0-A 的固定來源／結構包及 S0-B 的文件契約已驗收；S0-A 的 M 語意與 G03 續 S0-A2，S1-DOC-1 原生文件引擎已包級接受；原 T1-B 接續 S1-DOC-2 保存與合併。R01–R13 均未宣告通過，後續狀態沿用 acceptance.md，不另建平行標準。

### T0 架構決策：原生文件不承襲 legacy 的傳輸上限

續行抽查確認，限制不只在 parser：`ProductListener.execute` 的 request 上限為 20 MiB，`ProductClient.send` 的 response 上限為 24 MiB；`ProductRequest.source` 又經 Codable 的 Data 編碼。因此即使修改 parser，仍不能證明大型原生文件可從 GUI 到 runtime；也不能將檔案大小直接等同 wire 大小。這些現行判斷與 `ProductRuntime.handle` 對未知命令的拒絕均為既有公開行為，S1 不得修改或借新 command 改變。

本次固定以下 S1 設計邊界，供 S0-B 完成細節並驗收，尚未實作：

1. 原生文件引擎新增為同一 Swift package 內、不對外提供 library product 的獨立 target，暫名 `XiliuNativeDocument`；GUI、後續 runtime 與測試透過 `package` 可見性共用，不為跨 target 呼叫而把新編輯型別宣告 public。Swift 的 package access 可跨同 package 模組，來源為 [官方 SE-0386](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0386-package-access-modifier.md)；專案實際建置支援仍由 T1 驗證。
2. 既有 `JSONCDocument`／`RevisionMerge`、`NativeProfile`、`ProductRequest`／`ProductResponse`、`ProductXPC` 及舊 profile 讀寫語意保持原狀。新編輯模型不將 legacy 上限作原生能力門檻；選用保留 UTF-8 token 與 byte span 的迭代解析／編輯結構。資源不足應提供明確錯誤並保留草稿，不聲稱能處理無限資料。
3. S1 與 S2 初始文件編輯、保存及表單共用進程內的原生文件 session，不經舊 ProductRequest。保存前比對外部文件 digest 與 revision；不相符時保留雙方與明確衝突，不把舊 RevisionMerge 的整份衝突策略改寫成另一個公開契約。
4. S4 的原生傳輸由 S0-B 提出獨立、版本化且有身分校驗的內部通道設計，不能假稱目前 Data XPC 已完整適配。大資料傳輸若採 descriptor／分段或其他機制，必須明列生命周期、權限、長度、摘要、取消與 check／start 同 bytes 證據。此設計不授權註冊新服務、變更現有 XPC wire 或放寬簽署檢查；如實作必須更動受保護的既有契約，提交精確差異處理該相依 gate。
5. 不採把解析、通道上限直接放大，或把新原生文件塞回舊 NativeProfile 的捷徑。B 仍負責完整契約分析、非秘密案例與轉換設計，A 的能力目錄範圍保持不變；本段是 T0 的共同邊界決策，不代表 T1 工作包已執行。

先前因缺少獨立任務授權曾標記受阻。2026-10-02 使用者已明確回覆：「授權建立上述兩個獨立 Desktop T1 任務，並在 v3 範圍內持續派工、返工與續接」。本次依此解除派工前提，T0 保持管理／設計／驗收角色，既定技術及保護邊界不變。

### 派發記錄

2026-10-02：工作流 macOS sing-box v3；專案 `68162857-9947-404d-b34e-450386763d6b`、local、非 Git。S0-A／S0-B 已以 `gpt-6.1-sol`／`max` 要求值建立獨立 Desktop T1；各自子代理額度 0。T0＋兩個 T1 的預留總數 3，其餘 2 名額未分配。建立結果未回傳前不視為執行中，不另建重複副本。

| 包／領域 | 獨立 Desktop T1 ID／host | 建立工具請求 | 工具結果／實際值 | 狀態 |
|---|---|---|---|---|
| S0-A 核心能力 | `01a0fb0d-f41b-7242-bf34-6298353c76db`／local | `gpt-6.1-sol`、`thinking=max`、project/local | 已回傳 threadId；實際執行欄位未提供 | 來源／結構已接受，續 S0-A2 |
| S0-B 文件契約 | `01a0fb0e-8e49-7f62-8dd0-1c084a0bf4fc`／local | `gpt-6.1-sol`、`thinking=max`、project/local | 原生 turn_context 顯示 `gpt-6.1-sol`／`max`；T0 已核對來源行 hash 及欄位 | S0-B、S1-DOC-1 已驗收，續 S1-DOC-2 |

兩個獨立 T1 已建立；本次預留合計 3（T0＋T1-A＋T1-B），child 皆 0。專案序號缺乏完整可信登錄，未猜號，暫用描述性標題；未變更既有任務標題。後续派發以本表 ID 續接，不重建。

### T0 介面流程來源重查（2026-10-02）

已直接重讀 [Surge Dashboard](https://manual.nssurge.com/tools/dashboard.html)、[手選策略組](https://manual.nssurge.com/policy-groups/select.html) 與 [Information Panel](https://manual.nssurge.com/tools/panel.html)。官方手冊仍將 Dashboard 用於請求、DNS cache 及裝置檢視；Mac 手選策略可由選單列切換；Panel 在選單列子選單開啟時檢查更新並保留上次結果。這些是流程參考，不改變 sing-box 原生能力或 App 明確 overlay 的契約。

[官方首頁](https://nssurge.com/) 僅回傳需 JavaScript 的文字；既有 Home／Dashboard 圖像網址也沒有回傳本工具可檢視的像素。因此沒有新增 Surge 最新版本、實機或像素樣式證據。S2/S3 仍須渲染並檢視自己的原生頁面，S7 的實際互動驗收不能以本次文件查核抵充。

同日補查官方網域圖片搜尋沒有結果；[官方 v6 說明](https://kb.nssurge.com/surge-knowledge-base/release-notes/surge-mac-6-release-note) 明載首頁增加資料維度、進階參數可直接透過 UI 編輯及大型設定效能改善，可作資訊架構與完整表單的參考。官方 release notes 直讀仍要求 JavaScript，因此不從搜尋片段推定目前版本或畫面。此補查仍未取得可檢視的官方介面圖片；既有視覺缺口保持未驗證。

### 下一包的責任與設計決定（前置產物驗收後派發）

- **G01：** 文件領域 T1-B 為 S1 的 Package.swift 單一 writer。先新增不對外提供 library product 的 XiliuNativeDocument target 及 NativeDocumentChecks 檢查 target，檢查源碼放 Tests/XiliuNativeDocumentChecks；既有 target／product／public API 保留。後段需要的 XiliuNativeLegacyAdapter 亦為新內部 target，由 B 維護 Package.swift，待前段驗收後再實作。此決定不授權本輪 S0-B 提前改程式。
- **G02：** 採已修正的 work copy／immutable history blob／current manifest 三者分離設計；內部提交與工作檔同步各自回條。已核對版本的 unchanged＋unchanged 為完整 no-op，不能強迫產生新 revision；歷史 blob 漂移為 integrity failure。設計接受不代表保存、crash recovery 或 CAS 已通過，仍由 S1 實作驗證。
- **S1-DOC-1：** 先實作迭代 parser、token/span、精確數字、Pointer／occurrence、局部結構化 edits 及 guarded session。只驗其對應案例與超舊限額的大型／深巢狀資料；完整保存、merge、legacy 及 GUI 的成功不由此包推定。檔案／build／證據範圍於派工訊息固定，程式與測試仍由 T1 執行。
- **S1-DOC-2：** 前段接受後接 work/history/current 保存、三方合併、恢復及來源／資產基準 metadata。非秘密 legacy 副本轉換與完整資產解析分續包 S1-DOC-3；需求全部保留，先固定 store 契約再接 adapter。R03／R09 尚未全部通過時保持未完成。
- **G03–G05：** 目標核心的具體語法及語意用固定版證據補足；S4 的新 native channel、scoped working directory 及 legacy/native 執行組合另在該階段核定。這些 runtime 前提不阻擋進程內文件工作；不修改既有公開 XPC，也不因此註冊服務或取得系統接管授權。

T1-B 實際模型及推理設定的核對來自 [execution-context.json](../evidence/v3-s0-b/execution-context.json) 所指原生事件行，T0 已直接比對 hash 和選定欄位。這只證明該輪設定，不代表產品／GUI 成功。

### S0-B 包級驗收與 S1-DOC-1 解鎖

T0 已覆核 [S0-B 驗證回條](../evidence/v3-s0-b/verification.json)：80 項規格／資料一致性檢查無失敗，73 個案例及 5 組生成規格；引擎實際執行數為 0。T0 另核對 82 個產物 SHA、既有 decisions 歷史前綴、受保護 source hash，並抽查 B01/B02/N02/D02/D03 的逐 byte 預期、S01 no-op 與 S05 歷史完整性語意，均符合此設計包。接受 manifest SHA-256 為 `1befc5e2aed848da637e025f3a031cbb931c8a0f402d87e8d312192172b5f815`；後續既有文件的授權增補另留版本，不回寫此回條。

**接受範圍：S0-B 的契約、案例與相容邊界。** R03/R09/R10/R13 的引擎、保存、GUI 及 runtime 證據仍未通過。G01/G02 沿用上節決定。S0-A 的結構生成已能產出可核對的版本／schema／source 圖，但平台候選分類、反例測試及其包級驗收仍在執行，R01 未驗證。現在只解鎖與這些未決項無依賴的 S1-DOC-1；沒有省略 S0 剩餘要求。

### S1-DOC-1 派發與當前驗收界線

2026-10-02 14:14（Asia/Hong_Kong）已續接原 T1-B，執行迭代 JSONC parser、精確 token/span、Pointer 與重複鍵 occurrence、局部結構化 edits、原子 preview/commit 及 revision guarded session。單一寫入範圍為 `Sources/XiliuNativeDocument/`、`Tests/XiliuNativeDocumentChecks/`、`scripts/native-document/`、`docs/evidence/v3-s1-doc-1/`、隔離 `.build/v3-s1-doc-1/`；B 同時為 `Package.swift` 唯一 writer，只新增內部 target／檢查 target，並可增補 `decisions.md`。既有公開 API、legacy source、product core 與總進度文件不在該包寫入範圍。

此包須執行契約對應的 byte／number／Pointer／duplicate／Unicode／insert/remove/reorder/type-switch／session 案例，以及 17 MiB、32 MiB、深度 129／1024 的正向文件檢查，另驗資源不足與取消保留草稿。T0 已返工 Unicode 掃描取消檢查、非零 `Data.startIndex` 的 byte span 處理、相鄰多欄封存／多欄新增造成重疊 patch 的 type 切換組合，以及 raw no-op 不得清掉 structuredIncomplete、反覆 preview 須可釋放候選並計入 session 資源預算。operation ID 防重複／payload 衝突語意須在釋放後保留。修正及具體結果已由 B 保存回條；75 項檢查通過，T0 包級驗收見下節。

文件保存、三方合併、相對資產、legacy 副本轉換及 GUI／runtime 不由本包編譯或 checks 推定通過，仍依 S1-DOC-2、S2 與 S4 的相依工作驗收。

### S0-A 來源／結構包驗收與 S0-A2 續接

T0 已核對 [S0-A 最終交付回條](../evidence/v3-s0-a/delivery-receipt.json) 與 [manifest](../evidence/v3-s0-a/manifest.json)。接受的 manifest SHA-256 為 `4133178b5534c8941a5159b8035a606fab6b0f46a89aeaa2b3cb39d3c144528c`，catalog SHA-256 為 `6200204000d1f293314b59d1d7bbec4445f11ee15d700e0cefad589f08bc11b9`。T0 直接核對 87 個包內產物（含 25 個已選定依賴來源），另抽查 7 個上游 source Git blobs、tag／commit／root tree 及兩份 1,754 entries 的 tree 一致性；其餘上游逐檔檢查依 T1 的 679 個 blob 回條。30 項驗證、10 個反例、28 個 static probes 的結果及來源版本一致；不是重新執行整套。

歷史 capabilities 前綴與增補全文相符。8,509 個未核實 M occurrence IDs 與目錄的未知集合完全相同，沒有重複或遺漏；8,948 個 schema field occurrences 加 558 個 source-only occurrences 是 9,506 個有限使用位置，不是不同鍵名數或 GUI 通過數。現用核心、manifest、舊補丁、主方案與規則保持基線；Package.swift 由已授權 B 工作包變更。

**已接受範圍：固定來源與 binary 身分、結構目錄與生成／反例驗證、CLI／平台介面及補丁回歸盤點。** M 完整語意、G03、backend bindings、GUI／core check／runtime 及 R01–R13 未因這次驗收通過。後續新增註記以版本化 refinement 保存，原 S0 產物不回寫；capabilities 的授權增補另留前版備份，原回條保持時間點證據。

S0-A2 沿用原 T1-A，先查核固定核心 JSONC／BOM／surrogate／duplicate／merge 的 G03 行為，再依 source/type family 補足 M 分類、條件與精確未知原因，並修正泛用路徑規則造成的敏感性誤判。只用非秘密合成資料執行 format／merge，不執行 check/run/generate；merge 可能讀取資產，輸入須先保證沒有私鑰或未知引用，工作目錄與新輸出均隔離在包內。詳細範圍以續接派工訊息為準，T0＋兩個 T1 合計 3，各 child 額度仍為 0。


### S1-DOC-1 包級驗收與 S1-DOC-2 工作邊界

T0 已接受 [S1-DOC-1 文件引擎](../evidence/v3-s1-doc-1/README.md)，manifest SHA-256 `0f935ff1395d7ee93b00975974b127d1fc0ec07be83c737c96834c2308c17fc0`。75／75 Swift checks 通過，最終 build／check exit code 均為 0；其中 43 項對應凍結 S0-B，32 項為必要邊界補測。T0 直接核對 39 個源碼／檢查／文件／建置產物、15 個受保護路徑、Package.swift 僅新增兩 target 的差異及 decisions 原前綴／增補。另核對本輪原生事件的選定行 hash，實際模型 `gpt-6.1-sol`、effort `max`。源碼與最終測試相符，沒有無變更重跑全套。

接受範圍為進程內 JSONC token/span、迭代解析、精確值、Pointer／occurrence、局部 edits 與 guarded session；17 MiB／32 MiB 正向 parse/no-op/edit、深度 129／1,024、解析中取消、非零 Data index、分支多欄封存／新增、comment 保留、preview 釋放與重試等均有實際回條。資源預算驗證是引擎的保留量估算，未冒充程序 RSS 或無限容量。這不代表保存、GUI、核心或全專案 R 系列通過。

2026-10-02 15:51（Asia/Hong_Kong）已續接原 T1-B 執行 S1-DOC-2，新 turn 已確認 inProgress；沿用原模型／effort，child 0。實作新的檔式 work/history/current store、雙保存回條、revision/CAS、三方合併與恢復；sidecar 保存來源及資產基準，私鑰或未知實體資產不讀取。工作副本和 current 各自提交，不能宣稱跨檔原子保存；late writer、歷史篡改與 crash cut points 須保留版本並提供可覆核結果。來源相同且 metadata 相同的已核對版本須走 unchanged＋unchanged。合併至少包含獨立欄位的實際成功與重疊修改的真衝突，不能以全部拒絕代替 R03。

B 仍為 Package.swift 唯一 writer；新增／修改限原生文件模組、對應 checks、scripts/native-document 的新 store runner、docs/evidence/v3-s1-doc-2、隔離 .build/v3-s1-doc-2，decisions 僅備份後增補。S1-DOC-1 證據凍結為時間點回條，後續受授權源碼變動另留 baseline 與受影響回歸。legacy adapter／實體資產／effective snapshot 續 S1-DOC-3，沒有從 S1 刪除；App／舊 runtime／公開 API／產品核心／全域規則／DB schema 不在本包修改範圍，亦不註冊服務或接管網路。


### S2 原生介面的依賴邊界（設計，尚未實作）

T0 已核對目前 `Sources/XiliuApp/ContentView.swift` 的保存按鈕依 `model.connected` 啟用，以及 `Application.swift` 主視窗 task 先呼叫 `ProductBootstrap.startAgent()`。這是 legacy 工作流的現況，不是原生文件 GUI 的必要條件。S2 的 native workspace/state 與新文件 session/store 直接相連，本機建立、編輯、保存、重開須在沒有 core／RuntimeAgent 連線時可用；套用功能依 S4 的明確 receipt 呈現實際狀態，不能因保存成功顯示生效。

新原生 GUI 元件應可在不執行 bootstrap、真配置載入或任何系統接管的受控宿主中渲染及操作；進入 App 的實際工作流仍須另驗，不能把 renderer 或檢查宿主當 R10 完成。既有 legacy 公開契約保留；原生頁面不得透過舊 NativeProfile／ProductRequest 縮減欄位或承襲大小上限。來源目錄為審計用途的完整展開，S2 若生成精簡索引／共用 schema refs，必須逐 ID 證明 U 全量映射，不能因約 63 MB 目錄的載入成本刪欄位或條件分支。此節固定後續派包的相依邊界，尚未授予當前 A2／DOC-2 工作包 GUI 修改範圍。


### S1-DOC-2 新證據修正：原生 hash 註解

S0-A2 的 [G03 原始回條](../evidence/v3-s0-a2/g03-raw-results.json) 中 `hash-comment` 在固定 1.14.2 format 下 exit 0，保留 `# leading`。T0 同時核對同 commit 的 `stripJSONComments`，其會在字串外將 `#` 讀至 CR/LF。目前 S1-DOC-1 lexer 缺此 token，構成新發現的原生相容性缺口，不能因先前 75 項通過而忽略。已正式派給 B 於 DOC-2 補支援與 leading/inline/EOF/CRLF、字串內 #、結構修改及 store no-op/reopen 回歸；原 DOC-1 證據保持凍結，新修正另記版本。DOC-2 已補實作並通過八項 hash-comment／結構操作 checks，另完成 35 項受影響 DOC-1 回歸；R03 的完整 GUI／core 等驗收仍未完成。

G03 的其他已觀測差異保留原預期及回條：兩項 trailing comma 假設被否定，五項 HTTP/1 輸入在 marshal 階段失敗；不能統稱語法拒絕。HTTP/2 `max_concurrent_streams=9007199254740993` 的工具輸出變成 `9007199254740992`，結論限此已測欄位與 codec 路徑，不推廣成所有核心 decode 失真。來源保存持續使用精確 bytes/token，format／merge 輸出另作語義與差異證據。


### S0-A2 語義註記覆核與待修正項

T0 已直接核對 G03 兩份回條的 123 個 case IDs、404 份合成輸入／輸出檔的 bytes/hash、工作目錄及 argv：僅執行 format／merge，輸入檔未修改，原 7 個預期差異完整保留。當時 [g03-semantics.json](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a2/g03-semantics.json) SHA-256 為 `2ad22a263166c25b3c0c56805141bdcdf56beddf772830ba560a11397fa9a21d`。這是具體行為回條覆核，A2 的 M／註記與整包仍待驗收。

1. **Detour 來源與引用：** 295 個固定 option types 的欄位檢查找出 CCMServiceOptions、OCMServiceOptions 的直接 Detour 遮蔽 ListenOptions.Detour。A2 初版 resolver 將 embedded 欄位覆到直接欄位；base catalog 的兩個 service occurrence 也把 reference kinds 合為 inbound/outbound，雖然 schema 明列 outbound。已派 A 修正 Go selector 的遮蔽／歧義規則，並以原 occurrence ID 保存有效來源與 outbound reference 的版本化 refinement；原 catalog 不回寫、U 分母不縮減。後續 GUI 必須消費修正後的有效註記。
2. **認證 UUID 敏感性：** VMess／VLESS／TUIC 的 UUID 由固定 source 傳入認證 client，不能一律歸為普通文件身分而設 leaf_secret=false。已派 A 依精確 owner/field 分為 authentication credential，補正反例；普通文件 UUID、公開 certificate metadata 與私鑰各自分類，沒有因此授權讀取實際認證或私鑰。
3. **文件保存錯誤路徑：** B 已寫入 # lexer 及 descriptor 式檔案層；T0 另要求覆核 throwing initializer 的 descriptor ownership，以及 rename 成功後 fsync/readback 失敗的精確回條／恢復。這些仍待實作測試結案，不將源碼檢視當成已復現或通過。


### S1-DOC-2 包級驗收與 S1-DOC-3 工作邊界

2026-10-02，T0 已接受 [S1-DOC-2 受控文件保存包](../evidence/v3-s1-doc-2/README.md)。Artifact manifest SHA-256 `b8d38d78a55cab00856ef4451fa47501a266590d9dee16e5c906d1ee9605bd7d`；最終 NativeStoreChecks 62／62、受影響 NativeDocumentChecks 35／35 均通過，build／check exit 0。T0 獨立核對 27 個受測 source、37 個 evidence artifact、10 個生成證據及 decisions 精確增補；另核對 15 個受保護路徑、22 份凍結證據、Package.swift 僅新增一個 test target。兩份保存報告與隔離生成原件 byte-identical；原生 turn_context 指定行及 hash 證明本輪實際使用 `gpt-6.1-sol`／`max`。一次模型容量中斷後沿用原對話／設定續接，沒有切換模型或重啟已完成工作。

本包通過 work／revision／current 分工、metadata-only source 引用、精確 NFC/NFD sidecar、雙保存回條、獨立欄位三方 merge、完整三方／sidecar／資產衝突 bundle、持久 UUID 重試、九個 SIGKILL 後全新進程重開／重試、32 MiB 正向保存及重開。T0 指出的 documentID、sync-only、取消／資源錯誤、descriptor ownership 與 rename 後拋錯路徑已修正；pending／conflict／目前不完整的歷史回條／較舊保存結果不能推進 session saved 基準，晚到 draft 完整保留。另修正新合作 writer 的 sidecar／asset vector 捕獲與較新歷史損毀不能降為一般外部編輯。

證據限於 [D2-01～11](../evidence/v3-s1-doc-2/coverage.md) 的受控文件層。兩個 SWAP-IO 名稱使用相同 rename 後、sync 前 hook，只計同一受控 I/O 類拋錯位置；不是分別 fsync/read syscall 故障或硬體斷電驗證。current 與 work 分別提交，hash CAS 是交換前後 guard，非任意外部 writer 的單一原子比較。這不是完整 R03／R09／R10／R13 或 S1 完成；GUI、core、XPC、helper、接管與日常版仍待其實際驗收。

S1-DOC-3 已於 2026-10-02 17:08 派發，沿用原 T1-B／child 0，回合 `01a0fbdf-a66f-7f82-ad7a-c7c7381cdd07` 已完成並通過 T0 包級驗收（見後文）；依主方案 4.1、4.2、4.4、4.6、4.7、7.2 及凍結 contract 第 8–9 節完成 legacy 副本轉換、來源／資產解析與 overlay／候選 effective snapshot。每個 legacy model-owned 欄位須歸為原生映射、明示相容 overlay 候選、材料待補或保留於未映射報告／原件，不能靜默丟失；不呼叫真 vault 或舊 compiler 生成帶秘密的配置。資產只解析 caller 明確授予的單項非秘密來源，原 lexeme、工作目錄與來源 span/digest 保留；未選工作目錄、未知／未授權／URL／link／mutable cache 等分別記錄。overlay 順序及 enable 狀態可追溯，全關不注入 App 的 listener、DIRECT、Global、selector、API 或 broker；候選快照不宣稱已 check 或生效。

B 仍為 Package.swift 唯一 writer，必要新 target 限本包 import／asset／overlay 契約及 checks；沿用 XiliuNativeDocument 或新 package-access adapter，原 Core/App/RuntimeAgent 公開契約不改。新 evidence/build/runner 採獨立 `v3-s1-doc-3` 路徑，decisions 只備份後增補。須能重新開啟已驗證的 DOC-2 store／sidecar；若內部格式須演進，明列版本與相容讀取，不能改寫舊證據或 DB schema。新 source／資產只用已核實的非秘密受控輸入。完整 GUI 與全量 catalog 消費另包，不能以此文件層替代。


### S0-A2 產物覆核與完整表單索引準備

T0 已接受 [S0-A2 correction-1 的來源／語義產物](../evidence/v3-s0-a2/REPRODUCE.md)，manifest SHA-256 `ffaba5388b2856289c78cd9cff23ef436db89de64f61ee5cfcad279b57b67ab1`。T0 直接核對 675 份 regular files 的 bytes/hash、兩個來源明確的測試 symlink（僅 lstat/readlink）、八份 overlay 的 hash、八個受保護檔案及 capabilities 的 32,956-byte 原前綴＋7,564-byte 精確附錄；Package.swift 的並行授權差異由 B 的驗收另行核對。原目錄與 9,506 個欄位 ID／base flags 保留。71 項針對性檢查及 18 項封存檢查通過；其中最後修正只重驗受影響的 41 項 annotation，包含 16 個錯標反例。

原 8,509 個 M 待判 ID 現為條件式來源證據 7,799、Android 限制 2、來源待查 708（61 組精確缺口）；全部 runtime／GUI／constructor 證據仍未完成。123 次 G03 format／merge 的原結果完整保留，110 個固定預期中 103 符合、7 未通過，另 13 exploratory。兩個 trailing-comma 假設被推翻，HTTP/1 的五個原預期成功案例仍有 marshal 缺陷；未修復或改成通過。這是來源與工具行為包的接受，不是 R01 或完整 S0 接受。

除 Detour、認證 UUID、公開憑證與父容器分類修正外，T0 對接 DOC-3 找到 CCM／OCM credential_path 誤標普通；有限盤點另確認 DERP config_path 含私鑰設定、SSM API cache_path 保存使用者 PSK。四個精確 occurrence 已修正為受保護 target reference，保留 path string 的可編輯性，不宣稱字串自身含 token；普通 usages_path 保持統計分類。最新 sensitivity SHA-256 `6ad3f47e80c205327e9dc2e621a98b5e97098e407523ed3798541e1b07084989`：534 個秘密葉／reference、8,885 普通葉或結構、87 待逐葉審查。ordinary 或公開分類不等於讀取授權，DOC-3 已收到四項讀前排除與單項非秘密 capability 邊界。

**設定證據另列：** A 的原 A2 回合原生 turn_context line 1466 為 `gpt-6.1-sol/max`，hash `2d38ffc1ecf34a048ece83b64a9025e6c08c074a83a7649b9cf8a034b6077931`；correction-1 回合 `01a0fbe6-640d-7761-9a03-abd924647fa6` 的 line 1828 為 `gpt-6.1-sol/ultra`，hash `4da7f485af57fde15a07cfcda53e1ae3930ba5021d2483269cd89e4a43697dde`。T0 的續接請求沒有 model/thinking 覆寫，變更原因未知。依 [角色設定規則](</Users/lijt/.agents/skills/project-orchestrator-6-1-sol/references/model-routing.md>) 釐清後，使用者於 2026-10-02 17:33 明確回答「保留 Sol／ultra」，構成僅適用 T1-A 的已授權工作流例外；不改寫先前回合的設定證據。下一包 S2-CATALOG-1 已於 17:35 派發，原生回合 `01a0fbf8-3384-7c81-8d58-08004085a0e3` 的 turn_context line 1956／hash `8adf51edc14d71b5fc38578ad810ebe72cfa9b20f2d621908605729ef5f9b2ae` 已確認實際 Sol/ultra；該回合後於 18:11 完成，成果另行接受。B 的 DOC-3 回合仍實際 Sol/max（原生 line 1371/hash `4a2923e511cc7d95d3d08f50051fe83cc13e8e3277fae3c6c02d16c51b0784d5`），繼續已授權開發。此設定差異不改寫已保存的功能驗證結果。

A 工作包 S2-CATALOG-1 屬主方案 7.3 垂直切片的目錄準備，現已交付並通過 T0 包級驗收（見後文）。將凍結 schema/catalog 與 A2 註記投影為可供 GUI 讀取的精簡索引／型別建立描述；須覆蓋全部 17,399 個展開 entries＋558 個 source-only occurrences、9,506 欄位、3,924 分支、4,790 schema nodes、三條遞迴邊，保留 72 個有效 registry type 與三個移除 stub 的不同狀態。不得用 M/build/未知狀態過濾 U 的編輯與選型入口。schema refs、精確數值約束、presence states、default/required/null 的已知／未知、順序、引用、敏感性及來源 hash 均可回溯，依既定順序套入 A2 有效來源／reference、M 與 sensitivity 修正；不把來源條件宣稱成可執行。先交付版本化資料投影、建立描述與獨立完整性／重現檢查，GUI 實際 renderer 與互動另包。

S2-CATALOG-1 已授權的單一 A writer 範圍為新的 scripts/catalog/runtime、Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-1、docs/evidence/v3-s2-catalog-1、.build/v3-s2-catalog-1，必要時 capabilities 備份後增補。凍結 A/A2 來源證據不改，Swift／Package／B 的 DOC-3／產品核心不寫；與 B 的 legacy/asset/overlay 工作可獨立進行。708 個 M 來源缺口保留原 ledger，後續仍須結案，不能用索引完成替代其驗證或完整 GUI。


### Surge 官方介面視覺基線補證

2026-10-02，T0 已在 Codex 內建瀏覽器實際載入 [Surge 官方首頁](https://nssurge.com/)，核對 DOM 中兩張已完成載入的 Mac／Dashboard 圖片，直接打開其已觀察到的官方圖片 URL 並檢視畫面；不是從文字描述推測版面。[來源與截圖雜湊](../evidence/v3-surge-ui-20261002/sources.json) 記錄網址、觀察時間、原圖自然尺寸及三張瀏覽器截圖。先前 Web 純文字只顯示 JavaScript 提示／圖片存取失敗的觀察保留，但主視窗與 Dashboard 的視覺參考現已取得。

[Mac 主視窗](../evidence/v3-surge-ui-20261002/surge-mac-official-browser.jpg) 顯示分組側欄、醒目頁名、上方 network/profile/outbound/IP 脈絡，以及分開的 System Proxy／Enhanced Mode 狀態；主內容以延遲、上下行、連線及流量卡片配置。[Dashboard](../evidence/v3-surge-ui-20261002/surge-dashboard-official-browser.jpg) 顯示 client/host 分類、上方資料分頁與篩選、密集請求表格，以及下方選取項詳情。[首頁脈絡](../evidence/v3-surge-ui-20261002/surge-home-context.jpg) 保留官方網站識別。這是官網展示圖，畫面本身不足以確定精確 build；尚未觀察設定檔編輯、節點表單與所有設定對話框，亦不是本機 Surge 或本 App 的互動驗收。

後續 S2／S3 設計以「分組導覽 → 目前文件／狀態 → 表單或列表 → 選取詳情」的資訊層級作參考；sing-box 目錄、全部 U 的結構化控制項、未知狀態、來源／原值／有效值與儲存／套用分離仍依 v3 原判準。圖中示例流量及綠色狀態不能用作本 App 的假資料或成功證據，也不以 Surge 側欄數量限制原生功能入口。

DOC-3 的 T0 讀取覆核另要求：資產重開 descriptor 須在第一次 payload read 前核對 preview identity；A 工作目錄的 relative asset 不得混入 B 工作目錄的候選；原 traversal、sidecar/workDirectory 與 core build identity 需一致。B 已承接修正及受控反例；以最終 source 與回條另驗，不能由先前 33 項通過推定新增路徑已完成。


### DOC-3 驗收與 S2 原生 GUI 續接

T0 已接受 [DOC-3 文件／來源／資產／候選合成包](../evidence/v3-s1-doc-3/README.md)，manifest `750af88cf96f103b3a1572dbced7d2db17a4742f0226df72882f625a3f427506`。證據為原 39／39 批次與最後受影響 1／1，合計 40 個不同 checks；沒有將最終版本描述為整套 40 重跑。T0 獨立核對 256 份來源／證據檔案，包括 26 current sources、42 artifacts、18 generated proofs、15 protected paths、25 DOC-2 unchanged sources、37 frozen DOC-2 artifacts、5 legacy declarations 及其餘凍結產物。兩個 cohort 原件與合併報告逐項一致，build／check 均 exit0；實際 DOC-3 turn_context 仍 Sol/max。decisions 原 19,053 bytes＋5,884 bytes 附錄精確核對，Package 只新增 NativeImportChecks target。最後產品程式 delta 僅 absolute 尾斜線的 traversal 檢查；舊 source／binary 已保存，absolute regular-file/ 拒絕且 payload0，relative 正向讀取的原 lexeme 保留。

GUI 續包 S2-UI-1 已於 2026-10-02 18:09 派給原 T1-B／child0：先製作可供產品重用的 SwiftUI controller／通用結構化 renderer、離線 session/store 流程與隔離 Mac host；A 固定 runtime catalog 經 T0 接受後才正式綁定。新增 writer 範圍為 Sources/XiliuNativeUI、Sources/XiliuNativeEditorPreview、Tests/XiliuNativeUIChecks、scripts/native-ui、docs/evidence/v3-s2-ui-1、.build/v3-s2-ui-1；B 唯一寫 Package，必要 package/internal 原生介面須最小變更與回歸，decisions 只追加。舊 App/Core/RuntimeAgent 與既有證據不改；不啟動 ProductBootstrap、launchctl、core/helper 或系統網路。可在明示的新非秘密資料目錄驗證自建無網路 GUI host，實際渲染／控制項證據與 metadata 遍歷分列；不取代完整 R02/R10 或日常版。

**本包設定相依待答：** 新 B 回合 `01a0fc16-b78c-7c21-b259-fcbf57365085` 的原生 turn_context line1894／hash `32d8763483e2de0320dd6a43e5bb8df0f06c21cefcb0d47dba4575b252a24ebe` 實際為 Sol/ultra。T0 未帶 model/thinking 覆寫；此前使用者的保留 ultra 答覆針對 A，變更原因未知。已依所啟用技能的設定差異規則，一次詢問後續兩個既有 T1 都保留 ultra，或 B 恢復 max。B 已依 T0 指示結束在安全準備點，原生狀態 idle／turn completed；本輪只讀計劃、契約及官方圖，沒有建立六個新目錄、改檔或執行 host。沿用原對話待選擇後續接，不重建任務，不撤銷先前成果。A 驗收及其他不受影響工作持續，完整 goal 仍 active；未將整體開發標為暫停或完成。


### S2-CATALOG-1 驗收與 M 來源缺口續接

T0 已接受 [S2-CATALOG-1 離線目錄投影與建立描述](../evidence/v3-s2-catalog-1/README.md)，manifest SHA-256 `918ea1928b56c62124230d09f8f0e64a3d8aef499d94a384117e47d6a3181f6f`、runtime contract `529d3ecebbd56af037cca2d985d4b7b556c7aa72fd54c97f5f155bdbefb74ed9`。直接核對 62 artifacts、12 固定 inputs、6 protected paths，共 80 個 regular files 的 bytes/hash；先前另獨立核對全部 17,957 IDs 與 6,492 個 parent 的有序 child graph。最終 203 checks、15 個 semantic mutants、11 個 wire/isolation cases 的結果已核實；四個資料檔 byte-identical reproduction 與隔離 reader 僅讀四檔的證據均保留。舊來源證據及產品核心不變。

四個 runtime metadata 檔共 27,007,269 bytes，保留 9,506 欄位、3,924 branches、4,790 schema nodes、三條 recursive edges、72 個有效及三個移除 registry 狀態；九個來源 metadata roots 可精確逆向重建，schema 原始 444,895 bytes 不變。數值原 lexeme、未知 M、source-only、direct Detour reference 修正、敏感性及讀取政策皆保持。T0 找出的 HTTP factory 誤將未建立 optional domain_resolver/server 判為必填，已改為按實際 parent 與選中 branch 評估；直接覆核缺 parent／未選 branch／已選 object 缺 server／server 已填四種狀態。這是 presence 判定，不能視為完整 schema 或 core validator。

五個全新 Python 進程載入觀察中位數約 0.805 秒；整個 Python 進程最高 RSS 約 345.6 MiB，包含 interpreter、cache 與 queries。這些數字只反映受控 Python reader，不證明 SwiftUI 效能、視覺品質、全 U 互動或完整 S2／R01–R13。後續 GUI 以此已固定 contract 綁定，同時保持來源／constructor／runtime 三者的證據層次。

S0-A3 已派回既有 T1-A：追查剩餘 708 個 M 來源缺口（61 組），並形成以固定來源支持的 executable／官方平台 adapter／libbox 能力與整合決策。此次明帶使用者已允許的 Sol/ultra，child0；既有 M true/false 與 U 分母不得隨目前 binary 或 App 能力縮減。新資料採 versioned overlay，不回寫已接受的 S2 投影；無充分證據者保留精確缺口，runtime／GUI 不因此升格為通過。

本包 A 的新 writer 範圍為 scripts/catalog/semantics_a3、Vendor/candidates/sing-box-1.14.2/refinements/s0-a3、docs/evidence/v3-s0-a3、.build/v3-s0-a3；必要時 capabilities 備份後追加。原 Sources／Tests／Package／decisions、主方案與 core/patches 均排除。僅查已固定官方 production source／metadata；不讀取 source 指向的實際秘密、私鑰、user assets 或 cache，不執行 core、helper、服務、系統網路或 DB 變更。B 的設定相依仍待使用者答覆，其已授權 GUI 內容及安全續接點保持。


S0-A3 的執行中來源補證（尚未整包驗收）：T0 直接核對固定 sing-mux client/server 與 Darwin stub，要求把 client 的 enabled、up_mbps、down_mbps 分開記錄。DownMbps 的 ReceiveBPS 參與遠端交換；UpMbps 的 SendBPS 參與 constructor 速率檢查及本機 SetBrutalOptions，但 Darwin stub 回錯，client 只記 Debug 後繼續。因此「配置接受／通過檢查」「遠端協商」「本機速率控制」不能合併為一個通過狀態。

MPTCP 的前期概括亦已更正：Go 1.26.8 非 Linux stub 會退回一般 TCP，但固定 tfo-go v2.3.2 的 Darwin source 另有 AF_MULTIPATH／connectx 路徑。box 的 dialer4 設置、dialer6 分支、TFO 啟用及首包資料決定實際路徑；T0 與 A 正逐層核對 dispatch，不以單一 stub 或 AF_MULTIPATH 常數宣稱整個功能不適用或已生效。相關來源為 [box dialer](../../Vendor/candidates/sing-box-1.14.2/upstream/common/dialer/default.go)、[TFO Darwin](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/source/tfo/tfo_darwin.go)、[TFO dispatch](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/source/tfo/tfo.go)；最終條件與 evidence overlay 由 A3 統一交付。

2026-10-02 晚間，T0 在最大五名工作流內將 A 的 child budget 由 0 調為 1，限定唯讀 backend／callback／ownership／既有 patch 的獨立審查，由 A 統一驗收與寫入。原 A3 初派 child0 基線仍屬歷史；A 已建立會話內子代理 `/root/backend_review_a3`（handle `01a0fcbf-2350-7ba3-9bf4-629ac8658619`），原生 subAgentActivity 顯示 started。要求值是 Sol/max、fork none、不得再委派；T0 已核對父回合 spawn 參數（line2637／SHA-256 f11037a83f1dc68a872f11858d530608feeb8427cb8ecb3d1f3228c4611eba7e）及 child 原生 turn_context（line8／SHA-256 683898e8f7fff9fa2eeaa9296b59ebb365d9dcfcfdba13f18682a290031bae1d），實際為 gpt-6.1-sol/max；未將 A 的 ultra 例外套給 child。預留額度為 T0＋A＋此 child＋B 共 4/5；B 仍在原安全準備點等待設定選擇，沒有藉新增 Desktop 任務繞過。T0 唯一寫 README／acceptance，A 的 source refinement 及 B 的既有 Swift ownership 邊界保持。


T0 另直接核對 A3 新取得的固定 production source，確認三項分支差異：V2RayHTTP 的 PingTimeout 在 TLS／HTTP2 client transport 分支才被傳入；V2RayWebsocket server constructor 雖建立帶 Headers 的 upgrader，ServeHTTP 實際呼叫 ws.UpgradeHTTP 而未使用該 instance；debug.OOMKiller 非 nil 時，checkDebugOptions 明確回報 legacy 欄位已移除、須使用 oom-killer service。這些是固定來源的效果／拒絕證據，未執行 server、constructor 或真流量，也沒有修補上游或更改產品 core。對應 occurrence 的條件、限制與分類由 A3 refinement 保存，不能據此刪除原文／草稿或宣稱整包 runtime 通過。


隨後 T0 再將 A 的 child budget 上限調為 2，分出 user/auth 的 range／callback／typed conversion 與 V2Ray transport 正反分支審查，A 保留 socket／TUN／daemon 等其餘追查及全部整合寫入。第二個唯讀 child `/root/auth_transport_review_a3` 已由 collaboration 工具接受建立；T0 核對 parent 原生 spawn line2918／SHA-256 `3eb7a8786116b6b33a7b83a069bf821488a41e027bda4f8fd696142bb1db78d5`，送出 Sol/max、fork none，line2921 接受結果保留。此時第二 child 的實際 turn_context 尚未核對，不以請求參數代替實際值。總預留 T0＋A＋B＋兩個 child＝5/5，不再加派；B 的原 GUI 工作與設定選擇仍保持，未由其他代理接管以繞過其相依。兩個 child 都不得改檔或再委派，T1-A 負責驗收後單一寫入。


S0-A3 的兩個唯讀 child 現均有原生 completed 事件；A 已逐項覆核並整合其 findings。第二 child 的 handle 為 `01a0fcca-7a47-7df3-9858-509854e7b8fb`，T0 核對其原生 turn_context line8／SHA-256 `8b6a339a4ecf46c752519533688c472d6ef3b9d3d2b9b10a8cbde734e824ce4a`，實際為 gpt-6.1-sol/max，前述「實際設定尚未核對」狀態已解除。child 完成不等於 A3 整包通過；A 仍是 refinement 唯一 writer，B 的設定選擇尚待答覆。

A3 執行中 overlay 已逐項涵蓋原 708 IDs／61 groups，其中 609 個有新來源判定，99 個仍保留來源效果缺口；這是待驗收產物，不能視為完整 M 或 GUI 完成。新的 effect_state 將接受但忽略、條件式效果、遠端協商、legacy 拒絕與未解項分開；M_source 是來源註記，不能單獨作為可生效標章或最終執行分母。T0 另直接核對 stock libbox CommandServer.Close／CloseService 的分離、reload 先關舊 instance、interrupted 分支可回 nil，以及原 App grpc-web/Bearer 與 libbox native gRPC/x-command-secret 的差異。已要求 backend 契約補齊 daemon CheckConfig／newInstance 的 PlatformLogWriter 差異（非 nil 強制啟用 cache）及 start 前 saveConfigSnapshot／copyConfigSnapshot 的來源與資料保存限制；這些均未呼叫、未操作實際資料庫或配置。最終 backend、來源 overlay 與反例測試仍由 A3 正式交付後驗收。


A3 預驗收發現（尚未通過）：T0 對 overlay `d3443804ced62db1cbe8f6cf5699e2c8781939656e273c8c2156c118aebd271f` 與 verifier `88bacdc59d7dd612ff744e29176306c87375c66cd2afc63c6a61e6ab2bde9cfa` 執行只讀／記憶體反例。原件驗證 passed；但把第一個 AbstractDialerOptions.ProtectPath 的 build_OS_conditions.source_files 清空，或保持 V2RayHTTPOptions.Path inbound 的 ID／binding 不變而借用 outbound 的 after.evidence_refs 及 source_files，兩者仍被錯誤接受。原有 21 個反例不足以涵蓋這兩條路徑，不能據此接受 A3。已交回 A 修正 per-occurrence 來源鏈、方向及完整 build evidence 的綁定，加入直接回歸；本次沒有改動 overlay、來源資料或任何執行環境設定。正式驗收須核對修正後結果，原失敗不得抹除或降門檻。


### S0-A3 來源包驗收與後續範圍

T0 已接受 [S0-A3 來源／資料及 backend 設計包](../evidence/v3-s0-a3/README.md)，manifest SHA-256 `65006c42f2035e693bb18c65634e6687d8ccac5aac710a4b81e1a83fd878587d`。獨立核對369 artifacts、8固定inputs、6 protected與62凍結S2 artifacts，共444個不同regular files，bytes/hash均相符；overlay `b1887bcf89653454d07ad2dbcddac989c1d3bd75d33937b07f7ff338136fe1e2`、verifier `0a2ba4871d54ee51c702f77c49b310bab0e7d92b3170b4c6553eef3c99a200b1`與直接覆核版本一致。原兩個T0反例現分別以完整build/OS清單、完整方向證據鏈不符拒絕，原件通過；原失敗及21結果保留，判準不變。父代理最終21語意反例、12新增binding反例、10 discovery回歸及四檔byte reproduction均符合本包契約。

T0 另獨立核對全部708 IDs／61 groups、before與原branch binding、99筆unknown清單，以及補充21筆effect-follow-up與overlay的ID／條件對應。下一來源包共有120個不同IDs：99筆unknown、9筆HTTP2 timer來源效果待閉合、12筆metadata/auth-context條件覆核。新增609筆來源註記（596 true／13 false）不等於609筆完整效果結案；A2 M來源表的8,509列及原catalog 9,506欄位／全部U皆保留。M_source不得單獨顯示可生效或作最終M執行分母。

[backend契約](../evidence/v3-s0-a3/backend-review.md)已讀回42個source錨點／28個不同來源檔、9份App source快照及兩patch；T0直接核對control wire、check/start隱含cache、raw config snapshot、CloseService吞錯及dup fd建構失敗路徑。Backend JSON SHA-256 `c3194b2e30ffc85d8b9d577068ef22c3cbb07bf6a58c973c7de1f09b958c6417`，13關鍵來源斷言通過。這些支持設計比較，不是core／FD／DB／helper／GUI實行證據；thin native adapter／NativeCoreWorker仍是待實作提議，產品核心及兩patch未換版。

A3現凍結。S0-A4已派回原T1-A，沿用已核准Sol/ultra，追查上述120 IDs的固定依賴／typed consumer／方向與平台效果，另產versioned overlay，不修改A3或S2。兩個既有唯讀child可在原budget2內續用，由A驗收、單一寫入；T0／A／B與兩child預留上限仍5。B的GUI設定答覆尚未收到，沒有由其他worker接管。S0、完整M、GUI及R01–R13仍未完成；本來源包接受不解除系統操作、私鑰或DB schema邊界。


S0-A4原生回合 `01a0fd2a-69ec-79b2-bd66-2310ab7b917c` 已觀察為active/inProgress，承接120 IDs完整範圍；T0核對turn_context line3585／SHA-256 `29e1bb046b2be8b176dad9d7fc8d188de33b7c69327369781a9aabe520fdccff`，實際gpt-6.1-sol/ultra符合A例外。新writer限 scripts/catalog/semantics_a4、Vendor/candidates/sing-box-1.14.2/refinements/s0-a4、docs/evidence/v3-s0-a4、.build/v3-s0-a4；其餘沿用原scope與protected限制，A3及S2不重写。B最後觀察仍為原GUI回合completed/notLoaded、等待設定選擇，沒有因notLoaded重建對話。


S0-A4執行中（尚未整包驗收）：baseline固定120 IDs＝99 unknown＋9 HTTP2 timer＋12 metadata/auth-context，15 inputs、369 A3與62 S2 artifacts保持凍結。第一批acquisition記錄175個production source；這是調查進度，不代表120項效果已結案。原backend與auth_transport兩child均已透過原handle續接；T0核對新turn_context，分別為 `01a0fd2a-f755-76d2-b822-a62496a99f2f`（line720／SHA-256 `b6c7f3418abf3ef5a8695ae3ec9cabc21b9f42a769f9d3d7149fc2ebe83c8e27`）與 `01a0fd2b-29da-7040-9c63-719cf45172ae`（line473／SHA-256 `219bbf001a6752b3bd414311bc210750c57c2537ca8a04279281d38e22e5187a`），實際均為gpt-6.1-sol/max；A保持Sol/ultra，未將父例外套給child。

T0已直接讀取固定HTTP2 config／transport／server來源：client readIdleTimeout使用非零判斷並在ReadFrame後Reset，server IdleTimeout／SendPingTimeout使用大於零判斷；PingTimeout低於1時套用15秒預設，healthCheck的Ping失敗才走closeForLostPing。已交回A串接原生duration入口，保留零值／負值能否到達與方向差異，不將所有非正值概括為停用，也不以參數傳入代替timer效果。這是來源觀察，未執行timer、constructor或流量；120-ID overlay及完整反例尚待交付。


T0 針對性 Tor wire 查核：固定 Box 每個 Options map entry 分別送 SetConf，三個保留 proxy keys 僅依精確大小寫略過；SetConf 失敗的 E.Cause 包入原始 key/value。Bine 先拼接命令、僅對 value 做引號等跳脫，再把完整字串當 format 且不帶參數交給 textproto.Cmd。T0 已直接核對新取得的固定 Go1.26.8 commit `c293dd49cbe25e1fe8d97d94a5cb618e7b6d831e` 三份來源及 bytes／SHA256／Git blob：Cmd→PrintfLine→fmt.Fprintf→doPrintf 中，`%%` 輸出單一 `%`，缺 operand 的格式序列寫出 missing-argument 診斷；Bine escaping 不保護 literal percent。因此不能聲稱任意 key/value 在 SETCONF wire 原樣保留。A 已把此來源限制及後續 GUI 診斷遮罩需求加入 A4 review_parent 規則，保持 sensitivity/read policy。實際 Tor／socket／秘密／原生 constructor 均未操作，外部 Tor 版本與任意選項語意仍待證據；A4 整包與 R01–R13 尚未通過。來源：[textproto writer](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/source/go-stdlib/src/net/textproto/writer.go)、[fmt consumer](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a4/source/go-stdlib/src/fmt/print.go)、[A4 parent rules](../../scripts/catalog/semantics_a4/review_parent.py)。


A4 預驗收的狀態綁定已修正並直接覆測：T0 先從 verify.py 靜態審查發現 target_kind、top runtime、部分 inherited evidence/policy 與 execution_effect 未精確綁定，交回 A 補上完整 keys、繼承 A3 值與 A4 精確覆寫。T0 隨後對第一版 overlay SHA-256 `679e1ebfa198d87f9415f6c60b55a3dbb19b820a7c7eed1ea305b22638c56a58`、verifier `be3bae0edb027bcbd057bae70f10d5403f05e9acbc43f0127f3b045f1636f6dc` 作只讀／記憶體測試：原件通過120 IDs／580錨點／588非目標／15 inputs；top runtime升格、target_kind偽造、含No actual的生效宣稱、繼承policy偽造、額外macOS_available欄位五個反例全部拒絕，script集合與overlay前後hash／bytes一致。這是初版的針對性修正證據，尚非A4整包放行。五個TUN欄位另有已定位且仍可查的同版Options／helper consumer，已要求在原包續查後再定partial；最終反例、重現、來源及scope封存仍待交付。

T0 另直接核對固定DERP與NTP來源：DERP為STUN另建UDP listener並啟動讀取loop，Service.Close只關主要listener／tlsConfig，沒有關獨立stunListener；NTP writeToSystem失敗記錄writeErr後update仍回nil。它們支持S4控制／停止回條須有独立資源及效果回讀的設計要求，不能當成已觀察socket洩漏或系統時間失敗。未執行DERP／NTP／socket／clock操作，未更動上游或產品核心。來源：[DERP](../../Vendor/candidates/sing-box-1.14.2/upstream/service/derp/service.go)、[NTP](../../Vendor/candidates/sing-box-1.14.2/refinements/s0-a3/source/sing/common/ntp/service.go)、[A4 backend規則](../../scripts/catalog/semantics_a4/review_backend.py)。


### S0-A4 來源／資料交付覆核（2026-10-03）

T0 已接受 [S0-A4 調查與資料交付](../evidence/v3-s0-a4/README.md)，最終 manifest SHA-256 `540c9ae25a0f1d2954c31e91a507460eebbe61d202a6d8e841954921633dd8d5`。這不表示完整來源效果目標通過：120 IDs 中 113 closed、7 partial／unknown，驗收報告第 2 項「完整效果鏈」仍未驗證。7 項已收斂為 5 個未固定的自訂 PlatformInterface consumer，以及 2 個外部 Tor 版本語義；固定 NativeTun／System／Mixed／GVisor 與指定 helper、libbox UID 拒絕分支已完成追查，不再把它們留作下一包未做工作。

T0 獨立核對 336 份 A4 artifacts、393 份 review inputs、15 baseline inputs、6 protected、369 A3、62 S2 與 3 backups 的聯集，共 878 個不同檔案／441,339,853 bytes，hash／bytes 與四個寫入範圍完整清單相符。另獨立對照原 99＋21 目標集合、全部 120 IDs／before／binding／敏感性，及實際 708 合併列中的 588 非目標資料，七筆剩餘清單保持 unknown。最終 overlay SHA-256 `a6562254f5714991c3eb9a4729f2782c6028fd261c5bf65be61a80ea88a87406`、verifier `a9a86f0f7dfeaead306c73d6e42069b38199dc27f56f1fb96e662678ce593f0d`、review pins `0e484c766351639f020c70f4604a479c37c5b2b1457590336844fa42b58cc86c` 已固定。

父代理的最終 49 資料反例、24 靜態來源斷言、四次六成品 byte-exact 重建及範圍讀回均有固定回條。T0 對最終六成品另作記憶體抽驗：原件通過；top runtime 升格、額外 availability、實際非目標列 runtime 升格、清空 remaining，以及 TUN partial 的 M_source 升格全部拒絕；probe 前後成品／verifier／pins／manifest 未变。前期靜態缺口、實際 EOF／來源路徑及 build-expression 斷言失敗保留，不改写成原先即通過。T0 直接抽查 Tor formatting、HTTP2、VLESS／TUIC、TUN 原始選項與獨立 NAT 排除欄位、libbox UID 拒絕、DERP／NTP，與最終規則一致；未執行 Go、core、constructor、網路或系統資源。

A4 現為凍結輸入。全 U 的 9,506 欄位、8,509 列來源子表與 runtime／GUI 分母界線保持；source true 或 closed 均不代表功能已生效。A3／A4 尚未接入 S2-CATALOG-1 的不可變 GUI metadata，後續需版本化整合而不改舊成品。R01–R13 的狀態全部保持未通過／未驗證；T1-B 的 GUI 設定答覆仍待收到，未接管其工作以绕過相依。


### S2-CATALOG-2 接續（2026-10-03）

已派回原「v3 核心能力基線 T1-A」建立新版離線 GUI 資料契約與 reader，整合凍結的 A3／A4 來源效果、完整條件／引用及七筆未解缺口。S2-CATALOG-1 四檔、17,957 IDs、9,506 欄位與全部 75 registry 保持原樣；新版以獨立視圖分開 U／B／legacy M_source、來源效果、constructor／runtime／GUI 證據，不能把 true／closed 顯示成已支援或已套用。正式驗收涵蓋全量內容／順序保留、來源綁定、反例拒絕、隔離載入、可重建與完整讀回。

新寫入限 scripts/catalog/runtime_v2、Vendor/candidates/sing-box-1.14.2/runtime/s2-catalog-2、docs/evidence/v3-s2-catalog-2 及 .build/v3-s2-catalog-2。原生回合 `01a0fd79-b702-7942-a0f1-9ebb0ec542bb` 已確認 active/inProgress；T0 核對 turn_context line4631／SHA-256 `6043ad98b685d615709f14a5fb3d04c98446ae291154d37df6c168696c22aad1`，實際為 gpt-6.1-sol/ultra，符合 A 的既有確認。原兩名唯讀 child 可在 budget2 內續用，由 A 統一寫入與驗收；T0、A、預留 B 及 children 合計上限五名。B 的原 GUI 包仍等待其設定選擇，本包不修改 Swift／Package 或接管 B。來源整合尚在執行，未宣告 S2 或任何 R 項完成。

### S2-CATALOG-2 接受結果（2026-10-03）

T0 已接受[新版離線 catalog adapter](../evidence/v3-s2-catalog-2/README.md)，封存 manifest SHA-256 `f13a461c15972ed0043ec541439e9dfe81637589cb90748d768c8321fe23b23d`，最終 reader SHA-256 `8577074ca47e5052cae2a3b9b1f64c1891469525b7a42e7c0851754ddf757fa0`。20 檔／62,087,762 bytes 的 bundle 保留舊四檔及全部 17,957 IDs、9,506 欄位、3,924 branches、4,790 schema nodes、三條遞迴邊與 72 active＋3 removed factories；新版獨立 API 整合全部 708 有效來源列、120 A4 覆核、588 非目標原件、七筆缺口及 995 個來源錨點，舊 API 的 708 pending 仍明示為歷史快照。

T0 獨立核對 228 artifacts、2,212 frozen、176 protected、18 inputs 與三個 legacy modules 的聯集，共 2,615 個不同 regular files／1,133,634,902 bytes，長度／SHA 及四個寫入範圍實際集合完全相符。唯一 synthetic symlink 僅核對 link metadata／同 scope inert target，沒有透過該 link 讀內容。父代理最終 61 檢查、76 負例、完整隔離及 20 檔 byte-exact 重建回條已讀回；隔離載入的八個 module origins 與最終檔案對應，四個 outside-open 及七個 synthetic 資源控制 probes 與正向零越界嘗試分列。Python 單次負載觀察不計 R11／SwiftUI 效能通過。

原 T0 靜態發現的 outer contract 先讀後檢查、module identity 未綁定，以及子代理發現的 boolean／number equality 均已修正。T0 隨後實測 wire 多餘參數仍被接受，與既定 schema 的 additionalProperties:false 衝突；修正前版本及直接失敗保留。對最終 reader 的只讀覆測確認正常查詢通過，原多餘參數、boolean identifier、錯誤 factory key、非 object arguments 與未知 operation 全在 dispatch 前拒絕，U=true 被數字 1 取代亦拒絕；被測 module／manifest bytes 前後不變。六個正常 wire 回應逐 byte 保持。

A3 的 588 列保留原 effect_state，未補 closed；A4 113 closed 只屬固定來源調查，七筆 partial 及 17,249 個 no_additional_review 均不推導可執行。constructor／check／start／runtime／integration 尚未驗證，GUI 尚未實作；Swift Decodable 為未編譯文件範例。本包不改 R01–R13 的未通過／未驗證狀態，也未選定或實作平台 backend。T1-A 原回合已 completed／idle；T1-B 原 GUI 回合仍等待設定選擇。

### S0-BACKEND-1 比較包覆核與後端方向（2026-10-03）

T0 已接受 [S0-BACKEND-1 來源比較與私有契約交付](../evidence/v3-s0-backend-1/README.md)，封存 manifest SHA-256 `95c1e8222e2a8ceee8fedbe2bec36a2700e61d27c5be24d8a61f0ea38298cfa9`。這是保留缺口的比較資料交付：B1 的完整直接 I/O 型別契約仍未驗證，不能將工作包接受改寫成六項完整必要條件或 S0 全部通過。[StringBox／wrapString 查找紀錄](../evidence/v3-s0-backend-1/direct-type-lookup.json)只證明有限來源查找尚未定位宣告，不表示宣告不存在；不得從 Swift `.value` 使用或生成器名稱臆造其 Go 結構。正式 framework／ABI／build、完整 custom consumer 及 A4 的七筆 partial 仍未解。

固定資料涵蓋 34 native callbacks、27 libbox callbacks、7 handlers、20 getters；46 個已取得型別、242 個原始成員、25 個 receiver methods，以及全部 46 個 native `tun.Options` 欄位。150 個來源錨點、35 條 claims／121 個精確綁定保留版本與方向。官方 Apple client 的 20 個目標檔與 core gitlink `9f828a26c8ef437ffc0660693acf794a1649bd5e`、canonical tree `9c83047dcdfeae0cb60fa23b2d9e5cb89685f465` 相符；固定 CI 的 branch 覆寫條件亦有記錄。這些是來源關聯，不是已發布 framework 或二進位的建置證明。

T0 獨立核對新包 154 artifacts 與 2,615 個凍結 regular files 的聯集，共 2,769 檔／1,137,765,066 bytes；其中 176 個 protected files 與 10 個 direct inputs 均符合現行 baseline。四個新 scope 的實際集合與封存清單相同，歷史 synthetic link 僅核對 link metadata。另直接重新擷取 46 型別／242 成員／25 methods，逐一核對 150 refs 與全部 claim 綁定。父代理最終 10 組 metadata 檢查、44 個負例回條已讀回；T0 的 9 個「原文與行號一致、但語義錯段」記憶體反例全部拒絕，原 35 claims 通過，所測 semantic rules SHA-256 `a726f20354333e1d5bf4dfd8c91a6ad26e71039f2e7247f58a428fd920f94dee` 與封存版本一致。以上沒有執行產品、core、Go／Swift constructor、FD 或系統網路。

依主方案 §4.3，T0 固定後續整合方向，保留其必要未驗證條件：

1. 先以目標版官方 executable／原生 Darwin 路徑接續既有 ManagedCore 的程序責任，使用同一完整原生文件與 GUI；原生文件沒有控制 service 與已有使用者控制 service 兩種情形，都須明確處理端點選擇及可見 overlay。
2. 完整平台 callback 以獨立 NativeCoreWorker、完整 Go `adapter.PlatformInterface` 與完整 Options 為目標。每 session 只有一個 active core／Box；helper-agent 與 core 的 PID 契約、既有 CoreAPI 及兩個 patch 保持。這是實作方向，尚未建立 worker、控制通道、producer 或完成相容性驗證。
3. NE 保留為用途與 API 條件符合時的 hosting mode；raw 系統代理／PAC、NE proxy match domains 與 DNS domain routing 的語義分開。stock libbox 的 getter、PID、隱含 persistence、控制面及生命週期缺口尚在，不直接選為通用完整後端；所有 U／M 與不相容配置值仍保留。
4. 後續採 [私有契約](../evidence/v3-s0-backend-1/internal-contract.json)中的 generation／revision／digest、獨立 cold-check、FD／listener ownership、明確 stop／readback／recover。非零 bridge FD 的重複 Close 風險與 FD0 sentinel 分支分開；取消不當成 callback 已排空。[22 個 S4／S6 驗證入口](../evidence/v3-s0-backend-1/future-verification.json)均尚未執行。既有實作及無外部副作用本地驗證授權持續有效，實際接管與受保護範圍仍依個別界線處理。

原「v3 核心能力基線 T1-A」回合 `01a0fdba-a16f-7040-bc16-7b9b46a977e0` 已 completed／idle，這份封存包不再改寫。下一個產品包仍是原「v3 原生文件契約 T1-B」的 S2-UI-1：DOC-3 與 S2-CATALOG-2 前置已接受，續接時採用新版完整離線資料。B 最新回合實際為 Sol／ultra，與原 max 不同；A 的 ultra 例外不連帶套用 B。先前提出的「B 保留 ultra／恢復 max」選擇尚待答覆，沒有自行覆寫、由 T0 接管或換人繞過。依介面／功能優先的順序，不提前改做 S4／S6 系統整合；R01–R13 全部維持原未通過／未驗證狀態。

### S0-BACKEND-TYPE-1 來源補件覆核與續接限制（2026-10-03）

T0 已接受 [StringBox 來源補件](../evidence/v3-s0-backend-type-1/README.md)的有界調查交付，固定 [manifest](../evidence/v3-s0-backend-type-1/manifest.json) SHA-256 `4de4d80ab30989f7d129232f10b387d4a110f2fa876e0f2c1111c79f5df8ad98`。必要條件 T1／T2 仍未驗證：尚未定位 `StringBox`／`wrapString` 的直接宣告或精確 producer，原始 members、receiver methods、helper signature／body、nil／空字串語義均保留未知。來源補件接受不等於 B1 完整直接 I/O 型別閉合或 S0 通過；既有 34／27 callbacks、7 handlers、20 getters、A4 七筆 partial、U／M 與 R01–R13 全部不變。

本次新增八份 production source 與三份公開 metadata；25 個精確來源參照涵蓋 13 檔。固定 gomobile `v0.1.12` 的 tag→commit→canonical tree 已核對。`FindMobile` 檢查 `GOPATH/bin/gobind`，而 gomobile 使用 `PATH` 查找 gobind；同一 executable 及版本仍未證實。一般生成器的 exported type 選擇與 `pkg.Errors` 交付行為不能證明此型別的產生方式或建置成敗。Apple DNS mode 條件的精確位置為第 47 行，第 48 行是取得 DNS server；補件更正來源參照，舊封存收據保持不動。完整 binding／ABI／framework／build 均未驗證。

T0 獨立讀回 31 個新產物及其 manifest、既有凍結 regular files 與另列 BACKEND1 manifest，聯集共 2,802 檔／1,138,034,735 bytes，全部長度／SHA 相符；四個新 scope 實際集合相同，176 個 protected files 與 Sources／Tests 成員集合保持。25 個 refs 的 SHA、Git blob、原文與行號均直接讀回，最終 source-refs 與已抽查版本相同。父代理 [7 組 metadata 檢查／28 個負例](../evidence/v3-s0-backend-type-1/validation.json)已讀回；T0 另以最終 validator 直接抽測兩個錯段引用、虛構 Go member 與把模組 pin 當本機 executable 版本，共四例均拒絕，三項原資料檢查通過。這些只驗證來源與資料界線，沒有執行產品、Go／Swift／generator、core 或系統網路。

原 T1-A 本包回合 `01a0fe2d-38aa-7793-8561-8532ce7ec6c1` 已 completed／idle；其實際 Sol／ultra 沿用使用者對 A 的例外。本包唯讀子回合 `01a0fe2d-c524-7e10-84d0-7755153e9782` 的原生執行資料亦核對為 Sol／max，兩個既有 child 均已 idle。T0 僅更新本 README 與 acceptance，保留可核對備份；本包封存產物不再改寫。

當前可獨立推進的來源工作已收束。依既定順序，下一個產品包仍是原 T1-B 的 S2-UI-1，前置資料已接受；B 的「保留 Sol／ultra／恢復 Sol／max」選擇持續待使用者答覆，原回合已結束，並非背景執行中。依所選協作技能的續接規則保留其設定，不由 T0 或其他 Worker 接管 GUI。自動 Goal 續行不是該設定選擇的答覆；目前產品續接受阻，完整 v3 目標未完成。

### A／B 恢復 Sol／max 與 GUI 續接（2026-10-03）

使用者已明確指示「A和B均恢復 Sol／max」。此要求取代先前 A 的 ultra 例外，並解除 B 的設定待答限制；上方待答／受阻段落保留為歷史紀錄。T0 在原兩個獨立 Desktop 對話續接，均明確傳入 `model=gpt-6.1-sol`、`thinking=max`，沒有另建任務或改動全域設定。工具接受後，T0 再核對當次原生 `turn_context` 的 model／effort 及 collaboration settings，兩者均為 Sol／max：

| 原工作對話 | 新回合與直接設定證據 | 此次核對時狀態 |
|---|---|---|
| v3 核心能力基線 T1-A | 回合 `01a0ff1f-765b-7f42-9fae-fd4d5eafdec1`；2026-10-03 08:17:28 Asia/Taipei；context line6686，SHA-256 `111c8668d2f671360e6cd9eb051c665fd515f8999feb934e85b839f2cf0e224c` | 設定恢復／待命回合已 completed／idle；無未交付執行中工作，封存來源包保持 |
| v3 原生文件契約 T1-B | 回合 `01a0ff21-f816-7b31-a110-56d78a1cab07`；2026-10-03 08:20:12 Asia/Taipei；context line1962，SHA-256 `253e0315b744846395d76695fd9e022f517fed60b1760ba13135bd5ed0861d32` | S2-UI-1 已 active／inProgress；原生文件、完整 catalog 與 SwiftUI 表單接線實作中 |

上述 SHA 為當次 context JSON 行不含尾端 LF 的雜湊，對應 model／effort 的直接觀察，不把設定請求或 Worker 自述當實際值。兩個既有 child 仍為 Sol／max；本次 A、B child budget 均為 0，T0 與原有兩 T1／兩 child 的總預留不擴張。A 的來源工作已收束，目前唯一 ready 的產品包由原 B 承接。

B 的單一寫入範圍沿用 S2-UI-1，Package 仍由 B 唯一維護；DOC-3 與 S2-CATALOG-2 已接受，直接採用固定新版 wire／完整資料，不再等待 CATALOG-1。全 17,957 IDs、72 有效／3 removed factories、U 與來源／執行狀態分層保留；StringBox 的來源缺口不阻擋獨立 GUI 工作。T0 僅更新本 README 與 acceptance，已預告 B 這兩份紀錄的授權變更。GUI 尚待實作與直接渲染／互動驗收，R01–R13 不因恢復派工改列通過；完整 v3 Goal 已恢復 active，目標保持不變。


### S1-LEGACY-1 並行派工（2026-10-03）

S2-UI-1 由原 T1-B 持續實作；T0 預審已要求補驗載入期間仍可編輯時的過期結果隔離，以及完整表單接線與 reader 故障處理。這些是待驗證線索，不先算成已修正或完整 GUI 通過。

原 T1-A 的 Sol／max 待命回合已 completed／idle，現在續派 S1-LEGACY-1：以已接受 DOC-3 的原件保留、來源、sidecar、overlay 及固定 v1.14.2 為基礎，補齊舊 NativeProfile 的明確相容轉換模組與受控測試。現有 LegacyAdapter 只產生部分節點／listener／群組候選，DNS、mode／Global／rules 等仍是 disabled proposal；新包须產出可被產品接線的內部轉換及差異／未滿足材料診斷，不以追加來源表代替實作，不宣稱未實測的 runtime 等價。

A 單一寫入 `Sources/XiliuLegacyCompatibility/`、`Tests/XiliuLegacyCompatibilityChecks/`、`scripts/legacy-compatibility/`、`docs/evidence/v3-s1-legacy-1/` 與 `.build/v3-s1-legacy-1/`；新 package/internal 模組消費凍結 DOC-3，不修改 NativeDocument、舊 Core/App/RuntimeAgent、既有證據或 Package.swift。Package 及 UI 仍由 B 單一寫入，接受後由 B 接入，不搶寫；A 的 decisions 附錄先放自己的證據包。獨立 build/cache/output、新非秘密 fixtures，沒有 core／服務／helper／網路接管。T0 與 A／B、兩個既有 child handles 的總預留仍為 5；A／B 本包 child 額度均為 0，不另建任務。

此拆分推進主方案 S1 尚缺的產品轉換能力，與 S2 的視窗／表單無共同寫入路徑。R01–R13 保持原狀；完整 legacy 語意、GUI、核心實際效果與最終 App 驗收分別取證。


S1-LEGACY-1 後續配額更新（2026-10-03）：A 已建立新模組的內部 request／plan、token reader 與轉換骨架。T0 將兩個已保留之 A 子代理執行配額開放給本包：由 A 先核對原 handle、Sol／max 設定及目前狀態，只有共享介面和不重疊檔案已固定的實質子包才續用；不能新建替代代理、改設定或重複父代理正在寫的內容。A 負責子包驗收、必要修改與最終整合。T0＋A＋B＋A 的兩個原子代理最多 5 個活躍執行；B 子代理額度仍為 0。原 handle 不可用或無適合並行包時，A 自行完成，不為配額另做資料盤點。既有 source-only 子包限制不沿用到已授權的新產品子包，真正的受保護範圍與本包五個寫入 scope 維持；README／acceptance 仍由 T0、Package／UI／decisions 仍由 B 單一寫入。此為有條件續用配額，實際派發及設定仍待原 A 回條，不計完成或驗收通過。


### S2-UI-1 首輪視窗證據與進行中修正（2026-10-03）

原 B 的離線原生編輯器已成功建置並開啟實際 NSWindow。[首輪互動回條](../../.build/v3-s2-ui-1/preview-runs/8aea7808-df70-4e08-a9f5-c79b1daa0ab6/receipt.json)及 [34 步互動紀錄](../../.build/v3-s2-ui-1/preview-runs/8aea7808-df70-4e08-a9f5-c79b1daa0ab6/interaction.json)記錄新增 wireguard endpoint、精確數值的 Return 輸入／diff／提交、保存／重開、工作副本同步失敗及語法錯誤；程序與語義檢查均通過。互動使用真實 NSButton／NSPopUpButton 及 field editor，圖片為自身視窗的 bitmap 渲染；T0 已直接檢視複雜文件、factory preview、已保存、未同步、錯誤五張畫面。這不構成人工操作、正式 App 接管或日常版證明。此輪固定 executable SHA-256 `2f07f9eb34af01dc5c7de84292ee1ad97754a85da41ff7fde2adc82b62519646`；17,957 筆目錄載入約 2.38 秒是單次觀察，不計 R11 通過。

控制器 [b56e1153 批次](../../.build/v3-s2-ui-1/runs/b56e1153-c524-4b9c-901a-c56715ca830b/fixtures/check-results.json)為 23／23 通過；新增輸入緩衝測試後，[3987eac2 批次](../../.build/v3-s2-ui-1/runs/3987eac2-2912-4187-b2a8-8901b9c74123/fixtures/check-results.json)為 23 通過、1 失敗：reader 取消與 EOF 競態被回報為程序結束。兩批來源版本及首次失敗均保留，舊批次通過不替代當前版本。B 正在修正此競態、根節點無效操作／繁中狀態與錯誤提示、按 reference kind 分類的 tag 選項，並補做分支、必填與占位值遮罩的原生控制項互動。目錄及 72 factories 的控制器覆蓋與逐項 GUI 可用性分列；S2-UI-1 尚未封存接受，R01–R13 維持原狀。

原 A 的 S1-LEGACY-1 已建立轉換、DNS／規則／相容模板及新副本保存模組，完整建置與受控驗證仍在修正。T0 的獨立 Foundation Int 小型對照確認零的大指數、長小數等可接受 lexeme，已要求以完整舊 CST／profile fixture 驗證並修正原過窄邊界；Foundation 小型對照不替代整個舊編譯器。重開副本的讀取中大小／取消邊界亦待補驗。A 回報原兩個 child handles 未出現在目前可用清單，本包由 A 自行完成，未建立替代子代理；上方條件配額沒有實際使用。A／B 都沿用 Sol／max 原回合繼續，產品包尚未接受，完整 v3 Goal 保持 active。


### S1-LEGACY-1 接受與 S2-VALIDATION-1 續派（2026-10-03）

原 T1-A 已完成 S1-LEGACY-1，T0 依固定 L01–L08 接受其 package 範圍。[交付說明](../evidence/v3-s1-legacy-1/README.md)、[驗收](../evidence/v3-s1-legacy-1/acceptance.md)與[manifest](../evidence/v3-s1-legacy-1/manifest.json)對應新的 XiliuLegacyCompatibility：17 個 owner／155 個宣告欄位、七種舊協定、群組／DNS／rules／mode／overrides／保存偏好、14 種預設關閉機制，以及另存原生副本、原件／來源保留、讀取預算及取消。全關 candidate 等於生成的 native baseline，原件另存；認證材料缺失保持阻擋。舊輸入邊界不限制原生類型。

T0 獨立核對 831 個 manifest 項目（828 個 regular files、三個本包 symlinks，15,481,781 regular bytes）、85 個固定依賴與最終 38 份來源副本，現行產物與 pins 一致。manifest SHA-256 為 15d3da442e941f3f58b7423f98ed0644e31e8e8a1fdabeaf6e53cdadb66b018b；[verification.json](../evidence/v3-s1-legacy-1/verification.json) SHA-256 為 6a9cf3c5bbd17a0d4628cdb9bdd556eec91d575589ff7d3d0ccbb1a7ce06d997。完整基線 23／23、引用圖補驗 3／3、保存偏好補驗 2／2，共 25 個不同 checks 有通過證據，非最終 binary 單次全跑。舊 source-copy 路徑已更新，差異限定於 verification 所列四個修改與四個新增檔；各次 launch 前 pins／binary SHA／results 保留，最終 binary 另存。T0 此前已核對原批次當時來源與具體補驗；不以現行副本冒充歷史版本。R03／R09 整體未提升；core、GUI importer、真材料及系統接管仍未驗證，[B 接線附錄](../evidence/v3-s1-legacy-1/B-integration.md)保留後續責任。

B 持續 S2-UI-1。reader 取消／EOF 競態已在後續批次通過；[02:14 控制器批次](../../.build/v3-s2-ui-1/runs/6438d9bf-127f-4322-b0eb-8980c945431b/receipt.json)及其 [25／25 結果](../../.build/v3-s2-ui-1/runs/6438d9bf-127f-4322-b0eb-8980c945431b/fixtures/check-results.json)保留來源 pins。另有 [209 步 NSWindow 互動](../../.build/v3-s2-ui-1/preview-runs/3cea33a2-d789-4382-bef4-fd1a5658f9b1/interaction.json)與[語義通過回條](../../.build/v3-s2-ui-1/preview-runs/3cea33a2-d789-4382-bef4-fd1a5658f9b1/receipt.json)，涵蓋必填、共享欄位、分支／引用、遞迴及遮罩，T0 已抽看 required／catalog／masked 圖片。此為較早來源的受控視窗證據。T0 其後以獨立 AppKit 小型對照重現同名選項遺失，並確認新增／能力表單共用暫存值的資料流風險；B 已修改選單與按文件／操作隔離的輸入狀態，正在補驗。S2-UI-1 未封存接受；舊版成功不替代新版本，也不計全量 GUI 或正式 App 通過。

續派 S2-VALIDATION-1 由原 T1-A 自行執行，沿用 Sol／max，不新建任務／子代理。依主方案 3.2、3.4、4.5 實作供 GUI 消費的純 XiliuNativeValidation 內部模組：輸入 accepted NativeDocument snapshot 與 caller 明確提供的固定 schema／catalog，輸出綁定 revision／digest、附精確路徑／span／來源的診斷。固定 schema 為 Draft 2020-12，SHA-256 為 15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47，含 4,603 個 object schemas 與 187 個 boolean schemas。須覆蓋實際存在的驗證關鍵字、分支／ref／遞迴、精確數值、required／presence、引用命名空間，區分 schema 與核心來源限制。依據為 [JSON Schema Core](https://json-schema.org/draft/2020-12/json-schema-core)與[Validation](https://json-schema.org/draft/2020-12/json-schema-validation)；不以 schema 通過抵充核心 check。source-only、未知平台／build 保持可編輯，不自動讀取檔案材料或憑證。

A 單一寫入 Sources/XiliuNativeValidation/、Tests/XiliuNativeValidationChecks/、scripts/native-validation/、docs/evidence/v3-s2-validation-1/、.build/v3-s2-validation-1/，以隔離 harness 編譯與測試。NativeDocument、CATALOG-2、LEGACY-1、舊 Core/App、Package、UI、decisions、主方案及 T0 文件唯讀；B 保留 UI／Package 所有權，新模組接受後才由 B 接線。A／B 此包 child 額度均為 0，不再嘗試不存在的舊 handles。兩包無共同寫入或 build/cache/output；A 不等待未封存 UI，不執行核心、helper 或系統網路。本段為續派契約，實際啟動另依原任務回條確認。所有 R 狀態及 S0–S7 必要條件維持，完整 v3 Goal 繼續 active。


## 2026-10-03 — S2-UI-1 接受與 S2-FORMS-1 續派

T0 已接受原 T1-B 的 [S2-UI-1 共用原生介面包](../evidence/v3-s2-ui-1/README.md)，限其固定 [UI01–UI07 契約與覆蓋](../evidence/v3-s2-ui-1/coverage.md)。最終控制器批次為 1888ffdf-9415-47a4-9905-a5bf4771986b，26／26、build0／check0；原生 host build 為 ef5cc1af-8d0d-4495-aa60-526ac6cf2879；視窗批次為 4b14c1b8-4c25-4241-9879-122a332e691b，host0／semantic true／runner0、314 筆事件與 18 張 PNG。前述 25 項、209 事件及失敗批次保留為歷史，本次接受對應輸入隔離與 popup 修正後的最終版本。

T0 獨立核對 [manifest](../evidence/v3-s2-ui-1/artifact-manifest.json) 所列 217 份證據與 14 份目前來源（合計 231 個 regular files、5,589,528 bytes）、14 組來源／保存副本、兩個另存 binary 及五份最終 build／run／result／interaction 連結。manifest SHA-256 為 6413d96db923b8346f2485b176fbbd5e6abec6b5df372a267e96a0afe2eb512b；[來源結果鏈](../evidence/v3-s2-ui-1/source-result-linkage.json) SHA-256 為 6520d1fec2230f2738facc83e69679d51c53f638aacd1e9370bf4eecae148049；[最終讀回](../evidence/v3-s2-ui-1/final-readback.json) SHA-256 為 a2cdd596785e35c188bafb60b70f0cdd21236eaaee86da80b8f59eacd61a106f。控制器與視窗共同四份 UI source pins 一致，兩回條涉及的 27 份不同目前來源均相符。保存 binary 分別為 e22eb760decba78f25cadddc6dbd8ef370de0601691717fc9a0a8a39daa86cab 與 b8db1075e7b8d25547afb22e22a92624502cf220bfcfcdadb7d088cd7598a278；兩者為 mode 0555 regular copies，沒有宣稱 OS immutable flag。

T0 已直接檢視最終批次 12 張必要／高風險畫面，涵蓋 empty、complex、error、unsynchronized、四張 input-scope、masked-diff、type-archive-preview、reference-kinds、required-missing；B 的 [18 張完整 QA](../evidence/v3-s2-ui-1/visual-qa.md) 及先前失敗均保存。原 baseline 736 個受保護檔案、191,277,071 bytes 相符；Package diff 僅三個內部 targets，decisions 原 24,937 bytes 前綴完整、只追加本包結果。最終來源及副本固定後才放行後續變更，不把將來改寫的來源當成 UI1 歷史版本。非 Git 目錄沿用備份，不初始化 Git。

這些證據接受的是共用 controller／CST／store／catalog 和固定 1280×800 的可見 NSWindow 互動。314 是事件數，沒有改稱 314 個需求；PNG 是 hosted-view cached bitmap。全 9,506 欄位與各 branch/context 的 GUI 操作、真實選檔、最小視窗／完整鍵盤流程及全量節點參數驗收仍未完成；physical-screen、人類認可、正式 App／核心／helper／TUN／日常使用亦未由本包證明。R01–R13 原狀態及 S0–S7 門檻不變。

下一包 S2-FORMS-1 續用「v3 原生文件契約 T1-B」（01a0fb0e-8e49-7f62-8dd0-1c084a0bf4fc／local），沿用已核對 Sol／max、child0，不另建任務。依主方案 3.2、3.4 及 S2 完成全量可操作的型別導向結構化表單，沿用 accepted DOC-3、CATALOG-2 和 UI1；不要求使用者先手寫 JSON 或為已知欄位手填 JSON Pointer。完整分母仍為 17,957 IDs、9,506 fields、3,924 branches、4,790 schema nodes、三條 recursive edges、72 個有效 registry types／三個 removed stubs；72 涵蓋不同配置類別，不是 72 種代理節點。source-only／OS／build／App 缺口保持可編輯，不能刪除分母。

| 條件 | S2-FORMS-1 必要交付與直接證據 |
|---|---|
| F01 全量操作與 context | 每個有效 field／branch 連到固定 occurrence ID、實際 parent/type/branch 與可操作表單；具建立／修改／清除及分支／引用操作。以完整目錄逐 ID 證據表登錄輸入、native control、動作、結果、保存與來源版本；資料可達與 controller 測試不冒充 GUI 全量通過。schema node／ref／map／array／recursive template 的掛接與重用另有對應證據，移除列仍保留原分類。 |
| F02 型別與合法值域 | enum／const、bool、精確 number token 與已知範圍、duration／address、路徑選擇、引用搜尋、object／map／可排序 array 由適用資料驅動；default、omitted、null、false、0、空值分開。不得以 Double、任意長度／深度上限或只有文字原始碼編輯縮小原生合法值。 |
| F03 組合／遞迴／差異 | 同一文件處理 ref siblings、oneOf／anyOf／allOf、多個 discriminator／parent shapes、additional keys、巢狀及遞迴。顯示未知與條件，不能把未選／缺 parent 誤標有效。type／shape 切換保留原值或明確 diff／archive 確認，未知欄位和未觸及 bytes 保留；所有掛接位置不得只驗一個共享代表後全部標 pass。 |
| F04 各類型完整新增 | 原生出站／endpoint 逐有效類型從空白或空清單選型、填基本和適用進階參數、保存、新 process 重開核對、建立合法位置引用；TLS／transport／multiplex／Dial 及協定欄位完整可達。proxy、內建出站、selector／urltest、endpoint、inbound、service 等分類正確，其他有效 registry 類型同樣保留完整表單；不共用固定 server/port 必填假設，不以72個type-only草稿抵充。核心套用／通訊留相應後續包，不在此聲稱通過。 |
| F05 可理解與可定位 | 搜尋支援繁中名稱／同義詞、native key 及 path；適用版本、來源、已知條件／預設、required 與錯誤位置可閱讀和直接定位。明確顯示草稿／未預覽輸入／已保存／未同步／未驗證執行；保留 UI1 的取消、晚到結果、文件／欄位輸入隔離及敏感占位值遮罩。 |
| F06 真正原生介面驗證 | 在新隔離 fixture／workspace 與同一產品 controller/renderer 上，用實際 NSWindow 原生控制項驗證完整目錄操作與逐類型流程；不以測試直接寫 JSON 假裝 GUI。保存 action/result/diff/reopen 連結，渲染並檢視 typed forms、branch、引用、選檔、空值、錯誤及不同視窗尺寸；真實選檔只用本包自建非秘密檔，必要權限缺口明列，不繞過。 |
| F07 驗證接線依賴 | B 先做不依賴 A 的表單。S2-VALIDATION-1 經 T0 接受及明確交接後，才由 B 接入完整 revision/digest 的 ValidationReport，顯示 schema／core-source／平台／build／App／unknown 分類及精確位置；晚到 report 不覆蓋新稿。整合前標未驗證，不用 mock green／schema pass 代替 core check。此依賴不阻塞獨立表單實作。 |
| F08 保存與受影響回歸 | 寫前固定 baseline、UI1 來源副本和依賴；以新隔離 Swift build/check/native host 保存 source/binary/result/PNG、首次失敗及必要修復。按改動做有效回歸，不重跑無關舊範圍。逐必要項如實登錄通過／未通過／未驗證，保留全量分母，不能由代表案例推論全部達標。 |

B 單一寫入 Sources/XiliuNativeUI/、Sources/XiliuNativeEditorPreview/、新 Tests/XiliuNativeFormsChecks/、scripts/native-forms/、docs/evidence/v3-s2-forms-1/、.build/v3-s2-forms-1/，Package.swift 僅必要內部 target/依賴，decisions 僅保留前綴後追加。UI1 舊 evidence／scripts／tests／build 改為只讀，新的 product source 修改須先保留已接受版本；NativeDocument、CATALOG-2、LEGACY-1、主方案、AGENTS、Core／App／RuntimeAgent、T0 README／acceptance 只讀。若新 NativeDocument 介面確實必要，先由 T0 協調 A 的固定依賴後再改，不靠重設 pins 放行。

A 持續原 S2-VALIDATION-1，維持其五個範圍與獨立 cache/output，沒有與 B 共同寫入；validation source 未接受前 B 不連入未固定 module。兩包 child 額度均為 0，既有已佔用／預留容量不當成 idle 即釋放。B 此包不啟動原產品 bootstrap、core、helper、服務安裝或系統代理／DNS／route／TUN，不處理簽署、發布、DB schema、真私鑰／vault；涉及 private-key 的表單僅用明示非金鑰占位文字，不生成或讀取實際私鑰。沿用已授權本地無網路副作用的 build、controller 及獨立 NSWindow 驗證，禁止刪除既有檔案。此段保存派工契約；原 handle 實際啟動依後續 App 回條核對，完整 v3 Goal 保持 active。


## 2026-10-03 — S2-VALIDATION-1 接受與表單驗證接線

T0 已接受原 T1-A 的 [S2-VALIDATION-1 純本地驗證器](../evidence/v3-s2-validation-1/README.md)，範圍限固定 [V01–V07 契約](../evidence/v3-s2-validation-1/acceptance-contract.json)及[逐項結果](../evidence/v3-s2-validation-1/acceptance.md)。XiliuNativeValidation 對 caller 提供的當前 CST、schema／catalog 投影及 policy 產生完整 revision 綁定的報告，支援固定 schema 的 4,790 個 context nodes／全部實際 keywords、精確十進位數值、codepoint identity、分支、引用、來源缺口及分層診斷；本包未修改 root Package 或接入產品 GUI。

固定 [manifest](../evidence/v3-s2-validation-1/manifest.json) SHA-256 為 e8f2816e9f675ae843e7f8d693679587adee981526a1496804775b1f0291a6e7；[verification](../evidence/v3-s2-validation-1/verification.json) 為 8603b6f23d16bf41df9cb7e06e68aed8f134736b8ab5612ae1a2d8242ed7fcbf；[封存讀回](../evidence/v3-s2-validation-1/seal-readback.json) 為 61d7cd47c97447aec2cfbc9b305b8446a3d59e1714cb5f079066fc93954ea49c。T0 獨立讀回 142 個 regular artifacts／12,720,656 bytes，實際檔案集合與 manifest 一致；184 個固定／受保護來源／2,231,804 bytes、35 組最終來源與複本皆相符。各批 source pins、build／run logs、results 及保存 binary 的連結已核對；原 protected baseline 未改寫，T0／B 的 root 文件及 Package 並行差異分開記錄。

最終 worker 批次 20261003T070219886219Z 為 build0／check0、5／5，binary SHA-256 8ad860c72beab0295bd60318db077277744c54887da340f227b3131ae9cd48b6。30 個不同 checks 各有通過證據；首次完整批次 23／25、三次 build 失敗及各次受影響回歸保留，沒有聲稱最後 binary 一次跑完 30／30。過往 source set 與 binary identity 有 pins／logs，但未保存全部歷次 source／binary 本體，固定複本與 binary 對應最後版本。T0 另使用同一 final binary 定向執行 V05 精確定位、V04 真實 map 缺口及 array／object edge 三項，3／3、exit0；直接讀回 branch 的 nil scalar pointer／node／span 與五種 map key 的診斷，不以 Worker 自述代替結果。[T0 抽查](../../.backups/v3-validation1-t0-acceptance-20261003T072210-5466b366/targeted-checks.json)、[讀回](../../.backups/v3-validation1-t0-acceptance-20261003T072210-5466b366/targeted-readback.json)及[固定包核對](../../.backups/v3-validation1-t0-acceptance-20261003T072210-5466b366/artifact-audit.json)保存在 T0 自有備份範圍，沒有改寫 A 的封存內容。

本包修復了兩個 T0 覆核缺陷：branch 的無法表示路徑不再與根節點空字串混用，並保留 exact identity／node／span／occurrence；catalog 的 array「*」與 map「{key}」按真實 CST edge 分別匹配。33 個 map patterns 的原分類完整保留，一般、數字、escaped、lone surrogate 與分解 Unicode key 的實際 source.schemaGap 均有證據。數學 integer／精確數值通過仍不代表 Go 核心接受每一種等值 wire token；schema conforms 也不取代真實 core check。

### F07 接線已解鎖

T0 已透過原「v3 原生文件契約 T1-B」（01a0fb0e-8e49-7f62-8dd0-1c084a0bf4fc／local）明確交接 [B-integration.md](../evidence/v3-s2-validation-1/B-integration.md)，續接工具已接受。B 沿用 S2-FORMS-1 的 F01–F08、Sol／max、child0 及原所有權，在自己的 Package／UI／Preview／Forms scripts、tests、build、evidence 接入已接受模組；新增依賴 pins 並保留原 Forms baseline。A 的模組、checks、scripts、evidence 與 build 從此為固定依賴，不由 B 修改或重設 pins；測試輸入所在的 build 路徑不能硬寫成產品來源。需要變更 A 介面時先回到 T0 協調原 A，避免兩個 writer。

GUI 接線須遵守完整 revision／source／context／policy 的 isCurrent；raw-invalid、取消、資源不足及晚到結果不能冒充當前成功。report.state 只表示 schema evaluator／document ambiguity，conforms 仍可帶 referenceLookup／coreSourceConstraint error；畫面須保留各 evidenceKind 與 severity，不能合併成「原生配置全面通過」。coreChecked／canApply 固定 false。branch 的 nil scalar pointer 與真正 root 分開，優先用 exact identity、node、span、occurrence；required 顯示 parent＋missingProperty，oneOf／anyOf 提供可展開的分支定位。這些狀態、定位及過期結果仍須由 B 在真正 NSWindow 上驗證，本次只放行依賴，未先算 GUI 接線通過。

原 A 的實作回合 01a0ffc0-c909-79d3-9d62-17ab8f1f27df 及封存確認回合 01a100a4-f51c-73f2-b112-3333683ac11e 均已 completed／idle，沒有未交付的執行中工作；原 handle 保留待後續 ready 包。B 仍在原 S2-FORMS-1 回合完成全量型別表單與原生操作證據。現階段可續作的介面整合由 B 單一寫入；依主方案 S2→S3→S4 順序，不為填滿併發提前改做核心或系統整合。既有 child／open-slot 預留未因 idle 自行視為釋放，沒有新建任務或調整模型／全域設定。

全 17,957 IDs／9,506 fields／3,924 branches／4,790 schema nodes、三條 recursive edges、72 active／3 removed registry 項及七筆 source partial 保留。S2-FORMS-1 尚未驗收；R01–R13 均保持先前未通過／未驗證狀態，完整 v3 Goal 仍 active。本次沒有 core／GUI／helper／系統代理／DNS／route／TUN、簽署或日常版執行證據。非 Git 目錄沿用可核對備份，未初始化 Git。


## 2026-10-03 — S2-FORM-EXPECTATIONS-1 逐類型驗收資料續派

S2-FORMS-1 的產品表單及原生視窗仍由原 T1-B 單一實作與驗證。已接受的 Catalog 與 Validation 資料足以獨立建立各類型的預期輸入、適用欄位及引用位置，因此續派原「v3 核心能力基線 T1-A」（01a0fb0d-f41b-7242-bf34-6298353c76db／local）完成 S2-FORM-EXPECTATIONS-1，供 F02／F03／F04／F08 交叉核對。本包是 S2 驗收資料工作，不提前進入 S3／S4，也不取代 B 的 GUI 操作或逐 ID 證據。

A 的固定前置為 [CATALOG-2 manifest](../evidence/v3-s2-catalog-2/manifest.json)（f13a461c15972ed0043ec541439e9dfe81637589cb90748d768c8321fe23b23d）、[VALIDATION-1 manifest](../evidence/v3-s2-validation-1/manifest.json)（e8f2816e9f675ae843e7f8d693679587adee981526a1496804775b1f0291a6e7）、兩包引用的 v1.14.2 schema／固定核心來源及既有完整目錄；使用已接受 reader 的新版來源資料，保留原有 source gap、OS／build／App／runtime 分類。B 正在變動的表單或測試結果不作為預期值來源。

| 條件 | 必要交付與核對 |
|---|---|
| E01 全部類型 | 逐一列出 72 active factories 的固定 ID、category、type、native root 及分類；三個 removed stubs 另列原原因，完整分母不變。proxy、內建出站、selector／urltest、endpoint、inbound、service、DNS server、certificate provider 依實際類別區分。 |
| E02 基本參數 | 每個 active type 提供從空白／空清單新增的具體欄位輸入步驟、固定 field／branch IDs、實際位置、精確 native token 與保存後預期結構；每個 required／discriminator／constraint 的判斷有 schema／固定 source 錨點。不能一律套 server／port，不能用 type-only 草稿當完整樣本；事實、測試選值與未知分開。 |
| E03 適用進階參數 | 逐類型完整列出 TLS／transport／multiplex／Dial 及協定進階群組的適用欄位 ID 集合與條件，並為各適用群組提供可交叉核對的操作樣本。oneOf／anyOf／allOf、ref siblings、map／array／recursive 掛接位置保持原 context；來源缺口不能轉成空集合或不適用。樣本通過不代表群組全欄位 GUI 通過。 |
| E04 引用與重開 | 按固定目錄列明可被引用的 namespace、合法引用欄位／instance 及目標建立前提，區分可建立引用、無此引用契約與未確認；不得替服務等類型虛構 tag 引用。預期保存／新 process 重開值以精確 token 與關聯核對，另提供跨類型引用或依賴需要先建立的非秘密資料。 |
| E05 非秘密與證據界線 | 所有輸入為新建非秘密 fixture，網域／位址使用明示測試值，不啟動網路。需要 private key／憑證／憑證材料／帳密時只提供明示非金鑰占位文字及未滿足的已知核心約束，不生成、讀取、複製或驗證任何實際私鑰，不將占位值宣稱為核心合法值。schema 結果、core-source 約束及 runtime 未驗證分開。 |
| E06 可覆核保存 | 以可重現腳本產出版本化 expectations.json、coverage.md 及 manifest，保存固定輸入 pins、來源錨點、count／唯一 ID／完整 ID 集合／required／引用一致性檢查及首次失敗。產出的 JSON 只供預期值比較；B 的實際建立、填值、保存與重開仍須由原生控制項完成，不以預填 JSON 冒充 GUI。 |

A 可寫範圍僅新 `scripts/native-form-expectations/`、`docs/evidence/v3-s2-form-expectations-1/`、`.build/v3-s2-form-expectations-1/`；必要的純本地檢查使用這些範圍內的隔離輸出與 cache。不得修改既有 Catalog／Validation／NativeDocument 的來源、測試、證據或 build，不寫 B 的 UI／Preview／Forms／Package／decisions，不啟動原生 GUI host、核心、helper、bootstrap、系統代理／DNS／route／TUN，不改 DB schema、公開 API、模型／全域設定，不刪除既有檔案。主方案、AGENTS 與 T0 README／acceptance 唯讀。固定資料或 API 若有真缺陷，先回報 T0 協調，不能在此包改寫已接受依賴。

B 保留 S2-FORMS-1 全部 F01–F08 責任與原寫入範圍；A 的樣本不是 B 繼續獨立工作的新增 gate。A 完成交付後由 T0 核對固定資料，再交 B 整合到自己的全類型原生流程並保留 source／binary／action／result／reopen 證據。相同 factory／field IDs 作對接鍵，B 的產物不由 A 寫入，兩包不用同一 build／cache／output。

沿用使用者已授權的兩個獨立 Desktop T1 持續派工；本次續接原 A，省略 model／thinking 以保留此前核對的 Sol／max，兩包 child 額度均為 0。T0、A、B 與兩個舊 child／open-slot 預留合計上限五個，不因 idle 視為釋放，也不另建任務。原 A 於派工前的 App 狀態為 idle、最後回合 completed；本段先固定契約，啟動狀態依後續 App 回條補記。R01–R13 原狀態、S0–S7 必要條件及完整 v3 Goal 不變。

App 啟動回條已確認：原 A 的新回合 `01a1010f-a678-7a80-a4cc-de44a97e004b` 自 2026-10-03 09:19:25 UTC 起為 active／inProgress，cursor 39；B 原 Forms 回合仍 active／inProgress，cursor 87。本次 send_message_to_thread 已接受原 handle 續接且未傳模型覆寫；wait_threads 回條未提供本回合 model／effort 欄位，因此只記錄沿用既有設定及啟動觀察，不以此回條宣稱新一輪模型實測。[派工觀察](../../.backups/v3-form-expectations1-dispatch-20261003T091758-3e61f3f6/dispatch-observed.json)與[文件讀回](../../.backups/v3-form-expectations1-dispatch-20261003T091758-3e61f3f6/launch-readback.json)隨本次備份保存。


## 2026-10-03 — S2-FORM-EXPECTATIONS-1 接受與全類型表單對接

T0 已接受原 T1-A 的 [S2-FORM-EXPECTATIONS-1](../evidence/v3-s2-form-expectations-1/README.md)，限固定 [E01–E06](../evidence/v3-s2-form-expectations-1/acceptance-contract.md) 的驗收資料與操作預期。72 active factories 分為 19 inbounds、20 outbounds、5 endpoints、15 DNS servers、10 services、3 certificate providers，另保留三個 removed stubs；本包不代表 72 種代理節點，也不接受產品 GUI 或核心執行能力。

| 條件 | T0 接受結果與直接證據 |
|---|---|
| E01 全部類型 | 通過：72 active／3 removed 的固定 ID、registry/category/type/root、角色與平台分類核對一致；9,506 fields／17,957 contexts 未縮減。見[完整矩陣](../evidence/v3-s2-form-expectations-1/coverage.md)。 |
| E02 基本參數 | 通過：72 個逐型基本樣本，從空白、前置依賴與 factory 選型開始，以固定 field／branch／template IDs 和 primitive token 組成保存預期；required、精確值與來源保留。T0 另以父容器必須先存在的獨立重播核對全 304 個樣本，304／304，3,437 次 ID／實際位置檢查通過。 |
| E03 適用進階參數 | 通過：完整群組 ID 集合及其條件保留，165 個群組樣本包含 TLS 36、transport 7、multiplex 8、Dial 50、協定進階 64。558 個 schema gap 與七筆 partial source effect 留在原分母；未把樣本通過當成群組全欄位 GUI 通過。 |
| E04 引用與重開預期 | 通過：559 個引用 occurrence、63 個具體 producer／consumer 操作及其型別前提、精確 tag 與合法位置一致；其餘九個服務沒有捏造通用 tag 契約。新 process 重開的 native tokens／順序／presence／關聯列為 B 的待驗預期。 |
| E05 非秘密與證據界線 | 通過：[材料契約](../evidence/v3-s2-form-expectations-1/materials-contract.json) 的六個公開 source predicates 已核對固定來源與行號；所有案例使用自建占位值。schema、已知材料約束與 constructor／provider／authentication／path／runtime 未驗證分開，沒有操作實際私鑰或啟動核心、網路。 |
| E06 可覆核保存 | 通過：最終 manifest／讀回、來源 pins、9 個逐位元組相同的重現輸出、一致性反例及首次失敗均保留；T0 獨立核對實際 artifact 集合與內容。 |

最終 [manifest](../evidence/v3-s2-form-expectations-1/manifest.json) 為 133,083 bytes，SHA-256 `75f56ff00ce78f1b4101ff3de821829721901972e3f06119a4231ab6a5323662`；[封存讀回](../evidence/v3-s2-form-expectations-1/manifest-readback.json) 為 `0302aedf2b8443bef6637d28d1c0c95230220e717e4087896d25f093369c3258`。[expectations.json](../evidence/v3-s2-form-expectations-1/expectations.json) 為 71,788,763 bytes，SHA-256 `d5f80cb648e0abcf4a5e947be3217da1f4a5ec142c225a2ac59ef2d270d52ff2`，與 T0 先前獨立重播和來源比對的輸入相同。資料含 72 基本、165 群組、63 引用、4 個大小寫錯誤反例，共 304 個樣本。

T0 逐筆核對 fixture SHA 與 [validator 結果鏈](../evidence/v3-s2-form-expectations-1/validator-summary.json)，並比對 2,756 個 raw leaf token 的實際 byte ranges。首輪 202／237（35 fail）、第二輪 102／102、第三輪 15／15；目前資料累積沿用首輪 200、第二輪 89、第三輪 15 個相同輸入的結果，共 300 conforms 與 4 個預期 doesNotConform。沒有宣稱單次執行 304／304 conform。35 個首次失敗、修復前輸入／expectations gzip 及原診斷保留；coreChecked／canApply 仍為 false。

最終 496 個 regular artifacts／90,016,402 bytes 的實際集合與 manifest 完全一致；622 個固定輸入／492,283,752 bytes、27 組來源副本（16 NativeDocument、10 Validation、1 本包 probe）、14 組重現腳本副本及保存 probe binary 均相符。387 JSON、4 Markdown、22 個本地連結、74 組程式碼區塊與 72 個基本結果範例已讀回。T0 另直接比對 accepted CatalogV2 的全量身分、559 個引用、1,142 個 source field definitions、995 個 source evidence definitions，以及欄位平台／敏感性／來源分類。所有檢查只讀既有來源，在記憶體或 T0 自有驗收範圍完成。

[首次封存失敗](../evidence/v3-s2-form-expectations-1/seal-history.json)是檢查器以 E1–E6 搜尋文件的 E01–E06；原 manifest `cb9ff487…`、原 checker／sealer snapshots 及失敗輸出保留。修正只涉及 checker、失敗 manifest 的可核對修訂流程及相應 reproduction receipt；最終讀回通過，原 expectations、validator 輸入和結果不變。沒有為此重跑 validator 或 GUI。[T0 定向觀察](../../.backups/v3-form-expectations1-t0-acceptance-20261003T104846-d51dded0/targeted-audits.json)記錄修訂前已通過的資料核對；[最終封包核對](../../.backups/v3-form-expectations1-t0-acceptance-20261003T104846-d51dded0/final-seal-audit.json)對應本次接受版本。

原 A 本包從此作為固定依賴；後續變更由 T0 協調原所有者，不由 B 改寫或重設 pins。原 B 沿 [bridge.md](../evidence/v3-s2-form-expectations-1/bridge.md) 接入 F02／F03／F04／F08，以相同 factory／field IDs 由實際原生控制項建立依賴、選型、逐欄輸入、保存，再由新 process 重開核對。expected JSON 僅供結果比較；B 的 action／result／source／binary／host／reopen 證據仍須獨立保存。此資料依賴不改變 F01–F08 的完整逐 ID 與 GUI 驗收責任。

S2-FORMS-1 尚未整體通過；R01–R13 與 S0–S7 原狀態不變，完整 v3 Goal 保持 active。核心 check／通訊、helper／系統代理／DNS／route／TUN、簽署及日常版可用性仍須相應後續證據。沿用原兩個 Desktop T1、既有模型與 child0；A 此包已 completed，沒有為填滿容量提前開啟 S3／S4。非 Git 目錄保留可核對備份，未初始化 Git。


## 2026-10-04 — S2 資源位置來源覆核續派

S2-FORMS-1 的原生表單、資源控制項、組合／遞迴及 GUI 驗證仍由原「v3 原生文件契約 T1-B」單一負責。路徑分類同時需要固定核心來源的獨立覆核，因此續用原「v3 核心能力基線 T1-A」（01a0fb0d-f41b-7242-bf34-6298353c76db／local）完成 S2-RESOURCE-REVIEW-1。此包支援既有 F02，與 B 的版面及原生操作不共用寫入範圍；不增加 GUI 的前置 gate，不提前進入 S3／S4。

受審輸入為 T0 保存的 [29 條資源規則](../../.backups/v3-resource-review1-dispatch-20261004T023631-65074d5a/resource-policy.input.json)（28,683 bytes／`70b20b89be852b460cbcc931659f83e8bad50f9121a63a9c511847f6114ef6fa`）及 [bridge 快照](../../.backups/v3-resource-review1-dispatch-20261004T023631-65074d5a/catalog_bridge.input.py)（10,651 bytes／`4ca99c810e2417bc2adc911d2b92034bb629dd5351143cd27004ec0a1432facc`）。B 的後續變動另作差異，不悄悄更換受審版本。事實來源是固定 v1.14.2 的 option／constructor／consumer 實作及已接受 Catalog-2；[FORM-EXPECTATIONS-1](../evidence/v3-s2-form-expectations-1/README.md) 的 `d5f80cb6…` 固定欄位／context 身分可作交叉索引，B 的分類結果不能自證其語意。

| 覆核項 | 必要交付 |
|---|---|
| RR01 規則作用範圍 | 對全部 29 rule IDs 列出實際覆蓋的固定 occurrence IDs、factory/type/branch/shape 及 array/map item 繼承位置；檢查 selector 過寬、漏列、同名非路徑物件／布林及未知類型的處理。完整欄位分母保持不變。 |
| RR02 固定來源語意 | 按公開非測試實作確認 file、directory、requestPath、processMatch、socketPath、namespaceLocation 等用途，區分來源事實與 GUI 建議。每項有固定 commit、檔案、SHA、行號及可覆核理由；證據不足明列未知，不憑名稱猜測。 |
| RR03 未知與差異 | 逐 ID 檢查先前 12 個 endpoint 位置（static_key_path、tls/certificate_path、tls/client_certificate_path、tls/client_key_path、tls/control_wrap/key_path、tls/crl_path、tls/key_path）在受審快照的實際狀態，來源已支持者提出具體修正，仍未知者保留原因。已被 B 修正的項目核對現況，不重報為未修復缺陷；其餘 29 條規則的問題同樣列明。 |
| RR04 可對接證據 | 交付 review.json 與 README.md，含受審 pins、全 rule/occurrence ID 集合、來源錨點、必要差異與未知；保存簡短一致性／來源讀回結果。接受前不由 A 改產品，T0 定向覆核後交 B 在既有範圍整合，並驗證受影響控制器與原生操作。 |

A 僅可新寫 `docs/evidence/v3-s2-resource-review-1/`（含本包必要的非秘密輸入副本、覆核輔助程式與結果）；其他位置一律唯讀。原 A 已接受的 Catalog／Validation／Form Expectations 及 B 的全部來源、tests、Package、decisions、build／evidence 不變。必要的 Python 比對以 `-B` 禁止旁生 cache；不開啟或修改實際路徑資源、私鑰／憑證或真實帳密，不讀含金鑰的測試材料，不啟動 GUI、核心、helper、網路或系統接管，不改 DB schema／公開 API／全域設定，不刪除既有檔案。

沿用使用者已授權的兩個 Desktop T1 及既有 Sol／max 設定，兩包 child0；T0 與兩個舊 child／open-slot 預留仍計入總上限五個。原 A 最近回合已 completed，本次觀察為 notLoaded，續接同一 handle，不另建任務；啟動結果依 App 回條記錄。R01–R13、F01–F08 與 S0–S7 的原必要條件與狀態不變。


## 2026-10-04 — S2-RESOURCE-REVIEW-1 接受與資源控制項修正交接

T0 已接受原 T1-A 的 [S2-RESOURCE-REVIEW-1](../evidence/v3-s2-resource-review-1/README.md)，限既定 RR01–RR04 的固定來源／分類覆核，並已續接原「v3 原生文件契約 T1-B」（01a0fb0e-8e49-7f62-8dd0-1c084a0bf4fc／local）整合到現有 S2-FORMS-1／F02。原 A 覆核回合已 completed，產品修正與原生操作仍由 B 單一寫入；沒有新增 GUI 前置 gate 或提前開啟 S3／S4。

| 覆核項 | 接受結果與界線 |
|---|---|
| RR01 規則作用範圍 | 通過：全部 29 條規則、17,957 occurrence IDs、9,506 field IDs、75 factory IDs 與固定 Catalog 一致；受審分類命中 585 contexts／510 fields。完整 branch／shape／factory／array／map／ref 身分保留，不以分類數代替全部欄位 GUI 分母。 |
| RR02 固定來源語意 | 通過：72 份公開非測試 Go 檔、152 個 commit／SHA／line／excerpt 錨點及 68 個宣告已讀回。5 組規則、25 contexts 的下游／平台／adapter 缺口明列未知；已確認來源事實、推論與 GUI 建議分開，不宣稱 constructor 或核心執行。 |
| RR03 未知與差異 | 通過：先前 12 個 OpenVPN fields 已在受審快照分類為 file，逐欄位 adapter 缺口仍保留。確認 dashboard 的 2 個非路徑 branches、1 個依形狀處理的 union，以及 3 個漏列原生欄位／6 contexts；Tor 的既有 directory 角色正確。unknown fallback 為 0 不代表資源覆蓋完整。 |
| RR04 可對接證據 | 通過：review／manifest／readback、全 ID 集合、來源錨點、9 組檢查、並行 B 差異及首次輔助程式失敗已保存。T0 定向覆核後交原 B 實作；本包沒有操作 GUI、核心或實際路徑資源。 |

固定 [review.json](../evidence/v3-s2-resource-review-1/review.json) 為 3,737,280 bytes、SHA-256 `6fccaa9dbff781ac3bc363e47a69245d061f1a909f97318529221f51776d8d53`；[manifest](../evidence/v3-s2-resource-review-1/manifest.json) 為 `52f3b0b97ac0e48b01bef32c6031e33083fff92cad18762725e53fae40ebb876`；[readback](../evidence/v3-s2-resource-review-1/readback.json) 為 `f98c26ec8ad90f29afd2ac028bd8eb93d745167fa790347b0bb468f965baee05`。受審 policy `70b20b89…` 與 bridge `4ca99c81…` 保持原快照；B 的後續變更另記差異，不能覆寫或重設這個來源版本。

T0 獨立核對 24 個成品／42,814,734 bytes、45 個固定 metadata pins、全量 ID 集合及 740 筆命中／反例／缺漏的 context、factory、branch、constraints 與原目錄。另核對 68 個 source declarations、72 份實際固定來源和 152 個精確錨點，直接閱讀 dashboard、log writer/file、Hysteria2 file masquerade 與 Darwin DHCP lease-file 的關鍵轉接。兩份 Markdown 共 18 個本地連結已讀回；[T0 覆核紀錄](../../.backups/v3-resource-review1-t0-acceptance-20261004T032919-06cf2596/targeted-audit.json) 保留檢查範圍及讀回輔助程式的修正原因，沒有修改 A 的封存產物。

B 本次整合保留 dashboard 的 bool／object／string 原生形狀，只在 string 值或 object.path 提供目錄操作；`log.output` 區分空字串／stdout／stderr writer 與可新建檔案；Hysteria2 目錄同時保留 inbound=hysteria2 及 masquerade=file；`route.dhcp_lease_files` 保留 scalar／array 與四個 contexts。certificate-data-directory 需有來源 owner／type／shape 約束，保留現有 50 個 contexts 與正確 Tor 優先結果。來源缺口須在資源說明中可辨識，既有 Catalog 的七筆 partial 與全部欄位分母不變。實作和受影響 controller／原生操作仍待 B 回歸，不能以本包覆核直接標為通過。

B 的逐類型原生流程已取得六類基本樣本建立與保存證據，但新程序重開 [c73e83ab 回條](../../.build/v3-s2-forms-1/preview-runs/c73e83ab-4d4a-4f0d-a6dc-b4326dc701bb/receipt.json) 記錄明確分支選取遺失，該必要項仍未通過。原 B 正在自己的 UI 範圍修復；已接受 NativeDocument／sidecar 契約保持只讀。304 樣本、全量逐 ID 與 F01–F08 仍須完成各自原生操作及保存／新程序重開證據，不由六類樣本或來源覆核推論全部達標。

沿用原兩個 Desktop T1、既有模型及 child0，既有容量預留不因 idle 自行釋放。原 A 本包從此固定，後續變更由 T0 協調；B 保留完整 S2-FORMS-1 所有權。R01–R13 與 S0–S7 的必要條件和原狀態不變，完整 v3 Goal 保持 active。非 Git 目錄沿用可核對備份，未初始化 Git；本次沒有核心、helper、系統代理／DNS／route／TUN、簽署或日常版驗收。

## 2026-10-04 — S2 六類表單新程序重開定向驗收

歷史 `c73e83ab` 的明確分支還原失敗已由後續 [8ce38711 原生回條](../../.build/v3-s2-forms-1/preview-runs/8ce38711-e9d8-47db-bc7d-c6ab9327eccc/receipt.json) 取得修復證據：HTTP 入站、direct 出站、WireGuard endpoint、hosts DNS、resolved service 與 Tailscale certificate provider 的六個基本樣本均完成原生控制項建立、保存及新程序重開。建立 PID `37882`／NSWindow `4165` 與重開 PID `37969`／NSWindow `4399` 使用同一保留 binary，SHA-256 `0b4dca1d4e33a6c927b9e81d166c4b424556ba07f2293929766a2ac2d6a1076c`；[六筆重開結果](../../.build/v3-s2-forms-1/preview-runs/8ce38711-e9d8-47db-bc7d-c6ab9327eccc/reopen-host/reopen-results.json) 的實際來源 SHA、明確分支位置與 schema context 均還原。建立 ledger 中的 `freshProcessReopen: pending` 是先前不可變輸入，完成證據由獨立重開回條提供。

[T0 定向覆核](../../.backups/v3-resource-review1-t0-acceptance-20261004T032919-06cf2596/forms-registry-t0-observations.json) 已核對 98 份固定 source copies、保留 executable／App／Info，以及 B 的 304 個 primitive plans 與已接受 A oracle 的完整樣本 ID 集、步驟、預期結果及欄位存在性。此次原生操作只涵蓋其中六樣本／69 primitive steps；儲存內容保留物件與陣列順序、數字 lexeme、解碼後字元及 presence，新程序來源 bytes 與已保存 SHA 完全相符。18 份 layout 共 569 個當時可見控制項的水平 bounds 通過，T0 實際檢視其中六張建立／重開 PNG；影像來自可見 NSWindow 的 view bitmap，不能當成實際桌面全螢幕或全部 UI 狀態證據。

新加入的 UI 分支 journal 另有[恢復缺口](../../.backups/v3-resource-review1-t0-acceptance-20261004T032919-06cf2596/forms-selection-recovery-review.json)：固定版本的 `records` 拒絕尾端半筆 JSONL，而 `append` 先解析同一完整舊檔，因此重新確認分支仍不能解除後續保存失敗。這是定向程式路徑覆核，尚非中斷情境的原生重現；已交原 B 用自建隔離 fixture 重現，保留失敗原件並補明確恢復流程及 fresh-process 回歸。原生文件與 UI 分支保存分開；本次六個成功重開不能證明失敗恢復已完成。

以上只接受固定版本的六樣本結果。304 樣本、全部 17,957 IDs、F01–F08、資源控制項修正及新 journal 的失敗／恢復仍由原 B 持續完成；R01–R13 與完整 v3 驗收狀態不提升。原 A 已完成固定來源覆核並停止本包寫入；完整 Goal 保持 active。

## 2026-10-04 — S2 資源分類整合與分支紀錄恢復驗收

來源覆核的修正已取得 [89af7746 controller 回歸](../../.build/v3-s2-forms-1/runs/89af7746-1ad2-41b2-9058-35c2e7ca6a2a/receipt.json) 27／27 通過證據；[T0 定向覆核](../../.backups/v3-resource-review1-t0-acceptance-20261004T032919-06cf2596/forms-resource-controller-t0-observations.json) 已核對 110 份固定來源、binary、完整資源 ID 集與來源限制。32 條規則對應 589 contexts：排除 dashboard 的 bool／object 分支、補齊 log.output、Hysteria2 file masquerade 與 DHCP lease files 的六個 contexts，保留 50 個 certificate owner contexts、Tor 優先結果及 25 個來源未知／推論 contexts。log 的空值、stdout／stderr 不誤作檔案；此接受限 controller／分類整合，受影響原生資源操作仍待回歸。歷史 allowlist 與測試編譯失敗保留。

前節的 journal 尾端半筆紀錄缺陷已由 [989c2d58 原生回條](../../.build/v3-s2-forms-1/preview-runs/989c2d58-ec67-47a2-85aa-a8301ee9a196/receipt.json) 取得修復證據。自建隔離工作區中，使用者可透過明確恢復按鈕建立新紀錄版本；原損壞檔、第一個恢復版本與舊 selector 保留，原生配置 bytes 及 commit 不變。兩次原生恢復操作後，以 PID `40214`／NSWindow `4754` → PID `40232`／NSWindow `4763` 的新程序分別驗證未恢復與已恢復狀態：前者保留警示，後者還原兩個分支位置及 `udp_timeout: "5s"`。同一保留 binary／App 的 SHA-256 為 `90dab1e6092118914941a5a45c318a1f3fa948988bc7973cfa29fd111e807230`。

[原生恢復定向覆核](../../.backups/v3-resource-review1-t0-acceptance-20261004T032919-06cf2596/forms-journal-recovery-native-t0-observations.json) 已核對 120 份 native build sources、112 份 controller sources、兩個 host 與保存／重開結果。兩個 build 的 36 份正式產品來源一致，對應 [37aacdd7 完整 controller 回歸](../../.build/v3-s2-forms-1/runs/37aacdd7-5abd-44c1-9419-2c18bfcf3cd1/receipt.json) 28／28 通過。五份 layout 的 184 個當時可見控制項水平 bounds 通過，T0 實際檢視警示、恢復保存及兩種新程序狀態的四張 PNG；這些是原生 NSWindow view bitmap，不能代替實際桌面全螢幕證據。首次 `ef4190db` 的 owned-workspace guard 失敗保留；本接受只結束已指明的恢復缺陷，不擴大為全部 F04 通過。

原生引用畫面曾暴露 inbound `detour` 被標為出站的問題，controller 已修正命名空間文案及 resolved service 型別過濾；新原生引用操作仍由原 B 驗證。304 樣本、全部 17,957 IDs、F01–F08 與後續 S3–S7 照既定範圍繼續，R01–R13 不提升狀態。原 A 的來源成品保持固定，原 B 持續單一寫入 GUI；完整 v3 Goal 保持 active。未操作核心、helper、系統代理／DNS／route／TUN 或簽署。

## 2026-10-04 — S2 引用繫結覆核續派

[bd314792 九樣本回條](../../.build/v3-s2-forms-1/preview-runs/bd314792-b7e0-434b-b4fe-1001c0b5e87c/receipt.json) 記錄建立／保存及新程序重開完成；T0 檢視步驟與畫面後發現，`/outbounds/0/domain_resolver`（`sb142-f10e559eedda504d2b923ddf`）與 `/inbounds/0/tls/certificate_provider`（`sb142-cbf989028b9439b5390d5fcf`）只經過 `typed-set`，沒有引用搜尋／選單操作。後者實際 PNG 也未呈現引用控制項。既有 inbound `detour` 的新畫面已正確顯示「轉交其他入站」；九筆保存／重開結果仍須依其限定範圍覆核，不能推論所有引用位置均通過。兩個漏項已送回原 B，在既有 S2-FORMS-1 範圍修正型別／分支繫結及 driver 的引用期待檢查。

S2-REFERENCE-REVIEW-1 續用原「v3 核心能力基線 T1-A」（01a0fb0d-f41b-7242-bf34-6298353c76db／local），要求沿用已核對 Sol／max、child0；T0 與原兩個 T1 及既有容量預留維持總上限五。這是已接受 Catalog 到 GUI 的引用繫結覆核，與原 B 的控制項實作及原生操作並行；不是重做已接受來源成品，也不是新增 GUI gate 或提前 S3。工具未提供當輪模型／推理實際值，保持未驗證。

| 條件 | S2-REFERENCE-REVIEW-1 交付與驗收 |
|---|---|
| NR01 完整引用映射 | 讀回 accepted Catalog 的完整引用位置及實際分母，以固定 occurrence／field／branch／parent／factory／shape 身分列出 GUI 對接關係及完整 ID 集。string、union、array／map item、ref 的適用位置分開；不能靠名稱後綴猜測，也不能把同一位置 object 分支誤作字串引用。 |
| NR02 固定受審版本與差異 | 受審範圍為保留 build `55972006-0d77-4c33-992e-0fb79ce85c2d` 的 source copies；回條 SHA `e4937449233e20fbc15a6fecb6ac5803e2eaa81815c2f9cea8a400d8357e11bd` 已核對實檔。逐位置區分已對接、遺漏、形狀不適用與來源未知，保留 namespace／型別條件；B 後續修正另列差異，不將活躍 source 混成原審版本。 |
| NR03 有界交付與獨立檢查 | 唯一可寫 `docs/evidence/v3-s2-reference-review-1/`，交付 `review.json`、`README.md`、`readback.json` 及必要同目錄只讀覆核程式；保留輸入 pins、完整集合、具體問題、未知與簡明一致性讀回。既有 A／B source、tests、scripts、build、evidence、主方案與 T0 文件均只讀；不操作 GUI／核心／網路／私鑰／DB schema／公開 API，不建立額外 task 或 child。 |

T0 接受來源／繫結覆核後，由原 B 單一寫入產品並完成受影響原生回歸。B 不等待本包才修復已明確的兩個漏項，其餘 F01–F08／304 樣本／17,957 IDs 同步推進。原 A 的既有 accepted 成品維持固定；完整 v3 Goal 及 R01–R13 驗收狀態不變。README 寫前備份與差異沿用此輪專用備份目錄，派工實際啟動以 App 回條核對。

## 2026-10-04 — S2 九樣本保存／重開與引用、遮罩缺口

[T0 九樣本定向覆核](../../.backups/v3-reference-review1-dispatch-20261004T044110-c0513830/forms-nine-sample-t0-observations.json) 接受 `bd314792` 的建立／保存／新程序內容及分支還原：155 個 primitive steps 與已接受 A 衍生計畫一致，八個 unknown-member 草稿操作保持無固定 field／template ID；五個樣本符合 schema，四個刻意的小寫 user 反例仍為 `doesNotConform`。建立 PID `40327`／NSWindow `4801` 與重開 PID `40582`／NSWindow `4860` 使用同一保留 binary `90dab1e6…`，九份來源 SHA、native commit、journal 分支及新程序結果一致。此處不把 schema 結果升格為核心可套用。

已核對新 wrapper binary／Info、十份關鍵固定 source、27 份 layout 的 879 個當時可見控制項水平 bounds，並實際檢視六張原生 NSWindow bitmap。六次預期引用操作中，inbound、outbound、resolved service 的四次經過實際選單；DNS `domain_resolver` 與 `tls.certificate_provider` 的兩次只有文字輸入，引用選擇必要項未通過。兩處已交原 B 修正，原 A 正並行執行 NR01–NR03，不能以九筆保存／重開通過覆蓋引用缺口。

同一批次另確認 `/inbounds/0/tls/key/0`（`sb142-9a29b904fc928bcb62f43a55`）在新程序的陣列選單摘要和輸入框中預設顯示非秘密占位文字，未經明確 reveal。這是 F05 敏感占位值遮罩失敗，原 PNG 保留；已要求原 B 修復已知敏感父欄位／分支對 leaf 與元素摘要的保護，並驗證原生預設遮罩、明確顯示及重開狀態。測試只使用明示非金鑰文字，不涉及實際私鑰或憑證資源。完整 F01–F08、304 樣本與全 ID 驗收仍待完成，R01–R13 不提升狀態。

## 2026-10-04 — S2 引用繫結完整映射接受與整合交接

S2-REFERENCE-REVIEW-1 的 NR01–NR03 已完成並由 T0 接受為產品整合依據，見[引用覆核說明](../evidence/v3-s2-reference-review-1/README.md)、[完整映射](../evidence/v3-s2-reference-review-1/review.json)及[讀回紀錄](../evidence/v3-s2-reference-review-1/readback.json)。受審對象仍是固定 `55972006` build；`review.json` 為 8,128,335 bytes、SHA-256 `6c2a072422fc728a1b32244184b23fb0e43d02a0871a0015b87b7f52a0d524ed`，readback 為 `571a76c0a7b595e93b98b97838ac8c8fa3f6338ee446d1bab2795a8b823f638d`。A 成品中「待 T0 接受」是交付時的固定狀態；正式接受以本節及 T0 回條記錄，不回寫封存產物。

| 條件 | T0 接受範圍 |
|---|---|
| NR01 完整引用映射 | 通過：保留全部 17,957 contexts、9,506 fields、75 factories（72 active＋3 removed）、304 samples、63 reference recipes 與 559 個直接引用 IDs。沿同一原生值的 parent／ref／branch／array／map 關係取得 871 個引用 contexts，加上 21 個已接受具體型別 fields，共 892 個可繫結位置；相關集合完整保留 1,284 個 IDs。 |
| NR02 固定來源與缺口 | 通過：固定版本 560 個靜態對接、332 個缺少繫結、392 個形狀不適用。缺口涉及 176 fields：156 個 union fields、其 156 個 ref contexts，及 20 個 typed fields。namespace、collection、required type、branch／parent、來源、平台與 build 條件均保留；332 是舊版缺口數，不是 B 修復後的剩餘數。 |
| NR03 可覆核交接 | 通過：44 個固定輸入與 8 個成品 pins、11 個精確來源錨點、全 ID 集合及七組讀回檢查已核對。既有七個 source gaps 與九個 services 缺少通用引用契約的狀態保留。A 本包停止寫入，由原 B 在既有 S2-FORMS-1 整合。 |

[T0 獨立覆核](../../.backups/v3-reference-review1-dispatch-20261004T044110-c0513830/reference-review1-t0-observations.json) 直接對照 accepted Catalog／expectations 的完整集合與 metadata，重新核對五個 typed contracts 的來源 field IDs 及其所有出現位置；沒有重審已接受核心語意或操作實際材料資源。固定舊版的 union 缺口分為 DomainResolver 102、HTTPClientReference 38、CertificateProviderReference 16。560 個「靜態對接」僅說明 metadata 與固定呼叫鏈相連，不代表相同數量的原生操作通過；392 個 object／closed-map contexts 必須保留結構。

交原 B 的另 20 個明確漏項為 DNS openconnect／openvpn-client／tailscale 的 endpoint 各一欄，以及 Tailscale provider 的 17 個 standalone／inline endpoint fields。整合須在既有 outbound namespace 中限制 `/endpoints` 與指定 type；已存在的 `/services`／`resolved` policy 及 Linux 界線保留。完整 IDs、來源及位置見映射，不以鍵名套泛型規則。B 的新版 string-branch 修復與獨立 reference-recipe 期待另按其建置及原生證據接受；仍須完成剩餘整合與完整 S2 驗證，沒有新增前置 gate。

## 2026-10-04 — S2 引用選單與敏感陣列元素修復驗收

[82fafe90 原生回條](../../.build/v3-s2-forms-1/preview-runs/82fafe90-77f6-46e1-8298-ea28d1c86c2f/receipt.json) 已修復前述兩個選單漏項：DNS `domain_resolver` 與 TLS `certificate_provider` 均經過原生 `typed-reference` 選擇及 `typed-use-reference` 按鈕；同批 resolved service 也使用引用操作。Driver 依已接受 sample 的 `reference_relation` 要求控制項存在，不能再因目前 GUI kinds 為空而靜默改走文字輸入。字串引用與 object 分支保留各自操作形狀。

TLS `/inbounds/0/tls/key/0`（`sb142-9a29b904fc928bcb62f43a55`）的陣列摘要及輸入欄已繼承固定敏感父欄位的遮罩。建立與新程序各自驗證預設安全輸入、明確顯示及恢復遮罩，顯示及恢復遮罩均不改來源 SHA；新程序不延續上一程序的顯示狀態。實際值是明示非秘密、非私鑰占位文字。歷史 `bd314792` 的缺失選單與明文畫面保留，這次接受僅結束已指明缺陷。

[T0 修復定向覆核](../../.backups/v3-reference-review1-dispatch-20261004T044110-c0513830/forms-reference-mask-repair-t0-observations.json) 已核對新版 `d214cbd1` 的 120 份固定 source、`e2b739ab` 的 112 份 controller source、保留 binary／App／Info，以及七份共用 controller／renderer／policy 來源一致。Controller [29／29 檢查](../../.build/v3-s2-forms-1/runs/e2b739ab-2faf-496e-8c84-ff738d7fd9a5/fixtures/check-results.json) 通過；四個受影響案例的 71 個 primitive steps、保存內容、分支 journal 與新程序重開一致，兩個 unknown-member 操作仍無發明的固定 ID。刻意的小寫 user 反例保持 `doesNotConform`，其餘三個引用案例符合 schema。

建立 PID `41709`／NSWindow `5125` → 重開 PID `41796`／NSWindow `5386` 使用同一保留 binary，SHA-256 `622adfa7ce2c008fa77cb334c313634cc55bc462c07c9a68e39ecc00697db285`；實際來源 bytes 的 SHA 與 ledger 中的保存紀錄一致。19 份 layout 共 642 個當時可見控制項的水平 bounds 通過，T0 檢視六張引用／預設遮罩／明確顯示／新程序恢復遮罩關鍵 PNG。這些是可見 NSWindow 的 view bitmap 與 AppKit 操作紀錄，仍有其畫面範圍限制。

本次接受限上述修復與四案例，不提升全部 F01–F08、304 樣本或 17,957 IDs 的狀態。原 B 持續唯一寫入產品及操作原生 host，原 A 成品保持固定；R01–R13、後續 S3–S7 與完整 v3 目標不變。主方案、accepted Catalog／NativeDocument 契約及系統網路狀態均未因本次 T0 覆核而修改；非 Git 目錄沿用可核對備份。

## 2026-10-04 — S2 新增十八樣本與操作紀錄計數澄清

[8db42c35 原生回條](../../.build/v3-s2-forms-1/preview-runs/8db42c35-cdbd-4acb-8a55-7d3600a78b7d/receipt.json)及[T0 定向覆核](../../.backups/v3-forms-batch18-t0-acceptance-8db42c35/forms-batch18-t0-observations.json)接受另 18 個樣本的原生建立、保存與新程序重開，涵蓋 anytls、cloudflared、direct、HTTP、hysteria 的適用基本、TLS、Dial、進階與引用案例。固定 binary 沿用已接受的 `d214cbd1`／`622adfa7…`；建立 PID `42095`／window `5542` → 重開 PID `42330`／window `6713`。18 案內容、原生數值與字串、欄位存在性、分支 journal、revision 及來源 SHA 均與固定期待／保存資料相符，schema 均為 conform；四次引用確實走原生選單。91 份 layout 的 2,934 個當時可見水平 bounds 通過，T0 檢視 111 張產物中的八張關鍵 PNG，包含巢狀 object、非零陣列引用與新程序遮罩。

本批 320 筆 plan records 是 302 筆 leaf 計畫項目與 18 筆父層 prerequisite 彙總紀錄；其中 17 筆彙總為空，另一次彙總包含五個已個別記錄的子步驟。T0 依固定計畫的實際巢狀結構逐項核對，不能把 320 當成點擊數。先前六案／九案／四案修復的 69／155／71 也含 6／9／4 筆空彙總，leaf 計畫項目分別為 63／146／67；歷史證據及原文保留，此處澄清術語。leaf 中仍有延後處理的 metadata，實際 AppKit 動作數以各 host 的 nativeControl／nativeChoice／nativeInput 事件另計。

固定 304 樣本中，目前跨歷史建置接受過 33 個不同 sample IDs（6＋9＋18；四案修復與九案重疊）。此數只記錄已驗案例，不代表最終建置的 304 覆蓋已通過，也不把後述額外 20 個定向引用 cases 加入固定樣本分子。

## 2026-10-04 — S2 具體型別引用整合與二十欄位原生驗收

[30631077 控制器結果](../../.build/v3-s2-forms-1/runs/30631077-06bf-4bfa-a43f-d94bb92dd431/fixtures/check-results.json)的 34 項斷言通過；[T0 覆核](../../.backups/v3-forms-batch18-t0-acceptance-8db42c35/forms-controller34-t0-observations.json)核對 121 份固定來源與保留 binary，並將實際 892 semantic IDs／900 string-or-array pairs、392 形狀不適用 IDs、21 個具體型別 policy fields 全數對照 accepted A 映射。新增 const／enum／type 提示保留不完整草稿；多 discriminator 分支逐項產生明確預覽，全部吻合才記錄選擇。這 34 項只按其斷言接受，未涵蓋下節新發現的操作歸屬反例。

[37cb1852 原生回條](../../.build/v3-s2-forms-1/preview-runs/37cb1852-48d5-47af-b2e9-62e3eff8873a/receipt.json)及[T0 二十欄位覆核](../../.backups/v3-forms-batch18-t0-acceptance-8db42c35/forms-specific-reference20-t0-observations.json)接受全部 20 個新增指定型別欄位：DNS openconnect／openvpn／tailscale 的 endpoint 各一欄，以及 Tailscale certificate provider 的 17 個 standalone／inline 欄位。實際引用限於 `/endpoints` 的正確 type 及唯一 tag；三種 target types 各測錯誤集合、錯誤類型與重複 tag，全 20 個原生 popup 均核對兩個合法候選，逐案完成 first → second → omitted → first 的建立、修改、清除與重建。

T0 核對 `4f237317` 的 130 份固定 source、保留 binary `01ac03e082405524242c307f9c4a0acfabb536f02672582720acc1e850b78be1`、App／Info，以及與控制器相同的七份產品來源。從空白 bytes 依實際 native diff 獨立重建 295 次提交，逐次來源 SHA 均與 host 紀錄一致；20 份保存 bytes、native commit、分支 journal 及新程序恢復相符。建立 PID `43778`／window `7492` → 重開 PID `44170`／window `7563`；100 份 layout 的 3,496 個當時可見水平 bounds 通過，T0 檢視六張關鍵 PNG。這是可見 NSWindow 的原生控制與 view bitmap 證據，未替代 physical-screen／日常版驗收。

本批 ledger 的 `expectedDocument` 是已建立內容的快照，用於重開忠實度；獨立期待來自 accepted A 的 field／collection／type／branch 對應及逐次 native diff 重建，不能把同一快照稱為獨立全配置 oracle。作為引用目標的 endpoint factories 仍是未完整草稿，本批不宣告 schema／核心可執行性，也不完成全 ID／全部 F01–F08。

## 2026-10-04 — S2 分支預覽歸屬反例已重現

T0 讀取 `selectBranch`、`previewOperationInput` 與兩個原生分支按鈕的呼叫鏈，發現「新分支本身無須產生變更」時可能沿用另一操作的 pending preview，交原 B 定向重現。反例已在[91794992 控制器失敗](../../.build/v3-s2-forms-1/runs/91794992-d85f-4cbf-b9b8-ad6fa9ea86f7/fixtures/check-results.json)及[510ae4a9 原生失敗回條](../../.build/v3-s2-forms-1/preview-runs/510ae4a9-695b-46ff-a95c-32a4f0f8002a/receipt.json)重現：原稿 Snell version 5，先預覽改成 4，再選仍吻合原稿的 v5 分支，確認舊預覽後 version 為 4，卻記錄 v5 branch `sb142-1dd1b87f414fcd3072616d4c`；控制器還錯誤清除該分支的未提交輸入。

[T0 失敗覆核](../../.backups/v3-forms-batch18-t0-acceptance-8db42c35/forms-branch-ownership-failure-t0-observations.json)核對控制器與原生保留 binary／App／Info、三份相關產品來源與前述 34 項版本一致，並實看兩張失敗 PNG。原生路徑使用自建非秘密 fixture，經欄位 Return、可操作的分支按鈕及確認按鈕觸發；不是單憑模型方法推測 GUI 可達。失敗及來源保存，原 B 修復與重驗中；20 個具體引用欄位的限定通過不抵銷此 F03 失敗。

完整 S2-FORMS-1／F01–F08、304 樣本、全部 17,957 IDs 與後續 S3–S7 仍未完成，R01–R13 不提升狀態。A 的 accepted 引用包保持固定；目前剩餘整合、原生 host 與上述返工均由原 B 唯一寫入，沒有另造重疊工作包。T0 僅更新本進度與覆核紀錄，未修改主方案、accepted 契約或系統網路。

## 2026-10-04 — S2 分支預覽歸屬修復驗收

上述 F03 操作歸屬反例已修復，見[T0 修復覆核](../../.backups/v3-forms-batch18-t0-acceptance-8db42c35/forms-branch-ownership-repair-t0-observations.json)。`previewOperationInput` 與 `selectBranch` 在既有 pending preview 時拒絕接管；後者於非同步 bridge 回來後再確認操作歸屬。兩個通用分支預覽按鈕同時停用，原預覽及未提交輸入保留。原 91794992／510ae4a9 失敗結果不改寫。

[e82816c2 完整控制器 35／35](../../.build/v3-s2-forms-1/runs/e82816c2-4290-4746-945f-3f66ab7115a6/fixtures/check-results.json)已通過，涵蓋直接／包裝呼叫拒絕、輸入保留、取消、正常確認與無變更的明確分支選取。[7b864c6c 原生修復回條](../../.build/v3-s2-forms-1/preview-runs/7b864c6c-9422-4193-bea7-2ac2d86d21e8/receipt.json)確認待 version 4 預覽期間分支按鈕停用；確認後沒有誤掛 v5，再正常預覽及確認回到 5，保存後由新程序重開正確內容及唯一 branch。建立 PID `45187`／window `7644` → 重開 PID `45204`／window `7655`，同一保留 binary `cd9233f34dd2f3e5c7794233a971a97ae139730e318e3b202bab9b946a4e0962`。

T0 核對 121 份 controller、131 份 native build 固定來源、兩個保留 binary、App／Info 及七份共用產品來源；依 native diff 直接重建 5 → 4 → 5，確認最終保留原 fixture 的完整 bytes、註解及 `-0`，來源 SHA、native commit、分支 journal 與新程序一致。三張 PNG 全部直接檢視，三份 layout 的 120 個可見控制項水平 bounds 通過；取消及輸入保留依控制器證據列明，原生此次只驗按鈕、確認、保存與重開。Generic branch 的重開按明確 branch ID／version token 檢查，不誇稱所有外層 typed contexts 已選取。本項限定修復接受，原 B 繼續既有完整 S2 驗收；未提升全部 F03、F01–F08 或 R01–R13。


## 2026-10-04 — S2 逐 ID 操作計畫獨立覆核派工

B 已產生完整逐 ID 輸入計畫，下一步原生操作須能區分「輸入／草稿是否被忠實保存」與「值是否符合已知條件」。因此續用原「v3 核心能力基線 T1-A」（01a0fb0d-f41b-7242-bf34-6298353c76db／local）執行 S2-OPERATION-REVIEW-1；原「v3 原生文件契約 T1-B」繼續 F01–F08 的產品與原生驗證，不等待本覆核才工作。這是 S2 固定測試輸入與期待的交叉核對，不新增 GUI gate、不提前 S3／S4，也不重做已接受 Catalog、Validation、樣本或引用來源成品。

受審 [catalog-operations.json](../evidence/v3-s2-forms-1/catalog-operations.json) 為 42,999,237 bytes、SHA-256 `6145efa19a9d0820c966c026a85172b77617d6f2b5592b5eeb32d29c40e00d51`；生成器 [build_catalog_operations.py](../../scripts/native-forms/build_catalog_operations.py) 為 8,904 bytes、SHA-256 `65fb38aeaa8a9b97d43678f464457a4c1da08eb79cbfb74c494613df826732f9`。A 固定輸入快照，B 後續修訂另列版本，不混入活躍修改。

| 條件 | S2-OPERATION-REVIEW-1 交付與驗收 |
|---|---|
| OR01 完整身分及掛接 | 對照已接受 expectations／Catalog，逐 ID 核對 17,957 contexts、9,506 fields、3,924 branches、4,790 schema nodes 的集合、kind、parent、pattern、schema pointer、branch／ref／source 身分與 shape；保留三條 recursive edges、removed／來源及平台界線。指出具體差異，不用相同 path 合併不同 occurrence。 |
| OR02 輸入與預期狀態 | 靜態覆核 create／modify 的 const／enum／type、精確數值、已知格式、容器、引用與禁止形狀。區分符合已知條件、刻意或可能不合條件的非秘密草稿、合法值固定而無法產生不同值、須用子控制項修改的容器、需實際目標的引用，以及來源不足；只在固定來源支持時定性。列出具體 IDs、依據及 B 原生流程應觀察的結果，不把 NON_SECRET 占位資料視為核心可執行配置，也不要求所有反例變為合法。 |
| OR03 有界交付及讀回 | 唯一可寫 `docs/evidence/v3-s2-operation-review-1/`，保留固定受審副本、輸入 pins、逐 ID review、簡短 README 與可覆核 readback。可在該目錄建立只讀分析程式；不執行或修改產品、測試 driver、共用 build／GUI／網路，不操作私鑰、DB schema 或公開 API。A 既有 accepted 成品、B source／tests／scripts／evidence、主方案及 T0 文件全數只讀。 |

沿用既有兩個 Desktop T1 與已接受 Sol／max 設定，兩包 child0；T0、A、B 及兩個尚未確認釋放的舊容量預留仍以總上限五管理。A 原回合已 completed／idle，續接同一 handle，不另建任務；工具未提供當輪模型實際值，保持未驗證。若覆核發現缺口，由 T0 協調原 B 修正及驗證，沒有把靜態輸入計畫或 A 的結論當 GUI 通過。全部 F01–F08、304 樣本、全 ID 與 R01–R13 狀態仍依實際證據，完整 v3 Goal 保持 active。


## 2026-10-04 — S2 第二批十八樣本限定接受

[67e0f1e1 原生回條](../../.build/v3-s2-forms-1/preview-runs/67e0f1e1-32c7-451b-9d54-ef96c9b29919/receipt.json)及[T0 定向覆核](../../.backups/v3-forms-batch18-t0-acceptance-67e0f1e1/forms-batch18-t0-observations.json)接受新增 18 個不同 sample IDs，涵蓋 hysteria 的進階／引用、hysteria2、mixed、naive 的基本／適用 TLS／Dial／進階／引用及 redirect 基本樣本。18 案來源 token、順序、presence、保存與新程序重開一致，schema 均 conform；四個引用有實際原生搜尋／選單與確認。這是 18 個樣本，並非 18 種協定。固定 304 分母下，歷史跨版本已接受不同 sample IDs 從 33 增為 51，仍不代表最後建置的完整覆蓋。

新 build `93d47162` 的 131 份固定來源已核對；產品與 driver 與已接受 `e6aef6d9` 相同，只有測試 runner 的 NativeUIChecks fixture 目錄處理改動。保留 binary 及 App 均為 `cd9233f34dd2f3e5c7794233a971a97ae139730e318e3b202bab9b946a4e0962`；建立 PID `45580`／window `7660` → 重開 PID `45825`／window `9108`，來源 SHA、revision 1、commit 與 branch journal 一致。395 筆計畫紀錄含 18 筆空 prerequisite 彙總，實際 leaf 計畫項目為 377，不能當點擊數。296 次 native preview commit 的來源 SHA 已逐次對照；其中 30 份差異遮罩以固定非秘密 input token 還原，明示與直接未遮罩差異的證據界線。引用樣本沒有獨立 selected_branches 清單，按其實際保存／重開分支核對，不補造期待。

42 筆預設遮罩紀錄、建立及重開合計 12 組明確顯示／恢復遮罩、100 份 layout 的 3,245 個可見水平 controls 均符合此批斷言。T0 實看 124 張產物中的八張，涵蓋五種入站、第二個陣列項目的引用、巢狀 duration、TLS 陣列元素遮罩與新程序預設狀態；完整圖片覆核仍由 B 負責。這些是 hosted NSWindow view bitmap 及原生操作，未替代正式 App／physical-screen／核心或網路驗收。

前節 S2-OPERATION-REVIEW-1 已由 App 接受續接，原 A 新回合 `01a105a0-548b-7091-b821-4fa2fd8e4f1d` 觀察為 active；B 原回合持續 F01–F08。全量逐 ID 操作、304 樣本、S2 整包及後續 S3–S7 仍未完成，R01–R13 不提升。T0 只追加本進度與定向覆核，主方案、AGENTS、accepted 契約與系統網路不因本次更新改動。


## 2026-10-04 — S2 逐 ID 操作計畫覆核接受與交接

原 A 的 S2-OPERATION-REVIEW-1 已完成，T0 接受 OR01–OR03 的固定靜態交付：[說明](../evidence/v3-s2-operation-review-1/README.md)、[逐 ID 結果](../evidence/v3-s2-operation-review-1/review.json)、[九組讀回檢查](../evidence/v3-s2-operation-review-1/readback.json)及[T0 獨立覆核](../../.backups/v3-operation-review1-dispatch-20261004T063326-fac36d48/operation-review1-t0-observations.json)。36 個固定輸入與 11 個成品 pins 均實際讀回一致；T0 另比對全部 17,957 身分／父子／branch／來源、9,506 fields、3,924 branches、4,790 個原 schema 節點的 canonical hash 與反向掛接。三條遞迴邊、72 有效／三個 removed factories、558 個 source-only fields、原七項來源缺口及 304 樣本 ID 保留。review SHA-256 為 `9945deaf05552cd6082f4a07eba9c912f827d5c30f314f22fee579b1cdaeb674`，readback 為 `7d6ad574b01af857bf12f80bdbc1da9af697b23fdb29db361f434acf161760f6`。

覆核發現固定 `6145efa…` 操作計畫有 18 個 accepted string／array 欄位漏列 shape metadata，以及 16 個來源宣告的 ACMEDNS01ChallengeOptions 容器使用一般字串輸入。1,618 個 create／modify contexts 不符已知條件，分為 767 個禁止形狀、433 個不完整或歧義空容器、418 個 scalar 草稿；這些反例保留草稿／失敗分類，不要求全部改成合法值。3,162 個同值輸入由 252 個固定合法 scalar 與 2,910 個容器組成，固定值重選與真正子欄位修改須分開記錄。另有 892 個引用位置仍需要實際 target 選取、namespace／collection／必要 type／instance、保存及重開證據；五個具體引用契約／21 fields 與九個尚無 generic service 契約的限制不變。

T0 已把以上固定結果交接原 B，在既有 F01／F02 全 ID 工作內接續處理來源形狀、容器子項與引用操作。A 成品凍結；B 可在原權責內修訂活躍輸入、driver 或產品並另列新版本，不覆寫 A 快照。此為來源與輸入分類覆核接受，沒有把 metadata 相容、無效草稿保存或字串占位資料計為 GUI／完整配置／core 通過，也沒有新增等待 gate。


## 2026-10-04 — S2 非值約束、inspector 與根物件保護修復接受

B 的全 ID 原生操作準備揭露：`additionalProperties: false` 等非值約束曾被當成所屬物件的值，可能預覽覆寫 `/log`。原控制器反例 [ed4aa98c](../../.build/v3-s2-forms-1/runs/ed4aa98c-317c-4fa7-86de-a5ec2d6d5193/receipt.json)保留；typed form 與共用 catalog 入口加上非值保護後，[faf8c653 五位置原生批次](../../.build/v3-s2-forms-1/preview-runs/faf8c653-2557-4e93-badb-c9627902ea1c/receipt.json)的資料操作及重開通過，但右側 inspector 仍顯示可操作 owner 的改名／移動／移除按鈕。T0 的[修復前覆核](../../.backups/v3-forms-boundary-t0-acceptance-faf8c653/forms-boundary-partial-and-inspector-failure-t0-observations.json)與第二個控制器反例 [25b05484](../../.build/v3-s2-forms-1/runs/25b05484-1298-4371-99e2-dd6f01d34148/receipt.json)均保留，沒有把第一次局部通過當成整項完成。

最終修復讓非值約束的 typed form 及 inspector 都要求先明確開啟所屬物件再操作，保留一般父物件表單的修改能力。根設定物件加上可讀名稱，控制器與原生按鈕禁止「清除至未設定」，仍可經差異預覽及確認重設為空容器。[Forms 36／36](../../.build/v3-s2-forms-1/runs/7f3715e4-71f6-4e09-ae83-ed68d7bff28d/receipt.json)、[UI1 26／26](../../.build/v3-s2-forms-1/runs/3118ca9b-e30f-4c0b-92e7-00124dd5d46f/receipt.json)及[新建置五位置原生／新程序重開](../../.build/v3-s2-forms-1/preview-runs/254e064f-3581-4a30-9f0f-3dd1c5bbe0c8/receipt.json)通過；T0 [限定修復覆核](../../.backups/v3-forms-boundary-t0-acceptance-faf8c653/forms-boundary-repair-t0-observations.json)接受此項。

T0 核對三個 build 的 123／124／134 份固定來源及保留 binary，36 份共用產品來源一致；原生 binary 為 `b63ba7d16c8cf4cd0a88d0af06172709ede5817479296d7a661894cc108829b4`。建立 PID `48203`／window `10152`、662 筆 events → 重開 PID `48243`／window `10267`、132 筆 events。五個案例為根物件、一般 `/log`、`/log` 禁止額外鍵、DNS propertyNames、shadowtls map 邊界；全部 32 次 native diff 已從空白原文重建，操作雜湊、保存 bytes、revision 1、journal 與新程序重開一致。三種約束在保存前與重開後實際檢查四個 inspector 按鈕為 disabled；13 份 layout 的 417 個可見控制項水平 bounds 通過，T0 實看 13 張產物中的八張。

以上只接受該修復與五個 catalog 位置。非零 index／escaped map key 的 owner 保留另有控制器證據，未冒充本批 GUI 操作；未知子鍵仍是明示負例草稿，不代表 schema 或 core 合法。畫面為自建原生 NSWindow 的 hosted bitmap，沒有正式 App／physical-screen／系統接管主張。這五個 catalog 案例不增加 304 registry 樣本的歷史分子；完整最後建置的 304 樣本、17,957 contexts、F01–F08、S2 整包及 S3–S7 尚未完成，R01–R13 不提升，原 B 持續既有工作。


## 2026-10-04 — S2 修訂輸入差異覆核派工

原 B 已建立另版 [catalog-operations-v2.json](../evidence/v3-s2-forms-1/catalog-operations-v2.json)（54,847,429 bytes，SHA-256 `73ecba1e416c33272eb6d2906e55cbc4dc5be1cccea0270b8d790cbe945386c5`），並保留原 `6145efa…` 操作計畫。T0 初步比對全部既有 recipe keys，差異只涉及 34 個 `knownShapeKinds`，其中 16 個 `createInput`／`modifyInput` 由字串改為空物件；新增 review、來源形狀、容器子步驟與 referenceOperation 資料。六個 basis pins 已實際讀回一致。這是版本差異觀察，尚未接受新輸入的完整正確性或任何新 GUI 行為。

續用原「v3 核心能力基線 T1-A」執行 S2-OPERATION-REVIEW-2，唯一可寫 `docs/evidence/v3-s2-operation-review-2/`；原 B 繼續同一 F01–F08 產品與原生驗證，不新增等待 gate。固定受審檔另含 [source-shape-policy.json](../evidence/v3-s2-forms-1/source-shape-policy.json)（15,962 bytes，`a1440da9a623ff9826a156e4f17469c28959c866b3158b4fadfa74c2d8b49b23`）、[生成器](../../scripts/native-forms/build_catalog_operations_v2.py)（11,613 bytes，`4083bd3fbf906de594b740de0b82ace85995219468e8127c62c952100d38835a`）及 [readback](../evidence/v3-s2-forms-1/catalog-operations-v2-readback.json)（707 bytes，`9b8541f842eae34e166b842734355e6a189832b196643fbf7cd153d94231ec1f`）。A 保存固定受審副本後，只覆核本版差異與必要掛接，不重跑已接受 OR01–OR03、Catalog 或全量舊 Schema 分類器。

| 條件 | S2-OPERATION-REVIEW-2 交付與驗收 |
|---|---|
| OD01 身分與差異界線 | 對照已接受原操作計畫與 OR review，核對全部 17,957 IDs 及保留 keys；列出新增／修改／刪除欄位的完整 ID 集合，確認非預期 metadata、來源、平台或負例分類沒有被改寫。 |
| OD02 34 形狀與 16 容器 | 逐項對照固定來源及 accepted OR 結果，核對 18 個 string／array、16 個 source-only object、provider 與子欄位 ID／branch／parent 掛接；確認未知 required／null、核心 codec 與 provider 差異仍被保留，並列出原生操作所需觀察。 |
| OD03 892 引用與 11 目標 | 對照固定 reference policy／契約及 registry basic samples，核對每一引用的 namespace、collection、必要 type、shape、目標步驟及兩個 tag 覆寫；檢查八個 factory 與三個非 factory 目標的已知基本條件。區分已知 schema 相容、平台限制、負例／草稿與核心未知；保留九個未知 generic service 契約及原 21 個 typed fields 的邊界。 |
| OD04 固定交付與交接 | 新目錄提供受審快照、pins、具體逐 ID 差異／問題與 readback；新發現立即交 T0 協調 B，不自行改產品、driver、舊成品或共享文件。不得啟動 build／GUI／核心／網路、讀取私鑰、變更 DB schema 或公開 API，也不得把靜態覆核當成 GUI 通過。 |

沿用原兩個 Desktop T1、既有 Sol／max 設定、child0 與總上限五的容量管理，不另建任務或改設定。A 的舊 OR1 成品凍結；B 活躍原始碼與輸入維持單一寫入，新修訂另列 pins，不改 A 固定副本。全量 F01–F08、304 樣本、最後建置 17,957 contexts 及 S3–S7 仍待完成；R01–R13 不提升。

## 2026-10-04 — S2 v2 差異覆核接受

T0 接受原 A 的 OD01–OD04 固定靜態交付：[說明](../evidence/v3-s2-operation-review-2/README.md)、[逐 ID 差異](../evidence/v3-s2-operation-review-2/review.json)、[六組讀回](../evidence/v3-s2-operation-review-2/readback.json)及 [T0 獨立交付覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/operation-review2-t0-final-delivery-observations.json)。review 為 21,995,339 bytes／`214749e133509247b8a3c842f742f260acd4fa6ab49d06d3b181b04cf9452b1a`；readback 為 8,562 bytes／`10809d15e67be1d4be9681cce9aab7b444059b503db4dbfe71e67dcc24104cf5`。49 個固定依賴及 15 個交付檔 pins、21 個文件連結已實際核對；[T0 資料覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/operation-review2-t0-data-observations.json)另外重算全部 17,957 個原／新版 recipe hashes、原 keys 差異與新增值定位，34 個 shape／16 組 provider-child 掛接及 892 個引用與目標 profiles 一致。舊 9,506 fields、1,618 個歷史負例、七個來源缺口、三條遞迴邊及九個 unknown generic services 保留。

四個判讀界線隨後續原生驗證保留：16 個空物件輸入的 copied operationReview 是舊字串輸入的歷史判讀，v2 已有原版本標示，不當成產品回歸或要求改寫 OR1；Cloudflare 子步驟不能抵充其他 provider；兩個 target 的實際插入位置與 FIRST／SECOND tag 覆寫須由原生操作證明；21 個來源限定引用的 required type 與其餘 871 個 generic 引用的 fixture type 分開。八個 factory basic 與三個 nonfactory 目標只具已知條件的靜態依據，沒有 core、平台或 GUI 通過主張。

原 A 的 OR2 從此凍結為依賴。沒有重跑已接受 OR1／Catalog／全 Schema 分類器，也沒有新增 GUI gate；S2-FORMS-1 的 F01–F08 與全部分母照原契約執行。

## 2026-10-04 — S2 執行對話失敗與單一寫入交接

原「v3 原生文件契約 T1-B」的回合 `01a104c6-da82-7e62-98d8-62d484f95333` 經 App 確認為 terminal failed／systemError，錯誤 `Bad Request`。兩次同設定、同 handle 續接 `01a105e4-2a23-7e60-8bef-eba6e9dfd12b`、`01a105e6-5e6d-7e12-a7e7-55c7e4e8ad15` 均約兩秒失敗且未執行工具；停止相同重試，保留原對話與全部成果。08:10 UTC 的權威狀態仍為 terminal，定向唯讀程序查詢未見本專案 Forms／UI checks、Preview、native-forms／native-ui bridge 或相關 Swift build 執行中。這是執行對話錯誤，沒有據此判定 App 產品失敗，也沒有更換模型或放寬權限。

B 最後保存的來源形狀增量已有 [Forms 37／37](../../.build/v3-s2-forms-1/runs/52ad900a-98db-4d20-80ca-a987157a1c21/receipt.json)、[UI1 26／26](../../.build/v3-s2-forms-1/runs/0ab5ff8e-57a2-4a88-9249-9ac58a3f9584/receipt.json)及[原生 host build](../../.build/v3-s2-forms-1/runs/97fe48a7-b3f5-46d6-b618-d9512ec1d39e/receipt.json)。T0 的[固定建置覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-shape-builds-t0-observations.json)核對 131／132／143 份固定來源、三個保留 binary 與 26 份共同 NativeDocument／NativeUI 來源；source-shape 保留 unknown required／null、既有 provider 子欄位及 bytes 的控制器斷言通過。Preview binary 為 `5e164d0d21cbdb84a440e867386f5f9d8ebb9c9d3480bc8dc37b93c6bf17f583`；新增 shape／reference-target 原生流程尚未執行，不以 build 或 controller 結果抵充。

沿用使用者既有「在 v3 範圍內持續派工、返工與續接」授權，將原 S2-FORMS-1 剩餘實作與驗證續派既有「v3 核心能力基線 T1-A」（`01a0fb0d-f41b-7242-bf34-6298353c76db`／local）。本節落盤並向 A 明確續派後，A 取代 B 成為本包的唯一 source／test／driver／build／原生 host writer；B 暫不再續發工作，日後恢復亦須先經 T0 重新分配，不能同時寫入。A 原靜態覆核成品保持只讀，不因接手產品重寫自己的 accepted 依賴。T0 維持設計、管理、定向驗收及 root 文件責任。

接手範圍沿原契約：`Sources/XiliuNativeUI/`、`Sources/XiliuNativeEditorPreview/`、`Tests/XiliuNativeFormsChecks/`、`scripts/native-forms/`、`docs/evidence/v3-s2-forms-1/`、`.build/v3-s2-forms-1/`；`Package.swift` 限必要內部 target／依賴，`decisions.md` 限保留前綴後追加。原 NativeDocument、Catalog、Validation、Expectations、legacy adapter、resource／reference／OR1／OR2 依賴、UI1 舊 tests／scripts／build／evidence、主方案、AGENTS、Core／App／RuntimeAgent、T0 README／acceptance、既有基線及歷史回條皆只讀。先前 B 的 41 份現行交接 pins 已再次核對，[交接準備](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-owner-handoff-prepared.json)保留原 6,130,478-byte Forms baseline `041ec710b3bf45ff30cc057855e9007cfeab3f64e17ddeb77bcd7e69e5498d39`，新交接快照不是重設原受保護基線。

續作順序是沿現有 v2／固定建置完成新增引用目標與來源形狀的原生操作，再續完整逐 ID／分支／引用、304 樣本、資源選擇／視覺與 F07 分類等既有未達項；只有具體新改動、失敗或風險才重驗受影響範圍。完整 17,957 contexts、9,506 fields、3,924 branches、4,790 schema nodes、三條 recursive edges、72 active／三個 removed、304 sample IDs 保留，歷史已接受 51 個不同樣本不當成最後 build 的完整覆蓋。沿用既有設定、child0 及總上限五的容量預留，不另建任務或接管系統網路。S2 與 S3–S7、R01–R13 均未因此完成；完整 v3 Goal 保持 active。

## 2026-10-04 — 67e 歷史批次完整視覺覆核補齊

T0 接受原 A 補完的 [124 張完整圖片覆核](../evidence/v3-s2-forms-1/visual-audits/2f74c039-6feb-4457-8af0-8d37207f89eb/README.md)，限 `67e0f1e1-32c7-451b-9d54-ef96c9b29919` 的 18 個 registry 樣本、既有 `cd9233f34dd2f3e5c7794233a971a97ae139730e318e3b202bab9b946a4e0962` binary。[覆核回條](../evidence/v3-s2-forms-1/visual-audits/2f74c039-6feb-4457-8af0-8d37207f89eb/receipt.json)為 2,836 bytes／`76e28c74a2a33456395f0c4594bd790ed595987fce2f40c232e1b2d4b30bf715`；原圖與原 runtime 回條保持不變。

[T0 獨立覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/historic-67e-visual-qa-t0-observations.json)已核對全部 124 張 PNG 的路徑、bytes／SHA 與 0–123 逐圖紀錄，讀完所有觀察文字，確認輸入／逐圖／實際檔案集合一致。100 份 layout 回條合計 3,245 次 viewport-intersecting controls 觀察且無 recorded layout failures；2560×1600 圖片是既有 hosted-view bitmap，沒有改稱新 Desktop 實機截圖或整份捲動內容皆可見。

[更正檔](../evidence/v3-s2-forms-1/visual-audits/2f74c039-6feb-4457-8af0-8d37207f89eb/corrections.json)保留原 observations，僅將第 35、87 筆文字中的 Direct 類型名稱改讀為 Redirect。T0 另直接檢視第 35 與 123 張，兩者均顯示 `/inbounds/0/tcp_keep_alive`、`oneOf[8]`、`type=redirect` 與 `30s`，相符的 duration／保存／新程序重開觀察可保留；這是覆核註記更正，沒有據此更改產品。

本節補齊該歷史批次先前未完成的全圖視覺覆核。遮罩／明確揭露非秘密占位內容／恢復遮罩、型別與引用控制、驗證診斷及保存／重開的可見狀態仍依原圖 viewport 限定；不增加 registry 樣本數、不轉移到現行建置或全部 304 樣本，不抵充完整 F01–F08、17,957 contexts 或核心／系統網路行為。S2、S3–S7 與 R01–R13 狀態不變。

## 2026-10-04 — v2 來源形狀與引用的 48 項原生操作及重開

新批次 [5037f669 回條](../../.build/v3-s2-forms-1/preview-runs/5037f669-511e-4e50-a825-1b2db6ed4a97/receipt.json)於 09:08:43 UTC 正常結束：建立程序 `51048` 與獨立重開程序 `52822` 均 exit 0；48 個精確 occurrence 全部保存並在新程序重開，semanticFailures／sourceDrift 皆空。對應此前固定 `97fe48a7-b3f5-46d6-b618-d9512ec1d39e` 建置、binary `5e164d0d21cbdb84a440e867386f5f9d8ebb9c9d3480bc8dc37b93c6bf17f583`，共 14,484 筆操作事件、870 筆重開事件與 138 張 hosted PNG。事件數與圖片數均不當作需求數。

[T0 完整資料鏈覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/native48-final-t0-observations.json)為 107,321 bytes／`0f7376b93fa14b15fd71690b5e7355279572660bcb559444049daf45029a919a`。逐項核對固定 v2 recipe、實際保存 bytes／commit、操作及 diff 連結、不同程序身分、原生重開摘要與已保存 branch 位置數；另以固定操作輸入獨立計算最終欄位及 target subtree，沒有只把 runner 的綠燈當成結果。覆蓋為 11 個字串引用、三個陣列引用、16 個來源宣告 object、18 個來源宣告 string／array；14 個引用案例的 28 個實際目標保留各自位置及 FIRST／SECOND tag，八個 factory／三個 nonfactory profiles 的已知基本值相符。16 個 object 使用 Cloudflare provider 與其已知子欄位，不推及其他 provider；來源的 required／null 未知及核心／平台分類不改。

[T0 七張定向視覺檢視](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/native48-t0-visual-spot-checks.json)涵蓋字串／陣列引用、來源限定 string／array 與 object 表單，以及 object／http_client 的新程序重開。原生位置、來源連結、草稿或保存／同步狀態及相應操作控制可讀；長表單仍受 viewport 與垂直捲動界線限制。138 張完整逐圖覆核尚待 A 結案，故本節只接受已核對的操作／保存／重開資料鏈與七張直接觀察，不宣告整批視覺驗收完成。A 保存的 Desktop AX 紀錄可對應本次 App；暫存 JPEG 位置先前在 T0 開啟時不存在，該次失敗保留。A 隨後提供[固定原圖與 pin](../evidence/v3-s2-forms-1/continuation-a/eb1e91d2-c750-4062-8157-48e4abe7c63c/desktop-live-fixed-image-pin.json)，JPEG 為 133,601 bytes／`0ee53bb2f549b1cd1ddad4861a5eeb890571bdc44b8497f4813dcc77149ba93d`；[T0 已核對並直接檢視](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/native48-fixed-desktop-t0-observations.json)視窗 titlebar、`/endpoints/1/auth_key`、第二個 endpoint／tailscale、遮罩與草稿狀態，與配對 AX 相符。這是原 16:35 Desktop 觀察的固定副本，不是新啟動或後續新建置的證據，也未為此重啟測試。

首次一般沙箱啟動 `76685416-b50c-4ab7-9abd-ee0f040d9dba` 的 `-6`、無互動回條及零 PNG 保留於[首次失敗覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-owner-native-first-attempt-t0-observations.json)；未以推測指定產品缺陷。T0 初版覆核 helper 漏處理 nonfactory http_client 的已知 number `2`，已保留[首次檢查失敗與修正](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/audit-native48.failure-1.json)，改以獨立 NumberToken 保留數字 lexeme 後通過；產品、recipe 與原生回條未改。

48 是這批精確 occurrence，不是 304 個 registry 樣本的新通過數，也不是全 17,957 contexts。全量 field／branch／reference、304 樣本、resource panel、F07 分類與完整 F01–F08 繼續；S3–S7、R01–R13 未因此完成。原 A 保持單一 writer，正依採樣檢查目錄重複掃描及安全重用前置操作；任何後續 source／binary 變更須有對應新證據，不能承接本批的版本身分。

## 2026-10-04 — 原生表單候選索引與 39／26 項控制器回歸

原 A 已將固定目錄的路徑與欄位父路徑候選建立為 UTF-8 bytes 索引，接入欄位、分支、遞迴邊及遮罩分類查詢。索引保留原目錄順序、空路徑成分、`*`／`{key}` 匹配與 Unicode 精確身分；文件中的型別分支、false-schema 排除、敏感名稱保守遮罩及動態遞迴掛載仍由現有控制器判斷，沒有快取跨文件的分類結果。相對前一個 `97fe48a7` Preview 固定來源，僅修改 `Controller.swift`、`TypedForms.swift`，新增 `FormsPathIndex.swift`；原固定輸入、public API 與前批回條未改。

[T0 原始來源與收據核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/path-index-checks-t0-observations.json)為 22,231 bytes／`eb18c06054f5b0d0efce64860a04dbe7dc1369f5ac877bead550ad7202b355f0`。Forms `c6a0bcab-f686-40c1-880d-1a53f9fe19cb` 的 39 項、UI1 `eff88d99-1632-476e-8a01-a77a15fcdfdb` 的 26 項均 build／check exit 0，逐項結果與 log 相符；新增檢查包含全固定 path／parent 候選與線性匹配的 ID／順序比較、Unicode bytes、目前／替代／空文件遮罩、三個遞迴掛載及換文件後清除。這些是控制器與規格測試，沒有改稱完整原生 GUI 驗收。

新 Preview 建置 `5c580335-8094-4646-a505-1a4622d0125e` 成功，保存 binary 為 14,551,760 bytes／`a7b6e5c81d655fcc139f14ffa705b01664ad5ff2dd6fc15730714f8341417922`。T0 已分別核對三份建置的 132／133／144 份來源副本、現行來源與保存 binary；三者共同 131 份輸入一致，其中 NativeUI／NativeDocument 產品來源 27 份一致，收據 sourceDrift 均空。首次 manifest／後續新增測試的 actor isolation 及 exclusivity 編譯失敗保留於上述覆核紀錄；修正後才取得這批通過結果。

本節接受候選索引的來源檢視、39／26 項控制器回歸及新 host 建置；新版本的原生操作、完整視覺與效能仍須對應這份來源及 binary。前批 5037 的 48 項操作及 67e 的 124 張視覺證據保留原版本歸屬；不移用到新建置、不增加 304 樣本或 17,957 contexts 的原生通過數。S2、S3–S7、R01–R13 狀態不變，原 A 繼續單一 writer 的既有未達範圍。

## 2026-10-04 — 48 項原生批次的 138 張完整視覺覆核完成

原 A 已完成 [5037 批次全部 138 張原尺寸圖片覆核](../evidence/v3-s2-forms-1/visual-audits/f2e55ed4-d19f-4e50-95e3-1bde6ab057c6/README.md)，補齊前節尚待結案的視覺部分；[最終回條](../evidence/v3-s2-forms-1/visual-audits/f2e55ed4-d19f-4e50-95e3-1bde6ab057c6/receipt.json)為 46,907 bytes／`daa3d9d8e4b8cf4170652bb942bf803f3d7e94cc67b34f5fcbe951d86ae6c1a4`。限原 `97fe48a7` 建置、`5e164d0d21cbdb84a440e867386f5f9d8ebb9c9d3480bc8dc37b93c6bf17f583` binary、48 個精確 occurrence；建立／重開程序仍為 `51048`／`52822`，圖片分別 90／48 張。

[T0 完整清單及版面覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/native48-full-visual-qa-t0-observations.json)為 9,789 bytes／`6b8b8cf2a063784d68a1e85e6900b6d683b3c4cef92e96d64f9f783a4b3bc573`：已讀完 138 筆逐圖註記，核對全圖 bytes／SHA、原始 73 筆索引保留、實際 PNG 集合與 48 個 occurrence 對應，並重算 138 份 layout 的 4,754 次 controls 觀察。全部圖片 1280×800，水平可見寬度無短少；45 次垂直部分可見仍屬既有捲動範圍，不改稱整份表單皆可見。

T0 另直接檢視 [clarifications.json](../evidence/v3-s2-forms-1/visual-audits/f2e55ed4-d19f-4e50-95e3-1bde6ab057c6/clarifications.json) 所指第 5、14 張：第 5 張確為 AnyTLS；第 14 張只直接顯示待套用的 SECOND selector，沒有可見的 FIRST 目前值。原註記與更正皆保留，寫入值仍依此前已接受的操作／保存資料鏈判定。provider 子欄位、未展開來源或垂直捲動外的內容不由圖片推定，Desktop 原圖另沿用其獨立證據。

本節完成這 48 項在原建置上的操作、保存、新程序重開與整批圖片覆核收束；不移用到後續索引建置，不增加 304 registry 樣本的通過數。其餘完整 F01–F08、17,957 contexts、304 樣本、resource panel、F07 與 S3–S7 繼續依原範圍處理，R01–R13 狀態不變。

## 2026-10-04 — 304 樣本批次首次失敗：Snell 操作順序

索引建置 `5c580335` 的 304 樣本原生批次 `8d9a2b1f-ae4d-4fe4-a29f-911fbb775dd2` 於 09:38:34 UTC 結束，[原始回條](../../.build/v3-s2-forms-1/preview-runs/8d9a2b1f-ae4d-4fe4-a29f-911fbb775dd2/receipt.json)為 host exit 0、semanticPassed false，獨立文件 token／member／array order 比對失敗，sourceDrift 空。選取仍為全 304，僅留下 52 個已保存樣本；沒有執行新程序重開，52 不計為完整通過。

[T0 失敗診斷](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry304-first-failure-t0-observations.json)為 8,701 bytes／`509413110764cbab4997ca2a96260083d5cc50ae1008ae76204432f0fc0d1e9c`。失敗樣本 `sb142-516a7af97164bed6de82f238-basic` 是 Snell；九筆已完成 primitive 記錄與固定計畫相符，但第 3 筆 `verify_factory_discriminator` 的原生 context 操作已在 offset 28 插入 `,"version":5`，第 7 筆明確設定 version 則沒有改變 bytes。固定預期成員順序仍是 type、tag、listen、listen_port、version、psk；不修改 expectation 或將 object order 無序化來接受此結果。

原 run、binary、52 筆保存記錄、失敗步驟、原生 diff 與錯誤畫面全部保留，原 A 繼續診斷及修正相依行為。此節記錄未通過與具體原因，尚非修復通過證據；304、17,957 contexts 與完整 F01–F08／S3–S7 的分母及狀態不因此縮減。

## 2026-10-04 — Snell 原生排序修正與七項保存／重開回歸

首次修正 `fba727b1` 的定向批次 `9e59878d` 仍未通過；[T0 第二次失敗覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-snell-partial-repair-t0-observations.json)確認 type 驗證已不改動文件，但 tag 的 context 準備仍先插入 version。九步資料鏈重建後 SHA 均相符，最後一筆已遮罩 diff 僅使用固定、明示非秘密的 input_token 重建；各值相同而成員順序不同，原精確比對失敗有效。這批選取三個樣本，第一個即失敗，沒有保存及新程序重開成果。

後續 `82fd36e9` 僅修正內部 `RegistryDriver.swift`：欄位首次明確寫入時，必要排序由既有可見「下移 → 預覽 → 確認」控制完成，每次檢查相鄰位置及所有成員鍵／值 bytes；陣列不經此排序，動作不由 expected JSON 產生。新批次 [14476888 原始回條](../../.build/v3-s2-forms-1/preview-runs/14476888-3bf3-458d-a53b-b24539355243/receipt.json)的七個入站／出站 Snell 基本、進階與引用樣本均完成建立、保存及新程序重開，host exit 0、semanticPassed true、sourceDrift 空；建立／重開 PID 為 `55346`／`55412`，同一保存 binary SHA 為 `81b1de09cd4e4ad044bcc1d371aeb725139e3866a70674caa699add187ec7b4f`。

[T0 七項原生資料覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-snell-seven-native-data-t0-observations.json)核對 144 份保存來源、binary、全部七個精確樣本的固定 primitive 計畫、21 次原生相鄰移動、工作副本／保存版本及新程序結果。七份保存文件除首尾空白外均與固定完整預期 bytes 相同，包含成員與陣列順序；新程序恢復相同來源與 branch/context。建立 ledger 中的 pending 屬先前階段，重開結果由獨立後續回條證明。T0 另直接檢視三張原尺寸圖片；完整 43 張圖片 QA 尚待另行收束，35 份 layout 回條未報失敗，但此批未另重算 geometry。

本節接受這七項在 `82fd36e9` 上的操作、保存與新程序資料鏈，不移用到後續 driver 建置。兩次失敗保留，原 A 繼續完整 304 樣本、17,957 contexts 與 F01–F08，後續 S3–S7 及 R01–R13 原狀態不變；沒有由本次 fixture 驗證宣稱核心通訊、系統接管或日常版可用。

後續 `f5a046f6` 只調整內部 `FormsDriver.swift` 的原生動作派送：可見且 enabled 的 `NativeAction.Coordinator` 控制透過自身 `NSButton` 呼叫既有 selector；其他 target 保留 `performClick`，原預覽／確認與 visible-window 檢查不變。[新批次 6c3a5b06](../../.build/v3-s2-forms-1/preview-runs/6c3a5b06-5866-4089-ba72-2f035d1e7424/receipt.json)以新 binary 再次通過同七項建立、保存與 fresh-process 重開，PID `55595`／`55643`、sourceDrift 空。[T0 派送差異覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/native-action-dispatch-t0-observations.json)核對 144 份保存來源、新 binary、463 次這類原生 action、21 次相鄰移動，以及七份與前批／固定預期一致的保存文件和 branch/context。這是相同七項的回歸，沒有新增七個唯一樣本，也沒有由此宣稱全量效能。

這組沒有實際觸發 stateful fallback：勾選框的 `performClick` 分支及獨立 coordinator 已讀碼確認保留，當前批次的勾選框執行仍未驗證。新 43 張圖片中 36 張與前批 bytes 相同、七張驗證面板圖片不同；完整視覺 QA 尚待對應各自來源收束，35 份 layout 回條未報失敗。完整 304 樣本及 F01–F08 的門檻保持不變。

## 2026-10-04 — 兩輪 Snell 七項完整視覺覆核收束

上述兩輪各 43 張圖片的視覺紀錄現已完成，分別見 [82fd36e9 視覺回條](../evidence/v3-s2-forms-1/visual-audits/6a64f65c-d53b-4429-ab5f-757c06078c67/receipt.json)與 [f5a046f6 視覺回條](../evidence/v3-s2-forms-1/visual-audits/08e251a8-a532-42c8-bcbb-4385e8f23273/receipt.json)。前批 30 張建立／13 張重開圖片均有逐張直接檢視紀錄；後批 36 張與前批同名、同階段圖片逐 bytes 相同，僅重用相同像素的判讀，另外七張驗證面板圖片均已重新檢視。兩輪各自的保存來源、binary 與建立／新程序 PID 仍由各自原生回條證明，不轉移執行證據。

[T0 成對視覺覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/snell-paired-visual-qa-t0-observations.json)核對全部 86 筆 image/input/observation 對應、實際 PNG bytes、完整圖片集合與前批回條；另獨立重算兩輪合計 70 份 layout／2,288 次可見控制項矩形，水平缺失為 0。每輪各七次垂直部分可見，屬捲動 viewport 的範圍限制，未推定畫面外內容。T0 本輪另直接檢視前批兩張及新版 outbound reference 驗證圖片；既有三張原尺寸抽查仍綁定原來源。

這次補齊的是同七項在兩個固定 build 的視覺 QA，不增加唯一樣本數。schema 符合與材料／App／build／執行未知維持分開；畫面明示核心未執行、`coreChecked=false`／`canApply=false`。只接受實際 hosted NSWindow 的可見內容，不宣稱 physical Desktop 畫面、完整 304、17,957 contexts、F01–F08 或 S3–S7 已通過；全量原生建立／重開及其視覺覆核由原 A 繼續。

## 2026-10-04 — 304 樣本批次第二次停止：引用草稿輸入與有效目標選取

全量原生批次 [c0f53171 回條](../../.build/v3-s2-forms-1/preview-runs/c0f53171-fca9-410d-a34b-a6ab533739f3/receipt.json)於 13:01:51 UTC 結束：原固定 304 項全部選取，前 302 個唯一樣本已建立保存，第 303 項 `sb142-45625f563004433c3bdd0783-group-protocol_advanced` 失敗，最後一項尚未執行。host exit 0，但 `semanticPassed=false`，錯誤為 `primitive reference target is absent from its actual namespace menu`；sourceDrift 空、freshProcessReopen 為 null。這批 binary 為 `f5a046f6` 的 `29c9a612f5dfd83bee797ee9971cc7c08921a9a6267ce8bc797b38a0c2e17cec`，建立 PID `59367`。302 份保存不等於 302 項完整通過。

[T0 第二次全量失敗覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry304-reference-failure-t0-observations.json)核對精確的 304 項選取與 302 項保存前綴、失敗樣本固定計畫及 12 筆已完成步驟，並從原生 diff 重建文件至失敗 SHA `527564049033f2486b59cb1ff881242981a62ba9d9c62e8e7c0d3e3cfbbd1e50`；遮罩部分僅使用固定且明示非秘密的測試 input_token 重建。實際 prerequisite 是 `/endpoints/0` 的 `type=tailscale`、`tag=expect-dependency-tailscale`，而進階樣本要求寫入 `/certificate_providers/0/endpoint` 的原始 token 為 `"NON_SECRET_TEST_VALUE"`，其 reference_relation 為 null。此欄位尚未寫入，前一個 basic 樣本則已透過真正目標保存成功。

已讀碼定位到 RegistryDriver 對所有 reference-kind string 無條件要求輸入存在選單；產品 Controller 本身明示缺失／型別不適用／重複引用可保留手動草稿。已交原 A 處理驅動對 scalar 草稿與必要有效引用操作的區分，固定 input／expected 與精確比對不變；有效引用仍須經原生搜尋／選取／使用，缺失引用仍須保留診斷。T0 原尺寸檢視失敗畫面，確認 current field 未建立、最近父層可見、未保存輸入與錯誤訊息；不由可見範圍外推定選單內容。

本批另補上新版 stateful 控制的直接證據：原固定 Shadowsocks multiplex 樣本第 10 步實際對可見 `typed-bool` 使用 `NSButton.performClick`，diff 寫入 `enabled:true`；第 11 步明確寫入 `padding:false`，未再次點擊勾選框。T0 核對兩步原始計畫、diff、工作副本與保存版本，bytes 與固定完整預期相同。這只接受本批的勾選框操作與保存，尚無新程序重開證據。全量圖片 QA、完整 304 保存／重開、17,957 contexts、F01–F08 及 S3–S7 仍未完成。

## 2026-10-04 — c0f53171 首 64 項建立畫面覆核

[首 64 項視覺回條](../evidence/v3-s2-forms-1/visual-audits/44932f60-99d7-47fa-81ee-7cec3ff0440b/receipt.json)涵蓋同一 `c0f53171` 批次前 64 個已保存樣本的 273 張建立階段 PNG，原尺寸均為 1280×800。170 種不同 PNG bytes 均有直接檢視紀錄；另 103 張與代表圖逐 bytes 相同，其中 79 張跨樣本重複，只共用相同可見像素的判讀，不轉移樣本身分、原生操作或執行結果。

[T0 首 64 項視覺覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry304-prefix64-visual-qa-t0-observations.json)閱讀全部 170 筆直接判讀、核對 273 筆圖片與觀察映射及實際 bytes，並確認完整圖片集合、64 筆保存快照與終態 ledger 前綴相符。237 份原始 layout／7,689 次可見控制項矩形另獨立重算，水平缺失為 0；89 次垂直部分可見仍限於捲動 viewport，不推定畫面外內容。T0 直接檢視原尺寸的 Shadowsocks multiplex 明確 false、HTTP 大小寫負例及 Hysteria2 列舉畫面，確認清除至未設定、schema 不符合與列舉／文字操作分別呈現。

此節只接受這 64 項的建立階段圖片 QA。input 中的 liveLedgerObserved 是明示的歷史成長檔快照，不要求終態沿用舊 hash；已另以固定 saved-prefix 逐列核對。第 303 項失敗、僅 302 份保存及無新程序重開的事實不變；沒有由 273 張圖片宣稱完整 304、17,957 contexts、F01–F08、S3–S7 或 physical Desktop 驗證通過。

## 2026-10-04 — 引用草稿定向回歸與驗證覆蓋缺口

後續 `1e39ca5f` 僅修改內部 RegistryDriver／ReopenDriver，透過原生 typed-value／預覽／確認保留沒有必要有效關聯的 scalar 草稿；已存在的適用目標仍經搜尋／選取／使用，必要關聯缺少 namespace 或選單目標仍失敗。[最後三項定向批次 02d72949](../../.build/v3-s2-forms-1/preview-runs/02d72949-2e39-41be-acbe-6116a376ddde/receipt.json)仍未通過：基本樣本完成建立保存，進階樣本已寫入並保存原始 `NON_SECRET_TEST_VALUE`，但新增的缺失引用診斷檢查失敗，尚未執行最後引用樣本或新程序重開。host exit 0、semanticPassed false、sourceDrift 空，建立 PID `61937`；這不是三項通過。

[T0 引用診斷缺口覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-manual-reference-diagnostic-gap-t0-observations.json)核對 144 份保存來源與 binary；相較 `f5a046f6` 僅上述兩個 driver 改動，其餘 142 份相同。進階樣本全部 13 筆 primitive 與原固定計畫相符，工作副本與保存版本均與完整固定預期 bytes 相同，SHA 為 `2e55e562c38740dedce9ddd9a6eb0564502cef19d7549bce31ea3404a3785fb4`。因保存後診斷 gate 失敗，結果 ledger 只有基本樣本一列；不得由文件已保存推論此進階項通過。

T0 直接檢視手動草稿與失敗驗證畫面：表單明示目標缺失／型別不適用／重複、要求 `/endpoints` 中 `type=tailscale`，並顯示固定來源；驗證面板則僅有 App／build／材料／執行未知四類，沒有此引用診斷。固定 schema 的對應節點只有 `type:string`，沒有 `x-tag-reference`；已接受的 forms-only policy 與核心 `certificate_provider.go:37–48` 另外證明存在與型別限制。後續 GUI 補充須清楚區分原 evaluator 結果及來源限定診斷／覆蓋缺口，綁定當前 revision、精確欄位與原生定位，並保留取消與過期界線；不能偽稱 raw evaluator 已檢查、刪除失敗或把缺失引用標成有效。原固定 schema、來源及預期值保持不變，完整 v3 驗收尚未完成。

## 2026-10-04 — 來源限定引用診斷與最後三項保存／重開覆核

新 `SourceReferenceValidation` 在當前有效驗證報告上另外呈現 forms-only 來源限制，保留原始 `ValidationReport`、schema 狀態及 `coreChecked=false`／`canApply=false`。缺失、型別不適用或重複目標顯示來源限制；找到適用目標仍顯示核心未檢查的覆蓋界線。來源卡片綁定當前 revision、source digest、原生節點及 byte span，定位不修改配置；過期、取消、保存後失效及語法錯誤不沿用舊卡片。

[T0 來源診斷與最後三項覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-supplement-last3-t0-observations.json)核對 `aac77446` 的 133 份保存來源／41 個 Forms checks、`e8307f38` 的 134 份保存來源／26 個 UI checks，以及 `bf51ecea` 的 145 份保存來源與各自 binary，雜湊全部相符。此次檢查的來源漂移均空；controller checks 只接受其明示範圍，不代替原生畫面。新的兩個 Forms checks 實際涵蓋 missing／wrong-type／valid、停用分支排除、當前身分、精確定位無寫入，以及 late／cancel／save／raw-invalid 界線。

[最後三項原生批次 b2fbae3c](../../.build/v3-s2-forms-1/preview-runs/b2fbae3c-3cc5-4f11-aee3-8b3b70eb75d6/receipt.json)在 `bf51ecea` binary `fcbf1790f3b4974eaca0c1d9923c2caa96918b341e0ddf683995671851df10a7` 上通過建立／保存及新程序重開，host exit 0、semanticPassed true、sourceDrift 空，建立 PID `63351`／window `17798`，重開 PID `63379`／window `17991`。固定 304 分母、最後三個原始 ID 與原始 input／expected 均未變動。T0 逐項核對 13／13／26 筆原生步驟與固定計畫、全部六份 work／revision 實際配置，並從 9／9／20 份唯一 native diff 重建 bytes；遮罩處只補入原計畫明示非秘密的測試 token，三份內容及新程序結果皆符合原預期。

進階樣本的 `NON_SECRET_TEST_VALUE` 原值及缺失狀態在保存與新程序重開後均保留，來源診斷 `forms.sourceReferenceTargetUnresolved` 指向 `/certificate_providers/0/endpoint`、occurrence 0、UTF-8 `308..<331`，兩個程序均有可見原生定位操作。適用的有效引用仍經原生搜尋／選取／使用。T0 直接檢視建立驗證面板與新程序定位後畫面，確認來源補充和原 schema 判讀分開，原值及位置可讀；來源 disclosure 當時收合，未宣稱已直接查看展開內容。20 份 layout／680 次可見控制項矩形獨立重算，水平缺失為 0；六次垂直部分可見仍限於捲動 viewport。全部 20 張圖片的逐張視覺 QA 尚未由 T0 驗收。

來源診斷尚有兩個讀碼疑點已交原 A 核實：目前選項依賴明確且非空的 tag，而固定核心對省略／空 tag 使用索引；此外不可轉為 scalar 的字串目前被補充診斷略過。這些屬來源／程式比對推論，尚未以原生邊界案例確認，不能宣稱整體來源診斷已完整通過。需依實際核心查找規則補檢查及必要修正，保留非 scalar 原始 bytes 與明示覆蓋界線，不修改已凍結的 NativeValidation。完整 304、17,957 contexts、F01–F08、S3–S7 及 physical Desktop 驗收仍未完成。

### b2fbae3c 全部既有圖片的 T0 視覺覆核補齊

[T0 最後三項視覺紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-last3-visual-qa-t0-observations.json)已覆蓋本批全部 20 張原尺寸 2560×1600 PNG（建立 15／新程序 5）：17 種不同圖片由 T0 直接檢視，另外三張與已檢視代表圖逐 bytes 相同，僅重用像素判讀。核對完整檔案集合與全部 image pins，17 筆直接判讀逐圖保存；原生操作／PID／保存證據仍各自沿用本批回條，不由相同像素轉移。

可見範圍內的明確值、未設定、遮罩、引用選取、缺失草稿、schema／來源補充分類、保存／重開狀態及原生定位相符，沒有新增水平裁切。來源 disclosure 未展開、垂直 viewport 外的內容不推定；下一輪來源邊界原生檢查已要求實際展開來源說明。此補充結束的是上述三項在此固定 binary 的圖片可讀性與狀態一致性覆核，不代表來源查找邊界已修正。

另直接查閱官方固定版本 [Endpoint Manager](https://raw.githubusercontent.com/SagerNet/sing-box/v1.14.2/adapter/endpoint/manager.go) 與 [Outbound Manager](https://raw.githubusercontent.com/SagerNet/sing-box/v1.14.2/adapter/outbound/manager.go)：端點查找只查自己的 tag map，同名建立會替換舊目標；一般出站查找則先查出站，再回退端點。這僅描述 Manager 的內部查找行為，整份配置還有 Options 解碼的共享 tag 唯一性限制，見下節更正。不能從 Manager 替換行為推論重複 tag 的配置可被核心接受；尚無該邊界的核心或原生 runtime 結論，凍結契約與全量分母不變。


### 來源查找邊界、44 項控制器結果與 Options 前置限制更正

[T0 邊界與來源覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-boundaries-t0-observations.json)核對 `76a7e816` 的 133 份保存來源、保存 binary `19a94bdcbcd3617d55643c43e057f003263a35cce0bad8b7ca032cf38c877c0d` 與 44 個不同 Forms checks。原批次 build／check exit 0、44／44、執行期間 sourceDrift 空；之後來源診斷與測試仍在修改，因此此結果僅屬該中間建置。新增三項覆蓋省略／空 tag 的索引、resolved service 索引及 Linux 邊界、無法投影為 scalar 的原始字串與精確保存／重開；既有生命週期檢查亦補上相同 bytes 保存後舊定位身分必須失效。這些是控制器結果，沒有新增原生 GUI 或核心 runtime 證據。

T0 先前只依 Manager 讀碼而懷疑凍結 `reference.duplicateTag` 分類錯誤，現撤回該推論。直接查閱固定 [option/options.go](https://raw.githubusercontent.com/SagerNet/sing-box/v1.14.2/option/options.go) 與本地 `cmd_run.go` 後，確認 Options 解碼會呼叫 `checkOptions`；`checkOutbounds` 以同一集合檢查 outbounds／endpoints，省略或空 tag 先轉索引，同名即拒絕。inbound、certificate_provider、http_client 另有相應檢查，rule_set 也有初始化重複限制。原凍結驗證器與 V04 保留，不為此建立 VALIDATION-2。Manager 的集合／型別投影與整份配置的前置限制必須同時說明；上述 44 項內關於同名項目的來源說明尚未通過這項正確性覆核，不能用綠燈宣告邊界完成。

另一項確認的缺口是重複集合 key 或非 array 集合：原補充查找會混同為目標不存在，現在已改為未知並保留原 bytes；新結果及原生展開來源卡片仍待驗收。後續由原 A 修正解釋、補前置限制與集合歧義回歸，再驗證實際表單、展開來源、定位與保存／重開。原固定 304 樣本、17,957 contexts、F01–F08、S3–S7 及 physical Desktop 分母保持，尚未完成。


### 修正後 45／26 checks 與六項原生引用邊界覆核

[T0 新版建置覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-final-builds-t0-observations.json)接受 `bd90ad9a` 的 45／45 Forms checks 與 `47194c64` 的 26／26 UI 回歸，各自沒有失敗；Preview `91ea72da` 成功，binary 為 `5b919a0c6cd6b8dbf89ea5bca932f234afcc7b017ca9c2ed6096c257d455d2cf`。三份保存來源為 133／134／146，逐份 bytes／SHA 與各自執行檔核對，共同 132 份輸入一致、建置／執行與覆核時 sourceDrift 空。26 份 NativeDocument／NativeValidation 原始來源保持原版。新集合歧義回歸和修正的同名 tag 斷言均已查閱：Manager 匹配不抵銷 Options duplicate 限制，原 raw `reference.duplicateTag` 保留；service 型別投影及 Linux／核心未知界線不提升。

[六項原生回條 75739846](../../.build/v3-s2-forms-1/preview-runs/75739846-92fe-449d-9dcb-1b2e6b385be8/receipt.json)以同一 `91ea72da` binary 完成省略／空 endpoint tag、跨集合碰撞、同集合碰撞、service 索引、非 scalar 參照及重複集合 key 的保存與新程序重開，host exit 0、semanticPassed true、sourceDrift 空。建立 PID／window 為 `65395`／`18120`，新程序為 `65426`／`18286`；不是沿用前批視窗的執行證據。

[T0 六項資料鏈覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-native-six-t0-observations.json)使用事先寫定的[獨立輸入預期](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-edges-independent-expectations.json)：前四項由原生新增／清除／選取／預覽／確認控制建立，39 份唯一 native diff 可重建各自完整文件，詞元、成員及陣列順序與獨立預期一致，僅忽略 JSON 非實質空白；後兩項是明示非秘密的匯入 fixture，保存後原始 bytes、重複 key 與 escaped token 完全保留。全部 work／revision／commit／metadata 相符，新程序重新得到同一保存來源與 4／3／3／4／0／0 個分支位置。每個程序各八個具體參照位置均核對來源分類、查找／前置限制、原 token、byte span、展開及定位的可見原生控制。worker ledger 的 expectedDocument 是已保存結果，只作重開完整性依據，沒有當作初次建立的獨立預期。

[T0 十八張直接視覺抽查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-native-six-t0-visual-spotchecks.json)涵蓋六類案例各自的建立展開、捲動至來源依據及新程序定位。消費端來源行號／SHA、完整 Manager／Options 網址、保留的 raw duplicateTag／document.duplicateKey、非 scalar 未知及 Linux／macOS 未驗證說明可讀；定位畫面對應精確 pointer／span 與工作副本回讀。全部 60 份 layout／1,819 次可見控制項矩形另行重算，水平缺失 0；38 次垂直部分可見限於捲動 viewport。完整 60 張圖片 QA 尚待原 A 收束，此處只接受已核對的資料鏈與 18 張直接觀察。generic editor 仍有內部角色說明文字，完整 F08 產品文案／樣式尚未驗收；本批也不代表 physical Desktop、核心／平台執行、完整 304／17,957 或 S3–S7 完成。


### 六項完整圖片覆核中的非 scalar 表單提示失敗

原 A 檢視其餘圖片時發現 [75739846 新程序的 typed 表單畫面](../../.build/v3-s2-forms-1/preview-runs/75739846-92fe-449d-9dcb-1b2e6b385be8/reopen-host/forms-reopen-source-reference-edge-unpaired-reference.png)仍把非 scalar 參照顯示成「目標缺失或型別不適用」。[T0 已直接確認並固定失敗證據](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-typed-nonscalar-failure-t0-observations.json)，圖片 SHA 為 `8bebc5bfcdea4f69f378353099b22bba96b7f2ee3e66e76ebe59e05df1fefe13`。來源卡片的未知判讀、原 bytes 保存及前節定位資料鏈仍成立，但完整 typed 表單狀態不通過；host semanticPassed=true 與 18 張抽查不能抵銷此失敗。

修正交原 A 沿用現有 ownership 處理，須區分未修改的原始 non-scalar token 與使用者新輸入的正常字串。另有同路徑讀碼風險：未改輸入直接預覽可能把原 token 當成一般文字重新編碼，尚待直接檢查，不能先宣稱已發生或已修好。原失敗與固定 304 預期保留，完成受影響的控制器及原生回歸後再續全量驗收。


### 未修改字串預覽的實際失敗、修正與 46／26 項回歸

前節的 token 預覽風險已由新增定向檢查重現：`ff6fd057-295f-4aae-bbff-debd0c942726` build0／check1，第一個 non-scalar fixture 在「未修改預覽保持全部原 bytes」斷言失敗。該次尚未走到第二個一般 escaped-string fixture，不將它也稱為已重現。T0 核對 133 份來源副本與保存 binary；相對只修狀態的 `e0785e83`，失敗批次僅新增測試、產品來源未改。原失敗圖片、回條及首次失敗繼續保留。

修正後 `typedSet` 在沒有 staged input、沒有明確 override、且原值仍為 string 時沿用原 CST token；明確輸入及引用選用繼續產生自己的新值。`37136768-3f5f-4a8c-b009-d925ab5d71c3` 的 **46／46 表單檢查通過**，保留原 45 個 ID，新增項逐一檢查 non-scalar／一般 escaped string 的未修改預覽、確認、明確替換、保存／重開，另有引用 override 對照。`bdc8baff-5e69-4504-beac-300ea60ee5d1` 的 **26／26 UI 控制器回歸通過**。T0 實際核對兩批來源副本與執行檔，並完整閱讀修正與測試；詳見[失敗至修正覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-untouched-string-fix-t0-observations.json)與[三個新建置的來源鏈](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-untouched-string-builds-t0-observations.json)。

新原生 host `b1c92394-d9cc-44c6-a273-af56d1138132` 已建置；Forms／UI／host 的 133／134／146 份來源副本、132 個共通輸入及三個保存 binary 均核對相符，26 份 NativeDocument／NativeValidation 來源保持原接受版本。本節只接受上述控制器與建置範圍，修正後的原生畫面尚待對應證據覆核。下一批保留原六個案例，增加一個明確 scalar 編輯案例；[T0 七項獨立期待](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-seven-independent-expectations.json)在讀取新原生結果前固定，原六內容未變。完整 304 樣本、17,957 IDs／contexts、F01–F08、S3–S7 與全部 R 項仍未完成，不能以 46／26 或七個邊界案例替代。


### 修正後七項原生資料覆核與完整 304 批次續跑

`5466a88c-e411-4116-87d9-9c9dc737df03` 使用前節固定 `b1c92394` host，creation PID **66689**／window **18336** 與 fresh PID **66718**／window **18508** 完成七份保存／重開，host0、semantic true、sourceDrift 空。T0 依事前七項期待核對全部 work／committed bytes、commit／metadata、兩程序 **18 個來源診斷**的 pointer／span／token／分類，並從原始輸入獨立套用 **41 份 native diff** 重建結果；non-scalar 未修改案例的 diff 為空，明確 scalar 編輯只替換指定 token。原四個從空白建立的流程、兩份原始匯入與新增 scalar 編輯都保留各自來源，詳見[七項原生資料鏈](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-native-seven-t0-observations.json)。兩個 unpaired 流程因本次明確執行 typedSet／確認而記錄所選 tailscale context；原稿 bytes 的不變與 branch sidecar 的選擇分開核對。

T0 已直接檢視[八張修正相關原圖](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-native-seven-t0-visual-spotchecks.json)：未修改 preview、明確 scalar 編輯、兩者的新程序 typed 畫面、來源展開與 anchors、精確定位。原來的「目標缺失」誤提示在新圖中已改為 Unicode scalar／引用查找未知；正常 scalar 顯示符合來源集合與型別，核心仍未驗證。全部 **69** 份 layout、**2,084** 個可見控制項的水平幾何重算通過；44 處垂直部分可見屬 scroll viewport，未把畫面外內容視為已看見。69 PNG／68 組不同 bytes 的全量視覺 QA 仍由原 A 完成；本節沒有以八張抽查代替全量圖片或整個產品介面驗收。

原 A 已用同一 binary 續跑 `c845a103-f716-4885-9adb-757bd539acf4` 的原完整 304 樣本，沒有排除樣本。T0 在 **2026-10-04 15:20:11 UTC** 唯讀核對 PID **66798**／父程序 **66797** 仍存活，實際命令為 registry、全 304 IDs；當時已寫出 52 份建立／保存列，其順序符合固定原清單。這是[實際程序進度](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-live-t0-observation.json)，尚非整批成功或新程序重開驗收。完整 17,957 IDs／contexts、F01–F08、S3–S7 與所有 R 項的原必要門檻保持，v3 Goal 持續 active。


### 七項邊界案例的全部 69 張視覺覆核

前節待完成的全量圖片覆核現已通過其有限範圍。T0 核對本次全部 **69 PNG／68 組不同 bytes** 與 69 筆視覺觀察：**42 張**有本次直接檢視事件，另外 **27 張**與先前已直接檢視且通過的圖片逐位元相同；歷史失敗圖片 `fcf46576` index 35 未被沿用。舊圖的像素判斷不承接程序身分或執行結果，本次 creation／fresh 行為仍依前節獨立原生資料鏈。T0 的八張原圖抽查另行保留。

覆核同時修正五筆證據說明：三處識別字改為畫面實際的 `coreChecked`；本次 index 36 依本次 ledger 為 cross-collection 案例，其與舊 same-collection 圖相同僅支持共通畫面判斷；index 68 明確標示歷史失敗所屬執行，並指向本次直接檢視的 index 41 確認 typed 狀態修正。初始清單與修正前觀察均保留；逐欄比較確認其餘觀察、69 張圖片及其 pins 未變。

[完整 T0 視覺覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-native-seven-full-visual-t0-observations.json)逐項記錄直接檢視事件、27 組 bytes 比較及修正驗證；[最終圖片清單](../evidence/v3-s2-forms-1/visual-audits/52465fad-0350-4ac0-9193-827d043c14f1/image-map.json)、[逐圖觀察](../evidence/v3-s2-forms-1/visual-audits/52465fad-0350-4ac0-9193-827d043c14f1/qa-observations.json)與[完成記錄 v2](../evidence/v3-s2-forms-1/visual-audits/52465fad-0350-4ac0-9193-827d043c14f1/completion-scoped-pass-v2.json)相互一致。接受範圍為這七案例的保存畫面及前節原生流程，不涵蓋實體 Desktop、完整 304 樣本、17,957 IDs／contexts、F01–F08 或 S3–S7；既有完整批次繼續執行，未重跑已充分驗證的 46／26 與七案例。


### 原固定 304 樣例的完整建立／保存／新程序重開覆核

`c845a103-f716-4885-9adb-757bd539acf4` 已於 **2026-10-04 16:01 UTC（臺北 10 月 5 日）**完成原固定清單全部 **304／304**，排除清單為空；先前「批次續跑」為當時進度。建立 PID **66798**／window **18564** 的 **98,268** 筆命令結束後，由不同 PID **67793**／window **35137** 以同一保存 binary 執行 **37,494** 筆重開命令。兩程序 host exit 0、失敗清單空、semanticPassed true；binary 為 `68bb9c8f0d09083b0ff196c08e593dadf5e441d6c1194eaf510cd5d113083bf4`，146 份保存來源與覆核當時來源一致。詳見[原生最終回條](../../.build/v3-s2-forms-1/preview-runs/c845a103-f716-4885-9adb-757bd539acf4/receipt.json)與[T0 完整保存／重開覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-native-fresh-t0-observations.json)。

[T0 建立覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-t0-observations.json)逐一比較原不可變 input fixture／primitive plan、原生控制動作、native diff 及保存內容：**3,408** 份不同 diff 可獨立重建各份結果，**92,925** 個 primitive 命令與固定計劃相符。重開後另核對 **1,520** 個保存檔案的 bytes／SHA、文件身分、每個 checked occurrence 的實際原生 focus 順序、分支位置及無需 journal recovery。完整原始清單、操作順序及固定 `registry-operations.json` SHA `41def777367d7273e8e44ff7521f42d4c8c8b57d353923ed01c63a9346ac394c` 均保留。需要補參照的流程實際使用搜尋／選取／使用控制，不以模型設定替代原生動作。

比較中 **47** 個案例的 **52** 個新建字串 token 使用 `\/`，固定輸入使用 `/`。T0 回查本輪執行前已接受的[bridge 第 23–25、45–49 行](../evidence/v3-s2-form-expectations-1/bridge.md)、manifest、依賴 pin 與原 seal audit，確認既有判準是 scalar 值、string codepoints、精確 number lexeme、成員／陣列順序及 presence；因此這些新輸入值相符，但不宣稱原 token 拼字相同。所有差異完整保存於[契約覆核補充](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-string-comparison-contract-t0-observations.json)，沒有修改產品、預期或判準。實際 work／committed revision／fresh source 仍要求並通過完全相同 bytes／SHA。

本批有 **300 個 conforms 與 4 個預期 doesNotConform**；304 操作／往返通過不表示所有配置符合 schema 或已通過核心。tailscale certificate provider 的進階案例仍保存字面輸入 `NON_SECRET_TEST_VALUE`，兩程序均顯示來源補充的 unresolved 診斷、精確 `/certificate_providers/0/endpoint` 與 byte span `308..<331`，並以實際原生定位選到該 token；raw schema 與 `coreChecked=false`／`canApply=false` 保持分列。所有敏感欄位測試僅使用固定、明示非秘密的 placeholder。

全部 **1,397** 份 layout／**45,902** 次可見控制項矩形重算，最大水平缺失為 0；**411** 次垂直部分可見屬 scroll viewport。完整產生 **1,585 PNG／1,160 組不同 bytes**，像素 QA 尚未完成；[T0 八張原圖直接抽查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-eight-visual-t0-observations.json)涵蓋 Snell、預期 schema 失敗、缺失引用與建立／新程序定位，不能抵充其餘圖片。畫面外、collapsed disclosure 及 `ordinary_declared_leaf` 等尚待產品化的文案不列為完整視覺驗收通過。

本節接受原 304 個固定案例的原生建立／保存／新程序資料與動作鏈，支援 R02／R03／R10／R13 的已測部分；S2-FORMS-1 的完整 F01–F08、17,957 IDs／contexts、589 個資源角色、892 個引用位置、S3–S7、physical Desktop、核心／helper／TUN／簽署與日常版仍未完成。全部 R01–R13 狀態不因本批升格，詳見[既有驗收文件的本次增補](acceptance.md#v3-驗收增補2026-10-05)。


### 首批逐 ID 原生驗證的新失敗

續行的 `7bc4cb7b-389b-4da4-aa3e-a5479347a7ab` 沿原完整 17,957 清單選取前 **64** 個 ID；第 **39** 個 `sb142-dc9e03323ed3c7f4ba83dfdf`（dhcp context 的 `/dns/servers/*/domain_resolver`）因原生引用選單與 driver 預期不符而停止。host exit 0 但 **semanticPassed=false**；只有前 **38** 個 operatedSaved 列，沒有執行新程序重開，整批 **未通過**。[T0 失敗覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-first64-failure-t0-observations.json)核對 146 份保存來源、同一 binary、完整選取清單、5,079 筆命令及原始[失敗畫面](../../.build/v3-s2-forms-1/preview-runs/7bc4cb7b-389b-4da4-aa3e-a5479347a7ab/forms-failure-current.png)。畫面上的欄位／父項、未保存與核心未驗證狀態相符；候選選單在截圖 viewport 外，未假稱已從像素確認候選值。

初步讀碼顯示 driver 把候選固定成兩個顯式 tag，而已接受的省略 tag 行為可能另產生既有 DNS 父項的索引 `0`；這是待原生候選記錄證實的推論，尚未確定屬產品錯誤或 driver 預期缺漏。下一步核對實際完整候選集、namespace、collection／型別條件及其獨立來源，保留原失敗與固定輸入後修正受影響路徑；不改成只檢查兩值存在、不排除失敗 ID，也不重跑已充分驗證的 304 資料鏈。完整逐 ID 分母與原必要門檻保持。


### 第 39 項引用選單診斷與原首 64 項修正重跑

前節的候選差異已由[原生候選與來源診斷](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog39-native-menu-diagnosis-t0-observations.json)證實：原始來源含未設定 tag 的 dhcp DNS 伺服器，完整合法候選是索引 `0` 加上兩個明確標籤。原 driver 把 prerequisite profile 的 `hosts` 型別誤當成 generic DNS consumer 的完整候選限制。A 保留原失敗與固定輸入，新增來源投影的 `CatalogReferenceOracle.swift`，並讓 `CatalogReferenceDriver.swift` 依不可變 consumer policy 精確比較整個有序 UTF-8 候選清單；沒有改成只判斷兩個標籤存在。相對診斷 build，只有這兩份 Preview 測試程式變動，產品引用選擇程式未改。

修正 build `ab2fea0a-cae3-4501-b987-8c7218dcb90d` 的保存 binary SHA 為 `d0ded4278b55eee35bfa02c7ec6ec62fba89fdb757167e2961ed69da6fb44bfb`，**147** 份保存來源與 T0 覆核時現況一致。原第 39 項先以 `1245382c-de73-42cc-98b7-f71418c6fcb0` 完成原生新增、修改、清空、重建、保存及新程序重開；再以 `9f32d1c9-dff5-4c1c-a592-620eb600c1ce` 重跑原來的 **64 個 ID**，順序、固定 operation recipe 及 17,957 項分母均未改。此完整重跑建立 PID **69482**／window **46124**、**9,315** 筆命令，重開 PID **69567**／window **47308**、**1,164** 筆命令；兩階段 host exit 0、失敗清單及 source drift 均空。

[T0 修正重跑覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog39-and-first64-repaired-t0-observations.json)獨立確認 **64／64 operatedSaved、64／64 fresh pass**：工作檔、committed revision 與新程序讀回 SHA 一致；結構順序、presence、數字詞素及字串 codepoints 符合原比較契約；64 份分支 journal 的 payload SHA、文件／revision 身分及恢復位置相符。**560** 個原生 diff 可重建，**6** 組完整選單從當時非秘密來源及固定 policy 獨立投影後精確相等，涵蓋 outbound、network_namespace 與 dns_server；四個 DNS consumer 均保留合法 `0` 候選。這是原生操作與保存資料通過，不是 schema 或核心可執行性通過。

本次 **148 份 layout／5,092 次控制項**水平幾何無缺失，**47** 次垂直部分可見依 viewport 記錄。完整 **148 PNG／143 組不同 bytes** 的視覺 QA 仍在進行；T0 已直接檢視其中 **6 張／5 組 bytes**，逐張區分「引用已選、尚待套入」、「清空後待重建」及「保存後新程序重開」，沒有把 closed picker 推定成全部候選或把 pending union 推定為 schema 通過。原失敗 `7bc4cb7b` 與診斷失敗 `82c52859` 仍保留，兩者不會被改寫成成功。

另對原 `c845a103`／`b1c92394` 的完整 304 樣例增加 **54 張**原始 fresh 圖直接檢視，分為[第一批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh27-visual-t0-observations.json)與[第二批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-next27-visual-t0-observations.json)。54 張彼此及與先前八張 T0 圖片均無 bytes 重複；每張都按原 image-map 核對 exact SHA，逐一記錄 pointer／context、值、遮罩與可見 viewport。此部分累計 62 張 T0 直接檢視不代表 1,585 張全部 QA 完成，亦不把舊 build 的畫面／runtime 證據轉移到新 build。

本節更新有限已測結果，完整 17,957 IDs／contexts、589 資源角色、892 引用位置、F01–F08、S3–S7 與 R01–R13 的未完成項仍保持。未對個人配置、helper、系統代理、DNS 或路由作接管操作。

### 原清單第 65–256 項的原生資料驗收

沿用修正 build `ab2fea0a-cae3-4501-b987-8c7218dcb90d`，原生執行 `d91cae9c-17eb-438c-84c5-b38c48bce20e` 完成原清單第 **65–256 項**，沒有排除、替換或重排 ID。[T0 獨立資料覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next192-native-data-t0-observations.json)確認 **192／192 operatedSaved、192／192 fresh pass**，並與前 64 項核對成原清單連續 **1–256**；17,957 項總範圍不變。此執行建立 PID **69851**／window **47514**、**27,511** 筆原生命令；新程序重開 PID **70115**／window **50623**、**3,686** 筆命令。兩階段 host exit 0，語意失敗及 source drift 均空，**147** 份保存來源與覆核時現況一致。

192 份工作檔、committed revision、新程序來源與分支 journal 均逐項核對，原始 operation recipe、結構順序、presence、數字詞素及字串 codepoints 保持。[同一覆核報告](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next192-native-data-t0-observations.json)獨立重建 **1,819** 個原生 diff，並從當時來源及不可變 consumer policy 投影核對 **8** 組完整有序候選清單。其中 **20** 個遮罩 diff 只使用原固定非秘密測試字串，以及已核對原生 driver 的空字串／布林初始化值，且重建結果須唯一符合隨後原生 commit 的完整來源 SHA；沒有以畫面的「已遮罩」字面值代替實際來源，也沒有讀取真實私鑰。最初未處理遮罩的覆核方法在寫入報告前停止，修正覆核方法後才完成全部比對；這不是產品失敗或降低驗收條件。

此執行的 **425 份 layout／14,565 次控制項**水平幾何無缺失，**100** 次垂直 viewport partial 保留記錄；**441 PNG／430 組不同 bytes** 的完整視覺 QA 仍未驗證。資料與原生動作鏈的有限通過，不代表 schema、核心可執行性或整項 F01–F08 通過。

原 `c845a103`／`b1c92394` 的 304 樣例另完成[第三批 27 張 fresh 圖直接檢視](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-third27-visual-t0-observations.json)，涵蓋 DNS 與 API 服務、時間精度、引用及非秘密測試值的遮罩／顯示／再遮罩。27 張按完整 image-map 核對 exact bytes／SHA，與先前 62 張 T0 圖片無重複；累計 **89 張** T0 直接檢視只涵蓋各圖實際可見範圍。1,585 張完整 QA 仍在進行，技術文案與大面積留白未被接受為最終產品介面，舊 build 證據也不轉移到新 build。

完整 17,957 項操作、589 資源角色、892 引用位置，以及 F01–F08、S3–S7、R01–R13 的未完成項繼續保留；本節沒有修改主方案或整項驗收狀態。


### 原首 64 項完整畫面覆核與原 304 樣例新增 45 張觀察

前述「首 64 項完整視覺 QA 尚在進行」已由同一 `9f32d1c9` 執行的[完整視覺覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-first64-complete-visual-t0-observations.json)補齊。全部 **148 PNG／143 組不同 bytes** 與原始目錄、圖片清單、逐圖記錄及既有原生資料覆核一致：A 直接檢視 **137 張**，T0 既有直接觀察 **2 張**，另 **5 張**與已直接檢視的先前通過圖片完全同 bytes，**4 張**與本批已直接檢視圖片完全同 bytes。T0 逐一核對 137 個實際 App imageView 事件與檔案路徑、全部 148 條畫面觀察、兩種 exact-byte 沿用關係，以及 **1,202** 個去重後 artifact pins；**147** 份保存來源與現況仍相符。

此結果關閉原清單 **1–64** 在本次原生 host 的有限畫面覆核，連同既有 64 保存／64 新程序重開資料鏈，保留「明確空字串、空物件、空陣列、false、0」與省略值的差異。**47** 次垂直 viewport partial、未展開選單與畫面外內容仍按各圖限制記錄。技術 category／node／source／branch 文案、星號標題及大面積留白仍是 F08 待完成的產品介面工作；physical Desktop 操作、核心執行與整項 R 驗收尚未完成。原失敗與第 39 項修正證據保持。

原 `c845a103`／`b1c92394` 的 304 樣例另完成[第四批 18 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-fourth18-visual-t0-observations.json)及[第五批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-fifth27-visual-t0-observations.json)原始 fresh 圖直接檢視。新增 **45 張**與先前 89 張無 bytes 重複；累計 **134 組** T0 直接觀察均可對應完整 image-map。各圖保存 pointer／context、值、引用、時間詞素及遮罩的實際可見觀察與限制；合成的 key／certificate 字串不是實際私鑰或憑證。完整 **1,585 張** QA 仍在進行，舊 build 的畫面不轉作新 build 執行證據。

第 **257–768** 項沿原固定清單以 `37f0982b-2836-42fc-a830-ed8bc5ced37c` 持續執行；本節不把中途產生的結果列當成完成驗收。已獨立驗收的原生資料範圍仍是連續 **1–256**，其中 **1–64** 補齊上述有限畫面覆核。完整 17,957 項、589 資源角色、892 引用位置、F01–F08、S3–S7 與 R01–R13 的必要範圍保持。


### 原 304 樣例第六、七批共 54 張 fresh 畫面覆核

原 `c845a103`／`b1c92394` 執行新增[第六批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-sixth27-visual-t0-observations.json)及[第七批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-seventh27-visual-t0-observations.json)原始 **2560×1600** fresh 圖逐張直接檢視。兩批合計覆蓋 image-map indices **1368–1421**，54 組不同 bytes 與先前 134 組均無重複；累計 **188 組** T0 直接觀察。每張實際檔案的 bytes／SHA、固定 image-map 對應及逐圖觀察均已核對並讀回。

新增畫面涵蓋 SSH、Tor、Trojan、TUIC、URLTest、VLESS、VMess、OpenConnect 與 OpenVPN-client 的已測欄位：選取 pointer／context、明確 false／0、時間字串、列舉與引用，以及合成非秘密測試值的遮罩／明確顯示／再遮罩。各圖的可見值、控制狀態和 viewport 限制分別記錄；未展開選單與畫面外內容不推定，合成 key／certificate／UUID 不作實際認證或核心執行證據。

本批通過範圍限於這 54 張原生 host 畫面實際可見內容；完整 **1,585 PNG** 的 QA 仍在進行，技術文案與大面積留白仍待 F08 產品介面工作。舊 build 畫面不轉作新 build runtime；第 257–768 項仍須完整原生操作、保存、新程序重開及相應畫面驗收，不能以中途結果列計作通過。完整 17,957 IDs／contexts、589 資源角色、892 引用位置、F01–F08、S3–S7 與 R01–R13 的必要範圍及整項狀態保持。


### 原清單第 257–768 項的原生資料驗收與新增 54 張畫面

前述執行中狀態現由同一 `37f0982b-2836-42fc-a830-ed8bc5ced37c` 的完整紀錄補齊，仍使用 `ab2fea0a` 保存 binary。[T0 獨立覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-native-data-t0-observations.json)確認原第 **257–768 項**的 **512／512 operatedSaved、512／512 fresh pass**，逐項核對原 ID／recipe、工作檔、committed revision、新程序來源與分支 journal；與既有兩批串接後，已覆核的原生資料範圍為原清單連續 **1–768**。建立 PID **70401**／window **51260**、**77,934** 筆原生命令；新程序 PID **72724**／window **51263**、**9,738** 筆命令。兩份 terminal receipts 一致、host exit 0、語意失敗及 source drift 均空，**147** 份保存來源與覆核前後現況相符。

本批獨立重建 **4,981** 個原生 diff，包括 **13** 個 occurrence 的 **46** 個遮罩 diff；另核對 **76** 個引用前置目標及 **38** 組完整有序候選（outbound 8、dns_server 24、network_namespace 5、resolved_service 1）。初次 T0 方法在 OpenConnect 前置目標的 password diff 中止，因只納入主案例 recipe、漏了原固定 target profile 的非秘密 placeholder；未寫入通過報告。修正後逐一核對前置 profile、primitive steps 與完整 native command sequence，再讓其中 **6** 個遮罩 diff 使用對應固定輸入，所有重建仍須唯一符合實際原生 commit SHA。原輸入、操作、policy、比較契約及失敗證據保持；此為覆核方法補足，沒有依結果放寬產品預期。

**1,177** 份 layout／**40,568** 次可見控制項重算無水平缺失，**316** 次垂直 viewport partial 保留記錄。本批 **1,209 PNG／1,169 組不同 bytes** 的完整視覺 QA 尚未驗證；資料及原生動作鏈通過不代表 schema、核心可執行性、physical Desktop 或最終產品外觀通過。

原 `c845a103`／`b1c92394` 的 304 樣例另完成[第八批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-eighth27-visual-t0-observations.json)及[第九批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-ninth27-visual-t0-observations.json)原始 **2560×1600** fresh 圖直接檢視；新增 **54 組**與先前 188 組無 bytes 重複，累計 **242 組** T0 直接觀察。新增圖涵蓋 AnyTLS、Block、Bridge、Direct、HTTP、Hysteria／Hysteria2、Naive、Selector、Shadowsocks、ShadowTLS、SOCKS 的已測欄位；逐圖記錄 pointer／context、明確 false、空物件、時間詞素、引用與非秘密值遮罩。原 image-map、實際 bytes／SHA 及觀察均相符，只接受各圖實際可見範圍。

完整 304 批次的 **1,585 張** QA 與上述新批次畫面仍待補齊；技術文案及大面積留白繼續列為 F08 產品介面工作。首 64 項既有有限完整畫面覆核保持，不將舊 build 畫面轉作新 build runtime。全部 **17,957 IDs／contexts、589 資源角色、892 引用位置**，以及 F01–F08、S3–S7、R01–R13、核心／helper／TUN／簽署與日常版門檻不變；本次沒有宣告整項完成。


### 原 304 樣例第十、十一批共 54 張 fresh 畫面覆核

原 `c845a103`／`b1c92394` 執行新增[第十批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-tenth27-visual-t0-observations.json)及[第十一批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-eleventh27-visual-t0-observations.json)原始 **2560×1600** PNG 逐張直接檢視。兩批覆蓋 image-map indices **1274–1300** 與 **1239–1251、1256–1264、1269–1273**；54 組不同 bytes 與先前 242 組無重複，累計 **296 組** T0 直接觀察。固定 image-map、實際檔案 bytes／SHA 及逐圖觀察均相符。

新增證據包括 SOCKS `Password` 的明確顯示／重新遮罩、Trojan／TUIC 合成非秘密 key 值的遮罩／顯示／重新遮罩、TUN 基本與進階樣例的 `auto_route=false`、時間字串與引用。各圖保留選取 pointer／context、可見值和 viewport 邊界。**image 1242** 是既有 lowercase-user schema 負向樣例：本圖僅顯示新程序的父物件，未顯示子欄位名稱或驗證錯誤，不能據此宣告該差異已修復；合成 key／certificate 也不構成真實資源或認證證據。

本次通過範圍限於新增 54 張的實際可見內容；完整 **1,585 PNG** 的 QA 仍在進行，技術文案與大面積留白繼續列為 F08 產品介面工作。原清單第 **769–1792** 項已沿保存的 `ab2fea0a` binary，以 `26abc0c6-de37-4a91-9644-bb40ad93a921` 執行 1,024 筆新批次；本節保存時尚無完整 terminal receipts 與 fresh-process 結果，不計入通過。已獨立驗收的原生資料仍限於連續 **1–768**，首 64 項既有有限完整畫面覆核保持。全部 **17,957 IDs／contexts、589 資源角色、892 引用位置**，以及 F01–F08、S3–S7、R01–R13 和主方案實機門檻保持；未宣告整項完成。


### 原 304 樣例第十二、十三批共 54 張 fresh 畫面覆核

原 `c845a103`／`b1c92394` 執行新增[第十二批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-twelfth27-visual-t0-observations.json)及[第十三批 27 張](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-thirteenth27-visual-t0-observations.json)原始 **2560×1600** PNG 逐張直接檢視。兩批覆蓋 image-map indices **1198–1205、1214–1231、1238** 與 **1163–1171、1176–1182、1187–1197**；新增 54 組不同 bytes 與先前 296 組無重複，累計 **350 組** T0 直接觀察。已核對固定 image-map、實際檔案 bytes／SHA、每張觀察及既有報告鏈。

本輪補足 HTTP、Hysteria／Hysteria2、Mixed、Naive、Redirect、Shadowsocks、ShadowTLS、SOCKS 已測欄位的可見內容，逐圖保留時間詞素、引用、列舉值、合成非秘密值的遮罩狀態與 viewport 限制。Hysteria2 的 `realm/http_client/connect_timeout` 與其他 TLS certificate-provider 路徑分開核對；`bbr_profile=standard` 的列舉及文字值一致。**image 1194** 僅顯示 Mixed 已知 lowercase-user schema 負向樣例的父物件，子鍵名稱與錯誤訊息未出現在此圖；同批 uppercase `Password` 的遮罩／顯示／重新遮罩正常不代表大小寫差異已修復。畫面外的控制項、核心執行與真實認證未由圖片推定。

本次通過限於這 54 張的實際可見範圍；完整 **1,585 PNG** QA 仍在進行，技術文案與大面積留白保持為 F08 未完成工作。第 **769–1792** 項的 1,024 筆批次沿原 `26abc0c6-de37-4a91-9644-bb40ad93a921` 原生 host 持續執行；本節保存前已再次直接確認同一 PID 73363 屬於該 run，尚缺完整 terminal receipts 與 fresh-process 結果，中途列不計入通過。原生資料的獨立驗收範圍維持 **1–768**；全部 **17,957 IDs／contexts、589 資源角色、892 引用位置**、F01–F08、S3–S7、R01–R13 與實機門檻保持，未宣告 v3 完成。


### 原 304 樣例第十四批 21 張與 fresh 階段 447 張像素證據對應

原 `c845a103`／`b1c92394` 執行新增[第十四批 21 張直接觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh-fourteenth21-visual-t0-observations.json)，覆蓋 indices **1138–1141、1146–1162**；均逐張檢視原始 **2560×1600** PNG，實際 bytes／SHA 與固定 image-map 相符，與先前 350 組 T0 圖片無重複。新增 AnyTLS、Cloudflared、Direct、HTTP 的時間單位、數值、引用、合成非秘密值遮罩及欄位路徑證據；累計 **371 組** T0 直接觀察，其中 **367 組屬於 fresh 階段，4 組屬於建立階段**。

本次另完成[fresh 階段 447 張的完整像素證據對應覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-fresh447-pixel-coverage-t0-observations.json)：**367 張**有 T0 原尺寸直接觀察；**13 張**與先前已通過的 Snell 圖片逐 bytes 完全相同，並核對舊 input、逐圖 observations 及 receipt；**67 張**與本批已覆核代表圖逐 bytes 相同。447 張共有 **380 組不同 SHA**，無未對應圖片。13 張沿用的是先前工具以 **1996×1248** 顯示的 2560×1600 原圖判讀，未宣稱重新原尺寸檢視；重用僅限相同像素，不轉移 build、程序、案例操作或執行結果。

**image 1160** 僅顯示 HTTP 已知 lowercase-user schema 負向樣例的父物件，未顯示子鍵名稱或錯誤訊息；uppercase `Password` 遮罩正常不代表命名衝突修復。各圖原有 viewport 限制、技術文案與大面積留白保持，F08 最終產品介面仍未完成。這次補齊的是 **447 張 cached fresh 圖的有限像素證據**；完整 1,585 張還包含 **1,138 張建立階段圖片**，其 QA 仍在進行，未宣告整批、全部表單或最終視覺驗收通過。

原第 **769–1792** 項的 1,024 筆批次仍沿 `26abc0c6-de37-4a91-9644-bb40ad93a921` 執行；本輪直接程序查詢確認 PID **73363**／PPID **73362** 對應該 run 的原生 host。保存本節時仍缺完整 terminal receipts 及 fresh-process 結果，中途列不列為通過；原生資料獨立驗收範圍維持 **1–768**。全部 **17,957 IDs／contexts、589 資源角色、892 引用位置**、C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 與主方案實機門檻保持，未宣告 v3 完成。


### 原 304 樣例建立階段新增 27 張畫面覆核

原 `c845a103`／`b1c92394` 執行新增[建立階段 27 張直接觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-first27-visual-t0-observations.json)，逐張檢視原始 **2560×1600** PNG，並核對固定 image-map、實際 bytes／SHA 與既有報告鏈。27 組均未與先前 371 組 T0 圖片重複，累計 **398 組**直接觀察，其中 fresh 367、建立階段 31；既有 fresh 447 張的有限像素證據對應保持。

本批覆蓋 ACME、Cloudflare Origin CA、Tailscale 的 provider／HTTP consumer 建立畫面，記錄合成值遮罩、憑證文字、`7.500s`、引用候選、未建立欄位的父層提示與停用控制，以及材料與核心未驗證診斷。Tailscale 負向樣例在欄位頁標示缺失／型別不符，驗證頁顯示 `forms.sourceReferenceTargetUnresolved`；這是負向案例的可見狀態，未據此宣告可套用。各圖保留 viewport 限制，未由截圖推定點擊、保存、來源正確性或實際連線結果。

**新增 F08 待修：images 1123／1129** 的 Tailscale endpoint 搜尋提示仍寫 `outbound`，同畫面的來源限制則指向 `endpoints` 中 `type=tailscale`；已交回原 T1-A 修正文案，來源契約不得因此放寬。HTTP uppercase `Password` 顯示／遮罩不代表已知 lowercase-user schema 衝突已修復，技術文案、大面積留白與完整 1,585 張 QA 仍未通過最終驗收。

本節保存前直接確認原 `26abc0c6-de37-4a91-9644-bb40ad93a921` 的 PID **73363**／PPID **73362** 仍為同一隔離 native host；`registry-results.json` 讀取時有 **251 筆暫存列**，尚缺完整 terminal receipts 與 fresh-process 結果，因此第 769–1792 項仍未驗證，原生資料獨立驗收維持 **1–768**。全部 17,957 IDs／contexts、589 資源角色、892 引用位置，C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 及主方案實機門檻保持，未宣告 v3 完成。


### 原 304 樣例建立階段第二批 27 張畫面覆核

新增[建立階段第二批 27 張直接觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-second27-visual-t0-observations.json)：逐張檢視原始 **2560×1600** PNG，核對固定 image-map、實際 bytes／SHA、完整報告鏈及先前 398 組排除清單。27 組均無重複，T0 累計 **425 組**直接觀察（fresh 367、建立階段 58）；既有 fresh 447 張有限像素證據對應保持。

本批覆蓋 SSM-API 的合成 TLS 假 key 遮罩／揭露與材料診斷、USB/IP Client／Server 的明確空陣列、時間及進階欄位，以及 ACME 資料目錄、合成 certificate、`7.500s` 和 `account_key` 遮罩／揭露。可見路徑、node／occurrence 及型別分支一致，未見新增水平裁切或選取錯位；所有診斷畫面仍明示 `coreChecked=false / canApply=false`。空容器重設、目錄選擇、診斷定位等按鈕的可見狀態不等於操作驗收，各圖保留未展開與視窗外內容限制。

**F08 仍未通過**：技術來源文字、owner／type／context 說明、留白，以及前批 Tailscale endpoint 的 outbound 搜尋提示均未由這批修復；既有 lowercase-user schema 衝突亦保持未完成。這次只增加固定圖片的可見證據，完整 1,585 張 QA 及最終產品介面仍待完成。

原 `26abc0c6-de37-4a91-9644-bb40ad93a921` 批次直接程序查詢仍對應 PID **73363**／PPID **73362** 的隔離 native host；`registry-results.json` 本輪讀取為 **341 筆暫存列**，保存本節時仍無完整 terminal receipts 與 fresh-process 結果，第 769–1792 項尚未驗證。原生資料獨立驗收維持 **1–768**；全部 17,957 IDs／contexts、589 資源角色、892 引用位置，C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 及主方案實機門檻不變。


### 原 304 樣例建立階段第三批 27 張覆核與搜尋提示定位

新增[建立階段第三批 27 張直接觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-third27-visual-t0-observations.json)：逐張檢視原始 **2560×1600** PNG，重新核對固定 image-map、實際 bytes／SHA 與完整報告鏈。與先前 425 組均無重複，T0 累計 **452 組**直接觀察（fresh 367、建立階段 85）；fresh 447 張的既有有限像素證據對應保持。

本批包括 Hysteria REALM／OCM 的合成 token／假 key 遮罩、揭露、材料診斷與巢狀 ACME HTTP-client 時間欄位，OOM-killer 的時間欄位、Resolved 欄位與 service 引用，以及 SSM-API 的 servers map。可見欄位路徑、node／occurrence 與分支一致，未見新增水平裁切或定位錯誤。Resolved 的尚未建立欄位清楚顯示最近既有父層並停用結構操作；引用診斷把來源集合／型別符合與 `coreChecked=false / canApply=false` 分開。第 1057 張未顯示單位輔助、第 1057／1058 張另有 schema 分支選擇器，僅記錄可見差異，不推定為已確認的編輯或 schema 失敗。各圖保留未展開、視窗外內容及未直接操作按鈕的證據限制。

另完成[Tailscale 搜尋提示的唯讀源碼定位](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-reference-search-label-t0-observations.json)：搜尋提示取自內部 `namespace`，而實際候選另外依 `collection`／`requiredType` 篩選，因此已觀察到的 `/endpoints`、`type=tailscale` 欄位會顯示 outbound。21 條來源限定政策中有 20 條潛在文案影響（18 條 Tailscale、OpenConnect 與 OpenVPN client 各 1 條）；直接圖片證據仍只限前批 1123／1129 的同一欄位，不能把 20 條均列為已觀察失敗。已交 T1-A 準備僅改顯示文字的最小修正，保留引用 namespace、候選與重複檢查契約；**尚未驗證修復**，待安全建置窗口及新建置的正／負 GUI 證據。

**F08 仍未通過**：原生名稱／`{key}`、技術來源註記、owner／type／context 說明、搜尋留白及前批 Tailscale 提示問題仍待整理；lowercase-user schema 衝突亦未由這批圖片解決。本次未將固定圖片覆核提升為按鈕操作、真實材料或執行能力驗收。

原 `26abc0c6-de37-4a91-9644-bb40ad93a921` 隔離 native host 經直接程序查詢仍為 PID **73363**／PPID **73362**（本輪查詢 elapsed `01:31:12`）；隨後實際讀取 `registry-results.json` 為 **400 筆暫存列**，完整 receipt 與 fresh-process 結果當時均不存在。第 769–1792 項仍未驗證，沿用同一 run；原生資料獨立驗收維持 **1–768**。完整 1,585 張 QA、全部 17,957 IDs／contexts、589 資源角色、892 引用位置，以及 C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 與主方案實機門檻保持。


### 原 304 樣例建立階段第四批 54 張畫面覆核

新增[建立階段第四批 54 張直接觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-fourth54-visual-t0-observations.json)：逐張檢視原始 **2560×1600** PNG，核對實際 bytes／SHA、PNG 尺寸、固定 image-map 與完整既有報告鏈。54 組均未與先前 452 組重複，T0 累計 **506 組**直接原圖觀察（fresh 367、建立階段 139）；既有 fresh 447 張的有限像素證據對應保持。

本批涵蓋 DNS 時間、TLS certificate 與 domain_resolver 引用，API、CCM、DERP 服務的合成敏感欄位、TLS 假 key、巢狀時間及進階欄位，以及 Hysteria REALM 的 token／假 key 遮罩與明確揭露。可見欄位／選取位置一致，未見新增水平裁切、遮罩洩漏或把核心未驗證誤報為已驗證。尚未建立的引用欄位明示最近既有父層、待預覽輸入與未保存狀態；已保存畫面和草稿分開記錄。合成假 key 明確揭露時陣列摘要仍遮罩，未讀取真實私鑰。

每張保留未展開來源、畫面外診斷及未直接操作按鈕的限制。**F08 仍未通過**：技術文案、原生欄名與搜尋留白待整理；Tailscale 搜尋提示仍未驗證修復，已知 lowercase-user schema 衝突也未由本批解決。圖片只支持對應可見狀態，不能提升實際材料、核心、網路或完整表單操作驗收。

本輪再次直接查詢原 `26abc0c6-de37-4a91-9644-bb40ad93a921` 隔離 native host，PID **73363**／PPID **73362**、elapsed `01:54:09` 與執行檔相符；同輪讀取 `registry-results.json` 為 **405 筆暫存列**，完整 receipts 與 fresh-process 結果當時仍不存在。第 769–1792 項仍未驗證，沿用原 run；原生資料獨立驗收保持 **1–768**。完整 1,585 張 QA、全部 17,957 IDs／contexts、589 資源角色、892 引用位置，以及 C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 與主方案實機門檻保持。


### 原 304 樣例建立階段第五批 54 張 DNS 畫面覆核

新增[建立階段第五批 54 張直接觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-creation-fifth54-visual-t0-observations.json)：逐張檢視原始 **2560×1600** PNG，核對實際 bytes／SHA、PNG 尺寸、固定 image-map 與前序報告鏈。54 組均未與先前 506 組重複，T0 累計 **560 組**直接原圖觀察（fresh 367、建立階段 193）；既有 fresh 447 張的有限像素證據對應保持。

本批涵蓋 local、mDNS、OpenConnect、OpenVPN、QUIC、resolved、Tailscale 與 TCP DNS 的布林、文字、時間、TLS 合成 certificate 及引用畫面。可見表單／實際欄位／選取位置一致，未見新增水平裁切、不可讀測試值或把核心未驗證誤報為已驗證。尚未建立的引用欄位明示最近既有父層，停用儲存與結構操作並顯示待預覽輸入；來源診斷把限定集合／型別與一般 schema 結果分開，保留 `coreChecked=false / canApply=false`。TCP 基本時間為 5s，Dial 時間為 7.500s，依各張狀態分別記錄。

各張保留畫面外診斷、未展開來源及未直接操作按鈕的限制。**F08 仍未通過**：原生欄名、萬用字元標題、技術註記與搜尋留白待整理。端點搜尋已有文字的畫面沒有顯示空白提示，不能證明既有 Tailscale 提示已修復；lowercase-user schema 衝突也未由本批解決。圖片不提升平台支援、實際材料、核心、DNS／VPN 或完整表單操作驗收。

本輪直接讀取原 `26abc0c6-de37-4a91-9644-bb40ad93a921` 的 `registry-results.json` 為 **476 筆暫存列**，完整 receipts 與 fresh-process 結果當時仍不存在；其後直接程序查詢確認 PID **73363**／PPID **73362**、elapsed `02:15:45` 與原隔離 native host 執行檔相符。第 769–1792 項仍未驗證，沿用同一 run；原生資料獨立驗收保持 **1–768**。完整 1,585 張 QA、全部 17,957 IDs／contexts、589 資源角色、892 引用位置，以及 C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 與主方案實機門檻保持。


### 原 304 樣例全 1,585 張圖片覆核對應完成，已知問題保留

[T0 完整獨立覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/registry-full304-complete-visual-t0-observations.json)已核對[實作任務的有限範圍完成紀錄](../evidence/v3-s2-forms-1/visual-audits/9b627b6d-f6db-4bd1-9024-2930d831bc37/completion-scoped-coverage-with-open-findings.json)：原固定 304 樣例的 **1,585 張** cached native-host PNG（建立階段 1,138、新程序 447）全部有可追查觀察，涵蓋 **1,160 組**不同圖片 bytes，沒有未對應圖片。這完成本批圖片證據覆蓋；已知產品問題保持未通過。

固定 map 的分類為 **1,132 張須直接觀察的代表圖**（T1-A 573、匯入 T0 559）、**417 張當批完全相同圖片**及 **36 張沿用已通過原圖**。T0 逐檔核對 PNG 實際 bytes／SHA、2560×1600 尺寸、目錄完整集合及代表圖 byte equality；573 張 T1-A 代表圖逐一對應到實際 imageView 事件。559 筆匯入觀察及各張限制與 20 份 T0 原始報告一致；417 筆保留完整代表圖觀察與逐圖或來源整體限制。36 筆舊 Snell 來源、input／receipt／JSONL 已核對，保留原工具 1996×1248 顯示尺寸與可見範圍限制，不轉移舊程序／核心行為。原 T0 **560 組**直接觀察中，一組 Snell bytes 同時對應 map 224／226／227，已列在沿用分類；不能另加到圖片或代表圖總數。

本次核對 **3,201 份**檔案身分與證據對應，包含先前原生資料驗收及 1,397 份既有版面紀錄。後者涵蓋 45,902 個可見控制項，水平缺口為 0，仍有 411 個垂直捲動部分可見控制項；畫面外與未展開內容不計完整可見。原 304 建置的 146 份來源中，145 份仍相同；後來已授權修正的 `CatalogReferenceDriver.swift` 有精確舊檔備份，新增 `CatalogReferenceOracle.swift` 及目前原生批次的 147 份來源也符合固定建置。圖片仍歸屬原保存 binary，不把後續 driver 修復當成新建置介面證據。

**S2-FORMS-1 的 F08 仍未通過**：Tailscale endpoint-reference 搜尋提示在 map 1123／1129 仍使用 outbound 文案，修復後新 build 的正／負向 GUI 驗證尚待完成；原生欄名、萬用字元、分支／來源技術註記與搜尋留白仍待整理。四個 lowercase-user `doesNotConform` 案例保留，未因圖片對應完成改判通過。既有 47 案／52 個新增字串 token 的 slash escaping 差異，仍依原字元碼點契約與原生資料報告判讀，不宣稱 raw spelling 全同。這次收尾沒有新增直接看圖次數，也沒有執行前景 Desktop、真核心或系統接管操作。

本輪讀取原 `26abc0c6-de37-4a91-9644-bb40ad93a921` 的 `registry-results.json` 為 **614 筆暫存列**，完整 receipts 與 fresh-process 結果當時不存在；其後直接程序查詢確認 PID **73363**／PPID **73362**、elapsed `02:40:52` 與原隔離 host 執行檔相符。第 769–1792 項仍未驗證，沿用原程序；原生資料獨立驗收保持 **1–768**，實作任務續做 192 組畫面覆核。全部 17,957 IDs／contexts、589 資源角色、892 引用位置，以及 C01–C16、O01–O07、完整 F01–F08、S3–S7、R01–R13、helper／TUN／簽署／效能與 72 小時／7 日門檻保持。


### 第 65–256 項批次新增 81 張原圖直接覆核

[81 張逐圖觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next192-first81-visual-t0-observations.json)完成原 `d91cae9c` run 的保留範圍：map 358–440 排除 401、424，建立階段 **43 張**、fresh **38 張**，全部直接檢視原始 **2560×1600** PNG。已核對 81 組不同 bytes／SHA／尺寸、固定 image-map、既有原生資料對應及 92 個來源檔 pin；與先前 304 批次圖片無相同 SHA，寫報告時與 T1-A 的 104 筆 QA 無重疊。192 項整批的 **441 張／430 組不同 bytes** 視覺覆核仍在進行，81 張不能代表全批完成。

可見範圍涵蓋 h3 headers、hosts path／predefined、未知欄位邊界與 HTTPS 進階欄位／引用。可見表單與 inspector 定位一致，保存及 fresh 的 `false`、`0`、文字、清單與 `1s` 狀態相符；待預覽引用與已保存值分開記錄，缺席欄位明示最近既有父層並停用對應結構操作。各張保留未展開來源、垂直部分可見、畫面外內容及未直接操作控制項的限制；原生動作／取消／保存正確性仍歸屬[先前 192 項獨立資料驗收](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next192-native-data-t0-observations.json)。**F08 與四個 lowercase-user schema 衝突仍未通過**；本批沒有提升真核心、平台能力、physical Desktop 或系統接管證據。

同輪讀取原 `26abc0c6-de37-4a91-9644-bb40ad93a921` 的 registry 為 **812 筆暫存列**；完整 receipt、fresh receipt 與 fresh 結果當時不存在。直接程序查詢仍為 PID **73363**／PPID **73362**、elapsed `03:07:51`，執行檔歸屬原隔離 host。第 769–1792 項保持未驗證，原生資料獨立驗收仍為 **1–768**；完整主方案與前節未達門檻不變。


### 第 65–256 項批次再補 81 張原圖，前組觀察已完整匯入

[第二組逐圖覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next192-second81-visual-t0-observations.json)完成 map **277–357**：**42 creation、39 fresh**，共 81 張不同 bytes 的原始 **2560×1600** 圖片。已逐檔核對固定 map、PNG bytes／SHA／尺寸、原生資料對應與 **94 份來源檔 pin**，並完整讀回報告；與第一組 81 張、先前 full304 圖片及報告時 QA 的 265 列均無本組重疊。第一組 81 張已由單一寫入者匯入 QA，全部 observation、frameLimitations、圖片與報告來源 SHA 經 T0 核對一致；本組交回後待整合，整批 **441 張／430 組不同 bytes** 尚未完成視覺驗收。

本組涵蓋 TLS、ECH、uTLS、Reality 與 h3 headers。可見的表單／實際位置／inspector 相符，保存與 fresh 的文字、布林、空物件及分支狀態未見新增錯配；未知欄位邊界明示所屬物件並停用對應結構操作。逐張保留畫面外內容、垂直裁切、未展開來源及未直接操作控制項的限制。合成文字與僅記錄位置的 fixture 不證明有效 TLS／ECH／Reality 材料、實際網路或平台支援。**F08 與四個 lowercase-user schema 衝突仍未通過**，Tailscale 搜尋提示的新建置修復也尚未取得對應 GUI 證據。

本次查核原 `26abc0c6` run 時有 **956 筆暫存列**，完整及 fresh receipts／fresh 結果仍不存在；直接程序查詢確認 PID **73363**／PPID **73362**、elapsed `03:32:19` 為原隔離 host。第 769–1792 項維持未驗證，原生資料獨立驗收仍為 **1–768**。本次新增的是保存圖片的可見範圍證據；主方案全部功能、實機、核心／helper／TUN、效能與長時間驗收門檻保持。


### 第 65–256 項全部圖片完成覆核；原生資料驗收推進至第 1–1,792 項

[192 項整批圖片獨立覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next192-complete-visual-t0-observations.json)已核實原 `d91cae9c` run 的全部 **441 張**原始 2560×1600 PNG：237 creation、204 fresh，共 **430 組不同 bytes**，沒有未對應圖片。430 張代表圖由 T1-A 直接觀察 232 張、T0 直接觀察 198 張；另外 11 張僅在實際 bytes 完全相同時沿用當批代表圖觀察，不增加直接檢視次數。本輪新增的 [36 張逐圖紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next192-final36-visual-t0-observations.json)涵蓋 client_certificate、client_key 與 client_key_path 的文字、陣列、元素與遮罩狀態，全部為固定非秘密合成 fixture。

整批核對 **3,975 份**檔案 pin；232 筆 T1-A 記錄逐一對應實際 imageView 事件，198 筆 T0 記錄與三份原報告的觀察、逐圖限制及來源完全一致，11 筆重複圖保留完整代表觀察與限制。[單一寫入者收尾紀錄](../evidence/v3-s2-forms-1/visual-audits/0064d6ce-006f-4e7a-ae13-1a8bf40106f4/completion-scoped-coverage-with-open-findings.json)、原生程序／視窗、保存 binary 與 147 份保存來源均有對應；核查時目前來源也一致。既有 425 份版面紀錄涵蓋 14,565 個控制項，水平缺口 0，但 **100 個垂直部分可見控制項**及各張畫面外／未展開內容仍按原限制保留。此結果完成本批圖片證據覆蓋，**F08 仍未通過**。

原 `26abc0c6` 的建立與新程序重開現已結束。[新增 1,024 項原生資料獨立驗收](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next1024-native-data-t0-observations.json)逐案核對原 IDs **769–1792** 的 work／revision／fresh 精確 bytes、保存 SHA、順序敏感值、數字字面值、分支 journal、原生命令及完整引用候選。與前 768 項原 ID 精確銜接，累計原生資料驗收為 **1–1,792**。creation PID **73363**／window **51801**、fresh PID **79303**／window **51804**；使用相同保存 binary，147 份來源在審核前後無漂移，固定 recipes 與 reference policy 未變。

本次重建 **9,530 份原生 diff**，其中 92 份遮罩 diff 涉及 27 個 occurrence，16 份須依固定前置 profile 輸入核對；只使用明確的 NON_SECRET fixture 與固定結構探針，前段 bytes 和唯一實際 commit SHA 必須同時相符。90 個引用前置目標與 **45 組完整有序候選選單**通過；2,246 份版面紀錄的 77,465 個控制項水平缺口為 0，**519 個垂直部分可見控制項**保留限制。本批 **2,314 張／2,264 組不同 bytes** 尚未完成直接圖片覆核；先前 512 項批次的 1,209 張／1,169 組不同 bytes 也仍待整批圖片驗收。

T0 已完成上述有限範圍審核，解除其來源凍結需求；實作任務續接已識別的 F08 endpoint 引用呈現修正及新 build 正／負向 GUI 驗證。Tailscale 提示問題、原生／wildcard／branch／source 技術文案與搜尋留白，以及四個 lowercase-user schema 衝突仍保持未通過。保存圖片與原生資料通過不等於真核心、physical Desktop、helper／TUN／系統代理接管或日常版完成。全部 **17,957 IDs／contexts、589 資源角色、892 引用位置、C01–C16、O01–O07、F01–F08、S3–S7、R01–R13** 及主方案效能、簽署、72 小時／7 日驗收保持原範圍；按使用者要求繼續先完成介面與功能，再處理簽署。


### 引用搜尋提示修正：20 個端點案例與兩個補充案例

產品表單的私人 `referenceSearchPlaceholder` 現在依固定來源政策的 collection／requiredType 顯示 **Tailscale 端點、OpenConnect 端點、OpenVPN 用戶端端點或 Resolved 服務**；一般引用仍使用其既有 namespace 文案。這是呈現修正，沒有變更引用候選規則、公開 API、資料庫 schema 或系統網路設定。

[20 個端點案例的原生資料獨立驗收](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/reference-search-label-fixed-native-t0-observations.json)核實保存 build `01d7ddf4` 的 147 份來源、同一 binary、295 份精確 diff 與 136 組不同文件狀態。18 個 Tailscale、1 個 OpenConnect、1 個 OpenVPN 用戶端案例完成建立 first、修改 second、清除欄位、重新建立 first、儲存與新程序重開；work／revision／manifest／journal／fresh 結果相符。creation PID **80157**／window **52860**，fresh PID **80321**／window **52865**。三種端點型別各有實際 wrong-collection、wrong-type 及 duplicate-tag 前置資料；原生程式執行完整有序候選 guard，但此批沒有另存原生 `itemArray`，不把關閉中的選單圖片視為完整選單證據。

[20 張空白搜尋畫面](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/reference-search-label-scope20-visual-t0-observations.json)、[20 張新程序畫面](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/reference-search-label-fresh20-visual-t0-observations.json)及[40 張建立／修改畫面](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/reference-search-label-create-modify40-visual-t0-observations.json)已逐張檢視原始 **2560×1600** PNG，合計 **80 組不同 bytes**：T0 72 張、T1-A 8 張，後者已對應實際 imageView 事件。scope／fresh 的空白提示可見且符合端點型別；fresh 均顯示已保存的 first 值。建立／修改截圖是在選好候選、尚未提交時拍攝，不能宣稱已寫入候選值。另 20 張 recreate 圖與當批 create 圖的實際全檔 bytes 完全相同。[全 100 張獨立收尾核查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/reference-search-label-complete100-visual-t0-observations.json)現已完成：757 份檔案 pin 相符，72 筆 T0 完整觀察與限制、8 筆 T1-A 原圖事件、20 筆重複圖的完整代表觀察及各自 recreate 原生步驟均有對應，沒有未對應圖片，也沒有新增重複看圖次數。100 份版面紀錄涵蓋 3,496 個控制項，水平缺口 0，36 個垂直部分可見控制項保留限制。

40 張逐圖覆核另確認 **同型別重選造成空白暫存輸入**：20 張 modify 畫面中的文件仍保有 first，文字欄與狀態卻顯示空白／未設定。原生命令及私人 `kind` binding 相符：重選 string 仍呼叫 `stageOperationInput`，未附文字；UI 優先顯示新暫存輸入。這不是文件已遺失的證據，但屬於需修復的呈現／操作問題。私人 binding 已新增同型別直接返回的 guard；後續新建置的 OpenVPN DNS、Resolved 服務與一般 outbound 三案，已通過下節原生操作及 15 張圖片的有限驗證。舊畫面保留為失敗證據，不回填成新建置通過，也不據此推定所有欄位情境皆已驗證。

[Resolved 服務與一般 outbound 的兩案原生補充驗收](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/two-reference-presentations-native-t0-observations.json)使用獨立 build `21a4b7dd`／run `7ea120a3`。T0 核實 **148 份保存來源、377 份檔案 pin、20 次 diff 重建、4 份實際 NSTextField placeholder／完整 NSPopUpButton.itemArray 匯出**，以及兩案保存檔、commit／sync proof／表單 journal 和 fresh-process。creation PID **81589**／window **52898**、fresh PID **81608**／window **52902**；每次觀察前後皆無 pending input，來源未改。Resolved 的兩個候選排除錯誤服務型別與錯誤集合，一般出站的三個候選排除 DNS 集合；後者依既有政策包含 owner 自身，未以不完整前置文件宣稱核心可執行。[8 張原圖的完整覆核對應](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/two-reference-presentations-complete8-visual-t0-observations.json)也已完成：381 份 pin、8 筆 T1-A 實際 imageView 事件、完整逐圖觀察／限制及原生 render／程序／視窗／操作階段均相符；T0 沒有重複看圖。建立及 fresh 的空白提示、fresh 保存值可見；選取候選但未提交的兩張仍明示 pending input，不與零輸入取樣混用。281 個版面控制項水平缺口 0，3 個垂直部分可見控制項保留。

兩次補充測試早期失敗均保留：新 fixture 名稱未獲既有 loader allowlist 接受；觀察輔助程式重選 string 產生 pending input，導致第二案重開被正確拒絕。後續改用既有原生 New／Factory／tag 操作建立前置資料，觀察改為唯讀取樣並驗證零 pending input，沒有放寬產品載入或重開保護。相較原 20 案 build，補充 build 僅增改三個 preview driver 與 runner，產品表單來源相同；不同 build 的 runtime／圖片證據各自歸屬。

**F08 仍未通過，完整 v3 繼續實作。** 原生欄名、wildcard／branch／source 文案、搜尋留白與四個 lowercase-user schema 衝突仍開放；同型別重選修正僅接受下節三案的新建置證據，其餘欄位情境不因此視為已驗證。512 與 1,024 項批次完整圖片、全部 17,957 IDs／contexts、589 資源角色、892 引用位置、C01–C16、O01–O07、F01–F08、S3–S7、R01–R13 及核心／實機／helper／TUN／效能／72 小時／7 日門檻不縮減。此處接受隔離原生視窗與固定非秘密 fixture 的有限證據，不宣稱 physical Desktop 系統整合、網路接管或日常版可用；仍先做介面與功能，再處理簽署。


### 同型別重選修正：三案新建置驗證與舊批次 21 張原圖

私人 `kind` binding 在重選目前型別時直接返回，避免產生沒有文字的新暫存輸入。[三案新建置原生驗收](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/three-reference-kind-native-t0-observations.json)使用 build `851a09ca`／run `c9785d3d`，涵蓋 OpenVPN DNS 的 `/dns/servers/0/endpoint`、Resolved 的 `/dns/servers/0/service`、一般 outbound 的 `/outbounds/2/detour`。T0 核實 **149 份保存來源、397 份檔案 pin、24 份重建 diff、25 組不同文件狀態**；creation PID **82907**／window **52909**，fresh PID **82927**／window **52913**，兩程序使用同一保存 binary。相較前次兩案 build，差異為私人 binding、三個 preview driver 與 runner；沒有公開 API 或資料庫 schema 修改。

三案實際原生操作均確認：重選 string 不建立空白輸入；只選取 second 候選時，文件與文字欄仍保留 first；手動輸入 second 後再重選 string，暫存文字與 serial 不變。真正切到 number 再回 string 仍各建立一次編輯狀態，保留文字；明確提交 second 後，work／revision／manifest／sync proof／表單 journal 與 fresh-process 重開相符，重開後重選 string 仍為零 pending input。**12 份實際 NSTextField／NSPopUpButton 狀態匯出**保留文字、型別、查詢、完整候選與暫存狀態；完整候選數依序為 2／2／3。一般 outbound 仍依原政策包含 owner `kind-http`，這些非秘密前置文件不構成可供核心執行的完整配置。

[15 張原圖的完整獨立對應](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/three-reference-kind-complete15-visual-t0-observations.json)核實 **401 份 pin**、15 個 T1-A 實際 original imageView 事件及全部逐圖觀察／限制，T0 沒有增加直接看圖次數。15 組不同 bytes 分為 9 張 creation、6 張 fresh；目前值重選、second 候選未提交、文字編輯後切換型別、fresh 重選及保存重開五組各 3 張，沒有重複轉移或未對應圖。515 個控制項水平缺口 0，**8 個垂直部分可見控制項**維持限制；技術欄名與單一搜尋結果的大幅留白仍可見。[共用收尾核查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/three-reference-kind-shared-closure-t0.json)確認 T1-A 完整保留 T0 原生報告及 15 筆原觀察。原生報告本身不含直接像素驗收的限制，由上述獨立圖片報告補足，沒有改寫或重算舊報告。

[舊 512 案批次的 21 張原圖覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-first21-visual-t0-observations.json)新增 **21 張 T0 直接原圖觀察**，為 map indices 0–22 排除 8、13，共 7 個 occurrence、14 張 creation、7 張 fresh，21 組不同 bytes、0 重複轉移。86 份 pin 對應原建置、保存資料、原生 render／程序／視窗及各自操作階段；768 個控制項水平缺口 0，12 個垂直部分可見控制項保留。[共用 QA 匯入獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-first21-shared-import-t0.json)確認所有完整原紀錄、逐圖限制、nativeBinding 與全域 methods／accepted／notAccepted／openFindings 相同。全批仍為 **21／1,209 張已覆核、1,188 張未覆核**，共用 QA 保持 `inProgress`；此次匯入沒有新增看圖次數。舊圖 7、12、17 的空白暫存文字仍屬原建置失敗證據，不能用於證明本次修正。

早期誤將 `--help` 傳給不支援 help 的 `run_checks.py`，觸發預設 NativeFormsChecks 建置，於 SwiftPM sandbox manifest 初始化失敗；未執行表單測試。原 receipt／build log 與失敗分類保存在共用收尾核查中。後續明確指定的新 Preview build 與三案原生執行另有通過證據，不把早期失敗改判通過。

本節只接受三個修正案例與指定圖片／資料證據。**整體 F08、512 與 1,024 案的完整圖片覆蓋、主方案其餘 GUI／核心與系統整合驗收仍未完成**；上述完整 v3 範圍及先介面功能、後簽署的順序不變。保存的原生 NSWindow bitmap、檔案與操作證據均不提升為 physical Desktop、helper／TUN／系統網路接管或日常版證明。

### 搜尋清單留白修正與舊批次新增 19 筆圖片覆核

搜尋結果清單已依筆數調整高度，非空查詢無結果時顯示「找不到符合的欄位，請試用其他名稱或路徑。」。[修改前後獨立核查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/search-layout-native-and-six-pixels-t0.json)對應 baseline build `a3cc091e`／run `d21a0d99` 與 repaired build `937db479`／run `b611b9a6`；兩次各核對 150 份保存來源，149 份跨建置不變，唯一產品差異為 `TypedFormsView.swift` 的搜尋清單高度與零結果文案。原始 13 份非秘密 fixtures 與受保護 loader 不變；修正前／提議版／diff 與讀回均保留。

固定三個必要案例均通過：單筆與零結果清單從 **140 點降至 26 點，各收回 114 點**；多筆仍為 **140 點**，完整 252 筆結果順序由固定 catalog index 獨立推導並與原生結果對照，最後一筆可透過原生捲動及既有按鈕選取。兩次程序分別為 **84428／52922** 與 **84650／52928**（PID／window）；三次搜尋操作均保持原始 `{}\n` 與零 pending input；零結果及清除查詢保留先前選取的末筆結果與文件身分。六張 2560×1600 原圖均對應 T1-A 實際 imageView 事件，完整觀察與限制保留，T0 沒有重複計數直接看圖；207 個控制項水平缺口 0，9 個垂直部分可見控制項仍需捲動。新增測試 driver 初次因 `String(CGFloat)` 編譯失敗，改為明確轉成 Double 後重新建置成功，原失敗 receipt／log 保留。

[舊 512 案批次新增 19 筆觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next19-visual-t0-observations.json)包含 **16 張 T0 直接查看的原圖與 3 張完全相同 bytes 的重複圖轉移**；重複圖 8→6、13→11、25→23 均核對原生綁定，保留完整代表圖紀錄。此段 95 份 pin、12 張 creation／7 張 fresh、657 個控制項、0 水平缺口及 9 個垂直部分可見限制已核實。與前段合計覆蓋 map indices **0–39，共 40／1,209 張**，其中 37 張不同原圖直接觀察、3 張重複轉移；尚餘 **1,169 張／1,132 組不同 bytes**。歷史圖仍顯示 DNS 引用被標成伺服器位址、負向快取選項使用「明確啟用」及同型別重選的舊空白文字問題，均保留為其原建置的問題，不能歸屬本次搜尋修正。

[共用 QA 匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next19-shared-import-t0.json)確認新增 19 筆完整原紀錄、3 個完整代表圖與全部全域限制保留，先前 21 筆及第一份 audit 不變；實際共用狀態為 `partial40of1209PNGs37ExternalDirectAnd3ExactDuplicateTransfers`，匯入未增加直接看圖次數。

[再新增 25 張原圖覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next25-visual-t0-observations.json)完成 map indices **40–64** 的逐張原尺寸檢視，涵蓋 12 個 occurrence、13 張 creation／12 張 fresh；125 份 pin 對應保存資料、原生 render／程序／視窗。862 個控制項水平缺口 0，4 個垂直部分可見限制保留。累計 **65／1,209 張**，62 張不同原圖直接觀察及 3 張先前重複轉移，尚餘 **1,144 張／1,107 組不同 bytes**。明確空陣列、單一陣列元素及保存／重開的 network_strategy、network_type、fallback_network_type 值有逐圖證據；三個未知鍵邊界畫面另區分建立前缺席與只顯示父物件。其 observedValue 的 null 標記不代表文件含 null，保存的未知子鍵 false 由資料證據確認。[新增 25 張共用 QA 匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next25-shared-import-t0.json)確認全部逐圖原文、限制、原生綁定、12 個完整 nativeCases 及全域 metadata 均保留；舊 40 筆和兩份 external audit 不變。共用 QA 已達同一個 65／1,209 張的覆蓋狀態，匯入核對未增加直接看圖次數。

[再新增 30 張原圖覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30-visual-t0-observations.json)完成 map indices **65–94**，共 15 個 occurrence、15 張 creation／15 張 fresh，全數為 T0 直接原尺寸觀察，沒有新增重複轉移。147 份 pin 核對每張保存值、source SHA、原生程序／視窗、render 與 layout；1,006 個控制項水平缺口 0，3 個垂直部分可見限制保留。涵蓋後備網路類型及其分支／元素、後備延遲、DNS 位址／連接埠、TLS 空物件／啟用／引擎／停用 SNI／伺服器名稱／略過憑證驗證。累計 **95／1,209 張**，92 張不同原圖直接觀察及 3 張既有重複轉移，尚餘 **1,114 張／1,077 組不同 bytes**。歷史原生欄名、星號元素、通用用途提示、負向布林「明確啟用 / true」與搜尋留白問題保留於原建置；`0`、空物件及測試字串不構成核心合法性或 TLS／網路執行證據。[新增 30 張共用 QA 匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30-shared-import-t0.json)確認全部逐圖原文／限制／nativeBinding、15 個完整 nativeCases 及所有全域 metadata 均保留；既有 65 筆和三份 external audit 不變。共用覆蓋已同步至 95／1,209 張，匯入核對未增加直接看圖次數。

這三個搜尋案例及上述 95 張歷史圖各按自己的建置與證據範圍接受；完整 F08 資訊呈現、512／1,024 案全批圖片、全部 GUI／核心及系統整合驗收仍開放。上述原生視窗 bitmap 與 target-action 證據不等於 physical Desktop、helper／TUN／系統網路或日常版驗收。DNS 引用與停用快取提示的後續五案修正見下節；仍維持先介面與功能、後簽署的順序。

### DNS 引用與停用快取文案的五案修正

DNS `server` 在已接受的 `dns_server` 引用情境改為「DNS 伺服器引用」，空值提示為「既有 DNS 伺服器的名稱／標籤」；一般出站 `server` 仍為「伺服器位址」與位址提示。`disable_cache`／`disable_optimistic_cache` 分別顯示「停用 DNS 快取」／「停用 DNS 樂觀快取」，布林核取方塊統一使用「設定為 true」。說明保留 true 停用、false 不套用此停用選項與清除欄位的差別；正向 `enabled` 對照仍為「啟用」。

[五案原生操作、保存與 21 張原圖獨立核查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/dns-cache-copy-native-and-21-pixels-t0.json)對應 baseline build `6753c0af`／run `c98935c8` 與 repaired build `2996e5b0`／run `93706b4f`。兩建置各保留 151 份來源，149 份不變，兩個產品呈現檔案的前後版與 diff 保留；原始 13 份 fixtures 及 Main loader 不變。T0 從原始非秘密 fixture bytes 按 UTF-8 diff **獨立重播 30 次提交**，核對每次提交 SHA，再與 5 案的工作檔、current 指定 revision 及新程序重開結果比對；兩個未知 `-0` token 亦保留。

兩個負向選項均驗證未設定 → 明確 false → 待提交 true（來源仍為 false）→ 提交 true → 清除 → 重建 false → 保存／重開 false。DNS 引用經 copy-first → copy-second → 清除 → copy-first，完整候選為 copy-dns／copy-first／copy-second；一般位址及正向 enabled 對照通過。baseline PID/window 為 **86448／52974**；修正後 creation 為 **86740／53041**，fresh 為 **86762／53140**，保存值與 document owner 一致。

**21 張指定原圖已完成直接觀察與事件歸屬**：5 baseline、11 creation、5 fresh，20 組不同 bytes；一般位址的一組圖片完全相同，但兩檔均實際直接查看，沒有重複圖轉移。完整觀察、首屏限制、原生 render／layout／source 綁定保留；723 個控制項水平缺口 0，5 個垂直部分可見限制未排除。初次 driver 編譯失敗與查詢探測失敗均保留；早期「結果故意停用」推論已由後續紀錄更正為查詢清空後清單隱藏，未把失敗改判通過。

此段只接受指定五案與 21 圖。原生保存與 NSWindow bitmap 不證明 DNS 快取、TLS 或網路執行效果，也不等於 physical Desktop。完整 F08、其餘欄位／分支／引用／資源、舊 512／1,024 全批圖片及 v3 其餘必要門檻仍開放；後續網路策略／類型的八案修正與固定版本條件見下節。

### 網路介面策略與類型的八案修正

`network_strategy`、`network_type`、`fallback_network_type` 分別顯示「網路介面選擇策略」、「網路類型／優先類型」、「後備網路類型」，陣列元素另有對應名稱。用途說明依固定 sing-box 1.14.2 來源，保留三策略、15 秒快速後備、原生四類型、Android／Apple 圖形客戶端與 `auto_detect_interface` 條件，以及綁定介面／位址衝突。規則套用於 285 個 Dialer 根欄位及其分支／元素；17 個匹配／RouteAction 根欄位保留原狀且仍列入完整 F08 待辦，路由匹配控制案例未混入 Dialer 說明。

[八案 N1–N8 獨立驗收](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/network-package-acceptance-t0.json)已通過固定必要項。[新版原生與保存核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/network-first8-native-t0.json)從原始空文件獨立重播 **72 筆 UTF-8 提交差異**，核對 28 個原生狀態、11 次原始列舉選用、8 案工作檔／current 指定 revision／完整分支 journal 與獨立程序重開。明確空字串、空陣列及省略均分開核對；不把非符合列舉的空字串草稿當作合法值。baseline build `4112cf36`，首個產品修正 build `79a22c86`／run `024b3c52`；creation PID/window **88784／53315**，fresh **88814／53590**。

首次原生用例未包含多元素，因此排序當時明確標為未驗證。[獨立排序補驗](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/network-order-supplement-t0.json)另以 build `340b54bf`／run `2fa8e738` 核對 2 個陣列、24 筆提交差異：實際原生「上移」把 `["wifi","ethernet"]` 改為 `["ethernet","wifi"]`，之後按原約定恢復 `["other"]` 再保存／重開。排序證據屬已提交的兩元素狀態，保存／重開證據屬原約定最終值，兩者不混用。

**44 張指定原圖已全部直接檢視並完成事件、原生 render 與 QA 對應**：8 baseline、20 creation、16 fresh，共 36 組不同 bytes；新版 36 張有 29 組不同 bytes。相同位元組的檔案仍各自直接查看，0 觀察轉移，T0 未重複計為新增看圖。[完整 image map 與 QA](../evidence/v3-s2-forms-1/continuation-a/b38aa1ca-9cf6-49ee-9749-f50ed2af8544/network-presentation/direct-visual-readback.json)保留每張原文、限制與建置／程序／文件歸屬；1,568 個控制項水平缺口 0，15 個被捲動邊界部分遮住的被動控制項保留。操作目標的雙軸可見條件另依原生動作紀錄核對。

兩個首批建置各 152 份來源，產品僅改私有呈現邏輯所在的 `TypedForms.swift`，其餘 151 份不變；排序補驗只改 3 個測試檔，其餘 149 份與產品位元組不變。原始 13 份 fixture、Main loader、public／package 宣告與原生鍵／來源狀態保留。編譯方法失敗、未執行原生測試的中間建置、狀態文案修正與核對腳本的資料形狀修正均保留。排序補驗新增 **0 張 PNG**，不得將原本 44 圖重新歸屬至補驗 binary。

此段只接受固定八案、44 圖及兩案排序補驗。完整 F08／17,957 IDs、其餘引用／資源、歷史 512／1,024 全批圖片與 v3 其餘門檻仍開放；這批不證明 physical Desktop、核心通訊、helper／TUN／系統代理／DNS／路由、效能、簽署或 72 小時／7 日日常版驗收。


### TLS 欄位的第二批 30 張歷史原圖續核

[第二批 30 張原圖覆核 v2](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30b-visual-t0-observations-v2.json)完成歷史 512 案 image map indices **95–124**，涵蓋 15 個 occurrence、15 張 creation／15 張 fresh。T0 已逐一直接查看全部原尺寸 2560×1600 圖，這批 30 檔 bytes 各異、沒有觀察轉移。ALPN、最低／最高 TLS 版本、cipher_suites、curve_preferences 及 certificate 的保存值，均與對應工作檔／revision、原生 render、程序／視窗及來源 SHA 交叉核對；148 份 pin、1,050 個控制項的水平缺口為 0，5 個垂直部分可見限制保留。

原圖 99／111 的來源詳情文字可讀，但按鈕僅有 22／27 的高度可見。v2 明確更正「文字可讀」與「完整控制項可見」的差別；原報告、原觀察、修正前後文及幾何證據全部保留，這項文字修正不增加看圖次數。[共用 QA 匯入獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30b-shared-import-t0.json)確認 30 筆完整觀察／限制／nativeBinding、15 個 nativeCases、所有全域 metadata 及 v2 更正鏈原樣保留，既有 95 筆與四份 external audit 均未變。

累計覆核 **125／1,209 張**：122 張不同原圖直接觀察與 3 張先前精確重複轉移，尚餘 **1,084 張／1,047 組不同 bytes**。這批仍屬歷史 run `37f0982b`、creation PID/window **70401／51260** 與 fresh **72724／51263**；不重新歸屬至後來的搜尋或文案修正版。歷史 ALPN／憑證說明仍缺用途與格式指引，min_version／max_version／cipher_suites／curve_preferences 仍用原始鍵名，元素仍顯示星號；這些發現繼續留在 S2-FORMS F05／F08 待辦。保存的 `1.0`、`P256`、空陣列及 `NON_SECRET_TEST_VALUE` 是固定測試資料，未證明 TLS／憑證合法性、核心接受或實際通訊。

來源／平台詳情的後續修正另以六案、M1–M8、72 張必要原圖固定判準。[判準與測試方法審查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-criteria-t0-review-v1.json)已核對四種來源狀態、八組完整原值、六案與原提案一致、152 份基線來源及原始 13 fixture。審查發現 fresh 摘要擷取時點與實際原生列順序／完整集合的測試缺口，已交回 T1 補齊；這是當時的實作前驗收準備；後續修補與固定六案的 M1–M8 通過結果見下節。全部 17,957 IDs、完整 9,506 欄位分母及核心／實體 Desktop／系統整合等必要門檻不變。


### 來源／平台詳情的六案呈現與 M1–M8 驗收

來源詳情現在以繁體中文解釋四種來源審查狀態，並保留原始狀態字串與執行未驗證提示。八組具名內容涵蓋值域與固定值、原始預設註記、省略／空值判讀、編譯條件、平台要求、移除／替代資訊、完整文件 ID，以及欄位識別與參考鏈。每組可以原生展開／收合，完整原值依型別與順序呈現；`{}`、`[]`、`null` 與未知預設註記各有說明，不自動填入文件，也不由來源狀態推導本機支援或生效。

[六案 M1–M8 獨立驗收](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-package-acceptance-t0.json)已通過凍結的八項必要條件。[原生操作核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-new-native-t0-audit.json)涵蓋六個固定 occurrence，creation／fresh 合計 12 個狀態、96 組實際展開／逐列讀取／收合，以及 458 次完整唯讀原值列讀回。實際原生控制項的完整 ID 集合、順序、型別、原始內容及操作目標可見性均已比對；沒有以 model 摘要或控制項數量代替內容。

六份 Agent 自建文件維持原本的 **3-byte `{}\n`**，沒有建立父層／type 實例、預覽或未提交輸入；畫面明示「尚未建立／需選上下文」或欄位未設定。六案保存各有內部版本與工作副本同步的原生回條，再由獨立程序重開核對文件 owner、current 指定 revision、source SHA 與八組原值。新 build `11c27b82`／run `9ad66dbd` 的 creation PID/window 為 **92226／53813**，fresh 為 **92250／53839**；六案共用這一個 fresh host，八組在重開後重新操作，不宣稱展開狀態已持久保存。

[72 張固定原圖及完整 QA 整合核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-72-visual-t0-audit.json)確認 **12 張基線由 T0、60 張新版由 T1-A 直接查看**，合計 72 組不同 PNG bytes，0 觀察轉移。每張固定 plan、原生 build／PID／window／owner／source／context／render、原文與限制均保留；新版 60 檔另逐一對應 App 支援介面返回的 imageView 事件。2,906 個當時位於 viewport 的控制項水平缺口為 0；37 個被捲動邊界部分遮住的被動控制項仍逐圖保留限制，未算作操作目標或整控可見。基線 build `c6bb`／run `486040a5` 與新版維持各自歸屬，轉錄及整合不增加直接看圖數。

[完整來源不變核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-full-catalogue-invariance-t0.json)保留 **17,957 項來源、9,506 欄位及 4,790 schema nodes** 的契約與分類；[完整資料回應補核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/source-platform-metadata-worker-transfer-t0-audit.json)確認兩份完整 catalogue 回應除載入耗時外一致，沒有另造來源 gap 或縮減分母。最終 153 份目前來源與保存 build 完全相同；相對 152 份凍結基準，只改一份產品私有呈現、三份 Preview 測試支援檔並新增一份 Preview driver。25 個 public／package 宣告、Main loader、原 13 個 fixture 的 AST／實際 bytes 與先前網路表單保持。原始建置／instrumentation 問題及後續檢查器的資料順序、raw shape、宣告比對修正均保留；必要項通過後停止本包原生與圖片重跑。

這是來源／平台詳情的固定六案驗收。未知來源狀態 fallback 依原判準只有程式審查；完整 F08、其餘欄位用途與格式、17,957 IDs／contexts 的完整操作、引用／資源、歷史全批圖片及主方案其他必要項繼續開放。上述原生 NSWindow bitmap 不等於 physical Desktop、核心通訊、helper／TUN／系統代理／DNS／路由、效能、簽署或 72 小時／7 日日常版驗收。

### 憑證欄位的第三批 30 張歷史原圖續核

[第三批 30 張逐圖觀察 v2](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30c-visual-t0-observations-v2.json)完成歷史 512 案 image-map indices **125–154**，涵蓋 15 個 occurrence、15 張 creation／15 張 fresh。30 檔均由 T0 直接查看原始 2560×1600 圖，bytes 各異、0 新增重複轉移；151 份 pin 核對保存值、revision／work bytes、原生 render／程序／視窗及來源 SHA。1,057 個控制項水平缺口為 0，10 個垂直部分可見項逐一保留實際高度；v2 只補清楚各圖可見限制，沒有增加觀察或重跑。

[共用 QA 匯入獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30c-shared-import-t0.json)確認 30 筆完整原紀錄、全部原文／限制／nativeBinding、15 個 nativeCases、完整頂層 metadata 與 v1→v2 更正鏈原樣保留；原有 125 筆及五份 external audit 未變。累計 **155／1,209 張**，152 張不同原圖直接觀察與 3 張既有精確重複轉移，尚餘 **1,054 張／1,017 組不同 bytes**。共用 QA 仍為部分完成，匯入增加 0 次看圖。

本批憑證、路徑、公鑰雜湊與 client_certificate 的分支／元素仍屬歷史 run `37f0982b`，creation **70401／51260**、fresh **72724／51263**。原始鍵名、星號、巢狀 anyOf、用途／格式不足、原碼 no_additional_review 與搜尋留白保持為該版本的問題，不能由新來源詳情介面回溯改判修復。`NON_SECRET_TEST_VALUE`、`[]` 與數字 `0` 是受控測試資料；未讀取真實憑證或私鑰，也不構成憑證合法性、核心接受或 TLS 通訊證據。

### 憑證歷史原圖續核至 179 張與 TLS 用途範圍核對

[下一組 24 張獨立觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next24d-visual-t0-observations.json)完成相同歷史 run 的 indices **155–178**：6 個 occurrence、12 creation／12 fresh，22 張原始 2560×1600 圖直接檢視；166→164、174→172 在完整 PNG bytes 相同後轉移，各自保留原生 render／PID／window／source 綁定。累計 **179／1,209 張**，174 張不同原圖直接觀察＋5 次精確重複轉移，剩餘 **1,030 張／995 組不同 bytes**。這是 T0 獨立紀錄；此組與後續 24 張的[共用 QA 匯入已獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next24de-shared-import-t0.json)，完整 48 筆原紀錄與全部 metadata／nativeCases／更正鏈保留。

其中 16 張有自己的完整水平幾何紀錄，共 565 個控制項、0 水平缺口、4 個垂直部分可見項；另外 8 張只有緊接擷取前的可見 `typed-reveal` 按鈕及 `sendAction`，不轉移其他幀的完整幾何。首版檢查器錯將所有前置事件視為 layout 的失敗、保存副本與修正理由保留在[方法紀錄](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next24d-visual-t0-method-history.json)。原始鍵名／星號、用途與格式不足、留白與裁切依逐圖限制保留；遮罩中的值只由固定非秘密 recipe 識別，未當成可讀像素。本次沒有新原生執行或真實憑證／私鑰操作。

[TLS 用途範圍與來源獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-scope-source-t0-audit.json)遍歷全部 **17,957** 列，以原生 schema 定義 owner 與 property 判斷用途，精確比對 2,286 筆候選完整 row／spec。一般 TLS 為 **2,249** 筆（server 368／client 1,881），另 **37** 筆同名但不同契約的項目保留為反例；沒有按 `/inbounds` 或 `/outbounds` 路徑猜測角色。28 組成員、固定 v1.14.2 的 13 份来源與 3 份平台來源及目前 153 份來源等同已接受建置 `11c27b82` 均已核對。此項只接受範圍、來源與基線；後續文案提案與判準接受狀態見下節。產品修改與新版本原生／視覺驗收仍待完成與驗證，不提升完整 F08 或 v3 狀態。

相同歷史版本的[再一組 24 張逐圖觀察 v2](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next24e-visual-t0-observations-v2.json)已核對 indices **179–202**，涵蓋 client_key 陣列／元素、client_key_path、fragment 及 fragment_fallback_delay field／ref_target。6 案、12 creation／12 fresh，22 次直接 original 2560×1600 觀察與 2 次完整 PNG bytes 相同轉移（184→182、192→190）；每張自己的 render／程序／視窗／source 均核對。16 份自己的 layout 共 543 controls、0 水平缺口、7 垂直局部；另 8 份只綁定自己的可見按鈕操作。v1 綁定首次通過，v2 保留 v1 及原文，補註文字可讀但控制項邊緣裁切的限制，不增加看圖或執行。

本節完成時 T0 獨立覆核累計 **203／1,209 張**，196 張不同原圖直接觀察＋7 次精確重複轉移；尚餘 **1,006 張／973 組不同 bytes**。兩組共用 QA 的[獨立匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next24de-shared-import-t0.json)已通過：新增 48 筆完整紀錄、12 個 nativeCases 及全部頂層資訊／方法／可見性更正鏈保持，原有 155 筆與六份 external audit 未變；匯入增加 0 次看圖或原生執行。空陣列、固定假字串、false 與 1s 只證明相應結構化表單的歷史保存／重開呈現，不證明真實私鑰、檔案讀取、核心計時或 TLS 通訊；用途／格式、留白／裁切與完整 F05／F08、v3 門檻保持開放。

### TLS 用途／格式判準固定並開始實作

[TLS-PURPOSE-1 實作前審查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-criteria-t0-review.json)已接受提案 v1.1 的完整範圍、12 組角色文案、60 個固定來源引用，以及 17 案／30 個不同原生 focus ID／17 張新原圖的有限驗收設計。六處文字覆寫將工作包與實作過程用語改為設定行為說明；C13／C14 的單層與巢狀位元組欄位保留專屬的 0–255 整數格式，不套用摘要 family 的 Base64 輸入說明。原始 row／spec、2,249 個一般 TLS ID、37 個同名其他契約與完整 v3 分母保持。

審查在實作前重新比對 153 份來源與已接受 build、32 個 target 參照（30 個不同 ID）、固定 15 creation＋2 fresh slots，並確認 v1→v1.1 只調整 case 的 family／原生呈現期望。審查途中來源 SHA 因 T1 已保存 v1.1 而不符時先停止，首版檢查與更正鏈保留；核對保存的 v1 後才接受 v1.1。這項檢查不增加原生執行或看圖次數。

依使用者既有 v3 持續派工授權，產品／測試單一寫入者 T1-A 已接續私有 TLS 呈現與原生 driver 實作。必要 P1–P8 保持：實際 classifier 全集、原生文案及搜尋、分支與整數型別、來源例外與 metadata、兩份非祕密草稿保存／不同 PID 重開、反例、17 張自身歸屬原圖，以及最終來源／建置。在本節實作前時點，這些產品驗收均為**未驗證**；判準審查與派工不算功能完成，也不提升完整 F08、v3、核心握手、檔案重載、mTLS、系統接管或日常版狀態。

[凍結提案獨立重建核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-frozen-t0-audit.json)確認 `TLS-PURPOSE-1/frozen-proposal.json` 精確等於已接受 v1.1、六處文案覆寫及核准的行政狀態更新。17 個語意案例、30 個不同原生目標、17 個固定原圖位置、C13／C14 的整數格式、P1–P8 正文、來源及受保護邊界均保持。這是判準文件確認；新產品的編譯、原生修正、保存／重開及直接像素覆核仍按上述必要項分別驗收。

### TLS／ECH 歷史原圖 indices 203–232 續核

[新增 30 張獨立觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30f-visual-t0-observations.json)已完成同一歷史 run `37f0982b` 的 indices **203–232**：15 案、15 creation／15 fresh，30 張不同的原始 2560×1600 圖均由 T0 直接檢視，0 新增重複轉移。涵蓋 record_fragment、spoof、spoof_method、kernel_tx／kernel_rx、handshake_timeout field／ref_target，以及 ECH 物件、啟用、config 分支／元素與 config_path。160 份 pin 綁定精確圖片、15 案工作檔／revision、recipe／pointer、source SHA、原生 render 及自身程序／視窗；creation **70401／51260**、fresh **72724／51263** 保持歷史歸屬。

30 張各有自己的 layout，共 **1,008 個控制項、0 水平缺口、5 個垂直部分可見項**。214／216／232 的父選擇器為 28／31 高度，230 為 20／31，227 的來源展開控制為 22／27；原始文字觀察與後補幾何限定同時保留，不將文字可讀視為整控完整可見。搜尋留白、原始欄名／星號元素、generic 用途與格式不足，以及 config 主欄型別與右欄待選 Schema 操作關聯不清，仍記為歷史使用性缺口。prepare 檢查初次因 JSON 物件的整數鍵讀回成字串而比較失敗；已保存原檢查與失敗紀錄，修正檢查器後確認原檔 bytes 不變，沒有重看圖片或改產品來通過。

該節完成時 T0 獨立覆核累計 **233／1,209 張**，226 張不同原圖直接觀察＋7 次既有精確重複轉移，剩餘 **976 張／943 組不同 bytes**。[共用 QA 無損匯入已獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30f-shared-import-t0.json)：新增 30 筆完整原紀錄、15 個 nativeCases、全部頂層 metadata／方法紀錄與五處附加可見性限定原樣保留，原有 203 筆及八份 external audit 未變；匯入增加 0 次看圖或原生執行。固定 false、1s、wrong-sequence、假字串與空容器只證明歷史保存／重開呈現；不證明核心合法性、ECH／TLS 通訊、檔案讀取或後續版本已修復。TLS-PURPOSE-1 產品實作與 P1–P8 驗收繼續進行，完整 F05／F08、所有 IDs／contexts、v3 與日常版門檻保持開放。

### TLS 用途／格式產品與 P1–P8 驗收通過

TLS 表單已加入 12 組繁中名稱、用途、輸入格式、單位、引擎條件及固定版本來源。方向由 `InboundTLSOptions`／`OutboundTLSOptions` 判斷，包含入站配置內的 HTTP client；原始鍵、路徑、ID、Listable 分支與陣列元素保留。單層／巢狀摘要位元組仍顯示 0–255 JSON 整數；全域憑證物件、全域路徑清單與 OpenConnect 同名欄位維持各自表單。

[T0 原生／保存／原圖核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-native-pixel-t0-audit.json)已接受固定 **TLS-PURPOSE-1 P1–P8**。T0 全文審查驗證程式後，重新執行其不寫入產品的實際檔案斷言，另從已固定目錄重建完整 ID 集合、負例補集、metadata 全文／順序、負例型別選項及完整保存文件。實際產品分類器在 17,957 項中精確選取 **2,249** 項，17 組 owner/key、37 個同名反例與 11 組反例均保持。17 個語意案例涵蓋 30 個不同 focus ID；31 次原生呈現讀回核對 **186 個文字、204 個固定來源 URL、64 次搜尋**，部分 ID 的結果另與完整目錄比對。

C06 的兩個非 PEM 假文字、C12 的兩個自行產生 32-byte 摘要經原生輸入／預覽／提交／保存，完整文件及未設定欄位、字串型別、陣列原序、分支索引保持。工作副本、內部版本、current 索引、雙收據及同步證明均核對；兩份文件由不同 PID 重開，文案與資料一致。C13／C14 分別輸入數字 0、255；C13 的既有 identity／presence **26 列**完整原值、原生文字、控制項 ID 與實際顯示順序精確一致，其餘 metadata 由完整來源不變保護。

最終 build `070203f9`、run `3c1fb210` 的 binary 為 `a0c01598…e5e7d107`；creation PID/window **99031／54666**，fresh **99140／55034**。**17 張固定原尺寸圖由 T1-A 逐張直接檢視**，T0 將每張與[Desktop 支援介面的 imageView 事件](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-supported-view-events.json)、自身 layout／render／document SHA／程序／視窗／新 binary 一一核對；T0 新增直接看圖 0 次、歷史觀察轉移 0 次。636 個控制項的水平缺口為 0；四個底部局部可見控制項與各幀長文／捲動限制保留，不宣稱所有輸入及來源同時可見。

[完整來源邊界核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-purpose-source-boundary-t0-audit.json)確認 before 153 份來源中 151 份不變，只修改私有 TLS 呈現與一行測試分派，另新增內部 driver，最終 154 份來源與保存 binary 歸屬一致。公開宣告、Main loader、原有八組 metadata、13 個 fixture、schema／catalog／來源狀態保持；8 次建置與 5 次原生嘗試的失敗及修正均保留。非 Git 專案沿用 before／副本／完整 diff／讀回；必要項通過後停止本包重跑。

此結果只接受上述固定產品包。TLS 進階選項與 ECH 的用途／格式缺口已接續來源與驗收設計；該階段歷史圖為 **233／1,209**，後續累計見下節；本包 17 張不加入舊分母。完整 S2-FORMS F05／F08、所有 IDs／contexts、主方案其他 C／O／F／S／R、physical Desktop、核心 TLS／ECH／mTLS、真實資產、helper／TUN／系統代理／DNS／路由、效能、簽署及 72 小時／7 日日常版仍依各自證據驗收。

### 歷史 ECH／uTLS／Reality／HTTP 原圖 indices 233–292 續核

[indices 233–262 的 30 張觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30g-visual-t0-observations.json)與[indices 263–292 的 30 張觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30h-visual-t0-observations.json)均已完成。60 張原始 2560×1600 圖皆經直接檢視；計算覆蓋身分時為 59 張不同原圖直接觀察，加一張完整 PNG bytes 相同的 292→290 轉移。每組各 17 creation／13 fresh、14 份 native case 綁定；全部圖片沿用自己的 render／layout／文件狀態與歷史 run `37f0982b`，沒有拿目前版本或新 TLS 圖替代。

兩組共 60 份自身 layout、**1,994 個控制項、0 水平缺口、8 個垂直部分可見項**。第 277 幀原筆記所述 reset 可見已附加 25／27 高度的幾何限定，保留原筆記與更正理由。5 張建立前邊界圖對應初始空文件；10 張保存／重開的 unknown-key 邊界圖沒有直接顯示該值，故只計原生資料證據；284／285 的局部物件與 290–292 的未提交參照選擇另行標示。來源位元組、待提交輸入及保存值分開判讀，沒有把選項畫面當成已保存結果。標題裁切、搜尋留白及 generic 用途／格式不足仍為歷史缺口。

[共用 QA 無損匯入獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30gh-shared-import-t0.json)已通過：新增 60 筆完整原紀錄、兩份全文 audit 與其 28 份 native case 紀錄全部保持；舊 233 筆與九份 audit 原樣保留，298 個檔案 pin 精確相符。中途 263 張的統計保留為當時快照；該節完成時累計為 **293／1,209 張＝285 張不同原圖直接觀察＋8 次完整重複轉移**，尚餘 **916 張／884 組不同 bytes**。匯入增加 0 次看圖或原生執行，不提升目前產品、完整 F05／F08、核心 TLS／ECH／HTTP 或實際系統接管驗收。

### TLS 進階／ECH 判準固定與實作派工

[TLS-ADV-ECH-1 實作前審查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-criteria-t0-review.json)已接受最終提案的範圍、來源、17 組呈現文案及有限必要驗收。以完整 17,957 列目錄、schema owner 與父子關係取得 **1,348 個正例、16,609 個補集、329 個同名反例、33 種正向形狀及 42 組反例**；已與原 TLS-PURPOSE-1 的 2,249 個 ID 確認不重疊，合計 3,597 個 ID 的既有／新增分類須分別保持。固定案例為 **23 案、45 個 creation focus、31 creation＋3 fresh＝34 張新原圖**；A08／A13／A14 必須原生保存後，以同 binary 不同 PID 重開完整核對。

T0 已核對 30 份固定版本來源、36 個引用群及官方文件的 15 段內容與完整 SHA。來源判讀保留兩個重要邊界：ECH 先選非空 config 清單、再選路徑，選到 0 bytes 才進 DNS；讀檔錯誤或非空無效 PEM 直接報錯。Reality 用戶端走獨立握手流程，不能由一般 Go／uTLS 包裝器推定分片效果。28 處產品文字覆寫保留格式、預設、平台限制與上述來源語義，移除內部工作包及授權流程文字；這些是待實作的固定文案，並非核心通訊已驗證。

實作前 154 份來源、已接受 build／binary 及新增 driver 尚不存在均經核對。T1-A 已依使用者既有 v3 持續派工授權開始實作：限定私有 `TypedFormsView.swift` 呈現與 witness、`FormsDriver.swift` 的一行 phase 分派、新內部 `TLSAdvancedECHDriver.swift`，以及已列明的新 evidence own-host runner。其餘 152 份來源、原 runner、Main、公開 API、schema、八組 metadata、原 TLS driver 與 13 fixtures 保持；預期來源總數為 155。N01／N04 只排除新 TAE 呈現，原 TLS 用途與來源控制仍須保持。

實作須以已接受提案及 T0 `acceptedProfiles` 保存不可變 frozen-proposal，再以其 SHA 綁定 driver、build、原生操作與逐幀原圖。審查器首次錯把案例順序當成字典排序而失敗；原腳本與失敗紀錄保留，更正後 45 個唯一 ID 及其精確案例順序相符，沒有修改案例或驗收門檻。此節只記錄判準固定與派工；**P1–P8 的新產品、保存重開、原生及視覺結果全部未驗證**。只使用自建非 PEM／非金鑰假文字，不讀真實資產或所指路徑，也不啟動核心／helper 或操作系統網路。新 34 圖與歷史 1,209 圖分開，完整 v3 與日常版必要項保持開放。

### 歷史 HTTP／DNS 原圖 indices 293–382 與累計 383 張覆核

[293–322](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30i-visual-t0-observations.json)、[323–352](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30j-visual-t0-observations.json)、[353–382](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30k-visual-t0-observations.json)三組原始 2560×1600 畫面已逐張直接檢視，涵蓋 HTTP 欄位、DNS resolver／引用、timeout／strategy、cache、subnet、unknown-key 邊界及 network strategy／type。90 幀均使用自己的文件、待提交狀態、原生操作、程序／視窗與歷史 run `37f0982b` 綁定；計算覆蓋身分為 86 張不同原圖＋4 次完整 PNG bytes 重複轉移（315→313、340→338、345→343、357→355），重複幀仍各有直接觀察與自身狀態證據。

三組共 **38 份 native case 紀錄、90 份 layout、3,112 個控制項、0 水平缺口、31 個垂直部分可見項**。明確空字串、欄位省略、建立前空文件與保存後 unknown-key:false 保持區別；未提交的第一／第二引用候選不當成當時已保存值。376 的空文件與 377／378 的保存／重開邊界成員僅按各自來源判讀，畫面沒有顯示的值不計視覺通過。353 的來源標題文字可讀仍附 22／27 控制項高度限制；搜尋留白、generic 用途／格式及父層選擇器部分可見等歷史缺口保留。

[T0 無損匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ijk-shared-import-t0.json)確認新增 90 筆完整紀錄、三份完整報告及其中的 native cases／方法／限制均保持；原有 293 筆及 11 份 audit 精確不變，425 個相關檔案 pin 綁定相符。匯入原快照的 root status 曾保留舊 293 數字；[僅摘要狀態修正的獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-history383-status-t0.json)確認最新 status 與 coverage 同步，383 筆及 14 份 audit、範圍與統計其餘內容不變。現累計 **383／1,209＝371 張不同原圖直接觀察＋12 次完整重複轉移**，尚餘 **826 張／798 組不同 bytes**。匯入與摘要修正均未重跑 App 或增加看圖；新 TLS 原圖不加入歷史分母。

### TLS 進階／ECH build06 來源修正核對，產品包尚待驗收

已保存的 frozen-proposal 維持固定 TLS-ADV-ECH-1 範圍、P1–P8、23 案、45 creation focus 與 34 個原圖位置。[build06 獨立來源核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build06-incremental-t0-audit.json)及[完整讀回補證](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build06-incremental-t0-readback.json)確認：相較 build04 只修改新內部 driver，另外 154 份來源保持；154 份實作前基線中的 152 份受保護來源保持。build05 的編譯失敗與來源快照保留，build06 建置成功、155 份來源快照與 binary `08207240…b3e846e` 綁定，審查當時來源無漂移。T0 此階段未重跑建置或 App。

修正處理兩項驗證問題：A13／A14 保存的 Listable 字串與陣列分支互斥，重開時記錄非當前形狀為可選分支，當前有效上下文仍須存在；完整 source／分支、index／document／work／sync、雙收據及 workspace 檔案仍須逐項一致，讀取後另檢查來源及分支未改。截圖則直接將目前 NSWindow 的 1280×800 points 內容快取為 2560×1600 原圖，明列實際 backing scale 與 2 pixels/point；不對既有 PNG 放大，也不宣稱實體螢幕截圖。先前 1280×800 影像及失敗案例保留，不轉移為最終 34 張證據。

本節只接受來源、建置歸屬及修正理由。最終 23 案原生結果、三案不同 PID 重開、34 張直接原尺寸觀察與 P1–P8 整包驗收仍待 T1 交付後獨立核對。審查器最後讀回比較曾因 Python tuple 經 JSON 轉為 list 而失敗；原腳本／報告保留，補證以完整 canonical bytes、凍結內容重新推導四個替代分支及全部 490 個檔案 pin 驗證，不改產品或判準。完整 F05／F08／v3、核心 TLS／ECH、真實資產、系統接管、簽署及日常版仍未由本節證明。


### TLS 進階／ECH build07 的固定 P1–P8 驗收通過

[T0 最終逐項接受](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build07-final-t0-acceptance.json)已接受 **TLS-ADV-ECH-1 P1–P8**，只適用凍結的呈現與表單案例。build06 的 23 個 primary 未清除搜尋，原未通過紀錄與 34 張舊圖保留；build07 僅修新 driver 的擷取步驟，使用既有原生 `typed-clear-search`，沒有放寬判準。新 binary `100a6c99…777668`、build `be25291c`、run `1ec9ab24`；creation PID／window 為 10540／56443，fresh 為 10779／57177。

[新原生、保存及畫面獨立核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build07-native34-t0-audit-attempt03.json)與[完整讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build07-native34-t0-readback.json)確認 3,391 項斷言：分類器精確選取 1,348／17,957 項，補集 16,609、同名反例 329；原 TLS 2,249 項完整保持且不重疊。23 案／45 個 creation focus、33 組原生呈現、198 個六類文字、345 個固定來源 URL、68 次搜尋及 17 組值操作相符。A08／A13／A14 三份自建草稿的完整文件、token／成員／列表順序、分支映射、索引、雙收據與工作副本同步均由不同 PID 重開核對；仍未宣稱核心合法性或通訊通過。

T0 與 T1 各自直接檢視本輪 31 creation＋3 fresh 原始 2560×1600 圖。34 次清除搜尋均有自身操作／選取／文件／完整來源／待提交輸入／預覽／render 綁定；34 layouts、1,241 個可見控制項、0 水平缺口，23 個垂直局部及 172 個畫面外控制項保留。slot 4 的 `wrong-sequence` 是列舉候選，實際 `wrong-timestamp` 輸入在畫面外，只由原生資料證明。[修正後逐圖筆記](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build07-34-direct-t0-notes-corrected.json)保留原筆記及更正理由，不把候選、遮罩或未展開列表當作實際值的像素證據。

[來源核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/tls-advanced-ech-build07-source-t0-audit.json)及[最終交接](../evidence/v3-s2-forms-1/continuation-a/b38aa1ca-9cf6-49ee-9749-f50ed2af8544/tls-advanced-ech-product/TLS-ADV-ECH-1/clear-search-repair/handoff.md)確認 152 個受保護基線來源保持，兩個許可既有來源加一個新 driver 合計 155；build06→07 另外 154 份來源未變。T0 精確重建完整 before／final diff，核對 3,522 個封包檔案及八次 build／五次 native 嘗試的保存紀錄，110 項整合斷言通過。審查器將分支字典迭代順序當成固定順序、以及把列舉候選當成欄位值的兩次失敗均保留；更正驗證方法，沒有改產品、保存 bytes 或判準。

### 歷史 DNS 原圖 indices 383–442 與累計 443 張覆核

[383–412](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30l-visual-t0-observations.json)與[413–442](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30m-visual-t0-observations.json)共 60 張原始圖已直接檢視並核對各自資料：59 種不同 bytes 與一個 430→428 精確重複，32 creation／28 fresh、28 個 native cases、60 own layouts／2,071 controls，0 水平缺口及 12 個垂直局部項。未提交引用、物件局部投影、額外鍵界線與保存後值保留各自的判讀限制。

[T0 無損匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30lm-shared-import-t0.json)確認 l→m 依序匯入：原 383 rows／14 audits 保持，新增 60 個完整原紀錄、兩份全文 audit、全部 native cases／metadata／方法與限制一致，306 個檔案 pin 相符；root status 與 coverage 同步。現累計 **443／1,209＝430 張不同原圖直接觀察＋13 次精確重複轉移**，尚餘 **766 張／739 種 bytes**。本次匯入新增看圖、建置及原生執行均為 0，TLS 新 34 圖仍另計。

以上接受不等於完整 F05／F08／R01–R13 或日常版完成。可見 owned NSWindow 的 bitmap 不等於實體 Desktop 截圖；沒有操作真實私鑰／憑證、使用者配置、Keychain、核心握手、helper／TUN 或系統網路。依 v3 既有持續派工授權，T1-A 接續 uTLS／Reality 的固定來源、完整 owner／分支範圍與有限實作提案；新提案須先由 T0 固定再改產品，root 文件仍由 T0 統一寫入。


### 歷史 DNS／TCP 原圖 indices 443–472 與累計 473 張覆核

[本組 30 張觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30n-visual-t0-observations.json)及[全文讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30n-visual-t0-readback.json)已完成：29 張不同的原始 2560×1600 圖直接檢視，加上 453→451 的完整 PNG bytes 相同轉移；453 未另計直接檢視。17 creation／13 fresh、14 個 native cases 均綁定自身文件、source、render、PID／window 與歷史 run `37f0982b`。27 張直接顯示的值和三張 netns 未提交引用分開記錄；FIRST／SECOND 候選不視為當時已保存值，472 僅包含建立幀，未宣稱其 fresh 像素已驗證。

本組 30 份自身 layout 共 **1,032 controls、0 水平缺口、9 個垂直部分可見項**：三個 netns 父選擇器 23／31、五個時間欄位父選擇器 28／31、一個來源控制 1／27。路由標記、重用位址、網路命名空間與 TCP 選項的 generic 用途／平台說明不足，負向停用鍵配上「啟用」的歧義、時間用途未區分、搜尋留白及裁切仍保留為歷史缺口。假字串、false、數字 0、1s 與未提交引用只證明相應表單狀態，沒有執行所指路徑或核心網路能力。

[T0 完整匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30n-shared-import-t0.json)確認原 443 rows／16 audits 保持，新增 30 筆完整紀錄、全文 audit、14 份 native cases、全部 metadata／方法／限制及各幀自身綁定均無損保存；170 個檔案 pin 相符。共用 QA 的 status 與 coverage 一致，現累計 **473／1,209＝459 張不同原圖直接觀察＋14 次精確重複轉移**，尚餘 **736 PNG／710 種 bytes**。匯入增加 0 次看圖或原生執行；TLS 新 34 圖另計。此歷史續核不提升目前 uTLS／Reality、完整 F05／F08／v3、實體 Desktop、核心／系統網路或日常版驗收狀態。


### 歷史 DNS 解析器原圖 indices 473–502 與累計 503 張覆核

[本組 30 張觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30o-visual-t0-observations.json)及[保存讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30o-t0-save-readback.json)已完成。27 張原始 2560×1600 圖直接檢視，三張完整 PNG bytes 相同轉移為 478→476、483→481、495→493；這三張未另計直接檢視。21 creation／9 fresh、10 native cases、18 張可見保存值與 12 張未提交引用均分別核對自身 source、原生操作、PID／window、render 與 layout。486 是已存在的空字串，488 是省略，兩張不同原圖的狀態不合併；491／492 的空物件缺少必填 server，只作草稿保存證據。473 補足前組 472 的 fresh 畫面，502 的 fresh 畫面仍未計入。

30 份 layout 共 **1,090 controls、0 水平缺口、19 個垂直部分可見項**。DNS 解析器 server 的網域／IP 標題提示與實際 dns_server 標籤引用不符；TCP 保活間隔、UDP 分片、解析器分支、timeout／strategy 的用途不足，以及搜尋留白、裁切均保留為歷史缺口。未提交候選不升格為已存值，畫面外控制項不視為完整可見。

[T0 無損匯入覆核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30o-shared-import-t0.json)確認原 473 rows／17 audits 全部保持，新增 30 個完整原紀錄及全文 audit、10 cases、所有自身 layout／metadata／方法與限制保持；161 pins 相符。共享 QA 目前 **503／1,209＝486 張不同原圖直接觀察＋17 次精確重複轉移**，尚餘 **706 PNG／683 種 bytes**。來源 audit 的 150 pins 已另核對；匯入增加 0 次看圖／native run，TLS 新 34 圖仍另計。此節只接受歷史 run `37f0982b` 的有界證據。

### uTLS／Reality 提案的完整範圍與來源基線

[T0 獨立範圍稽核](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-scope-t0-observations.json)逐一向上追查完整 17,957 節點父鏈，確認 **130 roots＝57 用戶端 uTLS＋57 用戶端 Reality＋16 伺服器 Reality**、**1,699 目標節點**、16,258 補集，以及 3,031 同名反例 roots／4,998 descendants。6,697 筆完整原始 row／spec 與固定 oracle 全等，70 structural／76 semantic shapes、44 文案角色、1,701 negative cohorts 及保存 schema 均重算相符；16 個既有 source_omitted domain_strategy 保留原契約。前兩包已接受的 2,249／1,348 節點與本提案兩兩不重疊，合計 5,296 只表示範圍聯集。

46 份固定來源依既有接受清單或 S0／A2／A3 manifest 核對；三份官方固定 commit 文件與 39 個章節的 bytes／hash／行號已查核，未保存公開範例值為測試資料。155 份產品來源與兩份 before 副本仍對應已接受 build07，尚無新 driver。原提案根文件 pin 早於 T0 history473 更新，已要求後續凍結時另附新 pin，保留原快照。**本節只接受範圍與來源身分**；44 組產品文案、有限樣本、P1–P8 判準、實作及其 GUI 驗收仍待完成，沒有以本節通過取代產品行為證據。完整 F05／F08／v3、實體 Desktop、核心通訊、真實資產、helper／TUN／系統網路、簽署及日常版仍按原門檻處理。


### 歷史原圖 indices 503–562 與累計 563 張覆核

[p 批 503–532](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30p-visual-t0-observations.json)及[q 批 533–562](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30q-visual-t0-observations.json)共 60 張原始 2560×1600 圖已直接檢視，各 15 creation／15 fresh；兩份報告共 30 份 native case 紀錄、60 份自身 layout／2,070 controls、0 水平缺口及 11 個垂直部分可見項。57 幀直接顯示的值與三幀 false-schema 邊界保持區分：503–505 的空字串、525–526 及 q 批六幀空陣列按自身來源比對；514 的建立前空文件與 515／516 保存後 unknown-key:false 只按原生資料證明，邊界畫面沒有顯示其值。負向布林通用標題、時間／介面用途不足、分支指向及搜尋留白等原有缺口仍保留。

[T0 無損匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30pq-shared-import-t0.json)與[保存讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30pq-shared-import-t0-readback.json)確認 p→q 依序追加：p 的完整 after bytes 等於 q 的 before，原 503 rows／18 audits 精確保持；新增 60 個完整原紀錄、兩份全文 audit、所有 case／metadata／方法／限制與各自 PID／window／source／render／layout 綁定不變，323 pins 相符。現累計 **563／1,209＝546 張不同原圖直接觀察＋17 次精確重複轉移**，尚餘 **646 PNG／623 種 bytes**。匯入增加 0 次看圖／native run，只屬歷史 run `37f0982b`；TLS 新 34 圖與後續 uTLS／Reality 新圖仍另計。

### uTLS／Reality 最終提案固定，正式派發產品實作

[T0 最終提案與固定判準](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-final-proposal-t0-freeze.json)及[完整讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-final-proposal-t0-save-readback.json)已完成。T0 逐值核對 17,957 raw rows／NativeSpecs、4,790 schemas、6,697 正反例完整紀錄；1,699 目標 ID 精確分組為 **44 profiles／78 presentation shapes**，全部 88 個唯一 creation focus 的完整 NativeSpec、父鏈、schema、raw／effective mask 保持。78 shapes 是原 70 結構／76 語意契約再區分 InterfaceType 單值與列表項目的呈現，沒有增減原目錄。N08 的完整契約由 6,697 範圍以外的原始 oracle 取得，完整補集仍為 16,258。

44 組最終用途、角色、格式、單位、條件與 262 個來源連結已查核；沿用先前獨立接受的 46 固定來源／三份官方文件／39 sections。三個負向布林分別表達停用 TCP 保活、DNS 快取及樂觀 DNS 快取；空值、省略、unknown drafts、source_omitted、方向／平台／版本／互斥限制保持。凍結前 155 份現行來源及兩份 before 副本未變，新 driver 尚不存在；530 個提案相關 pins 已讀回。proposal 的歷史 QA503 pin 精確解析至 p/qa-before，舊根文件 pins 亦有保存快照，不因進度變動改寫提案。

固定 `TLS-UTLS-REALITY-1` 的必要 P1–P8 為：來源與保護範圍、全目錄精確分類、產品文案與來源、完整原生契約與遮罩、固定原生操作、六份完整保存／不同 PID 重開、94 張新原尺寸畫面，以及 T0 整包接受。案例保持 **54 cases／88 creation foci／88 creation＋6 fresh＝94 originals**；UR03／UR06／UR11／UR12／UR32／UR34 必須核對完整 source bytes，全部取圖點須執行原生 clear-search 並保持完整狀態。

依使用者既有 full-v3 開發與持續派工授權，已向既有 T1-A 正式派發產品實作及上述驗證。T1-A 單一寫入指定兩個既有檔案的 private 呈現／dispatcher、新 `TLSUTLSRealityDriver.swift` 與有 before／proposed／diff 的自建取證流程；153 個受保護來源、舊 classifier／drivers／fixtures／runner、Main、schema 與公開 API 保持。T0 統一維護根文件。**判準已固定，P1–P8 產品驗收仍全部未驗證**；須由後續實際新 binary、原生操作、六份保存重開與 94 原圖完成。完整 F05／F08／R01–R13／v3、實體 Desktop、核心通訊、真實資產、helper／TUN／系統網路、簽署及日常版仍按原門檻處理。


### 歷史原圖 indices 563–622 與累計 623 張覆核

[r 批 563–592](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30r-visual-t0-observations.json)及[s 批 593–622](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30s-visual-t0-observations.json)已完成原圖與自身狀態核對：57 張不同的 2560×1600 原圖直接檢視，三次完整 PNG bytes 重複轉移為 576→574、594→592、612→610；重複圖沒有另計直接檢視，其各自的 recreate／render／layout／source 仍獨立核對。兩批各 18 creation／12 fresh，共 25 份 native case 紀錄、60 layouts／2,037 controls、0 水平缺口及 13 個垂直部分可見項。

36 張直接可見值、九張未提交引用、九張 false-schema 邊界及六張物件局部投影分開記錄。OpenConnect／OpenVPN endpoint 及 QUIC detour 的候選值不視為保存值；原生資料分別核對 endpoints/openconnect、endpoints/openvpn-client 及 outbounds/direct。建立前的空文件與保存後未知鍵草稿保持差別，邊界／物件畫面未顯示的完整值不計視覺通過。generic 用途、布林標籤、搜尋留白與裁切仍保留；介面／IPv4／IPv6 的合成字串只證明保存，不證明位址合法或網路綁定。

[T0 無損匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30rs-shared-import-t0.json)及[306 pins 保存讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30rs-shared-import-t0-readback.json)確認 r→s 的完整 after／before bytes 銜接、原 563 rows／20 audits 不變，新增 60 筆完整原紀錄、兩份全文 audit、case／方法／metadata／限制與自身綁定無損。現累計 **623／1,209＝603 張不同原圖直接觀察＋20 次精確重複轉移**，尚餘 **586 PNG／566 種 bytes**；shared QA 為 623 rows／22 audits，SHA256 `15708e11d7ea6093d6b07a49ab261b70f577db1e26b9076c6cd8ce0946b8c5c4`。匯入未增加看圖或 native run，只屬歷史 run `37f0982b`，新 TLS／uTLS／Reality 圖仍另計。

### uTLS／Reality 呈現與新 driver 靜態審查

[呈現層獨立比對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-product-static-before-native/readback.json)確認 `TypedFormsView.swift` 的 44 組 profiles、262 個來源 title／URL、44 個角色對應、11 個布林標籤及 78 組 shape key／title／format 逐值符合凍結提案。實際父鏈／schema owner 分類邏輯、DomainResolver 物件屬性處理、限定作用範圍的負向布林 adapter 及舊 classifier 組合已直接審查；新增 private 宣告以外僅四處整合。來源快照 `97f7ec57…4508b9` 與完整 diff 已保存。第一次臨時比對錯誤排除 TUR-44 的空 definition owner；固定 source_omitted 契約本就保留空 owner，修正審查假設後通過，沒有修改產品或判準。

[新 driver 完整 580 行靜態審查](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-driver-static-before-native/readback.json)確認當時來源 `2a022ac3…e0eb65`，`FormsDriver.swift` 只新增一行 phase 分派。新 driver 的設計使用固定自建初始文件，後續透過既有原生控制操作；包含完整分類／八組 metadata、陣列順序、引用取消／套用、遮罩、94 點清除搜尋及六份完整保存／不同 PID 重開核對。此節接受靜態內容與已讀程式碼，**不宣告 P1–P8 行為通過**；最後建置、原生結果、受保護來源與 94 新原圖仍需對應最終交付另行核查。完整 v3 其餘必要項保持開放。


### 歷史原圖 indices 623–652 與累計 653 張覆核

[t 批觀察](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30t-visual-t0-observations.json)已完成：29 張不同原始 2560×1600 圖直接檢視，加上一張 635→633 的完整 PNG bytes 相同轉移；635 的自身 recreate／render／layout／source 另行核對，未另計直接檢視。17 creation／13 fresh、14 份 native case 紀錄、27 張可見值與三張 netns 未提交候選分開記錄。633／635 的源值省略、634 的源值 FIRST，均由自身 diff／commit 核對，候選 FIRST／SECOND 不視為當時保存值。30 layouts／1,028 controls 為 0 水平缺口、8 個垂直局部控制；generic 用途、負向布林標籤、搜尋留白及裁切等歷史缺口保留。

[T0 匯入核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30t-shared-import-t0.json)與[178 pins 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30t-shared-import-t0-readback.json)確認 t before 與已接受 s after 全 bytes 一致；舊 623 rows／22 audits 完整保留，新增 30 筆完整原紀錄、全文 audit、14 cases 及全部方法／metadata／限制無損。累計 **653／1,209＝632 張不同原圖直接觀察＋21 次精確重複轉移**，尚餘 **556 PNG／537 種 bytes**；shared QA 現為 653 rows／23 audits。這仍屬歷史 run `37f0982b`，新 TLS／uTLS／Reality 驗收另計。

### uTLS／Reality 原生失敗修復的增量審查

[保留失敗 build 的靜態讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-orchestration-pre-repair-t0/readback.json)與[修復 11 的新來源／build 核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-repair11-static-t0/readback.json)已完成。前一原生執行在完成 33 cases 後於 UR34 觸發 driver trap；固定契約中的 InterfaceType string 位於同 path 的 ref_target，外層 branch raw type 為空。driver 現改為查找實際 branch／ref attachment，缺少時明確失敗，並加強完整父鏈及兩輪候選引用的全部輸入 owner／kind／UTF-8 text／serial 不變性檢查。UR44 的 source_omitted parent 也獨立確認為 handshake field，修正僅限原有分類器 parent schemaPointer 判斷。

T0 已讀完整取證／驗證器原始碼及後續增量差異。新 build `14fff36a-132a-44a6-9280-726a264afe61` 的 156 個實際來源 pins 全符，153 個保護來源仍等於固定基線；保留 binary SHA256 為 `0916aa6669bc5d2bcad7aabe42c98b0447779e4a92067be7337df6ef0ae6c26e`。取證 wrapper 僅採用新 build UUID。**這些結論只到靜態與 build 核對**；修復後的 54 cases／94 slots、六文件跨 PID 重開及 T0／T1 原圖驗收仍須完成，P1–P8 不因編譯成功或失敗前的部分結果而通過。完整 v3 及實機／核心／系統網路門檻保持。


### 歷史原圖 indices 653–742 與累計 743 張覆核

[u 批 653–682](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30u-visual-t0-observations.json)、[v 批 683–712](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30v-visual-t0-observations.json)及[w 批 713–742](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30w-visual-t0-observations.json)已完成各自原圖與來源核對。90 幀為 87 張不同的 2560×1600 原圖直接檢視，加上 u 的 660→658、665→663、677→675 三次完整 bytes 轉移；每張重複圖仍有自身 render／layout／source。51 creation／39 fresh 中，75 個可見值、12 個未提交引用畫面及三個 false-schema 邊界分別處理；90 layouts 共 **3,129 controls、0 水平缺口、28 個垂直局部控制**。

668 明確空字串與 670 省略分開檢視，673／674 空解析器物件缺少 required server，只證明草稿保存；683 補足上一批 682 的 Duration fresh。696 的 owner 尚未建立，697／698 已保存的未知鍵 false 草稿由原生資料證明，不能當成畫面直接顯示。w 的 30 個可見值均按各自保存 pointer 核對；`fallback_network_type` 的自由文字草稿不能視為合法 InterfaceType，TLS 空物件不表示已啟用。generic 用途、負向布林「明確啟用／true」、resolver 標題與引用類型不符、搜尋留白及裁切等缺口均保留。

[u 無損匯入的 T0 核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30u-shared-import-t0.json)及[169 pins 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30u-shared-import-t0-readback.json)已確認舊 653 rows／23 audits 不變，新增 30 完整紀錄、全文報告及 10 cases 無損。**shared QA 已由 T0 接受的最新快照為 683 rows／24 audits**。v／w 的原圖報告與獨立保存回讀已完成並派發依序匯入，但本節沒有把尚未覆核的 shared QA 匯入算作通過。T0 原圖紀錄累計 **743／1,209＝719 張不同原圖直接觀察＋24 次精確重複轉移**，尚餘 **466 PNG／450 種 bytes**。這仍是歷史 run `37f0982b`，不替代新 TLS／uTLS／Reality 包或完整 v3 的驗收。

### uTLS／Reality 逾時失敗保存與重跑準備

[逾時與 wrapper 增量核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-long-bound-timeout-t0.json)及[獨立讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-long-bound-timeout-t0-readback.json)確認 run `6d207e49-8ec9-475a-9ee2-72598546f136` 的 own-host 在 1,800 秒期限終止，host exit 為 -15；33 case receipts 已保存，UR34 未完成、final interaction 缺少，**整輪未通過**。878 份當輪失敗資料與逾時 receipt 保留，不能把前 33 案或失敗圖轉成最終接受。

T0 已讀回全部 1,042 pins、先前靜態審查與 preserved binary 全 bytes。新 own-host-long-bound wrapper 唯一行為差異是 1,800→7,200 秒期限，156 build/current source pins 仍符、使用相同 `14fff36a` binary，產品與固定判準沒有因逾時改動。這只接受失敗保存及重跑準備，沒有證明新一輪已執行或完成；本次核對時 Desktop 狀態為 active／inProgress 並帶 waitingOnApproval。T0 未代批或另起 native run，T1 依原授權續接。P1–P8、54 cases／94 原圖及六文件跨 PID 完整重開仍待整包核對；完整 v3、實體 Desktop、核心通訊、helper／TUN／系統網路、簽署及日常版門檻保持。


### TLS-UTLS-REALITY-1 run 217f5034：T0 原生與 94 原圖核對完成

後續 run `217f5034-cf0c-41b7-a16a-976173dbaa8e` 已完成；creation PID 19011／window 59177 與 fresh PID 19777／window 62110 均綁定先前保存的同一 binary `0916aa6669bc5d2bcad7aabe42c98b0447779e4a92067be7337df6ef0ae6c26e`。54 cases／88 creation foci、88 creation＋6 fresh originals 有各自完整資料，semantic failure 及 source drift 均為 0。本節新增後續結果，上節 run `6d207e49` 的逾時未通過與全部失敗證據保持。

[T0 完整契約核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-contracts-t0-audit.json)及[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-contracts-t0-readback.json)完成 13,652 項檢查／303 pins：156 build/current sources、153 protected sources、46 固定來源與舊包保持；實際 classifier 的 17,957 IDs 中 TUR 恰 1,699、補集 16,258，4,998 同名反例沒有誤套，舊兩包 3,597 與三包聯集 5,296 保持。106 次完整契約（88 creation＋18 fresh）、848 組 metadata、4,650 native rows、78 shapes、98 組正向呈現／637 次來源連結及 11 組布林標籤逐值核對。三份官方文件／39 sections 沿用已接受的固定來源查核；本次没有重新抓取其全文。

[T0 操作與完整保存核對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-operations-t0-audit.json)及[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-operations-t0-readback.json)完成 36,947 項檢查／1,002 pins。412 value operations、88 context operations、718 previews（714 commits／4 cancels）按原生事件順序與 UTF-8 差異重建，244 個完整文件狀態保持目標以外的原始節點及初始七區域；四個遮罩 diff 只使用已知無效的自建 non-key marker，另以操作快照和不變前後 bytes 核對。UR03／UR06／UR11／UR12／UR32／UR34 的六份完整文件，逐一比對保存及不同 PID 重開的全 source、document identity、commit／dual receipt／sync proof、branch journal 與每份 26 workspace files；沒有只比較 target leaf。

[94 取圖點綁定](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-capture-t0-audit.json)及[讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-capture-t0-readback.json)完成 5,396 項檢查／199 pins；每點的原生 clear-search、空 query、document／source／event／layout／own window 綁定相符。all pending inputs 與 preview identity 依已讀原生 guard 及實際執行事件驗證；**沒有獨立序列化完整 pending-input map**，不將這部分稱為獨立 map bytes 比對。

[T0 94 張原圖觀察與來源比對](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-direct-t0-audit.json)及[完整讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/utls-reality-run217-direct-t0-readback.json)已完成：每一固定 slot 都直接檢視 2560×1600 原圖，包含相同 bitmap 的各個 slot；共 89 種 PNG bytes。59 張有可精確核對的可見值、18 張僅容器型別、2 張遮罩、10 張未設定及 5 張非值邊界分開記錄。slot 87 的 source 省略但文字框有 pending `chrome_psk`；fresh UR03 的已保存值為 `chrome`，另列的 `chrome_psk` 是候選。3,381 可見控制中為 0 水平缺口；63 slots 的 69 個垂直局部控制與 601 個視口外控制及文字裁切限制全部保留。757 項直接綁定、111 pins 和八批完整人工觀察已回讀，並再查核 62 個 `Sources/` pins。審查器第一次把 NativeFieldKind `bool` 寫成 `boolean` 的失敗另存；修正只涉及審查器，產品、圖像、原始觀察及判準未變。

**T0 原生及自身原圖核對完成；TLS-UTLS-REALITY-1 整包仍未接受。** T1 自身的 94 原圖逐張觀察、最終 manifest／失敗歷史／handoff 仍待驗證，因此 P7／P8 未通過完整接受程序。Desktop 當前仍顯示 active／inProgress／waitingOnApproval，而最後 own-host 命令已 completed／exit 0；這不是新的 native 執行中證據，T0 沒有代批或重啟。已依原授權請 T1 續接剩餘步驟。以上均屬自建 NSWindow 原生 bitmap 與隔離文件操作，不是實體 Desktop 畫面、真實 TLS 握手、helper／TUN／系統接管或日常版證明。歷史 743／1,209 原圖及 v／w 匯入仍按上一節記錄；完整 F08、R01–R13 及 full-v3 未完成。


### 歷史原圖 indices 743–952：累計 953 張覆核

[x](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30x-visual-t0-observations.json)、[y](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30y-visual-t0-observations.json)、[z](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30z-visual-t0-observations.json)、[aa](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30aa-visual-t0-observations.json)、[ab](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ab-visual-t0-observations.json)、[ac](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ac-visual-t0-observations.json)、[ad](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ad-visual-t0-observations.json) 共 210 個取圖點已完成各自的歷史原圖與來源核對；112 creation／98 fresh，新增 204 種不同 PNG bytes。六個精確重複仍保留各自 render、狀態及版面證據，其中 ad 的兩個重複點也另行直接檢視。這七批實際直接檢視 206 幀，覆蓋全部 210 個取圖點。

156 個直接可見值、24 個僅遮罩、4 個物件存在／分支提示、6 個尚未提交引用及 20 個非值邊界分開記錄。z／aa 僅使用已核實的無效 non-key 測試標記，不涉及真實私鑰；12 張畫面在 native commit 後仍顯示草稿，此差異保持。ab／ac／ad 七張初始邊界草稿尚未建立 owner，沒有把後續保存檔的 SHA 套回初始畫面。ad 的六個待提交引用以各自相鄰 native diff 重建當時 source，四個省略、兩個已有 FIRST；候選 FIRST／SECOND 和普通文字框 placeholder 不當成保存值或空字串。

194 份完整版面紀錄共 **6,605 controls、0 水平缺口、39 個垂直局部控制**；另外 16 幀只有自身按鈕動作證據，未借用其他畫面的整體 layout。標題、來源、清除／顯示按鈕被裁切或在視區外、泛用用途未解釋 native 語義等缺口保持。Tailscale endpoint 已有專用 endpoints[type=tailscale] 來源提示，但引用搜尋框仍寫 outbound；fresh frame 946 的清除按鈕僅 2/27 點可見，列為介面修正項。

[x 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30x-t0-save-readback.json)、[y 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30y-t0-save-readback.json)、[z 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30z-t0-save-readback.json)、[aa 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30aa-t0-save-readback.json)、[ab 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ab-t0-save-readback.json)、[ac 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ac-t0-save-readback.json)、[ad 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ad-t0-save-readback.json) 已各自保存完整人工觀察與來源比對。此次文件同步重新讀取這 14 份報告／讀回；ad 另外完成 172 個 pins 的獨立全檔核對。**累計 953／1,209＝923 種不同原圖＋30 次精確重複，尚餘 256 PNG／246 種 bytes**。shared QA 的 T0 已接受快照仍為 683 rows／24 audits；後續批次的匯入未以派工或本機報告代替驗證。

這些證據屬歷史 run `37f0982b`，不替代新 TLS-UTLS-REALITY-1 包、實體 Desktop 或核心網路證據。新包仍待 T1 自身 94 張原圖觀察及 P8 最終交接；最近一次 Desktop 狀態讀取仍為 waitingOnApproval，尚無待批動作內容可供核對，已向使用者詢問提示內容。完整 v3、F08／R01–R13、真實核心通訊、helper／TUN／系統接管及日常版未完成。


### 歷史原圖 indices 953–1042：累計 1,043 張覆核

[ae](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ae-visual-t0-observations.json)、[af](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30af-visual-t0-observations.json)及[ag](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ag-visual-t0-observations.json) 共 90 個取圖點已逐張直接檢視原始 2560×1600 圖，包含五個完整 bytes 相同的重複點；新增 85 種不同 PNG bytes。54 creation／36 fresh、37 份批次 case 紀錄、90 份自身 layout／3,132 controls 均保持原生來源綁定。0 水平缺口不抵銷 33 個垂直局部控制、視區外動作及文字裁切。

69 個直接可見值、兩個物件存在提示、18 個待提交引用及一個非值邊界分開記錄。ag 的 21 個精確可見值含六個 FIRST、兩個明確空物件、四個 1s、四個空字串、四個 false 及數字 0。九個引用畫面的原生已提交狀態為五個省略、三個 FIRST 及一個空字串；其中 1018 為明確空字串，1020 清除後為省略，兩者即使同樣選了未提交的 FIRST，也沒有混為相同來源狀態。相鄰 native diff 與前後 commit 均重建核對。

DNS resolver 的 server 引用仍標成伺服器位址並提供 IP placeholder；strategy／disable_cache／disable_optimistic_cache／rewrite_ttl 的 raw-key 標題與泛用用途、負向布林的「明確啟用／true」標籤、搜尋留白及來源控制裁切列為歷史介面缺口。空物件／空字串／0 只接受畫面與保存值一致，沒有升格為核心合法性、DNS 快取／逾時／TTL 行為證據；netns 的 other_os_only 狀態與未讀取的測試路徑保持。

[ae 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ae-t0-save-readback.json)、[af 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30af-t0-save-readback.json)及[ag 讀回](../../.backups/v3-operation-review2-dispatch-20261004T074550-c543c194/catalog-next512-next30ag-t0-save-readback.json) 保留完整人工觀察與來源比對；ag 最終另讀回 171 個 pins，30 完整人工紀錄及 11 cases 全符。**累計 1,043／1,209＝1,008 種不同原圖＋35 次精確重複，尚餘 166 PNG／161 種 bytes。** shared QA 已接受快照仍為 683 rows／24 audits，後續匯入未驗證。

本節只核對歷史 run `37f0982b`；TLS-UTLS-REALITY-1 的 T1 自身 94 圖觀察及 P8 交接仍未驗證。2026-10-06 本輪 App 讀取仍回報 `waitingOnApproval`，未提供待批動作；整體 goal 目前為 `blocked`，並非完成。所需提示內容已向使用者詢問，沒有代批、重啟 native run 或以另一任務接管受阻操作。完整 v3、F08／R01–R13、實體 Desktop、核心通訊、helper／TUN／系統接管／簽署及日常版均保持未完成。

## 2026-10-06 開發回顧與執行修正

本節先完成使用者要求的回顧，再進入完整重讀主方案及必要引用、續接實作的下一步。以下為目前程式與既有證據的評估，不是完整 v3 驗收；沒有執行產品、核心或系統接管。

| 評估面向 | 判斷與直接依據 | 對後續工作的影響 |
|---|---|---|
| 是否偏離目標 | **執行重心已偏移。** `Package.swift` 中正式 `XiliuApp` 只依賴 `XiliuCore`；`AppModel.swift` 仍以 `NativeProfile`／`NativeProfileDocument` 為設定來源。新的 `XiliuNativeDocument`／`XiliuNativeUI` 僅接入獨立 `XiliuNativeEditorPreview`，尚未形成 v3 原生文件到正式產品的完整流程。這是未完成的整合，不是新模組本身沒有價值。 | 回到 S2 的完整可操作性及 S3 同一文件引擎的產品整合，再依 S4–S7 推進；簽署不阻擋不依賴它的工作。 |
| 是否加入不需要的功能 | **目前沒有足夠證據可刪除產品功能。** 原生文件、完整目錄、TLS／uTLS／Reality、腳本與相容層都能對應 v3 範圍。罕見類型、非 macOS 可執行欄位的可編輯性亦是計劃要求。 | 保留 C01–C16、O01–O07、F01–F45 所需既有能力及 R01–R13；不以簡化為由縮減原生能力。 |
| 是否過度開發／設計 | **驗證及呈現層已有過重之處；無法僅憑程式行數否定核心架構。** 預覽 host 有 24 個 Swift 檔、4,633 行，其中大量為專用操作 driver；建置、資料生成與測試等 scripts 共 191 檔、16,971 行。`TypedFormsView.swift` 同時承載 1,445 行呈現、協定說明及來源／測試掛鉤。`NativeTLSHelp` 在輸入前常態顯示目錄 ID、Schema 與長篇條件。這些數量只用於定位成本，並不代表全部冗餘。 | 先改善可觀察的日常流程與可達性；原始 ID／Schema／來源調查細節移往可展開診斷。不要另建框架或為了縮行數全面重寫；只有改動直接需要時才抽離穩定說明資料。 |
| 是否過度測試 | **是，尤其是 T0 的重複人工驗證與取證程序。** 既有紀錄已逐張覆核 1,043／1,209 歷史截圖（含 35 次重複）；新 TLS 包又要求 T0／T1 各看 94 張。同時 README／acceptance 已達 358,703／147,078 bytes，主要以逐批取證追加。主方案 8.1 要求每項必要操作測試、100% 固定能力覆蓋及真實 GUI 驗收，沒有規定此歷史截圖總量、雙重逐圖閱讀或每次重新核對整批無變更檔案。 | 停止無變更的歷史逐圖補批及重複全量人工覆核。完整操作覆蓋繼續由可追溯自動斷言證明；人工視覺檢查用於實際改動的畫面、不同布局、已知缺陷與主要流程。T0 回到針對性驗收，T1 負責實作及全面驗證。 |
| 應保留的成果 | 無損文件引擎、保存／衝突處理、型別／分支／引用表單、來源分類、已抓到的錯誤及相關回歸均有用途。舊 `NativeProfile` 相容路徑亦受主方案 7.2 保護。 | 沿用已足夠的證據，保存歷史失敗；不重建專案，不刪除舊檔、備份、既有測試或改動公開 API／DB schema／私鑰。 |

### 後續驗證方式

1. 每包先對應實際產品行為及 v3 必要項；不得以新增回條、讀圖數或重新計算 hash 當作產品進展。
2. 保持 R02／R13 的逐能力及逐類型操作責任，保留不同掛接條件與分支測試；不把抽查當成全量操作覆蓋，也不縮減分母。
3. 新變更先跑受影響的自動檢查和實際 GUI 操作；有共用介面變動、失敗或具體整合風險才擴大回歸。通過後續接產品工作，不無變更重跑。
4. 現有 TLS-UTLS-REALITY-1 的固定 P1–P8 不事後改成通過：沿用已完成的 T0 P1–P7，僅核對新交接與必要差異，完成 P8。T1 最新已回報 P1–P7／自身 94 圖完成，仍須核對產物；完成訊息本身不算接受。
5. 剩餘 166 張舊截圖保留為未覆核的歷史材料，不另補人工批次、不偽稱已看過。其相關必要行為若缺證據，列入最終產品的操作覆蓋；不把歷史圖片覆核當成 S3/S4 的前置。
6. 完整重讀 614 行主方案及下一實作範圍必要的官方引用後，由既有獲授權 T1 續接。已知 UI 缺陷須修正；S4/S6 的真核心／實機證據及 S7 長測仍須實際完成。

本次回顧前兩份文件備份：`.backups/v3-review-replan-20261006T132802/`。非 Git 專案未初始化 Git。回顧結果會在下一次派工傳達；本節不代表產品已完成或日常版可用。

### 完整重讀與下一實作包

已在回顧後完整重讀主方案 1–614 行，並重查固定 v1.14.2 的 Options、Registry、Schema、inbound／outbound／endpoint 索引及 Surge 官方工作流；本次官方圖像觀察見 [介面參考](ui-reference.md#2026-10-06-官方圖像重新查核)。

TLS-UTLS-REALITY-1 的 **P1–P8 已接受，僅限原凍結包**：[T0 最後接受](../../.backups/v3-review-replan-20261006T132802/tls-utls-reality-p8-acceptance.json)。沿用既有獨立審查，核對最終來源及新增 T1 觀察與交接；沒有重跑原生案例、重看影像或重新 hash 全部 5,020 檔。局部可見等限制保持，完整 S2／R02／R10／R13／v3 不升格。

下一包 **S2-USABILITY-1** 續用 T1-A `01a0fb0d-f41b-7242-bf34-6298353c76db`／local，沿用設定、child 0。T1-B 最新仍為 failed／Bad Request，本包串行交現有產品 writer，不重建任務；T0 加 T1-A 預留 2 個活躍名額。

- 交付：表單優先顯示名稱、用途摘要、目前值、輸入及主要動作；完整条件／來源／ID／Schema 保持可查，診斷細節收合。修正 DNS server 引用的位址標籤／placeholder 及 endpoint 引用的 outbound 誤標，保留完整能力與合法值域。
- 寫入：A 單獨維護 `Sources/XiliuNativeUI/`、必要本包 checks／隔離 preview driver，以及既有 forms evidence 下的新有界目錄及獨立 build/output。原生文件引擎、能力資料、Core、App／RuntimeAgent、公開契約與根總進度只讀。
- 驗收：受影響自動檢查、實際原生控制、最終 binary 保存／重開與不同布局視覺驗證；涵蓋一般值／負向布林、長 TLS 說明、DNS／endpoint 引用及最小視窗。保留精確 source、遮罩、未設定語意；不補歷史截圖、不重跑充分且無變更的覆蓋、不建多層自我 hash 封包。
- 通過後續接 S2-FORMS-1 剩餘功能與必要操作覆蓋，再依 S3 接正式 App 的同一文件流程；簽署留 S6。本包不取代完整 v3。

### S2-USABILITY-1 已接受與操作覆蓋續接（2026-10-06）

本包的表單資訊順序、詳情收合、DNS／端點引用名稱及有限原生流程已接受；[T1 結果](../evidence/v3-s2-forms-1/usability-1/result.md)與 [T0 核查](../../.backups/v3-review-replan-20261006T132802/s2-usability-1-t0-acceptance.json)保留最終版本及限制。八項 controller checks、最終 binary 的原生控制操作、保存後不同 PID 重開均通過；T0 核對相關來源與保存 bytes，直接抽查兩張最終最小視窗原圖，沒有重跑充分證據。長表單仍需垂直捲動；這些結果不代表正式 App、物理 Desktop、核心或完整 v3 已通過。

下一包由同一 T1-A 續接 S2 的真正操作缺口：先按 ID、操作與掛接情境整合已接受證據，再以既有原生 driver 補未覆蓋項，保留固定目錄與 R02／R13 責任。17,957 減去已接受連續 1,792 筆所得 16,165，僅是該 ledger 的補集，不能直接當作全部未驗證數。新增執行取消非必要逐 ID 圖像及反覆重寫完整 ledger，先以有界批次確認操作與結果證據仍完整，再持續補齊；不增加歷史人工讀圖門檻。四項 schema lowercase User 負向預期與核心 decode 未知分開記錄，不當作 GUI 失敗。S3 同一原生文件到正式 App 的整合仍待此階段必要前置。

### S3 產品整合設計（受控範圍已接受，實際使用仍待驗證）

以下由目前程式與主方案 3.1–3.4、7.1–7.2 核對，作為 T1 整合契約。2026-10-07 完成下方 S2 必要操作及逐類型 GUI 原始證據對帳後，已向同一 T1-A 派發 S3-APP-1；目前受控整合結果與實際使用缺口見後方「S3 受控產品整合與現存缺口」。單一寫入範圍擴至正式 `XiliuApp` 接入、必要 `XiliuNativeUI` 共用呈現與 package 輔助、`Package.swift` 依賴及正式 bundle 資源打包與隔離驗證；文件引擎、Validation、固定 catalog／runtime 契約、Core／RuntimeAgent 及既有公開 API 保持。T0 統一維護根文件，沒有新增 chat／agent 或變更模型。

- 正式 `XiliuApp` 的原生模式由一個 `NativeEditorController` 管理同一 document／session／store。入站、出站與策略、路由與規則集、DNS、端點、服務、共用資源及完整設定樹直接操作同一原生路徑；沿用已驗證表單與 preview／commit 語意。保留 legacy 相容入口與公開契約，原生文件不投影回舊 `NativeProfile`／compiler。
- 專用頁提供清楚的列表、選型及常用欄位，進階區沿用完整結構化能力。新增節點、策略組、內建出站、端點、入站與服務維持各自分類；類型來自固定 catalog。正式主導覽與編輯器不疊成兩套側欄，工程 ID／schema／來源細節可按需展開。
- 新建、匯入副本、換檔、重開及離開流程須保護尚未預覽輸入、待確認 preview、未保存 source 與分支選擇。保存失敗或工作副本同步未完成時，狀態與原因須保留；不得默認已保存後丟棄舊編輯。匯入來源與資產工作目錄保留，App 偏好不混入核心配置。
- 純編輯啟動與 `ProductBootstrap.startAgent()` 分離，讓正式 App binary 可用自建資料根驗證 GUI，不註冊 RuntimeAgent 或接管網路。草稿、保存及執行狀態分開；S4 尚未接入的 check／套用不顯示成功，S6 的 helper／簽署仍另驗。
- Bundle 帶入既有 reader 所需固定資料、八個 pinned runtime modules、forms policies 及它們明確引用的公開證據，保留 reader 的版本檢查與相對路徑。不得依賴開發專案、歷史截圖或完整取證目錄；Python runtime 的可用性須直接驗證並如實列為依賴，不以目前機器存在推導一般安裝可用。
- S3 驗收對應最終正式 App bundle：隔離新建／匯入與跨頁編輯、適用逐類型新增、同文件完整保存／不同程序重開、未保存切換及不同尺寸操作；以可歸屬的實際視窗驗證產品畫面。沿用無行為變更的 S2 表單覆蓋，不因接上外殼重跑全部 17,957 筆；受影響入口與共同元件有實質變動時才補相關回歸。此設計不替代 S4–S7 的核心通訊、系統接管及長測。

**S3 首輪正式 App 預覽（2026-10-07，非整包驗收）：** [861460cb 執行回條](../../.build/v3-s3-app-1/runs/861460cb-1a63-4510-a2c8-6f2c0a8c8066/evidence/receipt.json)對應正式 `Xiliu.app` binary、PID `74256` 與視窗 `85330`；載入 17,957 項固定目錄及 72 個有效 factory，完成 11 頁的正常／較小視窗側欄操作與 22 張原始畫面。T0 直接核對 binary SHA、PID／視窗配對及各 PNG bytes；這些是 App 內 NSControls 操作與 NSWindow bitmap 證據，尚非 physical Desktop 互動或保存／重開驗收。後續來源仍在修正，這輪回條只對應其固定 binary。

T0 另核對 bundle 的 94 個必要資源／62,710,025 bytes 與 manifest 相符，包括 20 個固定 catalog 檔、8 個 pinned runtime modules、3 個 reader／pins 檔、2 個 forms policies、1 個 shape policy 與 60 份明確引用的公開資料；目前載入依賴本機 Python 3.9.6，沒有將 Python 包入產品。129 個受保護 baseline 檔現行 SHA 均相符。受控程序觀察僅記錄 App 與其 Python child，未觀察新增 RuntimeAgent／core／helper。代理與 DNS 的前後摘要相同；路由原始摘要不同，僅取前四欄的拓撲摘要相同，不能宣稱完整網路狀態未變或確定差異原因。

T0 已實際檢視概覽、出站、路由、資源及進階頁的代表畫面，發現專用頁仍回退到根表單、常用欄位只是跳轉入口，以及小視窗底部詳情被裁切，已交同一 T1 修正。S3 專用頁及視覺驗收仍未通過；保存、不同程序重開、未保存換檔／關窗、選單／sheet／快捷鍵與填有資料的各頁渲染仍待證據。首輪啟動失敗及修正前圖像保留，不以後續程式變更改寫舊結果。

**S3 首條填值保存／重開通過（2026-10-07，仍非整包驗收）：** 正式 App 已從空白文件透過出站專用頁新增 HTTP 節點，經原生欄位輸入與 preview／commit 設定 `server`、數值 `server_port` 與 `tag`，在設定檔頁改名稱後以 Command-S 保存。[cb99e229 建立回條](../../.build/v3-s3-app-1/runs/cb99e229-d4f1-4aef-9860-798a97404fd4/evidence/receipt.json)對應 PID `76403`；[ed35fc17 重開回條](../../.build/v3-s3-app-1/runs/ed35fc17-0add-4439-a098-c4176b3129aa/evidence/receipt.json)由 PID `76508` 使用同一 bundle、原資料根重新載入，核對文件／清單身分、來源 digest、表單分支 identity、名稱、工作副本同步及無未保存狀態。T0 直接核對實際 binary SHA `4d2f78d037dcbc11c0301c67aaff99eec473e9e2d0cba07d224b8af815c0a921`、兩次 launch／receipt 的 PID，以及 revision 與 work 的 97 bytes 完全一致；保存內容為 HTTP、`198.51.100.24`、數值 `8443` 及 `S3 HTTP node`。94 個 bundle 資源逐檔相符，129 個受保護 baseline 檔仍未變更。

先前專用頁回退根表單、常用欄位只有跳轉及資源頁底部裁切已修正。T0 已檢視首輪 [ac5b7dcf 正常填值畫面](../../.build/v3-s3-app-1/runs/ac5b7dcf-641d-487c-867d-6c3e24b6c3b2/evidence/pilot-normal.png)／[較小視窗畫面](../../.build/v3-s3-app-1/runs/ac5b7dcf-641d-487c-867d-6c3e24b6c3b2/evidence/pilot-small.png)，以及上述接受版本的 [fresh 重開畫面](../../.build/v3-s3-app-1/runs/ed35fc17-0add-4439-a098-c4176b3129aa/evidence/fresh-outbound.png)；常用欄位可直接編輯，較小視窗採垂直捲動。`path` 的過窄翻譯及重開後列表選取標示仍交原 T1 修正。首輪 pilot 因視窗尚未完成更新而找不到可用側欄的 [fda969f2 失敗回條](../../.build/v3-s3-app-1/runs/fda969f2-68fa-4a4e-a336-79cf39e3b5fd/evidence/failure.json)保留；修正控制等待、數值型別斷言與失敗事件保存後才取得上述通過結果。

這一接受僅涵蓋單條 HTTP 新增、三欄編輯、保存及不同 PID 重開。其餘適用型別、跨頁／sheet／選單操作、匯入副本、未保存換檔／關窗與失敗保留，以及全部填值頁面的最終版本渲染仍由同一 T1 持續完成。這些回條屬 App 內 NSControls／NSWindow 證據，物理 Desktop 操作及 S4–S7 仍未驗證；前後代理／DNS 摘要相同，路由摘要存在差異，不宣稱整體網路狀態未變。

### S2-OPERATIONS-2 首批 512 項接受（2026-10-06）

既有原生 driver 的 operation-only 模式已完成兩個互不重複的 256 項批次。每項仍透過 NSControls 操作並保存，再由不同 PID 重開核對；已具備編輯證據的項目只補缺少的保存／重開，隔離準備動作另標為不增加覆蓋。新模式取消逐 ID PNG、被動版面紀錄及反覆重寫全 ledger，舊模式保留。

| 固定批次 | 原生結果 | 建立／重開 PID |
|---|---|---|
| [578cd684：256 項](../../.build/v3-s2-operations-2/preview-runs/578cd684-ebaf-4e14-a364-72db87e8afc5/receipt.json) | 保存 256、fresh 256；零 semantic failures、零 source drift | 49029／50036 |
| [903f7e6a：256 項](../../.build/v3-s2-operations-2/preview-runs/903f7e6a-2adc-4ceb-937b-227202da7c9c/receipt.json) | 保存 256、fresh 256；零 semantic failures、零 source drift | 49021／50140 |

T0 核對兩批 ID 無重疊、全部保存／fresh 回條中的文件身分及 source digest 一致，抽查五項的實際保存 bytes 與逐案原生命令範圍，包含只補保存／重開的既有部分覆蓋案例。保存的 binary 實際 SHA 為 `a820cff005fa3c08f0146b3a5d493df7c4eb226d3dafd00db1a40660aa789313`；兩批使用已核對 bytes 的同一不可變責任清單 `06fcd429edbb9ddb6e248bba50275868f38973305e7adf5d427206043c7610c1`。本次接受限這 512 項操作證據，未重跑舊矩陣或增加人工讀圖門檻。

[工作統計](../evidence/v3-s2-forms-1/operations-2/progress.json)在兩批完成時記錄必要操作聯集 2,414／17,957，餘 15,543；其中包含先前已接受範圍及本包有限試跑，不能將本節稱為完整 S2 通過。T1-A 繼續以最多兩個隔離批次補真正缺口，來源及各批責任版本凍結；T0 與 T1-A 預留 2 個活躍名額、child 0，不另建任務。

[R13 既有責任索引](../evidence/v3-s2-forms-1/operations-2/r13-existing-responsibilities.json)保留 72 類型／304 樣例的已接受原生建立與往返。T0 抽查後，索引已將適用候選欄位與實際 `checkedOccurrences` 分開：抽查 TLS 樣例的 306 個候選欄位不計成 306 項操作，實際 15 個 ID／路徑與原回條一致。certificate_providers/tailscale 的未解引用草稿保持原狀，不誤列為 endpoints/tailscale 的新增缺口。完整參數、合法引用及 M 的套用／通訊仍按各自責任驗收。

此進展不代表正式 App、物理 Desktop、核心、系統接管、完整 R02／R10／R13 或 v3 已通過。備份及本次差異沿用 `.backups/v3-review-replan-20261006T132802/`，非 Git 專案未初始化 Git。

### S2 操作宿主 activity 與有界驗證（2026-10-06）

後續批次持續沿用固定責任清單。[008-a](../../.build/v3-s2-operations-2/preview-runs/a6e30f6b-e62e-4f24-867a-9571097ebe0d/receipt.json)與 [008-b](../../.build/v3-s2-operations-2/preview-runs/644ce36a-04bb-411f-9a73-70fdf6da2d9b/receipt.json)各 256 項均完成原生操作、保存及不同 PID 重開，零 semantic failures／source drift；建立／重開 PID 分別為 53183／54577、53297／54737。T0 抽查完成回條、數量、固定版本及第二批 ledger 實際 digest。兩批完成時必要操作聯集為 3,950／17,957；現有批次安全結束後，T1 才結束兩個自建補位父程序並修改來源，沒有中途改動仍在驗證的版本。

測試宿主 `FormsDriver.swift` 現在只對 `formsCheck`＋operation-only 的 catalog／reopen 自檢使用 `ProcessInfo.beginActivity(.userInitiatedAllowingIdleSystemSleep)`，以 `defer` 配對 `endActivity`，完成或拋錯後才返回外層終止流程。`Main.swift` 僅增加對應事件紀錄；正式 App、文件引擎及全域休眠設定未變更。此調整依 [Apple 對長時間非同步工作的 activity 指引](https://developer.apple.com/library/archive/documentation/Performance/Conceptual/power_efficiency_guidelines_osx/PrioritizeWorkAtTheAppLevel.html)，不據此推定先前程序實際進入 App Nap，亦未宣稱效能增益。

新版固定 binary SHA 為 `a1fa89142ba3325ef1700e66d15d98c91fb2def7d2b971c25591aba445e27bf8`，建置回條為 [113e5471](../../.build/v3-s2-operations-2/runs/113e5471-b608-425e-b264-cbb2f53a7ed4/receipt.json)。從尚未通過項選出的兩組各八項已通過：[pilot-a](../../.build/v3-s2-operations-2/preview-runs/77e3ee22-8f3a-4c6e-9766-000939d107d4/receipt.json)、[pilot-b](../../.build/v3-s2-operations-2/preview-runs/fe15e674-ee4a-4d75-a359-aa9c3dc14a39/receipt.json)。T0 核對 16 個 ID 無重複、全部保存／fresh 文件身分及 source digest 相同、PID 不同，抽查兩份實際保存 bytes 與保存執行檔 hash；四個 creation／fresh 流程均各有一次 begin／end，無來源漂移或語意失敗。錯誤路徑的釋放由本次定向程式核查確認，沒有另加故障矩陣。

此時間點的必要操作聯集為 3,966／17,957，尚餘 13,991；即時統計沿用[同一進度檔](../evidence/v3-s2-forms-1/operations-2/progress.json)。新版通過後依既定最多兩個隔離批次續補缺口，已通過矩陣不重跑。完整 S2、R02／R10／R13、正式 App、物理 Desktop、核心及完整 v3 仍未完成；本節只接受有界宿主變更與這 16 項新證據。

### S2 重開補驗與四程序續跑（2026-10-06）

後續必要操作持續累計，但 012 的一批在保存 256 項後發生重開缺證據：[09bee49d 原回條](../../.build/v3-s2-operations-2/preview-runs/09bee49d-dd97-4e7b-886d-8509dcda5a0f/receipt.json)的 fresh 退出碼為 0，卻沒有原生互動回條，因此原批次為未通過。日誌只有 bridge 的 `BrokenPipe`，宿主提早退出原因仍未知；兩個補位佇列因這筆失敗自然停止，沒有先行啟動四程序試跑，也沒有向舊 PID 發送停止訊號。

已完成的建立與保存證據保留，只用同一固定 binary、原 ledger 和 256 份工作副本補一次獨立 fresh：[配對補驗回條](../../.build/v3-s2-operations-2/preview-runs/09bee49d-dd97-4e7b-886d-8509dcda5a0f/fresh-supplement-9e31423f-2e32-492c-9bc1-053aa83a2455/receipt.json)的 PID 為 57742，與建立 PID 56654 不同。T0 核對原失敗回條未改寫、原 ledger digest 相同、全部 256 項文件身分／來源 digest／新 PID 回讀一致，抽查第 0／127／255 項的實際保存 bytes；補驗的 activity 配對、語意及來源檢查通過。這證明缺少的重開操作已補齊，不證明原退出原因已修正。進度索引保留 `historicalFailedFreshBatches` 與新證據連結。

T0 對當時兩個自建宿主及系統資源作唯讀核對：48 GiB RAM、15 個邏輯 CPU、每宿主約 500 MiB RSS，當下 swap 使用為零。依此安排四組各八個尚未通過 ID，維持同一 `a1fa8914…` binary、`06fcd429…` 責任版本與原生判準。這是必要案例的排程調整，沒有新增 benchmark、模型、agent、建置或產品來源修改；資源快照也不是正式 App 效能驗收。

| 四組必要案例 | 結果與證據 |
|---|---|
| [8805fee5](../../.build/v3-s2-operations-2/preview-runs/8805fee5-2291-4a60-876f-2df930ee1b2e/receipt.json) | 八項保存及 fresh 通過；PID 57961／58058 |
| [0ccf3794](../../.build/v3-s2-operations-2/preview-runs/0ccf3794-6b96-4b25-804e-ea9c81e01c29/receipt.json) | 八項保存及 fresh 通過；PID 57993／58071 |
| [14451f04](../../.build/v3-s2-operations-2/preview-runs/14451f04-43b7-4068-8ac7-7b7e80034a93/receipt.json) | 八項保存及 fresh 通過；PID 57996／58073 |
| [a5c5a6e3 中斷記錄](../../.build/v3-s2-operations-2/preview-runs/a5c5a6e3-2702-41d0-8af0-8358b8eb6318/interruption.json)與[獨立 fresh 補驗](../../.build/v3-s2-operations-2/preview-runs/a5c5a6e3-2702-41d0-8af0-8358b8eb6318/fresh-supplement-ed0fe3ff-b5fc-48c9-b84c-a044cb7aeead/receipt.json) | 原建立／保存八項完整，觀察回合中斷且原總回條未產出；核實該程序已不存在後只補 fresh，PID 58000／62242，不虛構原 native exit code |

T0 核對四組 32 個 ID 與選取清單完全一致且互不重複，八個建立／fresh PID 不同；全部 32 份實際保存 bytes、文件身分及 fresh digest 一致，八個流程的 activity 各自配對。第四組 fresh 是中斷後獨立補驗，沒有聲稱四組 fresh 全部同時完成。`historicalInterruptedObservations` 保留該次中斷，與前述真正失敗分開記錄。

此時間點[工作聯集](../evidence/v3-s2-forms-1/operations-2/progress.json)為 6,046／17,957，餘 11,911。後續改為最多四個隔離原生宿主、每批 128 項、互斥 ID 與資料根，完整通過後才補位；若出現真實程序間干擾則保留失敗並回到兩宿主。T0＋T1-A 仍為兩個 agent、child 0，沒有新增對話或變更模型。完整 S2、R02／R10／R13、正式 App、物理 Desktop、核心、系統接管及完整 v3 仍未完成。

### S2 子欄位捲動修正與前綴補驗（2026-10-06）

四宿主 013 的四批各 128 項通過：[078386c7](../../.build/v3-s2-operations-2/preview-runs/078386c7-be28-4848-8627-eb290555a2fa/receipt.json)、[0e8ab420](../../.build/v3-s2-operations-2/preview-runs/0e8ab420-d02e-4124-9b96-389b99ec7ffb/receipt.json)、[41292d7a](../../.build/v3-s2-operations-2/preview-runs/41292d7a-acb8-41fa-a3a8-6b7980385cc4/receipt.json)、[c5c97faa](../../.build/v3-s2-operations-2/preview-runs/c5c97faa-ec11-4b00-b52e-68aa7b419907/receipt.json)。T0 核對全部 512 份實際 `work/config.jsonc` digest、互斥 ID、非空操作材料，以及不同 PID 的原生重開動作；四批回條、ledger、來源與 activity 配對均吻合。此時工作聯集為 6,558／17,957。

後續 014 四批均在 `kind-21` 控制項未建立時失敗；[四批觀察](../evidence/v3-s2-forms-1/operations-2/batch-014-failure-observations.json)及[舊 binary 單案例重現](../../.build/v3-s2-operations-2/preview-runs/840559f6-7767-41cf-b9a5-cf6808ac3c44/receipt.json)保留原失敗。單宿主亦可重現；實際畫面、來源與原生命令指向獨立 `LazyVStack` 子欄位區尚未捲入新列，不能歸因為四程序干擾。

四批失敗前已有 109／92／100／100 項成功保存。先以同一 `a1fa8914…` binary 和原保存材料完成不同 PID 的重開：[401 項配對證據](../evidence/v3-s2-forms-1/operations-2/batch-014-prefix-fresh-result.json)。T0 核對全部 401 份實際保存 bytes、文件身分、fresh digest、不同 PID 與原生重開動作；ledger 是原 JSONL 的完整逐列投影，四份 failed 回條的 digest 不變。只承接這 401 項，失敗中的未完成案例未被計入。進度保留 `historicalFailedCatalogPrefixes` 和各原失敗／補驗連結。

修正限於 [CatalogDriver.swift](../../Sources/XiliuNativeEditorPreview/CatalogDriver.swift)：operation-only 操作在找不到新子欄位的控制項時，先捲動其現有原生欄位清單、等候該列建立，再沿用完整可見及操作結果檢查；捲動前後來源 digest 必須相同。第一版完成修改後仍在清除前缺少 `select-21`，[該次失敗](../../.build/v3-s2-operations-2/preview-runs/a3012736-eaf9-43c9-90a6-63334421cb10/receipt.json)保持未通過，最終讓修改與清除共用同一捲動準備。相對原固定建置的 157 個來源 pin，只有此 driver 改變；[最終 diff](../evidence/v3-s2-forms-1/operations-2/lazy-row-driver-change.diff)與修改前副本保留，NativeUI、公開 API、schema、核心及系統設定未改動。

[最終建置](../../.build/v3-s2-operations-2/runs/07bd432e-264a-48c7-853e-b3c8936ea3f1/receipt.json)的 binary 為 `4e8c3404…`，沿用 `06fcd429…` 操作責任版本。[四個首失敗案例回條](../../.build/v3-s2-operations-2/preview-runs/247ac149-35d3-4d57-9f49-658a7d625312/receipt.json)全部通過：兩個容器案例完成子值修改及父容器清除，兩個邊界案例完成子值修改及原生移除；四項皆保存並由 PID 64809 重開，與建立 PID 64784 不同。T0 逐項核對實際保存 bytes、文件身分、fresh digest，以及捲動後 `kind-21`／`select-21` 完整可見及後續原生命令；保存 binary digest 與來源 pin 亦相符。未知鍵案例保留負向草稿分類，沒有當成 schema 合法值。

修正接受時工作聯集為 **6,963／17,957，餘 10,994**；已恢復最多四個宿主、每批 128，僅續補未通過項。既有充分證據沿用，沒有重跑舊 6,558 項或新增逐 ID 圖像。此接受限捲動修正、401 項配對補驗與四項新操作，不代表完整 S2、R02／R10／R13、正式 App、物理 Desktop、核心、系統接管或完整 v3 通過。

### S2 八程序有界試行與續跑（2026-10-06）

015–025 的必要操作持續通過，工作聯集先增至 12,595／17,957。T1-A 核對各批實際保存 bytes、固定 recipe、原生命令及不同 PID 重開；T0 定向讀取這些批次的原回條，皆為 native exit 0、semantic 通過、零 source drift，建立與重開 PID 不同。沿用相同 `4e8c3404…` binary 及 `06fcd429…` 操作責任版本，沒有重跑舊矩陣。

為調整剩餘案例的排程，T0 唯讀核對當時四個自建宿主：合計約兩個 CPU 核心、1.5 GiB RSS；主機為 15 個邏輯核心、48 GiB 記憶體且當下未使用 swap。依此安排一次八組各八項的必要案例試行。這是資源快照，不能單獨證明可加速或正式 App 效能合格。

[安全收尾記錄](../evidence/v3-s2-forms-1/operations-2/eight-host-drain.json)保留實際程序歸屬與訊號：只暫停已重新核實的自建 supervisor 64908，讓四組既有 025 runner／原生宿主完成保存與 fresh。確認原生宿主及 direct children 均已不存在、四份 native 回條通過後，才結束舊 supervisor；其 exit 143 記為刻意排程終止，沒有改成 native 失敗，也未向舊快照 PID 或程序群組發送訊號。

[八組選取清單](../evidence/v3-s2-forms-1/operations-2/eight-host-pilot-selection.json)固定在聯集 12,595、餘 5,362 時取 64 個尚未通過且互斥的必要 ID；[八組結果及原回條索引](../evidence/v3-s2-forms-1/operations-2/eight-host-pilot-result.json)全部通過。T0 核對全部 64 份實際保存 bytes、documentID、fresh digest、原生 save／reopen、非空操作材料及固定 plan；八個 bundle／data root 各自獨立，八個建立與八個重開 PID 共 16 個互不重複。八份實體 binary 與 ledger digest 吻合，16 個流程各有 activity begin／end，157 個來源 pin 無漂移。

第 3／8 組較慢時保留其活程序與原始 elapsed 證據，沒有因觀察等待而重啟；兩組最後也完成各八項保存與 fresh。此試行只支持該 64 項在八宿主排程下的正確性，不宣稱已量得加速、普遍不存在干擾或通過 R10。沒有新增 agent、對話、模型、來源修改、benchmark 或逐 ID 圖像；T0＋T1-A 仍為兩個 agent、child 0。

接受時工作聯集為 **12,659／17,957，餘 5,298**。後續以最多八個隔離原生宿主、每批 128 接續唯一未通過 ID，維持原生完整可見、操作、保存與不同 PID 重開判準；若有新失敗，依實際原因處理並保留證據，若證明為宿主間干擾則回到四宿主。完整 S2、R02／R10／R13、正式 App、物理 Desktop、核心、系統接管及完整 v3 仍未完成。

### S2 固定逐項操作集合補齊（2026-10-07）

固定 v1.14.2 清單的必要操作聯集已達 **17,957／17,957，剩餘 0**，見[同一進度檔](../evidence/v3-s2-forms-1/operations-2/progress.json)。其中包含 9,506 個欄位 ID（8,948 個 schema 欄位及 558 個源碼補足欄位）、3,924 個分支，以及原有節點、引用目標、陣列元素、map 值與約束 ID。此前已接受 1,797 項完整責任，本包補齊 16,160 項；各項仍連回固定 recipe、掛接情境、必要操作與保存／不同 PID 重開證據，沒有縮減清單或以候選適用欄位加分。

026–029 另完成 4,096 項。030 八批均遇到枚舉 discriminator 離開固定 row 情境後，下一次 `typed-use-enum` 停用；[原八次失敗與單宿主重現](../evidence/v3-s2-forms-1/operations-2/batch-030-failure-observations.json)保留。失敗前已保存的 800 項，以原 `4e8c3404…` binary 補新程序重開，[第三次補驗](../evidence/v3-s2-forms-1/operations-2/batch-030-prefix-fresh-result.json)通過後才計入；因 fixture 準備不完整而失敗的[第一次](../evidence/v3-s2-forms-1/operations-2/batch-030-prefix-fresh-result-attempt-1.json)與[第二次](../evidence/v3-s2-forms-1/operations-2/batch-030-prefix-fresh-result-attempt-2.json)保留。T0 核對全部 800 份實際保存 bytes、文件身分、原 JSONL 的精確 ledger 投影、原生保存／重開及不同 PID；原 failed 回條未改寫。

[修正差異](../evidence/v3-s2-forms-1/operations-2/enum-context-driver-change-final.diff)只涉及 `CatalogDriver.swift` 與 `ReopenDriver.swift`。discriminator 已離開其固定情境時，沿既有父層／來源欄位控制修改同一 pointer，記錄真正欄位 token 與來源 digest 的變化，再回同一表單；準備情境不算欄位修改。第一版完成八項操作後，[重開仍失敗](../../.build/v3-s2-operations-2/preview-runs/c85a1370-136e-4cc8-8da7-e66e6eaaece1/receipt.json)：分支選擇已精確還原，但驗證器無條件要求情境就緒，與刻意保存的 `provider=alidns` 草稿不符。最終記錄保存前實際 `needsStep`，重開須逐 ID／pointer／sourceSHA 精確一致；需切換情境的草稿亦須保留可操作的原生 context 按鈕。舊 ledger 未宣告此狀態時，仍沿用原 false 要求。

[最終建置 8506fc06](../../.build/v3-s2-operations-2/runs/8506fc06-1d39-4329-b647-010187545b21/receipt.json)的 binary 為 `f67fdf551fc5bf41a86cf316da392762e5f83ba21dd7df8bdbbad46112f745af`，沿用 `06fcd429…` 責任清單。[八個原失敗 ID](../../.build/v3-s2-operations-2/preview-runs/f9646c09-7508-44a3-8199-c08d6213ed84/receipt.json)全部通過，建立／重開 PID 為 71021／71043。T0 核對真正欄位變更、清除、重建、實際保存 bytes、文件身分及重開前後相同的草稿情境；157 個來源 pin 中僅上述兩個 driver 改變，產品 NativeUI 與固定 recipe 保持同一版本。

最後用同版 binary 將[剩餘 394 項](../evidence/v3-s2-forms-1/operations-2/resume-final-cc8abd1a-a405-444d-99a8-0b91f8b91b45/selection.json)分成 50／50／49／49／49／49／49／49 項，[八批全部通過](../evidence/v3-s2-forms-1/operations-2/resume-final-cc8abd1a-a405-444d-99a8-0b91f8b91b45/result.json)。T0 核對全部實際保存 bytes、documentID、fresh digest、原生 Save／Reopen、固定 plan、八份實體 binary 與 16 個不同 PID；各流程 activity 配對。370 項情境就緒與 24 項需切換情境的草稿，在保存前與 fresh 均一致。已接受矩陣未重跑，沒有新增逐 ID 圖像。

[最後責任對帳](../evidence/v3-s2-forms-1/operations-2/completion-review.json)已通過，SHA 為 `999a26cf9db6c239ebf7b5cbf69997afa193ca90146132a30e914536ab0085bc`。T0 對本包 16,160 項逐一比對必要操作，排除 2,315 筆情境準備、恢復與引用前置建立，沒有未映射的必要操作；計入的修改與清除均有真正來源差異。原 1,792 項完整 recipe 與五項已接受原子操作維持原證據；對帳器最初把 `{key}` 當字面值造成 assertion，改依既有分段契約匹配後通過，沒有改產品、recipe 或重跑案例。

R13 的 **20 種出站與 5 種 endpoint**，已由 T0 核對 **112 個既有實際建立樣例**，並將 **1,730 個欄位、共 3,158 個相關 ID** 逐一對到相同類型掛接情境、concrete pointer、原操作 artifact、source digest 及不同 PID 保存／重開證據。25 種 basic 均為從空白經原生選型建立，合法引用各有原生選取證據；候選適用欄位計入數為 0。既有 20 個特定引用與七個源碼引用案例沿用其實際正負向範圍，四項 lowercase User `doesNotConform` 與原草稿保留，未推論核心已可執行。

本節接受 S2 固定受控原生操作與逐類型 GUI 的必要前置，S3 已按上方契約續接正式 App 整合。完整 R02／R10／R13、物理 Desktop、M 的套用／通訊、系統接管及完整 v3 仍待各自必要驗收；不重跑充分且無行為變更的全量表單矩陣。備份及差異沿用既有回顧備份目錄。


### S3 受控產品整合與現存缺口（2026-10-07）

S3-APP-1 的正式原生工作區、專用頁及下表受控行為已接受。完整 S3／R10 尚未通過：原生選檔面板的正向實際選檔及 physical Desktop 操作仍缺證據，不以已通過項抵銷。此缺口不阻擋獨立的 S4 核心整合工作，仍為後續必要驗收。

| 原包條件 | 本次核查與接受範圍 | 尚缺證據 |
|---|---|---|
| S3-A 同一文件 | 正式 XiliuApp 共用 NativeEditorController／session／store；跨頁來源、保存與不同 PID 重開的 documentID、revision/source/form 身分及名稱相符 | 完整 R10 的真人操作 |
| S3-B 專用頁 | 固定目錄的 20 種出站及 5 種 endpoint 均從新入口實際選型建立；另驗入站、DNS server、service、provider、規則／資源入口及常用欄位。保留重複鍵、未設定／false／空字串差異、未知欄位及精確數字 | M 的核心套用／通訊留 S4／S6；未將未完成草稿稱為合法可執行配置 |
| S3-C 文件生命週期 | 選單／快捷鍵／sheet 的取消、捨棄及保存後切換保護輸入、preview、source、form journal、工作副本與清單待保存狀態；載入／保存失敗保留原文件；空白關窗後可重新建立可編輯文件；正常結束有實際終止回條 | NSOpenPanel 正向實際選檔未驗證；取消面板與同匯入路徑的副本載入不能替代它 |
| S3-D 純編輯隔離 | 純編輯啟動不調 ProductBootstrap.startAgent；受控程序只有 App／Python，未觀察新增 RuntimeAgent、core 或 helper；保存狀態與未套用狀態分開 | 路由摘要有差異，原因未知；不宣稱整體系統網路完全未變 |
| S3-E Bundle 資料 | 最終包的 94 個資源／62,710,025 bytes 與固定來源逐檔相符；20 catalog、8 runtime modules、reader／policy／明確公開來源閉合；Python 可用性及缺失提示有原生程序證據 | Python 3.9+ 是本機依賴，未內附；本包不是一般安裝驗收 |
| S3-F 產品畫面 | T0 直接檢視一般尺寸全 11 頁、較小尺寸全 11 頁、長路徑及進階入口，並檢視最後版本的已載入／未載入概覽及 fresh 畫面；PID、可見視窗、PNG 原 bytes 均有對應 | App 內 NSControls／NSWindow bitmap 不等同 physical Desktop／真人認可 |

主要來源與版本關係：

- [dc2386fa entries](../../.build/v3-s3-app-1/runs/dc2386fa-ce4b-4e61-acfd-9388d372db7c/evidence/receipt.json)：PID `81415`、binary `1b48f3d71777d6f810d1f663584aa26b5834161a1394138f7e418637018277db`，53 筆操作／斷言記錄與 27 張原圖；[617b79f4 fresh](../../.build/v3-s3-app-1/runs/617b79f4-0f23-4b96-9a2b-9e96645b83cb/evidence/receipt.json)由同一 binary 的 PID `82045` 重新載入。T0 直接核對實際 source／work／revision bytes、metadata、原匯入文件與相對資產；保存 source SHA 為 `aeb28ff4ad3eacc65542c21350e2563d849ed7bc4d6877efcef03757d9ea263a`，原匯入 SHA `fe2a6ae81acd5cce7f9e7a35910e94ffd5645e8bf1e4d8571d29625088dd312c` 保持。DNS 規則的網域／server 及遠端 rule-set URL 均經同一表單寫入，沒有發出 URL 請求。
- [77b03dcd lifecycle](../../.build/v3-s3-app-1/runs/77b03dcd-b7df-423d-b205-60f2f0b693a0/evidence/receipt.json)的 36 筆檢查及 [83b0fdf7 終止回條](../../.build/v3-s3-app-1/runs/83b0fdf7-f8be-4e8d-9ad7-1f0e690a997c/evidence/termination.json)限各自 binary；失敗前後的精確來源、外部 work 變更及壞 journal 原件均保留。[f8e1ae12 空白重開](../../.build/v3-s3-app-1/runs/f8e1ae12-c32c-406e-b129-2e86df46b26c/evidence/receipt.json)另補新使用者捨棄／關窗／本 App 重開事件／再新增保存，PID `82126`，source SHA `9973013dd2b642ec029abdc99b650cfc35c6dab5fa8a071401085860b976fee1`。
- 最後 UI 修正只有概覽在 nil snapshot 時顯示「尚未載入文件」，另有兩個 self-check 檔補有界驗證；dc→最終來源清單只有這三檔不同，沒有重跑 entries 或 S2 全量矩陣。最終 [b61dec12 bundle](../../.build/v3-s3-app-1/runs/b61dec12-2307-4abc-ac8d-85f7c2d41012/Xiliu.app)的 binary SHA 為 `577081db458e727f65df9c8ac0e03a8e61acf57725d8547a2d1c7883761ae3eb`。[保存／已載入概覽](../../.build/v3-s3-app-1/runs/b61dec12-2307-4abc-ac8d-85f7c2d41012/evidence/receipt.json) PID `82632`、[fresh](../../.build/v3-s3-app-1/runs/b9248a40-20c2-486d-8433-75bd8ff5ccee/evidence/receipt.json) PID `82734`、[缺 Python](../../.build/v3-s3-app-1/runs/3fbe1093-a896-4291-a835-7f7791bd374d/evidence/receipt.json) PID `82780`、[實際結束](../../.build/v3-s3-app-1/runs/df56c873-4319-4975-92cb-8592ae9ab975/evidence/termination.json) PID `82808` 皆對應此 binary。T0 核對 97 bytes 的 HTTP 文件、source SHA `4e0bddd791e47332091a0db1a2cb25d8bfee775c2acea1218f28df69dbf1df6f`、form SHA、documentID／indexID／名稱及不同 PID 一致，退出碼 0 與真正 applicationWillTerminate 分列核對。

視覺接受使用各版本的直接觀察：29f4f37b 的 11 頁 normal、dc2386fa 的 11 頁 small／捲動及最後文件頁 normal、最後 b61 系列的三張狀態／fresh 原圖；沒有把舊畫面稱為最終 binary 的重新渲染。129 個受保護檔與 35 份原始備份皆相符。兩次面板 responder unavailable、啟動、driver 等待／捲動及斷言修正前失敗全部保留；driver 對合法 JSON slash escaping 與 work 三方合併的預期修正有原始資料佐證，沒有降低產品判準。

### S4 原生 runtime 派工與 G04／G05 決定（2026-10-07）

已向同一 Desktop T1-A `01a0fb0d-f41b-7242-bf34-6298353c76db` 續派 **S4-NATIVE-RUNTIME-1**；先完成 S3 結果保存，再直接實作。原模型／推理設定與 child 0 保持，T0＋T1-A 預留兩個活躍名額。Package.swift、正式 App、打包與 runtime 整合有重疊，因此由同一 writer 負責；T0 做設計、覆核與根文件，不另開任務接管產品。

- **G05 核定新增內部路徑：** 新 package-only `XiliuNativeTransport` target、必要 `NativeRuntimeAgent` executable 及檢查 target；不新增 library product。新 codec、client/server、owner 與 scoped `NativeCoreProcess` 依[既有傳輸契約](../evidence/v3-s0-b/native-transport-contract.md)實作。既有 ManagedCore／ProductXPC／ProductRequest/Response／ProductRuntime／RuntimeAgent 公開契約、20/24 MiB／45s 舊 wire 及未知命令拒絕保持。工作目錄僅作用於 child，不使用 parent 全域 chdir。
- **G04 本包組合：** 自建 native bundle 只有新原生 runtime owner，不初始化 ProductRuntime 或舊 listener，不開同時啟動 legacy 的入口；legacy 源碼、資料及舊包保留。原生執行遇既有 runtime／代理衝突時拒絕本次新操作，不停止其他工具。以 bundle 內 `Contents/XPCServices` 的一般使用者私有 service 驗證真 XPC，無 LaunchAgent／SMAppService／helper／NE 安裝註冊。Apple 的[服務文件](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingXPCServices.html)說明其按需啟動及可能被終止；一次成功不能證明日常持久性。此組合是 S4 受控實作路徑，S6 正式部署、故障回復與 legacy 切換仍須驗證。
- **完整原生資料鏈：** control 小 JSON 與 104-byte XND1 raw Data frame 分離；版本／身分／operation／session／revision／完整 length/digest、contiguous ACK、重送衝突、取消與 resource budget 依原契約。雙方在 resume 前核對包內有效簽署及 code requirement，server 驗同 effective UID 且拒絕 root。新通道必驗 >24 MiB 合法非秘密 snapshot；不沿用舊總長門檻或用 base64／摘要代替。
- **核心垂直流程：** 固定官方 v1.14.2 candidate 的原始 bytes 不覆寫；只在自建包副本簽署。immutable source/core/build/schema/adapter/work-directory/assets/overlay lease 用於同一次 check/start；不走 NativeProfile/compiler、不自動注入 API／DNS／selector。真實測試只用自建非秘密配置、loopback listener／upstream及相對資產；比較 GUI→XPC→core 與同版直接核心的 bytes、資產、入口／出口與錯誤。真私鑰、個人設定、外網代理、TUN 及系統接管不在此測試範圍。
- **狀態与生命週期：** check 成功、starting、alive、ready、effective、實際流量分開；revision/core/assets 變化失效舊 check。apply 序列化，停止前失敗保留舊 worker，停止後失敗回復固定舊組合；取消須 join/reap、晚到結果不可覆蓋新 revision、未知結果先 query/reconcile。關窗保留 runtime；明確停止／結束 App 完整 shutdown。接正式原生 App 的 check/apply/stop 与真實回讀，純編輯不啟 core。
- **範圍與驗收：** A 可寫新 NativeTransport／NativeRuntimeAgent、相應 Tests/scripts/native-runtime、native App glue、必要 package UI façade、Package 依賴及新的明確 runtime 打包模式；證據與隔離輸出在 `docs/evidence/v3-s4-native-runtime-1/`、`.build/v3-s4-native-runtime-1/`。文件／Validation 引擎、固定 catalog/policies、原候選核心、legacy/public API、歷史證據只讀。先交真 XPC＋core 的垂直結果及歸屬畫面，再補必要故障；codec/mock 不能結案，亦不重跑無變動的 S2。

本次派工尚非 S4 完成。動態控制、觀察／配置與版本工具、缺 build feature 的官方建置及必要平台 backend 仍在 S4 責任內；S5 擴充、S6 接管／安裝與 S7 的 72 小時情境／7 日使用均保留，完整 v3 goal 持續執行。

### S4 第一條原生 XPC／核心流程接受（2026-10-07）

[2fec0184 原始執行結果](../../.build/v3-s4-native-runtime-1/runs/2fec0184-895b-4442-8604-17ff2c12c474/result.json)與 [T0 獨立核查](../../.backups/v3-review-replan-20261006T132802/s4-first-vertical-2fec-t0-review.json)確認第一條正式 App → 私有 XPC → 固定核心的受控流程；本節只接受下述單一案例，S4-NATIVE-RUNTIME-1 仍在實作與故障驗證。

- App PID `84504`／視窗 `85528`，binary SHA `72fc1189640d4df4e014eb2a4d6ba6011bc5c3651daef2354ce96f530a425115`；私有 service PID `84559`，實際 worker PID `84565`、instance `44AD93DB-0195-43AA-B42D-A9C549A19998`。T0 逐檔核對 103 個 bundle files 與 package receipt，簽署嚴格驗證通過；App／service／core 的 CDHash 與雙向 XPC requirement 相符。這是 ad-hoc 自建測試包的身分證據，非正式安裝／日常持久性驗收。
- 原 JSONC、實際 work 與完整保存 revision、server sealed snapshot、check／start stdin 皆為 **646 bytes**、SHA `80c3caf89d9b7263914625b24d97561994dfffad77f3b8c48ec8fcd4d2d42495`；一段 raw frame 共 750 bytes，沒有 base64 配置 payload。相對 `rules.json` 的 52 bytes／SHA、工作目錄 device／inode 與固定核心副本均逐項核對。[完整 runtime 回條](../../.build/v3-s4-native-runtime-1/runs/2fec0184-895b-4442-8604-17ff2c12c474/evidence/runtime-receipts.json)保留 source／revision／operation／session 身分。
- 這個配置停用日誌、未啟用 API，使用單一 mixed TCP loopback listener、direct 出站及自建相對 rule-set。同一核心副本、配置、cwd／資產及明列的 child 環境做[直接 check](../../.build/v3-s4-native-runtime-1/runs/2fec0184-895b-4442-8604-17ff2c12c474/direct-check.json)與[直接執行](../../.build/v3-s4-native-runtime-1/runs/2fec0184-895b-4442-8604-17ff2c12c474/direct-run.json)對照；兩路均收到自建 upstream 的精確回應。這只證明本例資料及通訊一致，沒有證明所有規則、DNS、協定或平台語意。
- [原生控制與視窗回條](../../.build/v3-s4-native-runtime-1/runs/2fec0184-895b-4442-8604-17ff2c12c474/evidence/receipt.json)記錄實際 check／apply／stop NSButton 及 Command-W。關窗後同一 worker 仍存活並完成[第二次通訊](../../.build/v3-s4-native-runtime-1/runs/2fec0184-895b-4442-8604-17ff2c12c474/evidence/traffic.json)；stop 記錄 exit 0／reaped，隨後有 shutdown 及 applicationWillTerminate／App exit 0。T0 另以唯讀 ps 確認該自建 bundle 無殘留程序。代理／DNS 前後摘要相同，路由摘要不同；不宣稱整體系統網路未變。
- T0 已直接檢視並核對五張原尺寸畫面的 SHA、PID／視窗歸屬及控制項。**狀態呈現未通過：** check 通過後頁首仍寫「核心未驗證」，已套用／重開畫面仍寫「尚未套用」。已交同一 writer 修正，目前草稿的 check 與當前 worker 狀態須綁各自 revision；不得把保存 metadata 的 recordedUnverified 偽改為執行通過。既有 renderer／NSControls 證據不代替 physical Desktop 操作。

後續沿用同一工作包完成 >24 MiB 原生資料、>64 KiB 資產／listener metadata、身分負例、分階段取消、失敗回復、過期 revision、失聯 reconcile 及退出競態。初版靜態審查已指出超限指紋、日誌依賴與取消／提交／shutdown 缺口，必要修正及實際故障證據尚待核查；第一條成功不抵銷它們。完整 R04／R06／R09／R10／R12、S4 後續控制工具／backend 與 S5–S7 均保持未完成。

### S4 大型配置與狀態修正核查（2026-10-07）

[9a2adfc0 原始執行](../../.build/v3-s4-native-runtime-1/runs/9a2adfc0-a61e-4e99-9f07-0e12fe36f997/result.json)及 [T0 逐項核查](../../.backups/v3-review-replan-20261006T132802/s4-large-9a2a-t0-review.json)接受本例 **26,215,051 bytes** 原始 JSONC 的完整資料鏈。source、實際 work／保存 revision、sealed snapshot、check／start stdin 均為 SHA `ae59d384f6df7c4157a4103a4e05ac2ee24753e0396c758c977f76608900625c`；26 段 raw frame 共 26,217,755 bytes，僅增加每段 104-byte header。這證明新通道未沿用舊 24 MiB 總長門檻，不代表無資源限制。

T0 核對 103 個 bundle 原檔及簽署、App PID `85435`／視窗 `85530`、service `85508`、worker `85525` 的身分。App binary 為 `85912d491a2ec9e7b737e6e6f5d337448ac86edf23e02850e0c9eb1ddc622fb6`。固定核心、cwd device／inode、相對 rule-set 及 child 環境與直接核心對照相符；實際 loopback 回應、關窗後同一 worker／instance、stop reaped／exit 0、正常 applicationWillTerminate 皆有原始回條，另以唯讀 ps 確認本測試包無殘留程序。代理／DNS 原觀測相同、路由不同，沿用既有限制。

T0 直接檢視新版 check、effective、重開及 stopped 四張原圖；前次 2fec 的狀態不一致已於此版本修正：check 與執行狀態分開，已提交同一快照正確顯示，重開後過期 check 禁止套用但保留執行中 worker，停止後要求重新 check。這只接受新版受控狀態畫面，physical Desktop 仍未驗證。[首輪大型配置失敗](../../.build/v3-s4-native-runtime-1/runs/f7be2d8d-d099-453b-9b5b-7a059feccc48/evidence/failure.json)完整保留；listener 尚未就緒的時序問題改為有期限重查同一程序的預期 listener，沒有放寬 readiness 判準。

S4-NATIVE-RUNTIME-1 尚未結案。大型 metadata、身分負例、取消／回復／過期／重連與退出競態沿原派工繼續；本輪另確認 metadata 取消身分、失效 lease 回收、未 seal transfer idle expiry 及實際 cwd FD pin 的必要修正，已交同一 writer。完整 R 系列、S4 控制工具／backend 及 S5–S7 仍按原範圍驗收。

### S4 原生 runtime 第一包受控接受（2026-10-07）

S4-NATIVE-RUNTIME-1 的正式原生 App → 經身分驗證的私有 XPC → 固定官方核心流程，接受本節限定的執行與故障證據。前兩節大型配置與狀態修正沿各自 binary 承接；不稱最後 binary 重跑全部案例。T0 的[逐檔核對](../../.backups/v3-review-replan-20261006T132802/s4-faults-lifecycle-identities-t0-crosscheck.json)、[行為與身分核查](../../.backups/v3-review-replan-20261006T132802/s4-faults-lifecycle-identities-t0-semantics.json)及[最後修正核查](../../.backups/v3-review-replan-20261006T132802/s4-runtime-final-t0-review.json)保留完整 run／binary／原始回條映射。

| 本包條件 | 受控結果與證據 |
|---|---|
| 大型 metadata | 95835505：601 個實際相對 rule-set、85,826-byte 配置、91,695-byte canonical descriptor；完整 source/work/revision/core stdin、cwd inode、各資產 bytes 及直接核心通訊相符。T0 [核查](../../.backups/v3-review-replan-20261006T132802/s4-metadata-9583-t0-review.json)接受此組目錄布局；成功路徑未逐段保存 metadata ACK，另以下取消例確認實際大 metadata 接收。 |
| metadata 正式取消 | a0b2b820：實際接收 91,695 bytes／91,799 raw frame bytes 後按 Cancel，ownedBytes 由 91,887 回到 0；原 operation 回讀 cancelledComplete、沒有 core child，真實草稿與保存版本未改。兩張原圖已直接檢視。 |
| 傳輸及套用故障 | d331a87e 的 15 類實際 XPC/core 情境，及 compact receipt 修正後 dc11face 的相關重驗：重複／錯序／operation 改內容、未知及已提交取消、資源拒絕、未 seal idle expiry、資產失敗釋放、真 check 拒絕與取消、sealed 取消、停止前取消、停止後回復、late revision、失聯後只 query、歷史 A 與目前 B 分離、回條淘汰不重新 start。 |
| 正式入口與回收 | 5cfd113c 三次 check／apply 循環，每次提交只保留一份 effective lease；bc2276f9 重新建立 authenticated client 並回讀原 operation，commit 前後同一 worker／instance，未知時 Apply 停用。 |
| 結束 App | 367ae662 的運行中 Command-Q、5e715b93 的套用中 Command-Q，均有取消／必要回復、shutdown、reaped、實際 applicationWillTerminate／exit 0。1dceb3b0／050cbe87 驗 owner terminate 方法關閉 admission 並 join；050 的相同 shutdown 重試逐欄相同，原 apply 可回讀固定指紋／revision 摘要。 |
| 兩端身分及版本拒絕 | 33e5756d 錯 wire version；627bc274／714ffffb 以自建、有效簽署但不同 CDHash 的 WrongPeer 分別驗 client/server requirement 拒絕，未完成 authenticated hello。拒絕畫面文字由 fixture 插入，不能當一般產品診斷證據。 |
| 原生啟動失敗診斷 | c9843e55：原生 FATAL 明列實際自建 port 的 address already in use；失敗核心 exit 1／reaped、580-byte stdin SHA 對應保存失敗草稿，恢復核心的 646-byte stdin SHA 對應前一快照，loopback 精確回應成功。T0 直接檢視原圖，ANSI 只在呈現時移除，原始回條保留。 |

最後 c9843e55 App PID `90384`／視窗 `85552`，binary SHA `6b621842e4dc03eac1b380ace52ac38d908297a7a8a6b954ed675e22425d9fcd`；dc11face 與最後 binary 僅核心快速退出診斷、App 訊息呈現及對應 driver 三檔不同。T0 核對最後兩個 bundle 各 103 檔實際內容及嚴格簽署；早期四個 bundle 103／103／104／104 檔亦相符。最後 447 個原基線檔只有七個核准入口／包裝檔改動，34 份原備份相符；原 Vendor 核心 SHA `d652879eed7e38b866fa980bc2e119dcdb13968fe5e6583670293a258686d0e7` 未變。新通道歷史回條保留有界摘要，192 筆／2 MiB 回條預算與 4096 個 mutation 身分限制公開；回條淘汰不把舊 ID 當新請求，滿額仍可 cleanup。

失敗保留：a7f45aea／e12d5ec6 的 601 同目錄 rule-set 直接核心出現 too many open files；改成獨立子目錄的成功不能證明原布局已修好。4096 FD soft limit 只套自建 service／直接對照子程序，不更改 OS 全域。3abf19ac 的 runner ps 受 sandbox 拒絕、4c08428f 的取消歷史 ownedBytes 判準失敗、c9ad635d 的 Swift 字串跳脫編譯失敗，以及早期 listener／狀態／診斷問題都保留，修正後對應證據另列。

T0 另以唯讀 ps 核對[早期四包](../../.backups/v3-review-replan-20261006T132802/s4-faults-lifecycle-identities-noresidual.json)及[最後兩包](../../.backups/v3-review-replan-20261006T132802/s4-runtime-final-noresidual.json)無殘留程序。原 proxy／DNS 觀測 bytes 相同，route 摘要不同，不宣稱整體網路未變。NSControls／可歸屬 NSWindow bitmap 不代替 physical Desktop；owner terminate 的 fixture RPC 不代替 OS SIGTERM delivery。正式安裝、持久服務、helper、平台／TUN 及系統接管未驗證。

本包完成不等於完整 S4：O01 詳細核心管理、O03 配置工具、O04/O05 原生動態控制與觀察、O06 升降版、O07 其餘資產流程、缺 build feature 與 platform/backend 仍依主方案續作；R04／R05／R06／R09／R10／R12／R13 及 S5–S7 均保持完整原範圍。


## 2026-10-07 工具頁受控成果與專門控制續接

[T0 覆核](../../.backups/v3-review-replan-20261006T132802/s4-tools-functional-t0-review.json)接受 TOOLS-1 的各版受控切片。`d526...` 有 18 入口／30 案例、45 份完整確定性輸出與直接原生結果相同，32 來源的入場 JSON／結果 metadata 均超過 64 KiB 並完成分頁；`84c7...` 有實際 GUI 取消、關窗、66 次連續操作、原 close／release ACK 回讀與 Quit 回收。這些證據保持各自來源及 bundle 歸屬，不宣稱最終版重跑全部案例。

最終 `b17f...`／App PID 10360 的五項針對性案例補上未送出訊息、match 旗標拒絕、未選材料阻擋，以及非金鑰材料重定位／合併／採用保存重開；材料重複走訪造成的越界退出已修正，失敗證據保留。T0 核對最終 69 source pins、21 份凍結副本、103 bundle 檔及 deep strict 簽署，另逐 bytes 核對新增三份輸出、四份保存文件及六圖身分／SHA，實際檢視兩張新圖。07:44:10 +08:00 唯讀程序觀察沒有自建 TOOLS 程序殘留；原始 proxy／DNS 觀測 bytes 相同。範圍及原始結果見[交付文件](../evidence/v3-s4-native-tools-1/result.md)。

系統來源／材料選擇器與真正另存後重開仍缺直接完成證據，完整 O03 不接受；五項 keypair 只有非金鑰 mock，未操作真私鑰。相同 Desktop T1 `01a0fb0d-f41b-7242-bf34-6298353c76db` 已依既有持續派工授權續接 CONTROL-2：先將真出站清單及網路診斷接上 Native App，再完成固定 proto 的 Tailscale、USB/IP、OpenConnect、OpenVPN、通知共 17 個專門方法。真帳號、硬體及材料依賴的正向 runtime 另列未驗證；不以 mock 或 unavailable 回應宣稱服務可用。其餘 S4 與 S5–S7 順序、範圍及驗收不變。


### CONTROL-2 首條診斷與收回流程（2026-10-07）

[T0 獨立覆核](../../.backups/v3-review-replan-20261006T132802/s4-control2-first-vertical-t0-review.json)接受 `f8b201fd`／App PID 14016 的真出站清單與 Network Quality 受控流程。75 份來源凍結副本與前後 pins、103 bundle 檔及嚴格簽署相符；14 份完整原生進度共 183 bytes，最終上下行數值與畫面、native ACK 一致。實際取消、Command-W、同一核心重開與 Command-Q 有回條；自建 HTTP 連線分別在取消後 200.781 ms、關窗後 214.317 ms 結束，與 App 串流收回的 ACK 分列。proxy／DNS 原始觀測相同；08:13:46 +08:00 的唯讀程序觀察確認所有本包自建 run 無殘留。

此版取消後仍把保留進度標作「測量中」，已派修正，尚未接受狀態文字；STUN literal-IP 的核心 `write udp4 ... invalid argument` 失敗保持。其餘專門方法正在接入，不能把本條成功稱為 17 方法、完整 S4 或 v3 通過。圖像證據是當版 App 內真 NSControls 與可歸屬 NSWindow，未取代 physical Desktop／真人操作。


### CONTROL-2 專門控制受控成果與 API 位址續接（2026-10-07）

CONTROL-2 的 17 個 RPC 入口、已實作產品表單及受控切片已接受；完整必要驗收未通過。方法逐項對帳、各版來源與未完成項見[交付記錄](../evidence/v3-s4-native-control-2/result.md)及[T0 獨立核查](../../.backups/v3-review-replan-20261006T132802/s4-control2-domains-final-t0-review.json)。早期證據保持各自 binary 歸屬，未重跑 CONTROL-1、TOOLS-1 或 S2 全量矩陣。

| 成果 | 證據與接受範圍 | 必要未達項 |
|---|---|---|
| 真核心診斷 | 沿用 `f8b201fd` 的 Quality 完整進度／最終結果及回收；`db2013a8` 的 STUN 自建 domain 回應與 UDP peer／XOR／transaction 相符，取消文字已正確保留中斷前進度 | STUN literal-IP 在 App 與同一核心 direct RPC 均 EINVAL；App join 後 754.506 ms 仍重送。兩項維持未通過；domain 樣本沒有 OTHER_ADDRESS，不證明完整 NAT 分類 |
| Tailscale／VPN／通知 | `04e5c68d` 的 12 項非金鑰協定樣本、完整欄位與原生控制項、原 challenge 提交／取消、ACK 與狀態回讀、過期 challenge 拒絕及原 UUID 查詢 | 真帳號／VPN／憑證另存、真原生通知事件與 Notification Center 未驗證；樣本不抵銷 |
| WebKit 驗證 | 三個合法 completion mode 與八個針對案例涵蓋 SAML POST 兩種 OR header、early cookie、刪除 cookie、popup 關閉、HTTP 403、generation 失效及混合模式拒絕 | 最初白圖與樣本中文編碼錯誤保留；最後 `098153fe` 的 callback／data-SAML 已載入可讀原圖只補對應呈現證據 |
| USB/IP | `db2013a8` 固定真核心 dynamic provider／server 與自建虛擬 USB/IP：attach／ready／原 seq／18-byte descriptor／detach；T0 直接解析 wire | 實體 macOS adapter、URB execute／abort／drain／release、持續傳輸的有界 pending／去重回收及大資料私有分片未實作，仍為必要平台整合工作 |
| 操作結果與退出 | 最後版原 UUID 查詢保留已入場後不確定的回應，不重送；頁首不再持續誤寫等待 ACK，取消僅稱 App 串流收回；實際 Quit／willTerminate／自有 worker 回收 | 原生後端立即停止、physical Desktop 與正式本機服務生命週期仍依各自證據驗收 |

最終 `098153fe-2560-48a5-988e-a65f5b617572`／App PID `19085`，binary SHA `bf23c05ebed25b45bc975bfaacbca5e20ce2c4b2419a7a10d2b188d366980ede`。T0 核對 86 個凍結來源、103 bundle 檔與嚴格簽署、13 份原始事件共 818 bytes，直接檢視四張最後畫面並核對其 host PID／window／原 bytes。12 筆自建 HTTP 請求均結束，proxy／DNS 前後原 bytes 一致；09:09:31 +08 的唯讀 ps 顯示 CONTROL-2 自建 run 無殘留。`db2013a8` 因 VPN 控制項超出畫面而整次失敗，且缺少網路後值；其正向切片不被寫成整次成功。85 個受保護檔、199 個歷史凍結檔、11 份修改前備份及 120 個交付檔均獨立核對。此非 Git 專案未初始化 Git，無 commit。

STUN 原始碼調查形成後續核心候選修正的具體方向：固定版的自訂 dialer 路徑傳入 Socksaddr，literal-IP 可能保留的 Go UDPConn 只接受 UDPAddr；單次 roundTrip 的讀取／重送也未检查 context。這與兩項已觀測失敗吻合，但仍是原因推論，沒有修正版執行證據。固定原件保留，不能以改成合成 domain 或調低取消判準結案。[固定 STUN 實作](https://raw.githubusercontent.com/SagerNet/sing-box/af6e64c3b69e6132ebaee0e1a3d24e93903f6709/common/stun/stun.go)、[相同 Go 1.26.8 的 UDPConn](https://raw.githubusercontent.com/golang/go/go1.26.8/src/net/udpsock.go)。

已依持續派工授權向同一 Desktop T1-A 續派 **S4-NATIVE-ENDPOINTS-1**，保持原模型／推理、child 0 及單一產品 writer。完成 CONTROL-2 凍結後，補齊原生 API 動態埠、IPv4／IPv6、合法監聽位址、HTTP(S)／WS(S) 與 TLS 產品路徑；新增私有 listener 觀察可用，既有公開 exact-loopback／程序身分契約不放寬。連線須綁定當前 snapshot／worker／listener，模糊的多服務對應不猜測；測試維持自建 loopback／非金鑰範圍，TLS／其他位址實機證據另列。O01/O06/O07、STUN 修正候選、USB/platform、選檔與另存正向操作、S5–S7 及全部 R01–R13 仍按主方案完成，未縮減分母。


### 原生 API 端點受控成果與資料管理續接（2026-10-07）

ENDPOINTS-1 接受已完成的受控產品流程，實際 TLS／非 loopback 平台及完整 S4／v3 仍未通過。現有 exact-loopback 公開契約保持；新的私有 listener 觀察以當前 worker execution 身分、實際 socket 位址／port／FD／generation 與已接受的 TCP tuple 核對後，才送出 Bearer；TLS 用戶身分在 challenge 當下先核對 owner，之後才解析所選 Keychain 參照。多來源無法唯一對應時，保留不確定性、要求當次選擇及不含 Bearer 的探測；TLS 探測仍可能使用由人選定的身分，不能概括為匿名。

| 受控成果 | 直接證據與限制 |
|---|---|
| 省略 listen／listen_port | `df2a1e1e`／App PID 21595：固定核心實際採用 `127.0.0.1:65467`；HTTP GetVersion／service 與原生 WS 出站回讀一致，App 連線 sidecar 不修改原 JSONC。[首條獨立核查](../../.backups/v3-review-replan-20261006T132802/s4-endpoints-first-vertical-file-audit.json) |
| TCP／UDP 共埠與 IPv6 | `d96297d1`／App PID 23090：同址 62682 的 UDP-only inbound 有既有 exact UDP readiness，TCP API 未被錯排除；`[::1]:62999` 的 HTTP／WS 均回讀同一 worker。四份實際配置、work、保存 revision、check/start stdin 及 metadata digest 相符。 |
| 多 API／其他 TCP listener | 兩個 API 加一個 mixed 動態 listener 共三個候選。未確認回傳 listenerMappingRequired；第一個非 API listener 回傳 apiRejected，下一個經明確選擇取得真版本／service／出站，畫面仍標來源對應未知。三組直接 HTTP 出站 bytes 與 App 原生 WS 的 24-byte payload 一致。 |
| 過期與外部程序拒絕 | 舊 worker/channel 為 staleBinding；舊 port／socket identity 及偽造 foreign listener ID 為 listenerChoiceRequired。自建 foreign listener 沒有 accepted connection；不收集 payload。換選擇／重新載入清除當次確認，不復用舊 worker 的 listener。 |
| TLS 設定與呈現 | 公開 CA DER、錯名稱／錯憑證拒絕、nil 身分與 challenge 前後授權順序通過非金鑰樣本。d962 原 TLS 圖黑底文字不可讀，維持失敗；`3198403b`／App PID 23592 只補窄呈現流程，T0 實際檢視新圖，標題／未握手限制／CA=1／nil identity／保存狀態均可讀。真 TLS／mTLS 握手未驗證。 |
| 退出與環境 | 兩次新 run 都有原始 applicationWillTerminate、runtime stopped、channel closed、退出 0 及 owner 回收；T0 09:58:29／10:01:32 +08 的 scoped ps 均無相應自建程序。proxy 452 bytes／DNS 1942 bytes 的前後原 bytes 一致；不擴大成全部網路狀態未變。 |

[T0 原始檔／回應／畫面核對](../../.backups/v3-review-replan-20261006T132802/s4-endpoints-branches-t0-review.json)逐項驗證 d962／3198 各 96 個凍結來源、103 個包內原檔及 deep/strict 簽署，原始 proto 分別 52 份／325 bytes、12 份／61 bytes。d962 到最後版僅 sample 呈現／窄 driver 與匿名用語修正，未重跑全部端點或 CONTROL 矩陣；各 run 保持自己的 App／service／core 身分。[最後來源](../evidence/v3-s4-native-endpoints-1/source-freeze.json)、[執行對照](../evidence/v3-s4-native-endpoints-1/run-provenance.json)及 556 份保存 run 副本已與原檔核對。[範圍核查](../../.backups/v3-review-replan-20261006T132802/s4-endpoints-final-protected-readback.json)確認 12 份原產品備份、234 個其餘檔與 320 個先前凍結檔相符；README／acceptance 另有可追溯的 T0 更新。此非 Git 專案未初始化 Git。

保留未達：`127.0.0.2` 因 OS bind 不可用而未測，沒有建立 alias；wildcard／LAN／link-local runtime、真 TLS／HTTPS／WSS／mTLS、重複 tag 的核心正向行為、系統選擇器及 physical Desktop 均未驗證。停用日誌、只有動態 API 的配置雖已取得當前 API 回應，一般 runtime readiness 仍為 runningReadinessUnknown；修正 driver 的適用斷言不把這項未知改成通過。e4bf9054 原失敗、編譯失敗及 d962 黑底圖均保留。

同一 Desktop T1-A 已完成 **S4-NATIVE-DATA-1**，T0 接受 D01–D06 與 D08 的受控成果；D07 還原副本的核心 check/start 已由後續 ASSETS-1 A03 補上實際證據，原 DATA 封包的未驗證記錄保留。[逐項交付](../evidence/v3-s4-native-data-1/delivery.md)及[最終獨立核查](../../.backups/v3-review-replan-20261006T132802/s4-data-final-t0-review.json)保留每次實際來源、App、agent、核心與 GUI 證據的對應，不把多個 run 合併成最終 binary 已重跑全矩陣的宣稱。原模型／推理、child 0、同一產品 writer；既有 inode／歷史完整性、表單分支及 callerVerifiedNonSecret 契約保持。

| DATA 已接受結果 | 直接證據與限制 |
|---|---|
| 歷史選擇／還原／最近十份 | `45c90b56`／App 26555：兩版保存、還原為第三版及正常重開；T0 核對三份完整鏈、六份資產、表單綁定及 current/work inode。`7731b5a3`／App 28867：14 份成功版本，預設顯示 14…5，保留全部祖先及 31 份資產快照；選擇變更清除舊預覽，未保存編輯阻擋還原。[D01](../../.backups/v3-review-replan-20261006T132802/s4-data-first-vertical-t0-review.json)、[D02/D03](../../.backups/v3-review-replan-20261006T132802/s4-data-branches-t0-review.json) |
| 工作目錄／來源與公開資產 | 相對路徑原文、原始來源基準、公開 CA 陣列及跨基準明確同意均有實際 metadata/blob 證據；材料在預覽後改變會拒絕。私鑰／cache／remote URL 沒有被當成公開檔案讀取，HTTP 等 request path 也不被誤判為資產。本項尚不代表 runtime 全資產整合。 |
| 來源候選與採用 | `effda324`：原固定核心 format 受控中斷且回收，正常 merge 的 174-byte 輸出與保存／重開一致，兩份原件 bytes／順序／基準保留。取消、metadata 過期與共用敏感確認／遮罩通過；`0226554c`／App 32087 補證可見的差異、來源及取消／採用控制項。[原件核查](../../.backups/v3-review-replan-20261006T132802/s4-data-effda-local-readback.json)、[原圖核查](../../.backups/v3-review-replan-20261006T132802/s4-data-final-visual-readback.json)。原錯誤 merge stdin pause 及首張不可見圖片保留，沒有放寬既有工具政策或宣稱真 merge CLI 中斷。 |
| 加密備份／新副本與新程序重開 | `9f208b2b`／App 31811→31975：同一 bundle 的第二個新程序正常重開 12 版歷史。T0 另以 Node crypto 驗證 AES-GCM/PBKDF2 認證，逐 bytes 對照加密內容、原件／新副本的全鏈、24 份 blob、表單重綁、公開 API 偏好及不同本機 inode。還原後的新 API 偏好可正常讀回，原文件及舊偏好保留。[獨立解密與資料核查](../../.backups/v3-review-replan-20261006T132802/s4-data-9f208-local-readback.json) |
| 失敗保護與發布後恢復 | 錯密碼、tamper、目的地已存在、第 5 版前故障保留原文件與清單；密碼在成功／失敗後均清除。新副本發布後故障會明示已建立的目的地，當輪 GUI 可完成後續重開／登記；未宣稱 crash/restart 恢復。 |

T0 已逐檔核對 DATA 的 3882 個封包成員、139 份目前／凍結來源、3584 個保留的外部 runtime 原檔、12 份 before copies 及 1105 份未變舊證據。209 個 protected 比對中，204 未變，3 份私有 App 檔為明確派工的重疊修改，2 份為先前 T0 文件更新；本次文件收尾另存於 [可核對備份](../../.backups/v3-review-replan-20261006T132802/s4-data-final-doc-update/verification.json)。18 次嘗試保留 11 次原失敗、2 次 build-only 及 5 次通過，沒有覆蓋原失敗。[退出原始記錄](../evidence/v3-s4-native-data-1/final-runtime-scope.json)與 T0 的 scoped ps 均無對應自建程序殘留；proxy 452B／DNS 1942B 前後原 bytes 一致。實體 Desktop、原生 chooser、真 TLS／Keychain／helper／系統接管仍未驗證。

後續 **S4-NATIVE-ASSETS-1** 已接入完整來源資源分類與正常 runtime 的明確授權基準；T0 接受 A01–A05 的自建非金鑰範圍。[逐項交付](../evidence/v3-s4-native-assets-1/delivery.md)、[首條流程核查](../../.backups/v3-review-replan-20261006T132802/s4-assets-a01-t0-readback.json)、[分支與副本核查](../../.backups/v3-review-replan-20261006T132802/s4-assets-a02-a04-t0-readback.json)及[最終範圍核查](../../.backups/v3-review-replan-20261006T132802/s4-assets-final-t0-review.json)保留原始證據。

| ASSETS 已接受結果 | 直接證據與限制 |
|---|---|
| A01 正常公開素材執行 | `7b390535`／App 34183：630B 原生配置、相對 rule-set 60B、公開 CA 1939B，正常保存／重開／check/start 的來源、revision、工作目錄與素材一致；實際 API 1.14.2 及自建 loopback 流量。原 native lexeme 保留，不補入省略的 API。 |
| A02 路徑／素材變更 | `c68418c0`／App 35457：絕對／dot／上層相對路徑、跨基準同意與拒絕、同檔 Listable 多引用及公開目錄。check 後材料 bytes、目錄 inventory 或基準 inode 改變均拒絕套用；重新明確確認／保存／check 後可啟動。未保存的新工作目錄現在也會停用套用按鈕。 |
| A03／DATA D07 還原副本 | `9f4df9bd`／App 36022→36152：正常還原新副本、重開、check/start，再以全新 App 程序取得 API 與 owned traffic。清單 ID、native document ID、素材 root／member inode 分別更新；669B 配置及三份公開資源 bytes 一致。原 store 54 檔及素材 14 檔的 bytes／inode 完整保留，沒有重跑已接受的十二版本備份矩陣。 |
| A04 角色與有界輸出 | 固定來源政策區分公開檔案／目錄、URL、request path、輸出及受保護引用；normal owner 缺完整 resource vector 會在 core 建構前拒絕。私鑰引用 readAttempts=0，未建立 cache DB。log 從不存在到真 core 建立後綁定 operation／process／inode，後續替換拒絕。只證明 operation 後觀察，不能識別同時寫入的外部程序。 |
| A05 範圍與退出 | 1507 個封包成員、145 份目前／凍結來源、12 份 before、1331 份 runtime 保存副本及 4988 份未變舊證據均獨立核對。209 protected 中 207 未變、2 份為授權私有 Transport 修改。三個成功 run 各有 144 source／103 bundle；最後 A03 來源與交付相符，A02 差異僅兩份自檢 driver。七次嘗試保留 3 失敗／1 build-only／3 PASS；四個成功 App 程序、原圖與 code signature 分別可追溯。 |

[12:20:37 +08 的 T0 唯讀程序核查](../../.backups/v3-review-replan-20261006T132802/s4-assets-final-noresidual.json)沒有相應自建程序殘留；proxy 452B／DNS 1942B 前後原 bytes 一致。新輸出 observation 目前只存在 App／owner 記憶體：原授權為「不存在」而 core 建立 log 後，程序重開須重新明確確認該既存檔案。A03 公開素材重開不抵充輸出重開持久化；cache 真實生命週期、私鑰／Keychain／TLS、原生 chooser、physical Desktop、helper／TUN／系統接管仍未驗證。公開 API、DB schema、AGENTS 與主方案未變；非 Git 專案保留逐檔備份，未初始化 Git。

主方案 7.2.5 的獨立 v1.14.2 修正候選及受控比較已形成，詳見下節；App 預設核心保持原件。接續 O01/O06 目標／選用／運行身分與完整相容組合的明確選擇、切換及回滾，依[來源與組合查核](../../.backups/v3-review-replan-20261006T132802/s4-version-data-next-scope-review.json)的版本化契約實作。原生 M 全能力、平台整合、S5–S7 及全部 R01–R13 保持；限定候選準備與 ASSETS 成果不等於完整 S4 或 v3 完成。


### 原生修正候選、受控比較與版本管理續接（2026-10-07）

已保存獨立候選 [sing-box-1.14.2-local-candidate-1](../../Vendor/candidates/sing-box-1.14.2-local-candidate-1/receipt.json)，binary SHA `c027da3e8f431adeb7303dcba10caac5756205ac190868db255dc416d67f77f1`、84,413,570 bytes。候選與未修正對照使用 Go 1.26.7／CGO enabled／darwin arm64；原官方 binary 使用 Go 1.26.8，分別保留。T0 接受候選準備與下列受控成果；完整 C03／C04／C05、O01/O06、S4 及 v3 均未升格通過。[逐項交付](../evidence/v3-s4-native-core-candidate-1/delivery.md)保存原始失敗、判定與限制。

| 判準 | 已接受證據與必要界線 |
|---|---|
| C01 固定來源／建置 | commit→tree→blob 的 production 來源、1,077 core／300 sing、130 module bindings 及三份修補已保存；兩個完整建置輸出 bytes 相同。T0 核對 7,517 個 source/library/embed inputs，加兩份 binary 共 7,519 個實檔身分。初次來源補記仍是 after-build 觀察，不回填為當時 pre-build；未認證新主機冷建置、完整 module archive 或完整 SDK。[來源與建置核查](../../.backups/v3-review-replan-20261006T132802/s4-core-final-source-build-t0-review.json) |
| C02 原生 STUN | 最終候選 14 筆、40 個原始 datagram：literal/FQDN、六種 NAT 分類分支、binding/mapping/filtering 取消及指定 SOCKS relay。四次取消的 socket 1→0，嚴格 close marker 後封包為零，主核心／中繼持續存活並回讀版本。T0 重解原始 protobuf、STUN、transaction 與 mapped address。這是 loopback 分支證據；合成 OTHER-ADDRESS／mapped address 不代表真 WAN NAT。[獨立核查](../../.backups/v3-review-replan-20261006T132802/s4-core-final-native-stun-t0-review.json) |
| C03 UDP／process | 最終 c027 的一般正反 process／peer lock 26、同一核心連續 flow 32、inherited shared socket 2、wildcard 8、UDP lifecycle 12 通過。三版 lifecycle 共 36 筆皆通過；原版需修正的是另有實際失敗的 peer lock／error cleanup／歧義歸屬。原版 Go cleanup 3 FAIL、候選 6 PASS；63 個 OS-response 注入及 nonCGO 4 案另列。物理不同來源 IP、真 PID reuse／跨用戶／root／permission 實機仍未驗證。[回歸核查](../../.backups/v3-review-replan-20261006T132802/s4-core-final-regression-t0-review.json) |
| C04 能力與身分 | 三個實際核心的 444,895B schema 與受保護原件完全一致，保留全部 17 tags；63 個 option Go 與 adapter/include/schema 來源未變。這不證明完整 M runtime。候選 version 未印 Revision，以獨立 provenance＋patch 身分標示；copied catalog 的歷史官方／product 身分不能重標為新候選。[能力與實檔核查](../../.backups/v3-review-replan-20261006T132802/s4-core-final-capability-artifact-t0-review.json) |
| C05 現有證據／保護／退出 | T0 逐檔核對 1,645 個候選 members、3,354 個 evidence members、3,263 份 raw copies／原檔、29 份 final runners、273 protected 及 6,297 份舊 frozen evidence；161 次核心 launch 有同 PID exit0/reaped，14 個 holder 已回收，15 組保存的 raw proxy/DNS 前後一致。[最終範圍核查](../../.backups/v3-review-replan-20261006T132802/s4-core-candidate-final-t0-review.json) |

初版沿用舊 miss cooldown，曾使 24 筆普通連續查找有 20 筆成為 unknown；已保存失敗並改成最多 16 個活動／等待請求、一次一個 scan，queue＋scan 採 cooperative 100ms 預算。同步 libproc 呼叫不能強制中斷，未宣稱 hard deadline。core 日誌提供 path/user，實際 holder PID/FD/tuple/generation 由自有 fixture 另查，未假稱 API 回傳 PID。wildcard 原報告把「未找到 Python、卻找到另一 holder」誤列成功，原件保留，派生判定更正為官方及未修正版各 2 FAIL、候選 8 PASS；compile failure 也與真正 runtime failure 分列。

[13:39:03 +08 的 T0 新觀察](../../.backups/v3-review-replan-20261006T132802/s4-core-candidate-final-noresidual.json)確認本包路徑及 175 個已記錄 core／holder PID 無殘留。最早失敗 route run 缺即時 after-network、最早兩次建置缺完整 pre-build hashes、nonCGO 原 runner 為未另存的 inline Python，均保留未驗證；後來的觀察不補成過去證據。原核心、舊兩個 1.14.0 修正版及所有既有 product bytes 保留；未讀私鑰、變更 DB schema、安裝 helper 或改系統網路。此非 Git 專案沒有初始化 Git 或 commit。

在本候選準備包結案時，Native App 仍使用原官方核心，因此當時 CONTROL-2 的原 App STUN 失敗不因候選 CLI/API 通過而自動結案；後續當版 App 成果見下節。下一包 **S4-NATIVE-VERSIONS-1** 接上可見的目標／已選用／實際運行身分、候選來源與能力差異、明確選用後重新 check/apply，以及 App／agent／core／catalog／schema／policy／adapter／文件／資產的完整相容回復；helper 未安裝狀態明示，真實 helper／服務與系統接管依 S6 取證。優先以正常 App 流程取得第一條候選選用與原生 STUN 故障閉合，再完成回復和必要負例，不重跑不受影響的全矩陣。


### 版本組合受控驗收與 S5 接續（2026-10-07）

[VERSIONS-1 當版交付](../evidence/v3-s4-native-versions-1/delivery.md)已按事前 V01–V07 接受明列範圍：版本頁分開顯示目標、已選用及實際運行；明確選用候選後讓舊 check／API 綁定失效，新 check 與 apply 使用同一快照、有效配置及核心身分。App 可從固定官方 URL 下載並核對 archive／binary，先形成待選候選；下載取消、驗證後取消與視窗關閉前回收均有當版證據。支援目前兩個已覆核 1.14.2 組合，其他版本／平台／schema／adapter 仍須相容 profile。

完整受控流程 `56940cc0` 證明原官方核心 → 本地候選 → 原組合與資料回復，並透過實際版本頁按鈕由 NSWorkspace 新開保存的 App PID 51346，重新 check／apply／API／流量。保存的 109 個 App／agent／核心／資源檔案與原件一致；本例一份歷史版本、來源 blob、原始與重映射表單均與實際儲存內容對上。新的 App 數值 OS exit 不可取得；已取得實際核心 shutdown／reap 與稍後自有 PID 消失，沒有沿用父程序 exit 0 代替。helper 只記錄本地組合不含 helper，沒有驗證真服務替換。[T0 完整流程覆核](../../.backups/v3-review-replan-20261006T132802/s4-versions-final-t0-review.json)

`fixtureMode=false` 的[交付 App](../../.build/v3-s4-native-versions-1/bundles/product/Xiliu.app)另以 `e8d2c2d3` 首流程驗證選用、fresh check／apply、API 1.14.2 與兩次實際流量。兩輪共用最終 281 份來源，各自 App／agent pins 分開；完整負例／回復證據仍屬前一受控 all-flow，未冒充 production 全矩陣。[T0 交付包覆核](../../.backups/v3-review-replan-20261006T132802/s4-versions-product-t0-review.json)及[最終封存核查](../../.backups/v3-review-replan-20261006T132802/s4-versions-freeze-t0-acceptance.json)分別保存 18 項斷言與 6,874 個本包列舉成員的實檔核對；本地 ad-hoc 簽章不等於正式分發驗收。

候選組合的當版 App STUN literal 得到真 UDP 回應；取消前後同一核心的目標 UDP socket 從 1 變 0，關閉觀察點後沒有封包，同 worker 仍可通訊。這補上原 CONTROL-2 的對應 App 整合缺口；原官方核心的歷史失敗及 WAN NAT／完整平台限制保留。12 組必要負例、過期回復基準拒絕均有原回條；導覽 timeout 與 tar Pipe 重用導致的真 App crash 也完整保留。最後已知自有程序均不存在，兩輪 raw proxy／DNS bytes 前後一致。

下一步依[既有 S5 來源與整合準備](../../.backups/v3-review-replan-20261006T132802/s4-version-data-next-scope-review.json)，先接原生覆寫層的 GUI、逐路徑預覽、明確確認、有效配置與原件身分分離、保存／回復與 stale check，再接完整模組、訂閱、JSC／broker、網路條件、cron、Panel 及必要樣本。全部關閉時保持原始配置；不以原始 JSON patch 文字輸入取代完整原生表單。這是實作依賴順序，未縮減完整 S5、M、R01–R13 或日常版必要條件。


### S5 原生覆寫層受控成果與模組續接（2026-10-07）

[S5-NATIVE-OVERLAYS-1 的交付與證據](../evidence/v3-s5-native-overlays-1/README.md)已由 T0 接受 E01 與直接相依 E09 的指定範圍；不是完整 S5／R08 通過。沿用 NativeOverlayEngine、完整原生 catalog／結構化表單與 document／sidecar／assets／history／Versions；未另建 compiler、store 或自動化平台。普通 GUI 可建立本地／模組／運行擴充欄位層，編輯、排序、啟停及撤回四種原生 patch。此處 module／runtimeExtension 是欄位層，模組來源解析與腳本執行仍須後續接入。

| 已完成範圍 | 可覆核結果 |
|---|---|
| 原始文件與有效配置 | 來源保留 credentialsPossible，original sourceDigest／revision 與 effective coreDigest／layer vector 分開；owner 的 original-jsonc guard 保留，composed-jsonc-v1 有明確確認與來源 proof。check／apply 使用同一有效 bytes。全部層停用後，真核心使用精確原始 bytes。 |
| 普通 GUI 到實際核心 | 首流程 `012aac44` 保存表單、逐路徑預覽、明確確認、保存、真 check／apply／API／loopback 流量及停用回復。後續排序相同有效 bytes 仍使舊 check 失效；upsert／append 編輯定位真正 child，remove／撤回保留原件。 |
| 來源、歷史與組合回復 | `c7d3088b` 已完成部分有 11 個不同 worker、8 筆上游请求及保存／重開證據；12 版封存祖先的層定義在新文件保留，舊 confirmation 清除後建立 fresh confirmation。過期組合基準在 stop 前拒絕，完整加密基準回復成功。整輪後段逾時仍列 FAIL。 |
| 有效引用與輸出 | `c3424e9b`／`c9e6315f` 兩份公開引用與精確 log 目的地可連續確認；有效 snapshot ID 與原始引用分開。停用回復原始授權／bytes，重新啟用要求 fresh grant。核心輸出只讀 metadata，未讀取／雜湊 payload。 |
| 取消、關閉與退出 | 晚到 preview／value editor／本地 check preparation 被取消及等待完成。三次普通 Command-W／host reopen 保留原 worker；兩輪普通 Command-Q 在本地 preparation 入場時完成 applicationWillTerminate、核心回收、API 關閉及 parent exit。 |
| 最終當版與保護 | `c9e6315f` 為 fixtureMode=false 普通產品包，最後停用畫面與實際狀態一致。T0 核對 8,280 本包成員、285 final source、109 bundle files、126 before copies、159 protected 原檔與來源 diff；89 個已記錄自建 PID 現在均不存在，七輪 proxy／DNS 原 bytes 一致。四個先前 manifest 僅核對身分，未重讀其歷史成員。 |

[T0 首流程核查](../../.backups/v3-review-replan-20261006T132802/s5-overlays-first-t0-review.json)、[已完成 E09 分支核查](../../.backups/v3-review-replan-20261006T132802/s5-overlays-c7-partial-t0-review.json)、[剩餘分支與最後畫面核查](../../.backups/v3-review-replan-20261006T132802/s5-overlays-remainder-t0-review.json)及[最終封存核查](../../.backups/v3-review-replan-20261006T132802/s5-overlays-freeze-t0-acceptance.json)保留判讀與限制。Artifact manifest 為 `82770648038e4307e87518d2390e1e005d6c405ce2ecbe8d56547e10cb71d692`；兩個 configured output 僅列 metadata exclusion，不能把 8,280 成員讀回說成已讀取輸出內容。

四輪原失敗不改列 PASS：首輪 runtime 觀察更新、捲動測例、空白頁建立順序，以及 missing `/route/final` 負例假設。後者確實產生真 core check 並回傳 exit 0；修正後改用未知 outbound type，實際 exit 1／reaped，且先前 worker 與流量維持。未知欄位／數值 lexeme 保留並不證明未知欄位可由核心執行。早期首流程使用其當時 bundle；c7→final 唯一產品差異為一行中性狀態文字，其他三檔為 harness。沿用未受影響分支的 frozen 證據，最後普通產品只補驗資源、狀態文字與 Quit。

這些為自建 hosted NSWindow／普通 NSControls 與 loopback 證據。輸出確認截圖底端裁切，完整目的地另外由原生控制項事件、保存授權及核心 metadata 對應；敏感 scalar／upsert child 遮罩為實際產品 helper 的佔位測例，parent 遮罩另在畫面可見。未將其提升為 physical-human、正向系統 chooser、正式 Apple 簽署／安裝服務、helper／TUN／系統接管或日常版證據。

接續順序保持 E02 模組來源／參數／更新回復 → E03 完整原生訂閱 → E04–E08 JSC、broker、事件／網路條件、cron／Panel 與必要樣本。S5 全部必要項與主計劃 R01–R13 保持；不以本包的共同欄位層取代後續功能。


### S5-NATIVE-MODULES-1 模組來源與受控核心整合（2026-10-07）

同一 Desktop T1-A 已完成本包 E02 與直接相依 E09；T0 依[事前範圍](../evidence/v3-s5-native-modules-1/scope.md)、[逐項成果](../evidence/v3-s5-native-modules-1/completion.json)及[最終獨立核查](../../.backups/v3-review-replan-20261006T132802/s5-modules-freeze-t0-acceptance.json)接受下列受控成果。這是完整 S5 的一個工作包；腳本執行、訂閱、broker、事件與 Panel 尚須接續完成。

| 已接受的產品結果 | 直接證據與界線 |
|---|---|
| 本地／URL 來源與明確採用 | 普通模組頁讀取候選、原文快照、source／patch／影響預覽，採用後保持停用；明確啟用再走原生預覽／確認／保存／check／apply。本地 child 限選取來源目錄；遠端 parent 引用本機 child、跨目錄來源均先阻擋。來源取得明列 DIRECT、不保存 cookies、不跟隨轉址；指定策略連線留 E05。 |
| 參數與條件 | 大小寫敏感、一次代換、普通參數表、明確顯示／遮罩目前值；重新開啟與切換模組恢復遮罩。截斷條件、前綴 requirements、三值邏輯及有界匹配有直接檢查；未知 Surge CORE_VERSION 不會借用 sing-box 版本。MATCHES 未支援語法明確阻擋，未宣稱完整 Surge regex 等價。 |
| 原生 patch 與排序 | General APPEND／INSERT、已支援 Host／Rule 的 patch 與 Script 原文關係接入單一 native metadata／asset store；保留原 JSONC 註解、未知 lexeme、resolver 欄位及既有 DIRECT 出站設定。相同位置先阻擋，明確選用 App 原生順序後，627B 有效配置中 B DIRECT 先於 A REJECT，實際核心 input SHA 與預覽完全一致。DNS／Host／IP 的完整 Surge 語意差異仍由 E08 核實。 |
| 更新／共享來源／回復 | 共享 child 的所有 parent 以同群組候選切換並停用；歷史回復核對全部 target members 的 child 閉包，缺一致歷史即保留當前組。未支援 MITM／Proxy 等內容保持完整原件停用；另建明示排除副本，保留新身分與逐行排除來源。 |
| 輸入及非同步失敗保護 | 未採用參數、原文及候選在切換或重複顯示時保留；原文與參數可一起採用。HTTP 503、過期候選、晚到來源均不取代有效版本。實際 session 取消並等待 transfer 結束，owned HTTP server 另記錄連線關閉。 |
| 實際核心與資料回復 | 首成功 `684736aa` 的明確 REJECT 得到 HTTP 502／curl 22，目標 request 未抵達 owned upstream；停用回到精確原件。`c3cdbd36` 接通來源／參數歷史、加密備份及完整 Versions 回復，過期 basis 在停止舊 worker 前拒絕。最終 `8ea0820e` 又驗證排序 SHA 及全停用後實際 worker 使用原始 467B。 |
| Close／Quit 與一般封裝 | `e4f67936` 下載中 Command-W 先 join transfer，保留同一活躍 worker 與流量；host 重開恢復保存狀態。Command-Q 回收 worker 69112／API／下載並釋放編輯器。一般 `fixtureMode:false` 封裝 `eb4f4ec4` 的普通模組頁與 actual Quit 通過；不代表正式服務安裝或系統接管。 |
| 最終檔案與保護範圍 | 11,520 成員的精確 inventory 核對，T0 新讀回 10,856 個，另沿用已接受的首流程 664 個；294 最終來源、109 一般 bundle、129 before、9 既有修改及 10 新檔相符。161 受保護檔案於封存時未變，五個舊 manifest 僅核身分。T0 對 52 個已知自建 PID 的 scoped ps 無殘留；六輪 raw proxy／DNS 一致。本節與驗收文件由 T0 在封存後另行保存。 |

[來源／bundle 覆蓋對照](../evidence/v3-s5-native-modules-1/coverage-readback.json)區分早期首流程、主要分支與最終 focused／quit／product：最後三輪對應完全相同的 294 份來源，沒有把早期整套結果改標成最終一般 binary 已重跑。首輪 curl 錯誤判定保留 FAIL；[四張同名中間 preview 圖片](../evidence/v3-s5-native-modules-1/branches-1-capture-retention.json)被覆寫，保持未驗證，不用於像素驗收。T0 直接檢視保留的參數、來源、核心、共享回復及一般頁面圖片，並核對其 host PID／window。

非 Git 專案已保存 before／diff；既有公開 API、XiliuCore、helper、DB schema 與實際私鑰未操作。下一包 E03 使用完整原生節點／endpoint 來源、候選、所有權、順序及合法引用，不經有限 NativeNode 白名單。E04 隔離 JSC、E05 authenticated broker、E06 網路條件與事件、E07 cron／timezone／DST／Mac Panels、E08 po0fw 原件／衍生品及相容缺口均保持必要範圍。physical human、NSOpenPanel 正向、真 Surge 等價性、完整 M／S6／S7／R01–R13 與日常版仍待原定驗收。


### S5-NATIVE-SUBSCRIPTIONS-1 原生訂閱受控驗收與腳本接續（2026-10-07）

T0 依[事前範圍](../evidence/v3-s5-native-subscriptions-1/scope.json)、[來源與版本覆蓋](../evidence/v3-s5-native-subscriptions-1/coverage-readback.json)及[最終獨立核查](../../.backups/v3-review-replan-20261006T132802/s5-subscriptions-freeze-t0-acceptance.json)，接受 E03 與直接相依 E09 的指定受控成果。完整 S5／R08 及 v3 尚未完成。

| 範圍 | 實際完成與證據界線 |
|---|---|
| 完整來源與原生身分 | 普通 GUI 明示辨識 JSON／JSONC 原生物件或 outbounds／endpoints 陣列，只抽取指定集合；完整原件、未抽取章節、未知欄位與原始 number lexeme 仍歸檔。不經有限 NativeNode 模型。未辨識、碰撞及非法引用阻擋；已辨識空更新與隱含索引 tag 固定須另行明示。來源／項目 UUID、順序、原生 code-point 身分及本地節點保留。 |
| 候選、衝突與實際 check | fetch／預覽／合併驗證／固定核心 check／採用／啟用／保存／apply 分開。`55136ec1` 證實跨來源索引漂移與 root／local 衝突阻擋；真正核心失敗、HTTP 503、取消及 stale／late candidate 均保留舊版本與 worker。取消 check 的指定樣本在 child 啟動前，沒有冒稱終止正在運行的 child。 |
| 公開材料與原件 | `50258903` 保留原件目錄與公開快照、來源完整 bytes／lexeme，明示的絕對路徑映射只作用於衍生有效候選；真 check、實際 worker、全部關閉恢復原件均有回條。`bfc5dd70` 的受保護引用顯示原因並停用取得，僅使用自建非金鑰 sentinel；未讀真私鑰。未驗證項見下文。 |
| 原生選取與即時介面 | `7c03cfbc` 覆蓋實際選取移除、pending 與未知來源審查；`a41264ea` 的同一原操作在 worker 退役後仍保持 unknown，未改寫成功。最終來源的 `eb70e7e9` 以真 request／ACK／SubscribeGroups，在同一訂閱頁顯示候選過期並停用 check／採用，保留舊 check 回條。 |
| 保存、歷史與回復 | `7c03cfbc` 的九份文件版本、三份完整來源快照及來源 UUID 已直接讀回；加密還原、來源版本回復、Versions 整組回復與實際核心流量有證據。過期 basis 在停止舊 worker 前拒絕。普通節點的自動採用只在明示的手動刷新政策下、驗證後發生；沒有新排程或隱含 core apply。 |
| 生命週期與普通包 | Command-W join 下載／已受理 check 後重開，保持原 worker；下載中及 check 中 Quit 各有清理證據。最新 `fixtureMode:false` 普通包 `b7e08d03` 的真 check 失敗保留 97 bytes stderr，遮罩／明示畫面與 actual Quit／shutdown 已覆核；worker 80991 reaped、childrenJoined、API／文件釋放。 |

最終封存有 14,679 個成員；T0 獨立核對 13,999 個新增成員的 bytes／SHA，首流程 680 個成員沿用已接受身分。308 份目前來源、三輪最新來源執行及 162 個受保護檔案相符，138 份 before 與 308 份 final 副本和已核對 manifest 的身分一致；見[封存讀回](../../.backups/v3-review-replan-20261006T132802/s5-subscriptions-manifest-t0-readback.json)。T1 精確回讀 105 個已記錄自建 PID 為空，T0 另直接確認最新三輪的 11 個確切 PID 不存在。每輪原始 proxy／DNS 前後 bytes 相同；跨輪 DNS 值曾不同，原因未知，不宣稱全任務連續不變。

[失敗紀錄](../evidence/v3-s5-native-subscriptions-1/failure-ledger.json)保留 8 次原 FAIL；`c8ad628e` 的來源格式功能證據可沿用，但 parent FAIL 不改判。10 次成功執行各綁定自己的 source／bundle；早期結果未冒充最新全矩陣重測。[視覺紀錄](../evidence/v3-s5-native-subscriptions-1/visual-readback.json)保留兩份同名圖片覆蓋及原 viewport 缺口；公開材料原始 preview-ready 文字仍未取得直接像素證據。成功 NSOpenPanel、實體人工操作、已快取相對材料搬移後重新授權、材料依賴 endpoint 執行、真 Surge 等價性均未驗證。

非 Git 專案已保留 before／diff；未變更公開 API、DB schema、真私鑰或系統代理／DNS／路由。下一步以同一 Desktop T1-A 接 E04／E05：沿用獨立 JSC supervisor、既有 source／sidecar／history 及原生 owner；先完成普通 GUI 到 worker 的一條實際流程，再補受影響 API、HTTP broker、隔離與生命週期。既有模組的 enabled 僅代表配置效果，腳本新程式碼仍須獨立明示啟用；E06–E08、完整 M／S6／S7／R01–R13 保持原計劃必要範圍。


### 首用版前回顧與執行調整（2026-10-08）

使用者於 10 月 7 日更新目標後，已完整重讀主方案 v3 及首版相關 helper／TUN／backend 必要來源；本次回顧結論是**功能方向大致仍在計劃內，但投入順序與驗證成本偏離了先取得可用 App 的目的**。完整 GUI、版本、資料保護、訂閱及覆寫屬既定需求，沒有證據把它們改稱不需要的功能。實際缺口是正式 helper、TUN 接管與故障恢復仍未落地。反覆建立與重讀大型來源／證據清單、逐圖補批，卻未推進首用路徑，屬應停止擴大的驗證成本；原有證據與失敗保留，不重跑或刪除。

| 既有成果／問題 | 本次處置 |
|---|---|
| 原生文件、表單、核心控制、版本與 E01–E03 | 沿用已接受且未修改範圍；最後普通包為 `v3-s5-native-subscriptions-1/bundles/product-2/Xiliu.app`。已有受控 GUI／loopback 證據，沒有真 TUN。 |
| E04／E05 未編譯腳本接線 | 9 個修改檔、6 個新增檔已保存 before、WIP 與 diff；沒有為收束重建或測試。首版來源與 WIP 分離，完整腳本需求留後續。 |
| helper／TUN 主要缺口 | 已續派同一 Desktop T1-A 完成普通 GUI、正式 helper、固定 executable、接管責任與恢復候選；不另造 GUI、有限配置模型或第二核心。 |
| 過度驗證與交付節奏 | 改為候選建置、普通 GUI 短流程、身分拒絕及恢復關鍵失敗；實際網路驗證集中於首版必需項。只有新變更／失敗才補測受影響行為。 |
| 簽署與安裝 | CLT 可供現階段編譯。現有 SDK 明示 daemon App 公證要求，無有效簽署身分；先完成候選，再提供具體人類操作。未註冊 helper、未改本機網路，也未操作私鑰。 |

首用版的六項必要結果與狀態登錄於[既有驗收文件](acceptance.md#tun-首用版驗收2026-10-08)，後續完整 M／R01–R13、S5／S6 其餘能力、S7 長测均保留。當前工作不是完整 v3 或可用首版已通過的宣告。


## TUN 首用候選核查（2026-10-08）

本節接續前一節的開發回顧與順序調整。此次只補首用所需 helper／TUN 路徑、停止與故障復原、GUI 影響預覽及封裝，不把所有 S5 擴充、歷史逐圖或全量矩陣作為首用前置；完整 v3 功能與必要驗收保持。 [T0 核查回條](../../.backups/first-usable-tun-audit-20261007T160927Z/s6-candidate-2-t0-review.json)記錄封裝、26 項來源變更、WIP 保留及圖像覆核。

- 成品：[candidate-2/Xiliu.app](../../.build/s6-first-usable-tun-1/bundles/candidate-2/Xiliu.app)，普通 `fixtureMode:false`；App executable SHA-256 為 `cb8f0c1f6e027e6b93a10cf51b9c1f1d2cb4d50a7d5d7661567f7259a8756c4e`。T0 逐一讀回 package 記錄的 106 個成員，沒有缺漏、增加或 hash 不符，`codesign --verify --deep --strict` 通過；這只是 ad-hoc 封裝一致性。
- 匹配首用來源位於 [隔離 staging](../../.build/s6-first-usable-tun-1/staging)，以 E03 基線實作。根目錄 E04／E05 WIP 的 9 個修改與 6 個新檔及其 checkpoint copies 共 30 個讀回全部吻合；未把未編譯 WIP 混入候選，也未整批覆寫根目錄來源。後續回接仍需逐項合併。
- 程式已接入 SMAppService daemon、同 Apple Team／identifier／CDHash 的 XPC 核對、root 固定核心、實際 utun FD 所有權、路由與 DNS journal。取消會 join 已受理 check；停止回條未知會保留 handle 並阻止替代核心；helper 心跳核查降至每秒一次，穩定 journal 不重寫。以上為程式與受控結果，正式 root 執行仍未驗證。
- [本輪受控結果](../../.build/s6-first-usable-tun-1/runs/e947e816-23b3-4402-9168-7dbbf2e7b70a/checks/result.json)為 19 項通過，包含地址族與 DNS、外部變更保留、journal 去重、真實 check 子程序取消回收、早期 kernel 身分及停止未知的共同 guard；新 C bridge 亦唯讀解析本機路由表。邏輯／fixture 檢查不替代真 root 復原。
- [普通 GUI 冒煙](../evidence/s6-first-usable-tun-1/smoke-e947e816-23b3-4402-9168-7dbbf2e7b70a.json)核對核心 check、TUN 預覽、ad-hoc 安裝禁用、`appleTeamRequired` 拒絕及實際 Command-Q；App、agent 與 check 子程序於回讀時均已退出。配置準備使用隔離 fixture 的 `importCopy(from:)`，並非使用者真實選檔／從空白新增節點的完整驗收。
- candidate-1 的視窗高約 3,300 pt，判為版面未通過並保留原圖。candidate-2 已以 AppKit 視窗尺寸及可用螢幕範圍約束 hosting，兩張圖為 2440×1680；T0 檢視確認按鈕文字、預覽及狀態列可見，工作區可捲動。這是 App 自有 NSWindow／NSControl 證據，未聲稱 physical Desktop 人類操作已驗。
- 系統唯讀快照中 proxy／DNS digest 前後相等，`netstat -rn` 原始 digest 不同，未將其描述為路由位元組不變。測試未要求或執行 helper 註冊、TUN／DNS／route／proxy 改動。

目前首用路徑只處理單一 TUN、固定核心及已實作的原生路由責任。多 TUN、route-set 動態展開、需 root 本機材料橋接的配置會保留內容並明示尚未實作；完整 v3 要求沒有刪除。真實 TCP／UDP／DNS／可用 IPv6、遊戲、權限批准、helper／core 故障復原、關窗常駐及 signed App 生命週期仍待正式候選實機驗證。

後續操作以普通 GUI 為入口：開啟 App，從「入站」新增 TUN 或匯入原生副本，配置所需地址族與 `auto_route`，在「出站與策略」選擇支援 UDP 的節點並配置 DNS，保存後執行「核心檢查」與「接管預覽」。目前候選可覆核這些入口；實際「安裝 helper」及 TUN「套用」必須待正式簽署／公證與使用者授權，不能用此 ad-hoc 候選替代。正常復原入口是「停止」，確認回條後才解除 helper；未知狀態保留 journal，不盲目重送啟動或停止其他 VPN。

[簽署後 pins 更新腳本](../../.build/ui-node-controls-2/staging/scripts/refresh_tun_signing_pins.py)只檢查明確選定副本的公開簽署資料，更新內層元件簽署後的 manifests；不簽署、不上傳 Apple、不安裝服務。現有 CLT 已有 `notarytool`／`stapler`，不把完整 Xcode 當此 Developer ID 封裝準備的前置。2026-10-08 使用者回覆「沒有會員，或目前不確定」；簽署路徑的新核查與最新候選見下節，私鑰仍受保護，實際簽署及系統接管尚未執行。


### 首用交付目前入口與簽署路徑待定（2026-10-08 15:24）

> 以下保留 15:24 的查核；後續使用者已選擇只做本機自用、暫不處理憑證，Developer ID／Personal Team 不再是待選前置。最新實作以主方案 7.1b 的本機 installer 與受保護版本信任為準，尚未安裝或驗證真 TUN。

首用準備改以 [UI-NODE-CONTROLS-2 candidate-4](../../.build/ui-node-controls-2/bundles/candidate-4/Xiliu.app) 及其 [staging](../../.build/ui-node-controls-2/staging) 為目前入口，避免使用較早的 S6 或搜尋修正版。App executable SHA-256 為 `59717213aed7172c946ab785ebc8ac93d4dd793de6984cf2e03dccbf9a066f0e`；[本次唯讀核查](../../.backups/first-use-readiness-20261008T072410Z/readiness.json)確認四個 executable 與本包凍結回條相符、普通 `fixtureMode:false`、固定 v1.14.2，且目前 pins 腳本與原 S6 腳本逐位元相同。沒有重建 App、重跑歷史測試或把舊 runtime 結果改掛到新 App。

目前可試用「節點與策略 → 新增節點 → 依協定填寫表單 → 最後檢視確認 → 保存／核心檢查」；TLS、傳輸及共用參數由節點內的表單操作。此版同一 hash 的代表 GUI 保存／重開／真核心 check 已有 [直接證據](../evidence/ui-node-controls-2/handoff.md)。TUN 面板可檢視網路影響；安裝接管服務與實際套用仍未獲得首用驗收。

使用者 15:18 回覆「沒有會員，或目前不確定」，未查核其 Apple 帳號。15:24 公開身分查詢仍為 **0 個有效 codesigning identities**；CLT 的公證與 stapler 工具可定位，工具存在不等於具有帳號權限。下一步需區分：

- **現有 Developer ID 正式交付路徑：** Apple 明示 [Developer ID 憑證](https://developer.apple.com/developer-id/) 需 Apple Developer Program；[會員說明](https://developer.apple.com/help/account/membership/program-enrollment)列年費 99 美元、依地區計價。需要使用者處理會員與私鑰相關操作，現況不具備可驗證的憑證。具備後，在新副本上依序簽內層、用目前 staging 腳本 repin、簽 outer App、公證及 staple；原候選保留。簽署後仍須獨立取得 helper／TUN 實機證據。
- **免費本機開發簽署的待驗證選項：** Apple 允許免費帳號透過 Xcode 測試個人裝置上的 App；Apple DTS 的 [SMAppService 開發範例](https://developer.apple.com/forums/thread/802443)使用選定 Team 的 Xcode 開發建置完成 daemon 註冊及批准，沒有列出先公證步驟，但也沒有證明免費 Personal Team 適用本專案。本機 SDK header 仍寫明含 LaunchDaemon 的 App 必須公證；不能把範例當成本機例外已獲證實。現有 `NativeTUNPackage` 核對 Apple anchor／同 Team／identifier／SHA／CDHash，沒有硬指定 Developer ID 憑證類別，因此可以先評估開發憑證，無須預先移除身分檢查。實際成功與日常可用性均列 **未驗證**。

若選擇免費路徑，先由使用者以自己的 Apple 帳號／Xcode 取得可用開發簽署身分，再為明確的新 App 副本完成內層簽署、repin 及 outer 簽署；代理僅核對公開 metadata。確認候選後，另取得針對該 helper 的安裝批准，先驗 daemon 註冊、XPC 身分及解除，再取得網路接管批准驗 TUN／遊戲 UDP／正常停止與故障回復。遇到平台拒絕保留錯誤，不改 SIP、不關閉 Gatekeeper、不放寬客戶端身分，也不自動切換 sudo／舊式 daemon 安裝。Apple DTS 列有其他 [特權安裝方式](https://developer.apple.com/forums/thread/708765)，但更換服務及信任架構不是既有候選可直接使用的替代，尚未選定或實作。

本次只完成最新交付入口與來源界線釐清；未建立簽署私鑰、登入帳號、付款、上傳、註冊服務或改動 DNS／route／proxy／TUN。完整 v3 及首版六項必要條件保持。這個外部前提不以重做已通過 UI 或擴大歷史測試代替。


## 首次 GUI 設定補驗（2026-10-08）

[S6-FIRST-SETUP-1 結果](../evidence/s6-first-setup-1/result-1dc583ba-9a96-4944-b531-5e4526ba1598.json)補齊上一輪以預寫 fixture 匯入而欠缺的設定操作證據。測試從產品建立的空白 `{}` 文件、全新自有資料根開始，透過普通 NSWindow 的 NSControl、選單、父層欄位清單捲動及快捷鍵，建立測試 SOCKS、單一 IPv4／IPv6 TUN、DNS 上游與 final／detour 引用，以及 route.final／auto_detect_interface；未匯入測試配置或直接寫入模型。測試位址僅用於設定及 check，沒有啟動代理流量。

- GUI 保存及正常重開後，來源內容、文件身分與表單身分一致；實際固定核心 check 使用同一配置，exit 0 且子程序已回收。TUN 預覽顯示 IPv4＋IPv6 及推導 DNS 位址；正常 Command-Q 後，App／agent／check 三個 PID 均已退出。
- 此結果對應[首次設定衍生包 candidate-4](../../.build/s6-first-setup-1/bundles/candidate-4/Xiliu.app)，普通 `fixtureMode:false`，App SHA-256 `afd11f3eaf6e61b08129b7cd4abd2c31da41275fb539c254977316260d61b57d`。T0 核對 106 成員、receipt hash、ad-hoc 封裝完整性、退出與兩張實際圖像；兩張皆為 2440×1680，視窗在當時可用螢幕內，主要操作與狀態可見。這是 App 自有 NSWindow／NSControl 的受控 GUI 證據，physical Desktop 人類操作仍未驗證。
- 相對前一 staging，只有 2 個 App 檔接入隔離測試入口及 1 個新測試檔；產品表單、helper／core 邏輯未改動。原 S6 首用 candidate-2、26 份變更快照及根目錄 E04／E05 WIP 保留。原 19 checks 仍歸屬前一候選，不因新 App hash 重掛為新包驗收。
- 第一輪找錯常用欄位入口，保留[失敗](../../.build/s6-first-setup-1/runs/aa5d6068-6336-4651-90a5-c5997ac69bc6/evidence/failure.json)。第二輪實際全目錄搜尋約 44 秒後才開啟 auto_route，並在 180 秒內未完成，保留[逾時](../../.build/s6-first-setup-1/runs/2642188d-0b96-41dd-ad68-48fcf530c77b/timeout.json)。成功流程使用既有「目前父層欄位清單」，全目錄搜尋卡頓在此包封存時仍未修，不能以父層流程通過抵銷；後續修正及新證據見下一節。
- 本輪沒有 helper 註冊、TUN 接管或 DNS／route／proxy 寫入；proxy／DNS 唯讀摘要前後相等，原始路由表摘要不同，未宣稱系統網路位元組不變。實際流量、遊戲、特權停止／故障回復及正式簽署／公證仍依前節列為未驗證。


### 同日搜尋停頓修正（S6-FIRST-SEARCH-1）

[修正交接與操作方式](../evidence/s6-first-search-1/handoff.md)、[凍結成品與來源](../evidence/s6-first-search-1/completion.json)及 [T0 核查](../../.backups/s6-first-search-docs-20261008T030905Z/t0-review.json)對應下列結果。

先前全目錄搜尋約 44.32 秒才開啟 `auto_route`，流程在 180 秒內未完成。對自建普通 App 的[實際堆疊取樣](../evidence/s6-first-search-1/profile-2b881874-ddb0-47c5-a879-2c4a3a67f85c.json)定位到搜尋標籤判讀：大量非引用欄位進入 `typedValue → typedChoices`，反覆解析原生列舉；同一 SwiftUI body 也重複求值搜尋結果。修正只動 `Controller.swift` 的引用判斷順序與 `TypedFormsView.swift` 的每次 body 求值次數，不加快取或索引，不刪減目錄與搜尋範圍；真正引用仍依目前文件、輸入型別與上下文判讀。

[新候選與實際 GUI 結果](../evidence/s6-first-search-1/result-ee5edf40-5ddb-4dd6-8af9-479cae9f12d3.json)重走原失敗的全目錄路徑。首次 `auto_route` 搜尋至可選結果為 **1.791 秒**，選取至表單可操作為 **1.859 秒**，合計 **3.650 秒**；另兩次同欄位分別為 1.789＋1.856、1.781＋1.869 秒。`stack`／`address` 的兩個量測階段各為 1.669–1.803 秒。這些指定操作的各階段均在工作目標約 2 秒內；未宣稱整條操作小於 2 秒，也不以不同量測邊界計算倍速或宣稱所有查詢都已驗證。

繁中「伺服器」、TLS 名稱、固定 occurrence ID，以及引用欄位在型別／陣列位置切換後的五種即時狀態均通過。GUI 建立、保存重開、相同配置的實際核心 check、正常 Command-Q 與 App／agent／check PID 回讀亦通過。T0 已檢視[完整目錄搜尋畫面](../../.build/s6-first-search-1/runs/ee5edf40-5ddb-4dd6-8af9-479cae9f12d3/evidence/global-search-auto-route.png)，核對 106 個 bundle 成員及 ad-hoc 完整性；這仍是 App 自有 NSWindow／NSControl 的受控證據。

目前可覆核候選為 [S6-FIRST-SEARCH-1 candidate-1](../../.build/s6-first-search-1/bundles/candidate-1/Xiliu.app)，App SHA-256 `2c997a6ee95d0a6d5bae5f3d89bb03496a5c749f431a5c9c2675b5b6805466c5`。舊 candidate-2、首次設定 candidate-4 及對應來源／失敗證據保留；根目錄腳本 WIP 未被覆寫。核心 hash 與舊包相同，helper 與 first-setup candidate-4 相同；agent 沿用 first-setup raw build，封裝器按每包 UUID service identifier 重新作 ad-hoc 簽章，所以 packaged hash 不同；來源及當前 manifests 已核對，不宣稱所有執行檔不變。舊 19 checks 沒有重掛為新包全量執行驗收。正式簽署、公證、特權 helper／TUN、遊戲及實體 Desktop／日常使用仍未驗證；本輪沒有系統網路寫入。

## 全面介面易用性修正（2026-10-08，UI-USABILITY-1）

本包的[交接與完整證據索引](../evidence/ui-usability-1/handoff.md)、[成品記錄](../evidence/ui-usability-1/completion.json)及[最終來源差異](../evidence/ui-usability-1/source-review-final.json)已保存；T0 對 27 個變更檔的 staging／after 快照逐一核對一致。

本輪依使用者實際回饋，修改全部現有板塊的導覽、用途說明及主要操作。參考的是 [Surge Mac 官方介面與流程](ui-reference.md#2026-10-08-全面易用性修正的參考)，節點的具體分組及表單為汐流自身設計。固定條件見[本輪驗收](acceptance.md#全面介面易用性修正2026-10-08ui-usability-1)，完整原生能力與 R01–R13 保持。

- 導覽分為日常使用、設定管理、進階與工具；頁面交代用途及下一步，連線與日誌、診斷工具有固定入口。訂閱及模組按來源、取得與檢視、採用的順序組織，技術選項可展開；設定檔操作按各自用途呈現。
- 節點及其他原生設定按連線、認證、TLS、傳輸、處理目標與比對條件分組；取消原本固定少數鍵的常用欄位白名單。常用欄位直接編輯，可連續填寫後合併檢視，TLS、uTLS、Reality、傳輸及清單從所屬項目進入，完整目錄仍可使用。中文與原鍵搜尋保留實際上下文，包含已載入的不同子規則。
- 原生資料保留省略、false、0、空字串與空容器的區別；同名鍵按用途命名，DNS 目標、HTTP 方法、檔案路徑與 WireGuard 公鑰不套用節點位址或 TLS 的錯誤說明。敏感清單值及新增輸入沿用遮罩。

[candidate-2 完整代表流程](../evidence/ui-usability-1/result-a4b6f0ea-6479-4d98-9dc5-9f207649ff3f.json)從產品新建的空白文件開始，以普通 NSControl 建立 Shadowsocks（含加密方式）、VLESS／Trojan、TLS／WebSocket、策略成員、分流條件與目標、DNS、雙棧 TUN 及自動路由。GUI 保存重開後來源與表單身分相同，固定核心 check exit 0，正常 Command-Q 及 App／agent／check 退出通過。這個完整流程綁定 candidate-2 App SHA-256 `4031de85347073b6de97529e03ccb15a0516e37170b9cd42d05a8bf5dfd2dc91`，不能改掛為後續候選的全量重跑。

T0 已實際檢視 candidate-2 的 15 個產品頁面、觀察區四頁、兩個工具頁、TUN 控制及代表巢狀設定，共 27 張普通視窗圖像；視窗內容 1220×840，處於當時可用螢幕範圍。[影像與收據核對](../../.backups/ui-usability-docs-20261008T032916Z/t0-candidate2-review.json)記錄工程覆核範圍。訂閱／模組本輪驗證頁面、輸入及操作入口，沒有重新驗收真實來源取得與採用；VPN 端點、服務、版本等亦未擴大為全功能執行驗收。

另有兩項[批次修改](../../.build/ui-usability-1/targeted/batch/check-results.json)及[子規則搜尋](../../.build/ui-usability-1/targeted/recursive/check-results.json)定向控制器檢查：取消後保留輸入、重複鍵阻擋、false／0／空值與註解保留，以及同 ID 不同位置的兩條子規則可分別找到。它們不代替 GUI 操作證據。

最後畫面覆核修正常用欄位排序、DNS／分流引用標題、診斷／版本狀態及合法策略成員的誤報。[candidate-4 中間覆核](../../.backups/ui-usability-docs-20261008T032916Z/t0-candidate3-review.json)保留九張實際圖像；該覆核檔名沿用最初的候選誤標，內文已依實際啟動 command 更正為 candidate-4。額外的全域目錄搜尋探針出現結果，但未成功定位並選取捲動清單中的指定控制項；此失敗保留，沒有以候選後續成功宣告這條探針已通過。直接節點內搜尋及前一 S6 全目錄搜尋證據仍各自保持原範圍。

[最終 candidate-6 定向結果](../evidence/ui-usability-1/result-6914d6d2-f66f-4c1f-922c-62e1730bba36.json)與 [T0 最終核對](../../.backups/ui-usability-docs-20261008T032916Z/t0-final-review.json)確認策略頁主要區域改為目前成員清單、加入既有節點及逐項引用提示，通用技術表單收合且仍可操作。普通 GUI 證明選取不自動加入、三個合法引用不誤報、合成缺失成員仍警告，技術展開不改來源；正常 Quit 及 launcher 的退出回讀通過。這輪只重驗受影響策略流程，沒有重跑完整保存／核心 check。T0 實際檢視三張最終圖像，並核對 106 個封裝成員、收據與執行檔 SHA-256；ad-hoc 深層完整性驗證通過。父代理 sandbox 不允許另行執行 ps，因此程序退出採用 launcher wait/exit、實際 termination 收據及 launcher PID 回讀，不宣稱額外獨立 ps 證據。

交付 [candidate-6 App](../../.build/ui-usability-1/bundles/candidate-6/Xiliu.app)，App SHA-256 `20b8d59fd3e9bd16917ea0babd4debf5aa1550ca304f79ee85474f3076b9ace3`。來源留在 `.build/ui-usability-1/staging`；根目錄原程式、E04／E05 WIP、前一候選與失敗證據保留。此專案不是 Git 目錄，採來源快照、差異及指紋交付，未建立 Git repository。

以上是普通 App 自有 NSWindow／NSControl 的受控證據，使用者對理解難度的試用回饋仍待取得。沒有使用真實節點、註冊 helper、啟動 TUN 或寫入系統 proxy／DNS／route；唯讀快照的 proxy／DNS digest 相等，route digest 不同，原因不歸因於本 App。正式簽署、公證、特權接管／恢復與遊戲流量仍依前述首用版必要條件列為未驗證。


## 節點與共用參數按鈕化配置（2026-10-08，UI-NODE-CONTROLS-2）

使用者確認上一輪 candidate-6 仍需手工處理配置。本輪直接修正首次 TLS／傳輸等設定仍需選原生容器與分支的問題；保留原生目錄及 CST，同一份任務草稿連續填寫，最後一次檢視中文摘要並確認。

- 交付：[candidate-4 App](../../.build/ui-node-controls-2/bundles/candidate-4/Xiliu.app)，執行檔 SHA-256 `59717213aed7172c946ab785ebc8ac93d4dd793de6984cf2e03dccbf9a066f0e`；來源及必要變更保存在 `.build/ui-node-controls-2/staging`，未覆寫根目錄 E04／E05 WIP。
- 操作：進入「代理與策略」，分類選「節點」，按「＋新增節點」選協定並填基本資料；需要時切換 TLS 安全連線／傳輸方式／多路複用。按「儲存節點／完成…」檢視修改、「確認保存到草稿」，再按主畫面「保存設定」。既有項目使用「編輯節點／策略參數…」。
- 控件：加密、TCP／UDP、uTLS 指紋及傳輸方式有選單；布林有開關與未設定狀態；ALPN、TUN 位址及策略成員可逐項增刪／排序；HTTP 標頭可填名稱、內容及改名。首次巢狀設定由產品建立原生上下文；僅瀏覽頁籤不建立配置。
- 編輯保護：取消檢視保留輸入；暫時返回後可繼續編輯，尚未完成時阻擋保存；明確捨棄才放棄本次輸入。修正清除清單前項使後項暫存錯位，以及表單完成後仍留存阻擋提示的問題。省略、明確 false、0、原生數值與未改內容分開保留；秘密摘要遮罩。

| 驗證面向 | 實際結果與證據 |
|---|---|
| 同版普通 GUI 完整流程 | [最終執行回條](../evidence/ui-node-controls-2/result-1a2a117a-41e5-4997-9894-103a5e1283ac.json)：普通 1220×840 主視窗、920×740 表單，488 個事件、9 張圖、10 個檢查記錄；SS 加密／網路選單、VLESS TLS／uTLS／ALPN／WS 標頭／gRPC 互換／多路複用、既有節點編輯、selector 成員與預設、UDP DNS 與預設伺服器、TUN 位址與明確 false 均由可見控件完成。未預寫配置或以通用型別／分支操作補測試前置 |
| 保存、重開與核心 check | [收據](../../.build/ui-node-controls-2/runs/1a2a117a-41e5-4997-9894-103a5e1283ac/evidence/receipt.json)、saved／reopened／checked 回條對應同一 App；原文與表單摘要一致，核心輸入 SHA-256 為 `be73c3f942a473f332c27755eb2d7c07dc955b81e6f7f59548a3d69fd8d507e3`，固定核心 check exit 0、子程序已回收，正常 Command-Q 與 editor／runtime 釋放有回條 |
| 原文及任務狀態保護 | [定向檢查](../evidence/ui-node-controls-2/targeted-ec1265ea-b02d-4251-874c-309a5ec77a4c.json)覆蓋 JSONC 註解／CRLF、未知欄位、數值字面值、其他節點與身分、相鄰移除、ALPN 待寫索引、過期／已分離任務及取消其他預覽；這是控制器證據，GUI 另由上述同版完整流程支持 |
| 實際畫面 | [SS 表單](../../.build/ui-node-controls-2/runs/1a2a117a-41e5-4997-9894-103a5e1283ac/evidence/final-ss-basic.png)、[TLS](../../.build/ui-node-controls-2/runs/1a2a117a-41e5-4997-9894-103a5e1283ac/evidence/final-vless-tls.png)、[標頭](../../.build/ui-node-controls-2/runs/1a2a117a-41e5-4997-9894-103a5e1283ac/evidence/final-vless-ws-headers.png)、[正常主畫面](../../.build/ui-node-controls-2/runs/1a2a117a-41e5-4997-9894-103a5e1283ac/evidence/final-ordinary-product-window.png)；T0 檢視交付版關鍵畫面，確認最後主窗無過期表單提示；詳見 [T0 核對](../evidence/ui-node-controls-2/t0-final-review.json) |
| 其他原生類型與頁面 | [逐類型／頁面清單](../evidence/ui-node-controls-2/coverage-candidate-4.json)記錄 75 個工廠項目、72 個有效選單入口及 5 個實測原生類型；全部有效類型仍由原目錄供應，規則／端點／服務／共用設定沿用同一參數表單接線；本輪沒有逐類型、逐頁重跑全部操作。其他既有頁面的舊 UI-USABILITY-1 證據保留原候選與觀察層級，不轉作新表單完整驗收 |

簽章仍為 ad-hoc 開發用途；未安裝 helper、未 RUN 核心接管、未開 TUN、未改系統代理／DNS／路由，未驗證真節點或遊戲流量。普通人理解度與實體滑鼠／鍵盤操作亦未由受控 NSControl 動作代判。完整 v3、R01–R13、S6 日常版必要項繼續保留。

非 Git 專案未建立 commit；本輪來源／差異及文件前後備份保留。保護清單 3,678 個檔案中，原碼、舊候選實際檔案與 E04／E05 checkpoint 一致；僅舊 `ui-usability-1/bundles/.DS_Store` 從 6,148 bytes 變為 8,196 bytes，原因未確認，不宣稱全部保護檔案 byte-identical，也未為恢復比對而覆寫該檔。

## 2026-10-08 本機自用候選（LOCAL-SELF-USE-TUN-1）

本輪依主方案 7.1b 完成不需開發者憑證的候選準備；首用六項必要結果及完整 v3 範圍保持。新來源置於 `.build/local-self-use-tun-1/staging`，以 UI-NODE-CONTROLS-2 candidate-4 對應來源為基線；root 的 E04／E05 WIP 保留。這是候選工程驗證，尚未實際安裝服務或接管網路。

- [candidate-2 App](../../.build/local-self-use-tun-1/bundles/candidate-2/Xiliu.app)：主程式 SHA-256 `f7bfe2a8e3a885530ebab6fd36bfbab34594110956b9eba6ea63732408b2b497`。
- [本機安裝包](../../.build/local-self-use-tun-1/bundles/candidate-2/Xiliu-local-install.pkg)：66,400,527 bytes；SHA-256 `5be98768d7dc1cff635428e262ec434f4398a25995913bab3e28c823c35e63cc`。
- [封裝回讀](../evidence/local-self-use-tun-1/package-readback-candidate-2.json)：112 個 payload 檔案、81 個 manifest 目錄、196 個 BOM 項目匹配；僅包含自有產品根、BOM UID/GID 為 0/0，共享系統祖先不列入 payload。四份後置腳本的固定 helper requirement 實測 exit 0，錯誤 CDHash 拒絕；8 份腳本語法通過。
- [最終 GUI 流程](../evidence/local-self-use-tun-1/result-18864754-96a3-46da-82a2-8a573033b716.json)：同一 App 從空白建立雙棧 TUN、保存／重開、官方固定 1.14.2 核心 check exit 0 且 reaped、影響預覽、服務詳情及未安裝入場拒絕，最後正常 Command-Q；自有 PID 22376 已不存在。1220×840 內容視窗未手動放大，仍不代替人工易用性接受或真接管。
- [30 項 local trust／恢復 guard 檢查](../evidence/local-self-use-tun-1/targeted-f4d80778-8563-4170-84cd-1700a6b9da14.json)已對最終 candidate-2 通過，範圍為實際 root 祖先唯讀、自建 ACL／symlink、合成 journal；[19 項受影響 TUN 檢查](../evidence/local-self-use-tun-1/recovery-602572b7-f936-49db-bbc8-26f23ac6365f.json)覆蓋計劃、route／DNS reconciliation、取消與 stop-unknown 等受控條件。最終核心／helper bytes 不變；candidate-2 的四元件 SHA／CDHash／identifier／hardened runtime／無 entitlement 另經 [T0 最終回讀](../../.backups/local-self-use-delivery-20261008T084901Z/final-components-readback.json)核對。這些檢查不代表 root 安裝、跨權限 XPC 或 OS 恢復通過。
- [來源覆核與備份](../evidence/local-self-use-tun-1/source-review-candidate-2.json)：10 個修改、5 個新增、0 個刪除，5350 項受保護內容與 E04／E05 checkpoint 不變；未操作私鑰、公開 API 或資料庫 schema。非 Git 專案沿用備份與差異檔。

安裝會新增 `/Library/Application Support/XiliuLocal`，其中固定版本為 `versions/20261008-local-self-use-tun-1-r1`，App、核心、agent、helper 與清單均受 root 保護；私有狀態葉為 `State`（0700）。另由固定已核對 helper 以拒絕覆寫方式建立 `/Library/LaunchDaemons/local.xiliu.native.tunhelper.plist`，服務 label 為 `local.xiliu.native.tunhelper`。初次安裝拒絕既有產品根、同名 daemon／job及舊 `/Library/Application Support/Xiliu/NativeTUN`，不改共享祖先權限，不自動套用 TUN／DNS／路由／系統代理。

解除流程先禁止新接管，確認已核定核心停止、回收及 journal 恢復，再停用／卸載 job；設定、安裝檔與 journal 保留。重新啟用只允許同一受保護版本，未知停止／恢復狀態拒絕繼續。本輪補上「記憶體 worker 為空不代表舊 journal worker 已停止」的 guard，並以固定 launchd job 發送停止訊號。候選1的 `codesign -R` 語法錯誤與 GUI 詳情失敗已保留證據，不能用候選1安裝。

截至候選交付，實際 Installer／root 服務啟動、一般使用者對 root XPC、停用與重新啟用、全機 TCP／UDP／DNS／IPv6、遊戲 UDP、正常／故障回復均未驗證。已提出 candidate-2 的本機安裝與服務驗證確認；實際系統變更須取得明確批准，TUN 接管另按其授權範圍執行。

## 2026-10-09 完整功能優先與免費簽署整合

使用者已要求實作[主方案 7.1c](../plans/2026-09-10-macos代理App開發計劃.md#71c-2026-10-09-使用者確認並授權實作完整功能與免費帳號簽署)，並明確選用 `project-orchestrator-6-1-sol`，批准新增兩個獨立工作對話。先完成完整功能與隔離驗證，再由使用者簽署新候選，最後另獲授權實際安裝及 TUN。舊暫停、首版優先及 child 0 記錄保持歷史身分；本節為目前分工。私鑰、公開 API、DB schema、使用者檔案、原已安裝狀態及系統網路仍受保護。

FUNCTION-COMPLETENESS-1 candidate-16 已凍結：[逐項對照](../evidence/function-completeness-1/function-crosswalk-candidate-16.md)為 81 列、9 未通過／72 未驗證；72 類基本 GUI 保存重開共 144 輪通過。原欄位缺口、核心拒絕與 Snell wrong-PSK 負例保持，不換算完成百分比。權威來源 `.build/function-completeness-1/staging`，App SHA-256 `06fb2cb19de401fe3a551581309b78d58c0b2b68e1c05003f13f6448d88c9c5b`；[最終證據清單](../evidence/function-completeness-1/final-evidence-manifest-candidate-16.json) SHA-256 `9b69a6dce7d08f8ca548658cf47e84c1a9d53d94ad7a00451004ecfcf934cede`。root E04／E05 WIP 只作待逐項合併來源。

| 角色／工作包 | 任務及設定 | 唯一寫入與資源範圍 | 本輪交付與驗收 |
|---|---|---|---|
| T0 管理／設計／驗收 | 目前對話；要求 Astra／xhigh，實際值未驗證，不切換 | 本主方案、AGENTS.md、README；本輪文件備份與針對性覆核 | 固定依賴、保護及最終驗收，不接管產品或全面測試 |
| T1-A P0／P1／P2／P5 及整合 | 續用 `01a0fb0d-f41b-7242-bf34-6298353c76db`／local；本輪明確請求 Sol／max | `.build/full-v3-gui-1/`、`docs/evidence/full-v3-gui-1/`；新 stage 中的產品、資料及 GUI；root WIP 唯讀 | 先固定 C16／WIP 合併與必要能力缺口，補真 GUI 缺口；接上持久 Logbook、scripts／broker／conditions／cron／Panel；後續合併已接受 B／C。每包保留普通 App 證據及失敗 |
| T1-B P3／P4 | `01a11e39-a3c3-79c1-9c53-e00a3f1ff03d`／local；工具接受 Sol／max | `.build/full-v3-platform-1/`、`docs/evidence/full-v3-platform-1/`；必要官方下載僅置本包工作目錄 | 先交 NativeCoreWorker 與完整平台回呼／回收的隔離實作，再交官方 1.14.1↔1.14.2 完整組合升降。既有 frozen backend 決策及 public API 不變 |
| T1-C P6 簽署準備 | `01a11e39-b55a-7651-a858-6492b7f329c4`／local；工具接受 Sol／max | `.build/full-v3-signing-1/`、`docs/evidence/full-v3-signing-1/`；只改本包副本的封裝／信任準備 | 明確 ad-hoc／development 模式、內層簽署→清單→外層簽署順序、保留簽章及拒絕錯誤身分；準備 Xcode 使用者操作。真憑證／私鑰／安裝均不執行 |

初始預留 T0＋三個 T1 共 4 個活躍額度；其餘 1 額度由 T0 統一分配。A 回報舊 child 執行中 0、已完成 handle 2 後，T0 將剩餘 1 個活躍額度預留給 A，限 P0 需求／證據映射的唯讀子包；新增 child 仍須核對 A 當輪工具容量，未知或拒絕時不重試探測或另建對話。B／C 維持 child 0。原已完成 `/root/reference_audit` handle 不續派，其工具 slot 狀態未知時不視為已釋放。T1 自建 build、Go／Swift cache、輸出與 port 清單互相隔離；不操作其他包的測試程序。T1-A 為唯一最終產品整合者，B／C 不直接改 A 來源、root 原始碼或根文件。P0 baseline 身分固定後，B／C 可從相同 C16 複本獨立實作；需要修改共用契約先回報，由 T0 固定後交指定 writer。

2026-10-09 已派出 A1（P0 基線整合及 P1 普通 GUI／資料入口）、B1（NativeCoreWorker／平台橋接隔離實作）及 C1（免費簽署／封裝準備）。A 使用 `send_message_to_thread` 明確覆寫為 `model=gpt-6.1-sol, thinking=max`，B／C 使用相同欄位建立本機專案獨立對話，三個請求均獲工具接受；無 worktree、無全域設定修改、無新增 Goal／排程。新對話標題未強行取數字序號，因現有支援介面不足以核實完整歷史及並行取號。

派發紀錄只證明工具接受要求；若沒有可觀察執行欄位，模型實際值保持未驗證。待各包交付再記錄產品驗收狀態，不能以開始工作或文件落盤列為完成。此非 Git 專案保留前後備份、diff 與身分，不初始化 Git。

### B1／C1 有界接受與第二批分工

2026-10-09：T0 接受 B1 **私有平台橋接與隔離 runtime 包**，不是完整 P3。[交接](../evidence/full-v3-platform-1/README.md)、[固定回讀](../evidence/full-v3-platform-1/final-readback.json)與 [34 callback 映射](../evidence/full-v3-platform-1/callback-mapping.json)已覆核。T0 直接讀回 15 個來源 hash、worker binary 與 test／race／vet／build 四份相同來源收據；19 項普通、19 項並發、vet／build 通過。來源集合 `1f381b6c2b391ff807aa2ba043022ef822e218ffc6460f7d17bbcbdea2b4c8cd`，binary `31a10cf32923324d087a99d67e92c6f93dc22cf870985547112d0fab795e34cc`。針對 wire／callback 的有界記錄、序號重播、滿額仍可清理與取消後回收程式已審查；真 Box／loopback／子程序屬隔離證據。真 OS producer、產品 single-core ownership、簽署／helper／TUN／恢復及原 7 partial／StringBox 未知仍必要，未因本包通過升格。

T0 接受 C1 **簽署與封裝準備包**，不是 P6 真開發簽署。[交接](../evidence/full-v3-signing-1/handoff.md)及 [回讀](../evidence/full-v3-signing-1/readback-verification.json)已覆核；T0 讀取差異／整合契約與測試分級，另核對 9 修改、14 新增來源及 App／pkg pins。60 Python、40 Swift 與四 targets、unsigned pkg 的 114 files／81 directories 回讀通過，真 ad-hoc／實檔負例與 mock 分列。App `13ccb9c2cde883a6bb532436b3b7c67d4abf0be28c544017cadb81eed65717e1`，pkg `d1545d43c8f8b03c2710809a79c9b110c14a7b2ca960d18795edbb051e442dcb`。未執行 Apple Development 簽署或安裝，compiled Team 為 NONE；使用者 Team、真签章、續簽、跨權限 XPC 與最終整合仍未驗證。

第二批沿用既有 handle／Sol max，不新增 chat：B 接 B1b（P3 真 Darwin producers、Swift parent bridge 與產品唯一核心責任）；C 接 C2（P4 官方 1.14.1／1.14.2 來源、能力 profile、成組切換與回滾）。C 的封裝／信任準備已凍結，因此可承作與其緊密相連的版本組合工作；B 保留平台 adapter 專責，避免相互等待。這是領域分工調整，P4 完整要求不縮減。A1 繼續原生 GUI／資料包；A 是唯一最終整合者，當各前置接受後逐檔合併再驗整合成果。B／C child 仍為 0；A 的原 mapping child 已回報結束，其 open slot 未另行再分配。

| 新包 | 唯一寫入 | 交付與相依 |
|---|---|---|
| B1b／P3 | `.build/full-v3-platform-2/`、`docs/evidence/full-v3-platform-2/` | 從已接受 B1 複製；真只讀 interface／Wi-Fi permission-state／self process／listener 與 parent 子程序證據，實作特權 producer 及生命週期但不執行系統變更；完整欄位、錯誤／未支援狀態與回收。由 A 整合產品入口 |
| C2／P4 | `.build/full-v3-versions-1/`、`docs/evidence/full-v3-versions-1/` | 從 C16＋已接受 C1 逐檔建立；官方固定 1.14.1／1.14.2 downloads、來源／schema／catalog／adapter／資產成組 profile、GUI 升降／取消／衝突／失敗回復。對每版只宣稱對應執行證據；NativeCoreWorker 的跨版本 adapter 仍由 B 實作，必要項未驗證不得以 executable 路徑冒充 |

新 worker 包裝設計固定為 App `Contents/Helpers/NativeCoreWorker-<version>`，僅明示核定版本；role `coreworker:<compositionID>`、固定 identifier `local.xiliu.native.coreworker`，每個版本以獨立 source/build/SHA/CDHash 與 composition digest 綁定。sealed `Resources/NativeWorkerProfiles.json` 作私有格式，連接 core version、platform contract、backend kind 與精確 worker 身分；不得讓可編輯 registry 自動信任任意 executable。非 primary worker 也需閉集簽署；沒有對應 worker profile 的版本不能啟動依賴該平台的配置。原公開 CoreAPI／XPC API 與 DB schema 不變。完整綁定由 B 實作、C 配合 profile／封裝、A 整合；目前是設計決定，尚非產品證據。

後續共用接口補充：`NativeAppVersions` 既有 actual／basis／rollback 以 `worker.executableSHA256 == composition.manifest.coreSHA256` 判定，僅適用官方 executable。B 單一負責 private backend binding，保留實際 PID／execution generation／instance／SHA／CDHash 的原義，再以 sealed worker profile 及組合 digest 連接核心來源；C 的兩版 executable 證據不得冒充 native worker 整合。此風險已同步 B／C，由 A 最終合併相依 guard。

A1 最終 candidate-3 的資料保護／單來源合併子流程已有直接結果，選擇器流程仍發生 SIGSEGV，未通過且由 A 修復。T0 已看三張同 App 自身 bitmap，保留長說明截斷及技術分類名的可讀性限制；receipt 的 page／surface 通用標籤錯標已請 A 另附訂正對照，原圖及原 receipt 不覆寫，也不冒充實體 Desktop。

A 的預留 child 活躍額度 1 可先行承作 `A-Logbook-Core`，限 `.build/full-v3-gui-1/logbook-worker/`，不得寫 A staging／root／其他包。先核對原 mapping child 已結束及實際 spawn 請求 Sol／max／fork none，再優先續用原 handle；未確認不反覆建新 agent。子包新增私有持久事件儲存、寫盤前遮罩、關聯及來源、讀回／搜尋／匯出接口、損壞尾與容量／IO 失敗處理；不改公開 ProductEvent 或 DB schema。以自建非機密材料測試；預設轮替建立不覆蓋的新 segment，既有日誌不自動刪除，容量滿明確停止持久寫入並回報計數。A 負責審查子成果及稍後 GUI／核心／腳本事件接線；子包通過不能代表 P2 全流程完成。T0＋A／B／C＋此 child 活躍上限 5，B／C child 0。實際 child 續派與設定觀察待 A 回讀。


### A1 部分交付、C2 來源接受及 A2 調度

T0 接受 A1 candidate-7 的**資料保護、單一來源合併、選擇器取消與正常退出**子成果；A1 及完整 P1 仍未完成。[驗證狀態](../evidence/full-v3-gui-1/verification-candidate-7.json)、[來源回讀](../evidence/full-v3-gui-1/source-review-candidate-7.json)及[保護範圍](../evidence/full-v3-gui-1/final-protection-candidate-7.json)綁定 App SHA-256 `efb5f01dbcce0f68b7efcb7339d07cbdb6551824b7994283bb2a1de0c36252fa`。T0 核對 22 個變更／新增 frozen 來源、同版 App、兩份成功收據及四個圖像 pins，直接檢視其中三張資料／合併圖像，抽查資料操作前後身分防護與 package 契約差異。兩輪共有 28 個 check 記錄、21 個明確 PASS 條目，不能換算完整能力通過比例。

最終資料流程涵蓋公開資產、備份／還原的取消、未保存輸入、非覆寫、非同步輸入變更、錯誤密碼與恢復衝突，以及還原新副本保存重開；單來源 merge 由普通控制項啟動固定 CLI 並回讀。程序退出採用各自 launcher、正常 Quit 收據與自有 PID 清理記錄。737 個來源凍結於 `.build/full-v3-gui-1/final-source-candidate-7`，730 個基線來源與 15 個 root WIP 原件另存保留；worker 核對 6,965 個受保護原件及已安裝 App 的 107 個檔案無變動，未讀取已安裝使用者資料。

原始 SIGSEGV 與後續三條程式事件驅動失敗保留。`@Sendable` continuation 回呼修訂後取消／退出未再崩潰，但未取得選擇器真 `.OK＋URL`；不宣稱完整修復或真 Desktop 點擊成功。多來源合併、全部欄位／分支、原 7,438 個未測 occurrence、可讀性及 81 列必要能力仍保留原狀態。最終圖像已有實際頁名、PID／window owner 對照；長說明截斷與技術分類名仍是 P1 可讀性待修項。腳本 WIP 僅完成合併、編譯與普通 UI 停用保護，P5 未完成。

C2 的**官方 1.14.1 來源取得**已獨立接受，完整版本切換包尚未接受。T0 抽核 tag commit `1ac1a339cb1223e9c70eae14c44411c75033c02d`、Git tree、官方 archive checksum、實際 executable、七個主要 Go 來源／依賴檔、三份 probe 輸出與 schema 身分；詳見[覆核記錄](../../.backups/full-function-replan-20261009T011018Z/revision-4/C2-source-acquisition-T0.json)。schema bytes 與 1.14.2 相同是独立生成結果，不代表可混用其他來源、依賴、catalog 或 worker。B 可唯讀使用 `.build/full-v3-versions-1/official/1.14.1/upstream`，以各版精確依賴建置對應 worker。來源刻意排除私鑰／疑似材料及非必要測試，來源接受不等同完整 upstream build 或產品版本能力已通過。

A 接續 A2／P2，唯一新寫入 `.build/full-v3-observation-1/` 及 `docs/evidence/full-v3-observation-1/`，從 A1 matching frozen source 複製，完成持久 Logbook、普通核心控制、診斷输出保存重開及相同核心 instance 的 loopback／故障恢復。B 的平台 parent／worker 身分仍由 B 專責，A 先驗既有 official executable；待 B 接受後才另驗整合。A 自行验收 Logbook child 後合併，原 child 仍只寫 `.build/full-v3-gui-1/logbook-worker/`。A 已回讀原 spawn 請求為 Sol／max／fork none，沿用 `01a11e41-f16b-75a0-b55d-428051080806`；請求被接受不代表實際模型欄位已觀察。T0＋A／B／C＋child 額度仍為 5，B／C child 0。

GUI 共用資源由 T0 調度：A1 已正常退出並釋出，C2 現持有下一個 Native AppKit／keyWindow／選擇器獨佔驗收時段。A2 先實作及非 GUI 驗證，普通視窗測試前回報 ready 並等 T0 交回時段；B 及 Logbook child 無 UI。只有互相干擾的 GUI 操作串行，其餘已授權工作持續並行。上述調度不解除私鑰、真安裝、helper／TUN 或系統網路寫入邊界。


A2／B1b 介面補充：既有 official executable 回條未傳遞真 kernel execution generation，A2 先保留 unknown，不用文件 draftGeneration 或自製 UUID 代替。B 為 process／backend 身分唯一契約 writer，負責官方 executable 與 worker 的 private execution binding，傳遞實際 executionVersion、startedAt、bootID；A 待固定包接受後合併至日誌與版本流程，公開 CoreAPI／ProcessExecutionObservation 契約保持。

B 目前 1.14.2 worker 依本地修正版來源建置，故只綁 `local-corrected-1`；C2 的兩版官方 executable 證據保持各自身分，不能替官方組合放行修正版 worker。兩版 platform worker 的可用性及 upstream 問題仍需精確證據，不能藉改分類省略原必要相依。T0 對照固定 sing-tun 的 Darwin monitor 後指出：UP＋GATEWAY 及允許 scoped route 有來源支持，但 unscoped 優先、唯一 scoped fallback、多候選 unknown、IPv6 fallback 是新 adapter 的明示判定，不能整體冒稱 upstream 行為。B 已收到分支 fixture 與 provenance 修正要求；真切網、共存與系統效果仍在 P7。

A 回報 Logbook child 的 Swift 6 正式來源及 25 組元件 fixtures 通過，正在自行驗收；這不代表 A2 整合／GUI 通過。T0 授權 A 在凍結及驗收後續用同一 child 做 `P5-Automation-Core`，新唯一寫入 `.build/full-v3-observation-1/automation-worker/`，原 Logbook 子包保持凍結。範圍是既有 Cron／NetworkState 能力的私有原生協調契約、明確啟用、事件類型、三態條件、2 秒穩定、30 秒可選就緒、single-flight／取消 join、重啟不重播、Panel 子選單到期及訂閱預設，不啟動真 worker／HTTP／通知／系統網路／GUI。A 負責驗收並待正式 P5 再整合；此條是調度授權，實際續派待 A 回讀，總額度與單一寫入界線不變。


### B1b 恢復責任覆核與 C3 官方依賴準備

T0 對 B1b 的 parent／worker 實作覆核發現：TUN 啟動及 reconcile 失敗後，原 claim 仍可能為 UNKNOWN，但沒有 worker handle 的 query／stop 會誤報 idle 或清理完成。B 已接回修復，須以 runtime owner 範圍觀察、原 session／generation 的停止恢復證據及錯誤身分拒絕驗證後才凍結；既有 loopback／同 Box／回收測試不能代替此缺口。B1b 目前未接受，A 不合併未凍結契約。

平台回呼的完整 payload 及授權拒絕入口，不代表系統效果後端已實作。B1b 的 `ProcessPlatformOptions`、`ClearDNSCache`、`CreateBridge`、`OpenShellSession`、通知相關分支仍有 `authorizedEffectProducerNotIntegrated`。後續 B1c 必須按固定原生來源及 macOS 範圍區分原生 fallback、平台不適用、尚未實作與僅缺實機驗證，實作必要後端及失敗恢復；不能把程式缺口統一移至 P7，亦不能把其他平台欄位擴為 macOS 新需求。B1c 的實際派工待 B1b 有界包接受後進行。

C2 已回報官方 1.14.1／1.14.2 雙向 check／start／loopback／stop／重開及成組回滾證據，T0 尚待固定交付核對；必要原生選擇器 `.OK＋URL` 仍未驗證。C 已依 T0 要求停止同路徑重試，繼續獨立負例與失敗補償，選擇器必要項保留。GUI 時段仍屬 C，須正常退出及自有程序回讀後才交 A2。

已向 C 發送後續 C3 有界包：C2 凍結後，先在 `.build/full-v3-official-workers-1/` 與 `docs/evidence/full-v3-official-workers-1/` 取得及核實两版精確原始依賴，保持來源／checksum／私鑰排除及版本隔離，不改 root Vendor／全域 cache。B 的 [official-worker-readiness](../evidence/full-v3-platform-2/official-worker-readiness.json)目前只證明原始依賴尚缺，不足以判定 upstream 不相容。編譯及執行兩版 worker 的第二部分仍须等 T0 提供已接受 B1b 的固定來源身分；真正 adapter 不相容交 B 修復。C1／C2 保持凍結，C child 0，不新增 chat、Goal 或排程。此為條件派工，尚未宣稱 C3 已開始或通過。


### B1b 有界接受、B1c 開發與 A2 結果保存修正

T0 已接受 B1b **唯讀平台 producer、private parent／worker 與核心責任恢復包**，尚非完整 P3。[固定交付](../evidence/full-v3-platform-2/freeze.json)、[回讀](../evidence/full-v3-platform-2/final-readback.json)及 [T0 核對](../../.backups/full-function-replan-20261009T011018Z/revision-8/B1b-T0-review.json)對應 26 個修改／新增、24 個 Go 來源及 400 個 Swift 來源；四份 Go 檢查、Swift build／parent 使用相同來源。Go source set `7d45aedbd875bc4634794c5c8fa8c1678efb16c4c0a8efc0f59af295eaecadb4`，Swift source set `ae4a882470d4f7e5dbe744c4eb5981160d781d178a0d3bd2dd665153b2fb5ce0`；隔離 worker SHA-256 `c60b9806051369556d1a48cfcc1a5baac1cc51b75ddd0e68dfd3b5f54665e661`，證據清單 SHA-256 `46378b350b6aec526fcab1f6867311084f6b0fdecf39095804e6b6a75a34b769`。

28 個 Go 主測試及 8 個子情境在普通／race 檢查通過，vet／build 通過；修正後 Swift parent 的真 fd3、loopback TCP、同 Box／獨立 cold Box、官方與 native 互斥及回收有直接證據。另 18 個注入 owner recovery 情境證明無 worker handle 的 UNKNOWN、錯誤 session／generation、其他 owner 隔離、shutdown／terminate 失敗及原 owner 後續恢復。這 18 項不是實際 helper／TUN；native 的 forced／unknown exit 66 仍保留，不能宣稱核心內部 Close 全部乾淨。T0 抽查了相應斷言及修正來源，未重跑全面測試。

B1b 凍結後，B 接 B1c：唯一新寫入 `.build/full-v3-platform-3/`、`docs/evidence/full-v3-platform-3/`，沿用 Sol／max、child 0。按固定來源核實 34 callback／46 Options 的 macOS scope／native fallback／必要效果，補完整原生配置及資產 admission、必要介面與 foreign connection owner、platform settings／DNS／notification／shell／bridge／raw TUN producer、精確 parent／broker 授權與回收。只允許隔離及可注入後端驗證，實際系統效果仍不執行；私鑰、公開 API、DB schema 及原件保持保護。原七 partial／StringBox unknown 須按選定 direct Go 路徑查證，不任意裁減亦不把其他平台符號猜成 macOS 新需求。

B1c 另須明示普通候選的 ad-hoc 唯讀／loopback 信任模式，保持 exact seal／compiled pins／受核定候選路徑；不能用 fixture=true 冒充普通產品，也不以使用者尚未簽署擋住無特權功能。高權限 effect grant 仍須受保護安裝、精確對端及個別授權，development／ad-hoc 不互相降級。B 為 backend 私有契約 writer，C 封裝及 A 產品整合需採同一固定版本。

A 可按 B1b [逐檔整合契約](../evidence/full-v3-platform-2/integration-contract.md)合併已接受的 optional execution／backend binding、core responsibility 與必要依賴，保護自身 WIP，不整批覆蓋 stage；A2 真 official execution generation、錯誤原因及恢復顯示须在同版 ordinary App 驗證。完整 native backend 啟用仍待 B1c／對應版本 profile；B1b 的有限 loopback admission 不代替完整產品。C3 的兩版 worker baseline build 現可採上述接受來源，但需先凍結 C2 並取得精確原始依賴；真正 adapter 差異交 B。

T0 另拒絕把全欄位／值遮罩 shape 當作 P2「輸出可保存重開」通過。A 已確認既有完整結果只有當次工作身分，退出後不能直接恢復；正沿用既有加密與安全檔案 API 補明確保存／解鎖重開，以及可讀診斷值、具體原因與恢復結果。一般自動 Logbook 維持安全 typed whitelist，完整內容與私鑰類輸出不能自動進一般記錄。A2 尚未接受，GUI 仍由 C2 持有至退出回讀；三個 T1 及 A 的 1 個 child 預留上限仍為 5。


A 的 child 額度仍為 1。已發送條件續派：由 A 驗收並凍結 `P5-Automation-Core` 後，續用同一已核對 Sol／max／fork none handle 準備 `P1-Field-Cases`，唯一新寫入 `.build/full-v3-observation-1/field-cases-worker/`，原 Logbook／Automation 子包保持唯讀。不新建 chat 或反覆 spawn。範圍是把固定 U／M／B、來源／schema 與原 7,438 未測 occurrence 轉成有穩定能力 ID、前置分支、普通 GUI 入口、建立／修改／清除／重開預期、清單／鍵值／引用步驟的可執行用例資料，供後續 P1 實作及 GUI 覆蓋；不能以案例產生、代表欄位或 validator 通過宣稱 GUI 全覆蓋。既有 72 類／144 輪基本結果保留，私鑰及外部／實機材料不操作。A 驗收子包後才交 T0 固定版本，後續由 C 承作 P1 的設計尚待正式派發；本條不代表此 child 已續派或 P1 已通過。

C2 後續發現進階 inspector 分支控制被裁切，已要求保留 field/context、視窗尺寸、畫面及 driver／產品原因分類；改用合法目錄／型別表單完成版本狀態保護，不抵銷原入口的 P1 可操作性缺口。C2 不額外重寫整個介面，GUI lease 仍待正常退出及自有程序回讀後交 A2。


### C2 有界接受、GUI 交接及 C2b 恢復驗收

T0 接受 C2 **官方版本成組切換及部分資料保護子成果**，完整 P4 仍未通過。[凍結清單](../evidence/full-v3-versions-1/artifact-manifest.json) SHA-256 `f10090932044d2dda90edbec9ac5da346ffa38648672740f52edcf9178b5107b`，ordinary candidate-10 App `909d858898d550dd080262e53333de5d6822163e9da898ca25b76115a063e4ef`、agent `f502b649a477cd1113eae4e0dd6fd676e7639fb745c9beea98b532a82a242100`。T0 實讀核對 29 個修改／新增核心來源、183 bundle、22 evidence、71 full-run 與 26 negative-run evidence pins，抽讀 context migration、selection journal、選用／回讀／恢復及負例斷言，實際檢視版本預覽、非空 HTTP／TLS 編輯及回復版本頁三張圖；覆核明細見[本輪記錄](../../.backups/full-function-replan-20261009T011018Z/revision-10/C2-T0-review.json)。

同一 ordinary App 完成降版、重開 1.14.1、升版、重開 1.14.2、完整基準回復新副本及再重開 1.14.1 六階段；每階段保留官方核心 check／start／API version／loopback／stop／重開證據。非空 HTTP／TLS 分支及未提交輸入由正常控制項保存，跨版表單 context 以完整欄位映射遷移。負例有 21 個具體 PASS，但整個 negative run 仍為 `success=false`，因必要選擇器 `.OK＋URL` 未驗證；不以略過該項改報全通過。測試透過 App 自身 NSControl／程式事件，並非實體 Desktop 人工點擊證明。

必要未驗證仍包括 V02 對應官方 worker／全部來源 consumer、V03 選擇器確認、V05 基準或 ACK 後外部資產／偏好物理變更、V06 missing worker profile、V07 未知 ACK／manual rollback 失敗補償、V08 兩版 installer／updater／使用者真開發簽署。failed-start 未 published worker 時目前具 owner ACK 與最終自有程序回讀，未直接證明每個失敗 child PID 的 join；最終整合 B1b 後須重驗，不能被 C2 舊 owner 實作覆蓋。原 inspector 裁切仍屬 P1 缺口。

C2 已正常退出並以 [GUI 釋出記錄](../evidence/full-v3-versions-1/GUI-lease-release.json)確認自有程序無殘留，GUI lease 已交 A2。proxy／DNS bytes 相同；route snapshot 不同保留，不宣稱全系統路由完全未變。A2 正進行新增持久 Logbook／完整加密輸出及真 execution binding 的普通視窗驗證；C3 已開始兩版精確官方依賴與 worker 編譯，非 GUI 可並行。

C3 固定來源／編譯結論後，C 接條件已授權 C2b，唯一新寫入 `.build/full-v3-versions-2/`、`docs/evidence/full-v3-versions-2/`。先完成可隔離的 V05 外部後續變更保護及 V07 真提交後丟失 ACK／query reconcile、錯誤 operation／generation／context、未保存輸入、manual rollback 與其補償失敗／UNKNOWN 的實作及驗證；故障注入與真程序證據分列，較新資產／偏好不被回復覆蓋。原 C1／C2／C3 凍結，backend 私有共用契約由 B 單一維護，A 是唯一最終整合者。C2b GUI 待 ready 回報後由 T0 調度，不搶 A2 時段；child 0，不新增對話或變更模型。P1 全欄位工作另包派發，必要項不移除亦不統一推至 P7。

### C3 官方來源／編譯接受及 worker 身分修正

T0 接受 C3 **兩個官方版本的精確來源及固定 tags 編譯基線**；兩個官方 NativeCoreWorker runtime 仍未通過。[交接](../evidence/full-v3-official-workers-1/handoff.md)、[來源清單](../evidence/full-v3-official-workers-1/official-source-manifest.json) SHA-256 `b93590c73dde5894c85f0d253254a3c631d8ca1d13e336415c916d17e9416b6e`、[凍結清單](../evidence/full-v3-official-workers-1/artifact-manifest.json) `346203ac960aa057a8d7ea66d96415b59bd0de6b5ce2f039bbade2c5b0c82068` 已固定。T0 實讀每版 4,690／4,691 個 compiler-selected input pins、各 124 個 dependency module 的 go.mod 與 patch=none、六份 build／compile-only／metadata 收據及兩個 binary，共 5,932 個不重複直接 pins 相符；三類 source-set digest 重算相符，並抽讀 production authority 與 fd3 hello／shutdown／own wait 斷言。[T0 核對](../../.backups/full-function-replan-20261009T011018Z/revision-11/C3-T0-review.json)保留範圍。

原始 1.14.1／1.14.2 均以既定完整 tags build 通過，未觀察到 Darwin 缺包或 adapter API 編譯不相容。`go test -run=^$` 執行零個 testcase，只算 compile-only。1.14.1 真 child 回報錯誤的 1.14.2 CoreCommit，必要 metadata 項為未通過；1.14.2 的 version／commit 相符，但 diagnostic caller 的 composition echo 不證明正式 profile authority。兩次診斷均無建立 Box，子程序由原 parent 正常 shutdown／wait；live Box／loopback／產品 loader 仍待 B1c 接線。

來源取得保留 198 組精確 module metadata 的 go.mod h1 對照、已接受 production pins 與固定 Git blob authority；未重算 whole-module zip h1，不將 production subset digest 冒充整個 archive 校驗。Go 1.26.7 與官方 release build 1.26.8 的差異明列，標準庫未逐檔 pin，固定 toolchain binary／版本。私鑰及測試材料排除，唯一必要公共 CA PEM 按既定精確身分保留。

已解除 B1c 的官方來源相依：B 可唯讀使用 C3 cores／dependencies／variants，於自身新副本生成封閉的 per-build metadata、精確 parent／profile authority 並重驗；不能寫 C3、改稱 corrected 為 official 或採 wire／linker 自報身分。B 的 `native-worker-build-2` 設計已接受，但實作仍須固定來源、compiled wire metadata／parent／profile 與正負例後才能合併。C3 保持凍結，C 已獲准接 C2b 的非 GUI V05／V07 工作。

A2 最新 GUI fresh 流程仍未通過：沙箱 WindowServer 註冊中止與後續保存入口失敗均保存。T0 另讀回 candidate-2-loopback 為 `fixtureMode=true`、沒有 sealed composition registry，因此只接受其受控補充範圍，不能以普通 NSWindow 代替正式 runtime。A 已收到修正要求：保留故障注入證據，另以 `fixtureMode=false`、精確官方 composition 的 ordinary candidate 驗核心、真 execution binding、Logbook 及完整加密輸出跨程序保存重開；可最小移植已接受 C2 封裝／registry，保護 A／B1b 改動。A2 未凍結；GUI lease 仍屬 A。A3／P5 的下一包設計已送 A，須等 A2 固定並經 T0 接受才啟動，不能因已備妥 Automation 子元件宣稱 P5 已接線。

### 欄位用例凍結與 A2 真失敗子程序缺口

A 已獨立接受並凍結 [P1-Field-Cases 資料準備包](../evidence/full-v3-observation-1/P1-Field-Cases-parent-accepted.json)：37 份交付檔案相符，父代理副本的 12 項資料檢查通過、17 個非法突變全部拒絕；source manifest `8f93726274dab03bbf55e757d06eb31cc2fe7d7057686ad4809515faa02d0a71`、handoff `91f5d248a6748b309754a47d78a616cb0cfac23750a7b5db32da09dc22b69091`。14,623 個規劃案例的 GUI 結果全部 UNKNOWN，沒有執行核心。7,438 原欄位缺口、3,317 分支及 3,868 容器／引用案例保持各自來源；2,429 原欄位尚無可用 value witness、2,068 residual 尚未指派，3,202 outside-context 列與前述集合重疊，不加總為新分母。257 個保守 protected-value 標記不表示全部都是私鑰，後續可用明確不含私鑰的合成憑證／公開資源驗證表單，真私鑰仍不操作。

C4／P1 下一包設計已交 C，預定新範圍 `.build/full-v3-fields-1/`、`docs/evidence/full-v3-fields-1/`，但須等 C2b 凍結並經 T0 接受才啟動。以固定案例及來源 decoder 補合法輸入、完整型別／分支／容器／引用與 inspector 可見性，每個 occurrence 都需普通控制項及保存重開證據；共享機制可批次驅動，不能把一個 TLS／dialer 結果外推全部。既有 C16 基本 72／144 結果不重跑充作新增覆蓋，固定 U／M／B 及 macOS 範圍不因未知而裁減。

A 已依條件授權續用同一 child 承作 `P5-Network-Observation`，唯一新寫入 `.build/full-v3-observation-1/network-observer-worker/`；舊 Logbook／Automation／FieldCases 凍結。範圍為既有 NWPath／SystemConfiguration 的私有來源適配，產生一致快照、事件來源及生命週期，區分 physical、具自身 mutation 證據的 self-change 與 unknown；不猜測全部 utun 為自身，不觸發 Wi-Fi 授權提示，不修改公開 API。A 負責子包驗收與 A3 後續整合；T0＋A／B／C＋同一 child 仍最多 5 個活躍額度。

A2 ordinary candidate-6 已使用 `fixtureMode=false` 及 sealed official composition；App `873f9791e821e0e14f9cf73b7f3246da375011625f15c55d8b55ef107bfe2ccc` 的真 occupied-listener apply 回報 startFailed，並於新 instance 恢復原配置，但未 ready 子程序的 PID／actual wait-reap 回條遺失，必要項仍未通過。具體 [失敗缺口](../evidence/full-v3-observation-1/B1b-ordinary-failed-child-gap-1.md)及 [來源／回條 pins](../evidence/full-v3-observation-1/B1b-ordinary-failed-child-gap-1.json)已交 B。恢復後 worker 或所有已回報 PID 最終不存在，不能替代 missing failed child 自身證據。B 為共用私有契約唯一 writer，須先提供可固定覆核的最小修訂，保留曾 spawn 但未 ready 的自身身分、wait/reap、reader join／FD close，以及未回收時的責任；A 待 T0 接受後再合併。

A2 另外修正成功 check 被誤認為 recovery 及第二次 tools close 的 App 狀態；unknown／無 handle／錯誤 session、instance、generation／未回收舊 child 仍阻擋。保留結果供閱讀不代表有效 admission，只有已確認的 close ACK 才可消除重複 close。普通關窗、Quit、新 PID 解鎖重開及失敗子程序回收分別驗證，A2 仍未凍結。C2b 已開始無視窗、真 XPC owner 的資料保護／未知 ACK 驗證；工具沙箱造成的首輪連線失敗保留，解除該限制後基線 shutdown／join 通過，未當作 GUI 驗收。GUI lease 仍由 A2 持有。

### A2 保存子成果接受、必要修復及 GUI 交接

T0 已接受 A2 candidate-8 的**獨立保存與觀察子成果**，完整 A2／P2 仍未通過。[固定部分交付](../evidence/full-v3-observation-1/A2-partial-review-candidate-8.json)、[756 個來源凍結](../evidence/full-v3-observation-1/source-freeze-candidate-8.json)及 [T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-13/A2-T0-review.json)綁定普通 App SHA-256 `0694b8be3218a4595c035fef2765bad2d6f6412298260af341f6b05da5be1535`、official 1.14.2、`fixtureMode=false` 及 sealed composition。T0 實讀核對 65 個 pins，含 39 個修改／新增來源、三個封裝 executable、來源及運行收據與九個圖像；356 compiled source pins 對 frozen 相符，抽讀原生控制項與跨程序重開斷言並直接看三張圖。

普通 App PID 21112 實際保存完整 1,104-byte 格式化配置及 37-byte UUID 結果，正常 Quit 後 PID 21248 解鎖原內容、工作身分及 SHA，密碼欄清空，未重送工具或啟動核心；110 個先前事件 ID 與可讀原生診斷保留。關閉視窗再重開的已觀察案例保留同一核心 instance；兩次 `applicationWillTerminate` 回條及已回報自有程序 join 相符。這是程式驅動普通 NSControl 的結果，實體 Desktop 輸入仍未驗證；技術術語較多的畫面不構成整體易用性通過。22＋4 個無視窗合成檢查、18 個 owner 注入情境與真正普通流程分列。

T0 源碼覆核另確認 candidate-8 的 [owned witness guard 必要缺口](../evidence/full-v3-observation-1/A2-owned-witness-guard-gap-candidate-8.json)：witness 沒保存 executionVersion，alive 路徑未全面要求 fresh kernel binding，同一 instance 的 check 路徑亦未比對原 executionVersion。已觀察流程的 binding 正確不能抵銷這項未通過。A 正在新 revision 補完整 witness、錯誤／缺失／retired binding 及變更身分拒絕，candidate-8 保持凍結；B 私有共用契約不由 A 改寫。

B 的 [startup-cleanup 第一版](../evidence/full-v3-platform-3/startup-cleanup-partial-1.json)經覆核尚未接受：未 spawn 不等同預先開啟的 pipe／目錄 FD／spawn 資源已確認釋放；清理 UNKNOWN 必須保留責任並阻擋替代核心，TUN reconcile 亦不得略過新增 FD 條件。B 已接回第二版及故障注入驗證，第一版保留。第一版的三個 profile 迴圈實際同用 official 1.14.2 executable，僅證明該版生命週期重複三次，不是三版官方 CLI 驗收。

A2 已用 [GUI 釋出記錄](../evidence/full-v3-observation-1/GUI-lease-release-candidate-8.json)交回時段；已知 9 個 App PID／31 個 child PID 回讀無殘留、最後兩次正常退出，proxy／DNS／default-route 快照相同。candidate-6 未發布失敗 child 的身分缺口仍 UNKNOWN，不能由這份彙總清理消除。T0 已將唯一 GUI lease 交 C2b，A／B／child 不得搶同一視窗資源。

A 完成並凍結當前私有 guard 的非 GUI 修訂後，可正式開始 A3／P5 的獨立非 GUI 開發，唯一新寫入 `.build/full-v3-automation-1/`、`docs/evidence/full-v3-automation-1/`。自行驗收固定 Network Observation 子包後，整合既接受的 Automation Core、事件／排程／broker；先前 A3 全部必要要求不變。A2 未通過項仍留在整合候選補验，不能藉此調度視為結案；B 第二版接受前不合併，普通 GUI 回歸待 T0 重新分配。A 仍為最終整合者，C2b 及後續 C4 相依與受保護邊界保持。


### 啟動清理第二版有界接受

T0 已接受 [startup-cleanup-2](../evidence/full-v3-platform-3/startup-cleanup-partial-2.json)，SHA-256 `9eec043f4dbebaaf2eb5845e85f332d543a142b5582190065831233d4fb4c04e`；完整 B1c／P3 仍未通過。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-13/B-r2-T0-acceptance.json)與 [pins 對照](../../.backups/full-function-replan-20261009T011018Z/revision-13/B-r2-pin-review.json)包含 19 個直接 pins，7 個固定交付來源均與 404 個同次建置 inputs 對照相符，建置前後無來源變更；原始 stdout、收據及交付 result 相同，編譯與測試 exit 0。T0 直接閱讀 constructor／preparation／claim／owner 的恢復路徑及對應斷言，另保存匹配的測試源碼覆核副本。

第二版逐項記錄實際 pipe／目錄 FD／spawn actions／attributes 的取得與 close／destroy 結果；尚未 spawn 不會偽造 own-wait 或 reader join。三個準備故障案例包含四個 pipe FD、五個 FD 加兩個 spawn 資源，以及明確未執行 close 的注入情境；未知時原 claim 保留，外部 owner 或錯誤 session 不能釋放，原 owner 後續可關閉確定仍持有的 FD。真實 close／destroy 錯誤保持 UNKNOWN，不依可能重用的 FD 號碼重試。普通 stop 與 TUN reconcile 共用資源條件；這部分僅源碼與隔離反例證據，沒有真 TUN 驗收。

官方 1.14.2 佔埠啟動失敗子程序 PID 25259／executionVersion 1090036 有自身 retired binding、own-wait、reader join 與 FD 結果；恢復程序 PID 25264／executionVersion 1090046 為不同 instance，另行停止回收，最後兩 PID 查讀不存在。保留 18 個既有 owner 恢復注入案例。第一版三個 profile 迴圈同用 1.14.2 的界線已有訂正，未冒稱三版 CLI 通過。

A 已獲准以固定七檔 diff 逐 hunk 合併，保留自己的腳本及觀察 WIP，原 candidate-8、B 第一及第二版保持凍結。普通 App 的佔埠失敗、獨立恢復、失敗子程序持久保存及新 PID 重開仍須合併後驗證，GUI lease 仍屬 C2b。T0 另指出既有 `NativeRuntimeOwner.view` 在 apply 前捕捉 executionBinding，直接 start／restore 最終回條可能仍是 nil 或舊 worker binding；B 已接回另做修訂。A 不可因此放寬新 guard，真正匹配的新核心回條或有操作關聯的認證 query 必須驗清楚。

下一個欄位用例子包已向 C 提供設計：先补 2,429 個尚無可用輸入的原欄位用例及 2,068 residual context 對應，固定來源、合法分支與 stable ID，不執行 GUI／core，也不把資料準備當覆蓋。這 1 個活躍額度尚須確認 A 的 Network Observation child 已完成且不續派才可正式轉交；C 目前 child 0，尚未授權啟動，總額度上限不變。


### 核心身分第四版與介面 guard 修正接受

T0 已接受 [owner-binding-4](../evidence/full-v3-platform-3/owner-binding-partial-4.json) 的私有回條修正，SHA-256 `e405e20e383054ed11f6f93b82bd5e2a45073e4e16a3c90ca96f91380a8c2f1a`；[整合說明](../evidence/full-v3-platform-3/owner-binding-integration-4.md)列出相對已接受 r2 的三檔增量。worker、priorWorker、currentWorker 各自配對 execution binding，歷史操作不借用目前 child 的證據；已無 matching handle 的歷史 alive 回條保持 UNKNOWN。r3 的 replay 回條曾帶著舊 coreResponsibility，已明確退回並保存，r4 在同一回條出口取得原 owner 的目前責任。

[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-15/B-r4-T0-acceptance.json)核對 14 個直接 pins、404 個 matching build inputs、原始結果與八個案例斷言；來源於建置及測試間無變更。真 official 1.14.2 child 的 start、replacement、佔埠失敗後 restore、query、historical replay、shutdown 及 shutdown 後 replay 通過，每份回條 claim 均與原 arbiter 的實際 instance／generation／state 比對；最後四個 child PID 回讀不存在。這仍是同程序 owner 的普通 admission 測試，未證明真 XPC、App GUI 或系統接管，完整 B1c／P3 未通過。

T0 亦接受 [A2 core-guard revision 9](../evidence/full-v3-observation-1/A2-core-guard-headless-revision-9.json)，SHA-256 `8e873b57c652f231f01c0a4e5a58efa598df6237457e346565a129054dd5bbe4`。先在舊程式重現五個失敗，再以固定新來源完成 55 個合成案例，47 個應拒絕、8 個應允許，另有 23 個 fresh 與 4 個 reopen 檢查。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-15/A-r9-T0-acceptance.json)核對 13 個直接 pins、356 個 compiled source pins 及完整 guard 關鍵路徑；未建立 NSApplication、未執行真核心，不能當作普通 GUI 回歸。

A3 已從固定 revision 9 建立新隔離來源，依序合併 B r2、r4，保留 A 的腳本／Logbook 修改。r9 仍是單 binding 舊契約；合併須按 r4 各角色配對，容許有正確認證的 current worker 與 UNKNOWN historical worker 並存，同時保留所有當前身分拒絕條件，shutdown 後的歷史回條不得重建已清除責任。普通候選尚須驗證失敗 child 的自身清理、保存／新 PID 重開及 guard；A2／P2 未因此結案。

A 已獨立接受 [Network Observation 子元件](../evidence/full-v3-observation-1/P5-Network-Observation-parent-accepted.json)，40 個父驗收案例通過，固定 source bundle `0b50b8aa5959c45273153d8b096f10e8bd9a9a9e7d55a006ba1993350d55d656`。僅三份正式私有來源待 A3 整合；沒有真 OS monitor 執行，九項實際整合驗證仍 UNKNOWN。父驗收不等同整個 P5 通過。

A 的 Network child 已確認 completed 且不續派，T0 已將唯一 child 額度交 C。C 實際建立 `/root/c4_field_witness`（agent thread `01a11f3d-e3c7-7ba2-a6c5-56f28f76e540`），工具接受 Sol／max／fork none；唯一寫入 `.build/full-v3-fields-1/field-witness-worker/`，只補固定來源／schema 的合法輸入及 context，不執行 GUI、core、系統網路或私鑰操作。活躍上限維持 T0＋A／B／C＋C child＝5；C 負責子包驗收，C4 App 實作仍待 C2b 接受。

C2b 繼續持有唯一 GUI lease。版本 UNKNOWN 復原及普通 Quit 已有工作中結果；補償恢復按鈕的重驗仍在進行，尚無固定完整交付，不能宣稱 V05／V07 或 P4 已通過。


### 平台 scope-1、C2b 子成果接受與下一包

T0 已接受 [B scope-1](../evidence/full-v3-platform-3/scope-1-artifact-manifest.json) 的三個 NativeCoreWorker profile／精確來源及 caller authority／loopback 子結果，固定 manifest `d878193bea94c3004480a251ff7844f3b911eb41e9a211db6de0b0fd10d718cc`。已核對 610 frozen files、100 supporting artifacts、43 changed sources 與三個 catalog executable；[建置及 raw runtime 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-16/B-scope1-build-runtime-review.json)確認七份建置輸入與固定來源相符，六份 fixture／ordinary raw 結果及回條逐值匹配。official 1.14.1／1.14.2 與 local-corrected 的來源、metadata、實際 worker code pins 分開；selected official CLI SHA 與 native worker SHA 是不同物件，各依[整合補件](../evidence/full-v3-platform-3/scope-1-management-addendum-1.md)核對。

完整 B1c／P3 及 native admission **未通過**。T0 源碼審查新發現兩項必要缺口：檔案 log 的 cold check 以 O_EXCL 建立輸出後，同一路徑 live／restart 會碰到既有檔；asset lease close 出錯後過早丟掉 handle，可能令 repeated stop 遺失 UNKNOWN 責任。這是來源覆核發現，尚非修復後 runtime 證據。B1d 已正式開始於 `.build/full-v3-platform-4/`、`docs/evidence/full-v3-platform-4/`，先重現／修復兩項，再完成[既定 protected broker 設計](../evidence/full-v3-platform-3/protected-broker-next-1.md)與 B-P01–B-P09，僅編譯／注入／自建 pipe、socketpair 驗證。scope-1 原件及 r2／r4 固定；修復新包接受前，A 不合併 scope-1 native admission。測試中的 deadline exit 66 不等於 clean Box.Close，共用 arbiter 的官方 CLI 比較只用 1.14.2，不能宣稱三版 CLI runtime 全過。helper 重啟時 PID absent 也不等於原 parent own-wait。

T0 已接受 [C2b candidate9](../evidence/full-v3-versions-2/candidate9-final-validation.json) 的非 GUI 資料保護與恢復子成果，App `3c5101a173b6cff61dc4931b98296db187015690a1522bc6f79785da4caae5cd`。完整 production diff、reply dispatch、isolation／recovery assertions 已實讀；10 個變更來源與 125 App compiled pins 已核對，另核對 131 evidence pins、27 份最終 raw case／request count／owner shutdown 回條及較新檔案實際 bytes。基準或 ACK 後的資產／偏好／source 改變受保護；真 XPC owner 已提交但丟失 ACK 時按原 operation 回讀，補償恢復不重送已確認 apply。詳見[有界接受](../../.backups/full-function-replan-20261009T011018Z/revision-16/C2b-candidate9-bounded-T0-acceptance.json)。

完整 C2b／V05／V07／P4 **未通過**：candidate9 的 WindowServer 圖像擷取失敗，兩個普通恢復控制流程未跑完；不得以舊候選画面代替。兩次 ordinary Command-Q 的實際 termination／owner shutdown／joined guards 已通過，但未公布失敗 child 的 own-reap 仍 UNKNOWN，crash／relaunch 的未知責任持久化仍未驗證。同 App reconnect 不能替代 crash／relaunch。已依[GUI 釋出回條](../evidence/full-v3-versions-2/GUI-lease-release-candidate-9.json)將唯一 GUI lease 交 A；C 不再開普通視窗。正常退出與已知 PID absence 不消除前述缺口。

C4／P1 App 實作已正式放行 C，唯一新寫入 `.build/full-v3-fields-1/`、`docs/evidence/full-v3-fields-1/`，沿用固定 C2b 來源、原能力 ID 與欄位用例。先做無 GUI 的 inspector／全部型別分支與清單、鍵值、引用操作及保存重開，ordinary GUI 待時段；必要 chooser 與裁切缺口保持。欄位子包由 C 父代理完成覆核後接入，來源／schema 見證不算真 Swift editor、官方 decoder 或 GUI 通過。子代理額度是否已釋放須另取 completed／不續派的明確回報；目前不據父驗收結果自行回收或再派。

A 已獲准逐 hunk 整合 C2b，保留自身 r2／r4 guard、Logbook／腳本與觀察資料。T0 另接受 [A3 role guard checkpoint](../evidence/full-v3-automation-1/A3-role-guard-checkpoint-1.json)：365 個 compiled source pins 對固定來源一致，78 個合成案例通過（65 拒絕、13 允許；原 r9 的 55 個保留、新增 23 個角色案例）。[覆核](../../.backups/full-function-replan-20261009T011018Z/revision-16/A3-role-guard-T0-acceptance.json)確認 current／action／prior 各自配對，歷史 UNKNOWN 不借用目前 worker 證據，已確認 shutdown 後的歷史回條不重建責任。此包未讀真 kernel 或啟動核心；普通候選仍須驗自身失敗 child、恢復控制、保存／新 PID 重開與正常 Quit，P2／P5 仍未完成。


### C2b 封存與 C4 官方 decoder 子包啟動

C2b 已完成[固定交接](../evidence/full-v3-versions-2/handoff.md)與[最終封存](../evidence/full-v3-versions-2/completion.json)，completion SHA-256 `d1a014d075657110ef3d08b1e2b70a83246cddb64889087edac3e1e206e13110`，artifact manifest `ee9fa5de78506988320c121de4924171cf31962cd11667e94c0fb5794a8f389e`。T0 核對新增的五個頂層 pins 及逐 hunk [A 合併指引](../evidence/full-v3-versions-2/A-integration-guide.md)，沿用既有 candidate9 來源／raw 有界接受，沒有重跑測試。[封存覆核](../../.backups/full-function-replan-20261009T011018Z/revision-16/C2b-final-seal-T0-review.json)保留完整 C2b 仍未通過的範圍；封存不表示 GUI 缺口已解除。

C 的 field-witness 子代理已明確完成且停止原包，父層接受固定 [parent-acceptance.json](../../.build/full-v3-fields-1/field-witness-parent-review-1/parent-acceptance.json)，SHA-256 `22f9954dda8ce4ee0d40a91bcbc269ab68ebfdae0c0b9c8ab57e86c147b3ee03`。這是 4,497 個原 ID、8,460 個結構化輸入及相關負例的來源／schema 資料準備；原 GUI 結果與官方 decoder 結果仍未驗證，T0 未另行全量重驗此子包。

確認原 child completed／無 active work 後，T0 明確重新分配唯一 child 額度，C 已續用同一已核對 Sol／max handle 啟動獨立 `decoder-witness-worker`，唯一新寫入 `.build/full-v3-fields-1/decoder-witness-worker/`。只讀固定 cases 及 C3 精確官方來源／依賴，以官方 option／custom unmarshal／registry 實際解碼；禁止 Box.New／Start／Close、服務或網路效果、cache DB、GUI及私鑰材料操作。合法 context 無法表達時逐 ID 保留 UNKNOWN，不以來源模型替代官方 decoder、不改分母，也不把 parse 成功算成 runtime 或 GUI 通過。C 父層負責子成果驗收，自己繼續 C4 App／Swift editor／inspector；舊 field-witness／C2b 包保持凍結。C 已回報本樹 parent＋child running；全工作流 T0＋A＋B＋C＋child＝5，沒有新增 agent／chat，GUI lease 仍只有 A。

B1d 已於隔離舊分支重現五個失敗案例，見 [defects-before](../evidence/full-v3-platform-4/defects-before.json)：兩項 lease close-error 責任遺失、cold log 建檔使後續 live 失敗、既有 log 拒絕，以及 no-core close-error 後 repeated Stop 誤報回收。close syscall／lease factory 使用 nil-default 私有注入，原失敗分支保持，沒有真 cache DB 或系統效果。這些是修復前失敗證據，修復後必要驗證仍在進行，完整 native admission 未通過。


### B1d 輸出與回收修復、A3 診斷修復接受

T0 已有界接受 B 的 [admission-fix-1](../evidence/full-v3-platform-4/early-admission-fix-1.json)，SHA-256 `f0ab27ffb99f0ad29d5dca47de8de4f6c6e5749259c64b8e2e8be225ea6f1a90`。[覆核記錄](../../.backups/full-function-replan-20261009T011018Z/revision-17/B1d-admission-fix1-T0-acceptance.json)核對 487 frozen pins、12 檔變更、最終 48 Go／406 Swift 建置輸入，以及 33 regression、17 race、vet 與 parent gate 原始結果。真正 Box 的 cold check 不建立 log；live、stop、restart 保留同一 inode 與既有 bytes，核心使用已持有的 append FD。lease 首次 close 錯誤保留 UNKNOWN，不按可能重用的 FD 號碼重試；未知回收亦保留 parent channel／child／claim，不能憑稍後的假成功清除責任。初始五項 PASS 的 `defects-after` 有兩檔與最終來源不同，只保存為歷史正例；最終接受使用匹配來源的 33／17 案例。

完整 B1d／P3／native admission 仍未通過。actual worker fault channel、修正後三個 profile／worker、constructor 與 temporary FD 責任，以及 protected broker B-P01–B-P09 仍須完成；parent gate 目前是合成 policy 搭配真自建 socket／arbiter，未替代實際 child 的錯誤通道。A 已獲准準備 scope-1 與這份修正的 source 合併，舊 worker binary 不得冒充新來源；完整 native GUI 流程等匹配交付及後續接受。B 繼續既授權 broker 包，child 0，無真 helper／TUN 或 DB 操作。

A3 checkpoint-1 曾有 [恢復身分誤判缺口](../../.backups/full-function-replan-20261009T011018Z/revision-17/A3-startup-persistence-T0-gap-review.json)：缺少或配錯 prior execution binding 時，仍可能顯示「身分已回讀」。原件保持凍結。T0 已有界接受 [startup diagnostic checkpoint-2](../evidence/full-v3-automation-1/A3-startup-diagnostic-checkpoint-2.json)，SHA-256 `d4ad8f7e6c7107c1e011ec7e6799dcc58c73a2b50e06e758f92438b8eb2da403`；[覆核](../../.backups/full-function-replan-20261009T011018Z/revision-18/A3-startup-diagnostic-checkpoint2-T0-acceptance.json)核對 369 matching compiled inputs、固定 binary、六個原始錯誤顯示反例、14 fresh 與另一个 PID 的 14 reopen 結果，原保存檔 device／inode／hash／bytes 不變。

新診斷要求恢復 worker 的完整自身配對證據；缺失、錯配或重新驗證失敗顯示 typed UNKNOWN，child 的 wait／reader／FD 證據各自保留。清理必須對應原 operation／session，合法 replay 保持；舊紀錄透過顯示層降為 UNKNOWN，不改寫歷史。此接受僅是合成 App 保存／重開與顯示文字，未建立 NSApplication 或真 child／XPC；同 binary 內其他 P5 修改亦未因而通過。既有 78 guard 不重跑，普通整合控制、失敗 child、crash／relaunch 未知責任及 P5 仍待驗。

A 繼續 C2 基線、C2b 與自身 P5 的逐 hunk 整合，保留唯一 GUI lease；C 繼續 C4 表單／inspector 與實際 Swift editor 驗證，其 child 執行官方 decoder 見證。全工作流額度與受保護範圍不變。


### C4 官方 decoder 父驗收與 Panel 子包續接

C 已完成 [decoder 父驗收](../../.build/full-v3-fields-1/parent-app-1/decoder-parent-review-1/parent-acceptance.json)，SHA-256 `0ba7ee022b007de504e5e0c7b3475be4d4d66f40a10ebdae99657e3b908f90d9`。父層核對 1,738 封存檔、1,460 compiler-selected source closure，並獨立重播 13,038 次官方解碼呼叫。T0 的[限定交接核對](../../.backups/full-function-replan-20261009T011018Z/revision-19/C4-decoder-parent-chain-T0-review.json)核對五個頂層 pins、四份 matching harness／own-wait receipts、12 個原始 bytes pins 與 request 數，沒有重做 child 全面驗收或重跑 decoder。

原分母保留 4,497 IDs、8,460 原輸入文檔：8,124 `DECODER_ACCEPT`、336 `DECODER_REJECT`、0 panic。另有 129 protected 與 96 source-only IDs 本來沒有 root document，逐 ID 未執行／UNKNOWN，沒有材料送入。332 個補充完整上下文的接受變體不覆蓋原拒絕；四個 fallback_delay 變體仍遭拒，35 個空 domain_resolver 接受結果反駁原預期，而非空缺 server 的後續 35 個皆拒絕。詳見[封存交接與來源反證](../../.build/full-v3-fields-1/decoder-witness-worker/handoff.md)。這是官方 1.14.2 固定來源的真 options decoder，使用本機 Go 1.26.7；release 為 Go 1.26.8，未宣稱 binary 等價。constructor／resource／runtime／macOS／GUI 仍 UNKNOWN，私鑰及 control-wrap 材料未執行。

C child 已明確 completed、封存且無 followup；父層不再續派，C 額度為 0。T0 將唯一 child 活躍額度轉交 A 的 P5 Panel adapter，A 已回報透過工具實際續接既有 `/root/a1_requirement_map`。原 spawn request 為 Sol／max，actual serving metadata 仍 UNKNOWN，沒有改設定；全工作流為 T0＋A＋B＋C＋A child＝5。

新 child 的唯一寫入為 `.build/full-v3-automation-1/panel-adapter-worker/`，只交付新增 Panel App 檔及隔離 model／callback 驗證，不寫 parent staging、共用 contracts、driver、Package.swift 或 root。A 先固定私有 typed freshness、Panel IDs、開啟／明示刷新 callback 及 UI generation；關閉選單只使當次 UI 請求失效，不能用 `open:false＋scriptID` 誤觸刷新。最後成功內容、更新／到期時間、錯誤與 clock rollback 分開顯示，舊配置或關閉後晚到回條丟棄。child 不開普通視窗、不執行核心／真 HTTP／通知或系統設定；A 自行驗收、整合共用掛接與普通 GUI，維持唯一 GUI lease。

C 已修正首批新增操作測試的八項前置缺口並回報 200 案重驗無失敗，原失敗保留；全部 14,623 原 cases 加 2,068 residual IDs 的原生 editor 操作與既有 forms 回歸正在執行。這些尚未有固定完整交付，不作全面 P1 通過。A 繼續整合候選的普通恢復與 P5；B 繼續真通道、建構資源回收與修正後三套 worker，尚無完整平台通過結論。


### A3 整合候選的普通版本恢復接受

T0 已有界接受 [A3-C2b-role-GUI-checkpoint-1](../evidence/full-v3-automation-1/A3-C2b-role-GUI-checkpoint-1.json) 的兩條普通恢復及正常 Quit 子成果。[覆核記錄](../../.backups/full-function-replan-20261009T011018Z/revision-20/A3-C2b-role-GUI-checkpoint1-T0-review.json)核對 35 個直接 pins、378 個固定來源與 matching build inputs，四個產品由同一來源建置；封裝 App SHA-256 `ab5958b38631a0dc619b62dbd34388c11bb5d8aecfa70b2f6b1c14e2bdcaec96`，`fixtureMode=false`。沿用已接受 C2／C2b 的來源審查，本次另讀整合後的原操作／session／agent／descriptor 驗證、角色 guard 接線、普通控制項斷言與 termination 增量，未重跑測試。

普通 App PID 42850 在真正版本選用已提交但回條被丟棄後，透過「回讀並同步版本」恢復為 official 1.14.1，原配置保留。PID 43156 的原核心拒絕無效恢復配置後，已提交補償的回條被丟棄；按恢復入口回讀原 operation，恢復 official 1.14.2 及原文件／配置，套用次數保持 2 → 2。回讀中的 worker PID 43534、executionVersion 1134756、instance 與原 source SHA 相符。這是程式驅動普通 NSControl、真 XPC 與官方 executable 的結果，未代表實體人手輸入或原生選檔驗收。

兩次正常 Command-Q 均有实际 applicationWillTerminate、owner shutdown、App own-wait、Logbook writer 關閉及零 pending records。六張 WindowServer 圖像全部核對相應 PID／window／hash，T0 直接檢視其中 unknown 與補償恢復兩張；關鍵入口與狀態可見，未觀察到裁切。畫面的技術資訊密度不構成整體易用性通過。已知程序最後不存在，亦不抵銷未發布失敗 child 的獨立 own-wait 缺口。

完整 P2／P4／P5 仍未通過：同候選的 27 例合併驗證尚待固定結果，失敗 child 的真正持久保存／新 PID 重開、crash／relaunch UNKNOWN、P5 與最終 NativeCoreWorker 接線仍須完成。A 繼續 P5 及其 Panel child 父驗收；C 的全量 editor 與 B 的真故障通道／建構資源回收仍在執行，GUI lease 維持 A，受保護與系統接管授權邊界不變。


### A3 版本整合 27 例補件接受

前節待驗的 27 例現已完成並獲 T0 有界接受，見 [A3-C2b-role-integration-checkpoint-1](../evidence/full-v3-automation-1/A3-C2b-role-integration-checkpoint-1.json)與[補件覆核](../../.backups/full-function-replan-20261009T011018Z/revision-20/A3-C2b-role-integration1-T0-review.json)。T0 核對 224 個頂層／原始證據 pins、27 個精確 case ID、匹配 App 的 own-wait／stdout／case／owner shutdown 回條，以及 10 份較新檔案的當前內容。`requiresCoreRecovery` 與 `receive` 函式內容和已接受 startup diagnostic checkpoint-2 逐字相同，未重跑原 78 個 guard 案例。

結果涵蓋基準或 ACK 後的較新 source／asset／preference 保留、錯誤 operation／session／composition／generation／agent 拒絕、同 App reconnect、補償失敗與 UNKNOWN 回讀，以及跨版本補償。沿用的 required-case manifest 標有歷史 candidate8；實際本輪 suite、封裝及 binary 已核對為 A 的 `candidate-C2b-role-4`，不能混稱同一候選。部分基準偏好使用自建 metadata，真 XPC 回條及核心行為按各案例實際執行範圍判讀。

此補件沿用上一節普通 GUI 接受的固定來源，未接受其後 P5 程式變更。完整 P2／P4／P5 仍未通過；同 App reconnect 不取代 crash／relaunch UNKNOWN 持久化，真正失敗 child 的新 PID 保存重開、自有回收證據及 NativeCoreWorker 接線仍保留。A 持續原包，B／C 的未完成項及唯一 GUI lease 不變。


### P5 父層驅動接受與平台新缺口

T0 已有界接受 [P5-parent-driver-checkpoint-1](../evidence/full-v3-automation-1/P5-parent-driver-checkpoint-1.json) 的 23 個合成案例。[覆核](../../.backups/full-function-replan-20261009T011018Z/revision-21/P5-parent-driver1-T0-review.json)核對 380 個固定來源與 matching build inputs、App binary b501628fa026e8e99c904054123e751bda9f7bcbebf3a30532e3aeb5f9e72dae、PID 48518 own-wait 及原始 stdout。Panel 過濾、成功內容與期限、時鐘倒退、刷新失敗保留、latest pending、重複 retire 與持久 UNKNOWN 保留通過。此批沒有 ScriptWorker、核心、NSApplication、真 HTTP、通知或 Keychain；第二個 driver 仍在同一 PID。兩份 firstFailures 是缺少 NativeDataFileIO 的編譯失敗，不是舊邏輯的 runtime 反例。完整 P5、真 callback、UNKNOWN owner 替換防護、跨 PID／crash 重開及普通 Panel 仍待驗，A 繼續接線。

B 的 [admission-channel-2](../evidence/full-v3-platform-4/admission-channel-2.md)尚未接受。469 個來源及 669 個固定檔案雜湊相符；T0 發現[通道 FD 缺口](../../.backups/full-function-replan-20261009T011018Z/revision-21/B-admission-channel2-T0-source-gap.json)：首次 close 回報歧義錯誤後，下一次停止仍會先 shutdown 舊 FD 整數；若已被其他 socket 重用，可能作用於新物件。lifecycle lock 不能證明歧義 close 後的所有權。這是來源發現，尚無 T0 實機重現或使用者連線損害觀察。B 已接回自建反例與修復，凍結包保留，A 的 native admission 整合仍未放行；正常測試與先前接受不抵銷此故障路徑，B-P01–B-P09 仍未通過。

C 的 16,691-ID 全量 editor 程序在完整寫出 7,080 個 ID 後收到 SIGTERM、exit -15，原因 UNKNOWN；已完成部分無 assertion failure，整批未完成。第 7,081 個 ID 暫存與退出證據保留，C 核對後從未完成 ID 接續；三個 literal child witness 缺口另列 UNKNOWN。跨 PID 保存及普通 GUI 仍待驗。後續 GUI 交接須按 ID 列控制機制、driver、expected 與剩餘條件；C 仍無 GUI lease，A 為唯一 GUI owner。Panel child 尚待 A 父驗收與明確完成／不續派回報，未回收其活躍額度。


### 平台通道 FD 重用修復接受

T0 已有界接受 [channel-close-fix-1](../evidence/full-v3-platform-4/channel-close-fix-1.md)，固定 manifest SHA-256 `7b201fae60808fb83a1ea80837e5086885607e564a42492871533dfa57478216`。[覆核記錄](../../.backups/full-function-replan-20261009T011018Z/revision-23/B-channel-close-fix1-T0-acceptance.json)核對 1,025 frozen pins、471 source pins、10 檔完整增量、412 matching Swift inputs／412 before fixture inputs 及 59 Go inputs。三組原始 stdout 與回條、實際 parent executable、33 race test events、vet 及正常建置相符；T0 未重跑測試。

原 channel-2 的失敗現在已有真自建反例：核心停止已確認後，close 確實釋放 FD 卻注入 EIO；新 socket 重用該號碼，舊 read／write 與 repeated stop 會作用於新物件。修正版將全部通道操作與首次 close 串行化，開始 close 後即禁止再使用原整數。after fixture 的新 kernel socket object 不同，讀寫入口拒絕，重複停止沒有增加任何 descriptor syscall，未讀 canary／通訊保留，原 claim 仍為 UNKNOWN，替代核心被擋。EIO 是本輪實際注入；其他歧義 close 錯誤的共用阻擋路徑僅依來源覆核，不虛構更多 runtime 案例。

沒有故障編譯旗標的最終 parent，另以 corrected profile 完成冷檢查、真 Box stop 與同路徑重啟，原 inode／內容前綴保留，log 344 → 688 bytes。三個 production worker 的相關輸入未變，但本轮只重驗 corrected profile，不稱三版新增 runtime 全過；child exit 66 本身不是 clean Box.Close 證據，需併用認證 close 回條。Go receiver／channel 的 token 與 observation 四項建構故障亦保留原責任及第一個原因，unknown integer 不盲目關閉。

完整 B1d／P3／native admission 仍未通過，A 的完整 native 整合尚未放行。原 channel-2 更廣 runtime 證據仍待有界整合覆核；protected broker B-P01–B-P09、helper issuer／producer、其他 auxiliary Close、實際重啟與普通 App 接線繼續保留必要條件。B 持續已授權剩餘工作，沒有安裝 helper、系統接管、私鑰或 database schema 操作。


### Panel 父验收交接與輔助回收子包

A 已完成 [P5-Panel-parent-acceptance-1](../evidence/full-v3-automation-1/P5-Panel-parent-acceptance-1.json)，SHA-256 `4e3f4f2bc41f05cb848f3495169ae45976550a0366bf1929e7334abda4d1bae0`；兩個 App 元件原樣納入 staging。T0 的[父驗收鏈覆核](../../.backups/full-function-replan-20261009T011018Z/revision-23/A-P5-Panel-parent-chain-T0-review.json)核對八個頂層 pins、六個 matching source、20 個原始 artifacts、父層獨立建置的 30 個案例與結果檔一致。子包原 12 個封裝檢查已由 A 接受；T0 沒有重做 child 全面驗收或重跑測試。

此接受限 NSMenu／NSMenuItem model、直接 delegate／action 及合成 callback；測試使用精確 shape 的 fixture receipt module。完整 production module、真 ScriptWorker、普通選單事件／畫面與 full P5 仍未驗證。UI callback 的 join 不能代表 Worker／核心回收，普通選單重開亦不能代表 App 新 PID 重開。A 繼續修正父層回讀的未回收標記與跨 await 身分守門，完成真實掛接。

A 以工具確認 Panel child completed 且無續派，T0 已回收其唯一活躍額度，A／C 的 child quota 均為 0。額度轉交 B 的 B-P07 auxiliary owner 子包；[派工記錄](../evidence/full-v3-platform-4/auxiliary-child-dispatch-1.json)及工具 started event 確认 `/root/auxiliary_owner`（agent thread `01a11ff2-ce88-78f2-8e97-fc5e0d111734`）已執行。B 回報工具接受 Sol／max／fork none 請求，actual serving metadata 仍 UNKNOWN。

子包唯一寫入 `.build/full-v3-platform-4/auxiliary-owner-worker/`，從接受的 channel-close-fix-1 固定 59 個 Go／C 相關輸入，處理 C trust helpers 及 native file Close 的責任保留。parent staging、broker／transport／共用 contracts 由 B 父層單一寫入，B 負責子成果驗收整合並繼續 Swift journal／issuer／producer；child 不再委派。全工作流活躍額度仍為 T0＋A＋B＋C＋B child＝5，GUI lease 仍僅 A；無真系統效果、私鑰或 schema 操作。


### 2026-10-10 續行、系統限制與 GUI 調度

使用者明確要求繼續，T0 已[核對中斷狀態及續行邊界](../../.backups/full-function-replan-20261009T011018Z/revision-25/resume-and-boundaries.json)。恢復前 A／B／C 均為 notLoaded，最後 turn 為 interrupted；已沿用原對話與設定續接，不重建任務或重跑已接受成果。A 繼續 P5 私有 executor／ScriptWorker、持久資料及不依賴新平台後端的整合；C 核對中斷中的剩餘欄位及新 PID 重開，再補未完成項。

B 的前一實作 turn 被系統標為 failed，回報「This content was flagged for possible cybersecurity risk.」。其後只要求保存的 turn 亦遭中斷，沒有完成回報。T0 本次僅要求 B 核對子代理及自有程序、保存已落盤成果與受阻交接、停止相依工作；沒有重新措辭重試、變更模型／工具或改派 A／C 接管。剛完成的 broker-file-fault 16 案僅有先前工具 exit 0／PASS 回報，尚未成為 T0 接受的最終包。系統限制不改寫先前已接受成果，但完整 P3／native admission 仍未放行。B child 的最新停止／完成狀態待父層確認，額度暫保留，不假定釋放。

T0 已核對 [A GUI 釋出回條](../evidence/full-v3-automation-1/GUI-lease-release-2.json)，SHA-256 `8801f99f092b3ecc5560073e520fd84dbf58dc9dcf44ebcfdb44138fff687a31`，58 份歷史退出／程序 pins 相符。A 於本次續行另回讀 180 個已記錄自有 PID 均 absent，明示無自有普通 App；原未公開失敗 child 的覆盖仍 UNKNOWN，未借此消除責任。唯一 GUI lease 現交 C4，使用獨立資料根與固定候選驗普通欄位、分支、引用、預覽、取消、保存及重開；不得啟動真核心或進行系統接管。A 的 GUI／child quota 均為 0，C child quota 為 0，普通 Panel 時段待 C 安全交回後另排。

實作、隔離驗證、免費簽署準備的既有授權保持；實際安裝／TUN 仍另行授權，私鑰簽署由使用者執行。系統攔截的存在不被解讀為已解除，也不將仍未驗證項標為完成。


### 2026-10-10 T0 核查：B 已保存停止，A 正常真 Worker 與 close 歧義分開記錄

- B 的 [受阻交接](../evidence/full-v3-platform-4/blocked-handoff-1.md) 與 [固定 manifest](../evidence/full-v3-platform-4/blocked-handoff-1.json) 已保存；T0 逐一核對 1,039 個 frozen 檔案，SHA／大小無差異。這只接受保存完整性，不新增 B1d／P3／native admission 驗收。歷史 16 案、413 matching sources、未完成 child 的兩個新增 header 均保留；child 已不在其 live-agent 清單，結束原因及 final 驗收仍 UNKNOWN。B 已停止自動續作，未重試、重措辭或交其他角色接管受阻 broker／issuer／producer。
- A 的 [真 ScriptWorker checkpoint 1](../evidence/full-v3-automation-1/P5-real-worker-checkpoint-1.json) 已核對 82 個 top pins、384 個來源、53 個 positive pins，以及四個建置產物的 matching source/binary；原 25 個 PASS raw、3 個實際 child／18 pipe 正常回收回條、取消等待原 callback、新 PID 保留原 UNKNOWN 皆留存。這些是有界正常與中斷觀察，Core／XPC／HTTP／普通 Panel GUI／實體網路與完整 P5 仍未驗證。
- T0 在 A 自有 `NativeOwnedScriptSupervisor` 發現 close error 被 `try?` 忽略，再以 FD absent 直接判為 closed 的來源缺口；尚未有故障重現，不能聲稱已造成實際資源損害。已退回 A 核實 FileHandle／Process 生命週期與歧義 close 的 UNKNOWN，並補固定來源的中間差異鏈；完整 supervisor ownership 暫不接受，不影響已留存正常案。此修復限 A 自有腳本 executor，不接管 B 受阻工作。
- C 持有唯一 GUI lease、A 無 GUI lease；C 回報第一個普通 App 檢查在控制項操作前 SIGABRT，尚未有畫面／控制項通過證據，繼續定位。7,080 舊案的跨 PID 重開／清除回報完成，但仍為 headless、固定交付包待核查。
- 核查紀錄：`.backups/full-function-replan-20261009T011018Z/revision-26/T0-review-and-stopped-state.json`。T0 未修改產品來源或接管測試；實際安裝、私鑰簽署與系統接管邊界保持。


### 2026-10-10 ScriptWorker pipe 關閉修正有界接受

T0 已接受 [P5-worker-FD-close-checkpoint-2](../evidence/full-v3-automation-1/P5-worker-FD-close-checkpoint-2.json) 的 pipe 關閉修正及相同候選正常回歸；[T0 核查](../../.backups/full-function-replan-20261009T011018Z/revision-27/A-P5-FD-close2-T0-acceptance.json)記錄 85 個 top pins、386 個來源、四個 matching build／raw binary、五個封裝 executable 身分，SHA／大小無差異。接受來源鏈為已接受的 driver／Panel leaf → compiled2 → owned-worker-1 → FD-close-2；中間節點 380／382／384 個來源及 10／8 個差異 ID、diff hashes 已核對。相同封裝 App SHA-256 `14ddc3f0ebcad280cc3ee8bad20184f8045e7c68d7c25271ca26628002693a9d`。

修正將 stdio 以 `FileHandle` 交给 Process，由 executor 持有六個父端點，launch 後與 defer 分別只關閉一次；實際 close 的成功或錯誤單獨記錄，FD absent 僅為診斷。故障 parent PID 58540／真 ScriptWorker PID 58541 的 7 個 PASS 條目中，六個 FD 已釋放但注入 EIO 後全部 `closed=false`，同一 owner 的退役仍為 UNKNOWN；own wait／reader／RPC 完成分列。正常 parent PID 58550 的三個 child、18 筆實際 close 成功與原 callback join 通過 25 個 PASS 條目（不是 25 個獨立情境）。两組 parent own wait 均 exit 0，原始 stdout 與報告一致。

本接受不涵蓋同 binary 中尚未執行完成的 App／XPC／Core 腳本接線、普通 Panel GUI、HTTP、實體網路或完整 P5；該端到端準備另有測試用 MemoryVault 在 owner 更換後需保持參照的問題，A 繼續處理。先前 crash／新 PID UNKNOWN 保留於原候選，未以此次正常回歸更新其版本責任。公開 supervisor 與程序身分結構保持；B 受阻工作不重試、不轉派。

C 回報逐 ID 主批次已完成 15,208 筆、尚無欄位斷言失敗，固定完整結果及普通 GUI 保存／跨 PID 重開仍待交付。T0 已檢視其初次普通 smoke 的兩張圖像，將小視窗左側及共用設定橫排的可達性確認交回 C；此視覺抽查不構成全 P1 通過。唯一 GUI lease 仍為 C，A/C child quota 仍為 0。


### 2026-10-10 App／XPC／官方核心／ScriptWorker 隔離整合接受

T0 已有界接受 [P5-App-XPC-checkpoint-2](../evidence/full-v3-automation-1/P5-App-XPC-checkpoint-2.json)，manifest SHA-256 `cc4a4da20f255a662802a163fb3227886116634b13e66ca9db624827fa4d7139`。[T0 核查](../../.backups/full-function-replan-20261009T011018Z/revision-28/A-P5-App-XPC2-T0-acceptance.json)核對 61 個 top pins、386 個 matching sources、相對已接受 FD-close-2 的四個精確變更、四產品 build／raw binary 及五個封裝 executable；原始 19 個 PASS 與結果一致，T0 未重跑已充分覆蓋案例。

App PID 59956 → 私有 XPC agent 60120 → 官方 CLI Core 60145，當次有效核心有 `kernelObservedCurrent`、executionVersion 1175453 及相同 instance／來源配對。語法、來源明確採用／啟用、Panel 開啟／快取重開／刷新、一般腳本手動執行及停用走過五個真 ScriptWorker，全部具原 run 身分、own wait／reader／callback join 與 30 筆 close 成功回條。正常關閉回條為 shutdown／childrenJoined，核心 reaped、exit 0，Logbook 關閉；App own Popen wait exit 0。已回收核心的 current execution proof 仍顯示 UNKNOWN，沒有將 PID absent 當成原 child wait。

首輪把 Panel 送入一般手動入口而失敗，原始資料與成功關閉保留；既有 Coordinator 本就區分 Panel 刷新與一般手動。現在 App 在入場前提示正確刷新入口，並以另一個明確啟用的一般腳本保留手動執行覆蓋。測試 MemoryVault 只於同一 XPC 程序，按精確 path／device／inode 保留且限 32 roots；不持久保存金鑰，不代表跨程序加密重開或 Keychain 驗收。實際資料的既有 Keychain 選擇不變。

此批沒有 NSApplication：普通 Panel 選單、腳本 HTTP、實體網路／睡眠事件、通知及完整 P5 仍待驗。A 正補腳本頁的新增與 Panel 設定流程，待 C 交回唯一 GUI lease 才驗普通畫面；B 受阻範圍維持停止。C 回報 16,691 固定 ID 主批次已全部產生收據，725 鍵名邊界、7 分支修改及 2,227 無第二個輸入 token 的案例仍須逐 ID 分類／补足，不以收據數當全 P1 通過，總 ID 不縮小。


### 2026-10-10 獨立 HTTP／測試值子包與普通欄位進展

B 完成受阻保存後保持 idle；不接回或轉派其 broker／issuer／producer。現將兩個獨立子包額度分別給 A／C 各 1；T0＋A＋C＋兩個 child 全活躍時上限為 5，child 不再委派。A 已透過工具續用 `/root/a1_requirement_map`（agent thread `01a11e41-f16b-75a0-b55d-428051080806`），父層回報 running；原 Sol／max 請求設定沿用，actual serving metadata 仍 UNKNOWN。A child 只寫 `.build/full-v3-automation-1/http-worker-1/`，從已接受 App-XPC2 固定來源補既有 ScriptHost 指定策略 HTTP 的自建 loopback 成功／失敗／取消／UNKNOWN／完整身分拒絕證據，不操作外網、helper、系統接管或 B 受阻來源。A 自己繼續腳本 UI，為 staging 唯一 writer；子成果由 A 父驗收。

C 的 1 個 child 額度已預留，實際 handle 與執行仍待回報；只能寫 `.build/full-v3-fields-1/gap-values-worker-1/`，處理固定 16,691 ID 的缺失測試值、常數／鍵名邊界及既有官方 decoder 純解碼見證，不建 Box、不啟 Core／GUI／網路、不生成或操作真私鑰。C 仍持唯一 GUI lease，自己負責介面與整合；已有充分覆蓋時不為使用額度重做。

C 回報已釐清六個 QUIC 分支只有一個合法 schema 常數物件，後續驗常數重設／清除；`mesh_with` 有可編輯巢狀欄位，須補實際操作。逐 ID GUI 驅動更新保存在 [gui-driver-2](../evidence/full-v3-fields-1/gui-driver-2/manifest.json)，舊版保留。普通 GUI 首 12 個 ID 的操作／保存、另一 App PID 的 11 個有值項目重開／清除已回報完成，另 1 個非值邊界仍待鍵名操作；這些是 worker 進展，完整固定證據包尚未由 T0 接受，不能加算全 GUI 或核心運行通過。容量與進展記錄見 `.backups/full-function-replan-20261009T011018Z/revision-29/capacity-and-progress.json`。


### 2026-10-10 腳本來源編輯有界接受與 GUI 交接排程

T0 已有界接受 [P5-source-UI-checkpoint-1](../evidence/full-v3-automation-1/P5-source-UI-checkpoint-1.json)，SHA-256 `79be2c06b74c02b5916baee9cefe009c183501976f9ff0f71ac989cd2c74af72`。[覆核](../../.backups/full-function-replan-20261009T011018Z/revision-30/A-P5-source-UI1-T0-acceptance.json)核對 39 個含重複引用的 top pins、396 個固定來源雜湊、四產品 matching build／raw binary、五個封裝 executable，以及相對 App-XPC2 的四個修改與一個新增 Swift 檔。來源清單本輪補入九個 C／header 檔，與既有 frozen provenance 相符；不追溯擴大先前 386 個來源清單的證據範圍。

24 個原始 PASS 條目涵蓋未預覽編輯的保存／切換守門、明示放棄草稿、新增來源、採用後完整原文、舊版本與獨立啟用選擇保留，以及未配置參數和明示空字串的差異。App PID 61501、XPC agent 61650，三個真語法 ScriptWorker 61662／61666／61668 均有原 run 身分、own wait、reader／callback join 與共 18 筆 close 成功回條。App own wait exit 0，shutdown childrenJoined 與 Logbook close 成功，五個保存版本的原生配置 source digest 相同。

這是編輯 model／XPC／語法 Worker 的有界驗收：沒有 NSApplication、Core 或 HTTP；啟用選擇保留使用隔離 metadata，不是 Driver 啟用證明。新版普通頁面、撤回／採用／啟用事件及實際 Panel 選單，依 [GUI 請求](../evidence/full-v3-automation-1/P5-source-UI-GUI-request-1.json)待下一時段驗證。C 完成目前 boundary／Inspector 單元、固定證據並正常 Quit 後才可交回唯一 GUI lease；A 目前仍為 GUI 0。

C 的補值 child 已有實際 started event：`/root/gap_values_worker_1`，agent thread `01a1234b-52c5-7f81-bd1d-1a8ad889c876`。T0＋A＋C＋A child＋C child 合計最多 5，仍無額外 child 配額；其結果須由 C 父驗收。C 首 12 GUI ID 回報三個 App own wait／正常 Quit，11 值案例完成保存、重開清除及第三 PID 確認省略，1 boundary 另補鍵名操作；固定包與 catalog-child 原始回收責任尚待核查，不加算完整 P1。B 受阻範圍維持停止，實際安裝／TUN 與私鑰簽署邊界不變。


### 2026-10-10 首批普通欄位有界接受，鍵名失敗保留與 GUI 交給 A

T0 已有界接受 [首 12 ID 固定包](../evidence/full-v3-fields-1/gui-checkpoint-first12-1/manifest.json)的 11 個值案例保存／跨 PID 清除／第三 PID 省略結果。固定包 SHA-256 `e30f19793c63272e6c8cac0a718fe91abcb3cd9fc3a7d53f422edd50203ab12b`；416 個含原檔／存檔的 pins、2096 個來源 SHA／大小、matching build4 binary `3a347f0f26f8bb37f83775cfab46784a79a70b68ece301dc65b692631c268da1` 均相符。PID 60482／60616／60884 的 raw records、各階段 events 與 normal Quit／own wait exit 0 相符；39 份完整 source bytes 見證與 stage digest 一致。後兩階段沿用的 primary events／boundary 舊 PID 不當成新程序操作證明，改核對各自 events-live。1 個非值邊界仍無保存的值階段；本接受不含所有機制、核心合法性或完整 GUI 覆蓋。

[build6 補件](../evidence/full-v3-fields-1/gui-release-1/checkpoint.json)另有 126 個 pins、2098 個來源與 matching binary 核對通過。T0 閱讀固定 driver 與控制項／欄位原始差異，檢視四張關鍵圖像：一個 host 陣列元素的檢視器在 PID 61700 指向同一原生路徑與 node 6，屬局部通過；這個新版單元沒有重驗跨 PID。boundary 在 PID 61813 建立兩個不同 UTF-8 草稿鍵後找不到可見 `select-35`，保留 FAIL；改名、排序、刪除及後續保存重開未執行。畫面已有其他清單項目，尚不能判定產品缺少控制項，LazyVStack／捲動可達性待 C 修正验证。

[GUI 釋出](../evidence/full-v3-fields-1/gui-release-1/release.json) SHA-256 `2c511f2b25a7ff0eaa949c9b5c55ea87521bc56b0ecd3210c683447ab1fd12f3`，9 pins、最後普通 App 的 Command-Q／terminate 記錄和 own wait 已核對；8 個已記錄 App PID absent 是輔助觀察，不替代 wait。原 catalog child PID／wait UNKNOWN 仍由 C 保留，不當成已回收。唯一 GUI lease 現明確交 A，按已提交脚本 GUI 範圍使用全新隔離資料和 loopback 核心；C 保持 GUI 0，繼續補值 child 父驗收、逐 ID 整理與不啟動視窗的修復準備。全活躍上限仍 5，B 受阻工作不重試、不轉派。核查記錄見 `.backups/full-function-replan-20261009T011018Z/revision-31/C4-first12-and-GUI-release-T0-review.json`。


### 2026-10-10 C4 原供應值補件與新 catalog wait 有界接受（revision 32）

T0 接受 [111 個原 ID 的供應值補件](../evidence/full-v3-fields-1/supplied-values-supplement-1/checkpoint.json)，SHA-256 `328f79fe72f0139181c246541ab64682c5affbe283b29bd5fbb2caf18a28bfac`。276 個不重複直接 pins、2,100 個匹配 build9 的來源、六檔來源增量及固定 bundle 的 97 個檔案已核對；App SHA-256 `8196aa19dbc9cb56ef779066beb4deebc62619e0472adb95f666b81a47957e93`。固定分母仍為 16,691，原有 14,623／residual 2,068 的分類未改。

111 個 branch ID 原先欠缺的第三個及後續供應值，共 245 次實際原生表單控制器操作、實體保存及 fresh controller 回讀，逐 ID／原 token／完整 source bytes 對照相符。原前兩個值未重跑。App 65036 的每個 ID **最後保存值**由新 App 65243 重開、清除，再由 App 65361 確認省略；不是宣稱全部 245 個中間值各自跨 PID 回讀。三個 App 各有自己的 wait exit 0，catalog child 65039／65244／65362 由原橋接器所持有的同一 `Foundation.Process` 捕獲並 wait；既有 bridge close 以 signal 15 結束 child，觀察程式未另送訊號，此證據不稱為直接 Darwin waitpid。

[準備時反證](../evidence/full-v3-fields-1/supplied-values-supplement-1/preparation-counterevidence.json)保留 parent checker 誤用不存在的 `committed` 狀態後，依專案 enum 修正為原始回條的 `saveComplete`；未改寫測試結果或重跑。這批沒有 NSApplication、普通 GUI、官方 decoder 或核心 constructor，亦不是 A 最終整合版。旧 build14 與舊 catalog wait UNKNOWN 保留；完整 P1 仍未通過。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-32/C4-supplied-values-T0-review.json)保存核對範圍。A 的腳本 GUI 候選內容／Panel 參數比對失敗與 Unicode guard 新反例仍待固定修復驗收；A 完成目前 GUI 單元並安全釋出後，才安排 C 的單一原 boundary 重驗。


### 2026-10-10 原文字節守門接受、腳本 GUI 反例及 GUI 調度（revision 33）

T0 接受 [P5-source-byte-checkpoint-2](../evidence/full-v3-automation-1/P5-source-byte-checkpoint-2.json)，SHA-256 `d6e55906e742e1b459d517c18954e0eda295a5f0609156e163be1cba5c8946a3`。30 個直接 pins、修復前後各 397 個 source pins、各四個 matching raw build products 與五個封裝 executable 核對相符。前後唯一來源差異是私有 `EditorDraft` 將字串比較改為精確 UTF-8；同一反例在舊版有六個必要守門失敗，修正版 13 個斷言通過。

舊版 App 66062 實際走入 upload、begin／input／seal 與四次 connection attempt；原 runtime 回條為 shutdown／childrenJoined，App own wait exit 1 為預期測試失敗。修正版 App 66426 從 enable 前至原 shutdown 後只出現 `enable.enter`、`enable.guardRejected`，沒有 upload／call／connection 入口，App own wait exit 0、shutdown 及 Logbook close 成功。這是經負例校準的完整腳本呼叫路徑證據，取代只看最後 client=nil 的不足推論；已建立 runtime 的分支仍要求原 shutdown／childrenJoined。沒有 NSApplication、Core 或 HTTP，舊 24 個已接受檢查未重跑；catalog／未公布快速 child 的原始 wait UNKNOWN 保留。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-33/A-P5-byte-guard-T0-review.json)。

[腳本 GUI 釋出](../evidence/full-v3-automation-1/gui-release-1/release.json) SHA-256 `163f3f8e9086d3d92721a47b6be06d8b6746a15b91880007493547367523f765` 的 11 個 pins 與最後 App 66605 正常 termination／own wait 已核對。三輪各自正常退出，但 GUI 單元仍未通過：原缺少側欄入口已修正後，兩輪候選原文因 TextEditor 將 ASCII 引號替換為 U+2018／U+2019 而失敗；實際診斷的 Panel、timeout、interval 一致。A 保持 GUI 0，修正與匹配 GUI 回歸待辦；唯一 GUI lease 已交 C，只重驗 [原 select-35 boundary 單元](../evidence/full-v3-fields-1/gui-next-boundary-unit-1.json)及兩個新 PID 回讀，各階段正常 Quit／own wait／catalog wait 必要條件不變。11 個 A 已記錄 PID 的 absence 僅為輔助觀察，舊 catalog UNKNOWN 仍由 A 保存。

T0 另接受 C 的追加候選／純 decoder 子包：[父接受](../../.build/full-v3-fields-1/parent-app-1/gap-parent-reviews/review-43ae7a1d-f90a-49a6-bb9b-39549fa8193f/acceptance.json)與 [T0 核對](../../.backups/full-function-replan-20261009T011018Z/revision-32/C4-gap-values-T0-review.json)。67 個 sealed files 相符，2,234 個原 input objects 逐 ID 不變；3,598 個新 raw request／reply 有 3,455 ACCEPT、143 REJECT，1,372 個不同值對的 2,744 個 raw refs 對上。另有 6 個單一合法常數、725 個非值 boundary 映射及 131 個 protected admission UNKNOWN（原 129 加兩個原 null marker 的 client_key，舊統計未改）。三個原 decoder PID own wait exit 0；舊拒絕反證保留。這僅接受候選資料與純 decoder，不代表原生 editor、GUI、constructor 或 runtime 通過；C 繼續已授權的實際編輯驗證，完整 P1／P5 仍未通過。


### 2026-10-10 原 boundary GUI 單元有界接受（revision 34）

T0 接受 [單一 boundary 補件](../evidence/full-v3-fields-1/gui-boundary-unit-1/checkpoint.json)，SHA-256 `5cd286a0d3642bd429f6911ba03bec9ad5d1fea16d3693be941d45829038c156`：四個直接 pins、115 組原始與封存檔案共 230 次 hash／大小核對相符，2,100 個來源 metadata 對應前次已接受 build9。同一 capability `sb142-001457ce6deef5731ba49bab` 在新文件的 actual node 為 `select-43`；舊文件 `select-35` 失敗保留，沒有把實際 node 改成舊值。五次 viewport 捲動後，三次 select 都有同控制項的嚴格可見 bounds，再執行普通按鈕。

App 67207 完成取消新增預覽、兩個 UTF-8 不同鍵名的新增／改名／排序／刪除、實體保存與同 PID 選單重開；App 67295／67346 透過普通文件按鈕重開相同 owner 文件，逐階段實際事件為 304／12／12。原生 source SHA-256 `4a90964f96fd802a7fb4f53e34dd447d607d90ee83c77bf10ad668c9f4ae60e5` 保留剩餘 NFD 鍵及 `-0.00e+0`。boundary 本身沒有 value stage，不能宣稱其值已建立／清除；新增未知鍵是明示無效或未知的隔離草稿，不作核心合法性證明。T0 檢視實際 App 圖像，owner 路徑、node 20 與只操作父物件提示可見。

三個 App 均正常 Command-Q、實際 termination 及自身 wait exit 0，catalog child 67213／67298／67349 均由原 `Foundation.Process` wait 回傳；舊 UNKNOWN 保留。封存準備的兩個事件 join 錯誤另存反證，未改 raw 結果或重跑 App；T0 另按同控制項之前最近的 preparation 事件核對三次 `fullyVisibleAfter=true`。[釋出回條](../evidence/full-v3-fields-1/gui-boundary-unit-1/release.json) SHA-256 `9127a0399a53fb1b5dd35afe960358a4afefdb6958633b45bdc4fad2d9056047` 已接受，唯一 GUI lease 交 A 進行原腳本編輯器回歸，C 保持 GUI 0。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-34/C4-boundary-unit-T0-review.json)。其餘 GUI 分母、真核心與最終 A 整合仍未完成；普通 AppKit 操作不冒充硬體輸入證據。


### 2026-10-10 追加欄位原生保存接受與 HTTP 必要缺陷（revision 35）

T0 接受 [1,372 組追加欄位的原生編輯補件](../evidence/full-v3-fields-1/admitted-gap-native-1/checkpoint.json)，SHA-256 `55ae993ba7cc12546a71ae4782119bc88ed45bef7e01ba2c1b9b527e10f7bdb1`。2,771 組 original／fixed 共 5,542 次 hash／大小、2,101 個來源及 build9→10 的兩個 private fixture 增量已核對；全部 2,744 個保存原文 witness 與 1,372 個跨 PID 的來源、上下文、前次回條及清除結果逐 ID 相符。每組第一個值只有新 controller 重開；最後保存值才由 App 67231 重開及清除，再由 App 67384 核對省略，不宣稱兩個值均經新 PID 重開。原 App 67013 及兩個後續 App 均 own wait exit 0，三個 catalog 均由原 Process wait 回傳；舊 UNKNOWN 不清除。131 個保護項沒有進入 editor，資源讀取次數為零。

固定分母仍為 16,691；6 個單一合法常數、725 個非值 boundary、131 個 protected admission UNKNOWN 保留。這批沒有普通 GUI、原生整份 root 的官方 decoder、constructor 或 runtime 證據，也不是最終 A 整合版。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-35/C4-admitted-gap-native-T0-review.json)。C 繼續常數／精確子欄位補件與下一批 GUI 準備，保持 GUI 0。

T0 接受 [A 對 HTTP 子包的有界父驗收](../evidence/full-v3-automation-1/P5-HTTP-parent-acceptance-1.json)，SHA-256 `261a4650fccded39b4a155ffc3925ff2bcd18ccb78bc6b6ab8db3b54d9ca620b`；21 個直接 pins、完整 private fixture diff、原始失敗、11 個 case 的 outcome／endpoint 及生命週期證據已抽查。父代理核對 2,442 個封存檔案與 89 個 readback 斷言；11 個 manual、11 個 syntax worker、132 次實際 FD close、7 個 endpoint request 與 6 個 binding 拒絕屬此固定隔離環境的證據，不合計成完整功能覆蓋率。

必要缺陷仍為「POST 已完成且 typed host outcome=confirmed，aggregate ScriptExecution 卻為 none」。A 須修復既有 private owner／supervisor 的結果傳遞，保留 unknown 優先及取消／join 守門；原 FAIL 與 child 封存不變。實際 network producer stale epoch、scheduler readiness、跨 XPC vault、實體網路／睡眠及完整 P5 仍未驗證。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-35/A-HTTP-parent-T0-review.json)。A 保有唯一 GUI lease，正補腳本新 PID 無 runtime 分支的完整入口追蹤，以及 Panel 內容列的實際畫面；全案仍未通過完整 v3。


### 2026-10-10 腳本普通 GUI 單元、剩餘提示問題與欄位解碼反證（revision 36）

T0 有界接受 [腳本 GUI checkpoint](../evidence/full-v3-automation-1/P5-source-GUI-checkpoint-1.json)，SHA-256 `468891ae17077192d26c6ad6a33d0db571fb2e09dbf203bb57b9df0ba6cd4275`。45 個直接 pins、272 個 run files、397 個來源及四個 matching build vectors／raw products 相符；candidate6→7 的三個增量已閱讀。App 69823 完成普通控制項的來源編輯、守門、預覽／撤回／語法／採用、明示啟用、Panel 及一般腳本操作，App 70365 重新讀回完全相同的 scriptState／版本／參數。原引號反例的 180 bytes 原文、editor 與 candidate 完全一致。六個實際 Worker 的 identity、own wait、reader／callback／host／control join 與 36 次 FD close 核對通過；12／1 個 marks 只是斷言及保存點，不作獨立功能計數。

首次 App 的完整入口追蹤有 81 次 connection.enter，正常退出仍要求原 shutdown／childrenJoined；新 PID 讀回從初始化至退出未走入 connection，最後只記 stop.enter／stop.noClientReturn，兩個 App 均正常 termination、own wait exit 0 及 Logbook close。舊 runner 把沒有 runtime 的讀回要求成 runtime shutdown 所致 FAIL 原樣保留。T0 直接檢視五張實際 App／選單圖：Panel 快取重開為完成 1 次、刷新後為 2 次，手動結果為 `{"manual":true}`。同一成功結果圖仍顯示之前的編輯守門警告，已交 A 核對並作局部狀態修復；不可由測試器隱藏提示。完整可用性及 P5 仍未通過。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-36/A-script-GUI-T0-review.json)。

[A 安全釋出](../evidence/full-v3-automation-1/gui-release-2/release.json) SHA-256 `387d955f814f152dc68fe60ff877cd1e837bc5c6cd6fafde91493a0bd0abfe19` 的 12 pins、四個 App 正常終止／原 own wait 已核對，唯一 GUI lease 交 C 續作固定未覆蓋 ID 的有界批次，A 保持 GUI 0。已知 PID absence 僅作輔助；舊 catalog／未公布 child 的 UNKNOWN 不因釋出消失。

C 對本次 2,744 個實際保存 root 的[純官方 decoder 結果](../evidence/full-v3-fields-1/native-saved-root-decoder-1/checkpoint.json)，SHA-256 `499a4ce3027ec4e16908cda3fa176ed40aaf071c5610027f4b7a30aeda1defa7`，全部為 REJECT，原因均為保存測試刻意保留的未知 `x_c4_unicode` 欄位。T0 核對固定 binary、raw request／reply／逐 root join、原 PID 70959 own wait exit 0 及轉換程式；僅自建 JSONC 註解與字串外空白轉為 strict JSON，沒有刪欄位或改數字／字串詞形。這是原草稿合法性未通過，並非保存完整性失敗，不改寫既有接受範圍。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-36/C4-native-saved-root-rejection-T0-review.json)。另行安排合法 root 對照：從已被 decoder 接受且無保護材料的原模板，經實際 native 編輯保存後再解析，保留原拒絕與原草稿。C child 額度 1 僅供此隔離包；A 另預留 1 但尚未派發，合計活躍／預留仍最多 5，B 停止範圍不變。


### 2026-10-10 單一常數／mesh 原生操作接受及後續並行包（revision 37）

T0 接受 [constant-mesh-native-1](../evidence/full-v3-fields-1/constant-mesh-native-1/checkpoint.json)，SHA-256 `1f232d3d2122e701a30b43bf961917cf887a566091091250ec3dc60bf86a9418`。56 個直接 pins、2,102 個來源 metadata 與固定 build receipt `049f6f5ed36625cf315cdb8229232e1d9e0c5454d612f35a08fa4d246ae07355` 相符；兩個 private fixture 增量已全文閱讀，26 個原文 witness 及 7 個跨 PID 來源／上下文／清除 lineage 相符。App 68938／70578／71011 own wait exit 0，catalog 68941／70579／71012 均有原 Process wait；不清除歷史 UNKNOWN。

六個 QUIC 單一常數完成建立、取消重設、同值重設、明示切換 ws sibling 後返回，後續新 PID 讀回最後保存值、清除及第三 PID 省略。固定 schema 沒有第二個合法值，不能把同值重設或 sibling 切換算成原分支的不同值修改。mesh 原 capability 的精確子欄位 `sb142-a32360a650ba6d5501764bed`／`/services/0/mesh_with/0/server` 從 `mesh-a.example.invalid` 改為 `mesh-b.example.invalid`，其他 member `server_port=443` 保留；沒有用整個容器 raw JSON 代替子欄位操作。這批為無 NSApp 的 controller 驗證，GUI、constructor、runtime 與整合仍未通過。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-37/C4-constant-mesh-T0-review.json)。

C 繼續唯一 GUI 有界批次，C child 額度 1 限合法 root companion。A child 現正式分配額度 1，限獨立副本的原 producer→driver epoch／readiness 等待／取消／回收包；合成 capture／probe 明示其界線，不能冒充 OS 切網或原 owner 真 readiness。A 保持 owner／supervisor 的 HTTP 修復、UX 及父整合唯一 writer，child 不改這些重疊檔案。原 owner probe 固定 unknown 的實作缺口仍保留，最終真 owner 掛接由 A 完成。T0＋A＋C＋兩個 child 的活躍／預留上限為 5；B 停止範圍不重试或轉派。


### 2026-10-10 HTTP 結果傳遞修复有界接受（revision 38）

T0 接受 [HTTP 修正版 checkpoint](../evidence/full-v3-automation-1/P5-HTTP-confirmed-checkpoint-1.json)，SHA-256 `9a3d050bf58a8412c389b82b8fa2409814307eaffc2798876fc6f4d2d9b4a942`。27 個直接 pins、四個原始產品及五個封裝 executable 的 hash／大小相符；398 個固定來源及四個 build source vectors 已核對。兩個 private owner／supervisor 的結果傳遞差異、private fixture 與 runner 差異已全文閱讀，既有公開契約及 ScriptHost 未改。

原始一般 POST 的 aggregate=none 缺陷已由相同隔離路徑驗證修復：七個情境的保存回條與 raw 結果相符，成功回覆為 confirmed；unknown→confirmed、confirmed→unknown 及送出後取消都保留 unknown。GET 的 confirmed 沿用既有 typed host outcome，不能據此推定 GET 造成外部寫入。九個自建 loopback 請求逐一配對原 CONNECT／tunnel，八個 POST effect、一個 GET，取消情境只送出一次。14 個真實 ScriptWorker 的完整 run identity、原 own wait、reader／callback／HTTP／control join，以及 84 次實際 FD close 回條相符。

App 72790 原 own wait exit 0，agent 72814，核心 72820 的原 kernel binding 與封裝 executable 相符，原 shutdown／childrenJoined／reap 及 Logbook close 成功。97 個 fixture 斷言、10 個 runner 檢查及 109 個父讀回檢查只描述本次範圍，不作功能覆蓋率；父層 435 個 run-file 封存核對未由 T0 全量重複，T0 直接核對結果、生命週期及請求配對。原失敗與舊負例保留，未重跑不受改動影響的全部舊 HTTP 案例。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-38/A-HTTP-confirmed-T0-review.json)。

本次沒有 NSApplication、外部 HTTP、系統安裝或接管；原 owner readiness、實體切網／睡眠、跨 PID vault、腳本警告 UX 與完整 P5 仍待驗。A child `/root/producer_driver_1` 已有 started event，agent thread `01a123a3-2d87-7ca1-8d1c-b348a90e8660`；[契約](../evidence/full-v3-automation-1/P5-producer-driver-child-contract-1.json)記錄 gpt-6.1-sol／max 請求、actual serving metadata UNKNOWN、独立目錄與無 GUI 邊界。C 仍持唯一 GUI lease；六個 QUIC 的三階段回讀屬 worker 回報待封存接受，mesh 的 private driver 陣列鍵名問題正續驗，完整 v3 尚未通過。


### 2026-10-10 六個 QUIC 常數普通 GUI 有界接受（revision 39）

T0 接受 [六個常數的普通 GUI checkpoint](../evidence/full-v3-fields-1/gui-constant-mesh-gap-1/constants-checkpoint.json)，SHA-256 `cf59efed1206a8440ee7821eba7499546a0f8ba80478465625ea8e16d8ed73f4`。2,198 個原始／固定檔案 pin 核對相符，2,103 個來源 metadata 對上 build13；兩個 private driver 增量已全文閱讀，固定 binary `cd87442c906b827dc37bf62364e603dde7ffe638539b6dc14929e2206764aa3f` 相符。原生產品未因這兩個增量改動，未重複 hash 已接受的 2,101 個不變來源。

六個原 ID 共 24 個保存階段涵蓋建立、取消重設、同值重設、明示切換 ws sibling 後返回；每個 ID 最後保存值由另一 PID 重開、清除，再由第三 PID 確認省略。T0 核對逐 ID 完整來源與階段 lineage、各自實際事件及三個正常 Command-Q／termination／own wait exit 0：App 74849／75529／75824，catalog 74853／75534／75827 均有原 Process wait。第三階段沿用前次清除回條，只計省略確認；額外無效草稿機制亦保留其各自界線，不合併成合法配置證明。T0 直接檢視 inbound／outbound 兩張 App 圖，表單與 Inspector 的原生位置一致。普通 AppKit 操作不是硬體滑鼠／鍵盤輸入證據。

原 12 案在 mesh 陣列鍵名的 FAIL 保留；六個常數沒有第二個合法值，不宣稱不同值修改通過。後續 mesh 與五個欄位尚在分段驗證，其中新版檢視器水平裁切失敗待修，整批 12 案、完整 C4、核心合法性／運行及最終 A 整合均未通過。C 仍持唯一 GUI lease，完成當前安全單元後安排交回 A。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-39/C4-six-constants-GUI-T0-review.json)。


### 2026-10-10 mesh／三欄位 GUI 接受與安全交回 A（revision 40）

T0 有界接受 [mesh 與三個欄位 checkpoint](../evidence/full-v3-fields-1/gui-constant-mesh-gap-1/mesh-four-checkpoint.json)，SHA-256 `fba5b0efcf03dc6d627dc6584cf88e40e04a3dd766d31cea1d4ce5247b4d6f6b`。1,127 個原始／固定 pins、2,103 個匹配 build14 的來源 metadata、固定 binary `387ae469d060ea0e48e85ea41d5477d0edc9592fe62c6025c9386003b8c37188` 核對相符。唯一 private driver 差異已全文閱讀：原生陣列新增使用空鍵名，仍確認 index 等於當前 count；產品與公開契約未改。

四個原 ID 各兩次普通控制項保存，共八階段；mesh 的精確 server 子欄位由 `mesh-a.example.invalid` 改為 `mesh-b.example.invalid`，`server_port=443` 保持。其餘為 certificate_provider/http_client 的 keep_alive_period、domain_resolver 及 transport/idle_timeout。T0 核對各原 ID 與新 PID 的完整 source／context／stage lineage，只有最後保存值跨 PID；第三 PID 只讀確認清除後省略，不重計前次 clear。App 76561／76950／77225 各有正常 Command-Q、termination 及 own wait exit 0，catalog 76569／76954／77228 均由原 Process wait 回傳。mesh 與深層 resolver 實圖已檢視，沒有以整段 raw JSON 覆寫代替 mesh 子欄位修改。

[安全釋出](../evidence/full-v3-fields-1/gui-constant-mesh-gap-1/release.json) SHA-256 `056a302e5c855644b0f66f8d7f17c7c36fa8c5157b6792b6ac72a8611ce1cadb` 的四個直接 pins 與 12 份原始／固定生命週期檔案已核對；唯一 GUI lease 正式交 A 作腳本警告短回歸，C／C child 為 GUI 0。C 繼續合法 root 父驗收與原視窗大小的水平裁切修復準備。

原 12 案只有這 10 個完成各自有界流程；`sb142-0115edc58a87e354c7def33c` 有部分保存但 Inspector 水平裁切，仍未通過完整 GUI；`sb142-01227d651abae9a1d4defc72` 未執行。T0 直接檢視失敗實圖，表單／Inspector 越過側欄且右側控制出窗，不能以增大視窗或降低可見判準清除反例。核心合法性／constructor／runtime、硬體輸入、完整 C4 與最終整合仍未通過。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-40/C4-mesh-four-and-GUI-release-T0-review.json)。


### 2026-10-10 腳本殘留警告的前後 model 驗證接受（revision 41）

T0 接受 [警告 model checkpoint](../evidence/full-v3-automation-1/P5-script-hint-model-checkpoint-1.json)，SHA-256 `78f91168733aba4d9336b51757db4a35b745af9c53e47ce8dc33e41a0440ae27`。26 直接 pins、前後各 399 固定來源／四個 raw products／五個封裝 executable 及 matching build vectors 相符；完整兩檔產品差異、相同 private fixture、共同入口／trace hook 及 runner 已閱讀。原 App 77124 的同一 19 項用例有四項殘留警告失敗；修正後 App 77449 全部通過，未解除的 dirty／busy 守門仍生效，既有模組、缺文件與個別取消錯誤保留。兩次均由原 runner own wait 返回，原工作／Logbook 回收成功，完整 trace 為退出前空陣列及 stop.enter／stop.noClientReturn。這是 injected Task 的 model 證據，沒有 NSApplication、真 ScriptWorker、Core 或 HTTP；實際 GUI 警告解除及完整 P5 仍待驗。準備時 import 編譯錯誤及 diff 檔案排序比對失敗另存原反證，不改 raw 結果。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-41/A-script-hint-model-T0-review.json)。


### 2026-10-10 合法原生保存配置的純解碼接受（revision 42）

T0 有界接受 [C 的合法 root 父驗收](../evidence/full-v3-fields-1/legal-root-parent-acceptance-1/review.json)，SHA-256 `348998f602407acd6f90fa2dfb47aab0c9b9b6942a93665d3f9d60ecca6eed25`。1,372 個固定 ID 各經原生 typed B→A 兩次實際保存，2,744 份 fresh controller CST root 原始 bytes 均送入新的官方 pure decoder request，全部 DECODER_ACCEPT。T0 直接核對 11,017 個相關 pins、完整逐 ID 保存／新 request／reply／不可變 revision lineage；父層 36,456 個檔案的全面覆核未再次全量重做。2,103 個來源 metadata 對應固定 build，2 個私有入口／fixture 增量已全文閱讀，既有 2,101 個不變來源承接已接受證據；binary SHA-256 `12c27aad9681388ccd4f3c89c31c6ee50991d6b409cac4df76cca7bcaea40069` 相符。

原生程序 75247／75706、decoder 75294／76297 均有原 own wait exit 0；catalog 75250／75709 有原 Process wait，沒有另加終止訊號。12 個 slash escaping 差異仍保留，解碼使用實際儲存 bytes。原 2,744 份 sentinel roots 的拒絕結果及 131 個受保護 admission UNKNOWN 保持；没有刪掉原 sentinel 來消除反例。這批沒有 GUI、新 PID 重開清除、constructor、資源載入或 runtime 證據；Go 1.26.7 source build 也不代表 Go 1.26.8 release binary 等價。T0 初次讀回誤把 canonical reply SHA 當 raw-line SHA，依既有契約修正覆核後通過，原產品與證據未改。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-42/C4-legal-native-root-T0-review.json)。

A 的 [GUI 安全釋出](../evidence/full-v3-automation-1/gui-release-3/release.json) SHA-256 `9daa1c06eb07bc1744395694dc58c3ad06cadccb396fbc0f5b011083cc6f6d4a` 已核對，App 79110 及 2 個真 JSC 79371／79390 均有原始退出／join 回條，10 個直接 pins 相符。唯一 GUI 使用權已交 C 驗證原 1220×840 裁切修復，A 維持 GUI0。T0 已看完 A 七張實際 WindowServer 圖，原 guard 的保持／解除與其他錯誤保留符合預期；正式固定來源 checkpoint 待封存。另發現正常取消後顯示英文 Swift.CancellationError，已交 A 以取消狀態與真失敗分流修正；不能以清除所有錯誤掩蓋未知回收或外部副作用。完整 v3 尚未通過。


### 2026-10-10 腳本守門提示普通 GUI 有界接受（revision 43）

T0 接受 [短 GUI checkpoint](../evidence/full-v3-automation-1/P5-script-hint-GUI-checkpoint-1.json)，SHA-256 `29133027991a2921dcec924da8db24caf48affd395b1f298f2392b95cacd4f4f`。45 個直接 pins、103 個原 run-file pins、399 個固定提供來源、四個 raw products 與五個封裝 executable 相符；來源唯一增量為已全文閱讀的私有 NativeScriptGUIChecks，產品與環境守門沿用 revision 41。App 79110 經普通控制操作及正常 Quit，原 own wait exit 0、owner childrenJoined、Logbook close 與完整 connection／stop trace 均匹配。

T0 直接看完七張原始 WindowServer PNG，未處理編輯、候選與執行中工作時提示存在；放棄、採用及真實取消回收後解除，另一個注入的工作區錯誤保持。兩個真 JSC 79371／79390 有原 wait、reader／callback／HTTP／control joins 及 12 次實際 FD close-return；trigger 分別為 syntax／editor，mock 均為 true，不混為同一欄位。原初始 phase 拒絕與父核對器 trigger 假設錯誤均保留。12 個 runner 觀察、42 個父讀回檢查及三個 GUI mark 不合併成覆蓋率。

正常取消後顯示英文 Swift.CancellationError 的新 UX 失敗仍未通過，已交 A 修正並保留原圖。這次没有 Core／外部 HTTP、physical mouse／keyboard、完整 P5 或最終 v3 接受；部分未發布 catalog 個別 wait 仍 UNKNOWN。A 為 GUI0，C 持唯一 GUI 使用權。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-43/A-script-hint-GUI-T0-review.json)。


### 2026-10-10 網路條件 Driver 的原探測回收修復接受（revision 44）

T0 有界接受 [producer／Driver 父驗收](../evidence/full-v3-automation-1/P5-producer-driver-parent-acceptance-1.json)，SHA-256 `2684d3aa29d4756196ec5c10c5d50789f8208dac7e131b9b56c54169d511357b`。48 個直接 pins 與 149 個實際選入編譯的來源已核對，完整 Driver 差異／唯讀 validator 與關鍵 fixture 已閱讀；六個原始 caseResult 對上結果檔，前版五通過一失敗、修正版六個通過。原未知就緒但 callback 已返回的工作，現在於逾時取消時使用完整 run 身分綁定的原 probe join 回條回收；callback join 未知的負例仍保留 active 且 retire=false。原執行中 executor 仍須等待其自身返回，不能用 probe 回條代替。

原程序 77598 exit 1、77731 exit 0 均有 own wait 和匹配 binary；两份實際 OS 初始 capture 的 generation／sequence／provenance／完整材料雜湊保持，但實體來源分類仍 UNKNOWN，沒有真切網。其餘探測／執行是注入的 Swift Task；不抵充真 owner readiness、JSC 子程序或最終 App XPC 驗收。父層完整 683 檔及 152 linked inputs 的審核未由 T0 全量重複；397 個提供來源、149 個編譯選入來源、408 個私有來源各有界線，十個 test stub 未編譯且不合併。A 僅整合 NativeScriptAutomationDriver 的產品增量，接續原 owner readiness；取消呈現交同一已完成 child 在新隔離目錄處理，子代理額度維持 1，舊封存輸出保持。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-44/A-producer-driver-T0-review.json)。


### 2026-10-10 1220×840 裁切修復及最後兩案 GUI 接受（revision 45）

T0 有界接受 [兩案 checkpoint](../evidence/full-v3-fields-1/gui-layout-two-complete-1/checkpoint.json)（SHA-256 `ddecd581df9f3b9c42388175e9d30fab29adc31905754401c8d137c93d2bbb62`）及[父視覺覆核](../evidence/full-v3-fields-1/gui-layout-two-complete-1/parent-review.json)。221 組原始／固定檔案、453 個唯一 pins、2,103 個匹配 build15 的來源 metadata 及固定 binary `79c93319a44f7d99e93f16e3afd44cf037a0972bb9e3809c54e42f36718a35c2` 相符。兩個增量已全文閱讀並核對：產品 EditorView 限定面板在可用寬度並使長文字換行；私有 driver 僅增加原 AppKit 捲動前後的幾何紀錄，完整可見判準保持。2,101 個不變來源承接既有證據。

handshake_timeout `sb142-0115edc58a87e354c7def33c` 與 udp_timeout `sb142-01227d651abae9a1d4defc72` 各有兩個普通 GUI 保存值，最後值由不同 PID 重開及清除，再由第三 PID 確認省略；第三階段不重計先前 clear。T0 核對原始事件、source／context／predecessor lineage，並直接檢視兩張實際 PNG。原 1220×840 視窗保持，rename-key 的 x=195、寬 994，表單與詳情沒有水平侵入侧欄或超出右邊界。App 80619／81008／81131 正常 Command-Q、own wait exit 0，catalog 80629／81011／81139 均有原 Process wait status 15。

原裁切反例保留，舊十案未重播；十二案是分別候選的有界成果，不能說同一最終 binary 已全部通過。合法 root companion、新 PID 清除、完整核心運行、硬體輸入與最終 A 整合的證據不互相替代。C 保持唯一 GUI 使用權，下一批按實測耗時擴大未覆蓋名單，A 維持 GUI0。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-45/C4-layout-two-T0-review.json)。


### 2026-10-10 新增四案普通 GUI 接受及批次失敗保留（revision 46）

T0 有界接受 [四案 checkpoint](../evidence/full-v3-fields-1/gui-wide-first-four-complete-1/checkpoint.json)，SHA-256 `7947cb4b5387a58290a456e71ede62e84caf23f8696c68c0ccbf223ea5fd9887`，及[父視覺覆核](../evidence/full-v3-fields-1/gui-wide-first-four-complete-1/parent-review.json)。501 組原始／固定檔案、1,016 個相關唯一 pins、2,103 個匹配 build16 的來源 metadata 與固定 executable 已核對。產品沿用 build15；唯一 Swift 增量是私有 cohort 上限由 24 改為 64，已全文閱讀。三個私有工具差異亦已閱讀，最終 sealer 明確保留原批次失敗及已完成前綴，不把部分通過寫成整批通過。

四個原 ID 涵蓋公鑰摘要、domain_resolver、dns01_challenge/ttl 與 handshake_timeout，各完成兩個 GUI 保存值、新 PID 重開及清除、第三 PID 省略確認。T0 核對實際不可變 revision 1／2／3 的配置、commit／metadata 雜湊、精確欄位值或省略，以及原事件／前階段 lineage；父 C 看完四張圖，T0 抽看公鑰摘要與深層 handshake_timeout。App 83484／84368／84654 均正常 Command-Q、原 own wait exit 0；catalog 83491／84374／84657 的原 Process wait 返回 status 15。第三 PID 不重計前次清除。

固定 48 案的 primary 仍為 FAIL：第 5 個 headers map_value `sb142-013a4652e294b0711277117e` 的原 hidden 回條保留，剩餘 44 案未完成。T0 直接檢視失敗图及當前可見控制項；父 C 定位為文字輸入重建後仍持有舊 view 的測試驅動問題，正修正重新定位及有證據的普通 GUI 復原流程。完整可見判準、原 ID／分母與最終返工保持。C 持唯一 GUI，A 在 GUI0 補 owner readiness 與取消呈現；核心運行、硬體輸入、最終整合及完整 v3 仍未通過。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-46/C4-wide-first-four-T0-review.json)。


### 2026-10-10 晚到腳本啟動回覆的取消模型修復接受（revision 47）

T0 有界接受 [取消競態父驗收](../evidence/full-v3-automation-1/P5-script-cancel-admission-parent-acceptance-1.json)，SHA-256 `13d031da708a19c020833b635e9bc873b3f13c3a52b140be7645a3d1f65892f1`。24 個直接 pins、前後各 323 個實際編譯來源及四個 header 均對上各自固定 archive；唯一編譯來源差異是 NativeAppScripts，共同 fixture 保持。T0 已全文閱讀產品差異並核對 15 案原始回條、原 Task／control 回呼次序與完整身分；前版 14 案失敗、48 個斷言失敗，修正版相同 157 個斷言全部通過。九種原生啟動或回收未知仍 close=false，重複取消沒有重送；外部結果 unknown 在原生回收已確認時允許關閉，但原值與可見失敗保持。此判準澄清在正式 before 與產品修復前固定，沒有重跑不受影響的舊 21 案。

模型程序 89569／89782 各有原 own wait exit 1／0，這是注入 Codable 回條與真實本地 Swift Task 的證據，沒有真 JSC／HTTP／GUI。父層 663 檔完整覆核未由 T0 重複全量執行；提供 399 來源、323 編譯選入、四個 header、332 linked-object pins 及未編譯十個 stub 分開，完整 SDK／cache 閉包未聲稱完成。

[原版真實反例](../evidence/full-v3-automation-1/P5-owner-admission-original-checkpoint-1.json) SHA-256 `8b3c55c3feaa262f049111ee09c20ef9ca20b22ee0e2e9e6d244a327957c8494` 已直接核對：402 個固定來源、四個 raw products、五個封裝 executable 與 matching build 相符；App 90016 回傳 close=true 時，同一 run 的 JSC 90035 仍 running，owner joined=false。失敗之後使用原 cancel／query 完成原 wait、reader／callback／HTTP／control 與六次 FD close，App own wait exit 1、owner／Logbook 關閉成功；後續清理不改寫先前失敗。先前另一次 [XPC 前置失敗](../evidence/full-v3-automation-1/P5-owner-admission-precondition-1.json) 原因仍 UNKNOWN，後次啟動成功不算已修復。

修正版真實 App／XPC／JSC 對照、完整 readiness、普通 GUI 與最終整合仍待驗，完整 P5／v3 未通過。T0 首次讀回誤將 Codable 省略的 finishedAt 當必填欄位，已依未完成狀態修正讀回，原證據未改。C 仍持唯一 GUI 使用權。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-47/A-cancel-admission-model-and-original-native-T0-review.json)。


### 2026-10-10 真實 XPC／ScriptWorker 晚到回覆取消修復接受（revision 48）

T0 有界接受 [真實前後對照 checkpoint](../evidence/full-v3-automation-1/P5-owner-admission-actual-checkpoint-1.json)，SHA-256 `2846f085bbbd6c0e3a072b4af2841e71505b982629c5e2d3e46fe89641492e18`。29 個直接 pins、修正版 75 個 run-file pins、402 個固定來源、四個 raw products、五個封裝 executable 與四產品 build source vectors 已核對。產品差異沿用 revision 47；另一項私有 fixture 增量僅為後續 readiness 案產生新的 synthetic input，已全文閱讀。實際取消案例、原 install／syntax 與 XPC helper 函式在前後候選 byte-exact 相同，另外 400 個來源不變。

修正版 App 90849／agent 90860 的原啟動回覆被暫時延後時，JSC 90862 確實仍執行。回覆釋放後，原 UI Task 追蹤同一 run，原取消流程在額外清理之前已完成 own wait、reader／callback／HTTP／control joins、child reap 及六次實際 FD close，才允許 close=true，狀態為「已取消」且沒有殘留錯誤。T0 核對前／中／後同一 run、完整 code／execution 身分與原回條；App own wait exit 0、owner／Logbook 關閉成功。額外 cancel／query 的 worker receipt 與先前已回收狀態一致，沒有用測後清理掩蓋失敗。原版 App 90016／JSC 90035 的反例仍保留。

這是固定 after-1 來源與 binary 的原生 App model／XPC／ScriptWorker 證據，沒有 NSApplication 或普通 GUI；lost／ambiguous admission 的多種負例仍限於 revision 47 模型範圍。後續 readiness fixture 更新須匹配自身候選，之前的 XPC 前置失敗原因仍 UNKNOWN。普通 GUI 取消、其餘 readiness／HTTP 與完整 P5／v3 仍待驗。C 持唯一 GUI，A 保持 GUI0。[T0 覆核](../../.backups/full-function-replan-20261009T011018Z/revision-48/A-cancel-admission-actual-T0-review.json)。


### FULL-V3 revision 49：增量事件記錄器隔離驗收；GUI17 來源預核（2026-10-10）

- T0 已完整讀取 private recorder 差異、journal 及五場景 fixture，核對父側編譯／執行來源與 binary、原 PID `92469` 的 wait exit `0`、實際 stdout／stderr 與報告。475 筆原始事件逐筆對照最終快照，index／PID／案例與模式切換、末尾收尾事件一致。callback 不重寫全量快照；兩份完整快照仍保留。前三個失敗場景明列後續寫入被拒絕，第四個以同一已審 fixture 的 `assertSticky` 執行與單一原回條檢查作證；不把不存在的報告鍵當證據。
- 自建只讀 FD 寫入、已關 FD 同步、完整快照寫入及已提交回條後進度寫入四個實際 I/O 反例均保留原錯誤；後續操作不能將狀態改回成功。這是 Foundation 記錄器的有限通過，尚不證明新的 App 整合、真 AppKit termination 或 GUI 效能。子包 172 檔閉合集由 C 父側核對，T0 沒有重做全包 hash 掃描。原編譯失敗保留；沿用正常繼承環境後可編譯，不據此宣稱已找到 SIGTRAP 的唯一根因。
- 下一候選可由 C 整合記錄器，wrapper／sealer 仍須核對最後失敗狀態、完整 raw event 順序與 body、正常 Quit 及原程序 wait；不能只讀中途成功檔。此許可不改固定輸入、原值、控制項、視窗邊界或 GUI 使用權調度。
- GUI17 的 2,104 筆來源 metadata 已與 build 前清單核對，其中 2,101 筆與已接受 GUI16 相同，僅三個 private driver 檔案改動；T0 已核對三個新檔實際 bytes 與 97 件封裝內容，產品來源仍沿用原已接受對照。來源清單 SHA `f9eed55d0efce7808f44691d2312fc3a17220f66de1b3bca61f75ec507bb608a`，App executable SHA `be467e5452e8dde5e09245ff7a470204c7de87e6e0139963c676209851338e0f`。三階段 GUI 回條仍待完整驗收；C 回報 primary 44 案／88 次保存、App 與 catalog 原 wait 完成，後續新 PID 清除及第三次省略回讀繼續。
- A 的 stale epoch 原失敗經回條證明是 fixture 將 `mock=true` 語法檢查誤算為晚到自動執行；先前「取消 Task 導致 audit 未寫出」的推論撤回，保留原失敗。修正分類後已越過該案例，但後續 HTTP confirmed 取消的呈現仍未通過，仍在核對原 cancel／query／UI Task 與回呼順序。不能用稍後 owner 已回收倒填先前取消成功；完整 readiness／普通 GUI 取消及完整 P5 均未提升。

證據：[T0 有界驗收及 GUI17 來源預核](../../.backups/full-function-replan-20261009T011018Z/revision-49/C-incremental-recorder-T0-review.json) · [原五場景報告](../../.build/full-v3-fields-1/parent-app-1/gui-checkpoints/incremental-events-parent-fixture-1/fixture-runs/730fa920-5d8f-4a2c-8ea8-af8d9d1552f2/report.json) · [原程序 wait](../../.build/full-v3-fields-1/parent-app-1/gui-checkpoints/incremental-events-parent-fixture-1/fixture-executions/730fa920-5d8f-4a2c-8ea8-af8d9d1552f2/wait.json) · [C 父側閉合集與差異核對](../../.build/full-v3-fields-1/parent-app-1/gui-checkpoints/incremental-events-parent-review-1/review.json)。


### FULL-V3 revision 50：原 44 案普通 GUI 三階段有界接受（2026-10-10）

T0 已接受 GUI17 固定剩餘 44 案：30 個 ref target、8 個 branch、4 個 array item、2 個 map value。原 GUI16 的整批 48 案失敗與第五個 map 控制項失敗保持原紀錄；先前已接受的四案未重播，本次也未將舊整批改判成功。

- primary `86504` 完成 88 個不同值的實際保存；新 PID `92453` 完成 44 次普通清除至省略；第三 PID `92919` 唯讀重開確認 44 份省略與來源／表單狀態。三個 App 都走正常 Command-Q、原 wait exit `0`；三個原 catalog PID `86509／92458／92924` 的 wait 返回 `15`，不是額外 observer 推定回收。
- T0 逐案對照三 phase 原始回條與 predecessor 事件、兩個固定 token 的 SHA／實際欄位值、132 組物理保存 config／metadata／commit 與 revision 1／2／3，以及最後 current 指標與清除省略。核對 455 件選定封存檔、89 件原 cohort／source witness；沒有重掃父側已封存的全部 4,881 件檔案。GUI17 來源／封裝沿用 revision 49 的核對結果。
- C 已檢視全部 44 張原圖，T0 核對 63 件畫面與父覆核支援檔，並新增檢視原 `domain_resolver` 分支與深層 `certificate_public_key_sha256/0` 圖；原 map 圖於前次已檢視。上下表單／Inspector 路徑一致，原 1220×840 邊界保持。某些值位於上方區域的捲動範圍之外，像素不單獨證明該值；本次值證據來自原操作、保存與回讀。physical mouse／keyboard、整份配置的 constructor／runtime、完整 C4 與最終 A 候選均未提升。
- GUI17 沒有新案例失敗，因此其新增普通 GUI 錯誤恢復路徑仍未實際觸發。舊 FAIL、protected 131、725 邊界、7 branch gap、2,227 原缺值組與固定 16,691 分母保持，不以此 44 案換算完整產品百分比。
- C 已安全交回本批 GUI 使用權，release SHA `5bcebe0c94b0a4e77fbfc6b87d6a2c89101e77f37aded95a1dd729512a77234c`。A 表示取消回收競態尚未形成可驗的短 GUI 候選；T0 因此明確再授 C 唯一 GUI 時段，限定既有下一 64 案 selection SHA `2f00a838240fe1d59fbd1ee25641618b64ef84dbab43865c6d7d25aa292effad`。新記錄器先完成來源／build／封裝與 wrapper、sealer 完整性檢查，再依原三 phase 執行；A 維持 GUI0。本 64 案完成後再交接，不連開其他批次。

證據：[T0 三階段與物理保存核對](../../.backups/full-function-replan-20261009T011018Z/revision-50/C44-three-phase-T0-review.json) · [原固定 44 案 checkpoint](../evidence/full-v3-fields-1/gui-wide-remaining-44-complete-1/checkpoint.json) · [逐 ID](../evidence/full-v3-fields-1/gui-wide-remaining-44-complete-1/by-ID.json) · [父側原圖覆核](../evidence/full-v3-fields-1/gui-wide-remaining-44-complete-1/parent-review.json) · [GUI 安全釋放](../evidence/full-v3-fields-1/gui-wide-remaining-44-complete-1/release.json)。


### FULL-V3 revision 51：取消回收原始失敗定位；獨立 Core 到期案例接受（2026-10-10）

T0 有界接受 [原始取消診斷 checkpoint-2](../evidence/full-v3-automation-1/P5-owner-scheduled-join-before-checkpoint-2.json) 與 [HTTP／DNS 原始端點核對](../evidence/full-v3-automation-1/P5-owner-scheduled-join-before-http-witness-1.json)。兩份報告的 14／4 個直接 pins 及原 run 的 25 個選定實體檔匹配；已全文閱讀私有 trace 增量，沒有增加 control 呼叫、額外 await 或改寫回覆。父側 402 來源及產品全量核對未由 T0 重做。

App 93519／JSC 93670 的 HTTP callback 已返回，原 cancelReply 仍為 complete=true、joined=false；同輪 queryReply 為 joined=true，完整 receipt 相符。四個原始 trace 階段確認 UI Task 返回後仍以原 cancel 回覆判定未確認，沒有以晚到查詢倒填。原 App／runner exit 1、UI 未確認訊息及未到達的 unknown-cancel 案保持；這次只接受失敗定位，不接受取消修復。checkpoint-1 的讀回器誤將 GUI 字串當數字檢查之失敗亦保留，checkpoint-2 比對實際型別及原值。

独立 Core 到期案例通過：原 Core 93666 回傳有效 DNS wire 結果後，私有確定性到期屏障等待同一 Core.stop；完整原程序／code／input 身分相同，原 wait、reader 與 FD 關閉有回條。最終結果為 unknown、scriptReadinessBindingExpired，不能因先前 wire=yes 判為已就緒。此為真 loopback DNS／原 Core 加私有屏障，非實體切網證據。A 與其既有 child 繼續修復 scheduled executor／completion receiver 的原 Task 等待；完整 P5 未提升。

C 的 GUI18 源碼／封裝已完成針對性預核：2,102 個不變來源承接 GUI17，兩個既有 private 檔與兩個新 helper 的實際 bytes 相符；建置 PID 93693 原 wait exit 0，來源保持，97 個封裝檔匹配。新 wrapper 會在原 App wait 後核對完整事件及正常退出，已全文閱讀增量；原 64 案仍在執行，尚未計通過。C 保持此 64 案的唯一 GUI 使用權，A GUI0；B 停止狀態、最終整合及完整 v3 未完成的界線保持。

證據：[T0 有界覆核](../../.backups/full-function-replan-20261009T011018Z/revision-51/A-scheduled-join-before-and-C18-source-T0-review.json)。


### FULL-V3 revision 52：Driver 原 executor／completion receiver 等待修復有界接受（2026-10-10）

T0 接受 [父側 scheduled-join 子包驗收](../evidence/full-v3-automation-1/P5-owner-scheduled-join-child-checkpoint-1.json) 的限定成果。兩個 Owner／Driver 產品差異、完整 validator、共同 fixture 及 coordinator complete／acknowledgeJoin 的重入關係已閱讀；15 個父包與 16 個 child completion 直接 pins、前後各 151 個編譯來源及 4 個 header 的 archive bytes 相符。父側全 1,341 檔核對未由 T0 重做。

同組 13 案／156 斷言：原版程序 96008 own wait exit 1，1 案及 123 斷言通過；修正版程序 96111 own wait exit 0，全部通過。修復保留完整 run／token 與兩個原 Task，等待 executor、receiver 各自返回後才移除責任；完成標記不單獨當作已 join。Driver 發起的內部取消由 Driver 等待，避免 Owner 回呼自我等待；retire 不再另行並行呼叫 finished。正常完成尾端、disable、retire、就緒逾時與同 runID 不同完整身分均有原始回條。

worker／callback 未知、Driver 身分錯誤或 UI 預期 binding 不符時，close 仍為 false。外部結果 unknown 在原生回收已確認時可關閉，但原 unknown／警示保持；真執行錯誤亦保留。原 UI 產品門檻未改。這些是原 Driver 的真 Swift Task 加來源抽取的 Owner／UI replica、注入 Codable 回條，不能抵充實際 JSC、HTTP、FD 或 GUI。首次真 App after 在 private policy 負例收集器停下，其原 FAIL 保留，修正收集器及完整實際 after 驗證繼續；完整 P5 未通過。封存 HANDOFF 將舊 13 案／146 斷言誤寫為 146 案，由父說明更正，凍結檔未改。

證據：[T0 針對性覆核](../../.backups/full-function-replan-20261009T011018Z/revision-52/A-scheduled-join-Task-T0-review.json)。C 原 64 案已完成 primary，清除與第三程序驗證尚在收尾；A GUI0、C 本批唯一 GUI 使用權與 B 停止界線保持。


### FULL-V3 revision 53：真 App／XPC／JSC 取消修復接受；GUI 交接 A（2026-10-10）

T0 有界接受 [同候選實際 after](../evidence/full-v3-automation-1/P5-owner-scheduled-join-actual-after-checkpoint-1.json)，SHA `0a05f376809ff38e6f3af4dd39227725f06b62e09715b56dd0e4368d8e08f083`。17 個直接 pins、402 個固定來源、4 個 raw products、5 個封裝 executable 與 30 個原 run 檔相符；相對原始 before 只有已審 Owner／Driver 及一個 private collector 變更。App 98087 原 own wait exit 0，40.26 秒；runner 13 項通過。18 個真 JSC 程序包含 12 個 mock 語法／隔離工作與 6 個 nonmock，逐一核對原 code／run 身分、own wait、reader／callback／HTTP／control joins 及 108 次 FD close，不能把 mock 工作說成實際外部通訊。

三種取消的四段原始 trace 均顯示：當次 cancel／query complete、joined=true，完整預期身分與原 receipt 相同，原 UI Task 返回後 join 判斷為 true。none 是 mock 模式的真 JSC，顯示「已取消」；confirmed 與 unknown 是 nonmock，前者 callback 已返回並保留確認結果，後者在自有 loopback 端點收到 POST 並套用測試效果後仍保留 unknown／警示。新 Core 98442 的有效 DNS 回覆後到期仍為 unknown，stale epoch 未晚啟動工作。這些是無 NSApplication 的真 App model／XPC／JSC／loopback 證據，普通 GUI、實體切網／睡眠／通知及完整 P5 未提升。

首個 after 的快負例收集失敗保留。新 private collector 的完整身分／policy／target 比對增量已審，但本成功 run 的 policy 負例由原 active snapshot 取得，新 audit fallback 分支仍未實際觸發，不能以此次成功宣稱該分支已驗。T0 讀回器兩處欄位形狀／名稱假設已依原資料修正，原件保持。

C 的 [封存前 GUI 釋放回條](../evidence/full-v3-fields-1/gui-next64-journal-1/lease-release-before-seal-1.json)，SHA `86dcfd3c86836ed6d3b6d692e9826de8baed61984b6cbf88c76d1c4b2486cc59` 已核對 21 個直接 pins。App 94688／96807／96949 均正常 Command-Q、原 wait 0；catalog 94695／96814／96954 原 Process wait 為 15、reason 2。實際 termination 的 journal 完整關閉，三 phase 原事件數為 22,632／3,621／2,085，耗時 1,333.88／110.81／63.32 秒；六 PID 後續 ESRCH 僅作補證。本批值封存因 escaped slash 判讀差異尚在修正，完整 64 案未正式接受；先交回 GUI 並不改判。

T0 已明確把唯一 GUI 時段交給 A，限定同一 `candidate-P5-owner-scheduled-join-collector-after-1` 的既有短取消／警示流程，在同候選晚到入場回歸通過後執行，完成正常退出後安全交回。C 維持 GUI0，並行完成無 GUI 的新封存器正反例及原 64 案封存。B 停止、完整 v3 未完成及安裝／TUN／簽署界線保持。

證據：[T0 實際回條及 GUI 交接覆核](../../.backups/full-function-replan-20261009T011018Z/revision-53/A-native-cancel-after-and-C-GUI-release-T0-review.json)。


### FULL-V3 revision 54：GUI18 原 64 案及 slash 編碼封存修正有界接受（2026-10-10）

T0 接受 [原 64 案 checkpoint](../evidence/full-v3-fields-1/gui-next64-journal-complete-1/checkpoint.json)，SHA-256 `6d89fbb8a45fc29ecf3088e22d52d29b71901ff119ef1728ca7013b6ab18fb72`。固定 64 案共 128 次保存、64 次新 PID 清除、64 次第三 PID 省略回讀；產品與 GUI18 來源／封裝承接 revision 51，沒有重新建置或重播先前通過案例。

- T0 核對 285 個相關 pins、全部 64 案三 phase 原始事件及 predecessor 關係、完整 journal 對最終快照及 driver 內容。三階段分別 22,632／3,621／2,085 筆事件；App 94688／96807／96949 正常 Quit、原 wait exit 0；catalog 94695／96814／96954 原 Process wait 返回 15／reason 2。另抽查四個具體 ID 的實體 config／metadata／commit revision 1、2、3 及封存副本，確認清除後省略。父 C 的全部 7,006 檔封存沒有由 T0 重做全量掃描。
- 原 sealer 因 transport 的两個字串 slash 表示不同而 FAIL，原失敗與輸入保持。T0 完整閱讀新 token reader、fixture 與 sealer；只容許 JSON 字串中 `/` 到 `\/` 的表示差異，實體 source／target SHA、完整 UTF-8 值、bool／number 區分、number lexeme、陣列／member 順序及其他字元均保持核對。父側 7 正例、19 反例與 128 份原保存 stage 通過；僅原 `sb142-11e92cb9f75b808bfbbe53cb` 兩 stage 為該編碼差異，沒有修改產品或回播 GUI。
- 父 C 已檢視 64 張原圖並固定程序鏈；T0 先前已看原 map／array 圖，本次核對相同 pin 與全部父圖像回條。邊界仍為原 1220×840；physical mouse／keyboard、實際 failure recovery、constructor／runtime／資源載入、完整 C4 和最終 A 整合保持未驗證。
- 三 phase 原程序合計約 25 分 8 秒；既有事件時間戳可觀察間隔含控制項、render、等待及 I/O，不當成單一操作延遲或唯一瓶頸，也不與不同 cohort 推論提速比。固定 16,691 分母、725／7／2,227／131 群與原反例保持。
- A 短 GUI 已安全退出，T0 核對 [GUI release 4](../evidence/full-v3-automation-1/gui-release-4/release.json) 的 17 pins、App 99070 原 wait 0／owner childrenJoined，以及 JSC 99399／99419 原 joins／12 FD close returns。T0 已看七張原 WindowServer 圖，取消後「已取消／子程序回收已確認」可見、英文取消錯誤不再殘留、其他注入工作區錯誤保留；正式短 GUI 及 matching admission checkpoint 待完整接受。目前 A／C 均 GUI0，唯一 GUI 由 T0 待分配；C 可先固定下一批原未覆蓋 64 案，不先啟動。B STOP 保持。

證據：[T0 有界覆核](../../.backups/full-function-replan-20261009T011018Z/revision-54/C64-GUI-and-sealer-T0-review.json) · [T0 285 pins 選集](../../.backups/full-function-replan-20261009T011018Z/revision-54/C64-targeted-pin-selection.json) · [C 父圖像與程序鏈](../evidence/full-v3-fields-1/gui-next64-journal-complete-1/parent-review.json) · [新 token reader 正反例](../evidence/full-v3-fields-1/gui-next64-sealer-value-repair-1/checks.json) · [原三階段耗時](../evidence/full-v3-fields-1/gui-next64-journal-complete-1/timing.json)。T0 原覆核命令已 exit 0，僅輸出 pin 清單被工具截斷致外層 JSON 讀回失敗；已恢復完整摘要並由相同 metadata 保存 pin 選集，未重跑產品測試。


### FULL-V3 revision 55：同一候選的晚到取消與七畫面 GUI 接受（2026-10-10）

T0 接受 [matching cancel GUI checkpoint](../evidence/full-v3-automation-1/P5-owner-matching-cancel-GUI-checkpoint-1.json)，SHA-256 `7a8aaf5339b79e495e58e5d81e42a5293bc74ac389d8ff34bd1eee9bf35cd4f6`，及[同候選晚到入場回覆](../evidence/full-v3-automation-1/P5-owner-final-matching-admission-checkpoint-1.json)，SHA-256 `18a9ecac1397bda6282e2400ebc976c8de53da6afab9c05335a71a791e953ec6`。兩者皆用 revision 53 已接受的同一 402-source vector 與 package `e7a55537…6838`，没有新產品／fixture 差異；四個 raw 與五個封裝 executable bytes 再核對相符。

- GUI 42 個直接 pins、103 個原 run-file pins 及全部七個 WindowServer 圖像／helper own wait／App 99070 與 window 100341 對應相符。T0 逐張檢视七幅原圖（2440×1736，工具顯示縮為 1888×1343）：未預覽、未採用、仍執行時 guard 保留；放棄、採用及實際取消回收後解除；取消呈現「已取消」「子程序回收：已確認」，沒有英文 CancellationError 殘留；其他注入工作區錯誤仍可見。原失敗圖片保留。
- 真實 JSC 99399／99419 分別為 syntax／editor，兩者 mock=true；原 wait／reader／callback／control／hostHTTP joins、完整 run 身分與 12 次 FD close-return 相符。App 正常 Quit、own wait 0、actual applicationWillTerminate、owner childrenJoined 與 editor／document／Logbook 關閉均已核對。本 GUI 直接記錄 ordinary cancel 控制項、busy 完成與隨後的原 query，沒有直接記錄 cancel reply 或 UI Task.value；後者來自 revision 53 同候選的獨立 headless trace，不能混為同一次 GUI 回條。
- matching late admission 9 個直接 pins 相符。App 98553 原 own wait 0；JSC 98585 在原啟動回覆延遲及取消開始期間仍 running，原 UI 取消完成後，同一 run `ED4924F9-89EC-412F-B581-9718FB0E04E0` 的原 wait／全部 joins／六次 FD close 已完成才允許 close=true，呈現「已取消」且 failure=nil。另行 cleanup query 與先前 receipt 完全相同，沒有拿後續清理抵充當時回收。
- physical mouse／keyboard、完整 P5／v3、最終整合均未提升；GUI 沒有 Core、HTTP 或 Panel 重播。部分未發布 catalog 個別 wait 仍 UNKNOWN；其他錯誤是注入 typed input，不稱真模組故障。revision 53 私有 audit fallback 分支仍未實际觸發；真實 confirmed／unknown HTTP 行為沿用其限定 headless 證據。
- 已把唯一 GUI 明示交 C，限定[下一 64 案 selection](../../.build/full-v3-fields-1/parent-app-1/gui-checkpoints/next-original-64-selection-2/selection.json) SHA `259e06e469834d961c807431523c8785c1f026d6371a90238b55da4eb3e4ba60`，沿用 GUI18。49 ref_target／11 branch／3 map_value／1 array_item，128 expected stages，原序號 1134–1738；T0 核對原輸入、成對值及 136 個既有排除 ID，16,691 分母不改。完成原三 phase 後安全交回，不自動連開下一批；A 維持 GUI0，續推原 P5 無 GUI 包。最終整合由 A 執行、T0 針對性驗收；不因舊 checkpoint 用語轉由 T0 接管。

證據：[T0 同候選有界驗收](../../.backups/full-function-replan-20261009T011018Z/revision-55/A-final-matching-cancel-GUI-T0-review.json) · [安全 GUI 釋出](../evidence/full-v3-automation-1/gui-release-4/release.json)。兩個工作包的檢查／回條數量保持各自範圍，不合併成完整產品覆蓋率；B STOP、免費 Apple Development 使用者簽署、實際安裝／TUN 與長測的原界線保持。


#### revision 55 派工補記：P5-subscription-scheduler-1

前述取消／GUI 包已接受，T0 已續派原 T1-A（`01a0fb0d-f41b-7242-bf34-6298353c76db`，原 Sol／max 設定）實作訂閱排程；不是僅等待新授權。A 保持 GUI0，沿用自有 staging／隔離輸出，可續用 1 個既有子代理額度；C 同時持有下一 64 案 GUI。T0 不接管產品實作或全面測試，B STOP 不變。

範圍承接主計劃 5.4／7.1c：預設關閉、啟用每日檢查，沿用五／六欄 cron、系統時區、DST 缺時略過／重複時一次，以及錯過預設不補跑、明示恢復後補一次。排程需綁定 document／source UUID、origin、format、版本及 generation；停用、切文件、來源變更後的晚到回條不能發布。取消及退出等待自身 Task、transport 與 callback；未保存編輯或 pending candidate 需保護並明示延後／略過。本包預設只取得可審查候選；不把手動 autoAdoptValidated 靜默擴成背景採用，不自動 apply 核心，也不喚醒系統。

A 應固定來源與設計後完成實作、正負例及隔離驗收：default-off／保存重開、due／重複／DST／missed、來源身分、並發與晚到取消，以及必要自建 loopback HTTP 的原 transport／handler 回收；保持原生配置 bytes 與採用、敏感資料、empty、local patch／selection 守門。public API、database schema 與私鑰維持受保護。私有持久化若遇契約限制，回報相依部分並續做獨立工作。新 GUI 控制項須等後續唯一租約再驗，不能拿 headless 代替。

訂閱排程設計補充：T0 原派工中的 URLSession 名稱是假設，經來源核對已撤回；實際 HTTPTransportSession／libcurl 的原 request、取消及 handler／程序／FD 回收才是驗收對象，不另造 URLSession 路徑。主方案原第 278 行的關窗要求一併保留：配置／排程不依附可見視窗，關閉視窗與真正結束 App 必須區分。T0 已指出既有 windowShouldClose、workspace.leave 與 subscriptions.closeAndJoin 的相依；背景取得候選不得重開視窗、覆寫未採用編輯或在關窗後默默失效。A 回報將由持續存在的 owner 持有排程，切文件先回收、真正退出才停止，關窗候選待再開審查；此為待實作設計，尚未當成 RuntimeAgent 架構、實際關窗或程序生命週期通過證據。


訂閱排程設計澄清（實作中，未接受）：T0 閱讀當前私有 `NativeAppSubscriptionSchedules.reconcileCurrent`，發現完整 binding 含 configuration revision，任何差異均把 enabled 設為 false。已要求 A 區分持續啟用偏好與單次請求身分：在途請求仍固定完整文件／來源／origin／format／currentVersion／配置／generation，變動後拒絕晚回覆並等待原 task／transport join；純同文件配置保存，或使用者明示採用同來源、同 origin／format 新版本，不應無提示永久停用每日檢查。安全回收且無 dirty／pending candidate 後，後續 tick 可按最新保存基準重新綁定、更新 generation 並持久化，不補跑舊請求。停用、tracking=false、移除、origin／format 或文件身分變更等授權範圍變化仍須停用／取消並明示。A 與既有 child 負責私有 engine 配合及正負例，不改公開 API；新增必要案例為不相關保存及同源候選採用後，下次排程仍可用，同時舊在途 reply 不得發布。這是尚未固定實作的設計修正，不是已通過產品或 GUI 證據。


### FULL-V3 revision 56：第二批 GUI18 原 64 案三階段接受（2026-10-10）

T0 有界接受 [selection-2 checkpoint](../evidence/full-v3-fields-1/gui-next64-selection2-complete-1/checkpoint.json)，SHA-256 `d8c7dd1022b11072bfde74ecda0ecc00428cbcb72724a6af06372ffcb437cd69`，以及[父側圖像／程序覆核](../evidence/full-v3-fields-1/gui-next64-selection2-complete-1/parent-review.json)與[安全釋放](../evidence/full-v3-fields-1/gui-next64-selection2-complete-1/release.json)。這批 49 ref_target、11 branch、3 map_value、1 array_item 共 128 次實際保存、64 次新 PID 清除及 64 次第三 PID 省略確認；原 16,691 分母及 725／7／2,227／131 群保持。

- T0 核對 matching cohort 與 selection 的全部原 ID／案例相同、136 個先前 ID 排除不變，再核對 264 個直接 pins、64 案的三 phase 原回條／前階段 events／原 metadata。三階段完整 raw journal 共 23,147／3,624／2,088 筆，逐 body 與最終 snapshot、driver 相同，連續 index、PID、mode、case 及實際終止尾端相符。
- App 1313／2475／2814 均正常 Command-Q、原 own wait exit 0；catalog 1318／2481／2819 的原 Process.waitUntilExit 返回 status 15、reason 2，沒有 observer 額外 signal；actual termination 的 journal 已完整關閉、沒有 I/O failure。耗時分別 850.67／265.39／166.14 秒，僅作此批觀察，不與不同 cohort 推論提速比。
- 父側 128 份保存 token 均為 exact；T0 核對全部原 witness pins 與原 stage，並抽查四種欄位各一個原 ID 的實體 revision 1／2／3 config、metadata、commit 及封存副本，精確兩值、清除省略與 current revision 3 相符。第三階段不重計前次清除。
- 父 C 已看完 64 張原圖，T0 核對全部父圖像回條並沿用先前實際看過的 branch 與 map 兩張原圖，雜湊未變；1220×840 邊界及 Inspector／表單路徑保持。GUI18 來源／97 檔封裝沿用已接受版本，未重新建置或重播舊案例；父 7,060 檔 archive 未由 T0 重做全掃。新 sealer3 與 closure 只更新 selection／cohort／release 來源，完整差異及守門已預核。

原裁切、driver 與 sealer 反例保留；本批未觸發的新 GUI recovery、physical mouse／keyboard、constructor／runtime／資源載入、完整 C4 與最終 A 整合仍未驗證。C 已交回 GUI，A／C 均 GUI0，由 T0 待分配；C 已獲准整理原 ID 去重覆蓋與各群缺口、固定下一批未覆蓋 selection，但未獲下一次 launch。A 續做訂閱排程及前述 binding 設計澄清；B STOP、免費簽署分工及實際安裝／TUN 界線不變。

證據：[T0 限定覆核](../../.backups/full-function-replan-20261009T011018Z/revision-56/C-selection2-GUI-T0-review.json) · [264 pins 選集](../../.backups/full-function-replan-20261009T011018Z/revision-56/C-selection2-targeted-pins.json) · [逐 ID 原始掛接](../evidence/full-v3-fields-1/gui-next64-selection2-complete-1/by-ID.json)。


#### revision 56 覆蓋盤點及獨立子包派工

T0 已全文閱讀新的既有索引彙整工具，核對 [coverage-and-next-work](../evidence/full-v3-fields-1/gui-next64-selection2-complete-1/coverage-and-next-work.json) 的 15 個直接 pins 及原 ID 集合。200 個原 ID 曾有普通 GUI 行為，其中 189 個具相應原圖／三程序有界索引，11 個舊案例仍缺完整 Inspector 或原 catalog wait；不把舊安全草稿提升為完整成對值通過。1,372 成對值中 182 個已有成對值 GUI，尚缺 1,190 個（1,189 從未做普通 GUI，加一個早期有限草稿案例）。

原固定群的剩餘有界 GUI 為：725 boundary 尚缺 724；7 branchGap 均有各自限定 GUI，但六個常數沒有第二個同分支合法值；2,227 原無 supplied token 組尚缺 2,045；131 protected admission 全部保留限制。群組互有重疊，不相加成新分母。原非 flagged 的 14,457 IDs 也沒有因 headless／decoder 結果提升為完整 GUI；原 16,691 分母及最終整合要求不變。[T0 索引核對](../../.backups/full-function-replan-20261009T011018Z/revision-56/C-coverage-accounting-T0-review.json)。

T0 已准 C 在既有 1 個 child 額度內立即並行實作 724 nonvalue boundary 前置 builder，優先續用核實 Sol／max 的既有 child、不再委派。child 獨佔 parent-app-1 下新的隔離目錄，舊 mapping／schema／recipe／staging 唯讀；C parent 負責驗收整合並繼續下一 64 案準備。新 builder 須精確綁定原 owner、dimensions、canonical escaping、原 expected／U-M-B／mask，缺失、多義、錯誤 branch 或來源 pin 必須拒絕，保留全部原 ID。正負 fixtures 只驗證前置生成，不增加 GUI 通過數，也不製造 boundary 可填值或 clear pass；無材料／Keychain／私鑰、GUI、core、helper 或系統網路操作，無 B STOP 相依。T0＋A＋C＋兩邊各 1 個 child 的活躍／預留上限維持 5。

A 的上一執行回合於 2026-10-10 遭服務 stream disconnected 中斷（request ID `218d6afd-223b-460d-bb9e-4b671536b711`），最後為排程新檔整合及第一輪編譯失敗修正；這不是自動審查拒絕，也不是 B 的 SYSTEMriskSTOP。T0 已在相同 A 對話續接一次，要求先核對原檔及 existing child 狀態、單一 writer，再完成原訂閱排程包；沒有重建任務或重做已接受取消／GUI 成果。新的排程仍未接受。


selection-3 調度補記：T0 已全文閱讀選取工具，核對 16 個直接 pins、原 16,691 IDs 與 1,372 成對值、排除 200 個已執行 ID 後的 1,189 eligible，固定原順序首 64 案。selection SHA-256 `ea3bd941411420ddb8ccd78d8fcda4e375979765f3baf0b38d214bf618552bff`，原序號 1743–2388，40 ref_target／15 branch／8 array_item／1 map_value，共 128 expected stages；原輸入、metadata、value pair 逐案相同，沿用同一 GUI18 binary 與 1220×840 守門。[T0 precheck](../../.backups/full-function-replan-20261009T011018Z/revision-56/C-selection3-T0-precheck.json)。T0 已明確將唯一 GUI 租約交 C，僅限此 selection 的完整三 phase；matching cohort／sealer／closure 須精確對應，完成正常原程序回收後安全交回，不自動執行再下一批。A 保持 GUI0，續做排程模型／loopback及持久化；C 的 boundary child 可並行但無 GUI。新批尚未接受。

A 已由相同對話恢復至回合 `01a1248b-42ae-7f33-ada9-9905f23ba2eb`，沿用原工作目錄及唯一 child。四產品 matching build 的來源穩定且 exit 0；Agent、Helper、ScriptWorker raw binary 據 A 比對沿用原基線，App 新增排程仍在實際模型與 loopback 驗證。此處只記錄執行進展，未當作新排程包或普通 GUI 通過。


A 服務阻塞補記：上述恢复回合後再次失敗，request ID `6e0b339a-8696-40bb-b364-35c064fbfc71`；GUI 調度訊息觸發的續回合 `01a12492-919b-7551-a07a-8e2bb39ad2f1` 亦於約 33 秒內 stream disconnected（`7fafbc8e-40ef-47ae-b778-aa90cc15458b`）。T0 退避後在原 handle 有界續接一次，回合 `01a12494-b996-7060-9a89-097c02a75d57` 在未產生新工具工作前再次約 32 秒失敗（`cedff3e1-900b-45b0-af6d-d1a9b6598846`）。現停止自動重複重試 A，不改模型、不重建對話或由 T0／其他代理接管繞過；保留 A 及其 child 的容量／所有權待核對。這是服務連線錯誤，與 B 的 SYSTEMriskSTOP 分開記錄。

A 最新實際 run `p5-subscription-scheduler-20261010T064651Z-58bc72e8`／App 4995 原 own wait exit 1，手動 fetch 已產生候選，隨後 NativeRuntimeFailure；尚未到排程後續案例。原 package `8b08186fa47171b1cca93ae7020566889eb7633da824d4534ad3a8aed680706b`、原失敗輸出與 loopback handler/socket join 證據保留。排程包狀態為未通過／服務受阻，397 個 Swift source vector 也不能代替先前 402 個含 C/header 的全來源集合；後續須按實際包含範圍核對。C selection-3 的唯一 GUI 與 boundary child 不受影響，继续已授權獨立工作。


### FULL-V3 revision 57：第三批 GUI18 原 64 案三階段有界接受（2026-10-10）

T0 接受 [selection-3 checkpoint](../evidence/full-v3-fields-1/gui-next64-selection3-complete-1/checkpoint.json)，SHA-256 `45e0be34c852b039e51346c4ca3b03de116b287bf87778019838210f1edc1d03`。同一 GUI18 binary `382b94c92c62e81a4a15f3b93d5f1a5e52598528646b1fd89fd19e0528a16bef` 完成原 64 IDs、128 次兩值保存、64 次不同 PID 清除與 64 次第三 PID 唯讀省略；原固定 selection、U/M/B、mask、版本及 16,691 分母保持。

- T0 核對 325 個直接交接 pins，全部原 64 案 metadata、三階段及 predecessor 事件；三階段完整原始事件分別 24,426／3,709／2,173，body、連續 index、PID、mode、case 與完整快照、driver 相符，實際 termination 已 closed 且無記錄 I/O 失敗。
- App 5464／6899／7361 均普通 Command-Q、原 own wait exit 0；captured catalog 5488／6904／7366 均原 Foundation.Process wait 返回 termination 15、reason 2，沒有額外 observer signal。各 App 耗時 927.495／309.196／166.928 秒，合計 1,403.619 秒；這是本批實測，不推算不同 cohort 的提速比。
- 128 份實際保存來源均已核對精確 token SHA 與完整型別值；126 份原 token exact，另兩份 `sb142-25abdae2a5dd243b87bb93aa` 的 transport 物件只有字串 slash 編碼差異。T0 首次用原 token SHA 直接相等的唯讀檢查過嚴而停止，按既有已接受 verifier 核對原保存 bytes、數字 lexeme、成員／陣列順序後通過；未改原預期或產品。
- 抽查 array、branch、map、ref 各一個原 ID 的實體 revision 1／2／3 config、metadata、commit、current revision 3 與封存副本，兩值精確、最後省略。T0 實際檢視的三張原 App hosted NSWindow 圖與本次封存 pins 相同，表單／Inspector 路徑及 rename 控件保持原 1220×840 界線；父 C 全 64 張的逐圖檢視回條已接入。本圖與 NSControls 證據不冒充實體鍵鼠或整個桌面擷取。
- 父側 7,228 檔封存沒有由 T0 全量重掃；2,106 來源與 97 bundle 成員沿用既有相同候選核對，未重跑成功 GUI、decoder 或產品檢查。[T0 有界驗收](../../.backups/full-function-replan-20261009T011018Z/revision-57/C-selection3-GUI-T0-review.json)及[直接 pins 與保存檢查](../../.backups/full-function-replan-20261009T011018Z/revision-57/C-selection3-targeted-pins.json)保留具體範圍。

[原 parent review](../evidence/full-v3-fields-1/gui-next64-selection3-complete-1/parent-review.json)與 [GUI release](../evidence/full-v3-fields-1/gui-next64-selection3-complete-1/release.json)已核對，release SHA `9b0f54107a2de42fde51d71083e9e873217049ac97f54e16b05f3d2a5a8e9936`。目前 A／C GUI0，唯一 GUI 使用權由 T0 未分配；C 只做 boundary 父驗收與下一包準備。

下一包優先準備一次固定 256 個尚未執行原 ID、4×64 分段沿用 GUI18 的共同 manifest／wrapper／sealer／closure 契約，以減少重複工具與逐批交接；尚未放行新 GUI。每段保留兩值、原圖、保存／新 PID 清除／第三 PID 回讀、完整 journal、原 own wait 及遇錯停止，不降低判準或改原 ID。相容 context 的成本共用只作後續可行性分析，未實作。

boundary child 724 前置包已產出，仍待 C 父驗收，不增加 GUI 通過數。A 訂閱排程仍為未通過／服務連線受阻，停止自動重試與保留所有權；B SYSTEMrisk STOP 不變。新 GUI recovery 未觸發、完整 C4、最終 A 整合、constructor／runtime／資源、免費簽署、實際安裝／TUN 與長測仍未驗證，完整 v3 未完成。


### FULL-V3 revision 58：724 邊界前置資料接受與下一 256 案固定（2026-10-10）

T0 有界接受 C 的 [boundary 父驗收](../../.build/full-v3-fields-1/parent-app-1/boundary-preparation-parent-acceptance-1/parent-review.json)，SHA-256 `6fd0708dee0eb407303959c2b4a655b807388a414834d3020e5be24cada16b67`。父程序 8291 原 Popen wait exit 0、stderr 為空；最終 builder `d0ce91038aa890902e40ea525930733fbd787e45860912551767234dcb9ff246` 在父側實際完成 1 次全 724 案產生及 34 次有效 fixture 呼叫（2 正、32 負），全索引 bytes 與封存子包一致。舊 mask 等值負例已明列被取代，沒有冒充最終 guard 證據；原 schema、control、mask／integer 接線失敗均保留。

T0 閱讀完整父 reviewer 及 builder 的 pointer／escaping、精確整数與 branch、owner／dimension／metadata／mask 對應、production identity、protected／nonvalue 狀態及輸出界線；核對 19 個直接 pins、全部 724 個原 ID／原始輸入 bytes／精確 owner 和分層 mask。648 案有原 owner input，76 案只有 catalog 精確 owner row，不捏造輸入；原 root boundary `sb142-4d48cc017e7fc672454d1b01` 保留。七個原來源 pins 相符，父 807 檔完整封存與 child 41 次原 Python 呼叫沒有由 T0 重做。詳見 [T0 前置資料驗收](../../.backups/full-function-replan-20261009T011018Z/revision-58/C-boundary724-T0-review.json)。

此包只準備原 owner／分支／維度及 NFC／NFD、slash／tilde 鍵名操作資料。追加鍵仍明示為 additionalProperties=false 的無效 editor 草稿；boundary 沒有合法可填值，不記 different-value 或 clear pass。GUI member node／geometry／實際操作、decoder／constructor／runtime 與 final A 仍 UNKNOWN；沒有新增 GUI 或系統接管證據。

更新後的[原 ID 覆蓋索引](../evidence/full-v3-fields-1/gui-next64-selection3-complete-1/coverage-and-next-work.json) SHA `346eb43e2316b0e688d7673b51381ddebc7e82e563b84a6ed9506673346f42d8` 已核對：264 原 ID 曾有普通 GUI，253 有對應完整 Inspector／三程序的有界索引；1,372 成對值中 246 具有成對值 GUI，剩餘 1,126（1,125 未執行與 1 個舊有限草稿）。固定群剩餘 boundary 724、branchGap 0（原六常數無第二合法值限制保留）、withoutSuppliedTokens 1,981、protected 131；群組有重疊，不相加成產品完成百分比。原 14,457 非 flagged IDs 及 16,691 總分母未因其他層證據提升。

下一 [256 原 ID 固定 manifest](../../.build/full-v3-fields-1/parent-app-1/gui-checkpoints/next-original-256-four-shards-selection-4/selection.json) SHA `e622ae2feebacb9073acdef34a864f7350e1b8f3a6bc0789d550f7edddb10a26` 已完成 T0 清單預核，尚無 GUI 使用權。排除全部 264 曾執行原 ID 後，取原順序首 256 個未执行合法成對值，185 ref_target／52 branch／11 map_value／8 array_item；4×64、共 512 預期保存 stage，原序號 2390–5276。T0 全文閱讀選取／索引工具，獨立核對 16 個 pins、集合、各段顺序、原 input／metadata／pair／branch 及候選身分；不重掃同一 GUI18 的來源或封裝。[T0 selection256 預核](../../.backups/full-function-replan-20261009T011018Z/revision-58/C-selection256-T0-precheck.json)。

C 可在既有 child 額度 1 內，續用已封存 boundary 的原 handle，在全新 batch256-tools 目錄並行實作共用 manifest admission／wrapper／sealer／closure 及必要反例；舊 boundary 永久唯讀，C parent 負責固定清單、整合與驗收，child GUI0、不再委派。共用工具須保留精確段次序、原值／視窗／journal／own wait、錯誤不得啟下一段與安全退出；不得複製四套工具、修改 GUI18 binary 或以準備授權啟動 GUI。待工具及父驗收固定後，T0 才授一次有界 4×64 使用權。A 及其 child 所有權／容量仍保留，A 服務受阻停止自動重試、B SYSTEMrisk STOP 及完整 v3 未完成狀態不變。

#### revision 58 分工補記：邊界 GUI 隔離準備

2026-10-10 07:41 UTC，T0 已授權 C parent 在全新 `boundary-gui-preparation-1` 目錄準備普通 GUI driver、cohort 及隔離編譯，與原 child 的共用分批工具並行；此處記錄派工，尚無新 GUI 驗收結果。先取未執行的小批，涵蓋 root、nested、array owner、多維、branch 及只有 catalog owner row 的群組，沿用已接受的原 boundary 普通操作機制，保留原 ID／owner／分支 literal／dimension／UTF-8 鍵名及 U/M/B／mask。

準備範圍包含新增／取消、兩鍵、改名／移動／移除、保存重開及對應觀察；additionalProperties=false 仍為無效草稿，不創造合法 boundary 值、different-value 或 clear 通過。76 個沒有原 input 的 ID 只能使用原 catalog owner context，不能補造輸入。GUI member node 及 geometry 留待實際操作觀察。既有 GUI18 staging、來源、binary、bundle 及固定 256 清單保持不變；新產品缺口先交具體位置與最小提案，不改舊候選。此授權不包含 App GUI 啟動、core／helper／系統網路或受保護資料操作。C parent 優先驗收 child 的共用工具，再交 T0 核對及分配唯一 GUI 使用權；目前 A／C GUI0。


### FULL-V3 revision 59：六個原邊界 GUI 候選的隔離準備接受（2026-10-10）

T0 有界接受 [boundary 六案準備](../../.build/full-v3-fields-1/parent-app-1/boundary-gui-preparation-1/outputs/parent-preparation-review.json)，父報告 SHA-256 `c881098a6e76b37a1fed72214e69a5a1ea0fadff6766d34d5a4814040115d789`，cohort `b2f2ebff140497c720e178946e6868de24b0ad16ecb31f2caee0ca867725fee8`。這是來源／固定案例／編譯及封裝準備，App／catalog starts 皆 0，尚無 boundary GUI 使用權，沒有增加 GUI 通過數。

六個原 ordinal 57／59／96／128／4389／8870 均未在先前 264 個已執行 ID 中；涵蓋 root、nested、array owner、雙陣列維度、四個 literal branch 及兩個只有 catalog owner row 的案例。T0 核對全部六份原 input bytes、整份 accepted boundary index row、owner／dimension／branch／分層 mask、原 U/M/B 及原順序。資料最大維度是 2；兩個 catalog-only owner 未製造 input。追加未知鍵仍為無效草稿，boundary 沒有值修改或 clear 通過。

隔離 stage 的 423 個來源向量包含 422 個 GUI18 原來源與一個新 private helper；419 個原來源向量未變，只有三個 private driver 接線／觀察差異。T0 全文閱讀新 helper、三份差異及 prepare／check／build2／seal 工具，抽查原 form／dimension 取得方式；普通操作順序及嚴格 clip driver 沿用既有版本。首輪 compiler 11384 原 wait exit 1 的 MainActor 標註失敗保留；移除不需要的標註後 compiler 11886 原 wait exit 0。四個父 Python 原 wait 依序 0／1／0／0，最終包內 binary SHA `47fba226804c8189539f15560912741107cf3f32aef78add5f48f10e16ddcae3` 與成功編譯一致。

新 bundle 的 95 份 public metadata 向量與 GUI18 相符，共 97 個成員；沒有 runtime executable、材料或簽署操作。T0 核对 56 個直接 pins、最終包內 binary、關鍵來源及全部三份 diff；父已封存的 565 件固定檔案及 423 來源沒有由 T0 重掃或重建。原 scratch／cache 明列不在交付封存內，包內 binary 為独立固定副本。[T0 準備驗收](../../.backups/full-function-replan-20261009T011018Z/revision-59/C-boundary6-preparation-T0-review.json)保存核查界線。

實際 owner／member node／branch／dimension 操作、Inspector 圖像、實體保存來源、完整 journal、正常 Q、三個 App／catalog 的原 wait 及恢復仍未驗證。下一 256 案的 master／GUI18 不變，C 正優先完成共用工具父驗收；兩包均尚無新 GUI lease。A 服務受阻停止自動重試，B SYSTEMrisk STOP、最終 A 整合、免費簽署、實際安裝／TUN 與完整 v3 未完成狀態保持。


## 2026-10-10 FULL-V3 revision 60 — 共用 256 欄位工具接受與一次 GUI 分配

**本次新增接受為工具準備，不是 256 個欄位 GUI 已通過。** T0 已接受 C 父側封存的共用工具包，並依既有實作授權核發固定 master 的一次隔離 GUI 分配。4 組各 64 個原始 ID 共 256 個、預期 512 個不同值保存階段；原 ordinal 2390–5276、先前 264 個已執行 ID 排除、16,691 固定分母及各固定群保持。六案 boundary 候選僅保留 revision 59 的來源／編譯準備接受，未獲 GUI 啟動授權。

- 父側 [工具驗收](../../.build/full-v3-fields-1/parent-app-1/batch256-tools-parent-acceptance-1/parent-review.json) SHA256 `586e35f6ecec4e41e16afb72021fe62763497c68810549ebe596ff31c246c5bd`；completion `3bf22a6ee12ffc9eea030bc513c410b15fcabaca342cf4da5f968a4caa508029`；父包 421 個檔案含兩個 envelope，子包 2,029 個含 envelope。父完整核对所有子包、110 個子側原始 Python waits 及 sealer／closure 實體 body 的列明差異，原 65／31 個 assertion 保持；T0 未重掃這些全量檔案。
- 最終來源的 88 次父側 CLI 全部符合預期（15 正例、73 反例），原主程序 PID 16654／wait 0；四個 filesystem component（含缺 admission 拒絕）及競爭檢查通過，父 PID 16785／wait 0、兩個 actor PID 16787／16788、原 waits 0／2、stub counter 1。最終封存前 verifier PID 17174／wait 0；父側總計 96 個 Python 原 wait。這些不是 App／GUI 或斷電證據，準備阶段 App／accepted GUI runner starts 均為 0。
- 原父側排序比較失敗 wait 1、當時 source／stderr、子側三個錯 guard fixture 與失敗紀錄保留。六個較早 source hash 缺匹配實體 preimage，維持歷史未重建，不回填；本次接受以新的 final-source 檢查為基礎。
- T0 [針對性來源與原始回條覆核](../../.backups/full-function-replan-20261009T011018Z/revision-60/C-master256-common-tools-T0-review.json) SHA256 `064a5d1e827bc7f6e0862ef0b0ab83a63f4b32f6e4f5c558c6629526729daa20`：全文讀取四個共用來源、父側檢查與封存來源、實體衍生差異，直接核對 81 個不同檔案 pin、八個選定原始 CLI wait／raw guard，以及固定 master／四 shard／前次 release／最終來源安全副本。未重跑 88 項或 component，未重掃 GUI18 的 2,106 來源／97 bundle metadata，也未重播已接受 GUI。

**一次 master GUI 授權已核發，執行結果待 C 回報。** 新 [T0 明確授權](../../.backups/full-function-replan-20261009T011018Z/revision-60/C-master256-T0-authorization.json) SHA256 `83a5e8468795ff49410f2a89762b0b723a67227a58c8588cc712f10a63a9d515`，與 [GUI lease](../../.backups/full-function-replan-20261009T011018Z/revision-60/C-master256-GUI-lease.json) SHA256 `eadc6015ecb5ebbe4a399c13c6200b09fe4453322ed2ab95a070773e2fff9571`，只授予原 C chat `01a11e39-b55a-7651-a858-6492b7f329c4`。master `e622ae2feebacb9073acdef34a864f7350e1b8f3a6bc0789d550f7edddb10a26`、GUI18 binary `382b94c92c62e81a4a15f3b93d5f1a5e52598528646b1fd89fd19e0528a16bef`、lease ID `t0-selection4-master256-20261010-revision60` 固定；執行用父包唯一 accepted-copy 的四個同 bytes 工具。前次 release 僅是前置證據，不是這次授權。

每組須依序 primary → 新 PID reopen-clear → 第三 PID reopen-readonly；完成逐 ID 原始 metadata、保存 token／原文、全部事件 journal、普通控制項與 1220×840 App hosted NSWindow pixels 的父側實際檢視、原 App 正常 Q／owned wait 及原 catalog Process wait，才能封存該 64 項並續行下一精確組。前三組關閉 App 後仍由 C 保持同一 GUI 分配；第四組完成後須合併全部 256 IDs／512 stages／12 App 與 12 catalog 的原 wait、24 個原 PID 新 absence 才釋放。任何 FAIL、sticky IO、中斷、未回收、舊 state 或 pin 不符均停止相依啟動，保留失敗，不自行另授 lease、不跳案或重播。

容量保持 T0＋C parent＋C child 額度＋A 及其 child 預留最多 5；目前唯一 GUI 分配 C，A GUI 0、同時 App 上限 1。A 連續服務錯誤後不自動重試，訂閱排程未通過與整合依賴不提升；B SYSTEM 受阻維持停止。未授權啟動下一 master／boundary App、修改產品來源、安裝 helper、TUN、真系統網路、簽署或私鑰操作。完整 C4／P1／P0–P7、final A、免費 Apple Development 簽署及完整 v3 均未宣告完成。


## 2026-10-10 FULL-V3 revision 61 — T0 目標與開發成本回顧

使用者要求 T0 回顧現有成果，評估偏離目標、不需要的功能、過度開發／設計／測試，並建立每小時回顧。**結論：產品範圍大致對準主方案 7.1c，執行方式已再次過度偏向驗證基礎設施，整合交付落後。** T0 對過細分包、逐批放行和過重的取證要求負有管理責任。10 月 6 日已指出相同問題，本次未持續守住修正方向。

### 成果與未完成邊界

已交付基線仍是 candidate-16 的 72 類基本新增／修改／保存重開與 144 輪比對。後續隔離成果包括原生欄位／Inspector 與裁切修復、版本回讀與補償恢復、Logbook／腳本／HTTP／Panel／取消等局部接線，以及免費 Apple Development 的封裝準備。這些各有固定來源及局部證據，有實際價值，但未合成新的完整 P0–P7 交付版。原 81 列狀態不能用子包 PASS 或欄位數推算成產品完成比例。

真正交付缺口仍包括：A 的訂閱排程原 run 未通過且服務連線受阻；B 的完整平台 backend／broker 在 SYSTEM 停止邊界；各包最終整合、部分原生 chooser 與完整功能 GUI；實際使用者簽署、安裝、TUN／遊戲／恢復及長測。全量 editor／官方 decoder、隔離模型及 App hosted bitmap 各自只證明自己的層次，不能抵充未完成的產品、physical Desktop 或系統效果。

| 評估 | 判斷與依據 | 執行修正 |
|---|---|---|
| 目標偏離 | 功能目標保持；工作優先順序已偏移。最近 revision 56–60 主要增加欄位批次、準備器、控制工具與封存，尚未產出新完整整合 App。 | 以可用產品流程及交付阻礙排優先順序，不用證據產量衡量進展。維持 7.1c 完整功能順序，不擅自退回舊首版／MVP 範圍。 |
| 不需要的產品功能 | 目前沒有充分證據判定腳本、Panel、Logbook、版本回滾或平台 adapter 可刪除；它們均在 P1–P5 或必要 F 範圍內。罕見原生類型的可配置性也是要求。 | 不刪功能、不重建專案；停止新增不能對應必要產品行為的支線。Surge 另案、付費分發與未授權系統功能不擴入。 |
| 過度開發 | 私有驗證支線確實過重。僅 master256 工具的子／父包已有 2,029＋421＝2,450 檔，包含來源、fixtures、原始紀錄及 envelopes；準備本身沒有新增 GUI 通過 ID。 | 凍結既有可用工具，優先利用其成果；不再因下一組 ID 換 locator 而建立新工具系列、候選或封存框架。檔案數僅定位成本，不代表全部可刪。 |
| 過度設計 | 四個共用控制工具合计 94,838 bytes／829 行，包含多層授權、state、history、closure。隔離資料、精確 binary、唯一 GUI owner、原 wait 有必要；為低副作用 GUI 準備大量工具自證，成本已不成比例。 | 不新建通用框架，不全面重寫已接受工具；僅在具體缺陷阻擋下一個必要流程時作最小修正。真 root／XPC／私鑰／資料恢復的必要信任與回收條件保持。 |
| 過度測試 | 明確存在於測試工具自身及取證重疊：子／父共 110＋96＝206 份 Python 程序原 wait，其中含負例、歷史失敗及控制程序，不能稱 206 個產品測試。最近 64 ID 的三個 App 原 run 合計 1,403.619 秒（約 23 分 24 秒），另有人工覆核與封存成本。 | 保留逐能力 GUI 操作及保存重開責任；視覺人工覆核集中在不同布局、修改畫面與失敗。共享生命週期／跨 PID／取消／退出機制先對照既定驗收再合併重複檢查，不把提議方法直接當 PASS，不以抽樣冒充全覆蓋。 |

### 立即決策與下一個交付

1. revision 60 的 master256 啟動授權由本次 review hold 暫停後續使用；不改寫舊授權檔或歷史結果。C 已於受支援狀態回覆：App starts 0、正式 grant check 尚未執行、四段均未開始。boundary6 子包已回報安全停止，新目錄與衍生檔案均未建立；不再新增 GUI／候選／測試框架。原 P0–P7 目標沒有取消。
2. 接下來先整理一份精簡的產品差異與最終整合交接，沿用現有 A-integration-guide，標明已可直接整合、真實缺陷、未驗證與被 A/B 阻塞的內容。不得為交接再建證據框架。A 恢復可靠執行条件後，優先修訂閱排程真失敗並整合已接受來源，再驗同一候選的主要流程。A 不自動重試、B SYSTEM 停止不繞過，T0 不接管產品實作。
3. 下一個有價值的產品驗證是同一整合候選上的「建立配置／節點 → 保存重開 → 合法引用 → 核心 check／套用／回讀 → 停止恢復」，搭配本次受影響的資料保護及 GUI 回歸；逐能力完整性持續保留為正式完成條件。原需另行授權的安裝／TUN 不因此啟動。
4. 測試以必要條件、具體變更或未解風險為觸發；既有充分證據不無變更重跑。T1 做全面執行，T0 抽查关键原始證據；不重看歷史所有截圖、不重 hash 無改動的完整 source／bundle。不把排程、hash、回條、文件增加列成產品完成。
5. README 回顧前已達 662,321 bytes／2,802 行。歷史保留；今後每小時沒有新結論便不追加重複長文，只維護精簡的最新狀態與實質決策，避免回顧本身再成為過度開發。

### 每小時回顧

已透過 App 建立並讀回顯示「汐流每小時開發目標回顧」，automation ID `automation`，ACTIVE，每小時一次，沿用本 T0 對話。回顧以主方案 7.1c 與本節為基準，檢查新增可用成果、偏離／阻礙、應停止或延後工作、下一個可觀察交付及最小必要驗證。有重要發現才提醒；無改變時保持安靜。排程不啟動產品測試或新 Worker，不自動恢復 review hold，不改模型或繞過受阻／授權邊界。使用者明確暫停／停止開發或回顧、或完整目標完成時停用。

本回顧是現有來源與證據的管理審查，沒有重新執行產品測試、全量程式審計或系統驗收。[最近工具父驗收](../../.build/full-v3-fields-1/parent-app-1/batch256-tools-parent-acceptance-1/parent-review.json)、[欄位覆蓋現況](../evidence/full-v3-fields-1/acceptance.md)、[主方案](../plans/2026-09-10-macos代理App開發計劃.md)及本 README 的 10 月 6 日回顧為主要依據。


### FULL-V3 revision 62：整合交接收束與 A 遠端壓縮失敗（2026-10-10）

上一輪完成 T0 回顧、每小時排程及驗證支線 hold，屬實質進展。本輪核對目前狀態後，接受 C 的[安全整合交接](../evidence/full-v3-fields-1/A-integration-guide.md)：文件 SHA-256 `fcccfd3f91bd46b413606aaef688bc0b57e47c362bc5b426cc25211ee00bb7e5`，前 41 行交接涵蓋可選擇性合併的產品差異、實際缺陷、未驗證與 A/B 相依；未重跑產品測試。C 回合已 completed／idle，master256 零啟動、boundary6 未建立，原逐能力驗收與 review hold 保持。

A 在超過兩小時退避後，於原 handle 做一次有界恢復；回合 `01a1251d-326c-7310-baed-bba0f2e7a7ea` 在約 94 秒後為 failed／systemError。此次錯誤明確是 `Error running remote compact task: stream disconnected before completion`，request ID `f857560a-4c7a-4677-8b44-80f22819115e`。A 只完成說明及唯讀檢查，沒有新修復或編譯證據；先前「接回」不等於恢復成功。不再重試或更換模型；這是服務／上下文處理錯誤，與 B 的 SYSTEM possible cybersecurity risk 停止分開。

可接續工作已具體化：保留 A 唯一產品工作副本 `.build/full-v3-automation-1/staging/` 及原證據目錄；從 `runs/p5-subscription-scheduler-20261010T064651Z-58bc72e8/evidence/P5-subscription-scheduler.json` 的原 App 4995／wait 1、手動候選檢查後 `NativeRuntimeFailure` 開始定位。排程後續案例尚未執行，不能直接推定排程根因。固定 child `subscription-scheduler-worker-1/HANDOFF.md` 已交純 engine 73 案／573 斷言的有界結果，但真 App／HTTP／timer／GUI 不在該證據範圍；需由整合者核對已有父驗收，不重跑完整 child 包。

下一個執行者先確認原 child／程序實際狀態和單一 writer，再修原候選檢查失敗、完成必要排程驗證，依 C 交接選擇性合併產品修正，形成同一候選的主要操作流程。原 A 保留、不刪除、不再發送；若需新建替代獨立 T1-A，須有使用者明確建立新對話的授權，保持 Sol／max、沿用成果且不接管 B 受阻範圍。新 writer 開工前才轉移相同檔案所有權；未批准前 T0 不接管實作。只讀 `ps` 探測遭 sandbox Operation not permitted，未藉程序清單宣稱所有程序已退出，也沒有發送訊號；這不是自動批准審查拒絕。

B 的最新受支援狀態仍是已完成受阻保存／notLoaded，完整 P3 未通過；不重新派發。A 的舊 HTTP child handle 查得 completed／idle，但不能據此推定後續排程 child 的當前全樹狀態。現有容量與未知責任保留，未建立新 worker；原系統安裝、TUN、私鑰、公開 API、schema 及真實使用資料邊界不變。每小時回顧維持，只在有實質變化時提醒。


替代派工準備：使用者已明確選擇「建立替代 T1-A，沿用成果接續」。新工作包為 FULL-V3-A-RECOVERY-1，角色仍為本工作流獨立 Desktop T1／Sol max；本機專案 `68162857-9947-404d-b34e-450386763d6b`、同工作目錄、非 Git。新 A 接續 `.build/full-v3-automation-1/staging/` 及本包未封存工具／新輸出與 `docs/evidence/full-v3-automation-1/`，其他已封存成果唯讀；舊 A failed 且不再續派，C 已停止，B STOP 保持。新 A child quota 0、初始 GUI0；先核實原自有程序，再定位原手動候選檢查失敗、完成排程必要驗證及接受 C 产品差異。T0＋新 A＋舊 child 未知容量預留仍不超過 5，派工結果與新 handle 待工具回覆補入。新對話取號缺少完整可信紀錄，保留明確主題且不猜正式序號。

派工已成功：替代 T1-A `01a12522-8a85-7fd1-8620-117034c6412d`／local，工具明確接受 `gpt-6.1-sol`／`max`，實際 serving metadata 未提供。FULL-V3-A-RECOVERY-1 已傳入完整 scope、固定失敗入口、來源與 child/GUΙ0 邊界；原 A 保留 failed 且不再派工，A 產品副本寫入責任移交新 handle。未新建子代理，未知舊 child 容量保留。新 A 尚待實際執行進展與成果核查，建立成功不當成產品修復。

派工措辭更正：新 A 指出「不簽署」會連帶阻擋既有隔離候選封裝。T0 已明確更正：本包全新隔離 output 內可沿用既有不使用私鑰／Keychain 的 ad-hoc `codesign -s -` 封裝，保持原 identifier、entitlement、精確內容與 guard；此為既有測試建置範圍，無須重複請示。Apple Development／實際憑證與私鑰簽署仍由使用者，不變更舊候選、安裝版、helper 註冊或系統接管。新 A 已收到直接續作指示。

GUI 調度簡化：C 的原生選檔補充已完全唯讀完成並停止；第一次派工曾被自動審查誤判為重啟舊 A，核對不同 thread ID 並移除文件寫入後，縮小的唯讀派工已獲接受。C 的結論只支持指定來源與舊證據，不能將檔案選單缺「另存」外推為 App 無 NSSavePanel；T0 已核實 current A 的 NativeAppTools.saveOutput 與 NativeToolsView 既有接線，優先補既有正向證據，不新增重複功能。T0 現將唯一 ordinary GUI 交新 A（同時最多 1 App），在其相應候選建置與必要檢查後直接執行已指定排程／關窗重開及 C 產品差異流程；原 master256／boundary hold 不變。保留實際候選身分、隔離資料及原程序／task 回收，不另建逐次授權框架；尚未以此調度宣稱 GUI 通過。


### FULL-V3 revision 63：每小時回顧與整合候選進展（2026-10-10 18:15 +08）

**本小時已回到產品整合；尚未形成新完整交付版。** 替代 A 正常續作，已將 C 的數字初值、UTF-8 身分去重、分支型別選擇及視窗布局四項產品差異選擇性併入，保留 A 的執行身分與原生命週期契約。T0 已讀取四份實際差異，僅返回普通分支選單不應直接暴露 schema path／opaque ID 的可讀性修正；技術明細仍須可查。該最後修改的 GUI 與對應候選驗證尚未完成。

固定候選 `candidate-A-recovery-C-timer-1` 的[受控排程 32 項](../../.build/full-v3-automation-1/runs/p5-subscription-scheduler-20261010T095635Z-edbfea7d/evidence/P5-subscription-scheduler.json)及[真計時器 13 項](../../.build/full-v3-automation-1/runs/p5-subscription-timer-20261010T095716Z-60720b1c/evidence/P5-subscription-scheduler.json)有通過紀錄；T0 已核對後者的原 App 正常退出、3 個自有 HTTP handlers 回收、原核心 check 子程序 exit 0／reaped，以及[兩個相同 Task ID 的 started／returned／awaited](../../.build/full-v3-automation-1/runs/p5-subscription-timer-20261010T095716Z-60720b1c/evidence/real-timer-join.json)。真 timer 未注入 clock／tick，但未啟動 NSApplication，physical 關窗及睡眠仍未驗證；不抵充下一版 GUI 或系統接管。原受限執行環境的失敗保留，不將環境差異推定為排程程式根因。另有數字分支與合法引用兩案、六個 App 程序的[編輯保存重開紀錄](../../.build/full-v3-automation-1/runs/a-recovery-fields-20261010T095842Z-776accc7/runner-report.json)，其 GUI／核心仍未驗證、catalog 子程序原始回收狀態 UNKNOWN，不擴大接受。

管理判斷：未發現本小時新增方案外產品功能；已停止重複「另存」功能提案，優先驗現有 import／tools-save 原生選擇器。仍須防止 GUI 測試器建設再次拖延產品交付：新 A 沿用唯一普通 GUI 使用權及既有工具，完成訂閱設定 → 真關窗 → 自然 timer → 普通重開待審 → 正常 Quit，以及上述 C 變更的可見操作。只因本次變更／具體失敗補相關檢查，不重跑完整历史包、不恢復 master256／boundary、不新增控制框架。完整 P0–P7、逐能力 GUI、B 的停止边界、使用者簽署及另行授權安裝／TUN 要求均保持；此回顧不宣告這些項目通過。


#### 20:35 +08 補充回顧：等待界線與既有版本證據

每小時自動化目前仍為 ACTIVE，但本次未取得 19:15／20:15 的已執行回顧證據；不倒填為準時完成。可見 A 操作曾停在 18:18 的三個私有 GUI 入口修改，直到本次狀態確認後才有後續工具完成及回覆。App 全程回報原回合 active，沒有依觀察逾時重啟、另派 writer 或重送產品操作。A 現回報無待等命令／App，已補既有 lifecycle GUI 流程並接續 runner；下一個可觀察結果是匹配建置及實際 GUI，尚未取得通過紀錄。

T0 已核對普通分支選單來源：可讀型別／固定值與同名分支序號已實作，schema／ID 只在詳細區或工程呈現顯示；仍待修改後候選實際畫面。另核對既有[兩個版本案例](../../.build/full-v3-automation-1/runs/version-suite-20261010T100130Z-a2f0abdc/report.json)及原 case／退出回條：`unknown-correct` 查詢原 operation 後同步 1.14.1；`unknown-pref` 先拒絕 stale context，明確恢復後保留較新偏好原 bytes。兩案 App 原 wait 0、owner shutdown 回報 childrenJoined；未建立視窗，未公布的短命失敗 child 覆蓋仍 UNKNOWN，不抵充完整 P4／GUI／崩潰重啟。

本次仍未發現新增方案外產品功能；目前阻礙是可觀察交付延遲，尚不能從停頓判定程式或服務根因。維持單一 A、既有工具最小補接與原 GUI 範圍，不新增 worker／框架、不重跑上述兩案、不解除 B STOP 或批次 review hold。這是補做當前管理回顧與既有證據核查，不算新增產品通過項。


#### 21:50 +08 回顧：首輪 GUI 未通過與導航修正

GUI 原 run `p5-subscription-GUI-20261010T124912Z-57f58814` 在建立／保存／重開配置後，於完整設定樹欄位定位等待逾時；HTTP 請求 0、timer 事件空，未到訂閱或關窗。App 29810 原 wait 0，正常 termination 記錄 catalog 原 Process、排程及 Logbook 收尾。原 runner 將「實際關窗與重開」按模式寫死的描述不成立；已返回修正為依實際到達事件判定，舊失敗原件保留。不能以正常 Quit 代替整案通過。

A 已將 driver 改為既有精確欄位搜尋，產品来源不變；第三候選 App 建置通過，GUI 仍待結果。關窗時必須仍只有一次手動請求、其後才有原自動 claim 的時序斷言亦已補上。新候選受控 32 項与真 timer 13 項只沿其相關來源／條件適用，不因私有 driver 再改就全面重跑。本小時沒有新增方案外功能，主要成本仍是驗證準備與導航修正；維持單一必要 GUI 流程，不增測試框架、不恢復批次或 B 受阻工作，完整功能及實機門檻保持。


第二轮 GUI `p5-subscription-GUI-20261010T135219Z-01f0b2b4` 已到分支畫面，但在停用的 `typed-select-local-branch` 按鈕處未通過，仍為 0 HTTP。T0 直接檢視其 [WindowServer 畫面](../../.build/full-v3-automation-1/runs/p5-subscription-GUI-20261010T135219Z-01f0b2b4/evidence/branch-readable-ordinary-desktop-1.png)並核對 App 31311／window 103023／capture helper 原 wait 0：分支標題可讀，畫面所選能力屬 hysteria，而先前建立的是 direct，需正常父層／型別準備。已返回 A 修正合法 setup；不得繞過停用 guard，若改用其他掛接 ID，須保留原 ID 未通過及完整分母，不互換 PASS。原 App wait 0，termination 記錄原 catalog、排程及日誌均收尾；僅接受此畫面的文案證據，整案、其他布局、關窗及原能力操作仍未通過或未驗證。


Direct GUI 子流程有界接受：第三 run `p5-subscription-GUI-20261010T140031Z-7684cc33`／candidate-A-recovery-GUI-final-4（package `71aa85da4d960b92f0ee615ec55b13410655742097d5eb6f792a3ad1348a881b`）已經普通控制項建立 Direct、選擇數值分支、預覽確認精確 `0`、保存並重開。[checks-progress](../../.build/full-v3-automation-1/runs/p5-subscription-GUI-20261010T140031Z-7684cc33/evidence/checks-progress.json)對應 owner `sb142-16c9fa989fed55db2061fcf0`／branch `sb142-b8f9680c42e6827609fa55b9`，明列原 Hysteria ID 的先前 GUI 失敗未被替換。T0 已檢視該 run 的普通分支及 Inspector 兩張 WindowServer 圖，核對 App 32259／window 103051／擷取原 wait 0；本視窗路徑可讀，不外推全部長路徑、布局或 Unicode GUI。

第三 run 在訂閱手動取得／檢查／採用後，於「更新政策、預設路由與回退版本」展開定位失敗；原 App wait 0、1 個 HTTP handler 已回收。第四 run `p5-subscription-GUI-20261010T141119Z-3a4d86d2`／App 33916 同處未通過且正常退出；中間私有 AX driver 的 SDK 型別編譯錯誤已由 A 修正。`own-disclosure-locator-failure` 的 matches 0／observed 空只支持未定位，不證明產品缺控制項。T0 已要求先觀察自有視窗真實 role／title／label／可見範圍與畫面，再修最小 driver，避免繼續猜測重建；產品 guard、既有 headless 結果及完整能力分母保持，尚無排程真關窗 GUI PASS。


訂閱展開入口診斷（22:28 +08）：第五 run `p5-subscription-GUI-20261010T142637Z-3e2ac4bd`／candidate-A-recovery-GUI-observation-8（package `d6687b2003bbff91ff0ab734089b3231ee63e85496e2c408a9963e5c82d3432d`）仍在同一展開操作未通過。T0 已直接檢視[失敗前實際視窗](../../.build/full-v3-automation-1/runs/p5-subscription-GUI-20261010T142637Z-3e2ac4bd/evidence/subscription-policy-ordinary-before-disclosure-desktop-1.png)：App 35688／window 103203 的三個展開標題都可見；擷取 helper 35727 原 wait 0。自有 AX 回條列出 AppKit view／cell，未找到目標 SwiftUI 標題，不能判定產品缺入口。已要求沿既有視窗事件 helper 和實際可見位置作最小定位修正，不新建控制框架、不直接改 model／binding，也不將模擬操作宣稱為 physical human input。此處連續三次 GUI 嘗試未完成該展開流程；新診斷改變下一步修正依據，不算產品功能新增或整案通過。

本次 App 原 wait 0、1 個 HTTP handler 已回收，`termination.json` 確認原 catalog、訂閱、排程、runtime 與 Logbook 均收尾；真關窗／重開仍未到達。原失敗、已接受 Direct 子流程、既有 headless 結果與完整逐能力分母保持。


### FULL-V3 revision 64：訂閱普通 GUI 有界通過與 T0 每小時回顧（2026-10-10 22:47 +08）

**通過本條整合流程，未宣告完整 P1–P5 或完整 v3 完成。** [原 runner 回條](../../.build/full-v3-automation-1/runs/p5-subscription-GUI-20261010T144219Z-c9bf16a7/runner-report.json)對應 candidate-A-recovery-GUI-composition-11／package `b7805186500a81e853d284b815f1523c99c8d7d77141e5d697e4cb9f3f301321`；App 38009 原 Popen wait 0，112.28 秒、無 timeout、binary 未變。T0 已核對 [App outcome](../../.build/full-v3-automation-1/runs/p5-subscription-GUI-20261010T144219Z-c9bf16a7/evidence/P5-subscription-GUI.json)、相依私有 driver 差異、真實畫面及原工作回收，未重跑本案。

- 普通控制項完成 Direct 新增、分支預覽確認精確 `0`、保存重開與 Inspector；其原始能力 ID 和先前 Hysteria 失敗保持分開。訂閱完成取得／check／採用、明示路由與啟用、原有組合預覽／確認／保存，沒有放寬 `overlayConfirmationRequired`。
- 真核心套用與回讀為同一 session、worker 38056／instance `49C67DE3-6551-464F-BF73-4D46E244A71D`；停止回條為原 worker exit 0、reaped 與 childrenJoined。停止後沒有新的 live execution binding，不把其 `unknown` 標籤宣稱為仍有活核心；原已保存設定及 stopped receipt 在背景取得前後不變。
- T0 已檢視[預設關閉與每日排程](../../.build/full-v3-automation-1/runs/p5-subscription-GUI-20261010T144219Z-c9bf16a7/evidence/schedule-default-off-daily-desktop-1.png)及[重開待審畫面](../../.build/full-v3-automation-1/runs/p5-subscription-GUI-20261010T144219Z-c9bf16a7/evidence/schedule-true-reopen-pending-desktop-1.png)，均是 App 38009／window 103303 的 WindowServer 擷取。關窗時請求數 1，原自動 claim 在 hidden uptime 後 7.379 秒才發生，完成後為 2；無 clock／tick 注入。重開保留 pending，後續 pending／dirty 兩次到期都未派發，來源版本與保存 bytes 保持。
- 第三次 HTTP 尚在進行時經普通 Quit；兩個原 timer 的 started／returned／awaited ID 相同。第三 ticket 有 cancel、原 HTTP／Task returned 及原 Task awaited；三個自有 handler 均返回並關閉 socket，第三個另有 peer EOF。原 catalog 38014 wait 返回，actual applicationWillTerminate 確認訂閱／排程／runtime／Logbook 收尾；不以 PID 不存在代替原 wait。

本段原 FAIL 不改寫：143126 仍未取得目標 AX；143606 因 runner 把座標等待 `-ready.json` 誤作擷取要求而 exit −15，正常 Quit 未通過、舊 catalog 原 wait UNKNOWN。T0 正式獲准唯讀執行 `ps -p 37195 -o pid=,ppid=,lstart=,comm=` 得 exit 1／空輸出，只解除當下存活不明，不補成 join。143749 已透過自有 NSWindow 滑鼠事件展開設定，随后由組合確認防護正確拒絕；144219 補齊普通覆核步驟後通過。替代操作沒有全域輸入、TCC 變更或 model／binding 注入，physical human input 仍未驗證。

| 回顧項目 | 判斷與後續約束 |
|---|---|
| 是否偏離目標 | 已取得產品整合流程的新直接證據，符合 7.1c 的完整功能順序；完整 P0–P7、全部能力與實機要求保持，不改成首版子集完成。 |
| 不需要的功能 | 未新增方案外產品功能；本小時變更集中於私有 GUI 操作、觀察及必要 setup，產品邏輯保持。 |
| 過度開發／設計 | 這段共九個 GUI run 才完成一條流程，定位與建置成本偏高。連續四次在展開操作受阻後，已停止擴充 AX 枚舉，改採當次可見畫面的自有視窗事件；沿既有工具最小修改，不再延伸通用控制／授權／封存框架。 |
| 過度測試 | 本流程必要檢查通過即停止；32／13 項沿責任與未變來源保留，不宣稱在新 binary 重跑。candidate 10→11 僅私有 lifecycle setup 補組合覆核；不重跑已接受產品包或恢復大批欄位驗證作為交接前置。 |
| 下一步 | 收束 A 的匹配候選與交接，再處理既有原生 import／tools-save 選檔正向等必要缺口。C 批次 review hold 與 B SYSTEM 停止不變；P6 使用者簽署、P7 另授安裝／TUN 依完整計劃接續。 |

真 OS sleep、physical human input、全量原生能力、完整 P5、系統接管、免費簽署與日常版仍未完成或未驗證。本次只接受上述隔離 GUI／原工作生命週期；不以新通過項抵銷其他必要項。


A 已保存並由 T0 全文核對[本包交接](../evidence/full-v3-automation-1/A-recovery-1-20261010/HANDOFF.md)、[完成回條](../evidence/full-v3-automation-1/A-recovery-1-20261010/completion.json)及[候選 11 的證據沿用範圍](../evidence/full-v3-automation-1/A-recovery-1-20261010/candidate11-source-reuse.json)。GUI 使用權已釋出，本包沒有新增 App 或執行 handle；交接只是本包結束，整體目標與未完成要求保持。下一必要工作尚待獨立分派，不自動解除 C／B 的既有停止界線。


22:57 +08 接續派工：替代 A 的 recovery 原回合已 completed／idle；T0 全文核對交接後，沿既有實作授權將 `FULL-V3-A-NATIVE-CHOOSERS-1` 派回同一 chat，已確認新回合 `01a12651-18bd-7b03-a103-93b2a3380918` active 並開始讀取現有入口。新包驗普通 NSOpenPanel 匯入自建 JSONC 副本、保存重開及原件／相對資產基準保留；再驗非秘密 format 的真 NSSavePanel 加密另存，正常退出後由第二個 App 經既有解鎖入口讀回相同 bytes 與工作身分、不重送工具工作。

T0 已核對 current `NativeAppTools.saveOutput` 的 eligible 完整結果強制加密，以及 `NativeSelectedToolOutput` 排除私鑰材料的限制；不能套用歷史測試的明文 exportIdentity 假設，也不新增重複另存功能。新包只用隔離非秘密輸入與測試密碼，不操作實際私鑰。A 續任唯一 stage writer／GUI owner，同時最多一個 App，跨程序驗證依序退出回收；child quota 0，C GUI 0，原批次 hold 與 B 停止保持。原 recovery 交接、候選 11 及所有既有 runs 凍結，32／13 與已通過訂閱 GUI 不重跑；新包成果另置 A-native-choosers-1-20261010。派工與入口核對不算選檔通過，目前正向選檔仍未驗證。


23:16 +08 P4 定向覆核：C 已完成唯讀審查並停止；T0 另核對主方案 7.1c／8.2 與目前整合來源。既有 [candidate 9 的 27 項隔離結果](../evidence/full-v3-versions-2/candidate9-final-validation.json)可按原範圍沿用：包含官方 1.14.1 ↔ 1.14.2、同一 App 內補償及回讀、保護後續編輯等；其中兩次普通 GUI 嘗試未執行完整控制流程，不能提升為完整 P4 通過。錯誤回條拒絕與錯誤候選本體拒絕分開核對，不重測已充分覆蓋的項目。

目前 `NativeAppVersions` 的 `rollbackRecovery` 是記憶體物件；`Selection` journal 僅存選中組合、digest 與 basis ID，`load()` 未重建待恢復責任。這是來源確認的缺口；跨 App 重啟後恢復尚未直接實測，不宣稱已測得資料毀損。歷史驗收本來就將 `crashRelaunchUnknownResponsibilityPersistence` 列為未驗證。此項對應既定失敗恢復與重啟 reconcile 要求，不新增平台或公開契約。待 A 目前選檔包收束後，再分派必要的 P4 恢復修正及最終普通 GUI／跨程序驗證；此處未派新 writer，B SYSTEM 停止與 C 的既有 hold 不變。


23:28 +08 選檔包定向驗證仍未通過，A 持續處理同一工作包，沒有啟動第二程序的加密結果重開。首 run `p5-native-choosers-20261010T151812Z-2aceaab3` 的真面板回讀為自建 `params.json`，與目標 `chosen.jsonc` 不符；App 40913 原 wait 0、catalog 原 wait 返回，但工具收尾觀察誤用 `closing` 過程旗標，完整收尾 gate 為 false，原 FAIL 保留。T0 核對產品 `closeAndJoin()` 的 defer 清除此旗標後，A 僅將私有觀察改為原 close 成功返回及原任務狀態，沒有改產品 close 行為。

第二 run [原 runner 回條](../../.build/full-v3-automation-1/runs/p5-native-choosers-20261010T152331Z-1614aad1/runner-report.json)對應 candidate-A-native-choosers-observed-2／package `9f8802207edb9a2ea12bf8e7f9e03b1426f2296bd50b5e85299c820c6872f5d4`。App 41739 原 wait 0，普通 Quit 與原程序／任務收尾通過；在面板確認前 `panel.url` 尚為 nil，driver 提前中止。T0 已查看當輪真面板與座標，沒有點選後畫面可斷言列選取成功或失敗。下一候選改在真正確認、產品收到來源後核對精確 URL，並保存點選後影像；不直接注入所選 URL／OK，不降低原 bytes／身分／資產基準及加密結果跨程序重開的必要条件。第三候選正在建置，尚無新 PASS。

P4 舊錯誤候選證據已定位：[21 個負例與 1 個未驗證 chooser](../../.build/full-v3-versions-1/runs/official-30834ed4-380d-4b89-a8a9-8ed58bd2febb/evidence/negative-cases.json)。九種 registry／核心 hash／版本／schema／catalog／adapter／來源材料錯配已在原候選被拒絕；不等於經真選檔匯入候選，也不以回條身分負例替代。後續 P4 沿用符合版本責任的舊結果，聚焦完整回滾與重啟恢復。T0 另確認 runtime 會為新 client 建立新 session；跨程序恢復須核對原 operation／session／agent 及新對端，不只保存一個 rollback 旗標，且不放寬既有身分防護。


### FULL-V3 revision 65：選檔修正與 P4 私有恢復並行（2026-10-10 23:34 +08）

第三個選檔 run `p5-native-choosers-20261010T152844Z-48eadee5`／candidate-A-native-choosers-confirmed-3／package `ff4ef80cdfe40ad4887e12b2ab0fecd0d235c00f4bd18edf46dcbf27d9582ee6` 未通過；App 42508 原 wait 0，普通 Quit、原工作收尾及原件保留通過。T0 直接查看點選後真面板與事件，确认兩個私有 driver 問題：座標控制檔寫入正在顯示的 fixture 目錄，使清單新增一列並重新排序；共用外層 `D.wait` 只有 40 秒，短於兩段各 45 秒的互動等待。約 41.38 秒即開始 Quit，只有第一個 click，尚未按確認，不能說已完成確認後仍匯入失敗。A 已接獲精確修正：控制檔放到未顯示的自有 evidence 位置，本包採合理的分段／總等待；產品 timeout、真 URL 回傳與完整保存門檻保持。三輪原 FAIL 均保留。

為避免無相依工作串行等待，T0 將必要 P4 恢復實作另派既有 C，已確認新回合 `01a12673-1616-7871-b0f2-b1be40cf3744` active。這是新的隔離包 `FULL-V3-C-VERSION-RESTART-1`，不解除 C 原欄位批次 hold，也不接管 B 被停止的工作。

| 角色 | 本次所有權與交付 | 資源界線 |
|---|---|---|
| A | 續作原生選檔／加密結果保存重開；唯一 A stage writer及最終整合者 | 唯一 GUI，同時最多一個 App；child 0。新 C 包尚不可自動合併。 |
| C | 以當前 A 版本產品來源建立 `.build/full-v3-versions-restart-1/` 新副本；私有 App 回滾責任記錄、重新載入及必要不需 GUI 的驗證，交最小差異與整合說明 | 只寫新包及對應 evidence；GUI 0、child 0。原包、A stage、transport owner／producer／broker／issuer、wire／公開 API、schema、pins 與安裝設定只讀。 |
| T0 | 恢復設計與針對性覆核、總文件及每小時回顧 | 含未知 old-child 預留，共計 4 個活躍／預留席位，上限 5；不新建聊天或更改模型設定。 |

C 須保存可重建的組合／文件／資料與原操作身分及階段，不能序列化原 editor／bridge 物件或只保存旗標。副作用前先記錄，unknown 不重送、不因重啟消失；原件、失敗副本及較新資料保留。重新開啟後仍按既有原 operation／session／agent／對端證據判定；缺少直接證據保持未知，不能放寬身分規則。若必要恢復依賴禁止範圍，停止該部分並交明確阻礙，其餘可獨立工作繼續。

本次先準備可整合實作與不需 GUI 的證據；完整版本頁操作、成組回滾與跨新 App 恢復仍由後續同一最終候選直接驗證。既有 27／21 項及已通過訂閱驗證不為本包重跑。這是分工更新，不是 P4 通過或新的每小時回顧；最近完整回顧仍為 22:47 +08。


### FULL-V3 revision 66：T0 現況與每小時回顧（2026-10-11 09:41 +08）

**完整 v3 未完成；選檔正向仍未通過，P4 恢復修正尚未整合。** 最近可覆核的完整回顧是 2026-10-10 22:47 +08。執行時間由同日 23:43 附近跨至次日 09:38，A／C 仍顯示各自同一回合 active；沒有以時間空檔推定工作結束，也沒有重啟替代 Worker。中間每小時回顧是否執行缺少可驗證證據，不能補寫為已完成；原因亦未核實。本次已正式補做現況回顧。既有「汐流每小時開發目標回顧」heartbeat 設定仍為 ACTIVE，唯讀核對並不證明期間各次已執行，未新建重複排程。

| 回顧項目 | 當前證據、判斷及動作 |
|---|---|
| 目標與成果 | 7.1c 的完整 P1–P5 → 使用者免費簽署 → 另授安裝／TUN／完整 R01–R13 保持。先前訂閱普通 GUI 有界成果沿用；此段沒有新的正向選檔或跨程序恢復 PASS，不以新檔案、建置或派工算使用者可用成果。 |
| 目標偏離／新增功能 | A 的私有 driver 修正對應 P1/P2 真選檔及加密結果保存缺口；C 的私有恢復責任對應 P4／8.2 重啟要求。未加入方案外產品功能、外部部署或系統接管。完整能力與全部必要驗收未縮小。 |
| 過度開發／設計 | A 已耗四個 GUI run，僅取得正常退出／原工作收尾與 driver 缺陷診斷，尚未完成正向流程，驗證成本偏高。已停止無依據的相同座標重試與泛用 AX／控制框架擴充；下一次須依真面板焦點、第一回應者及事件 window 觀察作最小修正。C 重用既有安全 I/O／CAS journal，尚為未接線草稿，不擴充為通用交易框架。 |
| 過度測試 | 四輪原 FAIL 保留。已接受的訂閱 32／13、版本 27／21 及前一普通 GUI 不因新私有 driver 而重跑。A 原 context-6 建置已由 T0 核對四個 product 原 Popen wait／exit 0，無 GUI；時間空檔不構成重建理由。 |
| 分工與下一步 | A 保持唯一 GUI／A stage writer，先取得選檔最小焦點診斷與真正 URL 回覆，再走保存重開及加密結果跨新 App 讀回。C 在獨立新包接入副作用前責任記錄、重啟載入與可見狀態，驗證原 operation 與目前認證連線各自的身分；不能只刪 peerPID guard，原 owner／receipt 缺失仍 UNKNOWN。最後由 A 整合並驗普通版本 GUI／跨程序恢復。 |

第四 run `p5-native-choosers-20261010T153711Z-fa604ee4`／candidate-A-native-choosers-interaction-5／package `b2b9f5896d60183505d44d8f14c82b6f572ba0d5c8a1f8da3a2ff8ab5a809287` 未通過。App 43869 原 wait 0，普通 Quit 與原工作收尾通過；T0 已直接查看點選後畫面：清單穩定，但沒有選中標示、匯入按鈕停用，侧欄灰色。回條只有一次 click，後續 point 缺失而退出；焦點失效是待驗假設，不是已證實產品缺陷。下一候選增加自有 App／panel／event 的唯讀觀察及點擊前啟用自有面板，仍無 URL／OK 注入、全域輸入或 TCC 修改。

本次核對 A 的 `A-native-choosers-context-6-22c6ee72` 原建置回條：App 44129、agent 44487、helper 44524、ScriptWorker 44559 的原 Popen 均返回 exit 0，來源穩定，未啟動 GUI；source pins `6f5e652aec3e6af16b00a4ee78f2e466aeaa8babf706fc626ae2422d03897b2f`。這些是建置證據，不是選檔通過。C 的 `NativeVersionRecoveryJournal.swift` 已存在；此次讀取時三個既有產品檔仍與新包基線相同，尚無產品整合或測試通過可宣稱。

A/C 延續原回合，GUI／單一 writer／容量界線保持；舊 child 狀態仍預留，不按舊 PID 清理。C 原 master256／boundary hold、B SYSTEM 停止、私鑰／公開 API／DB schema 及系統網路保護均不變。P6／P7 與完整 P0–P7 仍未完成，未宣告日常版可用。


09:45 +08 補充讀得第五 run `p5-native-choosers-20261011T013933Z-c289b57a` 原結果：candidate-A-native-choosers-context-6／package `bbcd0dc7511bf3d581cf19b642c5923ab4a021197615afa66e477b54aee965ac`，App 45596 原 wait 0，83.92 秒，普通 Quit／原工作收尾通過，選檔仍未通過。點擊時 AppActive／panelKey 均為 true，eventWindow 與真面板同為 104104，第一回應者及 contentView 都是 NSRemoteView。據此排除本輪失焦假設；沒有把它改寫成產品匯入壞掉或操作成功。

T0 已停止同一 NSEvent 滑鼠座標／時序路徑的重複嘗試。A 只再有界核對既有自有面板的公開 accessibility 元素及可用普通動作；必須找到實際檔案列／確認動作才可執行，API 呼叫返回不能代替真 URL、bytes 與原工作收尾。若沒有合法可用入口，保留必要 GUI 缺口及最小人工步驟，交接並釋出 GUI，繼續其他必要產品工作，不降低整體完成條件。

已查核 [Apple NSOpenPanel 文件](https://developer.apple.com/documentation/appkit/nsopenpanel)：macOS 10.15 起面板由另一程序繪製，與此處 NSRemoteView 觀察相符，但這仍不能確定事件未生效的原因。[postEvent 文件](https://developer.apple.com/documentation/appkit/nsapplication/postevent(_:atstart:))僅支持把事件加入本 App queue，未提供可控制 remote picker 的保證；[公開 accessibility action 文件](https://developer.apple.com/documentation/appkit/nsaccessibilityprotocol/accessibilityperformpick())亦明確區分觸發動作與最終成功。未使用私有 remote API、全域事件、TCC 修改或強制所選 URL／OK。


### FULL-V3 revision 67：選檔路徑收束及跨程序恢復定向修正（2026-10-11 09:54 +08）

第六 run `p5-native-choosers-20261011T014718Z-c15722cb`／candidate-A-native-choosers-public-controls-7／package `cb901fe6cd449b390be94588733a2ba5d42aefd63a1776e44e5be32ab5ea0f0d` 未完成正向選檔。T0 直接讀取真面板的公開 controls、runner report 及原 catalog wait：只見 NSRemoteView 與一個 remote accessibility element，檔案列 targets=0、可用 actions 為空。App 47238 原 Popen wait 0，13.86 秒，普通 Quit 及原工作收尾通過；catalog 47277 原 Foundation Process wait 返回。這是有界工具限制與退出證據，不能升格為匯入、加密保存或第二 App 讀回通過。

原六輪失敗均保留；同一座標／NSEvent 路徑不再重試，不新增控制框架或私有 remote API。A 只收束匹配候選、最小交接及人工操作步驟，最終 GUI 釋出回條仍待確認。完整 P1/P2 必要缺口保持，尚不將本包標為完成；已接受的訂閱結果沿用其原候選範圍。

C 的 P4 隔離 App 曾編譯通過，但 T0 在尚未凍結的產品差異發現兩個必須修正的行為：第一，journal 將後續每筆 operation 的 App PID 限死為最早 origin PID，會拒絕已核對的新 App 正常接續 stop/select/apply；須保留原責任來源及另外核實的接續身分，不能只刪 PID 條件。第二，恢復分支對原 apply 一律要求仍有活 worker，可能連已有完整失敗及原 child 回收證據的終態也無法接續；須明確區別已確認失敗與 UNKNOWN，不能以目前 idle 代替原 wait／reader／FD 證據。C 已確認處理，修正後來源與驗證尚未接受。

C 的新程序 journal 讀寫與合成回條檢查只可證明保存及身分核對邊界；真 XPC 跨 App PID、普通版本 GUI 與核心成組恢復仍须由最終整合候選直接驗證。原 owner／wire／producer／broker／issuer 不在本包修改範圍；B SYSTEM 停止及 C master256／boundary hold 保持。T0 不接管產品 writer，待 C 凍結可接受差異再交 A 整合。本節為進度與定向覆核，非新的一小時回顧；上次實際回顧仍為 09:41 +08。


09:59 +08 交接補記：T0 全文讀取 A 的 [選檔交接](../evidence/full-v3-automation-1/A-native-choosers-1-20261010/HANDOFF.md)、completion 及 source-reuse，並閱讀四個私有入口／收尾檔的最終 diff。此次沒有變更 import、format、加密保存及普通 close 的產品語意；相對先前候選為四個私有入口／觀察檔修改及一個新 checker。T0 再讀最後 raw runner 並直接查看其 NSOpenPanel 原圖：chosen.jsonc 可見但未選取，匯入按鈕停用。接受此包的負向觀察、原退出收尾與 GUI 釋出，正向必要驗收仍未通過。

交接列明人工面板分支尚未實作／編譯，不能把現候選描述為已準備好的一鍵人工驗證流程。既有 A2 candidate-8 以普通路徑／密碼欄保存及新 PID 解鎖已有原限定證據，本次不重跑，也不拿它取代真 NSSavePanel 確認。C 的未凍結來源仍未合併；本輪保留其他必要功能及最終整合責任。


### FULL-V3 revision 68：XPC 生命週期前提修正與人工面板準備（2026-10-11 10:07 +08）

T0 已讀 C 的實際 journal 檢查：程序 49338 保存、程序 49340 重新載入同一原 request／stage；17 個拒絕／責任案例另為合成回條契約，共 19 個明列檢查。四個編譯／seed／reopen／faults 原 Popen wait 均為 0；最終 App 編譯 49485 原 wait 0。這些只支持資料持久化及核對邊界，沒有 NSApplication／真 XPC／核心；後續退出修正的最終來源仍須重新對應相關證據。

**跨 App 正向恢復的原派工前提不足，T0 負責修正此判斷。** 已唯讀核對當前 candidate-7 的 NativeRuntimeAgent Info.plist：`XPCService.ServiceType=Application`；Client 使用 `NSXPCConnection(serviceName:)`，Server 在每個 service 程序建立記憶體 owner。[Apple XPC 官方文件](https://developer.apple.com/documentation/xpc)說明這種 bundled service 每 client 一程序、隨 client 結束。故不能預設真正新 App 仍能讀原 agent 的操作回條；C 的同 agent 身分檢查不等於完整跨 App 恢復機制。原 agent 不同或舊回條缺失時維持 UNKNOWN，不能放寬 guard 或以新 idle／PID absent 解責。完整 P4 與 8.2 要求保持未完成，不將 UNKNOWN 保留改稱完整恢復。

T0 另從實際 Quit 接線確認新增回歸：載入舊恢復記錄後 `versionRestartResponsibilityRetained=true`，`stop(shutdown:true)` 直接拒絕，即使新 App 尚未建立 client／執行核心也無法普通退出。C 已接回 App 私有範圍的最小修正：舊責任及 journal 保留；只有此新 App 的自有工作已核對收尾時才可退出。新 agent 的停止不能充當舊 agent 回收；活核心或未明新責任仍不得丟棄。此修正尚未接受，不修改 owner／wire／service 類型或 B 的 broker／issuer／producer 範圍。

A 的 chooser 原回合已於工具確認 completed／idle，原 GUI 已釋出。T0 隨後正式派回同一 A chat 的 `FULL-V3-A-MANUAL-PANELS-READY-1`，僅在既有 private checker／runner及直接必要入口加入明示人工面板模式、隔離初始目錄、真 URL／bytes 觀察、明確步驟與取消方式。原所有正向门檻保持，不注入 URL／OK，也不新增 AX／控制框架。先准备源碼，不為此提前建置舊候選；GUI 0、child 0，不啟動 App。用戶可操作時間尚未詢問，人工模式並未执行。

C 保有自身隔離 P4 writer；A 不修改 NativeAppVersions／Runtime／Workspace 或合併 C 未凍結來源。C 最終差異經定向接受後，再交 A 統一整合建置及普通版本 GUI。T0＋A＋C＋舊未知 child 預留仍為 4、上限 5；沒有新聊天或新子代理，模型設定未變。C master256／boundary hold、B SYSTEM 停止、P6 簽署及 P7 另授系統安裝／TUN 界線保持。本節是架構查核與派工，不是新的一小時回顧；最近實際回顧仍為 09:41 +08。


10:19 +08 定向進展：C 的退出修正已編譯通過，原 build PID 52334 wait 0、來源穩定；九個退出回條規則案例由原檢查程序 52149 通過。T0 全文閱讀對應規則與案例，範圍為合成身分／回條及真 journal bytes 保留，尚非普通 Cmd-Q、真新 agent 關閉或端到端恢復。T0 另核對目前 journal 前 15,309 bytes 與先前 19 案來源 SHA `cf93f7b7714786a6c6075a8af57772f46c574d0b9aa43abcc67c3715038c22df` 完全相符；新增退出規則只追加於後，故不重跑完整保存組。最終凍結四檔及交接仍待 C 交付，未合併進 A。

A 已在既有 checker／runner 加入明示人工模式及取消支援，預設每面板五分鐘；舊候選缺此入口時須在啟動前拒絕。這是未建置的準備來源，未啟動 App，真人選檔、保存及第二程序仍未執行。兩個現有工作回合均由受支援狀態確認 active，沒有因觀察逾時重啟或新增 Worker。


### FULL-V3 revision 69：P4 私有記錄／退出包有限接受及單一候選整合（2026-10-11 10:26 +08）

T0 接受 C 的 [最終四檔修正](../evidence/full-v3-versions-restart-1/HANDOFF.md)，僅限可供 A 整合的 App 私有來源與 CLI 子證據；**完整 P4 未通過，跨 App 成功恢復機制缺失，普通 GUI／Cmd-Q 仍未驗證。** C 原實作回合已由工具確認 completed／idle。最終 `product-changes-final.diff` SHA `059401bec215105d107451ffe9658b90cffad9048116eb77229d952add8f700a`，採 `final-source-readback-2.json`；前一次無 `-2` 記錄保留，不能作最終整合依據。

T0 已讀最終交接、產品流程與退出增量、journal／role／quit 規則及兩套檢查；直接核對四檔與 final build inputs、最終 binary、patch、原 build wait 0、19／9 案各自 raw reports 與原 wait。A 三檔仍與捕獲基線相符。舊 19 案來源的 15,309 bytes 精確保持，新退出規則另行檢查；沒有由 T0 重跑案例或全面重掃其餘 463 檔。[限定覆核](../../.backups/full-function-replan-20261009T011018Z/revision-69/C-restart-limited-T0-review.json)記錄範圍。這些資料不能證明真 XPC 跨 App 恢復或普通退出。

A 已接續 `FULL-V3-A-VERSION-INTEGRATION-1`：先保存人工面板準備的交接與差異，再核對基線整合 C 的 NativeAppVersions／Runtime／Workspace 及新增 NativeVersionRecoveryJournal。保留 A 既有訂閱、Logbook、腳本、owned-core 守門與人工面板入口，從合併來源建置單一新隔離 ad-hoc 候選。A 是唯一 stage writer／普通 GUI owner，同時 App 上限 1、child 0；不搬入 C 的 debug binary／舊 runs／測試器。原 ad-hoc 候選授權沿用，私鑰、Apple Development、安裝及系統接管不在本包執行。

本次直接驗證為：普通版本 basis 保存 → 能力預覽／确认選用 → 真 check／apply／query → 完整 rollback → 正常 Quit／原工作收尾；並驗新 App 載入舊 UNKNOWN 後，未建 client或僅建立不同新 agent 的可達退出行為，原 journal／request／completed=false 保留。若使用明示 typed stale-owner checkpoint，僅稱注入輸入的普通 GUI／退出守門，不能稱真 crash／relaunch 成功恢復；不為造測試強殺或遺留原 App／worker。不重跑整套 27／21／32／13。人工面板本輪只合併、建置與準備，未詢問真人時段前不啟動。

10:35 +08 唯讀查核已收束：C 原查核回合 `01a128c7-98fd-7591-a61b-8acfe2713703` completed／idle，沒有新增 writer。T0 已直接讀取相依安裝、Client／Server、helper journal／recover 來源及主方案 7.1c／8.2，核實下列限制：

- `NativeLocalServiceAdmin` 的 system bootstrap 與固定 plist 只註冊 root `NativeTUNHelper`；目前 NativeRuntimeAgent 仍為 Application XPC，原操作回條存在 RuntimeOwner 記憶體。**後續安裝與免費簽署不會自然補齊跨 App 恢復**；此項不能籠統延到 P7 後就視作會完成。
- helper 持續 journal 及 status 只對應 root TUN 的 session／worker／網路恢復，不能替代 RuntimeAgent 原 operation 的終態。另發現 `NativeTUNService.recover()` 在觀察舊 PID 消失後直接設定 `reaped=true`；這不是原 parent 的 wait 證據，卻被 `NativeTUNReconcile.workerStopped`／`cleanupConfirmed` 接受。列為需修正的來源缺陷及後續故障驗收項，未執行真 helper／系統測試；不可把它提升為完整跨程序收尾通過。
- S0 已規定舊資源 reconcile、UNKNOWN 阻擋新 start，但沒有實作跨新 App／新 agent 的責任延續機制。這需要另作有限設計：區分原程序真正回收回條、程序故障後的資源查核、仍未知的責任，再定新 App 能否接續；不以新 idle 或孤立 PID 消失清除原責任，也不要求已死亡 parent 補出不存在的 wait 回條。
- 不採僅改 bundled XPC `ServiceType` 就宣稱持久化的捷徑。T0 查本機 Xcode SDK `xpcservice.plist(5)` 55–70 行，公開值列 Application／System，而 System 限系統 framework／root；Session 行被註解，未見可據以採用的 User 值。[Apple XPC 指南](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingXPCServices.html)亦明示服務可隨時終止，需盡量少保存記憶體狀態。官方 ServiceType 網頁／Markdown 本次只有標題，未以空白文件推論可用值。尚未選定或實作新的 daemon／IPC／服務註冊。

A 的[人工面板準備交接](../evidence/full-v3-automation-1/A-manual-panels-ready-1-20261011/HANDOFF.md)已由 T0 讀取 HANDOFF、verification／completion 及三份完整差異。就緒範圍為明示人工模式、真 panel 觀察、每面板有界等待、取消與原 Task await、舊候選拒絕；僅 syntax／AST／CLI／preflight 子檢查，尚無新候選或真人輸入證據。A 已回報四檔 C 整合完成，正在既有 GUI checker 補本節指定三情境，最終建置及實際操作仍待驗。

C 本次未寫檔、建置、測試、執行 App 或觸碰 B 停止的 broker／issuer／producer；原凍結包保持。A 仍為唯一 stage／GUI owner，C GUI 0／child 0；沒有新聊天、子代理或模型變更。

原 C master256／boundary hold、B SYSTEM 停止、完整功能分母、P6 使用者簽署及 P7 另授安裝／TUN／R01–R13 保持。本節是有限接受與派工，未將任何未驗項移出完成條件；最近實際一小時回顧仍為 10 月 11 日 09:41 +08。


### FULL-V3 revision 71：每小時目標與成本回顧（2026-10-11 10:41 +08）

本次為實際執行的每小時回顧，上一筆為 09:41 +08；中間定向覆核不重複計成一小時回顧。**完整 P0–P7／R01–R13 目標保持未完成，沒有新的完整交付版。** A 同一回合 `01a128b6-c23a-72e0-b6a0-ceda00518b54` 仍 active，最新 revision 251；C 的唯讀查核已 completed／idle。沒有因觀察逾時重啟或增派 writer。

| 回顧面向 | 本小時證據、判斷及執行修正 |
|---|---|
| 可覆核進展 | C 的私有恢復記錄／退出四檔經有限接受後已整合到 A；人工面板入口及取消／等待準備已完成；服務／安裝查核確認一項跨 App 架構缺口及 helper 回收回條來源缺陷。這些是來源與整合進展，不是新 GUI 或系統恢復通過。 |
| 目前候選 | `candidate-A-version-integration-1` package SHA `a9af33c3def1b1967a8f83239485f3d6ad2b8545ef1ea86c0f0b1fb3523c4857`，App SHA `c1eb37358367ef9fb94bb65e247589107c2b0ac3eb08496f0822d816a8c0ca93`。T0 核對封裝原 Popen wait 0、compiled pins 與六份相依來源吻合、fixture=false／helperBundled=false／installed=false。後續 A 發現私有 checker 漏處理未保存新文件的普通確認面板，已補既有「捨棄」操作，須更新候選；候選 1 保留未執行 GUI 狀態，不作最終驗收包。 |
| 偏離與不必要功能 | 尚未新增方案外產品功能，完整 GUI／平台／擴充／回滾／簽署／TUN 要求沒有縮小。跨 App 缺口不能改名成 UNKNOWN 保留就結案，也不能因之宣告整個版本包無法繼續；先完成已具體可驗的同 owner 版本流程。 |
| 過度設計 | 本小時的生命週期查核必要，因它推翻「裝好服務就能接回原 agent」的假設。停止在未具原 owner 終態來源前延伸 checkpoint／模擬回條；未批准新 daemon、IPC 框架或服務註冊。後續只針對正常退出、原 owner 消失與資源恢复所需最小契約作設計，不能靠堆疊持久旗標補足。 |
| 過度測試 | 保留原選檔六輪失敗並停止自動點選重試，改人工配合；32／13／27／21 整套舊案例未重跑。這次普通 GUI 固定為完整版本回復及兩條新 App UNKNOWN 退出情境，明示 fixture 輸入的證據限制。建置首輪 private 欄位錯誤及本次確認面板修正屬 checker 缺陷，不能算產品新增通過，也不再增加相鄰情境作前置。 |
| 並行與資源 | C 的隔離產品與唯讀包已收束，A 正整合且獨占 GUI。尚無已定契約的新獨立實作包；不為填滿容量增派研究或重複測試。C master256／boundary hold、B SYSTEM 停止維持；沒有接管或另路重做被停止的工作。 |
| 下一個可觀察結果 | A 用修正後來源完成候選並執行三個普通 GUI 情境、正常 Quit 與原工作收尾，交付 raw results／HANDOFF；T0 針對最終候選核對。真人配合問題已送出、尚無答覆；即使使用者可配合，仍先等版本流程與 GUI 釋出，才安排真面板。未回答不視為同意，也不阻擋其他已授權工作。 |

P1 的全能力／真 chooser、P3 必要平台 producer、P4 完整跨程序恢復、P5 未完成擴充、P6 使用者簽署與 P7 安裝／TUN／效能長測均繼續保留原必要條件；本次沒有把來源檢查、候選封裝或管理回顧當成這些項目完成。下一次實際一小時回顧預定 11:41 +08；不以 heartbeat 設定存在替代執行證據。


### FULL-V3 revision 72：版本 GUI 失敗定位及人工配合確認（2026-10-11 11:00 +08）

使用者 10:45 +08 已回覆「可以，版本驗證完成後再提示我」。T0 已回應並通知 A；人工配合意願確定，**尚未啟动人工面板，也尚無真人選取的驗證結果**。必須先完成本節版本流程、釋出前一 App，再提示兩次原生面板操作；不重複詢問同一配合意願。

第一次 candidate-2 run `isolated-integration-lifecycle-9b8cfaf9-2364-41fc-ad90-e0229668e6ed` 在 App PID 55339 啟動後，因 sandbox 拒絕 runner 的 `/bin/ps` 觀察而使 Python 結束。stdout／stderr 及 App evidence 為空，原 Popen wait、outcome、termination 均缺失；此 run 保留 **FAIL／收尾證據未知**。T0 先停止下一個 App，要求 runner 將必要觀察 preflight 移到 Popen 前，其他觀察錯誤不得丟失原 handle，觀察逾時不等於程序退出。A 經正常 escalation 查 PID；T0 於 10:46:09 又取得完整 119,072-byte 程序表，精確原 PID／candidate-2 路徑無匹配。這只用於釋出當前隔離 GUI 資源，**沒有補作原 wait 或改判舊 run 通過**；新 run 使用不同資料根，原件不重用、不補假回條，沒有發送程序訊號。preflight 在 sandbox 先拒絕且不啟 App、正常 escalation 通過且不啟 App，才允許接續。

第二次 [普通 GUI run](../../.build/full-v3-automation-1/runs/isolated-integration-lifecycle-31e8ab9d-d860-4540-a9fe-d4b9d111c589/evidence/C2b-ordinary-failed.json)取得 App PID 56315 的原 Popen wait 0、實際 applicationWillTerminate 與 owner shutdown；先保存官方 1.14.2 完整基準，再经普通選單、預覽與確認選用 1.14.1。T0 已讀原事件與回條，並檢視精確 PID／window 105131 的 preview／failed WindowServer 圖：預覽未提早改選用，確認後顯示 1.14.1，核心仍未套用。**此情境整體未通過**，原因分為兩項：

1. 舊的 catalog 觀察器只接受兩個 `catalog_bridge.py` 路徑；1.14.1 profile 實際工廠使用固定 `forms_bridge.py`。A 修正 private observer 時須核對真 Process 的 cwd／arguments／執行檔及精確 profile／script pins，不能接受任意 Python 或任意 bundle 子路徑。
2. 已捕獲的原 NativeCatalog Process PID 56323 在正常關閉後仍未回收，`original-catalog-wait-after-normal-close.json` 的 waitReturned=false；終止回條 catalogOriginalProcessJoined=false，其餘當次 listed joins／Logbook pending 0 不抵銷此失敗。T0 源碼核對 `confirmSelection` 保留 selectedTransition 舊 bridge，`selectionApplied` 才關閉；在套用前 Quit 時，原 `versions.closeAndJoin` 只等待 operationTask，最終只關閉目前 workspace bridge，漏掉被保留的舊 bridge。這是實際產品缺陷，與上述 observer predicate 分開修復。

A 已接入既有最終 catalog 關閉路徑，針對 selectedTransition／pendingContext／rollbackRecovery 保留的 bridge 去重並避開目前 bridge；一般 stop／cancel 不提早清除恢復 context。T0 已定向讀目前修改及普通 Quit 呼叫點；尚待新候選與真 GUI 回條驗證，不能以來源存在宣告修復通過。原三個版本情境保留；為直接覆蓋這個新失敗，僅增加「普通選用 1.14.1 後，未 check／apply 即正常 Quit」一案，核對新舊原 catalog Process 各自 wait、App 原 wait 及沒有提交 apply。不加其他鄰近案例，也不重跑全套舊測試。

A 仍唯一 stage／GUI writer，C idle／原欄位 hold 與 B SYSTEM 停止保持；未安裝服務、未接管網路、未用私鑰、未變更公開 API 或 DB schema。這是失敗定位與必要修復紀錄，不是新的每小時回顧；下一筆實際回顧仍為 11:41 +08。


### FULL-V3 revision 73：版本整合四流程限定接受（2026-10-11 11:10 +08）

T0 接受同一 `candidate-A-version-integration-3` 的下列普通 GUI 功能／退出證據。package SHA `68606d691dec0cb68cd435d2f5e2590300e4016ac18e7633d6ee9ea815e27190`，App SHA `1376626e980629a2a96c6cdf36e5e1511e7b13f0aee69f2f34844bf05ae82de9`；直接相依來源與 compiled pins 相符。此為 P4 有界整合進展，**完整 P4／完整 v3 尚未通過**。

| 情境 | 原件與結果 |
|---|---|
| 選用 1.14.1、未 check／apply 即 Quit | [f19c13f1 原 wait](../../.build/full-v3-automation-1/runs/isolated-integration-select-quit-f19c13f1-d9c0-4c5c-8156-c755825a41ed/original-App-Popen-wait.json)：App 58585 wait 0；舊、新 catalog 58622／58709 均從原 Foundation Process 取得 wait。真 requests 只有 query／selectComposition，未提交 check／apply。已修復前輪套用前退出遺留舊 bridge 的缺陷。 |
| 真核心套用及完整回復 | [66882782 回條](../../.build/full-v3-automation-1/runs/isolated-integration-lifecycle-66882782-6998-4612-9921-b7e173a668b2/receipt.json)：App 59314 wait 0；實際 1.14.1 core 59473 → 回復 1.14.2 core 59683，同一 agent 59390。普通選用、check、apply、query、完整 rollback 均有真請求與回覆，journal 在原操作終態後 completed；三個原 catalog wait 通過。 |
| 載入歷史 UNKNOWN、未建立 client 即 Quit | [9a351d11 回條](../../.build/full-v3-automation-1/runs/isolated-integration-stale-no-client-9a351d11-a888-46c3-b187-752c68036107/receipt.json)：App 59840 wait 0；普通頁面保留 UNKNOWN 並禁止新版本檢查，退出保存原 journal／request／completed=false，沒有新 agent。 |
| 載入歷史 UNKNOWN、唯讀 refresh 後 Quit | [06e374d4 回條](../../.build/full-v3-automation-1/runs/isolated-integration-stale-refresh-06e374d4-000f-4de5-a630-6722b9d5ac08/receipt.json)：App 60075 wait 0；新 agent 60150 的 idle 未清除歷史責任，退出只取得本次新 session 的 shutdown／childrenJoined=true，原 journal／request／completed=false 保持。 |

T0 已直接讀四 run 的原 App wait、各原 catalog wait、actual request／owner reply、相應 termination；兩個 stale input 與退出後 checkpoint 全值及 journal pins 相同。完整回復的原設定 667 bytes、資產 99 bytes 與回復副本資產均匹配；原 source SHA `49ddf863caad2d96f5c80df1572a15be7d193f98fdf4bc5e535d34d0a221048e`，asset SHA `89b349f9134bad5ea70e69e4101d81818dd23a8580e48595e33c37ed76006b4d`。逐 READY 已有匹配 App PID／window 的 CG／desktop 回條；T0 檢視未套用退出、1.14.1 正在執行、1.14.2 回復完成及兩條 UNKNOWN 關鍵 WindowServer 圖。沒有以 PID 消失代替 wait，沒有 observer 訊號、觀察逾時或新 runner error；未重跑舊 32／13／27／21 案。

兩條 UNKNOWN 是明示 typed historical input，沒有真的舊 owner 請求，**只證明普通 GUI／退出守門，不證明真 crash／relaunch 成功恢復**。原兩次 candidate-2 FAIL 保留。另從 running 畫面發現 `NativeVersionsView.swift:36` 仍直接顯示舊 `versions.status`，已 check／apply 後仍提示須重新檢查，與當前狀態矛盾；列為待修文案，完整交付前須處理。此問題不改寫本次真核心結果，也不因它延後已約的独立人工 chooser 驗證。

A 已釋出 GUI，正完成精簡交接及人工 runner 的 post-Popen finally 原 wait 保護；該修補不需重建 App 或重驗四案。使用者 10:45 的配合意願保持，**人工模式尚未啟動**；就緒後由 T0 提示本次具體的 `chosen.jsonc` 匯入及新 `result.xiliu-result` 保存。C idle、master256／boundary hold、B SYSTEM 停止、私鑰／公開 API／DB schema／真實安裝及 TUN 邊界保持。下一筆實際每小時回顧仍為 11:41 +08。


### FULL-V3 revision 74：真人原生面板及跨 App 加密結果回讀通過（2026-10-11 11:23 +08）

T0 有界接受 [手動面板 run](../../.build/full-v3-automation-1/runs/p5-native-choosers-manual-20261011T031536Z-d98d68b7/runner-report.json)。使用 revision 73 同一 candidate-3，沒有重建；第一 App 61227 原 Popen wait 0、232.80 秒，第二 App 61880 原 Popen wait 0、11.32 秒。兩次均正常 Quit、原 catalog Process wait 返回、列明工作收尾、Logbook pending 0；沒有 observer 額外 signal、觀察逾時或 error。第一階段原兩個面板 observer Tasks 均已 await。

- 真 NSOpenPanel 選取 `chosen.jsonc`，經普通匯入副本、保存與重開；原始 271 bytes、保存副本及來源 SHA `6d203a8ed6d272ed1d4fda7389cc578ffd13d4565b90ccc1f707a21290f52c91` 一致，108-byte `rules.json` 與相對基底保持。沒有 URL／OK 注入。
- 真 format 工作 PID 61669 exit 0／原回收完成，完整 stdout 363 bytes，SHA `0019b9b4e926de29b15f8300fe3f716f7703641fb46cdbf7a80f47d2dd45c622`。真 NSSavePanel 保存新的 `result.xiliu-result`，5185-byte 密文 SHA `c986326fa5f341ac8d03dd2ae51c81838020453dabc926bcb512e8fbfeef3647`；首 App 解鎖與原完整工作／輸出一致。
- 第二 App 解鎖同一檔案，完整 bytes、job ID `F64DC528-FA90-4324-AD31-7B6968E5D806`、工具、輸出及 invocation identity 一致；`toolTransportFrames=0`，沒有重新提交 format 或套用核心。T0 直接核查原 bytes、實際工具回條、兩個 panel confirmed、兩階段結果及退出資料，檢視兩張解密 WindowServer 圖；先前已直接檢視兩個真面板。
- 使用者先表示「看得到，現在操作」，並在完成後對「兩個按鈕是否都是你親自按下」明確回覆「是，兩個都是我操作的」。這是兩面板的使用者親自操作確認；raw runner 的 `physicalHumanInput=UNVERIFIED` 保留，另記人工確認，不改寫機器原始證據。其餘選單、欄位及命令由既有 driver 操作，不擴張真人驗收範圍。

原六輪自動選檔 FAIL 保留；不重跑已通過面板或舊整套案例，不以本案宣告全部 P1/P2 或完整 v3 通過。本案沒有 helper 安裝、系統代理／DNS／路由／TUN、Keychain 或私鑰操作。

下一包已交同一 A：修正 `NativeVersionsView.swift` 已 check/apply 後仍顯示過期提示的具體問題，以當前真狀態一致呈現；沿用既有版本流程，只驗受影響狀態與正常退出。A 唯一 stage／GUI writer、child 0。C 並行唯讀盤點最多三個尚未完成且不依賴 B 受阻範圍的必要 P1/P2/P5 流程，推薦下一 ready 包；不修改產品／文件、不測試或新建框架，GUI 0／child 0。原 master256／boundary hold 與 B SYSTEM 停止不解除。T0 管理、定向核查與根文件保存；沒有新 worker、模型變更或其他範圍擴張。下一筆實際每小時回顧仍為 11:41 +08。


### FULL-V3 revision 75：還原續辦缺口修正與 P2 診斷流程分派（2026-10-11 11:33 +08）

已收件並讀回[人工面板最終交接](../evidence/full-v3-automation-1/A-manual-panels-execution-1-20261011/HANDOFF.md)、使用者確認及 completion，與 revision 74 原件一致；本包收束，沒有重測。

C 的唯讀盤點提出三項候選；T0 查後續原交付後撤回其中的「還原副本首次 check/start 未驗證」。[ASSETS A03](../evidence/v3-s4-native-assets-1/delivery.md) 及本文 1833／1851 原紀錄已明確補齊 DATA D07：run `9f4df9bd`、App 36022→36152 有新副本 check/start、API 與 owned traffic。舊 DATA delivery 的未驗證是當時狀態，不覆蓋後續證據；既有成果沿用其適用範圍，不冒稱新候選重測。C 已訂正並撤回重測建議。模組／覆寫與正常 Logbook 基本流程亦已有證據，不新增同類重測。

T0 已直接核對目前 `NativeWorkspace.swift:13/49/113/327–378` 及 `NativeAppData.swift`、備份 view：目的地發布後，待登記的 `pendingDataRestore` 只存在記憶體；start 只讀文件清單，續辦入口必須取得該記憶體值。這是跨 App 接線缺口，尚無實際重啟故障證據，不據此宣稱資料毀損。已派同一 C 實作 `FULL-V3-C-DATA-RESUME-1`：只寫新 `.build/full-v3-data-resume-1/` 及其 evidence；A stage／根文件／既有凍結包唯讀。最小私有待辦在發布前可靠保存，綁定本機資料根、同一副本及必要身分；重開只載入核對，經普通入口續辦，不自動套用、不重複建立副本，較新內容／不符記錄保留。沿用安全 IO 與還原引擎，不存密碼或新增明文敏感 payload，不改公開／package 契約或 DB schema。C 僅相關編譯及少量跨程序磁碟／拒絕驗證，GUI0／child0；最終普通 App 驗證仍由 A 整合後完成。

A 繼續 `VERSION-STATUS-1`，並已授權接續 `FULL-V3-A-FAILURE-LOGBOOK-1`：在自建 loopback 配置製造一次真佔埠啟動失敗與補償，分清失敗及恢復 child 的真實身分／原回收，普通 GUI 診斷與 Logbook 保存後由第二 App 只讀歷史，零重送。先查是否已有足夠後續證據，有則沿用；如回條不足保持 UNKNOWN，不延伸修改 B 受阻範圍。沿用已有 checker，必要接線與文字修正可共用一次候選建置，不新建測試框架或重跑已接受面板／完整矩陣。A 独占 GUI、child0；C 不改 A 的檔案，A 在 C 凍結前不合併。

原 P4 真跨 App 核心恢復、B STOP、master256／boundary hold、P6 使用者簽署、P7 另授安裝／TUN 均保持。這是新缺口核實與並行分工，尚未宣稱新修正通過，亦不是每小時回顧；下一次仍為 11:41 +08。


11:37 +08 定向驗收：T0 已接受 `VERSION-STATUS-1` 的顯示修正。兩檔最小增量與 compiled pins 相符；[新候選普通流程](../../.build/full-v3-automation-1/runs/isolated-integration-lifecycle-e96f50ba-653f-41a2-95c6-7815a2a5ee12/receipt.json) App 63390 原 wait 0／48.187 秒，原三個 catalog wait 返回、正常 Quit／列明工作收尾與 completed checkpoint 通過。T0 直接檢視同一 PID／window 105763 的四張 WindowServer 圖，待檢查提示保留，check 通過／套用／完整回復後均不再顯示過期 check；真核心由 1.14.1 PID 63544 回復 1.14.2 PID 63676。package SHA `59e94800db03df652e636fb79e1d4afa08a501fd08fc6c4f1a2112ca528f4852`、App SHA `e6d9f1f92b74903f7a321e194a02a85d06b51b87f00570b042a0c59c982dc6e6`。無 timeout／observer signal 或觀察錯誤；未重跑人工面板／stale cases。這是已知提示矛盾的限定修復，完整易用性及 v3 不因此通過；A 接續已派發的 P2 故障診斷流程，C 還原續辦仍在獨立實作。


### FULL-V3 revision 76：每小時目標與成本回顧（2026-10-11 11:41 +08）

本次實際回顧於 03:41 UTC 執行，上一筆為 10:41 +08。T0 重讀主方案 7.1c 的 P0–P7、完成條件及證據沿用規則，並核對目前分派與原件。A 同一回合仍 active（revision 309），C 的還原續辦回合仍 active（revision 532）；沒有因觀察等待重啟或另派替代 writer。

- **目標與進展：** revision 73 的普通版本切換／完整回復及退出守門、revision 74 的真人兩面板與新 App 解密回讀、revision 75 的過期版本提示修正已有各自限定接受。它們對應 P1/P2/P4；完整 P0–P7、C01–C16、O01–O07、必要 F 與 R01–R13 沒有縮小。仍未形成完整交付版。
- **偏離／不必要功能：** 在做的 P2 真佔埠失敗／補償／Logbook 回讀，直接對應「失敗有原因與恢復結果」；C 的待登記續辦修正對應資料恢復中斷後重開，已由目前來源確認記憶體接線缺口。沒有新增方案外功能。這两包尚在實作／準備，不計為新的產品驗收通過。
- **過度設計：** C 只補 App 私有持久待辦、既有安全 IO 與還原引擎接線；A 沿用既有 checker 與 Logbook。兩者不得延伸為共用 transaction／測試框架。P4 真跨 App 核心恢復仍缺架構與原 owner 終態證據，不能用資料續辦或歷史 UNKNOWN 守門代替。
- **過度測試與實際修正：** 本小時發現舊 DATA D07 的「未驗證」已被後續 ASSETS A03 補齊，已撤回重測建議；模組／覆寫／正常 Logbook 既有證據亦沿用。已通過人工面板、舊整套版本與全量表單不重跑。A 下一步僅一次普通故障及新 App 歷史回讀；C 僅受影響編譯、跨程序續辦與直接相關拒絕邊界，之後由 A 整合一條普通 App 流程。
- **資源與下一步：** A 獨占最後整合 stage／GUI，C 只寫獨立 data-resume 副本，兩者 child 0。先接受各自最小交付，再合併 C；沒有為填滿容量增派研究。C master256／boundary hold、B SYSTEM 停止保持，T0 不接管或改名重做受阻工作。

本次只更新既有總進度，沒有新建平行追蹤文件。P1 全能力、P3、P4 完整跨 App 核心恢復、P5 未完成擴充、P6 使用者免費 Apple Development 簽署與 P7 另授安裝／TUN／長測均保持必要未完成項。下一次實際回顧預定 12:41 +08；排程存在不算執行證據。


### FULL-V3 revision 77：資料續辦來源接受及故障流程前置失敗（2026-10-11 11:57 +08）

T0 有界接受 C 的[最終交接](../evidence/full-v3-data-resume-1/HANDOFF.md)與 `final/` 四檔 patch（SHA `5d1119424f0cb931a95e814d068665f7edbd5322b42c8d92d0709b78fb58cb82`）。只新增 App 私有 journal，接上既有 workspace／資料頁／備份頁；待辦在發布前持久保存，新 App 需明確重輸密碼才續辦同一副本。較新原件、清單、偏好及不符身分保留；操作開始前先比對記憶體與磁碟清單，重建後再核對起始基準。沒有新增公開／package 契約或 DB schema。

T0 直接核對四檔 final copy／stage／編譯 pins、相關來源與 [最終建置原 wait](../../.build/full-v3-data-resume-1/audit/build-20261011T035153Z-ab544520/receipt.json)（PID 66655，exit 0，11.197 秒，來源不變），並讀 [磁碟流程](../../.build/full-v3-data-resume-1/audit/disk-checks-20261011T035219Z-c4675216/run-report.json)的 14 份原 wait 與相關原始 reports。三個中斷位置、部分偏好續辦、完成去重、錯密碼、八項拒絕及兩種外部清單更新均通過所列直接檢查；13 個執行程序加一個 CLI 編譯不等於 14 次 App 驗收。首輪混合來源 build FAIL、首 CLI TLS fixture FAIL、中間凍結均保留；唯一整合輸入為 `final/`。未重跑舊全套測試，沒有 GUI／核心／helper／真系統效果或斷電證據。

A 的 [P2 首 run](../../.build/full-v3-automation-1/runs/p5-failure-logbook-20261011T035045Z-d8d3721e/evidence/failure-logbook-failure.json) 則保留 FAIL：初始自建未命名草稿沒有先保存，新 driver 在匯入時等待普通確認面板而逾時；actualOwnerReplies 為空、核心未啟動，不能當佔埠故障結果。T0 已直接檢視精確 App PID 66579／window 105975 的 WindowServer 圖，確認「保留目前設定的變更？」sheet。AX／事件權限未授予，主對話已請使用者按普通捨棄按鈕；原 runner／App handle 保留，尚無原 App wait，不啟第二 App，不以 PID 消失或強制訊號補收尾。

C 此包已 completed／idle，沒有再派相鄰測試。A 已收到最終四檔，為唯一整合／GUI writer：可先做來源準備；待原 App 正常收尾，再修既有 driver 前置，於下一必要候選合併 C，依序完成原 P2 故障／歷史回讀及資料續辦普通 App 流程。後者使用實際可重開的原生表單／備份，明列失敗注入，不用 CLI 的 `forms=[]` fixture 代替；完成後再開確認無 pending／無第二副本。已接受 chooser、D07 與八項 CLI 拒絕不全部重播 GUI。P4 原 owner 跨 App 恢復、B SYSTEM 停止、master256／boundary hold、P6 使用者簽署、P7 另授安裝／TUN 保持；本節不是完整 v3 完成，也不是新的一小時回顧，下一筆仍為 12:41 +08。

12:04 +08 準備順序修正：T0 直接核對原 started.json，PID 66579 執行的是獨立 `candidate-A-failure-logbook-1` bundle。原面板只阻擋下一個 App；此前把來源合併也排在其後，屬不必要的串行等待。已明確交 A 現在合併 C 四檔、修初始保存前置及準備資料續辦 private GUI 接線，固定來源後可編譯／封裝到全新候選。原 bundle、run、已載入 runner 與原 handle 保持；不啟第二 App、不覆寫當前可執行檔或共用動態資源。A 已回覆並開始準備；新 GUI 仍需原 App 真正正常收尾及原 wait，時間經過不代表面板已處理。


### FULL-V3 revision 78：資料續辦整合候選準備完成（2026-10-11 12:21 +08）

A 已整合 C 最終四檔、補齊故障 driver 的初始保存，沿用既有 checker／runner 加入資料還原三程序流程；見[整合差異](../evidence/full-v3-automation-1/A-data-resume-integration-1-20261011/private-GUI-wiring.diff)。私有失敗注入只接受本包自建根、明示 first phase／flag、owner 與 evidence 範圍，在真副本發布後、清單登記前返回錯誤；既有 fixture gate 保留。後續必須由普通備份及實際表單完成重開、明確輸密碼續辦同一副本，再開確認無待辦／重複副本。這不是真崩潰或斷電證據。

[新候選](../../.build/full-v3-automation-1/bundles/candidate-A-data-resume-and-failure-2/package.json) App SHA `62254766f7ee9047c5882e3d147ba72f76017a496263395f1ca6bcbccd5d160d`，fixtureMode／helperBundled／installed 均 false。T0 直接讀四份[建置回條](../../.build/full-v3-automation-1/audit/builds/A-data-resume-and-failure-preparation-1-53de2ab6/build-receipt.json)：XiliuApp 68296、NativeRuntimeAgent 68384、NativeTUNHelper 68404、ScriptWorker 68422 的原 Popen wait 均 exit 0／sourceStable=true；九個直接相依來源與編譯 pins、包內五個 executable digest 均相符。這只接受整合與建置準備，P2／資料 GUI 尚未通過；沒有另建測試框架或重跑既有面板、版本全套、D07 及拒絕矩陣。

原 PID 66579／runner 仍持有 GUI，尚無原 App wait／termination。命令列 AXTrusted=false 不代表 App 受支援桌面工具不可用：T0 已用該工具唯讀精確原 bundle，確實取得原確認面板。使用者 12:17 明確批准桌面工具按此次自建草稿的普通捨棄按鈕並正常退出。惟轉達目前替代 T1-A 的工具呼叫被自動核准審查拒絕；補充先前持續派工與替代接續授權後仍被拒絕，理由是缺少對現任收件者明確 follow-up 傳訊授權。T0 已就此單獨請示；被拒訊息未送達，未繞道操作、未改權限、未啟第二 App。批准後仍由單一 GUI owner 收尾，取得原 wait 再按 P2 → 資料流程續行。

原 driver FAIL 保留。P4 真跨 App 核心恢復、B SYSTEM 停止、master256／boundary hold、P6 使用者簽署、P7 另授安裝／TUN 不變；完整 v3 未完成。本節不是新一輪每小時回顧，下一次仍為 12:41 +08。

12:24 +08 狀態更正：T0 從替代 A 的實際收件內容確認，12:17 發出的較早一則授權轉達已送達，A 已表示將使用桌面工具處理原 App。之後兩次被拒訊息仍未送達，不能據此說全部轉達均受阻。A 此刻為 inProgress／waitingOnApproval；原 App wait 及 termination 仍不存在，沒有完成桌面操作或正常退出的證據。眼前操作已有已送達指令，追加的持續傳訊授權仍待使用者回覆；T0 不繞過後续傳訊的拒絕。

12:33 +08 原測試收尾接受：桌面工具處理原匯入 sheet 後，同一 App 普通 Quit 又出現自建匯入草稿的確認，已由工具完成。T0 直接讀 [原 App wait](../../.build/full-v3-automation-1/runs/p5-failure-logbook-20261011T035045Z-d8d3721e/evidence/original-App-Popen-wait.json)、termination、original-catalog-wait-after-normal-close 及 owned-loopback-original-close：App 66579 原 handle wait exit 0；原 catalog 66588 經既有 bridge close、原 Foundation Process wait 返回（terminationReason 2／status 15）；原 runner 66576 的兩個 sockets 與 upstream thread 完成原持有者收尾。actualRequests=[]、runtimeClientAbsent=true、核心未啟動、Logbook pending=0；沒有額外 observer signal／observation error。首 run 的 [report](../../.build/full-v3-automation-1/runs/p5-failure-logbook-20261011T035045Z-d8d3721e/runner-report.json) 保留 passed=false／flowCompleted=false／timeoutObservation=true，約 2492 秒包含面板等待，不是故障診斷功能通過。這次是已批准的工具操作，不是使用者親按。GUI 前置已釋放，A 可依已送達的既定指令接續修正後 P2 → 資料三程序流程；先前追加的後續傳訊批准仍待回覆。


### FULL-V3 revision 79：每小時目標與驗證成本回顧（2026-10-11 12:41 +08）

本次實際回顧在 04:41 UTC 進行，上一筆為 revision 76 的 11:41 +08。T0 重讀主方案 7.1c 的完整 P0–P7／驗收與分工，核對目前來源、兩次 App 原回條及工作對話現況。A 同一回合仍 active（revision 359）；C 已 completed／idle（revision 559）。沒有為等待而重啟工作或增派 writer。

- **目標與有效進展：** C 已補上還原發布後的持久待辦，限定元件驗證已接受；A 已合併至新候選並完成四產物建置。這對應 P1 的資料恢复中斷保護。資料普通 App 三程序尚未執行，P2 故障／補償／歷史鏈尚未通過，完整 P0–P7、C01–C16、O01–O07、必要 F 及 R01–R13 沒有縮小，也沒有產生新的完整交付版。
- **新失敗與判定：** 修正初始保存後，新 run [940ba458](../../.build/full-v3-automation-1/runs/p5-failure-logbook-20261011T043450Z-940ba458/runner-report.json) 的 App 70076 原 wait exit 0、正常退出，約 12.6 秒；結果仍 passed=false。首個 check 的斷言 A2RealCheck 未通過，原回覆只有 authenticated，未送出 check／apply。原配置有公開檔案引用，目前正在核對保存、工作資料夾與材料快照前置；尚未直接證明根因。這不是所要求的佔埠失敗／補償結果，不能計為 P2 行為驗收進展。
- **偏離與不必要功能：** 持久還原續辦及一次真故障的原因／恢復追溯，均在既定 P1／P2 範圍。沒有新增獨立功能、追最新核心版本或改簽署順序。P4 原 owner 跨 App 成功恢復缺口不由 DATA 續辦或 UNKNOWN 守門取代。
- **過度設計與驗證成本：** 本小時沒有新建通用框架，沿用既有還原引擎、checker、runner 與 Logbook；但兩次 P2 run 都被前置步驟攔住，準備品質需改善。第一輪約 2492 秒包含長時間面板／批准等待，不能算新增產品成果。CLI AX 權限曾被過度推論為所有桌面操作不可用，已改用受支援工具並經使用者批准完成普通操作；原 handle／wait 保存是必要收尾，沒有擴成第二套 lifecycle 框架。
- **本輪採用的成本控制：** 原失敗保留；先定位同一配置的全部直接前置，再修既有 driver 及驗原 P2 流程。材料確認守門保持；不為通過測試繞過。已接受的人工 chooser、D07、版本全套、C 磁碟拒絕案例與全量來源 hash 不重跑；T0 本輪只核九個直接相依來源、包內 executable 與原回條。資料流程完成既定三程序即可停止，不加相鄰矩陣。
- **分工與界線：** A 繼續唯一產品整合／GUI writer，C 不再派相鄰測試。B SYSTEM 停止、master256／boundary review hold 保持，沒有另名或由 T0 接管。較早的桌面授權指令已送達且已執行，現有 A 任務可續行；自動審查另要求的後續傳訊批准仍待使用者回覆，不因此擴張授權。P6 使用者私鑰簽署、P7 另授安裝／TUN／長測仍是必要未完成項。

下一次實際回顧預定 13:41 +08；預定時間不作已執行證據。本次已完成的收尾、來源接受與候選準備，均不替代尚缺的普通 App、完整平台、系統及日常使用驗收。


### FULL-V3 revision 80：真故障與 Logbook 跨 App 流程限定接受（2026-10-11 12:56 +08）

T0 接受 [P2 run 1480c41c](../../.build/full-v3-automation-1/runs/p5-failure-logbook-20261011T045112Z-1480c41c/runner-report.json) 的限定普通 GUI 流程。候選為 `candidate-A-data-resume-and-failure-3`，package SHA `e0dbfd143ea8e0f20b8b59788db919a7e53e91668c4cc3d152dc9d5293f0c882`、App SHA `697da00b332f2e4c1e8489b3b0aa4e8a724deeb8350888dc2815ce8b429020af`。四個建置原 PID 71131／71165／71179／71194 的 wait 均為 0／來源不變；封裝 PID 71330 原 wait 0。T0 讀兩個私有 checker 的最小差異，核對其 compiled pins 與包內 executable；沒有重驗全部來源或無關流程。

| 限定必要項 | T0 直接核對的原始證據 |
|---|---|
| 真啟動失敗及補償 | 原有效核心 71501；自建 loopback 埠已被原 runner 持有，失敗核心 71511 exit 1／reaped=true，恢復核心 71512 使用不同 instance 與 kernel executionVersion 1476307（失敗者 1476305）。真回條為 restored／startFailed。失敗完整 input SHA 與 blocked.jsonc 相同；恢復 input SHA 與原有效配置完整 bytes 相同。 |
| 失敗與恢復程序責任 | 失敗 child 的 parentOwnWait／readerJoined／stdinClosed／stdoutStderrClosed／confirmed 均 true，closeFailures=[]；原本執行配置及恢復後 loopback 都收到同一自建 nonce。正常 Quit 的尾端 owner shutdown 回覆 childrenJoined=true，恢復核心 71512 exit 0／reaped=true／alive=false。沒有以 PID 消失代替原回收。 |
| GUI 原因與保存 | 普通 apply intent 的 correlationID／sessionID 與真 owner 回條一致，並與已保存 apply artifact 關聯。失敗分類 listenerAddressInUse、恢復結果與原 worker 身分可見；T0 檢視恢復狀態與已保存 Logbook 的兩張匹配 App 71437／window 106490 的 WindowServer 圖。 |
| 新 App 歷史回讀 | 保存副本 ID `4572B69C-D931-4D02-AFA6-A7A21FEC51A2`，canonical SHA `4fb54e6405f641c45f9a5f7d9366a52e44ba0362478132125eb603ac8bbd7993`；原 App、磁碟檔及新 App 的完整 savedObservation 全值相同。App 71524 沒有 runtime client／receipt／owner reply／重新送出操作，第三張實際圖顯示核心未啟動、選取同一已保存副本。 |
| 退出與測試資產 | App 71437／71524 原 Popen wait 均 exit 0，分別約 19.85／10.86 秒；catalog 71487／71527 均取得原 Foundation Process wait。列明工作全部收尾，Logbook pending 0；runner 71427 的兩個 sockets 與 upstream thread 已回收。無觀察逾時、額外 observer signal 或 observation error。 |

保存的 restored artifact 固定在恢复當時，故 recoveryOutcome=`restoredWorkerObservedCleanupUnknown`、alive=true 是當時狀態；它不證明其後退出收尾。T0 以尾端真 shutdown 回條判定之後的回收，新 App 保留原歷史，沒有把它改寫為即時執行結果。所有 GUI 操作為既有 driver／工具，physical human input 未驗證；亦沒有 TUN／系統接管或完整 P2／v3 通過的宣告。

三輪原失敗仍保留：d8d3721e 初始草稿未存而卡面板；940ba458 公開檔案引用未備妥，尚未送出真 check；c6e92413 已真失敗／補償，但私有 checker 錯讀只在版本模式記錄的 requests。最後一項改以普通 Logbook intent 與相同 session／operation／snapshot 的真 owner 回覆關聯，沒有修改後端守門或公開契約。P2 fixture 改為無外部檔案引用的完整自建配置，固定要求仍是佔埠失敗、同一舊配置恢復、真流量、可讀診斷及跨 App 歷史；DATA／ASSETS 的既有材料驗收另保留，並未以本案覆蓋。

DATA 方面，4f391e36 的私有 driver 尋找舊 context 控件而逾時，App 70706 已普通退出；改用現有「編輯這組設定 → 檢視 → 確認」後，[2eecf04a](../../.build/full-v3-automation-1/runs/p5-data-resume-20261011T045213Z-2eecf04a/runner-report.json) 已建立真表單 context 並保存，但仍在分流頁尋找設定檔頁的 native-document-name，App 71556 原 wait 0／14.22 秒且正常收尾，結果保留 FAIL。兩輪都尚未建立還原副本，runner 頂層 failureInjected=true 是選定模式，不能當已到達注入點的證據。A 正補上普通 documentPage 切換；只修資料私有驗證入口，之後完成原定三程序。已接受 P2 不為相鄰測試導航修改而全套重跑。

本節不是每小時回顧；最近一筆仍為 12:41 +08，下一筆 13:41 +08。P1 全能力、P3、P4 真跨 App 核心恢復、P5 其餘擴充、P6 使用者簽署及 P7 另授安裝／TUN／長測仍未完成，B STOP 與 master256／boundary hold 保持。

### FULL-V3 revision 81：同一候選的資料續辦與故障診斷接受；事件接線續派（2026-10-11 13:12 +08）

T0 接受 `candidate-A-data-resume-and-failure-4` 的兩項限定流程。[DATA 交接](../evidence/full-v3-automation-1/A-data-resume-integration-1-20261011/HANDOFF.md)及[完成回條](../evidence/full-v3-automation-1/A-data-resume-integration-1-20261011/completion.json)對應 package SHA `2aa39692db04563b92fa98071d8a56e6ec40262b2fc31b3a1b4c0966161de087`、App SHA `f81497001bd2f3176bc32810f82166e0ff45dc6ce7987d333c9e46d9a0ca3d3b`。四產物原 build PID 71830／71859／71873／71885 及封裝 71928 的原 waits 均 exit 0；T0 實讀回條，核對五個 executable、六個直接來源與 compiled pins。相對候選 3，只有私有 NativeDataAppChecks 的普通設定檔頁切換一行差異；沒有產品導航、後端或公開契約變更。

[DATA run 93567564](../../.build/full-v3-automation-1/runs/p5-data-resume-20261011T045804Z-93567564/runner-report.json)的必要結果：

| 項目 | 狀態與證據 |
|---|---|
| 實際表單與加密備份 | 通過。普通 GUI 建立並保存非空表單 context；原件兩版本、兩份 forms、完整來源及材料 blobs 經解密 payload／副本全值核對。沒有採 C 的空 forms fixture。 |
| 真發布後中斷與重開續辦 | 通過。第一 App 71959 真 atomic publication 後、登記前注入錯誤，原件及清單不變，密碼清除。第二 App 71984 只載入待辦，重輸原備份密碼後經普通入口完成；checkpoint、descriptor／document mapping 及目的地 device 16777229／inode 9395220 一致。原 journal prepared 是發布前 durable intent，沒有改寫歷史；發布狀態由實際目的地及 inspect 確認。 |
| 第三 App 無重複副本 | 通過。App 72000 無 pending；原兩項清單只增加一份還原副本，共三項。T0 獨立讀磁碟，原件 66 與副本 79 個 entries 的完整 vector、最終 index、偏好檔 bytes／inode 均相符；同一副本未被替換。 |
| 無自動執行及收尾 | 通過。三個原 App waits 均 0，17.64／11.82／9.97 秒；三個原 catalog waits 返回、相關 jobs／writer 正常收尾，Logbook pending=0。runtime client／receipt 均無、actualRequests=[]，沒有核心套用或重送。 |
| 真画面 | 通過。T0 直接看發布後 pending、新 App pending、續辦完成及第三 App 無 pending 共四幅 WindowServer 原圖；各自 PID／window owner 相符。新 App 提示重新輸入原備份密碼，完成畫面明示核心尚未套用。 |

checkpoint `8174BAD7-1926-4559-96EA-40577D7FE066`、目的地 `F606DFFC-7B8A-414C-B596-9BDE4ADA3EA1` 全程一致。原件 vector `d19817bce4a739b7e1c05e6151939622d037b70388b13eb7f8c123303979f67f`、完成副本 vector `88d46f7a599eb1f89b36eac8072256773fc136f9bedcbcccc82cfaae9b10d9d9`、最終清單 SHA `ff7b1292aaec3b9241889d081b67258aa4e9f1cea52a87cde129c0b43072b088` 已直接核對。偏好為標明的 synthetic 非 runtime binding，不能當真 RPC；中斷為發布後明確注入加正常 Quit，真 crash／斷電仍未驗證。

[P2 run 0353ac1f](../../.build/full-v3-automation-1/runs/p5-failure-logbook-20261011T045953Z-0353ac1f/runner-report.json)在最終候選補驗通過。原因是資料私有入口修正改變 App binary 與精確 XPC 對端身分；只執行一次同流程，不重播其餘矩陣。App 72098／72127 原 waits 0，16.69／10.57 秒；原 catalog waits、termination 與自有 loopback sockets／thread 收尾完成。真佔埠失敗 child 72119／executionVersion 1478059 exit 1、reaped、kernelObservedRetired；parentOwnWait、readerJoined、stdinClosed、stdoutStderrClosed 及 preparation 回收均 confirmed。恢復 worker 72120／executionVersion 1478061 為不同 instance，完整 input SHA 與原有效配置一致，前後真 nonce 流量相同；尾端原 shutdown 回條另證實該 worker exit 0／reaped／childrenJoined。

T0 直接看三張故障／診斷／新 App 歷史 WindowServer 圖，並將兩次 savedObservation 與磁碟 artifact `2ED43C09-864F-4074-AE2E-AAE01C32E84D` 全值比對。普通 GUI intent、原 owner receipt、保存副本的 operation／session 一致；新 App 沒有 check／apply／refresh。歷史副本仍保存當時 `restoredWorkerObservedCleanupUnknown`，不以之冒充其後收尾；後續成功清理以原 shutdown 證據判定。原 P2 三輪 FAIL、候選 3 PASS 及 DATA 兩輪前置 FAIL 全部保留。本包沒有重跑 chooser、D07、版本全套或 C 八項拒絕矩陣。

13:10 +08 使用者明確回覆「授權向目前替代 T1-A 持續傳訊與派工」，先前傳訊限制的欠缺授權已補齊。T0 已向同一 A（`01a12522-8a85-7fd1-8620-117034c6412d`／local）成功送達 `FULL-V3-A-LOGBOOK-EVENTS-1`，沿用既有模型及設定。原 App 66579 已依前次批准正常關閉，不再操作或啟動它。

下一包的來源缺口已由 T0 唯讀核對：目前 NativeLogbookView:62 仍明示腳本／實體網路事件待接線；NativeAppLogbook 沒有腳本 receipt 入口，Workspace 只接 runtime／observation／tools；原腳本 request／run／definition／binding 與 AutomationCoordinator 持久歷史已存在。A 沿既有持久記錄與遮罩補普通 Logbook 追溯，保留真來源、結果／UNKNOWN、重複讀回去重及原生命週期；不得靠重送工作補記、將注入／snapshot 稱為 physical、或自動保存敏感正文。必要驗證只覆蓋新接線、真隔離工作及普通 GUI 保存／新 App 回讀。公開／package 契約、B 受阻範圍或其他保護界線若有依賴，須先提出精確衝突並繼續獨立部分，不自行突破。

A 為唯一 stage／GUI writer、child 0；C idle，master256／boundary hold 與 B SYSTEM STOP 保持。完整逐能力 GUI、P3、P4 原核心 owner 跨 App 成功恢復、P5 其他未驗證、P6 使用者簽署、P7 另授安裝／TUN／長測仍是必要未完成項。這兩項接受不構成完整 v3 完成。本節不是新的一小時回顧，最近實際回顧仍為 12:41 +08，下一筆 13:41 +08。

13:26 +08 相依查核與管理限制調整：T0 已讀 [Logbook 相依說明](../evidence/full-v3-automation-1/A-logbook-events-1/dependency-map.md)，並直接核對 A 的 network receipt、Driver、Coordinator、StateStore、腳本 query 與持久 Logbook。原網路 observationID／producer generation／來源證據存在於 A 內，原 query 只帶狀態與計數，不能由 App 補造；排程入場前拒絕亦有相同缺口。T0 先前加入的 package 契約凍結屬本包管理限制，並非使用者的公開 API 禁令。已向同一 A 成功放行六個既有 A 私有 Core／Transport 檔及必要 helper 的最小相容增量；public types／公開 API、DB schema、Server／XPC interface、B 的平台 broker／issuer／producer／核心 owner 及原網路採樣／分類仍保持。這不是縮小網路事件要求或接管受阻工作。

原控制 checkpoint 上限為 4096 筆／64 MiB；為日誌或無動作拒絕額外耗盡它會使原排程 capacityBlocked，故不得採此方案，也不得每次複寫累計全部事件。必要時可復用既有 NativeDurableLogbook 作來源側 typed 容器，隔離追溯容量／IO 失敗，不新增通用框架、刪歷史或擴大限额。事件讀回須保留原來源 session／時間／完整投影，不能以新 App 的 session／now 補值而造成同 ID 不同內容。讀回有界分頁、真 envelope ≤64 KiB、原身分去重及持久成功後推進 cursor；額外讀回 Task 要取消並等原 await。A 更新同一相依說明後直接實作，必要驗證僅涵蓋新接線；目前尚無新產品 PASS。最近實際每小時回顧仍是 12:41 +08，下一筆 13:41 +08。


### FULL-V3 revision 82：每小時目標與實作成本回顧（2026-10-11 13:41 +08）

本次實際回顧於 05:41 UTC 執行，上一筆為 revision 79 的 12:41 +08。T0 重讀主方案 7.1c 的完整 P0–P7／必要完成條件，核對 revision 80／81 已接受原件、目前 A 的工作狀態及新事件接線來源。A 同一回合仍 active（最新 revision 414）；沒有因等待或觀察逾時重啟。C 原資料包已收束，未再派測試。

- **本小時有效進展：** 真佔埠啟動失敗、舊配置補償、可讀診斷及新 App 歷史回讀已有限接受；資料真發布後注入中斷、新 App 明確輸密碼續辦同一副本、第三 App 無 pending／無重複副本亦已有限接受。最終同一候選與五次普通 App 退出證據見 revision 81。原 FAIL 保存，真 crash／斷電、physical human input 或 TUN 不由這些證據替代。完整 P0–P7、C01–C16、O01–O07、必要 F 與 R01–R13 沒有縮小。
- **對目標的對應：** 正在實作的 Logbook 腳本／網路事件直接對應 P2 的追溯及 P5 的擴充流程。原事件身分已存在於 A 的 Driver／Coordinator／腳本 owner，原 query 缺完整輸出；不能只呈現狀態或由 App 補造事件。尚無新事件包 build／普通 GUI PASS，也沒有形成新完整交付版。
- **管理限制修正：** T0 已撤回自己加入、妨礙必要接線的 package 契約凍結，允許既有 A 私有接線與閉合可選 metadata 欄位的最小相容增量；保留公開 API／ProductEvent、DB schema、Server／XPC interface、B 受阻範圍及原網路採樣／分類。使用者已授權向目前替代 A 持續派工，相關修正已成功送達。
- **過度設計與實際修正：** 沿用既有 NativeDurableLogbook，來源側記錄容量／IO 狀態須與原排程控制 checkpoint 分開；禁止為每個事件增加控制 checkpoint 或複寫累計全部事件。新來源已開始採閉合投影與有界分頁，尚待全鏈路驗證。原來源 session／時間、完整事件去重及真持久成功後推進 cursor 是本次必要行為；不另建一般事件平台或擴大容量掩蓋問題。
- **記錄量與失敗處理：** T0 在初版接線发现 Panel 等待結果每 50ms 發送的內部 panels 查詢會被當成新操作，最長等待可產生約 12,000 筆，超過 App 保存預算；已交 A 修正為原 menuOpened／explicitRefresh 各一次，純輪詢不新增操作。另發現僅入記憶體 queue 即記入已提交集合，可能阻擋寫入失敗後補存；已要求分開 pending 與持久確認。A 已接收並實作，未把修正意圖當通過證據。
- **驗證成本：** 本小時 P2／DATA 的早期前置失敗已定位並修復；最後 P2 一次重播是因候選 App binary／精確 XPC 對端身分改變。後續只驗事件接線新增的來源、持久失敗／去重／讀回／收尾及一條普通 App 流程；已接受 chooser、完整版本流程、D07、C 磁碟拒絕案例、P2 佔埠流程及全量來源 hash 不因新記錄欄位重測，除非新差異證明其受影響。
- **分工與剩餘界線：** A 唯一 stage／GUI writer、child 0。C master256／boundary review hold、B SYSTEM STOP 保持，不由 T0 或其他角色接管受阻範圍。未發現已定契約且不衝突的新獨立實作包，不為填滿容量增派研究。完整逐能力 GUI、P3、P4 原核心 owner 跨 App 成功恢復、P5 其餘功能、P6 使用者免費 Apple Development 簽署及 P7 另授安裝／TUN／長測仍未完成。

本次沿用既有總進度記錄；已接受成果不重新計數，來源準備不等於產品驗收。下一次實際回顧預定 14:41 +08；預定時間不作執行證據。


### FULL-V3 revision 83：每小時目標與實作成本回顧（2026-10-11 14:41 +08）

本次自 06:41 UTC 開始回顧，於 06:42 UTC 保存記錄；上一筆為 revision 82 的 13:41 +08。T0 已重讀主方案 7.1c 的完整 P0–P7、完成條件與保護界線，核對 A 同一工作回合仍 active（最新 revision 470）、實際來源差異、建置回條與兩輪事件記錄 GUI 失敗。完整 C01–C16、O01–O07、必要 F 與 R01–R13 保持；本小時沒有新增整包產品 PASS。

- **有效進展與需求對應：** P2／P5 的原來源記錄、App 有界讀回與持久配對已接線；原 session／時間／事件身分保留，App 寫入失敗不前移 cursor，普通重新整理可開啟經驗證的來源查詢並補讀尚未匯入的歷史。純 Panel 輪詢不再新增操作；有原來源 session 的回條改走來源匯入，避免 App 重記同一回條。這些是既定追溯及恢復需要，不新增一般事件平台。實際 GUI／跨 App 全鏈路仍未通過。
- **第一輪失敗保留：** [2a168c3f 結果](../../.build/full-v3-automation-1/runs/p5-logbook-events-20261011T061216Z-2a168c3f/runner-report.json)中，普通流程取得手動、Panel、受控 cron 與合成網路的隔離 JSC 原回條，最大 envelope 13,623 bytes，並呈現 App archive 不可寫時未確認的原來源尾端。App 77637 原始 wait 返回 0；但 catalog 原程序清單為空，不能算原等待已完成。整包維持 FAIL，第二 App 未啟動；A 已補接既有 catalog 觀察，未把空清單降為通過。physical network、無人值守真計時與 physical human input 仍未驗證。
- **第二輪定位到實際等待卡點：** [07ddb419 失敗](../../.build/full-v3-automation-1/runs/p5-logbook-events-20261011T062045Z-07ddb419/evidence/logbook-events-failure.json)的首個 cron run `CB2AE087-95E8-468B-985A-48A6FF39497B` 已有 admission／running，後續 run 為 joinRequired。原腳本 PID 78483 不在程序清單，原 App 78456 的等待及正常關閉卻尚未返回。[原 Agent 堆疊](../../.build/full-v3-automation-1/runs/p5-logbook-events-20261011T062045Z-07ddb419/evidence/original-agent-sample-1.txt)的 1353 次採樣均停在 NativeOwnedScriptSupervisor.swift:189 的 Process.waitUntilExit／CFRunLoop。這是等待卡點的直接證據；PID 消失不是 own wait／reader／callback 收尾證據。
- **最小修復與證據限制：** A 已把 process.run 至 IO／原 wait 之間的 await observed 改為保留並最終等待的觀測 Task，保存實際啟動／等待 thread ID，原六個 FD、reader、callbacks、精確 worker 身分及退出狀態要求保持。[Apple waitUntilExit 文件](https://developer.apple.com/documentation/foundation/process/waituntilexit())確認它輪詢目前 run loop；跨執行緒是否就是本輪根因仍是待驗證假說。四個元件的 [build 6 原回條](../../.build/full-v3-automation-1/audit/builds/A-logbook-events-wait-loop-build-6-87b7f047/build-receipt.json)均 own wait 0／來源穩定；T0 於 14:38 核對來源 pins `cf9477a4074d7c4b8cb7de802ebb6ebc37a6aaac0d2e31e3a1db78059a915302`，相對 build 5 僅四檔改變，四檔實際 bytes 相符。這只接受建置與差異證據；舊失敗不被新 binary 取代，worker 修復與新 GUI 尚未通過。
- **成本與避免過度工作：** 本小時兩次編譯失敗、catalog checker 漏接與 cron 原等待卡住均保留，不重跑碰運氣、不增加 timeout 或更改 cron 頻率掩蓋原問題。修復直接影響腳本完成及正常 Quit，屬必要工作。下一步限於不佔 GUI 的受影響 worker 檢查、原程序收尾、最終候選的一條事件記錄／第二 App 補讀；已接受 C4 的 P2／DATA、chooser、版本流程、D07 及全量來源 disk hash 不因本包重做。T0 以同一 live handle 的有界 wait 及來源差異查核跟進，不另建狀態或測試框架。
- **分工與授權修正：** 原先嘗試向 C 傳送唯讀協查，因該目標缺少當前明確授權被自動審查拒絕，訊息未送達。使用者隨後明確選擇「僅由目前 T1-A 繼續」，已遵照，不再重試 C 或換路徑派工。A 仍唯一 stage／GUI writer、child 0。延遲回覆的舊 App 66579 手動面板問題已由其原正常關閉證據釐清，不重新開啟舊 chooser 工作。C master256／boundary hold 與 B SYSTEM STOP 保持；未操作私鑰、正式資料、安裝或系統代理／DNS／路由／TUN。

目前仍未形成完整交付版。完整逐能力 GUI、P3、P4 原核心 owner 跨 App 恢復、P5 其餘驗收、P6 使用者免費 Apple Development 簽署及 P7 另授安裝／TUN／長測保持必要未完成項。下一次實際回顧預定 15:41 +08；預定時間不是執行證據。


### FULL-V3 revision 84：事件記錄候選及受限 worker 接受；原測試收束待授權（2026-10-11 15:05 +08）

T0 已全文讀回同一 A 的 [HANDOFF](../evidence/full-v3-automation-1/A-logbook-events-1/HANDOFF.md)、[completion](../evidence/full-v3-automation-1/A-logbook-events-1/completion.json)與[精確收束方案](../evidence/full-v3-automation-1/A-logbook-events-1/original-run-cleanup-plan.md)，核對交接、方案、來源差異及受限 worker 回條的實際 SHA。A 原工作回合已由工具確認 completed／idle；原 runner 保留，這不代表原 App 已退出。當前整包狀態固定為 **LIMITED_WORKER_PASS／GUI_NOT_ACCEPTED／CLEANUP_AUTH_PENDING**。

`candidate-A-logbook-events-4` 的 package SHA 為 `3083980c01e6347f8345dc22a661e052cb68c4578f8875724db5f15a7716c601`、App SHA 為 `e01b7b2cec100fa9c16af37df2edcf94b170925806a83efff31f3c28c712fb83`。四產品 build 6 的原 waits 與 419 檔同來源 pins 已於前段接受，封裝僅採已准的隔離 ad-hoc；helper 沒有捆綁或安裝。T0 已核對新候選的四項實際 JSC worker：延遲 observer、exception、timeout、原 cancellation；各自原 wait、reader、六個 FD、callback、程式身分及相同 launch／wait thread 均符合限定檢查，原 probe 自己的 wait 為 0。這些不啟動 App／XPC／core，不能替代普通 GUI 或正常 Quit，已接受後不重跑。

相對已接受 DATA／P2 C4，來源為 15 檔修改、6 個私有新檔、零刪除；T0 已比對兩次 compiled manifests，並直接核對這 21 檔最終 bytes 與 15 個 before 副本。其餘 398 個編譯來源的 manifest 身分不變；沒有重掃全部來源。公開 API、DB schema、Contract／StateStore、Server／XPC interface、B 受阻範圍與根 Sources 不在本包改動範圍。來源穩定及編譯通過均不提升 GUI 驗收狀態。

原 `07ddb419` cron／close 仍為 FAIL／收尾 UNKNOWN。原 App 78456、XPC Agent 78467、loopback core 78480 已有 kernel start／execution version／boot／UID／精確路徑／code 身分；任何終止前須重新核對，身分變更即停止該操作。T0 於 14:52 +08 已詢問是否批准終止這三個測試程序、必要時強制終止，尚無回覆；先前 App 66579 的普通關閉批准不擴張到這次動作。原 PTY session 26371／runner 78453 與 App Popen 必須保留，catalog 78461 及已消失 worker 78483 不列直接訊號目標，全部資料與失敗證據保留。原 cron 入場／執行中兩份快照已與原件逐位元核對；原關閉紀錄只證明收尾未完成，不是正常退出證據。**GUI 使用權仍由原 App 佔用，未釋出。**

收到明確授權後只續派同一 A，依既定方案收束精確程序、取得原 App wait 與資源釋出結果，再以新隔離資料驗 candidate 4 的普通事件紀錄／正常 Quit，第一階段通過後才開第二 App 驗純查詢補讀與 pending refresh 時 Quit。原 FAIL／UNKNOWN 不因強制終止或新候選通過而回填為 PASS。沒有新的必要資料前不再增加觀察、改計劃或重測四項 worker／舊 C4 流程。

使用者「僅由目前 T1-A 繼續」保持；C 不派發，master256／boundary hold 與 B SYSTEM STOP 保持。完整逐能力 GUI、P3、P4 原核心 owner 跨 App 恢復、P5 其餘項、P6 使用者免費 Apple Development 簽署及 P7 另授安裝／TUN／遊戲／恢復仍未完成，沒有新的完整交付版。本節是交接補記；最近實際每小時回顧仍為 14:41 +08，下一筆為 15:41 +08，不因本次保存重置。


### FULL-V3 revision 85：三程序收束已獲批准；目前 A 服務中斷（2026-10-11 15:26 +08）

使用者已直接回答「批准終止這三個測試程序（建議）」，授權重新核對原身分後終止 App 78456／Agent 78467／core 78480，必要時強制；保留 runner 78453、全部資料與失敗證據。T0 已成功向目前同一 A 傳達並續派收束及既定候選 4 GUI 驗證，不再把三程序授權列為欠缺。

A 續行回合 `01a129d7-8b17-7ed2-99f4-20958483ad22` 於 15:25:26 +08 被工具確認 failed／systemError，錯誤為 `stream disconnected before completion`，request ID `3f96f7a0-459e-44a1-89b2-16742405e77e`。最後已完成動作是唯讀查核及建立空的 `authorized-cleanup-1/` 輸出目錄；未見終止動作或回條。T0 於 15:26 唯讀確認五個原程序仍存在於相同路徑／父子關係、收束目錄仍空、原 App wait 回條不存在，原 failure SHA 保持。這只確認觀察到的存在與檔案狀態，不能代替終止前的完整 kernel 身分重驗。

既有回顧指示明列「不重試 A 的連線故障」，因此 T0 未自動重試、未換 Worker 或接管；已提出是否批准同一目前 A 重試一次。三程序終止授權保持有效，新的問題只針對連線失敗後的重試。收到回覆後仍沿原 runner／session 26371、精確三個目標及同一交接續行，舊 FAIL／UNKNOWN 保留。這次沒有新增產品通過項，候選 4 普通 GUI／跨 App、B SYSTEM STOP、C review hold 及完整 P0–P7 未完成邊界不變。


### FULL-V3 revision 86：獲准的一次 A 重試再次服務失敗（2026-10-11 15:42 +08）

使用者明確批准「同一 T1-A 重試一次」，T0 已成功向同一對話續派原工作，沿用有效的三程序終止授權。重試回合 `01a129e9-03a8-7180-a7aa-f7269d95c200` 於 15:42:12 +08 被工具確認 failed／systemError，歷時 33.365 秒；錯誤同為 `stream disconnected before completion`，request ID `b0c68643-b0ec-4734-8d12-eaa543778cb9`。本回合沒有 assistant 結果或 tool marker，沒有新的程序收束、建置或 GUI 證據；不把送達派工當執行完成。

一次重試額度已用盡，T0 不再自動重送。因使用者先前限定「僅由目前 T1-A 繼續」，已詢問是否批准建立同模型／設定的替代 T1-A，直接接續既有 HANDOFF 與有效終止授權；尚未建立。新對話若獲准仍須重新核對精確程序身分、保留原 runner／資料／失敗，取得原 App wait 後才可驗候選 4，不能重做已通過工作或擴張到 B STOP／C hold。原完整目標及必要未完成項保持，沒有新增產品 PASS。


### FULL-V3 revision 87：替代 A 收束原測試及每小時回顧（2026-10-11 16:09 +08）

本次自 08:09 UTC 開始回顧。T0 重讀主方案 7.1c、最新狀態，沿用 10 月 10 日 revision 61 的成本修正，核對新 A 的原收束程式、回條及候選 4 失敗。使用者已批准新建替代 T1-A；新對話 `01a129fe-b1fd-7be3-a585-3474ceb857c9`／local，標題「開發-汐流替代 T1-A 原程序收束與事件驗證」，沿用指定 Sol／max、child 0，現為唯一 stage／GUI writer。前一 A 保持服務失敗，不再喚醒。建立對話不是產品完成。

原 [07ddb419 收束結果](../../.build/full-v3-automation-1/audit/A-logbook-events-original-cleanup-1/authorized-cleanup-1/resource-release.json)已核對：16:07 在完整原 kernel／程式身分重驗後，只對 core 78480／App 78456 送 SIGTERM；Agent 78467 在 TERM 後仍存活，三秒後再次核身並送 SIGKILL。原 runner 沒有收到訊號，其自己保存的 App Popen wait 返回 -15；T0 直接讀回原 wait 與 runner-report 並比對收束回條中的 hash，原 failure bytes 不變。catalog 未收到訊號、後續程序觀察不再存在；EOF 是依未送訊號及 App 退出的推論，原 catalog wait 與 Agent 各 Task／reader／FD／callback 仍 UNKNOWN。OS 資源釋出可解除 GUI 佔用，不能改稱正常 Quit 或把舊輪回填 PASS。

新 [candidate 4 run 76a15c29](../../.build/full-v3-automation-1/runs/p5-logbook-events-20261011T080812Z-76a15c29/runner-report.json)為 FAIL：App 89992 的腳本 enable 收到 `scriptInitializing`，source trace／persistence failure 均為 none。T0 核對其[原失敗](../../.build/full-v3-automation-1/runs/p5-logbook-events-20261011T080812Z-76a15c29/evidence/logbook-events-failure.json)及既有私有腳本初始化 guard；單憑狀態還不能判定全部交錯時序。原 App wait=0、29.36 秒，runner 記錄本輪正常退出與 15 項 joins，第二 App 沒有啟動；沒有新畫面或完整事件流程 PASS。A 正針對此原初始化競態定位修復，不以重試整輪或延長期限掩蓋它。

本小時判斷與執行方向：

- **可用成果／目標偏離：** 沒有新增完整產品通過項；原卡住測試已實際收束，新候選取得明確腳本啟用失敗，改變下一步修復依據。方向仍為 P2／P5 事件追溯及普通 GUI，不退回已被取代的首版順序。
- **未要求功能與過度開發：** 未新增方案外產品功能。收束程式只在既有核身工具上補精確三程序動作，沒有通用清理／授權系統；來源、候選、失敗及原 runner 保留。接下來只修本包直接相依的初始化問題，不另開支線。
- **過度設計：** 不改公開 API／DB schema，不碰 B 的核心 owner／平台 issuer／producer；必要修正須保留原單一 owner、同一資料根與正常收尾。T0 不接管產品 writer，不以新對話重建已接受架構。
- **過度測試：** 已接受四項 worker、chooser／版本／DATA／P2／D07 不重跑；T0 本次只讀收束來源及必要回條、實际新失敗，不重掃 419 個來源或逐圖覆核歷史。來源若有變才建立匹配候選；只補新競態與原事件／跨 App 流程所需驗證。
- **下一個可觀察交付：** A 交付競態最小修正、匹配建置及第一 App 事件紀錄／正常退出；第一階段通過後才驗第二 App 純 query 補讀、原歷史不變與 pending refresh 時原 Task 真正 await。目前未宣告修復成功。

B SYSTEM STOP、C master256／boundary hold、完整逐能力 GUI、P3、P4 原核心跨 App 恢復、P5 其餘項、P6 使用者簽署及 P7 另授安裝／TUN／遊戲／恢復保持原必要界線。本次未操作私鑰、正式資料或系統網路。下一次實際回顧預定 17:09 +08，預定不算已執行。


### FULL-V3 revision 88：候選 6 局部結果與背景測試限制（2026-10-11 16:30 +08）

使用者明確要求後續 App 測試盡可能在背景進行，避免遊戲被切出。T0 已同步唯一 GUI writer T1-A，並將規則寫入根 `AGENTS.md`：停止新增 activate、置前、彈出選單及會干擾桌面的快捷鍵；檢查 App 內部操作，不能只加背景啟動參數。需要前景的 GUI 驗收延後到使用者方便的時段，保持未驗證，正式產品正常啟動行為不變。B SYSTEM STOP、C hold 保持；此要求不是停止其他產品修復。

候選 5 的原 [App wait](../../.build/full-v3-automation-1/runs/p5-logbook-events-20261011T081131Z-85a24efe/evidence/original-App-Popen-wait.json) 已自行返回 0，T0 核對原 termination 的 15 項收尾與 catalog 原 wait，沒有新訊號；Panel FAIL 保留，無須使用者再尋找保存面板。啟用修正與 Panel 回讀最小修正已形成候選 6，T0 核對兩檔差異、四產品建置原 wait 0 及匹配實際 App／package；未重跑四項已接受 worker。

[候選 6 原 runner](../../.build/full-v3-automation-1/runs/p5-logbook-events-20261011T082704Z-23064b6d/runner-report.json) 在新要求到達前已啟動，現已結束。第一 App 92451 的原 wait=0，runner 第一階段 flowCompleted／normalQuitAndOriginalJoins=true；T0 核對 Panel callback 已保留 `Logbook Panel`、無 loading／loadIssue／owned callback，以及原 termination 的 15 項收尾，完整 envelope 最大 13,623 bytes。三張既有 GUI 影像保留，T0 尚未在本 revision 逐張檢視，不提升為完整 v3 通過。第二 App 92590 原 wait=0，但在 `new App initially loads only existing App archive` 斷言失敗，尚未進入純 query 補尾端；runner 的 normalQuitAndOriginalJoins=false，不能因普通退出成功就改填該 gate。整包 FAIL、舊歷史不變的既有證據及原失敗均保留。

A 後續只做不干擾桌面的歷史初載定位、最小修復及必要背景驗證；新背景路徑必須先核查不會置前或彈窗，不能保證時保留 GUI 待驗。未授權重跑前景 Panel 或舊矩陣，不新建測試框架。完整 P1–P5、P6 使用者簽署及 P7 另授安裝／TUN／遊戲／恢復的原必要項不變；每小時回顧仍以上次 16:09、下一次 17:09 為準。


### FULL-V3 revision 89：Logbook 限定接受與背景副本支線收束（2026-10-11 17:02 +08）

T0 已直接檢視候選 6 原 fresh 的三張 WindowServer 圖：脚本原結果、syntheticFixture／實體網路未驗證標示、未保存尾端及保存副本不可用提示均可見，與原 App／Panel callback／15 項收尾及 wait 0 相符，接受此限定第一 App 成果。原第二 App FAIL 不改寫。T0 另以原 runner 在重開前保存的 73 個 archive pins 核對實際 bytes：原 59 筆完整值不變，額外來源 sequence 60 是第一 App 已保存的 activate/requested。改用原 App 正常退出後的完整快照是取樣時點修正，未放寬歷史內容／session／time 條件；修正後的第二階段還沒通過。

使用者要求的背景限制已落到私有測試入口與 runner 預設：不顯示視窗、不啟用 App、不安裝選單、不派送 GUI 操作，預設舊命令回 `FOREGROUND_GUI_DEFERRED`。候選 8／9／10 的背景原 App waits 均為 0；最後 [046a0d0d 原回條](../../.build/full-v3-automation-1/runs/p5-logbook-events-20261011T085248Z-046a0d0d/evidence/background-scope-report.json) 記錄 windowVisible=false、appActive=false、prohibited=true、controls=0，T0 核對 App95451 原 wait、catalog95459 原 wait 及 15 個基礎收尾；這些不抵充未執行的原 readback Task／重入／pending Quit。沒有新增前景測試、訊號或刪檔，原 run bytes 保持。

背景副本失敗原因已直接核對 [原始例外與身分證據](../../.build/full-v3-automation-1/audit/A-logbook-events-background-store-error-detail-1/final-root-cause-and-resource-release.json) 及 Store 條件：原 current-ready 的 device 16777229／inode 9492861 與原 current.json 相符；副本 bytes 相同但 inode 為 9537811，故觸發 `integrityFailure("current identity/marker changed")`。既有保護按約定拒絕一般副本，不推定為正常同根重開失效。載入後正常保存的準備分支沒有機會執行，不能解決這個前置身分問題；不手改 proof／marker、不放寬守衛、不新增通用複製或遷移框架，此背景副本支線到此停止。

最終準備成果為 [candidate-A-logbook-events-10](../../.build/full-v3-automation-1/bundles/candidate-A-logbook-events-10/Xiliu.app)，普通 GUI 未驗證。T0 讀回最後兩個最小診斷差異，核對 build 12 四產品各自原 wait 0、四個 exact after overlays 對編譯 pins、實際 App／package 身分；核心／worker／Store／Runtime owner 原契約未改，沒有重跑舊矩陣。具體來源、舊失敗、基礎收尾及未驗證項沿用 [同一 HANDOFF](../evidence/full-v3-automation-1/A-logbook-events-1/HANDOFF.md)。完整目標未完成；下一必要結果仍是合法資料準備後的跨 App 純 query、原歷史保留、pending refresh 原 Task 真 await，以及使用者方便時段的第二 App GUI。B SYSTEM STOP、C hold、其餘 P1–P5／P6／P7 缺口保持。本節不是每小時回顧，最近實際回顧仍為 16:09、下一筆 17:09。


### FULL-V3 revision 90：每小時回顧與同根背景重開的最小修正（2026-10-11 17:09 +08）

T0 自 09:09 UTC 開始重讀主方案 7.1c、revision 61 及當前交接，並核對唯一 T1-A 的唯讀可行性結果。**本小時有候選 6 第一 App 的實際事件／Panel／Logbook 成果；跨 App 補讀尚未通過。三次背景副本只證明桌面界線與 Store 拒絕原因，後續準備成本已偏重，不能算新增產品能力。** 完整 P1–P5 → P6 使用者簽署候選 → P7 另授安裝／TUN／遊戲與 R01–R13 保持；沒有新增方案外功能，亦不以背景結果取代第二 App GUI。

既有 portable 還原經 `NativeWorkspaceStore.reconstructPortable` 正常建立新 Store，但會產生新文件／版本／operation／commit 身分；`NativeDataBackupPayload` 與 portable workspace 不含 App Logbook／archive／automation trace journal。已接受 DATA 的新副本證據不能支持本次同一事件／binding 的回讀，因此停止這條準備路徑，不新增複製／遷移框架。

同根重開本身是既有產品流程。T0 直接核對 `NativeDurableLogbook` 初始化後呼叫 `openNewSegment`，正常 writer 新增紀錄段，舊段不必改寫；實際執行前後仍須核對，來源閱讀不是新 PASS。當前真正障礙是私有測試 scope 把 `--native-evidence-root` 固定在舊 evidence，且 baseline 固定讀舊 fresh 目錄。T0 已派同一 A 最小修正這兩個取證綁定及既有 runner，先交付差異與匹配候選供針對性覆核，尚未放行 App。

這次調整 T0 先前一概唯讀的取證策略，只容許 C6 自建 `data/` 經正常產品入口新增 Logbook segment／原 tail archive；所有原有檔案 bytes、原 FAIL／wait／報告／owner／fixture／fresh／evidence 保持，新增證據另存。若會覆寫既有原檔，須在啟動前指出並停止相依操作；不改 Store marker、公開契約、DB schema、Runtime owner 或來源身分。原副本分支不再用，亦不以正常 Save 修補身分。

下一個可觀察結果仍是原 archive 初載、純 query 補原 tail、去重及 pending Quit 的原 Task await。修正只處理直接阻礙，不重跑已接受 worker／DATA／P2／版本或逐圖覆核歷史；前景 GUI 延後，B SYSTEM STOP、C review hold 及其餘完整驗收缺口保持。此次未啟動 App、改使用者正式資料或操作系統網路。下一次實際回顧預定 18:09 +08。


### FULL-V3 revision 91：背景原資料回讀的限定接受與每小時回顧（2026-10-11 18:09 +08）

T0 自 10:09 UTC 重讀主方案 7.1c 的 P0–P7、revision 61 的成本與取證規則，核對候選 11 的實際結果。**本小時完成同一原測試資料根的背景跨 App 回讀與 pending Task 收尾；沒有新增方案外產品功能。完整 P1–P5 → P6 使用者簽署候選 → P7 另授安裝／TUN／遊戲及 R01–R13 不變。** 第一 App 已接受的普通 GUI 不重跑，第二 App GUI 仍延後，背景結果不抵充畫面或人類操作。

最終準備候選為 `candidate-A-logbook-events-11`；package SHA `dbd4a47c4608ae185d2abf633c4afa264d222eb6b14a79dc528a5f6d6b60177e`，App SHA `4bd165f724b169b2f259cf33fbfe77bb0c89564e19f4b69a50471ecf8b26368f`。build 13 四項原 wait 0、419 source pins 與兩個 App 私有差異已核對；其餘 raw 產品及受保護 Store／Runtime／公開契約維持。僅調整既有測試 scope 與 runner 的新證據位置，沒有新建複製框架或降低 Store 身分檢查。

[本次原 run](../../.build/full-v3-automation-1/runs/p5-logbook-events-same-root-20261011T094516Z-7961a6bb/runner-report.json) 使用候選 6 的原自建資料根。App 933 的原 Popen wait 0，約 14.64 秒正常退出；15 項原收尾通過，catalog 972 的原 Process wait 返回。初載完整 60 筆後，以 authenticated 純 query 補原 tail 至 71 筆，兩頁最大完整 envelope 12,182 bytes；原 tail 完成紀錄只有一筆，未重送腳本或啟動核心。pending Task `F02BBD79-9AE1-4C39-9A66-6DFA64F0B612` 與 termination 的原 joined ID 相同，原 caller `37651DF3-D3D8-483E-A7D0-66A33C6D213E` await 已返回。開始與結束均無視窗、App 未 active、activation policy prohibited，沒有 click／menu／快捷鍵／截圖／额外訊號。

revision 90 的全舊檔 bytes 不變要求，在啟動前經來源閱讀修正一個限於自建測試資料的例外：既有 `NativeScriptOwner` 正常載入會重編碼 `native-script-runs.json`。原 bytes 已獨立保存；本次 9 筆完整解碼值逐 ID 相同，450 個其他原檔 bytes 保持，原 71 筆來源完整值與 11 個新增 source archive 亦核對一致。不宣稱整個原 run 所有 bytes 未變。新增兩個正常紀錄段及 12 個 archive；沒有改 Store marker、資料保存／遷移／chmod、正式資料或網路設定。

**整包與原 runner 仍未通過。** 原 classifier 需要未保存的 `runtime-at-termination.json`，故新增檔案分類為 FAIL。T0 另讀既有 Logbook seq225／226 與 shutdown artifact，核對 artifact bytes SHA、evidence ID、operation、session 與時間相符；[補充既有證據核對](../../.build/full-v3-automation-1/audit/A-logbook-events-same-root-preparation-1/candidate-11-existing-evidence-corroboration.json) 可支持這是同次正常退出的投影，但不能獨立重算缺失的完整原始 receipt SHA。原 FAIL、`coreStopped` 的 UNKNOWN 與 `unprovenSuccessDowngraded` 保留，不推定真核心停止驗收。限定接受只涵蓋實際背景回讀／原 Task 收尾及上述資料保留。

回顧決策：複製／portable 準備已停止；本次準備耗時遠超約 14.64 秒的實際流程，屬取證策略過重，已移除非必要的全部 inode 不變要求，保留真正 Store 守衛与舊資料核對。現在收束既有文件，不重開 App 追已不存在的回條、不增加框架、候選或相鄰測試。B SYSTEM STOP、C review hold 與完整 v3 未達項保持；下一個工作須先對照既有證據找出未完成且能在背景完成的產品需求，避免重複已接受驗證。下一次實際回顧預定 19:09 +08。


### FULL-V3 revision 92：正式 cron 缺口、調查收束與實際回顧（2026-10-11 21:56 +08）

T0 於 13:56 UTC 重讀主方案 P0–P7、revision 61 與最新結果，並要求同一 A 收束唯讀調查。上一筆可核對的實際回顧為 18:09；19:09／20:09／21:09 缺執行證據，沒有補寫成按時完成。本段期間沒有新增產品通過項；候選 11 的限定接受、原 FAIL、完整回條及普通 GUI 缺口保持。唯讀查核的經過時間已過長，不能算產品進展；不再拓查舊包或增建框架。

必要 P5 缺口已明確：C6 cron 由 query fixture tick 驅動；`NativeScriptOwner.driver` 對 A3 根選 `sourceOnlyFixture=true`，正式 timer 尚未建立就返回。既有 worker headless 強制 A3，automation headless 注入 clock／executor；同根背景 App 只做 C6 回讀。已核對資料不能支持「正式真時鐘 timer → 真 JSC → 停用及原 await」通過。真訂閱 timer 的既有通過證據屬不同入口，不重跑亦不抵充腳本 cron。

下一個最小準備沿現有 `NativeScriptWorkerChecks` 增加一個精確自建 scope 的無視窗 phase，使用既有 S5 MemoryVault 路徑而非 Keychain；正式 owner／timer／clock／200ms 頻率與 OS producer 不改。T0 已直接讀唯讀 NWPathMonitor／SCDynamicStore、預設不要求定位權限的 Wi-Fi reader、sleep notification 訂閱；使用它們不包含切網、要求睡眠、修改代理／DNS／路由／TUN或發通知。流程僅驗預設關閉、明確啟用後自然計時執行、停用後無新 run、正常 retire 與原 worker 收尾；腳本只返回固定自建值。既有 direct-owner 的 binding／control 注入必須明列，不冒充真 Core／XPC／GUI，也不縮減完整 P5 條件。

同一 A 目前只獲準最小 checker／必要入口準備、匹配建置與精確差異交接，T0 覆核前不得啟動 App 或 worker。若須改受保護來源、使用 Keychain 或超出小分支，即回報而不擴張。已接受四項 worker、C GUI 批次及 B SYSTEM STOP 不重啟；無新 Worker、安裝、私鑰或使用者資料操作。下一次實際回顧預定 22:56 +08。


### FULL-V3 revision 93：正式真時鐘 cron 的限定驗證通過（2026-10-11 22:28 +08）

本次沿既有無視窗 worker 入口，只新增 `NativeScriptWorkerChecks` 的 `real-cron` 私有分支與現有 runner 接線；正式 owner、clock、timer／200ms 頻率、OS source、Runtime、公開 API 及 Store 未改。build 14 的四個原 Popen wait 均 0；419 個編譯 pins 中只有此 checker 改變，其餘 418 個保持。新 [candidate-A-real-cron-1](../../.build/full-v3-automation-1/bundles/candidate-A-real-cron-1/Xiliu.app) 的 package SHA `12880ba69f9c694f4040c40cfb90658bb155e15e7825221ce69e5523a34e5ac1`、App SHA `46e1280903cf082a6fb2a813724ce45c6070daa0d6b3f7f3626a9a510adb59a6` 已與實際檔案核對。新隔離根沿既有 S5 MemoryVault scope，不使用 Keychain，不改 A3 fixture 判定。

T0 覆核來源、runner、匹配候選及 prepare-only 後，只放行並執行了一次 [原 run](../../.build/full-v3-automation-1/runs/v3-s5-native-scripts-1/runs/p5-real-cron-20261011T141729Z-5124a87a/execution-real-cron-6d512338/report.json)。實際跨過本機 22:24、22:25、22:26 三個正常分鐘邊界：上傳後未啟用不執行；明確啟用後由正式 timer 執行一次真 JSC；停用後下一個到期點沒有新 run，完整原回條保持。三段等待內 query 均為 0，沒有受控 tick、注入 clock 或假 executor。脚本只回傳固定自建值，未呼叫注入的控制 callback。

[原產品檢查回條](../../.build/full-v3-automation-1/runs/v3-s5-native-scripts-1/runs/p5-real-cron-20261011T141729Z-5124a87a/evidence/P5-worker-real-cron.json) SHA `c1806bd0546c0e1ab8a4bef7416640ed6be005bcdf5279eab6221d2503ac4cc3` 與 runner 相符；原 `native-script-runs.json` 恰一筆且完整值相同。run `EF378DE4-3057-44B4-A675-73AF6FB31C89` 為 `origin=timer`、`trigger=cron`、`mock=false`。worker 6801 原 wait 0、reader、六個 FD 的 close 與 callbacks 均完成，launch／wait thread 相同；正常 disable／retire await 已返回。App 6708 原 Popen wait 0，全流程約 146.39 秒，17 項直接檢查通過，沒有 timeout 或額外訊號。NSApplication 未建立，沒有 core／helper／XPC／HTTP／通知、系統網路變更或睡眠要求；只有既有唯讀網路與 sleep 觀察訂閱。

**T0 接受此限定真 timer／真 JSC／停用與正常收尾結果。** binding 驗證及 control callbacks 仍由 direct-owner 檢查注入；timer 沒有輸出獨立 Task ID，證據是已覆核且未改的原 disable／retire await 路徑實際返回。它不抵充普通 GUI 到真 Runtime／Core／XPC 的完整 P5、真切網／睡眠或其餘 R01–R13。原候選 11 runner FAIL／shutdown 原完整回條缺口、前景 GUI 延後、B SYSTEM STOP、C hold 均保持。本項必要檢查已充分，已要求 A 停止重測與新增案例，只收束單份精簡交接。此節為成果更新，不重置回顧時間；最近實際回顧仍為 21:56，下一筆預定 22:56 +08。


### FULL-V3 revision 94：模組到腳本的產品接線缺口（2026-10-11 22:43 +08）

T0 由完整 P5 要求回查當前 A staging，確認 `NativeModuleParser` 仍將 Script 標示為只保存來源、`NativeModuleAdapter` 對 Script 不產生執行接線，`NativeAppModules.install` 只發佈模組與覆寫層；`NativeAppScripts` 另讀 `nativeScripts`。這是已核對的整合缺口，不是新 runtime 失敗。現有 `NativeScriptRecord.moduleID/moduleScriptName` 及 `moduleScriptSource` 已提供可沿用的資料欄位；尚未证明整組發佈及啟停一致性。已接受的模組基本流程、單獨腳本、real-cron 不重測，也不抵充此缺口。

同一替代 T1-A 已成功收到 `FULL-V3-A-MODULE-SCRIPT-INTEGRATION-1`，先核對最小設計，再在不改受保護契約／schema 的範圍內補產品接線並編譯。範圍涵蓋 child 來源、展開後參數、cron/event/generic、明示啟用與更新前有效版本、模組停用／回退及共享 child 的一致性；不新建通用框架。執行前先交背景入口與副作用界線供 T0 覆核；前景 GUI、菜單、activate 與快捷鍵驗收仍延後。A 唯一 stage writer、child 0；B SYSTEM STOP、C hold 保持，不新派其他角色。

T0 於本日直接查閱 [Surge Module](https://manual.nssurge.com/profile/module.html) 與 [Information Panel](https://manual.nssurge.com/tools/panel.html)：前者支援清單有 Script，沒有明列 Panel；後者描述 profile Panel 及 Mac 子選單到期刷新。這不足以證明模組內 Panel 的 Surge 相容性，原實機缺口保留，不能直接改 parser 後宣告等價。必要 po0fw 樣本的兩份本地快照已與既有 provenance SHA 核對；本包不重新下載或呼叫真服務、不提交 whitelist／token，不操作 Keychain、私鑰、系統網路或正式資料。樣本整合及完整 P5 尚未通過。

本節為定向產品盤點與派工，並非新的一小時回顧；最近實際回顧仍為 21:56，下一笔預定 22:56 +08。完整 v3、P3／P4 原核心恢復、P6 簽署、P7 安裝／TUN／遊戲及恢復仍未完成。


### FULL-V3 revision 95：實際每小時回顧（2026-10-11 22:53 +08）

T0 在上一筆 21:56 回顧後 57 分鐘，直接重讀現行 P0–P7 順序、模組／腳本來源與兩個普通 view，並取得同一 T1-A 的即時狀態（turn `01a12b68-e26a-7933-b81e-d55f85497939`：inProgress）。本段可驗證的新成果為 revision 93 的限定真 timer／JSC 通過，及 revision 94 找到的模組到腳本產品缺口；目前整合尚在設計核對，沒有新 App 驗收或交付版。舊 runner FAIL、GUI 與完整 P5 缺口保持。

- **目標與必要性：** module Script 尚未接線屬主方案 5.1–5.5／P5 必要需求。兩個既有 publisher 分開更新 metadata，需最小的專用內部整組發佈方法；不更改原方法契約、Codable／wire 或 DB schema。linked script 的來源修改須由模組版本流程管理，不能在一般腳本頁無差別獨立修改而脫離 parent/group。
- **過度開發／設計／測試：** real-cron、已接受的單獨腳本及模組基本流程停止重測。T1-A 派工後約 12 分鐘仍在唯讀設計，這不是產品完成進展；已要求收斂並交具體 helper、資料一致性及啟停設計，不再擴查舊包或新建測試框架。只有本次變更影響的整合與失敗保存行為需新增驗證。
- **資源與限制：** A 唯一產品 writer、child 0，T0 只做管理／覆核／根文件；沒有另派 worker。背景測試限制、B SYSTEM STOP、C hold 保持。po0fw 未填 token 的 catch 仍會提交通知，不能当成無副作用入口；本輪採用自建無副作用腳本驗接線，原件及 module Panel 的相容性保持未驗證。

下一步為覆核 A 的最小設計、完成產品改動與相關編譯，再核對精確背景驗證入口。完整逐能力 GUI、P3、P4 原核心 owner 跨 App 恢復、其餘 P5、P6 使用者簽署與 P7 另授安裝／TUN／遊戲／恢復仍未完成。下一次實際回顧預定 23:53 +08；先前 19:09／20:09／21:09 缺執行證據仍不補記為完成。


### FULL-V3 revision 96：模組整合設計已覆核，T1-A 連續服務中斷（2026-10-11 23:02 +08）

T0 已接受六檔最小設計：在 `XiliuNativeUI/Controller.swift` 新增專用 `installModuleScriptWorkspace(modules:scripts:layers:materials:origins:)`，局部副本合併並驗證全部資料後同步發佈，原兩個 publisher 保持既有簽名與語意。`NativeAppModules` 依固定 module/script 身分及 parent/group/child/展開參數建立版本；採用新 current 保留舊 activation。明確停用／群組回退先等待原 owner 收尾，保留部分停止或 UNKNOWN 結果，不補償重啟。普通介面與方法層維持 linked 來源由模組管理，顯示新版未啟用與舊版仍執行的區別，並提供導航及明確停止入口。新 current 啟用不能繞過整模組 blocker、排序／native 差異與實際配置 freshness。公開／既有 package 契約、Codable、wire、DB、B/C 停止區域保持。

同一替代 A（`01a129fe-b1fd-7be3-a585-3474ceb857c9`）原回合 `01a12b68-e26a-7933-b81e-d55f85497939` 於 22:58:56 被工具確認 failed/systemError，request ID `26979eed-56fa-47ab-bbae-5762a6d7c427`。T0 沿同一對話接續一次後，回合 `01a12b7a-0804-74f3-9d02-730a895e2630` 又於 23:00:51 failed/systemError，request ID `ff111923-67e9-4ab0-ba28-1c7b7a001c52`；兩次均為 `stream disconnected before completion`。這是服務失敗，非產品測試失敗；目前 A 已 terminal，沒有仍在執行的建置或 App 可等待。

T0 已直接核對六檔 before 與現況：僅 `NativeAppScripts.swift`、`NativeScriptsView.swift` 新增 linked record 的獨立編輯守門、所屬模組／舊啟用版本提示與回模組導航；其他四檔未改。第二回合只有唯讀來源與差異核對。整組 helper、來源映射及啟停接線尚未實作，兩檔變更尚未編譯／執行／GUI 驗收，不宣稱功能通過。原 [六檔備份](../../.build/full-v3-automation-1/audit/A-module-script-integration-1/before.json) SHA `54e40a4b2aceb09f3fc52b2928c97cc0fbf81700ad0f8dab5c7827809f5ace9a` 已逐檔核對；兩檔現況、精確差異與 pins 另保存在 [revision-96 checkpoint](../../.backups/full-function-replan-20261009T011018Z/revision-96/partial-source-pins.json)。本包沒有新候選、build 或 run，不重跑 prior PASS。

下一步需要恢復可運作的同一 A，或由使用者明確批准新的替代對話，再直接從上述來源及設計續作；T0 不接管產品寫入、不自建未授權聊天。背景測試限制、原始 module Panel／po0fw 未驗證、B SYSTEM STOP、C hold 與完整 v3 必要項保持。最近實際每小時回顧仍為 22:53，下一筆 23:53 +08；本段是中斷交接，不算新回顧。


**23:12 服務接續補記：** 退避數分鐘後，同一 A 的第三回合 `01a12b83-2771-73b1-aa5a-4e7108c7b69e` 又於 23:12:22 +08 failed/systemError（request ID `2eaf302a-e456-4a49-b5a8-452082501d64`），沒有新 build／run。末次工具雖記錄 Controller fileChange，T0 直接核對檔案 bytes 後確認 `installModuleScriptWorkspace` 未落盤，Controller 仍與 before 完全相同；六檔現況仍為同兩檔修改，revision-96 的現況 pins 全部相符。已更正一度依工具標記所述的新增方法進度，沒有把該標記當成果。停止連續重試此失敗路徑，新的替代 T1-A 與持續派工授權仍待使用者回覆；不因此降低完整 v3 要求。本段不重置 22:53 的實際回顧時間。


### FULL-V3 revision 97：已批准新替代 A，接續原模組整合（2026-10-11 23:30 +08）

使用者明確回覆「批准替代 T1-A 並持續派工（建議）」，授權建立新對話及 T0 在既定範圍持續傳訊、派工與驗收。已建立「開發-汐流替代 T1-A 模組與腳本整合」：`01a12b95-f760-7e92-aa80-6d35d4ad71db`／local，工具接受 `gpt-6.1-sol`／`max`；新 turn `01a12b95-f8c3-7a62-a51f-efe2ecf6b44d` 已確認 inProgress 並開始讀取來源。舊 A 仍 failed，不再喚醒；新 A 為唯一 staging writer、child 0，B SYSTEM STOP 與 C hold 保持。專案完整取號資料不足，未猜正式序號。

新 A 直接沿用 revision 96 的六檔 before、两檔既有修改及已核准設計，完成產品整合與相關編譯後交最小背景驗證入口；T0 核對入口前不啟 App／ScriptWorker／runtime。先前通過的單獨腳本、real-cron 與模組基本流程不重測，不另建驗證框架。背景限制、原 runner FAIL、普通 GUI 及完整 P5 缺口保留；建立對話及恢復派工不算產品完成。完整 P1–P5 → P6 使用者簽署 → P7 另授安裝／TUN／遊戲／R01–R13 順序不變。


### FULL-V3 revision 98：模組／腳本接線已編譯，接續必要背景驗證（2026-10-11）

T0 已直接覆核六檔產品差異與 [compiled checkpoint](../../.build/full-v3-automation-1/audit/A-module-script-integration-1/compiled-checkpoint.json)。整組發佈、固定 parent／group／child／參數版本、linked 來源守門、舊 activation 保留、移除／改名判讀及原 owner 停止／回退均已接線。停止判斷區分本來源與整個 owner 的 joined；其他獨立腳本不連帶停止。最終 [build2 回條](../../.build/full-v3-automation-1/audit/builds/A-module-script-integration-1-build2-6f680df3/XiliuApp-receipt.json) 為原 PID 15037／wait 0、sourceStable，六檔現況匹配該建置；binary SHA `e9f525e8e8928af9512a83830d5a32a08bd671ca91056dc4c9e8b7ccbfc479ca`。本段只接受來源與編譯結果，尚無 App／worker runtime 或 GUI 通過。

已覆核 [背景入口設計與自建 fixtures](../../.build/full-v3-automation-1/audit/A-module-script-integration-1/background-entry-1/background-entry-review.json)，批准同一 A 增補 Application.swift 早期專用 selector 與一份局部 driver、再編譯。現有 binary 尚無該 selector，不能帶提議 flag 啟動，以免落入普通視窗。沿用原 A3 的 runs/p5-*/data 精確自建根／owner marker，不放寬 guard；先交實際入口供 T0 核對，再驗原子拒絕、更新及舊來源、freshness、來源範圍停止、共享 child 回退與 UNKNOWN。不重跑已接受 timer 或基本流程，不新建框架。普通 GUI、真 partial-stop 尚缺的證據及完整 P5 保留未驗證，B SYSTEM STOP、C hold、完整 P0–P7 順序不變。


### FULL-V3 revision 99：實際每小時方向回顧（2026-10-12 00:13 +08）

T0 在上一筆 23:16 回顧後 57 分鐘，重讀主方案 7.1c、revision 61 與最新狀態，核對同一 A 的活動回合及實際來源。此小時新增成果為 revision 98 的六檔產品接線及兩次編譯；沒有新 runtime／普通 GUI 通過或完整交付版。A 的背景入口準備曾約 18 分鐘只有閱讀、沒有落盤，T0 已要求停止拓查並直接實作；目前專用 early selector 與單一 231 行 driver 已存在，首輪編譯在新檢查檔失敗，保留原 wait 1，由 A 修正。這是檢查入口編譯失敗，不是產品 runtime 測試失敗。

- **方向與必要性：** 模組／腳本整組發佈、舊版保留及來源範圍停止均屬既定 P5，沒有新增方案外產品功能，未縮減逐能力 GUI、平台與 R01–R13 要求。
- **過度設計／測試：** 準備閱讀成本偏高，不計成果；已停止擴查舊包，限制為一個局部 driver 與既有打包／執行流程。已接受的 timer、單獨腳本與模組基礎不重測，不新增驗證框架或授權工具；本包 runtime 啟動仍為零。
- **下一個可觀察交付：** 完成入口编譯及固定候選，T0 核對实际程式與 launch argv 後，驗原子拒絕、更新／移除／改名、真正已套用配置、來源範圍停用及共享 child 回退。普通 GUI 延後，無直接證據的 partial-stop 保持未驗證。A 唯一 writer、child 0；B SYSTEM STOP、C hold 與私鑰／資料／系統網路界線保持。


### FULL-V3 revision 100：即時回顧與服務失敗後的有界接續（2026-10-12 11:36 +08）

T0 重讀現行 P0–P7／最新狀態並核對 A/B/C。上筆實際回顧為 00:13；01:13–11:13 缺按時執行證據，沒有補寫成完成。必要功能與執行順序保持，無新增方案外功能；準備閱讀偏重的修正沿用 revision 99，不再拓查或重測 prior PASS。新 driver 已修正負例錯誤核對及有界 in-flight 條件，[build3](../../.build/full-v3-automation-1/audit/builds/A-module-script-headless-entry-2-build3-20d2bc8f/build-receipt.json) 的 App／Agent／Helper／ScriptWorker 原 wait 均 0、sourceStable；App PID 17607，入口兩檔現況匹配該建置。未打包 App SHA `c79945aec59dba77220fb3d15b5c970703ac73628dc26b554ad8d797fb154831`，不與 candidate-1 的舊簽章混用；runtime 仍零啟動。

A 原回合 `01a12ba8-f8bd-79e0-85d4-0467ea671b13` 已於 00:23:22 failed，原因為遠端 compact 連線錯誤，非產品測試失敗。依使用者對同一 A 的持續派工授權，11:36 已有界接續一次，新回合 `01a12e2e-84b2-7fb2-8f69-a748ddfa41d7` confirmed inProgress；直接沿 build3 封裝 candidate-2 及準備精確 argv，不重編已匹配來源。T0 已讀實際 early branch、driver 與單一原 caller runner；固定候選及資料根尚待核對，因此尚未放行 App／worker 執行。再失敗須保存現況，不循環重試。下一個交付仍是本包必要背景流程的直接結果，普通 GUI／live partial-stop 及完整 v3 缺口保持；B/C 即時狀態均 idle，原 STOP／hold 不變。


### FULL-V3 revision 101：模組／腳本背景整合首跑失敗，保留原始結果（2026-10-12）

T0 已直接覆核最終 early branch、完整 driver、準備／執行腳本及固定 candidate-2；40 份所引檔案的實際雜湊匹配，原資料與證據目錄為空，才放行同一 A 執行一次。App SHA `ebd2afd42f5b485ca3369648bb9126a0b112604d859507057b568a3df6b617b9`、package SHA `4e64be00faa30fdeb4de965509acb349d74bba4d27e4789de86442cdd7c9fc3a`；[固定入口及編譯對照](../../.build/full-v3-automation-1/audit/A-module-script-integration-1/headless-entry-2/compiled-entry-build3-candidate2.json) 保留。A 此時實際 turn 為 `01a12e35-0fed-7e03-8439-4221bd6668ff`，不是 revision 100 的早前接續回合。

**本輪結果為 FAIL。** 原 App PID 20712、caller 20711，約 15.7 秒後原 Popen wait 返回 1，沒有逾時、重送或替代 App；[原 wait](../../.build/full-v3-automation-1/runs/p5-module-script-20261012T034037Z-732d2445/evidence/original-App-wait.json) 的 report SHA `dd564e2dbed80144f0993260c9a45edc3aac426b7ee21eec685debf9b45394bc` 與實際 [完整 report](../../.build/full-v3-automation-1/runs/p5-module-script-20261012T034037Z-732d2445/evidence/module-script-integration-report.json) 相符。17 項通過包含原子拒絕、共享 child 映射、完整 Panel blocker、linked 編輯守門及 unavailable-owner 的 UNKNOWN 保存；這些不抵充後续 runtime。預期「尚未套用有效核心」的負例實際收到 `outcomeUnknown · 連線已失效；不得盲目重送套用`，嚴格錯誤判斷保留，未改成任意 error 即 PASS。

T0 由實際來源確認 `enable()` 先 upload 再 binding；本次在 upload 所需 hello 失敗，尚未進 freshness 判斷。report 的 `finalRuntime=null`、runtimes 空；本地 module/script/logbook 收尾為 true，`shutdown=true` 走無 client 分支，不能宣稱遠端 Agent／核心已回收。NSApplication 未建立；未到真核心套用或 JSC 正例，更新／移除／改名、來源範圍停止與共享回退仍未驗證。已續派同一 A 做有界唯讀 XPC／Agent 啟動及已接受背景入口差異診斷，沒有新啟動、來源修改或重建。普通 GUI、live partial-stop、完整 P5、B SYSTEM STOP、C hold 及其餘 P0–P7 缺口保持。本節是成果更新，不重置 11:36 的實際回顧時間。


### FULL-V3 revision 102：純握手診斷於 AppKit 註冊前置終止（2026-10-12 12:10 +08）

為定位 revision 101 的 XPC 前置失敗，只在既有檢查檔增加純 hello／shutdown 分支；專用 early selector 建立 NSApplication 後立即設 prohibited，無 coordinator／視窗／選單／activate。Client 僅加專用 flag 下的 stderr 診斷，沒有改 wire、trust 或重連行為；T0 要求移除額外檔案 writer，保留 weak callback，且只對確認空閒及身分一致的原 owner 收尾。build1 的缺少 import 失敗保留；最終 [build3](../../.build/full-v3-automation-1/audit/builds/A-module-script-xpc-hello-1-build3-c693e210/build-receipt.json) 四產品原 wait 0／sourceStable，三修改來源匹配。固定 candidate App SHA `0dc9f864ce47f88a8bad171e32ce4ba611b629c2e23c8b5efc8798f0e2f2271a`、package SHA `c377f4377108a2ef26964ace61f1ae9513231a69f653afa636687a80a5774809` 已核對，T0 讀實際入口、runner、空新資料根後才放行一次；未啟動核心／腳本測試。

**純握手仍為 FAIL。** [原 wait](../../.build/full-v3-automation-1/runs/p5-module-script-xpc-hello-20261012T040544Z-48ec37dd/evidence/original-App-wait.json)：App 26641／caller 26632，exit −6（SIGABRT），無逾時／替代／重試；stdout／stderr 均空，report／hello／shutdown 均未產生。[原 crash 副本](../../.build/full-v3-automation-1/audit/A-module-script-integration-1/xpc-hello-only-1/XiliuApp-26641-original.ips) SHA `362a6960620e0c202836546f1b30498fac50f54ceaf25aec7a9ae49f445ddd4a` 與使用者 DiagnosticReports 原件一致：12:10:13.3723 啟動，12:10:14.6047 crash，PID／parent 匹配；Application.swift:48 的 NSApplication.shared → NSApplication.init → _NSInitializeAppContext → _RegisterApplication → abort。尚未走到 prohibited 設定或 XPC client，不能宣稱背景診斷邊界／握手已通過，也不能僅憑 stack 把原因定為 sandbox。

[一次正式唯讀 log 查詢](../../.build/full-v3-automation-1/audit/A-module-script-integration-1/xpc-hello-only-1/App-26641-unified-log-read.json) 於 04:14:28 UTC 取最近 5 分鐘，限定 processID／訊息包含原 PID、候選或 service，exit 0／entries 0；具體註冊錯誤與 Agent 啟動仍 UNKNOWN。A 已保存 crash 及 log 後，turn `01a12e4f-e63f-74a1-82e0-95dd446bd383` 於 12:14:58 failed/systemError（stream disconnected，request ID `8bdac023-855f-453e-8b0e-06b740727935`）；此對話服務錯誤與兩次 App 失敗分開。後續若做執行環境對照，須使用同一固定候選、新非覆寫資料根及正式工具權限審批，不重跑舊根、不改 trust 或產品判準；尚未執行。完整模組 runtime／普通 GUI／P5、B SYSTEM STOP、C hold 及 P0–P7 未完成項保持。最近實際方向回顧仍為 11:36，下一筆 12:36 +08。


### FULL-V3 revision 103：純握手環境對照通過，回到模組產品驗證（2026-10-12）

T0 已接受同一固定 hello-only 候選經正式 `require_escalated` 工具流程執行的 [新隔離 run](../../.build/full-v3-automation-1/runs/p5-module-script-xpc-hello-20261012T041753Z-51f622da/evidence/original-App-wait.json)。App 29523／caller 29522 原 wait 0，無逾時／替代；Agent 29531、session `F5B313D3-D632-41B1-A5C1-9C5F6E4AB157` 的完整 hello／shutdown 同 PID／UID／requirements／manifest，shutdown.childrenJoined=true；五份原輸出雜湊及兩份完整回覆與 [report](../../.build/full-v3-automation-1/runs/p5-module-script-xpc-hello-20261012T041753Z-51f622da/evidence/xpc-hello-report.json) 一致，report SHA `31ea5e1b10dc4e58617933b3f4d58eaa4082644602526b94eb57fd83dfab1441`。只有 hello→shutdown，開始／結束均 prohibited、非 active、零視窗、無選單，資料根仍空，無核心／腳本／helper 命令。候選與 Swift 未變；兩支既有 Python 腳本只增固定 preparation 檔名參數，原預設與原失敗根保留。

此對照支持執行環境影響 AppKit／XPC 前置；缺直接日誌的具體限制仍未證實，原 SIGABRT／原整合 FAIL 不改寫。純握手取證已足夠，停止再建 probe 或重測。下一個必要结果是在同一原 candidate-2、同一無 NSApplication 入口及整合判準上，用新隔離根與正式工具權限流程完成模組／腳本整合；不重編／重包／改 trust，不提前假設該入口也已通過。

後續派工 turn `01a12e58-1ec6-7273-8601-c771612d4844` 於 12:22:01 failed/systemError（stream disconnected，request ID `50b3d01e-87ae-4b9e-bda5-e6e350017a26`），沒有執行工具；T0 直接核對原 integration 兩腳本 SHA 未變，新 preparation 尚不存在。服務失敗與 App 驗收分開。為修正 revision 61 已指出的過细分包成本，下一次同一 A 有界接續合併「固定參數接線→新隔離準備→一次正式審批執行→原 caller 結果」，T0 依已讀的完整入口／fixtures／runner 作本包範圍放行並事後核對原結果；取消的是 T0 自加的逐步交接，不改使用者、工具權限或受保護範圍。審批拒絕或 App 失敗即停止該次執行，不重試／替代。此項管理修正未宣告完整 P5 或 v3 通過，11:36／12:36 的實際／預定回顧時間保持。


### FULL-V3 revision 104：原整合已走通 XPC，檢查契約失敗及實際方向回顧（2026-10-12 12:31–12:36 +08）

同一 candidate-2 及無 NSApplication 入口，經正式工具權限流程執行 [新原 run](../../.build/full-v3-automation-1/runs/p5-module-script-20261012T042620Z-98bb00c5/evidence/original-App-wait.json)，App 31210／caller 31208 原 wait 1，無逾時／重送／替代。T0 核對兩 preparer/runner 固定參數差異、10 份新 fixture 複本及完整 [report](../../.build/full-v3-automation-1/runs/p5-module-script-20261012T042620Z-98bb00c5/evidence/module-script-integration-report.json)，report SHA `4686ecb12517e520ac599e27b0eb1f51831bc975e2a7e4269afd0ac18333934c`。19 項檢查通過，包括真正未套用 freshness 負例與 fresh core check；先前17项 setup檢查的再次執行不算新增覆蓋。Agent 31267、session `7EA0769C-D281-4CDF-B647-36A7E9DE59B4` 已 authenticated；核心 31276 的運行回覆 alive=true、reaped=false、input SHA 等於 descriptor.coreDigest，兩份運行回覆 executionBinding 均為 `kernelObservedCurrent`。無 inbound 的 fixture 仍為 ready=false，不能擴稱網路服務已就緒。

**整包仍 FAIL。** fixture 只有 Script，沒有 native patch；`NativeEditableOverlayState.enabled` 是檢查已啟用且非空 patches 的 computed property，因此 `original-jsonc`、nil composedProof 符合既有產品分支，driver 一律要求 composedProof 為直接錯配。T0 已覆核 `NativeAppOverlays.confirm`、`NativeAppScripts.verifyAppliedModuleConfiguration` 及完整原回條；不能只刪 proof 斷言使其變綠。原 shutdown 回覆 childrenJoined=true，同核心 exitStatus=0／reaped=true；停止後歷史 executionBinding=unknown 與運行期證據分列。本地 module/script/logbook/readback 已 join，stderr 空；後續真 JSC／更新移除改名／來源範圍停止／共享回退尚未到達。兩個舊整合 FAIL 與純握手 crash 保持原貌。

A 的有界唯讀診斷 turn `01a12e60-5d66-78d2-8bfa-28ae6bb9ff1e` 於12:31:46因 stream disconnected失敗，request `bfb50339-f49e-478c-8bb4-fd3e69968132`；原回條及來源讀取已返回，沒有來源改動或新 runtime。T0 退避後沿人類持續派工授權接續同一 A：只修既有 driver，永遠核對真核心／輸入／配置／owner 身分，再分別驗精確 original-jsonc 與 composedProof；用一個無 child 的自建 DOMAIN/REJECT module，在原第二次 apply 前覆蓋 stale拒絕與 native-patch 正例，避免改動原共享 child 群組或追加完整套件。必要 build／新候選／新根沿原流程，實際新入口核對後才執行；不改產品 gate、trust 或一般啟動，也不重建 hello probe。

本次實際每小時回顧從12:31開始，距11:36為55分鐘；T0重讀主方案7.1c與revision61，核對A/B/C後完成以下判斷：

- **方向與範圍：** 模組／腳本接線及完整freshness仍是P5既定缺口，無新增方案外功能或縮減P0–P7；本小時沒有完整產品驗收或新交付版。
- **過度設計／測試：** 握手診斷、三次probe建置、服務失敗與T0細碎交接的成本偏高。已停probe、移除額外writer、合併固定準備與執行交接；現只修一個具體檢查錯配，已接受成果不重跑，setup不當新覆蓋，不再新增框架。
- **下一個成果及邊界：** 完成兩種配置表示的必要背景整合、原ScriptWorker回條與來源範圍停止。普通GUI因避免干擾遊戲仍延後，live partial-stop未驗證；A唯一產品writer／child0，B SYSTEM STOP、C master256／boundary review hold保持，P6私鑰由使用者操作、P7安裝與TUN仍另授。B/C即時查核皆為原terminal/notLoaded，沒有重新派工；未宣稱其缺口已解決。


### FULL-V3 revision 105：模組／腳本 candidate-3 背景整合限定通過（2026-10-12）

已修正局部 driver 的配置表示判斷：無 native patches 必須保留精確原始 JSONC／nil proof；有 patches 必須匹配真正確認過的 composed proof／有效 bytes。两分支均核對同一 authenticated owner、document／snapshot／manifest、核心輸入長度與 kernelObservedCurrent。第二次原 apply 前加入一個無 child 的自建 DOMAIN/REJECT module，先驗未套用拒絕，再驗套用及明示啟用，原 A/B 共享 child 關係保持。未修改產品 freshness、wire、trust 或一般啟動；[driver 差異與固定編譯／候選對照](../../.build/full-v3-automation-1/audit/A-module-script-integration-1/native-patch-proof-1/compiled-entry.json) 保留。build1 引用錯誤屬性 documentID 的失敗保留；修正為 originalDocumentID 後，build2 四產品原 wait 均0／sourceStable。App SHA `6e5381c25d1187ae571574ed3f4d996c6611b23e28969cb7c104cb4dc6b64b86`、package SHA `9922da2d15f23e4152c5d0855eeeb51a26eb4a7c96f2c67ed205f3b547c595c5`；helper未打包、fixtureMode=false。T0直接核對實際入口、三份差異、新fixture及25份相關檔案／8個來源pins，新資料與證據根為空後才放行一次正式權限執行。

[原 App wait](../../.build/full-v3-automation-1/runs/p5-module-script-20261012T044726Z-79d7a15d/evidence/original-App-wait.json)：App37320／caller37319，exit0、原Popen wait返回，無逾時／替代／重送，stderr空；[完整 report](../../.build/full-v3-automation-1/runs/p5-module-script-20261012T044726Z-79d7a15d/evidence/module-script-integration-report.json) SHA `347099d359789b64e4e48aa5251275111896583b2c99c826aa38e7b653668006`，67項檢查全部通過。67包含必要setup與重複worker檢查，不等於67個新增產品能力。T0另由原JSON核對下列實際證據：

- Agent37522、session `BBAF1E21-75E0-413B-8933-544687055778` 一致；原文核心37534輸入126 bytes／SHA `f05466b242bc554b781b35d416fb401d63ac284c3aa63eebdfd411569b0f35cd`；含patch核心37553輸入228 bytes／SHA `da96a3a0f621541d547d4d60f07b12900c901ef81f9af1618b0e98bbbefbe8ca`。各自運行回覆為kernelObservedCurrent，proof／有效digest／原文件身分對應。無inbound案例仍為runningReadinessUnknown，未驗網路服務就緒。
- 六個原ScriptWorker PID37544／37545／37546／37547／37557／37558的完整回條均有ownWait、exitStatus0、readerReturned、callbacksJoined、HTTP／control完成、childReaped及六個實際FD關閉；run identity／來源hash互相匹配。四次舊定義、一個明示新定義及一個獨立in-flight腳本均為真JSC、mock=false。更新／移除／改名保留舊activation與原定義，新程式碼須重新套用及明示啟用。
- [scoped stop](../../.build/full-v3-automation-1/runs/p5-module-script-20261012T044726Z-79d7a15d/evidence/scoped-stop.json) 前後為同一獨立run及PID37558；停止回覆實際觀察global joined=false但保留獨立source，獨立原run仍正常完成。[共享回退](../../.build/full-v3-automation-1/runs/p5-module-script-20261012T044726Z-79d7a15d/evidence/group-rollback.json) 恢復兩個parent原group／children，保持停用；[原owner idle](../../.build/full-v3-automation-1/runs/p5-module-script-20261012T044726Z-79d7a15d/evidence/original-owner-idle.json) active／pending及activeSources空且joined=true。原shutdown childrenJoined=true、末核心exit0／reaped；停止後歷史executionBinding=unknown照錄，與運行期身分證據分開。

此結果接受本包單一App、真XPC／core／JSC的背景整合及守門流程；NSApplication始終未建立、原生來源bytes保持，沒有外部HTTP、真通知、私鑰或系統網路操作。普通GUI因避免干擾遊戲延後，實際live partial-stop仍未驗證；unavailable-owner負例不抵充它。所有舊FAIL、完整P5及其餘P0–P7缺口保持。已通過部分停止重測，不再增probe或驗證框架；本節為成果更新，最近實際方向回顧仍12:31–12:36，下一筆13:31 +08。


### FULL-V3 revision 106：實際方向回顧與腳本連線策略入口實作（2026-10-12 13:39 +08）

原定13:31的回顧未準時完成，本次按實際時間記錄；T0重讀7.1c／revision61並核對A/B/C。新增可用成果為revision105的模組／腳本背景整合，完整P0–P7沒有縮減；B/C仍原terminal/notLoaded，STOP／hold沒有重啟。本輪P5唯讀收斂从12:55:48至13:36:14約40分鐘，成本偏高；沒有把閱讀或整理計為產品進展，已停止擴查並轉入實作。最近幾次固定候選／probe及分段交接成本偏高的修正保持：已接受成果不重測、不新增框架、T0核對關鍵差異及原回條。

剩餘查核指出三個實作缺口：NativeScriptBrokerMaterial在App的建立呼叫只有私有checker，普通使用者缺policy→既有outbound入口；原生腳本頁缺既有網路條件／readiness metadata表單；NativeScriptAutomationDriver的初載／重載入口尚未找到native生產caller，legacy呼叫不抵充。條件去抖／UNKNOWN／latest epoch與Panel快取已有實作及限定證據，不重建後端。原生通知事件安全背景回條、普通Panel操作及physical切網等依各自層次保留；po0fw原件不下載／執行。[當前Surge Module文件](https://manual.nssurge.com/profile/module.html)的section清單未列Panel，[Panel文件](https://manual.nssurge.com/tools/panel.html)規定Mac開啟子選單時檢查到期；這不能替代模組Panel的實機相容證據，原阻擋保持。

已派同一A執行FULL-V3-A-SCRIPT-BROKER-SETUP-1，turn `01a12e9c-ce06-70c3-8da5-ea7e9d63d4ae` confirmed inProgress。只補腳本頁的具名策略、現有outbound及loopback入口設定，明示影響後沿既有runtimeExtension／私人sidecar預覽、確認、保存、check/apply；預設不注入，更新／停用只操作自身層，原生source bytes及其他inbounds/rules/outbounds／未知鍵保持。使用既有broker材料與閉集驗證，不改傳輸層、公開／wire／Codable契約或DBschema；credential不進普通UI、log或ScriptWorker，不操作私鑰。過期preview、歧義、重複tag／broker、無效port或失去outbound拒絕而不污染，明分草稿／實際套用狀態。

最小驗證以本次產品方法涵蓋無注入、內容保持、失敗不發布、保存重開及來源歸屬；待實際新入口覆核後，沿現有runner驗一條原XPC／core／JSC的loopback policy與關閉後listener狀態，不重跑整套HTTP。A仍唯一staging writer／child0，T0寫總文件；目前只准實作／編譯／入口準備，新runtime尚未放行。普通GUI依避免遊戲干擾延後；B/P3、C hold、P6使用者簽署及P7另授系統整合邊界保持。下一筆方向回顧預定14:39 +08。


### FULL-V3 revision 107：腳本連線策略已編譯，首次背景檢查失敗（2026-10-12 14:24 +08）

普通腳本頁已加入現有outbound／具名policy／loopback埠設定，沿現有私人overlay的預覽、選用、確認、保存及check/apply流程；關閉保留自身原材料，顯示草稿與正在執行的配置差別。可靠歸屬、非同步freshness及原生內容保持的guard已實作；T0審查時修正關閉仍依賴失效舊outbound、異常marker阻塞通用編輯、依賴層驗證順序三處問題。這些屬源碼及建置證據，普通GUI尚未驗證。[完整差異及編譯入口](../../.build/full-v3-automation-1/audit/A-script-broker-setup-1/compiled-entry.json)保存8個App來源變更，非App／公開wire／Codable／DB schema未改。build1/2失敗原件保留；最終build4四產品原wait均0／sourceStable，candidate-A-script-broker-setup-1 App SHA `ad24044b4b4395aad4d68bd07de8308556ccc715a4b80a2396a0aaa4a8587d88`，package SHA `b18dc0506681c8fecfb93c30be417851534fc58d304f06ee4eca20bde1d09097`，無私鑰操作／helper安裝。

T0直接覆核產品方法、early selector、driver與既有runner的局部分支，核對36份所引檔案pins及空隔離根後，[入口回條](../../.build/full-v3-automation-1/audit/A-script-broker-setup-1/T0-entry-review.json)才放行一次正式工具權限執行。**本次FAIL**：[原App wait](../../.build/full-v3-automation-1/runs/p5-script-broker-setup-20261012T061445Z-cc107c1e/evidence/original-App-wait.json) App49547／caller49545、約13.08秒、exit1，無逾時／重試／替代／強制訊號；原binary未變。[App report](../../.build/full-v3-automation-1/runs/p5-script-broker-setup-20261012T061445Z-cc107c1e/evidence/broker-setup-report.json) SHA `ea3c400910f2719004c5b308aa250e96dda5430dc2ea4efdab5603c7285767b3`，10項前段檢查通過，包括預設無注入、無效埠拒絕及原狀保持、來源註解／未知鍵／數字lexeme保留、保存重開及策略重建。隨後關閉負例收到「剩餘有效設定仍有阻擋；原層保留，請到覆寫頁檢查」。cases／runtimes均空，GET／CONNECT均0；沒有到真核心、ScriptWorker或policy HTTP驗證。

[runner report](../../.build/full-v3-automation-1/runs/p5-script-broker-setup-20261012T061445Z-cc107c1e/evidence/runner-report.json)保留原server／handler joins與App wait；App本地shutdown／logbook join為true，無runtime的shutdown不能擴稱遠端owner回收。NSApplication未建立，未開視窗／通知／外部HTTP，未改系統代理／DNS／路由／TUN或正式資料。T0由實際來源定位：driver的「owned lost outbound negative」local層省略impacts，Overlay.swift會對enabled且patches非空、impacts空的層加入`impactClassificationRequired`；已派同一A核對並只修必要自建材料，不放寬產品guard或斷言，先保留原FAIL再以新候選／新根驗證。完整broker包、普通GUI與P5仍未驗證；本節不是新的每小時回顧，14:39預定保持。

使用者14:07要求遇到無法解決的問題時使用`reverse-engineer-anything`參照Surge，已讀指定skill並將條件規則保存至根AGENTS.md，原背景與受保護界線保持。當前已核實Surge 6.9.1/build12290，僅以REA 6.4.0完成一次不啟動目標的靜態bundle清單：[原回條與摘要](../../.build/full-v3-automation-1/audit/T0-surge-static-reference-1/summary.json)，515 nodes／565 occurrences／553 edges；有module／script／Panel資源不代表parser或執行語意。當前session沒有REA MCP，Hopper缺少、Ghidra／IDA未配置；未安裝引擎、改設定或啟Surge。原module `[Panel]`語意仍UNKNOWN，當前Swift／fixture問題直接由專案來源處理，無須擴大逆向。AGENTS更新原件與差異在[既有備份](../../.backups/project-rule-rea-20261012T061400Z/readback.json)。


### FULL-V3 revision 108：連線策略背景流程限定通過與方向回顧（2026-10-12 14:36–14:37 +08）

修正只在自建「lost outbound」local層補上影響聲明；產品guard及全部斷言未放寬。[candidate-2差異／建置覆核](../../.build/full-v3-automation-1/audit/A-script-broker-setup-1/fixture-impact-fix-1/T0-candidate-2-review.json)確認四產品原wait0／sourceStable，來源只改checker一行。App SHA `841448163ae0ced5d09dae0ea0f1979287dd6771bfb6e9dc9575a330e85b1c16`，package SHA `8131d19594069cceaec9347cc1785ae5ecb0ec00b287ab0354531aba397a5d10`。A在14:28:10遇stream disconnected，封裝已完成、新run未開始；同一A有界接續後，T0依已核對差異合併放行新根準備及一次正式權限執行，未重建或改trust。

[原App wait](../../.build/full-v3-automation-1/runs/p5-script-broker-setup-20261012T063037Z-ab8a8ad7/evidence/original-App-wait.json)：App51135／caller51134，約20.17秒、exit0，無逾時／重試／替代／訊號，stderr空。[完整report](../../.build/full-v3-automation-1/runs/p5-script-broker-setup-20261012T063037Z-ab8a8ad7/evidence/broker-setup-report.json) SHA `6c073b7cb0e9e507256ecca3f5ea078bced2f0605634926bfb80618dab674c5c`，49項檢查通過，包含setup及必要重複檢查，不是49個新增能力。失去映射後可關閉且保留原材料、異常marker仍可通用編輯、錯型別／重複tag／外來broker／過期草稿拒絕、缺陣列明示建立及關閉恢復、保存重開及原bytes保持均有實際檢查。

T0由原JSON另核對：Agent51163同session、Core51166具kernelObservedCurrent及983-byte有效輸入；選關前後為同一127.0.0.1:61712 listener／socket identity。真JSC Worker51168完整回條為mock=false、HTTP200／externalOutcome=confirmed，ownWait／reader／callback／HTTP／control及六FD關閉通過；唯一CONNECT的tunnel upstream埠61885等於唯一GET peer埠，沒有mutation。套用關閉後Core51170為精確487-byte原始輸入／original-jsonc及kernelObservedCurrent，原checker確認broker listener不存在。最終同owner shutdown.childrenJoined=true、Core exit0/reaped，停止後歷史executionBinding仍為unknown。[T0覆核](../../.build/full-v3-automation-1/audit/A-script-broker-setup-1/fixture-impact-fix-1/T0-runtime-review.json)保留限制：syntax worker有真執行成功斷言，但未另存完整原syntax receipt；關閉後socket陣列未單獨輸出，證據是實際checker斷言及前後原Core binding。不聲稱獨立讀到未保存材料，不為補文件重跑。candidate-1三份FAIL原回條雜湊不變。

本次方向回顧於14:36開始、14:37完成，距13:39約57分鐘；T0重讀7.1c及revision61，核對A active、B/C原notLoaded/terminal，未重啟STOP／hold。新增成果屬既定P5產品接線及背景流程，無方案外功能；完整P0–P7、普通GUI、physical切網／sleep、live partial-stop、po0fw／module Panel、P3及P6/P7缺口保持。兩候選及fixture構造失敗增加成本，已維持一行修正、沿用runner、合併接續及執行交接；停止再驗broker／HTTP，沒有新增probe或框架。

同一A已開始FULL-V3-A-SCRIPT-AUTOMATION-FORMS-1（turn `01a12ed3-7b7c-7693-9457-28c58e289ee6`）：只接現有metadata的七種網路條件、三種readiness、cron時區／sleep選項及完整草稿保存，保留模組來源守門和舊activation。後端、wire／Codable／DBschema及排程語意不改。必要驗證集中產品表單方法／候選／保存重開／拒絕與原syntax worker，不重跑已接受後端套件；實際新入口核對後才執行。無前景、通知、外部HTTP、私鑰或系統操作，普通GUI延後。下一筆方向回顧預定15:37 +08。

### FULL-V3 revision 109：自動化表單背景流程與方向回顧（2026-10-12 15:30 +08）

**T0 限定接受產品表單流程，原 runner FAIL 保留。** `FULL-V3-A-SCRIPT-AUTOMATION-FORMS-1` 已接上既有七種網路條件、反向判斷、listener／DNS／HTTP 就緒設定，以及 cron 時區與睡眠後 skipMissed／catchUpOnce 選項。介面類型使用具名選單，載入的未知值仍保留；不相容事件須明示清除或修正。新欄位參與草稿、捨棄、預覽、新來源、採用及保存重開；未改的 nil／預設值、readiness.id、其他選項及舊 activation 保持。變更限七個 App 來源，沒有修改後端、wire／Codable、公开 API 或 DB schema。可查[固定差異與建置交接](../../.build/full-v3-automation-1/audit/A-script-automation-forms-1/compiled-entry.json)。

最終 [build4](../../.build/full-v3-automation-1/audit/builds/A-script-automation-forms-1-build4-ef7d76e5/build-receipt.json) 的 App／Agent／Helper／ScriptWorker 原等待均為 0、sourceStable；T0 核對 424 個匹配來源、最終封裝與空自建根後放行一次正式背景執行。候選 App SHA `0a995df55f3b0427c5bac228bf114fac7d0f4b49fea2951a02c83b5883d59ff4`；package SHA `a297e98b77c0921c0fa57d3dfce9501095b26050be9f117f8d53396d2a8d00b3`。先前兩次 A 對話服務失敗分別於14:36及14:48，屬 stream disconnected，非產品 FAIL；原狀態已保存在[服務中斷記錄](../../.backups/full-function-replan-20261009T011018Z/revision-108/forms-service-stop-1.json)。同一 A 第三次接續完成本包，未另開對話或更換模型。

一次執行使用 `runs/p5-script-automation-forms-20261012T072223Z-e919b4d1`。原 App58508／caller58507 的 wait0、54項檢查通過，包含setup及重複守衛檢查，不是54項新增能力；實際保存重開、錯值不發布、新origin只改來源位置仍保留完整載入表單，以及成功syntax後的UTF8過期採用拒絕均已走通。[原產品report](../../.build/full-v3-automation-1/runs/p5-script-automation-forms-20261012T072223Z-e919b4d1/evidence/automation-forms-report.json) SHA `0169a9597e0fc7b55834e62424a4de0b6a5b925d4e9b222284010f09756004bc`；[原wait](../../.build/full-v3-automation-1/runs/p5-script-automation-forms-20261012T072223Z-e919b4d1/evidence/original-App-wait.json) SHA `516f49bb1a23b58132f4c466ff5a9e157d7fb48c9bd9404d7e8b243f63eab086`，其中 runner success=false 保持原貌。

原因已由固定來源及原JSON定位：`NativeScriptWorkerOwnership.joined` 是計算屬性，不由 Codable 寫入 JSON；runner 誤把不存在的鍵當作 false。兩個完整原syntax回條（Worker58532／58533）皆為真JSC syntax、mock=true，具原ownWait／reader／callbacks／HTTP／control及六FD close返回；T0 依未改的Swift定義從現有字段重算joined均為true，並核對worker雜湊、cdhash、run／source／kernel identity。沒有補造欄位、覆寫原wait或重開App。Agent58530同session的最終shutdown.childrenJoined=true，Logbook正常join；[T0獨立覆核](../../.build/full-v3-automation-1/audit/A-script-automation-forms-1/T0-runtime-review.json)明列這個原runner失敗與產品限定接受。沒有實際Core套用、HTTP探測、事件派送、切網、cron／睡眠、NSApplication或通知；activation只是已聲明的fixture metadata，普通GUI與完整P5仍未驗證。

本次15:30方向回顧距14:37約53分鐘：T0重讀主方案7.1c／revision61並核對A進行中、B/C原notLoaded／terminal。表單屬必要P5產品缺口，沒有新增方案外功能；沿用既有checker／runner，只啟動一次App及兩個必要syntax children，沒有重驗broker、timer或其他充分覆蓋。四次增量建置及runner的序列化誤判增加成本；修正方向是固定最終來源後再建置、覆核實際序列化欄位，保留原FAIL而不為變綠補跑。T0仍只做管理、設計、針對性覆核與總文件，A唯一產品writer／child0。

下一包先限定設計原生初載／重載事件接線：現有核心apply會先退役腳本owner，而enable需已有有效Core，不能只插入event呼叫或把手動啟用冒充過去啟動。需先說明已明示啟用的精確版本、新binding、ready時點及一次性事件，並核對既有契約與B停止範圍後決定最小實作；目前沒有放行此包產品修改或runtime。完整P0–P7、普通GUI、physical切網／sleep、live partial-stop、po0fw／module Panel、P3、C hold及P6使用者簽署／P7另授安裝與TUN缺口保持。下一筆方向回顧預定16:30 +08。

### FULL-V3 revision 110：原生生命週期事件最小設計與實作分派（2026-10-12 15:52 +08）

T0 已閱讀[單一接線設計](../../.build/full-v3-automation-1/audit/A-native-lifecycle-event-design-1/design.md)及相關實際來源，接受「apply 前凍結原保存 activation → 原 owner 正常退役與收束 → 已提交且 ready 的新 Core → 全批 exact version 銜接新 binding → 以原 apply operationID 一次派送」方案。`record.activation.versionID + definitionDigest` 對應的原版本才是沿用對象；新 current 不自動啟用。現有 coordinator 先全域 consume(eventID)，因此全批註冊前不得啟動 producer／timer 或逐來源送同一事件。空集合也結束該次生命週期，之後手動啟用／query／refresh 不補發；失敗及 UNKNOWN 不重播。

已派同一 A `FULL-V3-A-NATIVE-LIFECYCLE-EVENTS-1`，目前只准五個已列 App scripts/runtime、ScriptOwner／Driver、NativeRuntimeOwner 相關區域及必要私有 helper 的實作、編譯及局部背景入口準備；最終實際入口再由 T0 覆核，尚未啟動本包 runtime。Core 成功而腳本銜接失敗須明列附屬結果，不可因腳本例外走回 Core rollback；App 的實際執行狀態需依原回讀呈現，不以保存的選擇代替。

邊界按實際區域確認：B 的[受阻交接](../evidence/full-v3-platform-4/blocked-handoff-1.md)停止 broker／issuer／producer／P3 等工作，未逐檔凍結整份 NativeRuntimeOwner。A 此次僅可接既有 scripts 分支、腳本 owner 建立／退役銜接及 apply 成功後的腳本附屬處理；NativeCoreWorker、platform admission、authority／broker／issuer／producer、helper／TUN／arbiter／trust／API binding 驗證及原 Core 成敗／恢復語意均禁止改動。若發現直接相依即停受影響部分，不能以事件接線重做 B 受阻工作。

必要的 prepareLifecycle 命令與局部 payload 已獲 T0 在現有實作授權內放行，屬 package 私有 wire 擴充；仍須明列新命令及相容影響。既有公開 API、NativeScriptContracts 欄位、NativeScriptState／DB／coordinator 持久 schema 保持。NativeWire 的64KiB上限及最多128個來源不可因整批定義過大而放寬或縮減；沿既有分頁／上傳慣例，以完整 count／digest／operation／session／root 綁定一次提交。NativeScriptActivation沒有原confirmation UUID，既有保存choice為授權，新的operationID只用於關聯，不冒充新的人工作用。

驗證只針對本次整批初載／重載、不漏來源、保留舊授權版本、空集合不補發、FAIL／UNKNOWN不派送及原wait／joins，沿用checker與runner，不重跑已接受broker、timer或其他套件。前包runner的未來判斷已修正括號並保存before／diff，原表單runner FAIL及原回條不變、未重跑App。A唯一產品writer／child0，T0維持管理、設計、定向覆核及根文件；B STOP、C hold、普通GUI延後及P6／P7界線保持。本節是新包分派，最近實際方向回顧仍為15:30，下一筆16:30 +08。


### FULL-V3 revision 111：生命週期接線進度與方向回顧（2026-10-12 16:31 +08）

本次實際回顧距15:30約61分鐘；T0重讀主方案7.1c與revision61，並即時核對A仍在同一實作回合、B/C仍原notLoaded／terminal，未重新派工或解除STOP／hold。前包表單限定接受與原runner FAIL保持；本小時尚無新完整產品驗收或交付版。

生命週期整批接線已落入原定App／ScriptOwner／Driver／NativeRuntimeOwner局部及一個package私有分頁helper；128來源的完整count／digest傳輸保持，既有coordinator的64個自動化來源容量不擅改，超額須整批明確拒絕，不截斷。第一次App增量編譯原PID64869／wait0／sourceStable；其後的回讀及競態修正仍須最終匹配建置，本包runtime尚未執行。不能把編譯或source review當事件派送通過。

T0定向審查已要求修正提交後取消覆寫、重複請求清除barrier、失敗誤退役舊owner、時鐘拒絕誤報成功，以及postCommitPending過早遺忘／原operation回讀；另補送出前授權集合freshness與未發送責任次序。這些對應本次新增行為，沒有改既有公開API、持久schema或Core rollback語意，也沒有接管B受阻區域。最後來源及局部checker仍由A唯一writer完成。

**成本與下一步：** 本包屬P5必要產品缺口，未見方案外功能；尚未新增App測試或重驗已接受backend。實作期間分段審查與往返增加成本，後續集中最終差異、匹配四產品建置及既有runner的一次背景流程，不新增框架，不把檢查數算產品能力。驗證涵蓋整批初載／重載、exact舊版本、空集合無補發、FAIL／UNKNOWN無派送及原wait／joins；必要項通過即停止重測。普通GUI、physical切網／sleep、live partial-stop、po0fw／module Panel、P3、C hold、P6人類簽署與P7另授安裝／TUN等原缺口保持。下一筆方向回顧預定17:31 +08。


### FULL-V3 revision 112：生命週期原 runner PASS 保留，必要配置對應未通過（2026-10-12 17:17 +08）

本包八個來源變更及最終build4四產品已核對：425個來源pins一致，原Core啟動／恢復段落、API binding及八個受保護方法保持。[T0入口覆核](../../.build/full-v3-automation-1/audit/A-native-lifecycle-events-1/T0-entry-review.json)後，candidate-A-native-lifecycle-events-1在新根一次背景執行；App73359／caller73358，約25.61秒，原wait0、runner success=true，31項檢查通過，stderr空。這包含setup／重複守衛，不是31個新增能力。[原wait](../../.build/full-v3-automation-1/runs/p5-native-lifecycle-20261012T091016Z-aabe4030/evidence/original-App-wait.json) SHA `a2f0a8212f18be13ba41d6805bccfaeb5eff31e2a2b15e3fb3811066f5cc1f18`；[原report](../../.build/full-v3-automation-1/runs/p5-native-lifecycle-20261012T091016Z-aabe4030/evidence/lifecycle-report.json) SHA `6aa919f39f9597941d1fd8d3b5c792b98c86000bb90c175e5c99c3819e3254cd`。

**T0尚不接受整包：必要正例輸入錯配。** 原cold／reload／empty的Core73434／73443／73452均實際收到3-byte空配置，SHA `ca3d163bab055381827226140568f3bef7eaac187cebd76878e0b63e9e442356`，不是固定264-byte loopback fixture。NativeWorkspace.start建立尚未保存的空文件，resolveTransition在無window時拒絕丟棄，checker先importCopy再save而未檢查匯入結果，故首次匯入被略過；沒有產品例外，idle的failure=nil不足以證明匯入成功。原App／runner PASS不改寫，這項必要驗收標為未通過；[T0原始覆核](../../.build/full-v3-automation-1/audit/A-native-lifecycle-events-1/T0-runtime-review-1.json)保存精確原因。

仍有可保留的限定證據：四個真JSC event workers73436／73437／73444／73445的完整原回條對應原apply ID、新Core binding及exact舊版本，ownWait／reader／callbacks／HTTP／control及六FD close返回皆確認；原生128來源完整分頁的最大envelope44201bytes。末次Core73463確實收到120-byte no-inbound原文，kernelObservedCurrent但ready=false／runningReadinessUnknown，腳本附屬回條lifecycleCoreUnknown、無事件與補送；最終同Agent73411／session的shutdown.childrenJoined=true，末Core exit0/reaped、Logbook正常join。停止後歷史executionBinding=unknown照錄。NSApplication未建立，普通GUI及physical切網／睡眠仍未驗證。

已派同一A只修自建driver：保存初始空文件後匯入，驗明來源bytes／文件歸屬；每個正例核對实际Core輸入與本機listener。產品guard／readiness定義及B區域不改；原候選與所有回條保留，改用新candidate-2及新根，最終實體入口再核對才執行。無新增probe／框架，不重驗其他套件。完整P0–P7與其餘界線保持；本節為成果／缺口更新，最近方向回顧仍16:31，下一筆17:31 +08。


### FULL-V3 revision 113：生命週期輸入缺口修正與方向回顧（2026-10-12 17:43 +08）

本次實際回顧晚於預定17:31，未補記為準時完成。T0重讀主方案7.1c與revision61，核對A仍在同一回合執行、B/C原notLoaded／terminal；STOP／hold不變。candidate-1原App與runner PASS及必要fixture輸入未通過並存，不提升整包狀態。

候選2只修改既有checker及候選白名單：先保存自建初始文件，再核对匯入原文、文件／來源／工作目錄；每次apply核對descriptor與Core實際input bytes／SHA，並透過既有public verifier唯讀確認同Core execution的loopback listener。首次編譯因呼叫internal方法失敗已保存，改用既有公開方法後四產品build2原wait0且sourceStable；不改可見性、API或產品Core／readiness／B實作。參見[最終局部差異](../../.build/full-v3-automation-1/audit/A-native-lifecycle-events-1/fixture-input-gap-1/changes-final.json)。候選2已封裝及準備新空根，目前runtime未放行。

這輪修正直接補上必要正例缺口，屬P5範圍；沒有增加方案外功能或重驗已接受backend。但驗證setup漏判造成重建、封裝與新run成本，T0承擔入口覆核未提早識別的責任。下一步僅核對新實體身份後執行一次原背景流程，必要項通過即停止本包重測；不建立額外框架。完整GUI、physical切網／sleep、live partial-stop、po0fw／module Panel、P3、C hold與P6／P7仍未完成。下一筆方向回顧預定18:43 +08。


### FULL-V3 revision 114：原生生命週期背景限定接受（2026-10-12 17:54 +08）

T0核對新候選來源／建置／實體入口後，candidate-2於新自建根執行一次：App77725／caller77721原wait0、runner success=true，48項檢查通過，stderr空。T0讀回35份材料並對照原apply／event與report，見[原始事實核對](../../.build/full-v3-automation-1/audit/A-native-lifecycle-events-1/T0-runtime-facts-2.json)與[限定接受](../../.build/full-v3-automation-1/audit/A-native-lifecycle-events-1/T0-runtime-review-2.json)。cold／reload／empty的Core77757／77763／77767皆收到指定264-byte原文，三份fresh execution及127.0.0.1:62035 listener前後同owner證據吻合。四個真JSC事件對應原apply及新binding，exact舊授權版本保持；空集合之後enable／query／refresh沒有新增run；120-byte no-inbound的Core77774為runningReadinessUnknown，事件未派送／補送。128來源分頁最大44201bytes，未改wire／backend容量。

退出限制保留：cold workers77758／77759的原exitStatus為9，reload77764／77765為0，原契約未序列化terminationReason。未改的supervisor在合法done後記success，若worker仍存活即SIGKILL再原wait，與所見狀態相符，但不是逐次signal原因的直接證據。四份原owner wait、reader、callbacks、HTTP／control與六FD收束均獨立確認；原設計要求這些await，沒有用signal或PID消失代替，也不宣稱四者自然exit0。App wait0、同Agent77744最終shutdown.childrenJoined及Logbook join另有直接證據；不為取得exit0重跑或擴大worker修改。

candidate-1原App／runner PASS及必要fixture不符保留。已派同一A唯讀盤點po0fw既存材料與module Panel的最小整合設計；不重新下載或執行樣本、不開Surge／普通GUI、不改產品。完整P5、GUI、physical切網／sleep、live partial-stop、P3 STOP、C hold、P6使用者簽署與P7另授安裝／TUN保持未完成。本節不是完整v3交付；最近方向回顧仍17:43，下一筆18:43 +08。


### FULL-V3 revision 115：模組 Panel 原生接線設計接受與實作分派（2026-10-12 22:00 +08）

T0已讀回[單一設計](../../.build/full-v3-automation-1/audit/A-po0fw-module-panel-design-1/design.md)，SHA 40be4c5353af049f6c15d188259415823fb94b39380621a02401c98bd20b713f，派同一A實作FULL-V3-A-MODULE-PANEL-INTEGRATION-1。範圍為Panel解析、linked generic固定設定／digest、可信purpose／trigger及同版static fallback；沿用既有coordinator／owner／快取。允許package-private optional presentation，舊nil必須省略編碼，未改舊資料的canonical bytes／digest／versionID／activation保持；無公開API、DB schema或Core／B區域變更。初始fallback只取已啟用版本，不能從新current回填。

設計參考補核（2026-10-12 22:06 +08）：T0重新獨立雜湊並全文讀回目前design.md，12378 bytes、SHA e31c7d7fe2c76c2f88dfdd73c4cd83f19dac71eec4e0d6acec7a3dc47ca143a0；內容符合已接受範圍，已通知同一A沿此現存文件實作。前段40be…713f為先前原工具回傳值，兩筆差異原因UNKNOWN，保留原回條，不將差異歸因於未證實的修改，也不因此重開設計或擴大實作。

此為明示接受差異的App原生擴充：interval採既有0...86400秒、缺省600，保留Surge單位UNKNOWN；style宣告整體阻擋，icon／icon-color及舊nil Panel globals仍列差異，不宣稱完整Panel／P5。T0今日直接讀[官方Panel說明](https://manual.nssurge.com/tools/panel.html)及[Module說明](https://manual.nssurge.com/profile/module.html)：purpose／panelName與button／auto-interval有文件依據；Mac position、interval單位及模組內Panel實機等價仍缺直接證據，position不臆填0。保存po0fw只作靜態parser／compile，固定child原文不fetch或執行；真JSC驗證限自建無HTTP／通知／系統控制腳本。

目前授權局部實作、相容與必要非runtime檢查、匹配四產品建置／封裝及新空根準備；實際背景App入口核對後另放行一次。不重跑已接受Panel整套、broker／timer／lifecycle，不建新框架。舊PASS／FAIL、B STOP、C hold、GUI延後與P6／P7界線保持。最近方向回顧仍17:43，下一筆18:43 +08。


### FULL-V3 revision 116：定期回顧空檔與目前執行範圍（2026-10-12 22:02 +08）

本次重讀主方案7.1c／revision61，核對A的新實作回合01a13069-31fd-7c03-8388-5dddb28c8de9仍active，B/C維持原notLoaded terminal；沒有解除STOP／hold。最近前次實際回顧為17:43，18:43至21:43沒有按時回顧證據，不補記為完成；空檔原因UNKNOWN。既有automation的view只回傳已呈現卡片，不能當作期間實際觸發或回顧完成的證據，未建立重複排程。

新增可接受成果是revision114限定生命週期流程，並非新完整交付版。模組Panel設計經一輪具體相容／版本保存修訂後於22:00派實作，屬必要P5接線；Surge未證實語意保留，沒有擴充核心backend或新Panel引擎。設計／審查往返及重讀歷史材料增加成本，已要求停止擴查，只完成三段產品接線與同版fallback；沿用舊驗證，必要項通過即停止。当前没有本包runtime放行，A仅源代码／构建／准备；T0不接管产品writer，不为等待另开角色或重测旧包。完整P0–P7與既有未完成項保持，下一筆方向回顧預定23:02 +08。


### FULL-V3 revision 117：模組 Panel 限定接受與每小時回顧（2026-10-12 23:03 +08）

T0已核對10檔產品差異、425來源pins、最終四產品原wait0、實體ad-hoc成品與空根後，放行同一candidate-A-module-panel-integration-1的一次背景流程。App89500／原caller89499 wait0，runner success=true，42项检查通过；18項純資料檢查另證舊nil canonical／digest／activation、新presentation與128來源完整32KiB分頁，最大控制JSON44147bytes，原65536上限不變。正式接受見[入口覆核](../../.build/full-v3-automation-1/audit/A-module-panel-integration-1/T0-entry-review-1.json)及[原始結果覆核](../../.build/full-v3-automation-1/audit/A-module-panel-integration-1/T0-runtime-review-1.json)。檢查數不是能力完成比例。

產品現在可把明示接受原生差異的模組Panel接至固定版本options／digest及可信purpose／panelName／trigger；初始文字只取active版，成功後顯示原快取。實際Core89548使用指定260-byte原文且有kernelObservedCurrent；三個真worker89553／89554成功exit0，89560依自建腳本故意拋錯exit1，刷新失敗留舊結果。三份raw回條與report／versions相等，原wait、reader、callbacks、HTTP／control及六FD收束通過；兩份成功結果的89／82-byte預期內容另由SHA相符佐證。同Agent89540／session C6C8A13D-072D-42A5-92E4-EF6C5E26FBE2最終shutdown.childrenJoined=true，Core原owner reaped／exit0；歷史executionBinding的unknown保留，不冒充退出後current證明。新current B未覆蓋active A與快取。

本次完全無NSApplication／前景GUI；po0fw保存原件僅靜態parser／compile，沒有fetch、執行或真服務操作。style整體阻擋，icon／icon-color及舊nil Panel globals維持明列差異；Surge module Panel／interval單位／Mac position仍UNKNOWN。新Core binding清快取已做來源修正與純scope比較，未作另一個真Core轉換案例；普通GUI、physical切網／睡眠、完整P5／v3仍未驗證。

方向回顧：依本輪已讀主方案5.2／7.1c與revision61，這是必要產品接線，沒有新增coordinator、排程器或Core backend。T0提早攔下同版新binding未清快取及await後未檢查版本的兩個局部問題；兩輪建置與三次純資料補驗仍反映前置條件未一次收齊，增加成本。已停止本包重測及新案例；下一包先在短設計中固定相容與切換條件，再集中實作／驗證，避免分段往返。

下一缺口有實際來源依據：NativeScriptsView目前只有asPanel／panelInterval；NativeAppScripts.options從零建立只寫panel／interval，沒有presentation，正式owner因此不提供新的Panel輸入。已派同一A僅唯讀設計普通獨立腳本的面板名稱／必要初始內容接線，沿既有preview、newVersion與manual-enable；舊nil不自動遷移、linked module仍由原模組管理，不放行style／icon或新runtime。B／C的最新compact狀態仍notLoaded terminal，SYSTEM STOP及master256／boundary hold未解除。完整逐能力GUI、P3、P4原owner跨App恢復、其餘P5、P6使用者簽署及P7另授安裝／TUN／遊戲／長測保持。下一筆方向回顧預定10月13日00:03 +08；先前缺時段不補記為已完成。


### FULL-V3 revision 118：普通獨立 Panel 編輯入口設計接受（2026-10-12 23:12 +08）

T0全文讀回並接受[同一交接內的最小設計](../../.build/full-v3-automation-1/audit/A-module-panel-integration-1/handoff.md)（SHA77122798da586372430406c8902630f0b6bd9f6391b7045ac2e604e7a02f198c，9400bytes），派同一A實作FULL-V3-A-NATIVE-PANEL-EDITOR-1。產品範圍限NativeAppScripts／NativeScriptsView的App草稿與正常editor流程：面板名稱、初始標題／內容的presence、exact UTF-8 draft／digest、load／discard／reset及候選摘要；明示取消Panel或改cron/event的新候選清除presentation，原active保持。成功採用非Panel後清草稿與baseline；舊nil不自動遷移，linked module持續由原模組管理。

沿既有source/editor檢查直接受影響方法，允許必要非runtime檢查、匹配四產品建置／封裝及新空根準備；App及真syntax children入口待T0核對後另放行一次。fixture activation、來源判讀與背景檢查均不得冒稱真owner或普通GUI。既有package options、owner、coordinator／menu、Core／B、公開API／DB不改；style／icon不放行，不重播已接受module42項／3worker、pure wire或cron／lifecycle／broker套件，不新增測試框架。此節不重置23:03的每小時回顧，下一筆仍10月13日00:03 +08。


### FULL-V3 revision 119：普通 Panel 編輯流程限定接受（2026-10-12 23:43 +08）

T0已接受FULL-V3-A-NATIVE-PANEL-EDITOR-1的最小App接線及一次背景結果。變更為NativeAppScripts／NativeScriptsView、既有source checker及早期背景入口四檔，其他421來源不變；同源四產品原build wait0。T0在建置前攔下設定按鈕的perform／busy衝突，改為GUI與checker共用的同步handler；初始內容沿用停用文字替換的既有純文字控件。最終candidate-A-native-panel-editor-1的package SHA34f804977cbac478b52afd84de0e380b1fb079e749b51aee76f91a1d9eb4934a；[入口審查](../../.build/full-v3-automation-1/audit/A-native-panel-editor-1/T0-entry-review-1.json)及[原始結果審查](../../.build/full-v3-automation-1/audit/A-native-panel-editor-1/T0-runtime-review-1.json)已保存讀回。

App95486／caller95484原wait0、runner成功，54項檢查通過；檢查數不作能力完成比例。三份raw syntax與report相等，95502／95503／95504均原wait0、reader／callback／HTTP／control與六FD關閉回條完整；Agent95500、session13A18AAB-74CA-448D-864F-3F4DD6CF5D17最終shutdown.childrenJoined=true，Logbook及readback已收束。保存重開、exact UTF-8／presence／freshness／discard／reset、舊nil不遷移、明示新版本、非法輸入整筆拒絕及linked guard通過；取消Panel／改cron或event只清除新候選presentation，舊fixture activation保留，採用非Panel後草稿清空。

接受狀態為ACCEPTED_LIMITED_BACKGROUND_NATIVE_PANEL_EDITOR。這是正常App編輯模型與真syntax子程序；stored activation明列為fixture metadata，沒有Driver enable／Panel快取執行證據。無NSApplication、Core套用、外部HTTP、通知或系統變更；普通GUI／實際控制項操作仍未驗證。必要檢查已通過，本包停止重測。下一步已派同一A僅唯讀FULL-V3-A-RUNTIME-RECOVERY-DESIGN-1，釐清主方案P4／8.2既有Application XPC記憶體owner跨App責任缺口；尚無產品修改、建置或新runtime授權，不以新idle／PID消失冒充原wait，公開API／schema及B SYSTEM STOP／C hold均保持。此節不是每小時回顧，下一筆仍10月13日00:03 +08。


### FULL-V3 revision 120：Panel 成果與恢復設計方向回顧（2026-10-13 00:05 +08）

T0於本時點重讀主方案7.1c／8.2與revision61，核對同一A仍在原回合active、B/C仍notLoaded且最後回合已完成；SYSTEM STOP及master256／boundary hold未解除。上一筆實際回顧為10月12日23:03。本小時新增可接受產品成果為revision119的普通獨立Panel編輯流程，原一次背景PASS及GUI未驗證界線保持，已停止重測；完整v3尚無新交付版。

恢復設計尚未交付或接受，沒有新產品修改／build／runtime放行。T0已核對記憶體receipt、App journal／舊agent守門與原shutdown／terminate收束接線；持久終態缺口屬P4及8.2必要範圍，簽署／安裝不會自然補齊。首包擬聚焦原owner實際收尾後的歷史終態保存與新App角色核對；App crash／Agent failure缺終態仍保留UNKNOWN，不以新idle／PID消失代替原wait。不增加daemon／通用交易框架、不改公開API／DBschema或B受阻區。

成本回顧：Panel包一次最終四產品建置、一次正式背景流程，具體handler缺陷在建置前修正，未重播已接受backend。恢復設計已查找與推敲約二十分鐘而未落盤，T0已要求停止擴查、交付單一短設計；本輪T0重讀部分已核對來源也增加管理成本，後續集中檢查新方案的具體差異。下一成果為最小設計及檔案／驗收邊界，接受後仍由同一A實作；T0不接管writer、不因等待另開角色。完整GUI、P3、P4其餘故障情境、P5、P6人類簽署及P7另授安裝／TUN等原未完成项保持。下一筆方向回顧預定10-13 01:05 +08。


### FULL-V3 revision 121：原 owner 正常退役封存設計接受與實作分派（2026-10-13 00:16 +08）

T0已全文讀回並接受[單一恢復設計](../../.build/full-v3-automation-1/audit/A-runtime-recovery-design-1/design.md)的有限方向（當時8784bytes／SHA00554adbcdb64eb2846c4b37d459d7301e3491869215d10330749df5909246cc），派同一A實作FULL-V3-A-RUNTIME-RETIREMENT-1。設計另補三個已確定接點：owner epoch／能力從真authenticated hello取得並在效果前保存intent；原operation bytes與closed-admission後的owner終態分開；新App以獨立歷史角色及CAS接回既有basis恢復，不移植原witness或合成current receipt。普通stop不構成owner永久退役，缺回條／缺join／保存失敗保留責任，舊無epoch資料不補造。

產品範圍限設計六檔：Transport的NativeRuntimeOwner、Contracts、新NativeRuntimeRecoveryArchive，App的NativeAppRuntime、NativeVersionRecoveryJournal、NativeAppVersions；另許直接必要的既有入口／版本checker及原preparer／runner增量。允許必要純資料／存儲檢查、最終同源四產品建置、隔離封裝及新空根準備；真App／Core／worker仍待固定入口審查後另授一次。明示shutdown的archive綁定尚未送出即App消失，仍為UNKNOWN；首包不改Agent SIGTERM、ServiceType、daemon或B收束判準。

此包屬P4／8.2必要接續的一部分，尚非產品或runtime通過。驗收沿現有工具集中兩個依序背景App：原owner真操作／收束與archive、第二App不同Agent的歷史核對及原basis恢復；注入fault與真crash分列，不重播已接受其他套件。無前景、通知、外部HTTP、私鑰、安裝或系統網路變更，公開API／DBschema、B SYSTEM STOP及C hold保持。完整故障後resource reconciliation仍受阻，不能以新idle／PID消失解責；完整v3未完成。最近方向回顧為00:05，下一筆仍01:05 +08。


### FULL-V3 revision 122：正常退役實作與驗證成本回顧（2026-10-13 01:05 +08）

T0於本時點核對主方案7.1c／8.2、同一A的原實作回合及B/C狀態；A仍active，B/C仍notLoaded且最後回合已完成，SYSTEM STOP及master256／boundary hold未解除。最近實際回顧為00:05。完整v3尚無新交付版，本小時新增為FULL-V3-A-RUNTIME-RETIREMENT-1的未驗收實作與編譯，先前Panel等接受成果停止重測。

六檔產品已接入真hello epoch／能力、效果前intent、原operation bytes與closed-admission終態分存，以及新App先CAS保存接續才解歷史責任的流程。大型descriptor在wire只放fingerprint，journal移動唯一完整source，避免雙份base64超限；空checkpoint採這次真shutdown的request／joins後回條，不合成前一操作。maintenance計入in-flight，僅接受official executable範圍，B／helper／TUN既有回收判準不變。缺原材料、join或保存證據保持UNKNOWN；此有限正常退出流程不等同真crash故障回收。

[build1原失敗](../../.build/full-v3-automation-1/audit/builds/A-runtime-retirement-build1-b3a3ee03/XiliuApp.log)為新checker漏try，保留原exit1；build2四產品通過後，T0在runtime前指出新空根未先保存及一般選用不會建立recoveryCheckpoint，已補初始普通save与有範圍守門的明示checkpoint fixture。普通選用行為保持，fixture不偽造原owner回條。修正後[build3原回條](../../.build/full-v3-automation-1/audit/builds/A-runtime-retirement-build3-6e2eb42f/build-receipt.json)四產品原wait均0，PID11619／11677／11691／11704，sourceStable=true；這只證明編譯。新checker報告須所有必要join成立才PASS，第一階段失敗不啟第二App。

成本與方向：本包對應P4及8.2既有跨App責任缺口，沒有新增daemon／通用框架或擴大產品範圍。兩個容量／空操作邊界與入口缺陷在正式runtime前修正；build1失敗與兩次後續同源build分列，不以新結果回填。純資料／存儲／role檢查剛完成來源準備，尚無結果；隔離封裝及兩App固定入口尚待提交，runtime仍未放行。T0本小時另讀部分既有checker／preparer增加管理成本，後續只核對本包新增檢查與最終差異，不再重播舊套件。A唯一writer／child0保持，沒有獨立可安全並行包，T0不接管產品writer。完整GUI、P3、P4其餘故障、P5、P6人類簽署及P7另授安裝／TUN等未完成項保持。下一筆方向回顧預定02:05 +08。


### FULL-V3 revision 123：正常退役候選準備完成，runtime 自動審批攔截（2026-10-13 01:45 +08）

FULL-V3-A-RUNTIME-RETIREMENT-1 已完成六檔產品接線、既有 Application／版本 checker 增量及最終同源四產品建置；完整 v3 尚未形成新交付版。12 項有限資料／storage／角色檢查已由 T0 核對，包括大型 descriptor 的 wire／單份 journal 容量、archive commit、pins／epoch／joins 拒絕、CAS 防舊資料覆寫及實際空 owner actor 退役。這些採同程序受控身分，不構成 authenticated XPC／Core runtime 證據。首輪測試 manifest 缺 fileDescriptorBudget 的原 wait −5 保留，補齊 fixture 後通過；未改低斷言或重跑既有套件。

T0 指出第一份準備缺少非空資產還原證據後，既有 checker 加入單一本地 rule-set，核對恢復後 descriptor、committed asset blob 及原 source；沒有額外 Core apply 或擴展案例矩陣。[build4](../../.build/full-v3-automation-1/audit/builds/A-runtime-retirement-build4-e3445795/build-receipt.json) 四產品原 Popen wait 均 0，426 inputs 保持同源。candidate-A-runtime-retirement-2 的 ad-hoc 封裝與 deep strict verify、preparer／validate-only 通過；未操作私鑰。[T0 固定入口審查](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/T0-entry-review-2.json) 已核對來源差異、產品身分、389-byte 原配置及 52-byte 資產。這些結果只接受來源／資料／編譯／封裝層，兩 App runtime 與非空資產還原尚未驗證。

固定 run 為 `p5-runtime-retirement-20261012T173439Z-13a2b9bf`。正式 require_escalated 呼叫被自動批准審查拒絕；理由是此特定兩 App／原生 runtime／Core 退休與恢復及資料寫入，尚欠使用者直接明確批准，T0／代理訊息不能代替。CreateProcess 未建立 runner；App／Agent／Core／ScriptWorker／NSApplication 啟動計數均為 0，原 App／caller wait 為未執行，不記成 0。data／evidence 仍空，沒有第二 App、retry、替代工具執行或強制終止。

[原始拒絕及精確工具呼叫](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/approval-interception-tool-call-1.json)、[候選／pins／空根保存回條](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/approval-interception-1.json) 與[停止交接](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/blocked-handoff-1.md) 已保存，T0 已讀回核對。候選 package SHA 為 `0933fa4ec6c205ba2ec8c00f65434327098bdfaec26caba418dea11ae2076578`，preparation SHA 為 `9c8d9110271bad44256bb0486fda6b893defa7ea9603a33611565662f32fb97a`，runner SHA 為 `afef7d5d17411af7f394e5b75d55732eb7a79d4975ef61e1c8e782d93a6c1018`。先前入口 READY 與 T0 放行保留其時點，現行狀態為 `AUTO_APPROVAL_REJECTED_STOPPED_BEFORE_LAUNCH`。

主對話已提出 exact candidate／run 的直接批准問題，尚無答案。A 已完成保存後停止；不得自動恢復、换入口或由 T0 代跑。若取得直接批准，仍只依原固定入口執行一次兩個依序背景 App，第一階段失敗或 UNKNOWN 即不啟第二 App；真 crash、GUI、helper／TUN、完整 P4／P5／v3 不因此通過。B SYSTEM STOP、C hold 保持。本節不是每小時方向回顧，最近實際回顧仍為 01:05，下一筆預定 02:05 +08。


### FULL-V3 revision 124：直接批准固定入口後接續與方向回顧（2026-10-13 13:14 +08）

使用者已就 candidate-A-runtime-retirement-2／run `p5-runtime-retirement-20261012T173439Z-13a2b9bf` 直接回答「批准此固定入口執行一次」。T0 與原 A 均已透過 read_thread 核對根對話的原始 userMessage `01a1328e-65b6-7e71-955f-a88ca412a9ab`（turn `01a1328e-6532-7260-8665-4bedc291692a`），其問題涵蓋兩個依序背景 App、authenticated XPC Agent、官方 Core 與隔離測試目錄寫入，第一階段失敗不啟第二 App。原自動審批拒絕回條保持；此直接批准只解除該固定入口欠缺人類授權的條件，不增加其他 runtime、候選或重試授權。

T0 本輪重查 package／preparation／runner／preparer／compiledSourcePins 文件身分一致、data／evidence 仍空；原 A 隨後確認實體身分、目錄與 validate-only／strict signature 原 wait 0，正經正常工具審批續作一次。沿用原 candidate、run 與 runner，不重新編譯／封裝、不改來源或 checker、不重跑已接受的12項資料檢查。新回合為 `01a133ab-3770-7653-bd38-4a53b84c006d`；結果仍未驗證，不能以開始續作當成跨 App 恢復通過。

方向回顧：相較上一筆有變更回顧，尚無新增使用者可用成果；正常退役／原 basis 與非空資產恢复仍對應 P4／8.2 必要缺口。未新增方案外功能或通用框架，現在應完成這一條已准备的產品流程；停止重測、重建候選及追加工具自證，避免取證成本繼續擠壓產品整合。最小必要驗證為第一 App 的真操作與原 owner joins／archive commit／原 wait，接著第二 App 的新 Agent 歷史角色、CAS 先於解責、原 basis／配置與資產保存恢復及正常收尾。任何失敗保存原始結果，不補送 effects。T0 本時點已核對 B／C 仍 notLoaded、原回合 completed；B SYSTEM STOP、C hold、GUI0／child0 保持。完整 GUI、真 crash、P3／P4其餘故障／P5、P6人類簽署及P7另授安裝／TUN等要求不變。下一筆方向回顧預定14:14 +08。


### FULL-V3 revision 125：第一 App 原始 FAIL 與資產 checker 修正範圍（2026-10-13 13:27 +08）

使用者直接批准的一次固定流程已實際執行；App95526／原caller95524 wait1，runner亦exit1，未逾時、未強制終止、未重試，第二App未啟動。[第一App原wait](../../.build/full-v3-automation-1/runs/p5-runtime-retirement-20261012T173439Z-13a2b9bf/evidence/original-App-first-wait.json)與[原報告](../../.build/full-v3-automation-1/runs/p5-runtime-retirement-20261012T173439Z-13a2b9bf/evidence/retirement-first.json)保持FAIL，理由為retirementAsset映射核對失敗。GUI／外部HTTP／通知均未啟動。此直接批准已用於原入口，不沿用到修改後的候選或另一個run。

[T0原始結果覆核](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/T0-first-runtime-failure-review-1.json)確認：Agent95610的原apply具有Core95837的kernelObservedCurrent與389-byte精確輸入；最終shutdown.childrenJoined=true，原Core exit0／reaped。archive保存的原apply回條與observer原件相等，終態各欄位與最終回條一致（返回的archive reference除外），commit／返回reference均匹配record SHA，八項owner joins為真。這只接受原owner正常退役／封存的有限證據，不改寫整體FAIL，也不抵充第二App、真crash或完整P4。

失敗根因有現存資料支持：checker要求metadata.assets.count==1並取first，但保存metadata正確包含原始來源389bytes與rule-set52bytes兩筆；runtime descriptor只列外部rule-set一筆。T0先前入口審查漏核對此既有儲存語意，造成可避免的checker失敗。原配置與資產不可刪除，必要驗收不降低。已派同一A只修既有assetProof，依configuration snapshotID及rule-set confirmation.id核對各自metadata、bytes／SHA／blob與完整映射；正式產品儲存、owner／archive／journal保持。允許用既有失敗資料直接核對、最終匹配建置、candidate-A-runtime-retirement-3隔離封裝及新空根準備；不重跑12項／舊套件、不增加case、不更動原run，新的App／Agent／Core流程待具體成果審查及另一次直接批准。B STOP、C hold與完整v3未完成項保持；本節不重置13:14方向回顧，下一筆仍14:14 +08。


### revision 126 — 候選 3 檢查器修正與固定入口準備完成（2026-10-13）

T0 已直接比對最小來源 diff 與 build4／build5 compile-input pins：426 個輸入僅 `Sources/XiliuApp/NativeVersionRecoveryAppChecks.swift` 的 `assetProof` 改動，其餘 425 個不變；preparer／runner 只增候選 3 映射。修正依唯一 configuration source.snapshotID 及 rule-set confirmation.id，核對保存的原始來源與外部資產完整兩筆；各自唯一 ID、bytes／SHA、saved version source／兩個 blob、descriptor 單一非空 rule-set 與 NativeFiles resource-vector 條件均保留。T0 對舊失敗資料的唯讀核對支持此修正，並不構成候選 3 runtime 通過。原 `wasRunning=false`、apply 次序、owner／archive／journal、正式資產模型、公開 API 與 DB schema 均不變。

[候選 3 交接](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/handoff-3.md)、[T0 固定入口審查](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/T0-candidate-3-entry-review.json) 已保存。build5 四產品原 Popen wait 均 0、sourceStable=true；隔離 ad-hoc 包 deep／strict verify exit 0，preparer PID99080 與 validate-only PID99081 的原父程序99079 wait 均0。固定 `candidate-A-runtime-retirement-3` package SHA `abe667e1d1e3862117bb51c526d44ea31a534758731e89ecbcee1edae3be92c4`，preparation SHA `0df9caab695a8297334abc7eec1c692af4b45f704907415b5c75c4677bd96bac`；固定 run 為 `p5-runtime-retirement-20261013T053307Z-3f8c7bd5`。T0 已核對候選身分、受影響來源、runner／preparer、fixtures、目錄 pins 及 data／evidence 仍空；沒有再執行 App／Agent／Core／ScriptWorker，沒有重跑舊12項。

候選 2 第一 App95526 原 wait1、第一階段 FAIL、第二 App 未啟及原 owner archive 的限定正常退役證據完整保留。先前直接人類一次批准已消耗；候選 3 需新的固定入口一次批准，未批准前保持未執行。未來只允許同一新根的兩個背景 App 依序、使用者 authenticated XPC、固定官方 core check／apply／正常 shutdown，首失敗即停；GUI、真 crash、第二 App 歷史接續／CAS／完整配置資產恢復、完整 P4／P5／v3 仍未驗證。B SYSTEM STOP、C hold 不解除。這是狀態更新，非新的每小時回顧；上一筆實際回顧仍為13:14，下一筆14:14。


### FULL-V3 revision 127：候選 3 一次執行結果與方向回顧（2026-10-13 14:14 +08）

使用者已直接回答「批准候選 3 此固定入口執行一次」，原 userMessage `01a133cc-0188-7141-a044-045b786f9d53` 與完整指定問題已由 T0／原 A 核實並保存。本次正式工具審批通過，原 runner session99468 完成 exit1；僅一次執行、兩 App 依序，沒有重試／強制終止／逾時。第一 App1172 原父1168 wait0、report passed=true；第二 App1222 同原父 wait1、report passed=false。兩者全部明列 App joins true、NSApplicationCreated=false、HTTP=false、notifications=false。候選3此次一次批准已消耗，沒有後續 runtime 授權。詳見[原執行與失敗原件](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/checker-fix-3/human-approved-runtime-1/runtime-result.json)及[T0 針對性核對](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/T0-candidate-3-runtime-review.json)。

限定接受：第一 App 以固定1.14.1核心PID1221套用389-byte來源，回條為kernelObservedCurrent；readiness仍UNKNOWN，正常shutdown原core exit0/reaped=true。原apply request/receipt與正常退役terminal bytes對應observed原回條、archive record/commit hash相符、八個owner joins全true。修正後assetProof實際驗證原始來源389bytes與非空rule-set52bytes的不同ID、完整兩筆保存metadata、兩個blob及descriptor資產檢查。第二 App 的真新Agent1230／owner epoch不同於原Agent1186，hello原回條與archiveContinuation相符；`restart-archive-controller-verified` CAS仍保留completed=false、pending operation=nil。T0核對20個journal envelope與其snapshot hashes全相符，CAS確在公開journal中，並已走到`restart-original-adopted`。這些只形成正常退役／歷史接續的有限證據，未宣告整體恢復完成。

第二 App 的確切FAIL是 `compensateRollback()` 的 `rollbackContextChanged`，未產生restoredAssetProof／completedCheckpoint。T0源碼核對發現：`rebuildRestartRecovery()` 已採用新original-profile model，卻以`validatedOwnedFormAppend(... model:context.original ...)`回傳舊model payload計算originalVector；後續以adoptedOriginal新model比較，存在model基準不一致。A唯讀重建已報告差異只在workspace與forms的catalogSHA，待精簡原件落盤核對；沒有放寬guard或覆寫失敗。已要求有界保存／定位與最小產品修正提議，不再開App／Core，不新建候選或改wasRunning、apply順序。候選2的原FAIL與候選3第二階段FAIL均保留。

方向回顧：本小時新增可覆核的第一App封存及第二App真新owner/CAS證據，仍有完整配置／資產恢復失敗；完整v3與日常版沒有完成。此包對應P4／8.2恢復必要項，未新增方案外功能或通用框架。來源修正與最終同源建置屬必要；T0與A的多次前置核對、交接等待偏長，已要求不增加準備或重複hash／已接受12項／舊功能回歸。下一步只處理已定位的模型基準一致性，保留拒絕較新來源／歷史／資產／偏好的守門條件。14:14實查B／C均notLoaded且舊turn completed，B SYSTEM STOP、C hold不解除；T0與A活躍、child0，GUI／真crash／helper／TUN／完整P4／P5／v3仍未驗證。下一筆回顧15:14，不回填缺失時段。


### FULL-V3 revision 128：採用模型基準修正與延誤回顧（2026-10-13 18:27 +08）

T0 已直接閱讀並核對[離線根因資料](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/checker-fix-3/human-approved-runtime-1/root-cause-vector-comparison.json)，SHA `35236ecaea401650b2b4562fbb52b5358481df63fc3cbd0af46936e1ac773f72`。原向量 `2f1eb215…` 與錯用的舊model向量 `72b47865…` 都由已保存bytes精確重建；新adopted model重建向量為 `b4986aba…`。兩份after payload只差workspace/catalogSHA及forms/0/catalogSHA，原始來源、完整歷史、metadata、兩個blob、API偏好、scope與表單原bytes一致。失敗當時未另記錄的新vector和三個輸入boolean仍為UNKNOWN，離線重建不冒稱現場記憶體捕捉。此證據配合來源確認producer與consumer使用不同model基準，不改候選3原FAIL。

已由同一A限定修改NativeAppVersions.swift及NativeWorkspace.swift，18:25來源落盤；T0已讀兩檔diff。prepare保存target catalog、完整forms identity、revision與文件身分，提交後先沿用舊model的嚴格before/after及單次append判定，再驗證實際adopted model的完整payload與prepared witness，於await周邊檢查editor／revision／forms／metadata及未保存輸入，最後保存該adopted payload的hash。原compensateRollback guard保持；原判定拆為同檔內共用純資料函式以直接受測，未增通用framework／公開API／schema／owner archive契約。純資料回歸和一次最終四產品build、候選4／新空根準備尚待完成，沒有後續App／XPC／Core runtime授權；候選2、3原FAIL與已接受限定證據保持。

方向與延誤回顧：14:14後至18:24檔案核對沒有新增產品落盤證據，15:14、16:14、17:14、18:14亦無按時回顧證據，不補記完成。A已明示沒有工具／權限／安全阻塞，T0已要求停止延長設計與準備、直接完成最小修正；18:25已觀察實際源碼差異。此包仍對應必要恢復缺口，沒有新增使用者未要求功能；但設計／交接等待耗時過長，新增原件或文件不能算可用成果。後續只做此變更的正例與變更拒絕案、最終建置及固定候選準備，已接受12項／既有功能不重測。18:25–18:27重新核對B/C仍notLoaded且舊turn completed，停止／hold維持，child0。既有「汐流每小時開發目標回顧」heartbeat設定ACTIVE並指向本聊天，僅核實設定及呼叫view，沒有新建或修改排程；設定不構成漏掉時段的執行證據，未查得缺漏原因。完整v3、GUI／真crash／實際恢復／TUN等必要驗收仍未完成。下一筆實際回顧預定19:27。

### FULL-V3 revision 129：候選 4 模型基準修正與固定入口接受（2026-10-13）

T0 已接受本次來源、純資料、編譯及入口準備，**沒有接受雙 App 實際恢復，也尚未取得候選 4 執行批准**。NativeAppVersions 改為採用已核實新 editor 的完整 payload；NativeWorkspace 將 target model／revision／catalog／完整 forms／document 綁定本次 prepare／commit，await 前後重查身分、乾淨輸入與 metadata，核對原來源、全部歷史、blob、API／scope 與原始 form journal。compensateRollback 原 guard 保持；沒有直接採納任意當下 hash。只改這兩個產品檔，其餘 424 份建置來源一致。

[25 項純資料檢查](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/checker-fix-4/data-checks/receipt.json)使用產品原文抽取的共用判定；固定 payload 正例與來源／資產／歷史／偏好／catalog／forms／身分變更拒絕案通過，編譯 PID 5626 與資料 CLI PID 5631 原 wait 均 0。這不是 actor 併發或 App runtime 證據。最終 build6 的 App／Agent／Helper／ScriptWorker 原 wait 均 0、同 426 份來源 pins；候選 4 封裝 strict/deep 原 wait 0，無 Core version CLI／私鑰操作。

[固定入口審查](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/T0-candidate-4-entry-review.json)綁定 package SHA `44d685d00bc64c12d7f2f1e416141fdc2cc3e2f805cd9178dec2bed667f0cb71`、App SHA `2d667ce20b14196beede5ef3c8727df397ab808c502b441cc2cbf10ee53afb34` 與新 run `p5-runtime-retirement-20261013T103715Z-4857b68a`。preparer／runner 僅新增候選 4 mapping；原兩階段、非空來源與 rule-set、斷言及失敗停止政策保持。新 data／evidence 目錄為空，inode／mode／owner／fixture bytes 已核對，prepare 與 validate-only 原 wait 0。候選 2／3 原 FAIL 保留；候選 3 的一次批准已用完，候選 4 真 App／Agent／Core 另待使用者直接批准，不能沿用前次授權。此節不是整點方向回顧，下一筆仍 19:27；B SYSTEM STOP、C hold、完整 GUI／真 crash／完整 P4／P5／P6／P7 與 v3 未完成項保持。

### FULL-V3 revision 130：候選 4 正常退役與跨 App 恢復限定接受（2026-10-13）

使用者原訊息 `01a13521-e474-7ee1-b9ca-e4bd93c21c92` 已直接批准候選4固定入口一次，T0／原A均從根聊天核對。原runner session15366 exit0；第一App11971、第二App12003均由原parent11969的Popen wait返回0，兩份報告通過，六項具名App joins全true，無deadline／強制訊號／重試。入口只執行一次，未重建或改checker／來源，原候選2／3 FAIL保持。[原執行交接](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/checker-fix-4/human-approved-runtime-1/handoff.md)及[T0原始證據審查](../../.build/full-v3-automation-1/audit/A-runtime-retirement-1/T0-candidate-4-runtime-review.json)已保存並讀回。

T0限定接受：第一Agent11983／owner epoch BC2B629C…使用官方1.14.1真Core12002套用389-byte配置，apply有kernelObservedCurrent；正常shutdown原core exit0／reaped=true，八項owner joins全true，archive record／commit／reference相符。原apply receipt與observed receipt一致，terminal receipt與最終回條僅差新增archive引用。第二App的新Agent12010／epoch B290301B…真hello、原owner歷史角色及CAS相符；25個已發布journal envelope與snapshot hash皆核對，CAS先於採用原model與completed。原1.14.2配置、52-byte非空rule-set及兩筆不同ID的來源／資產blob已由實際保存bytes核對，最後checkpoint completed=true、operation=nil。既有compensation guard正常通過，確認候選3的model基準錯配在此案例已修復。

證據界線：此為明示建立checkpoint後的正常退役／重開，`wasRunning=false`保持，第二App沒有追加apply；不代表真崩潰或運行中Core恢復。第一Core readiness仍UNKNOWN；XPC Agent的OS exit、catalog原parent wait未另探測，普通GUI／一般跨await併發／完整P4、P5及v3仍未驗證。report.requests為空；原request bytes由authenticated owner archive保存並核對綁定角色，沒有獨立client request capture。全程NSApplication／HTTP／通知為false，沒有helper安裝、TUN、系統網路、使用者資料或私鑰操作。T0一次離線核對曾誤把archive request要求出現在空requests陣列而assert失敗；已依實際資料結構改讀owner原件，未改產品／checker或重跑runtime。

此包必要驗證已充分，停止重測及增加封存框架；A完成交接後idle，候選4一次授權已用完。完整7.1c順序與剩餘要求保持，B SYSTEM STOP及C review hold不解除；最終整合候選、完整GUI、P3及P4其餘情境、P6人類簽署、P7另授安裝／TUN／遊戲與R01–R13仍未完成。本節保存實際成果，不把局部PASS視為新的日常交付版。


### FULL-V3 revision 131：模組重新產生與加密結果選檔修正（2026-10-13）

T0及原A由實際來源確認兩個普通操作缺口：模組重新產生按鈕錯以「有未採用候選」為資格，卻對已採用state運作；加密工具結果重開只有手填路徑，既有來源選檔不能選`.xiliu-result`。A已限四個App檔修正：乾淨且有已採用模組時可重新產生，方法在compile前後都拒絕候選／未處理原文參數及忙碌相依；新NSOpenPanel只選路徑，仍另按解鎖，既有加密另存沿用原NSSavePanel。T0再指出inner Task先解鎖、舊caller後清除追蹤的重入空檔，已改為四個相關入口在外層同點收束。兩個private保存／解鎖交易本文逐byte保持，writeNew、eligible、密碼與格式契約不变。[最終四檔差異](../../.build/full-v3-automation-1/audit/A-module-regenerate-and-result-chooser-1/final-product.diff)與[交接](../../.build/full-v3-automation-1/audit/A-module-regenerate-and-result-chooser-1/handoff.md)已讀。

[最終build2](../../.build/full-v3-automation-1/audit/A-module-regenerate-and-result-chooser-1/final-build-result.json)原swift build PID24320／Popen wait0、sourceStable=true；T0核對四檔匹配最終source pins及110198800-byte原始App SHA `4ddc353dd3472d019bd477d79122ad759639b631849d1710619ea12b88501838`。其餘422份輸入沿用基線，只建App；build1的PID21257／wait0保留為收束修正前的中間成果，不替代最終版。證據生成曾因讀錯before.json結構出現TypeError，原失敗已保存，不是產品編譯失敗。沒有合適的不建立NSApp／XPC／Core之既有資料CLI，未造替代測試；這是來源與編譯接受，普通GUI／chooser／實際取消關閉仍未驗證。

21:57 +08的方向回顧：這兩項直接對應P1原生選檔、P2輸出保存重開及P5模組流程，沒有新增方案外功能或驗證框架。C五項產品差異已在A staging核對，停止重合併；候選4與舊67項停止重測。B/C原回合仍terminal/notLoaded，SYSTEM STOP及master256／boundary hold保持。下一個可觀察交付是同一最終App的隔離普通GUI候選，沿用未改元件和自建材料，核對兩個操作及資料保持／取消／正常關閉；本次另准僅封裝和準備，不准啟App、NSApplication、chooser或runtime。前景測試須在候選固定後依使用者避免遊戲干擾的要求另確認時段；完整GUI、P3、P4其餘恢復、其餘P5、P6人類簽署、P7另授安裝／TUN／遊戲與R01–R13均保持未完成。


普通GUI準備已完成，T0已核對[固定入口](../../.build/full-v3-automation-1/runs/ordinary-module-result-20261013T141616Z-95c7a99f/launch-argv.json)與[封裝審查](../../.build/full-v3-automation-1/audit/A-module-regenerate-and-result-chooser-1/T0-gui-preparation-review.json)。同一候選 `candidate-A-module-regenerate-result-chooser-1` 的 signed App SHA為 `4954575a9cf19b1f037adc015d62adecd9540e471a332495c0c5ba2fa09722e9`；修訂後外部package SHA為 `e16a248b8696994be5b50ec8f25a64f2c8a21caa0091b877dccbe305997bc074`，launch紀錄SHA為 `f553bd391e13f6f5ed6b2eb51f353ee7e66265afd0e724959a96470dcc119a54`。五個元件與七份fixture已直接核對bytes／SHA；same argv、App／Agent身分、兩份Core、ScriptWorker、manifest及seal pins保持，data與evidence目錄均為UID501／mode0700、無連結、空目錄。原封裝兩次ad-hoc簽署、deep/strict驗證與五次身分讀取的原wait0回條保持；本次metadata修訂未重建、重簽或啟程式。

T0補入受影響的既有NSSavePanel必要回歸，不能以新OpenPanel通過代替。一次準備範圍包含普通模組採用／配置變更／重新產生與candidate、raw、parameters拒絕保留；既有自建加密結果選取／取消／明確解鎖；由普通工具入口對198-byte自建configuration執行一次官方1.14.2 format，再驗eligible結果的另存取消、保存新檔、既有位置不覆寫與重開身分／完整bytes保持，最後chooser正常Quit。format實際經embedded NativeRuntimeAgent／XPC及NativeToolProcess，檢查既有UID／session／manifest／固定內容；源碼路徑不要求version CLI，也不進B NativeCoreWorker接管。新job、PID及輸出SHA仍UNKNOWN。Core check／apply／run、ScriptWorker、腳本／HTTP／排程／通知、安裝／helper／TUN與系統網路不在範圍。首次失敗保存原件並停止，不重試；資料材料僅用已核實自建fixture。A準備回合已completed／idle，B SYSTEM STOP與C HOLD保持；`runtimeGrant=NOT_GRANTED`，未啟App／Agent／Core／NSApplication／chooser。依專案AGENTS的背景測試規則，待使用者確認方便的前景時段後才執行；本節仍只有源碼、build與準備接受，完整v3及前述未完成項不變。


### FULL-V3 revision 132：一次普通 GUI 路徑輸入失敗與正常退出（2026-10-14）

使用者原訊息 `01a135ec-7211-7401-99d0-b47bf4b51453` 直接批准固定候選一次前景驗證，T0／原A已核對。沿用revision131候選、argv及自建根，10-13 23:47:24只啟App36483一次。普通配置匯入的GoToWindow在工具送出完整路徑後，PathTextField顯示 `/Users/lijt//macos/…/fixture/configuration.jsonc`，遺失「項目」及「代理」，選檔視窗仍開啟，配置未匯入。[首次失敗原件](../../.build/full-v3-automation-1/runs/ordinary-module-result-20261013T141616Z-95c7a99f/evidence/first-unexpected-failure.json)保存期望值、實際AX值及原工具輸出；T0另核對真正type_text參數包含完整中文字。可定位在輸入工具／系統chooser交互，具體原因UNKNOWN；尚未進模組或加密結果handler，不能判定產品功能有缺陷，也不能宣告本次GUI通過。

已依首失敗停止後續案例，沒有重試或第二App。取消選檔後使用原生「結束汐流」及「保存後繼續」，只保存本根新建空白草稿；T0讀回work/config.jsonc為 `{}` 加換行。[原Popen wait](../../.build/full-v3-automation-1/runs/ordinary-module-result-20261013T141616Z-95c7a99f/evidence/original-App-wait.json)與原啟動命令／完整輸出相符：owner36482對App36483的wait於23:59:07回傳0，無deadline或強制訊號。只接受普通正常退出及OS子程序回收；本次沒有具名logical joins回條，仍為UNKNOWN。模組重新產生、加密結果選取／取消／解鎖、format與既有另存回歸等8項必要案例均未完成，最後chooser關閉案例也未走到。format Execute未觸發，沒有tools-jobs或新加密輸出；未執行Agent／Core工具操作，實際OS Agent／Core啟動次數未另觀測，維持UNKNOWN。沒有ScriptWorker、helper、TUN、安裝或系統網路操作。前置Computer Use套件路徑查閱曾有MODULE_NOT_FOUND，原件已保存；成功dynamic import後續接原介面，該錯誤不是安全／審批拒絕，也不是產品測試結果。

10-14 00:13 +08方向回顧：本小時沒有新增可用功能或GUI通過，新增的是上述真實失敗定位與正常退出證據；產品來源、binary及候選未改，既有來源／build接受保持。範圍仍對應P1／P2／P5，沒有增加未要求功能或驗證框架；只執行一次，停止舊套件與無變更重測。工具準備、權限等待及收尾交接耗時偏長，後續只釐清既有GUI操作的中文路徑輸入方式，不因輸入失敗重建產品或擴張取證。B／C已核對仍notLoaded且原回合completed，SYSTEM STOP／master256及boundary hold保持；A已完成[結果交接](../../.build/full-v3-automation-1/runs/ordinary-module-result-20261013T141616Z-95c7a99f/evidence/handoff.md)並idle，T0已核對8項均未驗證及正常退出的證據界線。下一個可觀察交付仍是同候選的必要普通GUI流程；本次一次批准已消耗，未新增啟動授權。完整P1–P5、其餘恢復、P6人類簽署及P7另授安裝／TUN／遊戲／R01–R13保持未完成。下一筆實際回顧預定10-14 01:13 +08。


後續唯讀查核只確認現有工具含type_text／set_value／paste等方法名稱，未取得足以證明Unicode完整輸入的參數與行為說明，不臆測工具僅支援ASCII。已準備[同候選導航式重驗入口](../../.build/full-v3-automation-1/runs/ordinary-module-result-navigation-20261013T163258Z-8c89d89a/launch-argv.json)，SHA `8c816ff0bdd2d16501c10daf83c02560b06194c3d826a29db0df7661cbe93672`；只新增一份metadata及空data／evidence，直接引用原七份fixture，原失敗現場、候選與外部package未改。新record綁定新dataRoot，package內舊dataRoot明示為第一次run的歷史準備欄位，App內身分驗證不放寬。T0已核對同八案例、元件記錄、來源及Core format模板、新存檔位置、UID501／原inode／無連結／mode0700與空目錄。初建0755的準備缺漏已限定三個自建目錄修正，原觀察保留；初次metadata讀取的輸出截斷解析錯誤也保留，不是App失敗。下一次擬從可見原生導覽或ASCII祖先路徑進入/Users/lijt，點入實際「項目」「macos代理」後才使用ASCII子路徑，最終仍須核對含中文完整來源；另存先進evidence資料夾，再填ASCII檔名。導覽與相對路徑行為仍UNVERIFIED；一個App、至多一次format、首失敗停止及全部八案例不變。A已停止，`runtimeGrant=NOT_GRANTED`，沒有新App／GUI／runtime；待使用者新的單次前景批准。本段為準備更新，不重置00:13／01:13方向回顧時點。


### FULL-V3 revision 133：導航式 GUI 部分進展、原文輸入失敗與正常退出（2026-10-14）

使用者原訊息 `01a137b5-c1f8-70e0-863c-d0d3df480fe8` 直接批准固定導航入口一次，T0／原 A 已核實。[同候選結果交接](../../.build/full-v3-automation-1/runs/ordinary-module-result-navigation-20261013T163258Z-8c89d89a/evidence/handoff.md)與[八項結構化結果](../../.build/full-v3-automation-1/runs/ordinary-module-result-navigation-20261013T163258Z-8c89d89a/evidence/runtime-result.json)已保存；T0 已核對必要原始操作、首次失敗、原啟動命令及完整 wait 輸出。App／來源未改，準備 record 的歷史 `NOT_GRANTED` 及既定 SHA 保持，不以此覆寫本次另存的人類批准。

- **限定接受：** 原生祖先／可見「項目」「macos代理」／ASCII 子路徑成功選取原完整中文 fixture URL；配置副本匯入、本地模組採用／啟用、原生表單 `log.level info → debug` 與普通重新產生已走通。T0 另讀回已保存的[199-byte配置](../../.build/full-v3-automation-1/runs/ordinary-module-result-navigation-20261013T163258Z-8c89d89a/data/documents/95AFC887-5D1E-44E4-8E5C-A4A2F941DAC8/work/config.jsonc)及[revision metadata](../../.build/full-v3-automation-1/runs/ordinary-module-result-navigation-20261013T163258Z-8c89d89a/data/documents/95AFC887-5D1E-44E4-8E5C-A4A2F941DAC8/revisions/9025B51A-E067-4BF1-837C-3659DDABE717/metadata.json)：debug、啟用模組、原來源版本 `88487e17d2a0`、拒絕規則 overlay 與合成確認均保留。未採用候選的重新產生拒絕與可見輸入保留有[GUI原始回讀](../../.build/full-v3-automation-1/runs/ordinary-module-result-navigation-20261013T163258Z-8c89d89a/evidence/gui-operation-receipts.json)；隱藏完整 bytes 的一致性未因此驗證。
- **未通過：** `module-regenerate` 的原文輸入前提失敗。[首次失敗原件](../../.build/full-v3-automation-1/runs/ordinary-module-result-navigation-20261013T163258Z-8c89d89a/evidence/first-unexpected-failure.json)及實際工具參數均確認送出完整 ASCII 多行文字，但原生欄位遺失 `!`、`;`、`:`、方括號、逗號及大括號。首次回讀末尾只見 `#`；後續 Quit 畫面中註解出現，標點仍缺失。原失敗不改寫；根因 UNKNOWN，不能推定 App parser 或 regeneration guard 缺陷。原文拒絕操作、參數保護與其餘七项均未完成；首次失敗後未重打、換工具或重試。
- **未執行／未驗證：** 既有加密結果選取／取消／解鎖、format與eligible保存、另存取消／新檔、既有目標拒絕覆寫、新結果重開、最後chooser正常Quit。format Execute為0，沒有tools-jobs或新加密輸出；失敗後一般Quit不能抵充最後chooser案例。

只啟 App61158 一次，08:06:17開始、08:36:55由原 Popen owner61157 的 `child.wait()` 返回0；[原wait](../../.build/full-v3-automation-1/runs/ordinary-module-result-navigation-20261013T163258Z-8c89d89a/evidence/original-App-wait.json)與原工具完整輸出相符，無deadline／強制訊號／替代wait。Quit的「保存後繼續」被未採用原文的保存保護拒絕，已保存[原始回條](../../.build/full-v3-automation-1/runs/ordinary-module-result-navigation-20261013T163258Z-8c89d89a/evidence/quit-save-refusal.json)；其後只捨棄本次未採用測試草稿並正常退出。chooser protected-operation、catalog／reader／FD／callback logical joins與實際OS Agent／Core啟動普查仍UNKNOWN，不以App wait0或UI收束文字補成通過。原七份fixture及舊失敗保持；未執行core check／apply／run／version、ScriptWorker、HTTP／排程／通知、helper／安裝／TUN、系統網路或私鑰操作。

10-14 08:51 +08方向回顧：新增可用成果限於上述普通GUI子流程及已保存資料，沒有新的完整交付版；仍遵循7.1c的P1–P5→P6使用者簽署→P7另授安裝／TUN／遊戲／R01–R13。未新增方案外功能、來源改動或通用框架。一次前景App約30分38秒仍在第一大案例因輸入前提停止，逐步導航與收束成本偏高；停止重播已接受子流程及擴大取證，下一步先釐清已有文字輸入介面的完整傳遞條件，再準備剩餘必要GUI，不因工具輸入失真修改產品或降低判準。B／C本時點仍notLoaded且原回合completed，SYSTEM STOP／master256及boundary hold保持。此單次授權已消耗，不授權另開App或替代輸入試驗；完整GUI、P3、P4其餘故障恢復、其餘P5、P6／P7仍未完成。下一筆方向回顧預定10-14 09:51 +08。

### FULL-V3 revision 134：文字輸入契約的唯讀查核（2026-10-14）

本輪沿用原 T1-A，只讀已有公開工具說明、公開套件位置與 revision 133 的回條，沒有新的 App／GUI／剪貼板／文字輸入操作。T0 直接核對的[首次失敗](../../.build/full-v3-automation-1/runs/ordinary-module-result-navigation-20261013T163258Z-8c89d89a/evidence/first-unexpected-failure.json)第6–24行顯示：實際 request 文字等於完整 expectedText，工具 `isError=false`，但 observedText 不相等；[後續 Quit 回讀](../../.build/full-v3-automation-1/runs/ordinary-module-result-navigation-20261013T163258Z-8c89d89a/evidence/quit-save-refusal.json)第32、37行顯示末尾註解後來出現，標點仍缺失。這只支持回讀時點可能影響所見內容及持續的輸入結果失真；不證明工具使用按鍵模擬、不證明 Unicode／ASCII 限制，也不證明 App parser 或 regeneration guard 有缺陷。原件保持，不把稍後觀察回填第一次回條。

目前暴露的 `node_repl` 說明沒有 `sky.type_text` 的 literal Unicode／標點／多行或完成時點契約。已知公開依賴位置 `/Users/lijt/.cache/codex-runtimes/codex-primary-runtime/dependencies/node/node_modules/@oai/sky` 不存在；這只說明該位置無可讀套件，不代表整個工具未安裝。T0 對 OpenAI 官方網域的精確名稱查詢 `"@oai/sky" "type_text"` 無結果，不能據此斷言其他位置沒有文件。未找到可核實的 `set_value`／`paste` 公開參數及行為契約；方法名稱、AX settable 標記與成功回傳不構成完整傳遞證據。根因與可用的 literal 輸入方法均為 **UNKNOWN**。

下一個有用前提是取得可核實的公開輸入介面契約，或確定由使用者在另授前景時段完成原文輸入；此處只是可選後續方向，沒有選定／執行新方法或新增 runtime 授權。契約取得後仍須在原生欄位完整回讀成功，才可繼續原文／參數保護及其餘必要 GUI。停止無新線索的套件搜尋，不猜參數、不造工具、不擴大來源或重播已接受流程。本輪不修改產品、候選、fixture 或前輪交接；八項結果仍是第一項 FAIL、其餘七項 NOT_EXECUTED／UNVERIFIED，format 0，完整 v3 及 P6／P7 未完成。08:51 的方向回顧與下一筆09:51預定保持，本段不是另一次按時回顧。

### FULL-V3 revision 135：全自動輸入契約與最小重驗準備（2026-10-14）

使用者直接回答「只接受自動輸入」後，人工貼上方案停止；不要求使用者輸入原文或測試密碼。這是驗證方式的決定，並非新的前景執行授權。T0 透過一次公開 `mcp__cua_repl.js` 的 `await cua.getState()` 取得工具當輪正式說明與能力清單，沒有選取視窗、輸入文字、使用剪貼板或啟動 App。正式 macOS API 提供 `setValue(elementIndex: number, value: string): Promise<void>` 與 `getAXState(...)`；後續可用 fresh AX 索引設定既有 settable 欄位並立即核對完整值，還須依原案例驗證產品實際狀態。工具文件不等於 literal Unicode／標點／多行及 SwiftUI binding 已實測成功；revision 133 原失敗及其 UNKNOWN 根因保持。

同一工具文件明示：macOS `getApp` 在 App 未執行時可能自行背景啟動。新入口須先由固定 argv／隔離資料根的原 Popen owner 啟動一次並核對原程序身分，再綁定同一候選；不能用 `getApp` 作啟動入口、啟動第二 App 或使用預設資料根。GUI 操作使用受支援 Cua；不回退到舊 `sky.type_text`、猜測參數、剪貼板或人工輸入。第一次實際欄位不一致或其他意外失敗即保留原回條並停止後續案例，不盲試替代方法。

已停止直接複製舊文件庫：保存的 `current-ready.json` 綁定 device 16777229／inode 10828251，原 `current.json` 實際身分一致；[WorkspaceStore.swift](../../.build/full-v3-automation-1/staging/Sources/XiliuNativeDocument/WorkspaceStore.swift)第605–617行要求保存標記與 current 檔案為同一物件，[SafeFileIO.swift](../../.build/full-v3-automation-1/staging/Sources/XiliuNativeDocument/SafeFileIO.swift)第17行明確比較 device／inode。一般複製的新 inode 不能符合，不能修改 metadata 或弱化保護。原文件、歷史 owner、Logbook 與全部回條保持，不另開 portable／恢復支線。改由同一固定候選與原七份 fixture，在新空白隔離資料根透過普通 GUI 做剩餘案例必要初始化；已接受的採用／配置／重新產生只作 setup，不重新計作成果，不重播 candidate-refusal。正式續驗仍包含原文／參數保護及其餘七項；原八項 FAIL／NOT_EXECUTED 保持歷史結果。固定全自動入口已完成 T0 準備核對，等待使用者新一次前景批准；現在不啟 App／Agent／Core，原單次批准均已消耗。

10-14 10:12 +08準備核對完成：同一 T1-A 已交付[全自動固定入口](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-20261014T020210Z-7235ccec/launch-argv.json)與[簡短操作交接](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-20261014T020210Z-7235ccec/handoff.md)，record SHA-256為 `ed6e029d6d26cfe947f0f9720f8cc9d12ca38a58c44ea8fdbaecbb1d53317398`。T0 已直接讀回最終欄位：新run／data／evidence均UID501、0700且非連結，data／evidence為空；固定argv、新結果路徑、原七份fixture與其provenance／外部package／舊record已核對，沒有新bundle、資料庫複製或產品修改。App候選沿用既有固定身分，本次沒有重新hash整個binary／bundle；執行前仍須按record核對精確程序與檔案身分。所有文字使用已公布的setValue API；自建無秘密DOMAIN參數先由既有顯示值按鈕讀回完整baseline，再設定pending-owned.invalid並完整比對，不以密碼遮罩長度代替bytes。僅剩原文／參數保護及原其餘七項，必要setup不再計新成果；official1.14.2 format最多一次且writeCopy=false。首次意外失敗只容許原App正常Quit收尾，不能抵充最後chooser案例；原Popen／wait與各owner收束證據仍分別要求。NOT_GRANTED與零執行保持，原第一項FAIL／其餘七項NOT_EXECUTED／format 0未改。舊Unexpected token W已明列歷史來源；本次組字SyntaxError在任何寫入／執行前發生並修正，原錯誤保留。此為準備完成，不是GUI通過、可用首版或完整v3完成。

10-14 09:49 +08方向回顧：已對照主方案7.1c並核對B／C權威狀態（兩者notLoaded、原回合completed；SYSTEM STOP／master256及boundary hold保持），A仍執行已收窄的準備。新增證據是公開自動輸入契約及不能直接複製的具體身分限制，沒有新增可用產品版本或GUI通過項。產品範圍與P1–P5→P6使用者簽署→P7另授安裝／TUN／遊戲／R01–R13不變；沒有方案外功能、產品修改、新框架或runtime重測。唯讀診斷／協調準備耗時偏高，已停止無線索搜尋、人工方案及文件庫複製設計，下一個可觀察交付只是一個可審查的全自動固定入口，之後才另取前景時段批准並驗必要剩餘案例。現有每小時回顧排程仍ACTIVE；下一筆回顧預定10-14 10:49 +08，不因本次準備把完整v3、P3、其餘P4／P5或P6／P7標為完成。

### FULL-V3 revision 136：全自動 GUI 在工具前置停止（2026-10-14）

2026-10-14 10:26:55 +08 T0 核對保存：使用者直接回答「現在批准一次全自動前景驗收」，T0 已將這次具體批准派給原 T1-A；授權包含同一固定 App、新隔離資料根、全自動 setValue、必要 setup 後的原文／參數及其餘七項、format 最多一次、首次意外失敗即停止。這份授權沒有啟動 App：原 T1-A 回合 `01a13830-d657-77d3-9318-7567d09ef881` 已 completed，回報當輪未提供 `mcp__cua_repl.js`，無法先取得受支援正式文件；已按前置規則停止。本次嘗試結束，不轉由 T0、舊 sky、人工或新對話執行，也不自動重試。

T0 已讀回[前置未通過回條](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-20261014T020210Z-7235ccec/evidence/cua-prelaunch-unavailable.json)，SHA-256 `43e2878559647398b925188b95d0b79611577603630da3905622b4b2b90b55cc`；原[準備 record](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-20261014T020210Z-7235ccec/launch-argv.json) SHA 仍為 `ed6e029d6d26cfe947f0f9720f8cc9d12ca38a58c44ea8fdbaecbb1d53317398`。新 data 仍為空，evidence 只有此前置回條；AppStarts／GUIInputs／formatExecutions／clipboardOperations 均記錄 0，未建立 Popen／原 child wait，正常 Quit 為不適用。新八項全為 NOT_EXECUTED／UNVERIFIED；這是工具前置未通過，不是新的 App 產品 FAIL。revision133的第一項 FAIL／其餘七項未執行及所有原件保持。

證據限制：原回條的 `originalPublicRegistryOutput.publicToolRegistryMatches=0` 是 T1 寫入的可用工具聲明；T0 所讀的受支援回合紀錄沒有對應原始 registry 查詢輸出，因此不能把這個 0 提升為獨立核實的系統查詢結果。可直接核對的是 T1 的工具缺失回報、只有回條寫入的原命令、terminal 狀態及空白資料根。T0 先前能讀到 Cua 正式介面，不能據此推定另一對話也已載入。兩對話工具載入差異的具體原因與修復方式均為 UNKNOWN，沒有宣稱外掛全域未安裝。

T0 依 plugin-management 技能做了一次公開目錄的唯讀查詢 `unified-computer-use`；返回五個不相關項目，沒有取得可用的本機對話載入診斷。搜尋結果不全面，不能據此斷言外掛不存在；沒有建議或安裝替代外掛、改權限或配置。停止無線索搜尋。下一個具體前提是原 T1-A 確實取得受支援 Cua 及正式文件；取得前不重啟此 GUI 嘗試。B SYSTEM STOP／C HOLD／child0 保持；完整 v3、可用首版、其餘 P1–P5、P6 使用者簽署與 P7 另授安裝／TUN 仍未完成。09:49 方向回顧及下一筆10:49預定保持，本段不補記為另一輪按時回顧。

工具判定補充：T0 當輪實際 `functions.ALL_TOOLS` 匹配同樣為空，但獨立 `mcp__cua_repl.js` 的 `await cua.rewriteDocumentation()` 成功返回正式 API，全程沒有選取 App、取得視窗狀態或輸入。原 T1-A 已另行完成唯讀[工具釐清回條](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-20261014T020210Z-7235ccec/evidence/tool-availability-clarification.json)，SHA `0079834943cf3f81a30e74bf9991973fd44e586797162887482aa1e4be0b0d9f`：其當輪直接工具宣告只有 functions／clock／collaboration，沒有 Cua；這一點明列為模型可用工具聲明，與巢狀清單結果分開。兩個對話均由受支援 read_thread 回報 kind=codex／host=local；仍不能據此確定差異原因。T1 本輪 Cua／App／GUI 呼叫均為0，舊回條與準備record未改。官方 [Computer Use 說明](https://learn.chatgpt.com/docs/computer-use)區分外掛啟用、系統權限及 App 授權，沒有提供這兩個既有對話差異的直接解答。

### FULL-V3 revision 137：T0 全自動針對性 GUI 驗收入口（2026-10-14）

專案現行規則允許 T0 管理、設計與針對性驗收。T0 已核實本對話可直接取得 Cua 正式 API，因此提出由 T0 執行同一組限定 GUI 驗收；T1-A 的產品實作所有權、B SYSTEM STOP／C HOLD／child0保持。這是新提議，前一份明確指定 T1-A 的一次前景批准不自動轉移，原嘗試仍已結束。

已建立[固定 launch record](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-t0-20261014T024143Z-c75850f1/launch-argv.json)、[靜態核對回條](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-t0-20261014T024143Z-c75850f1/preparation-readback.json)及[操作交接](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-t0-20261014T024143Z-c75850f1/handoff.md)。record SHA-256為 `81a4979b389f32cff276c99e3903f8d0dc3da65c1fa23565a29283843720059b`；新run／data／evidence為UID501、0700、非連結，data／evidence為空。只核對本次會用的App／Agent／Core142三個執行檔，其bytes／SHA256／CDHash／identifier／designated requirement全與固定候選匹配；原七fixture、provenance與package九件材料的bytes／SHA亦匹配。沒有重建、重新簽署或更動產品／fixture，沒有重新hash整個bundle、inactive Core141或ScriptWorker。

案例內容與原文／參數保護加其餘七項保持完全相同，必要GUI初始化只作前提；所有文字沿用setValue、fresh完整AX索引及逐字讀回，無文字正規化、typing／paste／clipboard／人工fallback。DOMAIN顯示值只用於自建無秘密fixture，真密碼仍保持遮罩證據限制。一次原Popen啟App，正常Quit後由同一child.wait取得原回條；綁定getApp前必須確認原程序仍存活且身分相符。最多一次official1.14.2 format且writeCopy=false；首次意外失敗停止所有後續案例，僅原App正常收尾，不能抵充最後chooser案例。

本入口 runtimeGrant／approvalStatus=NOT_GRANTED、App／GUIInput／Agent／Core執行0。Cua只呼叫文件方法，沒有做輸入保真實測；GUI、owner joins及runtime身分驗收仍未驗證。所有舊失敗與停止回條保留。下一步只待使用者就T0新入口及前景時段明確批准；完整v3、可用首版及P6／P7不因此完成。09:49方向回顧及10:49下一筆預定保持。

### FULL-V3 revision 138：每小時方向回顧與待批准入口（2026-10-14）

10-14 10:50 +08 T0 已對照主方案7.1c的範圍、順序與完成條件，並重新取得A／B／C權威狀態：A的工具釐清回合已completed／idle；B為notLoaded且原回合completed，SYSTEM STOP與原安全攔截未解除；C為notLoaded且原回合completed，master256／boundary review hold保持。沒有喚醒、派修或執行凍結工作。完整C01–C16、O01–O07、必要F及R01–R13不變，P1–P5隔離功能與驗證仍先於P6使用者簽署及P7另授安裝／TUN／遊戲。

上一回顧以來的實際成果是：全自動輸入公開契約與工具清單判定已釐清，T1-A一次嘗試於啟動前停止，T0已備妥並核對revision137固定入口。沒有新產品功能、build、GUI通過項或可用首版。新record仍為 `81a4979b389f32cff276c99e3903f8d0dc3da65c1fa23565a29283843720059b`，新data／evidence空、NOT_GRANTED；既有前景確認尚無直接使用者回覆，目標自動續行不當作批准。原單次失敗、工具前置停止及八項未執行保持。

方向判斷：未新增方案外功能或測試框架，也未重測已接受worker／核心流程；但工具判定、交接與重複準備的時間成本偏高，對可用產品的直接推進仍不足。修正方向已落在現有T0可執行入口：不再建新候選／入口、無線索找工具或改配置；獲得對應前景批准後只驗既定必要案例，首個意外失敗即停並保留證據。沒有具體新變更或失敗依據，不擴展驗證範圍或改驗收分母。P3、P4真crash／其餘恢復、P5其餘GUI及P6／P7仍未完成。

本次實際回顧時間為10-14 10:50 +08，下一筆預定10-14 11:50 +08。既有每小時回顧排程保持，原缺按時回顧的歷史不補記為完成。

### FULL-V3 revision 139：T0 前景批准後於程序查詢前置停止（2026-10-14）

使用者已直接回覆「批准 T0 現在執行一次前景驗收」，適用 revision137 的固定候選、隔離資料根與八項案例。T0 已取得 Cua 正式文件，重新核對固定 record、三執行檔及九件原測試材料；各項匹配。隨後 T0 額外加入的 `/bin/ps -axo pid=,comm=` 查詢於既有沙盒回傳 `PermissionError: [Errno 1] Operation not permitted: '/bin/ps'`（原 exec chunk `20cf8c`，exit1），觸發首個意外失敗停止。這項額外程序盤點不是既定 GUI 前提所必需，屬 T0 操作安排造成的前置阻礙，不能記成產品功能失敗；亦不是 automatic approval review 拒絕。

App 原 Popen 尚未建立，App／GUI輸入／Agent／Core／format均為0，data仍空；沒有可正常 Quit 的測試 App，未創造替代 wait 或退出成功回條。八項案例均 NOT_EXECUTED／UNVERIFIED，無新增GUI通過項。原始錯誤、直接授權與實際執行狀態保存於[失敗回條](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-t0-20261014T024143Z-c75850f1/evidence/first-unexpected-failure.json)及[本次結果](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-t0-20261014T024143Z-c75850f1/evidence/runtime-result.json)。固定launch record保留原準備狀態与SHA，不覆寫舊授權／失敗歷史；本次新批准以上述回條為準。

本次嘗試已停止，未重試、切換權限、啟動替代App、建立新候選或恢復任何Worker。後續若另獲批准，沿用既有入口與原Popen owner存活確認，不再附加此程序盤點。B SYSTEM STOP、C HOLD及完整P1–P7未完成邊界保持；10:50方向回顧與11:50下一筆預定不變。

### FULL-V3 revision 140：一次普通 App 啟動與 Cua 狀態守門停止（2026-10-14）

使用者再次直接批准「批准修正後的一次前景驗收」。T0 沿用 revision137 同一候選及仍空的 data，保留 revision139 的原始失敗；不再呼叫 /bin/ps。唯一原 Popen 於11:25:11 +08啟動 App PID80368（owner80367），固定App SHA匹配，綁定前原wait session仍在執行。Cua已取得普通總覽，但第一次點擊「匯入副本」時回傳 `The user changed … Re-query the latest state with get_app_state before sending more actions.`；重新讀取僅供收尾，畫面仍為原總覽，未見選檔視窗。此為工具狀態守門，不據此判定使用者曾操作、執行檔改動或產品缺陷；具體觸發原因 UNKNOWN。

依首個意外失敗條件停止八項後續案例，只用原App正常Quit。App出現未保存變更提示後，捨棄本次自動建立的空白草稿；同一child.wait於11:26:12 +08回傳0，無強制signal、替代owner或第二App。App1、文字輸入0、format0，八項NOT_EXECUTED／UNVERIFIED；正常退出不抵充功能案例、最後chooser或logical owner／FD／protected-operation joins。Agent啟動次數未直接量測，保留UNKNOWN；未要求Core執行／腳本／系統網路操作。

[本次原始工具回條](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-t0-20261014T024143Z-c75850f1/evidence/gui-first-unexpected-failure.json)、[原App wait](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-t0-20261014T024143Z-c75850f1/evidence/original-App-wait.json)與[GUI結果](../../.build/full-v3-automation-1/runs/ordinary-module-result-auto-value-t0-20261014T024143Z-c75850f1/evidence/gui-runtime-result.json)已保存。原stdout／stderr均空；本run保留的Logbook有17筆事件，但多為freeTextOmitted／unknown，未用來補齊缺失的回收證據。隔離data已產生本次日誌及自建空白文件lock，不再稱空根。沒有重試、修改產品或建立新候選；本次批准已依停止條件結束，完整v3仍未完成。

11:34前的有界唯讀查核補充：已讀取本機Computer Use插件指向的正式包裝程式及[官方說明](https://learn.chatgpt.com/docs/computer-use)。本機 `@oai/cua/.../tinysky_alt/create_tinysky_alt.js` 的macOS getApp實際呼叫 `get_app_state` 且 `disableDiff=true`，`bind_mac_app.js` 的getAXState亦走同一狀態介面；因此「首次getApp沒有讀取最新畫面」這個假設不成立，不能把多加一次讀取宣稱為已證實修復。工具包裝層另有userIntervened／permissionsNotGranted等不同錯誤類型，但本次原回條沒有錯誤碼，不能自行補認為特定類型。官方頁面及精確詞搜尋未提供這則訊息的觸發判準；未擴展到原生二進位分析、工具執行或配置修改。已詢問使用者當時是否手動操作汐流，僅協助判讀，不構成重試授權。原FAIL／UNKNOWN與App已退出的狀態保持。

#### 10-14 11:50 +08 T0 每小時方向回顧

對照主方案7.1c及10月10日回顧：本小時沒有新增可用產品功能或GUI通過項。新增事實為revision139前置查詢失敗、revision140一次普通App啟動及正常退出；八項必要案例仍未執行，不能將wait0或工具查核算成產品交付。既有已接受成果與全部未完成能力保持；P1–P5隔離功能／驗證先於P6使用者簽署與P7另授安裝／TUN／遊戲，完整C／O／F及R01–R13不縮減。

未新增方案外功能、產品設計或測試框架；但產品推進仍被工具前置與反覆準備佔用。額外ps查詢是T0造成的非必要驗證成本，已停止該檢查；Cua首次點擊守門的具體原因仍UNKNOWN，不能假定再讀一次即可修復。停止無新線索的工具搜尋、重複取證與文件追加；保留原失敗，不重測已接受worker／核心流程。

本次權威狀態仍為A idle／completed、B與C notLoaded／completed；B SYSTEM STOP及C review hold未解除。原App已退出，完整目標blocked；關於當時是否手動操作的問題尚待回覆，沒有新前景重試授權。本輪未喚醒Worker或操作GUI。下一個可觀察交付仍是另獲直接批准後的既定八項普通GUI結果，最小驗證維持原流程、精確文字回讀、最多一次format及原owner收尾；無法執行者保留未驗證，P6／P7延後。上述阻礙已通知使用者，本心跳不重複提醒。下一筆預定10-14 12:50 +08。

使用者補充（10-14 11:52 +08）：對11:25左右是否手動操作汐流的問題，使用者明確回覆「沒有手動操作汐流」（question item `call_ee09694547e44dffa0891ec0cf451b01/0`）。此為使用者直接提供的事實陳述，已解除上一回顧的「待此問題回覆」；不再以使用者手動操作汐流作為原因解釋。工具原訊息與本次FAIL完整保留，具體觸發機制仍UNKNOWN，不能據此宣稱工具缺陷或產品已修復。本回覆不構成新前景驗收批准，未重啟App、重試GUI或新增測試。

### FULL-V3 revision 141：首個匯入點擊的單次狀態刷新提議（2026-10-14）

使用者已表示11:25時沒有手動操作汐流，原工具觸發原因仍UNKNOWN。依工具原訊息明確要求重新讀取狀態，T0提出下一次驗收的限定操作調整：首個匯入點擊前在同一Cua呼叫內讀取完整AX、定位按鈕並點擊；若只有這一步回傳同一狀態變動提示，保存原訊息，刷新一次，且僅在同一原App仍為未變更初始總覽、沒有chooser／sheet或已輸入內容時，重試該點擊一次。再次守門、任何其他錯誤、輸入差異或產品失敗立即停止後續案例。例外不適用任何文字輸入或八項正式案例；不改產品驗收標準，不改寫revision140失敗。這是待批准的操作條件提議，不宣稱已修復工具。

已備妥[新固定入口](../../.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/launch-argv.json)及[簡短交接](../../.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/handoff.md)，record SHA為 `1cb3953c13fb55e26744f55f3a6f58d526efb0018c74bff1ed632fbb6ef7a218`。沿用同一候選、原始fixture與八項完整案例；原入口資料已產生日誌，故新建空data／evidence，未複製或改寫舊資料。僅建立入口JSON與交接，沒有新候選、runner或測試框架；原App／Agent／Core固定pins沿用來源紀錄，本次準備不重hash整包或重跑測試。一次原Popen／wait、全自動setValue、最多一次format、正常Quit及全部受保護邊界保持。

本入口runtimeGrant=NOT_GRANTED，App／GUI／Agent／Core執行0，data／evidence空。開始前須使用者直接批准新前景執行及上述唯一狀態刷新例外；這個確認來自前次「首個意外即停止」的明確約定及已結束的單次授權。B SYSTEM STOP、C HOLD及完整v3未完成狀態保持。

### FULL-V3 revision 142：參數撤回失敗，原 App 收尾未完成（2026-10-14）

使用者直接批准「批准這次驗收及單次刷新例外」。12:19:27 +08原Popen owner85372啟動唯一App PID85378；launch record及App／Agent／Core142與原九件材料pins匹配。首次匯入成功，狀態守門及刷新重試均為0。GUI已顯示原configuration副本載入、無腳本模組採用／啟用、log.level debug、重新產生、預覽確認與已保存，僅屬必要初始化，不記成新驗收成果。

固定setValue共兩次。原文全部標點及末尾換行完整回讀，重新產生後文字保留，撤回後原文基線亦相符。DOMAIN輸入前完整顯示owned.invalid，輸入後及重新產生後均為pending-owned.invalid。但12:27:59 +08按「放棄這次輸入」後，新完整AX仍為pending-owned.invalid，未回復owned.invalid；工具原回條為 `Parameter restoration mismatch; STOP`。依首個非預期失敗條件立即停止後續案例，不重試、不改焦點或輸入方法。參數拒絕文字與原文案例後殘留提示相同，不能僅憑提示存在證明參數拒絕曾新觸發。

八項判定：module-regenerate未通過；existing-result-open-panel、format-eligible-save-panel、save-panel-cancel、save-panel-new-file、existing-target-refusal、new-result-unlock及last-chooser-normal-quit全為未執行／未驗證。App Popen1、setValue2、format0，無人工／typing／paste／clipboard；Agent啟動次數UNKNOWN，沒有要求Core／ScriptWorker或系統網路執行。

12:28:30 +08只對既有Cua binding送出正常Quit，工具回報 `Computer Use server error -10005: App quit`。原session87462的同一child.wait截至保存仍未返回，原wait回條不存在。針對此具體收尾差異，以正式權限流程唯讀且只查原85372／85378兩PID：兩者仍在，App的PPID與執行檔符合原啟動者。這不是全機盤點或替代wait；未發signal、kill、啟動第二App或退出後rebind。**原App尚未確認退出，owner／reader／FD／protected-operation joins未驗證**，保留原session。失敗收尾不能抵充最後chooser案例。

Cua未暴露綁定PID；雖按精確候選路徑選App且原child仍活，UI對原PID仍缺直接證據。本輪原data唯讀盤點只见初始Logbook／locks，未見獨立配置保存證據；GUI「已保存」只能保留為畫面觀察。以上缺口不補成成功，不推定使用者介入或其他App遭操作；目前沒有新增整項GUI通過。

限定源碼查核：NativeAppModules.discardInputs()會重設draftParameters；NativeTextInput.updateNSView只在currentEditor()==nil時回寫控制項，而失敗AX顯示DOMAIN仍持有焦點。這支持「編輯中欄位未反映撤回」假設，但runtime model／delegate未直接觀察，根因仍UNKNOWN。產品源碼、固定bundle及fixture均未修改，無新build或測試。首次證據序列化在寫入前遇Non-UTF-8語法錯誤，保留於結果回條；之後以結構化patch保存。一次README編輯編排亦於工具呼叫前因root未定義停止，未寫入文件，改為明確絕對路徑。

證據：[首個失敗及AX節錄](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence/gui-first-unexpected-failure.json)、[原App啟動](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence/original-App-start.json)、[正常Quit／wait待結](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence/normal-quit-pending.json)、[八項結果](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence/gui-runtime-result.json)、[源碼及資料盤點](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence/bounded-source-review.json)。非Git，README事前備份已核對，位於.backups/full-function-replan-20261009T011018Z/revision-142/README-before-parameter-discard-stop.md。

本次測試依停止條件結束；原程序收尾仍未完成，不能自動重啟GUI、換候選或改斷言。舊失敗、B SYSTEM STOP／C HOLD及P1–P7未完成邊界保持，未喚醒Worker，未操作私鑰、helper、TUN、proxy、DNS或路由。11:50方向回顧與12:50下一筆預定保持。

### FULL-V3 revision 143：停測後唯讀定位與原 PID 收尾受阻（2026-10-14）

12:50:03 +08已按小時回顧主方案7.1c、現有成果及分工。完整C01–C16／O01–O07／功能矩陣／R01–R13保持，仍依P1–P5完整隔離功能驗證、P6使用者簽署、P7另授安裝及TUN順序。新GUI的第一項FAIL及其餘七項未執行不計通過。現階段主要缺口是普通GUI、程序身分對應與未完成的功能驗收，沒有理由新增工具框架、擴充功能或重跑已接受的背景案例。下一筆方向回顧預定13:50 +08。

停測後的源碼查核確認：普通啟動會採用明確的`--native-data-root`；成功保存會在該root發布`documents.json`；Quit callback會先記錄請求，再進入非同步收尾。原root僅見startup資料，因此仍不能把先前Cua的「已保存／App quit」畫面與原Popen PID直接連結。12:44:57 +08對原PID85378做一次1秒唯讀sample，795次主執行緒取樣均在AppKit事件迴圈；沒有觀察到同步主執行緒卡於產品join，但非同步Task狀態及Quit是否送達原PID仍UNKNOWN。限定runningboardd／lsd及此candidate identifier、12:19:20–12:29:00的生命週期日誌查詢回傳空陣列；這不證明沒有第二個instance，不擴大搜索或讀取個人預設App資料。

12:52:05 +08使用者另批准「批准僅原 PID 的正常收尾」，只允許System Events定位原PID、點擊其「結束汐流」、必要時捨棄本輪自建草稿，並由原child.wait收取結果。執行前及12:54再次核對85378的PPID85372、精確candidate執行檔、argv與本輪隔離root匹配。讀取該PID自己的選單時，macOS回報`System Events發生錯誤：osascript不允許輔助取用。 (-25211)`。**這是macOS輔助使用拒絕；退出選單尚未點擊，未捨棄草稿，原App收尾未完成。** 已停止本次路徑，未重試、未更改權限、未換工具、未重啟App或強制終止。原session87462的同一child.wait於12:55仍待結，沒有原wait回條；owner／reader／FD／protected-operation joins保持未驗證。

T0已核對三檔實際源碼hash與revision142回條一致。`NativeAction.invoke`直接呼叫action，沒有主動結束文字編輯；`NativeTextInput.updateNSView`在currentEditor存在時略過model回写；模組discard會重設draftParameters且保留既有failure文字。這支持撤回畫面同步缺口的源碼假設，不證明此次AX設值曾觸發delegate、model已更新，或先前Cua與原PID相同。既有T1-A僅被指派三檔唯讀診斷，不做實作、編譯、App／GUI／程序操作；B SYSTEM STOP與C HOLD未喚醒。本節保存時T1-A審查仍在進行，不預寫結論。

新增證據均位於[本輪evidence](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence)：`post-stop-source-review.json`、`original-App-after-quit.sample.txt`、`original-App-after-quit-analysis.json`、`candidate-lifecycle-log.json`及其receipt、`pid-specific-cleanup-precheck.json`、`pid-specific-cleanup-menu-read.json`、`pid-specific-cleanup-blocked.json`。原revision142失敗與pending回條保持原樣；新收尾失敗另存，不覆盖或補成正常exit。README修改前備份已核對，位於`.backups/full-function-replan-20261009T011018Z/revision-143/README-before-post-stop-review.md`，SHA-256為`5a46e396132b5d92df65050baff1ece3f2c86bddc9788ddbb488c8c534f49ac4`。非Git，未初始化或建立commit；本次沒有產品／bundle／fixture修改、新build、功能測試、私鑰或系統網路操作。

### FULL-V3 revision 144：明確撤回同步修正已編譯，行為待驗（2026-10-14）

13:10 +08 T0依7.1c既有實作與持續派工授權，將T1-A的三檔唯讀包更新為局部產品修正與編譯。判定依據是實際源碼與[Apple currentEditor文件](https://developer.apple.com/documentation/appkit/nscontrol/currenteditor%28%29)：若撤回發布model值時欄位仍持有field editor，現有guard會略過畫面更新。這個條件性源碼缺口足以修正明確撤回的語意，但不是revision142的runtime根因證明；AX是否送達delegate、model當時值、UI與原PID對應仍UNKNOWN。

核准設計只含`Controls.swift`、`NativeAppModules.swift`、`NativeModulesView.swift`：NativeTextInput增加明示且選用的內部重設世代，只有該值改變才對自己的文字欄位abortEditing後同步model。模組在明確discard完成模型撤回時更新世代，參數欄位接此token；一般輸入不變，無關publication不得打斷選取或IME組字。撤回清除該次未採用輸入的殘留failure提示；不改全域NativeAction、不改keyWindow、不以每次text差異強制reset。依[Apple abortEditing文件](https://developer.apple.com/documentation/appkit/nscontrol/abortediting%28%29)，明確abort會捨棄編輯且不發送controlTextDidEndEditing；仍須檢查舊callback不會把撤回前內容寫回。公開契約、既有初始化用法、DB schema及其他欄位不變。官方查核回條見[apple-field-editor-source-review.json](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence/apple-field-editor-source-review.json)。

T1-A為本包唯一staging writer，已核對revision142三檔pins、另存before備份，完成指定三檔修改。13:16:29–13:17:57 +08以既有SwiftPM流程編譯XiliuApp及相依NativeUI，原build PID89762的Popen.wait返回0，sourceStable=true。T0已核對實際diff、before／after／當前來源與build pins、完整stdout／stderr和新binary的hash；相對已接受build2，三檔以外來源pins差異為0。編譯有74個帶檔案位置的warning、0個error，變更三檔沒有compiler診斷；原warning完整保留，未稱零警告。此包App／NSApp／GUI／driver／Agent／Core／ScriptWorker及測試執行均為0；未建立或重簽bundle，原candidate主程式重新核對hash保持不變。普通GUI重驗及原PID收尾未恢復，macOS輔助使用阻擋仍在；B SYSTEM STOP、C HOLD及P1–P7未完成邊界保持。

README事前備份為`.backups/full-function-replan-20261009T011018Z/revision-144/README-before-explicit-discard-repair.md`，SHA-256為`1e86f41a649941515d607aa44d936edcf160e40e048f6afc53a1ae9e19b569d2`。此修正包不新增驗證框架，不重跑已接受背景案例；12:50方向回顧及13:50下一筆預定保持。

T1-A的唯讀覆核隨後交回，T0已核對其引用：`NativeProductPilotChecks.enter`會在輸入後主動移焦到contentView，因此既有helper不能證明持續編輯時的撤回。T1-A認為仍須觀察delegate、撤回前後model、currentEditor及控制項字串，才能确认本次實機根因；此缺證完整保留。T0的修正依據限於補齊明確撤回的條件性語意，並未接受根因或runtime已證實。完整覆核與判定見[T1-A-conditional-source-review.json](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence/T1-A-conditional-source-review.json)。T1-A已確認接收新的三檔修正及編譯包，原GUI與收尾仍未恢復。

本包來源與編譯已限定接受，聚焦撤回、普通輸入／選取、IME及其他草稿不受影響仍未驗證；舊AX→delegate、UI→原PID及原App退出仍UNKNOWN／待結。實作證據：[三檔diff](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/audit/A-module-explicit-discard-reset-20261014T051431Z-4949444f/source.diff)、[原建置回條](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/audit/A-module-explicit-discard-reset-20261014T051431Z-4949444f/compile/XiliuApp-receipt.json)、[T0限定驗收](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence/T0-explicit-discard-source-build-review.json)。新編譯主程式SHA-256為`3bc30091b98ef69cb257c09733fcba92edcc24d7b207bf53d4f004bda1814916`，未啟動、未替換既有App，不是已交付的可用版本。下一步只需針對上述行為缺口補證，不能用會移焦的舊helper、compile或原App失敗收尾代替普通GUI驗收。

### FULL-V3 revision 145：原 App 退出已記錄，新靜態候選已接受（2026-10-14）

13:25:27 +08 T0查詢原session87462，收到原owner85372的同一child.wait結果：App PID85378於13:21:31.293 +08退出，returncode=0。此後不再把該原child列為仍在執行，也不需要再次收尾它。沒有新增GUI／Quit／signal操作；退出原因UNKNOWN，不能歸功於12:54被macOS輔助使用拒絕的System Events，也不能把12:28的Cua App quit與這次退出直接等同。原pending／權限拒絕回條保持歷史原樣。[原wait回條](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence/original-App-wait.json) SHA-256為`895d96f78470827f0ead894df711eb3697b7991c437ee5d3f308f9318d770eeb`。

唯讀核對同一隔離root：stdout／stderr均為0 bytes，Logbook增加至20筆record，但legacy文字已遮罩、lifecycle紀錄只顯示一般recoveryAttempted，不能辨識每個Quit／join callback；documents.json仍不存在。原owner／reader／FD／protected-operation joins及GUI→原PID/root保持未驗證。程序exit0不抵充最後chooser案例，八項原結果仍為第一項FAIL、其餘七項未執行。另存[退出觀察與限制](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence/original-App-exit-observation.json)，不改原失敗。

T1-A已完成全新`candidate-A-module-discard-reset-1`的限定靜態封裝，13:40完成交接，T0於13:41前完成獨立核對。使用revision144新主程式，App／Agent以明確`--sign -`處理；Core兩版與ScriptWorker的signed bytes保持。T0核對186個成品檔、426個來源pins、原候選與七份fixture，以及14份原codesign wait；另行唯讀驗證新App資源seal及五元件的SHA／CDHash／identifier／requirement。bundle恰有7檔改變，plist只改新App／XPC身分，manifest與兩個composition只改serviceName。原編譯binary不變，未操作私鑰／Keychain，App／GUI／Agent／Core／ScriptWorker及產品CLI／測試執行均為0。狀態限定為`STATIC_CANDIDATE_ACCEPTED_RUNTIME_UNVERIFIED`；package仍為`PREPARED_NOT_EXECUTED`、`runtimeGrant=NOT_GRANTED`。

T0同步查核現有普通GUI入口：Logbook列已顯示operation／session／instance，workspace以明確dataRoot建立Logbook，導覽會產生新correlation紀錄，進入頁面會flush並讀回，writer有排他鎖。可提議下一次獲准啟動後、任何輸入前，核對GUI新紀錄與該原root的UUID及sequence；不需新產品入口或觀察框架。這只是[源碼支持的前置檢查提議](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-result-cua-state-t0-20261014T041738Z-bdbd2892/evidence/next-gui-isolation-preflight-source-review.json)，尚未實測；UI→root比對本身也不暴露Cua所綁PID，不能直接提升為UI→PID通過。自動輸入限定、首次非預期失敗停止、B SYSTEM STOP／C HOLD及完整P1–P7界線保持。

README修改前備份為`.backups/full-function-replan-20261009T011018Z/revision-145/README-before-original-exit-and-static-candidate.md`，SHA-256為`86c5af5299e33f4d1019a9146353e56e07fd9adcbfae09f7d336c50ae728b231`。最近方向回顧12:50，下一筆13:50；此時尚未到期，不補記新的小時回顧。

新候選[package.json](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/bundles/candidate-A-module-discard-reset-1/package.json) SHA-256為`acbf0599109f0a4bb34ea7cbfc2a9f82f043b198287d7eef629ef06e60dda6e3`；signed App SHA-256為`b89c2311aee153546f4465d2386c110831ea98f46dc13f0dd9f574ea9943afa7`、CDHash為`947f55979820452e9d23a67824f7a865a415282c`。完整[T0靜態核對](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/audit/A-module-discard-reset-static-package-20261014T053321Z-06c2b634/T0-static-candidate-review.json) SHA-256為`a3bf82c3d3b0a75601de277a570a2d145a55924d76ad9567a47e3f58ca47ea41`。首次封裝在讀取原候選身分時因解析器漏接`# designated =>`前綴而失敗，尚未建立新候選或簽署；原腳本、stdout／stderr／wait及失敗回條已保留，修正只接受codesign實際顯示格式，不放寬身分條件。

T0於13:42另行準備[下一次前景驗收記錄](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-discard-reset-t0-20261014T054240Z-2b97fe33/launch-argv.json)，SHA-256為`a9d824f9e8cd11cbd368d26f2a32df05a8d6f49ae6f5b073072a9501f6b5d89a`；新data／evidence皆空，App及程序查詢尚未執行。這是T0在靜態包交付後的準備，T1封裝包仍沒有GUI run／launch。只沿用原fixture與八項案例，App最多一次、format最多一次、自動setValue輸入；不沿用已消耗的單次Cua守門刷新例外。原PID、唯一候選程序與原root的Logbook writer／新session／instance／operation紀錄須先一致，任何缺證、工具提示或非預期結果立即停止，後續案例不執行。Cua公開macOS介面沒有PID參數，且getApp可能自動啟動；須核對綁定前後程序數並如實區分旁證與工具直接PID。此方案尚待新的明確前景批准，尚未啟動，不能把源碼支持的比對提議視為已證明身分。真鍵盤選取／IME組字不能由AX setValue代替，仍未驗證。

13:44更新前另存本節中途版本於`.backups/full-function-replan-20261009T011018Z/revision-145/README-before-static-candidate-acceptance.md`，SHA-256為`c115a9462c74da46006ee3c771d8e450af27207a3af6a6a9ccdab4e78b3aa4bd`。首次文件更新命令因stdin UTF-8解析錯誤在寫入前停止，已核對README hash未變、backup未建立，再以明確ASCII傳輸的同一文字更新。完整P1–P7與R01–R13缺口保持；本次沒有新增GUI通過，也沒有可用完整v3交付。

### FULL-V3 revision 146：13:50 方向回顧，等待新候選前景批准（2026-10-14）

13:50 +08已對照主方案7.1c及當前成品：本小時實際產品進展是revision144的三檔明確撤回修正、原build wait0及revision145的新候選靜態封裝；原App退出0的回條亦已取得，但退出原因與logical joins不明，原GUI第一項FAIL及其餘七項未執行保持。新候選未啟動，準備記錄仍為runtimeGrant=NOT_GRANTED，新data／evidence皆空。新的單次前景批准問題已送出但尚未收到人類答覆；自動目標續行不視為這項批准。

13:48–13:49已取得權威狀態：A原回合completed／idle；B、C均notLoaded且原回合completed，沒有可等待的活躍建置／封裝工作。B的SYSTEM STOP與C的master256／boundary hold保持，沒有喚醒或轉派凍結工作。P1–P5隔離功能與驗證→P6使用者簽署→P7另授安裝／TUN／遊戲／R01–R13順序不變；完整P3、P4其餘恢復、P5與全GUI以及P6／P7仍未完成。

方向判斷：三檔局部修正對應既有撤回語意，沒有增加方案外功能；靜態封裝沿用既有方法，沒有建立通用runner／driver／observer。前景工具定位與證據準備仍占用較多時間，尚未轉成新的普通GUI通過，不能把封裝、程序退出或本次回顧算作可用首版。下一個可觀察結果保持為已準備候選的一次必要普通GUI驗收，先核對身分／隔離再輸入，首次缺證或非預期結果即停；未批准前不啟動，也不以重編譯、重hash、另造工具、提前簽署或重跑已接受背景案例填補等待。真鍵盤選取與IME組字的缺證保留。下一筆方向回顧預定14:50 +08。

### FULL-V3 revision 147：新候選前景驗收取得局部證據，執行腳本錯誤後停止（2026-10-14）

15:55:57 +08使用者直接批准revision145新候選的一次前景驗收：先核對原PID、唯一候選與Logbook新隔離root，再以既定自動setValue執行原八項案例；App最多一次、format最多一次，首次缺證、工具提示或非預期結果即停止，只對原App正常Quit並保留同一child.wait。這項新批准已用於本輪，未延續舊單次守門刷新例外。原launch-argv.json與package中的NOT_GRANTED是準備時的歷史欄位，保持原樣；實際批准及啟動另有回條。

15:57:29 +08原Popen owner200啟動App PID207，精確argv指定本輪新data根。輸入前唯讀核對候選程序恰一個，Cua精確路徑選App前後PID／parent不變；原PID的FD持有新root之Logbook排他writer及journal。普通GUI Logbook顯示可寫入，新增sequence8的operation `199A275F-17F8-4B96-8920-FBA75F735F62`、session `6C2DA601-30E2-4E45-B5C2-28745ED700C0`、instance `43AE803E-9F48-4203-B3E4-DF76CE2DFD9F`與該root新落盤紀錄一致。此前置限定接受為關聯證據一致，不宣稱Cua暴露直接PID綁定API。見[輸入前隔離核對](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-discard-reset-t0-20261014T054240Z-2b97fe33/evidence/pre-input-isolation-result.json)。

最小準備透過普通GUI完成：原中文路徑configuration.jsonc匯入副本、原無腳本module.sgmodule採用並啟用、log.level明確debug、已採用狀態重產生、有效設定預覽確認及保存。設定文件ID為`5F8C0C97-876C-4846-A2E3-62BD12A3E0D9`，本輪新root存在相應current、revision及work檔；這些僅是必要準備，不重計為新增案例通過，也沒有重跑candidate-refusal。

第一項的局部GUI證據：原文經固定setValue後，完整192字元（含標點與結尾換行）精確相同，重產生按鈕停用；按「放棄這次輸入」後，完整166-byte已採用原文復原，重產生按鈕恢復可用。自建DOMAIN先顯示完整基線`owned.invalid`，再設為`pending-owned.invalid`，完整AX回讀一致且重產生停用。但下一次Cua呼叫在第一句存取`parameterPendingAX`時返回`parameterPendingAX is not defined`，未執行參數放棄或其後觀察。前一呼叫把該變數宣告在if區塊內，跨呼叫未形成可用綁定；這是T0驗收腳本的作用域錯誤，不是已觀察到的產品缺陷。已立即停止，未修正變數後重試、未換輸入方法，也未開始後七項。

| 必要案例 | 本輪結果 |
| --- | --- |
| module-regenerate | 未通過：執行腳本錯誤而部分中止；原文保護／復原及參數待編輯保護有局部證據，參數撤回仍未驗證 |
| existing-result-open-panel | 未驗證／未執行 |
| format-eligible-save-panel | 未驗證／未執行 |
| save-panel-cancel | 未驗證／未執行 |
| save-panel-new-file | 未驗證／未執行 |
| existing-target-refusal | 未驗證／未執行 |
| new-result-unlock | 未驗證／未執行 |
| last-chooser-normal-quit | 未驗證／未執行；失敗收尾不抵充此案例 |

失敗後僅對既有Cua綁定執行正常⌘Q，原App顯示結束時的未保存變更提示，選「捨棄這次編輯並繼續」處理本輪自建待編輯輸入。原Popen owner200的同一child.wait確認PID207於16:11:34.872 +08退出0，stdout／stderr皆空，未發送強制訊號。這只確認原程序退出；Logbook最後的legacyEvent文字為freeTextOmitted，owner／reader／FD／protected-operation logical joins仍未驗證。見[原wait](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-discard-reset-t0-20261014T054240Z-2b97fe33/evidence/original-App-wait.json)。

收尾另有未解異常：在上述捨棄點擊後，同一工具呼叫接續的getAXState返回「原生設定 · 尚未載入文件」及「正在準備原生表單…」。16:12:17 +08唯讀ps確認原PID已退出，卻有同候選新PID1526、PPID1，argv只有候選執行檔，沒有`--native-data-root`。本輪明確Popen啟動一次，但前後實際觀察到兩個不同候選PID；不能宣稱全程僅一個App。這與工具在收尾觀察時重新開啟App一致，但啟動機制仍UNKNOWN。沒有再次getApp、綁定、輸入、訊號或System Events操作；未讀取其可能使用的個人預設資料根，其資料影響及收尾仍未驗證。見[退出後程序核對](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-discard-reset-t0-20261014T054240Z-2b97fe33/evidence/post-normal-quit-process-check.json)。任何對這個額外PID的收尾均超出「只對原App」的本次授權，不能自行延伸。

停測後核對本輪保存基線35檔全部hash保持，原fixture七檔及provenance亦全部不變；原root的退出後Logbook快照另存，不覆寫輸入前快照。format／Core check、apply、run／腳本工作／系統網路操作皆0；沒有改源碼、bundle或新增測試框架，也沒有讀取／操作私鑰。原文AX證據不代表真鍵盤選取或IME，參數聚焦撤回的產品修正仍未驗證。B SYSTEM STOP、C HOLD與完整P1–P7／R01–R13缺口保持；沒有新增整項GUI通過或完整v3交付。

方向判斷：本輪新證據補足了輸入前隔離關聯、實際root保存及原文保護／撤回，但主要停點是T0執行腳本錯誤與工具收尾觀察後的額外程序，不能再以產品修正、重編譯或新增runner／observer處理這些問題。後續只需處理額外候選的明確收尾決定，並保留尚未驗證案例；本次授權不允許自動開始新一輪。此為本輪結束時的方向判斷，不補記先前缺失的小時回顧為準時完成。

完整證據：[首次錯誤與工具／AX節錄](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-discard-reset-t0-20261014T054240Z-2b97fe33/evidence/gui-first-unexpected-failure.json)、[八項結果與檔案比對](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-discard-reset-t0-20261014T054240Z-2b97fe33/evidence/gui-runtime-result.json)、[退出後Logbook快照](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-discard-reset-t0-20261014T054240Z-2b97fe33/evidence/post-original-exit-logbook-snapshot.jsonl)。結果SHA-256為`e2fa20ef49658da445a6846c900e5b5989877ddc4444935d1b3b66c12b215a24`。README事前備份為`.backups/full-function-replan-20261009T011018Z/revision-147/README-before-discard-GUI-result.md`，SHA-256為`0640c2072ce3fbc872ffade75546e59605761de3fb1bf617c7d42695ef1689b5`。本目錄仍非Git，未初始化或建立commit。


### FULL-V3 revision 148：額外 PID 唯讀確認與剩餘驗收準備（2026-10-14）

自動目標續行時，T0核對README與A狀態：仍為revision147，A原回合已完成／notLoaded，沒有活躍建置或可等待的產品作業。先前每小時回顧沒有新增產品進展，亦非等待活程序。本次唯讀核對歷史PID1526：受限查詢先被sandbox拒絕；經正式權限流程執行相同ps查詢，結果為空、exit1。只判定查詢時該PID不存在；不能推定正常退出、原wait／logical joins、其他候選不存在或資料未受影響。沒有對App輸入或發送訊號，沒有讀取其可能使用的個人資料。原異常與失敗不改寫。[本次唯讀回條](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-discard-reset-t0-20261014T054240Z-2b97fe33/evidence/additional-pid-readonly-followup-20261014T101114Z.json)。

沿用同一candidate與原始fixtures，僅備妥[全新空資料入口](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-remaining-t0-20261014T101114Z-69e27f05/launch-argv.json)，runtimeGrant=NOT_GRANTED。下一個可觀察交付是參數明確撤回與原後續七項的普通GUI結果；revision147已接受的原文保護／復原子證據沿用，不無變更重跑。針對原T0變數錯誤，讀AX與精確斷言須在同一呼叫完成；Quit或捨棄操作後禁止附加getAXState／getApp／snapshot，退出僅由原child.wait與唯讀回條確認。這是待執行的操作修正，尚無runtime改善證據。原八項必要條件、一次App／最多一次format、自動輸入、首次非預期即停止及只收尾原App保持；沒有重建／重簽／新增runner或observer。新data／evidence均空，產品測試執行0。

本次進展限於解除歷史PID仍存在的疑慮及備妥剩餘入口，沒有新增可用產品功能或整項GUI通過。自動續行不延長已消耗的單次前景授權；新一輪仍需直接批准。P1–P5及隔離驗證→P6使用者簽署→P7另授安裝／TUN／遊戲／R01–R13順序、B SYSTEM STOP與C HOLD不變。事前README備份為/Users/lijt/項目/macos代理/.backups/full-function-replan-20261009T011018Z/revision-148/README-before-pid-followup-20261014T101114Z.md；本目錄非Git，未初始化。


### FULL-V3 revision 149：前景驗收輸入前審批逾時，原 App 正常收尾待結（2026-10-14）

使用者直接回覆「批准這次單次前景驗收」，批准紀錄見[direct-human-approval.json](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-remaining-t0-20261014T101114Z-69e27f05/evidence/direct-human-approval.json)；本輪沿用revision148固定入口。啟動前16個引用／元件hash及候選codesign深度嚴格驗證通過，精確候選程序為0，新data為空。20:51:52 +08由原Popen owner12209啟動App PID12210一次，argv只指定該候選與本輪新dataRoot；原exec session74316保存同一child.wait，沒有替代啟動。

輸入前預定以ps／lsof核對原程序唯一、argv及新root描述符；該exec在建立程序前收到自動批准審查逾時拒絕：`The automatic permission approval review did not finish before its deadline.` 工具明示不能由逾時推定操作不安全；本輪依首次非預期即停止條件，沒有重試這份前置核對或繼續任何案例。[原錯誤回條](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-remaining-t0-20261014T101114Z-69e27f05/evidence/pre-input-approval-timeout.json)保留；`before-Cua-process-root-check.json`不存在，隔離關聯前置未完成。八項均為UNVERIFIED／NOT_EXECUTED，format、固定文字輸入、核心check／apply／run及腳本工作均0；不能把此工具失敗列成產品缺陷或模組參數撤回失敗。

停測後僅進行已授權的原App正常收尾。先以單一PID ps、再以精確候選過濾的ps核對PID12210／PPID12209／原argv及唯一程序；這兩項是清理身分檢查，沒有重試lsof或恢復驗收。20:56:30 +08的[清理身分回條](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-remaining-t0-20261014T101114Z-69e27f05/evidence/normal-cleanup-process-identity.json)相符後，以Cua精確App路徑連接一次。退出前實際畫面為本輪「未命名設定」草稿、尚未保存、核心未啟動；只送出一次正常⌘Q，未附加getAXState／getApp／snapshot或其他輸入。原session在Quit後仍返回待結、無新輸出；沒有原wait回條，不能宣稱已退出。退出提示是否顯示仍UNKNOWN，未讀取Quit後GUI。

已向使用者送出人工收尾問題：僅在看到本輪未命名設定退出提示時，選擇「捨棄這次編輯並繼續」後回覆；目前沒有答覆，不將送出問題或工具accepted視為批准／退出。此人工收尾不計入功能驗收。原wait／logical joins保持未驗證，不發訊號、不操作System Events、不再嘗試輸入。見[正常Quit待結](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-remaining-t0-20261014T101114Z-69e27f05/evidence/normal-quit-pending.json)與[八項實際結果](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-remaining-t0-20261014T101114Z-69e27f05/evidence/gui-runtime-result.json)。11個既有輸入／package／來源紀錄／已接受證據均逐項核對未變；未重hash全來源或重建／重簽候選，未操作使用者資料或系統網路。

方向判斷：本輪未產生新增可用產品成果，阻礙為前置權限審查逾時與尚未完成的原App收尾。已停止後續驗收，不以改產品、另造工具、換候選或重新編譯處理工具逾時；先保存原失敗並取得本輪正常退出結果。原單次啟動授權已使用，未授權新的驗收回合。完整P1–P5隔離驗證→P6使用者簽署→P7另授安裝／TUN／遊戲與R01–R13順序、B SYSTEM STOP與C HOLD保持。事前README備份為/Users/lijt/項目/macos代理/.backups/full-function-replan-20261009T011018Z/revision-149/README-before-pre-input-timeout-20261014T125942Z.md；非Git，未初始化或建立commit。


**21:04:15 +08 原程序退出補記：** 使用者已直接回覆「已關閉本輪測試視窗」。其後讀取同一原exec session74316，取得原owner12209對App PID12210的實際child.wait終值；[原始退出回條](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-remaining-t0-20261014T101114Z-69e27f05/evidence/original-App-wait.json)記錄2026-10-14T13:04:15.656636+00:00、returncode0，stdout／stderr均0 bytes，已逐項核對實際檔案hash與原啟動身分。沒有強制訊號或Quit後GUI查詢。程序退出現已確認；具體退出提示及使用者操作未由Agent觀察，logical joins仍未驗證，不能據此通過第八項或其他GUI案例。

[收尾補記](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-remaining-t0-20261014T101114Z-69e27f05/evidence/original-App-exit-followup.json)另行保存本次結果；先前`normal-quit-pending.json`、`pre-input-approval-timeout.json`及`gui-runtime-result.json`維持原始位元組，前述待結文字為當時狀態。八項仍為UNVERIFIED／NOT_EXECUTED、format0，原單次授權已消耗，未啟動新回合。此補記僅收束程序退出缺口，不宣告完整功能或整體交付完成。事前README備份：/Users/lijt/項目/macos代理/.backups/full-function-replan-20261009T011018Z/revision-149/README-before-original-exit-followup-20261014T130729Z.md。


### FULL-V3 revision 150：同一候選的剩餘 GUI 驗收入口準備（2026-10-14）

目標恢復續行後，T0核對上輪原child.wait已返回0，僅準備[新的空隔離入口](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-remaining-t0-20261014T143917Z-88994c8d/launch-argv.json)，runtimeGrant=NOT_GRANTED。沿用candidate-A-module-discard-reset-1及原fixtures，11份直接引用紀錄核對相符；不重建／重簽、不重新hash全來源，也不重跑已接受的原文保護／復原。新data／evidence皆空，準備階段App／GUI／Agent／Core／format及程序查詢均0；沒有新增可用產品成果。

下一個可觀察結果仍為參數明確撤回與原後七項普通GUI流程，條件保持一次原App、最多一次format、全自動輸入、輸入前程序／隔離關聯核對、首個非預期即停止及只正常收尾原App；Quit後不再查詢GUI。既有工具錯誤與審批逾時原回條不改寫，所有八項仍未驗證。需使用者另行直接批准，是因為前次明確限定的單次授權已使用，自動目標續行及每小時回顧均不延長該授權。B SYSTEM STOP／C HOLD與7.1c順序保持。事前備份：/Users/lijt/項目/macos代理/.backups/full-function-replan-20261009T011018Z/revision-150/README-before-next-entry-20261014T143917Z.md；非Git，未初始化或建立commit。

### FULL-V3 revision 151：GUI 驗收與 Panel 產品補齊並行（2026-10-14）

使用者直接批准revision150單次前景驗收後，明確要求以`project-orchestrator-6-1-sol`安排更多T1同時開發。啟動前16份引用／元件、codesign、零同候選程序及空data核對通過，App尚未啟動。T0讀取技能與派工規則，核對A為idle、B／C為notLoaded，會話內list_agents只有T0。預留T0＋D＋E共3個活躍額度，兩個新T1均要求獨立Desktop／`gpt-6.1-sol`／`max`／child0；另保留A後續整合責任。B SYSTEM STOP及C hold不解除，T0實際設定未驗證且不切換。專案ID為`68162857-9947-404d-b34e-450386763d6b`，非Git。完整歷史取號未核實，不猜正式序號。

已核實的P5／F36產品缺口：parser與私有presentation仍拒絕所有style，receipt／App只傳title與content，圖示／顏色未接線，選單內容會截斷。2026-10-14讀取[Surge官方Panel文件](https://manual.nssurge.com/tools/panel.html)確認good／info／alert／error四種style，以及無style時的SF Symbol icon與HEX icon-color；不將文件支持提升為Surge模組Panel等價實測。

| 工作包 | 唯一寫入與交付 | 相依及驗證 | 狀態 |
|---|---|---|---|
| T1-D／FULL-V3-PANEL-PRESENTATION-D1 | `.build/full-v3-panel-presentation-1/data-worker/`；Document／Transport私有Panel流程與App parser／module必要接線，自己的測試與build/cache | 四種style及icon／color從設定或腳本輸出到同版快取／receipt；舊nil編碼與digest不變，錯誤結果保留lastSuccess；只編譯與無App的資料檢查 | 已建立 `01a13ae9-ca9a-72e0-8212-852897831571`／local；工具接受Sol／max |
| T1-E／FULL-V3-PANEL-PRESENTATION-E1 | `.build/full-v3-panel-presentation-1/ui-worker/`；只改App PanelAdapter／PanelMenu及必要私有Detail UI，自己的測試與build/cache | 四style、圖示／顏色與完整長內容入口；保留freshness、時間、刷新及失敗留舊；不顯示視窗的model檢查與編譯 | 已建立 `01a13ae9-dd79-7cb3-acd8-9b880f4f46d3`／local；工具接受Sol／max |

共用契約由D唯一寫入：package `NativeScriptPanelPresentation`新增預設nil的`icon:String?`、`iconColor:String?`；package `NativeScriptPanelReceipt`新增預設nil的`style:String?`、`icon:String?`、`iconColor:String?`，nil省略編碼且舊call site相容。E只消費固定契約，在App lastSuccess保存相同欄位；style優先顯示，原icon／color仍保存；皆缺省時純文字。D先交介面固定來源供E複製至其build副本，不造stub、不互寫。不得修改public `PanelCache.Content`、公開API、DB schema或migration；私有快取須與原run／version及原owner一起完成，不能另造第二套排程或生命週期。實際邊界衝突先交T0處理。

兩包從A現有staging建立必要來源副本，A staging／固定bundle／fixtures／歷史證據唯讀；不複製龐大歷史或共享build/cache，build各限jobs=2。App／NSApplication／GUI／Agent／Core／ScriptWorker執行、po0fw原件執行、外部HTTP／通知、簽署／私鑰／helper／TUN／系統網路均不在兩包範圍。本輪GUI由T0完成已批准的針對性驗收。D／E接受且本輪GUI候選釋放後由原T1-A整合；static-only Panel、普通GUI及完整P5缺口保留。先派兩個已固定契約的實質包，不為填滿名額增設重疊工作。事前備份：`.backups/full-function-replan-20261009T011018Z/revision-151/README-before-parallel-dispatch-20261014T145350Z.md`。


### FULL-V3 revision 152：輸入前隔離證據不足停止，原 App wait 0（2026-10-14）

本輪沿用 revision 150 的直接批准，只啟動原 App 一次：PID 19662／原 Popen owner 19660，22:57:08 +08 開始。在 Cua 驗收綁定前，唯一程序、精確 argv、lsof 成功及原 wait 尚未結束均成立；但只保留新 dataRoot 下路徑的 lsof 結果沒有 writer.lock／journal，兩項必要斷言為 false，因此立即停止。這是前置證據不足，不據此宣稱 App 全域未持有 Logbook 描述元或產品根因已確定；原篩選證據與 exit 1 斷言保持。

[本輪完整結果](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/ordinary-module-remaining-t0-20261014T143917Z-88994c8d/evidence/gui-runtime-result.json) 保存原 launch／批准／first-failure／process-root／wait 的路徑與 SHA。App 1、GUI 案例 0、自動輸入 0、format 0；八項均 UNVERIFIED，沒有新增整項 GUI 通過。停止後只對仍在的原候選核對身分、綁定清理一次並送正常 Quit 一次；Quit 後 GUI 查詢 0、替代 App 0、強制 signal 0。原 `subprocess.Popen child.wait` 於 23:01:18 +08 回報 0，stdout／stderr 均 0 bytes，T0 已讀回核對原 wait 身分與輸出 SHA；使用者另回覆「已關閉本輪測試視窗」，僅為清理確認。logical joins 未驗證；原 session 已結束，不再輪詢，單次 GUI 授權已消耗，不自動重試。

T1-A 已完成只讀來源診斷；T0 核對七份來源與七份回條 SHA，並抽查正常啟動、錯誤捕捉及 writer/segment 建立路徑後，限定接受診斷：正常 Logbook 子路徑符合原篩選，正常啟動不必先開 Logbook 頁，但 start 會捕捉錯誤，故文件 FD 不能證明持久 writer 已就緒。實際 typed kind／operation／errno 仍 UNKNOWN，不確認新產品 bug。結果見本輪 `A-logbook-preflight-source-diagnosis.json`；本包 lsof／ps／GUI／產品及測試執行均 0，未修改產品或放寬既有斷言。A 已 idle，保留後續整合責任。T1-D／E 繼續 revision 151 的獨立實作，所有來源、build/cache 與輸出各自隔離；目前 T0＋D＋E 活躍 3，A 待整合時再占用第 4 個額度；三個 T1 均 child0。Panel 的資料版本一致性與 UI 保留舊成功結果已補充於原工作包；待固定產物驗收後才由 A 整合。新增派工、來源診斷與正常退出均不代表完整 v3、GUI 或 P5 通過。事前備份：`.backups/full-function-replan-20261009T011018Z/revision-152/README-before-GUI-closeout-20261014T150651Z.md`。


### FULL-V3 revision 153：Panel 介面包固定來源與限定驗收（2026-10-14）

T1-E `01a13ae9-dd79-7cb3-acd8-9b880f4f46d3` 已完成 [FULL-V3-PANEL-PRESENTATION-E1 交接](/Users/lijt/項目/macos代理/.build/full-v3-panel-presentation-1/ui-worker/HANDOFF.md)。T0 讀回三份實際 diff、固定來源及最終 build/check 原件，核對 427 份產品來源 pins、before/after 穩定與三份 integration-fixed bytes 一致；app-build-3 原 wait 0，model-check-2 編譯／執行原 wait 均 0，84 項通過，原 stdout/stderr SHA 相符且 NSApp 前後均 nil。接受範圍僅來源、受影響編譯與獨立 UI 模型，沒有新 App bundle、普通 GUI 或真 worker 通過。

使用者可見變更：四種 style、SF Symbol／六位 RGB HEX 外觀；保留有限 menu 預覽並加入明確點擊才開啟的「檢視完整內容」，全文可供唯讀文字視圖呈現。T0 首次審查指出較新的 t2 過期來源快取被舊 t1 擋住，E 已修正，完整文字／時間／外觀同版更新且仍顯示 expired，不當成此次刷新成功；舊／衝突／不完整資料不能覆蓋較新內容。最終三檔為 NativeScriptPanelAdapter.swift、NativeScriptPanelMenu.swift、NativeScriptPanelDetail.swift；[固定來源 manifest](/Users/lijt/項目/macos代理/.build/full-v3-panel-presentation-1/ui-worker/source-handoff.json)與 before/after pins 供 A 後續精確整合。E 的兩份 D interface-only 複本不作 D 最終整合來源。

第一次 E build 的兩處 CGFloat 型別不明（原 wait 1）及中間版 78 項 PASS 原件保持；最終 84 項才對應目前來源。實際視覺、點擊、全文選取／滾動、關閉生命週期與完整 P5 仍未驗證。T1-D 原 baseline 編譯在 target-info SIGTRAP，未見 EPERM／自動批准審查拒絕；只去除本包 TMPDIR 覆寫、沿用原系統暫存目錄後，同編譯器 target-info 與原版 canonical probe 通過。這支持本包環境問題；原 crash／wait 1 保留，沒有改安全設定或提升權限。D 仍完成自己的資料檢查與產品編譯，尚未接受全包。

T0 後續來源審查發現新 owner 的完整呈現失效、底層 durable cache 卻仍 fresh 時，開啟 menu 可能不觸發更新。已將 D 的自有 staging 寫入範圍精確擴到 `Sources/XiliuCore/NativeAutomationCoordinator.swift` 的 package/private Panel request 路徑，補足缺完整呈現 IDs 的既有 menuOpen 刷新；維持 auto-interval trigger、原守門及 default-empty 呼叫相容，不改公開 API／checkpoint／DB schema、不新增排程。此為已發現的實際接線缺口修正，需重驗受影響的同根重開案例與編譯後才接受 D。

本刻活躍 T0＋D=2；E／A idle，待 D 固定完整來源接受後才由 A 整合，這是真實來源相依，不以 E 的介面複本代替資料層接線。無新增 child，B SYSTEM STOP、C hold、單次 GUI 已消耗與原 8 項未驗證保持；不重啟已停止案例。事前備份：`.backups/full-function-replan-20261009T011018Z/revision-153/README-before-E-acceptance-20261014T152443Z.md`。


### FULL-V3 revision 154：接受 Panel 資料接線，派原 A 精確整合（2026-10-14）

T0 已讀回 D 的實際產品 diff、[固定完成回條](/Users/lijt/項目/macos代理/.build/full-v3-panel-presentation-1/data-worker/completion.json)及[七份產品來源 manifest](/Users/lijt/項目/macos代理/.build/full-v3-panel-presentation-1/data-worker/evidence/final-source-pins.json)。`attempt-7` 的 487 份來源 pins 與當前來源相符，資料檢查編譯／執行、XiliuApp 與 NativeRuntimeAgent 的原 wait 均 0，stdout/stderr SHA 核對相符，20 項資料檢查通過。T0 特別抽查 same-root reopen：先保留原 durable text/time；完整 projection 不在的新 owner 不拼接半份成功，menuOpen 以完整呈現缺失 IDs 請求原 trigger 更新，新成功後再次開啟遵守原 interval。package/private default-empty 參數保留原 caller 行為，公開 PanelCache／checkpoint／DB schema 不變。真 owner／worker／GUI 及跨 App 實測仍未驗證，資料檢查注入的 join 值不作程序回收證據。

D 的固定七檔包括 Document presentation、Transport driver／owner／新 PanelResult、App parser／module 接線及 Core 的 package/private menu request；E 使用 revision 153 已接受的固定三檔。T0 核對十檔 fixed bytes 及 A 原基準，既有八檔 before 相符、兩份新增檔不存在。D `integration-source/Package.swift` 僅為自建檢查 target，不整檔覆蓋 A；E 的 D interface-only 副本亦不採用。原 SIGTRAP、檢查程式方法引用、零間隔與逾時 fixture 前提錯誤回條保持；最終產品接線及驗證不回填舊 FAIL。

後續包 `FULL-V3-PANEL-INTEGRATION-A1` 續用原 T1-A `01a12b95-f760-7e92-aa80-6d35d4ad71db`，要求／工具設定沿用 Sol／max、child0。唯一產品 writer 為 A 的 `.build/full-v3-automation-1/staging/` 上述十檔，先保存八份 before 與整合 manifest，再讀回逐檔核對；T0 管理驗收，不代替整合。輸出、專用 build/cache 與必要小型整合資料檢查放 `.build/full-v3-panel-presentation-1/integration-a/`。受影響 App／Agent 編譯及資料接線驗證可執行；App／NSApp／GUI／Agent／Core／ScriptWorker runtime、簽署／bundle／helper／系統網路不在此包範圍。GUI 原候選已退出並保持固定，所有新變更只在 staging。D 固定來源可供唯讀消費，D 完成交接文件後 idle；活躍／預留 T0＋A＋D 至多 3，E idle，B/C不續派。

整合只補兩包相交的新資料流證據（原 result decode／same-run cache receipt → App adapter／全文狀態），不重跑無變更的整批舊套件或新增通用框架。所有 scope／型別／來源不符先保留原差異與失敗、交 T0 裁定，不覆寫其他並行成果。這仍是原 P5/F36 補齊；static-only Panel、正式 GUI、完整 v3 與可日用交付尚未完成。事前備份：`.backups/full-function-replan-20261009T011018Z/revision-154/README-before-panel-integration-20261014T153911Z.md`。


**T0 方向回顧（實際 2026-10-14 23:41 +08）**：本輪並行包對應既有 P5/F36 的 style/icon/color 與完整內容缺口，已形成可讀源碼、編譯與資料證據；沒有新增排程、執行引擎或外部服務。公開 API、DB schema、簽署／安裝／系統接管邊界保持；B/C 不因新派工恢復。D 的 compiler TMPDIR 與自建檢查前置錯誤增加耗時，E 的較新過期快取及 D 的重開缺完整呈現則是實際審查發現，已局部修正；原 FAIL 不改寫。已要求固定成果後停止加測與長篇交接，A 只做十檔整合、App/Agent 編譯及新交界的最小資料驗證。普通 GUI 已用完本輪批准，原八項仍未驗證；其後新前景驗收必須對應具體固定候選與新直接批准，不能用本輪資料 PASS 代替。static-only Panel、全 P5/P3/P4/C 完整邊界及完整交付缺口仍保留。此處只記實際回顧時間，不補記更早的定時回顧為準時完成。

### FULL-V3 revision 155：Panel 兩包合併編譯與資料接線限定通過（2026-10-14）

原 T1-A 已將 D 七檔與 E 三檔固定產品來源整合至 `.build/full-v3-automation-1/staging/`。T0 直接讀回十檔，與 D/E 最終 bytes 一致；八份原始 before 備份及原 SHA 相符，兩份新檔原先不存在，A Package.swift 未改。見 [整合 manifest](/Users/lijt/項目/macos代理/.build/full-v3-panel-presentation-1/integration-a/integration-manifest.json)及[實際 diff](/Users/lijt/項目/macos代理/.build/full-v3-panel-presentation-1/integration-a/integration.diff)。D 自建 test target 的 Package 與 E 的 interface-only driver 未整合；根 Sources、固定候選及歷史 GUI 證據未改。

合併版 XiliuApp 原 PID 24197、NativeRuntimeAgent 原 PID 24364，原 Popen wait 均 0，sourceStable=true。T0 核對 428 份最終編譯 source pins，以及原 stdout/stderr、未執行 binary SHA；[完整編譯回條](/Users/lijt/項目/macos代理/.build/full-v3-panel-presentation-1/integration-a/build-evidence/completion.json)保存原命令、輸出及等待結果。兩個成品未執行，未建立或簽署新 App bundle；原 warning 保留，不據增量結果宣稱全庫無 warning。

小型整合資料檢查首次通過 10 項，編譯 PID 24621 與執行 PID 24628 的原 wait 均 0，inputStable=true。T0 已讀完整檢查源碼及[原結果 JSON](/Users/lijt/項目/macos代理/.build/full-v3-panel-presentation-1/integration-a/check-evidence/attempt-1/data-check.stdout.log)，並核對 [completion／輸出 SHA](/Users/lijt/項目/macos代理/.build/full-v3-panel-presentation-1/integration-a/check-evidence/attempt-1/completion.json)。檢查走合併後的 result decode、原 coordinator/projection 同 run/version 交易、receipt、App adapter/detail，涵蓋四種 style、無 style 的 icon/HEX、完整文字及同版時間、失敗保留整份成功、新 owner 完整失效與原 menuOpen 更新後恢復 interval。worker 結果、時鐘、join 及 symbol 可用性為注入；NSApp 前後 nil，App／GUI／Agent／Core／ScriptWorker runtime 均 0。這是新交界的資料證據，沒有重播 D 20／E 84 全套；不同層級的數目不相加為完成率。

T0 限定接受來源、合併編譯及資料接線，本次整合沒有新增產品 source 差異或編譯失敗。T0 曾將 list 形狀的 pins 當 dict 而使唯讀核對程式以 AttributeError 結束；按實際格式讀回後逐檔核對通過，該錯誤沒有寫入或產品執行。另一次長文字 README 更新命令於 Python 解析時因 UTF-8 錯誤結束、尚未寫檔，已改以備份後的直接 patch 保存。這兩者均為管理工具錯誤，不是產品驗收或產品修正。D/E 已 idle；A 只完成簡潔交接後結束，本輪所有工作包 child0。

限制保持：新 owner 無法恢復同版外觀時，整份舊成功一同失效，暫時使用初始內容／UNKNOWN，再由既有開啟面板流程取得新完整結果；durable 原件保留。這只有資料證據，普通 GUI、實際選取／捲動／版面、真 JSC/worker、跨 App、static-only Panel 及完整 P5/v3 仍未完成。原 GUI 單次批准已消耗，八項未執行；原 App19662 wait 0 只證明原程序退出，logical joins 未驗證。B SYSTEM STOP、C hold、P6 人工簽署與 P7 另授安裝／TUN 不變，不宣稱日常版已可用。

事前備份：`.backups/full-function-replan-20261009T011018Z/revision-155/README-before-panel-integration-acceptance-20261014T155249Z.md`。非 Git 目錄，不初始化或建立 commit。

收尾：[A 整合交接](/Users/lijt/項目/macos代理/.build/full-v3-panel-presentation-1/integration-a/HANDOFF.md)已寫入，T0 完整讀回並核對實際五欄表及原件連結。A 的文書格式檢查曾誤把分隔 token 當資料列而拋 AssertionError，原錯誤保留，不列為產品 FAIL 或把該檢查改評 PASS；實際文件可讀，沒有因此重跑產品驗證。兩個新增 T1 與 A 的本批產品整合交付完成，完整 v3 目標保持未完成。

### FULL-V3 revision 156：靜態 Panel 與一般編輯外觀補齊（2026-10-15）

依主方案 5.1、5.4 與 F36，下一批補齊無 script-name 的靜態內容；同時修正 NativeAppScripts.PanelPresentationDraft 在重建 presentation 時遺漏 style／icon／iconColor 的真實缺口。revision 155 的限定接受保持；本批不得以假 generic 腳本、假更新時間或 worker cache 表示靜態內容，也不把 Surge profile 官方語法提升為 module 相容性實測。

續用原 T1-D 與 T1-E，設定沿用已接受 Sol／max，child0；A 保留整合責任。派發前三者均 idle，會話內活躍只有 T0；預留 T0＋D＋E 共 3，整合時 A 另占 1，總數不超過 5。00:11 +08 已成功向原 D `01a13ae9-ca9a-72e0-8212-852897831571`／local 與原 E `01a13ae9-dd79-7cb3-acd8-9b880f4f46d3`／local 派發，隨後 wait_threads 確認兩者 active/inProgress；本次省略 model／thinking 以沿用原已接受設定，不視為重新觀察實際 serving 值。T0 實際設定仍未驗證，沒有更動。B SYSTEM STOP、C hold、原 GUI 停止及消耗完畢的單次批准保持。

| 工作包 | 唯一產品來源寫入與隔離輸出 | 交付與驗收 |
|---|---|---|
| FULL-V3-STATIC-PANEL-D2／原 D | `.build/full-v3-static-panel-1/data-worker/`；副本內 NativeModuleParser、NativeAppModules、必要 NativeModuleAdapter、新私有 NativeModuleStaticPanelConfiguration | 接受靜態 Panel、維持完整模組守門；由已採用且啟用的來源推導面板，同時核對版本／參數／資料根；沒有假 script record、child fetch 或執行。純資料檢查與受影響編譯。 |
| FULL-V3-STATIC-PANEL-E2／原 E | `.build/full-v3-static-panel-1/ui-worker/`；副本內 NativeAppScripts、NativeScriptsView、NativeScriptPanelAdapter／Menu／Detail | 靜態卡片、全文與來源狀態，靜態不觸發刷新／XPC；混合時只刷新真正動態來源。普通外觀表單與 presence／原字面／dirty／撤回保持。純模型檢查與受影響編譯。 |

固定共用介面由 D 唯一建立：App internal `NativeModuleStaticPanelConfiguration: Equatable, Sendable`，包含 `id: UUID`、`moduleID: UUID`、`versionID: UUID`、`dependencyDigest: String`、`presentation: NativeScriptPanelPresentation`；另提供 `@MainActor NativeAppModules.staticPanelConfigurations() async throws -> [NativeModuleStaticPanelConfiguration]`。id 以獨立靜態 namespace 加 module ID／面板名稱穩定產生，不能混成 script 身分；版本／參數／原件 digest 屬 scope，不能由相同 id 推定相同內容。provider 必須重用完整模組解析／編譯守門並拒絕非同步期間變更，僅讀取已提交資料；candidate／草稿不影響舊有效內容，未啟用／未接受差異／完整模組被阻擋者不發布。重新開啟可由已保存原件重建，不加 DB schema。若現有 compile 有狀態副作用或不能安全符合契約，先回報具體位置，不造平行驗證器。

E 先做不依賴 D 的外觀草稿／表單，之後只消費 D 的固定來源，不能自行造 stub 或修改 D 擁有的檔案。E 沿用既有模組提交通知與 documentChanged／menu-open 接入 provider，維持單一有界且可 await 的 UI 回呼生命週期，舊 scope／文件的非同步結果不得發布；不另建 timer／排程器。App adapter 必須分開靜態來源與動態 script ID，靜態-only 不呼叫 load/binding/Agent，動態原有 freshness 與同版 cache 契約保持。兩包從 revision 155 的 A staging 複製必要來源，build/cache 完全隔離、jobs=2；A staging、根 Sources、固定 bundle／fixture／舊證據皆唯讀，接受後才交原 A 整合。

只執行不建立 NSApplication 的資料／模型檢查與編譯；App／GUI／Agent／Core／ScriptWorker runtime、外部 HTTP、po0fw 執行、簽署／私鑰／安裝／系統網路均不在本包範圍。必要涵蓋靜態與混合、錯誤完整模組／requirements、啟停／採用／回退／重開／文件切換、非同步舊結果拒絕、外觀 nil／字面往返與撤回；採取受影響的少量行為案例，不重跑已接受整套或增加通用框架。GUI、完整 P5／v3 及可日用首版仍未完成。事前備份：`.backups/full-function-replan-20261009T011018Z/revision-156/README-before-static-panel-dispatch-20261014T161046Z.md`，SHA-256 `18447b9c1635dba0b43667eb62b5c387dec8895a140b4e77fbe8c8487807d813`。

**必要範圍補充（00:26 +08）**：Controller.generateOverlay 的 pendingPreview／hasUnpreviewedInputs 守門使直接重用無法讀取有表單草稿時的已提交內容，而原 session 的 node IDs／資產引用不能靠重新 parse 假稱等價。T0 已接受 D2 唯一 writer 精確增加副本內 `XiliuNativeUI/Controller.swift`：只抽出原生成 body，增加 package 唯讀已提交狀態入口供 static provider 使用；原方法簽名、草稿守門、其他 caller、expected vector／revision 比對及原 session／草稿不變，不發布狀態。provider 的 epoch／editor／basis 結尾核對保持。E 只可消費 D 固定來源，不自行改 Controller；需驗證已提交內容／草稿隔離及原方法仍拒絕 pending 輸入。中途備份為同 revision 目錄的 `README-before-committed-controller-scope.md`。E 外觀表單首輪編譯因 NativeChoice.Option 欄位名失配 wait 1，正在局部修正，原件保留；本節尚非本批驗收通過。

00:34 +08，為避免 E 被 D 的完整測試 fixture 準備串行阻擋，T0 在讀回實際 struct／provider／Controller diff 後，要求 D 先固定真實五檔介面來源與 SHA，標為 `SOURCE_INTERFACE_ONLY`；尚未完成的編譯明標未驗證。E 可在自己的副本消費固定來源進行接線與編譯，錯誤回原 D 修復，不造 stub 或互寫。這只是中途介面交付，不是 D2 全包接受；最終來源／必要檢查及 A 整合驗收保持。E 的首輪純編輯檢查另因自建 file-store 目錄缺少而在前置失敗，原編譯 wait 0、執行 wait 1、NSApp=false；未進入外觀往返案例，需修正 fixture 前提後再驗，不改寫原結果。

**T0 方向回顧（實際 2026-10-15 00:41 +08）**：本小時由 revision155 已接受的動態 Panel 外觀轉入同一 F36 靜態內容及普通草稿遺漏，仍屬主方案必要功能。D 五份固定中途來源已逐檔核對 bytes／SHA／A 基準，介面 App 編譯原 PID27645 wait 0、sourceStable=true，stdout／stderr SHA 相符；[interface-handoff.json](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/data-worker/interface-handoff.json) SHA `9cb173dc26a52d9ae487f326ad5286e52807e9d3b806e200aa36f981d70e5be0` 已轉 E 消費。E 的 [PanelEditorChecks-2](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/ui-worker/evidence/PanelEditorChecks-2/stdout.json) 原編譯／執行 wait 均 0，23 項正式選取／預覽／撤回／放棄修改模型檢查通過、NSApp=false、輸出 SHA 已核對；這是中間版本的限定證據，尚非最終合併版通過。

Controller 增加套件內唯讀入口是為保留已提交 session 的 node IDs／資產引用，原生成守門與公開 API 保持，沒有新增儲存系統、DB schema、執行引擎或 timer。T0 本輪又發現 E 的同 scope 讀取失敗清空舊內容，以及 staticRequest 完成被較早動態 callback 的 join 阻塞兩個具體缺口，已回原 E 局部修正與必要反例，未另開重複包。前置 fixture／編譯細節與等待共用來源耗時較高，已用固定中途介面解開相依；下一步只完成這些受影響檢查、固定兩包最終來源，再交 A 精確整合，不建通用測試框架或重播舊套件。原 FAIL／warning 保留，各層案例數不相加為完成率。

本刻 T0＋D＋E 活躍 3、A idle，child0；無新 App／GUI／runtime／簽署／系統操作。原 GUI 八項未驗證、B SYSTEM STOP／C hold、P3／P4／P5 其餘缺口、人工 P6 與另授 P7 保持，完整 v3 及日用首版未完成。下一筆方向回顧預定 01:41 +08，只記實際時間，不補記缺失回顧為準時。本次更新前備份：`revision-156/README-before-0041-direction-review.md`。

00:43 +08，T0 讀回 `NativeWorkspace` 的 commitVersionContext／restoreVersionContext／restoreFailedRollbackContext，確認三者替換 editor 並重置 modules，卻不走 scripts.documentChanged。E2 writer 因此精確增加自己副本的 `NativeWorkspace.swift`，僅在這三個既有成功轉換位置補靜態 panel scope 失效／重讀；不得重置動態 activation、改原回復條件或新增 runtime 測試。其餘常規文件路徑沿用已有 scripts.documentChanged。驗證限於受影響編譯、static scope 舊回覆拒絕模型與三個實際 call-site；此修正對應已指定的切換／回退要求，不擴成新版本框架。

### FULL-V3 revision 157：靜態 Panel 兩包限定接受，交原 A 整合（2026-10-15）

T0 已讀回 D 最終五份 `integration-source` 及 E 六份 `integration-fixed`，逐檔核對 source bytes／SHA、大小與 A 的 before 基準，並讀取關鍵實際差異。D [最終 manifest](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/data-worker/source-handoff.json) SHA `076520cd2b97d227bb2415338915c15b09bcd9dde89c14c38577b99badd5af17` 是本次整合來源；E 的 [六檔 manifest](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/ui-worker/source-handoff.json)所列 interface-only D 副本不得回灌。D 新增來源／參數 report 綁定與 production scope 比對；Controller 原生成 guard 保持，已提交內容讀取不採用或清除草稿。E 的樣式／圖示／顏色往返、靜態獨立來源、三處版本 context hook、同 scope 失敗保留完整內容並標 UNKNOWN，以及獨立 await 的有界 UI callbacks 已納入固定產品來源。

D [原資料結果](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/data-worker/evidence/data-run-3/stdout.json) 14 項通過，原編譯 PID29325／資料程序 PID29474 wait 均 0；[最終 App 編譯](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/data-worker/evidence/final-app-build-1/receipt.json) PID29479 wait 0。E [靜態／混合模型](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/ui-worker/evidence/StaticPanelChecks-1/stdout.json) 32 項與[最終外觀編輯模型](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/ui-worker/evidence/PanelEditorChecks-3/stdout.json) 23 項通過，各原 compile／model wait 0；[最終 App 編譯](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/ui-worker/evidence/app-build-6/completion.json) PID28989 wait 0。T0 核對兩份各 429 個最終 source pins、E 兩組各 353 個 inputs 及原 stdout／stderr SHA，source/inputStable=true。這些純資料程序 NSApp 為 nil，不代表 App／GUI 執行；案例數不合併為完成率。

D 第一次資料程序因自建目錄缺少而 wait −5，第二次為 12 PASS／2 FAIL，原件保留。第二次根因是 checker 將 stringToken 編碼後輸入與未編碼文字比較，且失敗後未清掉該自建草稿；修正為比較完整前後 NativeFormInput，並用 defer 清理自建草稿，原 source/vector/revision/metadata 判準未放寬。E 原 missing fixture、編譯錯誤及現有 warning 同樣保留。限定接受來源、個別編譯與指定資料模型；`NativeAppModules.staticPanelConfigurations()` 在普通 workspace 的正向呼叫仍僅來源／編譯證據，實際 GUI、真 worker、Surge module 等價及完整 P5/v3 未驗證。

整合包 `FULL-V3-STATIC-PANEL-A2` 續用原 A `01a12b95-f760-7e92-aa80-6d35d4ad71db`／local，既有 Sol／max 設定保持、actual serving UNKNOWN、child0。A 是 `.build/full-v3-automation-1/staging/` 本包 11 份產品來源的唯一 writer；隔離輸出限 `.build/full-v3-static-panel-1/integration-a/`。先備份十份舊檔並確認一份新檔原不存在，精確套入 D 五檔與 E 六檔，不改 A Package 或帶入測試 target。只編譯受影響 XiliuApp；已讀 Package，NativeRuntimeAgent 不依賴本次改動的 App／NativeUI，故不重編無關 Agent。加一份小型純資料接線檢查，涵蓋完整 module compiler → 最終 configuration projection → App adapter/detail、靜態零動態呼叫及完整模組 blocker；不重播 D/E 全套，也不建立假 registry 來補普通 provider 實測。

派發前 A idle、會話內只有 T0；D/E 正在收尾，保守預留 T0＋D＋E＋A 共 4，總上限 5，全部 child0。此序列由最終來源相依所需。根 Sources、既有候選、原 GUI／runtime 證據不變；不啟動 App／Agent／Core／ScriptWorker、網路／po0fw，不建立或簽署 App bundle，不碰私鑰／helper／系統網路。B SYSTEM STOP、C hold、原 GUI 單次批准已消耗及八項未完成保持。下一筆 T0 方向回顧仍預定 01:41 +08；本段為包驗收，不冒充小時回顧。更新前備份：`revision-157/README-before-static-panel-acceptance.md`，SHA `44106e0e82dcab7bfe0912a78f5c8f388b39febd8cf2b4af408aa6b8c6801d94`。本專案非 Git，不初始化或 commit。

00:58 +08，原 A 的續接訊息已被工具接受，後續 wait_threads 確認 active／inProgress；本次省略 model／thinking 以保留原接受設定。D/E 已收到限定接受與只收尾、不再改固定來源的通知；尚未以訊息接受或工作開始代替 A 合併驗收。

### FULL-V3 revision 158：靜態 Panel 合併編譯與資料接線限定通過（2026-10-15）

原 A 已精確合併 D v2 五檔與 E 六檔至 `.build/full-v3-automation-1/staging/`。T0 逐檔讀回實際 A／after／固定來源 bytes，核對十份原備份及一份新檔原先不存在；原 428 個來源 pins 除指定修改外保持，Package SHA 未變。[整合 manifest](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/integration-a/integration-manifest.json) SHA `999949d65f8a612973c32b9012133b65a711a1350aba42a9021986554c6670c0`；[實際 diff](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/integration-a/integration.diff) SHA `4c2a7511ab2495366f9c177467fa48df98bda6badc93d3c5502103c7d5adf0af`。沒有帶入 E 的中途 D 副本、D test target 或其他產品變更。

合併版 [XiliuApp 原編譯回條](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/integration-a/build-evidence/XiliuApp-receipt.json)：原 PID30059、原 Popen wait 0、sourceStable=true，01:01:22–01:03:33 +08 完成。T0 核對 429 份最終編譯來源、原 stdout／stderr 及未執行 binary 的大小與 SHA。完整輸出有 74 個不同的帶位置 warning；其中 NativeAppModules.swift:272:52 為本次 D 新行對 non-optional upstreamCommit 使用冗餘 `??`，沒有生效的 fallback 分支。保留警告，不宣稱全部原有或零新診斷，也不為這一非功能警告重寫已固定來源或重編。NativeRuntimeAgent 依賴不受本包影響，未重跑。

[一次小型資料接線結果](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/integration-a/check-evidence/attempt-1/data-check.stdout.log) 7 項首次通過；[原回條](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/integration-a/check-evidence/attempt-1/completion.json)保存編譯 PID30475、資料程序 PID30482、兩份原 wait 0、inputStable=true。T0 讀完整檢查源碼與原 JSON，核對 359 個 inputs、原 stdout／stderr／binary SHA 及實際連結命令排除 Application.swift.o。檢查使用真模組原文與完整 NativeModuleAdapter.compile，接到最終 configuration projection、App adapter／detail，驗證全文與外觀字面、module／version 來源、無虛構成功／時間／freshness、靜態操作零動態 load，以及完整模組有 blocker 時不發布可顯示子集。NSApp 前後 nil；loader 為指定編譯鏈的注入入口，普通 workspace provider 正向呼叫未執行。這是合併版本的新交界證據，沒有重播 D14／E32／E23 或舊套件。

T0 限定接受本包來源、合併編譯與資料接線；A 沒有新增產品修正或整合失敗，D/E 原 FAIL 完整保留。D/E 已 idle；A 只完成必要交接後結束，所有角色 child0、沿用已接受設定，actual serving UNKNOWN。本輪未啟動 App／GUI／Agent／Core／ScriptWorker／HTTP／po0fw，未建立或簽署新 App bundle，未觸碰私鑰、helper／TUN 或系統網路。

普通 `NativeAppModules.staticPanelConfigurations()` 的正向 workspace 流程、實際外觀／點擊／全文選取／視窗生命週期、真 worker 與完整 F36／P5/v3 仍未驗證。舊 GUI 單次授權已消耗，八項未執行；原 App19662 wait 0 只證明原程序退出，logical joins 未驗證。B SYSTEM STOP、C hold、P3／P4 剩餘項、P6 人工簽署與 P7 另授安裝／TUN 保持，不能宣告日用首版或完整目標已完成。必要檢查已通過，本批停止追加檢查；下一次每小時方向回顧仍預定 01:41 +08。本次更新前備份：`revision-158/README-before-static-panel-integration.md`，SHA `0fa46df9790a5f8c34c5a6c98036bee14180a17430b7479976397a80c6c4dcf2`。非 Git，不初始化或 commit。

收尾：[A 交接](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/integration-a/HANDOFF.md)及[限定完成回條](/Users/lijt/項目/macos代理/.build/full-v3-static-panel-1/integration-a/completion.json)已於 01:13 +08 保存，T0 全文讀回，原 PID、結果、來源與未驗證界線一致。本批 11 檔整合交付完成，不提升完整 v3 或普通 App 驗收狀態。


### FULL-V3 revision 159：腳本全文結果與同次執行資料一致性（2026-10-15）

依主方案 5.2「腳本編輯器的 mock 輸入、執行結果及獨立日誌」與 F34，T0 確認 revision158 A staging 的 NativeScriptsView 只顯示前 32768 bytes 且無截斷標示；NativeAppScripts.execute 分別發布 run、result、logs，讀取後未核對原文件，分頁亦未驗證 receipt 長度／SHA 或空頁進展。選取另一來源未失效舊輸出。這些是已核實的來源缺口，尚非普通 GUI 重現。

| 工作包／角色 | 唯一寫入範圍 | 交付與必要驗收 |
| --- | --- | --- |
| FULL-V3-SCRIPT-OUTPUT-D3／原 T1-D | `.build/full-v3-script-output-1/data-worker/` 的副本 NativeAppScripts.swift、新 App internal NativeScriptRunOutput.swift；自己隔離 build/cache/checks | 同原 owner／root／文件／來源的完整分頁，長度與 SHA 驗證，兩份 bytes 和同次 terminal receipt 原子發布；少量頁面異常及過期回覆模型、受影響 App 編譯。 |
| FULL-V3-SCRIPT-OUTPUT-E3／原 T1-E | `.build/full-v3-script-output-1/ui-worker/` 的副本 NativeScriptsView.swift、新 NativeScriptOutputView.swift；自己隔離 build/cache/checks | 結果與日誌分開的完整唯讀可選取文字，明示未讀／讀取／失敗／非 UTF-8；來源與版本清楚，保持明示揭露。實際共用模型的呈現檢查與受影響 App 編譯。 |

共用介面由 D 唯一實作：`NativeScriptRunOutputSnapshot: Sendable` 含唯讀 `receipt: NativeScriptRunReceipt`、`result: Data`、`logs: Data`，提供驗證建構及 `matches(_ receipt: NativeScriptRunReceipt) -> Bool`，比較完整 terminal receipt 身分及內容，不只 run UUID。`NativeScriptRunOutputState: Sendable` 為 `.empty`、`.reading(runID: UUID)`、`.ready(NativeScriptRunOutputSnapshot)`、`.unavailable(runID: UUID, message: String)`。NativeAppScripts 以 `@Published private(set) var outputState` 單次發布；原 result/logs 改為只回傳與目前 run 匹配的 ready snapshot 的唯讀相容值。E 先完成不依賴 D 的唯讀全文控制項，再消費 D 固定實際來源，不造 stub 或互寫。

D 在本地累積 result 與 logs；兩者全部符合原 terminal receipt 的非負長度、完整 SHA、每頁 32768 上限、連續 offset、非空進展及精確 complete 才發布 ready。空輸出須有零長度及正確空值 SHA；早結束、超量、空未完成頁、讀取／儲存失敗或缺失 digest 均不可冒充成功。不得因 UI 設定新增比既有 worker 更低的輸出限制。輸出保留原 Data，無效 UTF-8 不用替換字元偽裝全文。分頁固定實際回傳 terminal receipt 的原 NativeRuntimeClient 與 NativeDirectoryPin，不因每頁 call 自動連新 owner；保留原回條、Logbook 記錄及 admission／cancel／join 契約。每個 await 前後核對原 editor、epoch、basis、資料根及選取來源，取消或切換後的舊回覆不可發布；失敗僅在同 scope 發布 unavailable，不重送、不留下半套輸出。原完成回條／儲存資料不被此 UI 失效刪除。

E 以 ready snapshot 與目前 run 完整匹配及選取來源相符為顯示前提；未匹配不得顯示舊 bytes。resultReveal 保持預設關閉，明示操作後才顯示獨立結果／日誌全文與 bytes 數；使用現有頁面內的唯讀 NSTextView 類型控制項，不開新視窗或搶焦點、不新增匯出／歷史快取功能。長行、多行與跨 32 KiB 的 UTF-8 均保留，無效 UTF-8 明示無法文字呈現、raw bytes 保留。原 mock／一般手動執行及舊 active 版本須有清楚 provenance，不能誤標成目前編輯版本。

兩包以 revision158 A staging 為唯讀基準；A staging／根 Sources／既有 candidate、fixture 與所有歷史證據不變。只執行不建立 NSApplication 的資料／模型檢查與編譯，build jobs=2、輸出及 cache 隔離。App／GUI／Agent／Core／ScriptWorker runtime、外部 HTTP／通知／po0fw、bundle／簽署／私鑰／helper／TUN／系統網路均不在本包範圍；不得變更公開 API、Transport 契約或 database schema。真正相依的整合待兩包接受後交原 A，T0 不承做實作／測試。只新增直接相關少量檢查，不重播已接受全套或新增通用框架。

派發前 D idle70、E idle59；會話內活躍樹只有 T0，A 已完成 revision158。預留 T0＋D＋E=3，A 後續整合另占 1，總上限5且本批 child0。續用 D `01a13ae9-ca9a-72e0-8212-852897831571`、E `01a13ae9-dd79-7cb3-acd8-9b880f4f46d3`／local，既有工具接受 Sol／max 記錄保持，續接省略 model／thinking；actual serving UNKNOWN。B SYSTEM STOP／C hold、原 GUI 八項未驗證與單次批准已消耗、P6 人工簽署／P7另授保持。本批尚未實作／驗收通過，下一筆小時回顧仍預定 01:41 +08。事前完整備份：`revision-159/README-before-script-output-dispatch.md`。

01:25 +08，D/E 續接均已觀察到 active（D71／E60），本批正式派發。T0 補充真實新來源例外：`creatingSource` 時 selected 為 nil，但未採用 candidate 合法支援 mock。上述「選取來源」應包括本次 mock／syntax 正在使用的 candidate.record／candidate.version；不得因 nil selected 隱藏合法候選輸出。D 固定該有效來源與候選版本供 await scope 比對，E 接受同一仍存在候選的明確來源／版本並標示未採用候選；撤回或替換候選後不能把它掛在另一來源下。這是保持現有 mock 契約，不增加新執行權限。兩者共用判斷由 D 的實際來源固定，E 不自造替身。

T0 另核對 NativeWorkspace 的 commitVersionContext／restoreVersionContext／restoreFailedRollbackContext 會替換 editor 而不呼叫 scripts.documentChanged。D 的共用顯示來源守門需在讀取 ready 後仍核對原 editor／root／basis，E 使用同一實際方法，避免已完成舊輸出在同 source ID 的另一文件顯示；不擴寫 Workspace 或重置無關 runtime。此要求已同步 D/E，仍在原兩檔各自範圍。


**T0 方向回顧（實際 2026-10-15 01:41 +08）**：本小時已完成 revision158 的靜態 Panel／普通外觀十一檔合併與七項純資料接線限定驗收，原 A 已交接結束；目前 D3／E3 正補主方案5.2／F34 已核實的腳本32KiB截斷與非同步混合輸出。產品寫入仍限D兩檔／E兩檔、各自隔離副本；沒有新增排程、儲存架構、歷史快取或與首版無關功能。T0讀回D的生產分頁collector及本批AppScripts差異、E的全文唯讀控制項與嚴格標準UTF8 scalar decoder；此刻D尚未交固定介面或編譯結果，不能先接受本批整合。

E的 [ScriptOutputTextChecks-2 原結果](/Users/lijt/項目/macos代理/.build/full-v3-script-output-1/ui-worker/evidence/ScriptOutputTextChecks-2/stdout.json) 十項通過，原編譯PID32134與模型PID32138 wait均0、inputStable=true、NSApplicationCreated=false；T0讀全部原JSON並核對stdout SHA `25c297dc7f4bf23e0c617c67b5cf194cb239970bb97af25a305e425d63c18be1`。長Unicode／長行、末尾與CRLF／空行、真正空值、非法UTF8、NUL、BOM均有模型證據；這只對應當時文字控制項來源，非最終D/E接線驗收或NSTextView實際繪製／捲動／選取。首輪BOM被Foundation解碼移除的FAIL及後續新版initializer需macOS15的編譯wait1保持；現已改用符合原macOS13下限的標準解碼方式。受影響修正與重驗有具體失敗依據，不以重複全套測試堆積完成率。

方向判定：有可覆核源碼與文字資料進展，仍在原完整功能階段；未偏離7.1c，未新增無關功能。下一步固定D介面供E接線，兩包最終驗收後才由原A做少量整合；普通GUI／同owner真reader與完整P5仍缺證據。活躍T0＋D＋E=3，全部child0，A idle且預留後續整合；設定沿用已接受Sol／max，actual serving UNKNOWN。原GUI單次授權已消耗、八項未完成、B SYSTEM STOP／C hold、P3／P4剩餘項、P6人工簽署及P7另授安裝／TUN保持。本小時無App／GUI／Agent／Core／ScriptWorker／HTTP／po0fw／簽署／系統操作。下一筆回顧預定02:41 +08，僅記實際發生。更新前備份：`revision-159/README-before-0141-direction-review.md`。

D 已固定 [interface-handoff.json](/Users/lijt/項目/macos代理/.build/full-v3-script-output-1/data-worker/interface-handoff.json) version1，SHA `b903864b5ce165720241a19aaeee5d86b9fbac49880317484c5723cd7b489253`，目前明示 SOURCE_INTERFACE_ONLY／編譯與資料未驗證。T0 核對兩份 fixed bytes、SHA、長度與 A before 基準後已轉 E 接線：新 RunOutput `2d3ca7654e356eccaba1fddddfa6a005172975e8cb7b781fb1f68a7278fbe4f4`、AppScripts `6ea76dca5a21d37d4e82cab2866e00fbeafdb39b180ce12e9e092277c2353a3e`。新增的實際共用入口為 `visibleOutputState`／`currentOutputSnapshot`，包含 editor／root／basis／owner 守門；`outputDisplaySourceID` 兼顧 candidate／selected。E不得直接用原始outputState代替顯示守門，也不修改D來源。最終整合仍取D已接受最終版，非此介面複本。

D3 最終兩檔已限定接受：[source-handoff.json v3](/Users/lijt/項目/macos代理/.build/full-v3-script-output-1/data-worker/source-handoff.json) SHA `02ebe8d8b8116251b89608303fc54905576d975ee620e4b8f3ccdfbe7631692e`，AppScripts `b4051f110795a53df0c61ed67fb1fd17157328eb9e1264d4f5ae39219fca6597`、RunOutput `16919015b7f03fdcd0e871a6df89775e8d1e91652ebd38aa921101c2919892fe`。T0讀完整差異、最終HANDOFF／completion，逐檔核對fixed/live/before/長度；最終App-build-2 PID33896原wait0、430 pins與最終源碼相符，stdout SHA `f34e9e77ff4defbd25f9069b35cf6db0a63aa0c2e16cbca4804ef9a85671caff`及stderr已核對。data-build-3 PID33583與data-run-1 PID33653原wait0，14項全部PASS原JSON及stdout SHA `09bfc5b6211ac32003544d89d8a7bb0e7bf3b9a9eed82c73eb7bb84c757eb1c1`已核對。

D最後兩處必要補強為candidate完整record/version指紋，以及有效執行context優先的displaySourceID；後者只重編App、未重播collector。原data-build-1 checker建構錯誤FAIL保留，改用正式Codable decoder而未修改Transport。原support-pins保存，最終兩份測試副本與正式來源／checker相等；**data-build-3前沒有獨立Tests pins，sourceStable只涵蓋Sources/Package，Tests全程穩定未記錄**。接受層級為來源、App編譯與注入reader/scope資料，NativeAppScripts普通控制、真owner／版本切換與GUI仍未驗證。D已idle101，未合併A；E仍在交接收束，T0已核對其App-build-4原wait0／431來源pins與25項presentation原結果／355輸入pins，不在固定來源交付前派A。此等待為最終來源相依。


### FULL-V3 revision 160：腳本完整輸出兩包限定接受，交原 A 整合（2026-10-15）

D3 限定接受及證據界線已記在 revision159。E3 最終 [source-handoff.json](/Users/lijt/項目/macos代理/.build/full-v3-script-output-1/ui-worker/source-handoff.json) SHA `cba86ae178b99eb76727a28a4dd5b2535821f289f34e3fdfa62e36d6134ba569`，NativeScriptsView `ca4449f2a63ab2e6b0c9858301453d3839498a541582f09a84bd560f4a3c6ddd`、新NativeScriptOutputView `b6af2d953fc2aa1cb7dec07d365568b7c49f6fe4c5287d03311bcc8d6fb24fde` 已逐檔核對fixed/live/bytes/A before。T0讀全部呈現源碼／diff、checker及原JSON；App-build-4 PID33347原wait0，431 before/after來源pins一致且符合目前來源，stdout SHA `7b39b5ac03f14f38b0bd9494e1eeea18a4737093de33671038ead0e4754fad8c`與stderr已核對。ScriptOutputPresentationChecks-2編譯PID33758／模型PID33762原wait0，25項PASS、NSApp nil、355輸入pins及6個輸出pins已核對，stdout SHA `bfd8b2a68fd4d3a7168de382f60faa6e18215b3b2cec82793a0da3fa9bd49f0f`。

E先前10項文字檢查對應較早控制項版本，嚴格decoder保持不變；後續UI接線使其中4個object輸入改變，不能宣稱舊10項是最終全來源重跑。25項最後呈現檢查使用D固定介面v1與注入的scope-gated值；真NativeAppScripts getter／原owner、實際GUI繪製／捲動／選取仍未驗證。原BOM解碼FAIL、macOS15 API編譯FAIL及checker receipt初始化編譯FAIL保留；修正保持原macOS13下限及Transport契約。E只完成交接文檔後結束，不追加產品或檢查。

整合包 `FULL-V3-SCRIPT-OUTPUT-A3` 續用原A `01a12b95-f760-7e92-aa80-6d35d4ad71db`／local，已接受Sol／max設定保持、actual serving UNKNOWN、child0。A是 `.build/full-v3-automation-1/staging/` 四份產品檔的唯一writer：D最終v3的NativeAppScripts／NativeScriptRunOutput，以及E最終的NativeScriptsView／NativeScriptOutputView。先保存兩份舊檔before、確認兩新檔原不存在，精確合併四fixed bytes並保持其他來源及Package不變；E的D介面複本與D自建check target均不作整合來源。輸出／build／cache限新 `.build/full-v3-script-output-1/integration-a/`，jobs2。

只編譯受影響XiliuApp，不重編無關Agent；加一份不建立NSApplication的小型接線資料檢查：合併後實際production collector → 同terminal snapshot → E實際presentation，長UTF8含BOM及尾端、結果／日誌分開／明示揭露、同UUID但完整receipt變動後拒絕舊快照。reader／回條／scope為注入，精確記錄該界線；不重播D14、E10／25整套，不造假live owner或新測試框架。記錄原Popen/wait、原stdout/stderr/sha與實際完整輸入pins，保留所有新舊FAIL。

派發前A idle43、D idle101，E active僅交接收尾；預留T0＋A＋E=3，全部child0、上限5，會話內未新增代理。T0管理及針對性驗收，不代替A整合／測試。根Sources／固定candidate／fixtures／歷史證據保持，App／GUI／Agent／Core／ScriptWorker／HTTP／po0fw runtime、bundle／簽署／私鑰／helper／TUN／系統網路仍不在本包範圍。B SYSTEM STOP／C hold、原GUI八項未驗證與單次授權消耗、P6人工簽署／P7另授保持。下一筆小時回顧預定02:41 +08。本次更新前備份：`revision-160/README-before-script-output-integration.md`；非Git、不初始化或commit。


### FULL-V3 revision 161：腳本完整輸出四檔整合與資料接線限定接受（2026-10-15）

原 T1-A 完成 revision160 的四檔精確整合：NativeAppScripts.swift、NativeScriptsView.swift 及兩個新檔 NativeScriptRunOutput.swift、NativeScriptOutputView.swift。T0 核對 D/E fixed bytes、A 實際 bytes、兩份 before 備份及新檔原先不存在，原 429 個來源 pins 僅兩份舊檔改變、新增兩檔；Package 與其他來源保持。[整合 manifest](/Users/lijt/項目/macos代理/.build/full-v3-script-output-1/integration-a/integration-manifest.json) SHA `0447aa35daa49829e8640d9495b25bd02843ad74b3671e4cb37fff7581c8aaa2`；[實際差異](/Users/lijt/項目/macos代理/.build/full-v3-script-output-1/integration-a/integration.diff) SHA `190428dcde87e2dfb640aff64b0e78d54147e452475c6d3e60529931830b979f`。沒有合入 E 的中途 D 介面副本或 D 測試 target。

[XiliuApp 原編譯回條](/Users/lijt/項目/macos代理/.build/full-v3-script-output-1/integration-a/build-evidence/XiliuApp-receipt.json)：原 PID34835、原 Popen wait 0、sourceStable=true，02:13:46–02:15:53 +08 完成。T0 核對 431 份最終編譯來源、stdout／stderr 及未執行 binary 的 bytes／SHA；stdout SHA `fd522c6aba0b948fffeb967f674a3e6dc4c76d33dcc3ce5dcbcb9c976cc17609`，完整編譯 warning 保留，不宣稱零警告。未重編不受影響的 RuntimeAgent。

[最終小型資料接線原結果](/Users/lijt/項目/macos代理/.build/full-v3-script-output-1/integration-a/check-evidence/attempt-2/data-check.stdout.log)六項全部通過；[原回條](/Users/lijt/項目/macos代理/.build/full-v3-script-output-1/integration-a/check-evidence/attempt-2/completion.json)記錄編譯 PID35339、資料程序 PID35343、兩份原 Popen wait 0、inputStable=true。T0 讀完整最終 checker 與原 JSON，核對 369 個輸入 pins、五個輸出 pins 及連結命令排除 Application.swift.o。正式 production collector → terminal snapshot → 實際 presentation 共用來源接線，112795-byte 結果分四頁、51030-byte 日誌分兩頁，逐 byte 核對全文 UTF-8、BOM／CRLF／Unicode／尾端，保留明示揭露及兩份獨立長度；同 UUID 但 controlsJoined 改變時拒絕舊 snapshot，原 Data 保持。stdout SHA `c30c6e0396edb5e159f4e19573af679d090f9ed983729dd1018aa472aaf94007`；NSApp 前後 nil。

原 attempt-1 的編譯 PID35195／資料 PID35199 均原 wait 0、六項 PASS，並非失敗。T0 指出 String == 不能證明 UTF-8 逐 byte 相等後，A 保留原 checker／inputs／回條，只把對應斷言加強成 utf8.elementsEqual，重驗同一小型檢查；產品來源未改、沒有重編 App 或重播 D14／E10／E25。原 attempt-1 的來源 pins 與目前 checker 的差異屬這次已保存修訂，不能宣稱它對應最終 checker。

本包接受範圍為四檔來源、合併編譯及注入資料接線。reader／terminal receipt／scope／owner-validity 仍為注入，未執行 NativeAppScripts 普通 execute、真 owner reader 或真版本切換；NSTextView 實際繪製、捲動、選取、視窗與完整 P5/v3 仍未驗證。D/E 原 FAIL 與 D data-build-3 缺 Tests 前置 pins 的限制保留，不回填。必要檢查已通過，停止追加本包檢查；A 僅保存交接後結束，D/E 已 idle，全部 child0，沿用已接受設定、actual serving UNKNOWN。

本輪未啟動 App／GUI／Agent／Core／ScriptWorker／HTTP／通知／po0fw，未建立或簽署 bundle，未觸碰私鑰、helper／TUN 或系統網路。舊 GUI 單次批准已消耗，八項未執行；原 App19662 wait 0 不能代替 logical joins。B SYSTEM STOP／C hold、P3／P4 剩餘項、P6 人工簽署與 P7 另授安裝／TUN 保持，不能宣告日用首版或完整目標完成。下一次小時方向回顧仍預定 02:41 +08，未發生者不補記。更新前完整備份：`revision-161/README-before-script-output-acceptance.md`。非 Git，不初始化或 commit。

收尾：[A 交接](/Users/lijt/項目/macos代理/.build/full-v3-script-output-1/integration-a/HANDOFF.md)及[限定完成回條](/Users/lijt/項目/macos代理/.build/full-v3-script-output-1/integration-a/completion.json)已於02:27 +08保存。T0全文讀回並核對完成回條引用的實際檔案，來源、原PID／wait及各層未驗證界線一致。本批四檔整合交付完成，完整v3目標仍保持未完成。


### FULL-V3 revision 162：原生日誌截斷修正與背景實測準備（2026-10-15）

上一輪 revision161 完成四檔整合與最終資料接線，屬實質進展。本輪沿主方案5.2／F34核對普通 execute 的真實讀回前，T0確認新來源缺口：ScriptWorker/main.swift 的 log callback 與原生 package NativeOwnedScriptSupervisor 各自使用 prefix(12000)，在既有2MiB整體IPC預算內也會無提示截斷單筆長日誌；NativeScriptOwner只對截後資料產生長度／SHA。revision161保證的是儲存資料讀回完整，不能據此宣稱原始console.log全文已保留。公開legacy NativeScriptSupervisor亦有原限制，保持其公開契約，不直接改動。

另確認App將所有已驗證snapshot的phase.ready一律稱為「完整結果與日誌」，即使原回條status為output-limit／timeout／exception。此次修正區分原執行結果與已保存輸出完整讀回，保留錯誤時可讀診斷資料；不把讀取成功當腳本成功。

| 工作包／唯一角色 | 寫入範圍與交付 | 必要驗證及依賴 |
| --- | --- | --- |
| FULL-V3-NATIVE-LOG-D4／原D | 新 `.build/full-v3-script-log-integrity-1/data-worker/` 副本內 NativeOwnedScriptSupervisor.swift、ScriptWorker/main.swift；必要時一份package純函式helper；自有build/cache/checks | 原生私有請求明確選擇完整日誌；預設legacy維持原12000字元行為。原生路徑不再對單筆完整訊息作prefix，既有2MiB總輸出／256MiB監護／timeout／join及固定身分保持。少量真正生產函式資料檢查與受影響Agent／ScriptWorker編譯；不執行worker。 |
| FULL-V3-NATIVE-LOG-E4／原E | 新 `.build/full-v3-script-log-integrity-1/ui-worker/` 副本內 NativeScriptOutputView.swift；自有build/cache/checks | 使用既有receipt/status/state，不增wire欄位；ready只表示已保存資料完成讀取。output-limit等未正常完成明示部分診斷／可能缺結果，未知status不冒充成功；明示揭露及raw Data保持。小型狀態呈現檢查與App編譯，無GUI。 |
| FULL-V3-NATIVE-LOG-A4-PREP／原A | 新 `.build/full-v3-script-log-integrity-1/integration-a/` 的自建背景checker、fixture及既有封裝／runner適配草稿；先不寫A staging或建bundle | 先固定一次無視窗普通workspace／scripts.execute(mock:true)→authenticated XPC→真JSC→原owner分頁讀回方案。D/E來源接受後再交A整合、編譯及封裝；本階段runtime未放行。 |

D/E均以revision161 A staging固定來源為唯讀基準，不互寫或改A staging。D可用私有第一筆worker請求的明確native完整日誌選項；普通legacy caller不送該選項，原worker預設與公開NativeScriptSupervisor／ScriptExecution bytes保持。訊息形狀、NativeScriptRunReceipt及公開API／DB schema不改；不增加協商框架、第二reader、儲存或排程。新增選項只由package NativeOwnedScriptSupervisor送出，記錄實際契約供A最終編譯整合。全量大小限制保持原生效方式，超限仍為output-limit並由原owner完成wait／FD／callbacks回收。

E的訊息須把成功執行、失敗／取消／超限及未知狀態與資料讀取phase分開；「已保存內容讀取完成」不宣稱腳本全部輸出完整。可讀取原已保存的部分資料，但超限必須清楚顯示，無新重試／自動執行／匯出。現有2MiB限制包含通訊封裝與stderr，不能宣稱2MiB純文字一定可成功；如顯示大小，保留此實際基準。

A準備約四個真JSC的有限流程：未採用候選的長單筆日誌／長結果mock、一次語法檢查後採用保存、同保存來源普通mock、最後一個明確超過既有總輸出預算的mock負例；全部自建非機密腳本，只使用console.log／$done，無HTTP、通知、persistentStore或control。核對原回條的真worker身分及原wait／reader／FD／callbacks／HTTP／control joins，原owner/root讀回長度SHA與UTF8原值一致，原生候選／採用來源provenance、撤回或重開後舊快照不可顯示；不以注入snapshot取代普通getter。必要時把候選狀態與超限案例順序調整為最小合法流程，實際數目於固定入口列明。

同一普通workspace可加入一個無Script的自建static-only模組，經既有取得／採用／啟用及staticPanelConfigurations→adapter的正常路徑，補revision158缺少的普通provider正例：全文與外觀／module版本來源符合，不建立假script／lastSuccess／成功時間，不啟Core或額外worker。此為共享App的整合流程；未重播D/E模型套件、舊GUI八項或已接受Core／HTTP／排程。GUI外觀／鍵盤／捲動仍未驗證。

現階段A只準備固定入口，之後T0核對實際早期branch、閉包、候選／原始元件、隔離root與唯一runner，再判定適用的runtime授權；不以新旗標冒險啟App。封裝沿用已接受自建候選ad-hoc副本方法，禁止私鑰，不能覆寫舊candidate；本次準備不使用會呼叫core version的舊package捷徑。App／Agent／Core／ScriptWorker／NSApplication／GUI實際啟動、外部效果及系統操作目前為0。

派發前A idle59、D idle101、E idle96，list_agents只有T0。預留T0＋D＋E＋A共4／上限5，全部child0；三原handle沿用已接受Sol／max設定，續接省略model／thinking、actual serving UNKNOWN。D/E為兩個不重疊ready修正包先並行；A背景準備可並行，實際整合有最終來源依賴。B SYSTEM STOP、C hold、原GUI單次授權已消耗、原八項未完成、P6人工簽署及P7另授安裝／TUN保持。下一筆方向回顧仍預定02:41 +08。事前備份：`revision-162/README-before-native-log-integrity.md`；非Git，不初始化或commit。


**T0 方向回顧（實際2026-10-15 02:41 +08）**：上一小時完成revision161腳本輸出四檔合併、App編譯及六項最終資料接線，原A交接後idle59；D/E原成果與FAIL界線保留。本輪核對真正生產路徑發現ScriptWorker及package NativeOwnedScriptSupervisor的單筆12000字元截斷，並確認UI把已保存資料讀取成功稱為完整輸出。這兩個具體缺口與主方案5.2/F34相關，修正不新增方案外功能。先前閱讀的public NativeScriptSupervisor不是目前native owner caller；T0已追到真正NativeOwned版本也有同一截斷，未拿legacy路徑代替原生證據。

D4/E4/A4-PREP於02:38各收到原handle續接，已觀察到active：D turn `01a13bb5-465f-7b70-b35c-9ee03a435a0f`、E `01a13bb5-5303-78d3-9923-850929fc433b`、A `01a13bb5-63ed-79c0-aa5a-dadf0b9a35d4`。目前T0+D+E+A=4，上限5、全部child0，原Sol/max設定保持，actual serving UNKNOWN。E的早期rg指向不存在的Transport路徑／尚未新建輸出根，原exit2保留；不是審批攔截、產品或編譯失敗。正確NativeOwned檔位於XiliuCore，T0已核實。

成本與方向判斷：revision161只因UTF8斷言精度加強而重驗同一小型check，產品未改、未重編App；原較弱PASS仍保存。新D包限兩個截斷點與必要私有選項、公開legacy預設保持；E限一份現有呈現檔，A先準備單一無視窗整合流程，沒有新增框架、observer或新排程。原2MiB總輸出、256MiB監護及回收門檻保持，不為測試通過擴容量。必要來源／編譯通過後停止資料層重驗，把普通App→真owner reader的缺證留給匹配候選的一次受限背景流程；其固定入口目前未完成、runtimeGrant未放行。

本小時沒有啟動App/GUI/Agent/Core/ScriptWorker，無簽署／私鑰／helper／TUN／系統網路。原GUI單次授權消耗與八項未完成、B SYSTEM STOP／C hold、P3／P4剩餘驗收、P6人工簽署與P7另授保持。完整v3及可用日常版尚未達成，不把此回顧或來源修正計作完整驗收。下一次方向回顧預定03:41 +08；本次只記實際發生的02:41，事前備份：`revision-162/README-before-0241-direction-review.md`。


**D4 限定接受（02:47 +08 核查，02:52 +08 落盤）**：T0 已讀回兩份最終來源及實際差異，核對最終 manifest、原 A 基準、各次 488 份輸入與原 stdout／stderr pins。D [source-handoff.json](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/data-worker/source-handoff.json) SHA `2f72cd7ea377d5259f097897f569be7b707ec8402d8ecd6e1015a0fd3faa527d` 固定 NativeOwnedScriptSupervisor SHA `6e59e3c6f57f78a4ccb7d0b563bd8c26313055f2d0e5144d59499a2d2cd1fb59` 及 ScriptWorker/main.swift SHA `3897ecda0f56a518d1ec54be70d1e9522f940522b78d27374b1db6dde009a6db`。私有請求新增 JSON Boolean `nativeFullLogs: true`；worker 僅對真正 CFBoolean true 使用全文，缺省／false／其他型別保持 legacy prefix；原生 collector 直接保存原訊息。公開 legacy 來源與原 2MiB、監護、逾時及回收程式保持。

NativeRuntimeAgent 原 PID36353、ScriptWorker 原 PID36639，原 Popen wait 均 0、inputStable=true；這是來源及編譯限定通過，未執行 worker。D 未新增 helper 或鏡像 checker，資料／真 worker 行為未驗證，不把來源推論當執行結果。[D 交接](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/data-worker/HANDOFF.md)與[完成回條](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/data-worker/completion.json)已全文讀回、引用 SHA 相符，原 D 已 idle。E 最終呈現檢查與 A 背景入口準備仍進行中；尚未放行 A 整合或 runtime。原 FAIL、GUI 未驗證及 B STOP／C hold 保持；下一筆每小時方向回顧仍為 03:41 +08。事前備份：`revision-162/README-before-D4-limited-acceptance.md`。


**E4 限定接受（02:55–03:01 +08）**：T0 已讀回唯一產品檔 NativeScriptOutputView.swift 的實際 diff、最終固定來源與完整 checker，核對 fixed/live bytes、A before 及 manifest 的 11 份回條 pins。[source-handoff.json](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/ui-worker/source-handoff.json) SHA `edfb627eb285722804d226aa597ffb346a23bc0591dfb653639e29810c2016ce`；固定產品 14101 bytes，SHA `010bb15516bca1d97f48cb10e812c1c21ca2898a3149bd4e35df80d44efc09d3`。ready 文案只說明本次已保存資料完整讀取，原執行成功／超限／取消／錯誤／未知狀態各自呈現；strict UTF-8、來源／版本／snapshot 守門與唯讀文字控制保持。

App 原 PID36813／wait 0，431 份來源前後一致；[最終呈現結果](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/ui-worker/evidence/NativeLogPresentationChecks-3/stdout.json) 12 項通過，SHA `bffa570a1fa8e1d1b15b2a5721dff7c146ec93d30d80cea8092e3d1dfc6f8360`。原編譯 PID37201、模型 PID37205 均 wait 0，816 個 inputs 及原輸出 pins 已核對；連結排除 Application.swift.o、NSApp 前後 nil。此層使用注入回條與正式呈現模型，沒有 App、owner reader 或 JSC runtime，不代表 GUI 驗收。

兩次 checker 編譯因同一複合條件的 Swift 型別推導逾時而 wait 1，未執行模型；修正只明確陣列／closure 型別及拆開相同 guard，所有條件保留，產品未改也未重編。Python 預檢原寫入外部 cache 的 PermissionError 已保留，後續改為記憶體內語法編譯、沒有提高權限或重試該寫入。App 編譯 warning 保留，不稱零警告。T0 初次核對相對 pins 誤用 ui-worker 根，修正為原 receipt.cwd 後全數核對，該驗收工具路徑錯誤不算產品 FAIL。E 只收尾，不追加測試；A 正完成最小入口與固定草稿，三檔尚未合併、runtime 仍 NOT_GRANTED。下一次每小時方向回顧仍預定03:41 +08。事前備份：`revision-162/README-before-E4-limited-acceptance.md`。


### FULL-V3 revision 163：原生日誌三檔整合與最小背景入口編譯（2026-10-15）

D4／E4 已依 revision162 限定接受並收尾，T0 已全文讀回各自 HANDOFF/completion。T0 另讀回 A 的 NativeScriptFullOutputChecks 草稿、早期 Application branch 及普通來源／模組／原回收方法；初稿負例沒有短日誌標記，現已補固定 marker 與原 bytes/SHA，原 prep-v1 保存。流程固定為同一普通 workspace 的一個 static-only module 正例、未採用候選 mock、syntax 後採用保存、已保存來源 mock、output-limit mock，共四個序列真 JSC。每個 terminal 回條先保存再判斷，原 wait／reader／六個 FD／callbacks／HTTP／control joins、實際退出碼及同 session shutdown 原回條必須保留；超限不要求退出碼 0。此刻只是入口設計接受，尚未編譯或執行。

原 T1-A 續負責 `FULL-V3-NATIVE-LOG-A4-INTEGRATE`，唯一產品寫入為 A staging 的五檔：D4 固定 NativeOwnedScriptSupervisor.swift、ScriptWorker/main.swift，E4 固定 NativeScriptOutputView.swift，既有 Application.swift 的最早 selector，以及新 NativeScriptFullOutputChecks.swift。A 先保存四份 before／確認新檔原不存在，再精確合併三份固定來源；自建入口只使用已核對的普通方法，不加測試替代產品資料。A 的 checker 可處理自身編譯錯誤，但不能為通過而改動三份已接受產品或放寬判準，產品缺陷須回 T0 分派原 writer。Package、根 Sources、其他來源與舊候選／證據保持。

編譯限受影響 XiliuApp、NativeRuntimeAgent、ScriptWorker，使用本包 integration-a 的隔離 build/cache、jobs=2，保留每次原 Popen PID/wait、完整 stdout/stderr、來源與自建 checker／runner inputs 前後 pins。D 的 XiliuCore 變更會影響 App 與 Agent，worker 自身也改動，故三者均需最終合併編譯；不重跑 E12／D/E 舊套件或建立另一資料測試框架。A 可在等待這三個編譯時完成自己的 preparer／runner／packager 草稿；不把非相依的 Python 草稿完成當編譯前置。

原 fixture guard、MemoryVault 邊界及無 OS observer 的隔離路徑保持。Application selector 位於所有 NSApplication.shared 前，以 launch＋CFRunLoopRun 維持 async 主流程；一般產品啟動路徑不改。下一階段先由 T0 讀回 packager／preparer／runner，再決定候選準備與適用 runtime 授權；本階段不建立／簽署 bundle、不執行 App／Agent／Core／ScriptWorker／GUI，不使用會執行 core version 的封裝捷徑。無私鑰、helper／TUN、外部 HTTP／通知／po0fw或系統網路操作。

本次只有 T0 與原 A 活躍，D/E idle、child0；沿用已接受 Sol/max，actual serving UNKNOWN，沒有新對話／模型變更。串行整合是同一 A staging 與最終來源的真依賴；準備草稿與編譯可在同一 writer 範圍推進。普通 GUI、reopen、版本回復及晚回覆競態仍未驗證；B SYSTEM STOP／C hold、舊 GUI 單次 grant 消耗、P6 人工簽署及 P7 另授保持。完整 v3 與日用首版未完成。下一次方向回顧仍預定03:41 +08；事前備份：`revision-163/README-before-native-log-integration.md`。非 Git，不初始化或 commit。


**最終編譯限定接受及候選準備放行**：第一次合併編譯 App37934／Agent38173／ScriptWorker38191 的原 wait exit 均 0、各 489 inputs 穩定，原成功證據保持。T0 靜態審查發現基底 package.json 實為 99658 bytes，而自建 checker 原只允許讀取65536 bytes，會在 workspace 前拒絕準備清單；尚未執行 App，沒有 runtime FAIL。修正僅把該私有測試入口的 metadata 上限調整為256KiB，packager／preparer／runner亦先核對清單實際大小，產品2MiB輸出及wire限制保持。attempt2最終 App38537／Agent38557／ScriptWorker38569 均原 wait exit0；T0 核對三份各489個實際輸入、原stdout/stderr/binary pins與432個Source pins，只改這一份checker，Agent／Worker binary SHA亦保持。三份產品修正沒有變更，不重跑模型或worker測試。

T0 已全文審查最小 packager 與兩個leaf、讀回完整腳本相對leaf的imports／common helpers／單一CLI入口差異，核對基底候選及兩個既有封裝方法的實際SHA。現放行原A做 `A4-PACKAGE-PREPARE`：只使用已核對的最終三產品，複製自建 ad-hoc 基底至全新 `candidate-A-native-full-output-1`，在新副本作明示ad-hoc重簽、更新精確worker／service manifest；保留原worker entitlements、兩個核心與catalog bytes，驗證內外CodeResources及完整files inventory。這不是Apple Development簽署，不讀取或操作私鑰，也不覆寫舊候選；目的僅為後續固定身分的隔離驗證候選。packager只可執行codesign，不能執行App／Agent／Core／ScriptWorker或core version。

候選完成後允許最小preparer建立一次新的空白data／evidence及自建fixture目錄，位於既有A runs/p5-native-full-output-*隔離範圍，保存directory、來源、候選、runner與owner pins。owner／preparation仍為runtime NOT_GRANTED；不得建立runtime grant或啟動runner，待T0核對固定準備結果及適用既有授權。單次執行runner的原Popen/wait、首個非預期結果停止後續case、不重試／替代及保留原回條規則保持。若準備遭安全審批攔截，保存回條並停止該操作，不繞過。T0+A活躍2、其餘idle/hold、child0；下一筆方向回顧仍為03:41 +08。事前備份：`revision-163/README-before-package-preparation.md`。


**03:16 +08 自動審批拒絕，前述候選準備放行未生效**：T0 傳送 A4-PACKAGE-PREPARE 時，工具以 unacceptable risk 拒絕。原理由為「訊息要求 worker 明示以 ad-hoc 方式重新簽署候選；專案規則僅授權 Agent 準備建置／封裝並由使用者在 Xcode 完成 Apple Development 簽署，且禁止暗中降級簽署，未見使用者對此替代簽署方式與目標的明確授權，應先停止並改為不簽署的封裝準備。」該派工沒有送達，前段 T0 的放行不能代替使用者授權，現明確撤回／標為未生效。原工具拒絕文字與目標已保存於[拒絕回條](/Users/lijt/項目/macos代理/.backups/full-function-replan-20261009T011018Z/revision-163/package-dispatch-rejection-20261014T1916Z.json)。

T0 已成功通知原 A：停止 bundle 建立／簽署、preparer 與全部 runtime；只固定並保存已接受五檔、兩次原編譯／版本／pins、三份未執行腳本、fixtures、final-build-selection 與最小交接。沒有改工具、另開任務、改寫簽署方式或製作替代候選來繞過。此時沒有新 candidate、run root 或產品程序；最終仍以 A 收尾回報及磁碟核對為準。原來源／編譯通過保持，普通 static provider、長輸出真 owner reader、四個 JSC 與 GUI 全部未驗證。需要使用者對此具體測試候選的 ad-hoc 簽署方式另作明確決定；完整目標仍 active，不把首次阻塞標為 Goal blocked 或 completed。

前述「候選準備放行」保留為被拒絕的嘗試歷史，本段狀態優先；B SYSTEM STOP／C hold、P6 人工 Apple Development 及 P7 安裝／TUN 界線保持。下一次方向回顧仍預定03:41 +08，未發生者不補記。事前備份：`revision-163/README-before-approval-rejection-stop.md`。


**A4 收尾已核對**：原A於03:20 +08完成後idle，T0全文讀回[HANDOFF](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/HANDOFF.md)與[completion](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/completion.json)，核對19份巢狀檔案pins及五份最終實際產品bytes。最終[manifest](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/integration-manifest-final.json) SHA `1b927d53f21742b557ade9b496440e670607e0cf7632240867e7853d16c3b009`；[diff](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/integration-final.diff) SHA `719960779488be07b60e5dac66bd6ff86c70f2c5e13d6f7c11a5634290fc03b0`；completion SHA `14b8f11b4b558bf7a1c4ac4a2e184bf92511e0a968c0e5b1b4dc74f54340c60f`。磁碟核對新candidate、package-operations、packaging-receipt及p5-native-full-output run roots皆不存在；沒有執行packager/preparer/runner。A/D/E均idle、child0。

本包固定為 SOURCE_COMPILE_ACCEPTED／PACKAGE_SIGNING_APPROVAL_REJECTED／BUNDLE_NOT_CREATED／RUNTIME_NOT_GRANTED。T0 已提出精確授權問題，範圍僅新自建 `candidate-A-native-full-output-1` 的ad-hoc簽署及隔離空根準備，不含產品啟動、私鑰、正式簽署、安裝或TUN；截至本次落盤尚無答覆，不能把等待時間或Goal續行當批准。保留前述拒絕，不重試相依操作，也不改寫Goal為已完成。下一筆方向回顧仍預定03:41 +08。事前備份：`revision-163/README-before-final-source-closeout.md`。


### FULL-V3 revision 164：使用者明確批准新測試候選的 ad-hoc 簽署與隔離準備（2026-10-15）

本輪使用者直接回答原授權問題：「批准此候選的 ad-hoc 簽署與隔離準備」。原問題精確指定 `candidate-A-native-full-output-1`，只允許建立及簽署新的隔離副本、準備空測試資料根；不讀取私鑰、不覆寫舊候選，不含啟動App、正式Apple Development簽署、安裝或TUN。這是新的直接授權，revision163的拒絕及未送達派工原樣保留；不回填為當時已批准。

T0重新核對五份固定來源、最終build selection、三份草稿與fixture manifest均未變；A舊回合completed/notLoaded，D/E原工作已結束，會話內只有T0。預留T0＋原T1-A共2／上限5、child0，沿用原已接受Sol/max設定，actual serving UNKNOWN。此包是唯一新批准的ready包，沒有另派其他工作或重建Worker的理由。原A仍是唯一candidate／run準備writer，T0只管理與核對；產品來源、既有候選及原交接不修改。

續派工作包 `FULL-V3-NATIVE-LOG-A4-PACKAGE-PREPARE`：使用固定的 `integration-a/drafts/package-candidate.py` 建立唯一新候選，僅以 `codesign --sign -` 對新副本重簽，保留worker entitlements及兩個官方核心／catalog bytes，核對內外CodeResources、identifier、manifest、完整files inventory及原候選／原編譯產物未變；之後以固定preparer建立一次空data/evidence與fixture根，保存owner及preparation。保留原packager/preparer PID、wait與stdout/stderr；不執行runner或任何產品，不建立runtime release。任一非預期失敗或安全審批攔截即保存並停止，不重試、不換方式或目標。既有HANDOFF/completion保持歷史，新增最小package-preparation交接即可，不重建驗證框架。

驗收限新候選封裝身分、資料根隔離與空白、runtime NOT_GRANTED及無產品啟動的實際回條；不重編三產品、不重跑來源／呈現模型、GUI或JSC。普通static provider、真owner reader、四個JSC及GUI保持未驗證；B SYSTEM STOP／C hold、P6人工私鑰簽署及P7另授保持。Goal工具目前仍顯示blocked；本次只依新直接授權完成上述準備，不宣告完整目標完成。更新前備份：`revision-164/README-before-user-approved-package-preparation.md`。


**派工已送達**：使用者新授權後的 send_message_to_thread 已成功，原 A 新回合 `01a13cef-ead5-71f0-95fe-efa815d350df` 已確認 active，回覆會先核對固定 inputs，封裝成功才準備空根；runtime仍NOT_GRANTED。thread/host沿用 `01a12b95-f760-7e92-aa80-6d35d4ad71db`／local，未改模型／推理；本次不是重送先前被拒絕的無批准請求。


**08:29 +08 準備結果限定接受**：新[候選package](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/bundles/candidate-A-native-full-output-1/package.json)為94471 bytes，SHA `4f339211dbb61ba5316a25e77f013350ec76183f88bc69d2b600458ee25574d5`。packager原PID48590／wait0，15次codesign原wait均0，三次`--sign -`僅作用於新副本；App／Agent／ScriptWorker回讀均為adhoc、TeamIdentifier not set。186個檔案、兩個官方核心與catalog保留、原candidate／raw products／sources未變及deep strict驗證由固定packager完成；T0讀回原命令、wait及簽章輸出，核對三份新binary實際bytes、輸出pins、CodeResources、manifest service／worker SHA與腳本版本。沒有重新編譯或執行產品。

preparer原PID48756／wait0，唯一新根為 `runs/p5-native-full-output-20261015T002437Z-4783ba44`。T0直接核對0700目錄的owner/device/inode、data／evidence均空、[preparation](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/drafts/prepared-run-native-full-output-1.json)兩份內容一致及owner身分。preparation SHA `99baaf812d383a46c5a8585a05f0699a77c6776118e095a29ba5e5bc0955514f`，owner SHA `8f1f72b0656fa8403e38794a99a35e539271215d8f7feeed0c0d4f1d748dc380`；runtime NOT_GRANTED、runner未執行、沒有runtime release。空根與簽署只證明準備，不能代表真owner reader／JSC／GUI功能已通過。

**原補核FAIL保持**：A在兩份固定腳本成功後另作唯讀readback，原chunk686e92／exit1於第22行失敗；其pin()只回傳path/bytes/sha256，卻把含cdhash／identifier等欄位的完整identity作全dict等值比較，來源與實際schema可直接確認此斷言形狀錯誤。T0獨立核對只接受上述已觀察的候選與空根，不改寫A的FAIL，也不聲稱A其後未執行斷言已通過。[原失敗](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/package-preparation-readback-failure.json) SHA `8c254cdc3eff6665a1bf1b8960eb996958095aff4ddf437edd1a89dd988ba8db`、stop-state及原拒絕保持；沒有重跑、重簽或替代候選。固定runtime runner本身按各pin的bytes/SHA逐欄核對，未發現這個全dict比較，但這是靜態審查，runner仍未執行。

[最終交接](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/package-preparation-HANDOFF.md) SHA `803991e139564d8a66c6de42f3bbeafdebc9ca690a5924faba91af239a142632`、[完成回條](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/package-preparation-completion.json) SHA `485d1ed31b7e17240a052640b5981effbc28040e2996086979b02a7cac3c670c`已讀回，14份引用與先前版本已核對。A在停止覆寫指示送達前已把T0限定接受補入這兩份新交接；寫前版本完整保存為`*-before-T0-acceptance.*`，原failure／stop-state未變。A新回合08:28結束idle101、child0，未新增worker或改模型。

本次可觀察進展為已簽署的隔離候選及空根；應停止重編、重簽、補核重試及重複框架。下一個必要交付是此固定候選、此固定資料根的一次無視窗背景流程：普通static provider與最多四個序列真JSC，核對長輸出／超限診斷及原owner收束；現有批准明確排除啟動，必須取得新的執行授權才可開始。觀察逾180秒保留UNKNOWN及原wait，不以時間到推定退出、不重啟替代。普通GUI、B SYSTEM STOP／C hold、P6人工簽署與P7另授保持，完整目標未完成；不把本包準備完成改為Goal complete。事前備份：`revision-164/README-before-package-preparation-acceptance.md`。


### FULL-V3 revision 165：使用者批准固定候選的一次背景驗證（2026-10-15）

使用者於 00:31:04Z（08:31 +08）直接回答原問題：「批准此候選的一次背景驗證」。批准僅作用於既有 `candidate-A-native-full-output-1` 與固定空根 `runs/p5-native-full-output-20261015T002437Z-4783ba44`，允許啟動一個無視窗 App、其 Agent，依序最多四個 ScriptWorker；驗證普通 static Panel provider、候選／已保存長輸出、語法檢查、預期 output-limit 診斷及正常回收。此批准補足 revision164 明確不含啟動的界線，舊簽署審批拒絕與 A readback FAIL 不變。

續用原 T1-A `01a12b95-f760-7e92-aa80-6d35d4ad71db`／local，原設定不變、actual serving UNKNOWN。T0＋A 預留 2／上限 5、child 0；其餘 idle／hold，沒有新派工包。A 是 runtime grant、單次 runner 與本次證據的唯一 writer；T0 只管理及核對。來源、候選、固定 runner／preparer 與既有交接均不修改，不重編、重簽、重跑準備或修復先前 readback。

固定 preparation SHA `99baaf812d383a46c5a8585a05f0699a77c6776118e095a29ba5e5bc0955514f`、owner SHA `8f1f72b0656fa8403e38794a99a35e539271215d8f7feeed0c0d4f1d748dc380`、package SHA `4f339211dbb61ba5316a25e77f013350ec76183f88bc69d2b600458ee25574d5`、runner SHA `2548a92cf4032756e408c247c54f1177d557b27eb324abc45244dd630b25e548` 及 signed App SHA `0ae2cdd8323a20c970af307ce07aab04b143258352c7ab355141f96d25345ad5` 沿用。A 可新增一次 `integration-a/runtime-release-native-full-output-1.json`，以本次直接人類批准綁定上述 pins 及 preparation 的精確 argv；grant 放在 evidence 外，不能改寫原 preparation 的 NOT_GRANTED 歷史。

只可執行固定 `integration-a/drafts/run_prepared.py` 一次，保存原 caller／Popen／wait、stdout／stderr、App report、各 worker 原 receipt、完整結果及日誌 bytes、output-limit 診斷與原 owner shutdown。首個非預期結果即停止後續案例，保留 FAIL 與未執行項；不重試、不另開替代 App／runner、不 kill、不改驗收斷言。逾 180 秒未退出時保存 UNKNOWN 並維持原 wait，不推定已退出或自動恢復。安全審批攔截則保存原回條並停止相依操作，不換工具／模型／任務繞過。

無 NSApplication／視窗／activate／前景操作；不啟動 Core、不做外部 HTTP 或通知，不碰私鑰、真實使用者資料、系統安裝／服務／helper／TUN。普通 GUI、reopen／版本回復／晚回覆、完整 P5、B SYSTEM STOP／C HOLD、P6 人工簽署及 P7 另授保持。完整目標未完成；目前記錄為 RUNTIME_EXPLICITLY_APPROVED／NOT_YET_DISPATCHED，不以此宣告驗收通過。事前備份：`revision-165/README-before-user-approved-background-runtime.md`。

**派工已確認**：直接授權後的 send_message_to_thread 成功送達；原 A 新回合 `01a13cfb-0243-7882-81e1-8c9612ddfd0e` 已觀察為 active（cursor104），明確承接固定 grant／runner、首個失敗停止與原 wait 規則。未更改設定或新增工作者；此時結果尚待回收，不把派工成功當成產品驗收。事前備份：`revision-165/README-before-confirmed-runtime-dispatch.md`。

**本次結果已覆核：FAIL，有限 static provider 成果接受，其餘停止。** 原 caller50476 在 00:35:08Z 啟動固定 runner50477；唯一 App50478 在第一個 `candidate-mock` 收到 `outcomeUnknown: 連線已失效；不得盲目重送套用`，App 原 wait1、runner 原 wait1，00:35:19Z 兩個 wait 均已返還。沒有逾180秒、重試、替代程序或 kill。single-use grant 已消耗；首失敗後 syntax／saved mock／output-limit 未執行，後續 runtime 沒有新授權。

| 本次必要項目 | 結果 | 實際證據與界線 |
| --- | --- | --- |
| 固定候選／根、無 NSApplication 的普通 workspace | 通過本次檢查 | 原 argv／App PID／report 對應；無前景 GUI 操作；不代表普通 GUI 已驗收 |
| static Panel 普通來源接線與完整內容 | 限定通過 | 普通模組取得、採用、接受差異、啟用及保存後，staticPanelConfigurations → 真 panelAdapter provider → detail value；8,517 bytes 全文及 module／version、style／icon／color 符合；無假 script 或成功時間 |
| 候選 mock 長輸出與原 worker | 未通過／執行結果未知 | 第一個案例 outcomeUnknown；原 worker receipt 0，不可換算為未啟動0或已回收 |
| syntax、保存來源 mock、output-limit | 未驗證／未執行 | 依首失敗規則停止；長結果／長日誌 bytes、SHA、超限 retained marker／診斷沒有 runtime 證據 |
| 原 App／runner 退出 | 已確認退出，驗證未通過 | 兩個原 Popen wait 均1；不可稱成功退出0 |
| 同 Agent、四 worker、原 owner shutdown／joins | 未驗證／UNKNOWN | originalShutdown／finalRuntime 均 null、無原 shutdown 回條與 worker receipts，無 authenticated Agent PID／session pins |

原 report 的七項 PASS 包含 fixture 與準備檢查，不等於七個功能全部通過。`originalOwnerShutdownJoined=true` 與 module/script/logbook join 布林值原樣保留；T0 讀回源碼確認 `runtime.stop` 可在無 client 時回傳 true，本次亦沒有 original owner 回條，故不把該布林值升格為 Agent／child 收束。錯誤文字對應 NativeRuntimeClient 的已失效連線守門；為何連線失效仍 UNKNOWN，未新增診斷執行或重啟。runner 隨後因缺少 `01-candidate-mock-receipt.json` 記錄驗證失敗，也原樣保留，不以缺檔錯誤覆蓋先前產品 outcomeUnknown。

T0 全文讀回 [本次交接](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/runtime-HANDOFF.md) 與 [完成回條](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/runtime-completion.json)，核對13份唯一引用檔案的 bytes/SHA，核對 grant／preparation／App argv、原 PID／wait 連結、static-provider 與 report 一致及缺失回條。交接 SHA `bcd5f789d102b3e162ab1ce3c8172622331a4e6c6e852be5c152008c9db37291`，completion SHA `ed2576834b53692802a4a9028c2cf675bffd8feb36b4183d2ef8c5b2557cac18`；[原 App report](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/p5-native-full-output-20261015T002437Z-4783ba44/evidence/native-full-output-report.json) SHA `8688bbc339997dce4ab5e907f5c8bfab7f677eb7222f27f142148c1bba00393a`，[原 App wait](/Users/lijt/項目/macos代理/.build/full-v3-automation-1/runs/p5-native-full-output-20261015T002437Z-4783ba44/evidence/original-App-wait.json) SHA `9e1d7446f097e647fbc76a3923fe16f13ae4ddf0e19f6f78f83f8f7c098c2a92`。未改寫任何原始回條。

固定 runner 的事後 AppBinaryUnchanged=true 已讀回；其他 signed binary／全部來源的事後完整不變性未追加測試，不能稱全數新驗證。原 A 回合 `01a13cfb-0243-7882-81e1-8c9612ddfd0e` 已 completed／idle109，child0、原設定不變、actual serving UNKNOWN。本次沒有源碼修正、重編、重簽、重跑準備或 GUI；保留原補核 FAIL 與所有歷史證據。下一步應以本次失敗為依據釐清 XPC 失效，任何新產品執行須另有適用授權；本次不重跑、不另開任務、不以有限 Panel 進展宣告整包／完整目標完成。B SYSTEM STOP／C HOLD、P6 人工簽署及 P7 另授安裝／TUN 保持。事前備份：`revision-165/README-before-background-runtime-closeout.md`。

本次 T0 首次文件收尾命令於 Python 解析階段出現 Non-UTF-8 SyntaxError（原 chunk57d4bf／exit1），未執行任何寫入或測試；已確認 README 原 SHA 與備份狀態，僅改用文字 patch 完成本節，不重啟產品或更動原 runtime 證據。

### FULL-V3 revision 166：失敗後的唯讀 XPC 差異定位（2026-10-15）

Goal 續行已核對原 A 為 idle109、兩個原 wait 已返還。上一輪歸類為「有進展」：產生一次真實產品結果、限定 static provider 接線與新的 XPC 失敗證據；不是完整功能完成。單次 runtime grant 已消耗，Goal 續行不授權重啟、重試或改用其他執行方式。

只派原 T1-A 做 `A4-XPC-READONLY-DIAGNOSIS`：有界讀取本次原回條、現有 source／manifest／bundle 資料，並與 revision103／104 已有成功握手的執行紀錄比較；區分已證明差異、假設與 UNKNOWN，交付最小下一步及必要權限。不得啟動產品、probe、重跑 runner、改 source／候選／既有回條、查私鑰或更動系統；只可新增本包短診斷文件。原模型設定保持，actual serving UNKNOWN，child0；T0+A 預留2／上限5，其他 hold／idle 保持。沒有第二個已固定且不依賴本次定位的 ready 包，不新增或替換工作者。事前備份：`revision-166/README-before-readonly-xpc-review.md`。

**08:44 +08 方向回顧及派工確認**：原 A 唯讀回合 `01a13d02-f03b-7963-9937-d5380e3173b6` 已確認active；本次沒有新的runtime。T0重讀主方案7.1c、revision103/104與165，核對B/C/D/E原回合均completed/notLoaded、會話內無child。完整P1–P5隔離驗證→P6人工簽署候選→P7另授實機驗收順序保持；static provider 的有限進展不縮小GUI／四JSC／回收的必要條件。當前不新增無關功能，不重建hello probe、不放寬trust、不以增加NSApplication推定能修復；revision104已有無NSApplication成功XPC證據。下一個可觀察交付是能區分候選配置與執行環境的具體差異及最小動作，不是再累積框架／hash或無根據重編。既有每小時排程 `automation` 的原設定ACTIVE已讀回並以受支援工具檢視，未新增重複排程。此為實際08:44回顧，不回填間隔內每小時已準時完成；下一筆預定09:44 +08。事前備份：`revision-166/README-before-direction-review.md`。

**唯讀定位完成並已覆核**：原 A 的[診斷](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/runtime-xpc-readonly-diagnosis.md)為9195 bytes，SHA `9c84485fb75e1c8f35c62796eb39d83c1b754e1f5feb2a09905adbe5110c1122`；回合已completed／idle122。T0讀回全文及三筆實際工具呼叫，確認 revision103 的 `call_hHllvedm7z5PoyJ0bDbxBsoJ` 與104的 `call_OeN1AIIWhYKa5Rr8vCQ0tkUV` 均明列 `sandbox_permissions:require_escalated`；本次A4的 `call_09f0a4a1185645878570c31a6157c62e` 省略欄位，依工具schema為use_default。這是已核實差異；不同候選／日期及其他條件尚未控制，根因仍UNKNOWN，不能直接宣稱沙盒阻擋或Agent身分失敗。

T0另抽查三份編譯source pins、現有App／Agent plist、manifest及兩份registry service，確認A4 Client與103相同、Server／Identity／Agent main三者相同，service配對及已保存requirement未見直接錯配。這不等於重新驗證整個bundle、真對端或OS狀態。現無支持產品source修正的直接證據，故不重編、不改trust、sandbox entitlement、重連／重送或NSApplication。A僅新增診斷文件，舊FAIL及所有原回條保持；實際Agent／worker啟動與回收仍UNKNOWN。

下一個最小動作已具體化為：同一已審查candidate及原bytes／SHA runner，另建一個全新空白資料根，以 `require_escalated` 正式工具審批模式執行一次背景環境對照；不需sudo／管理員、重簽或新probe。原preparer與runner使用固定AUDIT／檔名，故需在新準備目錄複製兩份原bytes，保留舊檔及舊根，不以改判準或改內容製造對照。這個新根／preparation／grant／程序尚未建立；原單次授權已用完，須取得涵蓋新準備及一次正式權限執行的直接批准。可審查候選、入口、判準、數量及邊界均已固定：一個App／其Agent／最多四個序列JSC、無Core／NSApplication／前景／外部HTTP／通知／私鑰／安裝／TUN；首非預期結果即停止、不重試／替代，180秒UNKNOWN保留原wait。重做static provider不算新增覆蓋。完整目標仍active、未完成；此次進展是核實啟動條件差異，不是新的功能通過。事前備份：`revision-166/README-before-readonly-diagnosis-acceptance.md`。

### FULL-V3 revision 167：直接批准同候選一次正式權限環境對照（2026-10-15）

使用者已回答本次完整問題：「批准一次正式權限環境對照」。批准範圍明確包含同一 `candidate-A-native-full-output-1`、相同runner內容、新空測試根及 `require_escalated` 正式工具審批的一次背景執行；一個App／其Agent／最多四個序列ScriptWorker。無Core／NSApplication／前景／外部HTTP／通知／私鑰／安裝／TUN，不使用sudo；首非預期即停止、不重試，180秒未退出則UNKNOWN及原wait保持。前次失敗與已消耗grant原樣保留，此為新的直接批准，不回填舊執行為正式權限模式。

續用原A，唯一新輸出範圍為 `integration-a/environment-comparison-1/` 及固定preparer產生的一個新 `runs/p5-native-full-output-*`。兩支原腳本逐byte複製到新準備目錄，保留相同SHA及固定candidate／fixtures，不改產品source、候選、腳本內容或判準；原preparer及runner內的既有preflight負責身分／空根檢查，不重跑額外readback。準備成功才建立綁定新preparation／owner的single-use grant，原NOT_GRANTED歷史仍保存；外層唯一runtime工具呼叫明確指定require_escalated，保存實際參數、正式工具審批結果及原caller／Popen／wait。拒絕或首個非預期結果即保存並停，不換方式繞過。

T0已重讀完整preparer並確認AUDIT隨檔案位置變更、candidate與fixture仍固定，無產品啟動。原A完成唯讀包後idle122；本次T0+A預留2、child0，其餘B/C/D/E原terminal／hold不動，原設定保持、actual serving UNKNOWN。不另開任務或probe，不重編／重簽；新準備、一次正式執行及收尾合併交付，避免逐步交接。此時尚未派送／執行，普通GUI與完整P5/P6/P7必要驗收不變。事前備份：`revision-167/README-before-approved-environment-comparison.md`。

**派工已確認**：原A新回合 `01a13d0d-8011-7012-a56a-af0b399e33fc` 已active125，明確承接新批准的準備與一次正式權限流程；未改設定或新增worker。兩支原腳本SHA為preparer `4b76a00626c29114ec2d4dc20439ea20434524bf6c8cfeed2dbe9407f4d3a97e`、runner `2548a92cf4032756e408c247c54f1177d557b27eb324abc45244dd630b25e548`。派工接受不代表runtime或驗收通過。事前備份：`revision-167/README-before-confirmed-environment-dispatch.md`。

**正式對照收尾及T0限定驗收**：原A回合已completed／idle133；本次只執行一個新根 `p5-native-full-output-20261015T005445Z-fd3cc92e`。T0全文讀回[交接](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/environment-comparison-1/HANDOFF.md)與[完整回條](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/environment-comparison-1/completion.json)，獨立核對22份唯一引用檔案的bytes／SHA均相符；HANDOFF SHA `2e595c2b42f657cdee3eace732b09766c9fb47ed8583da5e0b579a3b9bc83516`，completion SHA `ef3a3eec2a892ec305b15d9b73a5c9e2f3ddb14cab1399ae37c973b3bf9f3135`。實際工具呼叫 `call_f13197949279435aa7863af71e09c634` 明列require_escalated，原請求line10716／SHA `d7fee2097fe9969a08f5257f9b7014215e4ac59442797d687f71239d871b8121`；工具接受session63497，原wait chunk9ecc6b exit1，非僅採信自行填寫的權限標記。

| 必要項／本次觀察 | 狀態 | 直接證據與界線 |
| --- | --- | --- |
| 正式工具請求、同候選與固定腳本／新空根 | 本次通過 | preparer52708原wait0；caller52743、runner52744、App52745及準備／grant／owner相互對應；未重編重簽 |
| 第一真worker與原owner收束 | 限定通過 | worker52756原wait0、reader/callback/hostHTTP/control joined、六FD有實際close回條；同Agent52755／UID501／session9E411FFF-085F-4A84-841D-DE257E2B4B0D原shutdown childrenJoined=true。Agent程序本身exit wait仍UNKNOWN |
| result全文原bytes／長度／SHA | 第一案例通過 | 71,432 bytes，SHA `35a737b055b222eee9e09737b99bef802374e278658378cb69dc82dc7eba091f`；與固定expected完全相同 |
| logs全文原bytes／長度／SHA | 未通過 | actual55,077 bytes／SHA `abd6a7f895a695b67fa7336c10405964ad2abd4ced39c7784d33b0f2e6477971`；expected55,080 bytes／SHA `59b6eeacccd03bccdb7bcc05e30c24d918bd5b076b64ddc3d5db208b6690c58f`；首差offset0、expected前三bytes EF BB BF，其餘全文與actual一致 |
| syntax、保存來源mock、output-limit | 未執行／未驗證 | 首candidate-mock FAIL後停止；無後三worker回條，不把未執行記成通過；超限marker／partial診斷未驗證 |
| App／runner原退出 | 已退出，整包未通過 | App52745及runner52744兩個原Popen wait均1、無deadline；不是成功exit0 |
| static Panel | 先前範圍重複通過 | 8,517 bytes全文、來源版本與外觀接線再次相符，無假script／成功時間；必要前置不算新增覆蓋，普通GUI仍未驗證 |

原report SHA `88db0bad4005f9f4b542cd8577b92c0fc9c175fa1afb1c181fe9dd5c0051c6bc`，原worker回條SHA `567acf27456723a9a6c998cd322b47afd71ac63fc29cd72f568de28e72cf7d12`，原shutdown SHA `80b73ee66ef17b42e1e1bd21c70239e8181aec92873bbe6f23875919f960c686`。report.originalShutdown及finalRuntime與原shutdown一致，原worker receipt與report第一案例一致。原reason為 `nativeFullOutputCheck: real collector readback exact bytes/length/SHA including BOM/Unicode/CRLF/tail`；runner後續缺02-syntax-receipt的副錯亦保留，不蓋過產品FAIL。沒有改fixture、expected、斷言或任何原回條。

本次在明確require_escalated下跨過舊XPC失敗位置，支持執行環境條件影響；新根／時序亦不同，先前OS拒絕具體原因仍UNKNOWN，不能定案為信任錯配或沙盒原因。BOM遺失只有bytes事實，尚未定位哪個轉換；不放寬trust／entitlements／NSApplication，不因XPC成功把完整日誌改判通過。新grant已消耗，不允許重試、重啟或換方式執行；只可依既有實作授權進行相關source定位、局部修正與不啟產品的純資料驗證／編譯。B SYSTEM STOP／C HOLD、P6人工簽署及P7另授安裝／TUN保持。事前備份：`revision-167/README-before-formal-run-closeout.md`。

### FULL-V3 revision 168：BOM遺失的局部資料轉換修復包（2026-10-15）

沿用實作及失敗修正授權，續派原T1-A `A5-BOM-LOCAL-REPAIR-1`。產品工作根仍是 `.build/full-v3-automation-1/staging/`，根Sources不是當前候選來源。先以現有固定長日誌bytes，對worker送出JSON、native supervisor JSON讀取及owner的joined→UTF8保存路徑做不啟產品的純Foundation資料重現；必須直接指出哪一步改變bytes才修正，不把JSC橋接猜測當已知。不執行JavaScriptCore、App、Agent、ScriptWorker、Core或任何probe，不封裝／重簽／消耗新runtime grant。

設計保持原日誌U+FEFF、Unicode／CRLF／tail及完整bytes契約，不能刪BOM、改expected、放寬斷言或事後正規化；legacy12000限制、native2MiB總預算、IPC公開／wire契約與trust不變。必要局部修正限staging既有ScriptWorker/main.swift、XiliuCore/NativeOwnedScriptSupervisor.swift、XiliuNativeTransport/NativeScriptOwner.swift內有直接證據的轉換點；需擴範圍或只能用新JSC定位則先交確切缺口。純資料回歸與受影響編譯保留原指令／wait／失敗，輸出新 `integration-a/bom-local-repair-1/`，不覆寫舊build／candidate／run／回條。不能以此宣告runtime修復或完整P5通過。

原A idle133、B/C/D/E逐個核對completed/notLoaded、會話內child0；本次T0+A預留2／上限5，A child0，設定不改、actual serving UNKNOWN。目前唯一ready實質包是這條同檔資料轉換缺陷；其他runtime相依項及B/C hold不變，不為並行另建重複工作。交付來源備份／精確diff、重現與回歸的原結果、必要編譯及尚未驗證項後由T0驗收。事前備份：`revision-168/README-before-bom-local-repair.md`。

**局部原因與候選入口補充**：原A回合 `01a13d19-54a6-7032-b4a6-966d5a85edce` 已active，純Foundation資料程序原wait0，直接重現JSONSerialization解析log訊息後首U+FEFF遺失；同frame以JSONDecoder保留55,080 bytes。只修改native supervisor的log分支，15項資料回歸通過，尚待最終編譯及交付覆核，不能推導真JSC／owner完整流程已修復。T0另允許在本包準備candidate2的未執行packager／preparer／runner草稿，沒有授權封裝、codesign、建立run/grant或runtime。

T0直接讀回發現私有 `NativeScriptFullOutputChecks.swift` 的候選目錄及package.candidate兩處只接受candidate1；依既有實作授權補充唯一此檔，只將兩處完整字串換成 `candidate-A-native-full-output-2`，其他bytes不改，不擴為兩版或prefix白名單。必須等在途編譯全部原wait返還才改，保存before及初輪原binary／回條，再做最終必要增量編譯並形成同最終來源的selection；log分支未變，不重跑15項資料回歸。原資料／runtime FAIL保持，候選2三次ad-hoc簽副本及一次背景流程均仍NOT_GRANTED。事前備份：`revision-168/README-before-exact-candidate2-checker-update.md`。

**本包完成及限定接受**：原A回合已completed／idle151，沒有在途產品或編譯。T0讀回[交接](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/bom-local-repair-1/HANDOFF.md)、完成回條、原純資料程式及回歸、最終兩檔diff與三份原編譯stdout/stderr；核對completion引用的101份唯一檔案bytes／SHA、432個最終來源pins與實際來源一致、從before以來僅兩檔改變。JSONSerialization產生的55,077 bytes與revision167原失敗檔完全相同；修正分支的55,080 bytes與原expected完全相同。直接抽取的log case在實際source與純Foundation harness一致；這只證明資料路徑，不代表完整supervisor、JSC→String或owner runtime修復已通過。

| 驗收 | 結果及證據 |
| --- | --- |
| 最小產品修改 | supervisor log case的局部Decodable／JSONDecoder，SHA `3fb73bb2e70a8343153ee445d4e84021860ebe780d1e67be9ba908ab2ad48388`；checker僅兩處candidate1→candidate2，SHA `e25ad84f1c4e30f42e4a23225d22401a33fa9301712c35418a5b10d79a213aa1`。Worker／Owner／其他source及Package保持 |
| 純資料定位／回歸 | 編譯／執行原PID54058／54067及54277／54281原wait均0；15項通過，原長BOM、Unicode／CRLF／tail、無BOM、單BOM、多筆joined、legacy/native分支、空fallback及原result覆蓋。修正長日誌SHA `59b6eeacccd03bccdb7bcc05e30c24d918bd5b076b64ddc3d5db208b6690c58f` |
| 最終三產品編譯 | XiliuApp54685、NativeRuntimeAgent54708、ScriptWorker54720原wait均0，494項inputs前後一致；三個實際binary已核對對應回條。共用最終source pins SHA `e78cb675f22fa2b88ec79875ff6d9eee1056f5e411caa1da3fd31996248d1678`。舊deprecated選項warnings保留，非無警告建置 |
| 第一輪編譯與原runtime | 第一輪三個成功原wait／binary另存；checker更新才觸發最終增量編譯。revision165／167及舊readback FAIL保持，不重新判為通過 |
| 新產品／簽署／GUI | 未執行；candidate2不存在，未建立run／grant。真JSC、syntax／保存來源mock／output-limit、普通GUI與完整v3仍未驗證 |

[完整回條](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/bom-local-repair-1/completion.json) SHA `e28fb2786632fd6507f9afbc6d3f550f522475f3627540aac9b88c8d07959d13`；HANDOFF SHA `59e57a7c77e156f25d9bed131a1a9907de45a35b8942e180667b29721a185d5d`；[兩檔diff](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/bom-local-repair-1/final-product.diff) SHA `62ec0081d33bcc79ecb38aa810b9ebdee1e4a855fa6e027f6895a6e1bd111b2a`；最終build selection SHA `1a447d4c3046400cf06d37f76f7897dd2dc2b8cff857db0fa2c7f015ef242441`。

**可審查的下一步已準備，尚未獲准**：[candidate2草稿界線](/Users/lijt/項目/macos代理/.build/full-v3-script-log-integrity-1/integration-a/bom-local-repair-1/drafts/NOT_GRANTED.md)與三腳本均已讀回。packager SHA `604852f9addf9136ce04993429628831201ad0c057424c82a742a63b37e8f48e`、preparer `a300625a6ca9a093bdaa8d60158d2838f63706695634440d8637a0d9ed078c6a`、runner `bcdb8dc93ebcdad50ee5c9c9cfb15c7e2fc7137b23899bffbecb3056918cece3`；只換候選／service／App識別與新OUT／AUDIT，原fixture、四案例、身分／bytes／SHA及失敗守門保持。packager僅在新 `candidate-A-native-full-output-2` 副本對Worker／Agent／App三次 `codesign --sign -`，不碰私鑰、舊候選或兩個固定core。preparer產生單一新空根；之後才可依新批准建立綁定preparation／owner／candidate／argv的single-use grant，外層唯一runtime工具必須明確require_escalated。

已向使用者提出一次合併批准：新候選副本準備／ad-hoc簽署／新空根及一次背景驗證，一個App／其Agent／最多四個序列ScriptWorker，首非預期即停、不重試，180秒UNKNOWN保留原wait；無Core／NSApplication／前景／外部HTTP通知／私鑰／安裝／helper／TUN。需要新批准源自候選1及單次執行授權的範圍已用完，不是技能另加的確認。未收到直接答覆前不得執行草稿，未把提問當批准。T0維持完整Goal active、未完成；B STOP／C HOLD、P6／P7保持，無第二個已授權ready實質包。事前備份：`revision-168/README-before-bom-source-acceptance.md`。

### FULL-V3 revision 169：直接批准候選2準備及一次背景驗證（2026-10-15）

使用者已直接回答 `call_47ad733944094d7da2ffff483b0a837a` 的完整範圍問題：「批准候選 2 準備及一次背景驗證」。本次明確涵蓋已核對來源與三產品成品、新 `candidate-A-native-full-output-2` 副本、App／Agent／ScriptWorker各一次 `codesign --sign -`（無私鑰），建立一個新空測試根，再以外層require_escalated正式工具流程執行一次背景驗證。只有一個App／其Agent／最多四個序列ScriptWorker；無前景、Core、外部HTTP／通知、安裝、helper、TUN或系統網路變更。首個非預期即停止後續、不重試／替代，180秒未退出則保存UNKNOWN並保留原caller／Popen／wait，不送kill。這是新的直接批准，不改寫候選1及舊grant狀態。

續派原A承接準備至執行的同一工作包，不需再為包內已批准步驟請示。固定腳本是revision168已核對的三個SHA，source/binary/fixture/判準不再改；packager與preparer原wait0且現有腳本preflight全部通過，才建立對應新preparation／owner／candidate／App／argv的single-use grant並執行唯一runner。任一準備錯誤、正式工具拒絕或非預期runtime結果，保存原錯誤／已完成成果即停，不換use_default、不重編／重簽／改腳本後再試。已知第四案output-limit為固定負例，仍須marker、原status及回收直接證據，不能因負例名稱放寬驗收。

唯一新寫入是 `integration-a/bom-local-repair-1/` 內本包新準備／執行回條、全新candidate2與固定preparer所產生的一個新run根；之前所有completion/HANDOFF、兩檔source、old candidates、old roots及FAIL封存不覆寫。T0管理／驗收，A原Sol/max設定不變、child0；T0+A預留2／上限5，其餘B/C hold與D/E completed保持。完整P1–P5→P6人工簽署→P7另授實機順序不變，本次不構成日用首版或完整v3通過。事前備份：`revision-169/README-before-approved-candidate2-preparation-runtime.md`。

**派工已確認**：原A新回合 `01a13d2a-9b99-7be1-a79b-4efd520d826c` 已active152，收到新批准與固定三腳本SHA的完整包，child0／設定不變。此時僅確認派工，尚未核實封裝、preparer或runtime結果；沿用同handle等待原結果，不重派。事前備份：`revision-169/README-before-confirmed-candidate2-dispatch.md`。

### FULL-V3 revision 170：候選2真長輸出限定通過，syntax退出狀態9停止（2026-10-15）

使用者revision169新批准的一次流程已執行並結束，單次grant已消耗。新candidate2的packager55229／preparer55283原wait均0；15筆codesign原操作中只有新Worker／Agent／App各一次`--sign -`。T0核對239份唯一準備／成品檔pins、186個bundle檔及432個當前編譯來源；來源及三份固定腳本保持，bundle相對原base只有宣告的8檔變更，兩份runtime/compositions僅新serviceName及新Worker SHA，兩版core保持。初次T0以serviceName單欄替換作比較得到false，直接diff後確認尚有必要Worker SHA變更；此為覆核假設修正，非產品FAIL。

外層實際工具request明確`require_escalated`，已接受session84996／初始chunk284fa2，原wait chunkcc695e返回1。T0直接讀取原工具呼叫`call_368a8eac20484a91a57afa8edca2ada9`，輸入SHA `5729d4ee3a04fa574216d25b3202bc7d652c4b2416767668596517a7854f8f36`，與[正式工具回條](../../.build/full-v3-script-log-integrity-1/integration-a/bom-local-repair-1/candidate2-formal-tool-receipt.json)及原caller55359→runner55360→App55362相符。runner／App原wait均1，無deadline；沒有替代、重試或T0代跑。

| 必要項 | 結果與界線 |
| --- | --- |
| 未採用候選mock的真JSC完整輸出 | **限定通過**：Worker55380原exit0；logs55,080 bytes／SHA `59b6eeacccd03bccdb7bcc05e30c24d918bd5b076b64ddc3d5db208b6690c58f`，result71,432 bytes／SHA `35a737b055b222eee9e09737b99bef802374e278658378cb69dc82dc7eba091f`。兩份raw bins與固定expected逐byte一致，首EF BB BF、Unicode／CRLF／尾段保持；原owner分頁、scope getter、呈現資料來源、明示揭露與撤回隱藏通過，非普通GUI |
| 第二案syntax | **未通過**：Worker55381 protocol status=success，但原exitStatus=9；既定exit0斷言失敗，reason=`nativeFullOutputCheck: successful original worker wait status zero`。其後adopt/save未執行，不能因success或joined改判 |
| 保存來源mock／output-limit及marker | **未執行／未驗證**：未補跑後兩案；runner後續缺03-saved-mock-receipt.json的副錯保留，不覆蓋第一失敗 |
| 兩Worker及同owner收尾 | 原ownWait／reader／callback／HTTP／control／childReaped均true，12份FD回條皆beforeAbsent=false、closeReturned／afterAbsent=true。Agent55378、peer App55362、session`D32222F4-23A3-493B-A3FA-52D81355C590`原shutdown childrenJoined=true；module／script／logbook await完成。Agent自身OS exit wait仍**UNKNOWN**，第二Worker不稱自然正常退出 |

T0已全文讀回[執行交接](../../.build/full-v3-script-log-integrity-1/integration-a/bom-local-repair-1/runtime-HANDOFF.md)與[完成回條](../../.build/full-v3-script-log-integrity-1/integration-a/bom-local-repair-1/runtime-completion.json)，核對28份唯一引用檔pins、兩Worker回條與report一致、originalShutdown／finalRuntime與原shutdown完全相同，以及兩份實際輸出bytes。HANDOFF SHA `a6513100ad823353ae149843ed958d70f85abd4f2be06fbfcc560e4420c5a70e`；completion SHA `59b49d284538e7d26aaf5c40cfaf2ef6a946f6232e20c2ccb46d4dd8d5142d66`。原run為`.build/full-v3-automation-1/runs/p5-native-full-output-20261015T012743Z-79185f42`，report SHA `0a1ebd91f705360e802d271b7703409d30d305fd7083898a686e5a43e91ee0a3`。

本輪無NSApplication／前景／Core／外部HTTP通知／私鑰／安裝／helper／TUN或系統網路動作；static provider前置重複通過不算新覆蓋。BOM修復已在第一案實際路徑驗證，不能擴稱保存來源、超限、普通GUI或完整P5／v3通過。T0來源觀察：NativeOwnedScriptSupervisor在成功done後仍對isRunning程序無條件SIGKILL；這是可定位的條件性收尾缺陷，但本次訊號發送者／terminationReason未在原receipt記錄，精確實機因果仍UNKNOWN。沿既有實作授權可處理局部source及編譯；本輪runtime不恢復。B SYSTEM STOP／C HOLD、P6人工簽署／P7另授保持。此非每小時回顧，下一筆仍09:44 +08。事前備份：`revision-170/README-before-candidate2-runtime-closeout.md`；非Git，不初始化或commit。

### FULL-V3 revision 171：成功done後原Worker收尾的局部源碼修復包（2026-10-15）

原A本輪已completed／idle160，App／runner原wait已返回；B／C／D／E逐個確認原回合completed／notLoaded，會話內無child。沿既有實作與失敗修正授權續派原A `A6-WORKER-EXIT-LOCAL-REPAIR-1`，T0+A預留2／上限5、child0、原設定不改，actual serving UNKNOWN。這是獨立的源碼／編譯包，revision169單次runtime不恢復；T0只管理、設計與驗收。

唯一產品writer仍A staging，先保存NativeOwnedScriptSupervisor.swift與NativeScriptFullOutputChecks.swift兩檔before。修復前者成功done後立即SIGKILL的條件性缺陷：原Process的啟動、收尾與wait維持相同同步執行路徑，給正常成功worker在原總deadline內完成的機會；已完成的非零原exit不能被success掩蓋。取消、timeout、RSS／輸出上限、非成功終止與六FD／reader／callbacks／HTTP／control實際await保持有界，不能只加無界wait、刪除強制停止守門或放寬exit0判準。先有界確認現有同步wait與done路徑再直接做最小修正，不新增通用生命週期框架。Worker、owner、公開API／wire／DB契約、BOM解碼、legacy12000及native2MiB限制保持；需要擴寫入範圍須先交具體原因。

checker僅原兩處完整candidate2字串改成`candidate-A-native-full-output-3`，在本輪編譯前一次完成，不做雙版本或prefix白名單。沿既有建置流程於新`integration-a/worker-exit-local-repair-1/`保存兩檔diff／來源pins、必要三產品同來源編譯及原wait／warnings，jobs2；無有效純資料驗證時不新增鏡像斷言，編譯不作程序修復證明。可準備候選3的未執行固定腳本草稿；封裝、ad-hoc簽署、新run／grant、App／Agent／ScriptWorker／Core／JSC／probe及GUI均未授權，不能自行重啟候選2。原runtime/HANDOFF/completion、candidate1／2、fixtures與FAIL保持唯讀。此為唯一ready的同檔缺陷包，無額外獨立實質包，不為占滿額度另派人。事前備份：`revision-171/README-before-worker-exit-source-repair.md`。

**09:42 +08實際方向回顧及派工確認**：原A新回合`01a13d34-d42a-7750-8b7a-6fc20adb15b2`已active162/163，完成有界讀取並保存before，尚未取得修復後編譯結果。T0重讀主方案7.1c全部工作包、簽署及驗收邊界；最近約58分鐘的實質成果為正式環境XPC／收束、BOM局部資料定位／修復及第一案真長輸出通過，不把新文件、hash或重複static前置算成功能。當前exit9有具體來源缺陷值得修復，仍不把源碼推論當本次訊號來源證明；本包只需局部修正與必要編譯，不增加無關能力、泛用退出框架、替代握手probe或舊套件重測。候選與首失敗後準備成本仍偏高，下一個可觀察交付固定為兩檔最小diff及原編譯結果，不能停在長篇設計。必要runtime與普通GUI缺口保留，不能為省測試縮小原四案或改exit0斷言。B/C/D/E原回合於09:35逐個確認completed/notLoaded，會話child0；不另開重疊包。此回顧實際提前約2分鐘，下一筆預定10:42；未回填過去缺失時段。事前備份：`revision-171/README-before-direction-review-0942.md`。

**局部源碼／編譯限定接受**：T0讀回[實際兩檔diff](../../.build/full-v3-script-log-integrity-1/integration-a/worker-exit-local-repair-1/product.diff)、[交接](../../.build/full-v3-script-log-integrity-1/integration-a/worker-exit-local-repair-1/HANDOFF.md)與[完成回條](../../.build/full-v3-script-log-integrity-1/integration-a/worker-exit-local-repair-1/completion.json)，直接核對before／after／當前source，432個來源keys與最終compiled pins完全相同、相對A5僅兩檔變更；checker僅兩次完整字串替換。supervisor新增stdout／stderr EOF狀態，success在原同步loop繼續原守門，done後不再寫RPC replies，退出後非零status使用既有worker-exited；BOM log case與其他source／Package保持。這是來源條件修復，不是本次exit9精確訊號來源或修復後真runtime證明。

09:43:06–09:45:28 +08，一輪同最終來源編譯XiliuApp56325、NativeRuntimeAgent56606、ScriptWorker56626原wait均0，488項inputs前後一致。T0核對504份唯一build/source引用檔bytes／SHA及原編譯輸出／stderr／diagnostic行，並核對最終交付18份唯一引用pins。App具位置warning去重74項，與A5原74項集合完全相同，兩份變更檔無診斷；另有既有兩個deprecated建置選項警告，Agent／Worker也保留，未稱零警告。無有效純資料回歸可代替退出競態，本包未建立鏡像測試或執行產品。

| 最終編譯成品 | bytes | SHA-256 |
| --- | --- | --- |
| XiliuApp | 110,369,696 | `d58bc97f2a1a4ed6ffa645a2742b0997e34741fbdcbf6214053d549f82b288e7` |
| NativeRuntimeAgent | 29,008,624 | `6634a84d8bca39f0d127b9e17dbe2ca46020d86381fcfe57b744f0dc8d154c57` |
| ScriptWorker | 10,870,592 | `f94292232081959b2696df8baa42a0e91b76e62fa133be7987b80cd348955b77` |

supervisor SHA `a1ea5b11f933c16bfedf03c579be13ab95e560d0db8be604d61cbfdf92ccdab3`、checker SHA `fa05e675e5a59bec2ec92104a6c6c4cab0480d2fa9a6b607b3c62ecdb897d6a4`；diff SHA `0ac24c0b82b5e52382235e739eeb2bf31be7f2afe3f95199cc577a2c9bf24b73`。最終[build selection](../../.build/full-v3-script-log-integrity-1/integration-a/worker-exit-local-repair-1/build-evidence/final-build-selection.json) SHA `14cb5820ab0424e6ccafca03b17897a67aad9fba82e48d7c9bab7dd728bdd9eb`，compiled source pins SHA `b0da441e68e548cb2f2410350bdf5edfdc43ac204240ac583aa16d7844b73183`；HANDOFF SHA `6647a7201ac98bc89ed82b1afc0ba3d77aafa025986d7b37d88dc2ba76a1cf07`、completion SHA `e0becb9d9ec00522a1ddc503dc186e197b3653f37dbf8e846e22163621e3acb4`。

候選3[未執行草稿](../../.build/full-v3-script-log-integrity-1/integration-a/worker-exit-local-repair-1/drafts/NOT_GRANTED.md)已可審查：packager SHA `eece8a0bf6416dcbf595dbb00ef1fe5ddd69c982d6474eceadf415571b81a04a`、preparer `670f0fa227fc9fd1980d8568b6c63fc658f3748fca092fc5bc3722471a389008`、runner `8603bcf86384000223d72cfecda9eb7f5e69857a1948711594952d179f269ebc`。T0直接比較與A5原bytes的完整diff，只有新OUT／candidate3／service／App識別；AUDIT仍由新腳本目錄取得，原固定fixture／四案／2MiB／BOM完整bytes／exit0／marker與失敗守門保持，最終selection引用三份原wait0回條。尚無candidate3、封裝／codesign、新run／grant或產品執行。需要新的直接批准，原因是candidate2與單次授權已使用，非技能新增確認；準備範圍為新副本三次ad-hoc及新空根，執行範圍仍一個App／其Agent／最多四個序列Worker，外層require_escalated、首非預期即停、不重試、180秒UNKNOWN保留原wait。普通GUI、reopen／races、完整v3／P6／P7保持未驗證；下一次方向回顧仍10:42。事前備份：`revision-171/README-before-source-build-acceptance.md`。

**09:52 +08 收尾確認**：原A回合`01a13d34-d42a-7750-8b7a-6fc20adb15b2`已completed／idle172，停止追加檢查。T0已提出候選3三次新副本ad-hoc、新空根及一次正式背景執行的直接批准問題；此時尚無答覆，candidatePreparationGrant／runtimeGrant保持NOT_GRANTED，未封裝、簽署或啟產品。完整Goal未完成，等待答覆不構成批准；後續沿原A，不新建或替代任務。

**09:55 +08 目標等待批准**：同一候選3新批准缺口已連續三輪保留；本輪再確認原A idle172／回合completed，candidate3不存在，準備及runtime均NOT_GRANTED，沒有可等待的活程序。上一續行沒有產品進展，不列為verified wait。既有修復包已完成，B SYSTEM STOP／C HOLD保持，無新的獨立ready包；已透過Goal工具將完整目標標為`blocked`（等待候選3直接批准），未標完成或自行paused。收到直接批准後才沿固定A6腳本與原A接續，所有未驗證項與原FAIL保持。

### FULL-V3 revision 172：候選3準備與一次背景驗證已獲直接批准（2026-10-15）

使用者直接答覆既有 questionItemId `["request_user_input_async","call_a9795d7bb60b44ac8837f901b566ae90",0]`：「批准候選 3 準備及一次背景驗證」。原A已以新回合 `01a13d4a-1223-7800-8190-7def8d0b97bd` active173 接續，T0管理／驗收、原設定不變、child0；不新建或替代任務。09:55等待批准的實際阻礙已解除；Goal工具目前仍回傳blocked，工具沒有resume操作，不以此誤稱未收到批准，也不重建目標。

僅執行revision171已接受三個固定腳本，T0重新核對其bytes/SHA及最終selection均未變、candidate3原不存在。準備為全新candidate-A-native-full-output-3，僅新App／Agent／ScriptWorker各一次codesign --sign -，不操作私鑰；固定preparer建立單一新空根，前置成功才綁定新preparation／owner／candidate／App／argv的single-use grant。外層正式require_escalated執行一次，一個App／其Agent／最多四個序列Worker，固定四案、BOM完整bytes、2MiB、成功原exit0、負例marker及收尾判準不變。無前景／NSApplication／Core／外部HTTP通知／安裝／helper／TUN／系統網路。

首個準備錯誤、正式工具拒絕或非預期runtime即保存原件停止，不換sandbox、不重試、重編、重簽或改腳本後再跑；180秒未退出保留UNKNOWN及原caller／Popen／wait，不送kill。舊來源／交接／completion／candidate1/2／roots／grants／fixtures／FAIL全部唯讀。新寫入限A6準備及執行回條、candidate3與固定單一run根。尚無新runtime通過，不把本次批准算成產品成果；P1–P5→P6人工簽署→P7另授實機順序、B SYSTEM STOP／C HOLD保持。此為批准與派工更新，不重做方向回顧；下一筆仍10:42。事前備份：`revision-172/README-before-approved-candidate3-preparation-runtime.md`。

### FULL-V3 revision 173：候選3固定四案背景流程限定接受（2026-10-15）

使用者revision172批准的流程已完成。packager58185／preparer58236原wait0；15筆codesign原wait0，其中僅新Worker／Agent／App各一次ad-hoc。新package SHA `8b879513276574d4e6e5252d059bf591e95c8d1f492c5303c85a0c1933c5c8a5`、App SHA `47dfb8eb0b8cc742a04ffe7056f28a80a47e6892c73f80856d392b74989f16ce`，固定run為`p5-native-full-output-20261015T020153Z-f52a70d6`。原single-use grant已消耗，不授權第二次執行。

T0直接核對原正式工具呼叫`call_4563fad0324c4090a849c67a05ae263e`確實以require_escalated執行；accepted session27047／初始chunk77d887／最終5bdff5 exit0，與[原工具回條](../../.build/full-v3-script-log-integrity-1/integration-a/worker-exit-local-repair-1/candidate3-formal-tool-receipt.json)一致。10:03:10–10:03:24 +08，caller58399→runner58400→App58401；runner／App原wait0、未逾時，沒有重試、替代或額外產品啟動。

| 固定案例 | 原Worker／exit | 必要結果 |
| --- | --- | --- |
| 未採用候選mock | 58483／0 | 真JSC完整日誌55,080 bytes、結果71,432 bytes，與固定expected逐byte一致 |
| syntax | 58484／0 | success與原wait0同時成立；同一authenticated owner保持 |
| adopt/save後mock | 58485／0 | 保存來源與完整日誌／結果一致；候選撤回、保存及新編輯時原輸出隱藏、provenance與明示reveal檢查通過 |
| output-limit負例 | 58488／9 | 保持output-limit，37-byte原診斷marker逐byte相符、結果0 bytes；不稱成功或全部輸出 |

[原report](../../.build/full-v3-automation-1/runs/p5-native-full-output-20261015T020153Z-f52a70d6/evidence/native-full-output-report.json)共50項固定檢查通過，SHA `fd4c57495cf47e1fa4d0ba9f615ec03edecd41547577d6383d0a3c90abcd6c36`。T0核對63份新準備／簽署／候選及原結果的唯一引用檔、四個原Worker回條與report一致、兩組實際輸出bytes與BOM／Unicode／CRLF／尾段，以及24份原FD關閉回條。四Worker原ownWait／reader／callbacks／hostHTTP／controls／childReaped與同launch/wait thread均通過；同Agent58481／UID501／session `4E0CFA0F-8581-4520-8E6A-76DE1ECA146F` 的原shutdown與report.originalShutdown／finalRuntime一致，childrenJoined、module／script／Logbook await均true。**Agent自身OS exit wait仍UNKNOWN**，不由App wait或childrenJoined推定。

T0全文讀回[執行交接](../../.build/full-v3-script-log-integrity-1/integration-a/worker-exit-local-repair-1/runtime-HANDOFF.md)，並解析[完成回條](../../.build/full-v3-script-log-integrity-1/integration-a/worker-exit-local-repair-1/runtime-completion.json)全部結構與關鍵欄位、核對App／caller／codesign／checks／diagnostic原件交叉連結；HANDOFF SHA `b9e0500c8b3c188737f2b64281fb291eeda87b8e19caa57e71e0eca2ca0561b5`，completion SHA `6d36aa8ef5775ed5b9eec56796ca5ce07a53c6816012081d5cc6af6ba1221978`。兩份本次修復來源及A6原source-only HANDOFF／completion實際bytes未變；沿用已接受編譯證據，未重跑全來源／全bundle審計或測試。靜態provider重複通過不算新增能力。

原A回合`01a13d4a-1223-7800-8190-7def8d0b97bd`已completed／idle182，本次準備與背景驗證工作包結束。成果僅支持此候選固定流程；普通GUI、重開、版本恢復／late reply、legacy runtime及完整P5/v3保持未驗證，舊candidate2成功回覆＋exit9的精確訊號來源仍UNKNOWN。無NSApplication／前景／Core／外部HTTP通知／私鑰／安裝／helper／TUN／系統網路變更。下一個產品證據缺口仍為普通GUI與既有未驗證流程，須先完成相應有界準備再依所需授權執行；不追加同四案重測。B SYSTEM STOP／C HOLD與P1–P5→P6人工簽署→P7另授順序保持。此為執行驗收更新，下一筆方向回顧仍10:42。事前備份：`revision-173/README-before-candidate3-runtime-acceptance.md`；非Git，未初始化或建立commit。


### FULL-V3 revision 174：最新續行方案落盤與來源工作包（2026-10-15）

使用者 11:03 明確要求依最新方案繼續並維持每小時回顧；當時 Plan 模式沒有執行或落盤。目前 Default 模式允許執行，已將完整續行安排保存至主方案 7.1d，保留 7.1c 的 P1–P5 → P6 → P7 與全部必要門檻。上一 Goal 回合僅規劃／狀態重述，不算產品進展；本輪不沿用該模式阻礙。

W0 現況：最新 A staging 與 revision 173 固定四案已接受；W1 普通 GUI 八案及 Logbook 前置、W2 running／crash 恢復、W4 全量 GUI／P5 剩餘證據仍待完成。W3 平台普通 backend、effects／授權鏈、Wi-Fi／自身變更／skip-proxy 接線缺口保持；W5 C1 development 與最新 A 尚未整合、初裝／最新更新尚未收束；W6 人工簽署與實機未驗證。歷史 candidate-16 的 9／72 及欄位數不作目前完成率。

本次預派工作包：A `FULL-V3-W1-SOURCE-PREP-1`，原 Desktop ID `01a12b95-f760-7e92-aa80-6d35d4ad71db`，唯一可寫 A staging 與自己的新 audit 子目錄；C `FULL-V3-W5-SIGNING-PREP-2`，原 ID `01a11e39-b55a-7651-a858-6492b7f329c4`，只寫新隔離 signing-prep-2 副本與證據。C 以受影響來源凍結後的 A 基準準備逐檔合併，不寫 A；兩包不同檔案／scratch／輸出，不啟產品、簽署或系統工作。A 先交 Logbook 原因與八案完整準備，必要最小修正才編譯；C 先交 development 政策／封裝 source 差異、初裝／更新規格與非啟動檢查。A 保持最終整合 writer。

派發前已以原 handle 核對 A／B／C／D／E 都為原回合 completed；本地兩唯讀分析 child 已 completed，沒有新增子代理。預留活躍 T0＋A＋C=3，A/C child0；舊工具 handle 佔用不推定已釋放。續派工具明確要求 Sol／max，實際 serving 無欄位時 UNKNOWN。B 不續派；C 本包排除原 GUI hold，沒有轉派受阻工作。兩次 send_message_to_thread 已分別接受原 A/C threadId，明確傳 model=gpt-6.1-sol、thinking=max；尚不能由此推定實際 serving 或工作驗收。

12:50 +08 本次實際方向回顧：10:42 等歷史預定時間不補寫為已執行。最近新增可用成果仍僅 revision 173 的限定背景流程，沒有新完整交付版。停止同四案重測與泛用驗證框架追加；繼續上述兩個已授權來源包，延後前景／runtime、B 受阻接線及實機。既有 hourly automation 已重新讀回 ACTIVE／每小時／原 T0，保持不改。下一個可觀察交付為 W1 的必要 source diff／原因結論及八案準備，與 C 的可整合 source patch／必要政策檢查。文件／派發不算產品驗收。

本次沒有啟動 App／Agent／Worker／Core、沒有新候選／codesign、私鑰、安裝／helper／TUN或系統網路操作。舊單次 grant 不復用。事前完整備份、文件 diff 與讀回紀錄：`.backups/full-function-replan-20261009T011018Z/revision-174/`。非 Git，未初始化或建立 commit。


**W1 準備限定接受與下一包（13:06 +08）**：原A回合 `01a13de8-2d75-7bd1-9b68-56d13aff97a0` completed／idle207。T0已讀回HANDOFF／準備步驟／固定preparer，核對7份關鍵引用與實際目錄metadata；HANDOFF SHA `4c56d35046005dd90d633f5cc2ebb6d36138c8611068c6539622f2d159f62503`、completion SHA `b1662c0d1ea2d75ddbf20cd58fe83ac2cc3084dd2192cb23d488316ba29b1110`。revision152保留根現為0755，revision147／173為0700；原準備未固定mode，NativeObservationArchive的UID／0700 guard在writer建立前執行。當時mode／typed error仍UNKNOWN，不回填原FAIL。準備草稿改為新根明確0700、原件完整保留及每呼叫fresh AX；未執行草稿／GUI，無產品diff或重編。

八案整包尚不能放行：普通退出沒有完整直接收尾回條。T0另查實際來源 `XiliuNativeUI/Catalog.swift:99,178`，close目前只cancel／terminate、FD只在deinit關閉，workspace普通退出未等待原catalog程序及在途reader；版本保留的bridge也只close。這是需補的具體產品收尾，不以新probe取代實作。下一包交原A `FULL-V3-W1-CLOSE-1`：保留既有公開契約與同步close入口，補package內部的真正async close/join並接普通Quit，含保留bridge；同時核對最後chooser的外層caller是否真正收束。沿用既有關閉／Logbook狀態，最小非敏感stderr診斷僅輸出實際await結果及原owner身分，不加GUI自動化／self-check旗標或通用框架。本包先source與必要編譯，無新bundle／runtime；普通GUI與真程序檢查仍未驗證。C source整合包繼續獨立工作，仍不改A。


**C 簽署包針對性覆核（本輪持續中）**：T0已讀取完整handoff、23檔source-pins與相對既有C1的新diff，並核對原compile PID74247 wait0／sourceUnchanged及policy PID75108 wait0。1.14.1完整資源驗證保留，ScriptWorker公開metadata repin／完整role receipt、明確拒絕把development初裝轉歷史r1更新均已有source修改。尚未接受整合：package_product.py無條件新增worker `--options runtime` 會改變原A的ad-hoc啟動條件，T0已交原C收窄為明確development準備路徑；一般ad-hoc保持原argv，development/human runtime,expires要求不降。返工只需相關Python資料／argv檢查，Swift來源未變便沿用原compile，不重新簽署或啟動。A同時執行W1-CLOSE-1；此處原先預定其來源接受後即合併C，13:23覆核主方案7.1d後校正為先等待P1–P5必要前置，無重疊writer。


**C 最終簽署來源包限定接受（13:20 +08）**：原 C 返工回合 `01a13df9-28ca-79c0-9b6a-68f141a0348a` completed／idle31。唯一可整合輸入為 [final/handoff.md](../evidence/full-v3-signing-prep-2/final/handoff.md) 所指 final/ 23 檔，9 修改／14 新增／0 刪除；T0 已讀回完整交接、返工 diff／production argv 檢查及原回條，重核全部 23 檔 before／after、8 個受保護來源與最終 patch SHA。Patch `a09a6a4b042fe698959513dc671058a476366005c469a579d0935a2a354407d8`、pins `73806682155faf979a8b8e6402d64e2dc5026638b26647c014f8c050c9560685`、completion `9718a86e36f4c0094d79334aef2a4d5933e3ff4da6f3d3478023073d2aeb4190`。中間版完整保留，不作合併輸入。

普通 ad-hoc worker 的完整 argv 已恢復原 A，僅既有 development 準備 context 增加 `--options runtime`；返工定向捕獲原 PID75806／wait0、外部工具0。Swift來源未變，沿用PID74247的模組compile；原48項資料政策檢查保留為先前版本，不回填成修正版重跑。這是來源／命令建構的限定接受，不是新的JSC、簽章或P6通過。最新初裝／更新仍缺release、bootstrap、真Team及B已接受來源；完整缺口保留於input-spec與human-signing-dependencies。

A 仍為唯一產品整合writer。目前先完成在途 W1-CLOSE-1 的來源凍結與必要編譯；依主方案7.1d，C來源包只作W5-pre接受，23檔正式合入A仍待P1–P5必要前置接受，不提前解鎖W5-final。原先預排W1後立即合併的管理判斷已校正，實際尚未合入。C 本包已停止，GUI hold與B SYSTEM STOP保持；沒有新的App／runtime／bundle／codesign或系統工作。當前執行額度T0＋A=2，C idle不推定工具slot釋放，child0；本次不新增Worker。


**W1 在途定向覆核**：A 首輪 App compile PID76073／wait1（缺 XiliuNativeUI import）原回條保留，原A修復並重編受影響App。T0另指出普通Quit新增stderr診斷不能成為新的產品退出gate或阻塞MainActor，已交原A最小收窄；真實owner收束失敗保持阻擋，診斷缺失只使外部驗收UNVERIFIED。本包仍source／compile-only，未新增runtime。

**W1-CLOSE-1 來源與編譯限定接受(13:34 +08)**：原 A 回合 `01a13df4-ce56-7a91-aacf-850f242d3e1a` completed／idle225。T0 已核對實際五檔 diff、Catalog 原 owner thread 的 launch／wait／I/O／四 FD 責任、workspace current／保留 bridge 去重、protected outer defer 接線及普通 Quit 順序；最終 432 來源與 488 build inputs 現值一致，實際僅五檔改動。最終 App 原 build PID76773／wait0，原 stdout 顯示 build complete；binary SHA `2ef98c56fc576b3612f84c3e5134dcacdac4d3bb9149a5df09f0e84587c47a1c`。來源 manifest SHA `0c03b9f0e9f8ecfac0c9f69d5af1e58142c57da638d7265ccca12b330d9268cc`、final diff SHA `e91e326f8a40f3ead9b1fad3bb3a981ddee7dd70a13b9e2601f587ab48cfc390`，HANDOFF SHA `abf28fdd7df77a37fc1c9389ed136eccc924615d73b4e83e5783068332d64f81`、completion SHA `2940760e7466c5ef0a7ee768b898a607f03e33afd94973988666c8747e933c17`，位於 `.build/full-v3-automation-1/audit/FULL-V3-W1-CLOSE-1/`。

原 attempt1 import 編譯失敗保留；attempt2 的原 wait／log／來源仍在，但中間 binary 沒有獨立凍結，不能拿當時 pin 核對現行 scratch。T0 首次輸入路徑檢查把原 build wrapper 也假設在 staging 而停止；核實唯一外部路徑是本包 `build-products-attempt3.py` 後，限定該精確路徑並完成 488 項核對，未重跑 compile 或修改產品判準。最終編譯49項定位警告保留，不稱零警告。

新診斷只作私有best-effort輸出，不改退出決策；可能因未排程、stderr／部分寫入而缺原JSON，屆時外部驗收為UNVERIFIED。四項reader-only及普通GUI八案未執行，Agent自身OS exit仍UNKNOWN；舊W1 preparer與candidate3不能代驗新五檔。交接內「C23整合後才準備普通GUI」承接較早預排，T0在此明確校正：**C不是W1驗收的前置；C正式整合依7.1d等待P1–P5必要前置**，不可形成互相等待。舊交接保留，不回寫原件。

**下一包預派原 A：FULL-V3-W2-SOURCE-GAP-1**。沿主方案W2與revision130已接受正常退役／wasRunning=false基準，先定位運行中恢復、真正異常中止重開、晚到回覆／後續編輯保護的具體來源缺口；有明確且在原私有契約內的最小修正便實作並作必要編譯，只有缺執行證據時不增加產品功能或通用framework。唯一writer仍為A staging／自有新audit；主要邊界NativeAppVersions、NativeVersionRecoveryJournal及NativeWorkspace，既有公開／wire／DB／B責任不動。無產品、reader、Agent、Core、crash注入、GUI、bundle、codesign或系統動作；先交實際diff或具體無diff原因與可執行準備。T0＋A預留2，child0，C idle，B STOP與C GUI hold保持；因同一workspace／versions來源相依，與W1實作依序，未新增Worker。

W2 已由 send_message_to_thread 接受派發至原 A `01a12b95-f760-7e92-aa80-6d35d4ad71db`／local，明確參數 `model=gpt-6.1-sol`、`thinking=max`；actual serving 保持 UNKNOWN。沒有新建對話或 child。

**W1 定向 reader 檢查準備預派原 C（13:43 +08）**：W1-CLOSE-1 已接受的 Catalog SHA 仍為 `1f7ee96baa89a7305f1e940f409a13f6fb824dbde6797e8b3a82d8ee705baeee`。其正常close、在途取消、並行close冪等及launch失敗四項具體行為尚缺執行證據；既有XiliuNativeUIChecks沒有只跑此範圍的入口。原 C 處理 `FULL-V3-W1-READER-PREP-1`，僅寫新 `.build/full-v3-reader-prep-1/` 的必要私有檢查來源／隔離build／固定執行草稿，不寫A、不改C簽署final或master256/boundary、不執行CLI／reader／App／GUI。只複製編譯所需且已核對的NativeUI／Document等輸入；A正在修改的App恢復檔不作此檢查依賴。優先沿用既有測試結構，若需最小私有入口亦只含固定四案，不新增產品self-check或通用框架。

本包只將必要驗證準備成可審查的固定程式及命令，四案保持UNVERIFIED，執行仍須適用授權。A繼續W2來源修復，兩者檔案／scratch／cache／輸出不重疊。派發前已核對C idle31，B／D／E為原回合completed／notLoaded，本地兩唯讀分析child已completed；預留T0＋A＋C=3、兩T1 child0，既有工具slot不因idle推定釋放。沿用原C Desktop ID `01a11e39-b55a-7651-a858-6492b7f329c4`，明確Sol/max；此包對應10-15新catalog實作，不恢復或替代原GUI hold批次。

Reader準備包已由工具接受派發至原C／local，參數為gpt-6.1-sol／max；實際serving無欄位，保持UNKNOWN。

**13:50 +08 實際每小時方向回顧**：已重新核對主方案7.1c／7.1d的既定順序、現行plan SHA、README接受範圍及原A/C的active handles；距12:50約一小時。新增的是W1原catalog／chooser退出來源修復與C development來源準備的限定接受，沒有新可用日用交付版。W2兩檔第一版已有原build PID78947／wait0，但T0再指出rebuildRestartRecovery入口在await後可能錯接另一文件，原A尚在補修，因此整包不提前接受。其交付腳本SyntaxError已保存，發生於解析階段、未影響來源或原compile，不能當runtime失敗或通過。

當前必要工作沒有增加方案外功能：繼續A的最小競態修正與C四案reader入口準備，後者只補新close/join變更的必要行為驗證。需控制的成本是來源／回條／準備往返仍多；停止已接受candidate3四案、普通正常退役及未變更功能的重測，不再追加一般observer或驗證framework。下一個可觀察交付為W2固定最終diff／原compile與C可審查、可編譯的固定四案命令；準備充分後依實際效果取得適用執行授權，不把檔案數／compile／派發當成GUI或runtime成果。

T0＋A＋C=3、child0，兩包私有輸出與build隔離；B／D／E已核對為原回合completed，C簽署final保持凍結。B SYSTEM STOP、C master256/boundary hold與已消耗單次grant不解除；W3／W4受影響部分、W5正式整合及P6/P7按真依賴延後。前景、reader、產品、私鑰、簽署、安裝或系統網路均未因這次回顧執行；未補記歷史漏失時段。

**W2-SOURCE-GAP-1 來源與編譯限定接受（14:01 +08）**：原A回合 `01a13e0d-d914-7ed3-823b-7dd9c7718518` completed／idle243。T0核對最終兩檔diff、固定原editor／document／revision／forms／metadata的入口與各await後守門；重核432來源、488 build inputs及原stdout／stderr／wait，僅NativeWorkspace與NativeAppVersions變更。最終原build PID79823／owner79822／wait0，binary SHA `94a9ed7e30c74f32a70d54f708969d77571dcf8c0bd2f43aff538f19f62cef19`；diff SHA `7cf5b0d2ddc0427cbaa3c57d58e5954b39c80f75265a6a05f53aa92f914942fe`，manifest SHA `121cbbdaccb4d88cacba461df157d754b0c856f23cb580d0bbde2506ba003ceb`。固定交接為 `.build/full-v3-automation-1/audit/FULL-V3-W2-SOURCE-GAP-1/HANDOFF.md`，SHA `dada0c20c8ceaca315ba6fd1fcec6a1f15c62cc01a198fe2f57af249de49dfc1`。首輪compile及中間binary、交付腳本解析失敗均保留，沒有新增runtime。

剩餘兩個實作缺口保持：一般confirmSelection在第一個選用效果前尚無持久checkpoint；真正crash後原Agent消失時尚無原owner終態producer。前者續由A處理App私有交易，後者先作跨owner設計，不改B停止範圍、不用新Agent idle或PID消失補造回條。已接受的正常退役wasRunning=false案例不重播，wasRunning=true與真crash仍未驗證。

**W2 一般選用交易續派原 A（14:03 +08）**：`FULL-V3-W2-SELECTION-1` 已由工具接受至原A／local，明確Sol/max、actual serving UNKNOWN、child0。沿原App私有journal／checkpoint，在首次選用效果前保存原／目標組合、資料基準及原owner意圖；完成點為真結果確認、同一context提交、偏好CAS保存且無UNKNOWN。check／apply仍為後續明確動作，不自動啟動。未完成交易沿原owner回讀與明確重開原件恢復，取消／較新資料不清責任。現有欄位不足、需要持久格式或跨owner變更時先交具體設計，不突破公開／wire／DB／B界線。僅來源與必要非啟動檢查／編譯，與C隔離reader準備可並行；預留T0＋A＋C=3，不新增對話或child。

**W1 reader 準備限定接受與單次本地驗證派發（14:15 +08）**：T0已核對完整四案入口及失敗外層caller逐一await、固定STDIO reader來源／effects、修正版Popen草稿的finally原wait；58產品來源、3參考副本、94資源、62編譯inputs逐一現值一致，無A產品變更。原CLI compile PID80737／wait0，binary SHA `d472ead69cd0926dedf6d2ec609fe95f00ddb306b768b8a1a2d1207f81cb5323`，Main SHA `82de60b4d14ab304000faf438b54f9b7e3f92e193cc6ab95bf5ee46f6cb88cd2`，caller draft SHA `0cba0edc12fa9c1f31820a15e017f9a8b41b3c82319b564027cb54f6229420bc`。原80132編譯失敗、中間80295來源與binary均保存。交接為 `.build/full-v3-reader-prep-1/HANDOFF.md`（SHA `bb77ccf1590dbdeec1454c644d4befe0aebdd640a298c63e38eedab5cf327db4`）。

已續派原C `FULL-V3-W1-READER-RUN-1`，工具接受Sol/max、actual serving UNKNOWN、child0。適用授權為使用者目前AGENTS的「已確認無外部副作用的本地驗證與相關修正可持續執行，無須逐步請示」與本輪續行；T0已確認這個私有CLI只讀固定離線副本，啟動自身reader、寫新測試輸出，不含App／NSApplication／Agent／Core／worker／網路或真實資料。這不是復用舊App單次grant，也不解鎖普通GUI／新候選／B STOP／C hold。

固定R1→R4只跑一次，首個非預期／正式工具拒絕即停，180秒UNKNOWN保留原Task與Popen wait；不重試、替代、外加訊號或更換工具／權限。只可沿既定新output與另存runtime交接，prep原件凍結。此段是準備接受及派工，四案結果尚未驗證；後續由T0核對原owner完整receipt與外層wait。A同時處理W2兩個App私有檔，輸出／build互不干擾，總預留3。

**W2-SELECTION-1 來源與編譯限定接受（14:24 +08）**：原A回合 `01a13e28-4d63-76e1-b104-adf6aaf2c4c6` completed／idle254。T0已讀完整345行diff及HANDOFF，核對App私有hooks、入口跨await基準、首次checkpoint與非空真operation同次CAS、原ACK／context／偏好完成順序；432來源／488輸入與實際bytes一致，僅NativeAppVersions及NativeAppRuntime變更。journal欄位／format、Transport／Agent、正常retirement fixture及其餘430來源保持。原build PID81246／owner81244／wait0，raw stdout有實際compile/link；binary SHA `3a4e653b544019c1ea7a68dfdc9bf398c7e557c579f373a134408d2d701db73d`，diff SHA `2bbce7bc9dc49a7d5cd8b17f06d26f014c793eeb459a7dfbd00b87d7c59701ea`，manifest SHA `839436dd3a81188625563824e1cf544d4ef09746db2dc08bf4a75263879cacb7`，completion SHA `57643e1e16823234178739036cec76067601cb26ff74c51329dfe642bc15278e`。固定交接位於 `.build/full-v3-automation-1/audit/FULL-V3-W2-SELECTION-1/HANDOFF.md`。兩輪原compile、中間binary及警告都保留；runtime未執行。

必要缺口不以來源接受消除：CAS後RPC未送達的not-admitted證據、wasRunning=true未完成select的原core角色、被拒select保留原manifest的角色、成功選用後另一次apply的跨App持久責任；原Agent消失的crash terminal producer亦未補齊。選用成功後check/apply仍是明確後續操作，同App selectedTransition保持。

**W1-READER-RUN-1 未通過，原證據接受（14:24 +08）**：原C回合 `01a13e16-119d-7c22-8172-778bd3838ced` completed／idle55。T0已讀回實際started／wait／66-byte stderr、完整runtime交接與產品讀取guard；CLI81703的原wait1，外層Python草稿exit0不能抵銷。`unsafePath("python3")`發生於四案前：私有Main誤用NativeDataFileIO的nlink==1儲存契約，實際系統 `/usr/bin/python3` 是nlink78的一般檔案且原SHA符合。這是測試入口錯誤，非安全審批拒絕，非reader close失敗。輸出根未建立、R1–R4未開始、無owner回條；reader PID/thread/FD/wait等保持UNKNOWN，無pending CLI原wait。沒有重試或放寬產品guard。原四份caller檔與source/binary/draft保持；runtime-HANDOFF SHA `d880ccb998883702d890a1db035db1772977eb3dc41d29e11f9dbc957c88bc02`，runtime-completion SHA `c6eaeb18599b89fdaf64fa12baf641a109dc5986bf0c6eab3c2664092c06c1a7`，位於 `.build/full-v3-reader-prep-1/`。

**下一批來源包已派原 A／C**：工具已接受兩者Sol/max、actual serving UNKNOWN、child0。A `FULL-V3-W2-RUNNING-SELECTION-1`只補真成功select／同原Agent／原core仍運行的App私有角色：歷史target manifest與原有效core分別核對，真historical/current kernel witness、精確request/owner及驗證basis必須一致；缺證據保持UNKNOWN，不降既有apply/archive門檻、不改持久欄位/wire/B來源。C `FULL-V3-W1-READER-INTERPRETER-PREP-1`只寫新 `.build/full-v3-reader-interpreter-prep-1/`，修正固定系統interpreter的私有唯讀完整性檢查；原prep-1整包凍結、94資源唯讀沿用，產品store契約與四案斷言不改。新caller須保留finally原wait並傳遞CLI失敗；只來源／非啟動檢查／必要編譯，不重跑或自行啟動reader。兩包不重疊，T0＋A＋C預留3；未新增Worker，GUI／B STOP／C hold及P6/P7保持。

**W1 interpreter 私有修復接受、修正版單次本地驗證續派（14:31 +08）**：T0讀回完整diff／helper／caller／HANDOFF，核對24個原凍結artifact、58來源副本及A原件、94唯讀資源、62編譯inputs；四案本體逐byte相同。新helper只對固定系統Python作有界fd／前後對名／owner／mode／完整SHA驗證，不改產品store單硬連結契約。原compile PID82483／wait0、raw logs與binary一致；CLI SHA `1c57a5d8893a37f7a178e0f670061765f39cdb35b05baeb0f9e69c90fb8cef63`，Main SHA `23a24c4a60da9c8927939ab5a7fa07f6a93f0ad9a56a9b698762638347fdeef9`，caller SHA `7f17f698a53508d28772f5e191f8809873b17d3a7cf7e7809ba52405315995b1`。新HANDOFF SHA `172ed45587321f9692b97e321daa1db911da4d3181bb1f310a07e11337de1ef7`、completion SHA `0a82d631d3076df143eca6ff1e10f4b15f709dbf4931e581e283cde3ebd5b8c3`，位於 `.build/full-v3-reader-interpreter-prep-1/`。

已由工具接受續派原C `FULL-V3-W1-READER-RUN-2`（Sol/max，actual serving UNKNOWN，child0）。依相同現行本地驗證授權，僅修正版CLI與新固定輸出根的一次R1–R4，首非預期停、180秒UNKNOWN保留原責任，不自動修後重跑此candidate。舊81703 wait1原FAIL不回填；準備接受不代表新Swift前置／reader案例已通過。A繼續running-selection來源包，產品與輸出不重疊，總預留3；其他產品／GUI／系統grant沒有解鎖。

**W1-READER-RUN-2 固定四案限定接受（14:39 +08）**：原C回合 `01a13e42-639f-7021-a35d-cf62fac916c4` completed／idle66。T0已讀全部原request／gate／六份獨立owner回條與原started/wait，逐項核對固定R1–R4；22個原始檔案pins、候選Main／binary／caller／manifest與prep freeze一致，舊81703 wait1失敗未改。CLI83167由同一原Popen wait0收束，wrapper exit0、stdout/stderr為0 bytes，無pending wait。

R1 reader83168，bootstrap/forms各17957，request2/2；R2 reader83172，真checkpoint4、close前request未返回、inFlight1，原Task返回cancelled、request1/1；R3 reader83173，兩個原close caller完整receipt bytes相同、request0/0；R4不存在interpreter按預期NSCocoaErrorDomain/code4未launch、無PID/termination/wait，原failure及同bridge close回條bytes相同。四個獨立owner各有四個原FD label關閉成功且無error、joined=true；前三reader原launch/wait thread相同、原waitReturned=true，實際termination是15/uncaughtSignal，不寫成自然exit0。這證明此固定private CLI中產品reader的四項行為，不替代普通App／chooser／GUI／Agent的收尾驗收。

固定runtime交接：`.build/full-v3-reader-interpreter-prep-1/runtime-HANDOFF.md` SHA `296334d98e79833a68b8bbaad89c73a0d3f76c811336b638e8101bb2229a16ee`，runtime-completion SHA `f854b610cc93caec68959462e2f6e5efdb0ce7f6c3a93d5795d9633f98763ef4`。C補充唯讀核對曾以過寬檔名篩選誤判R4預期open-failure檔，原AssertionError保留；改按原固定18檔清單及既定判準讀回，沒有改candidate／runtime斷言或重跑。一次修正版執行結束，停止擴測。

W1下一個必要證據仍是普通GUI固定八案與最後chooser／App正常Quit。準備須匹配A最終來源及候選，待目前A的running-selection來源包收束後續派同一產品writer，避免凍結在途來源；C本reader包結束、沒有另一個不依賴A最終來源且未受hold的ready執行包，保持idle，不以idle推定工具slot釋放。T0＋A活躍2、child0；C簽署final不提前整合，B STOP／C原GUI hold／前景與新候選授權界線不變。每小時回顧仍13:50→14:50，未以此驗收更新冒充方向回顧。


**W2-RUNNING-SELECTION-1 診斷與還原證據接受，產品未完成（14:48 +08）**：原A回合 `01a13e3a-ac92-7262-a6d3-60bc7c073cd8` completed／idle265。T0讀回最終HANDOFF／completion，核對Client、owner選用／core責任及App派送來源；原core存活時成功select回條的childrenJoined為false，Client卻要求true，完整ACK因此無法到達App持久保存，恢復原manifest亦有同一缺口。原operation query只保存descriptor摘要，不能由basis補造完整ACK。這是來源已確認的前置矛盾，沒有新增產品runtime失敗或通過。

未採用草稿的原build PID83754／owner83752／wait0及binary SHA `1769799b95e8d54a41985d00acc7fb1c9bb805db799559c9257ba0e138bc4247`保留。純資料程式PID84500／wait0的1構造正例及8拒絕案例只證明草稿role predicates；不算真ACK或產品能力。兩個稽核腳本錯誤原件亦保留。T0實際核對432來源與還原map一致、產品diff為空、11個交付引用及原compile/run logs與binary pins；現行產品仍對應已接受PID81246，不重編未變來源。固定[交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-RUNNING-SELECTION-1/HANDOFF.md) SHA `88df560974563597e91f7fbfe660f6a93fe04599c355666a134cfcb304f54fc1`，completion SHA `d06069b99cdf1c8828a2c12f050f7c376e50e178024afbddde5ddcc4b99eab4f`，restore SHA `e50f0bda4a123ab3acfc35fb0da16ba3bb3d30459cf6788deb1f2180e97448fd`。

App私有真control／嚴格原core proof派送是後續最小提案，初次及恢復選用都須核對；尚未實作，不刪Client全域guard、不修改Transport／Agent／wire／持久格式，也不把core存活寫成joined。CAS未送達、拒絕select、後續獨立apply及原Agent消失的producer缺口保持。

**W1-GUI-PREP-2 已續派原 A（14:48 +08）**：工具接受原A／local、gpt-6.1-sol／max，actual serving UNKNOWN、child0；新回合 `01a13e51-9bab-75d0-bb28-cf30757a710f` 已active並確認範圍。只寫新audit，更新原固定八案、已接受PID81246的App與未受影響元件／封裝命令、0700新根preparer及始終保留原Popen wait的caller草稿。stdout/stderr須為自有regular files；第八案明列普通quit原JSON、tools outer、catalog原owner/thread/FD/wait、Logbook與shutdown及原App wait的直接判準，缺診斷仍UNVERIFIED。沒有執行preparer、封裝、codesign、App／reader／Agent／format或GUI，候選最終SHA尚UNKNOWN；舊grant不復用、C23不作W1前置。T0＋A預留2，C idle不推定工具slot釋放。

**14:50 +08 實際每小時方向回顧**：距13:50約一小時，重新核對7.1d、目前README接受範圍、A新active／C原completed handles與既有hourly automation（ACTIVE、原T0）。主方案SHA仍 `b66e62d8a31ce85de3aa05e2b4c2500c53ca5e684a6bd83d9133ade4b9bc3528`。新增的是W2跨await／一般選用來源修復與W1新close/join的四項真reader證據，沒有新增普通GUI整項或完整可用候選。

本小時最重要偏離是running-selection先寫草稿與編譯，再發現真ACK被既有Client gate阻斷；還原到既有最佳狀態不算進展。停止此草稿的繼續編譯、構造檢查擴充及已通過reader／candidate3重測；後續修復先驗完整producer→派送→持久保存→恢復路徑可達，再做最小App私有變更。當前先完成主方案優先的W1八案準備，下一個可觀察交付是同源、可審查的候選準備命令與真普通退出判準，必要驗證限實際pins、AST及引用一致性，不新增通用框架。準備／hash／派發與純資料PASS都不計使用者可用成果。

W3／B SYSTEM STOP、C master256/boundary GUI hold、真正前景／新候選及單次執行授權界線、P6/P7順序保持。C的四案工作已結束，目前無另一個未受hold、與A來源無相依的ready執行包，故不為並行而追加工作。下一筆方向回顧15:50 +08；不補記未發生的歷史回顧。事前備份與本次diff在 `revision-174/README-before-W2-diagnosis-W1-prep-hourly1450.md` 及同名 `.diff`；非Git，未初始化或commit。


**W1-CLOSE-2 與 final GUI 準備限定接受（15:25 +08）**：原 A 回合 `01a13e51-9bab-75d0-bb28-cf30757a710f` completed／idle281。T0 已讀回實際單檔 diff 與 Quit／一般 close 呼叫路徑：NativeAppTools 在 panel.cancel 前固定同一原 caller ID／Task，重入不覆寫；closeAndJoin 等待該原 Task 與 outer completion，取消退出只清本次 capture，未完成責任保持。僅該檔變更，SHA `c579284c8e9a7d0889f162868283cb56ca0d628b4255963abde4393e2e60f7b4`；公開／wire／DB、加密交易與 Catalog 未改。原 App build PID86292／owner86290／wait0，432來源與488輸入前後一致；binary SHA `7346bc129a4b5d96ecc9c0c295874deb3cd257d9f2703e6b377d4db42c70bc6b`，stdout／stderr及既有警告保留。沒有新增鏡像測試或重編未變 Agent／Worker。

來源交接：[W1-CLOSE-2/HANDOFF.md](../../.build/full-v3-automation-1/audit/FULL-V3-W1-CLOSE-2/HANDOFF.md)，SHA `8b62ea9a4168af66c150c3711350a0d4d22ddd6ce1d4e8e093aa67330fe5c087`；completion SHA `91539c0c6dddebf62847163253c7232c9e6bc1b1fa163cf2d9d0168deb18802a`。最終準備：[GUI-PREP-2/final/HANDOFF.md](../../.build/full-v3-automation-1/audit/FULL-V3-W1-GUI-PREP-2/final/HANDOFF.md)，SHA `1f67311e5632268c71ddaf1293d1a0e157a8cb65c072209a7ce6f0e455919019`；completion SHA `580d58a828ffbff2e97cdf525b14d003333c251b08ff62d6fc0cb69d94e808dc`。T0 核對22項交付引用、12項封裝／fixture引用及三份草稿AST，讀回完整八案與第八案原await／13 stages／catalog原wait及4 FD／Logbook與shutdown必要證據；不得以App exit0代替。來源／編譯與準備接受不等於GUI通過，Agent自身OS exit仍UNKNOWN。

final caller 已排除 evidence 變數覆寫及診斷寫入先於 finally wait 的缺陷；始終保存同一 Popen wait，沒有啟動起算timeout，任何診斷錯誤不被exit0清除。舊未執行草稿與錯誤180秒提議完整保留，不算runtime失敗。20分鐘只為新的單次GUI操作窗口提議，不延長歷史批准；首非預期停止後案，原wait未返回仍UNKNOWN。新候選 `candidate-A-w1-gui-final2` 與唯一runRoot `ordinary-w1-gui-final2-20261015T071500Z-3fb6a94c` 已實際核對不存在；packager／preparer／caller／codesign／GUI執行均0。簽後SHA及真package SHA未知，不能使用占位值。

工具角色限制保持明確：A本輪沒有直接Cua namespace；final/ 的 `automaticTextInput` 中 executing T0 與過去文件回條是歷史沿用，**不是本輪T0接管授權或worker工具可用證據**。真正GUI角色、正式工具／macOS權限與前景時段須在啟App前確定；不得先啟動探測。依7.1d，新封裝與前景各自需要適用批准；可先審查一次條件式兩階段授權，實際每階段仍須核對前置。A停止待續派，T0＋A預留2、child0；C idle不推定slot釋放。此刻不改A staging，以保留準備pins；B STOP／C hold／C23未整合與P1–P5→P6→P7保持。本筆為工作包驗收，下一次方向回顧仍15:50。事前備份 `revision-174/README-before-w1-close2-final-prep-acceptance.md`，非Git不建立commit。


**W2 App 私有 ACK 來源包派發（15:30 +08）**：W1 固定準備已接受，新的封裝／前景批准問題待使用者回答，未執行相依動作。原 A 下一包 FULL-V3-W2-PRIVATE-ACK-1 僅寫新 `.build/full-v3-automation-1/audit/FULL-V3-W2-PRIVATE-ACK-1/` 的必要已核實來源／build隔離副本；不寫現行A staging／W1 final，不整合，不改候選／run。可修改NativeVersionReplyDispatch、NativeAppRuntime、NativeAppVersions、NativeVersionRecoveryJournal四檔私有接線；全域Client、Transport、Agent、B、wire、公開契約、DB及序列化格式／欄位不動。

設計固定初次選用→CAS原request→真完整ACK保存→原operation query與新App hello/current→明確恢復原manifest的新request／ACK→恢復再中斷。送出前須同一真原query、完整basis／context與core proof；真ACK嚴格核operation/session/peer/epoch、target manifest、原core claim/instance/PID/start/boot/executable/input/kernel binding/snapshot/完整descriptor與非core保留責任。無proof分支保持原childrenJoined gate，不一般性放寬；核對後才reconcile／didResolve。restore新ACK將覆寫lastResolvedOperation／resolvedReadbackBytes，須依實際target及phase辨別，不沿用初次target假設。缺完整ACK、descriptor、原owner或CAS後結果未知均保留UNKNOWN，不重送或合成終態。確認原core保持時只恢復manifest/context，不stop/check/apply；真正owner消失producer缺口另列。

交最小diff、一次必要App編譯與新ACK／第二次中斷分支的必要純資料檢查；原9案未變覆蓋沿用，不加framework。不啟App／Agent／reader／Core／GUI／crash／codesign／系統動作。A原Desktop handle，Sol/max、child0；T0＋A預留2，C無新ready獨立包，B STOP／C hold不變，不建新worker。若W1批准到達，由A於安全保存點優先封裝，T0不代做。一次T0派工工具JS解析SyntaxError發生於任何動作前，無文件／訊息副作用；修正呼叫後派發，非產品失敗。

派發已由工具接受至原 A／local，明確 Sol/max；原回合 `01a13e78-2e11-78f0-a2ed-6dc9713dbc9b` 已 active282 並確認隔離副本工作。C 仍原 completed／idle66，本地兩唯讀分析 child 均 completed；沒有新增角色，actual serving UNKNOWN。


**W1 新批准與 GUI 前置停止（15:35 +08）**：使用者15:32明確回覆「批准完整流程及本次 T0 GUI 例外」，涵蓋固定 candidate-A-w1-gui-final2 的一次 App／Agent ad-hoc 封裝、成品核對後的隔離根準備、正式工具／權限確認後一次最多20分鐘普通GUI八案、原catalog／embedded Agent／最多一次official1.14.2 format；首非預期停後案並正常收尾、保留原Popen wait、不重試。已通知原A保存W2安全工作點，優先一次固定封裝；W2副本不丟棄、不與封裝並行。此為使用者明確單次T0例外，不改一般分工或全域設定。

T0正式Cua文件讀取成功，listApps回傳既有com.openai.codex正在運行；為在候選啟動前核對macOS AX，對該既有App呼叫getApp，原工具拒絕：`Computer Use is not allowed to use the app 'com.openai.codex' for safety reasons.` 已按首非預期規則停止GUI，不再選其他App／換工具或輸入方法。拒絕只涉及Codex這個目標，不能推成候選App缺陷或所有macOS App不可用。原拒絕與實際前置操作保存在 [first-unexpected-tool-refusal.json](../../.build/full-v3-automation-1/audit/FULL-V3-W1-GUI-T0-PREFLIGHT-1/first-unexpected-tool-refusal.json)，SHA `c3f2afe14993e21b4b16baccf386bcb90373d730c966edc42e328f3408a87b8e`。

測試App／Popen／GUI輸入／format／candidate Agent／catalog均0，20分鐘窗口未開始，八案全部UNVERIFIED_NOT_EXECUTED。沒有產品runtime FAIL，也不自動復用此次GUI批准。A獨立封裝不依賴此GUI目標，仍按已批准的固定腳本完成一次；原腳本有非預期即保存，不重簽或另建候選。preparer／caller／runtime grant尚未執行，成品完成後先由T0核對；B STOP／C hold保持。本次是GUI工具目標拒絕，並非shell自動審批拒絕；不混淆原因。


**W1 固定封裝限定接受與 W2 續行（15:45 +08）**：原A回合 `01a13e78-2e11-78f0-a2ed-6dc9713dbc9b` completed／idle289。T0讀回完整 [封裝交接](../../.build/full-v3-automation-1/audit/FULL-V3-W1-GUI-PACK-1/HANDOFF.md)，SHA `cc55217776e713ec07451f8f31e7fb28ce3ac2fd53e50664ae9785d839074699`；completion SHA `12bb2beb70c0ffdc7d86563703d21e9a754ce0d0bd20a482a084963b005025f7`。17項交付引用核對一致，原packager PID87883／owner87882／wait0；14個codesign原command／stdout／stderr／wait全部0，僅App及Agent各一次literal '-'簽署，原deep/strict verify通過。成品186檔實際bytes與inventory相同，7項變更在既定8路徑allowlist內，Agent資源seal未變（2200 bytes，SHA6686de10…，原metadata sealed files=0），新Agent簽章與CDHash有直接證據。只讀檢查器誤用集合相等的AssertionError原件保留，依原subset規格修正；未重簽、重封裝、修改成品或降低產品判準。

真成品 [candidate-A-w1-gui-final2/Xiliu.app](../../.build/full-v3-automation-1/bundles/candidate-A-w1-gui-final2/Xiliu.app)，[package.json](../../.build/full-v3-automation-1/bundles/candidate-A-w1-gui-final2/package.json) 94499 bytes、SHA `ee25df46c60b6b7a74e9e2b681f47c3f2d654f3cc1e015e9203817e272bbb9b7`。簽後App SHA `fc1fa0e27eedae0a9f5f8390df9b89ad766c6696685efc06a220db6153b63b27`，Agent SHA `56a52facf8281913abb7d023da3b63915cc2b0d55ff0de5fe238b81c2b933bf2`；identifier分別local.xiliu.app.automation.w1guifinal2／local.xiliu.native.runtime.automation.w1guifinal2。兩版core、Worker、catalog與原candidate3 bytes保持，來源432及相關inputs保持。這僅接受靜態測試候選，未安裝、啟動或形成日用版；非Apple Development簽署／P6證據。

GUI首非預期STOP維持：Codex目標拒絕是T0前置選擇所遇到的工具限制，不是汐流runtime FAIL。八案均未執行、20分鐘未開始、無Popen／format／候選Agent／catalog；不復用本次GUI批准，preparer／caller、runRoot及runtime grant均未建立。後續GUI須重新固定適用前置與新一次授權，不能換目標重試本次流程。

W2原隔離checkpoint SHA `cb8397a60d17fb020c07314e0f6668ba00a2223ac1d97c358a31622305879d62` 與PAUSED-HANDOFF已讀回；尚只有三檔未採用草稿副本，不能當整合成果。現在續派原A恢復先前已授權的W2-PRIVATE-ACK-1來源工作，範圍及四檔／格式／非啟動邊界保持；此次續行與已停止GUI無相依或替代關係，仍不寫A staging／W1成品。T0＋A預留2、child0，C idle／B STOP／C GUI hold保持。下一筆每小時方向回顧15:50。


**15:52 +08 實際每小時目標回顧**：主方案7.1c／7.1d與plan SHA保持，已核對相較14:50新增實際差異、W1原編譯／封裝證據及原A/C狀態。W1-CLOSE-2只有單檔原caller／Task捕獲修正；固定新候選已由T0接受靜態內容，完整普通操作仍沒有新增通過。GUI前置對Codex的拒絕由T0目標選擇造成，不視為汐流失敗，也不能由此斷言其他App不可用；本次已停止、不另探測，八案保持未驗證。讀回檢查器7/8集合錯誤保留並按原規格修正，未重包／重簽。

本小時主要成本與偏離是準備／證據往返及錯誤前置目標，仍未轉為新的使用者可操作成果；不增一般觀察框架，不再重核未變候選或重跑reader四案。繼續既有必要W2來源包，要求完整ACK接線可達且再中斷可辨識後才作必要編譯；未完成草稿、檔數、hash、模型同意不算產品能力。下一可觀察交付是四檔範圍內的最小實際diff、原App compile及新ACK／再次中斷必要純資料正負例，runtime另列未驗證。

原A回合 `01a13e86-e564-7ac1-94d5-f660745b9135` active293，已開始隔離副本編輯，尚未交固定成果；C仍原completed／idle66，兩本地唯讀child completed，T0＋A預留2、child0，無新worker或槽位試探。W1主staging／候選保持，B SYSTEM STOP、C master256／boundary GUI hold、C23待前置、P6／P7未驗不變。原automation檔已重新讀回ACTIVE／每小時／原T0，未改或重建排程。原定15:50，實際本筆時間如上，不回填準時；15:51首個文件寫入腳本遇stdin非UTF8 SyntaxError，解析前停止、未寫入，修正工具命令編碼後保存，不是產品失敗。

### FULL-V3 revision 175：W2 私有 ACK 隔離來源驗收與逐檔整合續派（2026-10-15 16:11 +08）

原 A 回合 01a13e86-e564-7ac1-94d5-f660745b9135 completed／idle307。T0 已讀回四檔實際來源與 diff，核對真 query→原 request CAS→既有 client.control→完整原 ACK→context／pins 再核對→reconcile／didResolve 的接線；無 proof 的原 select 全函式及既有序列化結構保持。恢復原選用以新 request／真 ACK 保存，再中斷依最後真 target 與 phase 分辨，不在已恢復分支重送。原 owner／basis／完整 descriptor 缺失、pending 或保存後向量不符仍 UNKNOWN；沒有補造歷史回條或在保留原 core 分支 stop／check／apply。

限定接受 [W2 交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-PRIVATE-ACK-1/HANDOFF.md) SHA 1f1298f0cb084d7e8e0e65bb679e14f2e5a8d80a92fcf0eab24432de390ec6ab；completion SHA 23d19bfe07b2e2399793b56e1c17e2fa785e41e5b9c77b5b37fd783d905b30c4，source-manifest SHA d547e50b2a7683b86d10648ef2971c45a0686b39aac05e150a002ada1276ddd5，product.diff SHA 707cce5614011900af5d54a058750ced13a56540ced616e6304653452fd827be。唯一完整 App compile 原 PID89533／owner89532／原wait0；432來源、488輸入與前後清單一致，原stdout／stderr及既有警告保留，四個變更檔沒有新增編譯診斷。raw binary SHA a480e65b03420fea4763161efa72e2358ebaed8da704d55d2a3f64f2a323be57。T0另核對18項新資料測例、173輸入、11段直接抽取原碼及原compile/run waits；既有9案所測8個未變函式沿用，不重跑。

純資料檢查器首次漏 try 的 compile FAIL，以及文件檢查器任意要求至少32個表格分隔符的 AssertionError 均保留。前者只補同一throwing條件的try，後者核對實際兩欄九列表格，沒有改產品判準或重編App。T0核對最終引用、原四檔備份、原A 432來源、隔離其餘483輸入與14項W1固定pins；W1 package SHA仍ee25df46c60b6b7a74e9e2b681f47c3f2d654f3cc1e015e9203817e272bbb9b7。這些只支持來源／編譯／純資料，真XPC ACK、App中斷重開與GUI均未驗證。

下一包 FULL-V3-W2-INTEGRATE-1 由原A作唯一writer：先驗收以上最終pins及主staging未變；保存主staging四檔原件與完整來源／輸入清單，僅將四檔已接受bytes逐檔合併並核對與已編譯隔離來源一致。不改根Sources、Transport／Agent／Client／公開API／wire／DB、W1成品與原GUI準備檔，不整合C23或B來源。此包只作來源整合與直接比對，沿用相同來源編譯及純資料證據，不重包／重簽／啟App、reader、Core、Worker或GUI。若出現新差異或衝突，保存並交回T0，不自動改碼或重編。

整合成功後，W1原固定preparer對主staging的來源假設將成歷史前置，不能照舊執行；已接受的W1固定候選本身維持不可變。後續執行準備須重新釘選匹配來源，既有GUI STOP與單次批准不復用。T0＋A預留2、child0；C目前沒有另一個不受hold且無來源相依的ready包，維持idle，不增加角色。此筆為工作包驗收，非下一次每小時回顧；下一筆仍預定16:50 +08。事前備份與diff見 revision-175，非Git未初始化或commit。


**W2 逐檔整合限定接受（16:22 +08）**：原A回合 01a13e9e-8e8a-7052-8e9e-1907a85f505b completed／idle313。四個主staging原檔已備份，只有四個已接受檔案bytes寫回；T0直接核對全部432來源與原隔離編譯清單一致、487 staging inputs及其餘483項未變，並核對原編譯driver為第488項獨立沿用輸入。實際整合diff統一來源標籤後與已接受product.diff逐字相同，沒有新改碼、重編、重測、封裝或執行。

[整合交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-INTEGRATE-1/HANDOFF.md) SHA 836017626eaf3189782f4897a55e668466c8350ebbbacd0d252b4279be367447；completion SHA 3528c98b29e20c1a1ef194a4c59d1cf65b369bcde99f6d5c003394bb15131585；source-manifest SHA b1cff59c12f4c2a5d87d27e8d431ba32edfaa104fb8b8d81f79322a88dd340d5；integration.diff SHA 753b0527866afba9ff71958c77aed982346c8d82bbd6fa294256430b1ccaf09b。T0驗收回條為 revision-175/T0-w2-integration-readback.json，SHA 974e02d7869cbdc3350b0af29d2d346c6f14ff30df6082f533e7e69bbdf7b886。T0首個映射檢查器把原driver列誤當staging列而KeyError，原trace保存於同處T0-integration-verifier-first-failure.json；按實際兩類輸入核對後通過，未改產品或worker交付。

W1 14固定pins／186成品檔的前後清單一致，原package保持；舊preparer對主staging的假設已成歷史前置，不能照舊執行。GUI STOP、真ACK／跨App／二次中斷未驗證及B／C限制保持。下一步只針對已列缺口做必要設計：普通select完成會關閉versionRecoveryJournalActive，後續明確apply目前只有在該旗標啟用時保存intent，selectedTransition又只在記憶體，因此該分支尚無完整跨App持久責任。原Agent消失的terminal producer屬另外邊界，不得轉派繞過B停止。尚未派發新apply修改或執行包，不把來源推論寫成已驗證runtime。原A此包完成後待T0下一個具體ready分包，C無新的獨立ready包；下一次每小時方向回顧仍16:50 +08。


**W2 後續明確 apply 的私有交易設計與續派（16:29 +08）**：T0 重新核對主staging全部432來源、原A completed／idle313及主方案pins；上一輪屬來源修改、編譯、整合的實際進展，非受阻回合。confirmSelection 的 completeRecoveryCheckpoint 會關閉 journal，selectedTransition 只在記憶體；Runtime.apply 目前僅在 journal flag 已開時保存intent，因此後續明確apply可在無持久request的情況下產生效果。這是來源缺口，不是本輪新增runtime失敗。

下一包 FULL-V3-W2-FOLLOWUP-APPLY-1 由原A處理主staging的 NativeAppVersions／NativeAppRuntime，必要時可改 NativeVersionRecoveryJournal 的App私有phase／判定接線；新audit保存原件、最小diff及前後pins。選用完成仍獨立完成，不延長為等待apply的交易；後續明確apply才建立全新checkpoint ID，以當前App/session/owner的同一真request作首個CAS，不能復活已完成checkpoint、重用舊operation或改寫舊成功。以同App真selectedTransition及已核對的原／目標context、basis、registry、工具／腳本責任、當前原件／資產／偏好／完整向量固定來源。只有記憶體transition仍可完整核對的路徑可據此建立新責任；跨App前置缺失不能由completed記錄或新owner idle推造。

新checkpoint必須區分原core／原選用組合及此次apply的目標descriptor；原向量須反映經既有owned-form-append檢查後的真原model現況，不抄過時basis向量，不把target forms當original。送出前最後一個await後再次核對context與資料，完整pending request／snapshot／descriptor及真epoch先CAS，成功才允許同一request送出。已存在的rollback/recovery交易沿原路徑，不建立平行checkpoint。任何CAS／身分失敗禁止效果，CAS後結果未知保留原責任，不重送。

真apply結果及必要current core witness完整確認後才持久resolve；在清除selectedTransition／舊bridge之前，須確認目標context／資料仍為此次輸入且journal完成成功。失敗的既有原版本恢復沿用實際operation與階段，不由選用的wasRunning布林一概套入保留原core的角色；恢復select／check／apply若發生中斷，必須保存最後真request與phase，缺據仍UNKNOWN。不得以永久禁止apply、全部結果UNKNOWN或只保存意圖卻不接完成／恢復來交付；若既有欄位不能表達必要身分，保存具體矛盾與最小提案交T0，不自行增持久欄位／格式或突破邊界。

此包只來源與必要非啟動檢查；必要時一次最終App編譯及新增交易判定正負例，未變ACK／role覆蓋沿用。禁止新bundle、codesign、App／Agent／core／Worker／reader／GUI／真crash、網路及系統動作；無Transport／Client／Agent／B／公開API／wire／DB／序列化欄位變更。原Agent消失的terminal producer、CAS未送達的not-admitted證據及其他已列缺口保持分開，不用此包繞過B STOP。T0＋A預留2、child0，原A Sol/max；C無新的獨立ready包，GUI STOP與W1固定成品保持。下一次目標回顧仍16:50 +08。


**16:52 +08 實際每小時目標回顧**：原定16:50，依實際時間記錄，沒有回填準時。已重讀主方案7.1c／7.1d、最新README、原automation及A/C權威狀態；主方案SHA仍 b66e62d8a31ce85de3aa05e2b4c2500c53ca5e684a6bd83d9133ade4b9bc3528，原每小時排程ACTIVE、原T0目標不變，未改或重建。相較15:52，新增已接受成果是W2四檔私有ACK接線、原App編譯、18項必要純資料案例及逐檔來源整合；既有9案沿用，沒有新增普通GUI或真核心／跨App通過，尚無新的完整可用版本交付。

原A目前仍在 FULL-V3-W2-FOLLOWUP-APPLY-1 回合 01a13eae-f8d2-7ac3-be4f-fd79dde02746（active324）；直接來源比對只有原分包允許的Runtime／Versions／RecoveryJournal三檔變動。新apply首個CAS、當前原件向量及恢復check request正在接線，尚未固定交付／編譯／接受。C仍completed／idle66、child0，T0＋A預留2，沒有新增獨立ready包，故不為填槽而分派。B SYSTEM STOP、C GUI hold、W1固定候選及原GUI STOP保持，P6人工簽署與P7另授實機順序不變。

本小時無新增未要求功能；主要風險是私有恢復狀態分支擴張及取證成本繼續累積，尚未轉成使用者可操作證據。接下來只收束本包首個效果前的request／owner／資料CAS、最後真operation及恢復角色、完成後才釋放舊context三條必要鏈；未變ACK／W1候選／reader四案不重測，不建一般驗證框架。下一個可觀察交付為這三檔最終diff、一次對應最終來源的App compile、必要新增純資料正負例及明確剩餘缺口；若現有私有欄位無法完整表達便交具體矛盾，不能以全面UNKNOWN或永久禁止apply算完成。下一次回顧預定17:50 +08。

本次T0回顧首個寫入命令在解析stdin時發生非UTF8 SyntaxError，未執行寫入；補明UTF8編碼後保存，原診斷留於revision-175/T0-hourly-write-first-failure-20261015.json，不是產品失敗。


### FULL-V3 revision 176：後續明確 apply 的持久交易來源與編譯限定接受（2026-10-15 17:13 +08）

原 A 回合 01a13eae-f8d2-7ac3-be4f-fd79dde02746 completed／idle345。T0 已逐段核對三檔新交易接線、完整最終 diff、原 caller 及固定交付：同 App 真 selectedTransition／session／owner／epoch 在 connection 前守門，避免隱式 select；當前原件及目標向量分別驗證，真 apply 首個 CAS 使用全新 checkpoint。await 後若原 admission 失去 transition 或出現另一筆 checkpoint，禁止略過 CAS 或插入他筆。真結果與 fresh core 角色、原／目標資料再次核對，持久 resolve／complete 成功後才釋放 oldBridge。失敗沿既有補償與跨 App 回讀，保存實際 stop／select／check／apply request，followup phase 不因中間恢復丟失；未知原責任不重送。

限定接受 [本包交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-APPLY-1/HANDOFF.md) SHA e59376d574bbacc3e2be1a916753d7cd37b21ca8ee79a117c6b9114d787f7e40；completion SHA 698dcc17743abfb6a2add759e8d20e7e57f4714141159da16dab296bee44dbee，manifest SHA 31680180b294dcf6656808f3130cabcf127a9f1ebc0411fa194802825d89b570，product.diff SHA 1aec2535183e234dc206f4c824fae61d9b0e0f96cb029dcf54a994891eeb6517。最終 attempt-2 原 Popen93396／owner93394／原 wait0；432來源／488輸入穩定，raw binary SHA ff1a57d26d725f64d839520712b5c2eb6dbdb5a1b8ec6d4a6dc02b55f3c029ff。原stdout有實際link完成、零error；三個修改檔無新編譯診斷，其餘既有警告保留。

新增19項純資料案例的原 compile92790／run92799／owner92788 waits皆0、173輸入一致；包含恢復check三案。原18＋9只沿用12個逐字未變函式，新增check分支的generic RestartReceiptRoles.validate不冒充未變。T0核對902個去重檔案引用、完整來源／輸入、四個抽取enum與四個runtime函式、四個未變Codable結構、三份原備份與失敗編譯來源，直接重建product.diff逐字一致；其餘484 staging inputs及W1 14 pins／186成品檔保持。T0核對回條位於revision-175/T0-w2-followup-apply-readback.json，SHA c6530de888174e149c090f30db7b28a73becba0f0f487a2f5cafd3fc572ecfae。未重跑既有產品或純資料測例。

首輪新增refresh接線引用不存在的workspace，原Popen93060／owner93059／wait1與當次穩定來源／488輸入、原四筆錯誤及logs全部保留。T0按既有失敗修復授權追加獨立attempt-2；最小修正為Runtime弱versionController、Versions.init綁定與active journal缺controller即保留責任。T0一度早於原wait發布而讀不到receipt，原查詢失敗另存revision-175/T0-premature-build-receipt-read-20261015.json；待原件發布才核對，未由compiler診斷推定退出。這兩項不回寫成首次通過。

本包只建立來源／編譯／純資料證據；真CAS／ACK、完整成功或失敗恢復、App異常中止重開及二次中斷均未驗證。沒有新bundle、codesign、App／Agent／Core／Worker／reader／GUI或系統動作。原Agent消失的terminal producer與CAS未送達的not-admitted證據仍是獨立缺口，不能由新owner idle推定；B STOP不變。下一步先由T0核對既有W2驗證入口是否能直接覆蓋本包，固定實際對象、步驟與原caller收尾後才派相依準備，不繼續增加推測性恢復分支或一般框架；新執行與候選仍依適用明確授權。原A目前idle，C沒有新獨立ready包，child0；GUI STOP／C hold／C23待前置／P6及P7未驗保持。主方案7.1c／7.1d不變；每小時回顧下一筆仍17:50。非Git，事前README及差異保存在revision-176，未初始化Git或commit。


**W2 真流程驗證入口設計與原 A 續派（17:21 +08）**：T0核對主方案／README及三檔最終pins未變、原A idle345／C idle66；上一輪有實際來源修復、編譯與驗收進展。現有NativeVersionIsolationChecks在NSApplication建立前啟動，但apply案例沒有先選新版本；NativeVersionRecoveryAppChecks正常退役入口另建fixture checkpoint且wasRunning=false，不能重播當作新followup驗證。既有GUI入口不因新來源解除STOP。

下一包 FULL-V3-W2-FOLLOWUP-RUNTIME-PREP-1：原A只在主staging新增專用NativeVersionFollowupChecks.swift，並在既有NativeVersionIsolationChecks的明確四案入口作最小路由；既有產品三檔及舊案例保持凍結。沿既有scope、普通NativeAppWorkspace／Versions／Runtime、官方1.14.2→1.14.1及獨立非機密資料，固定idle-success、running-success、running-lost-ack、running-later-pref四案。前兩案驗同App真正選用獨立完成、新apply的真request首次CAS及完成；第三案只丟棄已取得的真apply ACK後回讀同一operation，不能重送；第四案在fresh check後／apply前修改自建偏好，驗原件保留且未送apply、不建新checkpoint。保留原／target core、完整descriptor、source及非空asset、journal／context角色，不能用直接client.apply跳過產品流程或人工checkpoint代替。

用既有App私有willSend閉包包住原closure，在它成功保存後、返回send caller之前唯讀保存實際journal回條；後續intercept只觀察真回覆或本案明示的單次丟棄，不構造receipt。正常完成後才關閉；非預期失敗先保存原回條，只對本次自建且精確認證的owner收尾，不探測／操作歷史PID或任意kill。需取得全部邏輯joins與原App Popen.wait；收尾未確認不exit冒充正常。一次runner順序四案，第一個非預期停止後續，不自行重試、延長或重寫斷言。

本包僅實作隔離測試入口、直接必要App編譯及靜態preparer／runner／封裝腳本準備；不執行App／Agent／Core／reader、實際封裝／簽署、GUI／crash／系統動作，不建立通用框架。輸出限新audit包及必要隔離compile/cache，來源／scripts／fixture均須釘選；候選成品仍待適用批准。原retirement／W1成品與FAIL唯讀沿用，沒有重播；原Agent消失、真跨App及完整失敗恢復仍屬未完成W2，不被四案取代。T0＋A預留2、child0，原A Sol/max；C的固定封裝輸入依賴本包最終binary，無另一獨立ready包，維持idle。B STOP／C hold及P6/P7不變，每小時回顧下一筆仍17:50。


### revision 177：17:50 目標回顧與 W2 準備進展（2026-10-15）

T0 於 17:50 +08 核對主方案 7.1c／7.1d、README、原 A ACTIVE revision363、原 C 已完成且 notLoaded revision67；原每小時排程於 17:45 讀回 ACTIVE，未重建或改排程。相較 16:52，W2 三檔後續 apply 來源與必要純資料／編譯已限定接受；目前只新增 NativeVersionFollowupChecks.swift 和 NativeVersionIsolationChecks 四案路由，先前產品三檔未動。本包 App 編譯原 Popen96788／owner96786，09:48:33 UTC 原 wait0；T0 讀回六項回條引用與 489 個實際輸入 pins、前後一致，433 個來源／Package pins 對應目前來源，stdout 無 error。raw App SHA7492210909eda9b848a3e4b22d587cfe1271f7986871f5a9bd15c656c048acbb，未封裝、簽署或執行。

T0 初讀發現 later-pref 拒絕後缺原核心及保存資料的直接核對，且 CAS 觀察失敗後仍會繼續 send；已交原 A 在本驗證入口補上並讀回修正，包含原 client 的 current query、保存 workspace／來源／非空資產／target context 比對，以及取證失敗 throw 後保留 pending journal。此為準備階段審查，四案尚未執行，也不解鎖原 Agent 消失、跨 App 真 crash／二次中斷、完整恢復或 GUI 必要驗收。

本小時沒有新使用者可操作成果或普通 GUI 通過項；持久交易與驗證準備耗時仍是主要偏離風險。繼續僅限原 A 收束本包固定 candidate/preparer/runner、靜態驗證與完整交接，T0 針對性核對後才提出具體候選／執行動作；不重播未變 W1／reader／ACK 測試，不加通用框架。T0＋A 佔用／預留2、child0；C 相依最終輸入且無獨立 ready 包，B SYSTEM STOP、GUI STOP／C hold／C23 前置與 P6/P7 保持。下一個可觀察交付是本包最終固定腳本及審查結果；下一次回顧預定18:50 +08。非 Git，保存事前 README、差異與本次核對摘要，未初始化 Git。


### revision 178：W2 四案背景驗證準備限定接受（2026-10-15）

原 A 於 18:16 已完成並 idle386；T0 核對 [FULL-V3-W2-FOLLOWUP-RUNTIME-PREP-1 交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-RUNTIME-PREP-1/HANDOFF.md)、completion、manifest、完整 diff 及實際來源後，只接受準備範圍。唯一既有來源變動為 NativeVersionIsolationChecks 的三行路由，新檔 NativeVersionFollowupChecks 為372行／36,944 bytes，SHA3530f4e2d7ddaf11b7f795308b65c596238ef02f670bdf6b6f39ff3e14ffb104；431個原來源與486個原staging輸入保持，先前產品三檔未改。原 Agent／Worker 的159／69項完整相依範圍與原編譯來源逐項相符，可引用既有 raw 元件，沒有宣稱同批編譯。

首輪編譯96788／owner96786／原wait0保留；其後只為原runner逾時停止訊號與child守門補入必要入口檢查，另編譯最終來源，並非修回失敗。最終原Popen98765／owner98763／wait0，433個來源／Package pins與489個編譯輸入前後一致，stdout實際link完成且無error；raw App SHAbee9507470ead32a373d24b7430331b7e0c5b8223cd52e0867791aaa765bd144。三支腳本AST及受攔截的validate-only全部通過，未觸發子程序、寫檔、copy或mkdir。T0重建完整diff並核對747個去重檔案pins；W1的14 pins／186成品檔、原編譯及checker FAIL保持。T0自身兩次唯讀核對錯誤（整數誤當集合，以及含path紀錄直接對比不含path紀錄）及正確按path／bytes／SHA分別核對的結果保存在revision-178回條；沒有改產品或Worker證據以通過。非Git，保留備份與差異。

固定 [input-spec.json](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-RUNTIME-PREP-1/input-spec.json) SHA3f6d763bc35744b84c50ba3a807b6c69457e3bd4a455ee0ebc111af639606d5a；completion SHAb81d6d7149bd81fc785f8b3a3ee88a76b949231767c93d1b5bf7224685cc5a1b、manifest SHAd9f797e2b2879c2e3090e2944506263e6809cbb33abe878c18bef15ebde87ae9。四案為idle-success、running-success、running-lost-ack、running-later-pref，runtime均未執行；CAS只觀察真closure後的原journal，觀察失敗throw阻止send；偏好拒絕查真原core並核對保存資料。單一runner每案240秒觀察窗、第一個非預期停止後案、同原Popen wait保留；逾時不等於退出，既有await可能先返回後才讀停止旗標，未確認join不exit。這些仍是待執行斷言，不能提升正常Quit、reader或Agent自身OS exit證據。

下一個具體動作待適用批准：僅按上述spec與固定package-candidate.py，在全新 `bundles/candidate-A-w2-followup-runtime-1` 複製／更新指定App及原Agent，使用 `codesign --sign -` 封裝這個隔離候選；原W1及兩個core／已簽Worker／catalog／profile保持。T0核對新package的公開身分、完整inventory及來源後，可在同一批准範圍按固定prepare-entry.py建立計畫內四個全新data／evidence／fixture root，保存實際package／preparation pins；任何既存路徑、pin不符或非預期即停，不覆寫、不重試。此提議不啟動App／Agent／Core／Worker／reader，不執行四案runner或GUI，不操作私鑰、helper或系統網路。新package與preparation SHA目前UNKNOWN；真背景執行依固定成品及適用批准另行處理，舊single-use及GUI批准不可重用。

準備完成後維持來源及腳本凍結，不再增加取證框架或重播19／18＋9、W1、reader、ACK案例。原A idle386、C最後工作已完成／notLoaded67，child0；C的正式整合仍有真依賴，無另一獨立ready包。W2原Agent消失terminal producer、not-admitted、跨App真crash／二次中斷及完整失敗恢復仍未完成；B STOP／GUI STOP／C hold／C23與P6/P7不變。每小時回顧最近17:50、下一筆18:50，原排程ACTIVE；完整目標保持進行中。


### revision 179：W2 單次封裝與隔離資料準備獲准（2026-10-15）

使用者於18:23 +08明確回覆「批准這次封裝與資料準備」，對應revision178提出的固定input-spec SHA3f6d763bc35744b84c50ba3a807b6c69457e3bd4a455ee0ebc111af639606d5a及全新candidate-A-w2-followup-runtime-1。此批准涵蓋一次固定封裝、新App／Agent ad-hoc簽署，以及T0核對成品後建立計畫內四個新資料根；不包括任何產品程序／reader、四案runtime、GUI、helper／系統網路或私鑰操作。首個非預期保留原回條並停止，不覆寫、不重試、不改來源或腳本。舊批准不重用。

18:26 T0已重新確認原A idle386／最後turn completed，固定spec與兩支腳本pins未變；預留T0＋A兩席、child0，不新建Worker。原A為唯一封裝與資料準備writer，先執行package-candidate.py --execute-approved --accepted-spec-sha256上述完整SHA；提供原Popen／wait、成品inventory／公開簽署資料與package SHA後停在T0針對性核對點。核對通過才續派同一批准內的prepare-entry.py，不再次詢問同一授權。C正式整合仍有前置依賴，沒有其他獨立ready包；B STOP／GUI STOP／C hold保持。最近方向回顧17:50，下一筆18:50。

**本輪自動審查與重新明確批准**：首次send_message_to_thread被automatic approval review拒絕，理由是審查器沒有把歷史轉錄中的批准視為當前可信授權。該訊息未送出；T0再查原A仍idle386、最新turn仍舊completed，新candidate、package操作回條及四個run root均不存在。T0沒有改工具／worker或間接執行，已保存原拒絕。使用者隨後直接回覆本輪具體問題「批准上述一次封裝、ad-hoc 簽署與資料準備」，涵蓋固定candidate／spec、App／Agent ad-hoc、核對後四案資料準備；不含runtime／GUI或產品啟動。此新直接批准允許續派相同原A／相同封裝動作，並非繞過拒絕；原先封裝實際執行仍為0。

**封裝限定接受**：原A按本輪新直接批准執行一次固定封裝，原Popen3908／owner3907，10:32:21–10:32:23 UTC，原wait0、stderr空，未重試。新candidate-A-w2-followup-runtime-1/package.json為94,644 bytes，SHAe785396dae01ba55a5276e5623eef22f011b6f4ec92ab58b66aa584daf44a443；簽後App SHAed4457c4ee773bd9f0dd8a516fd3833f1fd4d61ccc150d54aed6dd0007d769ab、Agent SHA288a30260a85a0b160fefadb52e284a5c7abea3a2e418f438b0592e0c30369ec。新App identifier local.xiliu.app.automation.w2followup1、Agent service local.xiliu.native.runtime.automation.w2followup1，原公開metadata均為adhoc／Team not set／runtime。只對新App與Agent各簽一次，Worker既有簽署完整保留。

T0已實際讀回新舊各186檔、433來源、編譯與封裝輸入、原Popen回條、14個codesign原wait與stdout/stderr。新舊strict verify均原wait0；實際7項變更均在原腳本8項允許集合內，未要求每個允許項都必須改變。兩core／已簽Worker／catalog與profile逐byte不變，兩plist只變指定identifier/service、兩runtime JSON只變指定service／既有Worker SHA；舊candidate及來源凍結保持。T0回條revision-179/T0-w2-package-readback.json SHAb8c18341555a051ecf4965a318c7648789c7cf36994cf30d278d43537b5c9a06。四案run roots與prepared／run-once均不存在，無產品啟動；限定接受封裝不等於runtime、GUI或日用版可用。待原A結束本階段交付，再按同一批准續派固定prepare-entry.py，accepted-package-sha256使用以上實際package SHA。

**四案資料建立成功，原獨立讀回失敗後停止**：固定prepare-entry.py僅執行一次，原Popen5194／owner5193，10:38:55–10:38:56 UTC原wait0、stderr空。四個既定run root已建立；prepared/preparation.json為2,367 bytes，SHA159c6a5e0fc43237d66eafa0ae3dee4658d96b53f00dedd8034137bc2079c83b。原A另加的只讀checker在首案前因 `zip(plan['cases'], prep['cases'], strict=True)` 失敗；Xcode的python3實際為3.9.6，不接受此參數。原工具cc5aa5／exit1、404-byte failure SHA4dbef29aabb618740c85f9f88773f3a8a86190101bac6120bdf56801a39502de及readback-stop-receipt SHA66185f13e5a6345acc86bd0f6fa7682a75d2241f5639ec8ccbb10c478b0b8bf1保留。A沒有修checker、換解譯器、重試、重建或啟動產品，已completed／idle401。

T0的獨立只讀核對亦先遇相同TypeError（b9385a，尚未寫入）；在收到A停止訊息前，T0以明確四案長度相等檢查加普通zip補核，並將自身原錯誤一併保存，沒有重跑preparer或任何產品。此補核確認四案owner全欄位、16個不同目錄的uid/device/inode/0700、每案389與52-byte fixture、data／evidence皆空，以及新candidate186檔保持。T0回條T0-w2-data-preparation-readback.json SHA8d1d2cda2132faad79f27deea695a54255a7cf761e440cb6042df7fe2d0cfd37只支持目前檔案狀態，不能回填原A獨立讀回或把工作包宣告全通過。原runtime run-once.py第85行亦用zip(strict=True)，同一Python3.9下存在已知入口相容缺口；runner未執行，runtime與GUI仍未驗證、未獲准。

本次封裝與資料準備批准已執行並在第一個Worker非預期後停止，原件及四根保留；不自動修腳本、換解譯器或重跑。後續具體提議（尚未批准／未執行）：由原A唯讀確認本機既有Python≥3.10及絕對路徑；有相容版本才以固定解譯器對原四根作一次只讀核對，並只做固定runner的語法／zip(strict=True)語義檢查、保存新的執行環境與命令pins。原candidate、script、spec、preparation及舊FAIL全部不改，不安裝新Python、不重包／重簽、不重建資料、不啟動App／Agent／Core／Worker／reader或runtime／GUI；不存在相容版本或再出非預期即停。若需動原runner，另交具體diff，不在此提議內修改。本提議仍須明確解除本次第一非預期停止點；任何runtime執行另取適用批准。最近方向回顧17:50，下一筆仍18:50；完整目標未完成。

### revision 180：Python 相容性準備獲准（2026-10-15）

使用者於本輪直接回覆「批准上述相容性準備與唯讀核對」，對應問題call_f96e6d6b51d545a0a6a9185ab2d2e3a3，明確解除revision179的Python讀回停止點，僅限原A確認本機既有Python≥3.10、固定其絕對路徑後作一次原四根只讀核對及原runner語法／zip(strict=True)語義檢查。不得安裝、修改任何原候選／script／spec／prepared／四根資料，不重包、不重簽、不執行App／Agent／Core／Worker／reader、runtime或GUI；沒有相容版本或再出非預期即停。原資料建立成功、Worker獨立讀回FAIL與T0補核的分層狀態保留。

T0於18:47確認原A已active402，新turn01a13f2c-5c9d-74f0-a9ea-1036ec9083d5；本次send_message_to_thread明確傳Sol/max並獲工具接受，actual-serving仍UNKNOWN。新輸出限原audit/python-compat-prep-1，原A不寫README，child0、T0＋A預留2。固定input-spec SHA3f6d763bc35744b84c50ba3a807b6c69457e3bd4a455ee0ebc111af639606d5a、package SHAe785396dae01ba55a5276e5623eef22f011b6f4ec92ab58b66aa584daf44a443、preparation SHA159c6a5e0fc43237d66eafa0ae3dee4658d96b53f00dedd8034137bc2079c83b及原runner SHAa2a8fed471fa7cba596fe63973c238b457778a456522baa67537c65a22213b0a保持。不得執行原runner任一mode，因原validate-only要求未建資料；只解析／編譯字串及隔離語義檢查、不import／exec／runpy、不產生pyc。交相容環境pins、原caller wait、資料讀回及尚未執行的完整後續命令後停止。C正式整合仍有真依賴、無新獨立ready包；B STOP／GUI STOP／C HOLD保持，下一次每小時回顧18:50。

**18:50 +08 實際每小時目標回顧**：10:50:02 UTC實際時鐘已核對；主方案7.1c／7.1d與SHA b66e62d8a31ce85de3aa05e2b4c2500c53ca5e684a6bd83d9133ade4b9bc3528不變。原automation於18:48讀回ACTIVE、HOURLY與原T0 target不變，沒有重建或調整。原A仍active403、C最後turn completed／notLoaded67，沒有另一獨立ready包；T0＋A預留2、child0。

相較17:50，新增最終四案入口編譯與準備接受、一次新App／Agent ad-hoc封裝、四案資料建立；沒有新普通GUI、真CAS／ACK完整流程、異常中止／跨App或日用版通過項。新的具體缺口是執行環境Python3.9與runner的zip(strict=True)不相容；原A讀回失敗及T0只讀補核分開保存，不能以新hash或目錄存在抵充行為驗收。未增加使用者未要求功能，但授權往返與取證成本偏高；停止擴展驗證框架與額外推測性恢復分支，沿用已接受來源及舊案例，只收束已批准的單一相容環境。下一個交付為原A相容解譯器pins、一次原資料只讀讀回與原runner語法／語義證據；通過後才提出固定四案的一次背景執行，仍須適用runtime批准。B SYSTEM STOP／GUI STOP／C hold、C23前置、P6人工與P7實機限制保持。下一次回顧19:50 +08，不補記尚未發生的回顧。

**相容性準備限定接受**：原A已completed／idle409。固定既有Python3.12.14，入口 `/Users/lijt/.cache/codex-runtimes/codex-primary-runtime/dependencies/python/bin/python3` 指向同目錄python3.12，實檔18,058,560 bytes、SHA7a314947596fc484d4ec36ffc28e843b78d6d749c68736f8b5c24e7333f418eb。版本探測原Popen6881／owner6876 wait0；一次只讀checker原Popen7337／owner7336於10:54:41 UTC wait0，stderr空。新checker15,035 bytes／SHAe9e064ebdcee1378716e49ea1e0f55973f8b05a5d0239a2b6f81d32af09f5903，只解析及compile原runner字串，未執行其mode；strict zip兩正兩負均符合預期，無被攔截的寫入、子程序或網路呼叫。四案owner、16個不同uid/dev/inode/0700目錄、8份fixture及8個空data/evidence均符合；候選186檔、433來源、488 staging輸入及W1保護pins保持。原3.9 FAIL與停止回條不回填。

T0已完整審查新checker、原輸出／wait與未執行argv，針對性讀回37個引用檔、解譯器實檔與入口關係、四案目錄及固定pins；沒有重跑checker或產品。新completion SHAa3dd3a646d6d526c470b6acae1277d5606e66a5a64990aa1d187dd534c9c7076、checker結果SHAee64a10e1292b8b1f5f3f16817ea790a507745cc29a0545f1060cf42ee71bb30；T0回條revision-180/T0-python-compat-prep-readback.json SHAdf6c85cac87c54fa88de738c4881c72f9f3c638855c959a24f1ec220a113c848。此接受僅為相容與資料準備，不提升為runtime或GUI通過。

下一個具體提議為 `python-compat-prep-1/future-run-once-command.json`（3,572 bytes，SHA78eba178223d14261c0c0d45509dce24582859cd2b8eff52c0a1d1fcb01959d4）所保存的固定單次背景命令：上述相容Python加-I/-B，執行原run-once.py一次，三項accepted SHA分別為spec3f6d763b…9606d5a／packagee785396d…af44a443／preparation159c6a5e…079c83b；啟動前重新核對解譯器實檔、symlink關係、候選及四根pins。依序idle-success、running-success、running-lost-ack、running-later-pref，同時最多一App，僅隔離資料及必要原生Agent／官方核心／catalog reader；不顯示視窗、不helper／TUN／系統代理DNS路由。每案240秒是觀察窗，逾時停止後案且保留同一原Popen wait，不代表程序已退出；首個非預期停，不kill、不重試、不改來源／候選／fixture。本次封裝、資料及相容性準備批准均不包含此產品執行；依主方案7.1d須新的適用runtime批准，未取得前不執行。四案即使通過也不替代原Agent消失producer、not-admitted、真正crash／跨App／二次中斷及完整恢復缺口。下一次方向回顧19:50，完整目標持續未完成。

### revision 181：W2 一次四案背景驗證獲准（2026-10-15）

使用者直接回覆本輪問題call_ed5621735a4b4fda8f26fc244f123615：「批准這一次四案背景驗證」。批准對象為固定candidate-A-w2-followup-runtime-1、Python3.12.14、原run-once.py、原四個隔離資料根及命令SHA78eba178223d14261c0c0d45509dce24582859cd2b8eff52c0a1d1fcb01959d4。依序四案、同時最多一App，允許必要原生Agent／官方核心／catalog reader；不顯示視窗、不helper、系統代理／DNS／路由或TUN。每案觀察240秒，首個非預期或逾時停止後案並保留同一原Popen wait，不強殺、不重試；不將逾時當退出。本批准只使用一次，未解除GUI STOP、B SYSTEM STOP、C HOLD或授權修改來源／候選／固定腳本／fixture。

原A目前已完成相容準備／idle409，預留T0＋A兩席、child0，續用原獨立A為唯一runner及隔離資料writer；T0只管控與針對性核對。啟動前必須再核對固定interpreter／spec／package／preparation與四根pins，使用已接受的專用背景入口及完整argv，不使用普通open／GUI探測或切換前景。產品完整退出、真CAS／ACK與保存資料依原四案斷言判定；四案之外的W2異常中止／跨App等缺口仍未完成，無新獨立C包可並行。最近方向回顧18:50，下一筆19:50。

### revision 182：W2 單次背景驗證首案失敗並保留原 wait（2026-10-15）

原A依revision181直接批准，於11:06:09.728962 UTC啟動唯一原runner8971（owner8970），首案App8975於11:06:10.421884 UTC啟動，原tool session67002。固定Python3.12.14、候選、spec、preparation及runner均沿用；沒有第二次啟動或後案。首個原失敗為 `outcomeUnknown: 連線已失效；不得盲目重送套用`，first-unexpected-failure SHA26f706b75ad818a2b5e43aef73d3cbb3651742a7f5a7b1dd5569ac19db513c32；原case-report SHAd6a04bc3aa9ac04499b725d091c9c892425a637fb357947d3e5e18980085d1ac，passed=false、allJoinsConfirmed=false、cleanupMode=no-authenticated-owner、shutdown/toolsClose=null。尚無authenticated owner回條、CAS、request/reply、selection狀態；不能判定為後續apply產品缺陷，也不能推定Agent未啟動或已退出，根因UNKNOWN。

240秒觀察到期，原runner寫出observation-timeout與runner-stop-first-unexpected，兩者SHA c5a737f1f896e6f926d18cc8ce6b92c3a2f4024eb72e934bc4429f2ccee7ceed，processExit=UNKNOWN／originalHandleRetained=true。App stderr保留67-byte HOLD診斷；App與runner原wait回條及批次summary尚不存在，不能由逾時／聊天狀態推定退出。原App、runner、owner、stream及wait仍由原caller保留，不signal、不重連、不新client、不PID探測補證、不修source/script或重試。三個後案data/evidence仍空，均未執行／未驗證；本次single-use grant已消耗。

原catalog reader8980的同owner原wait已返回，terminationReason=uncaughtSignal、terminationStatus=15，三個request均返回、四個FD closeReturned=true、ownerSetStable與joined=true；這只證明該reader既定收尾，不能提升App／runner／Agent的OS退出或完整owner join。versions/modules/subscriptions/logbook原close caller與Panel close返回有保存，但整體allJoinsConfirmed仍false。背景旗標由原報告記錄NSApplicationCreated/windowCreated/activateCalledByEntry均false；普通GUI仍未驗證。

T0針對性讀回24個capture引用、原始FAIL／report／timeout／caller，以及固定候選App及spec／preparation／runner／命令共6個pins，未重跑產品。核對回條為 `.backups/full-function-replan-20261009T011018Z/revision-182/T0-w2-runtime-failure-readback.json`，SHA6cd41a865d122e08c21a8b5aa45ac15bc1549ceb66d3faabbb2174292584bc2f；保存前README及本次差異於同目錄，非Git未初始化。T0首次文件命令因stdin編碼SyntaxError在執行前失敗，後續確認README hash不變且revision182目錄不存在，原錯誤另存；此為文件工具錯誤，不是產品驗證。此次未新增任何W2功能通過項，原封裝／資料／相容準備的限定接受保持，舊FAIL不回填。

T0追加原A「僅保存本次停止證據並交接」的send_message_to_thread遭automatic approval review拒絕：審查器未認可現有可信證據包含這次跨對話傳訊授權。訊息未送出，未重試或改工具繞過；原拒絕保存於T0-stop-handoff-review-rejection.json。原A既有執行批准及其已產生回條仍可唯讀核對；本紀錄不授權新增診斷、修復、清理或重試。原B SYSTEM STOP／GUI STOP／C HOLD／C23前置及P6人工/P7實機未完成保持。最近實際每小時方向回顧18:50，下一筆19:50，未補記尚未發生的回顧。

**原A停止交付已核對（19:14:49 +08 completed／idle415）**：原A已依既有批准自行保存runtime-stop-handoff.json（6,760 bytes，SHA11270cc34a10e6b5c428692c94dc14fa3b256d68e802fb0c1c7ee99013ed6408）、original-wait-retention-at-stop.json（831 bytes，SHA8d4c4822d5b7b2a74c289c219456989c17d405c024d4c7fa0960d727ff9e03c8）與frozen-pins-after-first-failure.json（641 bytes，SHA0dc05da77df8448f4875ea9f03c3d922751cdd508c24e97fb4d64399f9559600）。原session67002的5秒poll仍返回相同session、無exit_code，兩層原wait尚未返回；完成聊天turn不代表程序退出。Worker回條記載719個保護引用、433來源／488 staging輸入、W1及候選186檔相符。T0已核對三份新回條及7個引用實檔，沒有再重hash整個邊界；限定讀回存T0-worker-stop-handoff-readback.json，SHAfe7aa4fbb206be2a5a4cc01a85369e29cc6dd6b74c4d595e92aef7f37e0b37cd。原待結wait保持，不再次傳送已完成的停止交接指令。

下一個具體提議（未批准／未執行）：只向原「開發-汐流替代 T1-A 模組與腳本整合」傳送一次唯讀診斷包，對照既有失敗回條、原啟動工具／權限metadata、固定候選XPC service與身分驗證來源，並唯讀核對原8970／8971／8975身分及其關聯程序；保留原session/FD/wait，不以程序消失補退出證據。交出證據支持的根因或UNKNOWN、必要最小修復diff建議與逐項收尾方案；不修改來源／候選／腳本，不另連XPC，不啟動產品或補跑後案，不送signal、不清理、不重包／簽署、不GUI／helper／系統網路。原停止派工遭審查拒絕後，新的跨對話診斷訊息須取得可信直接批准再送，不能以本提議或舊runtime批准推導傳訊權。完整目標保持未完成。

### revision 183：W2 唯讀診斷傳訊直接獲准並續派（2026-10-15）

使用者直接回答question call_53e7ada718a44ba884fa875414922565：「批准傳訊與上述唯讀診斷」，明確授權向原「開發-汐流替代 T1-A 模組與腳本整合」發送一次本次唯讀診斷。此前追加停止訊息的automatic review拒絕保持原樣；新批准後的診斷send_message_to_thread成功送達，19:19讀回原A active416／turn01a13f49-64c1-7c80-af93-a48bae67f79a。工具參數明確Sol/max，actual-serving仍UNKNOWN。T0＋A預留2、child0，不建立替代Worker、不喚醒B或轉派受阻工作。

本包 FULL-V3-W2-RUNTIME-READONLY-DIAGNOSIS-1 僅核對既有FAIL／原啟動及權限metadata、固定候選service/plist/runtime JSON/公開身分與最短XPC/peer驗證來源；唯讀核對原8970／8971／8975與有精確證據連結的關聯程序，缺證據保留UNKNOWN，不掃機密env或私鑰。最多一次同原session67002無輸入讀回；仍pending便記錄，不短輪詢、不另建wait。必要系統記錄限本次時間窗與精確PID/service。交根因／反證／UNKNOWN、最小建議diff及逐程序收尾方案，不實作、不啟動新client／產品、不signal、清理、重試、重包或簽署，不GUI／helper／系統網路。

新增診斷回條只存原audit/runtime-readonly-diagnosis-1；遇既存目錄、權限拒絕或非預期即保存停止，不改工具或Worker繞過。既有source、候選、script、fixture、prepared、四根資料及舊FAIL維持凍結；不無變更重hash整個邊界。T0管理與針對性核對、README唯一writer。本次只解除上述唯讀診斷／傳訊限制，原四案runtime批准已消耗、後三案未驗證；完整W2/v3、B SYSTEM STOP／GUI STOP／C HOLD／C23與P6/P7保持。最近每小時回顧18:50、下一筆19:50；原排程沿用，不提前回填。

### revision 184：中斷後恢復原唯讀診斷與08:07方向回顧（2026-10-16）

T0於08:05重新核對原A：turn01a13f49-64c1-7c80-af93-a48bae67f79a為interrupted，completedAt1792063666，notLoaded；診斷尚無最終交付。原八檔保持，authorization／original-session-once／launch metadata／精確ps命令與原wait/stdout/stderr均存在；README SHA1530a5c3572644fa53faf3764be6dedb30ba0b0dcbcc66ef4a1741555cf4be18未變。App8975／runner8971原wait回條及batchsummary仍不存在；未查今日程序前，不把昨日PID快照或聊天狀態當成現存／退出證據。

使用者要求繼續原目標，T0按既有直接批准恢復同一診斷未完成部分，沒有新runtime、清理、signal或第二次原session讀回授權。續派同原A成功，new turn01a14208-1d22-70b3-8834-6ffd08ce17a9 active；保留原child0／T0+A預留2、Sol/max參數，actual-serving UNKNOWN。既有診斷目錄沿用、不套用初次「新目錄須不存在」前置，不覆寫八檔；原session讀回額度已使用，不再poll。因中斷隔夜，原批准內尚未完成的精確程序身分需核對目前狀態，必要OS唯讀動作走正式審查；拒絕／非預期仍停。只續查XPC失效的直接證據，交根因／反證或UNKNOWN、最小建議diff及逐程序收尾方案，不apply、不啟產品。

08:07實際方向回顧：主方案SHA b66e62d8a31ce85de3aa05e2b4c2500c53ca5e684a6bd83d9133ade4b9bc3528保持；完整普通GUI可配置的本機sing-box App、P1–P5隔離驗證→P6人工免費簽署→P7另授實機及R01–R13仍為必要終點。自18:50新增相容準備限定接受、一次W2首案FAIL及程序身分部分證據；無新普通GUI／完整恢復／跨App／日用成果。原A恢復active；原C最後turn已completed／notLoaded，無新獨立ready包；B SYSTEM STOP、GUI STOP、C HOLD及C23前置保持，不轉派受阻來源。上輪目標turn分類為有進展（新的失敗與診斷證據改變下一步），不是僅重述狀態。

本輪主要偏離風險仍是取證、重複文件及授權成本擠壓產品進度；不增加框架或推測分支、不重播未改來源的既有測例。下一個可觀察交付為原A同一診斷包的有限根因及可審查收尾／修復建議；在取得證據前不宣告sandbox為根因，也不先修產品。原「汐流每小時開發目標回顧」已用automation_update view及原TOML讀回ACTIVE／原T0／HOURLY，未重建或調整；10-15 19:50至10-16 07:50各時段缺按時回顧證據，本筆不回填為準時。下一筆按原節奏預定08:50 +08。非Git保存原README與差異，T0回條revision-184/T0-resume-and-direction-review.json SHA15bb3c6b0e199c473cfe1e872a805f66391d5d70f43378ad24e8587d61c3a361，完整目標未完成。

**唯讀診斷限定接受**：原A已completed／idle15。最終completion SHA7e8530ffc5e8c2b0ead9bf75160a08f8b98d992a4ea085cb6f366c6e913c9c7f、[最終報告](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-RUNTIME-PREP-1/runtime-readonly-diagnosis-1/DIAGNOSIS-FINAL-20261016.md) SHAd2735c1dadb079b33ce2a147a87ae6ed0e0a24c2fa79626ae0584ee92e124f46、manifest SHA35d51c82dcca61d5704c3da6795ccbdee78198e49168da4d58f3dab618de06ed。T0核對49個實檔引用、6個來源的8段逐字摘錄、三份plist/runtime metadata與14個報告連結；本次T0讀回SHAe16ae1a11d005069af67c6ed1278f3bf97f18ace9167c9fb5ec96bf4857b46b0，位於revision-184/T0-readonly-diagnosis-acceptance.json。沒有重跑程序或診斷命令。

08:08精確ps原wait1、stdout/stderr空，8970／8971／8975未列出；不對缺席PID查子程序，不把缺席當原exit。一次log show嚴格限10-15 11:06–11:10 UTC及原三PID／精確service／App PID標記，原Popen3770／owner3769 wait0，stderr空、兩byte stdout為[]（SHA4f53cda18c2baa0c0354bb5f9a3ecbe5ed12ab4d8e11ba873c2f11161202b945）；原wait SHA383f01adfdf840afb682df1bc7daf789ea2ae8471f7c7e83133ede02a2c508a5。無匹配事件不能排除原sandbox、launch或peer拒絕，未擴查。原log help exit64／wrapper exit1及usage保留；T0只解除自身加入的help前置守門，原人類唯讀批准已涵蓋尚未執行的精確查詢，未重跑help、未繞過權限拒絕或runtime停止點。

原字串定位於Client.call的invalidated admission守門；本次缺乏初始invalidation／interruption／NSError事件，因既有diagnostic只對另一個六參數hello-headless入口開啟。服務名稱三處一致、公開簽署來源保持，仍不能證明原Agent啟動或peer接受。connection()在hello及必要選用後才返回client；W2未取得client後的HOLD是後續收尾守門，不是已確診根因，不能改為強退計通過。目前沒有合格現存原程序或精確Agent／Core PID可清理；原wait缺口及UNKNOWN保留，來源／候選／四根原資料均未改。

**下一個具體準備提議（尚未批准、未實作）**：採用已審查的[一檔私有診斷guard示意diff](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-RUNTIME-PREP-1/runtime-readonly-diagnosis-1/proposed-client-diagnostic-guard.diff)，872 bytes、SHAc01540376eb88c9fbef234fe868fa5acf1b2c1956580244c1f4931c961c0f7aa。只改staging/Sources/XiliuNativeTransport/Client.swift內diagnostic啟用條件，保留原六參數入口，納入四個精確八參數W2案例；同一既有event／error輸出不改control、completion、連線、重連、UID／cdhash／peer requirement或收尾。T0只在記憶中比對差異，原Client SHA3e0df7879fc5564387683ba1c7df95141dba25c6897a4ec5d5d937fcbc75b89c；按示意diff套用後預期SHA0985629d80a95231e2ba7c9210aff46b0274c35ca295f7e19e4e5c9c5939d467。這是取證能力改善，不能宣稱XPC修復或保證取得OS根因。

提議由原A作一次準備：必要XiliuApp與NativeRuntimeAgent編譯（共同依賴Transport；ScriptWorker不依賴此target，不重建未變Worker），T0核對實際來源／raw binary後，沿用原封裝recipe準備全新candidate-A-w2-followup-diagnostics-1，僅新App與Agent各一次ad-hoc簽署；原兩核心、已簽Worker、catalog/profile及舊候選／FAIL保留。新audit為FULL-V3-W2-FOLLOWUP-DIAGNOSTIC-PREP-1，四個新root為runs/w2-followup-{idle-success,running-success,running-lost-ack,running-later-pref}-diagnostics-1，查核目前均不存在。只建立固定package/spec／preparer／run-once及四案隔離資料；沿既有Python3.12.14、原fixture與案例斷言，不新增框架或放寬門檻。任何source超出一檔guard、既存目標、pin差異或工具拒絕均保存停交，不覆寫舊成果。此提議不啟App／Agent／Core／reader／四案runner，不GUI／helper／系統網路、不碰私鑰；之後真正執行須待新成品固定及另一個明確runtime批准。本輪既有批准限定唯讀，因此取得上述新準備批准前不套diff、不compile／封裝或建立新資料。

### revision 185：一次診斷準備直接獲准（2026-10-16）

使用者08:28直接回覆question call_667fa3efe19d4f1fbfe0b90e1ae8943c：「批准上述一次診斷準備」。原A續派成功，08:29讀回turn01a1421b-f2e3-71e0-a71b-4620547895d9為inProgress／active16；T0+A預留2、child0，工具明確Sol/max，actual-serving UNKNOWN。本次沿用revision184已審查diff及新目標：只修改Client.swift私有診斷guard、編譯受影響XiliuApp／NativeRuntimeAgent，再建立candidate-A-w2-followup-diagnostics-1與四個*-diagnostics-1隔離資料根；僅新App／Agent各一次ad-hoc簽署，不操作私鑰。

第一階段先交一檔實際diff、原編譯wait／完整輸出、raw App／Agent pins與固定封裝／資料／runner recipe；T0針對性核對後，同一已批准範圍依序完成封裝及資料準備，不重問使用者。ScriptWorker及兩官方core沿用已接受成品；其他來源、原helper、舊候選、W1、W2原四根與原FAIL均保留。不啟任何產品、reader或測試、不執行run-once任何mode，不GUI／helper／系統網路。來源超界、目標既存、保護pin不符或工具拒絕即保存停止。此準備不構成XPC修復或runtime通過；實際一次背景診斷須待新成品固定後另取明確批准。最近方向回顧08:07、下一筆08:50；完整目標保持未完成。

**第一階段限定接受並續派封裝**：Client.swift實際SHA0985629d80a95231e2ba7c9210aff46b0274c35ca295f7e19e4e5c9c5939d467與批准diff一致，只有私有診斷guard改動。XiliuApp原Popen4877及NativeRuntimeAgent原Popen5206、owner4876，各原wait0；raw App114,561,424 bytes／SHA0aa85d22ec3b55902b2d680a025393e61368466e773386b29257c266d2285b9d，raw Agent29,007,488 bytes／SHAc6d848a5b7988eccde56c8c2707bf15591421f690422606062ac0d40f00ce226。433來源與489編譯輸入前後穩定；T0核對raw回條／輸出、來源與418保護引用，回條T0-diagnostic-source-compile-readback.json SHAa048e2d89bb301a8a6acf6ef265dc2a31fd6b11dc9d17ab519bc61a3fa0a682e。原編譯警告及DVTFilePathFSEvents訊息保留，不稱零警告。

T0已核對新腳本實際差異、514引用、Worker69項完整相依閉包與固定Python：spec SHA f3f3b3075d53de8d2dc875f3db5f0d64d4751f15907ac85b2054ee6f2efd8a63；packageScript SHA b63482fb06753ede7b54109ababfcc420dd328cf9d2226fa646479e59bc47f26。prepare-entry／run-once只改新audit與candidate路徑，案例、觀察期限、首錯停及原wait規則保持；packager另改App／Agent識別字及使用本次新Agent編譯。T0-static-review-checker-first-error.json保留T0只讀核對誤把Tests輸入索引sourceSnapshot的KeyError；改按原inputPinsBefore及實檔核對後通過，無產品或recipe執行，非產品失敗。最終T0-diagnostic-static-recipe-readback.json SHAa93b97df0c9b11619d2f9ade3171572dace91a822dbc8527af675c8b1dd5b9df，以上回條均在revision-185。

08:42已向原A續派同一已批准的新候選封裝，保留尚在完成的stage1靜態回條後，按固定next-package-command.json執行一次；不新增userapproval、不重編譯、不改固定腳本，不啟產品。只簽新App／Agent，保留原Worker／兩core／catalog／profile／舊候選與FAIL；交實際package及完整原caller回條後停在T0 package review點，再續同已批准資料準備。封裝／四根尚未由T0接受，不將本次編譯／靜態接受提升為XPC或runtime通過。

### revision 186：診斷候選封裝接受及08:50方向回顧（2026-10-16）

新candidate-A-w2-followup-diagnostics-1已限定接受：原封裝Popen5868／owner5866 wait0，原stderr空；14次codesign原wait均0，僅Agent5875／App5876兩次ad-hoc簽署。package94,743 bytes／SHAc3a5ac667e27d4a4cf3dc3cb30e1db1c495ee0224a18d7ae6929e481502ff037；signed App SHA806e49f6ce39b8da9c2b250b4f9d24f2b88dbffaabc9f72176ab4a8123fae6ed／cdhash72f7e54398d874e2e22d6d33891fb2e08ecfa68f，Agent SHAe55d07d5221bb3f45fce88975e7445ee45939c5528fe8b7a9c4617f587ac26e0／cdhashd6e4b455e42232f05f065ba88b340594339e493f。T0核對完整186檔、7項允許差異、14原操作與33個輸出／binary引用，App／Agent／runtime service一致，兩core／Worker／catalog／profile保持。T0未重跑codesign或產品，回條revision-185/T0-diagnostic-package-readback.json SHAcd9ce0ce4fb9d524edc65d7bbf63e438bfedef2206a032797e772fdeaad6d2ae。

已續派原A同一批准內的最後資料階段：固定Python3.12.14 -I/-B、prepare-entry.py SHA fad19d32d9318e68ea484fb8e6c8953e859c72ec291666b9bdd87ae3828efb4f、spec SHA f3f3b3075d53de8d2dc875f3db5f0d64d4751f15907ac85b2054ee6f2efd8a63及上述package，一次建立四個*-diagnostics-1新隔離根，保留原caller／wait後只做資料讀回；不執行run-once任何mode或任何產品。08:50 preparation.json已產生（SHA2bff9053a35757bcaf163a4e23566cb3c33dacac150b4574167a7c8fb30667c9），尚不能由檔案存在認定資料準備通過，待原A收束及T0核對。

08:50實際每小時目標回顧：主方案7.1c／7.1d SHA b66e62d8a31ce85de3aa05e2b4c2500c53ca5e684a6bd83d9133ade4b9bc3528不變，完整GUI可配置本機sing-box、完整P1–P5隔離驗證→P6人工免費簽署→P7另授實機及R01–R13仍為必要終點。相較08:07，唯讀診斷完成但根因UNKNOWN，新增精確私有診斷guard及App／Agent編譯、新候選封裝限定接受；沒有新增普通GUI、完整wasRunning恢復／異常中止／跨App／日用版通過。原A active29／inProgress，原C最後turn completed／notLoaded，無獨立ready包；T0+A預留2、child0，B SYSTEM STOP／GUI STOP／C HOLD／C23與P6/P7界線保持。

未增加額外使用者功能；診斷改動直接對應原失效事件缺證據，尚未證明修復XPC。主要偏離風險仍是取證、文件及交接擠壓產品進展；本輪T0檢查器錯誤已保存且只修只讀索引，不重編譯／重測產品。停止擴充框架、額外推測恢復支線及未變來源重播，只完成四根原資料讀回與固定未執行runtime命令，再提出具體一次背景診斷供新的runtime批准。原「汐流每小時開發目標回顧」已view及原TOML讀回ACTIVE／HOURLY／原T0，不重建；既有19:50–07:50缺按時證據仍保留，不補記。下一筆09:50 +08，整體目標未完成。

**一次診斷準備完成並限定接受**：原prepare-entry Popen6323／owner6322 wait0、stderr空，原A一次資料讀回通過；T0另直接核對20個實檔引用、16個不同dev/inode且uid501／0700的目錄、8個空data/evidence、8份fixture逐byte與四份owner綁定，16份準備檔均0600。preparation SHA2bff9053a35757bcaf163a4e23566cb3c33dacac150b4574167a7c8fb30667c9；T0-diagnostic-data-preparation-readback.json SHA1df274fde8bdd843422c8dc4f935e9354c182b5b5995b18a659a9bcaea9f82be。資料讀回不啟產品，也未操作原session／PID；原四案資料與各舊FAIL保持。

原A[最終準備交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-DIAGNOSTIC-PREP-1/HANDOFF.md) 8,607 bytes／SHAa01a257aedbe67c116784f57a37625b11ae8ed743afd08b6baff3c6f976abbc8；completion.json 11,009 bytes／SHA58d2f902759f28dea8dc0db6664c666a607e2235748881804c4963923d6bc52b。T0核對最終29個引用與13個文件連結，結果保存在本revision的T0-diagnostic-final-delivery-acceptance.json（SHAc89f87a744e32ee1f326a3659ca041f8989622ead71b875b3b34eb5884ae0e1e）。這只完成本次批准的準備，不代表XPC根因已修復、W2／普通GUI或完整v3通過；未做產品／reader／測試／GUI／helper／系統網路操作，私鑰與原件保持。

**下一個具體runtime提議（未批准、未執行）**：沿[固定完整命令](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-DIAGNOSTIC-PREP-1/future-run-once-command.json)，2,293 bytes／SHA4c611729fa784d073acd2d9d89bb0bb5b63f1de2f409b1b0eecdddf66a094fc6，以同一已核對Python3.12.14 -I/-B執行新run-once.py一次，固定spec f3f3b307…efd8a63／package c3a5ac66…02ff037／preparation 2bff9053…0667c9。依序idle-success、running-success、running-lost-ack、running-later-pref，同時最多一App，只用上述新候選與四新隔離根，允許必要原生Agent／官方core／catalog reader。每案240秒是觀察窗；首個非預期或逾時停止後案，保存同一原Popen／wait與診斷，不重試、不強殺、不清理、不改來源／候選／腳本／fixture。全程無視窗、不activate、不操作GUI／helper／TUN／系統代理DNS路由或私鑰。新增guard可補連線事件與NSError，不保證取得根因，也不把原UNKNOWN改成成功。

T0已核對上述未執行argv及22個引用，T0-diagnostic-final-inputs-readback.json SHA8e183b0befaf65189e977d0617b6dd45061e063e25f450164efd7863c7d9ddd2。08:28人類批准明確限定準備，且原四案runtime single-use已消耗；因此真正背景執行須新的直接批准，未取得前保持runtime NOT_GRANTED。每小時回顧已於08:50完成，下一筆09:50，原排程保持。

### revision 187：新診斷候選一次四案背景執行直接獲准（2026-10-16）

使用者08:59直接回答question call_feeb205d8a3942fb962c4ebe9a02b3a0：「批准這一次四案背景診斷」。批准對象為原T1-A、candidate-A-w2-followup-diagnostics-1、四個*-diagnostics-1新隔離根及已固定future-run-once-command.json（SHA4c611729fa784d073acd2d9d89bb0bb5b63f1de2f409b1b0eecdddf66a094fc6）。T0已成功續派原A；這是新的單次runtime批准，原準備回條保持其建立時的NOT_GRANTED，不覆寫舊證據。T0+A預留2、child0，明確Sol/max參數、actual-serving UNKNOWN。

僅按固定Python3.12.14 -I/-B與新run-once.py執行一次，spec／package／preparation三項accepted SHA仍為f3f3b307…efd8a63／c3a5ac66…02ff037／2bff9053…0667c9。先核對實體interpreter／入口symlink、候選186檔、四根owner／inode／0700／fixture與空data/evidence。四案依序、同時最多一App，允許必要原生Agent／官方core／catalog reader；專用無視窗入口，不activate，不GUI／helper／TUN／系統代理DNS路由或私鑰。完整原始工具啟動及權限metadata、original Popen／FD／wait、產品report與新診斷輸出需保留。

每案240秒為觀察窗，首個非預期或逾時停止後案並保留同一原wait，不強殺、不重試、不清理、不改source／script／spec／候選／fixture。失敗後只讀本次已有回條與診斷，交根因或UNKNOWN；不擴查系統log／舊PID或session，不啟替代診斷產品。新guard只補取證，不保證修復XPC；四案即使通過也不抵真crash／跨App／原Agent消失producer／not-admitted／完整恢復或普通GUI。B／GUI STOP、C HOLD／C23及P6/P7保持。最近實際hourly08:50，下一筆09:50，整體目標未完成。

### revision 188：一次背景診斷結束，第二案首錯停止（2026-10-16）

已批准的固定命令只執行一次。正式工具session90343、原caller7324／runner7325；runner原Popen.wait與同一工具session均已返回1。兩案順序啟動，同時最多一App，未逾時。原A最後turn01a1421b-f2e3-71e0-a71b-4620547895d9已completed／idle46；T0+A無新產品執行，child0。工具參數Sol/max，actual-serving UNKNOWN。

| 案例 | 結果 | 原App／wait | 直接證據與界線 |
|---|---|---|---|
| idle-success | 限定通過 | 7326／0 | 精確authenticated Agent7354；selection完成後新建不同checkpoint，首筆含真apply CAS，同一operation到followup-completed；目標核心有kernelObservedCurrent。readiness仍false／runningReadinessUnknown。 |
| running-success | 未通過 | 7441／1 | authenticated Agent7462；selection完成且目標check已回覆，只有selectComposition CAS，沒有新的followup apply CAS。原錯誤：W2FollowupCheck: new real followup CAS not observed。 |
| running-lost-ack | 未執行／未驗證 | 無 | 首錯後停止，data/evidence仍空。 |
| running-later-pref | 未執行／未驗證 | 無 | 首錯後停止，data/evidence仍空。 |

第二案的具體根因UNKNOWN，尚不能從同時存在的runningReadinessUnknown、worker.ready=false或listenerCount0推定因果。兩案Client記錄都有正常call reply；尾端connection.failed是明確disconnect字串，不是本次啟動拒絕。這批新證據不說明舊XPC失敗根因，不能宣稱診斷guard修復XPC或舊sandbox是根因。

兩案八個close caller均有原Task.value返回，shutdown.childrenJoined=true，catalog owner穩定且原wait／FD close完整。四個reader原terminationReason=uncaughtSignal／terminationStatus15，不能稱自然exit0。runtime core7437／7469收尾回覆alive=false、reaped=true、exitStatus0；shutdown executionBinding.state=unknown原字串保留。Agent自身OS exit無原wait，仍UNKNOWN。本次無待結的App／runner原wait；這不回填上次缺失的原wait。全程未開NSApplication／視窗或activate；首錯後未重試、修碼、額外signal或清理，未操作GUI／helper／TUN／系統代理DNS路由或私鑰。

T0核對45項既有runtime回條條件與32個檔案pin，包括六筆journal payload及snapshot對應、不同selection/followup checkpoint、同一真apply、目標core與原始389/52-byte資產及preference保留；回條[readback](../../.backups/full-function-replan-20261009T011018Z/revision-188/T0-diagnostic-runtime-readback.json)，SHA ba1cb556f8ae248b52815df9e4e27664655a7a015efeb9e208e69498061d829b。T0暫時顯示程式誤把states.targetReadiness布林當字典的AttributeError已保存；只修唯讀顯示，不改產品或失敗結果。

原A[執行交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-DIAGNOSTIC-PREP-1/runtime-original-caller/HANDOFF.md) 8,225 bytes／SHA0e415f59fb104a0fde0c908fa81020fad8f2b97f4b00eb4ce972cd09a1c109a1；completion10,303 bytes／SHAaee9387989f09e5b7645c82bd52ce3a00039180b586fdfbc5b7c7ea99d641273；diagnostic-readback47,619 bytes／SHA5e8f73b3c2668a12592d2003abe40b69ccd0bbc4a6533ee56b5172b41df40034。T0另核對114個新證據引用與12個交接連結，無不符；[最終交付核對](../../.backups/full-function-replan-20261009T011018Z/revision-188/T0-diagnostic-runtime-final-delivery.json) SHA8553c00c3abc5f6840195c17bc75155e8dc86d97844add368a9bb0c18142f482。單次執行任務已收束，但四案整包仍FAIL，完整W2／普通GUI／真crash／跨App／原Agent消失producer／not-admitted／完整恢復與v3未完成。

**後續傳訊被拒，未開始**：T0嘗試向原A派出僅對照既有第二案證據與NativeVersionFollowupChecks／NativeAppRuntime.apply／versions followup路徑的源碼唯讀診斷，產物只擬放新runtime-original-caller/source-diagnosis-1，不套diff、不編譯／封裝／簽署或啟動產品、不查OS log/env/PID/session、不signal／清理。automatic review拒絕，原因為既有可信使用者證據只批准先前一次背景診斷，未明確涵蓋本次新的跨對話訊息與診斷產物寫入。該訊息未送達，沒有重送、換人或T0接管繞過；原拒絕保存於本revision的T0-followup-diagnosis-dispatch-rejected.json。需新的直接批准才可派此已限定步驟。

具體下一步是讓原A只讀既有回條及最短相關源碼，交可證明的失敗守門與反證；若r.failure等狀態未保存而無法確診，維持UNKNOWN，交最小觀察diff提案。若靜態證明根因則交最小修正diff提案，不實作、不降低UID/cdhash/epoch/kernel witness、CAS或original/target角色與原斷言。新runtime授權仍須另行取得。最近實際每小時回顧08:50，下一筆09:50 +08，原排程保持；本次不是提前補記hourly，整體目標保持未完成。

### revision 189：第二案源碼唯讀診斷取得直接批准並派出（2026-10-16）

使用者對question call_e23b965baf8546c08add6dc6612817ca直接回答「批准傳訊與上述唯讀診斷」，明確涵蓋向原「開發-汐流替代 T1-A 模組與腳本整合」發送一次訊息與新增source-diagnosis-1產物。此前automatic review拒絕保留；取得新批准後send_message_to_thread成功，09:15讀回原A turn01a14246-d97f-7fc2-ac80-665e92ee322e inProgress／active47。T0+A預留2、child0；工具參數Sol/max、actual-serving UNKNOWN。

本包FULL-V3-W2-RUNNING-FOLLOWUP-SOURCE-DIAGNOSIS-1只讀既有第二案evidence與NativeVersionFollowupChecks.swift、NativeAppRuntime.apply、versions的begin/prepare followup與最短原owner角色路徑。釐清新target check後為何未有apply CAS，將已證明的守門、反證及UNKNOWN分開；若r.failure等未保存而不能確診，交最小觀察diff提案。只能把新產物寫在原runtime-original-caller/source-diagnosis-1，不套用建議、不改任何產品/測試/helper來源或原recipe/spec/candidate/fixture/資料；不編譯、封裝、簽署、啟產品或reader，不查OS log/env/PID/session、不連XPC、不signal/清理/重試，不GUI/helper/系統網路/私鑰。完成即交回T0針對性核對。

這次批准只解除上述傳訊與唯讀診斷產物寫入限制；一次runtime已消耗，後兩案不補跑，最小diff不是實作批准。新舊FAIL、原wait缺口與所有完整驗收缺項保持。最近實際每小時回顧08:50、下一筆09:50 +08，原排程保持，整體目標未完成。

**源碼唯讀診斷完成並限定接受**：原A turn01a14246-d97f-7fc2-ac80-665e92ee322e已completed／idle67。[完整診斷](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-DIAGNOSTIC-PREP-1/runtime-original-caller/source-diagnosis-1/DIAGNOSIS.md)13,831 bytes／SHA735d11f3dc07cef06a4b8dc74d57153e5924fb71e7b886b838f6d603b35aa1ae；completion5,980 bytes／SHA2be3d49821a320741f5fc6b3a0acad899f317cd32a7447285015601b5d93578e。T0核對64個引用、18段精確源碼摘錄、27個文件連結及原回條解碼，均相符；回條T0-running-source-diagnosis-acceptance.json 3,507 bytes／SHA1d120867793013493abe15430e0bf1ca586f5a63f5f14c6041153f223142ef45，存於本revision。

原第二案target check後的7119AF9A query對應prepareSwitch；後面C92F730C query已是首錯後cleanup。中間沒有新的scripts control，因此按已核對串行來源，尚未走到後段prepareFollowupApply source-role／新CAS／target apply。原第一次apply的nested script真回條為lifecycleCoreUnknown、complete=false、joined=false，解碼count0／state outcomeUnknownNoReplay／preparation16584E25-7E62-48C0-A942-826E9E67F3B8。普通lifecycleReadback不會清除此準備，後續prepareLifecycle若走到入口會拒絕；但prepareSwitch的basis／檔案核對可能先失敗，缺r.failure與當時pending reference，故當次第一個拒絕仍UNKNOWN。ready=false也不代表kernel guard失敗：原currentExecutionBinding仍kernelObservedCurrent，target check及後query的原core證據相符。

已確認的取證缺口是Runtime.apply將拒絕原因寫入r.failure後返回；helper隨即以missing CAS泛化報錯，未保存原reason／scripts failure／pending lifecycle，Logbook也只存errorDump omitted。故只接受[最小觀察diff](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-DIAGNOSTIC-PREP-1/runtime-original-caller/source-diagnosis-1/proposed-minimal-observation.diff)：1,689 bytes／SHA4f167ae7fa642ecf00c240b583da6a4f28aa5219399eddd1aa8f3ff654a8e9f4，單一hunk新增8行、刪除0行。只在non-later apply返回後及原CAS斷言前，保存即時runtime/scripts failure、unknown/core-recovery/busy、原pending preparation／operation及前後request/CAS數。既有accessor與write簽名已核對，原斷言完整保留。只在記憶中對位套入，未改來源；原helper SHA3530f4e2d7ddaf11b7f795308b65c596238ef02f670bdf6b6f39ff3e14ffb104，建議結果SHA b4f282e99658416440f5fda00c0820daa9a821cbbf94f0905703f9521290a574。這不是產品修復，也沒有編譯／runtime證據。

**具體下一步準備提議（尚未批准、未套用）**：向原A派出一次限定準備，僅採上述8行helper diff、編譯受影響XiliuApp；未變Agent／Worker不重編譯。新audit為FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1，新candidate為candidate-A-w2-followup-observation-1，沿既有recipe與原raw Agent／已簽Worker／兩官方core及catalog/profile，僅新候選App／Agent各一次ad-hoc簽署，保持精確身分驗證；不操作私鑰。所有舊候選、原四案資料與新舊FAIL保留。三個新目標（audit、candidate、runs/w2-followup-running-success-observation-1）已只讀核對不存在且非symlink。

本次只準備running-success的一個新隔離根，產出固定但不執行的單案命令，以取得缺失診斷為目的，不重播已接受idle或聲稱四案完成。新preparer／runner只按此單案調整case清單、計數及如實結果標籤，其餘固定owner／Python／pin／fixture、原wait／240秒觀察窗／首錯停止規則與案例斷言保持。按來源diff與原compile→T0核對→新封裝→資料讀回順序，取得一次準備批准後在同範圍續行，不逐步重問；任一超界／pin差異／既存目標／非預期或權限拒絕即保存停止。

此提議不啟動任何App／Agent／Core／reader或測試，不執行run-once任何mode，不查OS程序／log／session、不signal／清理，不GUI／helper／系統網路／私鑰。當前人類批准明確限定唯讀，因此套用、compile／新封裝及新資料須新的直接批准；真正單案背景執行仍待新成品與命令固定後另取批准。最近實際hourly08:50，下一筆09:50 +08，原排程與完整目標保持。

### revision 190：8行觀察與單案候選一次準備直接獲准（2026-10-16）

使用者對question call_1e7b091b55ba472d8a09457380b48414直接回答「批准傳訊與上述一次準備」。09:57 T0核對原helper／建議diff仍匹配，三新目標仍不存在且非symlink，向原A傳訊成功；原A turn01a1426e-5c41-71a2-82df-3f1216addbf6已inProgress／active68。工具Sol/max、actual-serving UNKNOWN；T0+A預留2、child0，原C已完成無獨立ready包，B SYSTEM STOP／GUI STOP／C HOLD／C23保持。先前待準備批准的相依阻礙已由本次直接批准解除，不把目標續行或heartbeat當授權。

本次scope依revision189具體提議：只套NativeVersionFollowupChecks.swift單一hunk+8/-0，diff SHA4f167ae7fa642ecf00c240b583da6a4f28aa5219399eddd1aa8f3ff654a8e9f4；原source SHA3530f4e2d7ddaf11b7f795308b65c596238ef02f670bdf6b6f39ff3e14ffb104，預期新SHA b4f282e99658416440f5fda00c0820daa9a821cbbf94f0905703f9521290a574。只補即時failure／pending狀態，不宣稱修復產品根因、不改原斷言或守門。

原A先保存必要原件及pins，以隔離build輸出或完整保護舊已引用raw產物後只編譯XiliuApp；Agent／Worker未受影響，不重編譯。先交source diff、compiled closure、完整原compile stdout/stderr/wait、raw App與新固定recipe，T0核對後在同一批准內續封裝。新audit FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1／candidate-A-w2-followup-observation-1，重用原raw Agent SHA c6d848a5b7988eccde56c8c2707bf15591421f690422606062ac0d40f00ce226、已簽Worker／兩officialcore／catalog/profile；僅新App／Agent各一次ad-hoc簽署，精確身分驗證保持，舊候選不改。

封裝由T0接受後，同批准內建立唯一runs/w2-followup-running-success-observation-1。新preparer／runner只調整單案清單、計數及如實結果標籤，保留Python3.12.14 -I/-B、389／52-byte fixture、0700／0600／uid／device/inode／owner綁定、原wait與240秒觀察／首錯停止規則，既有案例斷言不改。已接受idle不重播，沒有把單案取證當完整W2通過。最後交新準備成品及固定未執行命令；本次準備中不執行run-once任何mode。

全程不啟App／Agent／Core／reader／test、不連XPC、不查OS log/env/PID/session、不signal／清理／重試，不操作GUI／helper／TUN／系統proxy/DNS/routes／私鑰，不新建通用驗證框架或安裝工具。任何source超界、pin不符、目標既存、首個非預期或權限拒絕均保存停交。T0只管理及針對性驗收，不接管實作；同一批准內各依賴階段不重問人類。真正單案背景執行仍NOT_GRANTED，待新成品／命令固定後另行確認。最近實際方向回顧09:35 +08，原排程保持；完整P1–P5→P6→P7/R01–R13仍未完成。

### revision 191：單案觀察準備完成，固定成品與命令已核對（2026-10-16）

沿revision190同一直接人類批准完成三個相依階段，沒有逐階段重問準備批准。原「開發-汐流替代 T1-A 模組與腳本整合」turn01a1426e-5c41-71a2-82df-3f1216addbf6已completed／idle89；本包無child。T0已分別核對source／compile／recipes、package及唯一新資料根；真正runtime仍NOT_GRANTED。

唯一來源變更為NativeVersionFollowupChecks.swift的+8/-0觀察hunk，[實際diff](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1/product.diff)1,689 bytes／SHA4f167ae7fa642ecf00c240b583da6a4f28aa5219399eddd1aa8f3ff654a8e9f4，與已批准建議逐byte一致；helper新SHA b4f282e99658416440f5fda00c0820daa9a821cbbf94f0905703f9521290a574。原CAS與owner／UID／cdhash／epoch／kernel witness／原目標角色斷言保持。433個來源只有此檔改變；XiliuApp原compile11718／owner11717／wait0，489個編譯輸入前後相同。完整stdout／stderr與警告保留。Agent／Worker不重編譯，其159／69項相依來源與原compile吻合；不同全來源快照不宣稱同次編譯。

新[候選package](../../.build/full-v3-automation-1/bundles/candidate-A-w2-followup-observation-1/package.json)94,790 bytes／SHA5605e84d64a375291e98c8ca61adaf194f0a4de010d2464293023f9e85366de5。原封裝12571／owner12570／wait0；14次codesign原wait皆0，新App與Agent各一次ad-hoc，不涉及私鑰。186個包內檔案與manifest核對，僅7個允許差異；已簽Worker、雙官方core、catalog／profile保持。signed App SHA4cf805c736c0bdd0aa7f8aca439bc99656fd9fa85ab6261accbb58b04e890cee、CDHash aaeac899c96370f02b70bd7b907fbbe2abfdcc9d；Agent SHA0dedf4eb1f5e00f69101e0c9757b2de478e095eb18e3e26634e8d7dab978d3e3、CDHash abe011c44c99a0cbebe9290a61a51582105d8d10。新App ID／service分別為local.xiliu.app.automation.w2followupobs1／local.xiliu.native.runtime.automation.w2followupobs1，來源、manifest及封裝身分一致。

唯一新根runs/w2-followup-running-success-observation-1已建立；原preparer13005／owner13004／wait0。四個run目錄device／inode及uid501／0700相符，無symlink；owner與兩份fixture、case/master準備共五檔0600；data／evidence皆空。fixture仍389／52 bytes，owner綁定新App／package／spec。[master準備](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1/prepared/preparation.json)1,200 bytes／SHAaca0ccf4b28c63ce9dbd09274b20d318efb386cffb4bf78903ac35b945241c7f。未呼叫runner任何mode，未啟產品、reader或test。

[固定未執行單案命令JSON](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1/future-run-once-command.json)2,653 bytes／SHAa670d9e342a52f1de9949e9fa2f15309f4a5081d147306f2ef57b1d4fe6bb37f；[可複製命令](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1/future-run-once-command.txt)505 bytes／SHA38994cb9a8295b90e381c0fb48777f31a4d94c104d39763ed2e9aebe7aa6bdc4。其argv固定Python3.12.14 -I/-B、run-once SHA b405be5bfed8480fa23ff9fab6925c256dd6ab906c7f2285d2750c52c1949f5f，綁定spec SHAa0befcbbf19ce94dcc8df66a7aa01df2245f87cccf6d7bfa96e5e894c89ec790及上述package／preparation SHA。只選running-success，原240秒觀察窗、同一Popen wait／首錯停止、不得重試強殺或清理與原案例斷言保持；已接受idle不重播。準備授權不涵蓋啟動，下一步需新的一次背景單案直接批准。

[最終交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1/HANDOFF.md)10,333 bytes／SHA126e37d1407cf7fb25bb0d61898da2e60d295f9dc6bddf6a247ba7a894fce74c；[completion](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1/completion.json)9,293 bytes／SHAbafd12447f89ab3e8d6bb9fa5702c803918cc817998edf2a2dd6c6cdba9de8e8。T0核對最終直接引用與20個handoff連結，並保留各階段獨立回條，見[最終接受回條](../../.backups/full-function-replan-20261009T011018Z/revision-191/T0-observation-final-delivery.json)。T0曾誤猜next-runtime-command.json檔名，唯讀cat回傳不存在／exit1；實際列出的future-run-once-command.json已讀回，沒有重跑任何準備或產品。原工具錯誤及原因保留於revision190的future-command-readback回條。

此包只補取證，不是產品根因修復。舊running-success FAIL、後兩案UNVERIFIED、舊XPC及Agent OS exit／歷史原wait UNKNOWN保持；新增觀察JSON尚未實際產生。完整W2、Agent-loss producer／not-admitted、真crash、跨App／完整恢復、普通GUI與v3仍未完成。B SYSTEM STOP／GUI STOP／C HOLD／C23與P6/P7保持；未操作OS log/env/PID/session probe、XPC、signal、清理、helper/TUN/系統網路或私鑰。最近實際方向回顧09:35 +08、原排程保持，本次不補記為hourly。非Git目錄沿既有備份保存，未初始化Git。

### revision 192：固定新候選的一次背景單案直接獲准並派出（2026-10-16）

使用者對question call_4977fe24d3484763881b9d1ab912faf2直接回答「批准傳訊與這一次背景單案診斷」，涵蓋向原A傳訊、依已固定命令一次running-success背景執行，以及讀回分析這次診斷。T0在派出前核對future command／spec／package／preparation／runner／Python pins未變，data／evidence仍空，新runtime-original-caller與run-once不存在且非symlink。send_message_to_thread成功，10:23 +08原A turn01a14285-6fc2-7981-9247-aa534d32edd4已inProgress／active90；原準備turn completed／idle89保留。這是新的single-use runtime批准，不重用上次四案已消耗grant。

固定command JSON SHAa670d9e342a52f1de9949e9fa2f15309f4a5081d147306f2ef57b1d4fe6bb37f，沿revision191三組SHA與Python3.12.14 -I/-B，只執行一次--execute-approved，不另跑--validate-only或已接受idle／後兩案。僅新candidate-A-w2-followup-observation-1與runs/w2-followup-running-success-observation-1；最多一個App，允許既定必要Agent／官方core／catalog reader。觀察上限240秒，首個非預期或逾時停止後續執行；保留同一原Popen／caller wait與完整stdout/stderr，逾時不是exit，不強殺、不額外signal、不重試或清理。正常原owner收束依既定產品流程。

新runtime-original-caller只保存本次授權／caller／命令／原wait及分析交接。結束或停止後唯讀分析followup-apply-returned.json的實際runtimeFailure／scriptsFailure／pendingLifecycle／unknown／busy／recovery與request／CAS前後數，對照先前已核對最短守門路徑，區分觀察、推論與UNKNOWN；保留原case結果及reader termination／Agent OS exit／歷史wait界線。診斷取證成功不當成產品案例PASS；本包不實作根因修正。

不改任何source／recipe／spec／斷言／候選／準備，不重編譯、封裝或簽署，不查舊session67002／未知PID、OS log/env，不另連XPC，不GUI／helper／系統proxy DNS routes TUN／私鑰。工具權限或安全審查拒絕即保存停交，不換工具／caller重試。T0+A預留2，child0，B SYSTEM STOP／GUI STOP／C HOLD／C23及P6/P7保持。派工回條見本revision備份T0-observation-runtime-dispatch.json；實際啟動與結果尚待原A回條。最近實際方向回顧09:35 +08、原排程保持；完整目標仍未完成。

### revision 193：單案已定位保留準備守門，原FAIL及收尾界線保存（2026-10-16）

新的直接批准已執行一次並消耗；原A turn01a14285-6fc2-7981-9247-aa534d32edd4完成／idle99。原caller14915→runner14917→App14918，原tool session24307完成exit1；App與runner原wait均1、無待結的新wait。10:26:32.399244–10:26:57.837450 +08，25.438206秒，未達240秒觀察上限。僅running-success一案、AppStarts=1，首錯後無重試、第二App或新根。工具requested require_escalated、actual OS seatbelt inheritance仍UNKNOWN；不推定本次工具參數能解釋舊XPC失敗。

新增[即時觀察](../../.build/full-v3-automation-1/runs/w2-followup-running-success-observation-1/evidence/followup-apply-returned.json)501 bytes／SHA3b8788a8063cd50fd18338261e878fd5e45827c90f1e828dcae2306fb12c2c04，直接記錄runtimeFailure=lifecyclePreparationRetained（原準備／入場／停止責任未確認；先回讀或停止原owner），scriptsFailure=lifecycleCoreUnknown；pending preparation63B6FE82-C2DB-47CF-B185-2355D6EB454C、pending apply811AC17C-F8AB-428C-9993-7D06E16B24A2。applyRequests與CAS數皆1→1，busy=false、requiresCoreRecovery=false、unknownOperation=none。原[case-report](../../.build/full-v3-automation-1/runs/w2-followup-running-success-observation-1/evidence/case-report.json)162,172 bytes／SHA11384781efe87e18fbe328de9d016825219af4303122803e77d9a45c0826f743仍passed=false／new real followup CAS not observed；診斷成功取得原因不改列產品通過。

本次第一次apply的真script回條code=lifecycleCoreUnknown、complete=false、joined=false；data解碼為count=0／outcomeUnknownNoReplay，preparation及operation ID與新觀察逐項一致。已確認後續apply在NativeAppScripts.prepareLifecycle入口因lifecyclePending仍在而拒絕，尚未送出新scripts／apply或CAS。pending非nil已足以使guard失敗，其他子條件沒有逐項取證，不宣稱其餘均真。第一次core回條stage=runningReadinessUnknown、ready=false，同時currentExecutionBinding=kernelObservedCurrent；核心身分與readiness分開，不能互相替代。

T0本輪另核對凍結來源：NativeAppRuntime.swift766／800–803、NativeAppScripts.swift563–566／672–677、NativeRuntimeOwner.swift1132–1170的SHA仍匹配本次spec。producer先要求effective／readiness，後才判斷empty entries／closedEmpty；當次script message與前置core guard相符。零項目本身不構成complete／joined證據；初始readiness為何UNKNOWN仍未診斷。A的最短來源判讀沿先前已接受路徑，producer順序由T0提供；[最終T0回條](../../.backups/full-function-replan-20261009T011018Z/revision-193/T0-observation-runtime-final-delivery.json)保存本輪T0來源pin及摘錄，不冒稱A重讀過producer。

原authenticated Agent14990、peer App14918／uid501及新候選requirements匹配。八個close caller原Task.value均返回，allJoinsConfirmed=true；原core14994 shutdown回條alive=false／reaped=true／exitStatus0、childrenJoined=true。catalog reader14998／14976原wait都為uncaughtSignal／15，FD均有closeReturned；不稱自然exit0。shutdown executionBinding.state=unknown及Agent自身OS exit UNKNOWN保持。NSApplication／window／activate皆false。原stderr的24個admitted／24個reply及尾端disconnect保留，不把結尾connection.failed當成初始XPC拒絕。歷史session67002與舊wait缺口未探查或回填。

T0先核對27個回條條件與13項原始pin，見revision192的[T0 runtime讀回](../../.backups/full-function-replan-20261009T011018Z/revision-192/T0-observation-runtime-readback.json)，7,294 bytes／SHAa837726b6c60d1d290e7c31ce7f0b540a7e598d0d9c6f28ddca9546abe48f02d；完成後再核對交接／分析的引用、54個原始檔案索引及文件連結。T0一次rg含不存在的可選搜尋路徑Sources/XiliuRuntime而exit2，既有命中已指向NativeRuntimeOwner.swift後據實讀取；該唯讀查找錯誤保留在runtime讀回回條，沒有重試產品或改來源。

[最終交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1/runtime-original-caller/HANDOFF.md)10,637 bytes／SHA962c89b7193f6c7cd015007715225cc32509e63852dd2c7715d98b279ca88bc0；[完成回條](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1/runtime-original-caller/completion.json)8,135 bytes／SHA645d39d0b697d1f1e5ee05d273d5c1cc3d548ed3837d4c1c1cb5a71d5a61a1f0；[結構化分析](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1/runtime-original-caller/analysis.json)及[54檔索引](../../.build/full-v3-automation-1/audit/FULL-V3-W2-FOLLOWUP-OBSERVATION-PREP-1/runtime-original-caller/evidence-index.json)保留完整原回條與衍生分析的界線。

**下一步未套用建議**：先界定readiness UNKNOWN加零項腳本批次的合法收束契約，核對同一原owner／session／epoch、原operation及空集合digest、complete／joined與no-replay證據，再審查最小設計。不能直接清pending、提前closedEmpty或放寬readiness／UID／cdhash／kernel witness／CAS及original-target角色來通過。本包未修改收束邏輯、未重編譯／封裝／簽署，沒有新的runtime或實作批准。舊FAIL、後兩案UNVERIFIED、普通GUI、真crash／跨App／完整恢復與完整W2/v3及P6/P7保持未完成。B SYSTEM STOP／GUI STOP／C HOLD／C23保持；原每小時回顧排程保留，最近實際記錄09:35 +08，本次不補記hourly。非Git目錄沿既有備份保存。


## 2026-10-16 revision 194：新的 Astra T1 接手 W2 優化

使用者直接要求採用 project-orchestrator、調用新的 T1 繼續完成優化、不再使用 6.1 SOL Worker。已讀技能與 model-routing；此要求取代當前 Sol 工作分工，保留既有技術範圍、必要驗收、原失敗及尚未解除的保護邊界。原 A thread `01a12b95-f760-7e92-aa80-6d35d4ad71db` 本次讀回為 completed／idle99，沒有重疊 writer。T0 沒有改自身或全域模型／推理／Fast；T0實際值未驗證。

| 新 T1／角色 | 工具已接受參數 | 所有權與交付 |
| --- | --- | --- |
| `/root/w2_lifecycle_closure`／原 owner lifecycle 收束修復與整合 | `gpt-6-astra`／`medium`／`fork_turns=none` | staging 的 NativeRuntimeOwner.swift、NativeAppScripts.swift 及經協調的必要私有檢查；專屬 audit/FULL-V3-W2-LIFECYCLE-CLOSURE-ASTRA-1。先交明確收束設計，T0核定後實作與必要非啟動驗證。 |
| `/root/w2_readiness_cause`／readiness 根因及反例診斷 | `gpt-6-astra`／`medium`／`fork_turns=none` | 產品與舊回條唯讀；只寫 audit/FULL-V3-W2-READINESS-ASTRA-1，釐清無 inbound 的原fixture與ready判準，提出必要反例；不寫第一包來源。 |

兩者 actual-serving 無工具觀察欄位，均 UNKNOWN；不以要求或自述假稱實際值。會話內 list_agents 派發前只列 T0，兩次 spawn 均成功；全專案當前預留 T0＋兩 T1=3，各 child0。舊桌面 T1 不再續派；兩個實質包輸入可共讀、輸出和寫入權不重疊，因此先派再等待。

設計約束：區分 core readiness 與 script 責任。只有同一原 operation／session／epoch、完整 committed 空集合 digest、root 及無 owner／initialization／dispatch 責任的直接證明，才考慮由原 producer 發出終局未派送回條；App依精確原回條解除該 pending。保留核心 UNKNOWN、不補發；不能盲清 pending、簡單提前 closedEmpty、注入 listener 或降低 readiness／UID／cdhash／kernel witness／CAS。優先沿既有私有 failedBeforeDispatch／joined 契約，不改公開 API、XPC 簽名或 DB schema。

完成條件為已核定最小修正、必要正反例與受影響編譯的原始回條、source diff／前後 pins，並明示未驗證 runtime。新候選及產品啟動仍待具體準備及適用授權；本次不重用已消耗的 observation grant，不修改舊候選、fixture或失敗斷言。B SYSTEM STOP／GUI STOP／C HOLD、C23前置及P6/P7保持。原每小時回顧排程沿用，本項是分工更新，不補記hourly。非Git目錄，事前備份、差異與讀回保存於 revision-194。

**revision 194 設計審查及獨立診斷接受**：readiness T1 已完成並停止；[分析](../../.build/full-v3-automation-1/audit/FULL-V3-W2-READINESS-ASTRA-1/HANDOFF.md) SHA221a557a837b90175d901947aee867f2e9f7cc0e14c1793f56fc176d964c1f5a，T0核對四份固定來源均匹配原input-spec、六份舊回條／fixture pins及原receipt抽取逐欄完全相等，見[診斷核對](../../.backups/full-function-replan-20261009T011018Z/revision-194/T0-readiness-diagnosis-readback.json)。正式無listener路徑在沒有ready marker時可返回alive/kernelObservedCurrent但ready=false；log.disabled使marker缺失是一致解釋，沒有量測原750ms分支或core內部trace。不需要改readiness判準／fixture。

T0已核定[收束設計](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-ASTRA-1/DESIGN.md)並續派原新Astra T1實作；額外writer只增加NativeScriptLifecycleTransfer.swift最小package-internal純決策helper，私有測試入口在本包audit，不改Package.swift或公開wire。新空分支再限定原core.successful、runningReadinessUnknown、lifecycleCoreUnknown、worker alive/未reaped及匹配kernel witness；其他core failure、錯identity及非空UNKNOWN不藉此放行。既有非空retire終局保持。受影響XiliuApp和NativeRuntimeAgent須編譯但不執行；Worker來源閉包未受影響則沿用。準備具體後續配方可行，實際封裝／簽署／產品啟動仍不執行。當前活躍T0＋修復T1=2，會話內已建立handle共3（含T0），不推定completed工具槽已釋放，各child0。舊B與C本次讀回皆completed/notLoaded，原停止點不變。

## 2026-10-16 revision 195：Astra 空批次修復來源與純值驗證接受

新 T1 `/root/w2_lifecycle_closure` 完成後由 T0 針對性核對，見[交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-ASTRA-1/HANDOFF.md)、[三檔diff](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-ASTRA-1/source.diff)與[T0接受回條](../../.backups/full-function-replan-20261009T011018Z/revision-195/T0-astra-closure-acceptance.json)。原433份固定輸入（432份Sources與Package.swift）相對前次spec只有NativeRuntimeOwner.swift、NativeAppScripts.swift、NativeScriptLifecycleTransfer.swift三檔改變；37份交付證據pin、三檔前後備份與目前來源、最終兩產品binary及source pins、75項純值結果及153份實際連結object pins全部相符。

修復由原committed preparation產生不可由wire提供的consume權威；保留原readiness守門與closedEmpty位置。新分支限定lifecycleCoreUnknown／runningReadinessUnknown、存活未reap且精確匹配kernel witness、原session／owner epoch／operation／transition token、snapshot／revision／manifest、root、空集合digest及無腳本owner／初始化／退休／mutation／dispatch責任。原owner才可給failedBeforeDispatch／joined=true，complete=false及原UNKNOWN保留。App比對精確原回條及editor基準才解除該pending；非空原owner-retire終局與no-replay維持。沒有新public API、wire方法或schema。

[最終App編譯](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-ASTRA-1/build-evidence/XiliuApp-2/receipt.json)及[Agent編譯](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-ASTRA-1/build-evidence/NativeRuntimeAgent-1/receipt.json)原wait皆0、source穩定；binary SHA分別0853e6f22cb174682c3223b22dfb06afa83a000d454b22d8db10240359e9fc3f、b06a3f176b240e2843207422f5b1794a3e1d46e62b581f20db896a1de5a3860f。App-1中間來源編譯原wait0保留，App-2是新增snapshot／manifest guard及原retire helper後的必要最終編譯，不是失敗重試。build caller未保存PID，維持UNKNOWN，不後補探查；完整stdout/stderr warnings保存。

[純值原回條](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-ASTRA-1/pure-checks-1/receipt.json)與[75項原結果](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-ASTRA-1/pure-checks-1/test.stdout) compile/test原wait0/0。直接呼叫產品helper，涵蓋真commit非空UNKNOWN拒絕、空集合正例、錯身分／epoch／digest／kernel、未結責任、原operation query、缺pending ownerEpoch及原非空retire。沒有建立runtime owner/client，沒有產品啟動；純值不證明真root／editor／XPC接線或新CAS。ScriptWorker的69個來源閉包未變，沿用而未重編。

**下一包已派發，僅靜態準備**：同新Astra T1在audit/FULL-V3-W2-LIFECYCLE-CLOSURE-PREP-1準備固定新spec及三腳本，目標candidate-A-w2-lifecycle-closure-1、唯一running-success-lifecycle-closure-1根；不執行腳本任何mode、不建立候選／run根、不codesign／產品啟動。原草案仍見[未執行下一步](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-ASTRA-1/NEXT_STEPS_NOT_EXECUTED.md)，完成固定配方後再提出具體一次準備及背景單案範圍。既有single-use grants不重用。T0＋此T1活躍2，readiness T1已完成，三個會話內handle保留、child0。未新增一般功能或框架，未重測不相關部分；GUI／B SYSTEM STOP／C HOLD、C23、完整W2/v3及P6/P7仍未完成。非Git，事前備份與diff保存於本revision，沒有初始化或commit。

## 2026-10-16 revision 196：固定靜態準備接受，等待直接批准

新 Astra T1 `/root/w2_lifecycle_closure` 已完成靜態準備並停止；[準備交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-PREP-1/HANDOFF.md) SHAba4a99a9da9af5642b01a1f60900471774a35f97b96a441aec6f8de38d8999a7，固定spec SHA9f717a836decfa9cea62b491506e82c67b181811c50a748477c8a9368b2341d7。T0已讀三腳本相對舊模板diff及最終靜態讀回，核對19份交付檔、106個直接pins、433份固定輸入，以及prepare/run main與package原run／identity／inventory AST不變；沒有import/exec/runpy或執行任何腳本mode。見[T0接受回條](../../.backups/full-function-replan-20261009T011018Z/revision-196/T0-closure-static-preparation-acceptance.json)，SHAaff5fafc694b2d270872a2bca6f19fc262c6e79780350edb3f011c49dc9bc1bf。

三腳本只適配新路徑／IDs、兩新編譯回條格式與Python3.12.14 pin；regular-file／no-symlink、原case、missing-CAS斷言、240秒、同原wait及首錯停止保持。432份Sources是新compile前後穩定證據，Package.swift為另固定現況pin，不冒稱該檔有新原compile before/after證據。[完整命令與依賴](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-PREP-1/future-run-once-command.json)中的新package／preparation尚不存在，必須由T0讀回相應原產物後填入，不用舊digest。候選、run根、prepared與runtime evidence四個目標均確認不存在。

已向使用者提出單一條件式批准，尚待回答：由新Astra T1依固定[封裝命令](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-PREP-1/next-package-command.json)建立candidate-A-w2-lifecycle-closure-1，僅新App／Agent兩次ad-hoc簽署且無私鑰；T0核對新原package後依[準備命令](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-PREP-1/next-prepare-command.json)建立唯一w2-followup-running-success-lifecycle-closure-1隔離根，再經T0原preparation核對才執行一次背景running-success。允許必要Agent／官方核心／catalog reader，同時最多一App；首個非預期或240秒觀察逾時即停止後續執行、保存原wait，不重試、強殺、清理或另探未知程序。批准亦可由使用者限定為只準備，依實際回答執行；未答不視為批准。

本輪來源修復及靜態準備已全部完成；實際封裝／簽署／資料準備／產品啟動仍為零，新CAS與runtime未驗證。完整W2/v3、GUI STOP／B SYSTEM STOP／C HOLD、C23/P6/P7及歷史FAIL／UNKNOWN保持。兩新T1工具指定Astra/medium/fork-none已接受、actual-serving仍UNKNOWN；T0未改自身或全域設定，未續派舊Sol。非Git，保存本revision事前README／diff及讀回，不初始化或commit。此為工作包交付更新，不補記每小時回顧。

## 2026-10-16 revision 197：新候選單次 running-success 真流程接受

使用者直接回答「批准準備及這一次背景驗證」，涵蓋revision196固定spec的條件式順序。由同一Astra T1執行；T0依序讀回新原package與preparation後填入完整argv，未逐階段再問。新package SHA `b01031411175ccd5e7e1b71b0ca7bc76ee753a082ee2947d5f94262b8ba74a04`，preparation SHA `c5fc817c36411295a686847d7d4207ed49475dab2d40df34e878fdeefa3ecdc5`；package20026／prepare20264原wait0，僅新App／Agent兩次ad-hoc、14個codesign原wait0。固定原命令見[本次完整runtime argv](../../.backups/full-function-replan-20261009T011018Z/revision-197/accepted-runtime-command.json)。

**實際結果：ONE_SAME_APP_CASE_PASS。** 同一App20522／runner20521／外層caller20520，原App與runner wait均0；只啟一App，未逾時、重試或額外signal。後續CAS與apply均1→2，operation `1E4506DB-1073-4F97-8FF1-D74D06276870`，新checkpoint `547AE92B-D166-420C-B98B-A8B1214D8454` 到達followup-completed／completed=true；official-1.14.1真核心與相同snapshot回讀一致。原空批次pending解除，runtimeFailure／unknownOperation為none；兩次空lifecycle均count0／failedBeforeDispatch／joined=true，但complete=false／lifecycleCoreUnknown與core ready=false保持，沒有腳本派送或補發。[原case-report](../../.build/full-v3-automation-1/runs/w2-followup-running-success-lifecycle-closure-1/evidence/case-report.json) SHA `bb477c668d3b246e34a10fd617b8cdbbcb92cfb57eb92822b139e520461fb98e`。

T0核對原回條、journal head／latest、新CAS身分、kernelObservedCurrent、8個close caller及收尾：core20539／20561由原owner回條確認reaped／exit0；catalog20543／20528原wait與FD close已返回，原terminationStatus仍為signal15；Agent20537只有authenticated shutdown／childrenJoined，**自身OS exit UNKNOWN**。無NSApplication／window／activate；工具session90979原completion0、requested require_escalated／tty=false，實際OS seatbelt繼承UNKNOWN。見[精簡交接](../../.build/full-v3-automation-1/audit/FULL-V3-W2-LIFECYCLE-CLOSURE-PREP-1/original-runtime-caller/runtime-delivery-readback.json)及[T0限定接受回條](../../.backups/full-function-replan-20261009T011018Z/revision-197/T0-runtime-acceptance.json)（12份原產物pins與三檔受影響來源核對，SHA `1ecf9b223631a92da283e1befa98cd25c49f4c9355b4b94742ad62f312d962bf`）。

本次single-use grant已消耗，T1完成並停止；未繼續後兩案、修碼或重編。舊FAIL保持，lost-ACK／later-preference、跨App／完整compensation／Agent-loss producer、普通GUI、完整W2/v3及P6/P7未驗證；B／C停止邊界不變。沒有操作私鑰、helper或系統網路，未刪除資料。非Git，README前文、差異及讀回沿revision197保存；T0兩次猜測唯讀路徑造成的工具查找失敗另記於接受回條，未觸發產品重試。必要檢查通過即停止，不把本案當完整產品完成。


### FULL-V3 revision 198：功能優先重排與 C23 來源整合派工（2026-10-16）

使用者更新持續目標為先完成全部必要功能，完成後列完整清單再測試；主方案7.1e、AGENTS與原每小時automation已同步並讀回。W2後兩案準備在寫檔／啟動前停止，未消耗新的runtime批准。兩新Astra T1的來源盤點確認普通表單、資料、模組腳本／Panel／排程、觀察／工具／Logbook及版本交易已有實作；這是來源覆核，不將缺GUI或runtime證據當作未開發，也不宣告全面完成。

T0直接核對P4的原Agent身分守門、退休archive全部join要求及缺receipt時outcomeUnknown，確認真Agent異常消失／持久not-admitted仍是功能缺口；P3正式authority／issuer／producer、FD與helper恢復，以及latest development初裝bootstrap／最新release仍有受阻相依。原B的possible cybersecurity risk停止記錄保持，未續派受阻工作。

C23來源合併是目前獨立ready工作。唯一輸入`docs/evidence/full-v3-signing-prep-2/final/`：patch SHA a09a6a4b042fe698959513dc671058a476366005c469a579d0935a2a354407d8、pins SHA 73806682155faf979a8b8e6402d64e2dc5026638b26647c014f8c050c9560685。T0核對9個修改目標仍是before、14新增不存在、23交付bytes匹配after，8個受保護檔匹配；沒有來源衝突。舊README的P1–P5接受後才正式合併是管理排序，此次依使用者新7.1e更新為先source-only整合；不解除B／GUI／C停止，不宣告W5-final或P6通過。

唯一writer指定原Astra T1 `/root/w2_readiness_cause`，只改A staging中上述23路徑，輸出限新`audit/FULL-V3-C23-SOURCE-INTEGRATE-ASTRA-1`；T0只寫總計劃及README。先保存9原件與before pins，再逐檔合入既有接受bytes，必要Swift非啟動編譯沿既有offline／隔離cache方法，不執行任何測試或產品／包裝／CodeSign；既有測試來源只隨固定來源包帶入，不重寫或執行。保留所有候選、舊失敗及根Sources，不改公開API／DB schema／私鑰／B／使用者資料。T0+此T1活躍2、child0；另一新T1已完成，open handles保留。工具既有Astra/medium/fork-none接受紀錄沿用，actual-serving UNKNOWN。唯一新可觀察交付為23檔完成合入與必要編譯結果；完整功能仍未完成，不開始集中測試。

保存操作首次因stdin編碼在Python解析階段失敗，尚未寫檔；原SyntaxError保留於本輪工具輸出。改以ASCII轉義的管理文件內容寫入，與產品來源／編譯無關。


**C23來源整合結果及建置邊界更正（13:32 +08）**：Astra T1已停止。T0逐檔核對23個最終after SHA、實際diff與原accepted patch完全相同；9原件已備份、8受保護檔保持。三個原Popen.wait皆0：App28045、Agent28269、Helper28288；原tool session30168最後exit0。T0核對原raw與三binary SHA、來源穩定及命令，compile-summary SHA bb08bdcfdd685d9f7edef9e75e167c2028bf44c9c3f434a3449ee0a32ca472e6。既有警告保留；12個Python來源只做AST parse，單元／fixture／pure／GUI／runtime及產品啟動皆0。來源整合與可建置限定成立，未宣告W5-final或P6。

T0從原Applying輸出與debug.yaml查出SwiftPM隱式執行`codesign --force --sign - --entitlements`，原HANDOFF的「沒有CodeSign」及completion的false錯誤。已要求保持原文件／raw不動，以[ERRATUM](../../.build/full-v3-automation-1/audit/FULL-V3-C23-SOURCE-INTEGRATE-ASTRA-1/ERRATUM.md)補正：SHA 86cfbde42405ff281991137e4e7ff73ce2950ccd3bac7ec8026dca2fece5f408；[erratum.json](../../.build/full-v3-automation-1/audit/FULL-V3-C23-SOURCE-INTEGRATE-ASTRA-1/erratum.json) SHA 79b9f5c153d100f78860703c6099f4accd565837d28d5a60ff93218d34df2b57。三個原產物的公開metadata均adhoc／TeamIdentifier未設定，唯讀前後bytes不變。只認定這三個已執行的targets，不從整份建置圖推定其他targets已簽。這是T0建置方式未排除隱式步驟，no-CodeSign邊界NOT_MET；編譯成功不能抵銷，沒有使用者新簽署候選授權，也沒有Apple Development私鑰操作。沒有重編、去簽、刪除或重啟。

下一個已確認功能工作屬原B平台邊界：[停止交接](../evidence/full-v3-platform-4/blocked-handoff-1.md)保留`possible cybersecurity risk`原始原因；[既定最小設計](../evidence/full-v3-platform-3/protected-broker-next-1.md)涵蓋可信入場、FD所有權、journal／producer及恢復。此輪沒有恢復、轉派或合併受阻來源。若使用者另明確批准恢復純隔離源碼工作，仍須遵守系統安全限制，不視為攔截自動解除；測試／產品／helper／網路／私鑰／實際簽署均不隨之開放。現階段不再派盤點或測試框架填補等待，所有本輪T1停止、child0，完整目標保持active且未完成。


### FULL-V3 revision 199：B 隔離源碼開發的直接批准與分工

使用者直接回覆問題call_76e62befb799417e8b19b2c19a099db2「批准上述隔離源碼開發」。T0已讀原blocked-handoff-1的md/json及protected-broker-next-1，核對新目標不存在。原B的SYSTEM失敗與全部固定原件保留；新批准不等於系統攔截已解除，任何新拒絕須保存並停相依部分，不能換工具／模型／任務繞過。原目標工具仍顯示blocked；工具沒有由Agent設active的介面，不重建Goal，不因此忽略新的直接工作授權。

沿用兩個已獲工具接受Astra/medium/fork-none的會話內T1，actual-serving UNKNOWN。`/root/w2_lifecycle_closure`專責新`.build/full-v3-platform-5-source-only-1/staging/NativeCoreWorker/**`及go-audit，補可信入場／broker constructor與FD owner；`/root/w2_readiness_cause`專責同root的staging/Sources/**及swift-audit，補私有authority／issuer、effects journal與恢復。各自從原B4及凍結manifest核對必要來源，再建立有限副本，禁止複製私鑰或任意既有資料。兩者不修改Package／總文件／舊B／A staging，T0管理總文件與共用契約；T0+2T1活躍3、child0、三個open handles保留。

共用ContractVersion=1、Method／Scope／Actors／Resource／grant JSON與fd3公開契約先固定，不自行擴張；跨語言變更先交T0核定，其他互不相依的來源實作可並行。首次close後禁止再使用可能重用的FD整數，身分與原owner／join不明仍UNKNOWN，外部後續值保持，不造入場或回收證據。需要的私有Darwin功能可寫入來源但不呼叫。此次全部編譯／typecheck／formatter／自測／fixture／產品／簽署／封裝／helper與網路動作皆不授權，不將舊設計中的測試段當本輪許可。普通讀寫、diff/hash及文字審查只核對來源保存；未編譯／未測如實保留。

本次實作開始前的前置核對與實際差異由各writer在自己的最小audit保存，主README不複製完整歷史。完成後先審查源碼及未完成功能，仍不啟集中測試或合入App。GUI／C HOLD、P6人工簽署與P7實機界線保持；每小時回顧繼續，新的明確來源批准優先於舊一般『B不自動續作』記錄。


#### B5 第一批來源審查與第二批接線（2026-10-16）

Swift 第一批三檔差異已由 T0 逐段審查並讀回六個來源 pins：Journal 的 exact reopen、restart 分項責任、未知 apply/restore intent 禁止重送、durable save 失敗明示、phase/ownership 一致性；Protocol 的 FD responsibility 驗證；新 HelperRole 使用固定本機安裝、committed update 及 kernel/code self observation。它只證明 helper 本身，不冒充完整 caller/worker/fd5 authority。scope 觀察錯誤保持 RecoveryRequired，只有成功 entity readback 才能判定保留外部變更。末版 Journal SHA e0fe28de4b68f636fb838a42da38d0b07aabda44bc71578e5400c20e3962dbd0；swift-audit/after.json SHA bb1f1f850a3c87b18a1ad8ff543275ab594fa6224cd535cf268126bb9f6396a2。此子集僅來源審查接受，未編譯、未測、未整合，且不是完整 build tree。固定證據位於新 B5 的 swift-audit，第二批使用 step-2，不覆寫第一批。

Go 第一批交付 7 改 3 新，fd5 proof/client 共用 owner、fd3 private captureParent 接 CaptureChannel、transport/auxiliary FD 所有權屏障。固定 source.diff SHA 42cef3cf08898323017ff4e4353215644976d938f05c7c2d5b6be64790a2f596，pins SHA 1f2db149b8df8ae0c76bee6e4e024b68c1306a27aa747dbe655d44dcaa994189。T0 發現 BrokerChannel 首次 close 未核對已捕獲身分、先前 identity mismatch 未永久關閉用權，可能碰到重用 FD；因此此包尚未接受，原 T1 在 go-audit/review-2 修正，原三份證據保持。Result.Descriptor 內部拒回裸整數、改用 WithDescriptor 的行為收緊已明列；沒有 production caller，不把此當成 native producer 已接線。

兩個現有 Astra T1 各自續派原範圍，T0+2T1 保留活躍容量3、child0，不新增 Desktop 任務。下一批 Swift 補非 wire 的 helper/worker kernel channel binding，保留觀察證據與原 parent/owned child/wait 責任的區別。來源盤點確認 NativeCoreWorkerProcess 目前只有 fd3，NativeTUNService 仍走官方 CLI，NativeWorkerAdmission 為資料型別；缺 fd4/fd5 原 caller 傳遞、source/effective authority、issuer、typed producer 和恢復/arbiter 接線仍是真實功能缺口。普通觀察、任意 Bool closure 或 Codable 資料不能代替權限。

跨語言 completion 尚在 T0 固定前，兩端保持原 ContractVersion=1/Method/Scope/Actors/Grant 欄位不變。既定方向：helper 擁有的 network/proxy/DNS/bridge 效果需在回覆前完成 intent 保存、實際效果、獨立回讀及 durable receipt；worker native TUN 等效果需額外的 exact grant completion 與 helper 獨立觀察，不能把 grant 當效果完成。不把未接線的 nil delegate、flag 拒絕或 UNKNOWN 標成完整功能完成。第三/第四 Worker 暫未派發的具體原因是共用 authority/producer/completion 接口尚有真依賴，不是模型或容量限制。

每小時回顧原 automation 已原地更新並保持 ACTIVE：明確承接此次 B 隔離來源批准及不編譯/測試/簽署/執行/網路/合入 App 的限制，無變化時安靜。非 Git 目錄不初始化、不建立 commit；未操作使用者資料、私鑰或 DB schema。沒有新的 runtime 批准被消耗。


#### B5 並行接線與私有安裝格式決策

Go review-2 已針對性來源覆核：fd5 候選登記不等於所有權；完整 peer／role／binding 入場後才可 I/O／close，身分觀察不明或不符永久 poison，首次 close 同屏障再次核對且分開記錄決定與 syscall。來源返工接受，runtime仍未驗證；原第一包保留，增量 diff SHA 890e37aea9281fa56963544f6e31bfc3c4277f1d730d7b5f0d8c03db31d92bb6。Go T1 續做 step-3，對齊 protected profile／installation 的真正 constructor 接線；缺 producer 時不得啟用 raw effects。

新增兩個會話內 T1：`/root/b5_protected_manifest`、`/root/b5_origin_channel`，均用工具明確傳 gpt-6-astra／medium／fork_turns=none，actual serving UNKNOWN。全樹 T0+4T1 上限5、child皆0，五個open handles保留，不自行增加名額。原 Swift T1 已明確移交三個manifest檔及origin檔名的writer；NativeTUNService／NativeCoreWorkerProcess／PeerChannel仍由原Swift T1負責。

已接受的 manifest source 子集保留 legacy format1 四元件；新private format2只允許current固定root/development、預編譯非NONE Team、Apple Development／hardened／原entitlement閉集，components精確為四角色加sealed reviewed worker集合。canonical path修正為Xiliu.app/Contents/加profile.path；pure validation避免loader/installation遞迴。T0已讀policy與三檔hash。Team marker及既有reviewed pins不改，未簽署／未安裝仍拒絕；尚未執行requirement編譯，不是正式簽署接受。三檔固定於manifest-audit，manifest T1續做新NativeBrokerVerifiedSnapshot來源，僅核對完整source/effective、顯式overlay及resource-policy宣告，不能憑此類別發grant或讀caller檔案。

Origin T1限定寫NativeBrokerOriginChannel／NativeBrokerOriginListener／NativeTUNLink與獨立origin.c/header，固定UDS為/Library/Application Support/XiliuLocal/Broker/origin-v1.sock。父目錄需root保護但可traverse（0755），不能誤用root0700 State；socket連線本身不授權。kernel audit/code必須對應同一原XPC peer/session/helper instance，opaque owner一次claim/spawn，持有原helper FD直到原worker責任解除。以上全部只是來源程式，不建立目錄、不bind/connect。新private socket協議不改公開Data XPC。完整snapshot上傳、資源FD proof與effects producer仍按依賴接線，不將unchanged-only或remote-only子集算完整原生功能。


#### B5 完整來源資料與 JSONC 接線進度（14:54 +08）

T0 已逐段核對 origin review-3、Swift step-2／step-3、snapshot JSONC-2 與 Go step-3／step-4-jsonc 的相關來源及固定差異。來源審查接受僅涵蓋已讀部分，並非語法、編譯或 runtime 通過。Origin 本端 FD 的 UNKNOWN／身分不符永久退役；失敗前原 owner、auxiliary close 責任及原回條仍保留，不能重試可能重用的裸整數。Swift PeerChannel 另接 C local_unknown，將本端所有權不明與 worker peer 不符區分；fd5 的原 child 觀察仍不代替原 wait／reader 收束。

App 新 NativeBrokerSourceBundle 保存實際持有的 source／effective bytes、完整 archives、已確認層及兩側 metadata；原始配置分支使用實際 snapshot bytes，originPath 不被當作讀檔能力。發布沿用 identity／epoch／cancellation 守門，變更或失效撤回後續取用。T0 讀回 step-3 五個 live pins 均相符；未接 sender，因此不能稱完整來源傳送完成。固定交接見 [Swift step-3](../../.build/full-v3-platform-5-source-only-1/swift-audit/step-3/review.md)。

Go protected constructor 已接 proof → protected trust → Engine → DarwinHost → broker client；原 wire1／policy／build metadata 不改。step-3 的64個 after pins 與 step-4 的64個 before完全相同，step-4目前65個source pins逐一相符。JSONC 僅作用於 protected source／effective；兩端支持既定註解／尾逗號並保留原 bytes／digest／數字 lexeme，admission及overlay metadata仍strict。兩端拒絕不成對surrogate；optional protected top null／空字串／空陣列沒有材料，陣列內容只允許字串；非空內嵌私鑰拒絕，路徑宣告不產生檔案讀取權。跨語言實際一致性未驗證。固定 [Go step-4](../../.build/full-v3-platform-5-source-only-1/go-audit/step-4-jsonc/HANDOFF.md)，diff SHA 701234765a10664e66f9c5ea6ddc6b42fba4083fdaa2c0304ef60b8622dbc683；[Swift JSONC-2](../../.build/full-v3-platform-5-source-only-1/snapshot-audit/jsonc-2/HANDOFF.md)兩檔 live SHA 與 after.sha256 相符。

下一批維持四個原 Astra T1、child0及T0合計上限5：origin writer補新的私有App→Agent raw source通道；一般Swift writer先核對seal／check／start真正caller，再依固定接口接線；snapshot writer規劃從完整已確認layers建構明示admission；Go writer處理cold check與start共用原fd5生命週期。新的source通道固定原NSXPCConnection peer與kernel execution/code，再將UDS peer綁同一session／sealed snapshot／descriptor；只使用公有NSXPC欄位，不讀私有auditToken。private transport不變更既有public XPC契約。

尚未完成：App→Agent完整傳送、Agent→helper原source上傳、實際材料FD proof、protected worker spawn、issuer／typed producers／effects completion及相關恢復接線。不能以nil delegate、禁止旗標或UNKNOWN當功能完成。Go目前cold check會關閉process fd5的缺口保留且交原writer修復；ExpectedTeam NONE與既有成品pins仍拒絕正式入場，不偽造新簽署成品。原B停止、C23失敗、GUI／C HOLD及P6/P7保持；本輪仍零編譯、零測試、零產品／網路／簽署操作，尚未合入App。非Git，更新前原README保存在revision-199/README-before-source-pipeline-3.md。


**14:58 +08 實際方向與成本回顧**：已重讀主方案7.1e、10月10日revision61成本修正及目前B5交付；主方案SHA e79bffbff14cfc7b5e501109e81b5c89eea00f95a4de53d6b72a27d8363fb867。原automation仍ACTIVE／每小時／原T0，未重建。此次新增產品來源是完整source carrier、JSONC語義與原FD責任修正；還沒有新增可用的protected端到端流程。主要風險是分包與審查停留在多個未接線類別，因此已讓四個原T1並行完成同一條source→seal→check/start鏈及必要process通道生命週期，不再另開測試或泛用授權框架。下一個可觀察交付應為完整來源成功到達原helper、實際protected worker接線及typed effects，而非新增pins數量。T0審查限變更及直接相依處；原business error被cleanup覆蓋的具體來源問題已交原writer最小修正。既有已實作但未測的GUI／W2不重寫；所有測試、正式App整合與系統動作仍依本次明確排除保持未執行。下一筆預定15:58 +08；較早缺少的按時回顧不補記為已完成。

#### B5 App→Agent 來源接線與 process owner 審查（15:15 +08）

完整來源 carrier 的 codec／顯式 overlay builder、App→Agent 私有 channel 及 Swift step-4 接線已完成針對性來源審查。原 App 持有的 source／effective／archives／兩側 metadata 經 bounded raw channel 到原 sealed lease；來源 ACK 只證明傳輸，semantic decode、原 scope 重驗與材料權限仍分開處理。Builder 使用既有五欄 sidecar wrapper 與顯式 patch 順序，沒有依最終 diff 猜造操作，也不將 originPath 當讀檔能力。[codec／builder](../../.build/full-v3-platform-5-source-only-1/source-builder-audit/HANDOFF.md)、[私有來源通道](../../.build/full-v3-platform-5-source-only-1/source-channel-audit/HANDOFF.md)、[Swift 接線](../../.build/full-v3-platform-5-source-only-1/swift-audit/step-4-source-wire/review.md)及[release 修正](../../.build/full-v3-platform-5-source-only-1/swift-audit/step-4-review-2/review.md)保留各自固定證據；先前 review-3 不覆寫。T0 已讀完整來源／差異及核對所列 pins，沒有執行通道或 product parser。

[Go step-5](../../.build/full-v3-platform-5-source-only-1/go-audit/step-5/HANDOFF.md)的七檔變更已全文來源審查，65 個 before 與 step-4 after 一致，66 個目前 pins 全相符。原 fd5 改由 Serve 的 ProcessOwner 一次取得，cold/live 只借用各自 scope；host close 不再關掉 process channel，完整 core／callbacks／assets 收束後才容許下一 scope。shutdown 由 reader 停 admission、取消並等原 operations、保留失敗 cold Engine、收束原 fd5 後才回 stopConfirmed。此為來源修正，跨端 issuer 尚未接線，不能推定已實際完成 check→start。diff SHA 3fb7f6aac793a272386c7c864522786a49765b3724936fb7764a34de7fe0b7a0，pins SHA cfd569d828e4a0a2efa38adaffe208248787cacf81d8aae94461e6641bba65a7。

正在開發的相依功能為 Agent→helper 原 source upload、protected worker spawn／原責任收束與 format2 restart journal。材料 producer 審查確認 worker 為 root，先前「同 UID worker openat」提議不成立；現改由非 root Agent 持有明確已確認的材料、按次 fresh-open 並交出獨立 FD，worker 不重開 caller 路徑。輸出授權明文禁止 Agent payload read，不能讀 log/cache 湊 hash。fd6 材料契約與 fd5 typed completion 仍待共用契約定案後接線；這些缺口尚未完成。

四個原 Astra T1 分工與單 writer 保持，T0+4、child0、actual serving UNKNOWN。本節只更新來源開發進度；所有編譯、測試、產品／helper／網路／簽署、正式整合仍未執行。原 B SYSTEM STOP、C23 原失敗、GUI／C HOLD、P6/P7 與既有 UNKNOWN 保留。非 Git，備份為 revision-199/README-before-source-pipeline-4.md。首次文件寫入因 stdin 編碼 SyntaxError 在解析階段停止，沒有寫入；改用正常文件 patch 後保存，不是產品執行失敗。

#### B5 原 source upload、spawn 責任及材料契約（15:33 +08）

Agent→helper 原 fd4 source upload 的完整差異與 review-2 已完成針對性來源審查。原 helper/session/nonce、原 stage 或 workerInstance、原 begin/sender/start tasks 與 close 必須相符，所有原責任收束後才可記 originCompletionConfirmed。原 T0 曾把既有 generic call 的 close 誤判為不存在，已撤回；實際修正是 close 太早及未綁原 worker 責任。16 MiB raw ACK 不代表 semantic admission，15 秒原絕對期限與 once-only owner 保持。固定證據見 [origin upload review-2](../../.build/full-v3-platform-5-source-only-1/origin-upload-audit/review-2/)，NativeTUNLink SHA 2387a879f1670ec361cc02984bd5ee2b6bd02475b1a7a45e34f3c70b39e9bee4；其餘五 pins 已核對，沒有執行傳輸。

Swift step-5 protected spawn 與 review-2 已逐段讀過：先保存 launch intent，再以原 owner 提供 fd3/4/5 與 stdio/cwd；原 child handle 在可能失敗的觀察前保留，stop/never-spawned proof 由原 process owner 建立，首 close/dup EBADF 使原整數永久退役。T0 本次核對 Process、Context、SpawnResources、LaunchJournal 四個 live pins 與固定交付相符；PeerChannel 已由原 writer 進入 review-3，其原 step-5 after 必須與增量 before 串接，尚不將該增量視為接受。[step-5](../../.build/full-v3-platform-5-source-only-1/swift-audit/step-5-protected-launch/REVIEW.md)仍明示 production callsite 未完成；後續須補原 caller/helper/worker execution、各 FD 責任及真正 Service/Owner 接線，不能把 constructor 存在當完整功能。

私有 fd5 的 [completion v2 revision-2](../../.build/full-v3-platform-5-source-only-1/go-audit/step-6/CONTRACT-V2-DRAFT.md)已核對實際 native 欄位：完整 BridgeOptions、HTTP proxy BypassDomain/MatchDomain、notification 七欄及固定本機 SFTP requester。原 draft 錯誤另存，不覆寫。v2 先只處理 typed grant/report/completion，沒有 SCM transfer；fd3 與普通 ContractVersion=1 保持。scopeRetire 只收束該 scope 的效果與回呼，不等仍存活 worker 的 own-wait；原 Swift parent 在 process exit 後另記 own-wait。原 producer nil、bridge/SFTP FD 交付與 native TUN 收尾仍是待實作，未宣稱完成。

[fd6 公開素材契約](../../.build/full-v3-platform-5-source-only-1/material-audit/FD6-CONTRACT-v1.md)固定兩層 scope/child-receipt digest。非 root Agent 持有來源及有效素材；helper 原 spawn owner 觀察實際 child slot6、原 A/W reciprocal kernel pair，再沿同一 origin 回送 receipt。Agent FD 整數只是觀察提示，HELLO 自報不是身分證據。每次 core read 由 Agent 對已確認 leaf fresh-open，worker 只接獨立 FD，不能以 root 重開 caller path。Agent、sender、worker 與 core handoff 各有原 close 責任；ErrClosed/FD 消失不補證首次 Close。publicDirectory inventory／HTTP consumer 適配仍在接線；已確認 Clash UI、Hysteria2 與 API dashboard 有直接 FileServer 路徑，不能因初始 ReadDir 有 manager 就宣稱覆蓋。輸出 log/cache 的授權禁止 Agent payload read，仍待獨立 output producer，不能湊假 SHA。

以上保持隔離源碼範圍，沒有編譯、formatter、product parser、fixture、測試或產品／系統動作，也未合入 App。非 Git；本節事前備份及後續 readback/diff 沿 revision-199 保存。此為進度記錄，下一次實際每小時方向回顧仍為 15:58 +08。

#### B5 15:58 +08 實際方向回顧與來源接線進度

本次於 07:58:07 UTC 核對時鐘，已重讀主方案7.1e、revision61成本回顧及目前交付。原「汐流每小時開發目標回顧」經工具view及原設定讀回，仍ACTIVE／HOURLY／原T0，未新增或更改。四個原Astra T1維持來源分工、child0，T0+4合計5；actual serving仍UNKNOWN。

本小時新增來源是 Agent→helper raw upload、原worker spawn／wait責任、fd5 command scope與恢復紀錄、非root Agent的素材持有與fd6傳送；尚未形成完整protected check→start→stop流程，沒有新增可用App或runtime通過。Swift step5 review3／review4的完整增量及pins已核對：實際spawn observation須先持久化，journal失敗仍由原owner等待／回收child，不能提前跳過cleanup。Go [step6 restoration/scopeBorrow增量](../../.build/full-v3-platform-5-source-only-1/go-audit/step-6-restoration-increment/HANDOFF.md)已全文來源審查，70 before與原step6 after一致，72 frozen/live after相符；diff SHA 597c17f45c91667a810f4b19715c8090032cbf3204e78397a184b51c169b5e26。prepare-only的planned A不是已套用值；apply UNKNOWN不會因之後值相等而清除。Scope借用須獲原helper pending/dispatched command的一次claim，同一Engine接續，cold/live不關掉process通道。

材料持有三檔已完成來源審查；[fd6 checkpoint1](../../.build/full-v3-platform-5-source-only-1/material-channel-audit/checkpoint-1/HANDOFF.md)已固定，T0已讀新通道與C transport，既有caller差異仍在審查；general Swift／Go實際接線未完成。輸出proof與log/cache適配正在原writer範圍開發，Agent不讀payload、不改DB schema。來源核對另釐清：既有overlay confirmation.compositionDigest實際保存core manifest digest，不能與worker profile composition digest混用；Codec原比較保持，Builder的錯比由原writer最小修正。

方向與成本結論：仍對準必要平台功能，沒有新增測試框架；主要風險是新增owner／DTO多於實際producer與Service/Owner接線。後續集中完成這條相依鏈，能獨立的DNS／notification producer在封閉權限介面完成後交給空出的原writer，不再拆出新角色。T0審查聚焦新差異與直接相依，已接受未變來源不重讀。發現fd6與素材owner以8192次成功請求為終身上限會中斷正常長存流程，已核定最小修正：原binding＋單調sequence為一次性識別，只在positive ACK與原首次close都確認後收束成功active記錄；baseline及failed／UNKNOWN責任保留，不新增持久化框架。

下一個可觀察交付為同一B5來源樹的完整原caller→材料／輸出→原protected worker→typed effects／恢復接線，之後才可列完整功能與待測清單。本次特定批准仍排除編譯、測試、產品／helper、簽署、系統網路及合入App；原B停止原件、C23原FAIL、GUI／C HOLD、P6人工簽署與P7實機均保持。非Git，事前備份為revision-199/README-before-source-pipeline-6.md。下一次預定16:58 +08；不補記未發生的回顧。

#### B5 16:59 +08 實際方向回顧與接線範圍

本次實際時鐘為08:59:41 UTC；原定16:58的回顧於16:59開始，不回填為準時。主方案7.1e與revision61成本段落已於本輪重讀；原automation經view及設定讀回仍ACTIVE／HOURLY／原T0。四個原Astra T1保持限定來源分工、child0、actual serving UNKNOWN，沒有重建排程或新增角色。

本小時完成來源審查的實際增量包括：fd6原輸出FD授受與首次close責任；檔案log／bbolt／SSM的原manager接線、cold模式與先停入場再等待原工作完成的關閉流程；DNS具體producer；原worker／fd5／材料scope的清理與成功記錄收束。bbolt mmap及flock直接受原FD借用屏障約束，原主錯與cleanup錯誤分別保留；沒有改schema或執行DB。上述均為來源層結論，未測且沒有新增可用App或實機通過。

尚在接線或待T0來源審查的實作包括：Agent RuntimeOwner／Link實際check與start接線；保留全部原tun.Options的TUN資料通道與原worker socket authority；網路DNS／Proxies／route的prepare、apply、readback與restore。網路契約已固定四個digest、完整typed plist、原prepare operation派生的dynamic key及九欄projection。route bridge已凍結來源，matching ACK仍不得代替實際路由讀回。單一protected worker／journal對live期間再cold check的限制，以及仍無producer的型別，保持功能缺口，不以busy、UNKNOWN或新類別數量宣稱完成。

方向與成本修正：停止為每個小增量重複複製及hash整個未變來源樹，改存變更檔before／after、差異與原baseline引用；舊完整證據保留。T0只審新差異及直接相依，四位writer接續同一條實際check→start→effects→stop流程；固定契約完成後應以實際producer／caller接線交付，不再拆通用框架或測試工作。此小時仍未形成完整受保護流程，不能宣告全部功能開發完成。下一次回顧預定17:59 +08。

本次仍零編譯、零測試、零產品／helper／系統網路／簽署操作、未合入App；原B安全停止證據、C23原FAIL及GUI／C HOLD不變。非Git，事前README備份為revision-199/README-before-source-pipeline-7.md。

#### B5 17:59 +08 實際方向回顧與必要功能接線

本次於09:59:40 UTC核對時鐘；已重讀主方案7.1e、revision61成本回顧及最新交付。原automation經view及設定讀回仍ACTIVE／HOURLY／原T0，沒有重建。四個原Astra T1、child0、單一writer及actual serving UNKNOWN保持。

本小時已完成來源審查的必要增量包括：完整46欄原tun.Options與原socket／packet owner的TUN caller；helper獨立核對實際MTU與原host-CIDR；原SC／route owner的完整B/A/C/R與已確認中間mutation記錄；HTTP代理啟用、停用恢復及完整serviceProxy讀回；成功原owner graph在完整收束後釋放。route DELETE已生效但ADD前失敗，以及SC unlock不明阻擋其他已知route清理的具體問題已由原writer修正。原失敗、未知責任與外部改動不會因局部恢復成功被改寫為通過。上述均未編譯／未測，沒有新增可用App或實機通過。

通知Helper／Agent專屬通道與原callback責任已有來源，正在完成App普通入口與失敗清理。官方資料不足以支持「XPC Agent的通知必由App delegate接收」，故固定實際UN producer與delegate同置原App，沿原認證連線與App持有的source authority接線；只改隔離副本。跨端覆核另發現通知resourceTokens與observation.source兩處不一致，已交原writer修正，未將該正向整合宣告接受。

尚缺的必要功能保持在清單內：live與cold-check雙slot完整生命週期、通知原失敗後local cleanup、bridge的PF／forwarding／egress與恢復、固定requester SFTP的降權child／stream／wait／signal。private fd5的descriptorTransfer與兩階段ACK已定案並開始接線，原sender在receiver登記ACK後首關，consumer僅取原managed capability。SFTP只允許原fd4 requester及固定system server；wait使用原once-wait結果與專屬有界last-status，不能以輪詢耗盡終身journal容量或以retire冒充正常退出。

方向與成本結論：工作仍對準原B平台必要功能，沒有新增測試工具；主要剩餘風險是各語言與普通入口之間的實際接線，不能以新增owner／protocol／pins替代功能完成。T0繼續只讀變更與直接相依，writer先接完實際producer和caller，再整理完整功能／待測清單；不擴泛用框架、不重查未變全樹。此次仍未形成完整受保護端到端流程。全部編譯、測試、簽署、產品／helper啟動、系統網路及合入App仍未執行；原B停止、C23 FAIL、GUI／C HOLD、P6人工簽署與P7實機保持。非Git，事前備份為revision-199/README-before-source-pipeline-8.md；下一次回顧預定18:59 +08。

#### B5 通知 App 接線、live／cold 與原 descriptor caller（18:20 後來源進度）

App 通知五檔已完成 T0 來源審查，固定於 `notification-app-audit/checkpoint-2` 及後續單檔 `checkpoint-3`：實際 UN settings／add／精確移除與 pending、delivered 回讀都由原 App 執行，唯一 delegate 在啟動前安裝；真正使用者點擊只開原 registry 的 HTTPS URL。原 App→Agent 認證連線新增私有 reverse interface，公開 NativeDocumentXPC 不改。成功 token 回收必須經原 absence、callback 與 ACK；scope highwater 改由原 terminal 信任鏈回收，不以歷史兩個 scope 配額阻止後續操作。AppConnection 失聯後也只在原來源及 callback 責任完成才釋放。正式 `Sources/XiliuApp/NativeProductApplication.swift` 的原 SHA f54c8a86e8d4862c20ea6713d58e2360c962e2fd83bcfe0a4dfc4a81773263b4 未變；Origin 的 App scope-retirement capsule 仍待最後閉合。

通知 local cleanup／scope handoff／failure lifecycle 已審查：保留原 submit preparation、原第一原因與 RecoveryRequired，不另發正常 cancel grant；原通知 reader／callback 未確認時保留 fd4 authority。`swift-audit/live-cold-scopes-increment` 已實作一個已接受 live 加一個 cold-check，原 raw operation 核定後才選 journal slot；重啟檢查 legacy 及所有現存 scope 子目錄。成功完整清理才釋放原 child graph，失敗／UNKNOWN 保留。這是來源接線完成，非實際並行、重啟或恢復驗收。

Go 的 `go-audit/step-24-first-frame-byte` 至 `step-30-bridge-functional-slice` 已完成變更來源審查。descriptor 以首 byte 單 SCM 傳遞，原 receiver 登記→ACK→sender 首次 close 回條→typed completion 後才啟用 capability；packet／stream 沿原 owner，沒有裸 FD dup。Bridge 普通 caller 保留完整原 tun.Options 與 logger，在 caller Start 前登記實際 receiver／pipe 責任，egress 使用獨立 revision，Close 先 join 原 packet 再交原 helper 恢復。Requester 私有契約已對齊原 SFTP literal、原生環境參數、13 種既有 signal 及 raw once-wait／128+signal 對外結果；只替換成功 wait status slot，失敗歷史不清除。

仍未完成：實際 helper Bridge PF／forwarding／egress producer 及恢復、Requester 降權 child／descriptor／原 wait 的 Swift／Go 最後接線、OriginListener 成功 scope 的歷史容量回收，以及最後跨端來源閉合。四個原 Astra T1、child0、單 writer 保持；T0 不接管產品修改。所有編譯／parser／formatter／測試／產品／helper／系統網路／簽署／正式 App 整合仍未執行，不能宣稱完整功能或可用產品完成。非 Git，事前備份 `revision-199/README-before-source-pipeline-9.md`；本節是實際交付進度，下一次每小時回顧仍為18:59 +08。

#### B5 Requester／Listener 來源閉合與普通入口缺口（18:41 +08）

Requester 的原 Go caller、Swift ledger／descriptor server 與 C child owner 已完成跨端來源審查：`go-audit/step-31-requester-functional-slice`、`swift-audit/requester-ledger-increment`、`requester-owner-audit/env-v2`。原 fd4 requester 的 OS account／groups 與固定 Apple SFTP 程式核對、降權 child、原 master stream、worker 預留 transfer token、receiver ACK→sender 首次 close→typed completion、唯一原 wait／13 signals／retire 已接線；raw fork／exec／wait／FD 責任在觀察失敗時仍保存。T0 發現 helper 另加環境預設及縮窄限制，已修為驗證後完整原 Env 原樣傳遞，與兩端的 64 entries／每項 4096 bytes 一致。這些均未編譯、未執行，不是實際 SFTP 或權限接受。

通知 `scope-retire-v4` 已與 App 原 capsule 接線：實際 App ACK 先於 helper ACK，完整成功後才清除 active highwater。Listener 的 `listener-success-audit` 與 Service `origin-success-retirement-increment` 用同一原 ticket、原 join／cleanup／business 結果及封閉 peer 集合回收成功歷史；原活連線 tombstone 保留到真正 disconnect。另以 `origin-register-at-begin-increment` 將登記從 hello 延後至 begin，原 Agent 確認 begin 後才 connect，避免正常 hello／status 在未上傳時累積 Listener 的 64 筆歷史限制。失敗與 UNKNOWN 責任保留。

`go-audit/step-32-capability-caller-closure` 修正 Bridge／Notification／CheckPlatformShell 三個固定拒絕的普通入口，來源差異與 pins 已接受；但**七 effect caller 有接線，不等於完整配置可到達**。後續向核心建構入口追查，確認舊 admission 仍整體拒絕 TUN／Bridge／多種 endpoint，且 capability 錯誤轉 false 可能使上游選原生 fallback。原 Go writer 正補限定 protected marker 與 TUN／Bridge 普通選路，維持拒絕未有等價 producer 的配置。

新確認的必要缺口是 HTTP／mixed listener 的 `set_system_proxy`：pinned listener 直接經 settings 執行系統代理，含 default NIC 變更及 mixed SOCKS；現有 TUN HTTPProxy 不能等價替代。原 Origin writer 先制定復用 SC B/A/C/R 的最小 listener owner 接線，尚未完成。Tailscale 的 host-key fallback 會吞平台拒絕並嘗試讀取／生成私鑰；目前由整個 endpoint 的 preconstructor 拒絕阻止，不能把檔案存取拒絕當作記憶體 key 生成已被阻止。此受保護拒絕及其他未有 producer 的 endpoint 保持，必要功能缺口不移出清單。

Bridge 真正 PF／forwarding／egress／恢復仍在實作；手工 PF ABI 只可使用已核實版本，需在第一個 mutation 前於產品來源作相容性守門，實際 OS／ABI 相容仍未驗證。四個原 Astra T1 分工、child0、單 writer 與 source-only 限制保持；本節是來源進度，下一次實際每小時回顧仍為18:59 +08。非 Git，事前備份 `revision-199/README-before-source-pipeline-10.md`；沒有新增測試、產品／helper啟動、網路變更、簽署或正式 App 整合。

#### B5 實際每小時方向回顧（2026-10-16 18:59 +08）

本次已重讀主方案7.1c／7.1e、revision61成本回顧及最新交付，原 `automation` 經App view及設定讀回仍為同T0的ACTIVE每小時排程，沒有重建。四個原Astra T1均在執行、child0、T0+4；工具指定與接受的Astra／medium沿用，actual-serving仍UNKNOWN。

相較17:59，新增的必要來源接線包括通知App producer與scope退休、live／cold原生命週期、Requester降權child／stream／wait／signal，以及原Listener成功歷史回收。Go `step-33-protected-entry-selection` 已全文審查並核對pins：TUN／Bridge選路需原protected marker，不會因capability失敗轉入raw fallback。Requester `failure-raw-v3`／`undurable-raw-v4` 已來源接受，首次未落盤的raw進展仍由原owner保留，不能因後續清理覆蓋而消失。以上只支持隔離來源接線，沒有新增可用App或runtime通過。

HTTP／mixed `set_system_proxy` 正沿原SC owner補完整caller，17欄source加bound四欄由三端固定。Swift `listener-shared-network-increment` 的309行差異、八組frozen/live pins及四個前後連續性已核對：只選目前預設網卡的唯一服務，保留PAC／例外與其他值；TUN與listener共用原serviceProxy占用，actual restore＋durable retired＋完整completion送出後才釋放。這只證明helper送出，並非worker已收到。Origin三檔剛交固定來源、Go caller仍在最後來源覆核，尚未宣告整體完成。

Bridge producer與Swift接線已有來源，T0已讀Swift完整來源及484行接線差異；仍有具體缺口正在修正：journal跨entry重複完整raw歷史可能耗盡4MiB、forwarding保留外部C缺獨立R回讀，以及gateway的RIB篩選不能直接取代原native RTM_GET語義。採同原Record唯一raw stream及cleanup容量預留，不新增sidecar／泛用框架，也不靠調大cap或丟原B/A/C/R解決。這些是阻擋正常更新／恢復的來源缺陷，未列為已接受完整Bridge。

方向結論：維持必要功能實作優先；主要成本與風險在三端caller／producer等價接線，下一個可觀察交付是listener全鏈與Bridge恢復來源閉合。未有producer的redirect、Tor、endpoint／憑證／namespace及隱式資產路徑仍須逐項保留，不以固定拒絕算完成；pinned非Linux TProxy原本回`os.ErrInvalid`，不可混成macOS已支援能力。所有編譯、測試、產品／helper、網路、簽署及合入App仍未執行；原B停止原件、C23 FAIL、GUI／C HOLD與P6/P7保持。非Git，事前備份 `revision-199/README-before-source-pipeline-11.md`；下一次實際方向回顧預定19:59 +08。

#### B5 Listener caller 與實際 kernel 欄位修正（19:10 後來源進度）

Go `step-34-listener-system-proxy` r2的完整633行差異、15組live／frozen pins及關閉callback微修已完成來源審查；與既有Swift共享SC owner、Origin source expectation接線。已入場但等待鎖的callback遇Close時只排空，不新增虛假失敗；原第一原因與真清理錯誤保持。此為隔離來源接線，未編譯／未測。

官方固定Apple `xnu-12377.1.9`原文反證了先前remote stat假設：`socket_info.c`不填`soi_stat`，Go真local fstat不能與該零欄位全等比較。Listener `stat-r2`及TUN `tun-stat-r1`已修為實得kernel socket object／完整socket語義核對，保留原worker barrier、前後讀回與原local identity；三組增量全文及before／checkpoint／live連續性已核對。原global IPv6＋BindInterface疑慮未獲支持，不作猜測修補；非embedded scoped IPv6資料不可觀察時仍拒絕，實機相容UNKNOWN。官方六檔及精確行號保存在`listener-proxy-source-audit/stat-r2/official`。

TUN `tun-absence-r2`另修正完整absence被Swift無條件name／unit比較拒絕的來源缺陷：proof明示原query target，raw空值不補成觀察值；present／absent分別核對實得欄位，兩份完整inventory及route前後proof保持。Bridge同類socket／pipe投影正在原writer限定範圍修正，尚未接受整包。

Bridge容量預審再發現JSONEncoder預設escape斜線，單算base64長度並非最壞上界。採原Ledger Record私有不escape斜線的編碼，舊精確canonical僅供既有記錄讀取相容，公開NativeWire／wire及receipt-prefix digest保持。原Record唯一raw stream、owner cleanup預留及封套消耗仍待凍結審查；任意長錯誤完整保留於原owner未落盤欄位，超容量明列durability UNKNOWN，不冒稱disk I/O失敗或全錯誤可持久。所有runtime、測試、編譯、簽署及正式App合入均未執行；下一次實際每小時回顧仍為19:59 +08。

#### B5 本批來源凍結與實際方向回顧（2026-10-17 08:33 +08）

本次工具時鐘為00:33:33 UTC。已重新核對主方案7.1c／7.1e、revision61成本回顧及原automation；排程仍ACTIVE／HOURLY／原T0，沒有重建。前一筆實際回顧為10月16日18:59；中間未發生的每小時檢查不補記。四個原Astra T1已交付並停止寫入，child0；指定及工具接受的Astra／medium保持，actual serving UNKNOWN。本批是隔離來源成果，尚未形成可用App或完整P3／v3完成。

Bridge [review-2](../../.build/full-v3-platform-5-source-only-1/bridge-effect-audit/review-2/HANDOFF.md)三檔及相對review-1的完整增量已審查，frozen／live及固定官方來源pins相符。實際producer包含原utun、PF child anchor、forwarding lease、egress gateway query、routes與原owner恢復。新修正涵蓋remote socket／pipe實得欄位、forwarding獨立R回讀、原RTM_GET匹配ESRCH、PF commit不明保留，以及精確relative wildcard配對。原PF main hook其他default欄的相容性仍UNKNOWN；手工ABI只允許已核實的XNU版本，沒有實機相容證據。

Ledger [capacity增量](../../.build/full-v3-platform-5-source-only-1/swift-audit/bridge-journal-capacity-increment/HANDOFF.md)465行、[r2](../../.build/full-v3-platform-5-source-only-1/swift-audit/bridge-journal-capacity-increment/r2/HANDOFF.md)及[r3](../../.build/full-v3-platform-5-source-only-1/swift-audit/bridge-journal-capacity-increment/r3/HANDOFF.md)均已全文審查及核對前後連續性。最終SHA為`4d45465c2e5c2f07ee7161a43ae5fc6d42c60ce49adfb1983117c5efac7f62a9`。同一Record只保存一份完整append-only raw stream，各entry綁定前綴；4MiB讀寫上限、各原owner的cleanup預留／消耗／釋放及私有JSON編碼一致。close失敗外層封套使用自己的原預留；已持久化相同transport failure狀態不徒增sequence。任意過大Error及首次transport failure新增內容仍可能容量UNKNOWN，完整原錯誤／未落盤進展保持，不能宣稱所有錯誤均可持久化。inert proof僅代表原owner尚未進入producer，不能變成新的effect權限。

Go [step-35-openvpn-userspace](../../.build/full-v3-platform-5-source-only-1/go-audit/step-35-openvpn-userspace/HANDOFF.md)四檔已來源審查，Source34前後銜接與八份live／checkpoint核對一致。僅在原ProtectedTrust、兩個原build feature與不含key／未接線path producer時放行OpenVPN client userspace；完整native options保留。fingerprint-only的原生早退可用；CA加insecure會產生synthetic RSA key，仍在constructor前拒絕。這不是完整OpenVPN endpoint支援。

本批功能來源清單如下；「已接」一律指隔離源碼，全部仍未編譯、未測，且未合入App：

| 範圍 | 已接線的來源行為 | 直接證據／實作限制 |
|---|---|---|
| 可信入場與生命週期 | 原App／Agent來源、fd4／fd5／fd6、protected worker、live／cold兩slot、原child wait／reader／FD責任與成功scope回收 | 沿既有origin／material／Swift各增量；重啟後非本parent的absence不冒充own-wait，UNKNOWN保持。 |
| 素材與輸出 | 原public material held-FD、完整目錄consumer、明確log／cache leaf授權及managed bbolt | 明確path鏈已接；隱式cache.db仍缺default provenance與exact leaf授權，見下段。 |
| Network／TUN | 完整46欄options、原route／SC B/A/C/R、原kernel observer、first-close與absence | `step-20-tun-caller`、`network-owner-audit/review-4`、`listener-proxy-source-audit/tun-absence-r2`；實際接管／恢復未驗。 |
| HTTP proxy／DNS | 原proxy options、啟用／停用及完整回讀；固定DNS child與原wait／join | `step-21-proxy-caller`、`step-22-proxy-once`、`dns-producer-audit/review-2`；非空MatchDomain仍被拒絕，未列為完整支援。 |
| Notification | 普通caller至認證App的UN producer、使用者click、cancel absence／callback／ACK與scope退休 | `notification-app-audit/checkpoint-3`、`notification-channel-audit/scope-retire-v4`；真通知與GUI待驗。 |
| Bridge | protected caller、原descriptor兩階段ACK、packet adapter、egress sync、PF／forwarding／route恢復及容量責任 | `step-30-bridge-functional-slice`、Bridge review-2及Ledger r3；上述PF／容量限制保持。 |
| Requester SFTP | 固定降權child、完整原Env、stream、once-wait、13 signals、first-close與retire | `step-31-requester-functional-slice`、`requester-owner-audit/undurable-raw-v4`；Tailscale endpoint未入場，因此其普通產品入口仍不可達，不能只列欠測。 |
| Listener system proxy | HTTP／mixed set_system_proxy、原listener source、default NIC切換、共享SC占用及restore／callback join | `step-34-listener-system-proxy` r2、`listener-proxy-source-audit/stat-r2`、`listener-shared-network-increment`；不可觀測IPv6 scope維持拒絕。 |

**仍缺實作或受邊界限制的必要能力不移出清單。** redirect需要原TCP tuple對應的受控PF lookup producer；Tor需要明確executable／child／state責任；Tailscale、WireGuard、OpenVPN server／system及key分支、OpenConnect與憑證provider仍有未接線或私鑰／任意檔案producer問題。pinned非LinuxTProxy及network namespace本身不支援，分列平台界線，不混作已支援Mac功能。固定拒絕只能保持邊界，不能代替功能完成。

隱式cache.db的唯讀追查確認：原cache caller會把缺省／空path轉成cache.db，但現有`confirmDataOutput`、`NativeRuntimeResources.verifySource`、`NativeBrokerOutputProof.verifyOriginal`及Go claims要求原source token、nativePath和明確leaf授權一致。workDirectory只證明基準目錄，不能授權任意新檔。支援缺省形式需要「原source缺省→固定版本default→caller確認exact leaf」的新出處表達與跨端接線；不能由manager猜cwd、補alias或借其他output授權。現有proof未涵蓋此語義，須先判定能否只改私有表達並保留公開契約；尚未實作，顯式path既有來源保持。

方向決策：本批既定七effect與直接caller接線已封存，停止重複hash／來源掃描和新增驗證框架。兩個原T1接續只讀implicit cache與redirect的最小來源鏈／契約界線，先區分可在既有私有接線完成的部分與確實需要公開契約或原設計外producer的部分，不先假設必須另批，也不以泛用authority繞過。不將本批清單稱為「全部功能已開發完成」，尚未進入集中測試。原B停止原件、C23隱式簽署邊界FAIL、GUI／C HOLD及P6人工簽署／P7實機保持。本批全部編譯、parser／formatter、測試、產品／helper啟動、系統網路、簽署與合入App均未執行。專案非Git，沒有初始化或commit；本節事前備份為`revision-199/README-before-source-pipeline-13.md`，保存後讀回。每小時回顧維持原排程，有實質變更才提醒。

**08:44後限定接線決策**：T0直接核對Client，確認SourceBundle經本B5新增的獨立private source channel傳送，包含原snapshotID、完整raw digest及雙nonce；並非往既有NativeDocumentXPC控制payload新增欄。因此implicit cache可在此次隔離來源批准內補私有v2，不需先改公開方法或NativeDocument持久化格式。四個原T1續作：Materials負責獨立default authorization／held output／proof，General負責Bundle／Codec／Builder／VerifiedSnapshot，Origin負責App臨時確認與原lease退場，Go負責獨立default claims及managed cache接線；相同路徑單writer。原Bridge／Ledger凍結保持。

固定契約為無default維持精確v1，有default才用閉集v2；原base identity加default授權陣列digest形成private composite identity，順序固定source→effective。保留原source/effective bytes與缺省／null／空字串的原切片，cache.db只標固定核心規則的結果，不偽造原lexeme、不放進舊explicit resource vector。caller另行確認exact leaf／parent，App只暫存並處理原revocation；busy／live／UNKNOWN不偷偷替換或自動停止。新增資料頁hook只從最新A複製NativeDocumentsPage一檔，保留其既有內容，不以根目錄舊Data檔覆蓋A修復。General的exact-source-lease 42行增量已來源審查：apply及rollback傳原snapshotID，禁止在相同descriptor／bytes中挑另一筆授權。Go已找到UnmarshalContext去註解的反證，改由未修改raw定位原切片，原誤判保留。此增量仍開發中，未編譯／未測。redirect需要專用固定PF original-destination lookup operation，不能硬塞現有network設定語義；目前只完成限定設計，尚未實作。


#### B5 原生預設 cache.db 接線來源接受（2026-10-17）

此批補齊先前清單中的 implicit cache provenance／exact leaf 缺口，仍是隔離來源、未編譯／未測／未合入。T0已全文審查[Materials五檔](../../.build/full-v3-platform-5-source-only-1/default-cache-audit/HANDOFF.md)、[SourceBundle等四檔](../../.build/full-v3-platform-5-source-only-1/swift-audit/default-output-source-bundle-increment/HANDOFF.md)與[r2順序修正](../../.build/full-v3-platform-5-source-only-1/swift-audit/default-output-source-bundle-increment/r2/HANDOFF.md)、[Go Source36 r2](../../.build/full-v3-platform-5-source-only-1/go-audit/step-36-implicit-cache-default/HANDOFF.md)、[App r2](../../.build/full-v3-platform-5-source-only-1/default-cache-app-audit/SOURCE-REVIEW-r2.md)，核對各live／frozen pins、General前後鏈及App r1重建副本與原凍結pin相符。接受層級為SOURCE REVIEWED，不能據此推定編譯、按鈕操作、原lease、FD或cache runtime已通過。

缺省／null／空字串各自保留原source/effective JSONC三態與原切片。獨立NativeDefaultOutputAuthorization綁原base identity、document、兩側digest、definitions／composition／core／policy／profile、明選工作目錄及確切cache.db leaf／parent／既有身分；不偽造originalLexeme、不加入舊explicit resource vector、不改原配置或持久化metadata。無default使用原v1封套；非空default才用閉集private v2及source→effective固定順序的composite identity。Swift重算原base identity並全量驗證，Go另外核對原bytes／scope／held metadata；Go未持有App base／definitions原資料，沒有宣稱獨立完成那兩項驗證。原明確path行為與managed bbolt owner保留。

App資料頁新增明確的確切檔案確認，grant只存記憶體。來源／工作目錄／核心／文件變更會失效；非同步準備以epoch、editor、generation及composite identity阻擋過期發布。更換／主動撤回前核對原query與checked lease的exact release；busy／UNKNOWN保留責任與原request。T0直接核對Client原session／operation驗證及RuntimeOwner真正stop／retire來源；App r2只在原stop/shutdown的正面回覆與childrenJoined後清除未知狀態。既有一般release容許busy的語義仍保留並明列，不能冒充此次strict retire。新增頁面以最新A為基底且只加一行hook，A原有data／restore修復保持。能力限定原development trust／darwin-protected-v1；不宣稱localAdhocOrdinary可用。

Go最初把RawMessage當作原JSONC切片的假設已被pinned decoder去註解行為推翻，拒用原件保存在Source36；最終從原bytes定位閉集成員，先沿既有strict decode檢查語法／重複鍵，再比原slice。大小寫alias在constructor之前拒絕。這些都是來源審查結論，尚未執行parser／fixture。原Bridge review2、Ledger r3、七effect及過往FAIL／UNKNOWN凍結不變。

下一缺口redirect仍在限定來源設計，尚未實作。已確認公開platform.Method／Scope／Actors／fd3／XPC可保持，但要新增專用private broker operation，不能借network.observe。PF的O_RDONLY查詢仍要求root；需要原listener、accepted connection完整tuple及原worker觀察、專用character FD first-close與有界journal責任。T0直接讀固定XNU後發現PF_OUT的結果按state.af_gwy複製，卻不更新輸入pnl.af；因此不能用輸入IPv4或上游忽略此差異的做法當作結果family證明。原T1只讀釐清最小可證明方案，未先寫producer。其他尚缺功能與私鑰／公開API／schema／系統權限邊界保持，不把未完成項移出分母，也未開始測試支線。

本節事前備份為revision-199/README-before-source-pipeline-14.md。僅保存必要交接及讀回，不新增平行驗收框架。全部編譯、typecheck、formatter、parser執行、測試、產品／helper、PF／網路操作、簽署與合入均未執行；非Git且未初始化／commit。

#### 2026-10-17 功能優先與程式碼精簡更新

使用者更新持續目標，加入查找並清除不合理／過度設計的冗餘程式碼；主方案7.1e第8項與專案規則已同步。仍由原四個Astra T1分包，T0管理與針對性審查、child0；不另建代理／測試框架，不清歷史證據。Origin在最新A只獲准精簡`NativeAppData.chooseBackupPath`重複的panel等待與來源核對，保留兩種panel設定、取消、時序與restore成功清密碼差異；尚待交付。Go移除已被統一alias guard涵蓋的重複endpoint type檢查；General精簡同步Bool並核算redirect容量，均隨原包審查，不砍獨立信任及回收責任。

新增來源成果：[Go Source37](../../.build/full-v3-platform-5-source-only-1/go-audit/step-37-openconnect-f5-userspace/HANDOFF.md)與[Source38](../../.build/full-v3-platform-5-source-only-1/go-audit/step-38-producer-field-aliases/HANDOFF.md)已全文審查及核對checkpoint／live／before鏈。前者只開放原ProtectedTrust＋build features下不含受限producer的OpenConnect F5 userspace；AnyConnect內建host scan可讀伺服器指定本機檔案，仍拒絕。後者修正native case-fold解碼可繞過原exact map欄位的缺陷；Source35原SOURCE REVIEWED及後來發現的旁路均保留，不改稱原版安全。這不是完整OpenConnect／OpenVPN支援。

Redirect已從限定設計進入原批准內的私有來源實作。[Origin r1](../../.build/full-v3-platform-5-source-only-1/redirect-source-audit/HANDOFF-r1.md)與[C r2](../../.build/full-v3-platform-5-source-only-1/redirect-lookup-audit/checkpoint-2/HANDOFF.md)已來源審查及核對pins。固定完整snapshot必須小於4097筆且唯一TCP PF_OUT key，再以原state ID／creatorid重讀穩定欄及雙AF；destination採實得af_gwy，不使用NATLOOK fallback。原worker／socket前後觀察、固定XNU版本守門、character FD first-close與原錯誤保持；不宣稱跨ioctl原子性或kernel accepted-parent關係。C receipt手算7832 bytes、cap仍8192，靜態斷言尚未編譯。Go caller與Swift ledger／exact ACK仍在實作，整鏈未完成；negative完整保存及下一scope覆寫前的限定archive正在接線，不另建泛用歷史框架。

MatchDomain唯讀研究已改正先前過廣說法：Apple `configd-1405.100.8` commit `585b7f2fca293f4642d21d15c5daf187f63c4796`來源有supplemental proxy機制；但primary服務的合併Proxies同時進入default/global，scoped copy亦移除domain keys。向現有Setup service加SupplementalMatchDomains不能證明只代理指定網域，非匹配流量仍可能取得新global proxy；現有owner的Setup B/A/C/R不等於effective配置證明。替代的supplemental-only發布位置及owner尚未完成，不移除必要缺口。官方來源為[Setup／State合併](https://github.com/apple-oss-distributions/configd/blob/585b7f2fca293f4642d21d15c5daf187f63c4796/Plugins/IPMonitor/ip_plugin.c#L5108)、[default／supplemental組裝](https://github.com/apple-oss-distributions/configd/blob/585b7f2fca293f4642d21d15c5daf187f63c4796/Plugins/IPMonitor/proxy-configuration.c#L639)、[匹配與fallback](https://github.com/apple-oss-distributions/configd/blob/585b7f2fca293f4642d21d15c5daf187f63c4796/SystemConfiguration.fproj/SCProxies.c#L615)；尚非目前OS runtime證據。

本節為需求及來源進度更新，非新增整點回顧或產品通過。上一筆實際每小時回顧08:33，原automation仍ACTIVE／HOURLY／同T0。全部B5編譯、測試、產品／helper、PF／網路、簽署與合入App仍未執行；B SYSTEM STOP、C23 FAIL及GUI／C HOLD保持。事前備份為revision-199的`README-before-source-pipeline-15.md`、`AGENTS-before-cleanup-goal-20261017.md`、`plan-before-cleanup-goal-20261017.md`；非Git，沒有初始化或commit。


#### B5 實際每小時方向回顧（2026-10-17 09:33 +08）

本次工具時鐘01:33:17 UTC；上一筆實際回顧08:33。已重讀主方案7.1c／7.1e及revision61成本回顧，核對原automation仍ACTIVE／HOURLY／同T0，未新增排程。沿用原四個Astra／medium T1，child0；Origin新source已交付，General／Materials／Go續同一MatchDomain包，T0管理及針對性審查，actual serving仍UNKNOWN。完整P1–P7／R01–R13沒有縮小；本小時沒有新可用App、編譯或測試通過。

相較08:33，已完成來源審查的必要接線包括前節隱式cache exact-leaf授權、Source37受限OpenConnect F5 userspace／Source38 alias修正，以及本節Redirect原caller→helper→PF查詢→完整ACK。[Go Source39](../../.build/full-v3-platform-5-source-only-1/go-audit/step-39-redirect-caller/HANDOFF.md)13份live／checkpoint及前後鏈已核對；[Swift r1](../../.build/full-v3-platform-5-source-only-1/swift-audit/redirect-pf-lookup-increment/HANDOFF.md)八檔與[r2](../../.build/full-v3-platform-5-source-only-1/swift-audit/redirect-pf-lookup-increment/r2/HANDOFF.md)兩檔增量已直接審查。r2保存實際讀到的原journal bytes作no-replace archive，並將原inert C owner釋放移至ACK完整保存／回收前；釋放失敗保持sticky UNKNOWN、原query／ACK及次要錯誤，不允許乾淨scope退休。r1兩個來源缺口與原件保留。最終Ledger SHA為 `9b0364625979e7fc1d72056f51ab891fa5c822a008d0a5c890c647e1f035c635`；4MiB共同journal、各owner獨立預留及完整負例保存不變。以上均為未編譯／未測／未合入App的隔離來源。

實際精簡成果：最新A的 `NativeAppData.chooseBackupPath` 已合併兩種panel共用的等待／來源核對，保留設定、取消與restore成功清密碼差異；最終SHA `4130c71bbedaebcaebce6433c31075ed51b5b54724c5fda76ec68512ed255697` 及原caller／18行差異已審查，證據位於 `full-v3-automation-1/audit/A-data-panel-simplification-1`。Source39移除已被統一guard覆蓋的endpoint type檢查，Redirect owner省去重複狀態；Source40復用同一次獨立native decode供Redirect與TUN。未刪實體檔案、歷史證據、必要信任觀察或回收責任。

MatchDomain已找到固定Apple來源支持的State-only temporary Proxies路徑：沒有IP／InterfaceName的私有service可進supplemental，同時避開primary/default/scoped；不能改用現有Setup service。實際來源依[Apple get_proxies_changes](https://github.com/apple-oss-distributions/configd/blob/585b7f2fca293f4642d21d15c5daf187f63c4796/Plugins/IPMonitor/ip_plugin.c#L5108)、[session ownership cleanup](https://github.com/apple-oss-distributions/configd/blob/585b7f2fca293f4642d21d15c5daf187f63c4796/configd.tproj/_configclose.c#L111)及[外部更新解除ownership](https://github.com/apple-oss-distributions/configd/blob/585b7f2fca293f4642d21d15c5daf187f63c4796/configd.tproj/_configset.c#L128)，不是目前OS實測。[Origin source r2](../../.build/full-v3-platform-5-source-only-1/match-domain-source-audit/HANDOFF-r2.md)與[Go Source40 r2](../../.build/full-v3-platform-5-source-only-1/go-audit/step-40-match-domain-constructor/r2/HANDOFF.md)已來源審查／核對pins。Source40 r1曾把disabled但有match_domain的設定誤接新capsule，已拒絕並修為只有Enabled且非空MatchDomain才走專用入口；disabled仍走既有還原流程。現狀是PARTIAL_CALLER_SOURCE，wire仍明確拒絕，不能算功能完成。

下一個交付固定為MatchDomain的private `proxy.matchDomain` prepare／perform／retire三phase、原helper派生key、唯一temporary writer／獨立observer、完整B/A/C/R與原session收尾。取消沒有必要的額外observe phase與重複snapshot getter，不新增泛用框架或產品inventory。General只把新增來源列入既有HANDOFF，不能為清單修改無關資料carrier。候選2MiB預留／1MiB durable raw界線須有實際封套推導；SC完整值本身無固定byte上界，超界仍保留原值與UNKNOWN，不能阻止原session收尾或宣稱所有資料可持久。空／特殊網域、NE語義等價與effective匹配尚未完成，不無聲trim、去重或改成global。

Tor仍缺專用非root executable／child／state／control producer；bine的部分child遺失、300ms wait與event-reader join缺陷已唯讀定位，尚未實作，不將固定拒絕計入完成。未接線endpoint／key／憑證等必要能力與平台不支援項保持前節分類；私鑰、公開API、schema、B原SYSTEM STOP、C23 FAIL及GUI／C HOLD不變。下一次實際回顧預定10:33 +08。事前備份 `revision-199/README-before-source-pipeline-16.md`；非Git，沒有初始化或commit。

保存回顧的首個文字輔助命令在解析自身來源時回傳 Non-UTF-8 SyntaxError，未執行寫入；改用ASCII承載文字後保存並讀回。此為文件輔助錯誤，非產品parser／編譯結果。

#### B5 MatchDomain 普通網域來源接線接受（2026-10-17 09:46 +08）

本節是功能來源交接，不另算每小時回顧；上一筆實際回顧仍為09:33，下一筆10:33。原四個Astra T1／child0與既有容量保留，T0統一來源審查，actual serving UNKNOWN。MatchDomain已由原TUN constructor/source接到private `proxy.matchDomain` prepare／perform／retire、helper原派生key、temporary writer、獨立observer、完整B/A/C/R與original cleanup；接受層級僅SOURCE REVIEWED，未編譯／未測／未合入App。

T0已全文審查[Swift七檔整合](../../.build/full-v3-platform-5-source-only-1/swift-audit/match-domain-increment/HANDOFF.md)，含545行Ledger增量，核對七份live／frozen及八份before pins、Ledger接續Redirect r2；SourceBundle未改。最終Ledger SHA `0cbca1d19274c70e47ad20c3117f8cb507776943c0a9f5222706495824770049`。原4MiB共同journal保留Bridge／Redirect額度；MatchDomain每原owner預留2MiB，單完整raw stream上限1MiB／256筆，已界定正常封套的保守來源推導1,641,558 bytes。任意大SC值與Error仍可能無法持久化；原完整值及UNKNOWN保留，durability失敗不撤銷僅釋放原session的local cleanup authority。clean terminal scope有MatchDomain raw時沿用原bytes／no-replace archive。

[Materials三份來源](../../.build/full-v3-platform-5-source-only-1/match-domain-proxy-audit/HANDOFF.md)及六份固定Apple來源pins已讀回／核對。C SHA `54476abca529ce0484d7c2f86a5f7eea13228ea971038aedb1e8b9dbf9dae9c4`，Swift owner SHA `a80f9166a2700037226fd4cd641d7f8d61fb2075e0d919ecdba331b0863f1333`。T0指出並由原writer修正兩條漏收尾路徑：clock失敗不能跳過writer release，R未收斂不能跳過observer close；join／完整R缺失仍UNKNOWN，不把CFRelease當server ACK。完整effective比對保留default／scoped／services／未知欄及原supplemental相對順序；原有重疊domain預拒，不以只找到一項宣稱新endpoint勝出。

[Go Source41 r2](../../.build/full-v3-platform-5-source-only-1/go-audit/step-41-match-domain-caller/r2/HANDOFF.md)四份final live／checkpoint、四份r1前後鏈及Source39／40 before直接核對一致。原process-local Client owner檢查完整source、衍生key、phase、grant、觀察與嚴格增加的snapshot count；prepare可直接retire，apply／close一次，pending不另發猜測cleanup。r1的frame／invocation大小邊界差異及重複business error包裝已保留並在r2修正，原錯誤和cleanup各保持，未建立broker owner的早期錯誤不遺失。最終private wire SHA `77b2912b37cb84f774b9f98fa994376d18d7f4283742f8fafe2affb2959fa622`，capsule SHA `79b8eb4d2c8c48f98225224bf2d89b27034c21fece0c133c5822e8930a9f7049`。

此候選只接普通非空ASCII DNS suffix，保留大小寫、順序與重複；前後點／空元素／特殊形式／Unicode等價仍未完成。固定Apple `_SC_trimDomain` 會去首尾點，空結果不再是supplemental，可擴大作用域；不能透過自行trim/filter把限制藏掉。NE公開suffix契約不等於完整matcher黑箱證明；真temporary session、effective matching及系統恢復仍UNVERIFIED。

下一個ready功能為Source42：在Source37完整key／path／wrapper／system／trust／legacy-crypto guards不變下，擴充OpenConnect userspace explicit flavor至Fortinet／Pulse／NC／GP。Origin最初以GP／NC唯讀介面資訊為由建議新producer或強制machine identification=false，經T0要求核對既定設計與完整來源後撤回；這是額外保守推論，並非已有禁令。GP built-in HIP只讀介面／既有hostname／runtime/time，NC的空path certificate只解析inline公開CERTIFICATE，不因此新增通用授權框架；產品未來可能按原生流程向VPN gateway提供這些資訊，本輪未查詢或傳送。AnyConnect的server-driven任意path掃描仍保持拒絕。Materials另以唯讀方式確認公開CA／certificate path能否重用既有held-FD reader；尚未授權其實作，不涉及私鑰或真實資料。

完整必要功能尚未全數實作，因此未進入清單完成後的測試階段。Tor、其他endpoint／key／憑證分支、完整MatchDomain語義及既有STOP／HOLD繼續列為缺口，不移出分母。無實體檔案刪除、編譯、parser／formatter、測試、產品／helper啟動、OS查詢、系統網路／簽署或合入；非Git未初始化／commit。事前備份為revision-199/README-before-source-pipeline-17.md，保存後全文增量與原前綴已讀回核對。


#### B5 公開憑證路徑來源接線（2026-10-17 09:57 +08）

此為來源交接更新，非每小時回顧；上次實際回顧09:33、下一次10:33保持。Go [Source42](../../.build/full-v3-platform-5-source-only-1/go-audit/step-42-openconnect-userspace-flavors/HANDOFF.md)四檔已來源接受，explicit OpenConnect userspace flavor為f5／fortinet／pulse／nc／gp；AnyConnect與default仍受server-driven任意path producer限制。原system／key／wrapper／trust／legacy-crypto guards保持。

[OpenConnect公開材料三檔](../../.build/full-v3-platform-5-source-only-1/openconnect-public-material-audit/HANDOFF.md)、[OpenVPN公開材料兩檔](../../.build/full-v3-platform-5-source-only-1/openvpn-public-material-audit/HANDOFF.md)及[Go Source43兩檔](../../.build/full-v3-platform-5-source-only-1/go-audit/step-43-public-certificate-paths/HANDOFF.md)均已由T0全文審查新差異與private loader，核對final／checkpoint及before lineage。公開CA／client／MCA／TNCC certificate paths經原context接至既有held-FD reader；開檔前要求原managed marker、close與failure-record介面，原讀取時點、IsSet、空檔語義及read／close錯誤保持。非managed原生路徑保持，不新增公開Material欄位、policy、broker或泛用框架。Source43把OpenVPN CA path納入caPresent，保留insecure＋CA會觸及synthetic RSA key的拒絕；certificate-only仍由原生配對檢查拒絕，不能稱mTLS完成。全部key／secret／wrapper與CRL限制保留。

這些新檔位於B5根dependency-overlays；所依賴的既有filemanager位於staging/dependency-overlays，SHA為46b9b14d074c2c9e9a2463376db779235a66655752714aa47267e42353380b7f。兩者都是待整合來源，go.mod仍指舊corrected依賴；前一份研究所稱完整鏈只表示隔離來源可接，不表示已載入產品。OC第一次編輯因新副本沿用0444模式失敗、讀回未變；原writer只調整本輪新overlay副本後完成，原件及失敗記錄保持。未讀取實際憑證或私鑰。

下一個有界研究是OpenVPN公開CRL的stat／read接線；其他endpoint／憑證producer由原Go T1釐清是否尚有不碰保護邊界的實作包。Tor唯讀設計確認Creator只能包child，不能涵蓋state／torrc／control-cookie及event-reader責任；fixed SFTP slot不可擴成任意exec。第一個未決前置是精確Tor daemon版本與完整啟動輸入／state效果契約；普通client是否涉及受限持久私鑰仍UNKNOWN，未建立inert框架或放行admission。原partial-start遺失、300ms wait及reader-join缺陷保留，尚未修復。

原四個Astra／medium T1、child0、單writer及actual serving UNKNOWN保持。必要功能仍未全數實作，未進入測試；全部B5編譯、parser／formatter、測試、產品／helper啟動、OS查詢、系統網路、簽署及合入App未執行。B SYSTEM STOP、C23 FAIL、GUI／C HOLD與私鑰／公開API／schema／使用者資料邊界保持。非Git，沒有初始化或commit；事前備份revision-199/README-before-source-pipeline-18.md，保存後讀回核對增量與原前綴。

#### B5 CRL、快取來源修正與 Dashboard 契約決策（2026-10-17）

新增 SOURCE REVIEWED 成果：

- [OpenVPN CRL 三檔增量](../../.build/full-v3-platform-5-source-only-1/openvpn-public-material-audit/crl-increment/HANDOFF.md)及[Source44](../../.build/full-v3-platform-5-source-only-1/go-audit/step-44-openvpn-crl-path/HANDOFF.md)：原兩處 constructor Stat 與驗證期 CRL ReadFile 經原 context／held-FD owner，保留原 PEM／DER、時間、撤銷及 fingerprint-only 早退語義。未新增 cache／mtime；外部 CRL 變更仍須重新確認。T0 已讀完整差異、核對 before／final／checkpoint；不代表實際 VPN 或撤銷驗證通過。
- [Source45](../../.build/full-v3-platform-5-source-only-1/go-audit/step-45-null-provider-compatibility/HANDOFF.md)：僅使 `acme:null`、`certificate_provider:null` 與缺省一致；全部非 nil 值仍拒絕，不宣稱 provider 能力完成。
- [兩處 managed cache caller 修正](../../.build/full-v3-platform-5-source-only-1/cache-managed-caller-audit/HANDOFF.md)：SSM 在受控分支略過原必失敗的 MkdirAll；CacheFile 略過已開啟／check 後必失敗的 Chown。父目錄已存在、原 UID、精確 leaf 及實得 FD metadata 由既有 proof 獨立驗證，marker 不代替授權。普通分支、實際 write／first-close 與 DB 邏輯／schema 保持。T0 已核對兩份差異、原 proof 及前後 pins；舊 SOURCE REVIEWED 版本仍保存這兩個缺陷，不回填為曾可運行。

**Dashboard 首次下載／運行中更新仍缺實作，不能只新增 SourceBundle 欄位。** 現有 API／Clash 靜態目錄服務已接；原動態流程涉及 staging、子路徑、`.etag`、發布及舊版本責任。候選設計採專用 root-update 確認、nonroot Agent fd6 transaction、封閉 archive manifest、獨立核對實際公開 bytes、版本 CAS／原 owner 恢復與 reader join；API 整樹與 Clash 保留未命中檔案的原生語義分別維持，不建立通用 filesystem RPC。

已直接核對舊 descriptor 契約：根目錄 `NativeRuntimeResources.swift:37` 要求每個 publicDirectory 有完整 snapshot；`Identity.swift:69` 會核對實際資產。B5 `Client.swift:267–283` 先送舊 snapshot 再送獨立 source；`NativeRuntimeOwner.swift:916–930` 在 seal 驗證後才建立 Lease／source receiver。後續 `lease(_:)`、check／apply／rollback 仍依同一舊 descriptor。故 absent／mutable root 無法用舊 asset 充數，也不能以略過驗證的 wrapper 宣稱相容。

待批准的最小契約擴充：新增獨立版本化 dashboard descriptor／source admission、明確區分的新 Lease 驗證；讓 check／apply／rollback 與回執辨識新版資源版本責任。舊 descriptor／舊分支保持原接受條件；不改公開 Swift XPC 方法簽名或 DB schema。但這仍改變既有控制輸入／回執語義，須先取得涵蓋此差異的批准，不能因型別是 package／private 就自認豁免。此處只完成可覆核設計，沒有實作新版入口。若不擴充，停止後下載、重新 snapshot／check 只能提供部分能力，不能冒充同 lease 自動更新。

目前原 T1 並行釐清 P4 Agent 遺失恢復、其餘 admission 與完整 MatchDomain 的真實缺口，沒有啟動測試準備。上次實際每小時回顧09:33、下一次10:33維持；本節不是額外回顧。全部來源仍未編譯／未測／未合入，其他 STOP／HOLD 及保護邊界不變。非Git；事前備份 `revision-199/README-before-source-pipeline-19.md`，保存後讀回核對。

**後續直接批准與派工：** 使用者已對 `call_5976c149d34d49ccbc3c458e3f915f48` 回答「批准上述隔離源碼契約擴充」，解除上述Dashboard限定新分支的等待批准；其他契約及執行限制不擴張。General單writer負責新descriptor／control與receipt辨識／SourceBundle v3／owner check-apply-rollback及OriginUpload、TUNService、OutputProof必要typed接線；Origin負責App runtime／overlays／確認controller及資料頁hook；Materials負責專用root授權／held版本與staging／SourceMaterials／fd6 channel；Go負責NativeCoreWorker及API／Clash sparse overlays。依既有四個Astra／medium handle、child0，先固定 `swift-audit/dashboard-versioned-increment/CONTRACT.md` 的實際介面再並行寫入，T0核定並針對性審查。新增源檔僅在B5；根目錄、A與go.mod不改。沒有dashboard授權時仍維持原v1／v2 source bytes。

T0固定的Dashboard初版限額為實際壓縮輸入64MiB、最終公開tree256MiB、單檔64MiB、10000 entries、深度32、relative UTF-8 4096 bytes並檢實際NAME_MAX；Clash保留內容計入總量。每grant最多保留8個退休版本、退休內容加staging不超過1GiB，達限明確要求使用者處理／重新確認，不自刪。發布採原held parent下的 `renameatx_np`：既有root以RENAME_SWAP保留原版，absent root以RENAME_EXCL；先保存intent，保留實際return／errno及讀回，UNKNOWN只觀察同transaction、不重送。這些是待實作契約及產品限額，不是已觀察到的效果。

另已來源接受[MatchDomain嚴格重疊增量](../../.build/full-v3-platform-5-source-only-1/match-domain-proxy-audit/strict-overlap-increment/HANDOFF.md)：只有嚴格祖先／子域且完整proxy字典相同時放行，原A/R不變；final SHA `35e43a481d0e99e31d04f1c063eb324abad2b6ab4165255e632f8de7b0b8253f`。同domain、不同payload、空／點／Unicode等仍缺支持，不宣稱完整NE等價。P4唯讀核對則確認真正Agent遺失terminal producer及跨重啟persistent not-admitted仍缺實作；原同Agent／正常退役archive路徑已有，B5沒有覆蓋這兩個新責任。剩餘admission盤點沒有找到可只補guard或刪重複分支的ready包，不移除必要拒絕。主方案與AGENTS已同步Dashboard批准；本次事前備份為revision-199的 `*-before-dashboard-contract-20261017.md` 與 `README-before-source-pipeline-20.md`。

#### B5 實際每小時方向回顧（2026-10-17 10:33 +08）

本次於02:33:07 UTC開始，已重讀主方案7.1c／7.1e、revision61成本修正及最新交接；原automation經view及設定核對仍ACTIVE／HOURLY／原T0。相較09:33，新增已接受來源為前節MatchDomain普通網域與有限重疊、OpenConnect五個explicit userspace flavors、公開certificate／CRL paths及兩處managed cache caller修正；都未編譯／未測／未合入App，沒有新增可用App或完整P3通過。完整P1–P7／R01–R13及原FAIL／UNKNOWN保持。

Dashboard已取得限定契約擴充批准，原四個Astra／medium T1按App入口、Transport／Owner、held root／fd6及Go producer並行實作，child0、actual serving UNKNOWN。Go曾回報MODEL_CAPACITY服務錯誤，保留原件並退避後續用原handle，沒有換模型或另開worker。App四檔已有初稿，尚待T0及共同型別收束；其他來源仍在寫入，不能把新增類別或contract視為功能完成。NativeTUNLink兩個settlement路徑窄幅分給Materials單writer，只有原helper／worker退出及channel／notification收尾證據齊備才可完成dashboard operation；Agent本地close不是worker join。

本次管理修正是集中完成一條「普通確認→新版check/apply→首次下載／運行中更新→同lease停止／回執」主流程，避免同時搬入A版本頁的23個未整合相依。完整版本切換／真正Agent遺失與persistent not-admitted仍列必要缺口；App writer只交具體最小整合方案，不新增半接版本頁。發布的expectedVersion是邏輯CAS，不能把fstatat前後核對與rename視為有expected-inode參數的原子CAS；外部namespace競爭須保存原before／return／errno／after，異常時UNKNOWN並保留原物件，不能盲目換回。

精簡工作仍只刪有來源依據的重複分支；本小時沒有新的可覆核大範圍精簡成果，不以授權類別、pins或文件數充數。下一個可觀察交付是四包共同型別凍結、實際API／Clash caller接線及原操作收束的完整來源差異。Tor固定daemon／state契約、其餘key相依、完整MatchDomain語義與App版本恢復依賴保持未完成；不改走測試支線。B5全部編譯、測試、產品／helper、實際下載、OS／網路、簽署及合入App未執行，原B SYSTEM STOP、C23 FAIL、GUI／C HOLD與受保護範圍保持。下一次實際回顧預定11:33 +08。非Git；事前備份revision-199/README-before-source-pipeline-21.md，寫後讀回核對原前綴及增量。

#### Dashboard 用量中斷及停止保全（2026-10-17 11:00 +08 起核對）

四個原Astra T1均以 `You’ve hit your usage limit` 結束，工具給出的恢復文字為 `Oct 22nd, 2026 2:13 PM`，未標時區；沒有自行換算或推定已恢復。工具隨後只列出T0活躍，沒有仍在執行的T1。這是服務限制，不是產品FAIL；未重試、換模型、另開Worker或由T0接管實作。原每小時automation保持ACTIVE，完整目標與Dashboard來源批准未撤銷。

T0已保存並讀回[停止交接與47份來源快照](../../.build/full-v3-platform-5-source-only-1/dashboard-usage-limit-stop-20261017T030044Z/STOP.md)。App r3與Client typed pending／只讀回讀、connection generation授權失效已有中途接線；Materials已有partial-begin逐root進度修正；均未完成四包最終審查。Go v2仍被既有version gate拒絕，API／Clash交易與serving尚未全部接通，不能稱Dashboard功能已實作完成。App HANDOFF的r2 pins已被後續中途來源超越，停止版本以本次source-pins為準，r1／r2原件保持。

本段期間的可核對精簡是移除App重複descriptor sum／forward getters及兩個無caller的未來版本頁入口，直接沿用shared enum；必要回條、錯誤與FD責任保留。下一步待指定Worker可用後依原分工核對停止pins，完成真正caller／型別／收尾，再由T0審查；不把等待期轉成測試準備或擴寫框架。先前已接受來源、完整P1–P7／R01–R13、其餘必要缺口及B／C／GUI邊界保持。非Git；事前備份revision-199/README-before-source-pipeline-22.md，保存後讀回核對。

**11:04–11:05 +08 後續可用狀態：** 即時用量工具回報 `ordinaryUsageAllowed=true`、codex七日window usedPercent=2；此不是Astra專屬限額或actual serving證明。T0先續用原Origin handle，工具受理且權威狀態為running，再沿原分工續用General、Materials、Go；最新list_agents確認T0＋原四T1均running。沒有新建Worker、換模型、擴容或重送任何產品操作。先前用量錯誤及47份停止快照保持原件，不回填為未曾失敗；各writer先核對停止pins再續原未完接線，新限額錯誤仍停止。這次有實際外部狀態變化，工作已恢復，不能繼續稱四T1仍因用量中止；產品功能及來源驗收仍未完成。此為狀態更新，非新增每小時回顧。事前備份revision-199/README-before-source-pipeline-23.md。

#### Dashboard 三個 Swift 工作包來源接受（2026-10-17 11:18 +08）

T0 已接受 [App r3](../../.build/full-v3-platform-5-source-only-1/app-dashboard-audit/HANDOFF.md)、[General handoff-4](../../.build/full-v3-platform-5-source-only-1/swift-audit/dashboard-versioned-increment/general-source-handoff-4/HANDOFF.md)及 [Materials 基線](../../.build/full-v3-platform-5-source-only-1/swift-audit/dashboard-versioned-increment/materials/HANDOFF.md)與其[精簡增量 1](../../.build/full-v3-platform-5-source-only-1/swift-audit/dashboard-versioned-increment/materials/increment-1/HANDOFF.md)。各包最終 live、保留快照與 pins 已直接核對；此處只接受來源實作，未編譯、未測試、未合入 App，尚不構成 Dashboard 全流程完成。

App 已接 typed pending uploads、原 release 只讀回查及連線 generation 的記憶體 grant 失效。Client 正向回查後，App 仍須獨立核對相同 session／original release／snapshot 及 released、successful、childrenJoined；缺任何原證據仍阻擋，不能用 stop 清除 UNKNOWN。General 修復 beginUpload 失敗未取消原 group 的缺口，以及同一 SourceLease owner 在 check 後 apply 再次 acquire 必被 one-shot guard 拒絕的來源錯誤；首次 retain／acquire 與後續 revalidate／borrow 已分開，原部分失敗不重試。另修兩處 throwing selectedDescriptor 的實際 caller。原 handoff-2 拒收與中途版本保留。

Materials 已接原 root grant、held 版本／staging、fd6 八個固定方法、完整實際公開內容核對、版本發布與原 worker／channel settlement；raw seal／retire close graphs 保留原 canonical bytes，日誌失敗不省略首次清理。精簡只退休完整掃描且首次 closedir 已確認成功、沒有錯誤／UNKNOWN／anchor 的臨時 inventory-stream，保存累計完成數；普通 read／directory／observe 沿既有 fd6 sequence 與 active-request 入場，不再永久累積 UUID。所有 mutation、prepare 對照、transfer、失敗及 UNKNOWN 責任保持。此為來源機制上的精簡，長時間記憶體／效能與 FD 行為仍未驗證。

Go 新 admission、API／Clash 原生下載更新與版本 serving 正在收束，發現整段 HTTP 下載持 shared-root mutex 會阻塞舊版 serving，正由原 Go writer 修正可取消的更新 gate 與各 capsule 的 cancel／join；尚未交付來源驗收。原 App writer 另只做 A/B 版本恢復的有界唯讀相依清單，供下一步整合授權定範圍，沒有開始合入。真正 Agent 遺失 terminal producer、persistent not-admitted、其餘 Tor／key／完整 MatchDomain 缺口保持；不以新增包或 pins 數冒充功能完成。

全部工作沿原 Astra／medium handles、child 0；T0 管理與針對性審查，不接管實作。原用量錯誤、B SYSTEM STOP、C23 FAIL、GUI／C HOLD 及私鑰／schema／使用者資料邊界保持。此非新增每小時回顧；下一次仍 11:33 +08。非 Git；事前備份 revision-199/README-before-source-pipeline-24.md，寫後核對原前綴與完整增量。

#### Dashboard 四包來源收束及下一包待批准（2026-10-17）

T0 已接受 [Go Source46](../../.build/full-v3-platform-5-source-only-1/go-audit/step-46-dashboard-versioned/HANDOFF.md)：Snapshot v2／manifest v3、API 首次下載／timer／304、Clash 首次／manual 更新、原 HTTP transport、版本 serving、取消／join／retire 已接線。144 份 final pins、128 份 before 與 27 檔完整差異直接相符；針對性來源審查涵蓋新入場、原生 caller、bounded ZIP 雙 pass、原 close graph／SCM barrier、原 transaction receipt 與版本切換。保存形式為原 before＋完整 diff＋live pins，沒有宣稱另有 after 快照。

跨操作核對另發現 Link 與 notification 仍用 optional legacy descriptor，原 writer 已分別修為一次選定的 typed descriptor。T0 已接受 [Materials increment-2](../../.build/full-v3-platform-5-source-only-1/swift-audit/dashboard-versioned-increment/materials/increment-2/HANDOFF.md)及 [notification 增量](../../.build/full-v3-platform-5-source-only-1/swift-audit/dashboard-notification-selected-descriptor-1/HANDOFF.md)；舊原件與缺口紀錄保留。每次 check/apply/reapply/rollback 的 fresh operation scope/current inventory 已按實際 caller 核對，同一 TUNLink one-shot 不可重用。四包與兩個增量均只 **SOURCE REVIEWED，未編譯、未測、未合入 App**；完整 Dashboard 版本恢復與產品驗收未完成。

下一步具體範圍已保存於主方案 7.1e 第10點，狀態是**待批准新隔離來源整合**：最新 A 完整基底＋已接受 B5 sparse hunks，目標 `.build/full-v3-integration-2/staging`；補 basis format=2／fresh-confirm兩階段恢復，以及獨立新格式的正常原 owner shutdown 歷史接續。直接來源證明部分 source/listener/成功 operation 回條目前會被釋放，DashboardOwner亦只有本地 cleanupConfirmed，故須先保留原 producer 的收束資料，不能貼上 A joins 或移除舊 backend guard。具體檔案／23 hooks／一層相依及47筆定位 pins見[有界整合清單](../../.build/full-v3-platform-5-source-only-1/app-dashboard-audit/AB-VERSION-DASHBOARD-DEPENDENCIES-20261017.md)。真正 Agent-loss、persistent not-admitted、Tor/key/完整MatchDomain仍列必要缺口。未建立整合 staging，尚未取得此整合與新 archive 分支批准。

本輪精簡延續 App 重複 descriptor／無caller入口移除及 Materials 成功臨時掃描／普通讀取 UUID 退休；不以新增回條或 pins 數計作產品功能。下一次實際每小時回顧仍11:33 +08，本節不提前補記。事前備份為 revision-199/README-before-source-pipeline-25.md 及 plan-before-source-integration-proposal-20261017.md，保存後讀回核對原文及完整增量。

#### 新隔離整合直接批准及實際每小時回顧（2026-10-17 11:33 +08 起）

使用者已於11:30 +08對 `call_a8afef3fcc4f4a0299ded6766a2546ea` 回答「批准上述來源整合與恢復分支」。前節待批准狀態至此解除，主方案7.1e第10點與AGENTS同步；新目標為 `.build/full-v3-integration-2/staging`。General原T1先固定最新A來源基底與共同型別，再交App、Materials、Go不重疊路徑並行。原A／B5／root不改；仍只做來源，不編譯、測試、啟動、下載、簽署、安裝或改系統網路。原四Astra／medium handles、child0，actual serving UNKNOWN保持。

T0本次於03:33:35 UTC核對時鐘後重讀7.1c／7.1e及revision61成本決策，原每小時automation經view與設定讀回仍ACTIVE／HOURLY／原T0，並同步上述新批准，沒有新建排程。相較10:33，Dashboard四包及必要caller已來源接受，主流程下載／更新與原操作收束已有實作；尚未整合或驗證為可用App。曾發生的用量中斷、MODEL_CAPACITY及原FAIL／UNKNOWN保持，不把後續恢復改寫成未曾失敗。

本次修正是集中完成同一來源候選與必要恢復入口，避免再開平行盤點或驗證框架。A的Vendor含大量binary／snapshots，先建完整Swift/C來源與Package基底，只按實際相依帶入必要定義；不整份搬運。新archive僅保留正常原owner的實得證據，不泛化成Agent-loss機制。已確認部分回條會被釋放，這是必要產品責任缺口；精簡不得刪去它們。下一個可觀察交付為新副本的Dashboard版本恢復、原producer資料保留與正常shutdown歷史consumer接通。

真正Agent-loss、persistent not-admitted、Tor／key及完整MatchDomain仍未完成；全功能清單後才測試，完整P1–P7／R01–R13與STOP／HOLD保持。下次回顧預定12:33 +08。非Git；備份為revision-199的 `AGENTS-before-integration-approval-20261017.md`、`plan-before-integration-approval-20261017.md`、`README-before-source-pipeline-26.md`，保存後讀回核對。

**integration-2來源整合進展與分工補充：** T0已核對A基底436份及B5 inventory262份，接受[Go整合](../../.build/full-v3-integration-2/go-integration-audit/HANDOFF.md)與[Materials合併16檔快照](../../.build/full-v3-integration-2/materials-audit/merge/HANDOFF.md)。Go的19個overlay已接實際本地模組，只有新go.mod三條replace改動；另128個來源相依仍在外部，新副本非自包含。Materials目前live另在寫terminal retention，不能把合併快照接受當作新實作接受。所有結果仍未編譯／未測。

新副本單writer：App持XiliuApp；Materials持XiliuNativeDocument及Transport的SourceMaterials／MaterialChannel／DashboardOwnerLease／DashboardRootProof／TUNLink與lower record；General持其餘Swift/C、Package及真正Owner／Client／helper producers。Go來源整合凍結後，General已明確交出尚未建立的 `NativeProtectedRetirementArchive.swift`，由原Go T1負責此獨立檔的外層型別、驗證與immutable保存；四個原handle、child0不變。共同來源契約沿[同一契約檔](../../.build/full-v3-integration-2/PROTECTED-RETIREMENT-CONTRACT-DRAFT.md)，T0已核定正常shutdown的兩端記錄及final commit、64MiB aggregate canonical上限；舊格式與限額保持。相同shutdown bytes只保存一份，原業務錯誤與cleanup結果分開保留。

已確認的必要接線包括把helper原worker的executionBinding傳回App，核對原helper／worker／操作映射；沒有新增kernel producer或放寬official guard。另按B5直接caller帶入B4 frozen的ReviewedCatalog／Admission／CleanupGate三個既有來源定義，完整保留譜系與舊pins，不採用B4整包、不解除原STOP，也不將未建置新worker說成已受信。此為實際相依修補，非新增測試或功能。事前備份revision-199/README-before-source-pipeline-27.md；保存後核對原前綴及增量。

#### integration-2 來源整合與正常關閉接續接受（2026-10-17 12:12 +08）

11:30直接批准的限定來源包已完成T0來源審查。新副本位於 `.build/full-v3-integration-2/staging`；[整合說明](../../.build/full-v3-integration-2/ASSEMBLY.md)及[共同來源契約](../../.build/full-v3-integration-2/PROTECTED-RETIREMENT-CONTRACT-DRAFT.md)保存分工與限制。本節的接受層級為 **SOURCE REVIEWED／實作完成、待測**，不是完整v3完成、可建置或可用App驗收；新副本仍非自包含建置包。原四個Astra／medium T1、child0、單writer保持，actual serving UNKNOWN；來源完成者凍結，不另派填充工作。

App已接A版本／CAS／原23 hooks與B5 Dashboard描述，新增basis format 2的audit資料及三條恢復路徑的`awaitingDashboardAuthorization`；原資料／層還原後，須由目前設定重新確認root，再明確繼續fresh check/apply，不復活歷史grant。[App主交接](../../.build/full-v3-integration-2/app-audit/final-app-source-20261017T0356Z/HANDOFF.md)及[typed caller增量](../../.build/full-v3-integration-2/app-audit/increment-legacy-callers-20261017T035818Z/HANDOFF.md)、[短引用增量](../../.build/full-v3-integration-2/app-audit/increment-small-reference-20261017T040048Z/HANDOFF.md)均已直接審查。修正重複save會使剛確認grant失效的來源問題，只有完整saved basis一致才省去重複save；另移除第二份逐字相同的previewTUN/helperStatus，保留A原位置。沒有以精簡刪去驗證或責任。

[General最終83檔](../../.build/full-v3-integration-2/general-audit/final/HANDOFF.md)已核對live／frozen／baseline，pins SHA `99540d41b6f1c485de10350e8f49e31a1da35073bc8a190dc381cd81842bbe9e`。T0直接核對九個overlap、相對B5增量及實際producer/caller；舊16-key worker回條與新metadata分支分開，四個必需digest consumer使用throwing getter。[Materials terminal 18檔](../../.build/full-v3-integration-2/materials-audit/terminal/HANDOFF.md)保存原材料／fd4／來源／通知與Dashboard root、version、transaction、原ACK、journal寫入及first-close資料，pins SHA `739cb8e9fef1aa4de3e124d9daf5dbf756c87bb9d349475de9ea4c1e287214db`。所有原Task在建立與await位置記錄，helper在原worker停止後、釋放前輸出原executionBinding；缺失仍UNKNOWN。

[外層封存](../../.build/full-v3-integration-2/protected-archive-audit/HANDOFF.md)將原Owner投影、原Client實際direct/query bytes及最後commit分開。唯一來源SHA `c2d7dab48a4a3a677a6eea416facf86cff426c8f43f56cd109a6fa4b0c873c2d`。完整binding存原private固定檔名，控制只傳短引用；舊512KiB binding／64KiB control上限保持，Owner＋App＋commit合計64MiB。Owner封存前投影不冒稱帶自引用的wire原回覆；lost ACK只從同Client查原shutdown，以原完整保存回條核對，僅正規化四個query身分欄及唯一archive ref。新protected歷史不依賴舊2MiB FIFO；首次容量失敗進入同一實際回條並保留，不能截斷或淘汰後宣告成功。支持原成功check、apply、selectComposition、stop及嚴格同一shutdown selfSource；不把未知或失敗的原來源改成空owner。

T0另找出可達卡死：已handed-off Dashboard的原release ACK逾時，prepare拒絕後留下sent=false，舊續辦入口永遠先拋錯，無法查回後來已完成的原release。[最終App續辦增量](../../.build/full-v3-integration-2/app-audit/increment-unsent-retirement-20261017T040915Z/HANDOFF.md)已修為先原prepare閉新入場，僅SenderUnknown可續原upload/provisional/release query，再以同binding prepare和同Client／完整request核對後第一次dispatch；sent=true只原response/query。單一gate避免重入，首次Error保留，未清senderUnknown或換Client。查詢先於閉入場的中間版本另保留並修正。176份App最終pins獨立核對一致，SHA `a73149ff744aa3269672a430e53d1aff30f3d00b0f9376ab44c67c80dee81285`。

Go原1602份來源及19個overlay整合接受保持；原A436／B5262 readback無變。新副本沒有編譯、parser、formatter、測試、產品／helper、下載、簽署、安裝或系統網路操作，原B SYSTEM STOP、C23 FAIL、GUI／C HOLD不變。真正Agent-loss/crash、persistent not-admitted、Tor／key及完整MatchDomain仍未完成；不以正常關閉封存代替這些能力，也未提前進入全功能清單後的測試階段。這是來源交接更新，非新每小時回顧；上次11:33、下次12:33保持。非Git，未初始化或commit；事前備份為 `.backups/full-function-replan-20261009T011018Z/revision-199/README-before-source-pipeline-28.md`，保存後核對完整原前綴與增量。


#### 下一包持久化受理決策的來源提案（2026-10-17，待批准）

integration-2 已接受來源及原 pins 凍結。下一個具體缺口已寫入[主方案7.1e第11點](../plans/2026-09-10-macos代理App開發計劃.md)：新隔離 `.build/full-v3-recovery-admission-1/staging` 的五種版本 mutation admission／明確 negative fence／純 query、固定 immutable 決策及 strict I/O、checkpoint format 2，另以 archive format 3／`admissionReferenceV1` 接回正常 shutdown 歷史接續。target 先固定保存並完成原 CAS，outer 僅傳短 reference；缺記錄仍 UNKNOWN，不補作舊操作未執行證明。negative request 的實收 wire 與原 saved intent 分角色保存。

此提案由既有 caller、首效果與保存 primitive 的來源推導收斂；未建立 staging、未實作，尚待這項新控制語義的明確批准。既有 format-1／2 的各自條件、所有原 joins、資源責任及限額保持。真正 Agent-loss/crash、Tor／key／完整 MatchDomain 仍未完成，未進入測試階段。原四 Astra／medium handle 沿用、child 0；未增加代理或另建框架。本節不充作每小時回顧，下一次仍12:33 +08。

事前備份為 revision-199 的 `plan-before-admission-proposal-20261017.md` 與 `README-before-source-pipeline-29.md`；保存後核對計劃移除新段落即還原原 bytes、README 原前綴及完整新段落。非 Git，未初始化或 commit。


#### 持久化受理決策直接批准與續派（2026-10-17 13:04 +08）

使用者對 `call_35a86ce9e858412994c75d08b30d4339` 明確回答「批准上述隔離來源實作」。主方案7.1e第11點與AGENTS已同步，前節待批准至此解除；原integration-2接受與全部原件保持。本次只在新 `.build/full-v3-recovery-admission-1/staging` 實作，五個實際版本mutation、immutable admitted／negative與query、原target保存/CAS及checkpoint2、normal archive3來源接續一起完成，不另做零散DTO框架。所有編譯、parser／formatter、測試、執行、下載、簽署、安裝與系統網路仍排除；真正Agent-loss、Tor／key及完整MatchDomain缺口保留。

已核對原四Astra／medium handle均completed；General續派先建立必要Swift/C來源基底並固定共用契約，完成拷貝立即解鎖Materials的Document I/O；App與archive writer於契約固定後並行。原handles／child0／單writer、T0+4上限及actual serving UNKNOWN保持。先串行的原因僅為共用基底與型別真依賴，不等整包才續派；T0只維護規劃、管理與針對性審查。下一個可觀察交付為五個真caller到固定gate／首效果及negative消費、正常封存接續的來源鏈。

12:25的實際heartbeat已核對7.1c／7.1e、revision61及原T1，當時狀態未變，因此沒有重複追加回顧或提醒；本段是新批准與派工記錄，不充作新每小時回顧。原排程維持。事前備份為revision-199的 `plan-before-admission-approval-20261017.md`、`AGENTS-before-admission-approval-20261017.md`、`README-before-source-pipeline-30.md`；寫後讀回與精確差異核對。非Git，未初始化或commit。


#### 持久化入場來源接線與每小時回顧（2026-10-17 13:26 +08）

已依7.1c／7.1e、revision61成本回顧及原四T1實況完成本次回顧；上次實際回顧為12:25。本輪新增的是已批准入場producer／consumer來源：strict I/O的固定slot、store/file pin與首次close/原錯誤已經T0及獨立只讀覆核；General接通先gate後adopt/cleanup，App接checkpoint2與真caller，Go接protected／official各自的archive3。三包仍在收束，沒有把DTO或局部來源審查當整包完成。既有integration-2/A/B5/root及所有FAIL／UNKNOWN保持。

已作兩項具體精簡決策：ordinary intent改每operation immutable Entry＋既有CAS小pointer，消除每次複製全部歷史的O(n²)保存；Owner容量預留改直接byte上界計算，移除只為計數而生成/編碼約MiB零Data。歷史與未完成責任均不刪除。新查出的必要修正是：普通quota耗盡不能同時堵住真stop／shutdown的保存與收束，三個writer正在對齊有限cleanup保留額；不直送繞gate、不借fixture或偽造retirement intent。此點未收束前本包仍為來源實作中。

方向仍對準必要功能，未增加測試框架或執行批次。下一個可觀察交付仍為五個真caller到保存/CAS、唯一決策、首效果及negative消費，再到兩種正常archive3的完整來源鏈；真正Agent-loss、Tor／key／完整MatchDomain缺口另列，不在本包補稱完成。全部必要功能先完成並列清單再測試的順序、B STOP／C23 FAIL／GUI-C HOLD保持。普通意圖、negative當次confirmer及兩種archive3的實作收斂已補回主方案第11點，沒有擴大來源以外授權。

原automation已用受支援工具更新並讀回：同id、同對話、ACTIVE及每小時頻率不變，加入7.1e11已直接批准的現況，無重複排程。事前備份為revision-199的`plan-before-admission-source-choices-20261017.md`及`README-before-source-pipeline-31.md`；本文保存後核對原prefix與完整新增bytes。未編譯、parser、formatter、測試、啟動、下載、簽署、安裝或改系統網路。


#### 新版保存首次close修正及已接受來源漏接（2026-10-17）

受理決策包的Document、General五檔與兩archive檔已完成針對性來源覆核；T0讀回8份final live pins一致。General另補原Owner non-evicted source/result的query讀端，避免結果仍存卻因舊FIFO淘汰而誤回UNKNOWN；舊FIFO與不重送原則保持。App8檔初版pins及before也核對一致，setup UNKNOWN新增明確確認同一原setup的入口，但本包整體尚未關閉。

最後來源審查找到具體保存缺口：App沿用的SelectionJournal.append與DataFileIO/StoreDirectory會忽略內層首次close，新的外層publication lock無法代證。即使file/parent fsync成功，也不能據此宣稱首次close已成功。原App交接的close保證因此過廣，保留初版交接／pins，原writer正在獨立close增量修正新版ordinary namespace與checkpoint2的target→record→CAS門檻。舊checkpoint1及其他儲存契約保持，不泛化成全產品I/O重寫或全archive strict-close保證；缺失未收束前不宣告本包來源完成。

並行唯讀核對另發現兩項真正整合遺漏：Source39/40的`protocol/tun/inbound.go`未進integration-2所選sing-box，造成已有protected MatchDomain capsule無實際caller，並漏掉原protected TUN OpenInterface分支；OpenConnect／OpenVPN已接受公開certificate／CRL overlay也未被go.mod選用。原B5 root與staging分開的overlay位置造成漏接，不能把相關功能算成整合完成或只差測試。T0已核定在新`full-v3-integration-3/staging`修復第10點已批准整合，保留原integration-2；不新增控制語義或API例外。

General先按原1602份pins建立必要Go來源基底，唯一修改go.mod／Package及組裝；Go持TUN inbound的兩個新位置；Materials以固定module版本加最後6份公開material/CRL overlay，持兩個獨立dependency目錄。Swift/C待App close增量凍結後再複製，無相依的Go包先並行。另核對B5兩個overlay位置的已接受路徑聯集，避免同因漏接；未接受來源不自動合入。這是來源修復，不編譯、parser、formatter、測試、產品/helper、實際下載、簽署、安裝或系統網路操作。

Tor仍缺固定daemon／完整effects與原owner；私鑰consumer／生成仍受保護；真正Agent-loss/crash仍缺原責任producer；完整MatchDomain特殊／同名／不同payload重疊語義亦未完成。完整功能清單後才測試的順序、原B STOP／C23 FAIL／GUI-C HOLD及每小時回顧保持。此節不是新每小時回顧，上次13:26。非Git；以上兩文件事前備份位於revision-199，保存後讀回原prefix／精確新增差異。

#### 入場／恢復來源接受與 integration-3 漏接修復完成（2026-10-17）

主方案7.1e第11點的限定來源包已完成T0審查：五種真mutation caller經target保存、原CAS與唯一持久決策後才可進首效果；純query不產資格，明確negative只結清該target，正常protected／official archive3保留不同來源角色及原owner責任。General原result非淘汰讀端、Document有限cleanup/fence容量及App原setup確認入口已接通。最終17個新增／修改來源（13修改、4新增）已在新整合副本逐檔核對，狀態為**實作完成、待測**，不代表跨程序、GUI或故障驗收。

App初版過廣的首次close保證已修正，原交接不覆寫。[strict-close增量](../../.build/full-v3-recovery-admission-1/close-audit/handoff.md)與[revision-3](../../.build/full-v3-recovery-admission-1/close-audit/revision-3/handoff.md)涵蓋限定record／quota／pointer的全部原FD、first-error、非阻塞開檔／鎖及保存後CAS。R2另發現只比bytes不能證明回讀的是已fsync的原inode；R3以原writer及named身分／metadata前後核對修正，T0與Go各自讀差異、四個final pins一致。共同冷載第一次read亦strict，舊format1冷讀close失敗現在可見；其格式／角色驗證／寫入保持。全產品或歷史archive strict-close、實際競爭與故障仍未驗證。

[新整合交接](../../.build/full-v3-integration-3/ASSEMBLY.md)與[最終來源清單](../../.build/full-v3-integration-3/audit/final-assembly-pins.json)已接受：2306檔，相較integration-2新增175、變更20、缺失0。原整合漏掃B5 root的12個overlay，除TUN及6份public-material/CRL外，另含listener兩檔、redirect、bridge及TailSSH；已逐一覆核譜系／實際來源並補入完整31路徑聯集，舊完成文字／pins／缺陷原件保持。T0直接核對31對actual/overlay、go.mod兩項替換、17個入場增量與最終metadata；未重跑不變全樹hash。最終清單SHA256為`0a2d318e7a6f30abac1c20f40fb37eb72fbd2eecbb1aa541048cd9a51b63e9b9`。仍有126個外部replace與10個未複製Tests路徑，非自包含建置包，未刪target隱藏限制。

真正Agent-loss、Tor、私鑰相關consumer／生成及完整MatchDomain仍缺實作／契約前置；當前正作有界唯讀釐清，不把正常archive3當crash證據，也不因普通Tor client未必需要持久私鑰便放行任意配置。先全功能實作與完整清單、再測試的順序保持。原四Astra／medium handle、child0、單writer、actual serving UNKNOWN及B STOP／C23 FAIL／GUI-C HOLD保持。本節為來源交接，非每小時回顧；上次13:26、下一次14:26。所有compiler/parser/formatter、測試、產品/helper、下載、簽署、安裝、DB與系統網路操作均未執行。非Git，未初始化或commit；事前備份在revision-199，兩文件寫後全文讀回核對。

#### 同名MatchDomain增量接受與Tor下一包待批准（2026-10-17）

[MatchDomain單檔增量](../../.build/full-v3-matchdomain-equality-1/HANDOFF.md)已完成來源審查並整合。只改validateBaseline及matches(A)：完整payload相同時允許同名／ASCII大小寫等價domain；完整B必須是A的原序子序列，其餘精確消耗本次新增dictionary與重複數量。保留原`B=[d,D]、新增=[d]、A=[d,D,d]`反例，原firstIndex可能誤刪B的第一項，不能只刪同名guard。T0直接讀固定Apple生成與去重來源、完整兩hunks及before/final；原ordinaryDomain、desired、R、所有owner與wire不變。不同payload競合及空／前後點／特殊／Unicode仍是必要缺口，不能稱原生一概拒絕，也不能稱完整MatchDomain完成。

integration-3僅重開此單檔，完整before、原三manifest及ASSEMBLY保存在`audit/equal-domain-increment`；原manifest原名未覆寫。[目前完整清單v2](../../.build/full-v3-integration-3/audit/final-assembly-pins-v2.json)為2306檔／變更21、新增175、缺失0，SHA256 `5f0008d529f02fea8a1e367f8ce6bd677b29c7e5dca7624e0df5f18612c039ce`；目前owner為`a20da421f46ee2266fd23d47ed8bee40e9f7a48cc3580374b5bded34ce3ab35f`。T0核對v2與前manifest只有此一來源entry改變、live與接受source一致。舊20變更清單只代表前次快照；未重複全樹複製或hash，來源仍待測，126 external replace及10缺Tests路徑限制保持。

下一個具體Tor生命週期來源包已保存於主方案7.1e第12點，**待直接批准，未實作**：新的managed bine control／Tor owner直接接原outbound，保留partial Start、唯一Wait、request無ID時的pending順序、sender／reader／recvLoop與Tor專用雙copy joins，並處理相關窄I/O首次close。新managed bridge經既有PacketListener在UDP效果前拒絕非CONNECT，普通bridge／adapter API保持；不偷把沒有packet join的路徑列完成。原明文帳密trace亦列入限定修正。這包有實際caller，但不解除原Tor admission guard、不代表普通client完整效果契約或可運行Tor。官方候選0.4.9.14／15.0.25已由T0直接讀官方頁核實，未下載成品，精確成品pins與相容性仍UNKNOWN；不再把持久私鑰當普通client已知必需前置。

真正Agent-loss唯讀核對另確認：存活helper可完成自己持有的worker原wait／reader／FD／effect證據，死去Agent的Task、ScriptWorker原parent wait及callback joins不能補造。現有ProcessExecutionObservation只核execution，沒有合格exit-event producer；舊非protected recover依PID缺席設reaped的分支不得作新loss範本。完整loss需要另行設計／批准execution-ended分類、預先登記及跨Agent存活child owner，這些未混入Tor包。全功能尚未完成，未進入測試。原四T1均已收束來源／唯讀工作，沒有新worker或自動開下一包；每小時回顧仍上次13:26、下次14:26。事前備份為revision-199的`plan-before-tor-lifecycle-proposal-20261017.md`與`README-before-source-pipeline-34.md`，保存後讀回。非Git；原STOP／HOLD、私鑰／schema／資料及系統邊界保持。

#### Tor隔離來源包直接批准與續派（2026-10-17 14:07 +08）

使用者對`call_6abed566a5e340f1a885af3f38caaeb9`回答「批准上述 Tor 隔離來源包」；主方案7.1e12與AGENTS已同步，前節待批准至此解除。General原T1先建立`.build/full-v3-tor-lifecycle-1/staging`必要pinned來源與共同契約，唯一持go.mod／組裝及sing-box Tor caller／managed bridge／Tor專用relay；Go持bine control的managed reader／subscription，Materials持bine tor/process的managed Start／唯一Wait／窄I/O。後兩包先讀原來源，基底與介面固定即並行，不等General整包；App handle暫保留，無額外填充工作。沿原Astra／medium、child0、單writer、actual serving UNKNOWN；T0只管理、文件及針對性審查。

下一個可觀察成果是原Tor caller到實際owner及收尾的完整來源鏈，原admission guard保持，不能宣告Tor可用。全部compiler/parser/formatter、測試、App/helper/Tor執行、下載、簽署、安裝、系統網路與私鑰操作仍排除；原integration-3 v2及所有舊件保持。此為批准與派工記錄，非每小時回顧，上次13:26／下次14:26不變。事前備份為revision-199的`plan-before-tor-lifecycle-approval-20261017.md`、`AGENTS-before-tor-lifecycle-approval-20261017.md`與`README-before-source-pipeline-35.md`，保存後核對完整差異及原prefix。非Git，未初始化或commit。


**14:11 +08 排程實際設定更正：** 本次讀回同一 automation 的實際保存值，發現頻率為每週，與既有每小時意圖及先前文字不符；不能將先前「頻率不變／已讀回」當成正確頻率的證據。T0 已透過 App 受支援排程工具修正為每小時一次，再讀回確認，原 id、heartbeat、對話、提示全文、ACTIVE 與其他欄位保持。這是設定修正，不是新每小時目標回顧，也不證明未來排程已實際觸發；下次人工目標回顧仍預定14:26。事前 README 保存於 revision-199/README-before-source-pipeline-36.md；原錯誤頻率與先前文字保留於本段。

#### Tor來源進度與實際方向回顧（2026-10-17 14:32 +08）

本次於14:27開始核對來源與分工，14:32完成主方案7.1e／revision61成本規則及最新交付的回顧；晚於原定14:26，不補記準時。14:27文件寫入腳本曾在解析階段發生編碼SyntaxError，未寫入；本段改以文件patch保存，與產品來源的parser／編譯／測試無關。原每小時排程於14:11更正的設定與歷史錯誤均保持，不把設定成功當未來觸發證據。

新增來源成果是managed control唯一reader／subscription sender與原socket收尾，以及managed Tor的部分Start owner、唯一Wait、窄檔案I/O與保留資料目錄。T0已直接閱讀control review-2的8個變更及Tor owner的3個新增來源並核對固定pins，僅局部來源接受。General caller／bridge／relay已修正Close錯誤覆寫、parent取消、subscription取消及半關閉接線；仍在補真正底層dial責任，不能宣告整包完成。兩條interface racer增量已交付，Tor-only lazy TFO與固定外部TFO的callback／FD缺口仍在收束。完整功能尚未全數實作，未進入測試階段。

本輪成本判斷：必要修正均對應實際Tor caller及可定位的遺失owner／未join，並非再建測試框架；但分層交接已增加往返，後續集中於同一條原責任鏈，只覆核改變與直接相依來源，不擴成泛用scope或全依賴審計。原Astra／medium四handle、child0及單writer保持，actual serving UNKNOWN。保留detour／namespace、完整daemon effects、真正Agent-loss、私鑰與完整MatchDomain等未完成項，不以guard代替功能。原B STOP／C23 FAIL／GUI-C HOLD、原所有來源及失敗證據保持；無編譯、parser／formatter、測試、產品／helper／Tor啟動、下載、簽署、安裝、系統網路、私鑰、schema或刪檔操作，未合入root App。下一次實際回顧預定15:32。事前備份為revision-199的`plan-before-tor-dial-owner-20261017.md`與`README-before-source-pipeline-37.md`；非Git，未初始化或commit。

#### Tor生命週期來源包完成與下一個Agent-loss提案（2026-10-17）

主方案7.1e12已完成限定來源實作與T0覆核，狀態為**實作完成、待測**。新`.build/full-v3-tor-lifecycle-1/staging`的真caller已接通partial Start owner、唯一control reader／pending、subscription／recvLoop、原process Wait與窄I/O，以及managed bridge／雙copy／dial racers／lazy TFO和Darwin helper的同一收尾。補掉的真缺陷包含半關閉被full Close取代、人工subscription取消污染、late socket publication、preconnect deadline、吞掉真timeout／EOF，以及外部TFO callback未join／原FD close錯誤遺失。固定純codec沿兩caller共用，普通外部依賴與非Tor context保持；沒有新測試框架。

T0已直接閱讀各凍結來源與增量，最後核對全部22個變更來源、組裝元資料與原native guard。基線1778檔，最終1789檔，11修改／11新增／0刪除；未變來源沿immutable baseline，沒有重hash整樹。唯一go.mod差異是bine改接本包固定v0.2.0來源。[組裝交接](../../.build/full-v3-tor-lifecycle-1/ASSEMBLY.md) SHA256 `9ff5a947b21bdcc83fd12eea18717d1d60b0d3216bf69fffcd3fedc9dc2d5f28`；[22檔清單](../../.build/full-v3-tor-lifecycle-1/audit/final-assembly/changes.json) SHA256 `c6edb164e31593358081b7f8d25c33c5e549a688730d0653d2e5f6d6febaea90`。原Tor admission檔仍為`08ebd630b7896227215cba1de052209135a4536b0bbc1ad41a5e8cf7fa4f475a`，不放行Tor。detour、NetNs、domain、非Darwin helper與完整daemon/effects仍未完成；不是自包含建置包，沒有編譯、測試、產品執行或root App合入。

下一個具體來源提案已保存於主方案7.1e13，**待直接批准，未實作**：在原App／helper存活的protected流程中，helper於首效果前預先綁定原Agent execution並建立真正退出observer，原退出後由helper收自己的worker／效果、App收自己的sender／callback，再由獨立loss consumer核對完整原證據與CAS。新增execution-ended分類不冒稱正常task joined，不改normal archive3／checkpoint2，不把未知原mutation當not-admitted或自動重送。ordinary core／check、tool、ScriptWorker確有Agent-parent責任；本包不能補造死parent的Wait，未覆蓋時入場拒絕並保留完整crash恢復缺口，不因此宣告全功能完成。具體新契約、檔案面、分工、真producer前置及排除項均在同一主方案；未建立新來源副本。

原四Astra T1已完成Tor產品來源，App只讀完成下一包設計；不續派新實作。全部必要功能與清單後才測試的順序、原B STOP／C23 FAIL／GUI-C HOLD及所有資料／私鑰／schema／系統邊界保持。本段為交付與提案，非新每小時回顧，上次14:32、下次15:32。事前備份為revision-199的`plan-before-tor-accepted-loss-proposal-20261017.md`與`README-before-source-pipeline-38.md`；非Git，未初始化或commit。
