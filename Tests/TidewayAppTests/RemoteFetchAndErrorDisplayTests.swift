import CFNetwork
import Darwin
import Foundation
import Testing
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

@Suite("Remote Fetch Resolution, Proxy Fallback, Redirect & TidewayError Display Tests")
struct RemoteFetchAndErrorDisplayTests {
    private static func makeConfigData(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    @Test("TidewayError conforms to LocalizedError and NativeProductEnvironment.displayError formats curl errors readably")
    func tidewayErrorDisplayFormatting() {
        let timeoutErr = TidewayError.unavailable("HTTP transport error 28")
        let localized = timeoutErr.localizedDescription
        let hasTimeoutDetail = localized.contains("HTTP transport error 28")
        let isOpaqueNSError = localized.contains("TidewayError錯誤3")
        #expect(hasTimeoutDetail == true)
        #expect(isOpaqueNSError == false)

        let curlMessages: [(Int, String)] = [
            (6, "curl 6"),
            (7, "curl 7"),
            (28, "curl 28"),
            (35, "curl 35"),
            (42, "curl 42"),
            (52, "curl 52"),
            (56, "curl 56"),
            (60, "curl 60"),
            (97, "curl 97"),
            (99, "curl 99")
        ]
        for (code, marker) in curlMessages {
            let formatted = NativeProductEnvironment.displayError(
                TidewayError.unavailable("HTTP transport error \(code)")
            )
            let containsMarker = formatted.contains(marker)
            #expect(containsMarker == true)
        }

        let invalidFormatted = NativeProductEnvironment.displayError(TidewayError.invalid("bad header"))
        let conflictFormatted = NativeProductEnvironment.displayError(TidewayError.conflict("stale"))
        let unsupportedFormatted = NativeProductEnvironment.displayError(TidewayError.unsupported("proto"))
        let bareTimeoutFormatted = NativeProductEnvironment.displayError(TidewayError.timeout)
        let otherUnavailableFormatted = NativeProductEnvironment.displayError(TidewayError.unavailable("core offline"))

        #expect(invalidFormatted.contains("bad header"))
        #expect(conflictFormatted.contains("stale"))
        #expect(unsupportedFormatted.contains("proto"))
        #expect(bareTimeoutFormatted.contains("逾時"))
        #expect(otherUnavailableFormatted.contains("core offline"))
    }

    @Test("NativeRemoteFetch.localHTTPProxyPort finds unauthenticated local HTTP/mixed inbounds and skips authenticated or remote ones")
    func localHTTPProxyPortExtraction() throws {
        let mixedData = try Self.makeConfigData([
            "inbounds": [
                ["type": "tun", "tag": "tun-in", "address": ["172.16.0.1/30"]],
                ["type": "socks", "tag": "socks-in", "listen": "127.0.0.1", "listen_port": 1080],
                [
                    "type": "mixed",
                    "tag": "tideway-script-broker-v1-test",
                    "listen": "127.0.0.1",
                    "listen_port": 19001,
                    "users": [["username": "u", "password": "p"]]
                ],
                ["type": "http", "tag": "lan-only", "listen": "192.168.1.2", "listen_port": 8888],
                ["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890]
            ]
        ])
        let mixedPort = NativeRemoteFetch.localHTTPProxyPort(from: mixedData)
        #expect(mixedPort == 7890)

        let wildcardHTTPData = try Self.makeConfigData([
            "inbounds": [
                ["type": "http", "tag": "http-in", "listen": "0.0.0.0", "listen_port": 8080]
            ]
        ])
        let wildcardPort = NativeRemoteFetch.localHTTPProxyPort(from: wildcardHTTPData)
        #expect(wildcardPort == 8080)

        let noneData = try Self.makeConfigData([
            "inbounds": [
                ["type": "tun", "tag": "tun-in", "address": ["172.16.0.1/30"]],
                [
                    "type": "mixed",
                    "tag": "auth-mixed",
                    "listen": "127.0.0.1",
                    "listen_port": 7891,
                    "users": [["username": "u", "password": "p"]]
                ]
            ]
        ])
        let nonePort = NativeRemoteFetch.localHTTPProxyPort(from: noneData)
        #expect(nonePort == nil)
    }

    @Test("NativeRemoteFetch.resolve handles automatic, localProxy, direct, system proxy, and error wrapping")
    func remoteFetchResolution() throws {
        let httpsURL = try #require(URL(string: "https://raw.githubusercontent.com/example/test.sgmodule"))
        let systemHTTPS: [String: Any] = [
            kCFNetworkProxiesHTTPSEnable as String: 1,
            kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPSPort as String: 6152,
            kCFNetworkProxiesHTTPEnable as String: 1,
            kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPPort as String: 6153
        ]
        let nonLoopbackSystem: [String: Any] = [
            kCFNetworkProxiesHTTPSEnable as String: 1,
            kCFNetworkProxiesHTTPSProxy as String: "10.0.0.2",
            kCFNetworkProxiesHTTPSPort as String: 8888
        ]

        // .automatic prefers running core port over system proxy
        let autoCore = try NativeRemoteFetch.resolve(
            mode: .automatic,
            url: httpsURL,
            runningCoreHTTPPort: 7890,
            systemProxySettings: systemHTTPS
        )
        #expect(autoCore.endpoint == BrokerEndpoint(port: 7890))
        #expect(autoCore.description.contains("7890"))

        // .automatic falls back to loopback system HTTPS proxy
        let autoSys = try NativeRemoteFetch.resolve(
            mode: .automatic,
            url: httpsURL,
            runningCoreHTTPPort: nil,
            systemProxySettings: systemHTTPS
        )
        #expect(autoSys.endpoint == BrokerEndpoint(port: 6152))
        #expect(autoSys.description.contains("6152"))

        // .automatic ignores non-loopback system proxy and falls back to DIRECT
        let autoDirect = try NativeRemoteFetch.resolve(
            mode: .automatic,
            url: httpsURL,
            runningCoreHTTPPort: nil,
            systemProxySettings: nonLoopbackSystem
        )
        #expect(autoDirect.endpoint == nil)
        #expect(autoDirect.description.contains("DIRECT"))

        // .direct ignores running core and system proxy
        let directRoute = try NativeRemoteFetch.resolve(
            mode: .direct,
            url: httpsURL,
            runningCoreHTTPPort: 7890,
            systemProxySettings: systemHTTPS
        )
        #expect(directRoute.endpoint == nil)
        #expect(directRoute.description.contains("DIRECT"))

        // .localProxy succeeds with loopback proxy and throws when absent
        let localProxyRoute = try NativeRemoteFetch.resolve(
            mode: .localProxy,
            url: httpsURL,
            runningCoreHTTPPort: nil,
            systemProxySettings: systemHTTPS
        )
        #expect(localProxyRoute.endpoint == BrokerEndpoint(port: 6152))

        var threwWhenMissingProxy = false
        do {
            _ = try NativeRemoteFetch.resolve(
                mode: .localProxy,
                url: httpsURL,
                runningCoreHTTPPort: nil,
                systemProxySettings: nonLoopbackSystem
            )
        } catch {
            threwWhenMissingProxy = true
        }
        #expect(threwWhenMissingProxy == true)

        let wrapped = NativeRemoteFetch.wrapTransportError(
            TidewayError.unavailable("HTTP transport error 7"),
            route: autoCore
        )
        let wrappedText = NativeProductEnvironment.displayError(wrapped)
        #expect(wrappedText.contains("curl 7"))
        #expect(wrappedText.contains("127.0.0.1:7890"))

        let passthrough = NativeRemoteFetch.wrapTransportError(
            TidewayError.invalid("bad input"),
            route: autoCore
        )
        let passthroughIsInvalid = (passthrough as? TidewayError) == .invalid("bad input")
        #expect(passthroughIsInvalid == true)
    }

    @Test("TidewayConfigCoordinator.directOutboundTag finds direct outbound tag regardless of tag name")
    @MainActor
    func directOutboundTagExtraction() throws {
        let customDirectData = try Self.makeConfigData([
            "outbounds": [
                ["type": "selector", "tag": "Proxy", "outbounds": ["direct-out"]],
                ["type": "direct", "tag": "direct-out"]
            ]
        ])
        let customTag = TidewayConfigCoordinator.directOutboundTag(in: customDirectData)
        #expect(customTag == "direct-out")

        let noDirectData = try Self.makeConfigData([
            "outbounds": [
                ["type": "socks", "tag": "Upstream", "server": "127.0.0.1", "server_port": 1080]
            ]
        ])
        let missingTag = TidewayConfigCoordinator.directOutboundTag(in: noDirectData)
        #expect(missingTag == nil)
    }

    @Test("HTTPTransport follows 302 loopback redirect when redirects is true")
    func httpTransportFollowsLoopbackRedirect() async throws {
        final class LoopbackRedirectServer: @unchecked Sendable {
            private let listenFD: Int32
            private let queue = DispatchQueue(label: "tideway-test-redirect-server")
            private let bodyText = "#!name=RedirectedModule\n[Rule]\nIP-CIDR,1.1.1.1/32,DIRECT,no-resolve\n"
            let port: UInt16

            init() throws {
                let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
                guard fd >= 0 else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                }
                var reuse: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = 0
                addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

                let bindResult = withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                guard bindResult == 0, Darwin.listen(fd, 8) == 0 else {
                    let err = errno
                    Darwin.close(fd)
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
                }

                var assigned = sockaddr_in()
                var assignedLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let nameResult = withUnsafeMutablePointer(to: &assigned) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        getsockname(fd, $0, &assignedLen)
                    }
                }
                guard nameResult == 0 else {
                    let err = errno
                    Darwin.close(fd)
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(err))
                }

                self.listenFD = fd
                self.port = UInt16(bigEndian: assigned.sin_port)

                let body = bodyText
                queue.async {
                    while true {
                        let clientFD = Darwin.accept(fd, nil, nil)
                        if clientFD < 0 { break }
                        var buffer = [UInt8](repeating: 0, count: 4096)
                        let readCount = Darwin.read(clientFD, &buffer, buffer.count)
                        let req = readCount > 0 ? String(decoding: buffer.prefix(readCount), as: UTF8.self) : ""
                        let firstLine = req.components(separatedBy: "\r\n").first ?? ""
                        let reply: String
                        if firstLine.contains(" /start ") {
                            reply = "HTTP/1.1 302 Found\r\nLocation: /final.sgmodule\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                        } else {
                            let utf8Count = body.utf8.count
                            reply = "HTTP/1.1 200 OK\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(utf8Count)\r\nConnection: close\r\n\r\n\(body)"
                        }
                        let replyData = Data(reply.utf8)
                        replyData.withUnsafeBytes { raw in
                            if let base = raw.baseAddress {
                                _ = Darwin.write(clientFD, base, replyData.count)
                            }
                        }
                        Darwin.close(clientFD)
                    }
                }
            }

            func stop() {
                Darwin.shutdown(listenFD, SHUT_RDWR)
                Darwin.close(listenFD)
            }
        }

        let server = try LoopbackRedirectServer()
        defer { server.stop() }

        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/start"))
        let session = try HTTPTransport.session(endpoint: nil, redirects: true, cookies: false, timeout: 5)
        defer { session.invalidateAndCancel() }
        let result = try await HTTPTransport.request(session: session, url: url, limit: 1024 * 1024)
        let status = result.status
        let payload = String(decoding: result.data, as: UTF8.self)

        #expect(status == 200)
        #expect(payload.contains("#!name=RedirectedModule"))
    }

    @Test("NativeImportFailure bridges .staleVector to NSError code 6 and formats all cases cleanly in Traditional Chinese")
    func nativeImportFailureDisplayFormatting() {
        let staleCode = (NativeImportFailure.staleVector as NSError).code
        #expect(staleCode == 6)

        let allCases: [NativeImportFailure] = [
            .unverifiedSource,
            .invalidSource("bad syntax"),
            .invalidProvenance,
            .unsupportedLegacyVersion,
            .invalidLegacyShape("missing section"),
            .staleVector,
            .duplicateLayer,
            .invalidLayerOrder,
            .impactRequired,
            .copyDestinationExists,
            .invalidAuthorization,
            .unavailable("bridge offline")
        ]
        for item in allCases {
            let displayed = NativeProductEnvironment.displayError(item)
            let localized = item.localizedDescription
            let displayedEmpty = displayed.isEmpty
            let localizedEmpty = localized.isEmpty
            let hasOpaqueName = displayed.contains("NativeImportFailure") || localized.contains("NativeImportFailure")
            let matches = displayed == localized
            #expect(displayedEmpty == false)
            #expect(localizedEmpty == false)
            #expect(hasOpaqueName == false)
            #expect(matches == true)
        }
        let staleText = NativeProductEnvironment.displayError(NativeImportFailure.staleVector)
        let staleMentionsVersion = staleText.contains("版本")
        #expect(staleMentionsVersion == true)
    }

    @Test("Reopened document with stale recordedUnverified schema reconciles for active catalog overlays, stays fail-closed on mismatches, and upgrades on save")
    @MainActor
    func reopenedStaleRecordedSchemaReconcilesAndImportsModule() async throws {
        let baseTmp = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("tideway-stale-schema-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: baseTmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: baseTmp) }

        let realDir: URL = {
            guard let resolved = realpath(baseTmp.path, nil) else { return baseTmp.resolvingSymlinksInPath() }
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        }()

        let configObject: [String: Any] = [
            "log": ["level": "info"],
            "inbounds": [
                ["type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890]
            ],
            "outbounds": [
                ["type": "direct", "tag": "DIRECT"]
            ],
            "route": [
                "rules": [],
                "final": "DIRECT",
                "find_process": true
            ]
        ]
        let configBytes = try Self.makeConfigData(configObject)
        let configURL = realDir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configURL, options: .atomic)

        // 1. Seed a saved document workspace via NativeAppWorkspace
        let wsSeed = NativeAppWorkspace(dataRoot: realDir)
        await wsSeed.start()
        let seedFailureIsNil = wsSeed.failure == nil
        #expect(seedFailureIsNil == true)
        try await wsSeed.createAndActivateDocument(
            bytes: configBytes,
            name: "stale-doc",
            origin: configURL.path,
            workDirectory: realDir,
            autoSaveScaffolding: false
        )
        try await wsSeed.save()
        let docID = try #require(wsSeed.activeDocument?.id)
        let docDir = realDir.appendingPathComponent("documents/\(docID.uuidString)", isDirectory: true)
        let activeTag = wsSeed.editor.activeCoreTag
        let activeSchema = wsSeed.editor.activeSchemaSHA
        let activeCatalog = wsSeed.editor.activeAdapterIdentity
        await wsSeed.cancelActiveWorkForClose()

        // 2. Rewrite committed revision with legacy stale schemaIdentity & adapterIdentity (commit/binaryDigest/buildIdentity == nil)
        let staleSchema = "15133dc518142b7082f120fa7ed08dabb5b28768850e4bebcde67272cbd58d47"
        let staleAdapter = String(repeating: "0", count: 64)
        let store = try NativeWorkspaceStore(root: docDir)
        let preView = try await store.open()
        let preCommitted = try #require(preView.committed)
        let materialized = try await store.historicalVersion(preCommitted.id, expectedBasis: preView.basis)
        var staleMetadata = preCommitted.metadata.draft
        staleMetadata.core = .init(
            tag: activeTag,
            commit: nil,
            binaryDigest: nil,
            buildIdentity: nil,
            schemaIdentity: staleSchema,
            adapterIdentity: staleAdapter
        )
        let staleSave = try await store.save(.init(
            basis: preView.basis,
            source: preCommitted.source,
            metadata: staleMetadata,
            suppliedAssets: materialized.suppliedAssets,
            allowInvalidOrIncomplete: true
        ))
        let staleRevisionID = try #require(staleSave.currentView.committed?.id)
        let legacyJournal: [String: Any] = [
            "format": 1,
            "records": [[
                "format": 1,
                "nativeRevisionID": staleRevisionID.uuidString,
                "documentID": preCommitted.metadata.draft.documentID.uuidString,
                "sourceSHA": preCommitted.source.digest.hex,
                "catalogSHA": activeCatalog,
                "state": ["selections": [], "contexts": [], "mounts": []]
            ]]
        ]
        try JSONSerialization.data(withJSONObject: legacyJournal)
            .write(to: docDir.appendingPathComponent("ui-form-selections-v1.json"), options: .atomic)

        // 3. Reopen via NativeAppWorkspace: must stay clean (no spurious unsaved drift) and preserve stale recorded schema until save
        let ws = NativeAppWorkspace(dataRoot: realDir)
        await ws.start()
        let wsFailureIsNil = ws.failure == nil
        let activeDocMatches = ws.activeDocument?.id == docID
        let unsavedAfterReopen = ws.editor.hasUnsavedWorkspaceState
        let loadedSchema = ws.editor.metadata?.core.schemaIdentity
        #expect(wsFailureIsNil == true)
        #expect(activeDocMatches == true)
        #expect(unsavedAfterReopen == false)
        #expect(loadedSchema == staleSchema)

        // 4. Generate overlay against active catalog pin succeeds
        let commit40 = "af6e64c3b69e6132ebaee0e1a3d24e93903f6709"
        let binary64 = NativeDigest.hash(Data("mock-core-binary".utf8)).hex
        let evidence64 = NativeDigest.hash(Data("mock-manifest".utf8)).hex
        let activePin = try NativePinnedCoreVector(
            tag: activeTag,
            commit: commit40,
            binaryDigest: binary64,
            buildIdentity: "sing-box-1.14.2",
            schemaDigest: activeSchema,
            adapterVersion: activeCatalog,
            identityEvidenceDigest: evidence64
        )
        let baseCandidate = try await ws.editor.generateOverlay(pin: activePin)
        let baseCandidateNonEmpty = !baseCandidate.source.digest.hex.isEmpty
        #expect(baseCandidateNonEmpty == true)

        // 5. Mismatched pin still fails closed with NativeImportFailure.staleVector
        let wrongSchemaPin = try NativePinnedCoreVector(
            tag: activeTag,
            commit: commit40,
            binaryDigest: binary64,
            buildIdentity: "sing-box-1.14.2",
            schemaDigest: String(repeating: "f", count: 64),
            adapterVersion: activeCatalog,
            identityEvidenceDigest: evidence64
        )
        var wrongSchemaThrewStaleVector = false
        do {
            _ = try await ws.editor.generateOverlay(pin: wrongSchemaPin)
        } catch let err as NativeImportFailure {
            wrongSchemaThrewStaleVector = (err == .staleVector)
        }
        #expect(wrongSchemaThrewStaleVector == true)

        let wrongTagPin = try NativePinnedCoreVector(
            tag: "v9.99.9",
            commit: commit40,
            binaryDigest: binary64,
            buildIdentity: "sing-box-1.14.2",
            schemaDigest: activeSchema,
            adapterVersion: activeCatalog,
            identityEvidenceDigest: evidence64
        )
        var wrongTagThrewStaleVector = false
        do {
            _ = try await ws.editor.generateOverlay(pin: wrongTagPin)
        } catch let err as NativeImportFailure {
            wrongTagThrewStaleVector = (err == .staleVector)
        }
        #expect(wrongTagThrewStaleVector == true)

        // 6. Module + local child script compilation & overlay generation & save migrates metadata.core on disk
        let moduleDir = realDir.appendingPathComponent("modules", isDirectory: true)
        try FileManager.default.createDirectory(at: moduleDir, withIntermediateDirectories: true)
        let scriptFile = moduleDir.appendingPathComponent("helper.js")
        let scriptBytes = Data("console.log('ok');\n".utf8)
        try scriptBytes.write(to: scriptFile, options: .atomic)
        let moduleText = """
        #!name=TestStaleModule
        #!arguments=tokens:tok_1
        [Rule]
        IP-CIDR,1.1.1.1/32,DIRECT,no-resolve
        [Script]
        test-helper = type=generic,script-path=helper.js,argument={{{tokens}}}
        """
        let moduleBytes = Data(moduleText.utf8)
        let moduleFile = moduleDir.appendingPathComponent("test.sgmodule")
        try moduleBytes.write(to: moduleFile, options: .atomic)

        let groupID = UUID()
        let mainRef = NativeModuleSourceRef(origin: moduleFile.absoluteURL.absoluteString, role: "moduleSource", bytes: moduleBytes)
        let childRef = NativeModuleSourceRef(origin: scriptFile.absoluteURL.absoluteString, role: "moduleScriptSource", bytes: scriptBytes)
        let version = NativeModuleVersion(
            groupID: groupID,
            source: mainRef,
            children: [scriptFile.absoluteURL.absoluteString: childRef],
            excludedFrom: nil,
            excludedLines: [],
            parameters: ["tokens": "tok_1"],
            blockedDependencies: [:]
        )
        let record = NativeModuleRecord(
            id: UUID(),
            name: "TestStaleModule",
            origin: moduleFile.absoluteURL.absoluteString,
            version: version,
            parameters: ["tokens": "tok_1"]
        )
        let baseSnap = try #require(ws.editor.snapshot)
        let compiled = try await NativeModuleAdapter.compile(record, bytes: moduleBytes, base: baseSnap, general: [:], dependencies: [:])
        let layers = NativeEditableOverlayState(layers: [compiled.layer])
        let effective = try await ws.editor.generateOverlay(pin: activePin, state: layers)
        let effectiveLayerCount = effective.overlayRecords.count
        #expect(effectiveLayerCount == 1)

        var enabledLayer = compiled.layer
        enabledLayer.enabled = true
        let enabledCandidate = try await ws.editor.generateOverlay(pin: activePin, state: NativeEditableOverlayState(layers: [enabledLayer]))
        let enabledEffectiveText = String(decoding: enabledCandidate.source.bytes, as: UTF8.self)
        let hasInjectedRule = enabledEffectiveText.contains("1.1.1.1/32")
        #expect(hasInjectedRule == true)

        var moduleState = NativeModuleState()
        moduleState.modules = [record]
        moduleState.groups = [.init(id: groupID, members: [record.id.uuidString: version.id])]
        try ws.editor.installModuleScriptWorkspace(
            modules: moduleState,
            scripts: NativeScriptState(),
            layers: layers,
            materials: [
                .init(id: mainRef.id, bytes: moduleBytes),
                .init(id: childRef.id, bytes: scriptBytes)
            ],
            origins: [mainRef, childRef]
        )
        ws.modules.discardInputs()
        try await ws.save()

        let unsavedAfterSave = ws.editor.hasUnsavedWorkspaceState
        let inMemorySchemaAfterSave = ws.editor.metadata?.core.schemaIdentity
        let inMemoryAdapterAfterSave = ws.editor.metadata?.core.adapterIdentity
        #expect(unsavedAfterSave == false)
        #expect(inMemorySchemaAfterSave == activeSchema)
        #expect(inMemoryAdapterAfterSave == activeCatalog)

        let postSaveView = try await NativeWorkspaceStore(root: docDir).open()
        let onDiskSchemaAfterSave = postSaveView.committed?.metadata.draft.core.schemaIdentity
        let onDiskAdapterAfterSave = postSaveView.committed?.metadata.draft.core.adapterIdentity
        #expect(onDiskSchemaAfterSave == activeSchema)
        #expect(onDiskAdapterAfterSave == activeCatalog)

        await ws.cancelActiveWorkForClose()

        // 7. Separate document with explicit pinned commit mismatch MUST STILL fail closed with .staleVector
        let dirExplicitCommit = realDir.appendingPathComponent("explicit-commit", isDirectory: true)
        let docDirExplicit = realDir.appendingPathComponent("explicit-commit-doc", isDirectory: true)
        try FileManager.default.createDirectory(at: dirExplicitCommit, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: docDirExplicit, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let explicitEditor = NativeEditorController()
        try await explicitEditor.load(
            bytes: configBytes,
            name: "explicit-commit",
            sourceOrigin: configURL.path,
            workspace: docDirExplicit,
            workDirectory: realDir
        )
        try await explicitEditor.save()
        let explicitStore = try NativeWorkspaceStore(root: docDirExplicit)
        let explicitView = try await explicitStore.open()
        let explicitCommitted = try #require(explicitView.committed)
        let explicitMats = try await explicitStore.historicalVersion(explicitCommitted.id, expectedBasis: explicitView.basis)
        var explicitMeta = explicitCommitted.metadata.draft
        explicitMeta.core.commit = String(repeating: "1", count: 40)
        _ = try await explicitStore.save(.init(
            basis: explicitView.basis,
            source: explicitCommitted.source,
            metadata: explicitMeta,
            suppliedAssets: explicitMats.suppliedAssets,
            allowInvalidOrIncomplete: true
        ))
        let explicitReopened = NativeEditorController()
        try await explicitReopened.reopen(workspace: docDirExplicit)
        var explicitCommitThrewStaleVector = false
        do {
            _ = try await explicitReopened.generateOverlay(pin: activePin)
        } catch let err as NativeImportFailure {
            explicitCommitThrewStaleVector = (err == .staleVector)
        }
        #expect(explicitCommitThrewStaleVector == true)
    }
}
