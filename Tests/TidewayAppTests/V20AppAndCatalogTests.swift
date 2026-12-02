import AppKit
import Darwin
import Foundation
import Testing
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

@Suite("V20 App Error Display, LocateCatalogDirectory & NativeAppOverlays Tests", .serialized)
struct V20AppAndCatalogTests {
    private static func makePrivateTempDir(_ label: String) throws -> URL {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let raw = base.appendingPathComponent("tideway-v20-app-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raw, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let resolved = Darwin.realpath(raw.path, nil) {
            defer { Darwin.free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        }
        return raw.resolvingSymlinksInPath()
    }

    @Test("HTTPTransportError formats Chinese messages via NativeProductEnvironment.displayError and wraps routes via NativeRemoteFetch")
    func httpTransportErrorDisplayAndRouteWrapping() throws {
        let codes: [Int32] = [6, 7, 28, 35, 42, 52, 56, 60, 97, 99]
        for code in codes {
            let notSentText = NativeProductEnvironment.displayError(HTTPTransportError.notSent(code: code))
            let uncertainText = NativeProductEnvironment.displayError(HTTPTransportError.uncertain(code: code, requestSize: 512))
            #expect(notSentText.contains("curl \(code)"))
            #expect(!notSentText.contains("HTTP transport error"))
            #expect(notSentText == uncertainText)
        }

        let targetURL = try #require(URL(string: "https://example.com/module.sgmodule"))
        let coreRoute = try NativeRemoteFetch.resolve(mode: .automatic, url: targetURL, runningCoreHTTPPort: 7890, systemProxySettings: nil)
        let directRoute = try NativeRemoteFetch.resolve(mode: .direct, url: targetURL, runningCoreHTTPPort: 7890, systemProxySettings: nil)

        let wrappedNotSent = NativeRemoteFetch.wrapTransportError(HTTPTransportError.notSent(code: 7), route: coreRoute)
        let wrappedNotSentText = NativeProductEnvironment.displayError(wrappedNotSent)
        #expect(wrappedNotSentText.contains("curl 7"))
        #expect(wrappedNotSentText.contains("（路徑："))
        #expect(wrappedNotSentText.contains("127.0.0.1:7890"))

        let wrappedUncertain = NativeRemoteFetch.wrapTransportError(HTTPTransportError.uncertain(code: 52, requestSize: 256), route: directRoute)
        let wrappedUncertainText = NativeProductEnvironment.displayError(wrappedUncertain)
        #expect(wrappedUncertainText.contains("curl 52"))
        #expect(wrappedUncertainText.contains("（路徑："))
        #expect(wrappedUncertainText.contains("直連 (DIRECT)"))
    }

    @Test("NativeProductEnvironment.locateSchemaFile and verifiedSchemaSHA256 resolve bundled sing-box.schema.json")
    func locateSchemaFileAndVerifiedDigest() throws {
        let fm = FileManager.default
        let schemaURL = try NativeProductEnvironment.locateSchemaFile()
        #expect(fm.fileExists(atPath: schemaURL.path))
        let digest = try NativeProductEnvironment.verifiedSchemaSHA256()
        #expect(digest == NativeEditorController.fixedSchemaSHA256)
    }

    @Test("NativeAppOverlays supports layer editing, preview/confirm caching, prepareRuntime, and cache invalidation")
    @MainActor
    func nativeAppOverlaysBasicLifecycle() async throws {
        let dir = try Self.makePrivateTempDir("overlays")
        defer { try? FileManager.default.removeItem(at: dir) }

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()
        #expect(ws.failure == nil)

        let configText = """
        {
          "log": { "level": "info" },
          "inbounds": [
            { "type": "mixed", "tag": "mixed-in", "listen": "127.0.0.1", "listen_port": 7890 }
          ],
          "outbounds": [
            { "type": "direct", "tag": "DIRECT" }
          ],
          "route": { "rules": [], "final": "DIRECT", "find_process": true }
        }
        """
        let srcFile = dir.appendingPathComponent("base.jsonc")
        let configBytes = Data(configText.utf8)
        try configBytes.write(to: srcFile, options: .atomic)

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "overlay-test",
            origin: srcFile.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        let activeSchema = ws.editor.activeSchemaSHA
        let activeCatalog = ws.editor.activeAdapterIdentity
        let manifest = NativeRuntimeManifest(
            serviceName: "local.tideway.native.runtime.development",
            distribution: "sing-box-1.14.2+tideway.local.1",
            coreOriginalSHA256: String(repeating: "a", count: 64),
            coreSHA256: String(repeating: "b", count: 64),
            coreVersion: "1.14.2",
            coreBuild: "af6e64c3b69e6132ebaee0e1a3d24e93903f6709",
            schemaSHA256: activeSchema,
            catalogSHA256: activeCatalog
        )
        ws.runtime.preferredComposition = NativeCompatibleComposition(
            id: manifest.distribution ?? "sing-box-1.14.2+tideway.local.1",
            title: "sing-box \(manifest.coreVersion)",
            origin: "test-pinned",
            corePath: "Helpers/NativeCoreWorker",
            manifest: manifest
        )

        // 1. Disabled overlay baseline: isConfirmedCurrent is true and prepareRuntime caches original bytes.
        #expect(ws.overlays.state.enabled == false)
        #expect(ws.overlays.isConfirmedCurrent(manifest: manifest) == true)
        try await ws.overlays.prepareRuntime(manifest: manifest)
        let disabledCfg = try ws.overlays.configuration(manifest: manifest)
        #expect(disabledCfg.bytes == ws.editor.snapshot?.source.bytes)
        #expect(disabledCfg.proof == nil)

        // 2. Create layer and attach a valid patch, enabling overlays (unconfirmed -> isConfirmedCurrent == false).
        try ws.overlays.createLayer()
        let layerID = try #require(ws.overlays.selectedID)
        var nextState = ws.overlays.state
        let idx = try #require(nextState.layers.firstIndex(where: { $0.id == layerID }))
        nextState.layers[idx].enabled = true
        nextState.layers[idx].impacts = ["日誌等級"]
        nextState.layers[idx].patches.append(
            NativeEditableOverlayPatch(
                id: UUID(),
                action: .replaceValue,
                pointer: "/log/level",
                keyToken: nil,
                payload: Data("\"debug\"".utf8)
            )
        )
        try ws.editor.installOverlayState(nextState)
        #expect(ws.overlays.state.enabled == true)
        #expect(ws.overlays.isConfirmedCurrent(manifest: manifest) == false)

        // 3. preview() -> confirm() -> prepareRuntime() applies patch cleanly and caches runtime config.
        try await ws.overlays.preview()
        let pending = try #require(ws.overlays.pending)
        #expect(pending.blockers.isEmpty)
        #expect(ws.overlays.canUsePending == true)
        #expect(String(decoding: pending.source.bytes, as: UTF8.self).contains("\"debug\""))

        try ws.overlays.confirm()
        #expect(ws.overlays.pending == nil)
        #expect(ws.overlays.isConfirmedCurrent(manifest: manifest) == true)

        try await ws.overlays.validateDependenciesOnce(manifest: manifest)
        #expect(ws.overlays.hasValidatedDependencies(manifest: manifest) == true)

        try await ws.overlays.prepareRuntime(manifest: manifest, validateDependencies: false)
        let enabledCfg = try ws.overlays.configuration(manifest: manifest)
        #expect(enabledCfg.proof != nil)
        #expect(String(decoding: enabledCfg.bytes, as: UTF8.self).contains("\"debug\""))

        // 4. Invalidation clears runtime cache and forces fresh prepareRuntime().
        ws.overlays.invalidateDefaultOutputCarrier()
        var threwStale = false
        do {
            _ = try ws.overlays.configuration(manifest: manifest)
        } catch let failure as NativeRuntimeFailure {
            threwStale = failure.code == "overlayStale"
        }
        #expect(threwStale == true)

        try await ws.overlays.prepareRuntime(manifest: manifest, validateDependencies: false)
        let rebuiltCfg = try ws.overlays.configuration(manifest: manifest)
        #expect(rebuiltCfg.proof != nil)
        #expect(String(decoding: rebuiltCfg.bytes, as: UTF8.self).contains("\"debug\""))

        #expect(await ws.overlays.cancelAndJoin() == true)
        await ws.cancelActiveWorkForClose()
    }

    @Test("About panel displays Tideway version and build without exposing sing-box version")
    func aboutPanelDisplaysTidewayVersionWithoutSingBoxVersion() {
        let bundled = TidewayAboutInfo.options(infoDictionary: [
            "CFBundleShortVersionString": "20.5",
            "CFBundleVersion": "20261122",
        ])
        let appName = bundled[.applicationName] as? String
        let appVersion = bundled[.applicationVersion] as? String
        let buildVersion = bundled[.version] as? String
        let credits = (bundled[.credits] as? NSAttributedString)?.string ?? ""

        #expect(appName == "汐流（Tideway）")
        #expect(credits.contains("Tideway"))
        #expect(appVersion == "20.5")
        #expect(buildVersion == "20261122")
        #expect(!appVersion!.localizedCaseInsensitiveContains("sing-box"))
        #expect(!appVersion!.contains("1.14"))
        #expect(!credits.localizedCaseInsensitiveContains("sing-box"))
        #expect(!credits.contains("1.14"))

        let fallback = TidewayAboutInfo.options(infoDictionary: [
            "CFBundleShortVersionString": "   ",
            "CFBundleVersion": "",
        ])
        let fallbackAppVersion = fallback[.applicationVersion] as? String
        let fallbackBuildVersion = fallback[.version] as? String
        #expect(fallbackAppVersion == TidewayAboutInfo.fallbackShortVersion)
        #expect(fallbackBuildVersion == TidewayAboutInfo.fallbackBuildVersion)
        #expect(!fallbackAppVersion!.localizedCaseInsensitiveContains("sing-box"))
    }
}
