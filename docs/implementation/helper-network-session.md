# Helper 工作階段與失聯復原

更新：2026-09-11。`HelperNetworkSessionCoordinator` 已實作單一 owner、操作版本、heartbeat、防重播及重啟 reconcile，重用 [偏好交易](network-preferences.md)。這是**尚未接到 production helper 的同步協調元件**；`NetworkHelperPoC` 仍只有 inspect，本批沒有安裝服務或寫入系統代理／DNS／路由。

## 接管與身分

建構時一律為 `recoveryRequired`，先讀取及復原既有 journal，再接受新的接管。協調器直接使用 `NetworkPreferenceCoordinator` 的同一個 journal，呼叫者不能另配第二個 store。上一筆有外部衝突或回復失敗時，不接受新 owner。

每次 helper instance 使用新 UUID；operation 核對 interface version、expected revision 及 ID。已接受的 ID 不能在同一 instance 重用，即使內容或 revision 改變。重送原請求會明確拒絕，不重複 commit，也不提供假造的成功回條。ID 集合上限為 65,536，達限後需重啟並 reconcile，不靜默清除去重資料。

可信 runtime adapter 在接管前提供完整 owner：UID、Agent／core 的 PID、啟動時間、binary digest、boot ID 與實際配置 digest。這些資料須來自 helper 自己的觀察與已認證 peer；request 不能自報 worker 或 ready 布林值。owner 與偏好 before／written、operation／session／scope 寫入同一份 write-ahead journal。v2 必須有有效 owner；舊 v1 無 owner，仍可回復，不能用它恢復舊 lease。

取得新 lease 前依序驗證可信 peer、已啟動 core／listener、配置身分，才執行偏好交易；接著由 adapter 做 live probe，再於偏好鎖內確認完整 intent。代理或 DNS probe 不能只以配置 check 或開埠成功代替。DNS intent 要求真正 UDP／TCP 53 resolver；目前 fixture 專門驗證未就緒時拒絕，沒有 production resolver 認證證據。

## Heartbeat 與復原

lease 綁定 helper instance、session、revision 與 RuntimeAgent connection。heartbeat sequence 必須恰為上一個加一，重複、跳號、舊 lease、不同 connection 都不能續約。每次有效 heartbeat 重新檢查 worker 與 boot；已到期限的 heartbeat 會進入復原，不能復活舊 lease。跨 UID／Agent 身分的請求拒絕後，原期限仍由 helper timer 處理。

預設 heartbeat window 為 15 秒；production Agent 的發送週期尚未接入。helper 自己的 timer 呼叫 `tick`，RuntimeAgent connection invalidation 呼叫 `disconnected`。GUI connection 關閉不符合 owner connection，因此不撤回仍正常運作的 RuntimeAgent。正常停止、逾時及 core 身分失效共用同一個復原流程。

復原保留外部修改、已解除 ownership 的組及原 location，沿用既有組級比較。接管後若 journal 消失或變成不同 session，保持 `recoveryRequired` 並拒絕寫入，不把空 journal 誤當已復原。不對 journal 裏的 PID 發送 signal。重啟先復原舊 boot 的偏好，不採用舊 lease。

live restore probe 失敗時，即使 before 已寫回，也保持恢復未完成；必須重試 probe 與鎖內確認。只有成功後才進入 idle 或外部衝突狀態。有衝突時不接受新接管，也不再次爭奪外部 tuple。

## 期限與執行契約

協調器不具 Sendable，所有方法須由 helper 的同一 serial executor 呼叫，禁止重入。probe 在 SCPreferences lock 外執行。`authenticate` 僅比較已建立的本地可信 connection token，不能做網路、XPC 往返或磁碟 I/O；其他 runtime 方法須自行遵守傳入的 monotonic deadline。

接管準備期限為 5 秒，live apply／restore 驗證期限為 15 秒，最終鎖內 readback 也會在寫入終態前檢查期限；時鐘倒退或 UInt64 加法溢位拒絕。同步 fsync、作業系統呼叫與尚未實作的 adapter 無法由這個元件強制中斷，因此**這些數字不是本機「5 秒內開始復原／15 秒內完成可用性檢查」驗收證據**。production timer、非阻塞 I/O、喚醒與崩潰後的實際時間仍須驗證。

## 驗證

[原生檢查紀錄](../evidence/native-helper-session-checks.txt) 包含 20 項新增行為檢查：啟動 reconcile、單 owner／外部 connection、重播／revision、write-ahead owner、sequence 與邊界時刻、UID／Agent 替換、core PID 重用／boot 改變、未就緒 DNS、準備與 live probe 超時、回復失敗重試、舊 boot 重啟、外部 tuple 保留、journal 故障、重入、schema 相容／損壞、最終 readback 超時、時鐘倒退／溢位，以及 active journal 消失／替換。原有 97 項原生檢查一併執行；版本及雜湊見 [驗證回條](../evidence/helper-session-validation.json)。

所有偏好 mutation 使用記憶體 backend，journal 則使用本機私有暫存檔。runtime 身分、健康與時鐘是受控 fixture；不是正式 XPC、安全身分、listener、系統偏好或真實時間的驗收。

## 後續接入

只接受 typed request 的 [命令 router／XPC endpoint](helper-network-ipc.md) 已接到本協調器，並完成匿名 XPC 與記憶體 backend 驗證。正式已簽署 peer／audit token 驗證、固定 root-owned 資料目录與 core 副本、實際 Agent/core/listener 身分及 live probe、helper timer／Agent persistent client／heartbeat、真正系統 commit／apply、服務重啟與解除安裝仍未接入。root 核心配置、DNS 53、TUN／路由與 bootstrap 也未由本元件完成；完整狀態見 [45 項驗收矩陣](acceptance.md)。

[ObservedHelperNetworkRuntime](observed-helper-runtime.md) 已採用保留的 ProcessExecutionObservation，接入本協調器的準備、套用後及心跳驗證；verifyWorker 明確傳入 connectionID，失聯先撤銷 binding。149 項原生檢查含真程序 reexec 導致舊 lease 拒絕與 journal 復原，network backend／live probe 仍為 fixture。正式 helper executable、可信配置／listener probe 及受保護路徑仍未接入。
