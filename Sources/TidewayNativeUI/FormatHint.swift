import Foundation
import TidewayNativeDocument

/// Duration patterns from the schema are validated using native Swift Regex
/// matching ECMAScript RegExp `'u'` semantics (ASCII digits and whole-string bounds).
/// Unknown patterns stay unverified (`nil`) rather than guessing another dialect.
@MainActor package enum NativeFormatHint {
    static let durationPattern = #"^[-+]?(((\d+(\.\d*)?|\.\d+)(ns|us|µs|μs|ms|s|m|h|d))+|0)$"#
    private static let compiledDurationRegex: Regex<AnyRegexOutput>? = {
        try? Regex(#"[-+]?((([0-9]+(\.[0-9]*)?|\.[0-9]+)(ns|us|µs|μs|ms|s|m|h|d))+|0)"#)
    }()

    package static func matches(_ pattern: String, text: String) -> Bool? {
        guard NativeKeyIdentity(pattern) == NativeKeyIdentity(durationPattern),
              let compiledDurationRegex else { return nil }
        return text.wholeMatch(of: compiledDurationRegex) != nil
    }
}
