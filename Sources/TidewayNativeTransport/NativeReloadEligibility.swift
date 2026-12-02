import Foundation
import TidewayCore

/// Outcome of comparing the committed effective configuration with a newly
/// checked snapshot. `eligible` means the existing owned core process (and,
/// for TUN, the helper-owned utun / routes / DNS / PF / system proxies) may be
/// kept while only the sing-box Box inside the worker is swapped in place.
package enum NativeReloadDecision: Equatable, Sendable {
    case eligible(isTUN: Bool)
    case fullRestart(reason: String)

    package var isEligible: Bool {
        if case .eligible = self { return true }
        return false
    }

    package var reason: String {
        switch self {
        case .eligible(let isTUN): return isTUN ? "eligibleTUN" : "eligible"
        case .fullRestart(let reason): return reason
        }
    }
}

/// Runtime facts that must all hold for an in-place reload. Collected by the
/// owner from its own state, never from request fields.
package struct NativeReloadRuntimeState: Sendable {
    package var workerRunning: Bool
    package var workerReady: Bool
    package var workerKind: WorkerKind
    package var workerPinSHA256: String?
    package var corePinSHA256: String
    package var effectiveManifestDigest: String?
    package var manifestDigest: String
    package var effectiveDirectory: NativeDirectoryPin?
    package var nextDirectory: NativeDirectoryPin
    package var effectiveListeners: [NativeListenerExpectation]?
    package var nextListeners: [NativeListenerExpectation]

    package enum WorkerKind: Sendable, Equatable {
        case none, coreWorkerSession, tunWorker, other
    }

    package init(
        workerRunning: Bool,
        workerReady: Bool,
        workerKind: WorkerKind,
        workerPinSHA256: String?,
        corePinSHA256: String,
        effectiveManifestDigest: String?,
        manifestDigest: String,
        effectiveDirectory: NativeDirectoryPin?,
        nextDirectory: NativeDirectoryPin,
        effectiveListeners: [NativeListenerExpectation]?,
        nextListeners: [NativeListenerExpectation]
    ) {
        self.workerRunning = workerRunning
        self.workerReady = workerReady
        self.workerKind = workerKind
        self.workerPinSHA256 = workerPinSHA256
        self.corePinSHA256 = corePinSHA256
        self.effectiveManifestDigest = effectiveManifestDigest
        self.manifestDigest = manifestDigest
        self.effectiveDirectory = effectiveDirectory
        self.nextDirectory = nextDirectory
        self.effectiveListeners = effectiveListeners
        self.nextListeners = nextListeners
    }

    package static func kind(of worker: (any NativeWorker)?) -> WorkerKind {
        guard let worker else { return .none }
        if worker is CoreWorkerSession { return .coreWorkerSession }
        if worker is NativeTUNWorker { return .tunWorker }
        return .other
    }
}

/// Conservative comparator. Any field that would require re-binding a local
/// listener, re-creating the utun, re-applying routes / DNS / PF / system
/// proxies, or switching the pinned executable forces the existing full
/// stop-and-start path. Unknown or unparsable input is never eligible.
package enum NativeReloadEligibility {
    /// TUN inbound keys whose change requires helper-side takeover changes.
    /// The full inbound object is compared as well; this list documents the
    /// minimum contract and is used for the diagnostic reason only.
    package static let tunTakeoverKeys: [String] = [
        "address", "inet4_address", "inet6_address", "mtu", "stack", "auto_route", "strict_route",
        "interface_name", "endpoint_independent_nat", "dns_mode", "dns_address",
        "route_address", "inet4_route_address", "inet6_route_address",
        "route_exclude_address", "inet4_route_exclude_address", "inet6_route_exclude_address",
        "route_address_set", "route_exclude_address_set", "interface_scope", "platform",
        "include_interface", "exclude_interface", "include_uid", "include_uid_range",
        "exclude_uid", "exclude_uid_range", "udp_timeout", "auto_redirect"
    ]

    package static func evaluate(
        old oldBytes: Data?,
        new newBytes: Data,
        runtime: NativeReloadRuntimeState
    ) -> NativeReloadDecision {
        guard let oldBytes, !oldBytes.isEmpty else {
            return .fullRestart(reason: "noEffectiveConfiguration")
        }
        guard runtime.workerRunning, runtime.workerReady else {
            return .fullRestart(reason: "workerNotRunningReady")
        }
        switch runtime.workerKind {
        case .coreWorkerSession, .tunWorker:
            break
        case .none:
            return .fullRestart(reason: "noWorker")
        case .other:
            return .fullRestart(reason: "workerBackendWithoutReload")
        }
        guard let workerPin = runtime.workerPinSHA256, workerPin == runtime.corePinSHA256 else {
            return .fullRestart(reason: "corePinChanged")
        }
        guard runtime.effectiveManifestDigest == runtime.manifestDigest else {
            return .fullRestart(reason: "compositionChanged")
        }
        guard runtime.effectiveDirectory == runtime.nextDirectory else {
            return .fullRestart(reason: "workDirectoryChanged")
        }
        guard let effectiveListeners = runtime.effectiveListeners,
              Set(effectiveListeners) == Set(runtime.nextListeners) else {
            return .fullRestart(reason: "listenerExpectationsChanged")
        }

        let oldObject: [String: Any]
        let newObject: [String: Any]
        do {
            oldObject = try parse(oldBytes)
            newObject = try parse(newBytes)
        } catch {
            return .fullRestart(reason: "configurationUnparsable")
        }

        // 1. TUN presence and complete parameters.
        let oldTUN = tunInbounds(oldObject)
        let newTUN = tunInbounds(newObject)
        guard oldTUN.count == newTUN.count else {
            return .fullRestart(reason: "tunPresenceChanged")
        }
        guard oldTUN.count <= 1 else {
            return .fullRestart(reason: "multipleTUN")
        }
        let isTUN = oldTUN.count == 1
        switch (runtime.workerKind, isTUN) {
        case (.tunWorker, true), (.coreWorkerSession, false):
            break
        default:
            return .fullRestart(reason: "workerBackendMismatch")
        }
        if isTUN {
            if let changed = tunTakeoverKeys.first(where: { !same(oldTUN[0][$0], newTUN[0][$0]) }) {
                return .fullRestart(reason: "tunParameterChanged:" + changed)
            }
            guard same(oldTUN[0], newTUN[0]) else {
                return .fullRestart(reason: "tunInboundChanged")
            }
            do {
                guard let oldPlan = try NativeTUNPlan.inspect(oldBytes),
                      let newPlan = try NativeTUNPlan.inspect(newBytes),
                      oldPlan.hasSameTakeoverParameters(as: newPlan) else {
                    return .fullRestart(reason: "tunTakeoverPlanChanged")
                }
            } catch {
                return .fullRestart(reason: "tunTakeoverPlanUnknown")
            }
            // DNS hijack / DNS-protocol route rules steer the TUN DNS takeover.
            guard same(dnsHijackRules(oldObject), dnsHijackRules(newObject)) else {
                return .fullRestart(reason: "tunDNSHijackChanged")
            }
            // FakeIP CIDR changes invalidate all in-flight and cached FakeIP mappings.
            guard same(fakeIPServerRanges(oldObject), fakeIPServerRanges(newObject)) else {
                return .fullRestart(reason: "fakeIPRangeChanged")
            }
            let oldRoute = oldObject["route"] as? [String: Any] ?? [:]
            let newRoute = newObject["route"] as? [String: Any] ?? [:]
            for key in ["auto_detect_interface", "default_interface", "default_mark", "override_android_vpn", "find_process"]
            where !same(oldRoute[key], newRoute[key]) {
                return .fullRestart(reason: "tunRouteBindingChanged:" + key)
            }
        }

        // 2. Every local listener address / port.
        guard listenerKeys(oldObject, collection: "inbounds") == listenerKeys(newObject, collection: "inbounds") else {
            return .fullRestart(reason: "inboundListenerChanged")
        }
        guard listenerKeys(oldObject, collection: "services") == listenerKeys(newObject, collection: "services") else {
            return .fullRestart(reason: "serviceListenerChanged")
        }
        let oldExperimental = oldObject["experimental"] as? [String: Any] ?? [:]
        let newExperimental = newObject["experimental"] as? [String: Any] ?? [:]
        let oldClash = oldExperimental["clash_api"] as? [String: Any] ?? [:]
        let newClash = newExperimental["clash_api"] as? [String: Any] ?? [:]
        guard same(oldClash["external_controller"], newClash["external_controller"]) else {
            return .fullRestart(reason: "clashAPIListenerChanged")
        }
        let oldV2Ray = oldExperimental["v2ray_api"] as? [String: Any] ?? [:]
        let newV2Ray = newExperimental["v2ray_api"] as? [String: Any] ?? [:]
        guard same(oldV2Ray["listen"], newV2Ray["listen"]) else {
            return .fullRestart(reason: "v2rayAPIListenerChanged")
        }
        return .eligible(isTUN: isTUN)
    }

    // MARK: - Helpers

    private static func parse(_ bytes: Data) throws -> [String: Any] {
        let json = try JSONCDocument(bytes).jsonData()
        guard let object = try JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw NativeRuntimeFailure("configurationShape", "原生配置頂層不是物件")
        }
        return object
    }

    private static func tunInbounds(_ object: [String: Any]) -> [[String: Any]] {
        (object["inbounds"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "tun" }
    }

    private static func dnsHijackRules(_ object: [String: Any]) -> [[String: Any]] {
        let route = object["route"] as? [String: Any] ?? [:]
        return (route["rules"] as? [[String: Any]] ?? []).filter { rule in
            if rule["action"] as? String == "hijack-dns" { return true }
            if let proto = rule["protocol"] as? String { return proto == "dns" }
            if let protos = rule["protocol"] as? [String] { return protos.contains("dns") }
            if (rule["port"] as? NSNumber)?.intValue == 53 { return true }
            if let ports = rule["port"] as? [NSNumber], ports.contains(where: { $0.intValue == 53 }) { return true }
            return false
        }
    }

    private static func fakeIPServerRanges(_ object: [String: Any]) -> [[String: Any]] {
        let dns = object["dns"] as? [String: Any] ?? [:]
        var result: [[String: Any]] = []
        if let legacy = dns["fakeip"] as? [String: Any], (legacy["enabled"] as? Bool) == true {
            var entry: [String: Any] = ["kind": "legacy"]
            if let v4 = legacy["inet4_range"] { entry["inet4_range"] = v4 }
            if let v6 = legacy["inet6_range"] { entry["inet6_range"] = v6 }
            result.append(entry)
        }
        for server in dns["servers"] as? [[String: Any]] ?? [] where (server["type"] as? String) == "fakeip" {
            var entry: [String: Any] = ["kind": "server"]
            if let tag = server["tag"] { entry["tag"] = tag }
            if let v4 = server["inet4_range"] { entry["inet4_range"] = v4 }
            if let v6 = server["inet6_range"] { entry["inet6_range"] = v6 }
            result.append(entry)
        }
        return result
    }

    /// Canonical (type, listen, listen_port, network-ish) tuples. Entries that
    /// do not bind a local listener (no `listen_port`) contribute only their
    /// `type`+`listen`, so adding / removing any listening entry is detected.
    private static func listenerKeys(_ object: [String: Any], collection: String) -> Set<String> {
        var keys = Set<String>()
        for entry in object[collection] as? [[String: Any]] ?? [] {
            let type = entry["type"] as? String ?? ""
            if type == "tun" { continue }
            let hasListener = entry["listen"] != nil || entry["listen_port"] != nil
            guard hasListener else { continue }
            let listen = (entry["listen"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            let port = (entry["listen_port"] as? NSNumber)?.intValue ?? -1
            var key = type + "|" + listen + "|" + String(port)
            for field in ["network", "tcp_fast_open", "tcp_multi_path", "udp_fragment", "reuse_addr", "bind_interface", "routing_mark"] {
                if let value = entry[field] { key += "|" + field + "=" + canonicalString(value) }
            }
            keys.insert(key)
        }
        return keys
    }

    private static func canonicalString(_ value: Any?) -> String {
        guard let value else { return "<absent>" }
        if value is NSNull { return "null" }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]) {
            return String(decoding: data, as: UTF8.self)
        }
        if let data = try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys, .fragmentsAllowed]) {
            return String(decoding: data, as: UTF8.self)
        }
        return String(describing: value)
    }

    private static func same(_ lhs: Any?, _ rhs: Any?) -> Bool {
        canonicalString(lhs) == canonicalString(rhs)
    }
}
