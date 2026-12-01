import Foundation

package enum NativeTokenKind: String, Sendable {
    case objectOpen, objectClose, arrayOpen, arrayClose, colon, comma
    case string, number, trueLiteral, falseLiteral, nullLiteral
    case whitespace, lineComment, blockComment, byteOrderMark
    case opaqueInvalid
    var isTrivia: Bool {
        self == .whitespace || self == .lineComment || self == .blockComment || self == .byteOrderMark
    }
    var isComment: Bool { self == .lineComment || self == .blockComment }
}

package struct NativeToken: Sendable {
    package let kind: NativeTokenKind
    package let span: NativeByteSpan
    package let hasLoneSurrogate: Bool
}

/// Array equality is code-point/code-unit equality, not Swift String canonical equivalence.
package struct NativeKeyIdentity: Hashable, Sendable {
    package let codePoints: [UInt32]
    package init(_ string: String) { codePoints = string.unicodeScalars.map(\.value) }
    package init(codePoints: [UInt32]) { self.codePoints = codePoints }
    package var scalarProjection: String? {
        var view = String.UnicodeScalarView()
        for point in codePoints {
            guard let scalar = UnicodeScalar(point) else { return nil }
            view.append(scalar)
        }
        return String(view)
    }
}

package struct NativeStringProjection: Sendable {
    package let rawToken: Data
    package let scalarValue: String?
    package let codePoints: [UInt32]
}

package struct ExactJSONNumber: Sendable, Equatable {
    package let rawToken: String
    /// Components preserve arbitrary-length digits. Exponent is never converted to fixed precision.
    package let negative: Bool
    package let integerDigits: String
    package let fractionDigits: String?
    package let exponentToken: String?
    init(validated raw: String) {
        rawToken = raw
        negative = raw.first == "-"
        let unsigned = negative ? String(raw.dropFirst()) : raw
        let split = unsigned.firstIndex { $0 == "e" || $0 == "E" }
        let mantissa = split.map { String(unsigned[..<$0]) } ?? unsigned
        exponentToken = split.map { String(unsigned[unsigned.index(after: $0)...]) }
        if let point = mantissa.firstIndex(of: ".") {
            integerDigits = String(mantissa[..<point])
            fractionDigits = String(mantissa[mantissa.index(after: point)...])
        } else { integerDigits = mantissa; fractionDigits = nil }
    }
}

struct NativeLexer {
    let source: NativeByteSource
    var control: NativeParseControl
    var tokens: [NativeToken] = []
    var diagnostics: [NativeDiagnostic] = []
    private let scanCounter = NativeScanCounter()

    init(source: NativeByteSource, control: NativeParseControl) {
        self.source = source; self.control = control
    }

    mutating func run() throws {
        try source.bytes.withUnsafeBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            var i = 0
            while i < b.count {
                try control.checkpoint()
                let start = i
                let kind: NativeTokenKind
                var lone = false
                switch b[i] {
                case 123: kind = .objectOpen; i += 1
                case 125: kind = .objectClose; i += 1
                case 91: kind = .arrayOpen; i += 1
                case 93: kind = .arrayClose; i += 1
                case 58: kind = .colon; i += 1
                case 44: kind = .comma; i += 1
                case 32, 9, 10, 13:
                    kind = .whitespace
                    repeat { i += 1; try checkpoint(at: i) }
                    while i < b.count && [32, 9, 10, 13].contains(b[i])
                case 34:
                    kind = .string
                    i += 1
                    var closed = false
                    while i < b.count {
                        try checkpoint(at: i)
                        if b[i] == 34 { i += 1; closed = true; break }
                        if b[i] < 32 { throw syntax("rawControlInString", i, i + 1) }
                        if b[i] == 92 {
                            let slash = i; i += 1
                            guard i < b.count else { throw syntax("unterminatedEscape", slash, i) }
                            switch b[i] {
                            case 34, 92, 47, 98, 102, 110, 114, 116: i += 1
                            case 117:
                                let unit = try hexUnit(b, slash: slash)
                                i = slash + 6
                                if (0xD800...0xDBFF).contains(unit) {
                                    if i + 6 <= b.count, b[i] == 92, b[i + 1] == 117,
                                       let low = try? hexUnit(b, slash: i), (0xDC00...0xDFFF).contains(low) {
                                        i += 6
                                    } else {
                                        lone = true
                                        try control.account(96)
                                        diagnostics.append(.init(code: "loneSurrogate", span: .init(unchecked: slash, slash + 6)))
                                    }
                                } else if (0xDC00...0xDFFF).contains(unit) {
                                    lone = true
                                    try control.account(96)
                                    diagnostics.append(.init(code: "loneSurrogate", span: .init(unchecked: slash, slash + 6)))
                                }
                            default: throw syntax("invalidEscape", slash, i + 1)
                            }
                        } else if b[i] >= 128 { i += try utf8Scalar(b, at: i).length }
                        else { i += 1 }
                    }
                    guard closed else { throw syntax("unterminatedString", start, b.count) }
                case 35:
                    // Pinned core accepts # outside strings as a line comment. Keep its original lexeme.
                    kind = .lineComment; i += 1
                    while i < b.count && b[i] != 10 && b[i] != 13 {
                        try checkpoint(at: i)
                        i += b[i] >= 128 ? try utf8Scalar(b, at: i).length : 1
                    }
                case 47:
                    guard i + 1 < b.count else { throw syntax("invalidSlash", i, i + 1) }
                    if b[i + 1] == 47 {
                        kind = .lineComment; i += 2
                        while i < b.count && b[i] != 10 && b[i] != 13 {
                            try checkpoint(at: i)
                            i += b[i] >= 128 ? try utf8Scalar(b, at: i).length : 1
                        }
                    } else if b[i + 1] == 42 {
                        kind = .blockComment; i += 2
                        var closed = false
                        while i < b.count {
                            try checkpoint(at: i)
                            if i + 1 < b.count && b[i] == 42 && b[i + 1] == 47 {
                                i += 2; closed = true; break
                            }
                            i += b[i] >= 128 ? try utf8Scalar(b, at: i).length : 1
                        }
                        guard closed else { throw syntax("unterminatedComment", start, b.count) }
                    } else { throw syntax("invalidComment", i, i + 2) }
                case 45, 48...57:
                    kind = .number
                    i = try numberEnd(b, at: i)
                case 116: kind = .trueLiteral; i = try keyword(b, at: i, bytes: [116, 114, 117, 101])
                case 102: kind = .falseLiteral; i = try keyword(b, at: i, bytes: [102, 97, 108, 115, 101])
                case 110: kind = .nullLiteral; i = try keyword(b, at: i, bytes: [110, 117, 108, 108])
                case 239 where i == 0 && b.count >= 3 && b[1] == 187 && b[2] == 191:
                    kind = .byteOrderMark; i = 3
                    try control.account(96)
                    diagnostics.append(.init(code: "byteOrderMark", span: .init(unchecked: 0, 3)))
                default:
                    if b[i] >= 128 { _ = try utf8Scalar(b, at: i) }
                    throw syntax("unexpectedByte", i, i + 1)
                }
                try control.account(64)
                tokens.append(.init(kind: kind, span: .init(unchecked: start, i), hasLoneSurrogate: lone))
            }
        }
    }

    func checkpoint(at offset: Int) throws {
        // Count scanning iterations, independent of initial offset and UTF-8 width.
        try scanCounter.step(control)
    }
    func syntax(_ code: String, _ lower: Int, _ upper: Int) -> NativeDocumentFailure {
        .syntax(code: code, span: .init(unchecked: lower, upper))
    }
    func hexUnit(_ b: UnsafeBufferPointer<UInt8>, slash: Int) throws -> UInt32 {
        guard slash + 6 <= b.count else { throw syntax("truncatedUnicodeEscape", slash, b.count) }
        var result: UInt32 = 0
        for i in (slash + 2)..<(slash + 6) {
            let digit: UInt32
            switch b[i] {
            case 48...57: digit = UInt32(b[i] - 48)
            case 65...70: digit = UInt32(b[i] - 65 + 10)
            case 97...102: digit = UInt32(b[i] - 97 + 10)
            default: throw syntax("invalidUnicodeEscape", i, i + 1)
            }
            result = result * 16 + digit
        }
        return result
    }
    func utf8Scalar(_ b: UnsafeBufferPointer<UInt8>, at i: Int) throws -> (value: UInt32, length: Int) {
        let first = b[i]
        let n: Int
        var scalar: UInt32
        switch first {
        case 0xC2...0xDF: n = 2; scalar = UInt32(first & 31)
        case 0xE0...0xEF: n = 3; scalar = UInt32(first & 15)
        case 0xF0...0xF4: n = 4; scalar = UInt32(first & 7)
        default: throw syntax("invalidUTF8", i, i + 1)
        }
        guard i + n <= b.count else { throw syntax("truncatedUTF8", i, b.count) }
        for j in (i + 1)..<(i + n) {
            guard (0x80...0xBF).contains(b[j]) else { throw syntax("invalidUTF8Continuation", j, j + 1) }
            scalar = scalar << 6 | UInt32(b[j] & 63)
        }
        let minimum: UInt32 = n == 2 ? 0x80 : (n == 3 ? 0x800 : 0x10000)
        guard scalar >= minimum, scalar <= 0x10FFFF, !(0xD800...0xDFFF).contains(scalar) else {
            throw syntax("invalidUTF8Scalar", i, i + n)
        }
        return (scalar, n)
    }
    func numberEnd(_ b: UnsafeBufferPointer<UInt8>, at start: Int) throws -> Int {
        var i = start
        if b[i] == 45 { i += 1 }
        guard i < b.count else { throw syntax("incompleteNumber", start, i) }
        if b[i] == 48 {
            i += 1
            if i < b.count && (48...57).contains(b[i]) { throw syntax("leadingZero", start, i + 1) }
        } else {
            guard (49...57).contains(b[i]) else { throw syntax("invalidNumber", start, i + 1) }
            repeat { i += 1; try checkpoint(at: i) }
            while i < b.count && (48...57).contains(b[i])
        }
        if i < b.count && b[i] == 46 {
            i += 1; let digits = i
            while i < b.count && (48...57).contains(b[i]) { i += 1; try checkpoint(at: i) }
            guard i > digits else { throw syntax("incompleteFraction", start, i) }
        }
        if i < b.count && (b[i] == 101 || b[i] == 69) {
            i += 1
            if i < b.count && (b[i] == 43 || b[i] == 45) { i += 1 }
            let digits = i
            while i < b.count && (48...57).contains(b[i]) { i += 1; try checkpoint(at: i) }
            guard i > digits else { throw syntax("incompleteExponent", start, i) }
        }
        return i
    }
    func keyword(_ b: UnsafeBufferPointer<UInt8>, at start: Int, bytes: [UInt8]) throws -> Int {
        guard start + bytes.count <= b.count else { throw syntax("incompleteLiteral", start, b.count) }
        for (j, byte) in bytes.enumerated() where b[start + j] != byte {
            throw syntax("invalidLiteral", start, start + j + 1)
        }
        return start + bytes.count
    }
    func decodedString(_ span: NativeByteSpan) throws -> NativeKeyIdentity {
        try source.bytes.withUnsafeBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            var points: [UInt32] = []
            var i = span.lower + 1
            while i < span.upper - 1 {
                try checkpoint(at: i)
                if b[i] == 92 {
                    let slash = i
                    switch b[i + 1] {
                    case 117:
                        let high = try hexUnit(b, slash: slash); i += 6
                        if (0xD800...0xDBFF).contains(high), i + 6 < span.upper,
                           b[i] == 92, b[i + 1] == 117,
                           let low = try? hexUnit(b, slash: i), (0xDC00...0xDFFF).contains(low) {
                            points.append(0x10000 + ((high - 0xD800) << 10) + low - 0xDC00)
                            i += 6
                        } else { points.append(high) }
                    case 98: points.append(8); i += 2
                    case 102: points.append(12); i += 2
                    case 110: points.append(10); i += 2
                    case 114: points.append(13); i += 2
                    case 116: points.append(9); i += 2
                    default: points.append(UInt32(b[i + 1])); i += 2
                    }
                } else if b[i] >= 128 {
                    let scalar = try utf8Scalar(b, at: i)
                    points.append(scalar.value); i += scalar.length
                } else { points.append(UInt32(b[i])); i += 1 }
            }
            return .init(codePoints: points)
        }
    }
}

private final class NativeScanCounter {
    private var remaining = 2048
    func step(_ control: NativeParseControl) throws {
        remaining -= 1
        if remaining == 0 { remaining = 2048; try control.checkpoint() }
    }
}
