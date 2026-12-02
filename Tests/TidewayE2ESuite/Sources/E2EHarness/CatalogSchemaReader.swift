import Foundation
import Darwin
import TidewayCore

public struct CatalogManifest: Decodable, Sendable {
    public let contractSHA: String
    public let coreTag: String
    public let coreVersion: String
    public let formatVersion: Int
    public let generatedAt: String
    public let schemaSHA256: String
}

public struct ProductCorePin: Decodable, Sendable {
    public let schema: Int
    public let distribution: String
    public let baseVersion: String
    public let baseCoreCommit: String
    public let corePath: String
    public let coreSHA256: String
    public let workerPath: String
    public let workerSHA256: String
    public let buildReceiptPath: String
    public let buildReceiptSHA256: String
}

public struct BuildReceipt: Decodable, Sendable {
    public struct BinaryArtifact: Decodable, Sendable {
        public let path: String
        public let sha256: String
        public let bytes: Int
    }
    public let schema: Int
    public let distribution: String
    public let baseVersion: String
    public let baseCoreCommit: String
    public let offline: Bool
    public let singBox: BinaryArtifact
    public let nativeCoreWorker: BinaryArtifact
}

public enum CatalogSchemaReader {
    public static let canonicalSchemaSHA256 = "95ca4a6f0548636d869b8fa326cfb6dd7d30c39b239171809fa47b9f3b9ca19c"
    public static let canonicalSchemaDraft = "https://json-schema.org/draft/2020-12/schema"

    public static var rootCatalogDir: URL {
        E2EEnvironment.repoRoot.appendingPathComponent("Resources/Catalog", isDirectory: true)
    }

    public static func loadManifest(in dir: URL = rootCatalogDir) throws -> CatalogManifest {
        let data = try Data(contentsOf: dir.appendingPathComponent("catalog-manifest.json"))
        return try JSONDecoder().decode(CatalogManifest.self, from: data)
    }

    public static func loadSchemaJSON(in dir: URL = rootCatalogDir) throws -> [String: Any] {
        let data = try Data(contentsOf: dir.appendingPathComponent("sing-box.schema.json"))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw E2EError.message("sing-box.schema.json root is not object")
        }
        return obj
    }

    public static func schemaSHA256(in dir: URL = rootCatalogDir) throws -> String {
        let data = try Data(contentsOf: dir.appendingPathComponent("sing-box.schema.json"))
        return sha256(data)
    }

    public static func loadProductCorePin() throws -> ProductCorePin {
        let data = try Data(contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("Vendor/product-core.json"))
        return try JSONDecoder().decode(ProductCorePin.self, from: data)
    }

    public static func loadBuildReceipt() throws -> BuildReceipt {
        let data = try Data(contentsOf: E2EEnvironment.repoRoot.appendingPathComponent("Vendor/tideway-core-1.14.2/build-receipt.json"))
        return try JSONDecoder().decode(BuildReceipt.self, from: data)
    }

    public static func verifySingleSchemaOnlyLayout() throws -> [String] {
        var issues: [String] = []
        let manifestURL = rootCatalogDir.appendingPathComponent("catalog-manifest.json")
        let schemaURL = rootCatalogDir.appendingPathComponent("sing-box.schema.json")

        func isRegularNonSymlinkFile(_ url: URL) -> Bool {
            var st = Darwin.stat()
            guard lstat(url.path, &st) == 0 else { return false }
            return (st.st_mode & S_IFMT) == S_IFREG
        }

        func pathExistsOrSymlink(_ url: URL) -> Bool {
            var st = Darwin.stat()
            return lstat(url.path, &st) == 0
        }

        let hasManifest = isRegularNonSymlinkFile(manifestURL)
        if !hasManifest {
            issues.append("Missing or non-regular file: Resources/Catalog/catalog-manifest.json")
        }
        let hasSchema = isRegularNonSymlinkFile(schemaURL)
        if !hasSchema {
            issues.append("Missing or non-regular file: Resources/Catalog/sing-box.schema.json")
        }

        let forbiddenPaths: [(String, URL)] = [
            ("Resources/Catalog/native-catalog.json.zlib", rootCatalogDir.appendingPathComponent("native-catalog.json.zlib")),
            ("Resources/Catalog/native-catalog.json", rootCatalogDir.appendingPathComponent("native-catalog.json")),
            ("Sources/TidewayNativeUI/Resources/Catalog", E2EEnvironment.repoRoot.appendingPathComponent("Sources/TidewayNativeUI/Resources/Catalog"))
        ]
        for (label, url) in forbiddenPaths where pathExistsOrSymlink(url) {
            issues.append("Deprecated catalog path still present: \(label)")
        }

        if hasManifest && hasSchema {
            let manifest = try loadManifest()
            let actualSHA = try schemaSHA256()
            if actualSHA != canonicalSchemaSHA256 {
                issues.append("sing-box.schema.json SHA-256 mismatch: \(actualSHA) != \(canonicalSchemaSHA256)")
            }
            if manifest.schemaSHA256 != actualSHA {
                issues.append("catalog-manifest.json schemaSHA256 mismatch: \(manifest.schemaSHA256) != \(actualSHA)")
            }
            let schemaObj = try loadSchemaJSON()
            let draft = schemaObj["$schema"] as? String
            if draft != canonicalSchemaDraft {
                issues.append("sing-box.schema.json $schema mismatch: \(draft ?? "nil") != \(canonicalSchemaDraft)")
            }
        }

        return issues
    }

    public static func schemaHasAetherOutbound() throws -> Bool {
        let schema = try loadSchemaJSON()
        guard let defs = schema["$defs"] as? [String: Any],
              let outbound = defs["Outbound"] as? [String: Any],
              let oneOf = outbound["oneOf"] as? [[String: Any]] else {
            return false
        }
        return oneOf.contains { branch in
            if let props = branch["properties"] as? [String: Any],
               let typeObj = props["type"] as? [String: Any],
               typeObj["const"] as? String == "aether" {
                return true
            }
            if let ref = branch["$ref"] as? String, ref.lowercased().contains("aether") {
                return true
            }
            return false
        }
    }
}
