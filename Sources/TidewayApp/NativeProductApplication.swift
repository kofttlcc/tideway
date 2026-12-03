import AppKit
import Combine
import SwiftUI
import Darwin
import TidewayNativeTransport
import TidewayNativeUI

enum TidewayAboutInfo {
    static let fallbackShortVersion = "21.0"
    static let fallbackBuildVersion = "20261202"

    static func options(infoDictionary: [String: Any]? = Bundle.main.infoDictionary) -> [NSApplication.AboutPanelOptionKey: Any] {
        let shortVersion = (infoDictionary?["CFBundleShortVersionString"] as? String)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 } ?? fallbackShortVersion
        let buildVersion = (infoDictionary?["CFBundleVersion"] as? String)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 } ?? fallbackBuildVersion
        return [
            .applicationName: "汐流（Tideway）",
            .applicationVersion: shortVersion,
            .version: buildVersion,
            .credits: NSAttributedString(string: "Tideway · macOS 原生全流量代理客戶端。"),
        ]
    }
}

@MainActor enum NativeProductApplication {
    static func run() {
        if CommandLine.arguments.contains("--probe-tun-status") {
            runReadOnlyTUNStatusProbe()
            return
        }
        LegacyBrandMigration.migrateIfNeeded()
        let dataRoot = NativeProductEnvironment.dataRoot
        let launchedByAgent = TidewaySingleInstanceGate.isLaunchedByAgent()
        let gateResult = TidewaySingleInstanceGate.shared.acquireOrStandby(
            dataRoot: dataRoot,
            launchedByAgent: launchedByAgent,
            preferencesLoader: {
                TidewayGuardianStore(dataRoot: dataRoot).loadPreferences()
            }
        )
        if gateResult == .exitedCleanly {
            Darwin.exit(0)
        }

        let app = NSApplication.shared
        do { try NativeProductNotificationBridge.shared.install() }
        catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); return }
        app.setActivationPolicy(.regular)
        let coordinator = NativeProductCoordinator(dataRoot: dataRoot, launchedByAgent: launchedByAgent)
        app.delegate = coordinator
        withExtendedLifetime(coordinator) { app.run() }
    }

    private static func runReadOnlyTUNStatusProbe() {
        let contentsURL = Bundle.main.bundleURL.appendingPathComponent("Contents")
        Task.detached(priority: .userInitiated) {
            do {
                let client = try NativeRuntimeClient(contents: contentsURL)
                defer { client.disconnect() }
                let hello = try await client.hello()
                let status = try await client.tunStatus()
                let summary: [String: Any] = [
                    "ok": status.successful,
                    "helloStage": hello.stage,
                    "stage": status.stage,
                    "code": status.code ?? "",
                    "message": status.message ?? "",
                    "tunStage": status.tun?.stage ?? "",
                    "tunJoined": status.tun?.joined ?? false,
                ]
                if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]),
                   let text = String(data: data, encoding: .utf8) {
                    FileHandle.standardOutput.write(Data((text + "\n").utf8))
                }
                Darwin.exit(status.successful ? 0 : 1)
            } catch {
                let text = "probe_error: \(error)\n"
                FileHandle.standardError.write(Data(text.utf8))
                Darwin.exit(2)
            }
        }
        dispatchMain()
    }
}

@MainActor final class NativeProductCoordinator: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate, NSMenuItemValidation {
    let workspace: NativeAppWorkspace
    private let launchedByAgent: Bool
    private(set) var window: NSWindow!
    private var authorizedWindowClose = false
    private var ordinaryQuitInProgress = false
    private var systemPowerOffInProgress = false
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu(title: "汐流狀態列")
    private lazy var statusPanelMenu = NativeScriptPanelMenu(adapter: workspace.scripts.panelAdapter)
    struct StatusItemTitleState: Equatable {
        let isRunning: Bool
        let showSpeed: Bool
        let upSpeed: UInt64
        let downSpeed: UInt64
        let phasePrefix: String
    }

    private var cancellables: Set<AnyCancellable> = []
    private var reopenDistributedObserver: NSObjectProtocol?
    private var powerOffObserver: NSObjectProtocol?
    private var lastRenderedStatusText: String?
    private var lastRenderedStatusUsedSpeedFont: Bool?
    private var lastAppliedStatusState: StatusItemTitleState?
    private var statusItemUpdateScheduled: Bool = false
    private var mainWindowHostingView: NSHostingView<NativeProductRoot>?
    private var isInMenuBarStandby: Bool = false

    var isMainWindowContentAttached: Bool {
        mainWindowHostingView != nil && window?.contentView === mainWindowHostingView
    }

    var isInMenuBarStandbyForTesting: Bool {
        isInMenuBarStandby
    }

    var lastAppliedStatusStateForTesting: StatusItemTitleState? {
        lastAppliedStatusState
    }

    init(dataRoot: URL, launchedByAgent: Bool = false) {
        self.workspace = NativeAppWorkspace(dataRoot: dataRoot)
        self.launchedByAgent = launchedByAgent
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = TidewayBrandAssets.appIconImage
        installLifecycleObservers()
        installMenus()
        installStatusItem()
        bindStatusItemUpdates()
        prepareMainWindow(presentWindow: true)
        let startedByAgent = launchedByAgent
        Task {
            await workspace.start()
            _ = workspace.tideway.networkAwareness
            await workspace.tideway.prewarmStartupReadiness()
            await workspace.tideway.watchdog.handleAppDidFinishLaunching(launchedByAgent: startedByAgent)
            await workspace.tideway.ensureObservationConnectedIfNeeded()
        }
    }

    func prepareMainWindow(presentWindow: Bool) {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 900)
        let contentSize = NSSize(width: min(1220, max(1, screen.width - 24)), height: min(840, max(1, screen.height - 48)))
        let createdWindow = NSWindow(contentRect: NSRect(origin: .zero, size: contentSize), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        createdWindow.title = "汐流"
        createdWindow.minSize = NSSize(width: min(980, contentSize.width), height: min(660, contentSize.height))
        createdWindow.isReleasedWhenClosed = false
        createdWindow.delegate = self
        createdWindow.setFrameOrigin(NSPoint(x: screen.midX - createdWindow.frame.width / 2, y: screen.midY - createdWindow.frame.height / 2))
        window = createdWindow
        workspace.window = createdWindow
        if launchedByAgent {
            isInMenuBarStandby = true
            let keepStatus = workspace.tideway.showSpeedInMenuBar
            Task { @MainActor [weak self] in
                guard let self, self.isInMenuBarStandby else { return }
                await self.workspace.runtime.observation.setStandbyMode(true, keepStatusStream: keepStatus)
            }
        } else {
            attachMainWindowContentIfNeeded()
            if presentWindow {
                createdWindow.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    private func installLifecycleObservers() {
        reopenDistributedObserver = DistributedNotificationCenter.default().addObserver(
            forName: TidewaySingleInstanceGate.reopenWindowNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.openMainWindow()
            }
        }
        powerOffObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.systemPowerOffInProgress = true
            }
        }
    }

    private func removeLifecycleObservers() {
        if let observer = reopenDistributedObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            reopenDistributedObserver = nil
        }
        if let observer = powerOffObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            powerOffObserver = nil
        }
    }

    private func installMenus() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(); let menu = NSMenu(title: title); item.submenu = menu; main.addItem(item); return menu
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ menu: NSMenu, _ id: String) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key); item.target = self; item.identifier = NSUserInterfaceItemIdentifier(id); menu.addItem(item)
        }
        let app = submenu("汐流")
        item("關於汐流", #selector(about), "", app, "native-menu-about")
        app.addItem(.separator())
        item("設定…", #selector(openSettings), ",", app, "native-menu-settings")
        app.addItem(.separator())
        item("結束汐流", #selector(quit), "q", app, "native-menu-quit")

        let file = submenu("檔案")
        item("新建設定", #selector(newDocument), "n", file, "native-menu-new")
        item("匯入設定副本…", #selector(importCopy), "o", file, "native-menu-import")
        item("保存設定", #selector(save), "s", file, "native-menu-save")
        item("重開已保存版本", #selector(reopen), "r", file, "native-menu-reopen")
        file.addItem(.separator())
        item("關閉視窗", #selector(closeWindow), "w", file, "native-menu-close")

        let edit = submenu("編輯")
        for (title, action, key) in [("復原", Selector(("undo:")), "z"), ("剪下", #selector(NSText.cut(_:)), "x"), ("拷貝", #selector(NSText.copy(_:)), "c"), ("貼上", #selector(NSText.paste(_:)), "v"), ("全選", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(NSMenuItem(title: title, action: action, keyEquivalent: key))
        }

        let view = submenu("顯示")
        for (index, tab) in TidewayMainTab.allCases.enumerated() {
            let key = index < 9 ? String(index + 1) : ""
            let entry = NSMenuItem(title: tab.title, action: #selector(showTidewayTab(_:)), keyEquivalent: key)
            entry.target = self
            entry.representedObject = tab.rawValue
            entry.identifier = .init("native-menu-tab-" + tab.rawValue)
            view.addItem(entry)
        }
        view.addItem(.separator())
        let textEditorItem = NSMenuItem(title: "JSONC 文字模式編輯器", action: #selector(toggleTextEditor), keyEquivalent: "e")
        textEditorItem.keyEquivalentModifierMask = [.command, .shift]
        textEditorItem.target = self
        textEditorItem.identifier = .init("native-menu-text-editor")
        view.addItem(textEditorItem)
        view.addItem(.separator())
        let panels = NSMenuItem(title: "資訊面板", action: nil, keyEquivalent: "")
        panels.identifier = .init("native-menu-script-panels")
        panels.submenu = workspace.scripts.panelMenu.menu
        view.addItem(panels)
        NSApp.mainMenu = main
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.title = "汐流"
            button.image = TidewayBrandAssets.menuBarTemplateImage()
            button.imagePosition = .imageLeading
            button.identifier = NSUserInterfaceItemIdentifier("native-status-item")
            button.setAccessibilityIdentifier("native-status-item")
        }
        statusMenu.autoenablesItems = false
        statusMenu.delegate = self
        rebuildStatusMenu()
        item.menu = statusMenu
        statusItem = item
        updateStatusItemTitle()
    }

    private func currentStatusItemState() -> StatusItemTitleState {
        let tideway = workspace.tideway
        let phase = tideway.watchdog.phase
        let phasePrefix: String
        if phase.isDegraded {
            phasePrefix = "⚠ "
        } else if phase.isRecovering {
            phasePrefix = "↻ "
        } else {
            phasePrefix = ""
        }
        let running = tideway.isEngineRunning
        let showSpeed = running && tideway.showSpeedInMenuBar
        return StatusItemTitleState(
            isRunning: running,
            showSpeed: showSpeed,
            upSpeed: showSpeed ? tideway.telemetry.currentUpSpeed : 0,
            downSpeed: showSpeed ? tideway.telemetry.currentDownSpeed : 0,
            phasePrefix: phasePrefix
        )
    }

    func bindStatusItemUpdates() {
        let tideway = workspace.tideway
        let telemetry = tideway.telemetry
        let runtime = workspace.runtime

        Publishers.MergeMany([
            telemetry.$currentUpSpeed.map { _ in () }.eraseToAnyPublisher(),
            telemetry.$currentDownSpeed.map { _ in () }.eraseToAnyPublisher(),
            tideway.$showSpeedInMenuBar.map { _ in () }.eraseToAnyPublisher(),
            tideway.watchdog.$phase.map { _ in () }.eraseToAnyPublisher(),
            runtime.$receipt.map { _ in () }.eraseToAnyPublisher()
        ])
        .sink { [weak self] _ in
            self?.scheduleStatusItemTitleUpdate()
        }
        .store(in: &cancellables)

        tideway.$showSpeedInMenuBar
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] showSpeed in
                guard let self, self.isInMenuBarStandby else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.isInMenuBarStandby else { return }
                    await self.workspace.runtime.observation.setStandbyMode(true, keepStatusStream: showSpeed)
                }
            }
            .store(in: &cancellables)
    }

    private func scheduleStatusItemTitleUpdate() {
        guard !statusItemUpdateScheduled else { return }
        statusItemUpdateScheduled = true
        // @Published emits on willSet (before the new property value is committed).
        // Coalescing onto the next MainActor turn guarantees currentStatusItemState()
        // reads the committed values and collapses multi-property bursts into one redraw.
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.statusItemUpdateScheduled = false
            let state = self.currentStatusItemState()
            guard state != self.lastAppliedStatusState else { return }
            self.lastAppliedStatusState = state
            self.applyStatusItemTitle(state)
        }
    }

    private func updateStatusItemTitle() {
        let state = currentStatusItemState()
        lastAppliedStatusState = state
        applyStatusItemTitle(state)
    }

    private func applyStatusItemTitle(_ state: StatusItemTitleState) {
        guard let button = statusItem?.button else { return }
        if state.showSpeed {
            let speedText = TidewayFormatters.compactMenuBarSpeed(up: state.upSpeed, down: state.downSpeed)
            let rendered = " " + state.phasePrefix + speedText
            guard lastRenderedStatusText != rendered || lastRenderedStatusUsedSpeedFont != true else { return }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            ]
            button.attributedTitle = NSAttributedString(string: rendered, attributes: attrs)
            lastRenderedStatusText = rendered
            lastRenderedStatusUsedSpeedFont = true
        } else {
            let rendered = state.phasePrefix + "汐流"
            guard lastRenderedStatusText != rendered || lastRenderedStatusUsedSpeedFont != false else { return }
            button.font = NSFont.menuBarFont(ofSize: 0)
            button.title = rendered
            lastRenderedStatusText = rendered
            lastRenderedStatusUsedSpeedFont = false
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        statusMenu.removeAllItems()
        let tideway = workspace.tideway
        let obs = workspace.runtime.observation

        let stateLabel: String
        if tideway.isCheckingOrApplying {
            stateLabel = "正在同步設定…"
        } else if tideway.isEngineRunning {
            stateLabel = "運行中 · \(tideway.currentProfileName)"
        } else {
            stateLabel = "已停止 · \(tideway.currentProfileName)"
        }
        let statusEntry = NSMenuItem(title: "狀態：\(stateLabel)", action: nil, keyEquivalent: "")
        statusEntry.isEnabled = false
        statusEntry.identifier = .init("native-status-runtime")
        statusMenu.addItem(statusEntry)

        let watchdog = tideway.watchdog
        let watchdogEntry = NSMenuItem(title: "守護狀態：\(watchdog.phase.displayTitle)", action: nil, keyEquivalent: "")
        watchdogEntry.isEnabled = false
        watchdogEntry.identifier = .init("native-status-watchdog-state")
        statusMenu.addItem(watchdogEntry)

        if tideway.networkAwareness.state.enabled || watchdog.isTUNPausedByNetworkAwareness {
            let awarenessLabel: String
            if watchdog.isTUNPausedByNetworkAwareness {
                awarenessLabel = "網路感知：已依環境規則暫停 TUN"
            } else if let triggered = tideway.networkAwareness.lastTriggeredRuleName {
                awarenessLabel = "網路感知：監控中（最近：\(triggered)）"
            } else {
                awarenessLabel = "網路感知：監控中"
            }
            let awarenessEntry = NSMenuItem(title: awarenessLabel, action: nil, keyEquivalent: "")
            awarenessEntry.isEnabled = false
            awarenessEntry.identifier = .init("native-status-network-awareness")
            statusMenu.addItem(awarenessEntry)
        }

        if tideway.isEngineRunning {
            let speedEntry = NSMenuItem(
                title: "即時速率：↑ \(TidewayFormatters.speed(tideway.currentUpSpeed))   ↓ \(TidewayFormatters.speed(tideway.currentDownSpeed))",
                action: nil,
                keyEquivalent: ""
            )
            speedEntry.isEnabled = false
            speedEntry.identifier = .init("native-status-speed")
            statusMenu.addItem(speedEntry)
        }

        let openItem = NSMenuItem(title: "開啟主視窗", action: #selector(openMainWindow), keyEquivalent: "")
        openItem.target = self
        openItem.identifier = .init("native-status-open-window")
        statusMenu.addItem(openItem)

        let profileParent = NSMenuItem(title: "切換設定檔", action: nil, keyEquivalent: "")
        profileParent.identifier = .init("native-status-profiles")
        let profileSubmenu = NSMenu(title: "切換設定檔")
        profileSubmenu.autoenablesItems = false
        if workspace.documents.isEmpty {
            let emptyItem = NSMenuItem(title: "尚無已保存設定檔", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            profileSubmenu.addItem(emptyItem)
        } else {
            for doc in workspace.documents {
                let docItem = NSMenuItem(title: doc.name, action: #selector(selectStatusProfile(_:)), keyEquivalent: "")
                docItem.target = self
                docItem.representedObject = doc.id.uuidString
                docItem.state = (doc.id == workspace.activeDocument?.id) ? .on : .off
                docItem.isEnabled = !tideway.isCheckingOrApplying && !workspace.busy
                docItem.identifier = .init("native-status-profile-\(doc.id.uuidString)")
                profileSubmenu.addItem(docItem)
            }
        }
        profileParent.submenu = profileSubmenu
        statusMenu.addItem(profileParent)

        let hasTerminalProxy = tideway.currentTerminalProxyCommand() != nil
        let copyProxyTitle = hasTerminalProxy ? "複製終端機代理指令" : "複製終端機代理指令（無本機代理埠）"
        let copyProxyItem = NSMenuItem(title: copyProxyTitle, action: #selector(copyTerminalProxyCommand), keyEquivalent: "")
        copyProxyItem.target = self
        copyProxyItem.isEnabled = hasTerminalProxy
        copyProxyItem.identifier = .init("native-status-copy-terminal-proxy")
        statusMenu.addItem(copyProxyItem)

        statusMenu.addItem(.separator())

        let sysProxyItem = NSMenuItem(title: "設為系統代理", action: #selector(toggleStatusSystemProxy), keyEquivalent: "")
        sysProxyItem.target = self
        sysProxyItem.state = tideway.projection.networkDNS.systemProxyEnabled ? .on : .off
        sysProxyItem.isEnabled = !tideway.isCheckingOrApplying && workspace.editor.snapshot != nil
        sysProxyItem.identifier = .init("native-status-system-proxy")
        statusMenu.addItem(sysProxyItem)

        let tunItem = NSMenuItem(title: "增強模式 (TUN)", action: #selector(toggleStatusTUN), keyEquivalent: "")
        tunItem.target = self
        tunItem.state = tideway.projection.networkDNS.enhancedTUNEnabled ? .on : .off
        tunItem.isEnabled = !tideway.isCheckingOrApplying && workspace.editor.snapshot != nil
        tunItem.identifier = .init("native-status-tun")
        statusMenu.addItem(tunItem)

        let alwaysOnItem = NSMenuItem(title: "始終開啟代理", action: #selector(toggleStatusAlwaysOnProxy), keyEquivalent: "")
        alwaysOnItem.target = self
        alwaysOnItem.state = watchdog.preferences.alwaysOnProxy ? .on : .off
        alwaysOnItem.identifier = .init("native-status-always-on")
        statusMenu.addItem(alwaysOnItem)

        let repairNowItem = NSMenuItem(title: "立即檢查並修復 TUN", action: #selector(runStatusWatchdogCheckAndRepair), keyEquivalent: "")
        repairNowItem.target = self
        repairNowItem.isEnabled = !tideway.isCheckingOrApplying
        repairNowItem.identifier = .init("native-status-watchdog-repair")
        statusMenu.addItem(repairNowItem)

        statusMenu.addItem(.separator())
        let modeHeader = NSMenuItem(title: "出站模式", action: nil, keyEquivalent: "")
        modeHeader.isEnabled = false
        statusMenu.addItem(modeHeader)
        let activeMode = tideway.outboundMode
        for (title, canonical) in [("直接連線 (Direct)", "Direct"), ("規則判定 (Rule)", "Rule"), ("全域代理 (Global)", "Global")] {
            let entry = NSMenuItem(title: title, action: #selector(selectStatusMode(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = canonical
            entry.isEnabled = !tideway.isCheckingOrApplying && workspace.editor.snapshot != nil
            if activeMode.caseInsensitiveCompare(canonical) == .orderedSame {
                entry.state = .on
            }
            entry.identifier = .init("native-status-mode-" + canonical.lowercased())
            statusMenu.addItem(entry)
        }

        let configGroups = tideway.projection.policyGroups
        if !configGroups.isEmpty || !obs.groups.isEmpty {
            statusMenu.addItem(.separator())
            let groupHeader = NSMenuItem(title: "策略組", action: nil, keyEquivalent: "")
            groupHeader.isEnabled = false
            statusMenu.addItem(groupHeader)

            if !configGroups.isEmpty {
                for group in configGroups {
                    let liveGroup = obs.groups.first { $0.tag == group.tag }
                    let liveSelected = liveGroup.flatMap { $0.selected.isEmpty ? nil : $0.selected }
                    let defaultSelected = group.defaultMember.flatMap { $0.isEmpty ? nil : $0 }
                    let activeMember = group.kind == .selector
                        ? (defaultSelected ?? liveSelected)
                        : (liveSelected ?? defaultSelected)
                    let members = group.members.map { member in
                        (tag: member, liveItem: liveGroup?.items.first { $0.tag == member })
                    }
                    statusMenu.addItem(
                        buildStatusPolicyGroupMenuItem(
                            groupTag: group.tag,
                            activeMember: activeMember,
                            members: members
                        )
                    )
                }
            } else {
                for liveGroup in obs.groups {
                    let activeMember = liveGroup.selected.isEmpty ? nil : liveGroup.selected
                    let members = liveGroup.items.map { item in
                        (tag: item.tag, liveItem: Optional(item))
                    }
                    statusMenu.addItem(
                        buildStatusPolicyGroupMenuItem(
                            groupTag: liveGroup.tag,
                            activeMember: activeMember,
                            members: members
                        )
                    )
                }
            }
        }

        statusMenu.addItem(.separator())
        let engineTitle = tideway.isEngineRunning ? "停止核心" : "啟動核心"
        let engineItem = NSMenuItem(title: engineTitle, action: #selector(toggleStatusEngine), keyEquivalent: "")
        engineItem.target = self
        engineItem.isEnabled = !tideway.isCheckingOrApplying && (tideway.isEngineRunning || workspace.editor.snapshot != nil)
        engineItem.identifier = .init("native-status-engine-toggle")
        statusMenu.addItem(engineItem)

        let speedToggleItem = NSMenuItem(title: "在狀態列顯示網速", action: #selector(toggleStatusSpeedDisplay), keyEquivalent: "")
        speedToggleItem.target = self
        speedToggleItem.state = tideway.showSpeedInMenuBar ? .on : .off
        speedToggleItem.identifier = .init("native-status-speed-toggle")
        statusMenu.addItem(speedToggleItem)

        statusMenu.addItem(.separator())
        let panels = NSMenuItem(title: "資訊面板", action: nil, keyEquivalent: "")
        panels.identifier = .init("native-status-panels")
        panels.submenu = statusPanelMenu.menu
        statusMenu.addItem(panels)

        statusMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "設定…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.identifier = .init("native-status-settings")
        statusMenu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "結束汐流", action: #selector(quit), keyEquivalent: "")
        quitItem.target = self
        quitItem.identifier = .init("native-status-quit")
        statusMenu.addItem(quitItem)
    }

    func attachMainWindowContentIfNeeded() {
        guard let window else { return }
        if let existing = mainWindowHostingView, window.contentView === existing {
            return
        }
        let hosting = NSHostingView(rootView: NativeProductRoot(workspace: workspace))
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: window.contentRect(forFrameRect: window.frame).size)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
        mainWindowHostingView = hosting
    }

    func enterMenuBarStandby() {
        isInMenuBarStandby = true
        workspace.tideway.flushTrafficStats()
        if let window {
            window.orderOut(nil)
            mainWindowHostingView = nil
            let contentSize = window.contentRect(forFrameRect: window.frame).size
            window.contentView = NSView(frame: NSRect(origin: .zero, size: contentSize))
        }
        let keepStatus = workspace.tideway.showSpeedInMenuBar
        Task { @MainActor [weak self] in
            guard let self, self.isInMenuBarStandby else { return }
            await self.workspace.runtime.observation.setStandbyMode(true, keepStatusStream: keepStatus)
        }
    }

    func exitMenuBarStandby() {
        let wasStandby = isInMenuBarStandby
        isInMenuBarStandby = false
        attachMainWindowContentIfNeeded()
        if wasStandby {
            Task { @MainActor [weak self] in
                guard let self, !self.isInMenuBarStandby else { return }
                await self.workspace.runtime.observation.setStandbyMode(false, keepStatusStream: true)
            }
        }
    }

    @objc func openMainWindow() {
        exitMenuBarStandby()
        workspace.resumeWindow()
        guard let window else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func openSettings() {
        openMainWindow()
        workspace.tideway.openSettings()
    }

    @objc private func selectStatusProfile(_ sender: NSMenuItem) {
        guard let rawID = sender.representedObject as? String,
              let targetID = UUID(uuidString: rawID),
              let doc = workspace.documents.first(where: { $0.id == targetID }) else {
            return
        }
        Task {
            _ = await self.workspace.tideway.switchProfile(doc, applyIfRunning: true, automated: false)
        }
    }

    @objc private func copyTerminalProxyCommand() {
        _ = workspace.tideway.copyTerminalProxyCommandToPasteboard()
    }

    @objc func toggleStatusSystemProxy() {
        let nextValue = !workspace.tideway.projection.networkDNS.systemProxyEnabled
        Task { await self.workspace.tideway.setSystemProxy(nextValue) }
    }

    @objc func toggleStatusTUN() {
        let nextValue = !workspace.tideway.projection.networkDNS.enhancedTUNEnabled
        Task {
            await self.workspace.tideway.setEnhancedTUN(nextValue)
            if self.workspace.tideway.showTUNInstallSheet {
                self.openMainWindow()
            }
        }
    }

    @objc private func selectStatusMode(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String else { return }
        Task { await self.workspace.tideway.setOutboundMode(mode) }
    }

    private func buildStatusPolicyGroupMenuItem(
        groupTag: String,
        activeMember: String?,
        members: [(tag: String, liveItem: NativeAPIGroupItem?)]
    ) -> NSMenuItem {
        let tideway = workspace.tideway
        let groupTitle = activeMember.flatMap { $0.isEmpty ? nil : "\(groupTag)  (\($0))" } ?? groupTag
        let parentItem = NSMenuItem(title: groupTitle, action: nil, keyEquivalent: "")
        parentItem.identifier = NSUserInterfaceItemIdentifier("native-status-group-\(groupTag)")

        let submenu = NSMenu(title: groupTag)
        submenu.autoenablesItems = false

        let isTestingThisGroup = tideway.isTestingGroup(groupTag)
        let testTitle = isTestingThisGroup ? "⚡ 正在測試此組延遲…" : "⚡ 測試此組延遲"
        let testItem = NSMenuItem(
            title: testTitle,
            action: #selector(testStatusPolicyGroup(_:)),
            keyEquivalent: ""
        )
        testItem.target = self
        testItem.representedObject = groupTag
        testItem.isEnabled = tideway.isEngineRunning && !tideway.isCheckingOrApplying && !workspace.busy && !isTestingThisGroup
        testItem.identifier = NSUserInterfaceItemIdentifier("native-status-group-test-\(groupTag)")
        submenu.addItem(testItem)
        submenu.addItem(.separator())

        for entry in members {
            let delaySuffix = TidewayConnectivityDisplay.menuBarDelaySuffix(
                result: tideway.nodeTestResults[entry.tag],
                liveItem: entry.liveItem
            )
            let memberItem = NSMenuItem(
                title: entry.tag + delaySuffix,
                action: #selector(selectStatusPolicyNode(_:)),
                keyEquivalent: ""
            )
            memberItem.target = self
            memberItem.representedObject = [groupTag, entry.tag]
            memberItem.state = (activeMember.map { !$0.isEmpty && $0 == entry.tag } ?? false) ? .on : .off
            memberItem.isEnabled = !tideway.isCheckingOrApplying
            submenu.addItem(memberItem)
        }

        parentItem.submenu = submenu
        return parentItem
    }

    @objc private func selectStatusPolicyNode(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2 else { return }
        let groupTag = pair[0]
        let memberTag = pair[1]
        Task { await self.workspace.tideway.selectNodeInGroup(groupTag: groupTag, memberTag: memberTag) }
    }

    @objc private func testStatusPolicyGroup(_ sender: NSMenuItem) {
        guard let groupTag = sender.representedObject as? String else { return }
        Task { await self.workspace.tideway.testPolicyGroup(groupTag) }
    }

    @objc private func toggleStatusEngine() {
        Task { await self.workspace.tideway.toggleEngine() }
    }

    @objc private func toggleStatusSpeedDisplay() {
        workspace.tideway.showSpeedInMenuBar.toggle()
        updateStatusItemTitle()
    }

    @objc private func toggleStatusAlwaysOnProxy() {
        let next = !workspace.tideway.watchdog.preferences.alwaysOnProxy
        _ = workspace.tideway.watchdog.setAlwaysOnProxy(next)
        updateStatusItemTitle()
    }

    @objc private func runStatusWatchdogCheckAndRepair() {
        Task {
            await self.workspace.tideway.watchdog.runManualHealthCheckAndRepair()
        }
    }

    @objc func newDocument() { workspace.record("menu new"); workspace.newDocument() }
    @objc func importCopy() { workspace.record("menu import"); workspace.importCopy() }
    @objc func save() { workspace.record("menu save"); workspace.perform { try await self.workspace.save() } }
    @objc func reopen() { workspace.record("menu reopen"); workspace.reopen() }
    @objc func closeWindow() { workspace.record("menu close"); window.performClose(nil) }
    @objc func quit() { workspace.record("menu quit"); NSApp.terminate(nil) }

    @objc func showTidewayTab(_ item: NSMenuItem) {
        guard let value = item.representedObject as? String, let tab = TidewayMainTab(rawValue: value) else { return }
        workspace.tideway.selectedTab = tab
        if window != nil && !window.isVisible {
            openMainWindow()
        }
    }

    @objc func toggleTextEditor() {
        if workspace.tideway.textEditorMode != nil {
            workspace.tideway.textEditorMode = nil
        } else {
            workspace.tideway.openDocumentTextEditor()
            if window != nil && !window.isVisible {
                openMainWindow()
            }
        }
    }

    @objc private func about() {
        NSApp.orderFrontStandardAboutPanel(options: TidewayAboutInfo.options())
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(save) { return !workspace.busy && workspace.editor.snapshot != nil && !workspace.editor.saving }
        if item.action == #selector(reopen) { return !workspace.busy && workspace.documents.contains { $0.id == workspace.activeDocument?.id } }
        if item.action == #selector(showTidewayTab(_:)) {
            if let value = item.representedObject as? String, let tab = TidewayMainTab(rawValue: value) {
                item.state = (workspace.tideway.selectedTab == tab) ? .on : .off
            }
            return true
        }
        if item.action == #selector(toggleTextEditor) {
            item.state = workspace.tideway.textEditorMode == .document ? .on : .off
            return true
        }
        if [#selector(newDocument), #selector(importCopy)].contains(item.action) { return !workspace.busy }
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if authorizedWindowClose { return true }
        workspace.record("window close requested")
        workspace.logbook.lifecycle(.windowClose)
        if workspace.tideway.watchdog.keepsWorkspaceAliveWhenWindowCloses {
            enterMenuBarStandby()
            return false
        }
        Task {
            await self.workspace.cancelActiveWorkForClose()
            self.workspace.leave("關閉視窗") { allowed in
                guard allowed else { return }
                Task {
                    self.workspace.tideway.flushTrafficStats()
                    await self.workspace.runtime.observation.close()
                    _ = await self.workspace.logbook.flushAndJoin()
                    self.authorizedWindowClose = true
                    self.window?.close()
                    self.authorizedWindowClose = false
                }
            }
        }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !ordinaryQuitInProgress else { return .terminateLater }
        if workspace.tideway.watchdog.preferences.alwaysOnProxy && !systemPowerOffInProgress {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "確認結束汐流？"
            alert.informativeText = "目前『始終開啟代理』已開啟，結束汐流將同時停止代理核心並暫停自動守護。確定要結束嗎？"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "確定結束")
            guard alert.runModal() == .alertSecondButtonReturn else {
                return .terminateCancel
            }
        }
        ordinaryQuitInProgress = true
        workspace.record("application quit requested")
        workspace.logbook.lifecycle(.applicationQuit)
        let isSystemPowerOff = systemPowerOffInProgress
        Task {
            await self.workspace.cancelActiveWorkForClose()
            let allowed: Bool
            if isSystemPowerOff {
                allowed = true
            } else {
                allowed = await withCheckedContinuation { continuation in
                    self.workspace.leave("結束汐流") { continuation.resume(returning: $0) }
                }
            }
            guard allowed else {
                self.ordinaryQuitInProgress = false
                sender.reply(toApplicationShouldTerminate: false)
                return
            }
            TidewaySingleInstanceGate.markIntentionalQuit(dataRoot: self.workspace.dataRoot)
            self.workspace.tideway.watchdog.stopForTermination()
            self.workspace.tideway.networkAwareness.stopObserverForTermination()
            self.workspace.tideway.flushTrafficStats()
            await self.workspace.runtime.observation.close()
            _ = await self.workspace.runtime.stop(shutdown: true)
            _ = await NativeProductNotificationBridge.shared.prepareTermination()
            self.statusPanelMenu.detach()
            await self.workspace.scripts.shutdownPanelAndJoin()
            await self.workspace.scripts.stopLogbookReadbackForTermination()
            _ = await self.workspace.logbook.closeAndJoin(timeout: 5)
            TidewaySingleInstanceGate.shared.release()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        removeLifecycleObservers()
        workspace.tideway.watchdog.stopForTermination()
        workspace.tideway.networkAwareness.stopObserverForTermination()
        workspace.tideway.flushTrafficStats()
        statusPanelMenu.detach()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        TidewaySingleInstanceGate.shared.release()
    }

    nonisolated func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in
            self.workspace.record("host reopen application event; visible before: " + String(flag))
            self.workspace.logbook.lifecycle(.windowReopen)
            self.exitMenuBarStandby()
            self.workspace.resumeWindow()
            if let window = self.window {
                if window.isMiniaturized {
                    window.deminiaturize(nil)
                }
                window.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }
}
