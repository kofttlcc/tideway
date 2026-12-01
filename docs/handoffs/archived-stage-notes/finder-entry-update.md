# 固定 Finder 入口更新與回復的可覆核步驟

本交付選用完整 reviewable 步驟，不在本次 source patch 中自動操作 Finder／Applications。實際入口更新是獨立、尚未批准的系統動作；installer 或 helper exit=0 不代表此步已完成。完成後再宣告一般入口更新已驗收。

固定入口 `/Applications/汐流.app` 是 1056 bytes、UID 501／GID 80、0644、單 link 的 regular Finder alias，沒有 directory／symlink。本 worker 唯讀核對 data-fork SHA `d0d9b1e5d93a242d2e298384aa5fd1de6c545a0622c730c12c186d789b6fc0b8` 及 FinderInfo xattr pins；沒有自行解析或寫入 alias。T0 回報現 target 為固定舊 r1。詳細 metadata／inode／xattr SHA 在 `alias-source-pins.json`，執行時仍須重新核對，不能只依此快照。

只支持以下常數，不接受 caller 任意路徑、release 或 alias 目標：

| 角色 | 精確位置 |
| --- | --- |
| 一般入口 | `/Applications/汐流.app` |
| 舊 App | `/Library/Application Support/XiliuLocal/versions/20261008-local-self-use-tun-1-r1/Xiliu.app` |
| 新 App | `/Library/Application Support/XiliuLocal/versions/20261009-function-completeness-1-r1/Xiliu.app` |
| staging／交換後保留的原 alias | `/Applications/.汐流-r1-before-20261009-function-completeness-1-r1.alias` |

1. **先完成新版本驗證。** 主代理完成 matching App／agent／helper 封裝、Installation.json 與 final package pins，並在獲得人類系統操作批准後執行固定 update。新 payload／daemon 必須精確 matching，root transaction 為 committed，原 worker 的取消／join／恢復已確認，State 葉身分與原資料保持。未完成以上條件，不建立或切換一般入口。由精確新安裝路徑實讀 App executable SHA／CDHash／identifier，驗證完整 bundle seal；值必須與人類批准的最終 package 一致，不能用 C8、C9 或舊 preparation。
2. **讀回舊入口及保留界線。** 檢查 `/Applications` descriptor、當前 alias 是 regular file、單 link、非 symlink，UID／GID／mode、inode、data-fork／FinderInfo xattr 與重新核定值符合；以 Foundation `URL(resolvingAliasFileAt:options:[.withoutUI,.withoutMounting])` 解析，標準化的 target 必須精確等於上表舊 App。不得把同名 directory、symlink、不同目標、被修改的 alias 或未知 resolver 結果當作可覆蓋入口。保留位置已存在時停止，不能覆寫或刪除。
3. **製作真正 Finder alias。** 在固定保留位置（此時須不存在）用新固定 App URL 的 `bookmarkData(options:[.suitableForBookmarkFile],includingResourceValuesForKeys:nil,relativeTo:nil)`，再用 `URL.writeBookmarkData(_:to:options:[.withoutOverwriting])` 建立 alias。API 已按本機 SDK `Foundation.framework/Headers/NSURL.h` 核對；不得使用 `ln -sf`、symlink、任意腳本 URL 或手寫 bookmark bytes。核對新 alias 的 regular 型態、Finder alias resource flag、非 symlink；以 withoutUI／withoutMounting 解析，target 必須是新固定路徑。這時普通入口仍指舊版，失敗只保留新 staging alias。
4. **原子交換並回讀。** 保持 `/Applications` directory FD 與舊／staged alias FD，重新核對兩個 basename 的 descriptor inode、SHA、xattrs／解析目標及最終新 code pins。使用 Darwin `renameatx_np(directoryFD, stagedBasename, directoryFD, "汐流.app", RENAME_SWAP)`，再 fsync directory；不得先刪舊入口。交換捕獲的舊 inode 現在位於固定保留位置，data fork／FinderInfo／owner／group／mode 保持（rename 的 ctime 可變）；普通入口捕獲 staged 新 inode。重新解析兩邊 alias：入口→新 App、保留件→舊 App，並重新核對新 App code pins。任何交換／保存／解析／identity 結果不明都標 UNKNOWN，保留兩檔，不啟動 App，不盲目交換回去或刪除。
5. **保存普通入口驗收證據。** 記錄執行前後兩個 alias path、inode、SHA／xattr SHA、解析出的精確 target、兩版 code pins、批准來源及 phase，放到本包允許的 evidence 範圍；不輸出真實 State 內容。取得正常開啟 App 的授權後，從入口啟動並以 PID executable／bundle path、SHA／CDHash／agent pairing 確認實際使用新 immutable version。只核對 alias target 不能代替實際從普通入口開啟的證據；開啟不含自動 TUN 套用。

**回復。** 先依固定 rollback 管理包完成當前 helper 停止／join／restored gate，再使 daemon 及 root transaction 回到 r1／rolledBack。舊 r1 全 inventory／manifest／code pins 必須仍核定，普通入口仍是已保存的新 alias，保留件仍是原 1056-byte alias 的精確 inode／bytes／FinderInfo；UNKNOWN 不作入口交換。對相同兩個固定 basename 再做 RENAME_SWAP／fsync，入口回到原 alias inode 與舊 r1 target，新 alias 保留在相同隱藏位置。重新解析及核對舊 code identity，按批准執行正常入口開啟；不移除新版本，不刪 alias，不把舊 State 快照覆蓋回來。若使用者已改普通入口／保留件，保留變更並停止，另由 T0 列出具體目標及回復方案取得批准。

**所需正負驗證（未執行）。** 正常新 alias 指向精確新 App、原 alias inode／data fork／FinderInfo 可回復、實際普通入口開啟新／回復後舊版；缺新 commit／code pin 改變／同名 directory 或 symlink／未知原 alias target／保留位置已存在／別名被修改／解析 stale／directory 或 inode 競態／fsync 不明一律停止與保留。可先在自建 `/private/tmp` alias 用同一 Foundation 方法做格式及交換演練；不得以此替代 `/Applications/汐流.app` 最後實讀及正式入口驗收。

目前狀態：步驟已準備，alias 最終解析／交換／原件保留／正常入口開啟皆**未驗證**；`/Applications` 未寫入，Finder 未操作，App 未啟動。
