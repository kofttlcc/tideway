import Foundation
import Testing
@testable import TidewayCore

private enum TrafficStatsTestSupport {
    static func makePrivateTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("tideway-traffic-stats-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        return dir
    }

    static func utcCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        var comps = DateComponents()
        comps.calendar = utcCalendar()
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return comps.date!
    }
}

@Suite("R4 Persistent Traffic Stats Store Tests")
struct TidewayTrafficStatsStoreTests {

    @Test("Persists cumulative 5-dimension stats across store re-initialization")
    func persistenceAcrossRestart() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("persist")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let t1 = TrafficStatsTestSupport.date(2026, 11, 18, 10, 0)
        let t2 = TrafficStatsTestSupport.date(2026, 11, 18, 10, 5)

        do {
            let store1 = try TidewayTrafficStatsStore(dataRoot: dir, flushDebounceInterval: 60, calendar: cal, now: t1)
            try store1.ingest(
                sessionID: "session-1",
                connections: [
                    TidewayTrafficConnectionSample(
                        id: "c1",
                        uploadBytes: 1200,
                        downloadBytes: 4800,
                        processPath: "/Applications/Safari.app/Contents/MacOS/Safari",
                        processDisplayName: "Safari",
                        bundleID: "com.apple.Safari",
                        appBundlePath: "/Applications/Safari.app",
                        domain: "Example.COM",
                        destination: "93.184.216.34:443",
                        rule: "DOMAIN-SUFFIX,example.com",
                        outbound: "HK-01",
                        chain: ["HK-01", "Proxy"],
                        network: "tcp",
                        protocolName: "tls"
                    )
                ],
                at: t1
            )
            // Explicit flush persists despite 60s debounce
            try store1.flush(at: t1)
        }

        // Re-initialize from disk
        let store2 = try TidewayTrafficStatsStore(dataRoot: dir, flushDebounceInterval: 0, calendar: cal, now: t2)
        let preSession2 = store2.snapshot(window: .cumulative, at: t2)
        #expect(preSession2.totalUploadBytes == 1200)
        #expect(preSession2.totalDownloadBytes == 4800)
        #expect(preSession2.totalBytes == 6000)
        #expect(preSession2.connectionCount == 1)
        #expect(preSession2.isConserved)

        // New session should start with 0 in .session while adding onto persisted .cumulative / .today
        let sessionBefore = store2.snapshot(window: .session, at: t2)
        #expect(sessionBefore.totalBytes == 0)

        try store2.ingest(
            sessionID: "session-2",
            connections: [
                TidewayTrafficConnectionSample(
                    id: "c2",
                    uploadBytes: 300,
                    downloadBytes: 700,
                    processPath: "/usr/bin/curl",
                    domain: nil,
                    destination: "127.0.0.1:8080",
                    rule: "",
                    outbound: "DIRECT",
                    chain: ["DIRECT"],
                    network: "udp"
                )
            ],
            at: t2,
            flushImmediately: true
        )

        let store3 = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: t2)
        let cumulative = store3.snapshot(window: .cumulative, at: t2)
        #expect(cumulative.totalUploadBytes == 1500)
        #expect(cumulative.totalDownloadBytes == 5500)
        #expect(cumulative.totalBytes == 7000)
        #expect(cumulative.connectionCount == 2)
        #expect(cumulative.isConserved)
        #expect(cumulative.byPolicy.first(where: { $0.key == "HK-01" })?.totalBytes == 6000)
        #expect(cumulative.byPolicy.first(where: { $0.key == "DIRECT" })?.totalBytes == 1000)
    }

    @Test("Manual reset clears persisted totals and rebases active sockets without resurrecting pre-reset bytes")
    func manualResetAndActiveSocketRebase() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("reset")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 12, 0)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        let activeConnBefore = TidewayTrafficConnectionSample(
            id: "live-socket-1",
            uploadBytes: 5000,
            downloadBytes: 15000,
            processPath: "/Applications/TestApp.app/Contents/MacOS/TestApp",
            processDisplayName: "TestApp",
            appBundlePath: "/Applications/TestApp.app",
            domain: "api.example.com",
            rule: "DOMAIN,api.example.com",
            chain: ["ProxyNode", "Proxy"],
            network: "tcp"
        )

        try store.ingest(sessionID: "s1", connections: [activeConnBefore], at: now, flushImmediately: true)
        #expect(store.snapshot(window: .cumulative, at: now).totalBytes == 20000)

        // Reset while socket is still open at (5000, 15000)
        try store.reset(activeConnections: [activeConnBefore], activeSessionID: "s1", at: now)

        let rightAfterReset = store.snapshot(window: .cumulative, at: now)
        #expect(rightAfterReset.totalUploadBytes == 0)
        #expect(rightAfterReset.totalDownloadBytes == 0)
        #expect(rightAfterReset.totalBytes == 0)
        #expect(rightAfterReset.connectionCount == 0)
        #expect(rightAfterReset.byProcess.isEmpty)
        #expect(rightAfterReset.byHost.isEmpty)
        #expect(rightAfterReset.byRule.isEmpty)
        #expect(rightAfterReset.byPolicy.isEmpty)
        #expect(rightAfterReset.byProtocol.isEmpty)

        // Re-polling the exact same counters must NOT resurrect pre-reset bytes
        try store.ingest(sessionID: "s1", connections: [activeConnBefore], at: now.addingTimeInterval(1))
        #expect(store.snapshot(window: .cumulative, at: now).totalBytes == 0)

        // Post-reset transfer (+100 up, +250 down) counts ONLY the new delta
        var activeConnAfter = activeConnBefore
        activeConnAfter.uploadBytes = 5100
        activeConnAfter.downloadBytes = 15250
        try store.ingest(sessionID: "s1", connections: [activeConnAfter], at: now.addingTimeInterval(2), flushImmediately: true)

        let reloaded = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        let snap = reloaded.snapshot(window: .cumulative, at: now)
        #expect(snap.totalUploadBytes == 100)
        #expect(snap.totalDownloadBytes == 250)
        #expect(snap.totalBytes == 350)
        #expect(snap.connectionCount == 1)
        #expect(snap.isConserved)
    }

    @Test("Quarantines corrupt JSON file and recovers cleanly for subsequent traffic")
    func corruptJSONRecovery() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("corrupt")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 14, 0)

        let fileURL = dir.appendingPathComponent(TidewayTrafficStatsStore.defaultFileName)
        try Data("{truncated-corrupt-json".utf8).write(to: fileURL)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        #expect(store.lastRecoveryWarning != nil)
        #expect(store.snapshot(window: .cumulative, at: now).totalBytes == 0)

        // Verify corrupt file was quarantined
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(files.contains { $0.contains(".corrupt-") })

        // Subsequent ingestion writes clean valid JSON via DurableFile
        try store.ingest(
            sessionID: "recover",
            connections: [
                TidewayTrafficConnectionSample(
                    id: "r1",
                    uploadBytes: 256,
                    downloadBytes: 1024,
                    domain: "recover.test",
                    network: "tcp"
                )
            ],
            at: now,
            flushImmediately: true
        )

        let reopened = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        #expect(reopened.lastRecoveryWarning == nil)
        let snap = reopened.snapshot(window: .cumulative, at: now)
        #expect(snap.totalUploadBytes == 256)
        #expect(snap.totalDownloadBytes == 1024)
        #expect(snap.isConserved)
    }

    @Test("Normalizes Clash/gRPC differences and preserves exact 5-dimension conservation")
    func normalizationAndExactConservation() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("normalize")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 15, 0)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        let clashDict: [String: Any] = [
            "id": "clash-1",
            "upload": 400,
            "download": 600,
            "chains": ["Node-A", "Proxy"],
            "rule": "DOMAIN-SUFFIX,example.org => Proxy",
            "metadata": [
                "network": "tcp",
                "type": "Mixed/mixed-in",
                "host": "Sub.Example.ORG",
                "destinationIP": "1.1.1.1",
                "destinationPort": "443",
                "processPath": "/usr/bin/curl (alice)"
            ]
        ]
        let clashSample = try #require(TidewayTrafficConnectionSample.fromClashConnectionJSON(clashDict))

        let samples: [TidewayTrafficConnectionSample] = [
            clashSample,
            // IPv6 bracketed destination, empty domain, "final" rule, bare UID 0
            TidewayTrafficConnectionSample(
                id: "ipv6-root",
                uploadBytes: 100,
                downloadBytes: 200,
                processPath: "0",
                domain: "",
                destination: "[2001:db8::1]:443",
                rule: "final",
                outbound: "DIRECT",
                chain: ["DIRECT"],
                network: "udp"
            ),
            // Unattributed connection (missing processPath and empty domain)
            TidewayTrafficConnectionSample(
                id: "unattributed-1",
                uploadBytes: 50,
                downloadBytes: 150,
                processPath: nil,
                domain: nil,
                destination: "127.0.0.1:8080",
                rule: "",
                outbound: "DIRECT",
                chain: [],
                network: "tcp"
            )
        ]

        try store.ingest(sessionID: "s1", connections: samples, at: now, flushImmediately: true)
        let snap = store.snapshot(window: .cumulative, at: now)

        #expect(snap.isConserved)
        #expect(snap.totalUploadBytes == 550)
        #expect(snap.totalDownloadBytes == 950)
        #expect(snap.totalBytes == 1500)
        #expect(snap.connectionCount == 3)

        // Verify exact normalized keys
        #expect(snap.byProcess.first(where: { $0.key == "/usr/bin/curl" })?.totalBytes == 1000)
        #expect(snap.byProcess.first(where: { $0.key == "system:uid0" })?.totalBytes == 300)
        let unknownEntry = try #require(snap.byProcess.first(where: { $0.key == "unattributed" }))
        #expect(unknownEntry.displayName == TidewayTrafficNormalizer.unknownProcessDisplayName)
        #expect(unknownEntry.totalBytes == 200)

        #expect(snap.byHost.first(where: { $0.key == "sub.example.org" })?.totalBytes == 1000)
        #expect(snap.byHost.first(where: { $0.key == "2001:db8::1" })?.totalBytes == 300)
        #expect(snap.byHost.first(where: { $0.key == "127.0.0.1" })?.totalBytes == 200)

        #expect(snap.byRule.first(where: { $0.key == "DOMAIN-SUFFIX,example.org" })?.totalBytes == 1000)
        #expect(snap.byRule.first(where: { $0.key == "FINAL" })?.totalBytes == 500)

        #expect(snap.byPolicy.first(where: { $0.key == "Node-A" })?.totalBytes == 1000)
        #expect(snap.byPolicy.first(where: { $0.key == "Node-A" })?.policyGroup == "Proxy")
        #expect(snap.byPolicy.first(where: { $0.key == "DIRECT" })?.totalBytes == 500)

        #expect(snap.byProtocol.first(where: { $0.key == "TCP" })?.totalBytes == 1200)
        #expect(snap.byProtocol.first(where: { $0.key == "UDP" })?.totalBytes == 300)
    }

    @Test("Cross-dimension filtering preserves conservation and empty filter slice returns zero")
    func crossDimensionFiltering() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("filter")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 16, 0)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        try store.ingest(
            sessionID: "s1",
            connections: [
                TidewayTrafficConnectionSample(
                    id: "c1",
                    uploadBytes: 300,
                    downloadBytes: 700,
                    processPath: "/Applications/Alpha.app/Contents/MacOS/Alpha",
                    processDisplayName: "Alpha",
                    appBundlePath: "/Applications/Alpha.app",
                    domain: "alpha.test",
                    rule: "PROCESS-NAME,Alpha",
                    chain: ["Aether-HK", "Proxy"],
                    network: "tcp",
                    protocolName: "tls"
                ),
                TidewayTrafficConnectionSample(
                    id: "c2",
                    uploadBytes: 100,
                    downloadBytes: 200,
                    processPath: "/Applications/Alpha.app/Contents/MacOS/Alpha",
                    processDisplayName: "Alpha",
                    appBundlePath: "/Applications/Alpha.app",
                    domain: "alpha.test",
                    rule: "PROCESS-NAME,Alpha",
                    chain: ["DIRECT"],
                    network: "udp"
                ),
                TidewayTrafficConnectionSample(
                    id: "c3",
                    uploadBytes: 500,
                    downloadBytes: 500,
                    processPath: "/Applications/Beta.app/Contents/MacOS/Beta",
                    processDisplayName: "Beta",
                    appBundlePath: "/Applications/Beta.app",
                    domain: "beta.test",
                    rule: "FINAL",
                    chain: ["Aether-US", "Proxy"],
                    network: "tcp"
                )
            ],
            at: now,
            flushImmediately: true
        )

        // Filter by policy group "Proxy" (matches c1 and c3 via chain)
        let proxyGroupFilter = TidewayTrafficFilterCriteria(policy: "Proxy")
        let proxySnap = store.snapshot(window: .cumulative, filter: proxyGroupFilter, at: now)
        #expect(proxySnap.isConserved)
        #expect(proxySnap.totalUploadBytes == 800)
        #expect(proxySnap.totalDownloadBytes == 1200)
        #expect(proxySnap.connectionCount == 2)
        #expect(proxySnap.byProcess.count == 2)

        // Multi-dimension filter: process Alpha + protocol UDP -> matches only c2
        let multiFilter = TidewayTrafficFilterCriteria(
            processKey: "/Applications/Alpha.app",
            protocolName: "UDP"
        )
        let multiSnap = store.snapshot(window: .cumulative, filter: multiFilter, at: now)
        #expect(multiSnap.isConserved)
        #expect(multiSnap.totalBytes == 300)
        #expect(multiSnap.connectionCount == 1)
        #expect(multiSnap.byPolicy.first?.key == "DIRECT")

        // Non-matching filter returns clean zero snapshot
        let emptyFilter = TidewayTrafficFilterCriteria(processKey: "/Applications/DoesNotExist.app")
        let emptySnap = store.snapshot(window: .cumulative, filter: emptyFilter, at: now)
        #expect(emptySnap.isConserved)
        #expect(emptySnap.totalBytes == 0)
        #expect(emptySnap.connectionCount == 0)
        #expect(emptySnap.byProcess.isEmpty)
    }

    @Test("Idempotent re-ingestion, closed final totals, and counter decrease after core restart")
    func idempotentAndCounterDecrease() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("idempotent")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 17, 0)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)

        // Zero-byte poll ignored
        let changed0 = try store.ingest(
            sessionID: "s1",
            connections: [TidewayTrafficConnectionSample(id: "c1", uploadBytes: 0, downloadBytes: 0)],
            at: now
        )
        #expect(!changed0)
        #expect(store.snapshot(window: .cumulative, at: now).connectionCount == 0)

        // Poll 1: 100 / 200
        let sample1 = TidewayTrafficConnectionSample(id: "c1", uploadBytes: 100, downloadBytes: 200, domain: "a.test", network: "tcp")
        let changed1 = try store.ingest(sessionID: "s1", connections: [sample1], at: now)
        #expect(changed1)

        // Poll 2: exact same snapshot -> idempotent
        let changed2 = try store.ingest(sessionID: "s1", connections: [sample1], at: now.addingTimeInterval(0.2))
        #expect(!changed2)
        var snap = store.snapshot(window: .cumulative, at: now)
        #expect(snap.totalUploadBytes == 100)
        #expect(snap.totalDownloadBytes == 200)
        #expect(snap.connectionCount == 1)

        // Poll 3: CLOSED event carries final higher total 450 / 900
        var closedSample = sample1
        closedSample.uploadBytes = 450
        closedSample.downloadBytes = 900
        closedSample.closedAt = now.addingTimeInterval(0.8)
        _ = try store.ingest(sessionID: "s1", connections: [closedSample], at: now.addingTimeInterval(0.8))
        snap = store.snapshot(window: .cumulative, at: now)
        #expect(snap.totalUploadBytes == 450)
        #expect(snap.totalDownloadBytes == 900)
        #expect(snap.connectionCount == 1)

        // Counter decrease on same (sessionID, id) -> treated as fresh post-restart delta
        let restartedSameID = TidewayTrafficConnectionSample(id: "c1", uploadBytes: 50, downloadBytes: 80, domain: "a.test", network: "tcp")
        _ = try store.ingest(sessionID: "s1", connections: [restartedSameID], at: now.addingTimeInterval(2.0))
        snap = store.snapshot(window: .cumulative, at: now)
        #expect(snap.totalUploadBytes == 500)
        #expect(snap.totalDownloadBytes == 980)
        #expect(snap.connectionCount == 2)
    }

    @Test("Deterministic calendar rollover across Today, ThisMonth, LastMonth, Year boundary, and >65d archival")
    func deterministicCalendarRollover() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("calendar")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()

        let aug10_2025 = TrafficStatsTestSupport.date(2025, 8, 10) // >65 days before Jan 2026 -> archived monthly
        let dec20_2025 = TrafficStatsTestSupport.date(2025, 12, 20)
        let dec31_2025 = TrafficStatsTestSupport.date(2025, 12, 31)
        let jan01_2026 = TrafficStatsTestSupport.date(2026, 1, 1)
        let jan15_2026 = TrafficStatsTestSupport.date(2026, 1, 15)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: aug10_2025)

        // Ingest >65 days of historical days + Dec 2025 + Jan 2026
        try store.ingest(
            sessionID: "hist",
            connections: [TidewayTrafficConnectionSample(id: "h1", uploadBytes: 100, downloadBytes: 100, domain: "old.test", network: "tcp")],
            at: aug10_2025
        )
        try store.ingest(
            sessionID: "dec",
            connections: [TidewayTrafficConnectionSample(id: "d1", uploadBytes: 200, downloadBytes: 300, domain: "dec.test", network: "tcp")],
            at: dec20_2025
        )
        try store.ingest(
            sessionID: "dec",
            connections: [TidewayTrafficConnectionSample(id: "d2", uploadBytes: 400, downloadBytes: 100, domain: "dec2.test", network: "tcp")],
            at: dec31_2025
        )
        try store.ingest(
            sessionID: "jan",
            connections: [TidewayTrafficConnectionSample(id: "j1", uploadBytes: 50, downloadBytes: 150, domain: "jan1.test", network: "tcp")],
            at: jan01_2026
        )
        try store.ingest(
            sessionID: "jan",
            connections: [TidewayTrafficConnectionSample(id: "j2", uploadBytes: 25, downloadBytes: 75, domain: "jan15.test", network: "udp")],
            at: jan15_2026,
            flushImmediately: true
        )

        // Query at 2026-01-15:
        // - Today: jan15 (100)
        // - ThisMonth (2026-01): jan01 (200) + jan15 (100) = 300
        // - LastMonth (2025-12, crossing year boundary): dec20 (500) + dec31 (500) = 1000
        // - Cumulative: aug10 (200) + dec (1000) + jan (300) = 1500
        let todaySnap = store.snapshot(window: .today, at: jan15_2026)
        #expect(todaySnap.totalBytes == 100)
        #expect(todaySnap.isConserved)

        let thisMonthSnap = store.snapshot(window: .thisMonth, at: jan15_2026)
        #expect(thisMonthSnap.totalBytes == 300)
        #expect(thisMonthSnap.isConserved)

        let lastMonthSnap = store.snapshot(window: .lastMonth, at: jan15_2026)
        #expect(lastMonthSnap.totalBytes == 1000)
        #expect(lastMonthSnap.isConserved)

        let allTimeSnap = store.snapshot(window: .cumulative, at: jan15_2026)
        #expect(allTimeSnap.totalBytes == 1500)
        #expect(allTimeSnap.isConserved)
    }

    @Test("ADV-1 & ADV-4: Full policyChain isolation prevents shared-leaf cross-contamination and intermediate-group loss")
    func policyChainIsolationAndLegacyDecode() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("policy-chain")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 18, 0)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        try store.ingest(
            sessionID: "s1",
            connections: [
                // ADV-1: SharedLeaf via GroupA (300 B) and GroupB (1000 B)
                TidewayTrafficConnectionSample(
                    id: "adv1-a",
                    uploadBytes: 100,
                    downloadBytes: 200,
                    domain: "a.example",
                    chain: ["SharedLeaf", "GroupA"],
                    network: "tcp"
                ),
                TidewayTrafficConnectionSample(
                    id: "adv1-b",
                    uploadBytes: 400,
                    downloadBytes: 600,
                    domain: "b.example",
                    chain: ["SharedLeaf", "GroupB"],
                    network: "tcp"
                ),
                // ADV-4: 3-hop chain ["PolicyRelay", "MidGroup", "TopGroup"] (1000 B) + direct ["PolicyRelay"] (100 B)
                TidewayTrafficConnectionSample(
                    id: "adv4-hop3",
                    uploadBytes: 300,
                    downloadBytes: 700,
                    domain: "hop3.example",
                    chain: ["PolicyRelay", "MidGroup", "TopGroup"],
                    network: "tcp"
                ),
                TidewayTrafficConnectionSample(
                    id: "adv4-direct",
                    uploadBytes: 40,
                    downloadBytes: 60,
                    domain: "direct.example",
                    chain: ["PolicyRelay"],
                    network: "tcp"
                )
            ],
            at: now,
            flushImmediately: true
        )

        let groupBSnap = store.snapshot(window: .cumulative, filter: TidewayTrafficFilterCriteria(policy: "GroupB"), at: now)
        #expect(groupBSnap.isConserved)
        #expect(groupBSnap.totalBytes == 1000)
        #expect(groupBSnap.connectionCount == 1)

        let midGroupSnap = store.snapshot(window: .cumulative, filter: TidewayTrafficFilterCriteria(policy: "MidGroup"), at: now)
        #expect(midGroupSnap.isConserved)
        #expect(midGroupSnap.totalBytes == 1000)
        #expect(midGroupSnap.connectionCount == 1)

        let topGroupSnap = store.snapshot(window: .cumulative, filter: TidewayTrafficFilterCriteria(policy: "TopGroup"), at: now)
        #expect(topGroupSnap.isConserved)
        #expect(topGroupSnap.totalBytes == 1000)
        #expect(topGroupSnap.connectionCount == 1)

        // Reload from disk and verify exact chain filtering persists
        let reloaded = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        #expect(reloaded.snapshot(window: .cumulative, filter: TidewayTrafficFilterCriteria(policy: "MidGroup"), at: now).totalBytes == 1000)
        #expect(reloaded.snapshot(window: .cumulative, filter: TidewayTrafficFilterCriteria(policy: "GroupB"), at: now).totalBytes == 1000)

        // Legacy persisted TupleKey without policyChain field decodes safely
        let legacyDir = try TrafficStatsTestSupport.makePrivateTempDir("legacy-tuple")
        defer { try? FileManager.default.removeItem(at: legacyDir) }
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "updatedAt": "2026-11-18T18:00:00Z",
          "allTime": {
            "uploadBytes": 100,
            "downloadBytes": 200,
            "connectionCount": 1,
            "tuples": [{
              "key": {
                "processKey": "unattributed",
                "hostKey": "legacy.test",
                "ruleKey": "FINAL",
                "policyKey": "LeafLegacy",
                "protocolKey": "TCP",
                "policyGroup": "LegacyGroup",
                "l7Protocol": ""
              },
              "uploadBytes": 100,
              "downloadBytes": 200,
              "connectionCount": 1
            }]
          },
          "dailyBuckets": {},
          "archivedMonthlyBuckets": {},
          "processMetadata": {},
          "policyMetadata": {},
          "protocolMetadata": {}
        }
        """
        try Data(legacyJSON.utf8).write(to: legacyDir.appendingPathComponent(TidewayTrafficStatsStore.defaultFileName))
        let legacyStore = try TidewayTrafficStatsStore(dataRoot: legacyDir, calendar: cal, now: now)
        #expect(legacyStore.lastRecoveryWarning == nil)
        let legacySnap = legacyStore.snapshot(window: .cumulative, filter: TidewayTrafficFilterCriteria(policy: "LegacyGroup"), at: now)
        #expect(legacySnap.totalBytes == 300)
        #expect(legacySnap.connectionCount == 1)
    }

    @Test("ADV-2: Protocol metadata does not leak l7Protocol into plain TCP tuples")
    func protocolL7NoLeakage() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("proto-l7")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 18, 30)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        try store.ingest(
            sessionID: "s1",
            connections: [
                TidewayTrafficConnectionSample(
                    id: "plain-tcp",
                    uploadBytes: 80,
                    downloadBytes: 120,
                    domain: "plain.example",
                    network: "tcp",
                    protocolName: nil
                ),
                TidewayTrafficConnectionSample(
                    id: "tls-tcp",
                    uploadBytes: 400,
                    downloadBytes: 600,
                    domain: "tls.example",
                    network: "tcp",
                    protocolName: "tls"
                )
            ],
            at: now,
            flushImmediately: true
        )

        let tlsSnap = store.snapshot(window: .cumulative, filter: TidewayTrafficFilterCriteria(protocolName: "TLS"), at: now)
        #expect(tlsSnap.isConserved)
        #expect(tlsSnap.totalBytes == 1000)
        #expect(tlsSnap.connectionCount == 1)
        #expect(tlsSnap.byProtocol.first?.l7Protocol == "TLS")

        // Mixed TCP breakdown must not stamp "TLS" onto the combined TCP entry
        let allSnap = store.snapshot(window: .cumulative, at: now)
        let tcpEntry = try #require(allSnap.byProtocol.first(where: { $0.key == "TCP" }))
        #expect(tcpEntry.totalBytes == 1200)
        #expect(tcpEntry.l7Protocol == nil)
    }

    @Test("ADV-3 & ADV-6: Wire parity, CFBoolean rejection, structured process preservation, host/rule normalization, and metadata retention")
    func wireParityAndNormalizationEdgeCases() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("wire-parity")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 19, 0)

        // ADV-3 + Bool rejection
        let clashSample = try #require(TidewayTrafficConnectionSample.fromClashConnectionJSON([
            "id": "clash-adv3",
            "upload": true,
            "download": 500,
            "chains": ["LeafNode", "SubGroup", "TopGroup"],
            "rule": "DomainSuffix",
            "rulePayload": "apple.com",
            "metadata": [
                "network": "tcp",
                "host": "[2001:db8::1]:443"
            ]
        ]))
        #expect(clashSample.outbound == "LeafNode")
        #expect(clashSample.uploadBytes == 0)
        #expect(clashSample.downloadBytes == 500)

        // ADV-6: Structured gRPC path with parenthesized app name + userName/userID must stay intact
        let grpcApp = TidewayTrafficConnectionSample(
            id: "grpc-beta",
            uploadBytes: 300,
            downloadBytes: 700,
            processPath: "/Applications/App (Beta).app/Contents/MacOS/App (Beta)",
            bundleID: "com.example.AppBeta",
            userID: 501,
            userName: "mac",
            domain: "127.0.0.1:8080",
            network: "tcp"
        )
        let grpcNorm = TidewayTrafficNormalizer.normalize(grpcApp)
        #expect(grpcNorm.processPath == "/Applications/App (Beta).app/Contents/MacOS/App (Beta)")
        #expect(grpcNorm.executableName == "App (Beta)")

        // Standalone non-.app tool with "(v2)" and structured userID
        let cliTool = TidewayTrafficConnectionSample(
            id: "cli-v2",
            uploadBytes: 50,
            downloadBytes: 50,
            processPath: "/usr/local/bin/Tool (v2)",
            userID: 501,
            domain: "[2001:db8::1]:443",
            network: "udp"
        )
        let cliNorm = TidewayTrafficNormalizer.normalize(cliTool)
        #expect(cliNorm.processKey == "/usr/local/bin/Tool (v2)")
        #expect(cliNorm.executableName == "Tool (v2)")
        #expect(cliNorm.hostKey == "2001:db8::1")

        // Filter host normalization for bracketed IPv6:port and IPv4:port
        #expect(TidewayTrafficFilterCriteria(host: "[2001:db8::1]:443").matches(sample: cliTool))
        #expect(TidewayTrafficFilterCriteria(host: "127.0.0.1:8080").matches(sample: grpcApp))

        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        try store.ingest(sessionID: "s1", connections: [clashSample, grpcApp], at: now)
        // Second sample for same app without bundleID must not wipe saved bundleID
        let grpcAppNoBundle = TidewayTrafficConnectionSample(
            id: "grpc-beta-2",
            uploadBytes: 100,
            downloadBytes: 100,
            processPath: "/Applications/App (Beta).app/Contents/MacOS/App (Beta)",
            bundleID: nil,
            userID: 501,
            userName: "mac",
            domain: "example.org",
            network: "tcp"
        )
        try store.ingest(sessionID: "s1", connections: [grpcAppNoBundle], at: now, flushImmediately: true)

        let snap = store.snapshot(window: .cumulative, at: now)
        #expect(snap.isConserved)
        #expect(snap.byRule.first(where: { $0.key == "DomainSuffix,apple.com" })?.totalBytes == 500)
        #expect(snap.byHost.first(where: { $0.key == "2001:db8::1" })?.totalBytes == 500)
        #expect(snap.byHost.first(where: { $0.key == "127.0.0.1" })?.totalBytes == 1000)
        let appEntry = try #require(snap.byProcess.first(where: { $0.key == "/Applications/App (Beta).app" }))
        #expect(appEntry.bundleID == "com.example.AppBeta")
        #expect(appEntry.executableName == "App (Beta)")
    }

    @Test("Same-workerID reconnect / Reset_ preserves session stats and post-reset rebase")
    func sameWorkerReconnectPreservesResetRebase() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("reconnect-session")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 19, 30)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        var tracker = TidewayTrafficSessionTracker()
        let worker1 = UUID()

        // 1. Initial connection on worker1
        let started1 = tracker.update(isEngineRunning: true, workerID: worker1)
        #expect(started1)
        if started1 { store.startNewSession() }
        let stableSessionID = tracker.activeSessionID
        #expect(stableSessionID == "worker-\(worker1.uuidString)")

        let openSocket = TidewayTrafficConnectionSample(
            id: "sock-1",
            uploadBytes: 5000,
            downloadBytes: 15000,
            domain: "stream.test",
            network: "tcp"
        )
        try store.ingest(sessionID: tracker.activeSessionID, connections: [openSocket], at: now)

        // 2. Transient binding == nil during obs.close() -> obs.connect() while engine running
        let blipStart = tracker.update(isEngineRunning: true, workerID: nil)
        #expect(!blipStart)
        #expect(tracker.activeSessionID == stableSessionID)
        let reconnectStart = tracker.update(isEngineRunning: true, workerID: worker1)
        #expect(!reconnectStart)
        #expect(tracker.activeSessionID == stableSessionID)

        // SubscribeConnections Reset_ re-delivers initialEvents with cumulative (5000, 15000)
        let doubleCounted = try store.ingest(sessionID: tracker.activeSessionID, connections: [openSocket], at: now.addingTimeInterval(1))
        #expect(!doubleCounted)
        #expect(store.snapshot(window: .session, at: now).totalBytes == 20000)
        #expect(store.snapshot(window: .cumulative, at: now).totalBytes == 20000)

        // 3. Manual reset rebases openSocket under stableSessionID
        try store.reset(activeConnections: [openSocket], activeSessionID: tracker.activeSessionID, at: now.addingTimeInterval(2))
        #expect(store.snapshot(window: .cumulative, at: now).totalBytes == 0)

        // 4. Another reconnect on same worker1 + SubscribeConnections Reset_ initialEvents must NOT resurrect pre-reset bytes
        let postResetNil = tracker.update(isEngineRunning: true, workerID: nil)
        #expect(!postResetNil)
        let postResetReconnect = tracker.update(isEngineRunning: true, workerID: worker1)
        #expect(!postResetReconnect)
        #expect(tracker.activeSessionID == stableSessionID)
        _ = try store.ingest(sessionID: tracker.activeSessionID, connections: [openSocket], at: now.addingTimeInterval(3))
        #expect(store.snapshot(window: .cumulative, at: now).totalBytes == 0)
        #expect(store.snapshot(window: .session, at: now).totalBytes == 0)

        // 5. Post-reset delta (+100, +250) counts ONLY new traffic
        var updatedSocket = openSocket
        updatedSocket.uploadBytes = 5100
        updatedSocket.downloadBytes = 15250
        _ = try store.ingest(sessionID: tracker.activeSessionID, connections: [updatedSocket], at: now.addingTimeInterval(4))
        #expect(store.snapshot(window: .cumulative, at: now).totalBytes == 350)
        #expect(store.snapshot(window: .session, at: now).totalBytes == 350)

        // 6. Genuine new worker launch (worker2 != worker1) starts a fresh .session while keeping .cumulative
        let worker2 = UUID()
        let stopStep = tracker.update(isEngineRunning: false, workerID: nil)
        #expect(!stopStep)
        let started2 = tracker.update(isEngineRunning: true, workerID: worker2)
        #expect(started2)
        if started2 { store.startNewSession() }
        #expect(tracker.activeSessionID == "worker-\(worker2.uuidString)")
        #expect(store.snapshot(window: .session, at: now).totalBytes == 0)
        #expect(store.snapshot(window: .cumulative, at: now).totalBytes == 350)
    }

    @Test("T5-01a/b/c: Watermark persistence prevents post-reset resurrection, prevents reload double-counting, clears .session, and decodes v1 JSON")
    func tier5WatermarkPersistenceAndBackwardCompat() throws {
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 20, 0)

        // T5-01a: Post-reset reload with reused worker-<UUID>
        do {
            let dir = try TrafficStatsTestSupport.makePrivateTempDir("t5-01a")
            defer { try? FileManager.default.removeItem(at: dir) }

            let store1 = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
            let conn1 = TidewayTrafficConnectionSample(
                id: "sock-a",
                uploadBytes: 1000,
                downloadBytes: 2000,
                domain: "a.example.com",
                network: "tcp"
            )
            #expect(try store1.ingest(sessionID: "worker-U1", connections: [conn1], at: now, flushImmediately: true))
            try store1.reset(activeConnections: [conn1], activeSessionID: "worker-U1", at: now)

            let store2 = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
            #expect(try store2.ingest(sessionID: "worker-U1", connections: [conn1], at: now, flushImmediately: true) == false)
            #expect(store2.snapshot(window: .cumulative, at: now).totalBytes == 0)

            var conn1Next = conn1
            conn1Next.uploadBytes = 1200
            conn1Next.downloadBytes = 2500
            #expect(try store2.ingest(sessionID: "worker-U1", connections: [conn1Next], at: now, flushImmediately: true))
            let snap = store2.snapshot(window: .cumulative, at: now)
            #expect(snap.totalUploadBytes == 200)
            #expect(snap.totalDownloadBytes == 500)
            #expect(snap.totalBytes == 700)
            #expect(snap.connectionCount == 1)
        }

        // T5-01b: Non-reset reload avoids double-count & resets .session semantics
        do {
            let dir = try TrafficStatsTestSupport.makePrivateTempDir("t5-01b")
            defer { try? FileManager.default.removeItem(at: dir) }

            let store1 = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
            let conn = TidewayTrafficConnectionSample(
                id: "sock-b",
                uploadBytes: 500,
                downloadBytes: 700,
                domain: "b.example.com",
                network: "tcp"
            )
            #expect(try store1.ingest(sessionID: "worker-U1", connections: [conn], at: now, flushImmediately: true))

            let store2 = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
            #expect(try store2.ingest(sessionID: "worker-U1", connections: [conn], at: now, flushImmediately: true) == false)
            #expect(store2.snapshot(window: .cumulative, at: now).totalBytes == 1200)
            #expect(store2.snapshot(window: .session, at: now).totalBytes == 0)

            var connNext = conn
            connNext.uploadBytes = 600
            connNext.downloadBytes = 800
            #expect(try store2.ingest(sessionID: "worker-U1", connections: [connNext], at: now, flushImmediately: true))
            let cumSnap = store2.snapshot(window: .cumulative, at: now)
            let sessSnap = store2.snapshot(window: .session, at: now)
            #expect(cumSnap.totalBytes == 1400)
            #expect(cumSnap.connectionCount == 1)
            #expect(sessSnap.totalBytes == 200)
            #expect(sessSnap.connectionCount == 1)
        }

        // T5-01c: Legacy v1 JSON without "watermarks" decodes cleanly, and post-reload counter decrease adds cleanly
        do {
            let dir = try TrafficStatsTestSupport.makePrivateTempDir("t5-01c")
            defer { try? FileManager.default.removeItem(at: dir) }

            let seedStore = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
            let seedConn = TidewayTrafficConnectionSample(id: "seed-1", uploadBytes: 500, downloadBytes: 700, domain: "v1.test", network: "tcp")
            #expect(try seedStore.ingest(sessionID: "worker-V1", connections: [seedConn], at: now, flushImmediately: true))

            let rawBytes = try Data(contentsOf: seedStore.persistenceURL)
            var rawObj = try #require(try JSONSerialization.jsonObject(with: rawBytes) as? [String: Any])
            rawObj.removeValue(forKey: "watermarks")
            let v1Bytes = try JSONSerialization.data(withJSONObject: rawObj, options: [.sortedKeys])
            try v1Bytes.write(to: seedStore.persistenceURL)

            let legacyStore = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
            #expect(legacyStore.lastRecoveryWarning == nil)
            #expect(legacyStore.snapshot(window: .cumulative, at: now).totalBytes == 1200)

            let connBefore = TidewayTrafficConnectionSample(id: "sock-dec", uploadBytes: 500, downloadBytes: 700, domain: "dec.test", network: "tcp")
            #expect(try legacyStore.ingest(sessionID: "worker-D", connections: [connBefore], at: now, flushImmediately: true))

            let reloaded = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
            let connDecreased = TidewayTrafficConnectionSample(id: "sock-dec", uploadBytes: 100, downloadBytes: 200, domain: "dec.test", network: "tcp")
            #expect(try reloaded.ingest(sessionID: "worker-D", connections: [connDecreased], at: now, flushImmediately: true))
            let snap = reloaded.snapshot(window: .cumulative, at: now)
            #expect(snap.totalUploadBytes == 1100)
            #expect(snap.totalDownloadBytes == 1600)
            #expect(snap.connectionCount == 3)
        }
    }

    @Test("T5-02: DataRootSelection.directory and TidewayTrafficStatsStore.init reject 0o777/0o775 upfront while accepting 0o700/0o755")
    func tier5DirectoryPermissionsEnforcedAtInit() throws {
        let base = try TrafficStatsTestSupport.makePrivateTempDir("t5-02")
        defer { try? FileManager.default.removeItem(at: base) }

        for badMode in [0o777, 0o775] {
            let badDir = base.appendingPathComponent("bad-\(badMode)", isDirectory: true)
            try FileManager.default.createDirectory(at: badDir, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: badMode], ofItemAtPath: badDir.path)
            #expect(throws: TidewayError.self) {
                _ = try DataRootSelection.directory(badDir.path)
            }
            #expect(throws: TidewayError.self) {
                _ = try TidewayTrafficStatsStore(dataRoot: badDir)
            }
        }

        for goodMode in [0o700, 0o755] {
            let goodDir = base.appendingPathComponent("good-\(goodMode)", isDirectory: true)
            try FileManager.default.createDirectory(at: goodDir, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: goodMode], ofItemAtPath: goodDir.path)
            let validated = try DataRootSelection.directory(goodDir.path)
            #expect(validated.path == goodDir.path)
            let store = try TidewayTrafficStatsStore(dataRoot: goodDir)
            #expect(store.snapshot(window: .cumulative).totalBytes == 0)
        }
    }

    @Test("T5-03: Active >24k pruning, 40k zero-byte flood bound, normalizeRule edge cases, and searchText parity")
    func tier5PruningNormalizerAndSearchParity() throws {
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 21, 0)

        // (a) 11k old + 25k active batch ingested twice idempotently -> 0 excess bytes
        do {
            let dir = try TrafficStatsTestSupport.makePrivateTempDir("t5-03-active")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try TidewayTrafficStatsStore(dataRoot: dir, flushDebounceInterval: 60, calendar: cal, now: now)

            let batch1 = (0..<11_000).map { i in
                TidewayTrafficConnectionSample(id: "old-\(i)", uploadBytes: 10, downloadBytes: 10, domain: "old.test", network: "tcp")
            }
            #expect(try store.ingest(sessionID: "s1", connections: batch1, at: now))

            let batch2 = (0..<25_000).map { i in
                TidewayTrafficConnectionSample(id: "live-\(i)", uploadBytes: 100, downloadBytes: 100, domain: "live.test", network: "tcp")
            }
            #expect(try store.ingest(sessionID: "s1", connections: batch2, at: now.addingTimeInterval(1)))
            #expect(try store.ingest(sessionID: "s1", connections: batch2, at: now.addingTimeInterval(2)) == false)
            #expect(store.snapshot(window: .cumulative, at: now).totalBytes == UInt64(11_000 * 20 + 25_000 * 200))
        }

        // (b) 40k zero-byte flood stays bounded <= 35_000 watermarks
        do {
            let dir = try TrafficStatsTestSupport.makePrivateTempDir("t5-03-zero")
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try TidewayTrafficStatsStore(dataRoot: dir, flushDebounceInterval: 0, calendar: cal, now: now)

            for chunk in 0..<40 {
                let zeros = (0..<1_000).map { j in
                    TidewayTrafficConnectionSample(id: "z-\(chunk)-\(j)", uploadBytes: 0, downloadBytes: 0, domain: "zero.test", network: "tcp")
                }
                _ = try store.ingest(sessionID: "s1", connections: zeros, at: now.addingTimeInterval(TimeInterval(chunk)))
            }
            // Write a positive delta after the flood and reload to verify persisted watermarks are bounded <= 24k
            let real = TidewayTrafficConnectionSample(id: "real-1", uploadBytes: 50, downloadBytes: 50, domain: "real.test", network: "tcp")
            #expect(try store.ingest(sessionID: "s1", connections: [real], at: now.addingTimeInterval(41), flushImmediately: true))

            let raw = try Data(contentsOf: store.persistenceURL)
            let obj = try #require(try JSONSerialization.jsonObject(with: raw) as? [String: Any])
            let watermarks = try #require(obj["watermarks"] as? [String: Any])
            #expect(watermarks.count <= 24_000)
        }

        // (c) normalizeRule edge cases
        #expect(TidewayTrafficNormalizer.normalizeRule("DOMAIN-KEYWORD", payload: "domain") == "DOMAIN-KEYWORD,domain")
        #expect(TidewayTrafficNormalizer.normalizeRule(" => route(DIRECT)") == "FINAL")
        #expect(TidewayTrafficNormalizer.normalizeRule("=> route(DIRECT)") == "FINAL")
        #expect(TidewayTrafficNormalizer.normalizeRule(" => route(DIRECT)", payload: "example.com") == "example.com")

        // (d) Search parity between live matches(sample:) and persisted snapshot(filter:)
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("t5-03-search")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        let sample = TidewayTrafficConnectionSample(
            id: "s-1",
            uploadBytes: 100,
            downloadBytes: 200,
            domain: "api.example.com",
            destination: "93.184.216.34:443",
            network: "tcp"
        )
        try store.ingest(sessionID: "s1", connections: [sample], at: now, flushImmediately: true)
        let ipQuery = TidewayTrafficFilterCriteria(searchText: "93.184.216.34")
        #expect(ipQuery.matches(sample: sample) == (store.snapshot(window: .cumulative, filter: ipQuery, at: now).totalBytes > 0))
        let domainQuery = TidewayTrafficFilterCriteria(searchText: "api.example.com")
        #expect(domainQuery.matches(sample: sample) == true)
        #expect(store.snapshot(window: .cumulative, filter: domainQuery, at: now).totalBytes == 300)
    }

    @Test("R10: TidewayTrafficStatsStore saturates UInt64 totals at UInt64.max across buckets, snapshots, and reload")
    func r10UInt64OverflowSaturation() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("r10-overflow")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 18, 22, 0)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, flushDebounceInterval: 0, calendar: cal, now: now)
        let c1 = TidewayTrafficConnectionSample(
            id: "c-max",
            uploadBytes: UInt64.max,
            downloadBytes: UInt64.max - 10,
            processPath: "/Applications/Alpha.app/Contents/MacOS/Alpha",
            processDisplayName: "Alpha",
            appBundlePath: "/Applications/Alpha.app",
            domain: "alpha.example",
            rule: "FINAL",
            outbound: "DIRECT",
            chain: ["DIRECT"],
            network: "tcp"
        )
        let c2 = TidewayTrafficConnectionSample(
            id: "c-extra-same-tuple",
            uploadBytes: 100,
            downloadBytes: 50,
            processPath: "/Applications/Alpha.app/Contents/MacOS/Alpha",
            processDisplayName: "Alpha",
            appBundlePath: "/Applications/Alpha.app",
            domain: "alpha.example",
            rule: "FINAL",
            outbound: "DIRECT",
            chain: ["DIRECT"],
            network: "tcp"
        )
        let c3 = TidewayTrafficConnectionSample(
            id: "c-other-process",
            uploadBytes: 250,
            downloadBytes: 300,
            processPath: "/Applications/Beta.app/Contents/MacOS/Beta",
            processDisplayName: "Beta",
            appBundlePath: "/Applications/Beta.app",
            domain: "beta.example",
            rule: "DOMAIN,beta.example",
            outbound: "Proxy",
            chain: ["Proxy"],
            network: "udp"
        )

        try store.ingest(sessionID: "s1", connections: [c1, c2, c3], at: now, flushImmediately: true)

        for window in [TidewayTrafficTimeWindow.session, .today, .cumulative] {
            let snap = store.snapshot(window: window, at: now)
            #expect(snap.totalUploadBytes == UInt64.max)
            #expect(snap.totalDownloadBytes == UInt64.max)
            #expect(snap.totalBytes == UInt64.max)
            #expect(snap.isConserved)
            #expect(snap.byProcess.first(where: { $0.displayName == "Alpha" })?.uploadBytes == UInt64.max)
            #expect(snap.byProcess.first(where: { $0.displayName == "Alpha" })?.downloadBytes == UInt64.max)
            #expect(snap.byProcess.first(where: { $0.displayName == "Beta" })?.uploadBytes == 250)
        }

        let reloaded = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        let reloadedSnap = reloaded.snapshot(window: .cumulative, at: now)
        #expect(reloadedSnap.totalUploadBytes == UInt64.max)
        #expect(reloadedSnap.totalDownloadBytes == UInt64.max)
        #expect(reloadedSnap.totalBytes == UInt64.max)
        #expect(reloadedSnap.isConserved)
    }

    @Test("R11: Asymmetric counter decrease on reused connection ID accounts both upload and download without dropping bytes")
    func r11AsymmetricCounterDecreaseConservation() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("r11-asymmetric-dec")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 19, 10, 0)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, flushDebounceInterval: 0, calendar: cal, now: now)

        // 1. Download decreases while upload increases: (100, 500) -> (120, 50) must yield (220, 550), connectionCount = 2
        try store.ingest(
            sessionID: "s1",
            connections: [
                TidewayTrafficConnectionSample(
                    id: "c1",
                    uploadBytes: 100,
                    downloadBytes: 500,
                    processPath: "/usr/bin/curl",
                    domain: "one.example",
                    rule: "FINAL",
                    outbound: "DIRECT",
                    chain: ["DIRECT"],
                    network: "tcp"
                )
            ],
            at: now
        )
        try store.ingest(
            sessionID: "s1",
            connections: [
                TidewayTrafficConnectionSample(
                    id: "c1",
                    uploadBytes: 120,
                    downloadBytes: 50,
                    processPath: "/usr/bin/curl",
                    domain: "one.example",
                    rule: "FINAL",
                    outbound: "DIRECT",
                    chain: ["DIRECT"],
                    network: "tcp"
                )
            ],
            at: now.addingTimeInterval(1)
        )

        let snap1 = store.snapshot(window: .cumulative, at: now)
        #expect(snap1.totalUploadBytes == 220)
        #expect(snap1.totalDownloadBytes == 550)
        #expect(snap1.totalBytes == 770)
        #expect(snap1.connectionCount == 2)
        #expect(snap1.isConserved)

        // 2. Upload decreases while download increases: (500, 100) -> (50, 120) must yield +(550, 220), connectionCount = 4
        try store.ingest(
            sessionID: "s1",
            connections: [
                TidewayTrafficConnectionSample(
                    id: "c2",
                    uploadBytes: 500,
                    downloadBytes: 100,
                    processPath: "/usr/bin/curl",
                    domain: "two.example",
                    rule: "FINAL",
                    outbound: "Proxy",
                    chain: ["Proxy"],
                    network: "udp"
                )
            ],
            at: now.addingTimeInterval(2)
        )
        try store.ingest(
            sessionID: "s1",
            connections: [
                TidewayTrafficConnectionSample(
                    id: "c2",
                    uploadBytes: 50,
                    downloadBytes: 120,
                    processPath: "/usr/bin/curl",
                    domain: "two.example",
                    rule: "FINAL",
                    outbound: "Proxy",
                    chain: ["Proxy"],
                    network: "udp"
                )
            ],
            at: now.addingTimeInterval(3)
        )

        // 3. Reused connection ID briefly reports (0, 0) before ramping up to (10, 20)
        try store.ingest(
            sessionID: "s1",
            connections: [
                TidewayTrafficConnectionSample(
                    id: "c2",
                    uploadBytes: 0,
                    downloadBytes: 0,
                    processPath: "/usr/bin/curl",
                    domain: "two.example",
                    rule: "FINAL",
                    outbound: "Proxy",
                    chain: ["Proxy"],
                    network: "udp"
                )
            ],
            at: now.addingTimeInterval(4)
        )
        try store.ingest(
            sessionID: "s1",
            connections: [
                TidewayTrafficConnectionSample(
                    id: "c2",
                    uploadBytes: 10,
                    downloadBytes: 20,
                    processPath: "/usr/bin/curl",
                    domain: "two.example",
                    rule: "FINAL",
                    outbound: "Proxy",
                    chain: ["Proxy"],
                    network: "udp"
                )
            ],
            at: now.addingTimeInterval(5),
            flushImmediately: true
        )

        for window in [TidewayTrafficTimeWindow.session, .today, .thisMonth, .cumulative] {
            let snap = store.snapshot(window: window, at: now)
            #expect(snap.totalUploadBytes == 780)
            #expect(snap.totalDownloadBytes == 790)
            #expect(snap.totalBytes == 1570)
            #expect(snap.connectionCount == 5)
            #expect(snap.isConserved)
        }
    }

    @Test("Default debounce is 60s and persisted watermarks bound closed entries while retaining open ones")
    func defaultDebounceAndBoundedClosedWatermarks() throws {
        let dir = try TrafficStatsTestSupport.makePrivateTempDir("bounded-closed")
        defer { try? FileManager.default.removeItem(at: dir) }
        let cal = TrafficStatsTestSupport.utcCalendar()
        let now = TrafficStatsTestSupport.date(2026, 11, 22, 12, 0)

        let store = try TidewayTrafficStatsStore(dataRoot: dir, calendar: cal, now: now)
        #expect(store.flushDebounceInterval == 60.0)

        var batch: [TidewayTrafficConnectionSample] = []
        batch.reserveCapacity(1100)
        for i in 0..<100 {
            batch.append(
                TidewayTrafficConnectionSample(
                    id: "open-\(i)",
                    uploadBytes: 100,
                    downloadBytes: 200,
                    domain: "open.example",
                    outbound: "Proxy",
                    chain: ["Proxy"],
                    network: "tcp"
                )
            )
        }
        for i in 0..<1000 {
            batch.append(
                TidewayTrafficConnectionSample(
                    id: "closed-\(i)",
                    uploadBytes: 50,
                    downloadBytes: 150,
                    domain: "closed.example",
                    outbound: "Proxy",
                    chain: ["Proxy"],
                    network: "tcp",
                    closedAt: now.addingTimeInterval(Double(i))
                )
            )
        }

        try store.ingest(sessionID: "s1", connections: batch, at: now, flushImmediately: true)
        let data = try Data(contentsOf: store.persistenceURL)
        let obj = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let watermarks = try #require(obj["watermarks"] as? [String: Any])
        // 100 open + at most 512 closed = 612 persisted watermarks
        #expect(watermarks.count == 612)
        for i in 0..<100 {
            #expect(watermarks["s1:open-\(i)"] != nil)
        }
    }
}
