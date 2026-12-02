# WP-10：將重複的 `native-sing-box` 合併進 `NativeCoreWorker`

| 欄位 | 內容 |
| :--- | :--- |
| **WP ID** | `WP-10` |
| **所屬階段 (Phase)** | Phase 3 — 二進位瘦身與產物契約整併 |
| **前置依賴 (Dependencies)** | `WP-02`（Go `NativeCoreWorker` 生命週期與核心啟動路徑收斂）、`WP-06`（Swift 傳輸與工具層整理） |
| **下游依賴 (Downstream)** | `WP-11`（Swift 編譯旗標與 strip）、`WP-12`（`.pkg` `pbzx` 與 AFSC）、`WP-13`（回歸測試）、`WP-14`（全面更名 Tideway） |
| **執行分支 (Branch)** | `feat/tideway-v21-upgrade` |
| **標準提交訊息 (Commit Message)** | `refactor(core): merge native-sing-box CLI into NativeCoreWorker --mode cli` |
| **目前狀態 (Status)** | `DONE_REMOTE` |

---

## 1. 任務目標與設計原則

### 1.1 背景與效益
目前打包出的 `Xiliu.app` 同時內嵌兩份幾乎完全重疊的 Go 靜態二進位檔：
- `Contents/Helpers/NativeCoreWorker`（完整連結 `github.com/sagernet/sing-box` v1.14.2 執行期）
- `Contents/Resources/native-sing-box`（約 **63.3 MiB**，僅用於 `NativeToolOwner` 執行 `merge` / `rule-set` / `generate` / `schema` / `format` / `check` 等原生 CLI 工具子命令，以及舊版 fallback `NativeCoreProcess`）

本工作包將所有 sing-box 原生 CLI 子命令無損整合進 `NativeCoreWorker --mode cli`，並徹底移除 `Contents/Resources/native-sing-box` 的重複打包與簽署，直接縮減 `.app` 體積約 **63.3 MiB**、減少一次 Apple Development 內層簽署與雜湊驗證成本。

### 1.2 核心設計原則
1. **零語義縮水**：透過將 `dependencies/sing-box/cmd/sing-box` 的 Cobra 命令樹抽出為可匯入套件 `github.com/sagernet/sing-box/cmd/singboxcli`，`NativeCoreWorker --mode cli <args...>` 完整承接 `sing-box` 全部原生子命令（`merge`、`rule-set compile/convert/decompile/format/match/merge/upgrade`、`generate rand/uuid/tls-keypair/ech-keypair/vapid-keypair/wg-keypair/reality-keypair`、`schema`、`check`、`format`、`version` 等），不自寫子集解析器。
2. **前置攔截 `--mode cli`**：`NativeCoreWorker/cmd/NativeCoreWorker/main.go` 必須在標準庫 `flag.NewFlagSet` 解析**之前**攔截 `os.Args[1] == "--mode" && os.Args[2] == "cli"`，將 `os.Args[3:]` 原封不動交給 Cobra，避免 `sing-box` 的 `-c`/`-C`/`-D`/`-o`/`--disable-color` 等旗標被 `flag.NewFlagSet` 誤判為未知參數而回傳 `exit 64`。
3. **單一核心二進位契約對齊**：在保持 `NativeRuntime.json`、`NativeTUN.json` JSON 欄位名稱不變的前提下（維持 XPC/Wire/Receipt 相容性），將 `coreSHA256`／`coreCDHash` 與 `workerSHA256` 統一指向唯一受簽署的 `Contents/Helpers/NativeCoreWorker`（Identifier 固定為 `local.xiliu.native.coreworker`），並同步更新全專案 **6 大以上** 驗證、安裝、信任與打包契約。
4. **WP-10 階段維持 `Xiliu*` 命名**：本工作包不更動既有 `Xiliu*` 目錄、Bundle ID 與檔名；統一更名至 `Tideway` 留待 `WP-14` 原子完成。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 前置條件
- `WP-02` 與 `WP-06` 已合併於 `feat/tideway-v21-upgrade`，且 `NativeCoreWorker` 已是所有正式啟動與 TUN 執行期的唯一核心路徑。
- `dependencies/sing-box` 為工作區本機 `replace` 模組（見 `NativeCoreWorker/go.mod:280`）。

### 2.2 必須保留的安全不變量
- **簽署與身分不變量**：`NativeCoreWorker` 繼續維持 Hardened Runtime（`0x10000`）、Apple Development 憑證 Team ID（10 碼 `[A-Z0-9]{10}`）、精確 Identifier（`local.xiliu.native.coreworker`）、SHA-256 與 40 碼小寫 hex CDHash 雙重釘選，**絕不加入** `com.apple.security.cs.disable-library-validation`。
- **防夾帶未審查 Mach-O**：`scripts/signing_workflow.py` 與 `scripts/validate_signed_app.py` 必須**顯式禁止** `Contents/Resources/native-sing-box` 再度出現，防止舊版 63.3 MiB 檔案意外回流。
- **XPC 與受保護路徑不變量**：不修改任何 XPC 方法簽名、不放寬 `NativeLocalInstallation.protectedFD` 的 `root:wheel`／`0o022`／`links == 1`／零寫入 ACL 檢查、不觸碰 Keychain 私鑰。
- **APFS CoW 規則**：所有打包與測試複製維持經由 `scripts/_apfs_cow.py`（`/private/tmp/xiliu-apfs-cow-cache`），禁止對二進位執行額外無謂寫入。

### 2.3 嚴禁更動邊界
- 不更動 `NativeToolContracts.swift` 既有的 `NativeToolKind` 枚舉與 XPC `NativeToolRequest`/`NativeToolReply` 64 KiB 控制邊界。
- 不在本工作包執行 `Xiliu` → `Tideway` 全面更名（留待 `WP-14`）。
- 遠端 Linux ARM64 VPS **不可**執行 macOS `codesign`、`pkgbuild`、`swift build` 或 `darwin && cgo` 編譯；僅做源碼改動與靜態檢查。

---

## 3. 逐檔逐程式碼區塊改動規格

### 3.1 Go 核心端：將 `sing-box` CLI 抽出為可匯入套件並接入 `NativeCoreWorker --mode cli`

#### 3.1.1 `dependencies/sing-box/cmd/singboxcli/`（新增套件目錄）與 `dependencies/sing-box/cmd/sing-box/main.go`（L1-L11）

- **現況問題**：`dependencies/sing-box/cmd/sing-box/` 內約 100 個 `.go` 檔全部宣告 `package main`，Go 語言規格禁止其他套件 `import` `package main`。
- **精準設計**：
  1. 建立目錄 `dependencies/sing-box/cmd/singboxcli/`（位於 `cmd/` 下，與 `cmd/internal/` 同層，因此仍合法保有存取 `github.com/sagernet/sing-box/cmd/internal/...` 的權限）。
  2. 將 `dependencies/sing-box/cmd/sing-box/` 下除 `main.go` 與 `generate_completions.go` 以外的所有 `cmd*.go`（含 `cmd_generate_aether.go` 與 `cmd_generate_aether_test.go`）移動至 `dependencies/sing-box/cmd/singboxcli/`，並將頂部 `package main` 改為 `package singboxcli`。
  3. 在 `dependencies/sing-box/cmd/singboxcli/execute.go` 新增對外入口函式：

```go
package singboxcli

import (
	"os"
)

// Execute dispatches a sing-box CLI invocation using the provided arguments
// (excluding argv[0]), resetting Cobra's root command args so repeated calls in
// unit tests remain isolated.
func Execute(args []string) error {
	mainCommand.SetArgs(args)
	return mainCommand.Execute()
}

// ExecuteOSArgs executes sing-box CLI using os.Args[1:].
func ExecuteOSArgs() error {
	return Execute(os.Args[1:])
}
```

  4. 保留 `dependencies/sing-box/cmd/sing-box/main.go`（L1-L11）改為極簡委派，確保獨立 `cmd/sing-box` 目標仍可編譯：

```go
//go:build !generate

package main

import (
	"github.com/sagernet/sing-box/cmd/singboxcli"
	"github.com/sagernet/sing-box/log"
)

func main() {
	if err := singboxcli.ExecuteOSArgs(); err != nil {
		log.Fatal(err)
	}
}
```

  5. 若 `dependencies/sing-box/cmd/sing-box/generate_completions.go`（`//go:build generate`）引用 `mainCommand`，同步將其移入 `cmd/singboxcli/` 或於 `cmd/sing-box/` 改透過匯出函式存取；同時確認 `cmd/singboxcli/cmd.go`（原 `cmd/sing-box/cmd.go:1-74`）的 `preRun` 在 `workingDir != ""` 呼叫 `os.Chdir(workingDir)` 與 `disableColor` 行為 100% 維持不變。
  6. **邊界案例**：`NativeToolOwner` 每次都會透過 `posix_spawn` 啟動全新的 `NativeCoreWorker --mode cli ...` 子程序，因此套件層級變數（`configPaths`、`workingDir`、`disableColor`）在正式環境天然程序隔離；在單元測試中若同程序多次呼叫 `singboxcli.Execute`，須在 `Execute` 開頭重設 `configPaths = nil`、`configDirectories = nil`、`workingDir = ""`、`disableColor = false`（或在子測試以 `exec.Command` 啟動）。

#### 3.1.2 `NativeCoreWorker/cmd/NativeCoreWorker/main.go`（L1-L73）

- **改動前**（L13-L44）：僅支援 `version`、`--mode worker`、`--mode check`，且一律先跑 `fs.Parse(os.Args[1:])`。
- **改動後**：匯入 `"github.com/sagernet/sing-box/cmd/singboxcli"`，並在 `main()` 最開頭（`fs := flag.NewFlagSet(...)` **之前**）攔截 `--mode cli` 與 `--mode=cli`：

```go
import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"strings"

	"github.com/sagernet/sing-box/cmd/singboxcli"
	C "github.com/sagernet/sing-box/constant"
	"local.xiliu/nativeworker/internal/platform"
	"local.xiliu/nativeworker/internal/session"
	"local.xiliu/nativeworker/internal/wire"
)

func extractCLIModeArgs(args []string) ([]string, bool) {
	if len(args) >= 2 && args[0] == "--mode" && args[1] == "cli" {
		return args[2:], true
	}
	if len(args) >= 1 && args[0] == "--mode=cli" {
		return args[1:], true
	}
	return nil, false
}

func main() {
	if cliArgs, ok := extractCLIModeArgs(os.Args[1:]); ok {
		if err := singboxcli.Execute(cliArgs); err != nil {
			fmt.Fprintf(os.Stderr, "%v\n", err)
			os.Exit(1)
		}
		return
	}
	if len(os.Args) == 2 && os.Args[1] == "version" {
		printVersion()
		return
	}

	fs := flag.NewFlagSet("NativeCoreWorker", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	mode := fs.String("mode", "worker", "Execution mode: worker, check, compile-ruleset, or cli")
	// ... 其餘完整保留 WP-02 加入的 configureWorkerMemoryPolicy() 與 WP-09 加入的 --mode compile-ruleset 分支，嚴禁覆蓋！ ...
```

- **說明**：
  - **跨工作包疊加守則**：修改 `main.go` 時**必須完整保留** `WP-02` 的 `configureWorkerMemoryPolicy()` 呼叫，以及 `WP-09` 的 `--mode compile-ruleset` 分支（兩者與 `--mode cli` 並存無衝突）。
  - 當 `NativeToolOwner` 呼叫 `NativeCoreWorker --mode cli --disable-color merge -c ... -D ...` 時，`extractCLIModeArgs` 精準回傳 `["--disable-color", "merge", "-c", ..., "-D", ...]`，交由 `singboxcli.Execute` 執行。
  - `os.Stderr` 輸出與 `exit 1` 行為與原 `sing-box` 完全一致（`NativeToolProcess` 讀取 `stdout`/`stderr` 與 `waitpid` 退出碼）。
  - 原有 `NativeCoreWorker version`、`NativeCoreWorker --version`、`NativeCoreWorker --mode worker --channel-fd 3`、`NativeCoreWorker --mode check --config ...` 維持 100% 相容。
  - 若 `strings` 未被使用，省略 `"strings"` import 避免 Go 編譯錯誤。

#### 3.1.3 `NativeCoreWorker/internal/parent/protected_installation_darwin.h`（L100-L149）

- **改動前**（L100-L108、L137-L149）：`layouts` 字典硬編碼必填 `@"core": @[@"Xiliu.app/Contents/Resources/native-sing-box", @"local.xiliu.native.core"]`，並將 `coreworker` 設為可選。
- **改動後**：將 `coreworker` 升格為必填角色，不再要求 `Resources/native-sing-box` 存在（同時相容讀取舊版若曾含 `core` 鍵的受保護安裝）：

```objc
 NSMutableDictionary *layouts=[@{
  @"app":@[@"Xiliu.app/Contents/MacOS/XiliuApp",@"local.xiliu.app.native.development"],
  @"coreworker":@[[@"Xiliu.app/Contents/" stringByAppendingString:workerRelative],@"local.xiliu.native.coreworker"],
  @"agent":@[@"Xiliu.app/Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent",agent],
  @"helper":@[@"Xiliu.app/Contents/Library/LaunchServices/NativeTUNHelper",@"local.xiliu.native.tunhelper"]
 } mutableCopy];
 if([components objectForKey:@"core"]) {
  layouts[@"core"]=@[@"Xiliu.app/Contents/Resources/native-sing-box",@"local.xiliu.native.core"];
 }
 if(![[NSSet setWithArray:components.allKeys] isEqualToSet:[NSSet setWithArray:layouts.allKeys]])return nil;
```

- 對應 L139-L145 `installationRole`：將 `else if(same(relative,workerRelative))role=@"coreworker";` 置於最前匹配，保留 `Resources/native-sing-box` 僅作舊版相容判定：

```objc
 NSString *role=nil;
 if(same(relative,@"MacOS/XiliuApp"))role=@"app";
 else if(same(relative,workerRelative))role=@"coreworker";
 else if(same(relative,@"XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent"))role=@"agent";
 else if(same(relative,@"Library/LaunchServices/NativeTUNHelper"))role=@"helper";
 else if(same(relative,@"Resources/native-sing-box"))role=@"core";
```

---

### 3.2 Swift 執行期與 App 端契約切換

#### 3.2.1 `Sources/XiliuNativeTransport/NativeToolOwner.swift`（L16-L23、L169-L171、L241-L262）

- **改動前**：`arguments(_:cwd:)`（L241-L262）直接回傳 `["--disable-color"] + invocation.kind.rawValue.split(...)`，假設 `core.binary` 為獨立 `native-sing-box`。
- **改動後**：
  - 在 `arguments(_:cwd:)` 開頭自動偵測並前綴 `["--mode", "cli"]`（當 `core.binary.lastPathComponent` 為 `"NativeCoreWorker"` 或前綴 `"NativeCoreWorker-"` 時加入，保留單元測試中若以假殼層腳本注入 `NativeCodePin` 時仍可精準控制）：

```swift
    private func arguments(_ invocation: NativeToolInvocation, cwd: URL) throws -> [String] {
        var args: [String] = []
        let binaryName = core.binary.lastPathComponent
        if binaryName == "NativeCoreWorker" || binaryName.hasPrefix("NativeCoreWorker-") {
            args += ["--mode", "cli"]
        }
        args += ["--disable-color"] + invocation.kind.rawValue.split(separator: " ").map(String.init)
        // ... 保留 L243-L261 其餘邏輯不變 ...
        return args
    }
```

  - **注意事項**：`NativeToolProcess`（`NativeToolProcess.swift:40`）傳入 `posix_spawn` 的 `argv` 為 `[pin.binary.path] + argv`，因此最終 exec 參數為 `[".../Helpers/NativeCoreWorker", "--mode", "cli", "--disable-color", ...]`，完美對應 `extractCLIModeArgs`。

#### 3.2.2 `Sources/XiliuNativeTransport/Server.swift`（L135-L147）

- **改動前**（L141）：
  ```swift
  let core = try NativeCodePin.inspect(appContents.appendingPathComponent("Resources/native-sing-box"), expectedSHA256: manifest.coreSHA256)
  ```
- **改動後**：統一改為檢視 `Helpers/NativeCoreWorker`（並比對 `manifest.workerSHA256 ?? manifest.coreSHA256`，且若兩者皆存在必須相等）：
  ```swift
  let expectedCoreSHA = manifest.workerSHA256 ?? manifest.coreSHA256
  guard expectedCoreSHA == manifest.coreSHA256 else {
      throw NativeRuntimeFailure("identityMismatch", "NativeRuntime.json coreSHA256 與 workerSHA256 不一致")
  }
  let core = try NativeCodePin.inspect(
      appContents.appendingPathComponent("Helpers/NativeCoreWorker"),
      expectedSHA256: expectedCoreSHA
  )
  ```

#### 3.2.3 `Sources/XiliuNativeTransport/NativeSigningPolicy.swift`（L47-L56、L84-L135）

- **改動前**：
  - L52：`case "native-sing-box", "sing-box": expectedID = "local.xiliu.native.core"`
  - L92-L95：強求 `value.components["core"]` 指向 `Contents/Resources/native-sing-box`、`local.xiliu.native.core`。
  - L97-L103：`layouts` 含 `"core"`；L118：強求 `Set(["core", "agent", "helper"])` 為子集。
- **改動後**：
  - L52：保留 `"NativeCoreWorker"` -> `"local.xiliu.native.coreworker"`（移除已廢除的 `"native-sing-box"` 分支，或僅供歷史測試明確 opt-in；建議直接移除以防未審查二進位）。
  - L92-L95：改為驗證必填 `coreworker`：
    ```swift
    guard value.format == 1,
          let worker = value.components["coreworker"],
          worker.path == "Contents/Helpers/NativeCoreWorker",
          worker.identifier == "local.xiliu.native.coreworker" else {
        throw NativeRuntimeFailure("signingPinsInvalid", "開發信任清單格式／核心 worker 路徑不符")
    }
    ```
  - L97-L103：`layouts` 移除 `"core"`，僅保留：
    ```swift
    var layouts: [String: (String, String)] = [
        "coreworker": ("Contents/Helpers/NativeCoreWorker", "local.xiliu.native.coreworker"),
        "agent": ("Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent", "local.xiliu.native.runtime.development"),
        "helper": ("Contents/Library/LaunchServices/NativeTUNHelper", NativeTUNPackage.service),
        "worker": ("Contents/Resources/ScriptWorker.app/Contents/MacOS/ScriptWorker", "local.xiliu.scriptworker")
    ]
    ```
  - L118：改為 `guard Set(["coreworker", "agent", "helper"]).isSubset(of: Set(value.components.keys)) else`

#### 3.2.4 `Sources/XiliuNativeTransport/NativeLocalInstallation.swift`（L333-L345、L393-L402）

- **改動前**（L333-L341）：`expected` 硬編碼 `"core": ("Xiliu.app/Contents/Resources/native-sing-box", "local.xiliu.native.core")`，`"coreworker"` 為選填；L394-L395 讀取 `definition.components["core"]!`。
- **改動後**：
  - L333-L344：`"coreworker"` 成為唯一必填核心角色，移除 `"core"`：
    ```swift
    let expected = [
        "app": ("Xiliu.app/Contents/MacOS/XiliuApp", NativeTUNPackage.appID),
        "coreworker": ("Xiliu.app/Contents/Helpers/NativeCoreWorker", "local.xiliu.native.coreworker"),
        "agent": ("Xiliu.app/Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent", try NativeRuntimeManifest.load(contents: targetContents).serviceName),
        "helper": ("Xiliu.app/Contents/Library/LaunchServices/NativeTUNHelper", NativeTUNPackage.service),
    ]
    guard Set(definition.components.keys) == Set(expected.keys) else {
        throw NativeRuntimeFailure("localManifestInvalid", "安裝清單含未核定或缺少必要元件角色")
    }
    ```
  - L393-L402：將 `tun.coreSHA256` / `tun.coreCDHash` 對齊 `definition.components["coreworker"]!`：
    ```swift
    let tun = try NativeTUNPackage.load(targetContents)
    guard let coreWorkerComponent = definition.components["coreworker"],
          let agentComponent = definition.components["agent"],
          let helperComponent = definition.components["helper"],
          tun.coreSHA256 == coreWorkerComponent.sha256,
          tun.coreCDHash == coreWorkerComponent.cdhash,
          tun.agentSHA256 == agentComponent.sha256,
          tun.agentCDHash == agentComponent.cdhash,
          tun.helperSHA256 == helperComponent.sha256,
          tun.helperCDHash == helperComponent.cdhash,
          definition.files["Service/" + NativeTUNPackage.plist]?.sha256 == definition.daemonSHA256 else {
        throw NativeRuntimeFailure("localCompositionMismatch", "本機服務／固定核心與安裝清單不符")
    }
    ```

#### 3.2.5 `Sources/XiliuNativeTransport/NativeTUNPackage.swift`（L32-L38、L58-L80）

- **改動前**：L34、L64、L67 指向 `Resources/native-sing-box` 與 `"local.xiliu.native.core"`。
- **改動後**：
  - L34：`("Helpers/NativeCoreWorker", "local.xiliu.native.coreworker", coreSHA256, coreCDHash)`
  - L64：`return try NativeLocalInstallation.inspectComponent(contents.appendingPathComponent("Helpers/NativeCoreWorker"), identifier: "local.xiliu.native.coreworker", sha256: coreSHA256, cdhash: coreCDHash)`
  - L67：`let source = contents.appendingPathComponent("Helpers/NativeCoreWorker"), destination = root.appendingPathComponent("core-" + coreSHA256)`

#### 3.2.6 其他引用 `Resources/native-sing-box` 的 Swift 檔案

| 檔案與行號 | 改動前 | 改動後 |
| :--- | :--- | :--- |
| `Sources/XiliuNativeTransport/NativeCompatibleComposition.swift` (L76-L81) | `let candidateRelativePaths = ["Resources/native-sing-box", "Resources/sing-box"]` | `let candidateRelativePaths = ["Helpers/NativeCoreWorker"]`，並以 `expectedSHA256: baseline.workerSHA256 ?? baseline.coreSHA256` 檢核 |
| `Sources/XiliuNativeTransport/NativeCompositionSigningLayout.swift` (L27-L35) | `entry.corePath == "Resources/native-sing-box"` → `role = "core"`, `identifier: "local.xiliu.native.core"` | `entry.corePath == "Helpers/NativeCoreWorker"` → `role = "coreworker"`, `identifier: "local.xiliu.native.coreworker"` |
| `Sources/XiliuNativeTransport/NativeWorkerProfiles.swift` (L178) | `corePath: "Resources/native-sing-box"` | `corePath: "Helpers/NativeCoreWorker"` |
| `Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift` (L1253-L1254) | 註解提及 fallback 至 `Resources/native-sing-box` | 更新註解說明統一由 `Helpers/NativeCoreWorker` 提供 `--mode check`；若 `resolveWorkerPin` 回傳 `nil` 仍安全 fallback `corePin`（指向同一 `NativeCoreWorker` 或測試 stub） |
| `Sources/XiliuApp/NativeWorkspace.swift` (L71) | `corePath: "Resources/native-sing-box"` | `corePath: "Helpers/NativeCoreWorker"` |
| `Sources/XiliuApp/NativeProductEnvironment.swift` (L227-L228) | `paths.append(contents.appendingPathComponent("Resources/native-sing-box"))` / `"Resources/sing-box"` | 改為 `paths.append(contents.appendingPathComponent("Helpers/NativeCoreWorker"))` |

---

### 3.3 六大驗證、打包與簽署腳本契約同步更新

#### 3.3.1 `scripts/build_patched_core.py`（L1-L286）

- **改動要點**：
  1. L163-L193：預設**不再編譯**獨立 `sing-box` 二進位檔（移除 `sing-box` 建置步驟，或改為僅在 `--legacy-standalone-sing-box` 測試旗標開啟時才編譯，預設關閉）。
  2. L194-L226：保留 `NativeCoreWorker` 離線編譯，並在 `worker_ldflags_parts` 中加入原 `sing-box` 所帶的 runtime 預設值 `-X runtime.godebugDefault=multipathtcp=0,tlssha1=1`（原本僅在 L170 給 `sing-box`），確保兩者執行期網路行為完全等價。
  3. L227-L229：驗證輸出改為雙重自檢：
     ```python
     cli_version_out = subprocess.check_output([str(worker_bin), "--mode", "cli", "version"], text=True, timeout=15)
     worker_version_out = subprocess.check_output([str(worker_bin), "--version"], text=True, timeout=15)
     ```
  4. L233-L280：`build-receipt.json`（schema 維持 2，新增 `"unifiedCoreWorker": True`，`singBox` 欄位指向同一 `worker_bin` 之 `path`/`sha256`/`bytes` 與 `cli_version_out`，確保舊版讀取腳本不崩潰）與 `Vendor/product-core.json` 中 `corePath` / `coreSHA256` 統一指向 `Vendor/xiliu-core-1.14.2/NativeCoreWorker` 及其真實 SHA-256。
  5. L88-L97 `write_notice`：更新說明為「Unified `NativeCoreWorker`（含內建 sing-box v1.14.2 執行期與 `--mode cli` 工具）」。

#### 3.3.2 `scripts/package_release_candidate.py`（L72-L98、L296-L420）

- **改動要點**：
  1. L78-L85：`load_verified_vendor_and_catalog()` 允許 `corePath == workerPath` 且 `coreSHA256 == workerSHA256`，不再額外要求獨立 `sing-box` 檔。
  2. L301、L308、L336：刪除 `dst_core = resources / "native-sing-box"`、`copy_regular(core_bin, dst_core, 0o755)`，從 `executable_files` 移除 `dst_core`。
  3. L340-L345：刪除 `core_cdhash = codesign_adhoc(dst_core, "local.xiliu.native.core", min_ent)`，改由 `coreworker_cdhash = codesign_adhoc(dst_coreworker, "local.xiliu.native.coreworker", min_ent)` 同時供給 `tun_manifest["coreCDHash"]`：
     ```python
     _sw_cdhash = codesign_adhoc(resources / "ScriptWorker.app", "local.xiliu.scriptworker", sw_ent)
     coreworker_cdhash = codesign_adhoc(dst_coreworker, "local.xiliu.native.coreworker", min_ent)
     helper_cdhash = codesign_adhoc(dst_helper, "local.xiliu.native.tunhelper", min_ent)
     agent_cdhash = codesign_adhoc(contents / "XPCServices/NativeRuntimeAgent.xpc", "local.xiliu.native.runtime.development", min_ent)
     ```
  4. L347-L385：`packaged_core_sha = packaged_worker_sha`，寫入 `NativeRuntime.json`（`coreOriginalSHA256 == workerOriginalSHA256`、`coreSHA256 == workerSHA256`）與 `NativeTUN.json`（`coreSHA256 == packaged_worker_sha`、`coreCDHash == coreworker_cdhash`）。
  5. L409-L416：`package-receipt.json` 的 `binaries` 移除 `"native-sing-box"` 項目，僅留 5 個 Mach-O 二進位（`XiliuApp`、`NativeRuntimeAgent`、`NativeTUNHelper`、`NativeCoreWorker`、`ScriptWorker`）。

#### 3.3.3 `scripts/prepare_xcode_signing_bundle.py`（L27-L61、L133-L161、L242-L269）

- **改動要點**：
  1. `STEPS`（L27-L35）：移除 `("2-Sign-SingBox", "singbox")`，重新編號為 6 個循序步驟：
     ```python
     STEPS: list[tuple[str, str]] = [
         ("1-Sign-ScriptWorker", "scriptworker"),
         ("2-Sign-NativeCoreWorker", "coreworker"),
         ("3-Sign-NativeTUNHelper", "tunhelper"),
         ("4-Sign-NativeRuntimeAgent", "runtimeagent"),
         ("5-Refresh-Manifest-Pins", "refresh-pins"),
         ("6-Sign-Outer-XiliuApp", "outer-app"),
     ]
     ```
  2. `INNER_SPECS`（L54-L60）：移除 `("core", "Contents/Resources/native-sing-box", ...)`，保留 4 個內層目標：`worker`、`coreworker`、`helper`、`agent`。
  3. `refresh_app`（L133-L160）：
     - `runtime_json["coreSHA256"] = components["coreworker"]["sha256"]`
     - `runtime_json["workerSHA256"] = components["coreworker"]["sha256"]`
     - `tun_json["coreSHA256"] = components["coreworker"]["sha256"]`
     - `tun_json["coreCDHash"] = components["coreworker"]["cdhash"]`
     - `signing_policy["components"]` 鍵集合改為 `("coreworker", "agent", "helper", "worker")`。
  4. `SIGN_STEP_SH`（L242-L269）：移除 `singbox)` 分支。

#### 3.3.4 `scripts/validate_signed_app.py`（L54-L61、L219-L230、L293-L330、L424-L471）

- **改動要點**：
  1. `EXPECTED_COMPONENTS`（L54-L61）：移除 `("native-sing-box", ...)`，共 5 個簽署元件。
  2. `macho_paths`（L219-L226）：移除 `"native-sing-box"`；並新增**反向防呆斷言**：
     ```python
     legacy_dup_core = contents / "Resources/native-sing-box"
     if legacy_dup_core.exists() or legacy_dup_core.is_symlink():
         errors.append("Deprecated duplicate binary must not be bundled: Contents/Resources/native-sing-box")
     ```
  3. L293-L300：`NativeRuntime.json` 驗證 `coreSHA256 == workerSHA256 == sha256_file(macho_paths["NativeCoreWorker"])`。
  4. L319-L322：`NativeTUN.json` 驗證 `coreSHA256 == sha256_file(macho_paths["NativeCoreWorker"])`。
  5. L425：`for tun_key, comp_key in (("coreCDHash", "NativeCoreWorker"), ("agentCDHash", "NativeRuntimeAgent"), ("helperCDHash", "NativeTUNHelper")):`
  6. L446-L452：`expected_policy_layout` 移除 `"core"`，僅驗證 `coreworker`、`agent`、`helper`、`worker` 四個角色。

#### 3.3.5 `scripts/package_local_self_use.py`（L393-L406）與 `scripts/package_local_update.py`（L33-L38、L169-L211、L339-L344、L397-L406）

- **`package_local_self_use.py`（L393-L401）**：
  ```python
  relative = {
      "app": "Contents/MacOS/XiliuApp",
      "coreworker": "Contents/Helpers/NativeCoreWorker",
      "agent": "Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent",
      "helper": "Contents/Library/LaunchServices/NativeTUNHelper",
  }
  ```
  移除原本 `"core": "Contents/Resources/native-sing-box"` 與可選 `if (app / "Contents/Helpers/NativeCoreWorker").is_file()` 判斷（改為強制必須存在，缺席即報錯）。
- **`package_local_update.py`**：
  - L33-L38：`RELATIVE` 將 `"core"` 改為 `"coreworker": "Contents/Helpers/NativeCoreWorker"`。
  - L190-L192：將 `identities["core"]` 檢核改為 `identities["coreworker"].get("identifier") == "local.xiliu.native.coreworker"`。
  - L200-L210：`validate_runtime` 對齊 `identities["coreworker"]` 與 `runtime["coreSHA256"]`/`runtime["workerSHA256"]`/`tun["coreSHA256"]`/`tun["coreCDHash"]`。

#### 3.3.6 `scripts/signing_policy.py`（L30-L40）、`scripts/signing_workflow.py`（L27-L69、L110-L185、L225-L234）、`scripts/signing_compositions.py`（L1-L44）

- **`signing_policy.py`（L30-L39）**：
  ```python
  APP_ID = 'local.xiliu.app.native.development'
  AGENT_ID = 'local.xiliu.native.runtime.development'
  COREWORKER_ID = 'local.xiliu.native.coreworker'
  HELPER_ID = 'local.xiliu.native.tunhelper'
  WORKER_ID = 'local.xiliu.scriptworker'
  RELATIVE = {
      'app': 'Contents/MacOS/XiliuApp',
      'coreworker': 'Contents/Helpers/NativeCoreWorker',
      'agent': 'Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent',
      'helper': 'Contents/Library/LaunchServices/NativeTUNHelper',
  }
  WORKER_PATH = 'Contents/Resources/ScriptWorker.app/Contents/MacOS/ScriptWorker'
  IDENTIFIERS = {'app': APP_ID, 'coreworker': COREWORKER_ID, 'agent': AGENT_ID, 'helper': HELPER_ID, 'worker': WORKER_ID}
  ```
- **`signing_workflow.py`**：
  - `refreshed_runtime`（L56-L62）：`result['coreSHA256'] = pins['coreworker']['sha256']`、`result['workerSHA256'] = pins['coreworker']['sha256']`。
  - `validate_runtime_bindings`（L64-L68）：核對 `runtime['coreSHA256'] == pins['coreworker']['sha256']` 且 `runtime.get('workerSHA256') == pins['coreworker']['sha256']`。
  - `preparation`（L114-L118）、`refresh`（L168-L179）、`validate`（L230）：`tun['coreSHA256'] = pins['coreworker']['sha256']`、`tun['coreCDHash'] = pins['coreworker']['cdhash']`。
- **`signing_compositions.py`（L25-L27）**：將主路徑判定更新為 `if path == 'Helpers/NativeCoreWorker': ... role = 'coreworker'`。

---

## 4. 遠端 Linux ARM64 靜態自檢指令

在 Linux ARM64 VPS 完成 WP-10 所有修改後，執行以下靜態驗證（零 macOS 編譯依賴）：

```bash
# 1. Python 腳本語法編譯檢查
python3 -m py_compile \
  scripts/build_patched_core.py \
  scripts/package_release_candidate.py \
  scripts/prepare_xcode_signing_bundle.py \
  scripts/validate_signed_app.py \
  scripts/package_local_self_use.py \
  scripts/package_local_update.py \
  scripts/signing_policy.py \
  scripts/signing_workflow.py \
  scripts/signing_compositions.py

# 2. 確認生產路徑與打包腳本已無殘留 Resources/native-sing-box（允許歷史相容註解或反向禁令檢查）
grep -rn --exclude-dir='.git' --exclude-dir='.build' --exclude-dir='docs' --exclude-dir='.backups' \
  'Resources/native-sing-box' Sources/ scripts/ NativeCoreWorker/

# 3. 確認 dependencies/sing-box/cmd/singboxcli 下無 package main 殘留
grep -rn '^package main' dependencies/sing-box/cmd/singboxcli/ && exit 1 || echo "OK: no package main in singboxcli"

# 4. 確認 NativeCoreWorker main.go 在 flag.NewFlagSet 之前攔截 --mode cli
python3 -c '
src = open("NativeCoreWorker/cmd/NativeCoreWorker/main.go").read()
assert src.index("extractCLIModeArgs") < src.index("flag.NewFlagSet"), "CLI intercept must precede flag.NewFlagSet"
print("OK: CLI mode intercept order verified")
'
```

---

## 5. 本機 macOS 編譯與實機驗收清單

拉回本機 Mac 後由本機代理執行（須透過 `/tmp/xiliu-shared-scratch/with_build_lock.sh`）：

1. **離線重編 Go 單一核心**：
   `python3 scripts/build_patched_core.py --team 6358D94W6V --update-product-core`
   - 確認僅產出 `Vendor/xiliu-core-1.14.2/NativeCoreWorker`，不再產出重複 `sing-box`（`.app` 預期減重約 **63.3 MiB**）。
   - 驗證 `./Vendor/xiliu-core-1.14.2/NativeCoreWorker --version` 回傳 JSON，且 `./Vendor/xiliu-core-1.14.2/NativeCoreWorker --mode cli version`、`--mode cli generate uuid`、`--mode cli schema`、`--mode cli rule-set compile` 均正常回傳 exit 0。
2. **Go 單元測試**：`go test ./cmd/NativeCoreWorker/... ./internal/parent/...` 全數通過。
3. **Swift 編譯與測試**：`swift test --filter NativeTool`、`CoreSlimmingInvariantTests`、`V20NodeConnectivityTests` 全數通過（並同步更新測試夾具中的 `Resources/native-sing-box` 參照至 `Helpers/NativeCoreWorker`，詳見 WP-13）。
4. **組裝、Xcode Apple Development 簽署與唯讀驗證**：
   - `python3 scripts/package_release_candidate.py`
   - `python3 scripts/prepare_xcode_signing_bundle.py --overwrite`（確認 6 個 Target 循序簽署全綠）
   - `python3 scripts/validate_signed_app.py --mode signed --expected-team 6358D94W6V --app ...` 回傳 `PASS`，且確認 `Contents/Resources/native-sing-box` 不存在。
5. **實機工具與 TUN 驗收**：在 App 內觸發「規則集編譯 / 格式檢查 / Schema / 產生 UUID」工具流程，並驗證 TUN 啟停與 `NativeLocalInstallation.verify` 正常通過。

---

## 6. 完成交接與提交規範

- 提交前確認 `git status` 僅含 WP-10 範圍內的檔案變更，絕不提交 `.build/` 或本機暫存檔。
- 使用標準提交訊息：
  ```bash
  git add dependencies/sing-box/cmd/ NativeCoreWorker/ Sources/ scripts/
  git commit -m "refactor(core): merge native-sing-box CLI into NativeCoreWorker --mode cli"
  ```
- 完成後於主進度表將 `WP-10` 狀態標記為 `DONE (REMOTE STATIC VERIFIED)`，並交棒給 `WP-11`。
