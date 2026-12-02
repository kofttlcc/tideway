import Foundation
import Security
import TidewayDaemonCore

// Signing policy metadata validated dynamically against the active bundle
// manifests and SecStaticCode information. Never touches private keys.
package enum NativeSigningPolicy {
    package struct Installation: Codable, Sendable {
        package let mode: String
        package let team: String?
        package init(mode: String, team: String?) { self.mode = mode; self.team = team }
    }
    private struct Component: Codable {
        let path: String, identifier: String, sha256: String, cdhash: String
    }
    private struct Sealed: Codable {
        let format: Int, mode: String, team: String?
        let components: [String: Component], compositions: [String: String]?
    }
    package static func validate(_ policy: Installation?, previous: Bool = false) throws {
        if policy == nil || policy?.mode == "ad-hoc" {
            guard policy?.team == nil, previous || NativeDevelopmentTeam.expected == nil else {
                throw NativeRuntimeFailure("signingModeMismatch", "此建置已固定開發 Team；不能暗中改為 ad-hoc")
            }
            return
        }
        guard policy?.mode == "development", let team = policy?.team,
              team == NativeDevelopmentTeam.expected,
              team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil else {
            throw NativeRuntimeFailure("signingTeamMismatch", "開發 Team 未於建置前固定或與清單不同")
        }
    }
    package static func requirement(identifier: String, cdhash: String, policy: Installation?) throws -> String {
        let exact = try NativeLocalInstallation.requirement(identifier: identifier, cdhash: cdhash)
        if policy == nil || policy?.mode == "ad-hoc" { return exact }
        try validate(policy)
        return try PeerRequirement.binding(PeerRequirement.signed(teamID: policy!.team!, identifier: identifier), toCDHash: cdhash)
    }
    package static func codeRequirement(_ binary: URL, information: [String: Any], cdhash: String, legacy: Bool = false) throws -> String {
        let actualTeam = information[kSecCodeInfoTeamIdentifier as String] as? String
        if legacy || NativeDevelopmentTeam.expected == nil {
            guard actualTeam == nil || actualTeam?.isEmpty == true else {
                throw NativeRuntimeFailure("signingModeMismatch", "ad-hoc 建置不可接受未預先固定的 Team")
            }
            return "cdhash H\"" + cdhash + "\""
        }
        let expectedID: String
        switch binary.lastPathComponent {
        case "XiliuApp": expectedID = NativeTUNPackage.appID
        case "NativeRuntimeAgent": expectedID = "local.xiliu.native.runtime.development"
        case "NativeTUNHelper": expectedID = NativeTUNPackage.service
        case "native-sing-box", "sing-box": expectedID = "local.xiliu.native.core"
        case "NativeCoreWorker": expectedID = "local.xiliu.native.coreworker"
        case "ScriptWorker": expectedID = "local.xiliu.scriptworker"
        default: throw NativeRuntimeFailure("signingIdentifier", "開發元件沒有已核定 identifier")
        }
        guard actualTeam == NativeDevelopmentTeam.expected,
              information[kSecCodeInfoIdentifier as String] as? String == expectedID,
              let certificates = information[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first,
              (SecCertificateCopySubjectSummary(leaf) as String?)?.hasPrefix("Apple Development:") == true else {
            throw NativeRuntimeFailure("signingTeamMismatch", "元件 Team、identifier 或 Apple Development 憑證不符")
        }
        let flags = information[kSecCodeInfoFlags as String] as? NSNumber
        guard flags.map({ $0.uint32Value & 0x10000 != 0 }) == true else {
            throw NativeRuntimeFailure("signingRuntime", "開發元件缺少 hardened runtime")
        }
        try minimalEntitlements(information[kSecCodeInfoEntitlementsDict as String] as? [String: Any] ?? [:], identifier: expectedID, team: actualTeam, worker: binary.lastPathComponent == "ScriptWorker")
        return try requirement(identifier: expectedID, cdhash: cdhash, policy: .init(mode: "development", team: actualTeam))
    }
    package static func minimalEntitlements(_ values: [String: Any], identifier: String, team: String?, worker: Bool) throws {
        var allowed: [String: Any] = [:]
        if let team { allowed["com.apple.application-identifier"] = team + "." + identifier; allowed["com.apple.developer.team-identifier"] = team }
        if worker { allowed["com.apple.security.app-sandbox"] = true }
        for (key, value) in values {
            guard let expected = allowed[key], NSDictionary(dictionary: [key: value]).isEqual(to: [key: expected]) else {
                throw NativeRuntimeFailure("signingEntitlement", "元件具有未核定 entitlement")
            }
        }
        guard !worker || (values["com.apple.security.app-sandbox"] as? Bool == true) else {
            throw NativeRuntimeFailure("signingSandbox", "ScriptWorker 必須保持 sandbox")
        }
    }
    package static func compositionPins(contents: URL) throws -> [String: String]? {
        let path = contents.appendingPathComponent("Resources/NativeSigningPolicy.json")
        guard FileManager.default.fileExists(atPath: path.path) else {
            guard NativeDevelopmentTeam.expected == nil else { throw NativeRuntimeFailure("signingPinsMissing", "開發組合尚未刷新信任清單") }
            return nil
        }
        let value = try JSONDecoder().decode(Sealed.self, from: Data(contentsOf: path))
        try validate(.init(mode: value.mode, team: value.team))
        guard value.format == 1, let core = value.components["core"], core.path == "Contents/Resources/native-sing-box",
              core.identifier == "local.xiliu.native.core" else {
            throw NativeRuntimeFailure("signingPinsInvalid", "開發信任清單格式／核心路徑不符")
        }
        _ = try NativeCodePin.inspect(contents.appendingPathComponent("MacOS/XiliuApp"))
        var layouts: [String: (String, String)] = [
            "core": ("Contents/Resources/native-sing-box", "local.xiliu.native.core"),
            "coreworker": ("Contents/Helpers/NativeCoreWorker", "local.xiliu.native.coreworker"),
            "agent": ("Contents/XPCServices/NativeRuntimeAgent.xpc/Contents/MacOS/NativeRuntimeAgent", "local.xiliu.native.runtime.development"),
            "helper": ("Contents/Library/LaunchServices/NativeTUNHelper", NativeTUNPackage.service),
            "worker": ("Contents/Resources/ScriptWorker.app/Contents/MacOS/ScriptWorker", "local.xiliu.scriptworker")
        ]
        if let registry = try? NativeWire.decode(NativeCompatibleRegistry.self, Data(contentsOf: contents.appendingPathComponent("Resources/NativeCompositions.json"))) {
            let mapped = try NativeCompositionSigningLayout.map(registry)
            for (role, layout) in mapped { layouts[role] = (layout.path, layout.identifier) }
            if let sealedCompositions = value.compositions {
                guard Set(sealedCompositions.keys) == Set(mapped.values.map(\.id)) else {
                    throw NativeRuntimeFailure("signingPinsInvalid", "簽署版本索引與受封印 registry 不同")
                }
                for (role, layout) in mapped {
                    guard sealedCompositions[layout.id] == layout.sha256, value.components[role]?.sha256 == layout.sha256 else {
                        throw NativeRuntimeFailure("signingPinsStale", "組合、role 與精確 SHA pairing 不符")
                    }
                }
            }
        }
        guard Set(["core", "agent", "helper"]).isSubset(of: Set(value.components.keys)) else {
            throw NativeRuntimeFailure("signingPinsInvalid", "開發清單缺少必要元件")
        }
        for (name, component) in value.components {
            guard let layout = layouts[name], component.path == layout.0, component.identifier == layout.1 else {
                throw NativeRuntimeFailure("signingPinsInvalid", "開發元件 identifier／固定路徑不符")
            }
            guard !component.path.hasPrefix("/"),
                  !component.path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }),
                  component.path.hasPrefix("Contents/") else {
                throw NativeRuntimeFailure("signingPinsInvalid", "開發元件路徑越界")
            }
            let binary = contents.deletingLastPathComponent().appendingPathComponent(component.path)
            let pin = try NativeCodePin.inspect(binary, expectedSHA256: component.sha256)
            guard pin.cdhash == component.cdhash else { throw NativeRuntimeFailure("signingPinsStale", "開發元件 CDHash 清單過期") }
        }
        return value.compositions ?? [:]
    }
}
