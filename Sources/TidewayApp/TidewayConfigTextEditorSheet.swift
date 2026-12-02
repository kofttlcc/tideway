import AppKit
import Combine
import SwiftUI
import TidewayNativeDocument
import TidewayNativeUI

enum TidewayTextEditorMode: Identifiable, Equatable {
    case document
    case fragment(pointer: String, title: String)

    var id: String {
        switch self {
        case .document:
            return "document"
        case let .fragment(pointer, title):
            return "fragment:\(pointer):\(title)"
        }
    }

    var windowTitle: String {
        switch self {
        case .document:
            return "JSONC 文字模式編輯器"
        case let .fragment(_, title):
            return "JSONC 片段編輯：\(title)"
        }
    }

    var subtitle: String {
        switch self {
        case .document:
            return "完整 sing-box 設定（無損 JSONC CST，完整保留 //、/* */ 註解與未知欄位）"
        case let .fragment(pointer, _):
            return "目標路徑 \(pointer) · 僅寫回此物件，保留所有註解與其他欄位"
        }
    }
}

struct TidewayTextDiagnosticItem: Identifiable, Equatable {
    enum Severity: Equatable {
        case error
        case warning
    }

    let id = UUID()
    let severity: Severity
    let line: Int
    let column: Int
    let utf8Span: NativeByteSpan
    let message: String
    let sourceLabel: String
}

struct TidewayJSONCJumpRequest: Equatable {
    let token: UUID
    let range: NSRange
}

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

enum TidewayJSONCTextMetrics {
    static func lineAndColumn(atUTF8Offset rawOffset: Int, in bytes: Data) -> (line: Int, column: Int) {
        let clamped = min(max(0, rawOffset), bytes.count)
        var line = 1
        var lineStart = 0
        bytes.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<clamped where base[i] == 0x0A {
                line += 1
                lineStart = i + 1
            }
        }
        let column: Int
        if clamped <= lineStart {
            column = 1
        } else {
            let slice = bytes[bytes.index(bytes.startIndex, offsetBy: lineStart)..<bytes.index(bytes.startIndex, offsetBy: clamped)]
            column = String(decoding: slice, as: UTF8.self).unicodeScalars.count + 1
        }
        return (line, column)
    }

    static func utf16Range(for span: NativeByteSpan, in text: String) -> NSRange {
        let utf8 = text.utf8
        let total = utf8.count
        let lower = min(max(0, span.lower), total)
        let upper = min(max(lower, span.upper), total)

        func alignedUTF16Index(utf8Offset: Int) -> String.UTF16View.Index {
            var candidate = utf8Offset
            while candidate > 0 {
                let idx = utf8.index(utf8.startIndex, offsetBy: candidate)
                if let pos = idx.samePosition(in: text.utf16) {
                    return pos
                }
                candidate -= 1
            }
            return text.utf16.startIndex
        }

        let start16 = alignedUTF16Index(utf8Offset: lower)
        let end16 = alignedUTF16Index(utf8Offset: upper)
        let loc = text.utf16.distance(from: text.utf16.startIndex, to: start16)
        let len = max(0, text.utf16.distance(from: start16, to: end16))
        return NSRange(location: loc, length: len)
    }

    static func localizeSyntaxDiagnostic(_ diagnostic: NativeDiagnostic) -> String {
        switch diagnostic.code {
        case "expectedValue":
            return "這裡缺少值。請補上文字、數字、布林、null、物件或陣列。"
        case "expectedObjectKey":
            return "這裡需要以雙引號括住的欄位名稱。"
        case "expectedColon":
            return "欄位名稱後需要冒號。"
        case "expectedObjectComma", "expectedArrayComma":
            return "相鄰欄位或元素之間需要逗號。"
        case "duplicateKey":
            return "這個欄位名稱重複；請移除或重新命名。"
        case "resourceUnavailable":
            return "目前資源不足以解析，原文已保留。"
        case "cancelled":
            return "解析已取消，原文已保留。"
        default:
            return "語法無法解析（\(diagnostic.code)）。請檢查引號、括號、逗號與格式。"
        }
    }

    static func formatJSONC(_ text: String) -> String? {
        let data = Data(text.utf8)
        let source = NativeByteSource(data)
        let parsed = NativeDocumentParser.parse(source)
        guard parsed.diagnostics.isEmpty, parsed.document != nil else { return nil }

        let tokens = parsed.rawTokens
        guard !tokens.isEmpty else { return text }

        func tokenText(_ token: NativeToken) -> String {
            (try? source.data(in: token.span)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }

        var output = ""
        output.reserveCapacity(text.utf8.count + text.utf8.count / 4)
        var indentCache: [String] = [""]
        var indent = 0
        var atLineStart = true
        var pendingSpace = false
        var lastTokenKind: NativeTokenKind? = nil
        var hadNewlineSinceLastSignificant = false

        func appendIndent() {
            if indent > 0 {
                while indentCache.count <= indent {
                    indentCache.append(indentCache[indentCache.count - 1] + "  ")
                }
                output.append(indentCache[indent])
            }
            atLineStart = false
        }

        func emitNewline() {
            while output.last == " " { output.removeLast() }
            if !output.isEmpty && output.last != "\n" {
                output.append("\n")
            }
            atLineStart = true
            pendingSpace = false
        }

        func nextSignificantKind(after index: Int) -> NativeTokenKind? {
            var j = index + 1
            while j < tokens.count {
                let k = tokens[j].kind
                if k != .whitespace && k != .byteOrderMark && k != .lineComment && k != .blockComment {
                    return k
                }
                j += 1
            }
            return nil
        }

        func nextTokenHasCommentBeforeClose(after index: Int, closeKind: NativeTokenKind) -> Bool {
            var j = index + 1
            while j < tokens.count {
                let k = tokens[j].kind
                if k == .whitespace || k == .byteOrderMark {
                    j += 1
                    continue
                }
                if k == .lineComment || k == .blockComment { return true }
                return k != closeKind
            }
            return false
        }

        for (index, token) in tokens.enumerated() {
            switch token.kind {
            case .byteOrderMark:
                continue
            case .whitespace:
                let ws = tokenText(token)
                if ws.contains("\n") || ws.contains("\r") {
                    hadNewlineSinceLastSignificant = true
                }
                continue
            case .lineComment, .blockComment:
                let comment = tokenText(token)
                if !atLineStart && !hadNewlineSinceLastSignificant {
                    output.append(" ")
                    output.append(comment)
                } else {
                    if !atLineStart { emitNewline() }
                    appendIndent()
                    output.append(comment)
                }
                if token.kind == .lineComment {
                    emitNewline()
                } else {
                    if nextSignificantKind(after: index) == nil || hadNewlineSinceLastSignificant {
                        emitNewline()
                    } else {
                        pendingSpace = true
                    }
                }
                hadNewlineSinceLastSignificant = false
                continue
            case .objectOpen, .arrayOpen:
                let openChar = token.kind == .objectOpen ? "{" : "["
                let closeKind: NativeTokenKind = token.kind == .objectOpen ? .objectClose : .arrayClose
                if atLineStart {
                    appendIndent()
                } else if pendingSpace {
                    output.append(" ")
                    pendingSpace = false
                }
                output.append(openChar)
                let hasInnerContent = nextTokenHasCommentBeforeClose(after: index, closeKind: closeKind)
                if hasInnerContent {
                    indent += 1
                    emitNewline()
                }
                lastTokenKind = token.kind
                hadNewlineSinceLastSignificant = false
            case .objectClose, .arrayClose:
                let closeChar = token.kind == .objectClose ? "}" : "]"
                let emptyPair = (lastTokenKind == .objectOpen && token.kind == .objectClose)
                    || (lastTokenKind == .arrayOpen && token.kind == .arrayClose)
                if !emptyPair {
                    indent = max(0, indent - 1)
                    if !atLineStart {
                        emitNewline()
                    }
                    appendIndent()
                }
                output.append(closeChar)
                pendingSpace = false
                lastTokenKind = token.kind
                hadNewlineSinceLastSignificant = false
            case .colon:
                output.append(":")
                pendingSpace = true
                lastTokenKind = token.kind
                hadNewlineSinceLastSignificant = false
            case .comma:
                output.append(",")
                emitNewline()
                lastTokenKind = token.kind
                hadNewlineSinceLastSignificant = false
            default:
                if atLineStart {
                    appendIndent()
                } else if pendingSpace {
                    output.append(" ")
                    pendingSpace = false
                }
                output.append(tokenText(token))
                lastTokenKind = token.kind
                hadNewlineSinceLastSignificant = false
            }
        }

        if !output.isEmpty && !output.hasSuffix("\n") {
            output.append("\n")
        }
        return output
    }

    static func lineDiff(committed: String, current: String) -> String {
        if committed == current {
            return "目前編輯內容與已保存版本完全相同（無差異）。"
        }
        let oldLines = committed.components(separatedBy: .newlines)
        let newLines = current.components(separatedBy: .newlines)
        let diff = newLines.difference(from: oldLines)
        if diff.isEmpty {
            return "目前編輯內容與已保存版本完全相同（無差異）。"
        }
        var lines: [String] = []
        for change in diff {
            switch change {
            case let .remove(offset, element, _):
                lines.append("- L\(offset + 1): \(element)")
            case let .insert(offset, element, _):
                lines.append("+ L\(offset + 1): \(element)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

@MainActor
final class TidewayConfigTextEditorViewModel: ObservableObject, CustomReflectable, CustomDebugStringConvertible {
    nonisolated var debugDescription: String {
        "TidewayConfigTextEditorViewModel(\(ObjectIdentifier(self)))"
    }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: EmptyCollection(), displayStyle: .class)
    }

    let mode: TidewayTextEditorMode
    @Published var text: String = ""
    @Published private(set) var committedText: String = ""
    @Published private(set) var diagnostics: [TidewayTextDiagnosticItem] = []
    @Published private(set) var isValidating: Bool = false
    @Published private(set) var isFormatting: Bool = false
    @Published private(set) var isSaving: Bool = false
    @Published var saveError: String? = nil
    @Published var showDiff: Bool = false
    @Published var jumpRequest: TidewayJSONCJumpRequest? = nil

    private var baseSnapshotBytes: Data? = nil
    private var fragmentSpan: NativeByteSpan? = nil
    private var schemaBytesCache: Data? = nil
    private var validationTask: Task<Void, Never>? = nil
    private var formatTask: Task<Void, Never>? = nil
    private var validationGeneration: UInt64 = 0
    private var editGeneration: UInt64 = 0

    init(mode: TidewayTextEditorMode) {
        self.mode = mode
    }

    var hasSyntaxErrors: Bool {
        diagnostics.contains { $0.sourceLabel == "語法" || $0.sourceLabel == "片段結構" }
    }

    var errorCount: Int {
        diagnostics.filter { $0.severity == .error }.count
    }

    var warningCount: Int {
        diagnostics.filter { $0.severity == .warning }.count
    }

    var isDirtyAgainstCommitted: Bool {
        text != committedText
    }

    func load(workspace: NativeAppWorkspace) {
        formatTask?.cancel()
        formatTask = nil
        isFormatting = false
        editGeneration &+= 1
        saveError = nil
        guard let snapshot = workspace.editor.snapshot else {
            saveError = "目前沒有已開啟的設定檔。"
            return
        }

        switch mode {
        case .document:
            text = String(decoding: snapshot.source.bytes, as: UTF8.self)
            committedText = String(decoding: snapshot.savedSource.bytes, as: UTF8.self)
            baseSnapshotBytes = nil
            fragmentSpan = nil

        case let .fragment(pointer, _):
            do {
                let ref = try workspace.editor.unique(pointer)
                let slice = try workspace.editor.rawNodeBytes(ref)
                text = String(decoding: slice, as: UTF8.self)
                baseSnapshotBytes = snapshot.source.bytes
                fragmentSpan = workspace.editor.nodeUTF8Span(pointer: pointer)

                let savedParsed = NativeDocumentParser.parse(snapshot.savedSource)
                if let savedDoc = savedParsed.document,
                   case let .unique(savedRef) = savedDoc.resolve(pointer, documentID: snapshot.revision.documentID, generation: 0),
                   let savedIdx = savedDoc.nodes.firstIndex(where: { $0.id == savedRef.entryOrElementID }),
                   let savedSlice = try? snapshot.savedSource.data(in: savedDoc.nodes[savedIdx].span) {
                    committedText = String(decoding: savedSlice, as: UTF8.self)
                } else {
                    committedText = text
                }
            } catch {
                saveError = NativeProductEnvironment.displayError(error)
                text = ""
                committedText = ""
            }
        }

        if schemaBytesCache == nil, let url = try? NativeProductEnvironment.locateSchemaFile() {
            schemaBytesCache = try? NativeDataFileIO.read(url, maximumBytes: 16 * 1024 * 1024)
        }
        scheduleValidation(immediate: true, editor: workspace.editor)
    }

    func updateText(_ newValue: String, editor: NativeEditorController) {
        guard newValue != text else { return }
        formatTask?.cancel()
        formatTask = nil
        isFormatting = false
        editGeneration &+= 1
        text = newValue
        saveError = nil
        scheduleValidation(immediate: false, editor: editor)
    }

    func formatCurrentText(editor: NativeEditorController) {
        guard !isSaving else { return }
        formatTask?.cancel()
        let snapshotText = text
        let expectedGen = editGeneration
        let currentMode = mode
        isFormatting = true
        saveError = nil

        formatTask = Task { @MainActor [weak self] in
            let formatted = await Task.detached(priority: .userInitiated) {
                TidewayJSONCTextMetrics.formatJSONC(snapshotText)
            }.value
            guard let self else { return }
            self.isFormatting = false
            self.formatTask = nil
            guard !Task.isCancelled, self.editGeneration == expectedGen else { return }
            guard let formatted else {
                self.saveError = "目前有 JSONC 語法錯誤，請先修正後再格式化。"
                return
            }
            let trimmedFormatted = formatted.trimmingCharacters(in: .whitespacesAndNewlines)
            switch currentMode {
            case .document:
                self.text = formatted
            case .fragment:
                self.text = trimmedFormatted
            }
            self.editGeneration &+= 1
            self.saveError = nil
            self.scheduleValidation(immediate: true, editor: editor)
        }
    }

    func jumpToDiagnostic(_ item: TidewayTextDiagnosticItem) {
        let range = TidewayJSONCTextMetrics.utf16Range(for: item.utf8Span, in: text)
        jumpRequest = TidewayJSONCJumpRequest(token: UUID(), range: range)
    }

    func saveAndReload(workspace: NativeAppWorkspace, tideway: TidewayConfigCoordinator) async -> Bool {
        guard !isSaving else { return false }
        saveError = nil
        await runValidationNow(editor: workspace.editor)
        if hasSyntaxErrors {
            saveError = "請先修正標記的 JSONC 語法或片段結構錯誤。"
            return false
        }

        isSaving = true
        defer { isSaving = false }

        let previousRevisionID = workspace.editor.dataSavedVersionID
        let payload = Data(text.utf8)

        do {
            switch mode {
            case .document:
                try await workspace.editor.replaceRawDraftText(payload)
            case let .fragment(pointer, _):
                try await TidewayCSTModel.replaceObjectFragment(
                    workspace.editor,
                    pointer: pointer,
                    fragmentBytes: payload
                )
            }
            tideway.refreshProjection()
            let ok = await tideway.syncAndReload(
                autoStartIfNeeded: false,
                applyToRunningCore: tideway.isEngineRunning,
                rollbackRevisionIDOnFailure: previousRevisionID
            )
            if !ok {
                saveError = tideway.bannerMessage ?? "設定檢查或熱重載失敗，已保留或回滾先前版本。"
                return false
            }
            return true
        } catch {
            saveError = NativeProductEnvironment.displayError(error)
            return false
        }
    }

    func cancelTasks() {
        validationTask?.cancel()
        validationTask = nil
        formatTask?.cancel()
        formatTask = nil
        isFormatting = false
    }

    private func scheduleValidation(immediate: Bool, editor: NativeEditorController) {
        validationTask?.cancel()
        validationGeneration &+= 1
        let gen = validationGeneration
        let candidateText = text
        isValidating = true

        validationTask = Task { @MainActor [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(220))
            }
            guard !Task.isCancelled, let self, self.validationGeneration == gen else { return }
            await self.evaluateCandidate(candidateText, generation: gen, editor: editor)
        }
    }

    func runValidationNow(editor: NativeEditorController) async {
        validationTask?.cancel()
        validationGeneration &+= 1
        let gen = validationGeneration
        await evaluateCandidate(text, generation: gen, editor: editor)
    }

    private func evaluateCandidate(_ candidateText: String, generation: UInt64, editor: NativeEditorController) async {
        let localBytes = Data(candidateText.utf8)
        let lineIndex = TidewayUTF8LineIndex(bytes: localBytes)
        let parsed = NativeDocumentParser.parse(.init(localBytes))
        var collected: [TidewayTextDiagnosticItem] = []

        for diag in parsed.diagnostics {
            let loc = lineIndex.lineAndColumn(atUTF8Offset: diag.span.lower, in: localBytes)
            collected.append(
                TidewayTextDiagnosticItem(
                    severity: .error,
                    line: loc.line,
                    column: loc.column,
                    utf8Span: diag.span,
                    message: TidewayJSONCTextMetrics.localizeSyntaxDiagnostic(diag),
                    sourceLabel: "語法"
                )
            )
        }

        if case .fragment = mode, let doc = parsed.document {
            let rootNode = doc.nodes[doc.rootIndex]
            if rootNode.kind != .object {
                let loc = lineIndex.lineAndColumn(atUTF8Offset: rootNode.span.lower, in: localBytes)
                collected.append(
                    TidewayTextDiagnosticItem(
                        severity: .error,
                        line: loc.line,
                        column: loc.column,
                        utf8Span: rootNode.span,
                        message: "片段頂層必須為 JSON 物件 { ... }",
                        sourceLabel: "片段結構"
                    )
                )
            } else {
                let outsideNonWhitespace = doc.tokens.first { token in
                    let outside = token.span.upper <= rootNode.span.lower || token.span.lower >= rootNode.span.upper
                    return outside && token.kind != .whitespace && token.kind != .byteOrderMark
                }
                if let bad = outsideNonWhitespace {
                    let loc = lineIndex.lineAndColumn(atUTF8Offset: bad.span.lower, in: localBytes)
                    collected.append(
                        TidewayTextDiagnosticItem(
                            severity: .error,
                            line: loc.line,
                            column: loc.column,
                            utf8Span: bad.span,
                            message: "片段大括號 { ... } 外不可包含註解或多餘字元；請將註解移至物件內部",
                            sourceLabel: "片段結構"
                        )
                    )
                }
            }
        }

        if collected.isEmpty, parsed.document != nil {
            if schemaBytesCache == nil, let url = try? NativeProductEnvironment.locateSchemaFile() {
                schemaBytesCache = try? NativeDataFileIO.read(url, maximumBytes: 16 * 1024 * 1024)
            }
            let fullBytesToValidate: Data?
            let fragmentOffset: Int
            let fragmentLimit: Int
            let fragmentRootSpanLower: Int
            let fragmentRootSpanUpper: Int
            switch mode {
            case .document:
                fullBytesToValidate = localBytes
                fragmentOffset = 0
                fragmentLimit = localBytes.count
                fragmentRootSpanLower = 0
                fragmentRootSpanUpper = localBytes.count
            case .fragment:
                if let baseBytes = baseSnapshotBytes,
                   let span = fragmentSpan,
                   let doc = parsed.document,
                   span.lower >= 0,
                   span.upper <= baseBytes.count {
                    let rootSpan = doc.nodes[doc.rootIndex].span
                    let trimmedFragment = (try? doc.source.data(in: rootSpan)) ?? localBytes
                    var spliced = Data()
                    spliced.reserveCapacity(baseBytes.count - span.count + trimmedFragment.count)
                    spliced.append(baseBytes.prefix(span.lower))
                    spliced.append(trimmedFragment)
                    spliced.append(baseBytes.suffix(from: span.upper))
                    fullBytesToValidate = spliced
                    fragmentOffset = span.lower
                    fragmentLimit = span.lower + trimmedFragment.count
                    fragmentRootSpanLower = rootSpan.lower
                    fragmentRootSpanUpper = min(localBytes.count, max(rootSpan.lower, rootSpan.upper))
                } else {
                    fullBytesToValidate = nil
                    fragmentOffset = 0
                    fragmentLimit = 0
                    fragmentRootSpanLower = 0
                    fragmentRootSpanUpper = localBytes.count
                }
            }

            if let fullBytesToValidate {
                let schemaDiags = await editor.evaluateEphemeralSchema(bytes: fullBytesToValidate, schemaBytes: schemaBytesCache)
                guard !Task.isCancelled, validationGeneration == generation else { return }

                for sDiag in schemaDiags {
                    switch mode {
                    case .document:
                        let loc = lineIndex.lineAndColumn(atUTF8Offset: sDiag.span.lower, in: localBytes)
                        collected.append(
                            TidewayTextDiagnosticItem(
                                severity: sDiag.isError ? .error : .warning,
                                line: loc.line,
                                column: loc.column,
                                utf8Span: sDiag.span,
                                message: sDiag.message,
                                sourceLabel: "Schema"
                            )
                        )
                    case .fragment:
                        let rawLower = sDiag.span.lower
                        let rawUpper = sDiag.span.upper
                        if rawLower >= fragmentOffset && rawLower <= fragmentLimit {
                            let localLower = min(fragmentRootSpanUpper, max(fragmentRootSpanLower, (rawLower - fragmentOffset) + fragmentRootSpanLower))
                            let localUpper = min(fragmentRootSpanUpper, max(localLower, (rawUpper - fragmentOffset) + fragmentRootSpanLower))
                            if let localSpan = try? NativeByteSpan(localLower, localUpper) {
                                let loc = lineIndex.lineAndColumn(atUTF8Offset: localLower, in: localBytes)
                                collected.append(
                                    TidewayTextDiagnosticItem(
                                        severity: sDiag.isError ? .error : .warning,
                                        line: loc.line,
                                        column: loc.column,
                                        utf8Span: localSpan,
                                        message: sDiag.message,
                                        sourceLabel: "Schema"
                                    )
                                )
                            }
                        } else if let anchorSpan = (try? NativeByteSpan(min(localBytes.count, max(0, fragmentRootSpanLower)), min(localBytes.count, max(0, fragmentRootSpanLower)))) ?? (try? NativeByteSpan(0, 0)) {
                            let anchorOffset = min(localBytes.count, max(0, fragmentRootSpanLower))
                            let loc = lineIndex.lineAndColumn(atUTF8Offset: anchorOffset, in: localBytes)
                            let pointerLabel = sDiag.instancePointer.isEmpty ? "設定根節點" : sDiag.instancePointer
                            collected.append(
                                TidewayTextDiagnosticItem(
                                    severity: sDiag.isError ? .error : .warning,
                                    line: loc.line,
                                    column: loc.column,
                                    utf8Span: anchorSpan,
                                    message: "[跨節點關聯 \(pointerLabel)] \(sDiag.message)",
                                    sourceLabel: "Schema"
                                )
                            )
                        }
                    }
                }
            }
        }

        guard !Task.isCancelled, validationGeneration == generation else { return }
        diagnostics = collected
        isValidating = false
    }
}

@MainActor
struct TidewayConfigTextEditorSheet: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tideway: TidewayConfigCoordinator
    @StateObject private var viewModel: TidewayConfigTextEditorViewModel
    @Environment(\.dismiss) private var dismiss

    init(workspace: NativeAppWorkspace, tideway: TidewayConfigCoordinator, mode: TidewayTextEditorMode) {
        self.workspace = workspace
        self.tideway = tideway
        _viewModel = StateObject(wrappedValue: TidewayConfigTextEditorViewModel(mode: mode))
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            if let saveError = viewModel.saveError, !saveError.isEmpty {
                errorBanner(saveError)
                Divider()
            }
            HSplitView {
                editorPane
                    .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                inspectorPane
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 440, maxHeight: .infinity)
            }
            Divider()
            footerBar
        }
        .frame(minWidth: 960, minHeight: 660)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            viewModel.load(workspace: workspace)
        }
        .onDisappear {
            viewModel.cancelTasks()
            tideway.refreshProjection()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "curlybraces.square")
                .font(.title2)
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(viewModel.mode.windowTitle)
                        .font(.headline)
                    if viewModel.isDirtyAgainstCommitted {
                        Text("已修改")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.14)))
                    }
                }
                Text(viewModel.mode.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                viewModel.formatCurrentText(editor: workspace.editor)
            } label: {
                Label("格式化（保留註解）", systemImage: "text.alignleft")
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.isSaving || viewModel.isFormatting)

            Toggle(isOn: $viewModel.showDiff) {
                Label("比對差異", systemImage: "arrow.left.arrow.right")
            }
            .toggleStyle(.button)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .textSelection(.enabled)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12))
    }

    private var editorPane: some View {
        VStack(spacing: 0) {
            TidewayJSONCTextView(
                text: Binding(
                    get: { viewModel.text },
                    set: { viewModel.updateText($0, editor: workspace.editor) }
                ),
                errorUTF16Ranges: viewModel.diagnostics.map {
                    TidewayJSONCTextMetrics.utf16Range(for: $0.utf8Span, in: viewModel.text)
                },
                jumpRequest: viewModel.jumpRequest
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var inspectorPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            if viewModel.showDiff {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("與已保存設定比較差異", systemImage: "doc.text.magnifyingglass")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                    ScrollView {
                        Text(TidewayJSONCTextMetrics.lineDiff(committed: viewModel.committedText, current: viewModel.text))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                    }
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .padding(12)
                .frame(maxHeight: 260)
                Divider()
            }

            HStack(spacing: 8) {
                Label("即時語法與 Schema 檢查", systemImage: "checkmark.shield")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if viewModel.isValidating {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            if viewModel.diagnostics.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(.green)
                    Text("JSONC 語法與 Schema 檢查通過")
                        .font(.subheadline.weight(.medium))
                    Text("點擊右下角「保存並熱重載」即可寫入並驗證核心。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(viewModel.diagnostics) { item in
                            Button {
                                viewModel.jumpToDiagnostic(item)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Image(systemName: item.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                            .foregroundStyle(item.severity == .error ? .red : .orange)
                                        Text("\(item.sourceLabel) · 第 \(item.line) 行, 第 \(item.column) 欄")
                                            .font(.caption.weight(.semibold))
                                        Spacer()
                                        Text("跳轉")
                                            .font(.caption2)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    Text(item.message)
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill((item.severity == .error ? Color.red : Color.orange).opacity(0.08))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            Text("⌘F 搜尋取代 · 錯誤 \(viewModel.errorCount) · 警告 \(viewModel.warningCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("取消") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .disabled(viewModel.isSaving)

            Button(viewModel.isSaving ? "保存與重載中…" : "保存並熱重載") {
                Task {
                    let ok = await viewModel.saveAndReload(workspace: workspace, tideway: tideway)
                    if ok {
                        dismiss()
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.hasSyntaxErrors || viewModel.isSaving || viewModel.isFormatting)
            .accessibilityIdentifier("tideway-jsonc-save-reload")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

// MARK: - AppKit JSONC NSTextView with Line Numbers, Syntax Highlighting & Find Bar

@MainActor
private struct TidewayJSONCTextView: NSViewRepresentable {
    @Binding var text: String
    let errorUTF16Ranges: [NSRange]
    let jumpRequest: TidewayJSONCJumpRequest?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor

        let textView = NSTextView()
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.identifier = NSUserInterfaceItemIdentifier("tideway-jsonc-text-editor")
        textView.setAccessibilityIdentifier("tideway-jsonc-text-editor")

        scrollView.documentView = textView

        let ruler = TidewayLineNumberRulerView(textView: textView)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        context.coordinator.textView = textView
        context.coordinator.rulerView = ruler

        textView.string = text
        context.coordinator.applyHighlightingAndErrors(errorRanges: errorUTF16Ranges)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }

        if textView.string != text {
            let selected = textView.selectedRange()
            context.coordinator.isProgrammaticUpdate = true
            textView.string = text
            let maxLen = (text as NSString).length
            let safeLoc = min(selected.location, maxLen)
            let safeLen = min(selected.length, maxLen - safeLoc)
            textView.setSelectedRange(NSRange(location: safeLoc, length: safeLen))
            context.coordinator.isProgrammaticUpdate = false
            context.coordinator.applyHighlightingAndErrors(errorRanges: errorUTF16Ranges)
            context.coordinator.rulerView?.needsDisplay = true
        } else if context.coordinator.lastErrorRanges != errorUTF16Ranges {
            context.coordinator.applyHighlightingAndErrors(errorRanges: errorUTF16Ranges)
        }

        if let jumpRequest, context.coordinator.lastHandledJumpToken != jumpRequest.token {
            context.coordinator.lastHandledJumpToken = jumpRequest.token
            let maxLen = (textView.string as NSString).length
            let loc = min(max(0, jumpRequest.range.location), maxLen)
            let len = min(max(0, jumpRequest.range.length), maxLen - loc)
            let clamped = NSRange(location: loc, length: len)
            textView.window?.makeFirstResponder(textView)
            textView.setSelectedRange(clamped)
            textView.scrollRangeToVisible(clamped)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TidewayJSONCTextView
        weak var textView: NSTextView?
        weak var rulerView: TidewayLineNumberRulerView?
        var isProgrammaticUpdate = false
        var lastErrorRanges: [NSRange] = []
        var lastHandledJumpToken: UUID? = nil

        init(parent: TidewayJSONCTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isProgrammaticUpdate, let textView else { return }
            let updated = textView.string
            parent.text = updated
            applyHighlightingAndErrors(errorRanges: parent.errorUTF16Ranges)
            rulerView?.needsDisplay = true
        }

        func applyHighlightingAndErrors(errorRanges: [NSRange]) {
            lastErrorRanges = errorRanges
            guard let textView, let storage = textView.textStorage else { return }
            let current = textView.string
            let fullRange = NSRange(location: 0, length: (current as NSString).length)
            let baseFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)

            storage.beginEditing()
            storage.setAttributes([
                .font: baseFont,
                .foregroundColor: NSColor.textColor
            ], range: fullRange)

            let utf8Bytes = Data(current.utf8)
            let parsed = NativeDocumentParser.parse(.init(utf8Bytes))
            let tokens = parsed.rawTokens
            let utf8View = current.utf8
            let totalUTF8 = utf8View.count
            var cursorUTF8Index = utf8View.startIndex
            var cursorUTF8Offset = 0
            var cursorUTF16Offset = 0

            func advanceUTF16(to targetUTF8Offset: Int) -> Int {
                let clamped = min(max(0, targetUTF8Offset), totalUTF8)
                if clamped < cursorUTF8Offset {
                    cursorUTF8Index = utf8View.startIndex
                    cursorUTF8Offset = 0
                    cursorUTF16Offset = 0
                }
                while cursorUTF8Offset < clamped {
                    let b = utf8View[cursorUTF8Index]
                    let step8: Int
                    let step16: Int
                    if b < 0x80 {
                        step8 = 1; step16 = 1
                    } else if b < 0xE0 {
                        step8 = 2; step16 = 1
                    } else if b < 0xF0 {
                        step8 = 3; step16 = 1
                    } else {
                        step8 = 4; step16 = 2
                    }
                    let remaining = totalUTF8 - cursorUTF8Offset
                    if step8 > remaining || cursorUTF8Offset + step8 > clamped {
                        break
                    }
                    utf8View.formIndex(&cursorUTF8Index, offsetBy: step8)
                    cursorUTF8Offset += step8
                    cursorUTF16Offset += step16
                }
                return cursorUTF16Offset
            }

            for (idx, token) in tokens.enumerated() {
                let start16 = advanceUTF16(to: token.span.lower)
                let end16 = advanceUTF16(to: token.span.upper)
                let range = NSRange(location: start16, length: max(0, end16 - start16))
                guard range.length > 0, NSMaxRange(range) <= fullRange.length else { continue }
                switch token.kind {
                case .lineComment, .blockComment:
                    storage.addAttribute(.foregroundColor, value: NSColor.systemGreen.withAlphaComponent(0.85), range: range)
                case .string:
                    var nextIdx = idx + 1
                    var isKey = false
                    while nextIdx < tokens.count {
                        let nextKind = tokens[nextIdx].kind
                        if nextKind == .whitespace || nextKind == .byteOrderMark || nextKind == .lineComment || nextKind == .blockComment {
                            nextIdx += 1
                            continue
                        }
                        isKey = (nextKind == .colon)
                        break
                    }
                    let color: NSColor = isKey ? .systemBlue : .systemRed
                    storage.addAttribute(.foregroundColor, value: color, range: range)
                case .number:
                    storage.addAttribute(.foregroundColor, value: NSColor.systemPurple, range: range)
                case .trueLiteral, .falseLiteral, .nullLiteral:
                    storage.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: range)
                case .opaqueInvalid:
                    storage.addAttribute(.foregroundColor, value: NSColor.systemRed, range: range)
                default:
                    break
                }
            }

            for errRange in errorRanges {
                let loc = min(max(0, errRange.location), fullRange.length)
                let len = min(max(1, errRange.length), fullRange.length - loc)
                guard loc < fullRange.length, len > 0 else { continue }
                let clamped = NSRange(location: loc, length: len)
                storage.addAttributes([
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: NSColor.systemRed
                ], range: clamped)
            }
            storage.endEditing()
        }
    }
}

private final class TidewayLineNumberRulerView: NSRulerView {
    private weak var textView: NSTextView?

    init(textView: NSTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        self.clientView = textView
        self.ruleThickness = 44
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(textViewDidChange(_:)),
            name: NSText.didChangeNotification,
            object: textView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(boundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: textView.enclosingScrollView?.contentView
        )
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func textViewDidChange(_ notification: Notification) {
        needsDisplay = true
    }

    @objc private func boundsDidChange(_ notification: Notification) {
        needsDisplay = true
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        rect.fill()

        NSColor.separatorColor.setStroke()
        let borderPath = NSBezierPath()
        borderPath.move(to: NSPoint(x: bounds.maxX - 0.5, y: rect.minY))
        borderPath.line(to: NSPoint(x: bounds.maxX - 0.5, y: rect.maxY))
        borderPath.lineWidth = 1
        borderPath.stroke()

        guard let textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }

        let content = textView.string as NSString
        let visibleRect = scrollView?.contentView.bounds ?? rect
        let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let visibleCharRange = layoutManager.characterRange(forGlyphRange: visibleGlyphRange, actualGlyphRange: nil)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]

        var lineNumber = 1
        var scanIndex = 0
        while scanIndex < visibleCharRange.location && scanIndex < content.length {
            let lineRange = content.lineRange(for: NSRange(location: scanIndex, length: 0))
            scanIndex = NSMaxRange(lineRange)
            lineNumber += 1
        }

        var idx = visibleCharRange.location
        let end = NSMaxRange(visibleCharRange)
        let insetY = textView.textContainerInset.height

        while idx <= end && idx <= content.length {
            let lineRange = content.lineRange(for: NSRange(location: min(idx, max(0, content.length - 1)), length: 0))
            let glyphRange = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
            if glyphRange.location != NSNotFound {
                let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil, withoutAdditionalLayout: true)
                let yPos = lineRect.minY + insetY - visibleRect.minY
                let label = "\(lineNumber)" as NSString
                let size = label.size(withAttributes: attrs)
                label.draw(
                    at: NSPoint(x: bounds.width - size.width - 8, y: yPos + (lineRect.height - size.height) / 2),
                    withAttributes: attrs
                )
            }
            if NSMaxRange(lineRange) >= content.length { break }
            idx = NSMaxRange(lineRange)
            lineNumber += 1
        }
    }
}
