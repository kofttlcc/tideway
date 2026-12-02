import Foundation
import Darwin
import TidewayCore

private final class RuntimePeerObservationCache: @unchecked Sendable {
    private struct PeerKey: Hashable {
        let pid: Int32
        let startedAt: UInt64
        let execVersion: UInt32
    }

    private let lock = NSLock()
    private var entries: [PeerKey: ProcessExecutionObservation] = [:]
    private var order: [PeerKey] = []
    private var lastPinRevalidateNsec: UInt64 = 0
    private let pinTTLSeconds: TimeInterval = 10.0

    func verifyPeer(
        pid: Int32,
        expectedUID: UInt32,
        clientPin: NativeCodePin,
        servicePin: NativeCodePin
    ) throws -> ProcessExecutionObservation {
        let now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
        let shouldRevalidatePins = lock.withLock {
            lastPinRevalidateNsec == 0 || now < lastPinRevalidateNsec || (now &- lastPinRevalidateNsec) >= UInt64(pinTTLSeconds * 1_000_000_000.0)
        }
        if shouldRevalidatePins {
            try clientPin.revalidate()
            try servicePin.revalidate()
            lock.withLock {
                lastPinRevalidateNsec = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
            }
        }

        let candidates = lock.withLock {
            entries.filter { $0.key.pid == pid }
        }
        for (key, cached) in candidates {
            if cached.uid == expectedUID,
               cached.euid == expectedUID,
               (try? cached.revalidate(maxCodeCheckAgeSeconds: 8.0)) != nil {
                return cached
            }
            lock.withLock {
                entries.removeValue(forKey: key)
                order.removeAll { $0 == key }
            }
        }

        let fresh = try ProcessExecutionObservation.observe(
            pid: pid,
            expectedUID: expectedUID,
            expectedExecutable: clientPin.binary,
            expectedSHA256: clientPin.sha256,
            expectedCDHash: clientPin.cdhash,
            expectedRequirement: clientPin.requirement
        )
        try fresh.revalidate(maxCodeCheckAgeSeconds: 8.0)
        let key = PeerKey(pid: fresh.identity.pid, startedAt: fresh.identity.startedAt, execVersion: fresh.executionVersion)
        lock.withLock {
            if entries[key] == nil {
                if order.count >= 16, let evicted = order.first {
                    order.removeFirst()
                    entries.removeValue(forKey: evicted)
                }
                order.append(key)
            }
            entries[key] = fresh
        }
        return fresh
    }
}

private actor RuntimePeerAuthenticator {
    private let pid: Int32
    private let expectedUID: UInt32
    private let clientPin: NativeCodePin
    private let servicePin: NativeCodePin
    private let cache: RuntimePeerObservationCache
    private var verified: ProcessExecutionObservation?
    private var inFlight: Task<ProcessExecutionObservation, Error>?

    init(
        pid: Int32,
        expectedUID: UInt32,
        clientPin: NativeCodePin,
        servicePin: NativeCodePin,
        cache: RuntimePeerObservationCache
    ) {
        self.pid = pid
        self.expectedUID = expectedUID
        self.clientPin = clientPin
        self.servicePin = servicePin
        self.cache = cache
    }

    func ensureVerified() async throws -> ProcessExecutionObservation {
        if let verified {
            try verified.revalidateForBoundConnection()
            return verified
        }
        if let inFlight {
            let obs = try await inFlight.value
            verified = obs
            return obs
        }
        let task = Task.detached(priority: .userInitiated) { [pid, expectedUID, clientPin, servicePin, cache] in
            try cache.verifyPeer(
                pid: pid,
                expectedUID: expectedUID,
                clientPin: clientPin,
                servicePin: servicePin
            )
        }
        inFlight = task
        do {
            let obs = try await task.value
            verified = obs
            inFlight = nil
            return obs
        } catch {
            inFlight = nil
            throw error
        }
    }
}

package final class NativeRuntimeListener: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    package let owner: NativeRuntimeOwner
    private let clientPin: NativeCodePin, servicePin: NativeCodePin
    private let listener = NSXPCListener.service()
    private let peerCache = RuntimePeerObservationCache()

    package init(appContents: URL, serviceBinary: URL) throws {
        guard geteuid() != 0 else { throw NativeRuntimeFailure("identityMismatch", "NativeRuntimeAgent 必須以一般使用者執行") }
        let manifest = try NativeRuntimeManifest.load(contents: appContents)
        let client = appContents.appendingPathComponent("MacOS/TidewayApp")
        clientPin = try NativeCodePin.inspect(client)
        servicePin = try NativeCodePin.inspect(serviceBinary)
        let expectedCoreSHA = manifest.workerSHA256 ?? manifest.coreSHA256
        guard expectedCoreSHA == manifest.coreSHA256 else {
            throw NativeRuntimeFailure("identityMismatch", "NativeRuntime.json coreSHA256 與 workerSHA256 不一致")
        }
        let core = try NativeCodePin.inspect(
            appContents.appendingPathComponent("Helpers/NativeCoreWorker"),
            expectedSHA256: expectedCoreSHA
        )
        let compositions = try NativeCompatibleRegistry.load(contents: appContents)
        // Acquire the listener only after every earlier throwing preparation.
        owner = NativeRuntimeOwner(manifest: manifest, corePin: core, compositions: compositions, compositionContents: appContents)
        super.init()
        listener.delegate = self
    }

    package func resume() { listener.resume() }

    package func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let uid = connection.effectiveUserIdentifier
        let pid = connection.processIdentifier
        guard uid == geteuid(), uid != 0, pid > 0 else { return false }
        // Foundation constrains the connection's actual kernel peer; the
        // retained audit observation additionally binds UID/path/SHA/CDHash and
        // execution generation, preserving exact identity beyond same Team.
        connection.setCodeSigningRequirement(clientPin.requirement)
        guard (try? ProcessExecutionObservation.preflightPeer(
            pid: pid,
            expectedUID: uid,
            expectedExecutable: clientPin.binary
        )) != nil else { return false }

        let identity = NativeConnectionIdentity(
            id: UUID(),
            peerPID: pid,
            effectiveUID: uid,
            peerRequirement: clientPin.requirement,
            serviceRequirement: servicePin.requirement,
            appSHA: clientPin.sha256,
            agentSHA: servicePin.sha256
        )
        let authenticator = RuntimePeerAuthenticator(
            pid: pid,
            expectedUID: uid,
            clientPin: clientPin,
            servicePin: servicePin,
            cache: peerCache
        )
        let bridge = NativeRuntimeConnection(
            owner: owner,
            identity: identity,
            authenticator: authenticator,
            connection: connection
        )
        connection.exportedInterface = NSXPCInterface(with: NativeDocumentXPC.self)
        connection.exportedObject = bridge
        let cleanup: @Sendable () -> Void = { [owner, bridge, identity] in
            bridge.markInvalidated()
            Task { await owner.disconnected(identity.id) }
        }
        connection.invalidationHandler = cleanup
        connection.interruptionHandler = cleanup
        connection.resume()
        return true
    }
}

private final class NativeRuntimeConnection: NSObject, NativeDocumentXPC, @unchecked Sendable {
    let owner: NativeRuntimeOwner
    let identity: NativeConnectionIdentity
    private let authenticator: RuntimePeerAuthenticator
    private weak var connection: NSXPCConnection?
    private let stateLock = NSLock()
    private var invalidated = false

    init(
        owner: NativeRuntimeOwner,
        identity: NativeConnectionIdentity,
        authenticator: RuntimePeerAuthenticator,
        connection: NSXPCConnection
    ) {
        self.owner = owner
        self.identity = identity
        self.authenticator = authenticator
        self.connection = connection
    }

    var isInvalidated: Bool {
        stateLock.withLock { invalidated }
    }

    func markInvalidated() {
        stateLock.withLock {
            invalidated = true
        }
    }

    func control(_ metadata: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard !isInvalidated else {
            reply(Data())
            return
        }
        Task {
            guard !self.isInvalidated,
                  (try? await authenticator.ensureVerified()) != nil,
                  !self.isInvalidated else {
                connection?.invalidate()
                reply(Data())
                return
            }
            do {
                guard metadata.count <= NativeWire.controlLimit else {
                    throw NativeRuntimeFailure("controlLimit", "control metadata 超出固定界線")
                }
                let request = try NativeWire.decode(NativeControl.self, metadata)
                let receipt = await owner.control(request, identity: identity)
                reply((try? NativeWire.receiptData(receipt)) ?? Data())
            } catch {
                var receipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "rejected")
                receipt.code = "controlRejected"
                receipt.message = String(describing: error)
                reply((try? NativeWire.encode(receipt)) ?? Data())
            }
        }
    }
    func observe(_ metadata: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard !isInvalidated else {
            reply(Data())
            return
        }
        Task {
            guard !self.isInvalidated,
                  (try? await authenticator.ensureVerified()) != nil,
                  !self.isInvalidated else {
                connection?.invalidate()
                reply(Data())
                return
            }
            do {
                let request = try NativeWire.decode(NativeAPIRequest.self, metadata)
                let value = await owner.observe(request, identity: identity)
                reply((try? NativeWire.encode(value)) ?? Data())
            } catch { reply(Data()) }
        }
    }
    func pushChunk(_ frame: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard !isInvalidated else {
            reply(Data())
            return
        }
        Task {
            guard !self.isInvalidated,
                  (try? await authenticator.ensureVerified()) != nil,
                  !self.isInvalidated else {
                connection?.invalidate()
                reply(Data())
                return
            }
            let receipt = await owner.push(frame, identity: identity)
            reply((try? NativeWire.receiptData(receipt)) ?? Data())
        }
    }
    func tools(_ metadata: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard !isInvalidated else {
            reply(Data())
            return
        }
        Task {
            guard !self.isInvalidated,
                  (try? await authenticator.ensureVerified()) != nil,
                  !self.isInvalidated else {
                connection?.invalidate()
                reply(Data())
                return
            }
            do {
                let request = try NativeWire.decode(NativeToolRequest.self, metadata)
                let value = await owner.tools(request, identity: identity)
                do{reply(try NativeWire.encode(value))}catch{
                    var failure=NativeToolReply(sessionID:request.sessionID,id:request.id);failure.jobID=request.jobID
                    failure.code="toolReplyEncoding";failure.message="工具回覆無法編碼；請回讀原 job，禁止盲目重送。"
                    reply((try? NativeWire.encode(failure)) ?? Data())
                }
            } catch { reply(Data()) }
        }
    }
}
