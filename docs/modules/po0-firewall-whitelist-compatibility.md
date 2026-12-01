# `po0-firewall-whitelist.sgmodule` 汐流 (Xiliu) 相容性與使用說明

## 1. 結論摘要

原始模組 [`po0-firewall-whitelist.sgmodule`](https://raw.githubusercontent.com/kofttlcc/po0fw/refs/heads/main/po0-firewall-whitelist.sgmodule) 與其腳本 [`po0-firewall-whitelist.js`](https://raw.githubusercontent.com/reallinzc/po0fw/main/scripts/po0-firewall-whitelist.js) 在完成 M2 (F6–F9) 修復後，**可直接匯入、配置 `#!arguments`、啟用規則與掛載腳本／資訊面板**。

同時亦提供汐流自訂版本 `docs/modules/po0-firewall-whitelist-xiliu.sgmodule`（明確加上 `#!system=mac` 與汐流參數／環境操作指引），方便離線匯入與參考。

---

## 2. 快速設定步驟（汐流 App）

1. **匯入模組**
   - 前往 **更多 → Surge 模組**，貼上模組 URL 或選取本地 `.sgmodule` 檔案按「一鍵匯入」。
2. **填入 `tokens` 參數**
   - 在該模組卡片的 `tokens` 欄位直接填入原始 token 值（**不需要加引號**），例如：
     - 單一機器：`pgnfw_xxxxxxxxxxxxxxxx`
     - 多台機器／固定槽位：`pgnfw_aaa@0,pgnfw_bbb@1`
   - 按「保存參數」。
3. **啟用模組**
   - 開啟模組右側切換開關。一鍵啟用會自動確認相容差異、套用 `[Rule]`（`IP-CIDR,124.221.69.228/32,DIRECT,no-resolve`），並在代理核心運行時啟用關聯腳本（若核心尚未啟動，會先持久化排程啟用選擇，於啟動核心後自動載入）。
4. **配置腳本 `$httpClient` `"DIRECT"` 連線策略（首次使用必做）**
   - 因汐流沙盒腳本的 `$httpClient` 必須經過已確認的核心 Script Broker 路由才能執行真實網路請求：
   - 若尚未配置 `"DIRECT"` 腳本連線策略，請於 **專家模式 → 隔離腳本 → 腳本連線策略** 中加入 `policy = DIRECT` 指向直連出站（`direct`），選用並確認套用。
5. **啟動代理核心與查看 `[Panel]`**
   - 啟動代理核心後：
     - `po0-fw-cron` 每 10 分鐘（`0, 10, 20, 30, 40, 50` 分）自動執行；
     - `po0-fw-event` 於實體網路穩定切換 2 秒後觸發；
     - `po0-fw` 面板會出現在 **更多 → 腳本與面板** 與系統選單列，可點擊「立即刷新」或「檢視完整內容」。

---

## 3. Surge vs. 汐流能力對照表

| 項目 | 原始 Surge 語法 / 行為 | 汐流原生支援狀態 | 說明 |
|---|---|---|---|
| Metadata (`#!name`, `#!desc`, `#!category`, `#!author`, `#!arguments`, `#!arguments-desc`) | 模組標題、說明與參數表單 | ✅ 完整支援 | 支援 `#!arguments=tokens:""`、`{{{tokens}}}` 單次代換、跳脫字元保護及 `#!arguments-desc` 逐欄提示 |
| `[Rule]` `IP-CIDR,124.221.69.228/32,DIRECT,no-resolve` | 不觸發 DNS 解析的直連 IP CIDR 規則 | ✅ 完整支援 | `sing-box` 原生對 `ip_cidr` 不會暗中執行域名解析；並已取消不必要的人工阻擋 |
| `[Script]` `type=cron,cronexp="*/10 * * * *"` | 每 10 分鐘排程觸發 | ✅ 支援（核心運行期間） | `CronExpression` 解析為每小時 0/10/20/30/40/50 分第 0 秒觸發 |
| `[Script]` `type=event,event-name=network-changed` | 網路變更事件觸發 | ✅ 支援（核心運行期間） | 結合 `SCDynamicStore` 與 `NWPathMonitor`，附 2 秒防抖 (`NetworkEpochReducer`) |
| `[Script]` `type=generic` + `[Panel]` (`update-interval=300`) | 選單列面板與按鈕刷新 | ✅ 支援（核心運行期間） | 支援 `icon` (SF Symbol)、`icon-color` (`#34C759`/`#FF3B30`)、`style`、選單展開自動刷新及「立即刷新」按鈕 |
| JS `$argument` | `tokens=<value>` 字串注入 | ✅ 完整支援 | 未配置時為 `tokens=`；支援多 token 與 `@槽位` |
| JS `$persistentStore` (`read` / `write`) | 持久化 KV 存儲 | ✅ 完整支援 | 以加密 `EncryptedValues` 持久化保存歷史與狀態；`write(undefined, key)` 等同清除鍵值 |
| JS `$httpClient.post` | 發起 HTTP/HTTPS POST 請求 | ✅ 支援（需核心與 DIRECT 策略） | 回傳同時包含 `response.status` 與 `response.statusCode`；同批次並發預設上限 4 |
| JS `$notification.post` | 發送系統通知 | ✅ 支援（需系統通知授權） | 支援 3 參數與第 4 參數 `options` 安全相容；未授權時安全靜默 (`suppressed`) 不拋錯 |
| JS `$network` | 查詢主介面與 IP | ✅ 部分支援 | 提供 `v4`/`v6` 主介面名稱與 IP；macOS 無 `pdp_ip*` 行動網路介面（見第 4 節） |
| JS `$done({...})` | 回報面板標題、內容、圖示與顏色 | ✅ 完整支援 | 完整解析 `{title, content, icon, "icon-color"}` |
| JS `$environment`, `$script`, `$input`, `$trigger`, `$httpAPI`, `$utils` | 執行期環境與擴充 API | ✅ 安全相容 | `$httpAPI` 支援 `/v1/policies`、`/v1/outbound` 映射，其餘端點以非同步回呼回報不支援錯誤而非同步崩潰；`$utils` 以唯讀安全物件提供，不會在屬性偵測時拋錯 |

---

## 4. 已知平台與架構限制（Surge 專有或 macOS 邊界）

1. **必須啟動代理核心 (`core-running` 需求)**：汐流的 `cron`、`network-changed` 事件排程與即時 `[Panel]` 執行器均綁定於執行中的核心 `NativeScriptOwner`。核心停止時不會在背景執行腳本。
2. **Script Broker `"DIRECT"` 策略路由**：實機執行 `$httpClient` 時，必須在配置中啟用包含 `"DIRECT"` 的 Script Broker 認證入口；若未配置，`$httpClient` 會回報未知策略或核心離線。
3. **`network-changed` 2 秒防抖**：`NetworkEpochReducer` 會在最後一次實體網路介面變更後等待 2 秒確認穩定才派發事件，以避免頻繁閃斷重試。
4. **macOS 無 `pdp_ip*` 蜂窩介面**：`po0-firewall-whitelist.js` 透過 `primaryInterface.indexOf("pdp_ip") === 0` 標記 `📶`。在 macOS 上實體介面為 `en*`（Wi-Fi／乙太網路／USB 共享），故 `📶` 標記不會觸發，腳本仍正常運作不受影響。
5. **Cron DOM+DOW 語義差異**：當同時指定「月內日期 (DOM)」與「星期 (DOW)」時，汐流採 `AND` 語義（`*/10 * * * *` 兩者皆為 `*`，不受影響）。
6. **`[Panel]` 自動刷新時機**：`update-interval=300` 會在開啟選單列資訊面板時檢查是否逾期並刷新，或由使用者點擊「立即刷新」觸發；選單關閉時不會於背景持續輪詢。
7. **`$notification.post` 第 4 參數選項**：第 4 參數 `options` 物件（如 `{url, sound}`）已可安全傳入而不拋出 `unsupported-notification-options`，但跳轉動作等進階互動選項目前以安全忽略處理。
8. **HTTP 攔截腳本限制**：`[Script]` 中 `requires-body=false` 或 `0` 可正常匯入；若其他模組宣告 `requires-body=true`（MITM HTTP 請求／回應攔截），因汐流不支援 Surge HTTP Hook 攔截，仍會明確標示阻擋。
9. **`$httpClient` 並發數限制**：單次執行中 `ScriptHost` 同時活躍的 HTTP 請求上限為 4；若單一機器配置超過 4 組並發 token，第 5 組起可能觸發並發上限（建議單次 `Promise.all` 控制在 4 組 token 以內）。
