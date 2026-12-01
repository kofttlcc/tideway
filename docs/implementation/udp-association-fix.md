# SOCKS UDP 來源修復與本地產品核心

更新：2026-09-11。已在固定 sing-box 1.14.0／sing v0.9.0-beta.4 基礎實作修復，並以 `sing-box-1.14.0+xiliu.udp-source.1` 納入新開發產品包。**官方 Vendor binary 保持原樣，F19 整體仍未驗收。**

## 問題與修改

原始 SOCKS UDP handshake 讀完第一包後，傳給 router 的 source 仍是 TCP 控制連線來源；程序查找因 network=udp 搭配 TCP 埠而失敗。另外，原始 server packet adapter 每讀一包便改寫回覆對象；同 IP 的另一來源埠可插入同一 association 並收到回覆。

候選 [patch](../../Vendor/patches/sing-v0.9.0-beta.4-udp-source.patch) 增加只有 net.Conn 介面的 adapter：

- 接受與 TCP peer IP 相符的第一個 UDP sender，將其 IP／port 固定至 association 結束；後續不同來源封包丟棄。
- 第一包解析完成後，把 adapter 的真 UDP sender 交給 `NewPacketConnectionEx`。SOCKS header 中的 destination 維持獨立，A→B→A 的目的地切換保留。
- 回覆固定送至該 sender；不暴露底層 PacketConn、SyscallConn 或可替換的讀寫快徑，避免 batch／vectorised 路徑繞過檢查。
- TCP 關閉仍關閉 UDP association；首次讀取與 idle timeout 沿用原機制。補上回覆 SOCKS 建立訊息失敗時關閉 relay，以及首包讀取失敗時釋放 buffer。

[RFC1928 §6–7](https://www.rfc-editor.org/rfc/rfc1928.html) 要求拒絕非預期來源 IP，並讓 UDP association 隨 TCP 控制連線終止。固定第一個來源 port 是此修復為維持程序歸屬採用的額外限制，不是 RFC 強制要求，也不構成本機程序之間的認證。若來源埠改變，需重新建立 association。

## 實際驗證

| 檢查 | 原始核心 | 完整 tags 候選核心 | 證據 |
|---|---|---|---|
| Python 實際 UDP：程序名稱／路徑正反例、另一來源埠、目的地切換、控制關閉 | 9 項中 6 通過、3 失敗 | **9 項全部通過** | [原始](../evidence/process-udp-checks-before.json)／[候選](../evidence/process-udp-checks-full.json) |
| adapter 來源 IP 不符、關閉解除首包等待、併發回覆固定 sender | 無新 adapter | 3 項通過，啟用 Go race detector | [文字](../evidence/process-udp-unit-checks.txt) |
| 原有 TCP／UDP／TLS 協定回歸 | 既有證據保留 | 11 案例與 2 項輔助檢查通過 | [JSON](../evidence/protocol-process-candidate.json)／[文字](../evidence/protocol-process-candidate.txt) |
| DNS UDP／TCP／DoT／DoH／DoQ／DoH3 | 既有證據保留 | 49 項通過 | [JSON](../evidence/dns-process-candidate.json) |
| 打包候選 App 的 runtime、worker、連線關閉等回歸 | 既有證據保留 | 30 項通過 | [文字](../evidence/product-process-candidate.txt) |
| Swift ManagedCore 啟動路徑完整規則套件 | 57 通過、6 失敗 | **仍然 57 通過、6 失敗** | [JSON](../evidence/rules-process-candidate.json) |

9 項 UDP 檢查由同一 Python 程序建立真 TCP 控制連線與不同 UDP source port，經真核心轉送 nonce 到兩個 loopback echo endpoint；拒絕檢查同時要求 client 沒有正確回覆、endpoint 沒收到該 nonce。控制關閉前未送首包的案例，另確認自有 relay port 能重新 bind。測後回收六個自建核心、兩個 echo thread 及所有測試 socket。

來源 IP 單元檢查使用真 IPv4 loopback datagram，與 adapter 設定的另一個預期 peer IP 對照；不是以另一張介面實測跨 IP 攻擊。未新增介面 alias。IPv6 client 的正常來源匹配與來源埠正反例已於後續 F18 矩陣通過；TUN、跨主機、公網來源變動及壓力測試仍待驗。

獨立的 TCP／子程序快照可見範圍問題尚未解決，故候選核心經 Swift 啟動時仍查不到 TCP／UDP 測試程序。Python 啟動是用來隔離缺陷的驗證環境，不作為產品啟動器的繞過方案。詳見 [程序查找診斷](process-rule-validation.md)。

## 重建與候選包

[build receipt](../evidence/process-udp-candidate-build.json) 保存固定 core commit、原始 sing zip SHA、patch SHA、候選 binary SHA、完整 build tags、測試與來源檔雜湊。以官方 Go 1.26.7 與原產品相同 tags／CGO 重建，保留 release LDFLAGS；[版本對照](../evidence/process-udp-version-check.txt) 已核對。版本字串仍為 1.14.0，**它是本地修改版，須以 patch／receipt／SHA 區分，不能宣称官方原版。**

[重建腳本](../../scripts/build_patched_core.py) 從固定 archive／zip 解出全新隔離目錄，套用 patch、執行 race 單元檢查，再重建完整核心；與驗證過的候選 binary SHA 完全相同。見 [重現輸出](../evidence/process-udp-repro-build.txt)。既有 module cache 的離線重用不等同重新審計所有依賴；上游及 toolchain 下載來源見 [環境紀錄](../evidence/core-rebuild-environment.json)。

[候選打包腳本](../../scripts/package_core_candidate.py) 複製既有驗證產品包，只更換候選核心與對應 agent 路徑，保留 sandbox worker，完成 ad-hoc deep／strict 簽章檢查；沒有一般啟動或服務註冊。[候選包 receipt](../evidence/product-process-candidate-package.json) 列出基底、來源與簽章後 SHA。候選 TCP／UDP 關閉證據分別保存於 [TCP](../evidence/connection-process-candidate.json)／[UDP](../evidence/udp-connection-process-candidate.json)，不覆蓋原產品驗證回條。

## 重現

先從已驗證下載與快取重建；腳本不下載套件、不安裝 Go、不取代 Vendor 或既有 App：

```sh
python3 scripts/build_patched_core.py
```

輸出 receipt 中的 `core` 是新建候選路徑。用該路徑作為下列第一個參數；這些是工程測試，不能代替 GUI／系統接管驗收：

```sh
python3 scripts/fixtures/process_udp_checks.py <candidate-core> <udp-receipt.json>
.build/out/Products/Debug/ProtocolChecks <candidate-core> <rules-receipt.json> --rules
```

第二條目前仍會揭露六項程序正向失敗，不是通過指令。UDP source tuple 修復可獨立整合；F19 驗收仍須解決原生啟動路徑的程序可見範圍問題，不能因 F18 來源埠修復而改列通過。

## 已整合的產品版本

後續 40 項 IPv4／IPv6、TCP／UDP SRC-IP／SRC-PORT 真流量對照證明來源修復可獨立改善 F18；原始核心 34 項通過、本地產品核心 40 項全部通過。產品選用 manifest、原樣保留的官方核心、封裝 attribution、About 識別與最新 30 項 runtime／11 個協定回歸，詳見 [source-rule-validation.md](source-rule-validation.md)。上述較早候選檢查表保持歷史執行結果，不改寫成新包實測。
