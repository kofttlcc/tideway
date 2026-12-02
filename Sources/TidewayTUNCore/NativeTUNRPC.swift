import Foundation
import NativeListenerBridge

@objc package protocol NativeTUNXPC {
    func execute(_ bytes:Data,reply:@escaping @Sendable(Data)->Void)
    func registerOriginAgentSocket(_ session:String,socket:FileHandle,reply:@escaping @Sendable(Bool)->Void)
}
package struct NativeTUNRequest:Codable,Sendable {
    package var format=1
    package var id=UUID()
    package var command:String,session:UUID,instance:UUID?,worker:UUID?
    package var digest:String?,length:Int?,offset:Int?,data:Data?,listeners:[NativeListenerExpectation]?
    package var sockets:[Data]?,localHost:String?,localPort:UInt16?,remoteHost:String?
    package var connectivityRequest: NativeNodeConnectivityRequest? = nil
    package var forcePFCheck: Bool? = nil
    package init(_ command:String,session:UUID){self.command=command;self.session=session}
}
package struct NativeTUNHealthReport: Codable, Equatable, Sendable {
    package var helperReachable: Bool
    package var leaseActive: Bool
    package var workerAlive: Bool
    package var utunFDOwned: Bool
    package var utunInterfaceUp: Bool
    package var utunAddressMatched: Bool
    package var routesIntact: Bool
    package var dnsIntact: Bool
    package var pfAnchorIntact: Bool
    package var networkScopeChanged: Bool
    package var otherVPNConflict: Bool
    package var utunName: String?
    package var missingRouteKeys: [String]
    package var repairedComponents: [String]
    package var wakeGraceActive: Bool
    package var detail: String?

    package init(
        helperReachable: Bool,
        leaseActive: Bool,
        workerAlive: Bool,
        utunFDOwned: Bool,
        utunInterfaceUp: Bool,
        utunAddressMatched: Bool,
        routesIntact: Bool,
        dnsIntact: Bool,
        pfAnchorIntact: Bool,
        networkScopeChanged: Bool,
        otherVPNConflict: Bool,
        utunName: String? = nil,
        missingRouteKeys: [String] = [],
        repairedComponents: [String] = [],
        wakeGraceActive: Bool = false,
        detail: String? = nil
    ) {
        self.helperReachable = helperReachable
        self.leaseActive = leaseActive
        self.workerAlive = workerAlive
        self.utunFDOwned = utunFDOwned
        self.utunInterfaceUp = utunInterfaceUp
        self.utunAddressMatched = utunAddressMatched
        self.routesIntact = routesIntact
        self.dnsIntact = dnsIntact
        self.pfAnchorIntact = pfAnchorIntact
        self.networkScopeChanged = networkScopeChanged
        self.otherVPNConflict = otherVPNConflict
        self.utunName = utunName
        self.missingRouteKeys = missingRouteKeys
        self.repairedComponents = repairedComponents
        self.wakeGraceActive = wakeGraceActive
        self.detail = detail
    }

    package var isFullyHealthy: Bool {
        helperReachable
            && leaseActive
            && workerAlive
            && utunFDOwned
            && utunInterfaceUp
            && utunAddressMatched
            && routesIntact
            && dnsIntact
            && pfAnchorIntact
            && !otherVPNConflict
    }

    package var canRepairInPlace: Bool {
        helperReachable
            && leaseActive
            && workerAlive
            && utunFDOwned
            && !otherVPNConflict
            && (!isFullyHealthy || networkScopeChanged)
    }
}

package struct NativeTUNResponse:Codable,Sendable {
    package var format=1
    package var id:UUID,session:UUID,instance:UUID,command:String
    package var executionBinding:NativeExecutionBinding? = nil
    package var stage:String
    package var code:String?,message:String?,worker:NativeProcessReceipt?,nextOffset:Int?
    package var joined=false
    package var sockets:[Data]?,proofs:[NativeAPIConnectionProof]?,journalPhase:String?,preserved:[String]?
    package var diagnostics:String?
    package var connectivityResults: [NativeNodeConnectivityResult]? = nil
    package var health: NativeTUNHealthReport? = nil
    // Receiver-only original bytes, excluded from every wire encoder.
    package var originalReceivedBytes:Data? = nil
    private enum CodingKeys:String,CodingKey {
        case format,id,session,instance,command,executionBinding,stage,code,message,worker,nextOffset,joined,sockets,proofs,journalPhase,preserved,diagnostics,connectivityResults,health
    }
    package init(
        format: Int = 1,
        id: UUID,
        session: UUID,
        instance: UUID,
        command: String,
        executionBinding: NativeExecutionBinding? = nil,
        stage: String,
        code: String? = nil,
        message: String? = nil,
        worker: NativeProcessReceipt? = nil,
        nextOffset: Int? = nil,
        joined: Bool = false,
        sockets: [Data]? = nil,
        proofs: [NativeAPIConnectionProof]? = nil,
        journalPhase: String? = nil,
        preserved: [String]? = nil,
        diagnostics: String? = nil,
        connectivityResults: [NativeNodeConnectivityResult]? = nil,
        health: NativeTUNHealthReport? = nil,
        originalReceivedBytes: Data? = nil
    ) {
        self.format = format
        self.id = id
        self.session = session
        self.instance = instance
        self.command = command
        self.executionBinding = executionBinding
        self.stage = stage
        self.code = code
        self.message = message
        self.worker = worker
        self.nextOffset = nextOffset
        self.joined = joined
        self.sockets = sockets
        self.proofs = proofs
        self.journalPhase = journalPhase
        self.preserved = preserved
        self.diagnostics = diagnostics
        self.connectivityResults = connectivityResults
        self.health = health
        self.originalReceivedBytes = originalReceivedBytes
    }
    package var successful:Bool{code==nil}
    package var isActiveAndHealthy: Bool {
        guard !joined, code == nil else { return false }
        let healthyStages: Set<String> = ["effective", "active", "observed", "verified", "uploading"]
        guard healthyStages.contains(stage) else { return false }
        if let journalPhase, journalPhase != "active" { return false }
        if let health, !health.isFullyHealthy { return false }
        return true
    }
}
package enum NativeTUNWire {
    package static let limit=768*1024,page=256*1024
    package static func encode<T:Encodable>(_ value:T)throws->Data{let d=try NativeWire.canonical(value);guard d.count<=limit else{throw NativeRuntimeFailure("tunFrameLimit","TUN XPC 訊息超過界線")};return d}
    package static func decode<T:Decodable>(_ type:T.Type,_ data:Data)throws->T{guard !data.isEmpty,data.count<=limit else{throw NativeRuntimeFailure("tunFrameLimit","TUN XPC 訊息界線不符")};return try JSONDecoder().decode(type,from:data)}
    package static func socket(_ socket:NativeOwnedTCPSocket)->Data{withUnsafeBytes(of:socket.raw){Data($0)}}
    package static func socket(_ data:Data)throws->NativeOwnedTCPSocket {
        guard data.count==MemoryLayout<XNObservedTCPSocket>.size else{throw NativeRuntimeFailure("tunSocketIdentity","socket 綁定 ABI 不符")}
        var raw=XNObservedTCPSocket();withUnsafeMutableBytes(of:&raw){_ = data.copyBytes(to:$0)};return .init(raw:raw)
    }
}
