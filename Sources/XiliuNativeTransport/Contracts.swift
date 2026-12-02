import Foundation
import CryptoKit
import XiliuNativeDocument

package enum NativeWire {
    package static let major = 1, minor = 0
    package static let controlLimit = 64 * 1024
    package static let chunkLimit = 1024 * 1024
    package static let headerLength = 104
    package static func digest(_ bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
    package static func encode<T: Encodable>(_ value: T) throws -> Data {
        let data = try canonical(value)
        guard data.count <= controlLimit else { throw NativeRuntimeFailure("controlTooLarge", "控制回條需分頁") }
        return data
    }
    package static func canonical<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }
    package static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        guard data.count <= controlLimit else { throw NativeRuntimeFailure("controlTooLarge", "控制訊息超過 64 KiB") }
        return try JSONDecoder().decode(type, from: data)
    }
}

package struct NativeRuntimeFailure: Error, Sendable, CustomStringConvertible {
    package let code: String, message: String
    package init(_ code: String, _ message: String) { self.code = code; self.message = message }
    package var description: String { code + ": " + message }
}

package struct NativeRuntimeManifest: Codable, Sendable, Equatable {
    package let serviceName: String
    package var distribution: String? = nil
    package let coreOriginalSHA256: String, coreSHA256: String
    package var workerOriginalSHA256: String? = nil
    package var workerSHA256: String? = nil
    package let coreVersion: String, coreBuild: String
    package var schemaSHA256: String? = nil
    package var catalogSHA256: String? = nil
    package let adapterVersion: String
    package var fileDescriptorBudget: UInt64 = 4096
    package var scriptWorkerSHA256: String? = nil

    package init(serviceName: String, distribution: String? = nil, coreOriginalSHA256: String, coreSHA256: String,
                 workerOriginalSHA256: String? = nil, workerSHA256: String? = nil,
                 coreVersion: String, coreBuild: String, schemaSHA256: String? = nil, catalogSHA256: String? = nil,
                 adapterVersion: String = "native-executable-1", fileDescriptorBudget: UInt64 = 4096,
                 scriptWorkerSHA256: String? = nil) {
        self.serviceName = serviceName; self.distribution = distribution
        self.coreOriginalSHA256 = coreOriginalSHA256; self.coreSHA256 = coreSHA256
        self.workerOriginalSHA256 = workerOriginalSHA256; self.workerSHA256 = workerSHA256
        self.coreVersion = coreVersion; self.coreBuild = coreBuild
        self.schemaSHA256 = schemaSHA256; self.catalogSHA256 = catalogSHA256
        self.adapterVersion = adapterVersion; self.fileDescriptorBudget = fileDescriptorBudget
        self.scriptWorkerSHA256 = scriptWorkerSHA256
    }

    package var manifestDigest: String { NativeWire.digest(try! NativeWire.canonical(self)) }

    package static func load(contents: URL) throws -> Self {
        let result = try NativeWire.decode(Self.self, Data(contentsOf: contents.appendingPathComponent("Resources/NativeRuntime.json")))
        let sha = "^[0-9a-f]{64}$"
        guard result.serviceName.hasPrefix("local.xiliu.native.runtime."),
              result.adapterVersion == "native-executable-1",
              result.coreVersion.hasPrefix("1.14."),
              result.coreOriginalSHA256.range(of: sha, options: .regularExpression) != nil,
              result.coreSHA256.range(of: sha, options: .regularExpression) != nil,
              result.workerSHA256.map({ $0.range(of: sha, options: .regularExpression) != nil }) ?? true else {
            throw NativeRuntimeFailure("identityMismatch", "原生 runtime manifest 格式或 SHA 核對不符")
        }
        return result
    }
}

package struct NativeRuntimeRevision: Codable, Sendable, Hashable {
    package let documentID: UUID
    package let savedRevision: UInt64, draftGeneration: UInt64, identityGeneration: UInt64
    package let sourceDigest: String, sidecarDigest: String, assetBaseDigest: String
    package init(documentID: UUID, savedRevision: UInt64, draftGeneration: UInt64, identityGeneration: UInt64,
                 sourceDigest: String, sidecarDigest: String, assetBaseDigest: String) {
        self.documentID = documentID; self.savedRevision = savedRevision; self.draftGeneration = draftGeneration
        self.identityGeneration = identityGeneration; self.sourceDigest = sourceDigest
        self.sidecarDigest = sidecarDigest; self.assetBaseDigest = assetBaseDigest
    }
}
package struct NativeDirectoryPin: Codable, Sendable, Equatable {
    package let path: String, device: UInt64, inode: UInt64
    package init(path: String, device: UInt64, inode: UInt64) {
        self.path = path; self.device = device; self.inode = inode
    }
}
package struct NativeRuntimeAsset: Codable, Sendable, Equatable {
    package let relativePath: String, role: String, byteCount: UInt64, sha256: String
    package let pointer: String?, policyID: String?, confirmation: NativeAssetReferenceRecord?
    package init(relativePath: String, role: String, byteCount: UInt64, sha256: String, pointer: String? = nil,
                 policyID: String? = nil, confirmation: NativeAssetReferenceRecord? = nil) {
        self.relativePath = relativePath; self.role = role; self.byteCount = byteCount; self.sha256 = sha256
        self.pointer = pointer; self.policyID = policyID; self.confirmation = confirmation
    }
}
package struct NativeListenerExpectation: Codable, Sendable, Hashable {
    package let port: UInt16, udp: Bool, ipv6: Bool
    package init(port: UInt16, udp: Bool = false, ipv6: Bool = false) { self.port = port; self.udp = udp; self.ipv6 = ipv6 }
}
package struct NativeComposedConfigurationProof: Codable, Sendable, Equatable {
    package let format: Int
    package let originalDocumentID: UUID
    package let originalSourceDigest: String
    package let effectiveDigest: String
    package let confirmation: NativeOverlayConfirmation
    package init(documentID: UUID, confirmation: NativeOverlayConfirmation) {
        format = 1; originalDocumentID = documentID; originalSourceDigest = confirmation.sourceDigest
        effectiveDigest = confirmation.effectiveDigest; self.confirmation = confirmation
    }
    package var provenance: [String] {
        confirmation.enabledLayers.map { $0.id.uuidString + ":" + $0.definitionDigest + ":" + $0.sourceDigest }
    }
    package func verify(revision: NativeRuntimeRevision, coreDigest: String, manifestDigest: String, provenance: [String]) throws {
        try confirmation.verify()
        guard format == 1, originalDocumentID == revision.documentID, originalSourceDigest == revision.sourceDigest,
              effectiveDigest == coreDigest, confirmation.sourceDigest == originalSourceDigest,
              confirmation.compositionDigest == manifestDigest, self.provenance == provenance,
              confirmation.sourceArchives.contains(where: { $0.id == originalDocumentID && $0.role == "nativeConfiguration" && $0.digest == originalSourceDigest }),
              confirmation.enabledLayers.allSatisfy({ layer in confirmation.sourceArchives.contains { $0.id == layer.id && $0.role == "nativeOverlayDefinition" && $0.digest == layer.sourceDigest } }) else {
            throw NativeRuntimeFailure("composedIdentity", "有效配置缺少原文件、層來源或明確確認綁定")
        }
    }
}
package struct NativeSnapshotDescriptor: Codable, Sendable, Equatable {
    package let revision: NativeRuntimeRevision
    package let byteCount: UInt64, sourceDigest: String, coreDigest: String
    package let representation: String, coreManifestDigest: String
    package let directory: NativeDirectoryPin
    package let assets: [NativeRuntimeAsset], listeners: [NativeListenerExpectation]
    package let overlayProvenance: [String]
    package var resources: [NativeRuntimeResource]? = nil
    package var coreOutputs: [NativeCoreOutputAuthorization]? = nil
    package var workDirectorySelection: NativeWorkDirectoryRecord? = nil
    package var composedProof: NativeComposedConfigurationProof? = nil
    package init(revision: NativeRuntimeRevision, byteCount: UInt64, sourceDigest: String, coreDigest: String,
                 coreManifestDigest: String, directory: NativeDirectoryPin, assets: [NativeRuntimeAsset] = [],
                 listeners: [NativeListenerExpectation] = []) {
        self.revision = revision; self.byteCount = byteCount; self.sourceDigest = sourceDigest; self.coreDigest = coreDigest
        representation = "original-jsonc"; self.coreManifestDigest = coreManifestDigest; self.directory = directory
        self.assets = assets; self.listeners = listeners; overlayProvenance = []
    }
    package init(composed revision: NativeRuntimeRevision, byteCount: UInt64, proof: NativeComposedConfigurationProof,
                 coreManifestDigest: String, directory: NativeDirectoryPin, assets: [NativeRuntimeAsset] = [], listeners: [NativeListenerExpectation] = []) {
        self.revision = revision; self.byteCount = byteCount; sourceDigest = revision.sourceDigest; coreDigest = proof.effectiveDigest
        representation = "composed-jsonc-v1"; self.coreManifestDigest = coreManifestDigest; self.directory = directory
        self.assets = assets; self.listeners = listeners; overlayProvenance = proof.provenance; composedProof = proof
    }
    package func verifyRepresentation() throws {
        guard byteCount > 0, revision.sourceDigest == sourceDigest else { throw NativeRuntimeFailure("snapshotIdentity", "原生來源與 revision 不符") }
        switch representation {
        case "original-jsonc":
            guard sourceDigest == coreDigest, overlayProvenance.isEmpty, composedProof == nil else {
                throw NativeRuntimeFailure("snapshotIdentity", "原文表示不可帶合成配置或 provenance")
            }
        case "composed-jsonc-v1":
            guard !overlayProvenance.isEmpty, let composedProof else {
                throw NativeRuntimeFailure("composedIdentity", "尚未確認有效層配置")
            }
            try composedProof.verify(revision: revision, coreDigest: coreDigest, manifestDigest: coreManifestDigest, provenance: overlayProvenance)
        default:
            throw NativeRuntimeFailure("snapshotIdentity", "不支援的有效配置表示")
        }
    }
    package var fingerprint: String { NativeWire.digest(try! NativeWire.canonical(self)) }
}

package struct NativeProductNotificationPayload: Codable, Sendable, Equatable {
    package let title: String
    package let subtitle: String?
    package let body: String
    package let category: String
    package let createdAt: Date
    package init(title: String, subtitle: String? = nil, body: String, category: String = "runtime", createdAt: Date = Date()) {
        self.title = title; self.subtitle = subtitle; self.body = body; self.category = category; self.createdAt = createdAt
    }
}

package struct NativeNodeConnectivityRequest: Codable, Sendable, Equatable {
    package var tags: [String]
    package var testURL: String
    package var timeoutMs: Int

    package init(tags: [String], testURL: String, timeoutMs: Int) {
        self.tags = tags
        self.testURL = testURL
        self.timeoutMs = timeoutMs
    }
}

package struct NativeNodeConnectivityResult: Codable, Sendable, Equatable, Identifiable {
    package let tag: String
    package let reachable: Bool
    package let latencyMs: Int?
    package let handshakeMs: Int?
    package let tcpHandshakeMs: Int?
    package let tlsHandshakeMs: Int?
    package let round1Ms: Int?
    package let round2Ms: Int?
    package let httpStatus: Int?
    package let connectionReused: Bool
    package let testURL: String
    package let testedAtUnixMs: Int64
    package let errorCode: String?
    package let errorMessage: String?

    package var id: String { tag }

    package init(
        tag: String,
        reachable: Bool,
        latencyMs: Int? = nil,
        handshakeMs: Int? = nil,
        tcpHandshakeMs: Int? = nil,
        tlsHandshakeMs: Int? = nil,
        round1Ms: Int? = nil,
        round2Ms: Int? = nil,
        httpStatus: Int? = nil,
        connectionReused: Bool = false,
        testURL: String = "http://cp.cloudflare.com/generate_204",
        testedAtUnixMs: Int64 = 0,
        errorCode: String? = nil,
        errorMessage: String? = nil
    ) {
        self.tag = tag
        self.reachable = reachable
        self.latencyMs = latencyMs
        self.handshakeMs = handshakeMs
        self.tcpHandshakeMs = tcpHandshakeMs
        self.tlsHandshakeMs = tlsHandshakeMs
        self.round1Ms = round1Ms
        self.round2Ms = round2Ms
        self.httpStatus = httpStatus
        self.connectionReused = connectionReused
        self.testURL = testURL
        self.testedAtUnixMs = testedAtUnixMs
        self.errorCode = errorCode
        self.errorMessage = errorMessage
    }
}

/// Control messages contain metadata only. Configuration bytes use XND1 frames.
package struct NativeControl: Codable, Sendable {
    package var major = NativeWire.major, minor = NativeWire.minor
    package var tunConfirmation: String? = nil
    package var command: String
    package var sessionID: UUID, operationID: UUID
    package var transferID: UUID?, snapshotID: UUID?, targetOperationID: UUID?
    package var metadataID: UUID?, parentOperationID: UUID?, declaredLength: UInt64?, declaredDigest: String?
    package var manifestDigest: String?
    package var descriptor: NativeSnapshotDescriptor?
    package var expectedRevision: NativeRuntimeRevision?
    package var script: NativeScriptRequest? = nil
    package var connectivityRequest: NativeNodeConnectivityRequest? = nil
    package var forcePFCheck: Bool? = nil
    // Original receiver bytes, never encoded as a protocol field.
    package var originalReceivedBytes: Data? = nil
    private enum CodingKeys: String, CodingKey {
        case major, minor, tunConfirmation, command, sessionID, operationID, transferID, snapshotID, targetOperationID
        case metadataID, parentOperationID, declaredLength, declaredDigest, manifestDigest, descriptor, expectedRevision
        case script, connectivityRequest, forcePFCheck
    }
    package init(_ command: String, sessionID: UUID, operationID: UUID = UUID()) {
        self.command = command; self.sessionID = sessionID; self.operationID = operationID
    }
    package var fingerprint: String { NativeWire.digest(try! NativeWire.canonical(self)) }
}

package struct NativeProcessReceipt: Codable, Sendable {
    package var pid: Int32, instanceID: UUID, executableSHA256: String, cdhash: String
    package var startedAt: UInt64?, bootID: String?
    package var inputLength: UInt64, inputSHA256: String
    package var cwd: NativeDirectoryPin
    package var exitStatus: Int32?, reaped: Bool
    package var alive: Bool, ready: Bool
    package init(pid: Int32, instanceID: UUID, executableSHA256: String, cdhash: String,
                 startedAt: UInt64?, bootID: String?, inputLength: UInt64, inputSHA256: String,
                 cwd: NativeDirectoryPin, exitStatus: Int32?, reaped: Bool, alive: Bool, ready: Bool) {
        self.pid = pid; self.instanceID = instanceID; self.executableSHA256 = executableSHA256; self.cdhash = cdhash
        self.startedAt = startedAt; self.bootID = bootID; self.inputLength = inputLength; self.inputSHA256 = inputSHA256
        self.cwd = cwd; self.exitStatus = exitStatus; self.reaped = reaped; self.alive = alive; self.ready = ready
    }
}

package struct NativeRuntimeCoreResponsibility: Codable, Sendable, Equatable {
    package let claim: NativeCoreArbiter.Observation?
    package let retainedChildren, checkingChildren: [UUID]
    package let state: String
    package let retainedPreparations: [UUID]?
    package init(claim: NativeCoreArbiter.Observation?, retainedChildren: [UUID], checkingChildren: [UUID], state: String, retainedPreparations: [UUID]? = nil) {
        self.claim = claim; self.retainedChildren = retainedChildren; self.checkingChildren = checkingChildren
        self.state = state; self.retainedPreparations = retainedPreparations
    }
}

package struct NativeRuntimeReceipt: Codable, Sendable {
    package var major = NativeWire.major
    package var script: NativeScriptReply? = nil
    package var scriptResponsibilityRetained: Bool? = nil
    package var ownerEpoch: UUID? = nil
    package var sessionID: UUID, operationID: UUID
    package var tun: NativeTUNResponse? = nil
    package var stage: String
    package var code: String?, message: String?
    package var transferID: UUID?, snapshotID: UUID?, fingerprint: String?
    package var metadataID: UUID?, descriptorFingerprint: String?, assetCount: Int?, listenerCount: Int?
    package var descriptorRevision: NativeRuntimeRevision?, descriptorByteCount: UInt64?, descriptorSourceDigest: String?
    package var descriptorDirectory: NativeDirectoryPin?
    package var descriptor: NativeSnapshotDescriptor?
    package var receivedOffset: UInt64 = 0, rawFrameBytes: UInt64 = 0
    package var chunkLimit = NativeWire.chunkLimit, window = 1, activeTransferLimit = 2
    package var ownedBytes: UInt64 = 0, byteBudget: UInt64 = 0
    package var fileDescriptorBudget: UInt64 = 0
    package var transferIdleSeconds = 60, operationCapacity = 4096
    package var retainedReceiptBytes: UInt64 = 0, receiptByteBudget: UInt64 = 2 * 1024 * 1024
    package var check: NativeProcessReceipt?, worker: NativeProcessReceipt?, priorWorker: NativeProcessReceipt?
    package var failedStartupChildren: [NativeRuntimeStartupFailure]?
    package var executionBinding: NativeExecutionBinding?
    package var priorExecutionBinding: NativeExecutionBinding?
    package var currentExecutionBinding: NativeExecutionBinding?
    package var backendBinding: NativeBackendBinding?
    package var coreResponsibility: NativeRuntimeCoreResponsibility?
    package var originalOperationID: UUID?, originalSessionID: UUID?, currentSnapshotID: UUID?
    package var currentWorker: NativeProcessReceipt?, currentSourceDigest: String?
    package var agentPID: Int32?, peerPID: Int32?, effectiveUID: UInt32?
    package var peerRequirement: String?, serviceRequirement: String?, manifestDigest: String?
    package var cancellationAccepted = false, childrenJoined = false
    package var diagnostics: String?
    package var outputObservations: [NativeCoreOutputObservation]? = nil
    package var notifications: [NativeProductNotificationPayload]? = nil
    package var reloadMode: String? = nil
    package var timingMs: [String: Int]? = nil
    package var connectivityResults: [NativeNodeConnectivityResult]? = nil
    package init(sessionID: UUID, operationID: UUID, stage: String) {
        self.sessionID = sessionID; self.operationID = operationID; self.stage = stage
    }
    package var successful: Bool { code == nil }
}

extension NativeWire {
    package static func summary(_ input: NativeRuntimeReceipt) -> NativeRuntimeReceipt {
        var value = input
        if let descriptor = value.descriptor {
            value.descriptorFingerprint = descriptor.fingerprint; value.descriptorRevision = descriptor.revision
            value.descriptorByteCount = descriptor.byteCount; value.descriptorSourceDigest = descriptor.sourceDigest
            value.descriptorDirectory = descriptor.directory
            value.assetCount = descriptor.assets.count; value.listenerCount = descriptor.listeners.count
            value.descriptor = nil
        }
        return value
    }
    package static func receiptData(_ input: NativeRuntimeReceipt) throws -> Data {
        var value = input
        if let descriptor = value.descriptor {
            value.descriptorFingerprint = descriptor.fingerprint
            value.assetCount = descriptor.assets.count; value.listenerCount = descriptor.listeners.count
            if try canonical(descriptor).count > controlLimit / 2 { value = summary(value) }
        }
        if value.descriptor != nil, try canonical(value).count > controlLimit {
            value = summary(value)
        }
        return try encode(value)
    }
}

@objc(XiliuNativeDocumentXPC) package protocol NativeDocumentXPC {
    func control(_ metadata: Data, reply: @escaping @Sendable (Data) -> Void)
    func pushChunk(_ frame: Data, reply: @escaping @Sendable (Data) -> Void)
    func observe(_ metadata: Data, reply: @escaping @Sendable (Data) -> Void)
    func tools(_ metadata: Data, reply: @escaping @Sendable (Data) -> Void)
}
