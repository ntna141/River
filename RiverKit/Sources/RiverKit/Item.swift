public import Foundation

public struct Item: Identifiable, Equatable, Sendable {
    public struct ID: RawRepresentable, Hashable, Sendable {
        public let rawValue: String

        public init() {
            rawValue = UUID().uuidString.lowercased()
        }

        public init(rawValue: String) {
            self.rawValue = rawValue
        }
    }

    public enum Source: Equatable, Sendable {
        case link(URL)
    }

    public let id: ID
    public let createdAt: Date
    public let text: String
    public let tags: Set<String>
    public let source: Source?
}

extension Item.Source {
    init?(link: String?) {
        guard let url = link.flatMap(URL.init(string:)) else { return nil }
        self = .link(url)
    }

    var link: String? {
        switch self {
        case let .link(url): url.absoluteString
        }
    }
}

extension Date {
    init(milliseconds: Int64) {
        self.init(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    var milliseconds: Int64 {
        Int64((timeIntervalSince1970 * 1000).rounded())
    }
}

public struct TagCount: Hashable, Identifiable, Sendable {
    public let tag: String
    public let count: Int

    public var id: String { tag }
}

public struct FileID: RawRepresentable, Hashable, Sendable {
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
        case previewOnly
        case local(URL, size: Int64)
    }

    public let id: FileID
    public let item: Item.ID
    public let name: String
    public let type: String
    public let preview: Data?
    public let contents: Contents
}

public enum LibraryError: Error, Equatable {
    case newerFormat
    case unknownItem(Item.ID)
    case corrupt(Item.ID)
    case notAFile(URL)
}
