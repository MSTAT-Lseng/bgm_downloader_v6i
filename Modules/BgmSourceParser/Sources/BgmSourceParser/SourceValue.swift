import Foundation

/// JSON/YAML-compatible dynamic value used for extensible manifest properties,
/// persistent module storage, and JavaScript value bridging.
public enum SourceValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([SourceValue])
    case object([String: SourceValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let int = try? container.decode(Int.self) {
            self = .int(int)
        } else if let double = try? container.decode(Double.self) {
            self = .double(double)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let array = try? container.decode([SourceValue].self) {
            self = .array(array)
        } else if let object = try? container.decode([String: SourceValue].self) {
            self = .object(object)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported SourceValue payload."
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let value):
            try container.encode(value)
        case .int(let value):
            try container.encode(value)
        case .double(let value):
            try container.encode(value)
        case .string(let value):
            try container.encode(value)
        case .array(let value):
            try container.encode(value)
        case .object(let value):
            try container.encode(value)
        }
    }

    // MARK: - Typed accessors

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let value):
            return value
        case .double(let value) where value.rounded() == value && value >= Double(Int.min) && value <= Double(Int.max):
            return Int(value)
        default:
            return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let value):
            return value
        case .int(let value):
            return Double(value)
        default:
            return nil
        }
    }

    /// Strict string value (only returns non-nil when the underlying scalar is `.string`).
    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// Coerces scalar values (string, int, double, bool) into a string representation.
    /// Useful for YAML fields such as `versionName: 1.0` where unquoted numbers may appear.
    public var coercedStringValue: String? {
        switch self {
        case .string(let value):
            return value
        case .int(let value):
            return String(value)
        case .double(let value):
            if value.rounded() == value {
                return String(format: "%.1f", value)
            }
            return String(value)
        case .bool(let value):
            return value ? "true" : "false"
        case .null, .array, .object:
            return nil
        }
    }

    public var arrayValue: [SourceValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var objectValue: [String: SourceValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    // MARK: - Foundation / JSON conversion

    /// Converts a Foundation plist/JSON object graph into a `SourceValue`.
    public static func fromJSONObject(_ any: Any) -> SourceValue? {
        if any is NSNull {
            return .null
        }
        if let number = any as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            let objCType = String(cString: number.objCType)
            if ["f", "d"].contains(objCType) {
                let doubleVal = number.doubleValue
                if !doubleVal.isFinite {
                    return .null
                }
                return .double(doubleVal)
            }
            return .int(number.intValue)
        }
        if let string = any as? String {
            return .string(string)
        }
        if let array = any as? [Any] {
            var converted: [SourceValue] = []
            converted.reserveCapacity(array.count)
            for element in array {
                guard let item = fromJSONObject(element) else { return nil }
                converted.append(item)
            }
            return .array(converted)
        }
        if let dict = any as? [String: Any] {
            var converted: [String: SourceValue] = [:]
            converted.reserveCapacity(dict.count)
            for (key, value) in dict {
                guard let item = fromJSONObject(value) else { return nil }
                converted[key] = item
            }
            return .object(converted)
        }
        return nil
    }

    /// Converts `SourceValue` into a Foundation JSON-compatible object (`NSNull`, `NSNumber`, `String`, `[Any]`, `[String: Any]`).
    public func toJSONObject() -> Any {
        switch self {
        case .null:
            return NSNull()
        case .bool(let value):
            return NSNumber(value: value)
        case .int(let value):
            return NSNumber(value: value)
        case .double(let value):
            return NSNumber(value: value)
        case .string(let value):
            return value
        case .array(let items):
            return items.map { $0.toJSONObject() }
        case .object(let dict):
            var result: [String: Any] = [:]
            result.reserveCapacity(dict.count)
            for (key, value) in dict {
                result[key] = value.toJSONObject()
            }
            return result
        }
    }

    /// Serializes `SourceValue` to a UTF-8 JSON string suitable for passing across JavaScript boundaries.
    public func toJSONString() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }

    /// Decodes a `SourceValue` from a UTF-8 JSON string.
    public static func fromJSONString(_ json: String) throws -> SourceValue {
        let data = Data(json.utf8)
        return try JSONDecoder().decode(SourceValue.self, from: data)
    }
}
