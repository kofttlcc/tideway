import Foundation
import Testing
@testable import TidewayCore
@testable import TidewayNativeTransport

private enum BridgingTestFixtures {
    static func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("tideway-stats-bridging-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return dir
    }

    static func buildConnectionProto(
        id: String,
        network: String,
        domain: String,
        destination: String,
        uplink: UInt64,
        downlink: UInt64,
        closedAt: UInt64 = 0,
        rule: String,
        outbound: String,
        chain: [String],
        userID: UInt64? = nil,
        userName: String? = nil,
        processPath: String? = nil,
        packages: [String] = []
    ) -> Data {
        var proc = Data()
        if let userID { proc += ProtoMessage.field(2, userID) }
        if let userName { proc += ProtoMessage.field(3, userName) }
        if let processPath { proc += ProtoMessage.field(4, processPath) }
        for pkg in packages { proc += ProtoMessage.field(5, pkg) }

        var frame = Data()
        frame += ProtoMessage.field(1, id)
        frame += ProtoMessage.field(2, "mixed-in")
        frame += ProtoMessage.field(3, "mixed")
        frame += ProtoMessage.field(5, network)
        frame += ProtoMessage.field(6, "127.0.0.1:51000")
        frame += ProtoMessage.field(7, destination)
        frame += ProtoMessage.field(8, domain)
        frame += ProtoMessage.field(12, 1_700_000_000_000)
        if closedAt > 0 {
            frame += ProtoMessage.field(13, closedAt)
        }
        frame += ProtoMessage.field(16, uplink)
        frame += ProtoMessage.field(17, downlink)
        frame += ProtoMessage.field(18, rule)
        frame += ProtoMessage.field(19, outbound)
        for tag in chain {
            frame += ProtoMessage.field(21, Data(tag.utf8))
        }
        if !proc.isEmpty {
            frame += ProtoMessage.field(22, proc)
        }
        return frame
    }

    static func toSample(_ conn: NativeAPIConnection) -> TidewayTrafficConnectionSample {
        let identity = NativeProcessIdentityResolver.resolve(connection: conn)
        let uid: UInt32? = identity.userID.flatMap { $0 >= 0 ? UInt32($0) : nil }
        return TidewayTrafficConnectionSample(
            id: conn.id,
            uploadBytes: conn.uplink,
            downloadBytes: conn.downlink,
            processPath: conn.processPath,
            processDisplayName: identity.displayName,
            executableName: identity.executableName,
            bundleID: identity.bundleID,
            appBundlePath: identity.appBundlePath,
            userID: uid,
            userName: identity.userName ?? conn.userName,
            isSystemBoundary: identity.kind == .systemBoundary,
            packageNames: conn.packages,
            domain: conn.domain,
            destination: conn.destination,
            rule: conn.rule,
            outbound: conn.outbound,
            outboundType: conn.outboundType,
            chain: conn.chain,
            network: conn.network,
            protocolName: conn.protocolName,
            inboundType: conn.inboundType,
            createdAt: conn.createdAt > 0 ? Date(timeIntervalSince1970: Double(conn.createdAt) / 1000.0) : nil,
            closedAt: conn.closedAt > 0 ? Date(timeIntervalSince1970: Double(conn.closedAt) / 1000.0) : nil
        )
    }
}

@Suite("R4 NativeAPIConnection + NativeProcessIdentity Bridging Tests")
struct TidewayTrafficStatsBridgingTests {
    @Test("Bridges NEW -> UPDATE -> CLOSED NativeAPIConnection frames with M4 process identity into TidewayTrafficStatsStore")
    func bridgesNativeConnectionsWithProcessIdentity() throws {
        let dir = try BridgingTestFixtures.makeTempDir("bridge")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try TidewayTrafficStatsStore(dataRoot: dir)

        // 1. App connection (NEW -> UPDATE -> CLOSED)
        var appConn = try NativeAPIConnection.read(BridgingTestFixtures.buildConnectionProto(
            id: "conn-app",
            network: "tcp",
            domain: "example.com",
            destination: "93.184.216.34:443",
            uplink: 100,
            downlink: 200,
            rule: "DOMAIN-SUFFIX,example.com",
            outbound: "HK-01",
            chain: ["HK-01", "Proxy"],
            userID: 501,
            userName: "alice",
            processPath: "/Applications/DemoBrowser.app/Contents/MacOS/DemoBrowser"
        ))
        try store.ingest(sessionID: "worker-1", connections: [BridgingTestFixtures.toSample(appConn)])

        appConn = appConn.update(up: 50, down: 300, closed: 0)
        try store.ingest(sessionID: "worker-1", connections: [BridgingTestFixtures.toSample(appConn)])

        // CLOSED frame replaces with cumulative final totals (400 / 900)
        appConn = try NativeAPIConnection.read(BridgingTestFixtures.buildConnectionProto(
            id: "conn-app",
            network: "tcp",
            domain: "example.com",
            destination: "93.184.216.34:443",
            uplink: 400,
            downlink: 900,
            closedAt: 1_700_000_005_000,
            rule: "DOMAIN-SUFFIX,example.com",
            outbound: "HK-01",
            chain: ["HK-01", "Proxy"],
            userID: 501,
            userName: "alice",
            processPath: "/Applications/DemoBrowser.app/Contents/MacOS/DemoBrowser"
        ))

        // 2. UID 0 system boundary connection
        let rootConn = try NativeAPIConnection.read(BridgingTestFixtures.buildConnectionProto(
            id: "conn-root",
            network: "udp",
            domain: "",
            destination: "1.1.1.1:53",
            uplink: 64,
            downlink: 128,
            rule: "",
            outbound: "DIRECT",
            chain: ["DIRECT"],
            userID: 0,
            userName: "root",
            processPath: "/usr/sbin/mDNSResponder"
        ))

        // 3. Unattributed connection (retains M4 displayName while grouping under "unattributed")
        let unattributedConn = try NativeAPIConnection.read(BridgingTestFixtures.buildConnectionProto(
            id: "conn-none",
            network: "tcp",
            domain: "",
            destination: "127.0.0.1:8080",
            uplink: 30,
            downlink: 70,
            rule: "",
            outbound: "DIRECT",
            chain: ["DIRECT"]
        ))

        try store.ingest(
            sessionID: "worker-1",
            connections: [appConn, rootConn, unattributedConn].map(BridgingTestFixtures.toSample),
            flushImmediately: true
        )

        let snap = store.snapshot(window: .cumulative)
        #expect(snap.isConserved)
        #expect(snap.totalUploadBytes == 494)
        #expect(snap.totalDownloadBytes == 1098)
        #expect(snap.connectionCount == 3)

        let appEntry = try #require(snap.byProcess.first(where: { $0.key == "/Applications/DemoBrowser.app" }))
        #expect(appEntry.displayName == "DemoBrowser")
        #expect(!appEntry.isSystemBoundary)
        #expect(appEntry.totalBytes == 1300)

        let rootEntry = try #require(snap.byProcess.first(where: { $0.key == "/usr/sbin/mDNSResponder" }))
        #expect(rootEntry.isSystemBoundary)
        #expect(rootEntry.totalBytes == 192)

        let unattributedEntry = try #require(snap.byProcess.first(where: { $0.key == "unattributed" }))
        #expect(unattributedEntry.displayName == TidewayTrafficNormalizer.unattributedNativeDisplayName)
        #expect(unattributedEntry.totalBytes == 100)
    }

    @Test("Pre-prune synchronous ingestion preserves 100% of closed-connection bytes during >20,000 bursts")
    func highVolumeBurstPrePruneConservation() throws {
        // Case A: 19,500 active + 600 newly closed = 20,100 connections -> prune trims closed down to 19,500 active
        do {
            let dir = try BridgingTestFixtures.makeTempDir("burst-mixed")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try TidewayTrafficStatsStore(dataRoot: dir, flushDebounceInterval: 60)

            var connections: [String: NativeAPIConnection] = [:]
            connections.reserveCapacity(20_100)
            for i in 0..<19_500 {
                let id = "active-\(i)"
                connections[id] = NativeAPIConnection(
                    id: id,
                    inbound: "mixed-in",
                    network: "tcp",
                    source: "127.0.0.1:50000",
                    destination: "93.184.216.34:443",
                    domain: "active.example",
                    createdAt: UInt64(1_700_000_000_000 + i),
                    closedAt: 0,
                    uplink: 10,
                    downlink: 20,
                    rule: "FINAL",
                    outbound: "DIRECT",
                    chain: ["DIRECT"]
                )
            }
            for i in 0..<600 {
                let id = "closed-\(i)"
                connections[id] = NativeAPIConnection(
                    id: id,
                    inbound: "mixed-in",
                    network: "tcp",
                    source: "127.0.0.1:50001",
                    destination: "1.1.1.1:443",
                    domain: "closed.example",
                    createdAt: UInt64(1_700_000_000_000 + i),
                    closedAt: UInt64(1_700_000_100_000 + i),
                    uplink: 100,
                    downlink: 200,
                    rule: "DOMAIN,closed.example",
                    outbound: "ProxyNode",
                    chain: ["ProxyNode", "Proxy"]
                )
            }

            // Synchronous pre-prune ingestion (mirrors NativeAppObservation.onConnectionsUpdated)
            let prePruneSamples = connections.values.map(BridgingTestFixtures.toSample)
            try store.ingest(sessionID: "worker-burst", connections: prePruneSamples)

            let removed = TidewayConnectionPruner.pruneClosedIfNeeded(
                connections: &connections,
                softCap: 20_000,
                targetCap: 16_000,
                isClosed: { $0.closedAt > 0 },
                sortTimestamp: { max($0.closedAt, $0.createdAt) },
                id: \.id
            )
            #expect(removed == 600)
            #expect(connections.count == 19_500)

            // Re-ingesting remaining 19,500 active connections must NOT double-count
            _ = try store.ingest(sessionID: "worker-burst", connections: connections.values.map(BridgingTestFixtures.toSample))

            let snap = store.snapshot(window: .cumulative)
            #expect(snap.isConserved)
            // Expected: 19_500 * 30 + 600 * 300 = 585_000 + 180_000 = 765_000
            #expect(snap.totalUploadBytes == 19_500 * 10 + 600 * 100)
            #expect(snap.totalDownloadBytes == 19_500 * 20 + 600 * 200)
            #expect(snap.connectionCount == 20_100)
            #expect(snap.byHost.first(where: { $0.key == "closed.example" })?.totalBytes == 180_000)
        }

        // Case B: 20,500 closed connections in a single burst -> prune trims to <= 16,000, zero lost or double-counted bytes
        do {
            let dir = try BridgingTestFixtures.makeTempDir("burst-closed")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try TidewayTrafficStatsStore(dataRoot: dir, flushDebounceInterval: 60)

            var connections: [String: NativeAPIConnection] = [:]
            connections.reserveCapacity(20_500)
            for i in 0..<20_500 {
                let id = "burst-closed-\(i)"
                connections[id] = NativeAPIConnection(
                    id: id,
                    inbound: "mixed-in",
                    network: "udp",
                    source: "127.0.0.1:50002",
                    destination: "8.8.8.8:53",
                    domain: "dns.example",
                    createdAt: UInt64(1_700_000_000_000 + i),
                    closedAt: UInt64(1_700_000_200_000 + i),
                    uplink: 40,
                    downlink: 60,
                    rule: "FINAL",
                    outbound: "DIRECT",
                    chain: ["DIRECT"]
                )
            }

            try store.ingest(sessionID: "worker-burst-2", connections: connections.values.map(BridgingTestFixtures.toSample))
            let removed = TidewayConnectionPruner.pruneClosedIfNeeded(
                connections: &connections,
                softCap: 20_000,
                targetCap: 16_000,
                isClosed: { $0.closedAt > 0 },
                sortTimestamp: { max($0.closedAt, $0.createdAt) },
                id: \.id
            )
            #expect(removed == 4_500)
            #expect(connections.count == 16_000)

            // Re-ingesting remaining 16,000 closed connections must NOT double-count
            _ = try store.ingest(sessionID: "worker-burst-2", connections: connections.values.map(BridgingTestFixtures.toSample))

            let snap = store.snapshot(window: .cumulative)
            #expect(snap.isConserved)
            #expect(snap.totalUploadBytes == 20_500 * 40)
            #expect(snap.totalDownloadBytes == 20_500 * 60)
            #expect(snap.connectionCount == 20_500)
        }
    }
}
