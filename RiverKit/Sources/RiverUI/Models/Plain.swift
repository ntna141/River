import Foundation

public enum Plain {
    public static func text(_ markdown: String) -> String {
        markdown.split(separator: "\n", omittingEmptySubsequences: true).compactMap { rawLine -> String? in
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("![") || line.hasPrefix("```") || line.allSatisfy({ "-*_=".contains($0) }) {
                return nil
            }
            if line.hasPrefix("|") {
                if line.allSatisfy({ "|-: ".contains($0) }) {
                    return nil
                }
                line = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "  ")
            }
            line = String(line.drop { $0 == "#" || $0 == ">" || $0 == " " })
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line.removeFirst(2)
                if let box = line.prefixMatch(of: /\[([ xX])\](?: |$)/) {
                    line = (box.1 == " " ? "☐ " : "☑ ") + line[box.range.upperBound...]
                }
            }
            guard !line.isEmpty else { return nil }
            let needsMarkdown = line.utf8.contains { byte in
                switch byte {
                case 42, 60, 91, 92, 95, 96, 126: true
                default: false
                }
            }
            guard needsMarkdown else { return line }
            let shown = (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                .map { String($0.characters) } ?? line
            return shown.isEmpty ? nil : shown
        }
        .joined(separator: " ")
    }
}
