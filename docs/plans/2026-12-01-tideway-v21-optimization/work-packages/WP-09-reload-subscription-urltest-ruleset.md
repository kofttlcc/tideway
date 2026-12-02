# WP-09：熱重載去重解析、訂閱批次 CST 重寫、無隊頭阻塞測速、規則集 `.srs` 編譯與編輯器 O(N) 座標索引

| 欄位 | 內容 |
| :--- | :--- |
| **WP ID** | `WP-09` |
| **所屬階段（Phase）** | Phase 2 — 重載、訂閱、測速、規則集與編輯器延遲治理 |
| **前置依賴（Dependencies）** | `WP-02`、`WP-03`、`WP-04` |
| **下游依賴（Downstream）** | `WP-14` |
| **工作分支（Branch）** | `feat/tideway-v21-upgrade` |
| **標準提交訊息（Commit Message）** | `perf(workflow): single-parse reload, batched cst subscription import, parallel urltest, srs compile, O(N) editor metrics` |
| **目前狀態（Status）** | `DONE_REMOTE` |

---

## 1. 任務目標與設計原則

本工作包一次治理五大高感知操作延遲熱點：

1. **熱重載單次 JSON 解析與安全 Check 重用**：
   - `NativeCoreWorker/internal/session/engine.go` 的 `Engine.Reload()` 目前先呼叫 `parseOptions` 解析一次完整設定 JSON，接著呼叫 `startLocked` 再執行第二次 `json.UnmarshalExtendedContext[option.Options]`；改為單次解析並傳遞已解析之 `*option.Options`。
   - `Sources/XiliuNativeTransport/NativeTUNService.swift` 妥善重用 `canReuseVerifiedCheck`（同時明文鎖死 OOM 安全紅線：不得在執行中且已載入大型規則集的 `NativeCoreWorker` 內雙開 `box.New()` 檢查，仍須以獨立 `--mode check` 子程序執行並快取同摘要／同 Pin／同工作目錄之查核憑證 120 秒）。
2. **訂閱匯入／更新 100× CST 加速與多訂閱並行拉取**：
   - 現況下 `TidewayCSTModel.replaceSubscriptionNodes`（`L1404–L1449`）呼叫 `removeNodeTags` 逐筆 `commitStep([.removeElement])` 再逐筆 `appendNodeObject` `commitStep([.insertElement])`——100 個節點等於 **200+ 次完整設定檔 CST 重解析與重寫**！
   - 於 `Sources/XiliuNativeDocument/Edits.swift` 新增 `NativeEdit.mutateElements(parent:removedElementIDs:appendedTokens:)`，單次 CST 掃描即可同步刪除所有舊節點並批次附加所有新節點（完整保留未觸碰元素與註解）。
   - 於 `TidewaySubscriptionImporter.swift` 直接在 `TidewaySubscriptionParseResult` 提供預先編碼的 `Sendable` 單節點 UTF-8 JSON Token（消除 `encode → decode → re-encode` 多餘往返）。
   - 於 `TidewayConfigCoordinator.swift` 將 `refreshAllSubscriptions()` 與 `runDueSubscriptionUpdatesIfNeeded()` 改為 `withTaskGroup` 並行抓取（上限 4 路）+ 單次 CST 批次替換 + **單次 `WorkspaceStore.save()`**。
3. **無隊頭阻塞測速與消除第 3 次冗餘 Clash URLTest**：
   - 移除 `TidewayConfigCoordinator.runNodesConnectivity`（`L2055–L2117`）的 `batchSize = 6` 串列批次屏障（一個 5 秒逾時節點會卡死後面所有批次！），改以 Swift `withTaskGroup` 滑動併發視窗（上限 16 槽位）即時推進，並每 100ms 批次寫回 `@Published nodeTestResults`（消除迴圈內逐筆觸發 SwiftUI 刷新）。
   - 將 Go `NativeCoreWorker/internal/session/connectivity.go` 的 `ConnectivityConcurrency` 由 `6` 調升至 `16`。
   - 消除 `testPolicyGroup`（`L2208–L2219`）在雙輪 HTTP HEAD 測速完成並寫入 `urltest.HistoryStorage` 後，又多發起一次 Clash API `URLTest` 的第 3 輪冗餘網路探測（僅在 `.unsupportedBackend` 或無可測成員時保留回退）。
4. **本地轉譯規則集編譯為二進位 `.srs` 與遠端副檔名保存前預檢（RSI 規範）**：
   - 在 `NativeCoreWorker/cmd/NativeCoreWorker/main.go` 新增 `--mode compile-ruleset`（使用上游 `sing-box/common/srs` 將 JSON 規則集編譯為二進位 `.srs`）。
   - 在 `TidewayRuleSetConverter.swift` 新增 `compileJSONToSRS(jsonBytes:workerExecutableURL:)`（可用時輸出 `.srs` 並驗證魔術字頭與 zlib 標頭，不可用或失敗時安全退回 `source` `.json`），並新增**遠端規則集 URL 副檔名相容性前置檢查**（遵守 RSI `exp-inv-apply-rollback-lifecycle-008`，保存與 CST 變更前即拒絕副檔名／格式不相容或危險類型）。
5. **JSONC 編輯器 O(N) 換行索引與離主執行緒格式化**：
   - 取代 `TidewayJSONCTextMetrics.lineAndColumn`（`L60–L67`）每次診斷都複製 `Array(bytes.prefix(clamped))` 造成的 `O(D * N)` 複雜度，新增 `TidewayUTF8LineIndex`（一次 O(N) 預建換行位移表 + O(log L) 二分搜尋），並將 `applyHighlightingAndErrors` 的 UTF-8→UTF-16 轉換改為單次線性推進。
   - 將 `formatCurrentText` 內的 `TidewayJSONCTextMetrics.formatJSONC` 移至 `Task.detached(priority: .userInitiated)` 離主執行緒執行（附帶世代取消防呆）。

---

## 2. 前置條件、安全不變量與嚴禁更動邊界

### 2.1 前置條件
- 已完成 `WP-02`、`WP-03`、`WP-04`（核心與觀察管線基線一致）。

### 2.2 安全不變量（MUST NOT VIOLATE）
1. **熱重載 OOM 安全邊界**：嚴禁將 `NativeCoreWorker --mode check` 併入正在運行大型規則集的 live `NativeCoreWorker` 程序內執行 `box.New()`；必須保持獨立短命子程序檢查，僅在 `(digest, length, workerSHA256, workerCDHash, workingDir)` 全數吻合且未逾 120 秒 TTL 時重用 `canReuseVerifiedCheck`。
2. **遠端規則集副檔名預檢（RSI `exp-inv-apply-rollback-lifecycle-008`）**：任何遠端規則集在寫入磁碟或修改 CST 之前，必須先驗證 URL 副檔名與內容格式相容性（禁止私鑰／壓縮封存／可執行檔／網頁副檔名，且若以 `type: "remote"` 直接保存，必須確保 `.srs` ↔ `"binary"`、`.json` ↔ `"source"` 不發生副檔名與格式錯配）。
3. **CST 無損不變量**：`NativeEdit.mutateElements` 必須保留未被刪除元素的原始位元組切片與所有 `//`、`/* */` 註解，且任何重疊／非法 ID 必須拋出 `NativeDocumentFailure.invalidOrder` / `overlappingEdits`。
4. **回滾完整性**：批次訂閱更新或規則集保存失敗時，必須完整回滾 CST 草稿、已寫入磁碟檔案與 `managedSubscriptions` / `convertedRuleSetRecords` 狀態。
5. **Swift 6 嚴格並發、`.macOS(.v13)` 與品牌規範**：全程無 `DispatchSemaphore`、無 `@Observable`、無競品品牌字串；新增型別以 `Tideway` 命名，既有 `Xiliu*` 路徑不更動。

### 2.3 嚴禁更動範圍
- 不可修改 `dependencies/sing-box/` 內上游程式碼。
- 不可變更 Wire v1 `test_outbound` JSON 請求／回應欄位名稱。

---

## 3. 逐檔逐程式碼區塊改動規格

### 3.1 `NativeCoreWorker/internal/session/engine.go` 與 `Sources/XiliuNativeTransport/NativeTUNService.swift`

#### A. `NativeCoreWorker/internal/session/engine.go`
- **目標行段**：`L295–L300`（`Start`）、`L319–L428`（`startLocked`）、`L518–L559`（`Reload`）
- **改動說明**：
  - 將 `startLocked` 重構為 `startLockedWithOptions(ctx context.Context, raw []byte, workingDir string, tunOwner *platform.OwnedTUNFD, preParsed *option.Options) error`：
    - 若 `preParsed != nil`，直接使用 `opts := *preParsed`，**略過 `L419` 的第二次 `json.UnmarshalExtendedContext[option.Options]`**；否則維持原本解析流程。
    - `Start()` 呼叫 `e.startLockedWithOptions(ctx, raw, workingDir, tunOwner, nil)`。
    - `Reload()`（`L547–L558`）在 `stopLocked` 前只呼叫一次 `parsedOpts, err := parseOptions(ctx, raw, workingDir)`，驗證通過、停止舊 Box 後直接傳入 `&parsedOpts`：
      ```go
      	parsedOpts, err := parseOptions(ctx, raw, workingDir)
      	if err != nil {
      		e.mu.Lock()
      		e.recordFirstErrorLocked(err)
      		e.mu.Unlock()
      		return errors.Join(err, closeUnowned())
      	}

      	if _, err := e.stopLocked(ctx); err != nil {
      		return errors.Join(err, closeUnowned())
      	}
      	if e.fakeIPStorage != nil {
      		_ = e.fakeIPStorage.Flush()
      	}

      	return e.startLockedWithOptions(ctx, raw, workingDir, tunOwner, &parsedOpts)
      ```
  - 由於 `json.UnmarshalExtendedContext[option.Options]` 僅依賴 `include.Context` 內的選項型別登錄表（不讀取 `PlatformInterface` 或 `FakeIPStorage`），將 `parsedOpts` 傳給 `normalizeRuntimeOptions(&opts, hasTUNFD)` 與 `box.New(box.Options{Options: opts, Context: ctxCore})` 完全等價且安全。

#### B. `Sources/XiliuNativeTransport/NativeTUNService.swift`
- **目標行段**：`L322–L365`（`canReuseVerifiedCheck` / `recordVerifiedCheck`）、`L1303–L1322`（`start` check 路徑）、`L1567–L1603`（`reload` check 路徑）
- **改動說明**：
  1. 在 `start` 路徑（`L1303–L1322`）加入對 `canReuseVerifiedCheck(...)` 的查詢（與 `reload` `L1574–L1602` 一致，避免短時間內重複對相同設定與同 `workerPin` 執行 `--mode check`）：
     ```swift
     if let workerPin {
         if canReuseVerifiedCheck(
             digest: input.digest,
             length: input.length,
             workerSHA256: workerPin.sha256,
             workerCDHash: workerPin.cdhash,
             workingDir: directory.path
         ) {
             try workerPin.revalidate()
         } else {
             clearVerifiedCheck()
             let checkOutput = try await coreLifecycle.runWorkerCheckCLI(
                 workerPin: workerPin,
                 bytes: input.bytes,
                 workingDir: directory.path,
                 cancellation: admitted.cancellation
             )
             guard checkOutput.ok else {
                 throw NativeRuntimeFailure("rootCheckRejected", "NativeCoreWorker --mode check 拒絕配置")
             }
             recordVerifiedCheck(
                 digest: input.digest,
                 length: input.length,
                 workerSHA256: workerPin.sha256,
                 workerCDHash: workerPin.cdhash,
                 workingDir: directory.path
             )
         }
     }
     ```
  2. 在 `canReuseVerifiedCheck` 上方補齊明確工程註解與工作目錄相容邏輯：
     - **OOM 安全不變量註解**：`--mode check` 必須於獨立短命子程序執行，嚴禁在已持有大型規則集的活躍 `NativeCoreWorker` 內二次建構 `box.New()`；當 `workingDir` 僅為只讀檢查且設定不含本機相對資產（已於 `L1560–L1563` 驗證 `resources.allSatisfy { $0.disposition == "coreRemoteURL" }`）時，若 `digest`、`length`、`workerSHA256`、`workerCDHash` 全數吻合且未逾 `verifiedCheckTTLSeconds`（120s），可安全重用（新增參數 `allowAnyWorkingDirForRemoteOnly: Bool = false`，於 `start` 建立新隨機 `cwd` 但先前已於同 Pin 驗過純遠端設定時亦可安全重用）。

---

### 3.2 `Sources/XiliuNativeDocument/Edits.swift`、`Sources/XiliuNativeUI/TidewayCSTModel.swift`、`Sources/XiliuCore/TidewaySubscriptionImporter.swift` 與 `Sources/XiliuApp/TidewayConfigCoordinator.swift`

#### A. `Sources/XiliuNativeDocument/Edits.swift`
- **目標行段**：`L30–L43`（`NativeEdit`）、`L175–L187`（`append` switch）、`L408` 之後新增 `mutateArrayElements`
- **改動說明**：
  1. 在 `NativeEdit`（`L39` 後）新增：
     ```swift
     case mutateElements(parent: NativeNodeReference, removedElementIDs: [UInt64], appendedTokens: [Data])
     ```
  2. 在 `NativeEditPlanner.append(_ edit:)`（`L187` 後）加入分支：
     ```swift
     case let .mutateElements(parent, removedIDs, appendedTokens):
         let p = try index(parent)
         guard document.nodes[p].kind == .array else { throw NativeDocumentFailure.wrongKind }
         try mutateArrayElements(parent: p, removedIDs: removedIDs, appendedTokens: appendedTokens)
     ```
  3. 實作 `mutateArrayElements(parent: Int, removedIDs: [UInt64], appendedTokens: [Data]) throws`：
     - 驗證 `removedIDs` 無重複且全部屬於 `document.nodes[parent].childIndices`；驗證 `appendedTokens` 每個元素都是合法 JSON literal（`try literal(token)`）。
     - 若 `removedIDs` 與 `appendedTokens` 皆空直接返回。
     - 將 `appendedTokens` 以 `,`（byte `44`）串接為單一 `newAtoms: Data`。
     - 若**所有既有元素皆被移除**（`removedSet.count == children.count`）：以單一補丁覆寫陣列內部 `interior`（`[openBracket.upper ..< closeBracket]`），保留該區間內所有註解（`try commentsRetained(in: interior)`）並接上 `newAtoms`。
     - 若**部分元素被移除**：比照 `branchStructure`（`L372–L408`）將連續被移除元素合併為單一補丁並保留區間註解（注意：若移除區間延伸至最後一個元素且 `first > 0`，從前一個保留元素的 `followingCommaToken` 起始刪除並記錄 `tailPatch`）；最後將 `newAtoms` 併入 `tailPatch` 或以單次 `insertAtom(parent: parent, token: newAtoms, position: children.count)` 附加。
     - 每個被刪除元素皆呼叫 `try archive(children[i], acknowledgement: false)`。

#### B. `Sources/XiliuCore/TidewaySubscriptionImporter.swift`
- **目標行段**：`L68–L95`（`TidewaySubscriptionParseResult`）、`L269–L292`（`finalizeParsedNodes`）、`L382–L389`（Base64 結果回傳）
- **改動說明**：
  1. 新增 `Sendable` 輕量結構 `TidewayParsedNodeToken`：
     ```swift
     public struct TidewayParsedNodeToken: Equatable, Sendable {
         public let tag: String
         public let type: String
         public let isEndpoint: Bool
         public let jsonToken: Data

         public init(tag: String, type: String, isEndpoint: Bool, jsonToken: Data) {
             self.tag = tag
             self.type = type
             self.isEndpoint = isEndpoint
             self.jsonToken = jsonToken
         }
     }
     ```
  2. 在 `TidewaySubscriptionParseResult` 新增 `public let nodeTokens: [TidewayParsedNodeToken]`（建構子預設 `= []` 以維持舊呼叫端相容）。
  3. 在 `finalizeParsedNodes`（`L283–L291`）中，對 `deduped` 每個節點只編碼一次 `JSONSerialization.data(withJSONObject: node, options: [.sortedKeys, .withoutEscapingSlashes])` 得到 `nodeTokens`，並透過把 `nodeTokens.map(\.jsonToken)` 以 `[`、`,`、`]` 位元組拼接產生 `encodedNodesJSON`——徹底消除整批重複 JSON 序列化與呼叫端反向 `JSONSerialization.jsonObject` 解碼！
  4. 在 `L382–L389` 的 Base64 分支記得透傳 `nodeTokens: inner.nodeTokens`。

#### C. `Sources/XiliuNativeUI/TidewayCSTModel.swift`
- **目標行段**：`L1404–L1507`（`replaceSubscriptionNodes`、`appendImportedNodes`）、`L2307–L2326`（`removeNodeTags`）
- **改動說明**：
  1. 新增共用單次批次陣列改寫輔助函式：
     ```swift
     private static func batchMutateNodeCollection(
         _ editor: NativeEditorController,
         collectionPointer: String,
         collectionKey: String,
         removedTags: Set<String>,
         isEndpoint: Bool,
         appendedTokens: [Data]
     ) async throws {
         guard !removedTags.isEmpty || !appendedTokens.isEmpty else { return }
         guard let existing = decodeArray(editor, pointer: collectionPointer) else {
             guard !appendedTokens.isEmpty else { return }
             var arrayBytes = Data([91]) // '['
             for (idx, token) in appendedTokens.enumerated() {
                 if idx > 0 { arrayBytes.append(44) }
                 arrayBytes.append(token)
             }
             arrayBytes.append(93) // ']'
             let rootRef = try editor.unique("")
             let member = try newMember(collectionKey, token: arrayBytes)
             try await commitStep(editor, edits: [.insertMember(parent: rootRef, member: member, beforeMemberID: nil)])
             return
         }

         var removedIDs: [UInt64] = []
         if !removedTags.isEmpty {
             for (idx, item) in existing.enumerated() {
                 let tag = (item["tag"] as? String) ?? ""
                 let type = (item["type"] as? String) ?? ""
                 let matches = isEndpoint
                     ? (removedTags.contains(tag) && type == "wireguard")
                     : (removedTags.contains(tag) && !nonNodeOutboundTypes.contains(type))
                 if matches {
                     let ref = try editor.unique("\(collectionPointer)/\(idx)")
                     removedIDs.append(ref.entryOrElementID)
                 }
             }
         }
         guard !removedIDs.isEmpty || !appendedTokens.isEmpty else { return }
         let arrayRef = try editor.unique(collectionPointer)
         try await commitStep(editor, edits: [
             .mutateElements(parent: arrayRef, removedElementIDs: removedIDs, appendedTokens: appendedTokens)
         ])
     }
     ```
  2. 重寫 `removeNodeTags`（`L2307–L2326`）呼叫 `batchMutateNodeCollection`（`appendedTokens: []`），由 N 次重解析降為最多 2 次（`/outbounds` 與 `/endpoints` 各一次）。
  3. 重寫 `replaceSubscriptionNodes`（保留原 `[[String: Any]]` 簽名供既有測試呼叫，同時新增直接接收 `[TidewayParsedNodeToken]` 的高速重載 `replaceSubscriptionNodeTokens`）與 `appendImportedNodes`（同步新增 `appendImportedNodeTokens`）：
     - 先將所有待新增節點分為 `outboundTokens: [Data]` 與 `endpointTokens: [Data]`。
     - 對 `/outbounds` 執行**單次** `batchMutateNodeCollection(removedTags: tagsToRemoveBeforeInsert, appendedTokens: outboundTokens)`，對 `/endpoints` 執行**單次** `batchMutateNodeCollection(removedTags: tagsToRemoveBeforeInsert, appendedTokens: endpointTokens)`——原本 100 節點需 200+ 次 CST 重解析，現在恆為 **1–2 次**！

#### D. `Sources/XiliuApp/TidewayConfigCoordinator.swift`
- **目標行段**：`L2958–L2982`（`addOrUpdateSubscription`）、`L3069–L3085`（`refreshAllSubscriptions`）、`L3125–L3146`（`importNodesFromClipboard`）、`L3163–L3188`（`runDueSubscriptionUpdatesIfNeeded`）
- **改動說明**：
  1. 在 `addOrUpdateSubscription`（`L2968–L2979`）與 `importNodesFromClipboard`（`L3133–L3143`）改為直接使用 `parseResult.nodeTokens` 呼叫 `TidewayCSTModel.replaceSubscriptionNodeTokens` / `appendImportedNodeTokens`，跳過 `decodedNodeObjects()` 多餘反序列化。
  2. 新增 `private func refreshSubscriptionsInBatch(_ items: [TidewayManagedSubscription]) async`，由 `refreshAllSubscriptions()`（`L3069`）與 `runDueSubscriptionUpdatesIfNeeded()`（`L3163`）共用：
     - **步驟 1（並行網路抓取與解析，上限 4 路）**：在 `withTaskGroup` 中併發執行 `fetchSourcePayload` + `TidewaySubscriptionImporter.parse`（不先帶彼此衝突的 `reservedTags`，改於步驟 2 在 `@MainActor` 依序統一去重，避免跨訂閱節點同名碰撞）。
     - **步驟 2（單次 CST 批次合併）**：收集所有成功訂閱的 `allPreviousTags` 與 `allNewTokens`（跨訂閱依既有順序去重），**一次呼叫** `TidewayCSTModel.replaceSubscriptionNodeTokens(...)` + 一次 `reconcileDynamicPolicyGroupsInEditor()` + `refreshProjection()`。
     - **步驟 3（單次 `WorkspaceStore.save()` / `syncAndReload`）**：全批只呼叫 **一次** `syncAndReload(applyToRunningCore: false, rollbackRevisionIDOnFailure: preEditCommittedID)`；單一訂閱網路失敗僅寫入該筆 `lastError`，不中斷其餘健康訂閱更新；若最終 `syncAndReload` 失敗則整批回滾 CST 與 `managedSubscriptions`。

---

### 3.3 `NativeCoreWorker/internal/session/connectivity.go` 與 `Sources/XiliuApp/TidewayConfigCoordinator.swift`

#### A. `NativeCoreWorker/internal/session/connectivity.go`
- **目標行段**：`L36–L45`（常數）、`L127`（註解）
- **改動說明**：
  - 將 `ConnectivityConcurrency` 由 `6` 調升至 `16`（並更新 `L127` 註解為 `up to 16 workers`）。
  - 同時在驗證清單中記錄更新 `NativeCoreWorker/internal/session/connectivity_test.go` `L454`（`tags := make([]string, 24)`），確保測試仍能實際壓滿並驗證 `ConnectivityConcurrency = 16` 上限。

#### B. `Sources/XiliuApp/TidewayConfigCoordinator.swift`
- **目標行段**：`L2032–L2139`（`runNodesConnectivity`、`ingestConnectivityResults`）、`L2175–L2237`（`testPolicyGroup`）
- **改動說明**：
  1. **移除 `batchSize = 6` 串列隊頭阻塞，改為 16 槽位滑動併發視窗 + 100ms 批次 UI 刷新**：
     ```swift
     let maxConcurrency = min(16, cleanTags.count)
     ```
     在 `task` 內部改用 `withTaskGroup(of: (String, Result<[NativeNodeConnectivityResult], Error>).self)`:
     - 先啟動前 `maxConcurrency` 個單節點探測子任務（`self.workspace.runtime.testOutbounds(tags: [tag], testURL: testURL, timeoutMs: timeoutMs)`）。
     - 每當任意 1 個子任務完成，立刻將結果暫存至區域字典 `pendingResults[r.tag] = r`，並馬上補派下一個尚未測的 `tag`（**零隊頭阻塞**，單一慢節點絕不拖慢其他 15 條通道！）。
     - **批次更新 `@Published nodeTestResults`**：僅當距離上次 flush ≥ 100ms、暫存達 4 筆、或全部完成時，將 `pendingResults` 一次性合併寫入 `nodeTestResults`（`var updated = nodeTestResults; for (k, v) in pendingResults { updated[k] = v }; nodeTestResults = updated`）並更新 `batchTestProgress` 與 `testingNodeTags`。
     - 若任一子任務回傳 `NativeRuntimeFailure(code: "unsupportedBackend")` 或其他致命錯誤，立即 `group.cancelAll()` 並依既有邏輯處理錯誤與回傳 `.unsupportedBackend` / `.failed`。
  2. **消除 `testPolicyGroup`（`L2208–L2219`）第 3 次冗餘 Clash API URLTest 探測**：
     - `connectivity.go:451–461` 已於雙輪 HTTP HEAD 測速完成時將每顆成員的延遲寫入 `urltest.HistoryStorage`；因此 `.completed` 分支**刪除** `await workspace.runtime.observation.test(liveGroup)` 呼叫，不再對整組節點重發第 3 輪 HTTP 請求！
     - 保留 `.unsupportedBackend`（`L2195–L2207`）與 `members.isEmpty`（`L2226–L2234`）分支的 `observation.test(liveGroup)` 作為相容回退路徑。
     - 同步更新 `Tests/XiliuAppTests/V2016FallbackAppTests.swift` `L662–L667`：將原本期待多跑一次 `URLTest` 的斷言更新為 `#expect(!harness.urlTestCalls.contains("Failover"))`，以精準鎖定「不再多跑第 3 輪探測」的新契約。

---

### 3.4 `NativeCoreWorker/cmd/NativeCoreWorker/main.go`、`Sources/XiliuCore/TidewayRuleSetConverter.swift` 與 `Sources/XiliuApp/TidewayConfigCoordinator.swift`

#### A. `NativeCoreWorker/cmd/NativeCoreWorker/main.go`
- **目標行段**：`L5–L17`（imports）、`L25–L72`（flag 與 mode switch）、`L124` 後新增 `runCompileRuleSet`
- **改動說明**：
  1. 加入 imports：`"github.com/sagernet/sing-box/common/srs"`、`"github.com/sagernet/sing-box/option"`、`"github.com/sagernet/sing-box/route/rule"`、`"github.com/sagernet/sing/common/json"`（並將 `encoding/json` 改別名為 `stdjson` 以避免與 `sing/common/json` 衝突）。
  2. 新增 flags：`inputPath := fs.String("input", "-", ...)`、`outputPath := fs.String("output", "-", ...)`，並於 `switch *mode` 新增 `case "compile-ruleset":`。
  3. 實作 `runCompileRuleSet(inputPath, outputPath string) error`：
     - 讀取 JSON（上限 `32 * 1024 * 1024` bytes），以 `json.UnmarshalExtended[option.PlainRuleSetCompat](raw)` 解析，依 `downgradeRuleSetVersion(plain.Version, plain.Options)`（比照 `dependencies/sing-box/cmd/sing-box/cmd_rule_set_compile.go:84–102`）選出最低相容版本號，呼叫 `srs.Write(outWriter, plain.Options, version)` 輸出標準二進位 `.srs`。

#### B. `Sources/XiliuCore/TidewayRuleSetConverter.swift`
- **目標行段**：`L33–L151`
- **改動說明**：
  1. 新增遠端規則集 URL 副檔名相容性前置檢查（RSI `exp-inv-apply-rollback-lifecycle-008`）：
     ```swift
     private static let blockedRemoteRuleSetExtensions: Set<String> = [
         "key", "pem", "p12", "pfx", "keystore",
         "html", "htm", "xhtml", "php", "asp", "aspx", "jsp",
         "exe", "dmg", "pkg", "zip", "tar", "gz", "7z", "rar",
         "png", "jpg", "jpeg", "gif", "webp", "svg", "pdf", "mp4", "mp3"
     ]

     public static func precheckRemoteRuleSetURL(_ url: URL) throws {
         let ext = url.pathExtension.lowercased()
         if !ext.isEmpty, blockedRemoteRuleSetExtensions.contains(ext) {
             throw XiliuError.invalid("遠端規則集網址副檔名「.\(ext)」不相容（僅支援 .srs、.json、.list、.txt、.yaml、.yml 或無副檔名端點），已拒絕保存。")
         }
     }

     public static func validateRemoteRuleSetExtensionCompatibility(
         url: URL,
         converted: TidewayConvertedRuleSet
     ) throws {
         let ext = url.pathExtension.lowercased()
         guard !ext.isEmpty else { return }
         switch converted.kind {
         case .srsBinary:
             if ["json", "jsonc", "txt", "list", "yaml", "yml"].contains(ext) {
                 throw XiliuError.invalid("遠端網址副檔名為「.\(ext)」，但實際內容為二進位 .srs，與副檔名不相容，已拒絕保存。")
             }
         case .singBoxJSON:
             if ext == "srs" {
                 throw XiliuError.invalid("遠端網址副檔名為「.srs」，但實際內容為文字 JSON（非二進位 .srs），已拒絕保存。")
             }
         case .textRuleList, .clashYAML:
             if ext == "srs" {
                 throw XiliuError.invalid("遠端網址副檔名為「.srs」，但實際內容為文字規則清單，請確認網址或改用 .list/.txt/.yaml 來源。")
             }
         }
     }
     ```
  2. 新增本機 `.srs` 編譯方法 `compileJSONToSRS(jsonBytes: Data, workerExecutableURL: URL?, timeoutSeconds: TimeInterval = 10) -> Data?`：
     - 若 `workerExecutableURL` 為 `nil` 或檔案不可執行，立即回傳 `nil`（呼叫端安全退回 `source` `.json`）。
     - 使用 `Process()` 啟動 `workerExecutableURL` 帶參數 `["--mode", "compile-ruleset", "--input", "-", "--output", "-"]`，將 `jsonBytes` 寫入 stdin、讀取 stdout（逾時則 `terminate()` 回傳 `nil`）。
     - 驗證回傳位元組通過 `"SRS"` 魔術字頭與 RFC 1950 zlib 標頭檢查後回傳 `Data`；任何失敗皆安全回傳 `nil` 不影響主流程。

#### C. `Sources/XiliuApp/TidewayConfigCoordinator.swift`
- **目標行段**：`L2533–L2675`（`saveRuleSetWithPreflight`）、`L2806–L2867`（`resolveConvertedRuleSetRelativePath`）
- **改動說明**：
  1. 在 `L2542`（下載遠端規則集之前）呼叫 `try TidewayRuleSetConverter.precheckRemoteRuleSetURL(parsedURL)`；下載並 `sniffAndCompile` 完成後、於任何磁碟寫入與 CST 編輯之前呼叫 `try TidewayRuleSetConverter.validateRemoteRuleSetExtensionCompatibility(url: parsedURL, converted: converted)`。
  2. 在 `L2585–L2628`（處理 `.textRuleList` 與 `.clashYAML` 轉譯成受控本機規則集時）：
     - 先嘗試呼叫 `TidewayRuleSetConverter.compileJSONToSRS(jsonBytes: converted.outputBytes, workerExecutableURL: locateNativeCoreWorkerExecutable())`（於 `Task.detached` 執行，尋找 `Bundle.main.bundleURL/Contents/Helpers/NativeCoreWorker`）：
       - 若成功得到 `.srs` 位元組：設 `effectiveFormat = "binary"`、`preferredExt = "srs"`、`bytesToWrite = srsData`。
       - 若回傳 `nil`：安全退回 `effectiveFormat = "source"`、`preferredExt = "json"`、`bytesToWrite = converted.outputBytes`。
     - 將 `resolveConvertedRuleSetRelativePath` 加上 `preferredExtension: String = "json"` 參數（同時承認既有 `.srs` 與 `.json` 檔名，且若舊檔副檔名不同，待 `syncAndReload` 成功後才刪除舊檔，失敗時完整保留原檔！）。

---

### 3.5 `Sources/XiliuApp/TidewayConfigTextEditorSheet.swift`
- **目標行段**：`L59–L149`（`TidewayJSONCTextMetrics`）、`L302–L317`（ViewModel 屬性）、`L389–L403`（`formatCurrentText`）、`L481–L638`（`evaluateCandidate`）、`L708–L715`（格式化按鈕）、`L994–L1052`（`applyHighlightingAndErrors`）
- **改動說明**：
  1. 新增 `struct TidewayUTF8LineIndex: Sendable`：
     ```swift
     struct TidewayUTF8LineIndex: Sendable {
         private let lineStarts: [Int]
         private let totalBytes: Int

         init(bytes: Data) {
             self.totalBytes = bytes.count
             var starts: [Int] = [0]
             starts.reserveCapacity(max(16, bytes.count / 32))
             bytes.withUnsafeBytes { raw in
                 guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                 for i in 0..<raw.count where base[i] == 0x0A {
                     starts.append(i + 1)
                 }
             }
             self.lineStarts = starts
         }

         func lineAndColumn(atUTF8Offset rawOffset: Int, in bytes: Data) -> (line: Int, column: Int) {
             let clamped = min(max(0, rawOffset), totalBytes)
             // Binary search largest index lo such that lineStarts[lo] <= clamped
             var lo = 0
             var hi = lineStarts.count - 1
             while lo < hi {
                 let mid = (lo + hi + 1) >> 1
                 if lineStarts[mid] <= clamped {
                     lo = mid
                 } else {
                     hi = mid - 1
                 }
             }
             let lineStart = lineStarts[lo]
             let column: Int
             if clamped <= lineStart {
                 column = 1
             } else {
                 let slice = bytes[bytes.index(bytes.startIndex, offsetBy: lineStart)..<bytes.index(bytes.startIndex, offsetBy: clamped)]
                 column = String(decoding: slice, as: UTF8.self).unicodeScalars.count + 1
             }
             return (lo + 1, column)
         }
     }
     ```
     - 更新 `TidewayJSONCTextMetrics.lineAndColumn(atUTF8Offset:in:)` 改用零拷貝 `withUnsafeBytes`（保持既有靜態簽名給單測呼叫），同時在 `evaluateCandidate`（`L481–L638`）內一次建立 `let lineIndex = TidewayUTF8LineIndex(bytes: localBytes)` 供所有語法／片段／Schema 診斷共用（`O(N + D log L)`）。
  2. 在 `TidewayJSONCTextMetrics.formatJSONC`（`L128`）預先配置容量 `output.reserveCapacity(text.utf8.count + text.utf8.count / 4)` 並快取縮排字串陣列。
  3. 將 `TidewayConfigTextEditorViewModel.formatCurrentText(editor:)`（`L389–L403`）改為離主執行緒非同步執行：
     - 新增 `@Published private(set) var isFormatting: Bool = false` 與 `private var formatTask: Task<Void, Never>? = nil`、`private var editGeneration: UInt64 = 0`（每次 `updateText` 與 `load` 遞增 `editGeneration` 並取消進行中之 `formatTask`）。
     - `formatCurrentText` 捕獲 `snapshotText = text` 與 `expectedGen = editGeneration`，在 `Task.detached(priority: .userInitiated)` 呼叫 `TidewayJSONCTextMetrics.formatJSONC(snapshotText)`，回到 `@MainActor` 後僅當 `!Task.isCancelled && self.editGeneration == expectedGen` 才寫回 `text` 並觸發驗證。
     - 在 `cancelTasks()` 同步取消 `formatTask`；於 `headerBar`（`L714`）與 `footerBar`（`L871`）將按鈕加上 `.disabled(viewModel.isSaving || viewModel.isFormatting)`。
  4. 在 `TidewayJSONCTextView.Coordinator.applyHighlightingAndErrors`（`L1007–L1038`）加入單次線性掃描的 UTF-8 → UTF-16 游標轉換輔助結構（避免每個 token 都從 `text.utf8.startIndex` 重頭掃描，將語法高亮由 `O(T * N)` 降至 `O(N)`）。

---

## 4. 遠端 Linux ARM64 靜態自檢指令

```bash
# 1. 品牌與並發紅線檢查
grep -rn -i 's[u]rge' NativeCoreWorker/internal/session/engine.go NativeCoreWorker/internal/session/connectivity.go NativeCoreWorker/cmd/NativeCoreWorker/main.go Sources/XiliuNativeTransport/NativeTUNService.swift Sources/XiliuNativeDocument/Edits.swift Sources/XiliuNativeUI/TidewayCSTModel.swift Sources/XiliuCore/TidewaySubscriptionImporter.swift Sources/XiliuCore/TidewayRuleSetConverter.swift Sources/XiliuApp/TidewayConfigCoordinator.swift Sources/XiliuApp/TidewayConfigTextEditorSheet.swift && exit 1 || echo "OK: brand clean"
grep -rn '@Observable\|DispatchSemaphore' Sources/XiliuNativeDocument/Edits.swift Sources/XiliuNativeUI/TidewayCSTModel.swift Sources/XiliuCore/TidewaySubscriptionImporter.swift Sources/XiliuCore/TidewayRuleSetConverter.swift Sources/XiliuApp/TidewayConfigCoordinator.swift Sources/XiliuApp/TidewayConfigTextEditorSheet.swift && exit 1 || echo "OK: Swift 6 / macOS 13 clean"

# 2. 確認 Engine.Reload 單次解析與 connectivity 併發度提升
grep -n 'startLockedWithOptions\|parsedOpts' NativeCoreWorker/internal/session/engine.go
grep -n 'ConnectivityConcurrency\s*=\s*16' NativeCoreWorker/internal/session/connectivity.go
grep -n 'compile-ruleset\|srs\.Write' NativeCoreWorker/cmd/NativeCoreWorker/main.go

# 3. 確認 CST 批次陣列編輯與訂閱並行批次更新
grep -n 'case mutateElements\|mutateArrayElements' Sources/XiliuNativeDocument/Edits.swift
grep -n 'batchMutateNodeCollection\|replaceSubscriptionNodeTokens\|appendImportedNodeTokens' Sources/XiliuNativeUI/TidewayCSTModel.swift
grep -n 'TidewayParsedNodeToken\|nodeTokens' Sources/XiliuCore/TidewaySubscriptionImporter.swift
grep -n 'refreshSubscriptionsInBatch\|withTaskGroup' Sources/XiliuApp/TidewayConfigCoordinator.swift

# 4. 確認 batchSize = 6 已移除且無第 3 次冗餘 URLTest
grep -n 'let batchSize = 6' Sources/XiliuApp/TidewayConfigCoordinator.swift && exit 1 || echo "OK: batchSize=6 removed"

# 5. 確認規則集副檔名預檢與 .srs 編譯
grep -n 'precheckRemoteRuleSetURL\|validateRemoteRuleSetExtensionCompatibility\|compileJSONToSRS' Sources/XiliuCore/TidewayRuleSetConverter.swift Sources/XiliuApp/TidewayConfigCoordinator.swift

# 6. 確認編輯器已使用 TidewayUTF8LineIndex 與背景格式化
grep -n 'TidewayUTF8LineIndex\|isFormatting\|Task\.detached' Sources/XiliuApp/TidewayConfigTextEditorSheet.swift

# 7. Go 格式檢核
gofmt -l NativeCoreWorker/internal/session/engine.go NativeCoreWorker/internal/session/connectivity.go NativeCoreWorker/cmd/NativeCoreWorker/main.go
```

---

## 5. 本機 macOS 編譯與實機驗收清單

```bash
# 1. Go 核心重載、連通性測速（16 併發）與 compile-ruleset CLI 測試
/tmp/xiliu-shared-scratch/with_build_lock.sh bash -lc 'cd NativeCoreWorker && go test -v -count=1 ./internal/session -run "TestEngine|TestConnectivity"'
/tmp/xiliu-shared-scratch/with_build_lock.sh bash -lc 'cd NativeCoreWorker && go build -o /tmp/xiliu-shared-scratch/NativeCoreWorker-test ./cmd/NativeCoreWorker && printf '\''{"version":3,"rules":[{"domain_suffix":["example.com"]}]}'\'' | /tmp/xiliu-shared-scratch/NativeCoreWorker-test --mode compile-ruleset --input - --output /tmp/xiliu-shared-scratch/test.srs && head -c 3 /tmp/xiliu-shared-scratch/test.srs && rm -f /tmp/xiliu-shared-scratch/NativeCoreWorker-test /tmp/xiliu-shared-scratch/test.srs'

# 2. Swift CST 批次編輯、訂閱匯入、規則集預檢與編輯器單測
/tmp/xiliu-shared-scratch/with_build_lock.sh swift test --scratch-path /tmp/xiliu-shared-scratch/swift-build --filter "XiliuNativeDocumentTests|TidewayCSTTests|TidewaySubscriptionImporterTests|TidewayRuleSetConverterTests|M12RuleSetPreflightAndEditorTests|TidewayM22SubscriptionAndGroupingTests|V20NodeConnectivityUITests|V2016FallbackAppTests"
```

**必須驗收項目**：
1. **100 節點訂閱替換基準測試**：驗證 `replaceSubscriptionNodeTokens` 100 進 100 出僅執行 1–2 次 CST 解析，所有相鄰註解與未知欄位原位保留。
2. **多訂閱批次更新**：2+ 個本地 loopback 訂閱同時刷新時，僅執行 1 次 `WorkspaceStore.save()`；單一訂閱 500 錯誤時健康訂閱仍正常更新。
3. **無隊頭阻塞測速**：16 節點中刻意注入 1 個 3 秒逾時黑洞節點，其餘 15 個快節點須於 < 500ms 內回報結果，且 `testPolicyGroup` 對 `.urltest` / `.fallback` 不再觸發第 3 次 Clash API `URLTest`。
4. **規則集預檢與 `.srs` 編譯**：遠端 `.srs` URL 回傳純文字或 `.html`/`.zip` URL 必須在觸碰 CST 前被拒絕；遠端 `.list` / Clash YAML 在 `NativeCoreWorker` 可用時產出本地 `.srs`（`format: "binary"`），不可用時自動退回 `.json`（`format: "source"`）。
5. **大檔 JSONC 編輯器**：載入 5,000+ 行 JSONC 設定檔，驗證診斷座標計算與點擊「格式化（保留註解）」無主執行緒卡頓，CJK 字元定位完全正確。

---

## 6. 完成交接與提交規範

1. 確認全部第 4 節靜態自檢通過且未改動任何範圍外檔案。
2. 依標準訊息提交：
   ```bash
   git add NativeCoreWorker/internal/session/engine.go \
           NativeCoreWorker/internal/session/connectivity.go \
           NativeCoreWorker/cmd/NativeCoreWorker/main.go \
           Sources/XiliuNativeTransport/NativeTUNService.swift \
           Sources/XiliuNativeDocument/Edits.swift \
           Sources/XiliuNativeUI/TidewayCSTModel.swift \
           Sources/XiliuCore/TidewaySubscriptionImporter.swift \
           Sources/XiliuCore/TidewayRuleSetConverter.swift \
           Sources/XiliuApp/TidewayConfigCoordinator.swift \
           Sources/XiliuApp/TidewayConfigTextEditorSheet.swift
   git commit -m "perf(workflow): single-parse reload, batched cst subscription import, parallel urltest, srs compile, O(N) editor metrics"
   ```
3. 將本文件頂部表格 `Status` 更新為 `DONE_REMOTE_PENDING_MAC_VERIFY`，通知協調器或繼續下一個工作包 `WP-10`。
