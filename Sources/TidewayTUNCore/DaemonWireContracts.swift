import Foundation
import CryptoKit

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

package struct NativeRuntimeFailure: Error, Sendable, Equatable, CustomStringConvertible {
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
        guard result.serviceName.hasPrefix("local.tideway.native.runtime."),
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

package struct NativeListenerExpectation: Codable, Sendable, Hashable {
    package let port: UInt16, udp: Bool, ipv6: Bool
    package init(port: UInt16, udp: Bool = false, ipv6: Bool = false) { self.port = port; self.udp = udp; self.ipv6 = ipv6 }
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
