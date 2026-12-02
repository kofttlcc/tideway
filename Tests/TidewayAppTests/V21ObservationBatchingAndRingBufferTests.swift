import Combine
import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeTransport
import TidewayTUNCore

@Suite("V21 Observation Batching, >32 MiB Ring Buffer & Monotonic Sequence Stress", .serialized)
struct V21ObservationBatchingAndRingBufferTests {
    private static func makeConnectionBody(
        id: String,
        createdAt: UInt64,
        closedAt: UInt64 = 0,
        uplink: UInt64 = 128,
        downlink: UInt64 = 256
    ) -> Data {
        var raw = Data()
        raw += ProtoMessage.field(1, id)
        raw += ProtoMessage.field(2, "tun-in")
        raw += ProtoMessage.field(3, "tun")
        raw += ProtoMessage.field(5, "tcp")
        raw += ProtoMessage.field(6, "198.18.0.1:53000")
        raw += ProtoMessage.field(7, "93.184.216.34:443")
        raw += ProtoMessage.field(8, "batch.v21.test")
        raw += ProtoMessage.field(12, createdAt)
        if closedAt > 0 {
            raw += ProtoMessage.field(13, closedAt)
        }
        raw += ProtoMessage.field(16, uplink)
        raw += ProtoMessage.field(17, downlink)
        raw += ProtoMessage.field(18, "route_final")
        raw += ProtoMessage.field(19, "ProxyNode")
        return raw
    }

    private static func makeAPIEvent(method: String, payload: Data, sequence: UInt64) -> NativeAPIEvent {
        NativeAPIEvent(
            id: UUID(),
            method: method,
            length: payload.count,
            digest: NativeWire.digest(payload),
            at: Date(),
            sequence: sequence
        )
    }

    @Test("Batched 1,000-connection SubscribeConnections frame coalesces into a single @Published update")
    @MainActor
    func batchedConnectionUpdatesCoalescePublishedEmissions() throws {
        let observation = NativeAppObservation()
        var publishCount = 0
        let cancellable = observation.$connections
            .dropFirst()
            .sink { _ in
                publishCount += 1
            }
        defer { cancellable.cancel() }

        var frame = Data()
        for idx in 0..<1_000 {
            let connID = "conn-v21-\(idx)"
            let body = Self.makeConnectionBody(
                id: connID,
                createdAt: UInt64(1_760_000_000 + idx),
                uplink: UInt64(idx * 10),
                downlink: UInt64(idx * 20)
            )
            let item = ProtoMessage.field(2, connID) + ProtoMessage.field(3, body)
            frame += ProtoMessage.field(1, item)
        }

        let event = Self.makeAPIEvent(method: "SubscribeConnections", payload: frame, sequence: 1)
        try observation.ingestForTesting(event, bytes: frame)

        let totalConnections = observation.connections.count
        let activeCount = observation.activeConnectionCount
        let revision = observation.connectionsRevision
        let lastUplink = observation.connections["conn-v21-999"]?.uplink

        #expect(publishCount <= 5)
        #expect(totalConnections == 1_000)
        #expect(activeCount == 1_000)
        #expect(revision == 1)
        #expect(lastUplink == 9_990)
    }

    @Test("Streaming >34 MiB of log payloads remains strictly bounded <= 32 MiB with monotonic sequence offsets")
    @MainActor
    func over32MiBRingBufferEnforcesCapAndMonotonicSequences() throws {
        let observation = NativeAppObservation()
        let lineBody = String(repeating: "A", count: 500)
        var totalIngestedBytes = 0
        var seq: UInt64 = 1

        // 700 batches * 100 lines * ~512 bytes ~= 35.8 MiB total ingested
        while totalIngestedBytes < 34 * 1024 * 1024 {
            var frame = Data()
            for j in 0..<100 {
                let text = "seq-\(seq)-\(j) \(lineBody)"
                let entry = ProtoMessage.field(1, UInt64(4)) + ProtoMessage.field(2, text)
                frame += ProtoMessage.field(1, entry)
                totalIngestedBytes += text.utf8.count
            }
            let event = Self.makeAPIEvent(method: "SubscribeLog", payload: frame, sequence: seq)
            try observation.ingestForTesting(event, bytes: frame)
            seq += 1
        }

        let retainedBytes = observation.retainedDisplayedLogBytes
        let retainedCount = observation.logs.count
        let baseSeq = observation.logBaseSequence
        let filtered = observation.filteredLogs

        #expect(totalIngestedBytes >= 34 * 1024 * 1024)
        #expect(retainedBytes <= 32 * 1024 * 1024)
        #expect(retainedBytes <= NativeAPIHub.byteBudget)
        #expect(retainedCount > 0)
        #expect(retainedCount <= TidewayLogPruner.defaultSoftLineCap)
        #expect(baseSeq > 0)

        var previousOffset = -1
        for entry in filtered {
            #expect(entry.offset > previousOffset)
            previousOffset = entry.offset
        }
    }

    @Test("Standby stream profile transitions and non-recoverable disconnect gating avoid duplicate reconnect loops")
    @MainActor
    func standbyProfileAndDisconnectGuardPreventDuplicateReconnects() async {
        let observation = NativeAppObservation()
        let workerID = UUID()
        let digest = String(repeating: "a", count: 64)
        let revision = NativeRuntimeRevision(
            documentID: UUID(),
            savedRevision: 1,
            draftGeneration: 1,
            identityGeneration: 1,
            sourceDigest: digest,
            sidecarDigest: digest,
            assetBaseDigest: digest
        )
        let binding = NativeAPIBinding(
            snapshotID: UUID(),
            workerID: workerID,
            revision: revision,
            sourceDigest: digest
        )

        await observation.setStandbyMode(true, keepStatusStream: true)
        let statusOnlyProfile = observation.currentStreamProfile
        #expect(statusOnlyProfile == .statusOnly)

        await observation.setStandbyMode(true, keepStatusStream: false)
        let pausedProfile = observation.currentStreamProfile
        #expect(pausedProfile == .paused)

        await observation.setStandbyMode(false, keepStatusStream: false)
        let fullProfile = observation.currentStreamProfile
        #expect(fullProfile == .full)

        observation.seedStateForTesting(
            binding: binding,
            channel: nil,
            errors: ["channel": "grpc16"]
        )
        let blocked = observation.shouldBlockAutoReconnect(workerID: workerID, sourceDigest: binding.sourceDigest)
        #expect(blocked == true)
        #expect(NativeAppObservation.isRecoverableChannelDisconnect("grpc16") == false)
        #expect(NativeAppObservation.isRecoverableChannelDisconnect("apiDisconnected") == true)
    }
}
