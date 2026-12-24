import Foundation

public struct ExtractedPage: Codable, Sendable {
    public var url: URL
    public var title: String
    public var markdown: String
    public var images: [URL]
    public var previewURLs: [URL]
    public var summary: String?
    public var author: String?
    public var published: String?
    public var site: String?
    public var mimeType: String?

    var isDirectFile: Bool {
        mimeType == "application/pdf" || mimeType?.hasPrefix("image/") == true
    }

    var firstImage: URL? {
        (previewURLs + images).first(where: { $0.isWebURL })
    }

    public init(
        url: URL, title: String = "", markdown: String = "", images: [URL] = [], previewURLs: [URL] = [],
        summary: String? = nil, author: String? = nil, published: String? = nil, site: String? = nil, mimeType: String? = nil
    ) {
        self.url = url
        self.title = title
        self.markdown = markdown
        self.images = images
        self.previewURLs = previewURLs
        self.summary = summary
        self.author = author
        self.published = published
        self.site = site
        self.mimeType = mimeType
    }
}

extension URL {
    var isWebURL: Bool {
        guard let scheme = scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        return host()?.isEmpty == false && user == nil && password == nil
    }
}
