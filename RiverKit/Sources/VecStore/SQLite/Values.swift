import Foundation
import GRDB

public enum AttributeType: Equatable, Sendable, Codable {
    case string
    case int
    case float
    case bool
    case strings
    case ints
    case vector(Int)

    var elementType: AttributeType {
        switch self {
        case .strings: .string
        case .ints: .int
        default: self
        }
    }

    var dimensions: Int? {
        if case .vector(let dimensions) = self { return dimensions }
        return nil
    }

    var name: String {
        switch self {
        case .string: "string"
        case .int: "int"
        case .float: "float"
        case .bool: "bool"
        case .strings: "[]string"
        case .ints: "[]int"
        case .vector(let dimensions): "[\(dimensions)]f16"
        }
    }

    init?(name: String) {
        switch name {
        case "string": self = .string
        case "int": self = .int
        case "float": self = .float
        case "bool": self = .bool
        case "[]string": self = .strings
        case "[]int": self = .ints
        default:
            guard name.hasPrefix("["), name.hasSuffix("]f16"),
                  let dimensions = Int(name.dropFirst().dropLast(4))
            else { return nil }
            self = .vector(dimensions)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let name = try container.decode(String.self)
        guard let type = AttributeType(name: name) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "unknown attribute type \(name)")
        }
        self = type
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(name)
    }
}

public enum AttributeValue: Equatable, Sendable {
    case string(String)
    case int(Int64)
    case float(Double)
    case bool(Bool)
    case strings([String])
    case ints([Int64])
    case vector([Float])

    public var type: AttributeType {
        switch self {
        case .string: .string
        case .int: .int
        case .float: .float
        case .bool: .bool
        case .strings: .strings
        case .ints: .ints
        case .vector(let value): .vector(value.count)
        }
    }

    var databaseValue: DatabaseValue {
        switch self {
        case .string(let value): value.databaseValue
        case .int(let value): value.databaseValue
        case .float(let value): value.databaseValue
        case .bool(let value): value.databaseValue
        case .strings(let value): Self.encode(value)
        case .ints(let value): Self.encode(value)
        case .vector(let value): Vectors.pack(value).databaseValue
        }
    }

    var filterValues: [DatabaseValue] {
        switch self {
        case .strings(let value): value.map(\.databaseValue)
        case .ints(let value): value.map(\.databaseValue)
        default: [databaseValue]
        }
    }

    var text: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    init?(_ value: DatabaseValue, type: AttributeType) {
        switch (type, value.storage) {
        case (.string, .string(let value)):
            self = .string(value)
        case (.int, .int64(let value)):
            self = .int(value)
        case (.float, .double(let value)):
            self = .float(value)
        case (.bool, .int64(let value)):
            self = .bool(value != 0)
        case (.strings, .string(let value)):
            guard let array = Self.decode([String].self, value) else { return nil }
            self = .strings(array)
        case (.ints, .string(let value)):
            guard let array = Self.decode([Int64].self, value) else { return nil }
            self = .ints(array)
        case (.vector(let dimensions), .blob):
            guard let data = Vectors.data(value, dimensions: dimensions) else { return nil }
            self = .vector(Vectors.unpack(data))
        default:
            return nil
        }
    }

    private static func encode<T: Encodable>(_ value: T) -> DatabaseValue {
        let data = try! JSONEncoder().encode(value)
        return String(decoding: data, as: UTF8.self).databaseValue
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ text: String) -> T? {
        try? JSONDecoder().decode(type, from: Data(text.utf8))
    }
}
