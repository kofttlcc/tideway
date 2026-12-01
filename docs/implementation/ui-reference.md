# Surge Mac 介面與操作參考

查核日期：2026-09-10。使用者要求先聯網查核 Surge Mac 的樣式，完成產品介面與功能，再處理 Xcode。已核對本機 Surge 6.9.0/12250 與官方文件；以下明確區分文件支持的操作與尚未取得的影像證據。

| 官方來源 | 已查核的工作流 | 汐流對应 |
|---|---|---|
| [Surge 官方產品頁](https://nssurge.com/) | 官方 Home／Dashboard 截圖連結可查到，但頁面需 JavaScript；影像請求未取得可檢视像素 | 總覽提供模式、流量、連線與網路摘要；沒有宣稱像素一致 |
| [Dashboard](https://manual.nssurge.com/tools/dashboard.html) | 請求／連線檢視屬 Dashboard 工具 | 連線頁有搜尋、列表及關閉操作；真 GUI 資料仍待驗 |
| [Select Group](https://manual.nssurge.com/policy-groups/select.html) | 手選群組與設定檔範圍的選擇 | 策略群組頁及選單列策略選取 |
| [Logbook](https://manual.nssurge.com/tools/logbook.html) | 設定／網路等事件記錄與核心 debug log 有別 | Logbook／核心日誌分頁 |
| [Profile Format](https://manual.nssurge.com/profile/format.html) | 原始設定及 managed 來源有其寫回語意 | 原文保留，原生工作副本、差異與來源快照 |
| [Script Overview](https://manual.nssurge.com/scripting/overview.html) | 腳本編輯／測試有 editor trigger | 隔離 mock 編輯測試與正式手動執行分開 |
| [Information Panel](https://manual.nssurge.com/tools/panel.html) | Mac Panel 位於選單列子選單，開啟時按間隔檢查更新，可手動刷新且保留上次成功值 | 真 AppKit 子選單／按鈕；runtime 排隊／cache 已實測，選單互動待驗 |

官方影像連結為 [Home](https://nssurge.com/static/media/screenshot.4663424c75b72f9c3901.webp) 與 [Dashboard](https://nssurge.com/static/media/screenshot-dashboard.50b7eca40d5ee8aa3b93.webp)。早先影像下載收到 403 後未繞過；沒有把搜尋描述算作看過原始圖像。

2026-09-11 補查官方網域的圖片搜尋時，工具兩次回覆 429 rate limit，沒有取得新的參考像素；未因這次查詢改稱已核實完整 Surge 視覺樣式。

目前產品採原生側邊欄、頁首設定檔／保存／啟動、策略分頁、規則列表＋編輯欄、DNS／Host／分域設定、連線與日誌列表。這是依官方工作流設計的本 App 介面，不宣稱等同特定 Surge Mac 版本的全部樣式與功能。

最新十頁原生渲染與檢視見 [product-visual-review.json](../evidence/product-visual-review.json)。該次 RuntimeAgent 未連線；所有表單、訂閱分頁、選單、真實點選以及與 Surge 的操作對照仍需額外驗收。

新增的一般／網路接管設定頁及 App 內頁見 [product-takeover-visual.json](../evidence/product-takeover-visual.json)。完整接管設定以較高原生視窗檢視下方 DNS 區塊；正常 App 視窗使用捲動區。這仍是本 App 自身渲染，沒有把它当成 Surge 原圖或 GUI 互動驗證。

## 2026-10-06 官方圖像重新查核

本次以瀏覽器正常載入 [Surge 官網](https://nssurge.com/)，再讀取當頁兩個 image 的 srcset 並直接開啟；已實際檢視 [Home 圖（2052×1568）](https://nssurge.com/static/media/screenshot.4663424c75b72f9c3901.webp) 與 [Dashboard 圖（3132×1980）](https://nssurge.com/static/media/screenshot-dashboard.50b7eca40d5ee8aa3b93.webp)。先前未取得像素的記錄保持為歷史。本次是官方展示圖的瀏覽器觀察，不是目前 Surge App 的實機操作或確定版本證據。

可採用的視覺與流程參考：Home 以分組側欄、頂部狀態與主要內容卡片分層；Dashboard 以左側篩選、上方分頁及搜尋、列表和下方選中項詳情呈現。這支持汐流把主要輸入與動作放在前面，進階說明／來源收進可展開詳情；這是本 App 的設計推論，不是官方要求。沒有複製 Surge 圖示或將 HTTP Capture／MITM 等另案功能納入本期。

另重讀 [Mac 6.0 release note](https://kb.nssurge.com/surge-knowledge-base/release-notes/surge-mac-6-release-note)、[Dashboard 手冊](https://manual.nssurge.com/tools/dashboard.html)及[手選策略組](https://manual.nssurge.com/policy-groups/select.html)。以官方已說明的工作流作參考；原生 sing-box 能力與語意仍依固定 v1.14.2，不能從這些圖片推斷配置等價。

## 2026-10-08 全面易用性修正的參考

使用者已指出節點參數難懂、位置難找，並要求全部板塊依 Surge 的方式改善。今天重新直接讀取官方 [Mac 6.0 發行說明](https://kb.nssurge.com/surge-knowledge-base/release-notes/surge-mac-6-release-note)、[Quick Start](https://manual.nssurge.com/getting-started/quick-start.html)、[策略組總覽](https://manual.nssurge.com/policy-groups/overview.html)與 [Dashboard](https://manual.nssurge.com/tools/dashboard.html)：官方文件分開代理、策略組及規則的職責，Dashboard 用於請求與 DNS 等觀察；6.0 說明指出主頁資訊分層及進階參數可直接由 UI 編輯。這些是工作流及可發現性的依據，不表示 sing-box 與 Surge 的配置參數等價。

本輪重新檢視先前保存的[官方 Home 展示圖](../evidence/v3-surge-ui-20261002/surge-mac-official-browser.jpg)及 [Dashboard 展示圖](../evidence/v3-surge-ui-20261002/surge-dashboard-official-browser.jpg)，可直接觀察分組側欄、清楚頁名、狀態區、列表與選取詳情。也再次開啟原官方圖像 URL；這次 Web 回傳圖像參照，未在該回傳中新增可判讀的像素，故本輪視覺判讀以已保存圖片為準。沒有操作目前 Surge App，也沒有觀察節點編輯器的實機欄位排列。

本 App 採用的設計推論是：依用途組織頁面、將設定放回所屬節點、以中文說明及直接表單呈現常用與巢狀欄位，技術資訊可展開，保留完整原生設定入口。節點的連線／認證／TLS／傳輸分組及各頁的具體文字是汐流自身的設計，不能聲稱逐項照抄已觀察的 Surge 對話框。採用與驗收見[主方案 3.5](../plans/2026-09-10-macos代理App開發計劃.md#35-2026-10-08-使用者修正全面改善易讀性與配置流程)及[本輪驗收](acceptance.md#全面介面易用性修正2026-10-08ui-usability-1)。
