# 第三方來源與授權聲明（sing-box 1.14.2 本地離線建置）

本專案目前為私人開發與本地自用，未公開發布或對外分發。

- **sing-box 1.14.2（`dependencies/sing-box`）**：基於 SagerNet `sing-box` v1.14.2（upstream commit `af6e64c3b69e6132ebaee0e1a3d24e93903f6709`），含 7.1e #12 受控 Tor 生命週期整併。授權文件位於 `Vendor/xiliu-core-1.14.2/sing-box-LICENSE`（GPL-3.0-or-later 及名稱／關聯限制保留）。
- **NativeCoreWorker（`NativeCoreWorker/`）**：與 `sing-box` v1.14.2 核心及 macOS Darwin 平台介面整合之單一控制工作程序，透過 `scripts/build_patched_core.py` 使用本地 Go 1.26.7 工具鏈與 `Vendor/go-modules/` 完全離線建置。
- **納入修改之相依模組（`dependencies/`）**：
  - `dependencies/sing`（`Vendor/xiliu-core-1.14.2/sing-LICENSE`，SHA-256：`2f02b7486bcfa90d115c71a20437f3906b6fd5bef81c5dc0efd341399e89d0fd`）
  - `dependencies/bine`（`Vendor/xiliu-core-1.14.2/bine-LICENSE`，SHA-256：`9808ceffe450ef163ae04ba0d42149c3742a55ddd8da580c2471f23a7f79a405`）
  - `dependencies/bbolt`（`Vendor/xiliu-core-1.14.2/bbolt-LICENSE`，SHA-256：`c15d721c37e277a11584547de6d618541501f7aa10c4e32a945a4f9ff36cb0f6`）
- **離線第三方 Go 模組快取（`Vendor/go-modules/`）**：由專案離線依賴樹完整攜帶，經 `NativeCoreWorker/go.mod` 與 `dependencies/*/go.mod` 以純相對路徑 `replace` 解析（無個人本機絕對路徑硬編碼）。
- **產品選用建置成品（`Vendor/product-core.json`，distribution `sing-box-1.14.2+xiliu.local.1`）**：
  - `Vendor/xiliu-core-1.14.2/sing-box`：SHA-256 `1e1450e485e73ead2eb951217632541fefc31fb224075ab7704efe98fb46ce1b`
  - `Vendor/xiliu-core-1.14.2/NativeCoreWorker`：SHA-256 `19edf9dc30110787fb612246aa9ec7f6e0b8bce735cac79ce005e5ec87978950`
  - `Vendor/xiliu-core-1.14.2/build-receipt.json`：SHA-256 `c6831e53f317afedfa45a002c6dd3727c54bf672cb841f94b3b023ccb18c8406`
  - `Vendor/xiliu-core-1.14.2/sing-box-LICENSE`：SHA-256 `650d5e3b99a446fb38e820fa87a49562e0c79eab868fff58618ac487a58e554c`
  - `Vendor/xiliu-core-1.14.2/NOTICE.txt`：SHA-256 `96cb52c6779891e5b0d4861cae123c15f4c176b079f6dc51a539d6ee3c004a25`
- **保留歷史比較資料**：`Vendor/candidates/`、`Vendor/sing-box-1.14.0*`、`Vendor/xiliu-core-1.14.0-*` 作為只讀歷史比較與目錄工具相容參考保留，不作目前 1.14.2 產品主執行檔；`fixtures/po0fw/` 與 `Vendor/references/` 為唯讀研究／測試資料。

將來若對外發布或交付第三方使用者，須依完整開源授權（含 GPL-3.0 原始碼與 NOTICE 隨附）、Apple 簽署及公證要求重新審查；本文件不代表已完成公開分發準備。
