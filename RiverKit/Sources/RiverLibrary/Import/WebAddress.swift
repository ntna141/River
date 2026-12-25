public import Foundation

public enum WebAddress {
    public static func url(from typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.contains(where: \.isWhitespace) {
            guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
            return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).lazy.compactMap(\.url).first(where: isPage)
        }
        guard let url = URL(string: text.contains("://") ? text : "https://\(text)"), isPage(url) else { return nil }
        return url
    }

    private static func isPage(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", let host = url.host() else { return false }
        return url.user == nil && url.password == nil
            && host.contains(".") && !host.hasPrefix(".") && !host.hasSuffix(".") && !host.contains("..")
    }
}
