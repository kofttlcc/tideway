# 程序規則：本地 libproc fallback 與產品整合

更新：2026-09-11。產品核心採用 `sing-box-1.14.0+xiliu.process-owner.1`，保留先前 SOCKS UDP 來源修復。**新包的 63 項規則及 16 項 IPv4／IPv6 程序分流全部通過**；原先六個程序正向預期保持原值。F19 仍為部分驗收，高併發、GUI 應用與 TUN 等範圍尚未完成。

## 修正內容

1. 原核心在本機子程序中讀到的 sysctl PCB 清單缺少父程序 socket。新查詢只在重新讀取後仍回報 `ErrNotFound` 時，追加公開 `libproc` 的同 effective UID 行程／FD 掃描；既有 sysctl 成功結果維持原行為。
2. 完整讀取 BSD 身分與 socket 結構，依 family／type／protocol／union kind、來源與目的 tuple 匹配。TCP 只接受 ESTABLISHED；未連接 UDP 可接受 unspecified remote／wildcard local，connected UDP 必須核對 remote。多 PID 或不同 socket 同時匹配時回傳未知；同 PID 的同 socket duplicate FD 可合併。
3. 候選保留 task-name right，核對 audit token、socket handle 與 generation，再以 `proc_pidpath_audittoken` 取得路徑，最後重驗 token。取得不到身分、候選消失或資料改變均不回傳 owner。這是歸屬觀察，不能用作授權或驗證發送者身分。
4. `proc_listpids` 包含已退出待回收程序。BSD 查詢使用 Apple 支援的 zombie 參數，完整讀回後跳過 `SZOMB`；沒有把 permission denial 當成「沒有 socket」。首次完整掃描因此失敗，修正後自身 UDP 與真核心路由查詢成功。
5. mixed 入口新增僅供程序查詢的 `ProcessLookupDestination`／`ProcessLookupNetwork`，值來自實際連線的 `LocalAddr()`。HTTP／SOCKS TCP 查 client → proxy，SOCKS UDP 查 datagram client → relay；payload 的最終目的地、OriginDestination 與分流 network 保持各自語意。獨立 http／socks 入口未加入此修改。

## 成本與未知結果

- 每次最多 4096 個 PID、每程序 8192 個 FD、合計 65536 個 FD；滿 buffer／格式不符／未完成讀取不會產生半份 owner 結果。
- 整次掃描在 syscall 之間檢查 100 ms monotonic deadline；單次 syscall 本身不是可中斷的硬期限。三份 heap inventory 與 task right 由共同出口回收。
- 同時只允許一次掃描，完成後有 100 ms 間隔，不另加 positive-owner cache。上游 route cache 仍為 256 筆／200 ms。
- 節流、併發、deadline、查詢遭拒或 inventory 變動會回傳未知；上游也可能暫存這個失敗。在 burst 中可能暫時不匹配 PROCESS 規則而落到後續規則，**不能將序列案例通過宣稱為高併發完整可用**。
- 掃描前後 PID 清單相同及候選重验不構成原子 FD inventory。結果只表示掃描期間觀察到且重驗成功的同 UID socket holder；未證明全系統唯一發送者，亦未涵蓋惡意 FD 轉移。

## 真流量證據

| 驗證 | 結果與實際觀察 |
|---|---|
| [原有 63 項規則](../evidence/rules-process-integrated.json)／[文字](../evidence/rules-process-integrated.txt) | 63／63；包含原先六個程序正向、四個反例與 53 個其他規則。UDP 另外要求已送出一包，核心仍存活且認證 API 1.14.0 可回應 |
| [16 項 physical transport](../evidence/process-transport-process-integrated.json)／[文字](../evidence/process-transport-process-integrated.txt) | IPv4／IPv6 × TCP／UDP × PROCESS-NAME／PATH × hit／miss；正反例都要求核心日誌識別到此測試程序，不能靠查詢失敗通過負例 |
| [C 受控 OS 故障案例](../evidence/libproc-owner-unit.txt) | 63／63；這些是假 libproc／Mach 回應，驗證 shared holder、FD／generation 重用、exec／UID 改變、拒絕、截斷、deadline、wrong union／protocol、root／setuid 等邊界；不是 63 次實機路由 |
| [產品來源選擇檢查](../evidence/product-process-core-selection.txt) | 13／13；保留九項既有檢查，新增雙 patch 封裝、缺檔、bytes 修改、receipt SHA 不符拒絕 |

16 項測試從保留的真 socket 經 `dup` 建立連線。TCP payload 是 IPv4 literal，UDP client 的 physical relay 可以是 `::1`，最終 endpoint 仍為 127.0.0.1；因此 IPv6 欄位表示真 IPv6 client → mixed／relay，不是只在 payload 裏放 IPv6 字串。沒有向核心注入程序 metadata。每案使用全新核心，不能用這些结果宣稱 cooldown／cache 下的連續大量連線已驗收。

完整核心更換回歸亦已通過：[來源 40](../evidence/source-rules-process-integrated.json)、[協定 11＋2](../evidence/protocol-process-integrated.json)、[DNS 49](../evidence/dns-process-integrated.json)＋[detour 54](../evidence/dns-detour-process-integrated.json)、[產品 30](../evidence/product-process-integrated.txt) 及 [退出 10](../evidence/core-exit-process-integrated.json)。[執行清單](../evidence/process-integrated-run.json) 保存各次退出碼、時間、同一包內 core SHA 及兩個 probe SHA；前批原生 167 項未重跑。

## 失敗紀錄與差异

[第一輪](../evidence/process-libproc-initial.json) 六個正向仍失敗；[階段診斷](../evidence/process-libproc-diagnostic.json) 指向 BSD 查詢，[唯讀彙總查詢](../evidence/process-libproc-inventory-observations.json) 發現兩個 ESRCH，使用 zombie 參數後全部 BSD 記錄可讀。修正 zombie 後，[候選](../evidence/process-libproc-candidate.json) 的 TCP 全部通過，UDP 兩個正向仍失敗。UDP 探針使用 connected socket，remote 是 relay，原 route lookup 卻用 payload 目的地；分開兩個 endpoint 後，[十項原案例](../evidence/process-libproc-endpoint.json) 全部通過。

前述候選回條各自記錄實際 core SHA。`process-libproc-candidate.json` 對應的中間 binary 後來由迭代 build 覆寫，不能拿現有同名路徑重現該 SHA；正式 archive 重建輸出與產品來源另有固定回條。早期 sysctl 問題的原因仍未確定，見 [保留的失敗診斷](process-rule-validation.md)。

## 產品來源與重現

來源核心：`Vendor/xiliu-core-1.14.0-process-owner.1/sing-box`。新 patch：[sing-box libproc／endpoint](../../Vendor/patches/sing-box-v1.14.0-libproc-owner.patch)；既有 [sing UDP patch](../../Vendor/patches/sing-v0.9.0-beta.4-udp-source.patch) 保留。打包核對兩個 patch 與 build receipt 的 SHA，連同 LICENSE、NOTICE 和 distribution manifest 封裝；base version 1.14.0 不代表未修改的官方 binary。

產品包：`/Users/lijt/項目/macos代理/.build/Xiliu-20260911-104057-881314.app`。

包內核心 SHA-256：`f922dd2c1db1f065337175b59b85f2c02c44c13fbad08e826c8d7e97990c0b9c`。來源、ad-hoc 簽章後 bytes 與包內檔案清單見 [打包回條](../evidence/product-package.json)。未安裝或註冊服務，沒有系統代理／DNS／路由修改。

```sh
python3 scripts/build_patched_core.py --process-owner
python3 scripts/test_product_core.py
python3 scripts/package_product.py
.build/out/Products/Debug/ProtocolChecks <app>/Contents/Resources/sing-box <receipt.json> --rules
.build/out/Products/Debug/ProtocolChecks <app>/Contents/Resources/sing-box <receipt.json> --process-transport
```

重建腳本在新 `.build` 目錄解壓固定 archives、保留原 UDP race 測試、以 patch 後 C source 執行 63 項受控測試，再用 Go 1.26.7／完整 tags／CGO 編譯。使用既有離線 module cache，不是全部依賴重新審計。重建本身不改 Vendor 選用；本批產品選擇由 `Vendor/product-core.json` 明確記錄。

舊官方 binary 與 `Vendor/xiliu-core-1.14.0-udp-source.1` 保留；[先前選用 manifest](../evidence/product-core-before-process-owner.json) 及 [先前產品回條](../evidence/product-package-before-process-owner.json) 可覆核。回復須在停止核心後還原該選用檔並另建產品包，本批未執行回復或切換使用者常駐服務。

未驗收：GUI 應用／bundle 歸屬、root／跨使用者、TUN SYN／SYN_SENT、mapped IPv6／scoped IPv6、burst 命中率、1 萬規則／100 連線效能、常駐服務與真系統接管。F19 保留部分狀態。

## 公開依據

本機 SDK `libproc.h`、`sys/proc_info.h`、`sys/proc.h` 核對公開 ABI；[Apple libproc wrapper](https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/libsyscall/wrappers/libproc/libproc.c) 支持返回值／audit-token path 契約，[Apple proc_info](https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/kern/proc_info.c) 支持清單與 zombie 參數。上游是 [Darwin searcher](https://github.com/SagerNet/sing-box/blob/v1.14.0/common/process/searcher_darwin_shared.go) 與 [route process cache](https://github.com/SagerNet/sing-box/blob/v1.14.0/route/process_cache.go)。Apple main source 不是本機 kernel binary 的逐位元證明；以上實測另以本機回條限定。
