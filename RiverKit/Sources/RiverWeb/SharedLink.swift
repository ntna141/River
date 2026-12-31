import Foundation
import UniformTypeIdentifiers

public struct SharedLink: Sendable {
    public let url: URL
    public let page: ExtractedPage?
    public let notes: String

    init?(_ url: URL, page: ExtractedPage? = nil, notes: String = "") {
        guard url.isWebURL else { return nil }
        self.url = url
        self.page = SocialPost(url) == nil ? page : nil
        self.notes = notes
    }

    init?(text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed, encodingInvalidCharacters: false), url.isWebURL {
            self.init(url)
            return
        }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue),
              let match = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
                .first(where: { $0.url?.isWebURL == true }),
              let url = match.url
        else { return nil }
        self.init(url, notes: Self.surroundingNotes(in: text, removing: match.range))
    }

    private static func surroundingNotes(in text: String, removing range: NSRange) -> String {
        guard let swiftRange = Range(range, in: text) else { return "" }
        var remainder = text
        remainder.removeSubrange(swiftRange)
        let lines = remainder
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                String(line)
                    .replacing(#/[ \t]{2,}/#, with: " ")
                    .replacing(#/[ \t]+([.,;!?])/#) { String($0.output.1) }
                    .trimmingCharacters(in: .whitespaces)
            }
        let collapsed = lines.joined(separator: "\n")
            .replacing(#/\n{3,}/#, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacing(#/^[—–\-:]+\s*/#, with: "")
            .replacing(#/\s*[—–\-:]+$/#, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.contains(where: { $0.isLetter || $0.isNumber }) else { return "" }
        return collapsed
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
