import Darwin
import Foundation
import XiliuCore
import XiliuNativeDocument
import XiliuNativeUI
import XiliuNativeTransport

enum NativeProductFailure: LocalizedError {
    case message(String)
    var errorDescription: String? { switch self { case .message(let text): text } }
}

enum NativeProductEnvironment {
    static func displayError(_ error: Error) -> String {
        if let failure = error as? NativeRuntimeFailure { return failure.code + " · " + failure.message }
        if let storeFailure = error as? NativeStoreFailure {
            switch storeFailure {
            case .io(let op, let code): return "設定檔讀寫失敗（\(op)，errno=\(code)）；原檔案未修改。"
            case .unsafePath(let detail): return "設定檔路徑驗證未通過（\(detail)）；原檔案未修改。"
            case .changedFile(let name): return "操作期間檔案發生外部變更（\(name)）；已停止寫入並保留原內容。"
            case .integrityFailure(let detail): return "設定文件完整性檢查失敗（\(detail)）；原檔案未修改。"
            case .nonCanonicalRecord: return "設定文件內部記錄格式非標準；原檔案未修改。"
            case .invalidMetadata: return "設定文件中繼資料無效；原檔案未修改。"
            case .assetBasisMismatch: return "設定文件外部資產摘要與紀錄不符；原檔案未修改。"
            case .payloadConflict: return "偵測到相同操作識別但內容衝突；原檔案未修改。"
            case .staleBasis: return "設定文件版本基準已過期，請重新載入後再試。"
            case .conflict(let id): return "設定文件發生保存衝突（\(id.uuidString)）；原內容與工作副本均已保留。"
            case .resourceUnavailable(let required, let budget): return "設定檔操作超出可用空間或配額限制（需要 \(required) bytes，上限 \(budget) bytes）。"
            case .cancelled: return "設定檔操作已取消。"
            case .lockTimeout: return "無法取得設定檔寫入鎖定（逾時）；請稍後再試。"
            case .injected(let detail): return "設定檔模擬錯誤：\(detail)"
            case .revisionOverflow: return "設定檔版本序號已達上限。"
            case .recoveryRequired(let detail): return "設定文件需執行異常中止復原（\(detail)）；原檔案已保留。"
            }
        }
        if let importFailure = error as? NativeImportFailure {
            return importFailure.errorDescription ?? error.localizedDescription
        }
        if let transportError = error as? HTTPTransportError {
            return describeCurlTransportError(Int(transportError.curlCode))
        }
        if let xiliuError = error as? XiliuError {
            switch xiliuError {
            case .invalid(let detail): return "輸入或參數無效：\(detail)"
            case .conflict(let detail): return "操作狀態衝突：\(detail)"
            case .unsupported(let detail): return "目前不支援此項目：\(detail)"
            case .timeout: return "操作逾時，請稍後再試。"
            case .unavailable(let detail): return describeUnavailableError(detail)
            }
        }
        guard let error = error as? NativeUIFailure else { return error.localizedDescription }
        switch error {
        case .catalog(let message):
            return message == "confirm or discard preview before save" ? "請先確認或取消目前的變更預覽，再保存。" : message
        case .ambiguous: return "此原生路徑有重複鍵；原文已保留，請在完整結構表單選取實際欄位。"
        case .busy: return "目前操作尚未完成，請完成預覽或保存後再繼續。"
        case .stale: return "stale · 文件或設定狀態在準備期間已改變；原內容已保留，請重試操作。"
        case .invalidToken: return "輸入不是完整有效的原生值；目前文件與輸入已保留。"
        case .noDocument: return "目前沒有可操作的原生文件。"
        case .noSelection: return "找不到目前欄位；請重新選取實際位置。"
        }
    }

    private static func describeCurlTransportError(_ code: Int) -> String {
        switch code {
        case 6: return "無法解析遠端主機網域名稱（curl 6）；請檢查 DNS 或改用代理下載。"
        case 7: return "無法連線至遠端伺服器或本地代理（curl 7）；請確認網路與代理服務狀態。"
        case 28: return "遠端下載連線逾時（curl 28）；若目標受網路限制，請啟動代理或改用代理下載。"
        case 35: return "TLS 握手失敗（curl 35）；請檢查網路連線或改用代理下載。"
        case 42: return "下載已取消（curl 42）。"
        case 52: return "遠端伺服器未回傳任何資料（curl 52）；請確認目標或上游代理節點狀態。"
        case 56: return "讀取遠端資料時連線中斷（curl 56）；請檢查網路或上游代理節點狀態。"
        case 60: return "遠端伺服器 TLS 憑證驗證失敗（curl 60）。"
        case 97: return "透過本地代理連線失敗（curl 97）；請確認代理核心與節點可正常連通。"
        default: return "網路傳輸失敗（curl \(code)）；請檢查網路連線或代理設定。"
        }
    }

    private static func describeUnavailableError(_ detail: String) -> String {
        let prefix = "HTTP transport error "
        if detail.hasPrefix(prefix), let code = Int(detail.dropFirst(prefix.count)) {
            return describeCurlTransportError(code)
        }
        return "服務暫時不可用：\(detail)"
    }

    static var dataRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/XiliuNativeEditor", isDirectory: true)
    }

    private static func appendSchemaCandidates(at root: URL, fm: FileManager, into candidates: inout [URL]) {
        candidates.append(root.appendingPathComponent("Contents/Resources/sing-box.schema.json"))
        candidates.append(root.appendingPathComponent("Contents/Resources/Catalog/sing-box.schema.json"))
        candidates.append(root.appendingPathComponent("Resources/sing-box.schema.json"))
        candidates.append(root.appendingPathComponent("Resources/Catalog/sing-box.schema.json"))
        candidates.append(root.appendingPathComponent("Catalog/sing-box.schema.json"))
        candidates.append(root.appendingPathComponent("sing-box.schema.json"))
        for bundleName in ["Xiliu_XiliuNativeUI.bundle", "XiliuNativeUI_XiliuNativeUI.bundle"] {
            let sub = root.appendingPathComponent(bundleName)
            candidates.append(sub.appendingPathComponent("Contents/Resources/sing-box.schema.json"))
            candidates.append(sub.appendingPathComponent("Contents/Resources/Catalog/sing-box.schema.json"))
            candidates.append(sub.appendingPathComponent("Resources/sing-box.schema.json"))
            candidates.append(sub.appendingPathComponent("Resources/Catalog/sing-box.schema.json"))
            candidates.append(sub.appendingPathComponent("Catalog/sing-box.schema.json"))
        }
        guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for child in children where child.pathExtension == "bundle" {
            candidates.append(child.appendingPathComponent("Contents/Resources/sing-box.schema.json"))
            candidates.append(child.appendingPathComponent("Contents/Resources/Catalog/sing-box.schema.json"))
            candidates.append(child.appendingPathComponent("Resources/sing-box.schema.json"))
            candidates.append(child.appendingPathComponent("Resources/Catalog/sing-box.schema.json"))
            candidates.append(child.appendingPathComponent("Catalog/sing-box.schema.json"))
        }
    }

    private static func appendSchemaAncestors(startingAt base: URL, maxLevels: Int, into candidates: inout [URL]) {
        var current = base.standardizedFileURL
        for _ in 0...maxLevels {
            candidates.append(current.appendingPathComponent("Resources/Catalog/sing-box.schema.json"))
            candidates.append(current.appendingPathComponent("Resources/sing-box.schema.json"))
            candidates.append(current.appendingPathComponent("Sources/XiliuNativeUI/Resources/Catalog/sing-box.schema.json"))
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
    }

    private static func firstValidSchema(in candidates: [URL], fm: FileManager, seen: inout Set<String>) -> URL? {
        for candidate in candidates {
            guard fm.fileExists(atPath: candidate.path),
                  (try? fm.attributesOfItem(atPath: candidate.path)[.type] as? FileAttributeType) == .typeRegular,
                  (try? candidate.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else {
                continue
            }
            let resolved: URL
            if let real = Darwin.realpath(candidate.path, nil) {
                defer { Darwin.free(real) }
                resolved = URL(fileURLWithPath: String(cString: real), isDirectory: false)
            } else {
                resolved = candidate.resolvingSymlinksInPath()
            }
            guard seen.insert(resolved.path).inserted else { continue }
            return resolved
        }
        return nil
    }

    static func locateSchemaFile() throws -> URL {
        let fm = FileManager.default
        let mainBundle = Bundle.main
        var seen = Set<String>()

        var primaryCandidates: [URL] = []
        if let resourceURL = mainBundle.resourceURL {
            primaryCandidates.append(resourceURL.appendingPathComponent("sing-box.schema.json"))
            primaryCandidates.append(resourceURL.appendingPathComponent("Catalog/sing-box.schema.json"))
            appendSchemaCandidates(at: resourceURL, fm: fm, into: &primaryCandidates)
        }
        appendSchemaCandidates(at: mainBundle.bundleURL, fm: fm, into: &primaryCandidates)
        primaryCandidates.append(mainBundle.bundleURL.appendingPathComponent("Contents/Resources/Xiliu_XiliuNativeUI.bundle/Contents/Resources/Catalog/sing-box.schema.json"))
        primaryCandidates.append(mainBundle.bundleURL.appendingPathComponent("Contents/Resources/XiliuNativeUI_XiliuNativeUI.bundle/Contents/Resources/Catalog/sing-box.schema.json"))
        if let found = firstValidSchema(in: primaryCandidates, fm: fm, seen: &seen) {
            return found
        }

        var localCandidates: [URL] = []
        if let execDir = mainBundle.executableURL?.deletingLastPathComponent() {
            appendSchemaCandidates(at: execDir, fm: fm, into: &localCandidates)
            appendSchemaCandidates(at: execDir.deletingLastPathComponent(), fm: fm, into: &localCandidates)
            appendSchemaAncestors(startingAt: execDir, maxLevels: 6, into: &localCandidates)
        } else if let arg0 = CommandLine.arguments.first {
            let execDir = URL(fileURLWithPath: arg0).deletingLastPathComponent()
            appendSchemaCandidates(at: execDir, fm: fm, into: &localCandidates)
            appendSchemaCandidates(at: execDir.deletingLastPathComponent(), fm: fm, into: &localCandidates)
            appendSchemaAncestors(startingAt: execDir, maxLevels: 6, into: &localCandidates)
        }
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath)
        appendSchemaCandidates(at: cwd, fm: fm, into: &localCandidates)
        appendSchemaAncestors(startingAt: cwd, maxLevels: 4, into: &localCandidates)
        appendSchemaAncestors(startingAt: URL(fileURLWithPath: #filePath).deletingLastPathComponent(), maxLevels: 4, into: &localCandidates)
        if let found = firstValidSchema(in: localCandidates, fm: fm, seen: &seen) {
            return found
        }

        var bundleCandidates: [URL] = []
        for bundle in Bundle.allBundles + Bundle.allFrameworks {
            let bundlePath = bundle.bundleURL.path
            if bundlePath.hasPrefix("/System/") || bundlePath.hasPrefix("/usr/") || bundlePath.hasPrefix("/Applications/Xcode") {
                continue
            }
            var roots: [URL] = [bundle.bundleURL, bundle.bundleURL.deletingLastPathComponent()]
            if let r = bundle.resourceURL {
                bundleCandidates.append(r.appendingPathComponent("sing-box.schema.json"))
                bundleCandidates.append(r.appendingPathComponent("Catalog/sing-box.schema.json"))
                roots.append(r)
            }
            for root in roots {
                appendSchemaCandidates(at: root, fm: fm, into: &bundleCandidates)
            }
        }
        if let found = firstValidSchema(in: bundleCandidates, fm: fm, seen: &seen) {
            return found
        }
        throw NativeProductFailure.message("此 App 找不到固定 schema（sing-box.schema.json）。請重新打包此版本。")
    }

    static func verifiedSchemaSHA256() throws -> String {
        let schemaURL = try locateSchemaFile()
        let data = try NativeDataFileIO.read(schemaURL, maximumBytes: 16 * 1024 * 1024)
        guard data.count == NativeEditorController.fixedSchemaByteCount else {
            throw NativeProductFailure.message("原生 sing-box.schema.json 長度與預期不符。")
        }
        let sha = NativeDigest.hash(data).hex
        guard sha == NativeEditorController.fixedSchemaSHA256 else {
            throw NativeProductFailure.message("原生 sing-box.schema.json 摘要與預期不符。")
        }
        return sha
    }

    static func dynamicCoreExecutable(contents: URL = Bundle.main.bundleURL.appendingPathComponent("Contents")) -> URL? {
        let fm = FileManager.default
        var paths: [URL] = []
        if let registry = try? NativeCompatibleRegistry.load(contents: contents),
           let selected = registry.entries.first(where: { $0.id == registry.defaultID }) ?? registry.entries.first {
            paths.append(contents.appendingPathComponent(selected.corePath))
        }
        paths.append(contents.appendingPathComponent("Resources/native-sing-box"))
        paths.append(contents.appendingPathComponent("Resources/sing-box"))
        for candidate in paths {
            let resolved = candidate.standardizedFileURL
            guard fm.isExecutableFile(atPath: resolved.path),
                  (try? fm.attributesOfItem(atPath: resolved.path)[.type] as? FileAttributeType) == .typeRegular,
                  (try? resolved.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else { continue }
            return resolved
        }
        return nil
    }
}
