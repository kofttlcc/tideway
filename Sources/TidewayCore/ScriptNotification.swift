import Foundation

/// Trusted host creates the identifier; scripts supply only the basic text.
public struct ScriptNotification: Codable, Sendable, Equatable {
    public let title: String?, subtitle: String?, body: String?
    public let identifier: String
    public init(title: String?, subtitle: String?, body: String?) {
        self.title = title.map { String($0.prefix(12000)) }
        self.subtitle = subtitle.map { String($0.prefix(12000)) }
        self.body = body.map { String($0.prefix(12000)) }
        identifier = UUID().uuidString
    }
    public var eventData: [String: String] {
        ["title": title, "subtitle": subtitle, "body": body, "identifier": identifier].compactMapValues { $0 }
    }
}

public protocol ScriptNotificationPresenter: Sendable {
    func authorized() async -> Bool
    func present(_ notification: ScriptNotification) async throws
}

/// Default non-UI presenter for daemon, XPC, and headless contexts.
/// Never touches UNUserNotificationCenter; ScriptHost automatically routes
/// notifications through `notificationForwarder` when installed.
public struct DaemonSuppressedNotificationPresenter: ScriptNotificationPresenter {
    public init() {}
    public func authorized() async -> Bool { false }
    public func present(_ notification: ScriptNotification) async throws {}
}
