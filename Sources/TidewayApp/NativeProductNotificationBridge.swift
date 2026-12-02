import AppKit
import Foundation
@preconcurrency import UserNotifications
import TidewayCore
import TidewayNativeTransport

@MainActor final class NativeProductNotificationBridge: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NativeProductNotificationBridge()
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }
    private weak var attachedClient: NativeRuntimeClient?
    private var terminating = false

    private override init() { super.init() }

    func install() throws {
        guard let center else { return }
        if center.delegate == nil || center.delegate === self {
            center.delegate = self
        }
    }

    func attach(to client: NativeRuntimeClient) {
        terminating = false
        attachedClient = client
        client.setNotificationHandler { [weak self] payloads in
            Task { @MainActor in
                self?.deliver(payloads)
            }
        }
        Task { @MainActor [weak self, weak client] in
            guard let self, let client, !self.terminating else { return }
            if let initial = try? await client.fetchNotifications(), !initial.isEmpty {
                self.deliver(initial)
            }
        }
    }

    func detach(from client: NativeRuntimeClient? = nil) {
        if let client {
            client.setNotificationHandler(nil)
            if attachedClient === client { attachedClient = nil }
        } else {
            attachedClient?.setNotificationHandler(nil)
            attachedClient = nil
        }
    }

    private func postPayloads(_ payloads: [NativeProductNotificationPayload], to center: UNUserNotificationCenter) {
        guard !terminating else { return }
        for payload in payloads {
            let content = UNMutableNotificationContent()
            content.title = payload.title
            if let subtitle = payload.subtitle, !subtitle.isEmpty { content.subtitle = subtitle }
            content.body = payload.body
            content.userInfo = ["nativeCategory": payload.category]
            let request = UNNotificationRequest(identifier: "tideway-\(UUID().uuidString)", content: content, trigger: nil)
            center.add(request) { _ in }
        }
    }

    func deliver(_ payloads: [NativeProductNotificationPayload]) {
        guard !terminating, !payloads.isEmpty, let center else { return }
        center.getNotificationSettings { [weak self] settings in
            guard let self else { return }
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                Task { @MainActor in
                    guard !self.terminating, let center = self.center else { return }
                    self.postPayloads(payloads, to: center)
                }
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, _ in
                    guard granted, let self else { return }
                    Task { @MainActor in
                        guard !self.terminating, let center = self.center else { return }
                        self.postPayloads(payloads, to: center)
                    }
                }
            default:
                break
            }
        }
    }

    func focusMainWindow() {
        (NSApp.delegate as? NativeProductCoordinator)?.openMainWindow()
    }

    func prepareTermination() async -> Bool {
        terminating = true
        detach()
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            NativeProductNotificationBridge.shared.focusMainWindow()
        }
        completionHandler()
    }
}

/// App-only ScriptNotificationPresenter backed by UNUserNotificationCenter.
/// Strictly isolated to `TidewayApp` so daemon and XPC targets never link UserNotifications.
struct AppScriptNotificationPresenter: ScriptNotificationPresenter {
    private let isAppBundle: @Sendable () -> Bool

    init(isAppBundle: @escaping @Sendable () -> Bool = {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }) {
        self.isAppBundle = isAppBundle
    }

    func authorized() async -> Bool {
        guard isAppBundle() else { return false }
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }

    func present(_ notification: ScriptNotification) async throws {
        guard isAppBundle() else { return }
        let content = UNMutableNotificationContent()
        if let title = notification.title { content.title = title }
        if let subtitle = notification.subtitle { content.subtitle = subtitle }
        if let body = notification.body { content.body = body }
        let request = UNNotificationRequest(identifier: notification.identifier, content: content, trigger: nil)
        try await UNUserNotificationCenter.current().add(request)
    }
}
