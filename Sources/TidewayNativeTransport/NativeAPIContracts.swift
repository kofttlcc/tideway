import Foundation

package struct NativeAPIBinding: Codable, Sendable, Equatable {
    package let snapshotID: UUID, workerID: UUID, revision: NativeRuntimeRevision
    package let sourceDigest: String
    package init(snapshotID: UUID, workerID: UUID, revision: NativeRuntimeRevision, sourceDigest: String) {
        self.snapshotID = snapshotID
        self.workerID = workerID
        self.revision = revision
        self.sourceDigest = sourceDigest
    }
}
package struct NativeAPIChoice: Codable, Sendable, Identifiable {
    package let id: String, label: String, availability: String
    package var nativeListen: String?, nativePort: UInt16?, tlsEnabled: Bool?, tlsServerName: String?, sourcePointer: String?
    package var candidateCount: Int?, mappingConfirmed: Bool?
    package init(id: String, label: String, availability: String, nativeListen: String? = nil, nativePort: UInt16? = nil, tlsEnabled: Bool? = nil,
                 tlsServerName: String? = nil, sourcePointer: String? = nil, candidateCount: Int? = nil, mappingConfirmed: Bool? = nil) {
        self.id=id;self.label=label;self.availability=availability;self.nativeListen=nativeListen;self.nativePort=nativePort;self.tlsEnabled=tlsEnabled
        self.tlsServerName=tlsServerName;self.sourcePointer=sourcePointer;self.candidateCount=candidateCount;self.mappingConfirmed=mappingConfirmed
    }
}
package struct NativeAPIListenerChoice: Codable, Sendable, Identifiable {
    package let id: String, host: String, port: UInt16, ipv6: Bool, display: String, connectionHost: String
}
package struct NativeAPIConnectionOptions: Codable, Sendable, Equatable {
    package var serverName = "", publicAnchors: [Data] = [], clientIdentityReference: Data?
    package var confirmUncertainMapping = false
    package init() {}
}
package enum NativeAPIStreamProfile: String, Codable, Sendable, Equatable {
    case full
    case statusOnly
    case paused
}

package struct NativeAPIRequest: Codable, Sendable {
    package let sessionID: UUID
    package var id = UUID(), command: String
    package var binding: NativeAPIBinding?, choice: String?, channel: UUID?, eventID: UUID?, offset: Int?
    package var method: String?, message: Data?, originalID: UUID?
    package var userConfirmedSensitive = false
    package var listenerID: String?, discoveryDigest: String?, connectionOptions: NativeAPIConnectionOptions?
    package var lastDiagnosticsRevision: UInt64? = nil
    package var streamProfile: NativeAPIStreamProfile? = nil
    package init(_ command: String, sessionID: UUID) { self.command = command; self.sessionID = sessionID }
}
package struct NativeAPIEvent: Codable, Sendable, Identifiable {
    package let id: UUID, method: String, length: Int, digest: String, at: Date, sequence: UInt64
    package var code: String?
    package var operationID: UUID?
}
package struct NativeAPIReply: Codable, Sendable {
    package var sessionID: UUID, id: UUID
    package var originalID: UUID?, currentBinding: NativeAPIBinding?, acknowledged = false, originalWorkerRetired = false
    package var binding: NativeAPIBinding?, choices: [NativeAPIChoice] = [], channel: UUID?
    package var events: [NativeAPIEvent] = [], data: Data?, nextOffset: Int?, complete = false
    package var code: String?, message: String?, stdout: String?
    package var diagnosticsRevision: UInt64? = nil
    package var specialized: NativeSpecializedReceipt?
    package var listeners: [NativeAPIListenerChoice] = [], discoveryDigest: String?, selectedListener: NativeAPIListenerChoice?
    package var activeStreams = 0, retainedBytes = 0, byteBudget = NativeAPIHub.byteBudget
    package var successful: Bool { code == nil }
}
package struct NativeAPIEndpoint: Sendable {
    let choice: NativeAPIChoice, port: UInt16, ipv6: Bool, secret: String
    let host: String, tlsEnabled: Bool, options: NativeAPIConnectionOptions
    let listener: NativeOwnedTCPSocket?, owner: (any NativeWorker)?
    var expectedCoreVersion = "1.14.2"
    package init(choice: NativeAPIChoice, port: UInt16, ipv6: Bool, secret: String) {
        self.choice=choice;self.port=port;self.ipv6=ipv6;self.secret=secret;host=ipv6 ? "::1":"127.0.0.1";tlsEnabled=false;options = .init();listener=nil;owner=nil
    }
    package init(choice: NativeAPIChoice, secret: String, listener: NativeOwnedTCPSocket, owner: any NativeWorker, options: NativeAPIConnectionOptions) {
        self.choice=choice;self.secret=secret;self.listener=listener;self.owner=owner;self.options=options
        host=listener.connectHost;port=listener.port;ipv6=listener.ipv6;tlsEnabled=choice.tlsEnabled ?? false
    }
    func verify() async throws {
        guard let owner, let listener else { throw NativeRuntimeFailure("apiOwnershipUnavailable", "API 連線缺少自有 worker／listener 歸屬") }
        try await owner.verifyOwnedListener(listener)
    }
    var listenerChoice: NativeAPIListenerChoice? {
        listener.map { .init(id:$0.identity,host:$0.host,port:$0.port,ipv6:$0.ipv6,display:$0.display,connectionHost:$0.connectHost) }
    }
}
