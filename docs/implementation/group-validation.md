# 策略群組：執行語意與驗證

更新：2026-09-11。對應計劃 F11／F12；首版使用固定 sing-box 1.14.0 的核心模式，不複製 Surge 相容探測演算法。

## 本批修正

- URL Test 間隔接受 10–1800 秒。固定核心預設 idle timeout 為 1800 秒，1801 秒設定雖可通過 check，實際 Start 會拒絕；已直接重現，並在 App compiler 提前阻擋。首版不新增可控 idle timeout。
- 原生容差接受 1–50000 ms。固定核心的 0 實際代表 50 ms，原生填 0 會提示明確改填 50；sing-box 來源 tolerance=0 則按其既有語意轉為 50 並列出差異。Surge 來源不推定相同零值語意。
- 固定核心使用 uint16 計算延遲加容差；本 App 採 50000 上限，避免在正常 15 秒探測期限內跨越 65535。這是保守產品限制，不保證極端系統停頓時的上游計時行為。
- 手選群組編輯器提供預選成員 picker，包含明確的「由第一位成員決定」；失效的旧選擇會顯示「已移除」，可直接改正。自動群組不使用手選預選值，尚無 live 回條時不顯示該旧值為目前出口。
- 一般套用仍保留有效的持久選擇；若成員被刪除導致失效，維持舊核心並阻擋。工具列「套用選項 → 採用設定檔預選並套用」明確重新採用所有手選群組的預選／第一成員；只改選擇的沿用方式，模式遵循原套用規則。這是一次明確操作，不是背景自動 fallback。成功後選擇持久保存，之後一般啟動正常沿用。
- UI 顯示參數範圍及探測差異。HEAD 只用於核心連通／延遲探測；HTTP 錯誤狀態仍可能被算作成功，不應解讀成網站健康檢查。

來源：[固定 URLTest 群組](https://github.com/SagerNet/sing-box/blob/v1.14.0/protocol/group/urltest.go)、[15 秒探測與 30 分鐘閒置常數](https://github.com/SagerNet/sing-box/blob/v1.14.0/constant/timeout.go)、[固定 HEAD 探測](https://github.com/SagerNet/sing-box/blob/v1.14.0/common/urltest/urltest.go)。

## 六項受控真核心檢查

`GroupChecks` 以 NativeProfile／ProfileCompiler 產生配置，啟動自己的核心與兩個只綁 IPv4 loopback 的 HTTP CONNECT fixture。fixture 自行回應 HEAD／GET，完全不發出下游連線；探測延遲加在 tunnel 內收到 HEAD 後。每個選路案例都經 mixed 入口 GET，核對代理回應的隨機 identity，不只相信 API 顯示的名稱。

| 案例 | 證據與預期 |
|---|---|
| 自動初始選路 | A=20 ms、B=450 ms；啟動探測選 A，GET 回 A identity |
| 容差內保持 | A=210 ms、B=140 ms、tolerance=150；等待新探測完成，實測 A 比 B 慢但差距 <150，保持 A |
| 定時切換 | A=500 ms、B=20 ms；不呼叫手動重測，流量啟動 10 秒 ticker，新探測後選 B，GET 回 B identity |
| 故障成員移除 | B 拒絕 CONNECT，A=30 ms；等待一次探測完成後只有 A 可用，GET 回 A identity；不宣稱無等待立即切換 |
| check／Start 差異 | fixture bytes 改為 interval=1801s，core check 接受、真 Start 以 idle timeout 衝突拒絕；正常 App compiler 不允許此設定 |
| 支援上限可啟動 | 原生 interval=1800s、tolerance=50000，真 Start 成功並可從 A 傳輸；未等待完整 30 分鐘週期 |

機器回條：[group-checks.json](../evidence/group-checks.json)；輸出：[group-checks.txt](../evidence/group-checks.txt)。每個啟動的核心都由測試停止並回收。fixture 連線有 10 秒上限；錯誤路徑也停止核心與 listener。

## 驗證邊界

目前為 IPv4 loopback TCP，延遲由 fixture 控制，不能代表公網品質、UDP 自動選路、真睡眠／喚醒、長時間閒置與 GUI 點選。預設不主動中斷既有外部連線；本批只驗新連線的出口，不聲稱舊連線遷移。核心所有成員失敗時的選擇不能視為健康路徑。真正網站健康判讀與 Surge 探測相容性保留於 P1。

```sh
.build/out/Products/Debug/GroupChecks Vendor/sing-box-1.14.0-darwin-arm64/sing-box docs/evidence/group-checks.json
```

另有 ProductChecks 真 runtime 案例：上次選 Old → 刪除 Old、草稿預選維持 DIRECT → 一般套用拒絕且 core instance 不變 → 明確採用預選後 DIRECT 生效 → Runtime 重啟仍為 DIRECT；全程保留 Global 模式。原生檢查另驗證非法預選仍不能靠此動作繞過。
