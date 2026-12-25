import Foundation

public struct FileMatch: Equatable, Sendable {
    public let page: Int
    let query: String

    init(page: Int, query: String) {
        self.page = page
        self.query = query
    }

    func ranges(in text: String) -> [NSRange] {
        let folded = text.folding(options: .diacriticInsensitive, locale: nil)
        let shown = folded.utf16.count == text.utf16.count ? folded : text
        let words = query.folding(options: .diacriticInsensitive, locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !words.isEmpty else { return [] }
        let phrase = Self.find([words.joined(separator: "[^\\p{L}\\p{N}]+")], in: shown)
        guard phrase.isEmpty else { return phrase }
        let long = words.filter { $0.count > 3 }
        return Self.find(long.isEmpty ? words : long, in: shown)
    }

    private static func find(_ patterns: [String], in text: String) -> [NSRange] {
        let pattern = "(?<![\\p{L}\\p{N}])(?:\(patterns.joined(separator: "|")))"
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return expression.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)).map(\.range)
    }
}
