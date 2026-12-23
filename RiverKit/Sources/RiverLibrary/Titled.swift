import Foundation

public struct Titled: Equatable, Sendable {
    public var title: String
    public var body: String

    public init(title: String, body: String) {
        self.title = title
        self.body = body
    }

    public init(_ text: String) {
        let lines = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = lines.first, first == "#" || first.hasPrefix("# ") else {
            self.init(title: "", body: text)
            return
        }
        let rest = lines.count > 1 ? lines[1] : ""
        self.init(title: String(first.dropFirst(2)), body: String(rest.hasPrefix("\n") ? rest.dropFirst() : rest))
    }

    public var text: String {
        let line = title.split(whereSeparator: \.isNewline).joined(separator: " ")
        if line.isEmpty, body != "#", !body.hasPrefix("# "), !body.hasPrefix("#\n") {
            return body
        }
        return body.isEmpty ? "# \(line)" : "# \(line)\n\n\(body)"
    }

    private static let genericTitles: Set<String> = [
        "conversation", "your home timeline", "home", "untitled", "new tab", "document", "page", "post", "article",
        "search", "explore", "notifications", "messages", "login", "sign in", "log in",
    ]

    private static let titleSeparators = [" | ", " · ", " — ", " – ", " :: ", " / ", " - "]

    public static func cleanTitle(_ raw: String) -> String {
        var value = raw
            .replacing(#/https?://\S+/#, with: "")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !value.isEmpty else { return "" }
        for _ in 0..<2 {
            var stripped = false
            for separator in titleSeparators {
                guard let range = value.range(of: separator, options: .backwards) else { continue }
                let left = value[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let right = value[range.upperBound...].trimmingCharacters(in: .whitespaces)
                guard !left.isEmpty, !right.isEmpty else { continue }
                let rightWords = right.split(whereSeparator: \.isWhitespace).count
                let maxSuffixWords = separator == " - " ? 2 : 4
                if rightWords <= maxSuffixWords, left.count >= right.count || rightWords <= 2 {
                    value = left
                    stripped = true
                    break
                }
            }
            if !stripped { break }
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func isGenericTitle(_ title: String) -> Bool {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty || genericTitles.contains(normalized)
    }

    public static func embeddingTitle(text: String, windowTitle: String?, origin: String? = nil) -> String? {
        let heading = cleanTitle(Titled(text).title)
        let window = windowTitle.map(cleanTitle) ?? ""
        let goodHeading = !isGenericTitle(heading)
        let goodWindow = !isGenericTitle(window)
        if goodHeading, goodWindow {
            let lowerHeading = heading.lowercased()
            let lowerWindow = window.lowercased()
            if lowerWindow.contains(lowerHeading), window.count > heading.count + 4 {
                return window
            }
            return heading
        }
        if goodHeading { return heading }
        if goodWindow { return window }
        if !heading.isEmpty { return heading }
        if !window.isEmpty { return window }
        let fallback = origin?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return fallback.isEmpty ? nil : fallback
    }
}
