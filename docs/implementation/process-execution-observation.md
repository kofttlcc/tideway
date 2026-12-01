# 唯讀程序執行身分觀察

更新：2026-09-11。`ProcessExecutionObservation` 與 `ProcessIdentityBridge` 提供 helper 後續身分核對需要的唯讀元件；尚未接到 production listener、root writer 或系統接管。

使用公開 `task_name_for_pid` 取得 task-name right，沒有取得 task-control／debugging right，也不讀程序記憶體。透過 `TASK_AUDIT_TOKEN` 取得 kernel UID／GID、PID 及 execution version；`proc_pidpath_audittoken` 綁定該次執行，BSD info 提供啟動時間。取得前後及後續 revalidate 均核對完整 token／snapshot，exec、退出、UID 或身分變化即拒絕，沒有退回 PID-only 的路徑。

Security 查詢以 audit token 建立動態 SecCode，從第一次驗證起就套用 caller 提供的 CDHash pin。`expectedSHA256` 與 `expectedCDHash` 必須來自**同一打包 executable 的可信配對**，不能從可變路徑分兩次即時推導；production 的可信 manifest／固定 root-owned 路徑仍未接入。靜態簽署亦需符合相同 pin；檔案 SHA 採有大小上限的串流讀取，檢查 regular file、單一 link、inode／大小／時間及路徑讀回。

這個預期配對是明確前提，不宣稱 `SecCodeCopyStaticCode` 的來源路徑天然安全。Apple SDK 明示其 file-origin link 不保證安全；本元件也不把事後重新開啟某個 path 視為已自動證明 SHA 與 loaded CDHash 配對。它不能代替 root protected-path／manifest 驗證，更不能單獨授予接管權限。

觀察物件持有 task-name right，`revalidate()` 重查 execution version、完整 snapshot、boot ID 與動態程式簽署。輸出的 `WorkerIdentity` 仍是 journal 格式，沒有 execution version；不可僅保存該結構後當作活躍 owner 的安全憑證。復原不會用 journal PID 發送 signal。

## 實測

[原生檢查](../evidence/native-process-identity-checks.txt) **141 通過、0 失敗**，包含原有 136 項及新增五項：

1. 自身 boot／UID／GID／啟動時間、路徑、SHA、簽署及 revalidate。
2. 錯 UID、path、SHA、requirement、CDHash pin 及無效 PID 拒絕；較寬 requirement 不繞過 pin。
3. 自有子程序的 audit-bound 觀察。
4. 同一子程序重新 exec 同一個檔案：PID、BSD 啟動時間與 `WorkerIdentity` 不變，execution version 改變；舊觀察失效，新觀察有效。
5. 子程序正常退出並回收後，新觀察亦失效。

[C probe](../evidence/process-identity-probe-user.txt) 另保存自身／自有 child 的 API 返回、start、UID、execution version 與回收狀態。最終 fixture 是 Swift package 的 `ProcessIdentityFixture`，完整 build 自動產生；不加入產品 App。初次 fixture cleanup 重寫已關閉的 pipe 導致 SIGPIPE，已加入 `F_SETNOSIGPIPE` 與退出檢查，最終全部檢查完成。

一般使用者環境的上述 API 通過；工具沙盒內 boot UUID 與 child task-name 查詢曾被限制，見 [初期沙盒紀錄](../evidence/process-identity-probe-sandbox.txt)。該紀錄來自早期獨立 probe，不代表最終 fixture 的 byte identity。無法取得完整資訊時拒絕；沒有改權限、關閉防護或降低身分要求。

本批 full Swift build 通過，沒有產品重打包、服務註冊或系統網路寫入。root／跨 UID 可見性、正式 Apple Team／identifier、production XPC 對端綁定、可信 manifest、核心配置與 listener readiness、實機競態注入仍待驗。不是 F19 程序規則的修復證據，原六項正向失敗仍保留。

版本、來源 SHA、執行檔及回條見 [彙整證據](../evidence/process-identity-validation.json)。API 來源為本機 SDK 的 `mach/task_info.h`、`libproc.h`、`bsm/libbsm.h`、Security `SecCode.h`；完整專案狀態見 [驗收矩陣](acceptance.md)。

後續 [helper runtime 整合](observed-helper-runtime.md) 已採用 retained observations 接入狀態機，最新 149 項檢查含八項真 reexec／lease／復原驗證；此處 141 項與 C probe 是上一批的獨立歷史證據。production listener／writer 仍未接入。

後續 [程序 socket 核對](process-listener-observation.md) 已加入 bounded FD inventory、matched socket 二次讀回與 execution 重驗，ManagedCore 可觀察其自有未 reap 核心；155 項原生及六項真產品核心檢查通過。不是 socket 獨占或 root 接管驗收。

可信 pin 的固定安裝 reader 已實作於 [受保護核心載入](trusted-core-installation.md)，並以 167 項原生及六項真核心檢查驗證。正式 root 安裝與 helper 身分來源仍須接入；原有觀察 API 的服務端信任前提維持。
