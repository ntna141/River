import Foundation
import RiverLibrary

public struct LibraryEntry: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case text, screen, link, file

        public var isCapture: Bool { self == .screen || self == .link || self == .file }
    }

    public struct Picture: Equatable, Sendable {
        public let file: FileID
        public let aspect: Double?

        public init(file: FileID, aspect: Double?) {
            self.file = file
            self.aspect = aspect
        }
    }

    public let id: Item.ID
    public let link: URL?
    public let from: String
    public let day: String
    public let app: String?
    public let appID: String?
    public let picture: Picture?
    public let kind: Kind
    public let title: String
    public let excerpt: String
    public let tags: [String]
    public let isSnippet: Bool
    public let topics: [String]
    public let isPinned: Bool
    public private(set) var match: FileMatch?
    public private(set) var format: String?

    public var hasPreview: Bool { kind.isCapture && picture != nil }
    public var isTall: Bool { hasPreview && (picture?.aspect ?? 1.5) < 0.8 }

    public init(
        id: Item.ID,
        link: URL?,
        from: String,
        day: String,
        app: String?,
        appID: String?,
        picture: Picture?,
        kind: Kind,
        title: String,
        excerpt: String,
        tags: [String],
        isSnippet: Bool,
        topics: [String],
        isPinned: Bool
    ) {
        self.id = id
        self.link = link
        self.from = from
        self.day = day
        self.app = app
        self.appID = appID
        self.picture = picture
        self.kind = kind
        self.title = title
        self.excerpt = excerpt
        self.tags = tags
        self.isSnippet = isSnippet
        self.topics = topics
        self.isPinned = isPinned
    }

    public init(item: Item, snippet: String, picture: Picture?, captured: String? = nil, match: FileMatch? = nil, fileName: String? = nil) {
        id = item.id
        self.match = match
        format = fileName.flatMap(Self.format(of:))
        link = item.link
        isPinned = item.isPinned
        let day = item.createdAt.formatted(
            Calendar.current.isDateInToday(item.createdAt) ? .dateTime.hour().minute() : .dateTime.day().month()
        )
        from = item.sourceName.map { "\($0)  ·  \(day)" } ?? day
        self.day = day
        if case .app(let name, let bundleID, _, _) = item.source, !name.isEmpty {
            app = name
            appID = bundleID
        } else {
            app = nil
            appID = nil
        }
        self.picture = picture
        let note = Titled(String(item.text.prefix(Item.previewLength)))
        kind = switch item.kind {
        case .note, .doc: .text
        case .link: .link
        case .file: .file
        case .picture where picture != nil: .screen
        default: note.body.isEmpty && picture != nil ? .screen : .text
        }
        isSnippet = !snippet.isEmpty

        let heading = Plain.text(note.title)
        if !heading.isEmpty {
            title = heading
        } else if case .app(_, _, let window?, _) = item.source, !window.isEmpty {
            title = window
        } else if kind == .link {
            title = item.sourceName ?? "Link"
        } else if kind == .screen {
            title = item.sourceName ?? "Screenshot"
        } else {
            title = "Untitled"
        }
        let needsText = kind == .link && picture == nil && snippet.isEmpty
        var preview = ""
        if needsText, let captured {
            preview = Plain.text(Titled(captured).body)
        }
        if preview.isEmpty {
            preview = Plain.text(snippet.isEmpty ? note.body : snippet)
        }
        if needsText, preview.isEmpty, let site = link.flatMap(Self.site(of:)), site != title {
            preview = site
        }
        if kind == .file, picture == nil, preview.isEmpty, let format {
            preview = format
        }
        excerpt = String(preview.prefix(400))

        topics = item.tags.filter { $0 != item.origin }.sorted()
        tags = (item.origin.map { [$0] } ?? []) + topics
    }

    public var site: String? {
        link.flatMap(Self.site(of:))
    }

    private static func format(of name: String) -> String? {
        let ending = (name as NSString).pathExtension
        return (1...5).contains(ending.count) ? ending.uppercased() : nil
    }

    private static func site(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }
}
