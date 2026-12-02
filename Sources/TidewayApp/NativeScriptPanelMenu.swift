import AppKit
import TidewayNativeTransport

struct NativeScriptPanelMenuGroup {
    let scriptID: UUID
    let sourceID: NativeScriptPanelSourceID
    let title: String
    let rows: [String]
    let freshness: NativeScriptPanelFreshness
    let refreshEnabled: Bool
    let detail: NativeScriptPanelDetailSnapshot

    @MainActor static func make(state: NativeScriptPanelVisibleState, index: Int, refreshEnabled: Bool,
                                formatter: NativeScriptPanelMenu.Formatter) -> Self {
        let detail = NativeScriptPanelDetailSnapshot(state: state, refreshEnabled: refreshEnabled)
        let title = detail.title.isEmpty ? "資訊面板 \(index + 1)" : clipped(detail.title, length: 120)
        var rows = [state.isLoading ? "正在刷新…" : detail.status]
        if state.isLoading { rows.append(detail.status) }
        if let style = detail.style.flatMap(NativeScriptPanelStyle.init(rawValue:)) { rows.append("樣式：" + style.label) }
        rows.append("來源：" + detail.sourceDescription)
        let lines = detail.content.components(separatedBy: .newlines)
        rows += lines.prefix(64).map { clipped($0, length: 512) }
        if lines.count > 64 || lines.contains(where: { $0.count > 512 }) || detail.title != title {
            rows.append("此處為預覽；「檢視完整內容」可閱讀全文")
        }
        if let updatedAt = detail.updatedAt {
            rows.append("更新：" + formatter(updatedAt))
            rows.append("到期：" + (detail.expiresAt.map(formatter) ?? "來源未提供"))
        } else if detail.source == .initialPresentation {
            rows.append("初始內容；尚無成功更新")
        }
        return .init(scriptID: state.scriptID, sourceID: state.sourceID, title: title, rows: rows, freshness: state.freshness,
                     refreshEnabled: detail.refreshEnabled, detail: detail)
    }
    private static func clipped(_ value: String, length: Int) -> String {
        let singleLine = value.components(separatedBy: .newlines).joined(separator: " ")
        return singleLine.count > length ? String(singleLine.prefix(length)) + "…" : singleLine
    }
}

/// Opening/closing the menu retains the existing adapter semantics. Detail windows are click-only.
@MainActor final class NativeScriptPanelMenu: NSObject, NSMenuDelegate {
    typealias Formatter = @MainActor @Sendable (Date) -> String
    let menu: NSMenu
    private let adapter: NativeScriptPanelAdapter
    private let formatter: Formatter
    private var observer: UUID?
    private var details: [NativeScriptPanelSourceID: NativeScriptPanelDetailController] = [:]
    private(set) var groups: [NativeScriptPanelMenuGroup] = []
    init(adapter: NativeScriptPanelAdapter, formatter: @escaping Formatter = NativeScriptPanelMenu.defaultFormat) {
        self.adapter = adapter; self.formatter = formatter; menu = NSMenu(title: "資訊面板")
        super.init()
        menu.autoenablesItems = false; menu.delegate = self
        observer = adapter.observeChanges { [weak self] in self?.rebuild() }
        rebuild()
    }
    private static func defaultFormat(_ date: Date) -> String { NativeScriptPanelDetailSnapshot.format(date) }
    private func rebuild() {
        groups = adapter.states.enumerated().map { index, state in
            .make(state: state, index: index, refreshEnabled: !adapter.isShutdown, formatter: formatter)
        }
        for (id, controller) in Array(details) {
            if let group = groups.first(where: { $0.sourceID == id }) { controller.update(group.detail) }
            else { controller.close() }
        }
        menu.removeAllItems()
        if groups.isEmpty {
            let text = adapter.isLoadingStaticSources ? "正在讀取靜態面板…" : adapter.staticSourceIssue ?? "未啟用資訊面板"
            let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
            item.isEnabled = false; menu.addItem(item); return
        }
        if let issue = adapter.staticSourceIssue {
            let item = NSMenuItem(title: issue, action: nil, keyEquivalent: ""); item.isEnabled = false; menu.addItem(item)
        }
        for group in groups {
            let item = NSMenuItem(title: group.title, action: nil, keyEquivalent: "")
            let appearance = group.detail.appearance
            item.image = appearance.image
            let child = NSMenu(title: group.title); child.autoenablesItems = false
            for note in appearance.notes {
                let value = NSMenuItem(title: note, action: nil, keyEquivalent: "")
                value.isEnabled = false; child.addItem(value)
            }
            for row in group.rows {
                let value = NSMenuItem(title: row, action: nil, keyEquivalent: "")
                value.isEnabled = false; child.addItem(value)
            }
            child.addItem(.separator())
            let full = NSMenuItem(title: "檢視完整內容", action: #selector(showDetail(_:)), keyEquivalent: "")
            full.target = self; full.representedObject = group.sourceID; full.isEnabled = !adapter.isShutdown
            full.identifier = .init("native-script-panel-full-content")
            child.addItem(full)
            if group.detail.source != .moduleStatic {
                let refresh = NSMenuItem(title: "立即刷新", action: #selector(refreshPanel(_:)), keyEquivalent: "")
                refresh.target = self; refresh.representedObject = group.sourceID; refresh.isEnabled = group.refreshEnabled
                child.addItem(refresh)
            }
            item.submenu = child; menu.addItem(item)
        }
    }
    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }; adapter.menuOpened()
    }
    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }; adapter.menuClosed()
    }
    @objc func refreshPanel(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? NativeScriptPanelSourceID else { return }; adapter.refresh(id)
    }
    @objc func showDetail(_ sender: NSMenuItem) {
        guard !adapter.isShutdown, let id = sender.representedObject as? NativeScriptPanelSourceID,
              let group = groups.first(where: { $0.sourceID == id }) else { return }
        let controller: NativeScriptPanelDetailController
        if let existing = details[id] { controller = existing }
        else {
            controller = NativeScriptPanelDetailController(refresh: { [weak self] in self?.adapter.refresh(id) },
                closed: { [weak self] in self?.details.removeValue(forKey: id) })
            details[id] = controller
        }
        controller.present(group.detail)
    }
    func detach() {
        menu.delegate = nil
        if let observer { adapter.removeObserver(observer); self.observer = nil }
        for controller in Array(details.values) { controller.close() }
        details.removeAll()
        adapter.menuClosed()
    }
}
