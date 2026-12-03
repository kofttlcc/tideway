import AppKit
import Combine
import Foundation
import SwiftUI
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

    @Test("Cold launch attaches NSHostingView<NativeProductRoot>, standby detaches cleanly, and reopen re-attaches without blank window")
    @MainActor
    func mainWindowAttachesRootHostingViewAcrossLaunchStandbyAndReopen() async throws {
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.prohibited)

        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v21-ui", label: "window-attach")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        // 1. Cold interactive launch must attach NSHostingView<NativeProductRoot> despite NSWindow's default non-nil NSView.
        let coordinator = NativeProductCoordinator(dataRoot: dir, launchedByAgent: false)
        coordinator.prepareMainWindow(presentWindow: false)
        defer {
            coordinator.window?.close()
            coordinator.workspace.tideway.watchdog.stopForTermination()
        }

        let window = try #require(coordinator.window)
        #expect(coordinator.isInMenuBarStandbyForTesting == false)
        #expect(coordinator.isMainWindowContentAttached == true)
        #expect(window.contentView is NSHostingView<NativeProductRoot>)
        let initialFrame = try #require(window.contentView?.frame)
        #expect(initialFrame.width >= window.minSize.width)
        #expect(initialFrame.height >= window.minSize.height)
        #expect(initialFrame.width > 0)
        #expect(initialFrame.height > 0)

        // 2. Entering menu-bar standby detaches the SwiftUI root hosting view into a lightweight placeholder NSView.
        coordinator.enterMenuBarStandby()
        #expect(coordinator.isInMenuBarStandbyForTesting == true)
        #expect(coordinator.isMainWindowContentAttached == false)
        #expect(!(window.contentView is NSHostingView<NativeProductRoot>))
        #expect(window.contentView != nil)

        // 3. Exiting standby re-attaches a fresh NSHostingView<NativeProductRoot> cleanly.
        coordinator.exitMenuBarStandby()
        #expect(coordinator.isInMenuBarStandbyForTesting == false)
        #expect(coordinator.isMainWindowContentAttached == true)
        #expect(window.contentView is NSHostingView<NativeProductRoot>)

        await coordinator.workspace.cancelActiveWorkForClose()

        // 4. LaunchAgent silent launch starts in standby and attaches NSHostingView<NativeProductRoot> on first reopen.
        let agentDir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v21-ui", label: "agent-standby")
        defer { APFSCoWTestSupport.removeTreeForce(agentDir) }
        let agentCoordinator = NativeProductCoordinator(dataRoot: agentDir, launchedByAgent: true)
        agentCoordinator.prepareMainWindow(presentWindow: false)
        defer {
            agentCoordinator.window?.close()
            agentCoordinator.workspace.tideway.watchdog.stopForTermination()
        }
        let agentWindow = try #require(agentCoordinator.window)
        #expect(agentCoordinator.isInMenuBarStandbyForTesting == true)
        #expect(agentCoordinator.isMainWindowContentAttached == false)
        #expect(!(agentWindow.contentView is NSHostingView<NativeProductRoot>))

        agentCoordinator.exitMenuBarStandby()
        #expect(agentCoordinator.isInMenuBarStandbyForTesting == false)
        #expect(agentCoordinator.isMainWindowContentAttached == true)
        #expect(agentWindow.contentView is NSHostingView<NativeProductRoot>)

        await agentCoordinator.workspace.cancelActiveWorkForClose()
    }

    @Test("Status item Combine updates read committed post-didSet @Published values without willSet lag")
    @MainActor
    func statusItemUpdatesReflectCommittedPublishedValues() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "v21-ui", label: "status-item")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let coordinator = NativeProductCoordinator(dataRoot: dir, launchedByAgent: false)
        defer { coordinator.workspace.tideway.watchdog.stopForTermination() }
        coordinator.bindStatusItemUpdates()

        var receipt = NativeRuntimeReceipt(sessionID: UUID(), operationID: UUID(), stage: "effective")
        let worker = NativeProcessReceipt(
            pid: 54321,
            instanceID: UUID(),
            executableSHA256: String(repeating: "a", count: 64),
            cdhash: String(repeating: "b", count: 40),
            startedAt: 1_700_000_000,
            bootID: "boot-status",
            inputLength: 64,
            inputSHA256: String(repeating: "c", count: 64),
            cwd: NativeDirectoryPin(path: "/tmp", device: 1, inode: 1),
            exitStatus: nil,
            reaped: false,
            alive: true,
            ready: true
        )
        receipt.worker = worker
        receipt.currentWorker = worker
        coordinator.workspace.runtime.receive(receipt)

        let prevShowSpeed = coordinator.workspace.tideway.showSpeedInMenuBar
        defer { coordinator.workspace.tideway.showSpeedInMenuBar = prevShowSpeed }
        coordinator.workspace.tideway.showSpeedInMenuBar = true

        // Wait for runtime.receive(receipt) + its scheduled observation sync to settle first,
        // so obs.live == false does not race and reset telemetry speeds right after updateLiveRates.
        let runningDeadline = ContinuousClock.now + .seconds(2)
        while coordinator.lastAppliedStatusStateForTesting?.isRunning != true && ContinuousClock.now < runningDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        try await Task.sleep(for: .milliseconds(50))

        var ts: Date? = nil
        coordinator.workspace.tideway.telemetry.updateLiveRates(
            upSpeed: 1024,
            downSpeed: 4096,
            memoryBytes: 0,
            activeConnectionCount: 1,
            sampleDate: nil,
            lastTimestamp: &ts
        )

        let speedDeadline = ContinuousClock.now + .seconds(2)
        while coordinator.lastAppliedStatusStateForTesting?.downSpeed != 4096 && ContinuousClock.now < speedDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        let runningState = try #require(coordinator.lastAppliedStatusStateForTesting)
        #expect(runningState.isRunning == true)
        #expect(runningState.showSpeed == true)
        #expect(runningState.upSpeed == 1024)
        #expect(runningState.downSpeed == 4096)

        coordinator.workspace.tideway.showSpeedInMenuBar = false
        let hideDeadline = ContinuousClock.now + .seconds(2)
        while coordinator.lastAppliedStatusStateForTesting?.showSpeed != false && ContinuousClock.now < hideDeadline {
            try await Task.sleep(for: .milliseconds(15))
        }
        let hiddenState = try #require(coordinator.lastAppliedStatusStateForTesting)
        #expect(hiddenState.isRunning == true)
        #expect(hiddenState.showSpeed == false)
        #expect(hiddenState.upSpeed == 0)
        #expect(hiddenState.downSpeed == 0)

        await coordinator.workspace.cancelActiveWorkForClose()
    }
}
