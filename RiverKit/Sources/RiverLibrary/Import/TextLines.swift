import Foundation

package struct TextLines {
    package init() {}

    package static func clean(_ raw: String) -> String {
        var writer = TextLines()
        for line in raw.replacingOccurrences(of: "\u{FFFC}", with: "\n").components(separatedBy: .newlines) {
            writer.line(line)
        }
        return writer.finish()
    }

    private var lines: [String] = []
    package var current = ""

    package mutating func line(_ text: String) {
        flush()
        current = normalize(text)
        flush()
    }

    package mutating func finish() -> String {
        flush()
        return lines.joined(separator: "\n")
    }

    package mutating func flush() {
        let text = normalize(current)
        current = ""
        guard !text.isEmpty, text != lines.last else { return }
        lines.append(text)
    }

    package func normalize(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{FFFC}", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }
}
