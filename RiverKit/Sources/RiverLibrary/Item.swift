public import Foundation

public struct Item: Identifiable, Equatable, Sendable {
    public struct ID: RawRepresentable, Hashable, Sendable, Codable {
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
        case app(name: String, bundleID: String?, window: String?, url: URL?)
    }

    public enum Kind: String, Equatable, Sendable {
        case note, doc, picture, link, file

        public var isCapture: Bool { self == .picture || self == .link || self == .file }
    }

    public static let previewLength = 1500

    public let id: ID
    public let createdAt: Date
    public let text: String
    public let tags: Set<String>
    public let source: Source?
    public let origin: String?
    public let kind: Kind?
    public let pin: Double?
    public let asset: String?
    public let cloudAsset: String?
    public let trashed: Date?

    public var isPinned: Bool { pin != nil }
}

extension Item.Source {
    struct Fields: Equatable {
        var link: String?
        var app: String?
        var bundleID: String?
        var window: String?
    }

    init?(_ fields: Fields) {
        let url = fields.link.flatMap(URL.init(string:))
        if let app = fields.app {
            self = .app(name: app, bundleID: fields.bundleID, window: fields.window, url: url)
        } else if let url {
            self = .link(url)
        } else {
            return nil
        }
    }

    var fields: Fields {
        switch self {
        case let .link(url):
            Fields(link: url.absoluteString)
        case let .app(name, bundleID, window, url):
            Fields(link: url?.absoluteString, app: name, bundleID: bundleID, window: window)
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

public struct SourceLink: Equatable, Sendable {
    public let title: String
    public let url: URL

    public init(title: String, url: URL) {
        self.title = title
        self.url = url
    }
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

public struct Attachment: Equatable, Sendable {
    public let name: String
    public let type: String
    public let contents: URL?
    public let preview: Data?
    public let crop: Crop?
    public let pages: [Int: String]

    public init(name: String, type: String, contents: URL? = nil, preview: Data? = nil, crop: Crop? = nil, text: String = "") {
        self.init(name: name, type: type, contents: contents, preview: preview, crop: crop, pages: text.isEmpty ? [:] : [0: text])
    }

    package init(name: String, type: String, contents: URL?, preview: Data? = nil, crop: Crop? = nil, pages: [Int: String]) {
        self.name = name
        self.type = type
        self.contents = contents
        self.preview = preview
        self.crop = crop
        self.pages = pages
    }
}

public struct Crop: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init?(x: Double, y: Double, width: Double, height: Double) {
        guard x >= 0, y >= 0, width > 0, height > 0, x + width <= 1, y + height <= 1 else { return nil }
        self.x = x
        self.y = y
        self.width = width
        self.height = height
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
    public let crop: Crop?
    public let contents: Contents

    public init(
        id: FileID,
        item: Item.ID,
        name: String,
        type: String,
        preview: Data? = nil,
        crop: Crop? = nil,
        contents: Contents
    ) {
        self.id = id
        self.item = item
        self.name = name
        self.type = type
        self.preview = preview
        self.crop = crop
        self.contents = contents
    }
}

public enum LibraryError: Error, Equatable {
    case newerFormat
    case unknownItem(Item.ID)
    case corrupt(Item.ID)
    case notAFile(URL)
    case unknownFile(FileID)
}

extension Item {
    static func noteText(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0 != "\u{FEFF}" }))
    }
}
