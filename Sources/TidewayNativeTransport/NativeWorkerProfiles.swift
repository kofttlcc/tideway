import Foundation
import Security
import Darwin
import TidewayCore

/// Active backend worker binding derived from observed Go NativeCoreWorker state
/// and the running process code signature / executable digest.
package struct NativeBackendBinding: Codable, Sendable, Equatable {
    package let backendKind, compositionID, compositionDigest, coreVersion: String
    package let coreSourceCommit, coreSourceSHA256, coreBuildSHA256: String
    package let selectedCompositionCoreSHA256, workerSourceSHA256, workerSHA256, workerCDHash: String
    package let profileDigest, sourceDigest, effectiveDigest: String
    package let platformContract: Int
    package let instance, generation: String
    package let pid: Int32, executionVersion: UInt32, startedAt: UInt64
    package let bootID: String

    package init(backendKind: String = "native-core-worker-v1",
                 compositionID: String, compositionDigest: String = "",
                 coreVersion: String, coreSourceCommit: String = "",
                 coreSourceSHA256: String = "", coreBuildSHA256: String = "",
                 selectedCompositionCoreSHA256: String = "",
                 workerSourceSHA256: String = "", workerSHA256: String, workerCDHash: String,
                 profileDigest: String = "", sourceDigest: String, effectiveDigest: String = "",
                 platformContract: Int = 1, instance: String, generation: String = "",
                 pid: Int32, executionVersion: UInt32 = 1, startedAt: UInt64 = 0, bootID: String = "") {
        self.backendKind = backendKind
        self.compositionID = compositionID
        self.compositionDigest = compositionDigest
        self.coreVersion = coreVersion
        self.coreSourceCommit = coreSourceCommit
        self.coreSourceSHA256 = coreSourceSHA256
        self.coreBuildSHA256 = coreBuildSHA256
        self.selectedCompositionCoreSHA256 = selectedCompositionCoreSHA256
        self.workerSourceSHA256 = workerSourceSHA256
        self.workerSHA256 = workerSHA256
        self.workerCDHash = workerCDHash
        self.profileDigest = profileDigest
        self.sourceDigest = sourceDigest
        self.effectiveDigest = effectiveDigest.isEmpty ? sourceDigest : effectiveDigest
        self.platformContract = platformContract
        self.instance = instance
        self.generation = generation
        self.pid = pid
        self.executionVersion = executionVersion
        self.startedAt = startedAt
        self.bootID = bootID
    }

    package func matches(_ composition: NativeCompatibleComposition) -> Bool {
        compositionID == composition.id && coreVersion == composition.manifest.coreVersion &&
        (selectedCompositionCoreSHA256.isEmpty || selectedCompositionCoreSHA256 == composition.manifest.coreSHA256)
    }
}

package struct NativeWorkerProfile: Codable, Sendable {
    package let id, compositionID, compositionDigest, coreVersion, coreSourceCommit: String
    package let coreSourceSHA256, coreBuildSHA256, workerSourceSHA256, workerSHA256, workerCDHash: String
    package let selectedCompositionCoreSHA256, backendKind, path, role, identifier: String
    package let sourceMetadataDigest: String?
    package let platformContract: Int
    package let capabilities: [String]
    package var digest: String { NativeWire.digest(try! NativeWire.canonical(self)) }
}

package struct NativeWorkerProfiles: Codable, Sendable {
    package let format: Int
    package let mode: String
    package let team: String?
    package let profiles: [NativeWorkerProfile]
}

package enum NativeWorkerTrustMode: String, Codable, Sendable {
    case adHoc = "ad-hoc", development = "development"
}

package struct NativeTrustedWorkerProfile: Sendable {
    fileprivate struct SealStamp: Sendable {
        let infoPlistStat: NativeFileStatFingerprint
        let codeResourcesStat: NativeFileStatFingerprint
        let workerStat: NativeFileStatFingerprint
        let appRequirement: String

        func matches(contents: URL, worker: URL) -> Bool {
            NativeFileStatFingerprint.capture(contents.appendingPathComponent("Info.plist")) == infoPlistStat &&
            NativeFileStatFingerprint.capture(contents.appendingPathComponent("_CodeSignature/CodeResources")) == codeResourcesStat &&
            NativeFileStatFingerprint.capture(worker) == workerStat
        }
    }

    package let profile: NativeWorkerProfile
    package let code: NativeCodePin
    package let composition: NativeCompatibleComposition
    package let contents: URL
    package let trustMode: NativeWorkerTrustMode
    package let sealedProfilesDigest: String
    private let sealStamp: SealStamp?

    package init(profile: NativeWorkerProfile, code: NativeCodePin, composition: NativeCompatibleComposition,
                 contents: URL, trustMode: NativeWorkerTrustMode, sealedProfilesDigest: String) {
        self.profile = profile; self.code = code; self.composition = composition
        self.contents = contents; self.trustMode = trustMode; self.sealedProfilesDigest = sealedProfilesDigest
        self.sealStamp = nil
    }

    fileprivate init(profile: NativeWorkerProfile, code: NativeCodePin, composition: NativeCompatibleComposition,
                     contents: URL, trustMode: NativeWorkerTrustMode, sealedProfilesDigest: String, sealStamp: SealStamp?) {
        self.profile = profile; self.code = code; self.composition = composition
        self.contents = contents; self.trustMode = trustMode; self.sealedProfilesDigest = sealedProfilesDigest
        self.sealStamp = sealStamp
    }

    package func revalidate() throws {
        guard contents.lastPathComponent == "Contents" else {
            throw NativeRuntimeFailure("workerPathInvalid", "平台封裝路徑不符")
        }
        var verifiedLightweight = false
        if let sealStamp, sealStamp.matches(contents: contents, worker: code.binary) {
            let app = contents.deletingLastPathComponent()
            var appCode: SecStaticCode?, compiled: SecRequirement?
            if SecStaticCodeCreateWithPath(app as CFURL, [], &appCode) == errSecSuccess, let appCode,
               SecRequirementCreateWithString(sealStamp.appRequirement as CFString, [], &compiled) == errSecSuccess, let compiled,
               SecStaticCodeCheckValidity(appCode, SecCSFlags(rawValue: kSecCSStrictValidate), compiled) == errSecSuccess,
               sealStamp.matches(contents: contents, worker: code.binary) {
                verifiedLightweight = true
            }
        }
        if !verifiedLightweight {
            try NativeWorkerProfileLoader.verifySeal(contents: contents, mode: trustMode)
        }
        try code.revalidate()
        guard code.sha256 == profile.workerSHA256 else {
            throw NativeRuntimeFailure("workerPinMismatch", "平台 worker 精確身分不符")
        }
    }
}

package enum NativeWorkerProfileLoader {
    package static let workerIdentifier = "local.tideway.native.coreworker"

    package static func verifySeal(contents: URL, mode: NativeWorkerTrustMode) throws {
        _ = try verifySealApp(contents: contents, mode: mode)
    }

    private static func verifySealApp(contents: URL, mode: NativeWorkerTrustMode) throws -> String {
        guard contents.lastPathComponent == "Contents" else {
            throw NativeRuntimeFailure("workerPathInvalid", "平台封裝路徑不符")
        }
        let app = contents.deletingLastPathComponent()
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckNestedCode), nil) == errSecSuccess,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let values = info as? [String: Any],
              let unique = values[kSecCodeInfoUnique as String] as? Data, unique.count == 20 else {
            throw NativeRuntimeFailure("workerSealInvalid", "平台封裝簽署或封印無效")
        }
        let cdhash = unique.map { String(format: "%02x", $0) }.joined()
        if mode == .development {
            guard let team = NativeDevelopmentTeam.expected,
                  values[kSecCodeInfoTeamIdentifier as String] as? String == team,
                  values[kSecCodeInfoIdentifier as String] as? String == NativeTUNPackage.appID else {
                throw NativeRuntimeFailure("workerDevelopmentTrustUnavailable", "開發簽署 Team／App 身分不符")
            }
            return try PeerRequirement.binding(PeerRequirement.signed(teamID: team, identifier: NativeTUNPackage.appID), toCDHash: cdhash)
        }
        return "cdhash H\"" + cdhash + "\""
    }

    package static func load(contents: URL, selected: NativeCompatibleComposition? = nil, mode: NativeWorkerTrustMode? = nil) throws -> NativeTrustedWorkerProfile {
        let resolvedMode = mode ?? (NativeDevelopmentTeam.expected == nil ? .adHoc : .development)
        let appRequirement = try verifySealApp(contents: contents, mode: resolvedMode)
        let baseline = try NativeRuntimeManifest.load(contents: contents)
        let composition = selected ?? NativeCompatibleComposition(
            id: baseline.distribution ?? "sing-box-\(baseline.coreVersion)",
            title: "sing-box \(baseline.coreVersion)",
            origin: "bundle-runtime",
            corePath: "Helpers/NativeCoreWorker",
            manifest: baseline
        )
        let workerURL = contents.appendingPathComponent("Helpers/NativeCoreWorker")
        let pin = try NativeCodePin.inspect(workerURL, expectedSHA256: baseline.workerSHA256)
        let stamp: NativeTrustedWorkerProfile.SealStamp?
        if let infoPlistStat = NativeFileStatFingerprint.capture(contents.appendingPathComponent("Info.plist")),
           let codeResourcesStat = NativeFileStatFingerprint.capture(contents.appendingPathComponent("_CodeSignature/CodeResources")),
           let workerStat = NativeFileStatFingerprint.capture(workerURL) {
            stamp = .init(infoPlistStat: infoPlistStat, codeResourcesStat: codeResourcesStat, workerStat: workerStat, appRequirement: appRequirement)
        } else {
            stamp = nil
        }
        let profile = NativeWorkerProfile(
            id: "native-core-worker-v1",
            compositionID: composition.id,
            compositionDigest: composition.digest,
            coreVersion: baseline.coreVersion,
            coreSourceCommit: composition.upstreamCommit,
            coreSourceSHA256: baseline.coreOriginalSHA256,
            coreBuildSHA256: NativeWire.digest(Data(baseline.coreBuild.utf8)),
            workerSourceSHA256: baseline.workerOriginalSHA256 ?? "",
            workerSHA256: pin.sha256,
            workerCDHash: pin.cdhash,
            selectedCompositionCoreSHA256: composition.manifest.coreSHA256,
            backendKind: "native-core-worker-v1",
            path: "Helpers/NativeCoreWorker",
            role: "coreworker",
            identifier: workerIdentifier,
            sourceMetadataDigest: baseline.manifestDigest,
            platformContract: 1,
            capabilities: ["core-lifecycle", "check", "start", "reload", "stop", "tun-fd-scm-rights", "clash-observe"]
        )
        return NativeTrustedWorkerProfile(
            profile: profile,
            code: pin,
            composition: composition,
            contents: contents,
            trustMode: resolvedMode,
            sealedProfilesDigest: baseline.manifestDigest,
            sealStamp: stamp
        )
    }
}
