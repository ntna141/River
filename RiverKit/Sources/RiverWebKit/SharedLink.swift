import Foundation
import UniformTypeIdentifiers

public struct SharedLink: Sendable {
    public let url: URL
    public let page: ExtractedPage?

    init?(_ url: URL, page: ExtractedPage? = nil) {
        guard url.isWebURL else { return nil }
        self.url = url
        self.page = SocialPost(url) == nil ? page : nil
    }

    init?(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed, encodingInvalidCharacters: false), url.isWebURL {
            self.init(url)
            return
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue),
              let url = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
                .compactMap(\.url).first(where: \.isWebURL)
        else { return nil }
        self.init(url)
    }

    init?(results: [String: Any]) {
        guard let string = results["url"] as? String, let url = URL(string: string) else { return nil }
        if let json = results["page"] as? String,
           let page = try? JSONDecoder().decode(ExtractedPage.self, from: Data(json.utf8)),
           page.url == url, !page.markdown.isEmpty || page.mimeType != nil || !page.previewURLs.isEmpty {
            self.init(url, page: page)
        } else {
            self.init(url)
        }
    }

    private init?(item: NSSecureCoding) {
        if let plist = item as? [String: Any],
           let results = plist[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any] {
            self.init(results: results)
        } else if let url = item as? URL {
            self.init(url)
        } else if let text = item as? String {
            self.init(text: text)
        } else if let text = item as? NSAttributedString {
            self.init(text: text.string)
        } else if let data = item as? Data, let text = String(data: data, encoding: .utf8) {
            self.init(text: text)
        } else {
            return nil
        }
    }

    public func document() async throws -> WebDocument {
        try Task.checkCancellation()
        let capture = WebCapture()
        let document: WebDocument
        if let page {
            document = try await capture.download(page)
        } else {
            document = try await capture.capture(url)
            if !document.hasContent {
                document.removeTemporaryFiles()
                return try await capture.linkPreview(url)
            }
        }
        guard document.hasContent else { throw URLError(.cannotLoadFromNetwork) }
        return document
    }

    public nonisolated(nonsending) static func read(_ items: [NSExtensionItem], includeText: Bool = true) async -> SharedLink? {
        let providers = items.flatMap { $0.attachments ?? [] }
        let types: [UTType] = includeText ? [.propertyList, .url, .plainText, .text] : [.propertyList, .url]
        for type in types {
            for provider in providers where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                guard !Task.isCancelled else { return nil }
                let link: SharedLink? = await withCheckedContinuation { continuation in
                    provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { value, _ in
                        continuation.resume(returning: value.flatMap(SharedLink.init(item:)))
                    }
                }
                if let link { return link }
            }
        }
        guard includeText else { return nil }
        return items.lazy.compactMap { $0.attributedContentText.flatMap { SharedLink(text: $0.string) } }.first
    }
}
