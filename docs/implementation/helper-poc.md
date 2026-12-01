# 原生 helper 可行性測試 App

2026-09-10。此工具屬主計劃「技術可行性」階段，不是 MVP-A，也沒有系統代理、DNS、路由或 TUN 寫入 API。它準備驗證 GUI → 一般使用者 RuntimeAgent → root helper 的真實生命週期。

## 已實作及驗證邊界

- `HelperPoCApp`：原生 SwiftUI／AppKit 視窗，分別顯示簽署、SMAppService 狀態、歷史握手結果及目前是否需要重驗；提供註冊、異步取消註冊、查詢、回條匯出與開啟系統登入項目設定。預設不註冊服務，也不註冊主 App 登入自啟。
- `RuntimeAgentPoC`：只接受同一非 root UID、精確 GUI signing identifier、相同 Apple Team 與預期 CDHash 的 XPC 連線。只提供 inspect，不是正式 RuntimeAgent 的常駐排程或核心控制實作。
- `NetworkHelperPoC`：只在 root 下啟動；只接受非 root、精確 Agent identifier、相同 Team 與預期 CDHash 的連線。只回覆執行身分與 operation，沒有網路或任意命令執行介面。
- Client 與 listener 使用公開 code signing requirement，先編譯驗證語法；CDHash 直接加入 requirement，並在回條再核对。預期 CDHash 取自同一 App bundle 的對端程式，先驗證其 Apple 簽署。這避免同 Team、同 identifier 的舊版本被視為目前版本。
- 每次 inspect 有 5 秒上限，completion 只完成一次；資料限制 16 KiB，檢查 interface/revision、operation ID、role、kernel peer UID、caller UID 及程式 CDHash。Agent 只轉交已通過獨立 helper 連線驗證的回條。
- 每次封裝建立新路徑，保留先前包；LaunchAgents／LaunchDaemons plist 放在 App 內，`BundleProgram` 相對最外層 bundle，沒有複製到系統 Library。

本機目前 **0 valid signing identities、Xcode 選擇仍為 CLT**。已實測 ad-hoc 預覽的拒絕流程：兩次註冊要求均在進入 `SMAppService.register()` 前被拒，Agent 因缺 Apple Team 簽署拒絕啟動，helper 因非 root 拒絕啟動。原生畫面已渲染並檢視。它們證明拒絕與預覽行為；**不證明有效 Apple 簽署下的註冊、授權、root 執行或三段 XPC 成功。**

## 必須保留的系統語意

Apple 本機 SDK `SMAppService.h` 說明包含 LaunchDaemon 的 App 須公證。這比主計劃將公證放在公開分發路徑的假設更嚴格；本機開發是否有可用例外尚未驗證。不能因持有 Apple Development／Developer ID identity 就宣稱 helper 可安裝，也不能以關閉 SIP 或改用其他註冊方式迴避 gate。

`register()`、`.enabled` 與成功 XPC 是不同證據。`.enabled` 只代表服務已註冊且允許啟動；`.requiresApproval` 可以是尚未批准或使用者撤回同意。LaunchAgent 註冊會立即 bootstrap 並持續至後續登入；`RunAtLoad=false` 不會取消這種持續註冊。GUI 已明示關閉視窗不移除服務。

更新 executable／plist 後須重新註冊；使用異步 unregister completion 等待原服務停止後，再做重新註冊。原始 PoC 包仍應保留直到取消註冊與程序回收有實測證據。目前 `.build` 預覽路徑不作開機可讀取位置的驗收；正式測試前需確認最終 App 位置，Apple 建議包含開機 daemon 的 App 位於 `/Applications`。

## 重現本批已驗項目

以下由 Codex Desktop 在專案中執行，不要求使用者改用 CLI 版。完整編譯命令沿用 [README](README.md)。

```sh
python3 scripts/package_helper_poc.py
python3 scripts/test_helper_poc.py <本次回傳的完整.app路徑> --render
```

封裝預設 ad-hoc，只供預覽及拒絕測試，不會註冊、安裝或公證。每次回傳精確 bundle 路徑與外置 SHA-256 receipt；不猜最新檔名。`--signing-identity` 僅接受已存在的憑證 SHA-1；這仍是本機簽署封裝，沒有公證提交或公證所需 secure timestamp 流程，不能當成公證完成品。

原生渲染首次在工程 sandbox 的 AppKit `_RegisterApplication` 初始化中止；經正常工具授權、使用一般使用者 GUI 環境後成功。沒有擷取其他 App，也沒有放寬系統防護。`--render` 是此 App 自身視圖的離屏渲染，並非實際點擊測試或完整 Desktop 互動驗收。

證據：

- [封裝與 SHA-256 回條](../evidence/helper-package.json)
- [未簽署／非 root 拒絕與封裝檢查](../evidence/helper-preflight.json)
- [本輪服務查詢](../evidence/helper-service-state.json)
- [原生視圖渲染](../evidence/helper-preview.png)
- [Swift 檢查](../evidence/native-checks.txt)，包含不同 operation／caller／role、缺失 helper、舊 Agent／helper CDHash 的拒絕案例。

## 簽署前置具備後的驗收

1. 確認完整 Xcode、三元件精確 Apple 簽署 identity、最終 bundle 位置及公證要求的處理結果。
2. 從原生 App 註冊 Agent，確認註冊狀態並測 GUI → Agent；用回條確認同 UID、operation、revision 與實際程式 CDHash。
3. 從原生 App 註冊 helper，分別記錄拒絕／等待／批准及撤回同意。未批准時不得出現成功回條。
4. 批准後測 GUI → Agent → root helper，確認兩段身分與 kernel UID 檢查，對照當次包的 CDHash。舊包仍註冊、新包連線的負面案例須用真正不同的程式 digest 重現。
5. 關閉／重開 GUI、終止 Agent／helper、更新包、取消註冊；異步 completion、服務不存在及程序已回收須各有證據。不能只用一個 API return 或 `status` 代替。
6. 三程序生命週期 gate 通過後，再依主計劃實作唯一網路 writer 與 TUN 接管；本工具的非 root caller 條件不構成未來寫入 API 的 owner/session 授權模型。

## 來源

- [Apple：SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)
- [Apple：helper 封裝與更新](https://developer.apple.com/documentation/servicemanagement/updating-helper-executables-from-earlier-versions-of-macos)
- 本機 `/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/System/Library/Frameworks/ServiceManagement.framework/Headers/SMAppService.h`，尤其簽署／公證、註冊持續性、異步取消註冊語意。
- [Apple：NSXPCConnection signing requirement](https://developer.apple.com/documentation/foundation/nsxpcconnection/setcodesigningrequirement(_:))、[effectiveUserIdentifier](https://developer.apple.com/documentation/foundation/nsxpcconnection/effectiveuseridentifier)
