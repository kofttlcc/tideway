import Foundation
import UserNotifications

/// Trusted host creates the identifier; scripts supply only the basic text.
struct ScriptNotification:Codable,Sendable,Equatable {
    let title:String?,subtitle:String?,body:String?
    let identifier:String
    init(title:String?,subtitle:String?,body:String?) {
        self.title=title.map {String($0.prefix(12000))};self.subtitle=subtitle.map {String($0.prefix(12000))};self.body=body.map {String($0.prefix(12000))}
        identifier=UUID().uuidString
    }
    var eventData:[String:String] {["title":title,"subtitle":subtitle,"body":body,"identifier":identifier].compactMapValues {$0}}
}

protocol ScriptNotificationPresenter:Sendable {
    func authorized() async ->Bool
    func present(_ notification:ScriptNotification) async throws
}
struct SystemScriptNotificationPresenter:ScriptNotificationPresenter {
    private let isAppBundle:@Sendable () -> Bool

    init(
        isAppBundle:@escaping @Sendable () -> Bool = {
            Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
        }
    ) {
        self.isAppBundle=isAppBundle
    }

    func authorized() async ->Bool {
        guard isAppBundle() else { return false }
        let settings=await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }
    func present(_ notification:ScriptNotification) async throws {
        guard isAppBundle() else { return }
        let content=UNMutableNotificationContent()
        content.title=notification.title ?? "";content.subtitle=notification.subtitle ?? "";content.body=notification.body ?? ""
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:notification.identifier,content:content,trigger:nil))
    }
}
