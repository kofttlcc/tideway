# 程序與 listener 核對

更新：2026-09-11。`ProcessExecutionObservation.verifyLoopbackListeners` 已實作唯讀 socket 核對，並接入 `ObservedHelperNetworkRuntime.verifyWorker`。`ManagedCore.observeExecution` 能在自有子程序的 waitpid／signal 鎖內建立 observation，禁止借用任意 PID。正式 helper executable 仍未採用此流程。

## 核對方式

`ProcessIdentityBridge` 在保留的 execution handle 上先後重驗 audit token／程序 snapshot，透過 `PROC_PIDLISTFDS` 讀取最多 8,192 個 FD；多留一格辨識清單是否可能被截斷，超限即拒絕。每個必要 socket 都要完成兩次 `PROC_PIDFDSOCKETINFO` 觀察，核對相同 FD、非零 socket handle／generation、位址、埠、協定及狀態。無法完整讀取的初次未匹配 FD 不提供證據；每個必要 listener 仍須完整匹配並再次讀回。

- TCP：`SOCKINFO_TCP`、`SOCK_STREAM`、TCP、LISTEN，精確綁定 `127.0.0.1` 或 `::1`。
- UDP：`SOCKINFO_IN`、`SOCK_DGRAM`、UDP，精確綁定 loopback，foreign 位址及埠均為零。
- 拒絕 wildcard、其他位址、錯協定／family、尚未 listen 的 TCP、connected UDP、消失或被替換的匹配 socket。
- 最多 16 個不同預期 listener。掃描迴圈與最後確認都檢查 `CLOCK_MONOTONIC_RAW` deadline；Swift 層另核對 boot 與動態簽署。同步 kernel／Security API 本身仍無法強制中止。

helper 從服務端已綁定的 typed intent 推導必要 socket：代理為 TCP `127.0.0.1:proxyPort`；local DNS 為 TCP＋UDP `127.0.0.1:53`。核對的是原 connection ID 所保留的 core observation，在準備、套用後及心跳路徑均執行。若未來 DNS 由獨立 forwarder 持有，必須另外綁定及驗證該程序；目前不把任意可連線的 DNS 埠當成符合。

## 實測

[原生檢查](../evidence/native-process-listener-checks.txt) **155 通過、0 失敗**。相較前批 149 項新增六項：

| 檢查 | 證據 |
|---|---|
| 真子程序持有 socket | 同批核對 TCP／UDP、IPv4／IPv6 四個 exact loopback socket |
| 錯誤程序／協定／family | 父程序不能認領子程序 socket，TCP／UDP 與 IPv4／IPv6 不互相替代 |
| 不合格狀態 | wildcard、僅 bind 的 TCP、connected UDP 全部拒絕 |
| 無效預期／期限 | 空、重複、port 0、超過 16 個及已過期掃描拒絕 |
| socket 關閉 | 程序及另外三個 socket 仍有效，已關閉的 socket 拒絕 |
| helper 接管前 gate | 註冊 intent 指向未 listen 的 TCP 埠，在 live probe 與偏好寫入前拒絕 |

原先同 PID reexec 檢查亦已加強：fixture 故意讓 socket 跨 exec 繼承，即使 endpoint 保持不變，舊 observation 仍拒絕，新 observation 才可驗證。fixture 使用臨時本機 socket，wildcard 負例只建立 listener，不 accept 或處理流量；由自有子程序退出回收。這不是跨 UID／root 授權驗證。

[真產品核心六項檢查](../evidence/core-process-listener.json) 使用目前產品包的本地 UDP 修正版 sing-box 1.14.0，全部通過：

1. 未建立連線的 HTTP fixture 可取消，並確認其 socket 清理區段完成。
2. 未啟動的 `ManagedCore` 不提供程序 observation。
3. 已啟動的同一核心持有 mixed、控制 API 及內部 DNS 三個 TCP listener。
4. 父程序不能認領核心 listener；內部 TCP DNS bridge 不可冒充 UDP DNS。
5. 該核心完成 4,194,304 bytes loopback 代理傳輸，API 回報 downloaded 4,194,367 bytes（含協定資料），傳輸後 listener 核對仍通過。
6. 核心停止並 reap 後，程序與 listener observation 均失效。

新 HTTP fixture 使用 nonblocking socket、10 秒總期限、可取消輪詢及明確等待清理；成功與失敗路徑都回收本 fixture。等待確認 fd 已關閉，不聲稱量測了 OS thread 最後退出時刻。文字結果見 [core-process-listener.txt](../evidence/core-process-listener.txt)。

## 證據界線與重現

兩次 socket 觀察不是跨多個 listener 的原子快照，不能保證回傳後仍持續存在。`dup`、繼承、FD 傳遞或 reuse-port 可讓其他程序共同持有；本 API 不證明獨占，也不證明程序沒有其他 wildcard listener。LISTEN／bound 不代表已正常 accept、讀取或回答請求；正式已載入配置及代理／resolver readiness、系統設定生效探測仍須另外完成。

本批已驗實際產品核心的 IPv4 TCP 入口及傳輸，IPv6／UDP socket 核對是受控子程序證據；未測 root DNS 53、TUN、系統網路變更、FD 上限壓力或掃描中的敵對 FD race。沒有產品重打包或服務註冊。必要 Swift package build、155 項原生與六項核心檢查通過，其他歷史驗證不宣稱本批重跑。

```sh
.build/out/Products/Debug/XiliuChecks
.build/out/Products/Debug/ProductChecks .build/Xiliu-20260911-065439-346406.app/Contents/Resources/sing-box --process-listeners
```

來源／執行檔／回條 SHA 見 [彙整證據](../evidence/process-listener-validation.json)，全部需求仍見 [驗收矩陣](acceptance.md)。API 定義依本機 Apple SDK `sys/proc_info.h`、`libproc.h`、`_time.h`、`mach/task_info.h`；程序觀察的可信 pin 前提見 [身分契約](process-execution-observation.md)。
