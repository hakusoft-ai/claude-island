import Foundation

/// A lenient JSON tree. Numbers may arrive as Int, Double or a numeric String.
public enum JSONValue: Sendable, Equatable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    /// Parses any JSON document (fragments allowed). Returns nil for non-JSON bytes.
    public static func parse(_ data: Data) -> JSONValue? {
        guard let raw = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        return JSONValue(any: raw)
    }

    init(any: Any) {
        switch any {
        case let dict as [String: Any]:
            self = .object(dict.mapValues(JSONValue.init(any:)))
        case let list as [Any]:
            self = .array(list.map(JSONValue.init(any:)))
        case let text as String:
            self = .string(text)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else {
                self = .number(number.doubleValue)
            }
        default:
            self = .null
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let dict) = self { return dict[key] }
        return nil
    }

    public var object: [String: JSONValue]? {
        if case .object(let dict) = self { return dict }
        return nil
    }

    public var array: [JSONValue]? {
        if case .array(let list) = self { return list }
        return nil
    }

    public var string: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    /// Number, or a String that parses as a finite number.
    public var double: Double? {
        switch self {
        case .number(let value):
            return value.isFinite ? value : nil
        case .string(let text):
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            guard let value = Double(trimmed), value.isFinite else { return nil }
            return value
        default:
            return nil
        }
    }

    public var bool: Bool? {
        switch self {
        case .bool(let value): return value
        case .number(let value): return value != 0
        case .string(let text): return ["true", "1", "yes"].contains(text.lowercased())
        default: return nil
        }
    }

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }
}

/// Dates as ISO-8601 (with or without fractional seconds, any digit count) or epoch seconds/ms.
public enum LenientDate {
    public static func parse(_ value: JSONValue?) -> Date? {
        guard let value else { return nil }
        switch value {
        case .number(let number):
            return epoch(number)
        case .string(let text):
            return iso(text) ?? Double(text).flatMap(epoch)
        default:
            return nil
        }
    }

    static func epoch(_ number: Double) -> Date? {
        guard number.isFinite, number > 0 else { return nil }
        let seconds = number > 1e12 ? number / 1000 : number
        guard seconds <= NumberRange.maxEpochSeconds else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    static func iso(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let withFraction = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        if let date = try? withFraction.parse(trimmed) { return date }
        if let date = try? Date.ISO8601FormatStyle().parse(trimmed) { return date }
        // Fractions with an unusual digit count: drop them and parse again.
        let stripped = trimmed.replacingOccurrences(
            of: #"\.\d+"#, with: "", options: .regularExpression
        )
        return try? Date.ISO8601FormatStyle().parse(stripped)
    }
}

/// Boundary clamps for numbers that arrive as finite doubles but are far outside anything real,
/// so no later `Int(Double)` conversion can trap (QA D-04).
public enum NumberRange {
    public static let maxPercent = 1000.0
    /// Largest money amount kept, in minor units (still far above any real balance).
    public static let maxMinorUnits = 1e15
    /// Year 9999.
    public static let maxEpochSeconds = 253_402_300_799.0

    public static func percent(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0), maxPercent) : 0
    }

    public static func minorUnits(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(min(max(value.rounded(), -maxMinorUnits), maxMinorUnits))
    }

    public static func exponent(_ value: Double) -> Int {
        guard value.isFinite else { return 2 }
        return Int(min(max(value.rounded(), 0), 6))
    }
}
