import Darwin
import Foundation
import Testing
import TidewayTestSupport
@testable import TidewayNativeTransport
@testable import TidewayTUNCore
@testable import TidewayDaemonCore

@Suite("V21 Unified NativeCoreWorker CLI Tool Dispatch")
struct V21UnifiedCoreWorkerCLITests {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
    }

    private static func fetchResultMetadata(
        owner: NativeToolOwner,
        reply: NativeToolReply,
        sessionID: UUID,
        generation: UUID,
        invocation: NativeToolInvocation,
        identity: NativeConnectionIdentity
    ) async throws -> NativeToolResult {
        let total = try #require(reply.metadataBytes)
        let digest = try #require(reply.metadataSHA256)
        var raw = Data()
        var offset = 0
        while offset < total {
            var req = NativeToolRequest("metadata", sessionID: sessionID)
            req.generation = generation
            req.jobID = invocation.jobID
            req.invocationDigest = invocation.fingerprint
            req.metadataDigest = digest
            req.offset = offset
            let pageReply = await owner.handle(req, identity: identity)
            #expect(pageReply.successful)
            let chunk = try #require(pageReply.data)
            raw.append(chunk)
            offset = pageReply.nextOffset
            if pageReply.complete { break }
        }
        #expect(NativeWire.digest(raw) == digest)
        return try JSONDecoder().decode(NativeToolResult.self, from: raw)
    }

    private static func readOutputBytes(
        owner: NativeToolOwner,
        outputID: String,
        expectedCount: Int,
        sessionID: UUID,
        generation: UUID,
        invocation: NativeToolInvocation,
        identity: NativeConnectionIdentity
    ) async throws -> Data {
        var out = Data()
        var offset = 0
        while offset < expectedCount {
            var req = NativeToolRequest("page", sessionID: sessionID)
            req.generation = generation
            req.jobID = invocation.jobID
            req.invocationDigest = invocation.fingerprint
            req.path = outputID
            req.offset = offset
            let reply = await owner.handle(req, identity: identity)
            #expect(reply.successful)
            let chunk = try #require(reply.data)
            out.append(chunk)
            offset = reply.nextOffset
            if reply.complete { break }
        }
        return out
    }

    private static func runTool(
        owner: NativeToolOwner,
        toolsRoot: URL,
        kind: NativeToolKind,
        inputs: [(path: String, role: String, data: Data)] = [],
        configFiles: [String] = [],
        sessionID: UUID,
        generation: UUID,
        identity: NativeConnectionIdentity
    ) async throws -> (NativeToolResult, NativeToolInvocation) {
        let jobID = UUID()
        let jobDir = toolsRoot.appendingPathComponent(jobID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: jobDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        _ = Darwin.chmod(jobDir.path, 0o700)
        let dirPin = try NativeFiles.directory(jobDir)

        var invocation = NativeToolInvocation(kind: kind, directory: dirPin)
        invocation.jobID = jobID
        invocation.inputs = inputs.map {
            NativeToolInput(path: $0.path, origin: "v21-test", role: $0.role, bytes: $0.data)
        }
        invocation.configFiles = configFiles

        var beginReq = NativeToolRequest("begin", sessionID: sessionID)
        beginReq.generation = generation
        beginReq.jobID = jobID
        beginReq.invocation = invocation
        beginReq.invocationDigest = invocation.fingerprint
        let beginReply = await owner.handle(beginReq, identity: identity)
        #expect(beginReply.successful)

        for item in inputs {
            var offset = 0
            while offset < item.data.count {
                let end = min(item.data.count, offset + NativeToolLimits.page)
                var inReq = NativeToolRequest("input", sessionID: sessionID)
                inReq.generation = generation
                inReq.jobID = jobID
                inReq.invocationDigest = invocation.fingerprint
                inReq.path = item.path
                inReq.offset = offset
                inReq.data = item.data.subdata(in: offset..<end)
                let inReply = await owner.handle(inReq, identity: identity)
                #expect(inReply.successful)
                offset = inReply.nextOffset
            }
        }

        var startReq = NativeToolRequest("start", sessionID: sessionID)
        startReq.generation = generation
        startReq.jobID = jobID
        startReq.invocationDigest = invocation.fingerprint
        let startReply = await owner.handle(startReq, identity: identity)
        #expect(startReply.successful)

        var latestResult = try await fetchResultMetadata(
            owner: owner,
            reply: startReply,
            sessionID: sessionID,
            generation: generation,
            invocation: invocation,
            identity: identity
        )
        let deadline = Date().addingTimeInterval(15)
        while !latestResult.completed && Date() < deadline {
            try await Task.sleep(for: .milliseconds(30))
            var queryReq = NativeToolRequest("query", sessionID: sessionID)
            queryReq.generation = generation
            queryReq.jobID = jobID
            queryReq.invocationDigest = invocation.fingerprint
            let queryReply = await owner.handle(queryReq, identity: identity)
            #expect(queryReply.successful)
            latestResult = try await fetchResultMetadata(
                owner: owner,
                reply: queryReply,
                sessionID: sessionID,
                generation: generation,
                invocation: invocation,
                identity: identity
            )
        }
        return (latestResult, invocation)
    }

    @Test("NativeToolOwner dispatches uuid, schema, format, and rule-set compile via NativeCoreWorker --mode cli")
    func unifiedWorkerDispatchesCLISubcommandsAndReapsChildren() async throws {
        let dir = try APFSCoWTestSupport.makeIsolatedTempDir(suite: "transport", label: "v21-cli")
        defer { APFSCoWTestSupport.removeTreeForce(dir) }

        let helpersDir = dir.appendingPathComponent("Contents/Helpers", isDirectory: true)
        let toolsRoot = dir.appendingPathComponent("tools-jobs", isDirectory: true)
        try FileManager.default.createDirectory(at: helpersDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: toolsRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let bundledWorker = helpersDir.appendingPathComponent("NativeCoreWorker")
        try APFSCoWTestSupport.cloneExecutable(
            Self.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/NativeCoreWorker"),
            to: bundledWorker
        )

        let workerPin = try NativeCodePin.inspect(bundledWorker)
        let manifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            coreOriginalSHA256: workerPin.sha256,
            coreSHA256: workerPin.sha256,
            workerOriginalSHA256: workerPin.sha256,
            workerSHA256: workerPin.sha256,
            coreVersion: "1.14.2",
            coreBuild: "v21-test"
        )
        let owner = NativeToolOwner(manifest: manifest, core: workerPin)
        let sessionID = UUID()
        let identity = NativeConnectionIdentity(
            id: UUID(),
            peerPID: getpid(),
            effectiveUID: geteuid(),
            peerRequirement: "test-peer",
            serviceRequirement: "test-service"
        )

        let openReply = await owner.handle(NativeToolRequest("open", sessionID: sessionID), identity: identity)
        #expect(openReply.successful)
        let generation = try #require(openReply.generation)

        // 1. generate uuid
        let (uuidResult, uuidInv) = try await Self.runTool(
            owner: owner,
            toolsRoot: toolsRoot,
            kind: .uuid,
            sessionID: sessionID,
            generation: generation,
            identity: identity
        )
        #expect(uuidResult.stage == "completed")
        #expect(uuidResult.childrenJoined == true)
        #expect(uuidResult.process?.argv.prefix(3) == ["--mode", "cli", "--disable-color"])
        let uuidOutSpec = try #require(uuidResult.outputs.first { $0.id == "stdout" })
        let uuidBytes = try await Self.readOutputBytes(
            owner: owner,
            outputID: "stdout",
            expectedCount: uuidOutSpec.byteCount,
            sessionID: sessionID,
            generation: generation,
            invocation: uuidInv,
            identity: identity
        )
        let uuidText = String(decoding: uuidBytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(UUID(uuidString: uuidText) != nil)

        // 2. schema
        let (schemaResult, schemaInv) = try await Self.runTool(
            owner: owner,
            toolsRoot: toolsRoot,
            kind: .schema,
            sessionID: sessionID,
            generation: generation,
            identity: identity
        )
        #expect(schemaResult.stage == "completed")
        #expect(schemaResult.childrenJoined == true)
        #expect(schemaResult.process?.argv.prefix(2) == ["--mode", "cli"])
        let schemaOutSpec = try #require(schemaResult.outputs.first { $0.id == "stdout" })
        #expect(schemaOutSpec.byteCount > 100)
        _ = schemaInv

        // 3. format
        let rawCfg = Data("{\"log\":{\"disabled\":true},\"outbounds\":[{\"type\":\"direct\",\"tag\":\"DIRECT\"}]}".utf8)
        let (fmtResult, _) = try await Self.runTool(
            owner: owner,
            toolsRoot: toolsRoot,
            kind: .format,
            inputs: [(path: "sources/config.json", role: "configuration", data: rawCfg)],
            configFiles: ["sources/config.json"],
            sessionID: sessionID,
            generation: generation,
            identity: identity
        )
        #expect(fmtResult.stage == "completed")
        #expect(fmtResult.childrenJoined == true)
        #expect(fmtResult.process?.argv.prefix(2) == ["--mode", "cli"])

        // 4. rule-set compile
        let rawRules = Data("{\"version\":3,\"rules\":[{\"domain_suffix\":[\"example.com\"]}]}".utf8)
        let (compileResult, compileInv) = try await Self.runTool(
            owner: owner,
            toolsRoot: toolsRoot,
            kind: .ruleCompile,
            inputs: [(path: "sources/rules.json", role: "source", data: rawRules)],
            sessionID: sessionID,
            generation: generation,
            identity: identity
        )
        #expect(compileResult.stage == "completed")
        #expect(compileResult.childrenJoined == true)
        #expect(compileResult.process?.argv.prefix(2) == ["--mode", "cli"])
        let srsSpec = try #require(compileResult.outputs.first { $0.id == "file/result/output.srs" })
        let srsBytes = try await Self.readOutputBytes(
            owner: owner,
            outputID: "file/result/output.srs",
            expectedCount: srsSpec.byteCount,
            sessionID: sessionID,
            generation: generation,
            invocation: compileInv,
            identity: identity
        )
        #expect(srsBytes.prefix(3) == Data("SRS".utf8))

        // Clean close
        var closeReq = NativeToolRequest("close", sessionID: sessionID)
        closeReq.generation = generation
        let closeReply = await owner.handle(closeReq, identity: identity)
        #expect(closeReply.successful)
        #expect(closeReply.childrenJoined == true)
    }
}
