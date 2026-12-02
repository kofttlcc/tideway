import Foundation

// Private projection of already authenticated fd3 replies. This is not wire
// authority: CoreLifecycleCoordinator checks exact kernel/code/request/identity
// before calling it. First explicit UNKNOWN survives all subsequent replies.
package struct NativeWorkerCleanupGate: Sendable {
    package init() {}
    package private(set) var outcome = "unverified"
    package mutating func observe(method: String, object: [String: Any]) {
        guard outcome != "unknown" else { return }
        if method == "check", let cold = object["coldStatus"] as? [String: Any],
           ["UnknownResourceState", "FailedDirty"].contains(cold["state"] as? String ?? "") {
            outcome = "unknown"; return
        }
        let status = object["status"] as? [String: Any] ?? [:]
        if ["UnknownResourceState","FailedDirty"].contains(status["state"] as? String ?? "") {
            outcome="unknown";return
        }
        guard ["stop", "shutdown"].contains(method) else { return }
        if ["UnknownResourceState", "FailedDirty"].contains(status["state"] as? String ?? "") ||
           object["error"] as? String == "cleanupOutcomeUnknown" {
            outcome = "unknown"; return
        }
        let stop = status["stop"] as? [String: Any] ?? [:]
        let empty = status["state"] as? String == "Prepared" && status["boxCreations"] as? Int == 0
        let confirmed = status["state"] as? String == "StoppedVerified" &&
            stop["boxClosed"] as? Bool == true && stop["callbackDrained"] as? Bool == true &&
            stop["resourcesReleased"] as? Bool == true && stop["confirmed"] as? Bool == true &&
            (stop["error"] as? String ?? "").isEmpty
        if object["result"] as? String == "stopConfirmed", (object["error"] as? String ?? "").isEmpty,
           empty || confirmed { outcome = "confirmed" }
    }
    package var retainsLiveResources: Bool { outcome == "unknown" }
    package func releaseAllowed(parentOwnWait: Bool, readerJoined: Bool, effectsReadback: Bool) -> Bool {
        outcome == "confirmed" && parentOwnWait && readerJoined && effectsReadback
    }
}
