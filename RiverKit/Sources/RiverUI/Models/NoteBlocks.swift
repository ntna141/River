import Foundation

public struct NoteTable: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable {
        case leading, center, trailing
    }

    public let headers: [String]
    public let alignments: [Alignment]
    public let rows: [[String]]

    public init(headers: [String], alignments: [Alignment], rows: [[String]]) {
        self.headers = headers
        self.alignments = alignments
        self.rows = rows
    }
}

public struct NoteBlock: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case heading(level: Int)
        case paragraph
        case quote
        case item(marker: String, depth: Int)
        case code
        case image(file: String)
        case rule
        case table(NoteTable)
    }

    public let id: Int
    public let kind: Kind
    public let text: String

    public static func blocks(of note: String) -> [NoteBlock] {
        var blocks: [NoteBlock] = []
        var code: [Substring]?
        var indents: [Int] = []
        func add(_ kind: Kind, _ text: some StringProtocol) {
            blocks.append(NoteBlock(id: blocks.count, kind: kind, text: String(text)))
        }
        let lines = note.split(separator: "\n", omittingEmptySubsequences: false)
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let first = line.first, !first.isWhitespace, line.prefixMatch(of: /[-*+]\s|\d+[.)]\s/) == nil {
                indents = []
            }
            if trimmed.hasPrefix("```") {
                if let saved = code {
                    add(.code, saved.joined(separator: "\n"))
                    code = nil
                } else {
                    code = []
                }
            } else if code != nil {
                code?.append(line)
            } else if trimmed.isEmpty {
                index += 1
                continue
            } else if let (table, next) = parseTable(startingAt: index, in: lines) {
                let words = ([table.headers] + table.rows).joined().filter { !$0.isEmpty }.joined(separator: " ")
                add(.table(table), words)
                index = next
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
                let box = found.2 == nil ? found.3.prefixMatch(of: /\[([ xX])\]\s/) : nil
                let marker = box.map { $0.1 == " " ? "☐" : "☑" } ?? found.2.map(String.init) ?? "•"
                let indent = found.1.reduce(0) { $1 == "\t" ? ($0 / 4 + 1) * 4 : $0 + 1 }
                while let last = indents.last, last >= indent {
                    indents.removeLast()
                }
                add(.item(marker: marker, depth: indents.count), box.map { found.3[$0.range.upperBound...] } ?? found.3)
                indents.append(indent)
            } else {
                add(.paragraph, trimmed)
            }
            index += 1
        }
        if let saved = code {
            add(.code, saved.joined(separator: "\n"))
        }
        return blocks
    }

    private static func parseTable(startingAt start: Int, in lines: [Substring]) -> (NoteTable, Int)? {
        guard start + 1 < lines.count else { return nil }
        let headerLine = lines[start]
        let delimiterLine = lines[start + 1]
        guard headerLine.contains("|") || delimiterLine.contains("|") else { return nil }
        let headers = splitRow(headerLine)
        let delimiters = splitRow(delimiterLine)
        guard !headers.isEmpty, delimiters.count == headers.count else { return nil }
        var alignments: [NoteTable.Alignment] = []
        alignments.reserveCapacity(delimiters.count)
        for cell in delimiters {
            guard cell.wholeMatch(of: /:?-+:?/) != nil else { return nil }
            let left = cell.hasPrefix(":")
            let right = cell.hasSuffix(":")
            alignments.append(left && right ? .center : right ? .trailing : .leading)
        }
        var rows: [[String]] = []
        var next = start + 2
        while next < lines.count {
            let trimmed = lines[next].trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("```"), trimmed.contains("|") else { break }
            var cells = Array(splitRow(lines[next]).prefix(headers.count))
            while cells.count < headers.count {
                cells.append("")
            }
            rows.append(cells)
            next += 1
        }
        return (NoteTable(headers: headers, alignments: alignments, rows: rows), next)
    }

    private static func splitRow(_ line: Substring) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") {
            text.removeFirst()
        }
        if text.hasSuffix("|") {
            var slashes = 0
            var idx = text.index(before: text.endIndex)
            while idx > text.startIndex {
                idx = text.index(before: idx)
                if text[idx] == "\\" {
                    slashes += 1
                } else {
                    break
                }
            }
            if slashes.isMultiple(of: 2) {
                text.removeLast()
            }
        }
        var cells: [String] = []
        var current = ""
        var escaped = false
        for ch in text {
            if escaped {
                if ch == "|" {
                    current.append("|")
                } else {
                    current.append("\\")
                    current.append(ch)
                }
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped {
            current.append("\\")
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }
}
