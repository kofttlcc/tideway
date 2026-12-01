# helper 真實程序觀察整合

更新：2026-09-11。`ObservedHelperNetworkRuntime` 已把保留的 `ProcessExecutionObservation` 接到 `HelperNetworkSessionCoordinator` 的接管準備、套用後確認及心跳驗證。正式 helper executable 仍是 inspect-only PoC，尚未啟用此執行流程。

服務端註冊將自己的 connection UUID、Agent／core 觀察物件、已檢查配置的 digest 及 typed intent 綁成不可替換紀錄。Agent 必須是一般使用者，core 可為相同 UID 或 root；兩者都核對 real/effective UID 與相同 boot。註冊資料不能直接來自 XPC 請求：正式 listener 須把 Agent 觀察綁到已驗證 peer，supervisor 須提供實際載入的配置及核心觀察。受保護檔案路徑、可信 SHA／CDHash 配對及這些 production 流程仍待完成。

`prepare` 嚴格比對 configDigest 與整份 intent，在 listener probe 前後重新驗證兩個程序；`authenticate` 只比對本地 connection／owner，不做 I/O。`verifyWorker` 新增明確 connectionID 參數，三個 coordinator 呼叫點均傳入原連線，直接重驗該綁定保留的 observation。相同 PID、啟動時間和 binary 的重新執行即使產生相等 `WorkerIdentity`，也不能借用另一條連線的新 observation 讓舊 lease 通過。

同時最多 16 個綁定，一個 helper runtime 最多接受 65,536 個成功註冊 UUID。已使用 UUID 不可重新註冊，包含撤銷後；達上限拒絕新增。`coordinator.disconnected` 先呼叫 runtime 撤銷綁定，再判斷是否需要復原。復原失敗也不重新授權舊 UUID；復原探測不依賴舊 Agent／core 存活。endpoint 停止准入及 router 的服務端序列要求仍見 [IPC 契約](helper-network-ipc.md)。

`HelperNetworkLiveVerification` 是必須提供的服務端介面，沒有預設成功的實作。它負責 listener／已載入配置、套用及復原的實際生效驗證；目前新增檢查明確使用 fixture。程序身分正確不等於埠由該核心持有，也不等於 SCPreferences 已對實際流量生效。

期限使用 `CLOCK_MONOTONIC_RAW`，程序重驗和 verifier 呼叫前後均檢查，逾期結果不能提交為成功。同步 Security／kernel API 不能由這層強制取消；尚未证明完整 helper 的 5／15 秒實機回復時限。所有 runtime／coordinator 方法仍須由同一服務端序列執行。

## 驗證

[原生檢查](../evidence/native-observed-helper-checks.txt) **149 通過、0 失敗**：原有 141 項加上 8 項整合檢查。

| 檢查 | 直接觀察 |
|---|---|
| 註冊限制 | 重複 UUID、過期期限、Agent 與 core 相同程序拒絕 |
| 請求與可信設定比對 | 未註冊 peer、錯 digest、不同 typed intent 都在偏好寫入前拒絕 |
| listener gate | 顯式 readiness fixture 失敗時沒有偏好寫入 |
| 正常 session | journal 保存真 Agent／core 身分，匹配執行可續租 |
| 相等 owner、不同 execution | 新 connection 綁定重新 exec 後的 observation；新綁定驗證通過、舊綁定拒絕，不能覆寫舊 UUID；Agent 觀察失效也拒絕 |
| 活躍核心 reexec | 在有效 lease 中重新 exec 自有子程序；舊心跳拒絕，coordinator 撤回偏好並完成 journal 復原 |
| 期限與連線隔離 | 過期驗證、其他 connection 的續租拒絕 |
| 失聯與復原重試 | 失聯先撤銷綁定；live restore fixture 失敗保持 pending，舊 UUID 不可再授權，內部重試成功後結束 |

Agent 是檢查程序，core 是它啟動並回收的 `ProcessIdentityFixture`；身分取得與 reexec 是真實 kernel 行為。偏好 backend 為記憶體替身，journal 使用私有暫存檔，live probe 為顯式替身。既有匿名 XPC 檢查同輪重跑，但仍使用原本的身份 fixture；本次不聲稱正式 XPC 已使用 observed runtime。

完整 Swift build 通過。無產品重打包、服務註冊、root 執行或系統代理／DNS／路由變更；其他產品／DNS／協定檢查沿用各自的歷史證據，未重跑。來源與執行檔 SHA 見 [彙整回條](../evidence/observed-helper-validation.json)，全部未完成項仍見 [驗收矩陣](acceptance.md)。

後續 [listener 核對](process-listener-observation.md) 已直接接入 verifyWorker：依服務端綁定的 intent 核對 core 持有的 exact loopback socket。最新 155 項原生與六項真核心檢查通過；本頁 149 項是前批獨立證據。正式載入配置、live settings／resolver probes 仍未完成。
