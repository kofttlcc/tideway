# 系統代理與 DNS 偏好交易

本文件對應 `NetworkPreferences.swift`、`SystemPreferenceBackend.swift`；上層工作階段協調器見 [helper-network-session.md](helper-network-session.md)。目前已實作交易協調器、原始 SCPreferences adapter 與私有 journal；**尚未接到 production helper／XPC，也未執行任何系統偏好寫入**。`NetworkHelperPoC` 仍只有 inspect。一般使用者不能建構 production mutation adapter。

## 資料與寫入邊界

- `NetworkPreferenceIntent` 只接受本機代理 port、SOCKS 開關、例外及本機 DNS 開關。代理 host 固定 `127.0.0.1`；DNS 固定 `127.0.0.1:53`。DNS 啟用前須另有真正 UDP／TCP 53 listener 證據，不能沿用動態 port 的 TCP broker。
- HTTP、HTTPS、SOCKS 各以 Enable／Proxy／Port 三鍵為一致性單位。SOCKS 關閉也記錄其三鍵 before，停止後可精確復原。DNS 以 ServerAddresses／ServerPort 為一組；其他 key 保留當下原值。
- field absence、entity absence、空字典、空清單及 property-list 型別分別保存。原始字典保留未知值，不用會正規化空值的高階 protocol Get／Set。
- PAC／WPAD 啟用或 protocol 有停用標記時拒絕接管，不代為停用。生效確認也重查這些前提。
- scope 綁定 serviceID、locationID、介面鏈指紋。啟用要求 current location 相符；原 service 被共用、消失、介面替換或列舉失敗則拒絕寫入。回復可清理原本已變成 inactive 的 location，仍只寫 journal 的原 service，不能轉到新 service。
- SCPreferences 路徑由 adapter 固定生成，拒絕 root／NetworkServices／service／entity 層的 `__LINK__`，不接受 client 任意 path、key 或 plist。

## 交易與完成證據

協調器在單一短同步交易內持有 preferences lock，不在持鎖期間等待網路。順序為：鎖內重查 scope／前提與現值 → 私有 journal `prepared` → staged patch → CommitChanges → `preferencesCommitted` → ApplyChanges → `applyRequested` → 釋鎖。

完整 `verification` 保存全部 intent；`changes` 只保存實際差異。原本恰好符合 intent 的值不獲得 rollback 擁有權，但仍須在生效確認時核對。呼叫方完成有期限的 live proxy／resolver 檢查後，才能呼叫 `confirmLive`；它會再次鎖內核對完整 intent，再標 `verified`。單純 commit 或 apply notification 不等於生效。

任何中途失敗都保留 journal。包括 commit 丟錯、commit 成功但回條寫入失敗，皆重新讀取現況進行回復；`prepared` 不代表必然沒有寫入。偏好補償成功但套用通知／journal 保存失敗時，不能宣告恢復完成。

## 外部修改與回復

回復逐組比較 before／written／current：

- current 全組等於 written，才復原 before。
- current 已等於 before，記錄為已解除擁有權。
- 任一字段不同，整組保留外部值，避免組出外部 host 與舊 port 的混合設定。
- 已確認 commit 撤回的組寫入 durable `resolvedGroups`。後續重試只處理通知／未解決項；外部將值改回舊 written，也不再取得擁有權。
- field 已回復而 entity 的 absent／empty 被外部改動，保留該結構並標記差異；不誤報原貌完整回復。原 entity 不存在且本次撤回後確實為空，才刪除 entity；有外部新增 key 則保留。

回復流程有 `restoreCommitted`、`restoreApplyRequested`；live 驗證與再次鎖內確認後才標 `restored` 或 `releasedWithConflicts`。有衝突時阻擋新的接管，留待明確處理；不反覆爭奪外部設定。compare-value 無法識別所有「改走又改回」的 ABA 情況，尤其崩潰落在 commit 與持久化回條之間時，不能宣稱可證明所有寫入来源。

## Journal

v1 為舊交易記錄；v2 另要求完整 owner 身分，兩者均保留回復能力。固定 schema 只容許上述已知 entity／鍵組與本機寫入目標。變更記錄必須精確等於完整 intent 中所有 before／written 差異，不能漏組。封裝保存 payload 的 SHA-256，另驗固定 schema；checksum用於偵測損壞，不是對抗已取得root權限的認證。檔案採私有 owner、0600、regular file、單一 hard link、8 MiB 上限，拒絕 symlink、寬鬆權限、損壞內容與未知版本；寫入沿用原子 rename／fsync。

production helper 必須使用自己固定且逐層驗證為 root-owned、不可由一般使用者改寫的資料目錄，不能由 XPC 選路徑。這項安裝／ancestor trust gate 尚未接入；私有 fixture 的成功不代表 root deployment 已驗收。

## 驗證與尚待接入

原生檢查覆蓋實際私有檔案往返、型別／absence、write-ahead 順序、commit 前後失敗、apply 失敗、journal 回條失敗、外部 tuple／DNS pair、外部空字典／刪除、重試不重新取得擁有權、位置切換、scope 改變、symlink／hardlink／權限／损坏拒絕，以及只讀本機 SCPreferences／非 root writer 拒絕。所有偏好 mutation 都在記憶體 backend。

仍須接入並實測：正式已簽署 XPC caller／session 授權；固定可信核心副本；listener／core 實際身分與就緒檢查；helper heartbeat／失聯回復；真正系統偏好 commit／apply 與 live readback；resolver／scoped DNS；TUN 路由及 bootstrap；安裝、重啟、崩潰與解除安裝。呼叫 `confirmLive`／`confirmRestored` 不是上述 live probe 的替代品。

## 一手依據

- [本機 SCPreferencesPath.h](/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/System/Library/Frameworks/SystemConfiguration.framework/Headers/SCPreferencesPath.h)：公開 path API 與 `__LINK__` 語意。
- [本機 SCSchemaDefinitions.h](/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/System/Library/Frameworks/SystemConfiguration.framework/Headers/SCSchemaDefinitions.h)：proxy／DNS keys 與型別。
- [Apple 空設定處理實作](https://github.com/apple-oss-distributions/configd/blob/main/SystemConfiguration.fproj/SCNetworkConfigurationInternal.c#L391)：高階 configuration 的空值正規化。
- [Apple Apply 實作](https://github.com/apple-oss-distributions/configd/blob/main/SystemConfiguration.fproj/SCPApply.c#L79)：apply 為通知，需另行 live 驗證。
- [Apple SCNetworkSet 實作](https://github.com/apple-oss-distributions/configd/blob/main/SystemConfiguration.fproj/SCNetworkSet.c#L553)：service／set 關係與列舉。
