# 程序規則：早期失敗診斷

歷史診斷：2026-09-11，macOS 27.0／Darwin 27.0.0，固定 sing-box 1.14.0。下列失敗與推論按當時版本保留。後續本地程序核心已使 63 項規則及 16 項 IPv4／IPv6 程序案例通過，見 [最新整合與剩餘限制](process-owner-fallback.md)；F19 仍為部分驗收。

## 當時結果

新增十項真流量觀察：TCP 名稱／完整路徑各有正反例，另有 AND／OR 組合；UDP 名稱／完整路徑各有正反例。TCP 由本測試程序內的 libcurl 建立連線，要求的 hostname 不會被終端代理轉送；UDP 使用同程序的 SOCKS5 association 與 nonce echo。沒有向核心填入預設程序名稱或模擬查找結果。

**六個正向案例失敗，四個不命中案例通過。** TCP 正向錯落 FINAL 的 B 出口；UDP 正向被 FINAL 拒絕，endpoint 沒有收到資料。反例在同樣查找失敗的環境下通過，因此不能單独證明 matcher 正確。完整規則套件有 63 項，原有 53 項仍通過，合計 57 通過、6 失敗；退出碼為 1。

| 執行 | 證據 | 結果 |
|---|---|---|
| 外層工具沙盒內 | [JSON](../evidence/process-rules-sandbox-before.json)／[文字](../evidence/process-rules-sandbox-before.txt) | 同樣六個正向失敗 |
| 經工具審查允許於外層沙盒之外 | [JSON](../evidence/process-rules-unsandboxed-before.json)／[文字](../evidence/process-rules-unsandboxed-before.txt) | 仍然六個正向失敗，不能歸因於外層沙盒 |
| 最終版本完整套件與程序診斷 | [JSON](../evidence/rule-checks.json)／[文字](../evidence/rule-checks.txt) | 保留原始預期與每個程序案例的核心日誌，不把失敗改成預期通過 |

核心日誌出現 `failed to search process: process not found`。診斷保留測試 PID、實際 executable 完整路徑、固定核心 SHA；每個案例使用獨立核心並回收。日誌只取本案例最後 24 行，可能包含本機介面資訊，證據保持本地。

## 已排查與未確定

固定版 [router.go](https://github.com/SagerNet/sing-box/blob/v1.14.0/route/router.go) 在存在程序規則時自行啟用 searcher，故沒有為了測試添加冗餘 find_process。Darwin 查找由 [searcher_darwin_shared.go](https://github.com/SagerNet/sing-box/blob/v1.14.0/common/process/searcher_darwin_shared.go) 讀 socket snapshot，再匹配來源／目的 tuple；[process_cache.go](https://github.com/SagerNet/sing-box/blob/v1.14.0/route/process_cache.go) 決定傳入的來源及原始目的位址。

### TCP：已定位到子程序的快照可見範圍，觸發條件未定

延長受控 HTTP 回應後，父測試程序的 sysctl 與 core connection API 同時看見相同 loopback 來源埠；實際 caller PID／路徑正確，核心 process 欄位仍空、出口仍是 B。見 [真 socket 對照](../evidence/process-rules-live-sockets.json)。

從固定 commit `0b8995879f29a9b98ee027bc17b75e101445b238` 以 Go 1.26.7 重建的未修改診斷核心，仍重現十項中的六項失敗，見 [重建基線](../evidence/process-rebuilt-baseline.json)。只在另一份隔離 source 中加入快照長度、步幅、旗標計數及「符合本次 loopback 來源埠」記錄，沒有改 matcher。觀察如下：

| 對照 | 直接觀察 | 證據 |
|---|---|---|
| Swift ManagedCore → 診斷核心 | TCP 原始回傳 2,512 bytes、步幅 616、四項記錄；搜尋 tuple 和父程序真連線相符，但缺少該來源埠 | [快照形狀](../evidence/process-core-snapshot-shape.json) |
| Python → 同一診斷核心 | TCP 快照 111 項；四個真 GET／CONNECT 案例找到測試 PID／完整路徑，命中 process rule | [Python 對照](../evidence/process-core-tuples-python.json) |
| Swift ManagedCore → C exec wrapper → 診斷核心 | 核心執行前，TCP 預估 86,904 bytes，實際讀回 48 bytes（只有兩個 header）；UDP 同樣 48。sysctl 均成功、UID/EUID 均 501；核心監聽後出現自身三項記錄 | [啟動前後](../evidence/process-launch-snapshot.json) |

上述關鍵對照均經正常工具審查於外層沙盒之外執行；未修改產品權限或核心啟動器。更早的外層沙盒內試跑另有保留，不能混作相同環境。C wrapper 重設繼承 signal mask 的隔離對照未改善六項失敗，見 [signal mask 對照](../evidence/process-launch-reset.json)；不能宣稱 signal mask 是原因。

這定位了「子程序收到的清單缺少父程序連線」，排除了以修改 tuple 或解析步長解決本次 TCP 失配的做法；**尚未證明哪個 macOS 條件造成資料範圍不同**。Apple 公開 [PCB 枚舉程式](https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/netinet/in_pcblist.c) 未提供可直接對應這次結果的 self-only 條件；它也不能代表本機 Darwin 27 全部實作。不得把 Python 啟動方式當產品繞過方案，也不能推定 root／簽署即可修復。

### 新增排除：執行緒身分、除錯 entitlement 與 Swift 啟動方式

在 `ManagedCore.start` 前的同一個同步 spawn 執行緒讀取 UID／EUID、GID／EGID 及 `pthread_getugid_np`：UID／EUID 為 501，GID／EGID 為 20；後者回傳 -1／ESRCH，沒有讀到執行緒身分覆寫。此後到 `posix_spawn` 之間沒有 await。見 [執行緒身分](../evidence/process-spawn-thread.json)。這不排除未觀察到的 MAC／responsibility policy。

獨立同 bytes 副本與另一份空 entitlement、hardened runtime 的 ad-hoc 簽章副本，皆得到同樣缺少父程序 socket 的結果：[副本](../evidence/process-copy-launch.json)、[hardened 對照](../evidence/process-hardened-launch.json)。未修改原產品簽章或放寬系統保護。

另用 [最小 C launcher](../../scripts/fixtures/process_c_launcher.c) 分別從 C main 與 pthread 呼叫 `posix_spawn`，僅執行診斷 wrapper 的 `version`；兩者 TCP／UDP 預估數萬 bytes，但實際同樣只回 48 bytes。見 [C 啟動紀錄](../evidence/process-c-launcher.txt)。因此這個啟動前快照現象不需要 Swift／async main 才會發生；C version-only 檢查不代表分流測試。

[本批診斷雜湊](../evidence/process-launch-exclusions.json) 保存實際保留副本、wrapper、source 與證據檔。這些診斷 exit 0 只表示完成記錄；`actual: unexpected` 仍是未命中程序規則，不能轉算通過。原生 63 項規則的六個正向失敗仍未修復。

### UDP：SOCKS association 的來源埠傳錯

同一 Python 對照中，實際 UDP socket 來源是 `127.0.0.1:60367`，SOCKS 控制連線來源是 `127.0.0.1:57323`。核心以 network=udp 查找後者，因此找不到該 UDP 程序。固定依賴 [sing v0.9.0-beta.4 handshake.go](https://github.com/SagerNet/sing/blob/v0.9.0-beta.4/protocol/socks/handshake.go) 在讀完第一個 UDP 封包後，仍把原 TCP `source` 傳給 `NewPacketConnectionEx`；[serverPacketConn](https://github.com/SagerNet/sing/blob/v0.9.0-beta.4/common/bufio/bind.go) 實際已記錄 datagram 來源，但沒有交給 handler。

此獨立問題已有隔離修復候選：傳遞真 UDP endpoint、固定第一個 sender 並拒絕不同來源埠。9 項 Python 真 UDP 分流／關閉測試與 3 項 race 單元檢查通過，完整 tags 核心也通過 11 個協定、49 項 DNS 與 30 項 runtime 回歸；但 Swift 啟動的 63 項規則仍有同樣六個程序正向失敗。上述為較早候選結果。後續已將相同 UDP 修復納入本地產品核心，40 項來源規則全部通過；程序可見範圍問題仍未解決，詳見 [UDP 修復與整合](udp-association-fix.md)。

完整 GUI 應用程序、跨使用者、IPv6 程序識別、bundle 範圍與 TUN 仍無驗收證據。查不到的程序保持未知，不補造名稱或路徑。

### 隔離重建與供應來源

[環境與下載雜湊](../evidence/core-rebuild-environment.json) 保存官方 Go 1.26.7 archive SHA、固定核心 commit archive SHA；前者對照 go.dev 發布值，後者是本次固定下載的完整性記錄，不是上游簽章。Go、module cache、telemetry-off 設定都位於本專案 `.build`。診斷只用 `with_clash_api`，不等同產品完整 release tags，也沒有取代 Vendor 核心。

[重現腳本](../../scripts/fixtures/build_process_core_probe.py) 由已下載固定 archive 解出新目錄，套用 [唯讀診斷 patch](../../scripts/fixtures/process_core_snapshot.patch)，編譯核心與 [C wrapper](../../scripts/fixtures/process_launch_wrapper.c)，輸出各自路徑與 SHA。它使用既有 module cache 及固定 go.sum、`-mod=readonly`，不是一次重新審計全部 cache；完整 `go mod verify` 因離線缺少非本次 build 所需 module metadata 失敗，保留 [失敗紀錄](../evidence/process-core-repro-build-before.txt)，未將其當作通過。[最終重現 build](../evidence/process-core-repro-build.txt) 已成功。這些 binary 只供診斷，不包含行為修正。

## 重現

以下指令目前預期揭露失敗，不是通過指令；正式修正後應以原始正向預期全部通過。

```sh
.build/out/Products/Debug/ProtocolChecks Vendor/sing-box-1.14.0-darwin-arm64/sing-box docs/evidence/process-rules-diagnostic.json --process-rules
.build/out/Products/Debug/ProtocolChecks Vendor/sing-box-1.14.0-darwin-arm64/sing-box docs/evidence/rule-checks.json --rules
```

前述早期程序診斷批次僅擴充測試、隔離核心重建與證據；當時沒有變更產品。後續本地 UDP 核心整合與新包回歸另見 [來源規則與產品整合](source-rule-validation.md)，不改寫早期診斷回條。所有批次均未註冊服務或修改系統代理、DNS、路由。

後續 UDP-only 產品包當時的 [63 項原生規則回歸](../evidence/rules-udp-integrated.json) 仍為 57 通過、相同六個程序正向失敗，退出碼 1。40 項來源 IP／埠的通過只證明來源 tuple 修復，不能當成程序查詢已恢復。
