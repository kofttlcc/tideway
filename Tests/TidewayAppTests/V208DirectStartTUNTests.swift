import Darwin
import Foundation
import Testing
@testable import TidewayApp
@testable import TidewayCore
@testable import TidewayNativeDocument
@testable import TidewayNativeTransport
@testable import TidewayNativeUI

@Suite("V20.8 Direct Start TUN Without Blocking Confirmation Alert Tests")
struct V208DirectStartTUNTests {
    private static func makePrivateTempDir(_ label: String) throws -> URL {
        let base = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).resolvingSymlinksInPath()
        let raw = base.appendingPathComponent("tideway-v208-direct-start-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: raw,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        guard chmod(raw.path, 0o700) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard let resolved = realpath(raw.path, nil) else {
            return raw.resolvingSymlinksInPath()
        }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
    }

    private static func makeTUNConfigData(
        tunAddress: String = "172.16.0.1/30",
        tunMTU: Int = 9000,
        dnsMode: String = "hijack",
        autoRoute: Bool = true,
        mixedPort: Int = 7890
    ) throws -> Data {
        let object: [String: Any] = [
            "inbounds": [
                [
                    "type": "tun",
                    "tag": "tun-in",
                    "address": [tunAddress],
                    "mtu": tunMTU,
                    "dns_mode": dnsMode,
                    "auto_route": autoRoute
                ],
                [
                    "type": "mixed",
                    "tag": "mixed-in",
                    "listen": "127.0.0.1",
                    "listen_port": mixedPort
                ]
            ],
            "outbounds": [
                [
                    "type": "socks",
                    "tag": "proxy-out",
                    "server": "198.51.100.10",
                    "server_port": 443
                ]
            ]
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    private static func makeNonTUNConfigData(mixedPort: Int = 7890) throws -> Data {
        let object: [String: Any] = [
            "inbounds": [
                [
                    "type": "mixed",
                    "tag": "mixed-in",
                    "listen": "127.0.0.1",
                    "listen_port": mixedPort
                ]
            ],
            "outbounds": [
                [
                    "type": "direct",
                    "tag": "direct"
                ]
            ]
        ]
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    @Test("Cold start and TUN parameter change produce plan.sourceDigest directly without modal confirmation alert")
    @MainActor
    func directTUNPrepareProducesSourceDigestWithoutModalAlert() async throws {
        let runtime = NativeAppRuntime()
        let baseConfig = try Self.makeTUNConfigData(tunMTU: 9000)
        let expectedBasePlan = try #require(try NativeTUNPlan.inspect(baseConfig))

        // Cold start: no active TUN worker or prior confirmation exists.
        let canReuseBeforeStart = runtime.canReuseActiveTUNConfirmation(for: expectedBasePlan)
        #expect(canReuseBeforeStart == false)

        let preparedBase = try await runtime.prepareTUNForApply(
            configBytes: baseConfig,
            cancellation: NativeCancellation()
        )
        let unwrappedBase = try #require(preparedBase)
        let baseDigestMatches = unwrappedBase.confirmationDigest == expectedBasePlan.sourceDigest
        let basePlanMatches = unwrappedBase.plan == expectedBasePlan
        let previewUpdated = runtime.tunPreview == expectedBasePlan.preview
        let tunPanelShown = runtime.showTUN
        #expect(baseDigestMatches == true)
        #expect(basePlanMatches == true)
        #expect(previewUpdated == true)
        #expect(tunPanelShown == true)

        // Modified TUN parameters (e.g. MTU change) also proceed directly with the new plan.sourceDigest.
        let editedConfig = try Self.makeTUNConfigData(tunMTU: 1400)
        let expectedEditedPlan = try #require(try NativeTUNPlan.inspect(editedConfig))
        #expect(expectedEditedPlan.sourceDigest != expectedBasePlan.sourceDigest)

        let preparedEdited = try await runtime.prepareTUNForApply(
            configBytes: editedConfig,
            cancellation: NativeCancellation()
        )
        let unwrappedEdited = try #require(preparedEdited)
        let editedDigestMatches = unwrappedEdited.confirmationDigest == expectedEditedPlan.sourceDigest
        let editedPreviewUpdated = runtime.tunPreview == expectedEditedPlan.preview
        #expect(editedDigestMatches == true)
        #expect(editedPreviewUpdated == true)
    }

    @Test("Non-TUN configuration returns nil from prepareTUNForApply and leaves TUN preview untouched")
    @MainActor
    func nonTUNConfigReturnsNilAndDoesNotTouchTUNState() async throws {
        let runtime = NativeAppRuntime()
        let nonTUNConfig = try Self.makeNonTUNConfigData()

        let prepared = try await runtime.prepareTUNForApply(
            configBytes: nonTUNConfig,
            cancellation: NativeCancellation()
        )
        let isNil = prepared == nil
        let previewNil = runtime.tunPreview == nil
        let showTUN = runtime.showTUN
        #expect(isNil == true)
        #expect(previewNil == true)
        #expect(showTUN == false)
    }

    @Test("Invalid TUN configurations fail preflight honestly without silent bypass")
    @MainActor
    func invalidTUNConfigFailsPreflightWithoutSilentBypass() async throws {
        let missingAddress: [String: Any] = [
            "inbounds": [
                ["type": "tun", "tag": "tun-in", "mtu": 9000, "auto_route": true]
            ],
            "outbounds": [["type": "direct", "tag": "direct"]]
        ]
        let invalidMTU: [String: Any] = [
            "inbounds": [
                ["type": "tun", "tag": "tun-in", "address": ["172.16.0.1/30"], "mtu": 100, "auto_route": true]
            ],
            "outbounds": [["type": "direct", "tag": "direct"]]
        ]
        let multipleTUN: [String: Any] = [
            "inbounds": [
                ["type": "tun", "tag": "tun-1", "address": ["172.16.0.1/30"], "auto_route": true],
                ["type": "tun", "tag": "tun-2", "address": ["172.16.0.5/30"], "auto_route": true]
            ],
            "outbounds": [["type": "direct", "tag": "direct"]]
        ]
        let dynamicRouteSet: [String: Any] = [
            "inbounds": [
                [
                    "type": "tun",
                    "tag": "tun-in",
                    "address": ["172.16.0.1/30"],
                    "auto_route": true,
                    "route_address_set": ["geoip-cn"]
                ]
            ],
            "outbounds": [["type": "direct", "tag": "direct"]]
        ]

        let cases: [(payload: [String: Any], expectedCode: String)] = [
            (missingAddress, "tunAddressRequired"),
            (invalidMTU, "tunMTUInvalid"),
            (multipleTUN, "multipleTUNResponsibility"),
            (dynamicRouteSet, "tunDynamicRoutes")
        ]

        for testCase in cases {
            let runtime = NativeAppRuntime()
            let bytes = try JSONSerialization.data(withJSONObject: testCase.payload, options: [.sortedKeys])
            var observedCode: String?
            do {
                _ = try await runtime.prepareTUNForApply(
                    configBytes: bytes,
                    cancellation: NativeCancellation()
                )
            } catch let failure as NativeRuntimeFailure {
                observedCode = failure.code
            }
            #expect(observedCode == testCase.expectedCode)
            #expect(runtime.tunPreview == nil)
            #expect(runtime.showTUN == false)
        }
    }

    @Test("Pre-cancelled preparation aborts prepareTUNForApply cleanly")
    @MainActor
    func cancelledTUNPrepareAbortsCleanly() async throws {
        let runtime = NativeAppRuntime()
        let config = try Self.makeTUNConfigData()
        let cancellation = NativeCancellation()
        cancellation.cancel()

        var observedCode: String?
        do {
            _ = try await runtime.prepareTUNForApply(
                configBytes: config,
                cancellation: cancellation
            )
        } catch let failure as NativeRuntimeFailure {
            observedCode = failure.code
        }
        #expect(observedCode == "cancelled")
        #expect(runtime.tunPreview == nil)
        #expect(runtime.showTUN == false)
    }

    @Test("Backend TUNOrchestratorClient still enforces confirmation digest and helper verification")
    @MainActor
    func backendTakeoverStillEnforcesDigestAndHelperVerification() async throws {
        let runtime = NativeAppRuntime()
        let config = try Self.makeTUNConfigData()
        let prepared = try #require(
            try await runtime.prepareTUNForApply(
                configBytes: config,
                cancellation: NativeCancellation()
            )
        )

        // 1) Missing or mismatched digest must fail closed with tunPreviewRequired.
        let noContentsOrchestrator = TUNOrchestratorClient(contents: nil)
        var missingDigestCode: String?
        do {
            _ = try await noContentsOrchestrator.prepareForTakeoverIfNeeded(
                bytes: config,
                confirmationDigest: nil,
                coreSHA256: String(repeating: "a", count: 64),
                sessionID: UUID(),
                cancellation: NativeRuntimeCancellation()
            )
        } catch let failure as NativeRuntimeFailure {
            missingDigestCode = failure.code
        }
        #expect(missingDigestCode == "tunPreviewRequired")

        // 2) Valid plan.sourceDigest when bundle has no helper contents still fails closed.
        var unavailableContentsCode: String?
        do {
            _ = try await noContentsOrchestrator.prepareForTakeoverIfNeeded(
                bytes: config,
                confirmationDigest: prepared.confirmationDigest,
                coreSHA256: String(repeating: "a", count: 64),
                sessionID: UUID(),
                cancellation: NativeRuntimeCancellation()
            )
        } catch let failure as NativeRuntimeFailure {
            unavailableContentsCode = failure.code
        }
        #expect(unavailableContentsCode == "tunPreviewRequired")

        // 3) Valid plan.sourceDigest with an unverified/uninstalled contents directory still fails helper check.
        let tempContents = try Self.makePrivateTempDir("uninstalled-contents")
        defer { try? FileManager.default.removeItem(at: tempContents) }

        let unverifiedOrchestrator = TUNOrchestratorClient(contents: tempContents)
        var helperFailureThrown = false
        do {
            _ = try await unverifiedOrchestrator.prepareForTakeoverIfNeeded(
                bytes: config,
                confirmationDigest: prepared.confirmationDigest,
                coreSHA256: String(repeating: "a", count: 64),
                sessionID: UUID(),
                cancellation: NativeRuntimeCancellation()
            )
        } catch {
            helperFailureThrown = true
        }
        #expect(helperFailureThrown == true)
    }

    @Test("NativeAppRuntime.apply reports unavailable service honestly in headless background mode without blocking")
    @MainActor
    func runtimeApplyFailsHonestlyWhenServiceUnavailableWithoutModalAlert() async throws {
        let dir = try Self.makePrivateTempDir("headless-apply")
        defer { try? FileManager.default.removeItem(at: dir) }

        let configBytes = try Self.makeTUNConfigData()
        let configURL = dir.appendingPathComponent("config.jsonc")
        try configBytes.write(to: configURL, options: .atomic)

        let ws = NativeAppWorkspace(dataRoot: dir)
        await ws.start()

        try await ws.createAndActivateDocument(
            bytes: configBytes,
            name: "v208-direct-start-doc",
            origin: configURL.path,
            workDirectory: dir,
            autoSaveScaffolding: false
        )
        try await ws.save()

        await ws.runtime.apply(ws)

        let busyAfterApply = ws.runtime.busy
        let failureMessage = ws.runtime.failure ?? ""
        #expect(busyAfterApply == false)
        #expect(failureMessage.contains("unavailable"))

        await ws.cancelActiveWorkForClose()
    }
}
