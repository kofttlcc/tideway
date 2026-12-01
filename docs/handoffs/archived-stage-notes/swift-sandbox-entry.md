# 主代理執行的非系統 Swift 測試入口

本入口尚未編譯或執行。它直接編譯與產品相同的 `NativeLocalDaemonExchange.swift`，加上獨立 harness；不編譯或啟動完整 helper，不連結 App／agent，不讀 State，也不需要 root。harness 明確拒絕 UID／EUID 0，僅新增 `/private/tmp/xiliu-local-update-sandbox-<UUID>` 的公開自建資料並保留結果。

production helper 的信任入口仍由 `NativeLocalServiceAdmin` 的 UID 0、固定 contents／executable、兩版完整 trust、State／transaction／stopped-restored gates 保護；其唯一低層 caller 先由 `NativeLocalInstallation.protectedFD` 驗證固定 `/Library` 祖先、ACL 及 inode，再把已核定 descriptor／anchor 交給原子交換。低層函式只接受 descriptor 和兩個固定 basename，沒有任意 installation root／caller UID override。harness 只使用同一低層函式處理它自己擁有的檔案。

主代理可在自己的隔離編譯輸出及 module cache 執行下列命令；`OUT` 必須是新的自建目錄，不能用共用 GUI／product cache。這些是 reviewable 待執行命令，本 worker 未執行。

```sh
IMPL='/Users/lijt/項目/macos代理/.build/function-completeness-1/update-preparation/implementation'
OUT='/private/tmp/xiliu-update-compile-review-20261009'
mkdir -m 0700 "$OUT"
xcrun swiftc -swift-version 6 -package-name Xiliu -module-name XiliuLocalUpdateSandbox \
  -D XILIU_LOCAL_UPDATE_SANDBOX_CHECKS -module-cache-path "$OUT/module-cache" \
  "$IMPL/source/Sources/XiliuNativeTransport/NativeLocalDaemonExchange.swift" \
  "$IMPL/checks/NativeLocalUpdateSandboxCheck.swift" \
  -o "$OUT/native-local-update-sandbox-check"
"$OUT/native-local-update-sandbox-check"
```

harness 驗證實際 production phase admit／restored gate、forward roles、RENAME_SWAP 正向／反向、交換後 phase 未落盤的回讀選擇、未 publication 取消、錯 SHA、未知／越界 basename、缺 staged name、namespace inode 替換、symlink、hardlink 及可寫檔案。輸出逐項 `passed`／`failed` 及自建 evidence 路徑。每個負例核對原 descriptor inode 仍在；不刪任何 alias／payload／State。

這個入口不證明完整 `versionTransition` 的 root／service 行為，不證明 `launchctl`／XPC 或 App pairing，也不證明停舊 helper 的真實 worker join／網路恢復。完整 Swift package build、matching 最終封裝及主代理其他必要 checks 仍須完成；真實安裝／daemon／Finder alias／TUN 操作仍待 T0 的人類批准。
