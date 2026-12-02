import Foundation
import Security

/// Code-signing requirement builders for local peer identity validation.
public enum PeerRequirement {
    public static func binding(_ requirement: String, toCDHash digest: String) throws -> String {
        guard digest.range(of: "^[a-f0-9]{40}$", options: .regularExpression) != nil else {
            throw TidewayError.invalid("code digest")
        }
        let bound = "(\(requirement)) and cdhash H\"\(digest)\""
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString(bound as CFString, [], &compiled) == errSecSuccess else {
            throw TidewayError.invalid("bound signing requirement")
        }
        return bound
    }

    public static func signed(teamID: String, identifier: String) throws -> String {
        guard teamID.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil,
              identifier.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil else {
            throw TidewayError.invalid("signing identity")
        }
        let requirement = "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\" and identifier \"\(identifier)\""
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess else {
            throw TidewayError.invalid("signing requirement")
        }
        return requirement
    }

    public static func currentExecutableDigestRequirement() throws -> String {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { throw TidewayError.unavailable("self code") }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            throw TidewayError.unavailable("static code")
        }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any], let digest = dict[kSecCodeInfoUnique as String] as? Data else {
            throw TidewayError.unavailable("code digest")
        }
        return "cdhash H\"" + digest.map { String(format: "%02x", $0) }.joined() + "\""
    }
}

/// Stable runtime service label and binary CDHash requirement helper.
public enum ProductIdentity {
    public static let service = "local.tideway.runtime.development"

    public static func requirement(for binary: URL) throws -> String {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(binary as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess else {
            throw TidewayError.unavailable("元件簽署無效")
        }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any], let digest = dict[kSecCodeInfoUnique as String] as? Data else {
            throw TidewayError.unavailable("元件 CDHash")
        }
        return "cdhash H\"" + digest.map { String(format: "%02x", $0) }.joined() + "\""
    }
}
