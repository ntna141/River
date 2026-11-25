import Foundation

public struct AttributeSchema: Codable, Equatable, Sendable {
    public var type: AttributeType
    public var fullText: Bool
    public var filterable: Bool

    public init(type: AttributeType, fullText: Bool = false, filterable: Bool? = nil) {
        self.type = type
        self.fullText = fullText
        self.filterable = filterable ?? (!fullText && type.dimensions == nil)
    }
}

struct SchemaChange: Equatable {
    var addedFilterable: [String]
    var removedFilterable: [String]
    var fullTextChanged: Bool
    var addedVectors: [String]
    var removedVectors: [String]
}

public struct Schema: Codable, Equatable, Sendable, ExpressibleByDictionaryLiteral {
    public var attributes: [String: AttributeSchema]

    public init(_ attributes: [String: AttributeSchema] = [:]) {
        self.attributes = attributes
    }

    public init(dictionaryLiteral elements: (String, AttributeSchema)...) {
        self.attributes = Dictionary(elements, uniquingKeysWith: { _, last in last })
    }

    public init(from decoder: Decoder) throws {
        attributes = try decoder.singleValueContainer().decode([String: AttributeSchema].self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(attributes)
    }

    init(json: String) throws {
        self = try JSONDecoder().decode(Schema.self, from: Data(json.utf8))
    }

    func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    var fullTextNames: [String] {
        attributes.filter { $0.value.fullText }.keys.sorted()
    }

    var filterableNames: Set<String> {
        Set(attributes.filter { $0.value.filterable }.keys)
    }

    var vectorNames: Set<String> {
        Set(attributes.filter { $0.value.type.dimensions != nil }.keys)
    }

    func changes(to new: Schema) throws -> SchemaChange {
        for (name, attribute) in new.attributes {
            if !Self.isValid(name) {
                throw SearchDBError.invalidName(name)
            }
            if attribute.fullText && attribute.type != .string {
                throw SearchDBError.fullTextNeedsString(name)
            }
            if let dimensions = attribute.type.dimensions, dimensions < 1 || dimensions > 4096 || attribute.filterable {
                throw SearchDBError.invalidVector(name)
            }
            if let old = attributes[name], old.type != attribute.type {
                throw SearchDBError.typeChanged(name: name, from: old.type, to: attribute.type)
            }
        }
        return SchemaChange(
            addedFilterable: new.filterableNames.subtracting(filterableNames).sorted(),
            removedFilterable: filterableNames.subtracting(new.filterableNames).sorted(),
            fullTextChanged: fullTextNames != new.fullTextNames,
            addedVectors: new.vectorNames.subtracting(vectorNames).sorted(),
            removedVectors: vectorNames.subtracting(new.vectorNames).sorted()
        )
    }

    static func isValid(_ name: String) -> Bool {
        guard let first = name.first, first.isASCII, first.isLetter, name.count <= 253 else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }
}
