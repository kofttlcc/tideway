import Foundation
import Testing
@testable import TidewayNativeDocument

@Suite("M2 Module Import Vector, Work Directory & State Verification")
struct ModuleImportVectorTests {
    private static let validCommit40 = "af6e64c3b69e6132ebaee0e1a3d24e93903f6709"

    private static func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tideway-doc-m2-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let resolved = realpath(dir.path, nil) {
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        }
        return dir.resolvingSymlinksInPath()
    }

    @Test("NativeImportFailure.staleVector bridges to NSError code 6")
    func staleVectorNSErrorCodeIs6() {
        let error = NativeImportFailure.staleVector as NSError
        #expect(error.code == 6)
    }

    @Test("NativePinnedCoreVector rejects empty or malformed vector fields with .staleVector and accepts valid hex pins")
    func pinnedCoreVectorValidation() throws {
        let digest64 = NativeDigest.hash(Data("valid-binary".utf8)).hex
        let schema64 = NativeDigest.hash(Data("valid-schema".utf8)).hex
        let evidence64 = NativeDigest.hash(Data("valid-manifest".utf8)).hex

        let valid = try NativePinnedCoreVector(
            tag: "v1.14.2",
            commit: Self.validCommit40,
            binaryDigest: digest64,
            buildIdentity: "sing-box-1.14.2",
            schemaDigest: schema64,
            adapterVersion: "contract-sha",
            identityEvidenceDigest: evidence64
        )
        #expect(valid.commit == Self.validCommit40)

        #expect(throws: NativeImportFailure.staleVector) {
            _ = try NativePinnedCoreVector(
                tag: "v1.14.2",
                commit: "",
                binaryDigest: digest64,
                buildIdentity: "sing-box-1.14.2",
                schemaDigest: schema64,
                adapterVersion: "contract-sha",
                identityEvidenceDigest: evidence64
            )
        }
        #expect(throws: NativeImportFailure.staleVector) {
            _ = try NativePinnedCoreVector(
                tag: "v1.14.2",
                commit: Self.validCommit40.uppercased(),
                binaryDigest: digest64,
                buildIdentity: "sing-box-1.14.2",
                schemaDigest: schema64,
                adapterVersion: "contract-sha",
                identityEvidenceDigest: evidence64
            )
        }
        #expect(throws: NativeImportFailure.staleVector) {
            _ = try NativePinnedCoreVector(
                tag: "v1.14.2",
                commit: Self.validCommit40,
                binaryDigest: digest64,
                buildIdentity: "sing-box-1.14.2",
                schemaDigest: "",
                adapterVersion: "contract-sha",
                identityEvidenceDigest: evidence64
            )
        }
        #expect(throws: NativeImportFailure.staleVector) {
            _ = try NativePinnedCoreVector(
                tag: "v1.14.2",
                commit: Self.validCommit40,
                binaryDigest: digest64,
                buildIdentity: "sing-box-1.14.2",
                schemaDigest: schema64,
                adapterVersion: "",
                identityEvidenceDigest: evidence64
            )
        }
        #expect(throws: NativeImportFailure.staleVector) {
            _ = try NativePinnedCoreVector(
                tag: "v1.14.2",
                commit: Self.validCommit40,
                binaryDigest: digest64,
                buildIdentity: "",
                schemaDigest: schema64,
                adapterVersion: "contract-sha",
                identityEvidenceDigest: evidence64
            )
        }
    }

    @Test("NativeWorkspaceStore creates work directory and NativeOverlayEngine generates layer patch")
    func workspaceStoreWorkDirectoryAndOverlayGenerate() async throws {
        let root = try Self.makeTempDir("workspace")
        defer { try? FileManager.default.removeItem(at: root) }

        _ = try NativeWorkspaceStore(root: root)
        let workURL = root.appendingPathComponent("work", isDirectory: true)
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: workURL.path, isDirectory: &isDir)
        #expect(exists && isDir.boolValue)

        let baseBytes = Data(#"{"route":{"rules":[]},"outbounds":[{"type":"direct","tag":"Direct"}]}"#.utf8)
        let session = NativeDocumentSession(source: NativeByteSource(baseBytes))
        let snapshot = await session.snapshot()
        let workSelection = try NativeWorkDirectorySelection(explicitURL: workURL)

        let pin = try NativePinnedCoreVector(
            tag: "v1.14.2",
            commit: Self.validCommit40,
            binaryDigest: NativeDigest.hash(Data("bin".utf8)).hex,
            buildIdentity: "sing-box-1.14.2",
            schemaDigest: NativeDigest.hash(Data("schema".utf8)).hex,
            adapterVersion: "native-executable-1",
            identityEvidenceDigest: NativeDigest.hash(Data("evidence".utf8)).hex
        )
        let metadata = NativeMetadataDraft(
            documentID: snapshot.revision.documentID,
            displayName: "Test Profile",
            workDirectory: workSelection.record.path,
            core: .init(
                tag: pin.tag,
                commit: pin.commit,
                binaryDigest: pin.binaryDigest,
                buildIdentity: pin.buildIdentity,
                schemaIdentity: pin.schemaDigest,
                adapterIdentity: pin.adapterVersion
            )
        )
        let archive = try NativeSourceSnapshot(productBytes: baseBytes, originPath: "test.json", role: "rootConfig")
        let rulePayload = Data(#"{"action":"route","ip_cidr":"124.221.69.228/32","outbound":"Direct"}"#.utf8)
        let layer = NativeOverlayLayer(
            id: UUID(),
            name: "po0 防火墙自动加白",
            kind: .module,
            enabled: true,
            source: archive,
            adapterVersion: "native-overlay-1",
            patches: [
                NativeOverlayPatch(
                    action: .prependElement,
                    pointer: "/route/rules",
                    payload: try NativeSourceSnapshot(productBytes: rulePayload, originPath: "module.sgmodule#line=10", role: "modulePatch"),
                    rule: "moduleSourceLine:10"
                )
            ],
            impacts: ["原生路徑 /route/rules"]
        )

        let vector = try NativeOverlayEngine.vector(
            snapshot: snapshot,
            metadata: metadata,
            pin: pin,
            workDirectory: workSelection,
            assets: [],
            layers: [layer]
        )
        let candidate = try await NativeOverlayEngine.generate(
            session: session,
            sourceArchive: archive,
            metadata: metadata,
            pin: pin,
            workDirectory: workSelection,
            assets: [],
            layers: [layer],
            expected: vector
        )
        #expect(candidate.blockers.isEmpty)
        let effectiveJSON = try JSONSerialization.jsonObject(with: candidate.source.bytes) as? [String: Any]
        let route = effectiveJSON?["route"] as? [String: Any]
        let rules = route?["rules"] as? [[String: Any]]
        #expect(rules?.count == 1)
        #expect(rules?.first?["ip_cidr"] as? String == "124.221.69.228/32")
    }

    @Test("NativeModuleState, NativeScriptOptions, NativeScriptPanelPresentation and NativeScriptState roundtrip and verify")
    func moduleAndScriptStateVerification() throws {
        let moduleBytes = Data("#!name=po0\n[Rule]\nIP-CIDR,124.221.69.228/32,DIRECT,no-resolve\n".utf8)
        let scriptBytes = Data("$done({title:\"ok\",content:\"ready\"});\n".utf8)

        let moduleRef = NativeModuleSourceRef(origin: "https://example.com/po0.sgmodule", role: "moduleSource", bytes: moduleBytes)
        let scriptRef = NativeModuleSourceRef(origin: "https://example.com/po0.js", role: "moduleScriptSource", bytes: scriptBytes)

        let groupID = UUID()
        let moduleID = UUID()
        let version = NativeModuleVersion(
            groupID: groupID,
            source: moduleRef,
            children: [scriptRef.origin: scriptRef],
            parameters: ["tokens": "pgnfw_demo@0"]
        )
        var moduleRecord = NativeModuleRecord(
            id: moduleID,
            name: "po0 防火墙自动加白",
            origin: moduleRef.origin,
            version: version,
            parameters: ["tokens": "pgnfw_demo@0"]
        )
        moduleRecord.nativeDifferencesAccepted = true
        moduleRecord.enabled = true

        var moduleState = NativeModuleState()
        moduleState.modules = [moduleRecord]
        moduleState.groups = [NativeModuleGroupRevision(id: groupID, members: [moduleID.uuidString: version.id])]

        let assets: [NativeAssetBasis] = [
            NativeAssetBasis(id: moduleRef.id, label: "module", suppliedBytes: moduleBytes),
            NativeAssetBasis(id: scriptRef.id, label: "script", suppliedBytes: scriptBytes),
        ]
        try moduleState.verify(assets: assets)

        let encodedModuleState = try JSONEncoder().encode(moduleState)
        let decodedModuleState = try JSONDecoder().decode(NativeModuleState.self, from: encodedModuleState)
        #expect(decodedModuleState == moduleState)

        let presentation = NativeScriptPanelPresentation(
            name: "po0-fw",
            title: "po0 防火墙加白",
            content: "点击刷新",
            style: "good",
            icon: "checkmark.shield",
            iconColor: "#34C759"
        )
        try presentation.verify()

        var panelOptions = NativeScriptOptions()
        panelOptions.type = "generic"
        panelOptions.timeout = 60
        panelOptions.argument = "tokens=pgnfw_demo@0"
        var automation = NativeScriptAutomationOptions()
        automation.panel = true
        automation.panelInterval = 300
        automation.presentation = presentation
        panelOptions.automation = automation
        try panelOptions.verify()

        var cronOptions = NativeScriptOptions()
        cronOptions.type = "cron"
        cronOptions.cronexp = "*/10 * * * *"
        cronOptions.timeout = 60
        try cronOptions.verify()

        var eventOptions = NativeScriptOptions()
        eventOptions.type = "event"
        eventOptions.eventName = "network-changed"
        eventOptions.timeout = 60
        try eventOptions.verify()

        let scriptVersion = NativeScriptVersion(
            source: scriptRef,
            options: panelOptions,
            dependencyDigest: NativeDigest.hash(Data("dep".utf8)).hex
        )
        var scriptRecord = NativeScriptRecord(
            name: "po0-fw-panel",
            origin: scriptRef.origin,
            version: scriptVersion,
            moduleID: moduleID,
            moduleScriptName: "po0-fw-panel"
        )
        scriptRecord.activation = NativeScriptActivation(
            versionID: scriptVersion.id,
            definitionDigest: try scriptVersion.definitionDigest
        )

        var scriptState = NativeScriptState()
        scriptState.records = [scriptRecord]
        try scriptState.verify(assets: assets)

        let encodedScriptState = try JSONEncoder().encode(scriptState)
        let decodedScriptState = try JSONDecoder().decode(NativeScriptState.self, from: encodedScriptState)
        #expect(decodedScriptState == scriptState)
    }

    @Test("Resolving symlinks on workDirectory enables StoreDirectory O_NOFOLLOW overlay generation")
    func resolvedSymlinkWorkDirectoryEnablesOverlayGeneration() throws {
        let root = try Self.makeTempDir("symlink-work")
        defer { try? FileManager.default.removeItem(at: root) }

        let targetWork = root.appendingPathComponent("real-work", isDirectory: true)
        try FileManager.default.createDirectory(at: targetWork, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let linkWork = root.appendingPathComponent("link-work", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkWork, withDestinationURL: targetWork)

        #expect(throws: Error.self) {
            let unresolved = try NativeWorkDirectorySelection(explicitURL: linkWork)
            _ = try StoreDirectory.absolute(unresolved.record.path)
        }

        let resolvedPath: URL = {
            if let real = realpath(linkWork.path, nil) {
                defer { free(real) }
                return URL(fileURLWithPath: String(cString: real), isDirectory: true)
            }
            return linkWork.resolvingSymlinksInPath()
        }()
        let resolved = try NativeWorkDirectorySelection(explicitURL: resolvedPath)
        let dir = try StoreDirectory.absolute(resolved.record.path)
        #expect(dir.path == targetWork.path)
    }
}
