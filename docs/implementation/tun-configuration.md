# TUN 接管設定與待接入邊界

2026-09-11。`NativeProfile.takeover` 為可選的原生設定，舊檔不含此鍵仍可載入；JSONC 編輯保留原註解，未知接管鍵會阻擋套用。設定頁提供一般／網路接管分頁；接管偏好可以保存，但沒有 activation 欄位，也不會因保存而啟動 TUN、改系統代理或 DNS。

## 已實作

- 系統代理偏好：SOCKS 開關、略過簡單主機名；HTTP／HTTPS 沿用本機 listener 及 skip-proxy 清單。尚未接到正式 helper。
- TUN：私有 IPv4 /24–/30、ULA IPv6 /120–/126、獨立 IPv6 接管選項、MTU、納入／排除 CIDR 及最多 8 個 bootstrap DNS literal。
- 介面位址保留 host bits，須留下同網段的下一個可用位址供 System stack；拒絕網段起點、IPv4 broadcast 與 App 固定 FakeIP 池 `fc00::/18`。MTU 限 576–9000，IPv6 開啟時至少 1280。這些是 App 的保守限制，並非宣稱核心只能接受此範圍。
- 路由偏好各最多 256 項，納入不可空白；要求明確 CIDR、網段起點及無等價重複。IPv6 關閉時保留相關偏好。排除優先是待實作 helper 路由編譯器的契約，目前沒有生成或寫入這些接管路由。
- Bootstrap 拒絕 loopback、unspecified、link-local、多播、映射 IPv4、FakeIP 及 TUN 自身網段。空清單代表 helper 在接管前擷取實體 resolver；不能改用接管後的 system resolver。多個 resolver 的挑選／失敗切換仍待 helper 整合，不宣稱目前已實現。
- 多值欄位保存輸入中的原始文字，避免每次重繪丟失逗號；設定模型同步保存解析後的清單。無效值由編譯檢查阻擋。

`NativeTUN.preparedInbound(assignedInterface:)` 僅生成 fragment，介面名必須是標準 `utunN`。介面是否空閒、與既有地址／路由是否衝突，須由未來 helper 在啟動前驗證；型別驗證本身沒有證明可取得該介面。

## 固定核心行為

fragment 固定 `stack=system`、`auto_route=false`、`dns_mode=disabled`，並使用 `route_exclude_address=["0.0.0.0/0","::/0"]` 抑制固定 Darwin 程式的明確路由加入。使用者的 included/excluded 路由不交給核心；不輸出 route_address、route sets 或 platform 欄位。mixed inbound 的 `set_system_proxy=false` 是另一個已有設定，不套用到 TUN schema。

原因是固定 `BuildAutoRouteRanges(false)` 在 `auto_route=false` 時仍可能包含 address prefix；Darwin setRoutes 遇 EEXIST 有刪除再加入的路徑。雙 catch-all 可使這段明確路由清單為空，但 **kernel 隨介面位址產生的隱含路由、介面 ioctl，以及 Close 的 DNS flush 行為仍須 root PoC**，不能據此宣稱完全沒有系統副作用。

預期外部節點及 DIRECT DNS 的實際 leaf dialer 須綁 helper 核實的物理介面；內部 `XILIU-DIAL-DNS` TCP loopback 橋接保留本機用途。固定核心的 auto-detect 只依其 monitor 與 ByAddr 規則選介面，不是可靠的原 gateway 快照；特別是多 default、VPN、scoped route、IPv6-only 或地址重疊時，不能只依 `auto_detect_interface=true` 保證防環路。這仍是後續配置編譯／實機 gate，尚未改變使用者核心的出站行為。

## 驗證

原生檢查目前 86 項通過，包含新增的舊格式相容／JSONC 往返、不誤啟用、位址／MTU／CIDR／DNS 負例、保留鍵拒絕及 fragment 介面名與路由抑制檢查。

最新 27 項產品檢查也通過；其中用真核心與沙盒 worker 驗證保存、套用尚未啟用的接管偏好後，核心 instance 不變，4 MiB 在途傳輸、舊 revision 的脚本控制與 Panel 仍完成。這不涉及系統接管。

[固定核心回條](../evidence/tun-config-check.json) 保存由目前 Swift fragment 生成的 IPv4／雙棧配置、SHA-256 及 sing-box 1.14.0 `check` 結果。兩者均通過；只執行建構與 Close，**沒有呼叫 Start、建立 utun、綁 UDP／TCP 53 或接管路由**。System stack 的下一位址、MTU、IPv6／TCP／UDP 仍未經啟動驗證。

[原生設定畫面](../evidence/product-takeover-visual.json) 記錄一般頁、接管完整頁及 App 內頁；離線 runtime、原生渲染且已檢視。不是 GUI 點擊、服務註冊或系統接管證據。

## 剩餘實作與 gate

仍需：正式已簽署 helper／XPC session；root 管理的可信核心；實體網路快照與衝突檢查；接管路由編譯、kernel route writer 與 durable rollback；UDP／TCP 53 與 bootstrap；user／root core 互斥；heartbeat 失聯、切網、停止與崩潰回復。這些項目不計入已完成功能。

目前本機仍未找到完整 Xcode，`xcodebuild` 不可用，有效簽署身分為 0，見 [最新環境查核](../evidence/signing-environment.json)。既有 inspect-only helper PoC 及驗收步驟見 [helper-poc.md](helper-poc.md)；偏好交易元件見 [network-preferences.md](network-preferences.md)。

## 一手來源

- [sing-box 1.14.0 TUN 配置](https://github.com/SagerNet/sing-box/blob/v1.14.0/docs/configuration/inbound/tun.md)
- [固定 route ranges](https://github.com/SagerNet/sing-tun/blob/v0.9.0-beta.4/tun_rules.go)
- [固定 Darwin TUN](https://github.com/SagerNet/sing-tun/blob/v0.9.0-beta.4/tun_darwin.go)
- [System stack](https://github.com/SagerNet/sing-tun/blob/v0.9.0-beta.4/stack_system.go)
- [Darwin default monitor](https://github.com/SagerNet/sing-tun/blob/v0.9.0-beta.4/monitor_darwin.go)
- [NetworkManager interface selection](https://github.com/SagerNet/sing-box/blob/v1.14.0/route/network.go)
- [DefaultDialer](https://github.com/SagerNet/sing-box/blob/v1.14.0/common/dialer/default.go)
- [Interface binding](https://github.com/SagerNet/sing/blob/v0.9.0-beta.4/common/control/bind.go)
