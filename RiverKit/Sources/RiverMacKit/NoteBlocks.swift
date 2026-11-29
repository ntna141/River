import Foundation

public struct NoteBlock: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading(level: Int)
        case paragraph
        case quote
        case item(marker: String, depth: Int)
        case code
        case image(file: String)
        case rule
    }

    public let id: Int
    public let kind: Kind
    public let text: String

    public static func blocks(of note: String) -> [NoteBlock] {
        var blocks: [NoteBlock] = []
        var code: [Substring]?
        func add(_ kind: Kind, _ text: some StringProtocol) {
            blocks.append(NoteBlock(id: blocks.count, kind: kind, text: String(text)))
        }
        for line in note.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code {
                    add(.code, lines.joined(separator: "\n"))
                    code = nil
                } else {
                    code = []
                }
            } else if code != nil {
                code?.append(line)
            } else if trimmed.isEmpty {
                continue
            } else if let found = trimmed.wholeMatch(of: /(#{1,6})\s+(.*)/) {
                add(.heading(level: found.1.count), found.2)
            } else if let found = trimmed.wholeMatch(of: /(?:\[(?=.*\]\(\S+\)$))?!\[(.*?)\]\((\S+?)(?:\s+".*?")?\)(?:\]\(\S+\))?/) {
                add(.image(file: String(found.2)), found.1)
            } else if trimmed.wholeMatch(of: /-{3,}|\*{3,}|_{3,}/) != nil {
                add(.rule, "")
            } else if let found = trimmed.wholeMatch(of: />\s?(.*)/) {
                add(.quote, found.1)
            } else if let found = line.wholeMatch(of: /(\s*)(?:[-*+]|(\d+[.)]))\s+(.*)/) {
                add(.item(marker: found.2.map(String.init) ?? "•", depth: found.1.count / 2), found.3)
            } else {
                add(.paragraph, trimmed)
            }
        }
        if let lines = code {
            add(.code, lines.joined(separator: "\n"))
        }
        return blocks
    }
}
