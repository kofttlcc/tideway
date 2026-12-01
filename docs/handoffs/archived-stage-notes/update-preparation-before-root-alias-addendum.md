# 保留舊版及真實 State 的 immutable version 更新準備

2026-10-09，FUNCTION-COMPLETENESS-1 更新準備包。**固定 r1→`20261009-function-completeness-1-r1` 的隔離 source／packager／rollback 實作已交付，尚未整合、編譯、封裝或實際更新。** T0 已接受固定版本及 State 保留界線，並批准準備匹配的新 helper。現有初裝包的既存 BASE／State／daemon conflict guards 保持；candidate8 的 frozen App／agent／舊 helper bytes 不作新路徑信任證明。

唯讀準備階段的來源 pins 在 [update-preparation-source-pins.json](/Users/lijt/項目/macos代理/docs/evidence/function-completeness-1/update-preparation-source-pins.json)，保留原件，SHA `3147fcd5d243b149c814e20ec699b8a9424870b52487f571250a52c1281fb5e8`。公開安裝／candidate 中繼資料摘錄及 source 行號摘錄在 [.build/function-completeness-1/update-preparation](/Users/lijt/項目/macos代理/.build/function-completeness-1/update-preparation)。本次實作僅寫其 [implementation](/Users/lijt/項目/macos代理/.build/function-completeness-1/update-preparation/implementation) 內的 source 副本、patch、metadata template 及 owned 測試結果，並修訂本文件。真實 State 仍只在原唯讀階段 lstat 目錄葉；不列目錄、不讀 journal／service-state。未寫共用 staging／正式 source／cache，未查詢服務、啟動 App／agent／helper、簽署、build、pkgbuild、安裝、接管、改真實 State／服務或重跑基線。

**已核對的現況。** 已安裝 immutable version 為 `/Library/Application Support/XiliuLocal/versions/20261008-local-self-use-tun-1-r1`，Installation.json SHA 為 `3ec281a351b49dfa15c030a2c5bab0d8a6c9fe8b9b619b55521bbbef4868184b`。公開 daemon 仍精確指向該版本的 `Xiliu.app/Contents/Library/LaunchServices/NativeTUNHelper`，bytes 與版本內 Service 模板一致，SHA 為 `ebcaeed470bf3393505afe75e7f40f65f1361a650f6130bd028ac2182c25310b`。State 葉為 root、0700、非 symlink；其內容、journal phase、worker／服務存活及啟用狀態均為 UNKNOWN。本次沒有執行完整 installed inventory／ACL／runtime trust 驗證。

新候選身分以 [candidate8 final package.json](/Users/lijt/項目/macos代理/.build/function-completeness-1/bundles/candidate-8/package.json) 為主；已唯讀核對四個實際 executable SHA、codesign display 的 identifier／CDHash，均與 final package 相符。

| 元件 | 已安裝 r1 SHA-256 | candidate8 SHA-256 |
| --- | --- | --- |
| App | `f7bfe2a8e3a885530ebab6fd36bfbab34594110956b9eba6ea63732408b2b497` | `faf819733f4788261c6eaf484601e03eeb9d1db899bf5a598e72b98970e1407f` |
| agent | `4c8271c26e7d4168714cb0b1ac072fcc29fdeac84853a8d580fce0df5d07900a` | `c2865395992c116056a4f14090cd88be63e33a6b8cf1d4f618ec39d73fcae04b` |
| core | `6631b8fa3bd68c859f785f90035389cd89ae7367441d16b211bd5e96120edff8` | 相同 bytes |
| helper | `801df1d68167ebf946491c483bafac348b9a992443c177992d171fcb59d8492e` | 相同 bytes |

新 agent 的 CDHash 為 `cdd6d9e614287c4345be6606f5ad5213aaba5e7e`，identifier 為 `local.xiliu.native.runtime.8b1ac7137f4347259c2eb07a2b679316`；舊 agent 為 `0496418eb2b9584330173a37a0b7df0901556962`、`local.xiliu.native.runtime.59796fc7db1e415aa61049ffd9729dc1`。core／helper CDHash 分別保持 `21dca9dd03531dbeb3f63e5a874bd33ba901caa2`、`3c002aed1fb2dd84b10c3cbe71364b15188633e3`。完整 byte count／paths／identifier／CDHash 在 pins JSON。這是靜態身分讀回，不是 live peer／網路驗收。

candidate8 附有正式單筆 `official-1.14.2` registry；已安裝 r1 沒有該 registry。candidate8 final package 明示 `InstallerProduced=false`、`installed=false`。其 LocalInstallPreparation.json 仍指向舊 r1，僅作診斷資料，**不是新的 trust preparation 或可執行更新包證據**。

**必要的契約差異。** [NativeLocalInstallation.swift:9](/Users/lijt/項目/macos代理/.build/function-completeness-1/staging/Sources/XiliuNativeTransport/NativeLocalInstallation.swift:9) 固定 release／version；[verifyPayload:143](/Users/lijt/項目/macos代理/.build/function-completeness-1/staging/Sources/XiliuNativeTransport/NativeLocalInstallation.swift:143) 拒絕其他 contents.path，並核對同一 release、完整 root 保護 inventory、App／agent／core／helper pins 及 global daemon SHA。[NativeLocalServiceAdmin.swift:9](/Users/lijt/項目/macos代理/.build/function-completeness-1/staging/Sources/XiliuNativeTransport/NativeLocalServiceAdmin.swift:9) 只接受固定路徑 helper 的 finalize／disable／enable；finalize 明確拒絕既有 State／服務。[NativeTUNService.swift:184](/Users/lijt/項目/macos代理/.build/function-completeness-1/staging/Sources/XiliuNativeTransport/NativeTUNService.swift:184) 又核對 caller agent 的確切 executable 路徑、SHA、CDHash 及 execution identity。普通 App／agent 的私有 XPC 配對也有雙方精確 code requirements。

T0 已批准更新 installation policy 及匹配的新 helper source 準備；主代理後續統一整合並重建 App／agent／helper，core bytes 保持。candidate8 的 frozen pins 保留為功能候選參考，不能當未來重建更新包的 pins。修改 r1 manifest／payload、用 symlink／hardlink／環境參數轉向，或讓舊 helper 接受未知新 agent，均不符合本次更新目的及現有 trust 邊界。

**具體交付及整合。** 新 release 已固定為 `20261009-function-completeness-1-r1`，新 destination 為 `/Library/Application Support/XiliuLocal/versions/20261009-function-completeness-1-r1`。payload 只安裝這個新葉，目的地已存在或不明即拒絕；已留下完整新葉的中斷交易，改用版本內無 payload 的 `Management/update.pkg` 續行，不能重新覆蓋新葉。舊 r1 全樹及其 Installation.json／Service／Management 保留。更新包不包含、初始化、移動或遞迴 chmod／chown State；不處理使用者預設資料 `~/Library/Application Support/XiliuNativeEditor`。新路徑及管理模板採相同固定 system service，原 public API signatures、TUN request／response、journal／document formats 及 database schema 保持。

已在 source 副本完成的必要差異如下；主代理依 before pins 核對最新 staging 後套用 patch：

| 位置 | 必要差異與保持的拒絕條件 |
| --- | --- |
| 新增 `scripts/package_local_update.py` | 原 `package_local_self_use.py` 不改；只復用其安全 prelude／shell quoting。新 script 只接受固定 old／new release、owned candidate／delivery 路徑及必填的最終 App／agent／helper SHA／CDHash／agent ID，與 final package 實讀交叉核對；拒絕 C8／舊 helper、錯 core、混合元件、舊 preparation、替代 registry、symlink／hardlink／可寫檔及既存 destination。只製作新葉 payload、update／rollback／disable／enable 管理包及精確 receipt；沒有 install／launchctl／helper invocation／簽署動作。本包未執行其 `build` 子命令。 |
| `NativeLocalInstallation.swift` | 固定新 release 及唯一 previous r1；舊 manifest SHA 固定為已讀回 `3ec281…`、兩版 core 固定 `6631…`。保留 protectedFD／ACL／inventory／bytes／CDHash／daemon 驗證；只增加 package 內部 metadata／policy 方法，沒有 caller path／version 選項。transaction 與 helper recovery acknowledgement 位於新的 root-only Updates 管理葉，未改 TUN journal／database schema。首次 metadata O_EXCL 建立，未知原件不覆寫。 |
| `NativeLocalServiceAdmin.swift` | 既有 disable／enable 與停止／join／restored journal gate 保持。新 helper 的 finalize 明確拒絕，初裝仍由保留的原 r1 包負責。新增內部 update／rollback；固定 root helper self／子 helper／執行中 service PID 的 exact path／SHA／CDHash／execution 檢查，flock 單一 writer、durable phase、State device／inode／owner／group／mode 綁定及兩 daemon inode 綁定，RENAME_SWAP 原子交換並回讀捕獲原件。沒有任意 path／shell／core 選項。 |
| `NativeTUNService.swift` | begin／chunk／start 入場及 asynchronous check 完成後各有 committed transaction fence。hello／status／stop 與既有恢復仍可進行；未提交不能新接管。新 actor 在 listener 已 resume、recover 完成且 cleanupConfirmed 時，寫 root-only acknowledgement 綁定 manifest／daemon／helper instance／PID start time／boot ID，供 updater 提交 gate；不偽造普通 agent XPC。 |
| 新增 `NativeLocalDaemonExchange.swift` | 同一 production descriptor 函式處理已核定兩 daemon 的 RENAME_SWAP／fsync／inode／bytes 回讀，附固定 phase admit／restored policy。唯一 product caller 先以固定 `/Library` protectedFD／UID0／ACL／trust 驗證；低層只接收已驗證 FD 及固定 basename，沒有任意 root／uid override。獨立 harness 可由主代理在自建 `/private/tmp` 直接測真實函式，未納入可發佈 App／helper。 |
| `NativeTUNControls.swift` | 本 release 顯示「更新本機服務」，開啟新 update pkg；安裝樹內提供驗證／續行及回復 r1 的管理包入口。App 不讀 root-only Updates／State；status 如實只稱安裝檔已核對，root helper 決定交易入場。原 alert 批准、helper 啟用及另行 TUN 套用保持；本包 GUI 未驗證。 |

新 delivery 應包含新 sealed App／agent／helper、固定 core、單筆 registry、符合實際新 bytes 的 NativeRuntime.json／NativeTUN.json、全 inventory 的新 Installation.json、指向新 immutable helper 的 Service 模板，以及精確 update／rollback pkg。future final package／installer hash、root ownership 實讀及 transaction pins 才能構成更新 trust proof；舊 LocalInstallPreparation、未更新的 package receipt、candidate8 App SHA 或「helper 看起來一樣」不能代替。

1. **安裝前驗證與鎖定。** packager 對新 sealed delivery 做完整 identity／resource／registry 配對及 codesign 驗證；Installer preflight 核對固定 r1 manifest／daemon／helper，拒絕既存新葉。新葉 copy 完成後，新 helper 在任何服務／State 寫入前完整驗證兩版 root／ACL／no-link／inventory／manifest／元件組合，並建立 root-only `Updates/transaction.lock` 的 flock。固定 metadata 包含兩版 manifest、兩 daemon digest／inode、State 目錄身分、原 service-state enabled／disabled 語義及 phase；初次 O_EXCL 建立。不明啟用狀態、舊版或 metadata 都停止。payload 若先失敗，只留下新葉，舊服務與資料保持。
2. **停止與恢復舊責任。** 由現行可信 r1 GUI／helper 依既有 normal stop／disable 契約取消及 join owned check／worker；只有 `journal=nil`，或 phase 為 `restored`／`restoredPreservingExternal` 且 worker 已退出及 reaped，才能繼續。既有 disable 先禁止新 admissions，再停服務；恢復不明時不 bootout、不換 daemon、不啟用新 helper。當前真實狀態未知，本包不預先假設它是乾淨的。
3. **已新增版本的持續回讀。** 新 helper 在每次 phase 變化前後核對完整 immutable payload、State 葉身分及 metadata 固定欄位。舊版 hash／inode 持續保持；BASE／versions 祖先與 State 權限保持。部分新葉或 phase 寫入失敗留作可覆核材料，不自動刪除或覆寫。完整新葉可用固定 `Management/update.pkg` 回讀續行；損壞新葉需要另提精確修復方案。
4. **切換固定 daemon。** 先保存並驗證舊 daemon 原件。只在它仍是核定 r1 inode／SHA、服務已停／已恢復、transaction 仍獨占時，採 descriptor 綁定的受控原子交換及 fsync；交換取得的舊 inode／bytes 必須回讀符合核定值。發現外部變更時不 bootstrap 或猜測覆寫，記錄 UNKNOWN，保留所有材料。這個原子／競態契約必須有故障測試，不靠數個 shell check 當作 CAS 證明。
5. **啟用與提交。** 完整回讀新 daemon／payload 和未重置 State 身分；原為 enabled 時才啟用新 system helper，原為 disabled 時保持停用、不 bootstrap。enabled 分支先 durable 記錄 activating，新 begin／chunk／start 保持禁止；只有 root execution observation 與 helper actor 的 recovery acknowledgement 同一 PID／start time／boot ID、manifest／daemon，且 restored journal gate 保持，才能 durable committed。disabled 分支在服務不 registered、State disabled 及乾淨恢復 gate 下提交。更新不自動發送 TUN start。正常新 App／agent 的 hello／status、完整 peer 配對與 GUI 另列為主代理最終實機驗收，不能由 root updater 冒充非 root agent。開啟新 immutable App 及真實資料仍依最終批准。

**Finder 普通入口。** T0 另固定 `/Applications/汐流.app` 為既有 1056-byte regular Finder alias，現指舊 r1。已唯讀核對 inode／UID／mode、data-fork SHA `d0d9b1e5d93a242d2e298384aa5fd1de6c545a0622c730c12c186d789b6fc0b8` 及 FinderInfo xattr pins，未自行解析或寫入。完整 reviewable 更新／回復步驟在 [finder-entry-update.md](/Users/lijt/項目/macos代理/.build/function-completeness-1/update-preparation/implementation/finder-entry-update.md)，來源在 [alias-source-pins.json](/Users/lijt/項目/macos代理/.build/function-completeness-1/update-preparation/implementation/alias-source-pins.json)。只有新安裝／identity／committed 驗證完成、取得人類系統批准後，才用 Foundation 真 alias API 建立固定 staging `.alias`，經精確 inode／bytes／target 檢查與 RENAME_SWAP 改普通入口；原 alias 保留在固定位置可反向交換。禁止 symlink／ln -sf、先刪原 alias、未知目標覆蓋。最後需實際普通入口解析、新 code identity 及正常開啟的驗收；目前全部未驗證。

**失敗回復。** 尚未停舊服務或換 daemon 的失敗，原版繼續使用；若服務已乾淨停用但尚未換 daemon，只在 transaction 記錄原版為 enabled 時，依原有 r1 enable 契約回復同版；原版為 disabled 時保持停用，保留新葉及 transaction。換新 daemon 後驗證／啟用／ACK 不明，先精確回讀新 helper PID／instance 與 daemon，不重送 start 或盲目 kill。只有當前新 helper 的取消、worker join 及 journal 恢復已確認，且 daemon 仍屬這筆 transaction，才能原子還原保存的 r1 daemon、完整驗證 r1，再依原啟用語義恢復舊版。若新 helper 仍負有未知接管責任，保持其恢復路徑、State、journal 和所有安裝材料，停止 rollback；不能先換回舊 helper，因其 core executable path 和新 worker 不同。

版本 rollback 保留兩版 immutable payload，採同版停止／恢復 gate 與精確 daemon 交換；commit 後的主動 rollback 在既有固定 transaction 中 durable 建立 `rollbackPrepared` 新階段並重新捕獲當前啟用語義，不能重用過時的安裝前狀態。未提交更新取消則恢復其原啟用語義。重入 committed／rolledBack 不擅自重新啟用已被使用者停用的服務；rolledBack 後此固定包不再重做 update。**不得把舊 State／journal 快照寫回來消除未知新 worker，也不得回復整個真實資料目錄覆蓋較新使用內容。** journal format、資料讀寫相容性及保存選用 digest 的實際相容性，需以 owned 舊格式樣本／普通 GUI 另行驗證。現有 `NativeAppVersions` 對未知選用 ID／digest 會拒絕；真實使用者是否有舊選用／module／subscription 狀態未讀，故不能承諾首開無相容問題。遇到拒絕應保留原件與舊版，另提正常 GUI 的隔離副本處理方案，不刪除偏好或重置資料。

**驗證結果及未驗證項。** 本包執行 production Python policy 的定向正負驗證、自建 public payload 複製、目的地／link／mode 拒絕、old version／owned State sentinel 保留，以及實際 Darwin RENAME_SWAP 正向／反向／缺來源的 inode 和 bytes 回讀。41 項通過，0 項失敗；Swift 只做 source contract 核對，沒有 parse／typecheck／build／helper runtime 驗證。首次 Python `Path.stat(follow_symlinks=False)` 與主機版本不相容的失敗已保留，改用 lstat 後通過。沒有實際製作 Installer，沒有測試真實 State 或系統更新。

下列完整更新驗收仍為未驗證，必須對主代理最後整合、簽署與封裝的實際 bytes 執行，不能把本包 policy／owned filesystem 結果或 C8 基線充作完成：

| 項目 | 必要可觀察結果 |
| --- | --- |
| 新版本正常更新 | 相同既有受控安裝，新增新 immutable 葉；舊版所有 payload／manifest hashes 與 State 身分保持；new daemon／App／agent／helper 精確 matching；沒有 TUN start、DNS／route／proxy 變更。 |
| 乾淨 journal／停用服務 | `nil`、`restored`、`restoredPreservingExternal`＋worker reaped 都可按固定契約更新；原 service-state 語義保留，原為停用時不擅自啟用。 |
| 舊責任未回收 | 活躍／recoveryRequired／worker stop UNKNOWN／PID identity mismatch 都拒絕交換與啟用；State、journal、舊 daemon、原 helper 責任保持。 |
| 包／trust 負例 | 未知舊 release／new release、缺 manifest、混合 App-agent-helper、改 receipt／bytes／CDHash、假 LocalInstallPreparation、錯 core、root writable／ACL／symlink／hardlink／越界 inventory 一律拒絕。 |
| 目的地與競態 | 新 version 已存在、同名服務被其他 owner 使用、daemon 在 check 後改變、祖先／payload inode 改變、兩 updater 競爭，一律拒絕或 UNKNOWN 保留；不覆蓋第三方狀態。 |
| 故障點 | payload 中途中止、fsync／daemon exchange／bootstrap 失敗、斷電／程序退出、ACK 遺失，逐階段驗證可重入回讀與精確 rollback；不可把安裝程式 exit=0 當全部成功。 |
| 舊 agent 與新 helper／反向混用 | 拒絕非同版 exact path／SHA／CDHash／execution identity；正常新 App／agent／helper 與回復後正常舊版分別可認證。 |
| State／資料保留 | Installer payload／scripts 不含個人 State／userData；只在批准操作內改既有 managed service-state／owned 恢復 journal。舊版 payload 對比、owned 多文件／materials／module／subscription／歷史／選用狀態保存及重開均驗證；真實資料內容不輸出到 evidence。 |
| rollback 與外部網路變更 | 新 helper 乾淨收回後才回到舊 helper；保留新的使用資料及第三方 DNS／route 改變，沒有全目錄 State restore 或第三方 process／network reset。 |
| 每版 launch／restart | 只在 current daemon 與該 immutable version manifest 精確一致時可管理／連通；保留的非 active 版本不擅自啟用自己的 helper。 |

若需 State／資料備份作為更新前保障，須另行固定存放位置、權限、加密及一致性方法，並取得相應授權；本準備包不讀、複製、匯出或初始化真實 State／使用者資料。

**主代理整合步驟。** 先核對 `source-pins-before.json` 與當前 staging，同檔有新變更時只合併本 patch；套用四個 Swift 副本差異，新增一個內部 Swift descriptor／phase policy 檔及 `package_local_update.py`，原初裝 script 不改。`NativeTUNHelper/main.swift` 的既有 `--local-service-` 分派已可承接兩個固定新操作，不需新公開 CLI／XPC signature。主代理統一 Swift build／helper／agent／App 重建和必要 tests；source typecheck 失敗須先修正，不能進入交付封裝。

有界非系統 Swift 入口及完整待執行命令在 [swift-sandbox-entry.md](/Users/lijt/項目/macos代理/.build/function-completeness-1/update-preparation/implementation/swift-sandbox-entry.md)，harness 為 [NativeLocalUpdateSandboxCheck.swift](/Users/lijt/項目/macos代理/.build/function-completeness-1/update-preparation/implementation/checks/NativeLocalUpdateSandboxCheck.swift)。它直接使用 production descriptor 交換／phase／restored 函式，且拒絕 root；測試唯一副作用為新增自建 `/private/tmp` 公開 fixtures／report。沒有 full helper／system path／uid override。入口已交付，編譯及執行結果未驗證。

最終隔離 source／artifact pins 在 [implementation-manifest.json](/Users/lijt/項目/macos代理/.build/function-completeness-1/update-preparation/implementation/implementation-manifest.json)，SHA `9f0372603e8d4320f5a790a118fb282348d46fc7dd49bbbb9fd394b577ee17b7`；六檔 [combined patch](/Users/lijt/項目/macos代理/.build/function-completeness-1/update-preparation/implementation/patches/fixed-r1-update.patch) SHA `653e5f47e27fd0710187bc568d0eb03594478e6ef17483d54b944aceb6e2de84`。patch 已在自建 before 副本實際套用，六檔 SHA 全部與 source 副本相符，[patch-replay.json](/Users/lijt/項目/macos代理/.build/function-completeness-1/update-preparation/implementation/patch-replay.json) 保留結果；共用 source 五個 baseline 檔 SHA 均保持。41 項 production Python policy／owned filesystem 結果在 [validation-final.json](/Users/lijt/項目/macos代理/.build/function-completeness-1/update-preparation/implementation/validation-final.json)，SHA `b6c6eb858c84b936e2d58306610b07e4f58d957b4e53a8dbc7844cd3172b5b07`。最終新 binary／Installer pins 尚未提供，production Swift／完整 service state transition／Finder 入口皆未驗證。

在 ordinary bundle 最終 App seal **之前**，使用 script 的 `metadata-template --output <owned path>` 產生本 release 的公開 preparation，放到 bundle `Contents/Resources/LocalInstallPreparation.json`；這個 template 不含 final code pins，也不是 trust proof。root 完成正式單筆 registry、NativeRuntime／NativeTUN 實際 pairing、App final seal 後，重新實讀四個 identity 及 registry pins，更新最終 package.json。再以 `build --final-package <final package> --sealed-app <final App> --destination <new owned delivery> --app-sha256 <final> --app-cdhash <final> --agent-sha256 <final> --agent-cdhash <final> --agent-identifier <final> --helper-sha256 <final> --helper-cdhash <final>` 製作 update delivery。core SHA／CDHash 固定於 script；其他參數無預設 pins。不得以 C8／C9 frozen pins 或舊 preparation 填入。這一步只 package，不執行安裝或服務管理。

**T0 最終批准界線。** 已批准的範圍為隔離實作與主代理後續整合／owned 驗證準備；新 helper 的 source 改動及 release 已獲授權。真正系統動作仍須對完成的最終 sealed delivery 取得批准，批准內容涵蓋最終 App／agent／helper／installer／manifest pins、固定新 immutable 目的地、受控停止及恢復舊服務、daemon 交換與 rollback、必要 managed service-state／原 journal 寫入、以及開啟已安裝新 App／真實資料範圍。本子包未執行 `/Library`、`/Applications`、真實 State／daemon 寫入或 root helper 命令。安裝／helper 啟用不含實際 TUN 接管或全流量／遊戲測試；這些仍依其明確授權。T0 保留 main plan／README／acceptance 的整合與最後判定。
