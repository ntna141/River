import Foundation

package struct Readable {
    private struct Run {
        let readable: Range<Int>
        let original: Range<Int>
        let isReplaced: Bool
    }

    private typealias Swap = (range: Range<String.Index>, words: String)

    let text: String
    private let runs: [Run]
    private let length: Int

    init(_ original: String) {
        let swaps = Self.swaps(in: original)
        guard !swaps.isEmpty else {
            text = original
            length = original.utf16.count
            runs = length > 0 ? [Run(readable: 0..<length, original: 0..<length, isReplaced: false)] : []
            return
        }
        var text = ""
        var runs: [Run] = []
        var written = 0
        var read = 0
        func add(_ piece: Substring, as words: String, isReplaced: Bool) {
            let from = piece.utf16.count
            let to = words.utf16.count
            if isReplaced || from > 0 {
                runs.append(Run(readable: written..<written + to, original: read..<read + from, isReplaced: isReplaced))
            }
            text += words
            written += to
            read += from
        }
        var cursor = original.startIndex
        for swap in swaps {
            let before = original[cursor..<swap.range.lowerBound]
            add(before, as: String(before), isReplaced: false)
            add(original[swap.range], as: swap.words, isReplaced: true)
            cursor = swap.range.upperBound
        }
        let rest = original[cursor...]
        add(rest, as: String(rest), isReplaced: false)
        self.text = text
        self.runs = runs
        length = read
    }

    private static func swaps(in text: String) -> [Swap] {
        let drawings = drawings(in: text)
        var found: [Swap] = drawings.map { ($0, words(of: text[$0])) }
        var cursor = text.startIndex
        for drawing in drawings {
            found += markup(in: text[cursor..<drawing.lowerBound])
            cursor = drawing.upperBound
        }
        found += markup(in: text[cursor...])
        found.sort {
            $0.range.lowerBound != $1.range.lowerBound ? $0.range.lowerBound < $1.range.lowerBound : $0.range.upperBound > $1.range.upperBound
        }
        var kept: [Swap] = []
        for swap in found where swap.range.lowerBound >= kept.last?.range.upperBound ?? text.startIndex {
            kept.append(swap)
        }
        return kept
    }

    private static func markup(in text: Substring) -> [Swap] {
        var found: [Swap] = []
        if text.contains("](") {
            for match in text.matches(of: #/!\[([^\]\n]*)\]\([^)\n]*\)/#) {
                found.append((match.range, String(match.1)))
            }
            let link = #/\[((?:!\[[^\]\n]*\]\([^)\n]*\)|[^\]\n])*)\]\((?:https?:|mailto:|/|\#|\.\.?/)[^)\n]*\)/#
            for match in text.matches(of: link) {
                found.append((match.range, Readable(String(match.1)).text))
            }
        }
        if text.contains("<") {
            for match in text.matches(of: #/</?(?:br|a|sup|sub|i|b|em|strong|u|span|p|div|img)(?:\s[^>\n]*)?/?>/#) {
                found.append((match.range, match.0.hasPrefix("<br") ? " " : ""))
            }
        }
        if text.contains("--") {
            let rule = #/^[ \t]*\|?[ \t]*:?-{3,}:?[ \t]*(?:\|[ \t]*:?-{3,}:?[ \t]*)+\|?[ \t]*$/#.anchorsMatchLineEndings()
            for match in text.matches(of: rule) {
                found.append((match.range, ""))
            }
        }
        if text.contains("|") {
            found += numericTableRuns(in: text)
        }
        return found
    }

    private static func numericTableRuns(in text: Substring) -> [Swap] {
        var found: [Swap] = []
        var runStart: String.Index?
        var runEnd: String.Index?
        var count = 0
        func flush() {
            if count >= 3, let start = runStart, let end = runEnd {
                found.append((start..<end, ""))
            }
            runStart = nil
            runEnd = nil
            count = 0
        }
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let newline = text[cursor...].firstIndex(of: "\n")
            let lineEnd = newline ?? text.endIndex
            let next = newline.map { text.index(after: $0) } ?? text.endIndex
            let line = text[cursor..<lineEnd]
            if isNumericTableRow(line) {
                if runStart == nil { runStart = cursor }
                runEnd = next
                count += 1
            } else {
                flush()
            }
            cursor = next
        }
        flush()
        return found
    }

    private static func isNumericTableRow(_ line: Substring) -> Bool {
        guard line.filter({ $0 == "|" }).count >= 2 else { return false }
        let stripped = String(line.replacing(#/<[^>]*>/#, with: " "))
        let cells = stripped.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard cells.count >= 2 else { return false }
        var digits = 0
        var letters = 0
        for cell in cells {
            for scalar in cell.unicodeScalars {
                if CharacterSet.decimalDigits.contains(scalar) {
                    digits += 1
                } else if CharacterSet.letters.contains(scalar) {
                    letters += 1
                }
            }
        }
        let total = digits + letters
        return total > 0 && digits * 5 >= total * 2
    }

    func original(_ range: Range<String.Index>) -> Range<Int> {
        let from = start(range.lowerBound.utf16Offset(in: text))
        return from..<max(from, end(range.upperBound.utf16Offset(in: text)))
    }

    private func start(_ place: Int) -> Int {
        guard let run = runs.first(where: { place < $0.readable.upperBound || $0.readable.isEmpty && $0.readable.lowerBound == place })
        else { return length }
        return run.isReplaced ? run.original.lowerBound : run.original.lowerBound + place - run.readable.lowerBound
    }

    private func end(_ place: Int) -> Int {
        guard let run = runs.last(where: { $0.readable.lowerBound < place || $0.readable.isEmpty && $0.readable.lowerBound == place })
        else { return 0 }
        return run.isReplaced ? run.original.upperBound : run.original.lowerBound + place - run.readable.lowerBound
    }

    package static func drawings(in text: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        var cursor = text.startIndex
        while let open = opening(in: text, from: cursor) {
            guard let end = closing(of: open, in: text) else { break }
            found.append(open.lowerBound..<end)
            cursor = end
        }
        return found
    }

    private static func opening(in text: String, from start: String.Index, before end: String.Index? = nil) -> Range<String.Index>? {
        var cursor = start
        let end = end ?? text.endIndex
        while let found = text.range(of: "<svg", range: cursor..<end) {
            if found.upperBound < text.endIndex, text[found.upperBound].isWhitespace || text[found.upperBound] == ">" {
                return found
            }
            cursor = found.upperBound
        }
        return nil
    }

    private static func closing(of open: Range<String.Index>, in text: String) -> String.Index? {
        var depth = 1
        var cursor = open.upperBound
        while let close = text.range(of: "</svg>", range: cursor..<text.endIndex) {
            var inner = cursor
            while let nested = opening(in: text, from: inner, before: close.lowerBound) {
                depth += 1
                inner = nested.upperBound
            }
            depth -= 1
            if depth == 0 {
                return close.upperBound
            }
            cursor = close.upperBound
        }
        return nil
    }

    package static func words(of drawing: Substring) -> String {
        let tag = drawing.prefix { $0 != ">" }
        let label = tag.firstMatch(of: #/\saria-label="([^"]*)"/#).map { plain($0.1) } ?? ""
        let written = drawing.matches(of: #/<(title|desc|text)\b[^>]*>(.*?)</\1>/#.dotMatchesNewlines()).map { plain($0.2) }
        return [label, written.filter { !$0.isEmpty }.joined(separator: " ")].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func plain(_ markup: Substring) -> String {
        var text = String(markup.replacing(#/<[^>]*>/#, with: " "))
        for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", " "), ("&amp;", "&")] {
            text = text.replacing(entity, with: character)
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
