import Foundation

public struct Document: Equatable, Sendable {
    public var id: String
    public var attributes: [String: AttributeValue]

    public init(id: String, _ attributes: [String: AttributeValue] = [:]) {
        self.id = id
        self.attributes = attributes
    }

    public init(id: UUID, _ attributes: [String: AttributeValue] = [:]) {
        self.init(id: id.uuidString.lowercased(), attributes)
    }
}

public enum Filter: Sendable {
    case equal(String, AttributeValue)
}
