public struct GridCard: Identifiable, Equatable, Sendable {
    public typealias ID = String

    public let id: ID
    public let title: String
    public let excerpt: String
    public let image: String?
    public let isTall: Bool
    public let tags: [String]
    public let topics: [String]
    public let appID: String?
    public let hasLink: Bool
    public let isSnippet: Bool
    public let isPinned: Bool
    public let format: String?

    public var hasPreview: Bool { image != nil }

    public init(
        id: ID, title: String, excerpt: String, image: String?, isTall: Bool, tags: [String], topics: [String],
        appID: String?, hasLink: Bool, isSnippet: Bool, isPinned: Bool, format: String? = nil
    ) {
        self.id = id
        self.title = title
        self.excerpt = excerpt
        self.image = image
        self.isTall = isTall
        self.tags = tags
        self.topics = topics
        self.appID = appID
        self.hasLink = hasLink
        self.isSnippet = isSnippet
        self.isPinned = isPinned
        self.format = format
    }

    var spokenName: String {
        var parts = [title]
        if !excerpt.isEmpty, excerpt != title {
            parts.append(String(excerpt.prefix(120)))
        }
        if let format {
            parts.append(format)
        } else if let kind = hasLink ? "Link" : hasPreview ? "Image" : nil, kind != title {
            parts.append(kind)
        }
        if isPinned {
            parts.append("Pinned")
        }
        if !topics.isEmpty {
            parts.append("Tagged " + topics.joined(separator: ", "))
        }
        return parts.joined(separator: ", ")
    }

    public static func ordered(_ tags: [String], picked: String?, keepingLeading: Bool = false) -> [String] {
        let start = keepingLeading ? 1 : 0
        guard let picked, let index = tags.firstIndex(of: picked), index > start else { return tags }
        var ordered = tags
        ordered.remove(at: index)
        ordered.insert(picked, at: start)
        return ordered
    }
}
