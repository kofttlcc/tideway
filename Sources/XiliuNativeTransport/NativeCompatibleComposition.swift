import Foundation
import Security
import XiliuNativeDocument

/// Dynamic runtime core composition backed by the sealed app bundle's live
/// NativeRuntime.json and code signatures, without stale static SHA pins.
package struct NativeCompatibleComposition: Codable, Sendable, Equatable {
    package let id: String, title: String, origin: String, corePath: String
    package let manifest: NativeRuntimeManifest
    package let upstreamCommit: String, singCommit: String, compatibilityProfile: String
    package let policySHA256: String, resourcesSHA256: String
    package let receiptPath: String?, receiptSHA256: String?
    package let patches: [String: String], limits: [String]
    package var digest: String { NativeWire.digest(try! NativeWire.canonical(self)) }
    package init(id: String, title: String, origin: String, corePath: String, manifest: NativeRuntimeManifest,
                 upstreamCommit: String = "", singCommit: String = "", compatibilityProfile: String = "",
                 policySHA256: String = "", resourcesSHA256: String = "", receiptPath: String? = nil,
                 receiptSHA256: String? = nil, patches: [String: String] = [:], limits: [String] = []) {
        self.id = id; self.title = title; self.origin = origin; self.corePath = corePath; self.manifest = manifest
        self.upstreamCommit = upstreamCommit; self.singCommit = singCommit
        self.compatibilityProfile = compatibilityProfile.isEmpty ? "sing-box-\(manifest.coreVersion)-native-1" : compatibilityProfile
        self.policySHA256 = policySHA256; self.resourcesSHA256 = resourcesSHA256
        self.receiptPath = receiptPath; self.receiptSHA256 = receiptSHA256
        self.patches = patches; self.limits = limits
    }
}

package struct NativeCompatibleRegistry: Codable, Sendable {
    package let formatVersion: Int, adapterProfile: String, defaultID: String
    package let entries: [NativeCompatibleComposition]
    package var defaultEntry: NativeCompatibleComposition? { entries.first { $0.id == defaultID } ?? entries.first }

    package static func verifyBundle(_ contents: URL) throws {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(contents.deletingLastPathComponent() as CFURL, [], &code) == errSecSuccess,
              let code, SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode), nil) == errSecSuccess else {
            throw NativeRuntimeFailure("compositionSeal", "App／agent／資源簽署封裝已改變；目前 worker 保留")
        }
    }

    package static func load(contents: URL, skipCoreBinaryInspect: Bool = false) throws -> Self? {
        let baseline = try NativeRuntimeManifest.load(contents: contents)
        let explicitPath = contents.appendingPathComponent("Resources/NativeCompositions.json")
        if FileManager.default.fileExists(atPath: explicitPath.path) {
            try verifyBundle(contents)
            let registry = try NativeWire.decode(Self.self, Data(contentsOf: explicitPath))
            try registry.validate(baseline: baseline)
            if registry.entries.contains(where: { !isValidCommitHex($0.upstreamCommit) }) {
                let backfilled = registry.entries.map { entry in
                    isValidCommitHex(entry.upstreamCommit) ? entry : NativeCompatibleComposition(
                        id: entry.id,
                        title: entry.title,
                        origin: entry.origin,
                        corePath: entry.corePath,
                        manifest: entry.manifest,
                        upstreamCommit: resolvedUpstreamCommit(contents: contents, baseline: entry.manifest),
                        singCommit: entry.singCommit,
                        compatibilityProfile: entry.compatibilityProfile,
                        policySHA256: entry.policySHA256,
                        resourcesSHA256: entry.resourcesSHA256,
                        receiptPath: entry.receiptPath,
                        receiptSHA256: entry.receiptSHA256,
                        patches: entry.patches,
                        limits: entry.limits
                    )
                }
                return NativeCompatibleRegistry(
                    formatVersion: registry.formatVersion,
                    adapterProfile: registry.adapterProfile,
                    defaultID: registry.defaultID,
                    entries: backfilled
                )
            }
            return registry
        }
        let candidateRelativePaths = ["Resources/native-sing-box", "Resources/sing-box"]
        guard let corePath = candidateRelativePaths.first(where: {
            FileManager.default.fileExists(atPath: contents.appendingPathComponent($0).path)
        }) else { return nil }
        let coreBinary = contents.appendingPathComponent(corePath)
        if !skipCoreBinaryInspect {
            _ = try NativeCodePin.inspect(coreBinary, expectedSHA256: baseline.coreSHA256)
        }
        let defaultID = baseline.distribution ?? "sing-box-\(baseline.coreVersion)"
        let entry = NativeCompatibleComposition(
            id: defaultID,
            title: "sing-box \(baseline.coreVersion)",
            origin: "bundle-runtime",
            corePath: corePath,
            manifest: baseline,
            upstreamCommit: resolvedUpstreamCommit(contents: contents, baseline: baseline),
            compatibilityProfile: "sing-box-\(baseline.coreVersion)-native-1",
            resourcesSHA256: baseline.catalogSHA256 ?? ""
        )
        return NativeCompatibleRegistry(formatVersion: 1, adapterProfile: baseline.adapterVersion, defaultID: defaultID, entries: [entry])
    }

    private static func isValidCommitHex(_ value: String) -> Bool {
        let bytes = value.utf8
        return bytes.count == 40 && bytes.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private static func resolvedUpstreamCommit(contents: URL, baseline: NativeRuntimeManifest) -> String {
        let distributionURL = contents.appendingPathComponent("Resources/sing-box-distribution.json")
        if let data = try? Data(contentsOf: distributionURL),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["baseCoreCommit", "upstreamCommit"] {
                if let commit = object[key] as? String, isValidCommitHex(commit) {
                    return commit
                }
            }
        }
        if isValidCommitHex(baseline.coreBuild) {
            return baseline.coreBuild
        }
        if baseline.coreVersion == "1.14.1" {
            return "1ac1a339cb1223e9c70eae14c44411c75033c02d"
        }
        return "af6e64c3b69e6132ebaee0e1a3d24e93903f6709"
    }

    package func validate(baseline: NativeRuntimeManifest) throws {
        guard formatVersion == 1, !entries.isEmpty else {
            throw NativeRuntimeFailure("compositionFormat", "不支援此相容組合格式")
        }
        guard adapterProfile == baseline.adapterVersion else {
            throw NativeRuntimeFailure("compositionAdapter", "候選 adapter 不受目前 App 支援")
        }
        guard entries.contains(where: { $0.id == defaultID }),
              Set(entries.map(\.id)).count == entries.count else {
            throw NativeRuntimeFailure("compositionOrigin", "預設組合或索引重複")
        }
        for entry in entries {
            guard entry.manifest.serviceName == baseline.serviceName,
                  entry.manifest.adapterVersion == adapterProfile,
                  entry.manifest.fileDescriptorBudget == baseline.fileDescriptorBudget,
                  entry.manifest.coreBuild.contains("darwin/") else {
                throw NativeRuntimeFailure("compositionPlatform", "候選平台或配對資訊與目前 App 不符")
            }
        }
    }

    package func inspect(_ entry: NativeCompatibleComposition, contents: URL) throws -> NativeCodePin {
        guard entries.contains(where: { $0.digest == entry.digest }) else {
            throw NativeRuntimeFailure("compositionChanged", "預覽組合已變更")
        }
        try Self.verifyBundle(contents)
        return try NativeCodePin.inspect(contents.appendingPathComponent(entry.corePath), expectedSHA256: entry.manifest.coreSHA256)
    }
}
