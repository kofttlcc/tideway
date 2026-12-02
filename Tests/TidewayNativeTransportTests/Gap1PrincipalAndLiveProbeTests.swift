import Darwin
import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport

@Suite("Gap 1 — Principal Fail-Closed & NativeCoreWorker Mode Probes", .serialized)
struct Gap1PrincipalAndLiveProbeTests {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    private static func makeTempDir(_ label: String) throws -> URL {
        try APFSCoWTestSupport.makeIsolatedTempDir(suite: "gap1", label: label)
    }

    private static func copyExecutable(_ src: URL, to dst: URL) throws {
        try APFSCoWTestSupport.cloneExecutable(src, to: dst)
    }

    @Test("NativeCoreWorker --mode check validates config without originAgent FD 4")
    func checkModeDoesNotRequireOriginAgentFD() throws {
        let dir = try Self.makeTempDir("check-mode")
        defer { try? FileManager.default.removeItem(at: dir) }

        let workerBin = dir.appendingPathComponent("NativeCoreWorker")
        try Self.copyExecutable(
            Self.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker"),
            to: workerBin
        )

        let validConfig = Data(#"{"log":{"level":"warn"},"inbounds":[{"type":"mixed","tag":"m","listen":"127.0.0.1","listen_port":0}],"outbounds":[{"type":"direct","tag":"DIRECT"}],"route":{"find_process":true,"final":"DIRECT"}}"#.utf8)
        let runCheck: (Data) throws -> (Int32, Data, Data) = { inputData in
            let proc = Process()
            proc.executableURL = workerBin
            proc.arguments = ["--mode", "check", "--config", "-"]
            let inPipe = Pipe()
            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardInput = inPipe
            proc.standardOutput = outPipe
            proc.standardError = errPipe
            try proc.run()
            inPipe.fileHandleForWriting.write(inputData)
            try inPipe.fileHandleForWriting.close()
            proc.waitUntilExit()
            return (
                proc.terminationStatus,
                outPipe.fileHandleForReading.readDataToEndOfFile(),
                errPipe.fileHandleForReading.readDataToEndOfFile()
            )
        }

        let (statusOK, outOK, errOK) = try runCheck(validConfig)
        #expect(statusOK == 0, "stderr=\(String(decoding: errOK, as: UTF8.self))")
        let parsed = try JSONDecoder().decode(CoreWireCheckOutput.self, from: outOK)
        #expect(parsed.ok == true)
        #expect(parsed.coreVersion == "1.14.2")

        let (statusBad, _, _) = try runCheck(Data(#"{"broken": true"#.utf8))
        #expect(statusBad != 0)
    }

    @Test("CoreWorkerSession reload preserves authorized non-zero principalUID over originAgent FD 4")
    func coreWorkerReloadPreservesPrincipalOverFD4() async throws {
        #expect(NativeCoreArbiter.shared.state == "idle")

        let dir = try Self.makeTempDir("reload-fd4")
        defer { try? FileManager.default.removeItem(at: dir) }

        let contents = dir.appendingPathComponent("Contents", isDirectory: true)
        let helpers = contents.appendingPathComponent("Helpers", isDirectory: true)
        let workDir = dir.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        let bundledWorker = helpers.appendingPathComponent("NativeCoreWorker")
        try Self.copyExecutable(
            Self.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker"),
            to: bundledWorker
        )
        let workerSHA = try NativeFiles.digest(bundledWorker)
        let corePin = try NativeCodePin.inspect(Self.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/sing-box"))
        let manifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: corePin.sha256,
            coreSHA256: corePin.sha256,
            workerOriginalSHA256: workerSHA,
            workerSHA256: workerSHA,
            coreVersion: "1.14.2",
            coreBuild: "test"
        )
        let workerPin = try #require(try CoreLifecycleCoordinator.resolveWorkerPin(manifest: manifest, contents: contents))

        var workStat = stat()
        let workDirFD = Darwin.open(workDir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        #expect(workDirFD >= 0)
        #expect(Darwin.fstat(workDirFD, &workStat) == 0)
        Darwin.close(workDirFD)
        let dirPin = NativeDirectoryPin(path: workDir.path, device: UInt64(workStat.st_dev), inode: UInt64(workStat.st_ino))

        var sv: [Int32] = [-1, -1]
        #expect(Darwin.socketpair(AF_UNIX, SOCK_STREAM, 0, &sv) == 0)
        defer {
            if sv[0] >= 0 { Darwin.close(sv[0]) }
            if sv[1] >= 0 { Darwin.close(sv[1]) }
        }

        let port1 = try CoreNetworkHelpers.availablePort()
        let port2 = try CoreNetworkHelpers.availablePort()
        let makeConfig: (Int) throws -> Data = { port in
            try JSONSerialization.data(withJSONObject: [
                "log": ["level": "warn"],
                "inbounds": [["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": port]],
                "outbounds": [["type": "direct", "tag": "DIRECT"]],
                "route": ["find_process": true, "final": "DIRECT"]
            ])
        }

        let session = try CoreWorkerSession.spawn(workerPin: workerPin, directory: dirPin, originAgentFD: sv[1])
        defer { Task { _ = await session.stop() } }

        _ = try await session.startAndAwaitReady(
            configuration: try makeConfig(port1),
            workingDir: workDir.path,
            expectedListeners: [NativeListenerExpectation(port: UInt16(port1))],
            cancellation: NativeRuntimeCancellation()
        )
        let reloadReply = try session.sendWire(
            method: "reload",
            configuration: try makeConfig(port2),
            workingDir: workDir.path,
            timeoutSeconds: 30
        )
        #expect(reloadReply.ok == true)
        #expect(reloadReply.status.hasParentProof == true)
        #expect(reloadReply.status.ownerPrincipalAuthorized == true)
        #expect(reloadReply.status.principalUID == UInt32(Darwin.getuid()))
        #expect((reloadReply.status.principalUID ?? 0) != 0)
        #expect((reloadReply.status.ownerPrincipalError ?? "").isEmpty)

        let stopped = await session.stop()
        #expect(stopped.reaped == true)
        #expect(NativeCoreArbiter.shared.state == "idle")
    }

    @Test("CoreWireResponse JSON decoding faithfully exposes principal failure fields instead of zeroing silently")
    func coreWireStatusDecodingPreservesPrincipalFailures() throws {
        let json = #"""
        {
          "version": 1,
          "sequence": 1,
          "requestID": "req-1",
          "ok": true,
          "workerPID": 1234,
          "coreVersion": "1.14.2",
          "coreCommit": "af6e64c",
          "sourceMetadata": {
            "coreVersion": "1.14.2",
            "sourceKind": "local-patched"
          },
          "sourceMetadataDigest": "abc",
          "protocol": {
            "lastSequence": 1,
            "inFlight": 0,
            "inFlightLimit": 4,
            "accepted": 1,
            "rejected": 0,
            "overflow": 0
          },
          "status": {
            "state": "running",
            "workerPID": 1234,
            "hasParentProof": false,
            "principalUID": 0,
            "ownerPrincipalAuthorized": false,
            "ownerPrincipalError": "originAgentProofMissing",
            "hasTunFD": false,
            "boxCreations": 1,
            "boxCloses": 0,
            "dirty": false
          }
        }
        """#
        let decoded = try JSONDecoder().decode(CoreWireResponse.self, from: Data(json.utf8))
        #expect(decoded.status.hasParentProof == false)
        #expect(decoded.status.principalUID == 0)
        #expect(decoded.status.ownerPrincipalAuthorized == false)
        #expect(decoded.status.ownerPrincipalError == "originAgentProofMissing")
    }
}
