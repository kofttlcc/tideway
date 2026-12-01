# 受保護核心載入與程序綁定

更新：2026-09-11。新增 `TrustedCoreInstallation` 與內部 `ProtectedDirectory`／`ProtectedRegularFile`，提供正式 helper 日後讀取已安裝核心的固定入口。已接入 `ManagedCore` observation API，正式 helper host、安裝器與 Agent client 尚未接入。

## 正式入口與信任來源

`openInstalled(versionID:expectedTeamID:)` 只讀取 `/Library/Application Support/Xiliu/CoreVersions/<lowercase UUID>/manifest.json` 與同目錄 `sing-box`。目錄鏈須由 root 擁有，禁止 group／other 寫入、setuid／setgid 及允許修改的 ACL；每層使用 `openat`、`O_NOFOLLOW` 與保留的 descriptor 核對名稱及 inode，不透過符號連結。Team ID 必須由服務端取得自己的已驗 Apple 簽署身分，不得信任 IPC、環境或 manifest 自報的 Team ID。此來源責任仍待正式 helper 整合落實。

manifest 僅允許九個欄位，拒絕重複／跳脫後重複鍵、未知欄位、版本及 ID 不符。固定要求 sing-box 1.14.0、profile schema 1、helper interface 1、既定 signing identifier；SHA256／CDHash 格式均嚴格檢查。metadata 上限 16 KiB，核心上限 256 MiB，必須非空、regular、單一 hard link，核心另須 owner execute。

SHA256 從保留的檔案 descriptor 分塊計算；Security 驗證 Apple anchor、服務端 Team、identifier 及同一 manifest CDHash，並核对實際簽署資訊。核對前後重驗目錄 namespace、檔案 inode、大小、mtime／ctime、所有權、mode 與 ACL。保留物件再次使用時也重驗；換 inode、內容／metadata 變化、祖先改名或權限升級均拒絕。

`observe(ManagedCore, expectedUID:)` 要求 supervisor 使用該固定 executable URL，先重驗安裝內容，將保留的 SHA／CDHash／簽署 requirement 交給自有子程序觀察，再重驗安裝與程序。它不執行安裝、啟動或網路接管。已發出的 observation 本身仍需由呼叫端搭配安裝物件重驗；沒有新增背景 watcher，也不宣稱檔案修改會自動撤銷所有既有 lease。

## macOS ACL 與路徑修正

使用成功的 `fstatx_np` 與 `filesec_query_property(FILESEC_ACL)` 區分「没有 ACL」和讀取失敗。存在 ACL 時取出 ACL、呼叫 `acl_valid` 並逐項核對，任何 allow mutation 權限即拒絕，不依賴使用者／群組解析。read-only allow 與保護性的 deny 可接受；最多 128 項。查詢失敗、無法列舉及不認識的 entry 一律拒絕。

此處依 Apple 開源實作與本機 SDK 核實：`acl_get_fd_np` 在屬性不存在時可能回傳 ENOENT；`acl_valid_fd_np` 是回傳 ENOTSUP 的 stub。不能用前者的 nil 直接推論錯誤，也不能用後者當有效性判定。參考 [ACL fd 讀取](https://raw.githubusercontent.com/apple-oss-distributions/Libc/main/posix1e/acl_file.c)、[ACL validator](https://raw.githubusercontent.com/apple-oss-distributions/Libc/main/posix1e/acl.c)、[filesec 屬性](https://raw.githubusercontent.com/apple-oss-distributions/Libc/main/gen/filesec.c)、[fstatx 實作](https://raw.githubusercontent.com/apple-oss-distributions/Libc/main/sys/statx_np.c)。

測試私人目錄以 `realpath` 取得實體路徑；不使用會將 `/private/var` 重寫成 `/var` 的 Foundation standardization 來判定合法性。正式 reader 仍逐段拒絕 symlink、`.`／`..` 和空的中間成分。ACL fixture 使用 native API 及固定合成 principal，沒有 chmod 子程序；檢查的是所有 allow mutation 都拒絕，不聲稱該 principal 具有實際登入權限。

## 驗證結果

完整 Swift package build 通過。[167 項原生檢查](../evidence/native-trusted-core-checks.txt) 全部通過，相較前批新增十二項：

1. 保留 descriptor 讀取及 pin 核對成功，未啟動程序拒絕。
2. 未知、重複、跳脫重複、版本／ID／Team 不相容 manifest 拒絕。
3. 錯 SHA／CDHash，以及以 ad-hoc 冒充 Apple requirement 拒絕。
4. 可寫祖先／核心／manifest、錯 owner、不可執行核心拒絕。
5. symlink 路徑／核心與 hard link 拒絕。
6. FIFO 不阻塞讀取；空或過大 manifest 拒絕。
7. 核心 inode 替換、原地 manifest 改動被偵測。
8. 保留 FD 後祖先改名被偵測。
9. read-only allow 與 deny ACL 接受。
10. write、writeattr、writesecurity、delete_child ACL 拒絕。
11. 保留物件後祖先 ACL 升級被偵測。
12. 正式入口固定路徑／owner／Apple policy，沒有私人目錄 fallback。

[六項真核心檢查](../evidence/core-trusted-installation.json) 亦全部通過：使用目前產品包 sing-box 的私人副本，讀回來源 SHA 一致；未啟動／不同 supervisor 拒絕；API 確認 1.14.0；manifest pin 綁定正在執行的核心及 mixed／API／DNS 三個 TCP listener；修改 manifest 後拒絕新的 observation；停止並 reap 後舊 observation 失效。文字回條見 [core-trusted-installation.txt](../evidence/core-trusted-installation.txt)。

測試使用一般使用者擁有的臨時目錄與 ad-hoc 核心，由 internal `@testable` 共用 reader 執行。manifest 中的測試 Team 字串不是 Apple 身分；正式 public factory 保持 root／Apple 要求。本批沒有建立 root 安裝、服務註冊或系統網路寫入。先前測試曾因 ACL API 和 Foundation 路徑假設失敗，均已修正並以最後全數通過的執行結果覆核。

## 尚未驗收

正式 root 安裝器、已簽署 helper 的 Team 身分來源、peer 綁定、啟動前後核對整合、timer、loaded-config／代理／resolver live probe、系統 DNS 53、TUN、GUI 常駐及日常穩定性仍待完成。驗證有時間窗口，不提供對抗 root 同時改寫的原子檔案系統交易，也不證明核心實際載入的配置與 manifest 相同。同步檔案／Security API 沒有強制截止能力。程序規則的六個既有正向失敗未在本批修復。

本批只重跑完整原生檢查及新增真核心模式；其他產品／協定／DNS／規則／GUI 歷史結果保留原版本，不宣稱重新驗證。程式、回條與執行檔雜湊見 [trusted-core-validation.json](../evidence/trusted-core-validation.json)；逐項需求見 [驗收矩陣](acceptance.md)。

```sh
.build/out/Products/Debug/XiliuChecks
.build/out/Products/Debug/ProductChecks .build/Xiliu-20260911-065439-346406.app/Contents/Resources/sing-box --trusted-core
```

後續 [核心退出與停止流程](core-exit-lifecycle.md) 增加 ManagedCore 永久 shutdown 與停止中 child registry，並重跑 167 項原生檢查。本文六項可信載入真核心回條保留原執行版本，不宣稱該獨立模式於後批重跑。
