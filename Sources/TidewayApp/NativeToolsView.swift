import AppKit
import SwiftUI
import TidewayNativeUI
import TidewayNativeTransport

@MainActor struct NativeToolsView: View {
    @ObservedObject var workspace: NativeAppWorkspace
    @ObservedObject var tools: NativeAppTools
    @SwiftUI.State private var copiedDiagnosticsStatus: String? = nil
    private func editable(_ binding: Binding<String>) -> Binding<String> { Binding(get: { binding.wrappedValue }, set: { if !tools.busy && !tools.closing { binding.wrappedValue = $0 } }) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("診斷與配置工具").font(.headline)
                    Spacer()
                    NativeChoice(value: editable($tools.kindID), id: "native-tool-kind", options: NativeToolKind.allCases.map { .init($0.rawValue, $0.productTitle) }).frame(width: 255, height: 28)
                }
                Text(tools.kind.notice).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text("先選工具、填所需輸入，再執行。結果會顯示於本頁；沒有觀察到的結果保持未知。").foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    NativeAction("複製脫敏診斷日誌", id: "native-tool-copy-sanitized-logs") {
                        _ = workspace.tideway.copySanitizedDiagnosticsToPasteboard()
                        copiedDiagnosticsStatus = "已複製脫敏診斷日誌與核心狀態至剪貼簿。"
                    }.frame(width: 175, height: 28)
                    if let copiedDiagnosticsStatus {
                        Text(copiedDiagnosticsStatus)
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    Spacer()
                }
                parameters
                if tools.kind.needsInput { sourceSection }
                HStack(spacing: 9) {
                    NativeAction(tools.kind.sensitive ? "確認後生成…" : "執行工具", id: "native-tool-execute", enabled: !tools.busy && !tools.unknown && !tools.closing && (!tools.kind.needsInput || !tools.sources.isEmpty)) { tools.execute(workspace) }.frame(width: 110, height: 29)
                    NativeAction("取消並回收", id: "native-tool-cancel", enabled: tools.busy) { Task { await tools.cancel() } }.frame(width: 110, height: 29)
                    if tools.unknown { NativeAction("查看原操作結果", id: "native-tool-reconcile", enabled: !tools.busy) { Task { await tools.reconcile(workspace) } }.frame(width: 110, height: 29) }
                    if tools.busy { ProgressView().controlSize(.small) }
                    Spacer()
                }
                Text(tools.status).font(.callout).foregroundStyle(tools.unknown || tools.result?.stage == "failed" || tools.result?.stage == "rejected" ? .orange : .secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let result = tools.result { resultSection(result) }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    @ViewBuilder private var parameters: some View {
        if tools.kind.supportsWriteCopy {
            HStack {
                Text("輸出方式")
                NativeAction(tools.writeCopy ? "✓ 寫入工作副本" : "顯示結果", id: "native-tool-write-copy", enabled: !tools.busy) { tools.writeCopy.toggle() }.frame(width: 160, height: 27)
                Text("只修改本次自建副本，原來源保留。").font(.caption).foregroundStyle(.secondary)
            }
        }
        if tools.kind == .schema {
            HStack { Text("結構規格輸出"); NativeAction(tools.schemaFile ? "✓ 輸出為檔案" : "顯示於結果", id: "native-tool-schema-file", enabled: !tools.busy) { tools.schemaFile.toggle() }.frame(width: 152, height: 27) }
        }
        if tools.kind == .ruleConvert { Text("轉換格式：adguard（原生 -t）").font(.callout) }
        if tools.kind == .ruleMatch {
            HStack {
                Text("匹配"); NativeTextInput(text: editable($tools.matchValue), id: "native-tool-match-value", placeholder: "IP 或 domain").frame(height: 28)
                NativeChoice(value: editable($tools.matchFormat), id: "native-tool-match-format", options: [.init("source", "source（JSON）"), .init("binary", "binary（SRS）")]).frame(width: 160, height: 28)
            }
        }
        if tools.kind == .rand {
            HStack {
                Text("長度（bytes）"); NativeTextInput(text: editable($tools.randomLength), id: "native-tool-random-length", placeholder: "0–33554432").frame(width: 140, height: 28)
                NativeChoice(value: editable($tools.randomEncoding), id: "native-tool-random-encoding", options: [.init("raw", "raw bytes"), .init("hex", "hex"), .init("base64", "base64")]).frame(width: 160, height: 28)
            }
        }
        if tools.kind == .tls || tools.kind == .ech {
            HStack {
                Text("伺服器名稱")
                NativeTextInput(text: editable($tools.serverName), id: "native-tool-server-name", placeholder: "公開主機名稱").frame(height: 28)
                if tools.kind == .tls { Text("有效月份（-m）"); NativeTextInput(text: editable($tools.months), id: "native-tool-months").frame(width: 80, height: 28) }
            }
        }
    }
    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                if tools.kind.configuration { NativeAction("目前草稿快照", id: "native-tool-use-draft", enabled: !tools.busy && !workspace.busy) { tools.useDraft(workspace) }.frame(width: 125, height: 28) }
                NativeAction("選取檔案…", id: "native-tool-choose-files", enabled: !tools.busy) { Task { await tools.chooseSources(workspace) } }.frame(width: 112, height: 28)
                if tools.kind.multipleInputs { NativeAction("選取來源目錄…", id: "native-tool-choose-directory", enabled: !tools.busy) { Task { await tools.chooseSources(workspace, directory: true) } }.frame(width: 146, height: 28) }
                if tools.kind == .check || tools.kind == .merge { NativeAction("核對材料…", id: "native-tool-choose-materials", enabled: !tools.busy && !tools.sources.isEmpty) { Task { await tools.chooseMaterials(workspace) } }.frame(width: 112, height: 28) }
                Spacer()
            }
            if tools.kind.configuration { NativeAction("選取來源材料目錄…",id:"native-tool-source-base",enabled:!tools.busy){Task{await tools.chooseSourceBase(workspace)}}.frame(width:190,height:27) }
            Text(tools.sourceBase).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            if !tools.sources.isEmpty {
                Text("\(tools.sources.count) 個來源 · 原生 path 排序").font(.caption)
                ScrollView {
                    VStack(alignment:.leading,spacing:7) {ForEach(tools.sources) { source in
                        Text((source.directory == nil ? "-c " : "-C 內檔案 ") + source.origin + " · \(source.bytes.count) bytes").font(.caption).lineLimit(2).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                    }}
                }.frame(height:min(180,CGFloat(tools.sources.count)*48))
            }
            ForEach(Array(tools.materials.enumerated()), id: \.offset) { index, material in Text("材料 \(index + 1)：" + material.original + " → " + material.replacement + (material.sensitive ? "（敏感，預設遮罩）" : "")).font(.caption).lineLimit(2) }
        }.padding(12).background(Color(nsColor: .controlBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 8))
    }
    private func resultSection(_ result: NativeToolResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            HStack {
                Text("工具結果：" + result.kind.productTitle).font(.headline)
                Spacer()
                Text(result.mock ? "非金鑰 mock，未執行核心生成" : result.process.map { "exit \($0.exit.map(String.init) ?? "未知") · PID \($0.pid.map(String.init) ?? "未知")" } ?? "核心未啟動").font(.caption)
            }
            if let matches = result.matches { Text("執行完成 · \(matches) 匹配").font(.callout) }
            if let code = result.code { Text(code + " · " + (result.message ?? "")).font(.caption).foregroundStyle(.orange) }
            if !result.outputs.isEmpty {
                HStack {
                    NativeChoice(value: Binding(get: { tools.outputID }, set: { tools.selectOutput($0) }), id: "native-tool-output", options: result.outputs.map { .init($0.id, $0.id + " · \($0.byteCount) bytes" + ($0.binary ? "（binary）" : "")) }).frame(maxWidth: .infinity).frame(height: 28)
                    if result.sensitive { NativeAction(tools.revealed ? "遮罩" : "顯示敏感結果…", id: "native-tool-reveal", enabled: !tools.busy) { Task { await tools.toggleReveal(workspace) } }.frame(width: 130, height: 28) }
                }
                HStack {
                    Text("預覽 \(min(tools.previewPages, tools.previewPage + 1))／\(tools.previewPages) 頁 · " + (tools.selectedOutput?.complete==false ? "已保留部分輸出 " : "完整結果 ") + "\(tools.outputBytes?.count ?? 0) bytes").font(.caption)
                    Spacer()
                    NativeAction("上一頁", id: "native-tool-preview-previous", enabled: tools.previewPage > 0) { tools.previewPage -= 1 }.frame(width: 70, height: 26)
                    NativeAction("下一頁", id: "native-tool-preview-next", enabled: tools.previewPage + 1 < tools.previewPages) { tools.previewPage += 1 }.frame(width: 70, height: 26)
                }
                NativeToolReadonlyText(text: tools.preview, id: "native-tool-preview").frame(height: 210)
                if !tools.diff.isEmpty { Text("來源與結果差異").font(.callout.weight(.medium)); NativeToolReadonlyText(text: tools.diff, id: "native-tool-diff").frame(height: 135) }
                HStack {
                    NativeAction(result.kind.sensitive ? "另存完整結果…":"另存加密完整結果…", id: "native-tool-save-output", enabled: !tools.busy && !tools.unknown && tools.outputBytes != nil) { Task { await tools.saveOutput(workspace) } }.frame(width: 158, height: 28)
                    NativeAction("重開上次另存結果", id: "native-tool-reopen-output", enabled: tools.canReopenExport) { tools.reopenExport() }.frame(width: 140, height: 28)
                    if result.kind.canAdoptConfiguration { NativeAction("採用為新草稿", id: "native-tool-adopt", enabled: tools.canAdopt && !workspace.busy) { workspace.perform { try await tools.adopt(workspace) } }.frame(width: 120, height: 28) }
                    Spacer()
                }
                if let readback = tools.exportReadback { Text(readback).font(.caption).foregroundStyle(.secondary) }
                if let sha = tools.selectedOutput?.sha256 { Text("完整結果 SHA-256：" + sha).font(.caption.monospaced()).textSelection(.enabled).lineLimit(2) }
            }
            Text("job " + result.jobID.uuidString + " · 來源／結果身分已綁定 · " + (result.childrenJoined ? "子程序已回收" : "尚未確認回收") + " · 未自動套用").font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
    }
}

@MainActor private struct NativeToolReadonlyText: NSViewRepresentable {
    let text: String, id: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.borderType = .bezelBorder
        let view = NSTextView(); view.isEditable = false; view.isSelectable = true; view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.isVerticallyResizable = true; view.isHorizontallyResizable = true; view.textContainer?.widthTracksTextView = false; view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.minSize = NSSize(width: 0, height: 0); view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude); view.autoresizingMask = [.width]
        scroll.documentView = view; return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text { view.string = text; view.scrollRangeToVisible(NSRange(location: 0, length: 0)) }
        view.identifier = .init(id); view.setAccessibilityIdentifier(id)
    }
}

extension NativeToolKind {
    var productTitle: String {
        switch self {
        case .check: "檢查設定"
        case .format: "整理設定格式"
        case .merge: "合併設定"
        case .schema: "匯出原生結構規格"
        case .ruleCompile: "編譯規則集（SRS）"
        case .ruleConvert: "轉換 AdGuard 規則"
        case .ruleDecompile: "還原 SRS 規則內容"
        case .ruleFormat: "整理規則集格式"
        case .ruleMatch: "測試 IP／網域是否匹配"
        case .ruleMerge: "合併規則集"
        case .ruleUpgrade: "更新規則集版本"
        case .rand: "產生隨機資料"
        case .uuid: "產生 UUID"
        case .tls: "產生 TLS 憑證與金鑰"
        case .ech: "產生 ECH 金鑰"
        case .vapid: "產生 VAPID 金鑰"
        case .wg: "產生 WireGuard 金鑰"
        case .reality: "產生 Reality 金鑰"
        }
    }
}
