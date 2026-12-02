import AppKit
import Combine
import Darwin
import TidewayNativeDocument
import TidewayNativeTransport

@MainActor final class NativeAppTools: ObservableObject {
    struct Source: Identifiable {
        let id = UUID()
        let path: String, origin: String, role: String, bytes: Data
        var directory: String? = nil
    }
    struct Material {
        let original: String, replacement: String, sources: [Source]
        let sensitive: Bool
        var outputLocation = false
    }
    private struct ExportIdentity {
        let url: URL, jobID: UUID, invocationDigest: String, outputID: String
        let byteCount: Int, sha256: String
    }
    @Published var kindID = NativeToolKind.format.rawValue
    var kind: NativeToolKind { NativeToolKind(rawValue: kindID) ?? .format }
    @Published private(set) var sources: [Source] = []
    @Published private(set) var materials: [Material] = []
    @Published private(set) var revision: NativeRuntimeRevision?
    @Published private(set) var sourceBase = "尚未選取來源"
    @Published var writeCopy = false
    @Published var schemaFile = false
    @Published var randomLength = "32"
    @Published var randomEncoding = "raw"
    @Published var matchValue = ""
    @Published var matchFormat = "source"
    @Published var serverName = ""
    @Published var months = "1"
    @Published private(set) var busy = false
    @Published private(set) var unknown = false
    @Published private(set) var closing = false
    @Published private(set) var status = "選擇固定核心工具與來源副本"
    @Published private(set) var result: NativeToolResult?
    @Published private(set) var invocation: NativeToolInvocation?
    @Published private(set) var outputs: [String: Data] = [:]
    @Published private(set) var fetchPages: [String: Int] = [:]
    @Published var outputID = "stdout"
    @Published var previewPage = 0
    @Published private(set) var revealed = false
    @Published private(set) var lastExport: URL?
    @Published private(set) var exportReadback: String?
    @Published var protectedOutputPath=""
    @Published var protectedOutputPassword=""
    @Published private(set) var protectedOutputBusy=false
    @Published private(set) var protectedOutputChoosing=false
    @Published private(set) var protectedOutputStatus="完整結果由你明確選擇加密保存；重開只閱讀，不執行原操作。"
    @Published private(set) var reopenedProtectedOutput:NativeSelectedToolOutput?
    @Published private(set) var protectedOutputSavedSHA256:String?
    @Published var reopenedProtectedPage=0
    private var task: Task<Void, Never>?, cancelRequested = false, client: NativeRuntimeClient?
    private var protectedOperation:Task<Void,Never>?
    private var protectedCaller: UUID?
    private func beginProtectedCaller() -> UUID { let id = UUID(); protectedCaller = id; return id }
    private func finishProtectedCaller(_ id: UUID) {
        if protectedCaller == id { protectedCaller = nil }
    }

    private var protectedOutputPanel:NSSavePanel?
    // This describes the new execution, independently of a previous job that
    // is still being released. A nil invocation is not an owner cancel failure.
    private var admissionSubmitted = false
    private var cancellationAttempt: Task<NativeToolReply, Error>?
    private var exportIdentity: ExportIdentity?
    private var generation: UUID?, openBarrier: UUID?
    private var ownerAdmitted = false
    private var pendingClose:NativeToolRequest?
    private var pendingRelease:NativeToolInvocation?
    private var sourceGeneration = UUID()
    private var candidateTarget:NativeDataCandidateTarget?
    private var candidateGeneration:UUID?
    private var candidateOriginalSources:[NativeProductSourceInput]=[]
    private var sourceBytes: [String: Data] = [:]
    weak var logbook: NativeAppLogbook?
    var selectedOutput: NativeToolOutput? { result?.outputs.first { $0.id == outputID } }
    var outputBytes: Data? { outputs[outputID] }
    var masked: Bool { result?.sensitive == true && !revealed }
    var previewPages: Int { max(1, ((outputBytes?.count ?? 0) + NativeToolLimits.page - 1) / NativeToolLimits.page) }
    var preview: String {
        guard !masked else { return "敏感結果已遮罩。使用者可明確選擇顯示，或透過另存面板保存。\n一般記錄不包含內容。" }
        guard let bytes = outputBytes else { return "尚無完整結果" }
        if bytes.isEmpty { return "（此輸出為 0 bytes）" }
        var start = min(bytes.count, max(0, previewPage) * NativeToolLimits.page), end = min(bytes.count, start + NativeToolLimits.page)
        if selectedOutput?.binary != true {
            // Adjacent text pages share the same forward-aligned boundary.
            // Transport/export remain exact bytes; UTF-8 code points are not
            // split into replacement characters solely by a preview boundary.
            while start < bytes.count, bytes[start] & 0xC0 == 0x80 { start += 1 }
            while end < bytes.count, bytes[end] & 0xC0 == 0x80 { end += 1 }
        }
        let page = bytes.subdata(in: start..<end)
        if selectedOutput?.binary == true {
            return page.enumerated().map { index, byte in (index % 16 == 0 ? String(format: "%08x  ", start + index) : "") + String(format: "%02x", byte) + (index % 16 == 15 ? "\n" : " ") }.joined()
        }
        return String(decoding: page, as: UTF8.self)
    }
    var diff: String {
        guard let result, result.kind.canAdoptConfiguration, let bytes = outputBytes else { return "" }
        if masked { return "敏感來源與結果差異已遮罩；不在一般記錄顯示值。" }
        let inputs = result.inputs.filter { $0.role == "configuration" }
        guard let input = inputs.first, inputs.count == 1, let before = sourceBytes[input.path] else {
            return NativeDataCandidateReview.structuralDiff(sources:candidateOriginalSources,result:bytes)
        }
        if before == bytes { return "來源與结果 bytes 相同。" }
        let a = String(decoding: before, as: UTF8.self).components(separatedBy: "\n"), b = String(decoding: bytes, as: UTF8.self).components(separatedBy: "\n")
        var lines = ["來源 \(before.count) bytes → 原生結果 \(bytes.count) bytes；下列逐行差異僅供預覽，完整結果另存保留。"]
        var differences = 0
        for i in 0..<max(a.count, b.count) where (i < a.count ? a[i] : nil) != (i < b.count ? b[i] : nil) {
            differences += 1
            if differences <= 160 { if i < a.count { lines.append("− \(i + 1)  " + a[i]) }; if i < b.count { lines.append("+ \(i + 1)  " + b[i]) } }
        }
        if differences > 160 { lines.append("預覽列出前 160 個變動位置；共 \(differences) 個，完整來源與結果可另行核對。") }
        return lines.joined(separator: "\n")
    }
    var canAdopt: Bool {
        guard !busy, !unknown, let result, result.stage == "completed", result.kind.canAdoptConfiguration, let bytes = outputBytes, selectedOutput?.binary == false,selectedOutput?.complete==true else { return false }
        guard NativeDocumentParser.parse(.init(bytes)).document != nil else { return false }
        if result.kind == .merge {
            guard let inspection = try? NativeToolPreflight.inspect(bytes, kind: .check),
                  (try? NativeToolPreflight.admit(inspection, inputs: result.inputs, userConfirmed: true)) != nil else { return false }
        }
        return result.kind != .format || result.sourceBase.hasPrefix("/")
    }
    private func token(_ workspace: NativeAppWorkspace) -> NativeRuntimeRevision? {
        guard let revision = workspace.editor.snapshot?.revision else { return nil }
        return .init(documentID: revision.documentID, savedRevision: revision.savedRevision, draftGeneration: revision.draftGeneration,
            identityGeneration: revision.identityGeneration, sourceDigest: revision.draftSourceDigest.hex, sidecarDigest: revision.sidecarDigest.hex, assetBaseDigest: revision.assetBaseDigest.hex)
    }
    func useDraft(_ workspace: NativeAppWorkspace) {
        guard !busy, let snapshot = workspace.editor.snapshot, !workspace.editor.hasUnpreviewedInputs, workspace.editor.pendingPreview == nil else { status = "請先確認表單輸入與變更預覽，再選取草稿快照。"; return }
        kindID = kind.configuration ? kindID : NativeToolKind.format.rawValue
        sources = [.init(path: "sources/active/" + (workspace.activeDocument?.id.uuidString ?? snapshot.revision.documentID.uuidString) + ".json", origin: "草稿 " + snapshot.revision.documentID.uuidString, role: "configuration", bytes: snapshot.source.bytes)]
        revision = token(workspace); sourceBase = workspace.editor.metadata?.workDirectory ?? "草稿工作區"
        materials = []; sourceGeneration = UUID(); status = "已選取明確草稿快照 · 執行不保存或套用原草稿"
    }
    private func loaded(_ url: URL, directory: String?) throws -> Source {
        var value = stat()
        guard lstat(url.path, &value) == 0, value.st_mode & S_IFMT == S_IFREG, value.st_size >= 0, value.st_size <= NativeToolLimits.input else { throw NativeProductFailure.message("工具來源須為一般檔案副本，不接受連結或超過 32 MiB 的檔案。") }
        let before = try NativeFiles.digest(url), data = try Data(contentsOf: url)
        guard data.count == value.st_size, NativeWire.digest(data) == before, try NativeFiles.digest(url) == before else { throw NativeProductFailure.message("選取期間來源改變，未採用。") }
        let path = "sources" + url.standardizedFileURL.path
        guard NativeToolLimits.relative(path) else { throw NativeProductFailure.message("來源位置无法在隔離副本內表達。") }
        let role = kind.configuration ? "configuration" : kind == .ruleConvert ? "adguard" : kind == .ruleDecompile || kind == .ruleMatch && matchFormat == "binary" ? "binary" : "source"
        return .init(path: path, origin: url.path, role: role, bytes: data, directory: directory)
    }
    func chooseSources(_ workspace: NativeAppWorkspace, directory: Bool = false) async {
        guard !busy, !closing, !protectedOutputBusy, !protectedOutputChoosing else { return }
        let originalKind=kindID,originalGeneration=sourceGeneration,originalEditor=workspace.editor,originalDocument=workspace.activeDocument?.id,originalRevision=workspace.editor.snapshot?.revision
        let panel = NSOpenPanel(); panel.canChooseDirectories = directory; panel.canChooseFiles = !directory
        panel.allowsMultipleSelection = kind.multipleInputs; panel.prompt = "選取來源副本"; panel.message = directory ? "對應 -C：只讀取此目錄頂層 .json 一般檔案，按原生 path 排序。" : "選取本次工具的來源；原檔案保留，核心只處理隔離副本。"
        if !directory { panel.allowedFileTypes = ["json", "jsonc", "srs", "txt"] }
        guard let window = workspace.window else { return }
        let response = await withCheckedContinuation { continuation in panel.beginSheetModal(for: window) { continuation.resume(returning: $0) } }
        guard response == .OK else { return }
        guard !busy,!closing,kindID==originalKind,sourceGeneration==originalGeneration,workspace.editor===originalEditor,
              workspace.activeDocument?.id==originalDocument,workspace.editor.snapshot?.revision==originalRevision else{
            status="選取期間工具或目前文件已改變；原來源保留，請重新選取。";return
        }
        do {
            var selected: [Source] = []
            for url in panel.urls {
                if directory {
                    _ = try NativeFiles.directory(url)
                    let group = "sources" + url.standardizedFileURL.path
                    for file in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isRegularFileKey]).sorted(by: { $0.path < $1.path }) where file.pathExtension == "json" {
                        var info = stat(); guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
                        selected.append(try loaded(file, directory: group))
                    }
                } else { selected.append(try loaded(url, directory: nil)) }
            }
            guard !selected.isEmpty, selected.count <= 32, selected.reduce(0, { $0 + $1.bytes.count }) <= NativeToolLimits.totalInput else { throw NativeProductFailure.message("來源為空或超過本次工具輸入界線。") }
            sources = selected.sorted { $0.path < $1.path }; revision = nil
            sourceBase = panel.urls.first!.deletingLastPathComponent().path
            if directory { sourceBase = panel.urls.first!.path }
            materials = []; sourceGeneration = UUID()
            status = "來源已選取；原始檔案未修改。"
            workspace.record("native tool source panel selected owned copies; no values logged")
        } catch { status = NativeProductEnvironment.displayError(error) }
    }
    func chooseSourceBase(_ workspace: NativeAppWorkspace) async {
        guard !busy, !closing, !protectedOutputBusy, !protectedOutputChoosing, let window = workspace.window else { return }
        let originalKind=kindID,originalGeneration=sourceGeneration,originalEditor=workspace.editor,originalDocument=workspace.activeDocument?.id
        let panel = NSOpenPanel(); panel.canChooseDirectories=true; panel.canChooseFiles=false; panel.allowsMultipleSelection=false
        panel.prompt="選取來源材料基準"; panel.message="對應來源配置的原始工作目錄。CLI 在隔離副本執行；format 採用結果沿用此基準，材料不會被隱式讀取。"
        let response = await withCheckedContinuation { continuation in panel.beginSheetModal(for:window){continuation.resume(returning:$0)} }
        if response == .OK, let url=panel.url {
            guard !busy,!closing,kindID==originalKind,sourceGeneration==originalGeneration,workspace.editor===originalEditor,
                  workspace.activeDocument?.id==originalDocument else{status="選取期間工具或目前文件已改變；原材料基準保留，請重新選取。";return}
            do { _ = try NativeFiles.directory(url); sourceBase=url.path; materials=[]; sourceGeneration=UUID() }
            catch { status=NativeProductEnvironment.displayError(error) }
        }
    }
    func chooseMaterials(_ workspace: NativeAppWorkspace) async {
        guard !busy, !closing, !protectedOutputBusy, !protectedOutputChoosing, let window = workspace.window else { return }
        do {
            var inspected: [(reference: NativeDataAssetLocation, sensitive: Bool, isDirectory: Bool, isOwnedOutput: Bool)] = []
            for source in sources {
                let inspection = try NativeToolPreflight.inspect(source.bytes, kind: kind == .merge ? .check : kind)
                let resourceMap = Dictionary(uniqueKeysWithValues: try NativeRuntimeResources.locations(source.bytes).map { ($0.pointer, $0) })
                for reference in inspection.references where reference.locationRole != "remoteURL" {
                    let resource = resourceMap[reference.pointer]
                    let isSensitive = NativeProductAssetSecurity.protectedRole(reference.pointer) != nil || resource?.disposition == "protectedReference" || inspection.sensitivePointers.contains(reference.pointer)
                    let isOwnedOutput = resource.map { ["logOutput", "cacheOutput"].contains($0.disposition) } ?? false
                    let isDirectory = reference.locationRole == "directory" || resource?.disposition == "publicDirectory"
                    inspected.append((reference, isSensitive, isDirectory, isOwnedOutput))
                }
            }
            var selected: [Material] = []
            for item in inspected where !selected.contains(where: { $0.original == item.reference.value }) {
                let reference = item.reference
                let notice = NSAlert(); notice.messageText = item.sensitive ? "選取此敏感材料的隔離副本？" : "選取此材料的隔離副本？"
                notice.informativeText = reference.pointer + "\n" + reference.value + "\n將由你選取檔案，並將本次核心輸入的位置改為隔離副本。原設定與原材料保留；結果依實際副本顯示，敏感值預設遮罩。"
                notice.addButton(withTitle: "取消"); notice.addButton(withTitle: "由我選取材料").identifier = .init("native-tool-material-confirm")
                let confirmed = await withCheckedContinuation { continuation in notice.beginSheetModal(for: window) { continuation.resume(returning: $0) } }
                guard confirmed == .alertSecondButtonReturn else { return }
                if item.isOwnedOutput {
                    selected.append(.init(original:reference.value,replacement:"locations/"+String(format:"%03d",selected.count)+"/output.json",sources:[],sensitive:false,outputLocation:true))
                    continue
                }
                let panel = NSOpenPanel(); panel.canChooseDirectories = item.isDirectory; panel.canChooseFiles = !panel.canChooseDirectories; panel.allowsMultipleSelection = false; panel.message = reference.pointer; panel.prompt = "選取此材料"
                let response = await withCheckedContinuation { continuation in panel.beginSheetModal(for: window) { continuation.resume(returning: $0) } }
                guard response == .OK, let url = panel.url else { return }
                let base = "materials/" + String(format: "%03d", selected.count)
                let preserve = NativeToolLimits.relative(reference.value) && !reference.value.hasPrefix("sources/") && !reference.value.hasPrefix("result/")
                let replacement = preserve ? reference.value : base + "/" + url.lastPathComponent
                var materialSources: [Source] = []
                func add(_ file: URL, path: String) throws {
                    let loaded = try self.loaded(file, directory: nil)
                    materialSources.append(.init(path: path, origin: file.path, role: item.sensitive ? "sensitive-asset" : "public-asset", bytes: loaded.bytes))
                }
                if item.isDirectory {
                    _ = try NativeFiles.directory(url)
                    for file in try materialFiles(url) {
                        let suffix = String(file.path.dropFirst(url.path.count + 1)); try add(file, path: replacement + "/" + suffix)
                    }
                    guard !materialSources.isEmpty else { throw NativeProductFailure.message("材料目錄為空，尚未傳入。") }
                } else { try add(url, path: replacement) }
                selected.append(.init(original: reference.value, replacement: replacement, sources: materialSources, sensitive: item.sensitive))
            }
            guard sources.count + selected.flatMap(\.sources).count <= 32 else { throw NativeProductFailure.message("來源與材料超過本次輸入數量界線。") }
            materials = selected; status = inspected.isEmpty ? "此工具沒有需解參照的外部材料；HTTP request path 等保留原樣。" : "材料已明確選取；將預覽重定位的核心輸入與結果。"
        } catch { status = NativeProductEnvironment.displayError(error) }
    }
    private func materialFiles(_ url:URL) throws -> [URL] {
        guard let enumeration=FileManager.default.enumerator(at:url,includingPropertiesForKeys:[.isRegularFileKey],options:[]) else { throw NativeProductFailure.message("材料目錄無法列舉。") }
        var files:[URL]=[]
        for case let file as URL in enumeration {
            var info=stat();guard lstat(file.path,&info)==0,info.st_mode & S_IFMT != S_IFLNK else{throw NativeProductFailure.message("材料目錄含連結，未複製。")}
            if info.st_mode & S_IFMT == S_IFREG { files.append(file) }
            guard files.count<=32 else{throw NativeProductFailure.message("材料目錄超過本次輸入數量界線。")}
        }
        return files
    }
    private func buildInvocation(_ workspace: NativeAppWorkspace, manifest: NativeRuntimeManifest) async throws -> (NativeToolInvocation, [String: Data]) {
        if revision != nil, token(workspace) != revision { throw NativeProductFailure.message("草稿 revision 已改變；請重新選取目前快照。原工具來源保留。") }
        let id = UUID(), root = workspace.dataRoot.appendingPathComponent("tools-jobs/" + id.uuidString, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: root.path) else { throw NativeProductFailure.message("工具隔離位置已存在。") }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var value = NativeToolInvocation(kind: kind, directory: try NativeFiles.directory(root)); value.jobID = id
        value.revision = revision; value.sourceBase = sourceBase; value.writeCopy = kind.supportsWriteCopy && writeCopy; value.schemaFile = kind == .schema && schemaFile
        value.matchValue = matchValue; value.matchFormat = matchFormat; value.randomLength = Int(randomLength) ?? -1; value.randomEncoding = randomEncoding
        value.serverName = serverName; value.months = Int(months) ?? -1
        value.userConfirmedMaterials = !materials.isEmpty
        value.ownedLocations=materials.filter(\.outputLocation).map(\.replacement)
        var bytes: [String: Data] = [:]
        for source in kind.needsInput ? sources : [] {
            var actual = source.bytes
            let inspection = try NativeToolPreflight.inspect(actual, kind: kind == .merge ? .check : kind)
            if !inspection.references.isEmpty && !materials.isEmpty {
                let actor = NativeDocumentSession(source: .init(actual))
                let snapshot = await actor.snapshot()
                var edits: [NativeEdit] = []
                for reference in inspection.references where reference.locationRole != "remoteURL" {
                    guard let material = materials.first(where: { $0.original == reference.value }), material.replacement != reference.value else { continue }
                    guard case .unique(let ref) = snapshot.resolve(reference.pointer) else {
                        throw NativeRuntimeFailure("materialRelocationUnavailable", "材料參照的來源路徑不唯一；未重定位或啟動工具。")
                    }
                    edits.append(.replaceValue(ref, token: try JSONEncoder().encode(material.replacement)))
                }
                if !edits.isEmpty {
                    let preview = try await actor.preview(edits: edits, expected: snapshot.revision)
                    actual = try await actor.commit(preview, acknowledgedEffects: preview.requiredAcknowledgements).snapshot.source.bytes
                }
            }
            bytes[source.path] = actual
            value.inputs.append(.init(path: source.path, origin: source.origin, role: kind.configuration ? "configuration" : source.role, bytes: actual, originalBytes: actual == source.bytes ? nil : source.bytes))
            if let directory = source.directory { if !value.configDirectories.contains(directory) { value.configDirectories.append(directory) } }
            else { value.configFiles.append(source.path) }
        }
        for source in kind.configuration ? materials.flatMap(\.sources) : [] { bytes[source.path] = source.bytes; value.inputs.append(.init(path: source.path, origin: source.origin, role: source.role, bytes: source.bytes)) }
        return (value, bytes)
    }
    func execute(_ workspace: NativeAppWorkspace) {
        guard !busy, !unknown, !closing, !protectedOutputBusy, !protectedOutputChoosing else { return }
        let previous=invocation
        busy = true; cancelRequested = false; revealed = false; result = nil; outputs = [:]; fetchPages = [:]; previewPage = 0; lastExport = nil; exportReadback = nil
        exportIdentity = nil; admissionSubmitted = false; cancellationAttempt = nil
        let generation = sourceGeneration
        candidateTarget=try? NativeDataCandidateTarget.current(workspace);candidateGeneration=nil;candidateOriginalSources=[]
        task = Task { [self] in
            defer { busy = false; task = nil; admissionSubmitted = false;if let result{logbook?.toolFinished(result,sessionID:client?.sessionID,outputs:outputs)} }
            do {
                if cancelRequested || closing { status = "這次工具在入場前已取消；未送出新工作。"; return }
                let next = try await workspace.runtime.toolConnection(); try await open(next)
                if let previous {
                    pendingRelease=previous
                    let releaseRequest = request("release",client:next,invocation:previous)
                    let release=try await next.tools(releaseRequest)
                    guard release.successful,release.complete,release.childrenJoined else{throw NativeRuntimeFailure("toolReleasePending","上一個工具結果尚未確認釋放；磁碟來源與回條保留。")}
                    pendingRelease=nil
                }
                invocation=nil;ownerAdmitted=false
                if cancelRequested || closing { status = "這次工具在入場前已取消；未送出新工作。"; return }
                if kind.sensitive {
                    guard await confirmSensitive(workspace, message: "將由固定核心產生私密材料。結果預設遮罩、不寫一般記錄；顯示與另存由你決定。") else { status = "使用者取消，未生成材料。"; return }
                }
                var (value, inputBytes) = try await buildInvocation(workspace, manifest: next.manifest)
                if value.kind.canAdoptConfiguration {
                    candidateGeneration=generation
                    candidateOriginalSources=sources.map{source in
                        let base=source.origin.hasPrefix("/") ? URL(fileURLWithPath:source.origin).deletingLastPathComponent().path:sourceBase
                        return .init(origin:source.origin,workDirectory:base,role:"configuration",bytes:source.bytes)
                    }
                }
                var inspectionSensitive = kind.sensitive
                for input in value.inputs {
                    let inspection = try NativeToolPreflight.inspect(inputBytes[input.path] ?? Data(), kind: input.role == "configuration" ? kind : .ruleFormat)
                    inspectionSensitive = inspectionSensitive || inspection.sensitive || input.role == "sensitive-asset"
                }
                if inspectionSensitive {
                    guard await confirmSensitive(workspace, message: "來源或材料包含敏感值。核心輸入保存在本次私有隔離工作區，結果只在記憶體傳回且預設遮罩；不寫一般 stdout／stderr 記錄。") else { status = "使用者取消，未處理敏感來源。"; return }
                }
                value.userConfirmedSensitive = kind.sensitive || inspectionSensitive
                if cancelRequested || closing { status = "這次工具在入場前已取消；未送出新工作。"; return }
                invocation = value; sourceBytes = inputBytes
                logbook?.toolIntent(value.jobID,sessionID:next.sessionID)
                var begin = request("begin", client: next, invocation: value); begin.invocation = value
                admissionSubmitted = true
                let admitted = try await next.tools(begin); try receive(admitted)
                ownerAdmitted=true
                for input in value.inputs {
                    let data = inputBytes[input.path] ?? Data(); var offset = 0
                    while offset < data.count {
                        if cancelRequested || closing { try await cancelCurrent(); return }
                        let end = min(data.count, offset + NativeToolLimits.page)
                        var page = request("input", client: next, invocation: value); page.path = input.path; page.offset = offset; page.data = data.subdata(in: offset..<end)
                        let ack = try await next.tools(page); try receive(ack)
                        guard ack.nextOffset == end else { throw NativeRuntimeFailure("toolInputIdentity", "輸入頁面 ACK offset 不符") }
                        offset = end
                    }
                }
                guard sourceGeneration == generation else { throw NativeProductFailure.message("來源選擇已改變，舊輸入未執行。") }
                if cancelRequested || closing { try await cancelCurrent(); return }
                try receive(await next.tools(request("start", client: next, invocation: value)))
                try await waitAndFetch(next, value)
            } catch {
                let code = (error as? NativeRuntimeFailure)?.code
                if code=="toolAdmissionIncomplete" {ownerAdmitted=true}
                // An open/connection failure before begin cannot have admitted
                // this job. Release/close ambiguity is independent and retained.
                unknown = pendingClose != nil || pendingRelease != nil || admissionSubmitted && ["toolOutcomeUnknown", "toolReplyEncoding", "operationIdentity", "toolIdentity"].contains(code ?? "")
                status = unknown ? "工具結果未知；回讀原 job 確認，禁止盲目重送。" : (error as? NativeRuntimeFailure).map{$0.code+" · "+$0.message} ?? NativeProductEnvironment.displayError(error)
                let failureStatus = status
                if !unknown, admissionSubmitted, ownerAdmitted {
                    do { try await cancelCurrent(); status = failureStatus }
                    catch { unknown = true; status = failureStatus + "\n取消／回收尚未確認；請回讀原 job。" }
                }
                if !ownerAdmitted,!unknown { invocation=nil }
            }
        }
    }
    private func confirmSensitive(_ workspace: NativeAppWorkspace, message: String) async -> Bool {
        guard let window = workspace.window else { return false }
        let alert = NSAlert(); alert.messageText = "由你確認這次敏感材料操作"; alert.informativeText = message
        alert.addButton(withTitle: "取消").identifier = .init("native-tool-sensitive-cancel"); alert.addButton(withTitle: "由我執行這次操作").identifier = .init("native-tool-sensitive-confirm")
        return await withCheckedContinuation { continuation in alert.beginSheetModal(for: window) { continuation.resume(returning: $0 == .alertSecondButtonReturn) } }
    }
    private func request(_ command: String, client: NativeRuntimeClient, invocation: NativeToolInvocation) -> NativeToolRequest {
        var request = NativeToolRequest(command, sessionID: client.sessionID); request.generation = generation; request.jobID = invocation.jobID; request.invocationDigest = invocation.fingerprint; return request
    }
    private func open(_ next: NativeRuntimeClient) async throws {
        if client?.sessionID != next.sessionID { generation = nil; openBarrier = nil }
        client = next
        if generation != nil { return }
        var request = NativeToolRequest("open", sessionID: next.sessionID); request.generation = openBarrier
        let reply = try await next.tools(request); try receive(reply)
        guard let value = reply.generation, reply.complete else { throw NativeRuntimeFailure("toolAdmissionClosed", "工具開啟世代尚未確認") }; generation = value
    }
    // Shares the authenticated admission only. Subscription checks own their
    // job IDs/results and never overwrite this tools panel or close its peer.
    func subscriptionToolAdmission(_ next:NativeRuntimeClient) async throws->UUID {
        try await open(next)
        guard let generation else{throw NativeRuntimeFailure("toolAdmissionClosed","工具入場尚未確認")}
        return generation
    }
    private func receive(_ reply: NativeToolReply) throws {
        guard reply.successful else { throw NativeRuntimeFailure(reply.code ?? "toolUnavailable", reply.message ?? "工具回覆失敗") }
        if let value = reply.result { result = value; status = value.message ?? (value.stage == "running" ? "固定核心正在處理隔離副本" : "工具輸入正在傳送") }
    }
    private func waitAndFetch(_ client: NativeRuntimeClient, _ invocation: NativeToolInvocation) async throws {
        while result?.completed != true {
            if cancelRequested || closing { try await cancelCurrent(); return }
            try await Task.sleep(for: .milliseconds(40)); try receive(await client.tools(request("query", client: client, invocation: invocation)))
        }
        guard result?.jobID == invocation.jobID, result?.invocationDigest == invocation.fingerprint else { throw NativeRuntimeFailure("toolIdentity", "完成結果與來源身分不符") }
        for spec in result?.outputs ?? [] {
            var bytes = Data(), count = 0
            repeat {
                if cancelRequested || closing { return }
                var page = request("page", client: client, invocation: invocation); page.path = spec.id; page.offset = bytes.count
                let reply = try await client.tools(page); try receive(reply)
                guard reply.offset == bytes.count, let data = reply.data, data.count <= NativeToolLimits.page, reply.nextOffset == bytes.count + data.count, reply.nextOffset <= spec.byteCount, !data.isEmpty || reply.complete else { throw NativeRuntimeFailure("toolOutputIdentity", "完整結果分頁 offset／bytes 不符") }
                bytes.append(data); count += 1
                if reply.complete { break }
            } while true
            guard bytes.count == spec.byteCount, spec.sha256 == nil || NativeWire.digest(bytes) == spec.sha256 else { throw NativeRuntimeFailure("toolOutputIdentity", "完整結果長度／SHA 不符，不採用缺頁結果。") }
            outputs[spec.id] = bytes; fetchPages[spec.id] = count
        }
        outputID = result?.outputs.first(where: { $0.role == "native-file" })?.id ?? (result?.kind == .ruleMatch ? "stderr" : "stdout")
        previewPage = 0; unknown = pendingClose != nil || pendingRelease != nil
    }
    private func cancelCurrent() async throws {
        // The button and the executing task join the same attempt. A missing
        // ACK cannot trigger an automatic second cancel that hides uncertainty.
        if let cancellationAttempt {
            let reply = try await cancellationAttempt.value
            try receive(reply); unknown = pendingClose != nil || pendingRelease != nil
            return
        }
        guard let invocation, let client, !client.isInvalidated else { throw NativeRuntimeFailure("toolOutcomeUnknown", "取消尚未向 owner 確認") }
        let attempt = Task { [self] in
            let cancelRequest = request("cancel", client: client, invocation: invocation)
            let reply = try await client.tools(cancelRequest)
            try receive(reply)
            guard reply.childrenJoined, let result = reply.result, result.completed,
                  result.childrenJoined, result.jobID == invocation.jobID, result.invocationDigest == invocation.fingerprint else {
                throw NativeRuntimeFailure("toolOutcomeUnknown", "工具取消／子程序回收與來源身分尚未確認")
            }
            unknown = pendingClose != nil || pendingRelease != nil
            return reply
        }
        cancellationAttempt = attempt
        try await attempt.value
    }
    func cancel() async {
        cancelRequested = true
        if busy, !admissionSubmitted {
            // No begin for this execution has been sent. The original task
            // must still finish any release/open in flight and preserve its ACK.
            await task?.value
            return
        }
        do { try await cancelCurrent() } catch { unknown = true; status = "取消結果未知；須回讀原 job，來源保留。" }
        await task?.value
    }
    func reconcile(_ workspace: NativeAppWorkspace) async {
        guard !busy, invocation != nil || pendingRelease != nil || pendingClose != nil else { return }; busy = true; defer { busy = false }
        do {
            let client = try await workspace.runtime.toolConnection()
            if let released=pendingRelease {
                let releaseRequest = request("release",client:client,invocation:released)
                let reply=try await client.tools(releaseRequest); try receive(reply)
                guard reply.complete,reply.childrenJoined else{throw NativeRuntimeFailure("toolOutcomeUnknown","原 release 尚未確認")}
                pendingRelease=nil;self.invocation=nil;ownerAdmitted=false;cancellationAttempt=nil;unknown=pendingClose != nil;status="原結果釋放已確認；磁碟來源與回條保留。";return
            }
            if pendingClose != nil {_=try await recoverClose(client);return}
            guard let invocation else { throw NativeRuntimeFailure("toolOutcomeUnknown", "缺少原工具 job 回讀身分") }
            try await open(client)
            let query = request("query", client: client, invocation: invocation)
            let reply = try await client.tools(query); try receive(reply)
            if ["receivingMetadata", "receiving"].contains(result?.stage ?? "") {
                cancellationAttempt=nil;try await cancelCurrent();return
            }
            cancelRequested = false; try await waitAndFetch(client, invocation)
        }
        catch { unknown = true; status = "原 job 結果仍未知；不重送執行。" }
    }
    private func recoverClose(_ next:NativeRuntimeClient) async throws -> NativeToolReply {
        guard let original=pendingClose else{throw NativeRuntimeFailure("toolCloseUnavailable","缺少原 close 身分")}
        var query=NativeToolRequest("queryClose",sessionID:next.sessionID);query.closeOperationID=original.id;query.closeDigest=NativeWire.digest(try NativeWire.canonical(original));query.jobID=original.jobID;query.invocationDigest=original.invocationDigest
        let reply=try await next.tools(query);try receive(reply)
        guard reply.complete,reply.childrenJoined,reply.generation != nil else{throw NativeRuntimeFailure("toolOutcomeUnknown","原 close 尚未確認回收")}
        await task?.value
        try receive(reply)
        finishConfirmedClose(reply,request:original,client:next)
        status="原 close 回條已回讀，子程序已回收。"
        return reply
    }
    private func finishConfirmedClose(_ reply:NativeToolReply,request:NativeToolRequest,client next:NativeRuntimeClient) {
        generation=nil;openBarrier=next.sessionID==request.sessionID ? reply.generation : nil;client=next
        pendingClose=nil;ownerAdmitted=false;admissionSubmitted=false;cancellationAttempt=nil
        // Keep the last invocation/result for explicit readback and a later
        // release. It no longer represents an open admission after this ACK.
        unknown=pendingRelease != nil
    }
    func cancelAndJoin() async {
        closing = true
        cancelRequested = true
        let panel = protectedOutputPanel
        protectedOutputPanel = nil
        panel?.cancel(nil)
        await protectedOperation?.value
        if busy { await cancel() }
        if generation != nil || ownerAdmitted || admissionSubmitted, let client, !client.isInvalidated {
            var close = NativeToolRequest("close", sessionID: client.sessionID)
            close.generation = generation
            close.jobID = invocation?.jobID
            close.invocationDigest = invocation?.fingerprint
            _ = try? await client.tools(close)
            generation = nil; openBarrier = nil; ownerAdmitted = false; admissionSubmitted = false; pendingClose = nil
        }
        closing = false
    }
    func invalidateForComposition() {
        // Called only after old jobs/streams joined and the owner acknowledged
        // composition selection. Old receipt bytes remain in the evidence log.
        generation=nil;openBarrier=nil;client=nil;invocation=nil;result=nil;outputs=[:];fetchPages=[:]
        pendingClose=nil;pendingRelease=nil;ownerAdmitted=false;unknown=false;admissionSubmitted=false;cancellationAttempt=nil
        lastExport=nil;exportIdentity=nil;exportReadback=nil
        candidateTarget=nil;candidateGeneration=nil;candidateOriginalSources=[]
        revealed=false;status="核心組合已變更 · 請重新選取來源並執行工具"
    }
    func toggleReveal(_ workspace: NativeAppWorkspace) async {
        if revealed { revealed = false; return }
        if result?.sensitive != true { revealed=true;return }
        if await confirmSensitive(workspace, message: "這次將在本視窗顯示敏感結果；請自行保護螢幕內容。一般記錄仍不包含其值。") { revealed = true }
    }
    func adopt(_ workspace: NativeAppWorkspace) async throws {
        let candidate=try dataCandidate(workspace)
        guard try await adoptDataCandidate(candidate,workspace:workspace) else{return}
        workspace.runtime.showTools = false; status = "已建立新的原生草稿；請保存後重開核對。尚未套用。"
    }
    func dataCandidate(_ workspace:NativeAppWorkspace) throws ->NativeDataCandidate {
        guard canAdopt,let bytes=outputBytes,let result,let target=candidateTarget,
              candidateGeneration==sourceGeneration,let process=result.process,process.reaped,process.exit==0,
              result.childrenJoined,!candidateOriginalSources.isEmpty else{throw NativeProductFailure.message("尚無完整、已回收原 job 的設定候選。")}
        guard target == (try NativeDataCandidateTarget.current(workspace)) else{throw NativeProductFailure.message("目前 revision、文件資訊或表單選擇已改變；舊來源與候選保留，請重新選取並執行。")}
        let base=result.kind == .format ? URL(fileURLWithPath:result.sourceBase):URL(fileURLWithPath:result.directory.path).appendingPathComponent("working")
        return .init(target:target,jobID:result.jobID,invocationDigest:result.invocationDigest,bytes:bytes,sources:candidateOriginalSources,
            transformation:.init(kind:result.kind.rawValue,jobID:result.jobID,invocationDigest:result.invocationDigest,
                coreDigest:process.coreSHA256,candidateDigest:NativeWire.digest(bytes)),workDirectory:base)
    }
    private func validateDataCandidate(_ candidate:NativeDataCandidate,workspace:NativeAppWorkspace) throws {
        guard !workspace.hasUnsavedState,candidate.target == (try NativeDataCandidateTarget.current(workspace)),
              result?.jobID==candidate.jobID,result?.invocationDigest==candidate.invocationDigest,
              canAdopt,outputBytes==candidate.bytes,candidateGeneration==sourceGeneration else{throw NativeProductFailure.message("候選或目前文件已改變；請先保存並重新預覽目前的候選。")}
    }
    func adoptDataCandidate(_ candidate:NativeDataCandidate,workspace:NativeAppWorkspace) async throws ->Bool {
        try validateDataCandidate(candidate,workspace:workspace)
        if result?.sensitive==true,!(await confirmSensitive(workspace,message:"將此敏感原生結果作為新的設定草稿保存於本機工作區；原來源保留，不套用核心。")){status="使用者取消採用，候選與目前文件保留。";return false}
        // Both GUI entries share the consent and post-consent identity barrier.
        try validateDataCandidate(candidate,workspace:workspace)
        try await workspace.adoptToolCopy(bytes:candidate.bytes,name:candidate.transformation.kind+" 結果",
            origin:"native tool "+candidate.jobID.uuidString+" · "+candidate.invocationDigest,workDirectory:candidate.workDirectory,
            sources:candidate.sources,transformation:candidate.transformation)
        return true
    }
    func saveOutput(_ workspace: NativeAppWorkspace) async {
        guard !busy, !unknown, !closing, !protectedOutputBusy, !protectedOutputChoosing, let bytes = outputBytes, let output = selectedOutput, let result, let window = workspace.window else { return }
        guard protectedCaller == nil else { return }
        let caller = beginProtectedCaller(); defer { finishProtectedCaller(caller) }
        if NativeSelectedToolOutput.eligible(result:result,output:output) {
            guard protectedOutputPassword.count>=12 else{protectedOutputStatus="請先填至少 12 個字元的密碼；完整結果含配置時也只另存為加密檔。";return}
            let panel=NSSavePanel();panel.prompt="另存加密完整結果";panel.message="選擇新檔名；\(bytes.count) bytes 及原工作身分以加密格式保存，不進一般日誌。";panel.nameFieldStringValue="result.tideway-result"
            let originalPath=protectedOutputPath,password=protectedOutputPassword
            protectedOutputChoosing=true;protectedOutputPanel=panel
            // Keep entry guards held until this caller has joined and cleared its operation.
            defer{
                protectedOperation=nil;protectedOutputPanel=nil
                if protectedOutputBusy {protectedOutputPassword=""}
                protectedOutputBusy=false;protectedOutputChoosing=false
            }
            let operation=Task { [self] in
                guard !closing,protectedOutputPanel===panel else{return}
                let response=await withCheckedContinuation{continuation in panel.beginSheetModal(for:window){ @Sendable response in continuation.resume(returning:response)}}
                guard response == .OK,let url=panel.url else{protectedOutputStatus="已取消；原路徑、密碼與結果保留。";return}
                guard !busy,!unknown,!closing,protectedOutputPanel===panel,workspace.window===window,
                      self.result?.jobID==result.jobID,self.result?.invocationDigest==result.invocationDigest,
                      self.selectedOutput==output,self.outputBytes==bytes,protectedOutputPath==originalPath,protectedOutputPassword==password else{
                    protectedOutputStatus="選擇期間工具結果或輸入已改變；原檔與結果保留。";return
                }
                guard url.isFileURL,url.path.hasPrefix("/"),url.path.hasSuffix(".tideway-result") else{protectedOutputStatus="請選擇新的 .tideway-result 檔名；原輸入保留。";return}
                protectedOutputPath=url.path;protectedOutputBusy=true;protectedOutputSavedSHA256=nil
                await saveProtectedTransaction(result:result,output:output,bytes:bytes,path:url.path,password:password)
            }
            protectedOperation=operation;await operation.value;return
        }
        if !result.kind.sensitive {protectedOutputStatus="此結果含受保護材料，未寫入新的工具結果檔；原結果保留。";return}
        let digest = NativeWire.digest(bytes)
        let panel = NSSavePanel(); panel.prompt = "另存完整結果"; panel.message = "保存完整 \(bytes.count) bytes；原来源保留。請選擇新的檔名。"
        panel.nameFieldStringValue = output.binary ? (output.id.hasSuffix(".srs") ? "result.srs" : "random.bin") : result.sensitive ? "private-result.txt" : "result.json"
        protectedOutputChoosing = true; protectedOutputPanel = panel
        defer { protectedOutputPanel = nil; protectedOutputChoosing = false }
        let response = await withCheckedContinuation { continuation in panel.beginSheetModal(for: window) { continuation.resume(returning: $0) } }
        guard response == .OK, let url = panel.url else { status = "使用者取消另存；工具結果與上次另存身分保留。"; return }
        do {
            guard !busy, !unknown, !closing, self.result?.jobID == result.jobID, self.result?.invocationDigest == result.invocationDigest else { throw NativeProductFailure.message("另存期間原工具工作已改變；來源與結果保留，請重新選取。") }
            guard !FileManager.default.fileExists(atPath: url.path) else { throw NativeProductFailure.message("目標已存在；請選擇新檔名，原檔案保留。") }
            try bytes.write(to: url, options: .withoutOverwriting); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            let readback = try Data(contentsOf: url); guard readback == bytes else { throw NativeProductFailure.message("另存結果的完整 bytes 回讀不符。") }
            exportIdentity = .init(url: url, jobID: result.jobID, invocationDigest: result.invocationDigest, outputID: output.id,
                byteCount: bytes.count, sha256: digest)
            lastExport = url; exportReadback = "\(output.id) · 完整 \(bytes.count) bytes 已另存並回讀核對"; status = exportReadback ?? "結果已另存"
        } catch { status = NativeProductEnvironment.displayError(error) }
    }
    func selectOutput(_ id: String) {
        guard !protectedOutputBusy,!protectedOutputChoosing,result?.outputs.contains(where: { $0.id == id }) == true else { return }
        if outputID != id { outputID = id; previewPage = 0; exportReadback = nil }
    }
    var canReopenExport: Bool { lastExport != nil && exportIdentity != nil && !busy && !unknown && !closing }
    func reopenExport() {
        guard canReopenExport, let exportIdentity, lastExport == exportIdentity.url else { return }
        do {
            guard result?.jobID == exportIdentity.jobID, result?.invocationDigest == exportIdentity.invocationDigest else { throw NativeProductFailure.message("上次另存不屬於目前工具工作；原檔案與結果保留。") }
            let bytes = try Data(contentsOf: exportIdentity.url)
            guard bytes.count == exportIdentity.byteCount, NativeWire.digest(bytes) == exportIdentity.sha256 else { throw NativeProductFailure.message("另存檔案已變更；保留原工具結果，不採用變更。") }
            exportReadback = "上次另存的 \(exportIdentity.outputID) 重開：\(bytes.count) bytes 完整一致"
            status = exportReadback ?? "重開完成"
        }
        catch { status = NativeProductEnvironment.displayError(error) }
    }
    var canSaveProtectedOutput:Bool {
        guard let result,let output=selectedOutput else{return false}
        return !busy && !unknown && !closing && !protectedOutputBusy && !protectedOutputChoosing && NativeSelectedToolOutput.eligible(result:result,output:output) && outputBytes != nil && protectedOutputPath.hasPrefix("/") && protectedOutputPath.hasSuffix(".tideway-result") && protectedOutputPassword.count>=12
    }
    var canOpenProtectedOutput:Bool {
        let validExtension = protectedOutputPath.hasSuffix(".tideway-result")
            || protectedOutputPath.hasSuffix(LegacyBrandMigration.legacyToolResultExtension)
        return !busy && !unknown && !closing && !protectedOutputBusy && !protectedOutputChoosing && protectedOutputPath.hasPrefix("/") && validExtension && !protectedOutputPassword.isEmpty
    }
    var canChooseProtectedOutput:Bool{!busy && !unknown && !closing && !protectedOutputBusy && !protectedOutputChoosing}
    func chooseProtectedOutput(_ workspace:NativeAppWorkspace) async {
        guard canChooseProtectedOutput,let window=workspace.window else{return}
        guard protectedCaller == nil else { return }
        let caller = beginProtectedCaller(); defer { finishProtectedCaller(caller) }
        let originalPath=protectedOutputPath,password=protectedOutputPassword,originalKind=kindID,
            originalJob=result?.jobID,originalDigest=result?.invocationDigest,originalOutput=selectedOutput,
            originalEditor=workspace.editor,originalDocument=workspace.activeDocument?.id
        let panel=NSOpenPanel();panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.allowsMultipleSelection=false
        panel.allowedFileTypes=["tideway-result", LegacyBrandMigration.legacyToolResultFileType];panel.prompt="選取加密結果"
        panel.message="只選取結果位置；另按「解鎖重開此結果」並輸入密碼後才讀取，不會執行原工具。"
        protectedOutputChoosing=true;protectedOutputPanel=panel
        defer{protectedOperation=nil;protectedOutputPanel=nil;protectedOutputChoosing=false}
        let operation=Task { [self] in
            guard !closing,protectedOutputPanel===panel else{return}
            let response=await withCheckedContinuation{continuation in panel.beginSheetModal(for:window){ @Sendable response in continuation.resume(returning:response)}}
            guard response == .OK,let url=panel.url else{protectedOutputStatus="已取消選取；原路徑、密碼與結果保留。";return}
            guard !busy,!unknown,!closing,protectedOutputPanel===panel,workspace.window===window,workspace.editor===originalEditor,
                  workspace.activeDocument?.id==originalDocument,kindID==originalKind,
                  result?.jobID==originalJob,result?.invocationDigest==originalDigest,selectedOutput==originalOutput,
                  protectedOutputPath==originalPath,protectedOutputPassword==password else{
                protectedOutputStatus="選取期間工具或輸入已改變；原路徑、密碼與結果保留，請重新選取。";return
            }
            guard url.isFileURL,url.path.hasPrefix("/"),url.pathExtension=="tideway-result" else{protectedOutputStatus="請選取 .tideway-result 檔案；原輸入保留。";return}
            protectedOutputPath=url.path
            protectedOutputStatus="已選取加密結果位置；輸入原密碼後按「解鎖重開此結果」，尚未讀取或解鎖。"
        }
        protectedOperation=operation;await operation.value
    }
    var reopenedProtectedPages:Int {
        max(1,((reopenedProtectedOutput?.bytes.count ?? 0)+NativeToolLimits.page-1)/NativeToolLimits.page)
    }
    var reopenedProtectedPreview:String {
        guard let value=reopenedProtectedOutput else{return "尚未解鎖結果"}
        let start=min(max(0,reopenedProtectedPage)*NativeToolLimits.page,value.bytes.count)
        let bytes=value.bytes.subdata(in:start..<min(start+NativeToolLimits.page,value.bytes.count))
        return value.output.binary ? bytes.map {String(format:"%02x",$0)}.joined(separator:" "):String(decoding:bytes,as:UTF8.self)
    }
    func saveProtectedOutput(_ workspace:NativeAppWorkspace) async {
        guard canSaveProtectedOutput,let result,let output=selectedOutput,let bytes=outputBytes else{return}
        guard protectedCaller == nil else { return }
        let caller = beginProtectedCaller(); defer { finishProtectedCaller(caller) }
        let path=protectedOutputPath,password=protectedOutputPassword
        protectedOutputBusy=true;protectedOutputSavedSHA256=nil
        defer{protectedOperation=nil;protectedOutputPassword="";protectedOutputBusy=false}
        let operation=Task { [self] in
            await saveProtectedTransaction(result:result,output:output,bytes:bytes,path:path,password:password)
        }
        protectedOperation=operation;await operation.value
    }
    private func saveProtectedTransaction(result:NativeToolResult,output:NativeToolOutput,bytes:Data,path:String,password:String) async {
        do {
            let selected=try NativeSelectedToolOutput(result:result,output:output,bytes:bytes)
            let archive=try await Task.detached(priority:.userInitiated){try selected.encrypted(password:password)}.value
            guard !busy,!unknown,!closing,self.result?.jobID==result.jobID,self.result?.invocationDigest==result.invocationDigest,
                  selectedOutput==output,outputBytes==bytes,protectedOutputPath==path,protectedOutputPassword==password else{
                throw NativeObservationFailure(.externalConflict,"selected output changed before publication")
            }
            let url=URL(fileURLWithPath:path)
            try await Task.detached(priority:.userInitiated){
                try NativeDataFileIO.writeNew(archive,to:url)
                guard try NativeDataFileIO.read(url,maximumBytes:NativeDataBackup.archiveLimit)==archive else{throw NativeObservationFailure(.changedFile,"selected output readback")}
            }.value
            protectedOutputSavedSHA256=NativeWire.digest(archive)
            protectedOutputStatus="已另存加密完整結果並核對 \(bytes.count) bytes；新程序可用此位置與密碼重開。"
            logbook?.selectedOutputSaved(jobID:result.jobID,encryptedSHA256:NativeWire.digest(archive),byteCount:archive.count)
        }catch{protectedOutputStatus=NativeProductEnvironment.displayError(error)}
    }
    func openProtectedOutput() async {
        guard canOpenProtectedOutput else{return}
        guard protectedCaller == nil else { return }
        let caller = beginProtectedCaller(); defer { finishProtectedCaller(caller) }
        let path=protectedOutputPath,password=protectedOutputPassword
        protectedOutputBusy=true
        defer{protectedOperation=nil;protectedOutputPassword="";protectedOutputBusy=false}
        let operation=Task { [self] in
            await openProtectedTransaction(path:path,password:password)
        }
        protectedOperation=operation;await operation.value
    }
    private func openProtectedTransaction(path:String,password:String) async {
        do {
            let selected=try await Task.detached(priority:.userInitiated){
                let archive=try NativeDataFileIO.read(URL(fileURLWithPath:path),maximumBytes:NativeDataBackup.archiveLimit)
                return try NativeSelectedToolOutput.open(archive,password:password)
            }.value
            guard !busy,!closing,protectedOutputPath==path,protectedOutputPassword==password else{throw NativeObservationFailure(.externalConflict,"selected output changed during unlock")}
            reopenedProtectedOutput=selected;reopenedProtectedPage=0
            protectedOutputStatus="已解鎖重開 \(selected.bytes.count) bytes，SHA 與原 job／工具／輸出身分一致；原操作未重送。"
        }catch{protectedOutputStatus=NativeProductEnvironment.displayError(error)}
    }
}
