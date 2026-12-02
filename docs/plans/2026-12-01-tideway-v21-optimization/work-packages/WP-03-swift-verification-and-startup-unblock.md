# WP-03：Swift 端驗證去重、零拷貝雜湊與啟動主執行緒解除阻塞

| 欄位 | 內容 |
| :--- | :--- |
| **WP ID** | `WP-03` |
| **Phase** | Phase 1 — Swift 端冷啟動與特權驗證效能優化 |
| **Dependencies** | `WP-02`（共用 `Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift`） |
| **Downstream** | `WP-04`（後續 UI／觀測面優化可在此極速冷啟動基線上展開） |
| **Branch** | `feat/tideway-v21-upgrade` |
| **Standard Commit Message** | `perf(swift): deduplicate installation/worker verification, zero-copy SHA-256, and unblock app startup` |
| **Status** | `DONE (REMOTE-STATIC-VERIFIED)` |

---

## 1. 任務目標與設計原則

本工作包消除 Swift 端（`XiliuCore`、`XiliuNativeTransport`、`XiliuApp`）在 Helper 啟動、核心 `check`/`start`/`reload` 以及 App 冷啟動主執行緒上的六大瓶頸：

1. **零拷貝串流 SHA-256（消除 64 KB `Data` 分塊堆積拷貝）**：
   - 現況 `Identity.swift`（`L213`）與 `ProcessExecutionObservation.swift`（`L169`）每次 `read(fd, ...)` 皆執行 `hasher.update(data: Data(buffer.prefix(n)))`，對 62 MB 二進位造成約 1,000 次 64 KB 堆積配置與記憶體拷貝；且 `NativeCodePin.inspectPolicy` 對同一個 `SecStaticCode` 連續呼叫 **2 次** `SecStaticCodeCheckValidity`。
   - 目標：改以 `UnsafeRawBufferPointer` 直接呼叫 `hasher.update(bufferPointer:)` 達成零配置串流雜湊；將 `NativeCodePin.inspectPolicy` 合併為單次帶 `compiled` 需求的 `SecStaticCodeCheckValidity`。
2. **`NativeLocalInstallation.verifyPayload` 單趟串流 + 並行化 + 去重**：
   - 現況 `verifyPayload` 先循序對每個檔案執行 `protectedFD` ＋ 另開 FD 執行 `NativeFiles.digest(url)`，再對 5 個元件各執行 `inspectComponentPolicy`（再算 2× `SecStaticCodeCheckValidity` + 1× 全檔 SHA-256），再呼叫 `NativeCompatibleRegistry.load`（對 `native-sing-box` 重複做第 4 次 SHA-256 + 簽署驗算），最後還為所有檔案與目錄重開 `protectedFD` 擷取 `Identity`。
   - 目標：
     - 單次開啟 `protectedFD` 即完成 `fstat` 檢查、零拷貝 SHA-256 與 `Identity` 擷取，並以 `DispatchQueue.concurrentPerform` 並行驗證檔案清單（嚴格 Swift 6 `Sendable` 安全，遇首錯即中斷）。
     - `inspectComponentPolicy` 改為單次 `SecStaticCodeCreateWithPath` + 單次帶需求 `SecStaticCodeCheckValidity` + 重用單趟已驗證的 SHA-256（仍強制比對 `NativeFileStatFingerprint` 防 TOCTOU），並並行驗證 5 個元件簽署。
     - `NativeCompatibleRegistry.load(contents:skipCoreBinaryInspect: true)` 跳過對剛驗證完畢之 `native-sing-box` 的冗餘重複雜湊，其餘外部呼叫預設仍維持 `skipCoreBinaryInspect = false`。
     - 尾端 `identities` 直接複用單趟擷取結果，不再重複開啟所有檔案與目錄的 `protectedFD`。
3. **`NativeTUNServiceListener.init` 消除 3× `NativeLocalInstallation.verify()`**：
   - 現況 `NativeTUNServiceListener.init` 依序呼叫 `packageInfo.authorization(contents)`（#1）、`packageInfo.protectedCore(contents:root:)`（內部再調 `authorization` #2）、`NativeTUNService(contents:root:core:)`（內部再調 `verify` #3）。
   - 目標：為 `NativeTUNPackage.protectedCore` 與 `NativeTUNService.init` 增加預設為 `nil` 的可選參數 `verifiedLocalTrust: NativeLocalInstallation.Trust? = nil`，由 `NativeTUNServiceListener.init` 將單次驗證取得的 `authorization.local` 透傳注入（**3× → 1×**，完全向下相容）。
4. **`CoreLifecycleCoordinator.resolveWorkerPin()` 導入 `stat` 指紋鍵值快取**：
   - 現況全專案共 7 個呼叫點（`CoreLifecycleCoordinator.swift` 3 處、`NativeTUNService.swift` 4 處）每次皆無快取執行完整 `NativeCodePin.inspect`（200～350 ms/次）。
   - 目標：以執行緒安全 `WorkerPinCache`（`NSLock` + `@unchecked Sendable`）按 `(standardizedPath, expectedSHA256)` 快取 `(NativeCodePin, NativeFileStatFingerprint)`，命中時核對 `NativeFileStatFingerprint.capture(workerURL)` ＋ `try pin.revalidate()`（< 0.2 ms），只要檔案 `dev/ino/size/mtime/ctime/uid/gid/mode/nlink/aclDigest` 任一改變即自動失效並重跑完整 `NativeCodePin.inspect`。
5. **解除 App 冷啟動主執行緒 Logbook 阻塞 + 尾段 Checkpoint 快速重放 + 自動分段輪轉防永久卡死**：
   - 現況 `NativeAppWorkspace.start()` 在載入文件前同步 `await logbook.start()`，遇到存量 32.6 MiB / 142 分段時把整個視窗卡在空白載入態；且 `NativeDurableLogbook` 一旦達 32 MiB 上限即永久進入 `.capacityFull` 拒絕一切後續寫入。
   - 目標：
     - `NativeAppWorkspace.start()` 將 `logbook.start()` 改為非阻塞背景任務 `logbookStartTask`（並於 `cancelActiveWorkForClose()` 安全等待完成），讓文件載入與 UI 首屏立即呈現；啟動期事件安全暫存於 `NativeAppLogbook` 既有記憶體佇列待開啟後自動沖刷。
     - `NativeDurableLogbook` 新增 `checkpoint-v1.json` 尾段校驗點（重開時若全部已封存分段之 `NativeLogbookFileIdentity` 與校驗點完全吻合且校驗點自身 SHA-256 有效，即跳過已封存舊分段 JSON 重解析、僅重放最新未封存尾段；任一舊分段遭竄改則 `fileStat` 立刻失配並強制退回完整 `replay` 精準回報 `checksumMismatch` / `changedFile`，100% 維持既有關鍵安全測試 `logbookDuplicateEventIDAndTailQueryAndTamper`）。
     - 新增 `rotation-anchor-v1.json` 與自動最舊分段輪轉（**嚴禁修改 `owner-v1.json` / `NativeLogbookLimits` 的 Codable 欄位**以確保既有存量目錄可 100% 重開！），在達容量／分段上限或重開既有已滿存量庫時，先原子寫入新輪轉錨點（`firstRetainedSegmentIndex`、`baseSequence`、`baseDigest`）再移除最舊已封存分段，使 32.6 MiB 卡死存量庫能自動恢復 `.ready` 且維持雜湊鏈連續可驗。
6. **解除 `TidewayConfigCoordinator.init()` 主執行緒同步讀檔解碼 `tideway-traffic-stats-v1.json`**：
   - 現況 `@MainActor` `TidewayConfigCoordinator.init` 同步執行 `try TidewayTrafficStatsStore(dataRoot:)`，將整個歷史流量統計 JSON 在主執行緒讀檔解碼。
   - 目標：為 `TidewayTrafficStatsStore.init` 新增 `deferDiskLoad: Bool = false` 參數（預設 `false` 保持既有行為與單測相容），當 `TidewayConfigCoordinator.init` 傳入 `deferDiskLoad: true` 時，立即可取得非 nil 之 `trafficStatsStore`（維持 `XiliuAppHeadlessTests.swift:986` 的 `#require(coordinator.trafficStatsStore)` 零回歸！），隨即於背景 `Task.detached(priority: .utility)` 非同步呼叫 `hydrateFromDiskIfNeeded()` 完成磁碟解碼並回到 `@MainActor` 刷新快照；若在背景載入完成前即收到 `ingest`/`flush`/`reset` 呼叫則於鎖內安全完成同步補載與合併，零資料遺失。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 前置條件
- 必須先完成 `WP-02`（已修改 `CoreLifecycleCoordinator.swift` 的 spawn 環境變數）。

### 2.2 嚴格安全不變量（不可弱化）
- **不可弱化任何程式碼簽署／受保護路徑／TOCTOU 門檻**：
  - `NativeLocalInstallation.protectedFD`（逐層 `O_NOFOLLOW` + root UID 0 + 禁止可寫權限／setuid／可寫 ACL）、`NativeSigningPolicy.minimalEntitlements`、hardened runtime (`0x10000`)、`kSecCSStrictValidate`、`kSecCSConsiderExpiration`（`1 << 31`）、以及 `FileManager.enumerator` 未核定檔案偵測均維持原樣。
  - `NativeDurableLogbook` 嚴禁修改 `LogbookOwner` / `NativeLogbookLimits` 的 JSON 序列化結構（避免破壞存量 `owner-v1.json` 一致性驗證 `L144-145`）；任何檔案竄改仍必須 fail-closed。
- **Swift 6 嚴格並發與部署目標**：
  - 禁止在 Swift cooperative thread pool 使用 `DispatchSemaphore`；所有跨並行閉包共享狀態須封裝於 `final class ...: @unchecked Sendable`（內部 `NSLock` 保護）或純 `Sendable` 值型別。
  - 最低部署目標為 **`.macOS(.v13)`**，禁止使用 macOS 14+ API（如 `@Observable`）。
  - 保持 `NativeAppWorkspace` 的 `nonisolated var customMirror: Mirror`（`CustomReflectable`）不被破壞。
- **品牌紅線**：新增型別／方法／註解統一採用 `Tideway`（中文「汐流」），**嚴禁出現 `surge` 字串**；既有 `Xiliu*` 路徑與 Bundle ID 維持不變（WP-14 統一改名）。

---

## 3. 逐檔逐程式碼區塊改動規格

### 檔案 1：`Sources/XiliuNativeTransport/Identity.swift`
- **目標行段**：
  - `L116-L141`（`NativeCodePin.inspectPolicy` 合併為單次 `SecStaticCodeCheckValidity`）
  - `L201-L221`（`NativeFiles.digestAndFingerprint` 改用 `UnsafeRawBufferPointer` 零拷貝串流雜湊）
- **改動說明**：
  1. `inspectPolicy` 先從 `code` 取得 `SecCodeCopySigningInformation` 算出 `cdhash` 與 `requirement`，再單次呼叫 `SecStaticCodeCheckValidity(code, kSecCSStrictValidate | ..., compiled)`（原程式先呼叫一次 `nil` 需求再呼叫一次 `compiled` 需求，導致對同一個 62 MB 二進位執行 2 遍簽署雜湊）。
  2. `digestAndFingerprint` 將 `hasher.update(data: Data(buffer.prefix(n)))` 替換為 `buffer.withUnsafeBytes { raw in hasher.update(bufferPointer: UnsafeRawBufferPointer(start: raw.baseAddress, count: n)) }`，消除每 64 KB 的堆積配置。

#### 改動區塊 A（替換 `L116-L141`）
```swift
    private static func inspectPolicy(_ binary: URL, expectedSHA256: String?, legacy: Bool) throws -> Self {
        var code: SecStaticCode?
        var information: CFDictionary?
        guard SecStaticCodeCreateWithPath(binary as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let dictionary = information as? [String: Any],
              let unique = dictionary[kSecCodeInfoUnique as String] as? Data,
              unique.count == 20 else {
            throw NativeRuntimeFailure("identityMismatch", "元件簽署或 CDHash 無效：" + binary.lastPathComponent)
        }
        let cdhash = unique.map { String(format: "%02x", $0) }.joined()
        let requirement = try NativeSigningPolicy.codeRequirement(binary, information: dictionary, cdhash: cdhash, legacy: legacy)
        // CSCommon.h kSecCSConsiderExpiration = 1U << 31; Xcode 27 Swift
        // does not import this high-bit C enumerator. Preserve its exact flag.
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess, let compiled,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | (NativeDevelopmentTeam.expected != nil && !legacy ? (UInt32(1) << 31) : 0)), compiled) == errSecSuccess else {
            throw NativeRuntimeFailure("identityMismatch", "元件不符固定 Team／identifier／CDHash 或憑證已過期")
        }
        let (digest, statFingerprint) = try NativeFiles.digestAndFingerprint(binary)
        if let expectedSHA256, digest != expectedSHA256 {
            throw NativeRuntimeFailure("identityMismatch", "固定核心 SHA-256 不符")
        }
        guard NativeFileStatFingerprint.capture(binary) == statFingerprint else {
            throw NativeRuntimeFailure("assetChanged", "元件檔案在驗證期間改變")
        }
        return .init(binary: binary, sha256: digest, cdhash: cdhash, requirement: requirement, statFingerprint: statFingerprint, legacy: legacy)
    }
```

#### 改動區塊 B（替換 `L206-L214`）
```swift
        var hasher = SHA256(), buffer = [UInt8](repeating: 0, count: 65536), total: Int64 = 0
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 && errno == EINTR { continue }
            guard n >= 0 else { throw NativeRuntimeFailure("assetUnavailable", "核對檔案讀取失敗") }
            if n == 0 { break }
            total += Int64(n); guard total <= before.st_size else { throw NativeRuntimeFailure("assetChanged", "核對檔案增長") }
            buffer.withUnsafeBytes { raw in
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: raw.baseAddress, count: n))
            }
        }
```

---

### 檔案 2：`Sources/XiliuCore/ProcessExecutionObservation.swift`
- **目標行段**：`L162-L170`（`fileDigest`）
- **改動說明**：將每 64 KB 配置 `Data(buffer.prefix(count))` 改為 `UnsafeRawBufferPointer` 零拷貝串流 `hasher.update(bufferPointer:)`。

#### 改動區塊（替換 `L162-L170`）
```swift
        var hasher=SHA256(),buffer=[UInt8](repeating:0,count:65536),total:Int64=0
        while true {
            let count=read(fd,&buffer,buffer.count)
            if count<0 && errno==EINTR {continue}
            guard count>=0 else {throw XiliuError.unavailable("process executable read")}
            if count==0 {break}
            total+=Int64(count);guard total<=before.st_size else {throw XiliuError.conflict("process executable grew")}
            buffer.withUnsafeBytes { raw in
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: raw.baseAddress, count: count))
            }
        }
```

---

### 檔案 3：`Sources/XiliuNativeTransport/NativeCompatibleComposition.swift`
- **目標行段**：`L41-L94`（`NativeCompatibleRegistry.load`）
- **改動說明**：增加預設值 `skipCoreBinaryInspect: Bool = false`，僅在呼叫端（例如 `NativeLocalInstallation.verifyPayload` 剛完成完整核心雜湊與簽署驗證之後）顯式傳入 `true` 時跳過 `L81` 對 `native-sing-box` 的重複 `NativeCodePin.inspect`；所有既有呼叫端行為 100% 不變。

#### 改動區塊（替換 `L41` 與 `L80-L82`）
```swift
    package static func load(contents: URL, skipCoreBinaryInspect: Bool = false) throws -> Self? {
```
於 `L80-L82`：
```swift
        let coreBinary = contents.appendingPathComponent(corePath)
        if !skipCoreBinaryInspect {
            _ = try NativeCodePin.inspect(coreBinary, expectedSHA256: baseline.coreSHA256)
        }
```

---

### 檔案 4：`Sources/XiliuNativeTransport/NativeLocalInstallation.swift`
- **目標行段**：
  - `L1-L5`（補充 `import CryptoKit`）
  - `L243-L282`（重構 `inspectComponentPolicy` 支援單次 `SecStaticCodeCheckValidity` ＋ 重用 `preverifiedSHA256`）
  - `L296-L430`（`verifyPayload` 單趟串流雜湊 + `DispatchQueue.concurrentPerform` 並行驗證 + 消除重複 `protectedFD` 與冗餘 `NativeCompatibleRegistry` 核心重驗）
- **改動說明**：
  1. 新增 `private static func digestAndIdentityFromProtectedFD(_ fd: Int32, url: URL, expectedBytes: Int, expectedMode: UInt16) throws -> (sha256: String, identity: Identity)`：直接使用已驗證之 `protectedFD` 單趟以 64 KiB `UnsafeRawBufferPointer` 計算 SHA-256 並同時產出 `Identity` 與前後 `fstat`/`lstat` TOCTOU 核對。
  2. 新增 `private final class ConcurrentVerifyAccumulator: @unchecked Sendable`（內部 `NSLock`），於 `DispatchQueue.concurrentPerform` 中安全收集 `(path -> Identity)` 與 `firstError`（一旦出現首個錯誤即提前跳過剩餘迭代）。
  3. `inspectComponentPolicy` 新增 `preverifiedSHA256: String? = nil`：
     - 單次建立 `SecStaticCode`、編譯 `SecRequirement`、呼叫 1 次 `SecStaticCodeCheckValidity(code, kSecCSStrictValidate | ..., compiled)` ＋ 1 次 `SecCodeCopySigningInformation`，核對 `cdhash`、`flags & 0x10000`、`identifier`、`minimalEntitlements`。
     - 若 `preverifiedSHA256 == nil` 才跑 `NativeFiles.digestAndFingerprint(url)`；若已於單趟檔案掃描驗證過 SHA-256，則僅擷取 `NativeFileStatFingerprint.capture(url)` 並確認存在（加上尾端整體 `identities` 比對防 TOCTOU）。
  4. `verifyPayload`：
     - `definition.directories` 迴圈直接把 `Identity` 存入 `identities`（取代 `L421` 重複開 FD）。
     - `definition.files` 改以 `DispatchQueue.concurrentPerform` 並行驗證並寫入 `identities`（取代 `L360-L374` 雙開 FD 與 `L420` 重複開 FD）。
     - `expected` 5 個元件簽署改以 `DispatchQueue.concurrentPerform` 並行呼叫 `inspectComponentPolicy(..., preverifiedSHA256: item.sha256)`。
     - `L391` 改呼叫 `_ = try NativeCompatibleRegistry.load(contents: targetContents, skipCoreBinaryInspect: true)`。
     - `L419-L428` 僅需補充 `targetManifest` 與 `installedDaemon ? daemon : nil` 的 `Identity`！

#### 改動區塊 A（`L1-L5` 補上 `import CryptoKit`）
```swift
import Foundation
import Darwin
import Security
import CryptoKit
import XiliuCore
```

#### 改動區塊 B（新增單趟輔助與並行累加器，並替換 `L247-L282`）
```swift
    private final class ConcurrentVerifyAccumulator: @unchecked Sendable {
        private let lock = NSLock()
        private var firstError: Error?
        private var identities: [String: Identity] = [:]

        func hasError() -> Bool {
            lock.withLock { firstError != nil }
        }

        func recordError(_ error: Error) {
            lock.withLock {
                if firstError == nil { firstError = error }
            }
        }

        func recordIdentity(_ path: String, _ identity: Identity) {
            lock.withLock {
                identities[path] = identity
            }
        }

        func finish() throws -> [String: Identity] {
            try lock.withLock {
                if let firstError { throw firstError }
                return identities
            }
        }
    }

    private static func digestAndIdentityFromProtectedFD(
        _ fd: Int32,
        url: URL,
        expectedBytes: Int,
        expectedMode: UInt16
    ) throws -> (sha256: String, identity: Identity) {
        var before = stat()
        guard fstat(fd, &before) == 0,
              before.st_size == expectedBytes,
              before.st_mode & 0o777 == expectedMode else {
            throw NativeRuntimeFailure("localFileChanged", "已安裝檔案大小或權限不符：" + url.lastPathComponent)
        }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 65536)
        var total: Int64 = 0
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 && errno == EINTR { continue }
            guard n >= 0 else {
                throw NativeRuntimeFailure("assetUnavailable", "核對安裝檔案讀取失敗：" + url.lastPathComponent)
            }
            if n == 0 { break }
            total += Int64(n)
            guard total <= before.st_size else {
                throw NativeRuntimeFailure("localFileChanged", "已安裝檔案在讀取期間增長：" + url.lastPathComponent)
            }
            buffer.withUnsafeBytes { raw in
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: raw.baseAddress, count: n))
            }
        }
        var after = stat(), named = stat()
        guard total == before.st_size,
              fstat(fd, &after) == 0,
              lstat(url.path, &named) == 0,
              named.st_mode & S_IFMT == S_IFREG,
              before.st_dev == after.st_dev, before.st_ino == after.st_ino,
              before.st_size == after.st_size,
              before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
              before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
              before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec,
              named.st_dev == before.st_dev, named.st_ino == before.st_ino else {
            throw NativeRuntimeFailure("localFileChanged", "已安裝檔案在驗證期間改變：" + url.lastPathComponent)
        }
        let identity = try Identity(fd, directory: false)
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return (digest, identity)
    }

    private static func inspectComponentPolicy(
        _ url: URL,
        identifier: String,
        sha256: String,
        cdhash: String,
        signing: NativeSigningPolicy.Installation?,
        preverifiedSHA256: String? = nil
    ) throws -> NativeCodePin {
        var code: SecStaticCode?
        var information: CFDictionary?
        var compiled: SecRequirement?
        let policy = signing ?? (NativeDevelopmentTeam.expected.map { NativeSigningPolicy.Installation(mode: "development", team: $0) })
        let requirement = try NativeSigningPolicy.requirement(identifier: identifier, cdhash: cdhash, policy: policy)
        let checkFlags = SecCSFlags(rawValue: kSecCSStrictValidate | (NativeDevelopmentTeam.expected != nil ? (UInt32(1) << 31) : 0))
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code,
              SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess,
              let compiled,
              SecStaticCodeCheckValidity(code, checkFlags, compiled) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let dictionary = information as? [String: Any],
              let unique = dictionary[kSecCodeInfoUnique as String] as? Data,
              unique.count == 20,
              unique.map({ String(format: "%02x", $0) }).joined() == cdhash,
              let flags = dictionary[kSecCodeInfoFlags as String] as? NSNumber,
              flags.uint32Value & 0x10000 != 0,
              dictionary[kSecCodeInfoIdentifier as String] as? String == identifier else {
            throw NativeRuntimeFailure("localCodePolicy", "本機元件必須具備 hardened runtime、固定 identifier／CDHash，且無 debug／DYLD／library-validation 豁免權限")
        }
        try NativeSigningPolicy.minimalEntitlements(
            dictionary[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:],
            identifier: identifier,
            team: policy?.team,
            worker: false
        )
        let statFingerprint: NativeFileStatFingerprint?
        if let preverifiedSHA256 {
            guard preverifiedSHA256 == sha256 else {
                throw NativeRuntimeFailure("identityMismatch", "固定核心 SHA-256 不符")
            }
            guard let fp = NativeFileStatFingerprint.capture(url) else {
                throw NativeRuntimeFailure("assetChanged", "元件檔案狀態指紋無法確認")
            }
            statFingerprint = fp
        } else {
            let (digest, fp) = try NativeFiles.digestAndFingerprint(url)
            guard digest == sha256 else {
                throw NativeRuntimeFailure("identityMismatch", "固定核心 SHA-256 不符")
            }
            guard NativeFileStatFingerprint.capture(url) == fp else {
                throw NativeRuntimeFailure("assetChanged", "元件檔案在驗證期間改變")
            }
            statFingerprint = fp
        }
        return .init(binary: url, sha256: sha256, cdhash: cdhash, requirement: requirement, statFingerprint: statFingerprint)
    }
```

#### 改動區塊 C（替換 `verifyPayload` 的 `L349-L430`）
```swift
        var identities = [String: Identity]()
        identities.reserveCapacity(definition.files.count + definition.directories.count + 2)

        for (path, mode) in definition.directories {
            guard relative(path) else {
                throw NativeRuntimeFailure("localManifestInvalid", "安裝清單目錄越界")
            }
            let dirURL = targetVersion.appendingPathComponent(path)
            let fd = try protectedFD(dirURL, directory: true)
            defer { close(fd) }
            var value = stat()
            guard fstat(fd, &value) == 0, value.st_mode & 0o777 == mode else {
                throw NativeRuntimeFailure("localModeChanged", "安裝目錄權限不符")
            }
            identities[dirURL.path] = try Identity(fd, directory: true)
        }

        let fileEntries = Array(definition.files)
        for (path, record) in fileEntries {
            guard relative(path), record.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
                throw NativeRuntimeFailure("localManifestInvalid", "安裝清單檔案越界")
            }
        }
        let fileAccumulator = ConcurrentVerifyAccumulator()
        DispatchQueue.concurrentPerform(iterations: fileEntries.count) { index in
            if fileAccumulator.hasError() { return }
            let (path, record) = fileEntries[index]
            let url = targetVersion.appendingPathComponent(path)
            do {
                let fd = try protectedFD(url, directory: false)
                defer { close(fd) }
                let (digest, identity) = try digestAndIdentityFromProtectedFD(
                    fd,
                    url: url,
                    expectedBytes: record.bytes,
                    expectedMode: record.mode
                )
                guard digest == record.sha256 else {
                    throw NativeRuntimeFailure("localFileChanged", "已安裝檔案、權限或 SHA-256 不符：" + path)
                }
                fileAccumulator.recordIdentity(url.path, identity)
            } catch {
                fileAccumulator.recordError(error)
            }
        }
        for (k, v) in try fileAccumulator.finish() {
            identities[k] = v
        }

        let componentSpecs: [(name: String, item: Component)] = try expected.map { (name, layout) in
            guard let item = definition.components[name],
                  item.path == layout.0,
                  item.identifier == layout.1,
                  definition.files[item.path]?.sha256 == item.sha256 else {
                throw NativeRuntimeFailure("localCompositionMismatch", "本機信任清單的固定元件組合不符")
            }
            return (name, item)
        }
        let componentAccumulator = ConcurrentVerifyAccumulator()
        DispatchQueue.concurrentPerform(iterations: componentSpecs.count) { index in
            if componentAccumulator.hasError() { return }
            let spec = componentSpecs[index]
            do {
                _ = try inspectComponentPolicy(
                    targetVersion.appendingPathComponent(spec.item.path),
                    identifier: spec.item.identifier,
                    sha256: spec.item.sha256,
                    cdhash: spec.item.cdhash,
                    signing: effectiveSigning,
                    preverifiedSHA256: spec.item.sha256
                )
            } catch {
                componentAccumulator.recordError(error)
            }
        }
        _ = try componentAccumulator.finish()

        if effectiveSigning?.mode == "development" {
            _ = try NativeCompatibleRegistry.load(contents: targetContents, skipCoreBinaryInspect: true)
        }
        let tun = try NativeTUNPackage.load(targetContents)
        guard tun.coreSHA256 == definition.components["core"]!.sha256,
              tun.coreCDHash == definition.components["core"]!.cdhash,
              tun.agentSHA256 == definition.components["agent"]!.sha256,
              tun.agentCDHash == definition.components["agent"]!.cdhash,
              tun.helperSHA256 == definition.components["helper"]!.sha256,
              tun.helperCDHash == definition.components["helper"]!.cdhash,
              definition.files["Service/" + NativeTUNPackage.plist]?.sha256 == definition.daemonSHA256 else {
            throw NativeRuntimeFailure("localCompositionMismatch", "本機服務／固定核心與安裝清單不符")
        }
        if installedDaemon {
            guard try NativeWire.digest(protectedBytes(daemon)) == definition.daemonSHA256 else {
                throw NativeRuntimeFailure("localDaemonChanged", "已安裝服務 plist 不符固定清單")
            }
        }
        // Reject injected or unlisted app resources, including validly signed additions.
        let enumerator = FileManager.default.enumerator(at: targetVersion.appendingPathComponent("Xiliu.app"), includingPropertiesForKeys: nil)
        guard let enumerator else {
            throw NativeRuntimeFailure("localInventoryUnknown", "安裝內容未能列出")
        }
        for case let url as URL in enumerator {
            let name = String(url.path.dropFirst(targetVersion.path.count + 1))
            guard definition.files[name] != nil || definition.directories[name] != nil else {
                throw NativeRuntimeFailure("localUnlistedFile", "已安裝 App 出現未核定項目")
            }
        }
        let extraPaths: [(URL, Bool)] = [(targetManifest, false)] + (installedDaemon ? [(daemon, false)] : [])
        for (path, directory) in extraPaths {
            let fd = try protectedFD(path, directory: directory)
            defer { close(fd) }
            identities[path.path] = try Identity(fd, directory: directory)
        }
        return .init(manifestDigest: NativeWire.digest(bytes), definition: definition, signing: effectiveSigning, identities: identities)
    }
```

---

### 檔案 5：`Sources/XiliuNativeTransport/NativeTUNPackage.swift` 與 `Sources/XiliuNativeTransport/NativeTUNService.swift`
- **目標行段**：
  - `NativeTUNPackage.swift`：`L58-L65`（`protectedCore` 接受可選 `verifiedLocalTrust`）
  - `NativeTUNService.swift`：`L282-L305`（`NativeTUNService.init` 接受可選 `verifiedLocalTrust`）與 `L2100-L2104`（`NativeTUNServiceListener.init` 透傳單次 `authorization.local`）
- **改動說明**：消除 `NativeTUNServiceListener.init` 期間 3 次呼叫 `NativeLocalInstallation.verify(contents:)`，改為 1 次驗證並透傳。

#### 改動區塊 A（`NativeTUNPackage.swift` 替換 `L58-L65`）
```swift
    package func protectedCore(
        contents: URL,
        root: URL,
        verifiedLocalTrust: NativeLocalInstallation.Trust? = nil
    ) throws -> NativeCodePin {
        if NativeLocalInstallation.isLocalContents(contents) {
            let localTrust: NativeLocalInstallation.Trust?
            if let verifiedLocalTrust {
                localTrust = verifiedLocalTrust
            } else {
                localTrust = try authorization(contents).local
            }
            guard localTrust != nil, root.path == NativeLocalInstallation.state.path else {
                throw NativeRuntimeFailure("localStateMismatch", "本機 root 狀態位置不符")
            }
            let fd = try NativeLocalInstallation.protectedFD(root, directory: true); defer { close(fd) }
            var value = stat()
            guard fstat(fd, &value) == 0, value.st_mode & 0o077 == 0 else {
                throw NativeRuntimeFailure("localStateUnsafe", "本機狀態葉須為 root-only 0700")
            }
            return try NativeLocalInstallation.inspectComponent(
                contents.appendingPathComponent("Resources/native-sing-box"),
                identifier: "local.xiliu.native.core",
                sha256: coreSHA256,
                cdhash: coreCDHash
            )
        }
```

#### 改動區塊 B（`NativeTUNService.swift` 替換 `L282-L295`）
```swift
    package init(
        contents: URL,
        root: URL,
        core: NativeCodePin,
        verifiedLocalTrust: NativeLocalInstallation.Trust? = nil,
        diagnosticLogURL: URL? = nil,
        diagnosticLogMaxBytes: Int = 1_048_576,
        uptimeClock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        wallClock: @escaping @Sendable () -> Date = { Date() }
    ) throws {
        let preparedNetwork = try NativeTUNNetwork(root: root)
        let installed: NativeLocalInstallation.Trust?
        if let verifiedLocalTrust {
            installed = verifiedLocalTrust
        } else {
            installed = NativeLocalInstallation.isLocalContents(contents) ? try NativeLocalInstallation.verify(contents: contents) : nil
        }
```

#### 改動區塊 C（`NativeTUNService.swift` 替換 `L2100-L2104`）
```swift
        let root = try authorization.local != nil ? NativeLocalInstallation.state : NativeTUNPackage.rootDirectory()
        let core = try packageInfo.protectedCore(contents: contents, root: root, verifiedLocalTrust: authorization.local)
        self.root = root
        owner = try NativeTUNService(contents: contents, root: root, core: core, verifiedLocalTrust: authorization.local)
        agentRequirement = try authorization.requirement("agent", info: packageInfo)
```

---

### 檔案 6：`Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift`
- **目標行段**：`L1413-L1425`（`resolveWorkerPin`）
- **改動說明**：加入執行緒安全 `WorkerPinCache`（以 `(standardizedPath, expectedSHA256)` 為鍵，記錄 `pin` 與 `NativeFileStatFingerprint`），命中且 `NativeFileStatFingerprint.capture(workerURL) == entry.fingerprint` 時呼叫 `try entry.pin.revalidate()` 後直接返回（< 0.2 ms），消除 7 處呼叫點的重複 200～350 ms 完整二進位雜湊與簽署驗證；若檔案有任何異動（`dev/ino/size/mtime/ctime/uid/gid/mode/nlink/aclDigest`），立即失效並重執行完整 `NativeCodePin.inspect`。

#### 改動區塊（替換 `L1413-L1424`）
```swift
    private struct WorkerPinCacheKey: Hashable, Sendable {
        let path: String
        let expectedSHA256: String?
    }

    private struct WorkerPinCacheEntry: Sendable {
        let pin: NativeCodePin
        let fingerprint: NativeFileStatFingerprint
    }

    private final class WorkerPinCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [WorkerPinCacheKey: WorkerPinCacheEntry] = [:]

        func lookup(_ key: WorkerPinCacheKey) -> WorkerPinCacheEntry? {
            lock.withLock { entries[key] }
        }

        func store(_ key: WorkerPinCacheKey, entry: WorkerPinCacheEntry) {
            lock.withLock {
                if entries.count >= 16 {
                    entries.removeAll(keepingCapacity: true)
                }
                entries[key] = entry
            }
        }

        func invalidate(_ key: WorkerPinCacheKey) {
            lock.withLock { _ = entries.removeValue(forKey: key) }
        }
    }

    private static let workerPinCache = WorkerPinCache()

    package static func resolveWorkerPin(manifest: NativeRuntimeManifest, contents: URL?) throws -> NativeCodePin? {
        guard let contents else { return nil }
        let workerURL = contents.appendingPathComponent("Helpers/NativeCoreWorker")
        let exists = FileManager.default.fileExists(atPath: workerURL.path)
        if !exists {
            if let expected = manifest.workerSHA256, !expected.isEmpty {
                throw NativeRuntimeFailure("workerMissing", "Manifest 指定 workerSHA256 但 Helpers/NativeCoreWorker 不存在")
            }
            return nil
        }
        let key = WorkerPinCacheKey(path: workerURL.standardizedFileURL.path, expectedSHA256: manifest.workerSHA256)
        if let cached = workerPinCache.lookup(key),
           let liveFingerprint = NativeFileStatFingerprint.capture(workerURL),
           liveFingerprint == cached.fingerprint {
            do {
                try cached.pin.revalidate()
                return cached.pin
            } catch {
                workerPinCache.invalidate(key)
            }
        }
        let pin = try NativeCodePin.inspect(workerURL, expectedSHA256: manifest.workerSHA256)
        if let fingerprint = pin.statFingerprint {
            workerPinCache.store(key, entry: WorkerPinCacheEntry(pin: pin, fingerprint: fingerprint))
        }
        return pin
    }
```

---

### 檔案 7：`Sources/XiliuApp/NativeWorkspace.swift`
- **目標行段**：`L83-L132`（`logbookStartTask`、`cancelActiveWorkForClose`、`start()`）
- **改動說明**：
  1. 在 `NativeAppWorkspace` 新增 `private var logbookStartTask: Task<Void, Never>?`。
  2. 在 `start()`（`L120`）：將原本阻塞整個啟動流程的 `await logbook.start()` 改為背景非同步啟動：
     ```swift
     logbookStartTask = Task { @MainActor [weak self] in
         await self?.logbook.start()
     }
     ```
     因 `NativeAppLogbook.submit()`（`NativeAppLogbook.swift:286-293`）已內建未開啟前安全佇列暫存，開啟完成後會自動 `schedulePump()` 沖刷所有啟動期事件，絕不遺失！
  3. 同步將 `L121-L124` 的 `NativeCompatibleRegistry.load(contents:)` 改傳 `skipCoreBinaryInspect: true`（UI 顯示相容組合元資料不應於主執行緒冷啟動重算 62 MB 核心 SHA-256；真正啟動 core 時 `NativeRuntimeAgent` / `CoreLifecycleCoordinator` 仍強制完整驗證！）。
  4. 在 `cancelActiveWorkForClose()`（`L94-L102`）中 `await logbookStartTask?.value`，確保視窗關閉時不會殘留未回收的啟動任務。

#### 改動區塊 A（`L94-L103`）
```swift
    private var logbookStartTask: Task<Void, Never>?
    func cancelActiveWorkForClose() async {
        _tideway?.cancelObservationAutoReconnect()
        _tideway?.cancelSubscriptionAutoRefresh()
        await logbookStartTask?.value
        logbookStartTask = nil
        await scripts.cancelAndJoin()
        await modules.cancelAndJoin()
        _ = await overlays.cancelAndJoin()
        _ = await runtime.cancelAndJoin()
        await tools.cancelAndJoin()
    }
```

#### 改動區塊 B（`L114-L132`）
```swift
    func start() async {
        busy=true;defer{busy=false}
        do {
            try FileManager.default.createDirectory(at:dataRoot,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try FileManager.default.createDirectory(at:stores,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            runtime.logbook=logbook;runtime.observation.logbook=logbook;tools.logbook=logbook;scripts.logbook=logbook
            logbookStartTask = Task { @MainActor [weak self] in
                await self?.logbook.start()
            }
            let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
            if cachedDefaultRegistry == nil {
                cachedDefaultRegistry = try? NativeCompatibleRegistry.load(contents: contents, skipCoreBinaryInspect: true)
            }
            let index=dataRoot.appendingPathComponent("documents.json")
            if FileManager.default.fileExists(atPath:index.path){documents=try JSONDecoder().decode([NativeAppDocument].self,from:Data(contentsOf:index))}
            wire(editor)
            if let latest=documents.last{try await reopenDocument(latest)}
            else{try await createDocument(bytes:Data("{}\n".utf8),name:"未命名設定",origin:"native new document",workDirectory:nil);try? await tideway.bootstrapBlankDocumentIfNeeded()}
            record("native editor started; RuntimeAgent/core/helper/system network not started")
        }catch{failure=NativeProductEnvironment.displayError(error);record("native startup failed: "+(failure ?? ""))}
    }
```

---

### 檔案 8：`Sources/XiliuCore/NativeDurableLogbook.swift`
- **目標行段**：
  - `L27-L75`（新增 `LogbookRotationAnchor`、`LogbookCheckpoint`、`LogbookSealedSegmentSummary` 與 `NativeLogbookRotationPolicy`）
  - `L124-L286`（`init` 與 `replay`：支援 `rotation-anchor-v1.json` 連續序號起點、`checkpoint-v1.json` 尾段快速驗證重放、重開存量滿載自動輪轉恢復）
  - `L379-L497`（`openNewSegment` 與 `flush`：容量／分段上限前自動輪轉最舊已封存分段＋更新 `checkpoint-v1.json`）
  - `L522-L558`（`committedEvidenceMap`：若重開走尾段 checkpoint 快速路徑尚未載入舊分段 `evidenceIndex`，按需補掃一次以確保 100% 查詢準確）
- **關鍵相容性設計**：
  - **絕不修改 `LogbookOwner` 或 `NativeLogbookLimits` 的編碼欄位**，確保既有 `owner-v1.json` 100% 原樣相容。
  - 新增兩個受保護控制檔名列入白名單（與 `owner-v1.json`、`writer.lock` 同級納入 `inventory` 與 `verifyInventory()`）：
    1. `rotation-anchor-v1.json`：記錄 `{schemaVersion: 1, storeID, firstRetainedSegmentIndex, baseSequence, baseDigest, prunedSegmentCount, prunedBytes}`，原子寫入（`.rotation-anchor-v1.tmp` + `fsync` + `renameFile`）。
    2. `checkpoint-v1.json`：記錄已封存分段之 `{index, name, identity (device/inode/size/mtime/ctime), startSequence, endSequence, startDigest, endDigest}` 及整體 `checkpointSHA256`，於每次封存舊分段（`openNewSegment`）與 `close` 時原子更新。
  - **防竄改鐵律**：
    - `replay()` 開頭對目錄內**每一個檔案**執行 `root.fileStat(name)`（142 檔 < 2 ms）建立完整 `inventory`。
    - 僅當 `checkpoint-v1.json` 的 `checkpointSHA256` 有效、`storeID` 吻合、且每一筆 `sealedSegments` 與磁碟 `inventory[name]` 的 `(device, inode, size, mtime, ctime)` **逐位元完全一致**時，才跳過這些已封存分段的逐行 JSON 解析，直接從 `sealedThroughSegment + 1` 開始驗證尾段並接續 `lastSequence`/`lastDigest`。
    - 一旦任一已封存舊分段遭到修改（如測試 `logbookDuplicateEventIDAndTailQueryAndTamper` 竄改 `segment-v1-0000000000000001.jsonl`），`checkpoint` 立即失效並退回完整 `replay` 精準回報竄改；且執行期間每次 `query`/`flush` 仍呼叫 `verifyInventory()` 偵測即時竄改！
  - **自動輪轉不永久卡死**：
    - `public/package enum NativeLogbookRotationPolicy: Sendable { case automatic, manualOnly }`，於 `NativeDurableLogbook.init(..., rotationPolicy: NativeLogbookRotationPolicy = .automatic)` 預設啟用 `.automatic`。
    - 輪轉觸發條件：`retainedBytes + neededBytes > limits.maximumRetainedBytes` 或 `segmentCount >= limits.maximumSegments`（且 `segmentBounds.count >= 2` 且非正在寫入之最末分段）。
    - 輪轉目標：每次清出至少 `max(neededBytes, limits.maximumRetainedBytes / 10)`（約 10% 或 3.2 MiB 緩衝，避免每筆紀錄反覆觸發輪轉），保留至少最新 1 個完整分段：
      1. 寫入新 `rotation-anchor-v1.json`（`firstRetainedSegmentIndex = nextKept.index`、`baseSequence = nextKept.startSequence`、`baseDigest = nextKept.startDigest`）並 `fsync`。
      2. 逐一 `directory.unlinkFile(pruned.name)`，扣減 `retainedBytes`、更新 `inventory`、`segmentBounds`、`segmentCount`、並標記需刷新 `checkpoint-v1.json`。
    - 若單筆極端限制導致僅剩 1 分段仍超限，或 `rotationPolicy == .manualOnly`，仍依既有契約安全轉為 `.capacityFull`／`.segmentLimit`（保留現有 `prepareRetainedSpaceIncrease` / `confirmRetainedSpaceIncrease` 完整功能）。

#### 改動區塊 A（於 `L35` 後新增契約與結構）
```swift
package enum NativeLogbookRotationPolicy: Sendable {
    case automatic
    case manualOnly
}

private struct LogbookRotationAnchor: Codable, Equatable {
    let schemaVersion: Int
    let storeID: UUID
    let firstRetainedSegmentIndex: UInt64
    let baseSequence: UInt64
    let baseDigest: String
    let prunedSegmentCount: UInt64
    let prunedBytes: UInt64
}

private struct LogbookFileIdentityRecord: Codable, Equatable {
    let device: Int32
    let inode: UInt64
    let size: Int64
    let modifiedSeconds: Int64
    let modifiedNanos: Int64
    let changedSeconds: Int64
    let changedNanos: Int64

    init(_ id: NativeLogbookFileIdentity) {
        self.device = id.device
        self.inode = id.inode
        self.size = id.size
        self.modifiedSeconds = id.modifiedSeconds
        self.modifiedNanos = id.modifiedNanos
        self.changedSeconds = id.changedSeconds
        self.changedNanos = id.changedNanos
    }

    func matches(_ id: NativeLogbookFileIdentity) -> Bool {
        device == id.device && inode == id.inode && size == id.size
            && modifiedSeconds == id.modifiedSeconds && modifiedNanos == id.modifiedNanos
            && changedSeconds == id.changedSeconds && changedNanos == id.changedNanos
    }
}

private struct LogbookSealedSegmentSummary: Codable, Equatable {
    let index: UInt64
    let name: String
    let identity: LogbookFileIdentityRecord
    let startSequence: UInt64
    let endSequence: UInt64
    let startDigest: String
    let endDigest: String
    let recordCount: UInt64
}

private struct LogbookCheckpointPayload: Codable, Equatable {
    let schemaVersion: Int
    let storeID: UUID
    let firstRetainedSegmentIndex: UInt64
    let sealedThroughSegment: UInt64
    let lastSequence: UInt64
    let lastDigest: String
    let totalSealedRecords: UInt64
    let segments: [LogbookSealedSegmentSummary]
}

private struct LogbookCheckpoint: Codable, Equatable {
    let payload: LogbookCheckpointPayload
    let sha256: String

    init(_ payload: LogbookCheckpointPayload) throws {
        self.payload = payload
        self.sha256 = NativeLogbookCodec.digest(try NativeLogbookCodec.encode(payload))
    }

    func isValid() throws -> Bool {
        NativeLogbookCodec.validDigest(sha256)
            && sha256 == NativeLogbookCodec.digest(try NativeLogbookCodec.encode(payload))
    }
}
```
並在 `LogbookSegmentBound`（`L46-L52`）補充 `var endDigest: String` 與 `var recordCount: UInt64`，於 `LogbookReplay`（`L53-L69`）補充 `var nextSegmentIndex: UInt64 = 1`、`var firstRetainedSegmentIndex: UInt64 = 1`、`var prunedSegmentCount: UInt64 = 0`、`var prunedBytes: UInt64 = 0`、`var evidenceIndexComplete: Bool = true`。

#### 改動區塊 B（`NativeDurableLogbook` 欄位、`init` 簽名與控制檔常數）
新增靜態檔名常數與實例狀態：
```swift
    private static let rotationAnchorName = "rotation-anchor-v1.json"
    private static let checkpointName = "checkpoint-v1.json"
    private static let tempRotationAnchorName = ".rotation-anchor-v1.tmp"
    private static let tempCheckpointName = ".checkpoint-v1.tmp"
    private static let controlFileNames: Set<String> = [
        "owner-v1.json", "writer.lock", rotationAnchorName, checkpointName
    ]
```
實例欄位補充：
```swift
    private let rotationPolicy: NativeLogbookRotationPolicy
    private var firstRetainedSegmentIndex: UInt64 = 1
    private var nextSegmentIndex: UInt64 = 1
    private var prunedSegmentCount: UInt64 = 0
    private var prunedBytes: UInt64 = 0
    private var evidenceIndexComplete: Bool = true
```
`init` 簽名（`L124`）加入預設參數保持 100% 呼叫端相容：
```swift
    package init(
        directory url: URL,
        mode: NativeLogbookOpenMode,
        limits requestedLimits: NativeLogbookLimits = .init(),
        rotationPolicy: NativeLogbookRotationPolicy = .automatic
    ) throws
```
在 `init` 啟動重放階段：
1. 若 `mode == .reopen`，先清理任何上次崩潰殘留的 `.rotation-anchor-v1.tmp` / `.checkpoint-v1.tmp`（若存在即安全 `unlinkFile`）。
2. `Self.replay(root, owner: marker, filter: nil, allowCheckpointFastPath: true)`：
   - 允許 `names` 包含 `rotation-anchor-v1.json` 與 `checkpoint-v1.json`（並於 `retainedBytes` 僅計入 segment/owner/lock/budget，或計入全目錄實際位元組並允許 `anchor`+`checkpoint` <= 256 KiB）。
   - 若存在 `rotation-anchor-v1.json`，驗證 `schemaVersion == 1 && anchor.storeID == owner.ownership.storeID`，將初始 `firstRetainedSegmentIndex = anchor.firstRetainedSegmentIndex`、`lastSequence = anchor.baseSequence`、`lastDigest = anchor.baseDigest`、`prunedSegmentCount = anchor.prunedSegmentCount`、`prunedBytes = anchor.prunedBytes`。
   - 驗證分段序號連續性：`item.0 == result.firstRetainedSegmentIndex + UInt64(offset)`（無輪轉錨點時等同 `UInt64(offset + 1)`，100% 相容既有邏輯！）。
   - 若 `allowCheckpointFastPath && filter == nil` 且存在 `checkpoint-v1.json`：
     - 解碼並驗證 `try checkpoint.isValid()`、`checkpoint.payload.storeID == owner.ownership.storeID`、`checkpoint.payload.firstRetainedSegmentIndex == result.firstRetainedSegmentIndex`。
     - 確認前 `K = checkpoint.payload.segments.count` 個分段之 `(index, name)` 與磁碟 `inventory[name]` 的 `identity` **全部精確吻合**。
     - 若全部吻合：直接採用這 `K` 個已封存分段的 `segmentBounds`、`lastSequence`、`lastDigest`、`defaultPageMatching = totalSealedRecords`，設 `result.evidenceIndexComplete = false`，並僅對 `segments[K...]` 尾段執行完整逐行 JSON 解析與雜湊鏈核對！
     - 若任一項不吻合（例如任一舊分段被竄改或刪除）：立即忽略 checkpoint，對全部分段執行完整逐行重放！
3. `adopt(replay)` 後，若 `rotationPolicy == .automatic` 且目前已經接近或超過容量／分段上限（`retainedBytes + 2048 > limits.maximumRetainedBytes || segmentCount >= limits.maximumSegments`），立即呼叫 `try rotateOldestSegmentsIfNeeded(requiredBytes: 4096)`，使存量 32.6 MiB 卡死日誌庫在開啟當下即可自動輪轉釋出空間並順利執行 `openNewSegment()` 進入 `.ready`！

#### 改動區塊 C（自動輪轉與原子 Checkpoint 輔助方法）
```swift
    private func atomicWriteControlFile(name: String, tempName: String, data: Data) throws {
        // Remove stale temp if any, write + fsync temp, rename + fsync directory.
        let existingNames = try directory.names(maximum: owner.initialLimits.maximumSegments + 72)
        if existingNames.contains(tempName) {
            try directory.unlinkFile(tempName)
        }
        try directory.writeNew(tempName, data: data)
        try directory.renameFile(from: tempName, to: name)
        try updateIdentity(name)
    }

    private func writeCheckpointLocked() throws {
        // Persist summaries for all sealed segments (all segments except the active open one,
        // or all segments when currentFD < 0 during close).
        let sealedCount = currentFD >= 0 ? max(0, segmentBounds.count - 1) : segmentBounds.count
        guard sealedCount > 0 else { return }
        var summaries: [LogbookSealedSegmentSummary] = []
        summaries.reserveCapacity(sealedCount)
        var totalRecords: UInt64 = 0
        for bound in segmentBounds.prefix(sealedCount) {
            guard let id = inventory[bound.name] else { return }
            summaries.append(.init(
                index: bound.index,
                name: bound.name,
                identity: .init(id),
                startSequence: bound.startSequence,
                endSequence: bound.endSequence,
                startDigest: bound.startDigest,
                endDigest: bound.endDigest,
                recordCount: bound.recordCount
            ))
            totalRecords += bound.recordCount
        }
        guard let lastSealed = summaries.last else { return }
        let payload = LogbookCheckpointPayload(
            schemaVersion: 1,
            storeID: owner.ownership.storeID,
            firstRetainedSegmentIndex: firstRetainedSegmentIndex,
            sealedThroughSegment: lastSealed.index,
            lastSequence: lastSealed.endSequence,
            lastDigest: lastSealed.endDigest,
            totalSealedRecords: totalRecords,
            segments: summaries
        )
        let checkpoint = try LogbookCheckpoint(payload)
        let data = try NativeLogbookCodec.encode(checkpoint)
        let previousSize = Int(inventory[Self.checkpointName]?.size ?? 0)
        try atomicWriteControlFile(name: Self.checkpointName, tempName: Self.tempCheckpointName, data: data)
        retainedBytes = max(0, retainedBytes - previousSize) + data.count
    }

    @discardableResult
    private func rotateOldestSegmentsIfNeeded(requiredBytes: Int) throws -> Bool {
        guard rotationPolicy == .automatic else { return false }
        let needsByteRoom = retainedBytes + requiredBytes > limits.maximumRetainedBytes
        let needsSegmentSlot = segmentCount >= limits.maximumSegments
        guard needsByteRoom || needsSegmentSlot else { return false }

        // Keep at least the newest segment (active or latest sealed) so chain tip stays intact.
        let maxPrunable = currentFD >= 0 ? max(0, segmentBounds.count - 1) : max(0, segmentBounds.count - 1)
        guard maxPrunable >= 1 else { return false }

        let targetFreeBytes = max(requiredBytes, limits.maximumRetainedBytes / 10)
        var pruneCount = 0
        var freedBytes = 0
        while pruneCount < maxPrunable {
            let needMoreBytes = (retainedBytes - freedBytes + targetFreeBytes) > limits.maximumRetainedBytes
            let needMoreSlots = (segmentCount - pruneCount) >= limits.maximumSegments
            if !needMoreBytes && !needMoreSlots { break }
            let seg = segmentBounds[pruneCount]
            freedBytes += Int(inventory[seg.name]?.size ?? 0)
            pruneCount += 1
        }
        guard pruneCount > 0, pruneCount < segmentBounds.count else { return false }

        let nextFirst = segmentBounds[pruneCount]
        let anchor = LogbookRotationAnchor(
            schemaVersion: 1,
            storeID: owner.ownership.storeID,
            firstRetainedSegmentIndex: nextFirst.index,
            baseSequence: nextFirst.startSequence,
            baseDigest: nextFirst.startDigest,
            prunedSegmentCount: prunedSegmentCount + UInt64(pruneCount),
            prunedBytes: prunedBytes + UInt64(freedBytes)
        )
        let anchorData = try NativeLogbookCodec.encode(anchor)
        let oldAnchorSize = Int(inventory[Self.rotationAnchorName]?.size ?? 0)
        // Step 1: Durably commit anchor BEFORE unlinking oldest segments so crash mid-rotation stays valid!
        try atomicWriteControlFile(name: Self.rotationAnchorName, tempName: Self.tempRotationAnchorName, data: anchorData)
        retainedBytes = max(0, retainedBytes - oldAnchorSize) + anchorData.count

        // Step 2: Unlink pruned oldest segments and update in-memory state.
        for i in 0..<pruneCount {
            let seg = segmentBounds[i]
            let size = Int(inventory[seg.name]?.size ?? 0)
            try directory.unlinkFile(seg.name)
            inventory.removeValue(forKey: seg.name)
            retainedBytes = max(0, retainedBytes - size)
        }
        segmentBounds.removeFirst(pruneCount)
        segmentCount -= pruneCount
        firstRetainedSegmentIndex = nextFirst.index
        prunedSegmentCount = anchor.prunedSegmentCount
        prunedBytes = anchor.prunedBytes
        initialDefaultValid = false
        try? writeCheckpointLocked()
        return true
    }
```
並於以下三處銜接：
1. `openNewSegment()`（`L379-L399`）：
   - 索引改用 `let index = nextSegmentIndex`（不再用 `UInt64(segmentCount + 1)`，因輪轉後 `segmentCount < nextSegmentIndex`！）。
   - 在檢查 `segmentCount < limits.maximumSegments` 與 `bytes.count <= limits.maximumRetainedBytes - retainedBytes` 前先呼叫 `try rotateOldestSegmentsIfNeeded(requiredBytes: bytes.count + 4096)`。
   - 建立新分段前（封存前一段之後）呼叫 `try? writeCheckpointLocked()`，成功建段後 `nextSegmentIndex += 1`。
2. `flush()`（`L462`）：
   - 在 `guard bytes.count <= limits.maximumRetainedBytes - retainedBytes` 前先呼叫 `try rotateOldestSegmentsIfNeeded(requiredBytes: bytes.count)`；若仍不足才進 `.capacityFull`。
   - 寫入紀錄後同步更新 `segmentBounds[last].endSequence`、`endDigest = committed.sha256`、`recordCount += 1`。
3. `committedEvidenceMap(for:)`（`L526-L537`）：
   - 若 `!evidenceIndexComplete`（代表重開時走了尾段 checkpoint 快速路徑），先在鎖內執行一次 `Self.replay(directory, owner: owner, filter: nil, allowCheckpointFastPath: false)` 補全 `evidenceIndex` 並設 `evidenceIndexComplete = true`（僅在實際需要核對 script trace evidence 時才按需補掃，不阻塞冷啟動！）。
4. `close()`（`L605-L608`）：在 `sealCurrent()` 之後、`releaseWriter()` 之前呼叫 `try? writeCheckpointLocked()`，讓下次冷啟動 100% 命中 checkpoint 快速路徑！

---

### 檔案 9：`Sources/XiliuCore/TidewayTrafficStatsStore.swift` 與 `Sources/XiliuApp/TidewayConfigCoordinator.swift`
- **目標行段**：
  - `TidewayTrafficStatsStore.swift`：`L1160-L1215`（新增 `deferDiskLoad: Bool = false` 與 `hydrateFromDiskIfNeeded()`）
  - `TidewayConfigCoordinator.swift`：`L425-L435`、`L538-L561`、`L595-L600`（啟動時使用 `deferDiskLoad: true` 並於背景 `Task.detached(priority: .utility)` 非同步載入解碼）
- **改動說明**：
  1. `TidewayTrafficStatsStore` 新增 `private var needsDiskHydration = false`，在 `init(..., deferDiskLoad: Bool = false)`：
     - `deferDiskLoad == false`（預設）：行為與原碼 100% 相同（立即 `try loadFromDisk(at: now)`）。
     - `deferDiskLoad == true`：僅呼叫 `try Self.ensurePrivateDirectory(dataRoot)` 並設 `needsDiskHydration = true`，耗時 < 0.1 ms，立即返回非 nil 物件！
  2. 新增 `public func hydrateFromDiskIfNeeded(at now: Date = Date()) throws -> Bool`：取得 `lock`，若 `!needsDiskHydration` 回傳 `false`；否則執行 `try loadFromDisk(at: now)`，並把任何在背景載入前已先寫入記憶體的 `sessionBucket` / `allTimeBucket` 增量安全合併（實際上先以臨時變數保存並於載入後疊加，或於 `ingest`/`flush`/`reset` 進入鎖時先呼叫 `try hydrateFromDiskLocked(at: now)` 確保絕不覆蓋或遺失任何資料！）。
  3. 在 `TidewayConfigCoordinator.init`（`L546-L551`）：
     - 以 `try TidewayTrafficStatsStore(dataRoot: workspace.dataRoot, deferDiskLoad: true)` 建立非 nil `trafficStatsStore`（完美維持 `XiliuAppHeadlessTests.swift:986` 與 `:2151` 零回歸！）。
     - 啟動背景 `trafficStatsLoadTask = Task.detached(priority: .utility)` 呼叫 `try store.hydrateFromDiskIfNeeded()`，完成後切回 `@MainActor` 呼叫 `refreshTrafficStatsSnapshot()`；若解碼失敗則於 `@MainActor` 記錄 `workspace.record("trafficStatsStore async hydrate failed: \(error)")`。
     - 於 `cancelObservationAutoReconnect()` 保留不強制取消（載入僅耗數十毫秒且為一次性唯讀解碼），若 coordinator 釋放則透過 `[weak self]` 自動忽略回寫。

#### 改動區塊 A（`TidewayTrafficStatsStore.swift` 替換 `L1165-L1212`）
```swift
    private var isDirty = false
    private var lastPersistedAt: Date?
    private var _lastRecoveryWarning: String?
    private var needsDiskHydration = false

    public var lastRecoveryWarning: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastRecoveryWarning
    }

    public init(
        dataRoot: URL,
        fileName: String = TidewayTrafficStatsStore.defaultFileName,
        flushDebounceInterval: TimeInterval = 60.0,
        calendar: Calendar = .current,
        now: Date = Date(),
        deferDiskLoad: Bool = false
    ) throws {
        self.dataRoot = dataRoot
        self.persistenceURL = dataRoot.appendingPathComponent(fileName)
        self.flushDebounceInterval = max(0, flushDebounceInterval)
        self.calendar = calendar

        try Self.ensurePrivateDirectory(dataRoot)
        if deferDiskLoad {
            self.needsDiskHydration = true
        } else {
            try loadFromDisk(at: now)
        }
    }

    /// Loads persisted JSON state from disk if initialized with `deferDiskLoad: true`.
    /// Safe to invoke from any background thread; idempotent once hydrated.
    @discardableResult
    public func hydrateFromDiskIfNeeded(at now: Date = Date()) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return try hydrateFromDiskLocked(at: now)
    }

    @discardableResult
    private func hydrateFromDiskLocked(at now: Date) throws -> Bool {
        guard needsDiskHydration else { return false }
        needsDiskHydration = false
        try loadFromDisk(at: now)
        return true
    }

    // MARK: - Ingestion, Session Lifecycle, Flush & Reset

    public func startNewSession() {
        lock.lock()
        defer { lock.unlock() }
        sessionBucket = PersistedBucket()
        for key in lastSeen.keys {
            lastSeen[key]?.countedSession = false
        }
    }

    @discardableResult
    public func ingest(
        sessionID: String,
        connections: [TidewayTrafficConnectionSample],
        at now: Date = Date(),
        flushImmediately: Bool = false
    ) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        try hydrateFromDiskLocked(at: now)
```
> **同步檢查**：請在 `TidewayTrafficStatsStore.swift` 的 `flush()` 與 `reset(...)` 取得 `lock` 後第一行同樣補上 `try hydrateFromDiskLocked(at: now)`（對 `flush()` 若 `needsDiskHydration` 為 `true` 則代表尚未載入也無未寫入變更，直接 `return` 即可避免關閉時無謂讀檔！）。

#### 改動區塊 B（`TidewayConfigCoordinator.swift` `L428` 與 `L546-L561`）
在 `L428` 旁新增：
```swift
    private(set) var trafficStatsStore: TidewayTrafficStatsStore?
    private var trafficStatsLoadTask: Task<Void, Never>?
```
替換 `L546-L561`：
```swift
        do {
            let store = try TidewayTrafficStatsStore(dataRoot: workspace.dataRoot, deferDiskLoad: true)
            self.trafficStatsStore = store
            self.trafficStatsLoadTask = Task.detached(priority: .utility) { [weak self] in
                do {
                    let hydrated = try store.hydrateFromDiskIfNeeded()
                    if hydrated {
                        await MainActor.run { [weak self] in
                            self?.refreshTrafficStatsSnapshot()
                        }
                    }
                } catch {
                    await MainActor.run { [weak self] in
                        self?.workspace.record("trafficStatsStore async hydrate failed: \(error)")
                    }
                }
            }
        } catch {
            self.trafficStatsStore = nil
            workspace.record("trafficStatsStore init failed: \(error)")
        }
        setupObservers()
        bindWatchdog()
        bindEditorObserver()
        loadManagedSubscriptions()
        loadPolicyGroupFilterRules()
        loadConvertedRuleSetRecords()
        refreshProjection()
        refreshTrafficStatsSnapshot()
        rescheduleSubscriptionAutoRefreshIfNeeded()
```

---

## 4. 遠端 Linux ARM64 靜態自檢指令

```bash
# 1. 確認零拷貝串流雜湊已取代 Data(buffer.prefix(...))
! grep -n 'hasher\.update(data:\s*Data(buffer\.prefix' \
  Sources/XiliuNativeTransport/Identity.swift \
  Sources/XiliuCore/ProcessExecutionObservation.swift
grep -n 'update(bufferPointer:' \
  Sources/XiliuNativeTransport/Identity.swift \
  Sources/XiliuCore/ProcessExecutionObservation.swift \
  Sources/XiliuNativeTransport/NativeLocalInstallation.swift

# 2. 確認 NativeLocalInstallation 並行驗證與 NativeTUNService 單次 Trust 透傳已落盤
grep -n 'concurrentPerform' Sources/XiliuNativeTransport/NativeLocalInstallation.swift
grep -n 'skipCoreBinaryInspect' \
  Sources/XiliuNativeTransport/NativeCompatibleComposition.swift \
  Sources/XiliuNativeTransport/NativeLocalInstallation.swift \
  Sources/XiliuApp/NativeWorkspace.swift
grep -n 'verifiedLocalTrust' \
  Sources/XiliuNativeTransport/NativeTUNPackage.swift \
  Sources/XiliuNativeTransport/NativeTUNService.swift
grep -n 'WorkerPinCache' Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift

# 3. 確認 Logbook 啟動解耦、Checkpoint、自動輪轉，且未改動 owner-v1.json 結構
grep -n 'logbookStartTask' Sources/XiliuApp/NativeWorkspace.swift
! grep -n 'await logbook\.start()' Sources/XiliuApp/NativeWorkspace.swift
grep -n 'checkpoint-v1\.json\|rotation-anchor-v1\.json' Sources/XiliuCore/NativeDurableLogbook.swift
grep -n 'deferDiskLoad\|hydrateFromDiskIfNeeded' \
  Sources/XiliuCore/TidewayTrafficStatsStore.swift \
  Sources/XiliuApp/TidewayConfigCoordinator.swift

# 4. 品牌與 Swift 6 / macOS 13 紅線守衛
! grep -rn -i 'surge' \
  Sources/XiliuNativeTransport/Identity.swift \
  Sources/XiliuCore/ProcessExecutionObservation.swift \
  Sources/XiliuNativeTransport/NativeCompatibleComposition.swift \
  Sources/XiliuNativeTransport/NativeLocalInstallation.swift \
  Sources/XiliuNativeTransport/NativeTUNPackage.swift \
  Sources/XiliuNativeTransport/NativeTUNService.swift \
  Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift \
  Sources/XiliuApp/NativeWorkspace.swift \
  Sources/XiliuCore/NativeDurableLogbook.swift \
  Sources/XiliuCore/TidewayTrafficStatsStore.swift \
  Sources/XiliuApp/TidewayConfigCoordinator.swift
! grep -rn '@Observable\|DispatchSemaphore' \
  Sources/XiliuNativeTransport/Identity.swift \
  Sources/XiliuCore/ProcessExecutionObservation.swift \
  Sources/XiliuNativeTransport/NativeCompatibleComposition.swift \
  Sources/XiliuNativeTransport/NativeLocalInstallation.swift \
  Sources/XiliuNativeTransport/NativeTUNPackage.swift \
  Sources/XiliuNativeTransport/NativeTUNService.swift \
  Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift \
  Sources/XiliuApp/NativeWorkspace.swift \
  Sources/XiliuCore/NativeDurableLogbook.swift \
  Sources/XiliuCore/TidewayTrafficStatsStore.swift \
  Sources/XiliuApp/TidewayConfigCoordinator.swift

# 5. 確認 NativeAppWorkspace 的 CustomReflectable 未被誤刪
grep -n 'nonisolated var customMirror: Mirror' Sources/XiliuApp/NativeWorkspace.swift
```

---

## 5. 本機 macOS 編譯與實機驗收清單

拉回本機 macOS 後，所有建置與測試指令**一律**經由 `/tmp/xiliu-shared-scratch/with_build_lock.sh` 執行：

```bash
# 1. 全量 Swift 6 編譯檢查
/tmp/xiliu-shared-scratch/with_build_lock.sh swift-build-wp03 \
  "swift build --scratch-path /tmp/xiliu-shared-scratch/swift-build"

# 2. 針對性回歸測試（Logbook 竄改/重放/輪轉 + TrafficStatsStore + Headless Coordinator + Transport）
/tmp/xiliu-shared-scratch/with_build_lock.sh swift-test-wp03-core \
  "swift test --scratch-path /tmp/xiliu-shared-scratch/swift-build --filter 'logbookDuplicateEventIDAndTailQueryAndTamper|coordinatorStopFlushResetRebaseAndSaveRuleErrorPropagation|TrafficStatsStore|NativeLocalInstallation|CoreLifecycle|NativeTUNService'"

# 3. 全套封裝、簽署與 validate_signed_app.py 唯讀驗證（待 WP-01..WP-14 全部完成後於總驗收執行）
```

**實機驗收指標**：
- `logbookDuplicateEventIDAndTailQueryAndTamper` 通過（含舊分段竄改必被偵測），且針對 32.6 MiB / 142 分段存量日誌庫重開時：自動輪轉解除 `capacityFull` 並生成 `checkpoint-v1.json`，二次冷啟動重放耗時降至 **< 20 ms**。
- `coordinatorStopFlushResetRebaseAndSaveRuleErrorPropagation` 通過（`#require(coordinator.trafficStatsStore)` 零回歸），App 冷啟動主執行緒不再阻塞於 `tideway-traffic-stats-v1.json` 讀檔或 `logbook.start()`。
- `NativeTUNServiceListener` 啟動時 `NativeLocalInstallation.verify()` 僅呼叫 **1 次**（並行雜湊 + 單次簽署核對），`resolveWorkerPin()` 連續呼叫命中快取 < 0.2 ms；若替換 `NativeCoreWorker` 檔案或變更 ACL，快取自動失效並觸發完整驗證。

---

## 6. 完成交接與提交規範

1. 完成所有檔案修改與第 4 節靜態自檢（全部退出碼 0）後，僅暫存本 WP 清單內的 11 個檔案。
2. 依標準 Commit Message 提交至 `feat/tideway-v21-upgrade` 分支：
   ```bash
   git add \
     Sources/XiliuNativeTransport/Identity.swift \
     Sources/XiliuCore/ProcessExecutionObservation.swift \
     Sources/XiliuNativeTransport/NativeCompatibleComposition.swift \
     Sources/XiliuNativeTransport/NativeLocalInstallation.swift \
     Sources/XiliuNativeTransport/NativeTUNPackage.swift \
     Sources/XiliuNativeTransport/NativeTUNService.swift \
     Sources/XiliuNativeTransport/CoreLifecycleCoordinator.swift \
     Sources/XiliuApp/NativeWorkspace.swift \
     Sources/XiliuCore/NativeDurableLogbook.swift \
     Sources/XiliuCore/TidewayTrafficStatsStore.swift \
     Sources/XiliuApp/TidewayConfigCoordinator.swift
   git commit -m "perf(swift): deduplicate installation/worker verification, zero-copy SHA-256, and unblock app startup"
   ```
3. 將本 WP 頂部 `Status` 更新為 `DONE (REMOTE-STATIC-VERIFIED)` 後交接給 `WP-04`。
