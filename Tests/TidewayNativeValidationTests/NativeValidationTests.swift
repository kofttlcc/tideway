import Foundation
import Testing
@testable import TidewayNativeDocument
@testable import TidewayNativeValidation

private enum ValidationFixturePaths {
    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    static func catalogFile(_ name: String) throws -> Data {
        try Data(contentsOf: repoRoot.appendingPathComponent("Resources/Catalog/\(name)"))
    }

    static func fixtureFile(_ name: String) throws -> Data {
        try Data(contentsOf: repoRoot.appendingPathComponent("Tests/Fixtures/\(name)"))
    }
}

@Suite("TidewayNativeValidation Draft 2020-12 Schema Checks")
struct NativeValidationTests {
    @Test("Validates conformant JSONC profile against sing-box.schema.json")
    func validSingBoxSchemaConforms() async throws {
        let schemaBytes = try ValidationFixturePaths.catalogFile("sing-box.schema.json")
        let context = try NativeValidationContext.prepare(schemaBytes: schemaBytes, pin: .fixed)
        let validBytes = try ValidationFixturePaths.fixtureFile("valid-singbox.jsonc")
        let session = NativeDocumentSession(source: NativeByteSource(validBytes))
        let snapshot = await session.snapshot()

        let report = await NativeValidation.evaluate(
            snapshot,
            context: context,
            policy: .init(targetOS: "darwin", availableBuildTags: nil, implementedAppIDs: nil, includeRuntimeReminder: false)
        )
        #expect(report.state == .conforms)
        #expect(report.isCurrent(for: snapshot, context: context, policy: .init(targetOS: "darwin", includeRuntimeReminder: false)))
        #expect(report.diagnostics.filter { $0.severity == .error }.isEmpty)
        #expect(report.evaluatedSchemaInstancePairs > 0)

        let unknownKeyBytes = try ValidationFixturePaths.fixtureFile("sample-singbox.jsonc")
        let unknownKeySnapshot = await NativeDocumentSession(source: NativeByteSource(unknownKeyBytes)).snapshot()
        let unknownKeyReport = await NativeValidation.evaluate(
            unknownKeySnapshot,
            context: context,
            policy: .init(targetOS: "darwin", availableBuildTags: nil, implementedAppIDs: nil, includeRuntimeReminder: false)
        )
        #expect(unknownKeyReport.state == .doesNotConform)
        #expect(unknownKeyReport.diagnostics.contains { $0.instancePointer == "/x-custom-preserve" })
    }

    @Test("Rejects invalid types and missing required fields against sing-box.schema.json")
    func invalidSingBoxSchemaRejected() async throws {
        let schemaBytes = try ValidationFixturePaths.catalogFile("sing-box.schema.json")
        let context = try NativeValidationContext.prepare(schemaBytes: schemaBytes, pin: .fixed)
        let invalidBytes = try ValidationFixturePaths.fixtureFile("invalid-singbox.json")
        let session = NativeDocumentSession(source: NativeByteSource(invalidBytes))
        let snapshot = await session.snapshot()

        let report = await NativeValidation.evaluate(
            snapshot,
            context: context,
            policy: .init(targetOS: "darwin", includeRuntimeReminder: false)
        )
        #expect(report.state == .doesNotConform)
        #expect(!report.diagnostics.filter { $0.severity == .error }.isEmpty)
    }

    @Test("Dynamic caller Schema evaluation works cleanly without hardcoded element counts")
    func dynamicCallerSchemaWithoutCountLock() async throws {
        let dynamicSchema = """
        {
          "$schema": "https://json-schema.org/draft/2020-12/schema",
          "type": "object",
          "required": ["tag", "type", "port"],
          "properties": {
            "tag": { "type": "string" },
            "type": { "type": "string", "enum": ["socks", "http", "mixed"] },
            "port": { "type": "integer", "minimum": 1, "maximum": 65535 },
            "items": {
              "type": "array",
              "items": { "type": "string" }
            }
          }
        }
        """
        let schemaBytes = Data(dynamicSchema.utf8)
        let context = try NativeValidationContext.prepare(
            schemaBytes: schemaBytes,
            pin: .callerSchema(schemaBytes)
        )

        let goodDoc = NativeDocumentSession(source: NativeByteSource(Data("""
        { "tag": "in-1", "type": "mixed", "port": 7890, "items": ["a", "b", "c", "d"] }
        """.utf8)))
        let goodReport = await NativeValidation.evaluate(
            await goodDoc.snapshot(),
            context: context,
            policy: .init(includeRuntimeReminder: false)
        )
        #expect(goodReport.state == .conforms)

        let missingRequiredDoc = NativeDocumentSession(source: NativeByteSource(Data("""
        { "tag": "in-1", "type": "socks" }
        """.utf8)))
        let missingReport = await NativeValidation.evaluate(
            await missingRequiredDoc.snapshot(),
            context: context,
            policy: .init(includeRuntimeReminder: false)
        )
        #expect(missingReport.state == .doesNotConform)
        #expect(missingReport.diagnostics.contains { $0.missingProperty != nil || $0.code.contains("required") })

        let badTypeDoc = NativeDocumentSession(source: NativeByteSource(Data("""
        { "tag": "in-1", "type": "socks", "port": "7890" }
        """.utf8)))
        let badTypeReport = await NativeValidation.evaluate(
            await badTypeDoc.snapshot(),
            context: context,
            policy: .init(includeRuntimeReminder: false)
        )
        #expect(badTypeReport.state == .doesNotConform)
        #expect(badTypeReport.diagnostics.contains { $0.severity == .error })
    }

    @Test("Validates Aether v2 inbound and outbound against sing-box.schema.json")
    func aetherSchemaAndCatalogConforms() async throws {
        let schemaBytes = try ValidationFixturePaths.catalogFile("sing-box.schema.json")
        let context = try NativeValidationContext.prepare(
            schemaBytes: schemaBytes,
            pin: .fixed
        )
        let policy = NativeValidationPolicy(
            targetOS: "darwin",
            availableBuildTags: nil,
            implementedAppIDs: nil,
            includeRuntimeReminder: false
        )

        let validJSON = """
        {
          "inbounds": [
            {
              "type": "aether",
              "tag": "aether-in",
              "listen": "127.0.0.1",
              "listen_port": 10443,
              "users": [
                { "name": "alice", "key": "0123456789abcdef0123456789abcdef" }
              ],
              "private_key": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
              "time_window": "30s",
              "handshake_timeout": "6s",
              "heartbeat_interval": "30s",
              "disable_shaping": true,
              "multiplex": { "enabled": true }
            }
          ],
          "outbounds": [
            {
              "type": "aether",
              "tag": "aether-out",
              "server": "127.0.0.1",
              "server_port": 10443,
              "password": "0123456789abcdef0123456789abcdef",
              "cipher": "auto",
              "public_key": "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=",
              "network": ["tcp", "udp"],
              "heartbeat_interval": "30s",
              "disable_shaping": false,
              "udp_over_tcp": { "enabled": true, "version": 2 },
              "multiplex": { "enabled": true }
            }
          ]
        }
        """
        let snapshot = await NativeDocumentSession(source: NativeByteSource(Data(validJSON.utf8))).snapshot()
        let report = await NativeValidation.evaluate(snapshot, context: context, policy: policy)
        #expect(report.state == .conforms)
        #expect(report.diagnostics.filter { $0.severity == .error }.isEmpty)
    }

    @Test("Rejects invalid types and missing required fields on Aether outbounds")
    func aetherForbiddenV1AndInvalidValuesRejected() async throws {
        let schemaBytes = try ValidationFixturePaths.catalogFile("sing-box.schema.json")
        let context = try NativeValidationContext.prepare(
            schemaBytes: schemaBytes,
            pin: .fixed
        )
        let policy = NativeValidationPolicy(targetOS: "darwin", includeRuntimeReminder: false)

        let forbiddenFields = [
            #""tls": { "enabled": true }"#,
            #""transport": { "type": "ws" }"#,
            #""fallback": "direct""#,
        ]
        for extraField in forbiddenFields {
            let doc = """
            {
              "outbounds": [
                {
                  "type": "aether",
                  "tag": "aether-bad",
                  "server": "127.0.0.1",
                  "server_port": 10443,
                  "password": "0123456789abcdef0123456789abcdef",
                  \(extraField)
                }
              ]
            }
            """
            let snapshot = await NativeDocumentSession(source: NativeByteSource(Data(doc.utf8))).snapshot()
            let report = await NativeValidation.evaluate(snapshot, context: context, policy: policy)
            #expect(report.state == .doesNotConform, "extraField=\(extraField) state=\(report.state) diags=\(report.diagnostics.map { "\($0.code)(\($0.severity))@\($0.instancePointer)" })")
            #expect(!report.diagnostics.filter { $0.severity == .error }.isEmpty, "extraField=\(extraField)")
        }

        let invalidConfigs = [
            #""server_port": 10443, "cipher": "rc4""#,
            #""server_port": 70000"#,
            #""server_port": 10443, "network": "quic""#,
            #""server_port": 10443, "udp_over_tcp": { "enabled": true, "version": 3 }"#,
            #""server_port": 10443, "heartbeat_interval": "30sec""#,
        ]
        for badField in invalidConfigs {
            let doc = """
            {
              "outbounds": [
                {
                  "type": "aether",
                  "tag": "aether-invalid",
                  "server": "127.0.0.1",
                  "password": "0123456789abcdef0123456789abcdef",
                  \(badField)
                }
              ]
            }
            """
            let snapshot = await NativeDocumentSession(source: NativeByteSource(Data(doc.utf8))).snapshot()
            let report = await NativeValidation.evaluate(snapshot, context: context, policy: policy)
            #expect(report.state == .doesNotConform, "badField=\(badField) state=\(report.state) diags=\(report.diagnostics.map { "\($0.code)(\($0.severity))@\($0.instancePointer)" })")
            #expect(!report.diagnostics.filter { $0.severity == .error }.isEmpty, "badField=\(badField)")
        }
    }

    @Test("Validates route.find_process boolean true vs invalid non-boolean string")
    func routeFindProcessValidation() async throws {
        let schemaBytes = try ValidationFixturePaths.catalogFile("sing-box.schema.json")
        let context = try NativeValidationContext.prepare(
            schemaBytes: schemaBytes,
            pin: .fixed
        )
        let policy = NativeValidationPolicy(targetOS: "darwin", includeRuntimeReminder: false)

        let validDoc = """
        {
          "outbounds": [{ "type": "direct", "tag": "direct" }],
          "route": { "find_process": true, "final": "direct" }
        }
        """
        let validReport = await NativeValidation.evaluate(
            await NativeDocumentSession(source: NativeByteSource(Data(validDoc.utf8))).snapshot(),
            context: context,
            policy: policy
        )
        #expect(validReport.state == .conforms)
        #expect(validReport.diagnostics.filter { $0.severity == .error }.isEmpty)

        let invalidDoc = """
        {
          "outbounds": [{ "type": "direct", "tag": "direct" }],
          "route": { "find_process": "yes", "final": "direct" }
        }
        """
        let invalidReport = await NativeValidation.evaluate(
            await NativeDocumentSession(source: NativeByteSource(Data(invalidDoc.utf8))).snapshot(),
            context: context,
            policy: policy
        )
        #expect(invalidReport.state == .doesNotConform)
        #expect(invalidReport.diagnostics.contains { $0.severity == .error && $0.instancePointer == "/route/find_process" })
    }

    @Test("T5-Validation: NativeValidationSchemaPin.fixed matches disk schema and fails closed on mismatch")
    func fixedSchemaPinMatchesDiskCatalogAndFailsClosedOnMismatch() throws {
        let schemaBytes = try ValidationFixturePaths.catalogFile("sing-box.schema.json")

        let actualSchemaSHA = NativeDigest.hash(schemaBytes).hex

        #expect(NativeValidationSchemaPin.fixed.fixedCoreSchema == true)
        #expect(NativeValidationSchemaPin.fixed.schemaByteCount == schemaBytes.count)
        #expect(NativeValidationSchemaPin.fixed.schemaSHA256 == actualSchemaSHA)

        let tamperedSchema = Data(#"{"$schema":"https://json-schema.org/draft/2020-12/schema","type":"object"}"#.utf8)
        #expect(throws: NativeValidationFailure.self) {
            _ = try NativeValidationContext.prepare(schemaBytes: tamperedSchema, pin: .fixed)
        }
        // callerSchema has fixedCoreSchema == false and still works for synthetic schemas
        let callerContext = try NativeValidationContext.prepare(
            schemaBytes: tamperedSchema,
            pin: .callerSchema(tamperedSchema)
        )
        #expect(callerContext.pin.fixedCoreSchema == false)
    }

    @Test("Validates native fallback outbound schema fields and rejects invalid values")
    func fallbackOutboundSchemaValidation() async throws {
        let schemaBytes = try ValidationFixturePaths.catalogFile("sing-box.schema.json")
        let context = try NativeValidationContext.prepare(schemaBytes: schemaBytes, pin: .fixed)
        let policy = NativeValidationPolicy(targetOS: "darwin", includeRuntimeReminder: false)

        let validJSON = """
        {
          "outbounds": [
            { "type": "direct", "tag": "primary-node" },
            { "type": "direct", "tag": "backup-node" },
            {
              "type": "fallback",
              "tag": "primary-fallback",
              "outbounds": ["primary-node", "backup-node"],
              "url": "https://www.gstatic.com/generate_204",
              "interval": "180s",
              "idle_timeout": "30m",
              "max_delay": 800,
              "fail_times": 2,
              "recover_times": 2,
              "interrupt_exist_connections": true
            }
          ],
          "route": { "final": "primary-fallback" }
        }
        """
        let validReport = await NativeValidation.evaluate(
            await NativeDocumentSession(source: NativeByteSource(Data(validJSON.utf8))).snapshot(),
            context: context,
            policy: policy
        )
        #expect(validReport.state == .conforms)
        #expect(validReport.diagnostics.filter { $0.severity == .error }.isEmpty)

        let invalidFields = [
            #""max_delay": 70000"#,
            #""fail_times": 0"#,
            #""fail_times": 11"#,
            #""recover_times": 0"#,
            #""recover_times": 11"#,
            #""interrupt_exist_connections": "true""#,
            #""tolerance": 50"#,
        ]
        for badField in invalidFields {
            let doc = """
            {
              "outbounds": [
                { "type": "direct", "tag": "primary-node" },
                {
                  "type": "fallback",
                  "tag": "bad-fallback",
                  "outbounds": ["primary-node"],
                  \(badField)
                }
              ]
            }
            """
            let report = await NativeValidation.evaluate(
                await NativeDocumentSession(source: NativeByteSource(Data(doc.utf8))).snapshot(),
                context: context,
                policy: policy
            )
            #expect(report.state == .doesNotConform, "badField=\(badField) state=\(report.state)")
            #expect(!report.diagnostics.filter { $0.severity == .error }.isEmpty, "badField=\(badField)")
        }
    }

    @Test("Detects core.outboundDependencyCycle through fallback groups")
    func fallbackOutboundDependencyCycleDetected() async throws {
        let schemaBytes = try ValidationFixturePaths.catalogFile("sing-box.schema.json")
        let context = try NativeValidationContext.prepare(schemaBytes: schemaBytes, pin: .fixed)
        let policy = NativeValidationPolicy(targetOS: "darwin", includeRuntimeReminder: false)

        let cycleJSON = """
        {
          "outbounds": [
            {
              "type": "fallback",
              "tag": "fb-a",
              "outbounds": ["sel-b"]
            },
            {
              "type": "selector",
              "tag": "sel-b",
              "outbounds": ["fb-a"]
            }
          ]
        }
        """
        let report = await NativeValidation.evaluate(
            await NativeDocumentSession(source: NativeByteSource(Data(cycleJSON.utf8))).snapshot(),
            context: context,
            policy: policy
        )
        #expect(report.diagnostics.contains { $0.code == "core.outboundDependencyCycle" })
    }
}
