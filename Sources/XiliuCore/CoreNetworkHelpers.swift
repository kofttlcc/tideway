import Foundation
import Darwin
import Security

/// Pure helper constants, domain/rule compilers, protobuf codec, and code-signing
/// helpers extracted from retired v2 compilation/runtime files.
public enum CoreNetworkHelpers {
    public static let nodeTypes = ["http", "socks", "shadowsocks", "vmess", "trojan", "tuic", "hysteria2", "aether"]
    public static let ruleTypes = [
        "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD",
        "IP-CIDR", "IP-CIDR6", "SRC-IP",
        "DEST-PORT", "SRC-PORT", "PROTOCOL",
        "PROCESS-NAME", "PROCESS-PATH",
        "AND", "OR", "NOT", "RULE-SET", "FINAL"
    ]
    public static let dnsTypes = ["local", "udp", "tcp", "https", "tls", "quic", "h3"]

    /// Binds an ephemeral TCP socket on loopback to suggest a free port.
    public static func availablePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw XiliuError.unavailable("socket") }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else { throw XiliuError.unavailable("free port") }
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        guard withUnsafeMutablePointer(to: &addr, {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) }
        }) == 0 else { throw XiliuError.unavailable("port") }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    public static func brokerUsername(for policy: String) -> String {
        "p" + sha256(Data(policy.utf8)).prefix(24)
    }

    public static func validDomain(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 253 && text.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && $0.count <= 63 && $0.first != "-" && $0.last != "-" &&
                $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        }
    }

    public static func containsDestinationIP(_ match: [String: Any]) -> Bool {
        if match["ip_cidr"] != nil { return true }
        return (match["rules"] as? [[String: Any]] ?? []).contains(where: containsDestinationIP)
    }

    /// Generates an explicit pre-resolution sing-box rule when matching IP rules
    /// require prior DNS resolution without silently changing logical short-circuiting.
    public static func resolutionRule(for match: [String: Any], strategy: String) throws -> [String: Any]? {
        let condition: [String: Any]
        switch try resolutionNeed(match) {
        case .constant(false):
            return nil
        case .constant(true):
            condition = [:]
        case let .predicate(value):
            condition = value
        }
        var rule = condition
        rule["action"] = "resolve"
        rule["strategy"] = strategy
        return rule
    }

    private indirect enum ResolutionCondition {
        case constant(Bool)
        case predicate([String: Any])

        static func combine(_ or: Bool, _ values: [Self]) throws -> Self {
            var rules = [[String: Any]]()
            for value in values {
                switch value {
                case let .constant(bit):
                    if bit == or { return .constant(bit) }
                case let .predicate(rule):
                    rules.append(rule)
                }
            }
            if rules.isEmpty { return .constant(!or) }
            if rules.count == 1 { return .predicate(rules[0]) }
            let match: [String: Any] = ["type": "logical", "mode": or ? "or" : "and", "rules": rules]
            var budget = 50_000
            func bounded(_ node: [String: Any], _ depth: Int) -> Bool {
                budget -= 1
                return budget >= 0 && depth <= 64 &&
                    (node["rules"] as? [[String: Any]] ?? []).allSatisfy { bounded($0, depth + 1) }
            }
            guard bounded(match, 0) else { throw XiliuError.invalid("規則邏輯展開過深或過大") }
            return .predicate(match)
        }
    }

    private static func resolutionNeed(_ match: [String: Any]) throws -> ResolutionCondition {
        if match["ip_cidr"] != nil { return .constant(true) }
        guard match["type"] as? String == "logical" else { return .constant(false) }
        let or = match["mode"] as? String == "or"
        let children = match["rules"] as? [[String: Any]] ?? []
        if or {
            var known = [ResolutionCondition]()
            var unresolved = [[String: Any]]()
            for child in children {
                let value = try resolutionNeed(child)
                known.append(value)
                if !containsDestinationIP(child) { unresolved.append(child) }
            }
            let combinedKnown = try ResolutionCondition.combine(true, known)
            if !unresolved.isEmpty {
                var guardRule = unresolved.count == 1
                    ? unresolved[0]
                    : ["type": "logical", "mode": "or", "rules": unresolved]
                guardRule["invert"] = !((guardRule["invert"] as? Bool) ?? false)
                return try ResolutionCondition.combine(false, [.predicate(guardRule), combinedKnown])
            }
            return combinedKnown
        } else {
            var prior = [[String: Any]]()
            var steps = [ResolutionCondition]()
            for child in children {
                let value = try resolutionNeed(child)
                if !prior.isEmpty {
                    let prefix: [String: Any] = prior.count == 1
                        ? prior[0]
                        : ["type": "logical", "mode": "and", "rules": prior]
                    switch value {
                    case .constant(true):
                        steps.append(.predicate(prefix))
                    case .constant(false):
                        break
                    case let .predicate(inner):
                        steps.append(try ResolutionCondition.combine(false, [.predicate(prefix), .predicate(inner)]))
                    }
                } else {
                    steps.append(value)
                }
                if !containsDestinationIP(child) { prior.append(child) }
            }
            return try ResolutionCondition.combine(true, steps)
        }
    }

    private static let re2MetaCharacters: Set<Character> = Set("\\.+*?()|[]{}^$")

    private static func escapeRE2(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count * 2)
        for ch in text {
            if re2MetaCharacters.contains(ch) {
                result.append("\\")
            }
            result.append(ch)
        }
        return result
    }

    private static func wildcardToRE2(_ pattern: String) -> String {
        var result = ""
        result.reserveCapacity(pattern.count * 2)
        for ch in pattern {
            switch ch {
            case "*":
                result.append("[^/]*")
            case "?":
                result.append("[^/]")
            default:
                if re2MetaCharacters.contains(ch) {
                    result.append("\\")
                }
                result.append(ch)
            }
        }
        return result
    }

    private static func compileProcessNameRule(_ value: String) throws -> (key: String, value: String) {
        guard !value.isEmpty,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !value.contains(where: { $0.isNewline }),
              !value.utf8.contains(0) else {
            throw XiliuError.invalid("程序名稱")
        }
        if !value.hasPrefix("/") {
            guard !value.contains("/") else { throw XiliuError.invalid("程序名稱") }
            if value.contains("*") || value.contains("?") {
                return ("process_path_regex", "(^|/)" + wildcardToRE2(value) + "$")
            }
            return ("process_name", value)
        }
        guard value.contains(where: { $0 != "/" }) else {
            throw XiliuError.invalid("程序名稱")
        }
        if value.hasSuffix("/") {
            return ("process_path_regex", "^" + escapeRE2(value))
        }
        return ("process_path", value)
    }

    private static let re2POSIXClasses: Set<String> = [
        "alnum", "alpha", "ascii", "blank", "cntrl", "digit", "graph",
        "lower", "print", "punct", "space", "upper", "word", "xdigit"
    ]

    private static let re2UnicodePropertyNames: Set<String> = [
        "Any", "ASCII",
        "C", "Cc", "Cf", "Cn", "Co", "Cs",
        "L", "LC", "Ll", "Lm", "Lo", "Lt", "Lu",
        "M", "Mc", "Me", "Mn",
        "N", "Nd", "Nl", "No",
        "P", "Pc", "Pd", "Pe", "Pf", "Pi", "Po", "Ps",
        "S", "Sc", "Sk", "Sm", "So",
        "Z", "Zl", "Zp", "Zs",
        "Cased_Letter", "Close_Punctuation", "Combining_Mark", "Connector_Punctuation",
        "Control", "Currency_Symbol", "Dash_Punctuation", "Decimal_Number",
        "Enclosing_Mark", "Final_Punctuation", "Format", "Initial_Punctuation",
        "Letter", "Letter_Number", "Line_Separator", "Lowercase_Letter",
        "Mark", "Math_Symbol", "Modifier_Letter", "Modifier_Symbol",
        "Nonspacing_Mark", "Number", "Open_Punctuation", "Other",
        "Other_Letter", "Other_Number", "Other_Punctuation", "Other_Symbol",
        "Paragraph_Separator", "Private_Use", "Punctuation", "Separator",
        "Space_Separator", "Spacing_Mark", "Surrogate", "Symbol",
        "Titlecase_Letter", "Unassigned", "Uppercase_Letter", "cntrl", "digit", "punct",
        "ASCII_Hex_Digit", "Bidi_Control", "Dash", "Deprecated", "Diacritic",
        "Extender", "Hex_Digit", "Hyphen", "IDS_Binary_Operator", "IDS_Trinary_Operator",
        "Ideographic", "Join_Control", "Logical_Order_Exception", "Noncharacter_Code_Point",
        "Other_Alphabetic", "Other_Default_Ignorable_Code_Point", "Other_Grapheme_Extend",
        "Other_ID_Continue", "Other_ID_Start", "Other_Lowercase", "Other_Math",
        "Other_Uppercase", "Pattern_Syntax", "Pattern_White_Space",
        "Prepended_Concatenation_Mark", "Quotation_Mark", "Radical", "Regional_Indicator",
        "Sentence_Terminal", "STerm", "Soft_Dotted", "Terminal_Punctuation",
        "Unified_Ideograph", "Variation_Selector", "White_Space",
        "Adlam", "Ahom", "Anatolian_Hieroglyphs", "Arabic", "Armenian", "Avestan",
        "Balinese", "Bamum", "Bassa_Vah", "Batak", "Bengali", "Bhaiksuki", "Bopomofo",
        "Brahmi", "Braille", "Buginese", "Buhid", "Canadian_Aboriginal", "Carian",
        "Caucasian_Albanian", "Chakma", "Cham", "Cherokee", "Chorasmian", "Common",
        "Coptic", "Cuneiform", "Cypriot", "Cypro_Minoan", "Cyrillic", "Deseret",
        "Devanagari", "Dives_Akuru", "Dogra", "Duployan", "Egyptian_Hieroglyphs",
        "Elbasan", "Elymaic", "Ethiopic", "Georgian", "Glagolitic", "Gothic", "Grantha",
        "Greek", "Gujarati", "Gunjala_Gondi", "Gurmukhi", "Han", "Hangul",
        "Hanifi_Rohingya", "Hanunoo", "Hatran", "Hebrew", "Hiragana", "Imperial_Aramaic",
        "Inherited", "Inscriptional_Pahlavi", "Inscriptional_Parthian", "Javanese",
        "Kaithi", "Kannada", "Katakana", "Kawi", "Kayah_Li", "Kharoshthi",
        "Khitan_Small_Script", "Khmer", "Khojki", "Khudawadi", "Lao", "Latin", "Lepcha",
        "Limbu", "Linear_A", "Linear_B", "Lisu", "Lycian", "Lydian", "Mahajani",
        "Makasar", "Malayalam", "Mandaic", "Manichaean", "Marchen", "Masaram_Gondi",
        "Medefaidrin", "Meetei_Mayek", "Mende_Kikakui", "Meroitic_Cursive",
        "Meroitic_Hieroglyphs", "Miao", "Modi", "Mongolian", "Mro", "Multani", "Myanmar",
        "Nabataean", "Nag_Mundari", "Nandinagari", "New_Tai_Lue", "Newa", "Nko", "Nushu",
        "Nyiakeng_Puachue_Hmong", "Ogham", "Ol_Chiki", "Old_Hungarian", "Old_Italic",
        "Old_North_Arabian", "Old_Permic", "Old_Persian", "Old_Sogdian",
        "Old_South_Arabian", "Old_Turkic", "Old_Uyghur", "Oriya", "Osage", "Osmanya",
        "Pahawh_Hmong", "Palmyrene", "Pau_Cin_Hau", "Phags_Pa", "Phoenician",
        "Psalter_Pahlavi", "Rejang", "Runic", "Samaritan", "Saurashtra", "Sharada",
        "Shavian", "Siddham", "SignWriting", "Sinhala", "Sogdian", "Sora_Sompeng",
        "Soyombo", "Sundanese", "Syloti_Nagri", "Syriac", "Tagalog", "Tagbanwa",
        "Tai_Le", "Tai_Tham", "Tai_Viet", "Takri", "Tamil", "Tangsa", "Tangut", "Telugu",
        "Thaana", "Thai", "Tibetan", "Tifinagh", "Tirhuta", "Toto", "Ugaritic", "Vai",
        "Vithkuqi", "Wancho", "Warang_Citi", "Yezidi", "Yi", "Zanabazar_Square"
    ]

    /// Validates a regular expression against Go `regexp/syntax` (`syntax.Perl` defaults).
    public static func isValidRE2(_ pattern: String) -> Bool {
        let scalars = Array(pattern.unicodeScalars)
        var i = 0
        var groupDepth = 0
        var lastWasRepeatable = false

        func isASCIIPunct(_ s: UnicodeScalar) -> Bool {
            let v = s.value
            return (0x21 <= v && v <= 0x2F)
                || (0x3A <= v && v <= 0x40)
                || (0x5B <= v && v <= 0x60)
                || (0x7B <= v && v <= 0x7E)
        }
        func isHex(_ s: UnicodeScalar) -> Bool {
            (0x30...0x39).contains(s.value) || (0x41...0x46).contains(s.value) || (0x61...0x66).contains(s.value)
        }
        func isOctal(_ s: UnicodeScalar) -> Bool {
            (0x30...0x37).contains(s.value)
        }
        func isDigit(_ s: UnicodeScalar) -> Bool {
            (0x30...0x39).contains(s.value)
        }
        func isIdent(_ s: UnicodeScalar) -> Bool {
            (0x30...0x39).contains(s.value)
                || (0x41...0x5A).contains(s.value)
                || (0x61...0x7A).contains(s.value)
                || s.value == 0x5F
        }

        enum EscapeResult {
            case invalid
            case singleChar(UInt32)
            case charClass
            case anchor
        }

        func parseEscape(inClass: Bool) -> EscapeResult {
            guard i < scalars.count else { return .invalid }
            let ch = scalars[i]
            i += 1
            switch ch.value {
            case 0x61: return .singleChar(0x07) // \a
            case 0x66: return .singleChar(0x0C) // \f
            case 0x6E: return .singleChar(0x0A) // \n
            case 0x72: return .singleChar(0x0D) // \r
            case 0x74: return .singleChar(0x09) // \t
            case 0x76: return .singleChar(0x0B) // \v
            case 0x41, 0x42, 0x62, 0x7A:        // \A, \B, \b, \z
                return inClass ? .invalid : .anchor
            case 0x44, 0x64, 0x53, 0x73, 0x57, 0x77: // \D \d \S \s \W \w
                return .charClass
            case 0x78: // \xHH or \x{H...}
                guard i < scalars.count else { return .invalid }
                if scalars[i].value == 0x7B { // '{'
                    i += 1
                    var value: UInt32 = 0
                    var digits = 0
                    while i < scalars.count, scalars[i].value != 0x7D {
                        guard isHex(scalars[i]) else { return .invalid }
                        let hexVal = UInt32(String(scalars[i]), radix: 16)!
                        value = value &* 16 &+ hexVal
                        digits += 1
                        if value > 0x10FFFF { return .invalid }
                        i += 1
                    }
                    guard digits > 0, i < scalars.count, scalars[i].value == 0x7D else { return .invalid }
                    i += 1
                    return .singleChar(value)
                } else {
                    guard i + 1 < scalars.count, isHex(scalars[i]), isHex(scalars[i + 1]) else {
                        return .invalid
                    }
                    let hexStr = String(scalars[i]) + String(scalars[i + 1])
                    i += 2
                    return .singleChar(UInt32(hexStr, radix: 16)!)
                }
            case 0x50, 0x70: // \P, \p
                guard i < scalars.count else { return .invalid }
                let propName: String
                if scalars[i].value == 0x7B { // '{'
                    i += 1
                    var name = ""
                    while i < scalars.count, scalars[i].value != 0x7D {
                        name.unicodeScalars.append(scalars[i])
                        i += 1
                    }
                    guard i < scalars.count, scalars[i].value == 0x7D else { return .invalid }
                    i += 1
                    let stripped = name.hasPrefix("^") ? String(name.dropFirst()) : name
                    guard !stripped.isEmpty else { return .invalid }
                    propName = stripped
                } else {
                    propName = String(scalars[i])
                    i += 1
                }
                return re2UnicodePropertyNames.contains(propName) ? .charClass : .invalid
            case 0x30...0x37: // octal \0..\777 (single digit \1..\7 invalid!)
                var val = ch.value - 0x30
                var count = 1
                while count < 3, i < scalars.count, isOctal(scalars[i]) {
                    val = val * 8 + (scalars[i].value - 0x30)
                    i += 1
                    count += 1
                }
                if count == 1 && ch.value != 0x30 {
                    return .invalid
                }
                return .singleChar(val)
            default:
                if isASCIIPunct(ch) {
                    return .singleChar(ch.value)
                }
                return .invalid
            }
        }

        func parseCharClass() -> Bool {
            // '[' already consumed
            if i < scalars.count, scalars[i].value == 0x5E { // '^'
                i += 1
            }
            var first = true
            var prevSingleChar: UInt32? = nil
            var pendingRangeStart: UInt32? = nil
            var closed = false

            while i < scalars.count {
                let s = scalars[i]
                if s.value == 0x5D && !first { // ']'
                    if let lo = pendingRangeStart {
                        // trailing '-' before ']' is literal '-'
                        _ = lo
                    }
                    i += 1
                    closed = true
                    break
                }
                first = false

                // Check POSIX [:...:]
                if s.value == 0x5B && i + 1 < scalars.count && scalars[i + 1].value == 0x3A { // "[:"
                    let saved = i
                    i += 2
                    if i < scalars.count, scalars[i].value == 0x5E { i += 1 }
                    var name = ""
                    var foundEnd = false
                    while i + 1 < scalars.count {
                        if scalars[i].value == 0x3A && scalars[i + 1].value == 0x5D {
                            i += 2
                            foundEnd = true
                            break
                        }
                        name.unicodeScalars.append(scalars[i])
                        i += 1
                    }
                    if !foundEnd {
                        i = saved + 1
                        // fall through as literal '['
                    } else {
                        guard re2POSIXClasses.contains(name) else { return false }
                        if pendingRangeStart != nil {
                            return false
                        }
                        prevSingleChar = nil
                        continue
                    }
                }

                if s.value == 0x2D, let lo = prevSingleChar, pendingRangeStart == nil { // '-'
                    // Peek next: if ']', '-' is literal
                    if i + 1 < scalars.count && scalars[i + 1].value != 0x5D {
                        i += 1
                        pendingRangeStart = lo
                        prevSingleChar = nil
                        continue
                    }
                }

                let currentSingle: UInt32?
                if s.value == 0x5C { // '\'
                    i += 1
                    switch parseEscape(inClass: true) {
                    case .invalid, .anchor:
                        return false
                    case .singleChar(let code):
                        currentSingle = code
                    case .charClass:
                        currentSingle = nil
                    }
                } else {
                    i += 1
                    currentSingle = s.value
                }

                if let lo = pendingRangeStart {
                    pendingRangeStart = nil
                    guard let hi = currentSingle, lo <= hi else { return false }
                    prevSingleChar = nil // range consumed, e.g. [a-b-c] has literal second '-'
                } else {
                    prevSingleChar = currentSingle
                }
            }
            return closed
        }

        func parseBraceRepeat() -> Bool? {
            // '{' already consumed at i - 1; returns nil if literal '{', true if valid repeat, false if invalid repeat
            var j = i
            var n = 0
            var nDigits = 0
            while j < scalars.count, isDigit(scalars[j]) {
                n = min(1001, n * 10 + Int(scalars[j].value - 0x30))
                j += 1
                nDigits += 1
            }
            guard nDigits > 0, j < scalars.count else { return nil }
            // Go regexp/syntax.parseInt disallows leading zeros (e.g., {01001} is literal).
            if nDigits >= 2 && scalars[i].value == 0x30 { return nil }
            var m: Int? = n
            if scalars[j].value == 0x2C { // ','
                j += 1
                let mStart = j
                var mVal = 0
                var mDigits = 0
                while j < scalars.count, isDigit(scalars[j]) {
                    mVal = min(1001, mVal * 10 + Int(scalars[j].value - 0x30))
                    j += 1
                    mDigits += 1
                }
                if mDigits >= 2 && scalars[mStart].value == 0x30 { return nil }
                m = mDigits > 0 ? mVal : nil
            }
            guard j < scalars.count, scalars[j].value == 0x7D else { return nil } // '}'
            i = j + 1
            if !lastWasRepeatable { return false }
            if n > 1000 { return false }
            if let m {
                if m > 1000 || m < n { return false }
            }
            if i < scalars.count, scalars[i].value == 0x3F { // lazy '?'
                i += 1
            }
            return true
        }

        while i < scalars.count {
            let s = scalars[i]
            switch s.value {
            case 0x5C: // '\'
                i += 1
                guard i < scalars.count else { return false }
                if scalars[i].value == 0x51 { // '\Q'
                    i += 1
                    var hadChars = false
                    while i < scalars.count {
                        if scalars[i].value == 0x5C && i + 1 < scalars.count && scalars[i + 1].value == 0x45 {
                            i += 2
                            break
                        }
                        hadChars = true
                        i += 1
                    }
                    if hadChars {
                        lastWasRepeatable = true
                    }
                } else {
                    switch parseEscape(inClass: false) {
                    case .invalid: return false
                    case .singleChar, .charClass, .anchor:
                        lastWasRepeatable = true
                    }
                }
            case 0x5B: // '['
                i += 1
                guard parseCharClass() else { return false }
                lastWasRepeatable = true
            case 0x28: // '('
                i += 1
                if i < scalars.count, scalars[i].value == 0x3F { // '(?'
                    i += 1
                    guard i < scalars.count else { return false }
                    if scalars[i].value == 0x3A { // '(?:'
                        i += 1
                        groupDepth += 1
                        lastWasRepeatable = false
                    } else if scalars[i].value == 0x3C || (scalars[i].value == 0x50 && i + 1 < scalars.count && scalars[i + 1].value == 0x3C) {
                        // '(?<' or '(?P<'
                        if scalars[i].value == 0x50 { i += 1 }
                        i += 1
                        var nameLen = 0
                        while i < scalars.count, isIdent(scalars[i]) {
                            nameLen += 1
                            i += 1
                        }
                        guard nameLen > 0, i < scalars.count, scalars[i].value == 0x3E else { return false } // '>'
                        i += 1
                        groupDepth += 1
                        lastWasRepeatable = false
                    } else {
                        // Flag group: (?flags) or (?flags:...)
                        var neg = false
                        var sawFlagAfterNeg = false
                        while i < scalars.count {
                            let f = scalars[i].value
                            if f == 0x69 || f == 0x6D || f == 0x73 || f == 0x55 { // i m s U
                                if neg { sawFlagAfterNeg = true }
                                i += 1
                            } else if f == 0x2D && !neg { // '-'
                                neg = true
                                i += 1
                            } else {
                                break
                            }
                        }
                        if neg && !sawFlagAfterNeg { return false }
                        guard i < scalars.count else { return false }
                        if scalars[i].value == 0x3A { // ':'
                            i += 1
                            groupDepth += 1
                            lastWasRepeatable = false
                        } else if scalars[i].value == 0x29 { // ')'
                            i += 1
                            lastWasRepeatable = false
                        } else {
                            return false
                        }
                    }
                } else {
                    groupDepth += 1
                    lastWasRepeatable = false
                }
            case 0x29: // ')'
                guard groupDepth > 0 else { return false }
                groupDepth -= 1
                i += 1
                lastWasRepeatable = true
            case 0x7C: // '|'
                i += 1
                lastWasRepeatable = false
            case 0x2A, 0x2B, 0x3F: // '*', '+', '?'
                guard lastWasRepeatable else { return false }
                i += 1
                if i < scalars.count, scalars[i].value == 0x3F { // lazy '?'
                    i += 1
                }
                lastWasRepeatable = false
            case 0x7B: // '{'
                i += 1
                if let repeatOK = parseBraceRepeat() {
                    guard repeatOK else { return false }
                    lastWasRepeatable = false
                } else {
                    lastWasRepeatable = true
                }
            default:
                i += 1
                lastWasRepeatable = true
            }
        }
        return groupDepth == 0
    }

    internal static func decodeCanonicalProcessPathRegex(_ regex: String) -> String? {
        guard !regex.isEmpty,
              !regex.contains(where: { $0.isNewline }),
              !regex.utf8.contains(0) else {
            return nil
        }

        if regex.hasPrefix("(^|/)"), regex.hasSuffix("$") {
            let body = regex.dropFirst(5).dropLast(1)
            var decoded = ""
            var i = body.startIndex
            while i < body.endIndex {
                if body[i...].hasPrefix("[^/]*") {
                    decoded.append("*")
                    i = body.index(i, offsetBy: 5)
                } else if body[i...].hasPrefix("[^/]") {
                    decoded.append("?")
                    i = body.index(i, offsetBy: 4)
                } else if body[i] == "\\" {
                    let nextIdx = body.index(after: i)
                    guard nextIdx < body.endIndex else { return nil }
                    let ch = body[nextIdx]
                    guard re2MetaCharacters.contains(ch) || ch == "/" || ch == " " else { return nil }
                    decoded.append(ch)
                    i = body.index(after: nextIdx)
                } else {
                    let ch = body[i]
                    guard !re2MetaCharacters.contains(ch), ch != "/" else { return nil }
                    decoded.append(ch)
                    i = body.index(after: i)
                }
            }
            guard !decoded.isEmpty, !decoded.contains("/"), (decoded.contains("*") || decoded.contains("?")) else {
                return nil
            }
            return decoded
        }

        if regex.hasPrefix("^/"), regex.hasSuffix("/"), !regex.hasSuffix("$") {
            let body = regex.dropFirst(1)
            var decoded = ""
            var i = body.startIndex
            while i < body.endIndex {
                if body[i] == "\\" {
                    let nextIdx = body.index(after: i)
                    guard nextIdx < body.endIndex else { return nil }
                    let ch = body[nextIdx]
                    guard re2MetaCharacters.contains(ch) || ch == "/" || ch == " " else { return nil }
                    decoded.append(ch)
                    i = body.index(after: nextIdx)
                } else {
                    let ch = body[i]
                    guard !re2MetaCharacters.contains(ch) else { return nil }
                    decoded.append(ch)
                    i = body.index(after: i)
                }
            }
            guard decoded.hasPrefix("/"), decoded.hasSuffix("/"), decoded.contains(where: { $0 != "/" }) else {
                return nil
            }
            return decoded
        }

        return nil
    }

    public static func ruleMatch(type: String, value: String, depth: Int = 0) throws -> [String: Any] {
        try ruleMatch(type: type, value: value, depth: depth, allowSingBoxExtensions: false)
    }

    internal static func ruleMatch(
        type: String,
        value: String,
        depth: Int = 0,
        allowSingBoxExtensions: Bool = false
    ) throws -> [String: Any] {
        guard depth < 16 else { throw XiliuError.invalid("規則巢狀超過上限") }
        guard value.utf8.count <= 8 * 1024 * 1024 else { throw XiliuError.invalid("規則內容過大") }
        switch type {
        case "AND", "OR", "NOT":
            guard value.first == "(", value.last == ")" else { throw XiliuError.invalid("邏輯規則需外層括號") }
            let elements = try TidewayLexer.fields(String(value.dropFirst().dropLast()))
            guard !elements.isEmpty, elements.count <= 20000, (type != "NOT" || elements.count == 1) else {
                throw XiliuError.invalid("邏輯子規則數量不正確")
            }
            let children = try elements.map { item -> [String: Any] in
                guard item.first == "(", item.last == ")" else {
                    throw XiliuError.invalid("邏輯子規則缺少括號：\(item)")
                }
                let parts = try TidewayLexer.fields(String(item.dropFirst().dropLast()))
                guard parts.count == 2, !["FINAL", "RULE-SET"].contains(parts[0]) else {
                    throw XiliuError.unsupported("不支援的邏輯子規則 \(item)")
                }
                return try ruleMatch(
                    type: parts[0],
                    value: TidewayLexer.unquote(parts[1]),
                    depth: depth + 1,
                    allowSingBoxExtensions: allowSingBoxExtensions
                )
            }
            return [
                "type": "logical",
                "mode": type == "OR" ? "or" : "and",
                "rules": children,
                "invert": type == "NOT"
            ]
        case "FINAL":
            return [:]
        case "DOMAIN":
            guard validDomain(value) else { throw XiliuError.invalid("網域規則 \(value)") }
            let domain = value.lowercased()
            return ["domain": [domain, domain + "."]]
        case "DOMAIN-SUFFIX":
            guard validDomain(value) else { throw XiliuError.invalid("網域後綴 \(value)") }
            let domain = value.lowercased()
            return ["domain_suffix": [domain, domain + "."]]
        case "DOMAIN-KEYWORD":
            guard !value.isEmpty else { throw XiliuError.invalid("空關鍵字") }
            return ["domain_keyword": value.lowercased()]
        case "IP-CIDR":
            _ = try IPNetwork(value)
            return ["ip_cidr": value]
        case "IP-CIDR6":
            guard value.contains(":") else { throw XiliuError.invalid("IPv6 CIDR \(value)") }
            _ = try IPNetwork(value)
            return ["ip_cidr": value]
        case "SRC-IP":
            _ = try IPNetwork(value)
            return ["source_ip_cidr": value]
        case "DEST-PORT":
            guard let port = Int(value), (1...65535).contains(port) else {
                throw XiliuError.invalid("目的埠 \(value)")
            }
            return ["port": port]
        case "SRC-PORT":
            guard let port = Int(value), (1...65535).contains(port) else {
                throw XiliuError.invalid("來源埠 \(value)")
            }
            return ["source_port": port]
        case "PROTOCOL":
            let kind = value.lowercased()
            guard ["tcp", "udp"].contains(kind) else { throw XiliuError.invalid("協定規則 \(value)") }
            return ["network": kind]
        case "PROCESS-NAME":
            let (key, compiled) = try compileProcessNameRule(value)
            return [key: compiled]
        case "SINGBOX-PROCESS-NAME":
            guard allowSingBoxExtensions else {
                throw XiliuError.unsupported("規則類型 \(type)")
            }
            guard !value.isEmpty,
                  !value.contains(where: { $0.isNewline }),
                  !value.utf8.contains(0) else {
                throw XiliuError.invalid("程序名稱")
            }
            return ["process_name": value]
        case "PROCESS-PATH":
            guard value.hasPrefix("/"),
                  value.contains(where: { $0 != "/" }),
                  !value.contains(where: { $0.isNewline }),
                  !value.utf8.contains(0) else {
                throw XiliuError.invalid("程序路徑")
            }
            return ["process_path": value]
        case "SINGBOX-PROCESS-PATH":
            guard allowSingBoxExtensions else {
                throw XiliuError.unsupported("規則類型 \(type)")
            }
            guard !value.isEmpty,
                  !value.contains(where: { $0.isNewline }),
                  !value.utf8.contains(0) else {
                throw XiliuError.invalid("程序路徑")
            }
            return ["process_path": value]
        case "PROCESS-PATH-REGEX":
            guard allowSingBoxExtensions else {
                throw XiliuError.unsupported("規則類型 \(type)")
            }
            guard !value.isEmpty,
                  !value.contains(where: { $0.isNewline }),
                  !value.utf8.contains(0),
                  isValidRE2(value) else {
                throw XiliuError.invalid("程序路徑正則")
            }
            return ["process_path_regex": value]
        default:
            throw XiliuError.unsupported("規則類型 \(type)")
        }
    }

    public static let supportedShadowsocksCiphers: Set<String> = [
        "none",
        "aes-128-gcm",
        "aes-192-gcm",
        "aes-256-gcm",
        "chacha20-ietf-poly1305",
        "xchacha20-ietf-poly1305",
        "2022-blake3-aes-128-gcm",
        "2022-blake3-aes-256-gcm",
        "2022-blake3-chacha20-poly1305",
        "aes-128-ctr",
        "aes-192-ctr",
        "aes-256-ctr",
        "aes-128-cfb",
        "aes-192-cfb",
        "aes-256-cfb",
        "rc4-md5",
        "chacha20-ietf",
        "xchacha20"
    ]

    public static func validateShadowsocks2022Password(_ password: String, method: String) throws {
        let requiredBytes: Int
        let allowsEIH: Bool
        switch method {
        case "2022-blake3-aes-128-gcm":
            requiredBytes = 16
            allowsEIH = true
        case "2022-blake3-aes-256-gcm":
            requiredBytes = 32
            allowsEIH = true
        case "2022-blake3-chacha20-poly1305":
            requiredBytes = 32
            allowsEIH = false
        default:
            return
        }
        guard !password.isEmpty else {
            throw XiliuError.invalid("\(method) 密碼不可為空，須為 \(requiredBytes)-byte 標準 Base64 金鑰")
        }
        let parts = password.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if !allowsEIH && parts.count > 1 {
            throw XiliuError.invalid("\(method) 不支援多金鑰 (EIH) 冒號分隔格式")
        }
        for part in parts {
            guard !part.isEmpty,
                  part.utf8.allSatisfy({
                      ($0 >= 65 && $0 <= 90) ||
                      ($0 >= 97 && $0 <= 122) ||
                      ($0 >= 48 && $0 <= 57) ||
                      $0 == 43 || $0 == 47 || $0 == 61
                  }),
                  let decoded = Data(base64Encoded: part),
                  decoded.count == requiredBytes else {
                throw XiliuError.invalid("\(method) 金鑰格式無效，每段皆須為 \(requiredBytes)-byte 標準 Base64 字串")
            }
        }
    }

    public static func validateTUICUUID(_ uuid: String) throws {
        let trimmed = uuid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, UUID(uuidString: trimmed) != nil else {
            throw XiliuError.invalid("tuic.uuid 格式無效，須為標準 UUID")
        }
    }
}

/// Fixed v1.14.0 StartedService protobuf subset. Unknown fields are skipped; malformed lengths fail closed.
public struct ProtoMessage: Sendable {
    public enum Value: Sendable { case number(UInt64), bytes(Data) }
    public var fields: [Int: [Value]] = [:]

    public init(_ data: Data = Data()) throws {
        let bytes = Array(data)
        var i = 0
        func number() throws -> UInt64 {
            var result: UInt64 = 0
            for shift in stride(from: 0, through: 63, by: 7) {
                guard i < bytes.count else { throw XiliuError.invalid("truncated protobuf") }
                let byte = bytes[i]
                i += 1
                if shift == 63 && byte > 1 { throw XiliuError.invalid("protobuf overflow") }
                result |= UInt64(byte & 127) << shift
                if byte & 128 == 0 { return result }
            }
            throw XiliuError.invalid("protobuf varint")
        }
        while i < bytes.count {
            let key = try number()
            let field = Int(key >> 3)
            guard field > 0 else { throw XiliuError.invalid("protobuf field") }
            switch key & 7 {
            case 0:
                fields[field, default: []].append(.number(try number()))
            case 2:
                let length = try number()
                guard length <= UInt64(bytes.count - i) else { throw XiliuError.invalid("protobuf length") }
                fields[field, default: []].append(.bytes(Data(bytes[i..<i + Int(length)])))
                i += Int(length)
            case 1, 5:
                let size = key & 7 == 1 ? 8 : 4
                guard i + size <= bytes.count else { throw XiliuError.invalid("protobuf fixed field") }
                i += size
            default:
                throw XiliuError.invalid("protobuf wire type")
            }
        }
    }

    public func bytes(_ key: Int) -> [Data] {
        (fields[key] ?? []).compactMap { if case .bytes(let data) = $0 { data } else { nil } }
    }

    public func string(_ key: Int) -> String {
        bytes(key).first.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    public func number(_ key: Int) -> UInt64 {
        if case .number(let n) = fields[key]?.first { n } else { 0 }
    }

    public static func varint(_ n: UInt64) -> Data {
        var value = n, result = Data()
        while value > 127 {
            result.append(UInt8(value & 127) | 128)
            value >>= 7
        }
        result.append(UInt8(value))
        return result
    }

    public static func field(_ n: Int, _ value: String) -> Data { field(n, Data(value.utf8)) }
    public static func field(_ n: Int, _ value: Data) -> Data { varint(UInt64(n << 3) | 2) + varint(UInt64(value.count)) + value }
    public static func field(_ n: Int, _ value: UInt64) -> Data { varint(UInt64(n << 3)) + varint(value) }
}

/// Code-signing requirement builders for local peer identity validation.
public enum PeerRequirement {
    public static func binding(_ requirement: String, toCDHash digest: String) throws -> String {
        guard digest.range(of: "^[a-f0-9]{40}$", options: .regularExpression) != nil else {
            throw XiliuError.invalid("code digest")
        }
        let bound = "(\(requirement)) and cdhash H\"\(digest)\""
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString(bound as CFString, [], &compiled) == errSecSuccess else {
            throw XiliuError.invalid("bound signing requirement")
        }
        return bound
    }

    public static func signed(teamID: String, identifier: String) throws -> String {
        guard teamID.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil,
              identifier.range(of: "^[A-Za-z0-9.-]+$", options: .regularExpression) != nil else {
            throw XiliuError.invalid("signing identity")
        }
        let requirement = "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\" and identifier \"\(identifier)\""
        var compiled: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess else {
            throw XiliuError.invalid("signing requirement")
        }
        return requirement
    }

    public static func currentExecutableDigestRequirement() throws -> String {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { throw XiliuError.unavailable("self code") }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            throw XiliuError.unavailable("static code")
        }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any], let digest = dict[kSecCodeInfoUnique as String] as? Data else {
            throw XiliuError.unavailable("code digest")
        }
        return "cdhash H\"" + digest.map { String(format: "%02x", $0) }.joined() + "\""
    }
}

/// Physical network service descriptor used by NativeNetworkCapture and producer snapshots.
public struct PhysicalNetworkService: Equatable, Sendable {
    public let id: String
    public let interface: String
    public let addresses: [String]
    public let router: String?

    public init(id: String, interface: String, addresses: [String], router: String? = nil) {
        self.id = id
        self.interface = interface
        self.addresses = addresses.sorted()
        self.router = router
    }
}

/// Deterministic primary physical network service selector.
public enum PhysicalServiceResolver {
    public static func select(
        primaryService: String?,
        primaryInterface: String?,
        ownInterfaces: Set<String>,
        services: [PhysicalNetworkService]
    ) -> PhysicalNetworkService? {
        let candidates = services.filter { !ownInterfaces.contains($0.interface) && !$0.addresses.isEmpty }
        if let name = primaryInterface, !ownInterfaces.contains(name) {
            return candidates.first { $0.id == primaryService && $0.interface == name }
        }
        return candidates.count == 1 ? candidates[0] : nil
    }
}

/// Write-ahead network preference journal ownership identity.
public struct HelperNetworkOwner: Codable, Equatable, Sendable {
    public let uid: UInt32
    public let agent: WorkerIdentity
    public let core: WorkerIdentity
    public let configDigest: String

    public init(uid: UInt32, agent: WorkerIdentity, core: WorkerIdentity, configDigest: String) {
        self.uid = uid
        self.agent = agent
        self.core = core
        self.configDigest = configDigest
    }

    public func validate() throws {
        let digest = "^[0-9a-f]{64}$"
        guard uid > 0, uid != UInt32.max, agent.pid > 0, core.pid > 0, agent.pid != core.pid,
              agent.startedAt > 0, core.startedAt > 0, !agent.bootID.isEmpty,
              agent.bootID.utf8.count <= 128, agent.bootID == core.bootID,
              agent.bootID.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil,
              [agent.executableDigest, core.executableDigest, configDigest].allSatisfy({
                  $0.range(of: digest, options: .regularExpression) != nil
              }) else {
            throw XiliuError.invalid("helper network owner identity")
        }
    }
}

/// Stable runtime service label and binary CDHash requirement helper.
public enum ProductIdentity {
    public static let service = "local.xiliu.runtime.development"

    public static func requirement(for binary: URL) throws -> String {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(binary as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess else {
            throw XiliuError.unavailable("元件簽署無效")
        }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any], let digest = dict[kSecCodeInfoUnique as String] as? Data else {
            throw XiliuError.unavailable("元件 CDHash")
        }
        return "cdhash H\"" + digest.map { String(format: "%02x", $0) }.joined() + "\""
    }
}
