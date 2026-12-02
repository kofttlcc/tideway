import Foundation

/// Native-only forwarding surface; existing public host and worker stay intact.
package extension ScriptHost {
    static func nativeOwnedFixture(root:URL,vault:any SecretVault)throws->ScriptHost {
        try ScriptHost(root:root,vault:vault,notificationPresenter:NativeScriptNoPresentation())
    }
    func nativeNotificationHandler(_ handler:@escaping @Sendable ([String:String],ScriptRunIdentity) async ->Bool) {
        setNotificationHandler {notification,run in await handler(notification.eventData,run)}
    }
}
private struct NativeScriptNoPresentation:ScriptNotificationPresenter {
    func authorized()async->Bool {false}
    func present(_ notification:ScriptNotification)async throws {throw TidewayError.invalid("owned fixture never presents notifications")}
}

package extension ScriptExecution {
    static func nativeCancelled(identity:ScriptRunIdentity,name:String)->ScriptExecution {
        ScriptExecution(identity:identity,name:name,status:"cancelled",startedAt:Date())
    }
}
