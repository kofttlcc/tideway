import AppKit
import SwiftUI
import TidewayNativeTransport

enum NativeScriptPanelStyle: String, CaseIterable, Sendable {
    case good, info, alert, error
    var label: String {
        switch self {
        case .good: return "良好"
        case .info: return "資訊"
        case .alert: return "注意"
        case .error: return "錯誤"
        }
    }
    var symbolName: String {
        switch self {
        case .good: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .alert: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }
    @MainActor var color: NSColor {
        switch self {
        case .good: return .systemGreen
        case .info: return .systemBlue
        case .alert: return .systemOrange
        case .error: return .systemRed
        }
    }
}

/// Fixed private contract: RRGGBB or #RRGGBB. No silent zero/black substitution.
struct NativeScriptPanelHexColor: Equatable, Sendable {
    let red, green, blue, alpha: UInt8
    init?(_ raw: String) {
        let digits = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        guard digits.utf8.count == 6,
              digits.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
        else { return nil }
        guard let value = UInt32(digits, radix: 16) else { return nil }
        let rgba = (value << 8) | 255
        red = UInt8((rgba >> 24) & 255); green = UInt8((rgba >> 16) & 255)
        blue = UInt8((rgba >> 8) & 255); alpha = UInt8(rgba & 255)
    }
    @MainActor var color: NSColor {
        NSColor(srgbRed: Double(red) / 255, green: Double(green) / 255,
                blue: Double(blue) / 255, alpha: Double(alpha) / 255)
    }
}

struct NativeScriptPanelAppearance: Equatable, Sendable {
    let style: NativeScriptPanelStyle?
    let symbolName: String?
    let hexColor: NativeScriptPanelHexColor?
    let notes: [String]
    static func resolve(style rawStyle: String?, icon: String?, iconColor: String?,
                        symbolExists: (String) -> Bool) -> Self {
        if let style = rawStyle.flatMap(NativeScriptPanelStyle.init(rawValue:)) {
            let available = symbolExists(style.symbolName)
            return .init(style: style, symbolName: available ? style.symbolName : nil,
                         hexColor: nil, notes: available ? [] : ["樣式圖示無法使用；保留樣式文字與顏色"])
        }
        var notes: [String] = rawStyle == nil ? [] : ["無法識別樣式；使用原圖示或純文字"]
        let color = iconColor.flatMap(NativeScriptPanelHexColor.init)
        if iconColor != nil, color == nil { notes.append("圖示顏色不是有效 HEX；使用預設顏色") }
        guard let icon, !icon.isEmpty else {
            if iconColor != nil { notes.append("尚未設定圖示；以純文字顯示") }
            return .init(style: nil, symbolName: nil, hexColor: nil, notes: notes)
        }
        guard symbolExists(icon) else {
            notes.append("此 SF Symbol 圖示無法使用；以純文字顯示")
            return .init(style: nil, symbolName: nil, hexColor: nil, notes: notes)
        }
        return .init(style: nil, symbolName: icon, hexColor: color, notes: notes)
    }
    @MainActor var color: NSColor { style?.color ?? hexColor?.color ?? .secondaryLabelColor }
    @MainActor var image: NSImage? {
        guard let symbolName, let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: style?.label ?? symbolName)
        else { return nil }
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
            .applying(.init(paletteColors: [color]))
        let image = base.withSymbolConfiguration(config)
        image?.isTemplate = false
        return image
    }
}

enum NativeScriptPanelContentSource: String, Sendable {
    case lastSuccess, retainedSourceCache, initialPresentation, moduleStatic, none
    var label: String {
        switch self {
        case .lastSuccess: return "上次成功結果"
        case .retainedSourceCache: return "上次儲存內容"
        case .initialPresentation: return "初始設定（尚無成功更新）"
        case .moduleStatic: return "模組靜態內容"
        case .none: return "尚無內容"
        }
    }
}

/// Full plain text; only the menu's preview is clipped. Constructing this value never loads a panel.
struct NativeScriptPanelDetailSnapshot: Sendable {
    let scriptID: UUID
    let sourceID: NativeScriptPanelSourceID
    let sourceDescription: String
    let staticModuleID, staticVersionID: UUID?
    let title, content: String
    let source: NativeScriptPanelContentSource
    let style, icon, iconColor: String?
    let updatedAt, expiresAt: Date?
    let freshness: NativeScriptPanelFreshness?
    let status: String
    let isLoading, refreshEnabled: Bool
    init(state: NativeScriptPanelVisibleState, refreshEnabled: Bool) {
        scriptID = state.scriptID; sourceID = state.sourceID
        freshness = state.isStatic ? nil : state.freshness
        staticModuleID = state.staticConfiguration?.moduleID; staticVersionID = state.staticConfiguration?.versionID
        status = state.isStatic ? (state.staticReadUnconfirmed ? "靜態內容（先前內容；目前讀取未確認 UNKNOWN）" : "靜態內容") : Self.status(state)
        isLoading = state.isLoading; self.refreshEnabled = refreshEnabled && !state.isStatic
        if let configuration = state.staticConfiguration {
            let value = configuration.presentation
            title = value.title ?? value.name; content = value.content ?? ""; source = .moduleStatic
            sourceDescription = state.staticModuleName.map{"模組「"+$0+"」 · 面板「"+value.name+"」"} ?? "模組靜態面板 · "+value.name
            style = value.style; icon = value.icon; iconColor = value.iconColor; updatedAt = nil; expiresAt = nil
        } else if let value = state.retainedContent {
            title = value.title; content = value.content
            source = state.retainedSourceCache == value ? .retainedSourceCache : .lastSuccess
            sourceDescription = source.label
            style = value.style; icon = value.icon; iconColor = value.iconColor
            updatedAt = value.updatedAt; expiresAt = value.expiresAt
        } else if let value = state.initialPresentation {
            title = value.title ?? value.name; content = value.content ?? ""
            source = .initialPresentation; style = value.style; icon = value.icon; iconColor = value.iconColor
            sourceDescription = source.label
            updatedAt = nil; expiresAt = nil
        } else {
            title = ""; content = ""; source = .none; style = nil; icon = nil; iconColor = nil
            sourceDescription = source.label
            updatedAt = nil; expiresAt = nil
        }
    }
    @MainActor var appearance: NativeScriptPanelAppearance {
        .resolve(style: style, icon: icon, iconColor: iconColor,
                 symbolExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil })
    }
    static func status(_ state: NativeScriptPanelVisibleState) -> String {
        if let issue = state.loadIssue {
            switch issue {
            case .callbackFailed: return "刷新失敗（UNKNOWN）；保留上次內容"
            case .missingReceipt: return "UNKNOWN；未取得面板資料"
            case .duplicateReceipt: return "UNKNOWN；面板資料重複"
            case .incompleteReceipt: return "UNKNOWN；面板資料不完整"
            case .callbackCapacity: return "UNKNOWN；仍在等待先前刷新"
            case .superseded: return "UNKNOWN；先前刷新結果待確認"
            case .staleReceipt: return "UNKNOWN；回條早於已保留內容或同時刻資料衝突"
            }
        }
        switch state.freshness {
        case .neverSucceeded: return "尚無成功內容"
        case .fresh: return "內容有效"
        case .expired: return "內容已過期"
        case .failedRefresh: return "刷新失敗；保留上次內容"
        case .clockRollback: return "時鐘回退；保留上次內容"
        case .unknown: return "UNKNOWN；保留上次內容"
        }
    }
    static func format(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"; return formatter.string(from: date)
    }
}

@MainActor private final class NativeScriptPanelDetailModel: ObservableObject {
    @Published var snapshot: NativeScriptPanelDetailSnapshot
    init(_ snapshot: NativeScriptPanelDetailSnapshot) { self.snapshot = snapshot }
}

/// Lazily created by the explicit menu action. Updates and close never dispatch a load or a timer.
@MainActor final class NativeScriptPanelDetailController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var model: NativeScriptPanelDetailModel?
    private let refresh: @MainActor () -> Void
    private let closed: @MainActor () -> Void
    init(refresh: @escaping @MainActor () -> Void, closed: @escaping @MainActor () -> Void) {
        self.refresh = refresh; self.closed = closed; super.init()
    }
    func present(_ snapshot: NativeScriptPanelDetailSnapshot) {
        if window == nil {
            let model = NativeScriptPanelDetailModel(snapshot)
            let created = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 650),
                                   styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            created.title = "資訊面板 · 完整內容"; created.isReleasedWhenClosed = false
            created.minSize = NSSize(width: 460, height: 470); created.delegate = self
            created.identifier = .init("native-script-panel-detail")
            created.contentView = NSHostingView(rootView: NativeScriptPanelDetailView(model: model,
                refresh: refresh, close: { [weak self] in self?.close() }))
            created.center(); self.model = model; window = created
        }
        update(snapshot)
        // Only reached after the user's explicit "檢視完整內容" action; no activate or NSApp access.
        window?.makeKeyAndOrderFront(nil)
    }
    func update(_ snapshot: NativeScriptPanelDetailSnapshot) { model?.snapshot = snapshot }
    func close() { window?.close() }
    func windowWillClose(_ notification: Notification) {
        window?.delegate = nil; window = nil; model = nil; closed()
    }
}

@MainActor private struct NativeScriptPanelDetailView: View {
    @ObservedObject var model: NativeScriptPanelDetailModel
    let refresh, close: @MainActor () -> Void
    var body: some View {
        let value = model.snapshot, appearance = value.appearance
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let image = appearance.image { Image(nsImage: image) }
                Text(appearance.style?.label ?? "資訊面板").font(.headline).foregroundStyle(Color(nsColor: appearance.color))
                Spacer()
                if value.isLoading { ProgressView().controlSize(.small); Text("正在刷新…").font(.caption) }
            }
            Text(value.status).textSelection(.enabled)
            VStack(alignment: .leading, spacing: 4) {
                Text("來源：" + value.sourceDescription)
                if value.source != .moduleStatic {
                    Text("更新：" + (value.updatedAt.map(NativeScriptPanelDetailSnapshot.format) ?? "尚無成功更新"))
                    Text("到期：" + (value.expiresAt.map(NativeScriptPanelDetailSnapshot.format) ?? "來源未提供"))
                }
            }.font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            ForEach(appearance.notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            GroupBox("完整標題") {
                NativeScriptPanelReadonlyText(text: value.title, identifier: "native-script-panel-detail-title").frame(height: 92)
            }
            GroupBox("完整內容") {
                NativeScriptPanelReadonlyText(text: value.content, identifier: "native-script-panel-detail-content")
                    .frame(minHeight: 140, maxHeight: .infinity)
            }
            if value.style != nil || value.icon != nil || value.iconColor != nil {
                Text("樣式：\(value.style ?? "未設定") · 原圖示：\(value.icon ?? "未設定") · 原顏色：\(value.iconColor ?? "未設定")")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack {
                if value.source != .moduleStatic {
                    Button("立即刷新", action: refresh).disabled(!value.refreshEnabled)
                        .accessibilityIdentifier("native-script-panel-detail-refresh")
                } else { Text("請回來源模組修改內容").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("關閉", action: close).accessibilityIdentifier("native-script-panel-detail-close")
            }
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor private struct NativeScriptPanelReadonlyText: NSViewRepresentable {
    let text, identifier: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 100))
        view.isEditable = false; view.isSelectable = true; view.isRichText = false
        view.isAutomaticLinkDetectionEnabled = false
        view.font = .systemFont(ofSize: 13); view.textContainerInset = NSSize(width: 8, height: 8)
        view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.minSize = .zero; view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.autoresizingMask = [.width]; view.textContainer?.widthTracksTextView = true
        view.textContainer?.containerSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
        view.identifier = .init(identifier); view.setAccessibilityIdentifier(identifier)
        scroll.documentView = view; return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text { view.string = text }
    }
}
