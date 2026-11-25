import Foundation
import GRDB

public struct DocID: RawRepresentable, Hashable, Sendable, DatabaseValueConvertible {
    public let rawValue: String

    public init() {
        rawValue = UUID().uuidString.lowercased()
    }

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct FileID: RawRepresentable, Hashable, Sendable, DatabaseValueConvertible {
    public let rawValue: String

    public init() {
        rawValue = UUID().uuidString.lowercased()
    }

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct FileInfo: Equatable, Sendable {
    public enum Contents: Equatable, Sendable {
        case none
        case local(URL, size: Int64)
    }

    public let id: FileID
    public let doc: DocID
    public let name: String
    public let type: String
    public let preview: Data?
    public let contents: Contents
}

public struct DocChange: Equatable, Sendable {
    public enum Kind: String, Sendable, DatabaseValueConvertible {
        case content
        case files
        case derived
        case deleted
    }

    public let number: Int64
    public let doc: DocID
    public let kind: Kind
    public let fromSync: Bool
}

public enum StoreError: Error, Equatable {
    case newerFormat
    case unknownDoc(DocID)
    case corrupt(DocID)
    case notAFile(URL)
}
