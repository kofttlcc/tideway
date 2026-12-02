import Foundation
import CoreFoundation

/// Preserve property-list types and missing fields. JSON null is never used as
/// a substitute for an absent SCPreferences key.
public indirect enum PreferenceValue: Codable, Equatable, Sendable {
    case string(String), integer(Int64), real(Double), boolean(Bool)
    case data(Data), date(Date), array([PreferenceValue]), dictionary([String:PreferenceValue])

    public init(_ value: Any) throws {
        switch value {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .boolean(n.boolValue) }
            else if CFNumberIsFloatType(unsafeBitCast(n, to: CFNumber.self)) {
                guard n.doubleValue.isFinite else { throw TidewayError.invalid("nonfinite preference") }
                self = .real(n.doubleValue)
            } else {
                guard n.decimalValue <= Decimal(Int64.max), n.decimalValue >= Decimal(Int64.min) else { throw TidewayError.invalid("preference integer range") }
                self = .integer(n.int64Value)
            }
        case let s as String: self = .string(s)
        case let d as Data: self = .data(d)
        case let d as Date: self = .date(d)
        case let a as [Any]: self = .array(try a.map(Self.init))
        case let d as [String:Any]: self = .dictionary(try d.mapValues(Self.init))
        default: throw TidewayError.invalid("unsupported preference type")
        }
    }
    public var propertyList: Any {
        switch self {
        case .string(let v): v
        case .integer(let v): NSNumber(value:v)
        case .real(let v): NSNumber(value:v)
        case .boolean(let v): NSNumber(value:v)
        case .data(let v): v
        case .date(let v): v
        case .array(let v): v.map(\.propertyList)
        case .dictionary(let v): v.mapValues(\.propertyList)
        }
    }
}

public enum PreferenceField: Codable, Equatable, Sendable {
    case absent, value(PreferenceValue)
}

public enum PreferenceEntity: Codable, Equatable, Sendable {
    case absent, present([String:PreferenceValue])
    public var values: [String:PreferenceValue] { if case .present(let values) = self { values } else { [:] } }
    public var exists: Bool { if case .present = self { true } else { false } }
    public func field(_ key: String) -> PreferenceField { values[key].map(PreferenceField.value) ?? .absent }
}
