#if os(macOS)
import Foundation

struct CLIEdit {
    let text: String
    let isLoose: Bool

    init(_ note: String, replacing old: String, with new: String, everywhere: Bool) throws {
        let exact = note.ranges(of: old)
        if !exact.isEmpty {
            try Self.check(exact.count, everywhere)
            text = note.replacing(old, with: new)
            isLoose = false
            return
        }
        let (loose, wanted, replacement) = (LooseText(note), LooseText(old), LooseText(new))
        let matches = loose.matches(of: wanted)
        guard !matches.isEmpty else {
            if old.contains(ReadableText.chartMark) {
                throw CLIFailure.failed("Chart code is shortened to [chart] when shown. Leave the chart out of --old, or read it with river show --raw.")
            }
            throw CLIFailure.failed("The note does not contain that text. Captured text cannot be edited.")
        }
        try Self.check(matches.count, everywhere)
        var changed = note
        for start in matches.reversed() {
            let limit = min(wanted.count, replacement.count)
            var prefix = 0
            while prefix < limit, wanted.characters[prefix] == replacement.characters[prefix] { prefix += 1 }
            while loose.isSplit(at: start + prefix) || replacement.isSplit(at: prefix) { prefix -= 1 }
            var suffix = 0
            while suffix < limit - prefix,
                  wanted.characters[wanted.count - 1 - suffix] == replacement.characters[replacement.count - 1 - suffix] { suffix += 1 }
            while loose.isSplit(at: start + wanted.count - suffix) || replacement.isSplit(at: replacement.count - suffix) { suffix -= 1 }
            changed.replaceSubrange(
                loose.range(start + prefix, start + wanted.count - suffix, in: note),
                with: new[replacement.range(prefix, replacement.count - suffix, in: new)]
            )
        }
        text = changed
        isLoose = true
    }

    private static func check(_ matches: Int, _ everywhere: Bool) throws {
        guard matches == 1 || everywhere else {
            throw CLIFailure.failed(
                "That text appears \(matches) times. Include more of the text around it, or add --all to replace every match."
            )
        }
    }
}

struct LooseText {
    private(set) var characters: [Character] = []
    private var sources: [Range<String.Index>] = []

    var count: Int { characters.count }

    private static let same: [Character: Character] = [
        "‘": "'", "’": "'", "‚": "'", "‛": "'", "“": "\"", "”": "\"", "„": "\"", "‟": "\"",
        "‐": "-", "‑": "-", "‒": "-", "–": "-", "—": "-", "―": "-", "−": "-", "\t": " ",
    ]
    private static let hidden: Set<Character> = ["\u{200B}", "\u{200D}", "\u{2060}", "\u{00AD}", "\u{FEFF}"]

    init(_ text: String) {
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            let character = text[index]
            if character == "\n" || character == "\r" || character == "\r\n" {
                dropTrailingSpaces()
                add("\n", index..<next)
            } else if let plain = Self.same[character] {
                add(plain, index..<next)
            } else if character.isASCII {
                add(character, index..<next)
            } else if !Self.hidden.contains(character) {
                for part in String(character).precomposedStringWithCompatibilityMapping {
                    add(Self.same[part] ?? part, index..<next)
                }
            }
            index = next
        }
        dropTrailingSpaces()
    }

    func matches(of wanted: LooseText) -> [Int] {
        guard let first = wanted.characters.first, count >= wanted.count else { return [] }
        var found: [Int] = []
        var start = 0
        while start <= count - wanted.count {
            if characters[start] == first, !isSplit(at: start), !isSplit(at: start + wanted.count),
               characters[start..<start + wanted.count].elementsEqual(wanted.characters) {
                found.append(start)
                start += wanted.count
            } else {
                start += 1
            }
        }
        return found
    }

    func isSplit(at position: Int) -> Bool {
        position > 0 && position < count && sources[position] == sources[position - 1]
    }

    func range(_ from: Int, _ to: Int, in text: String) -> Range<String.Index> {
        if from < to { return sources[from].lowerBound..<sources[to - 1].upperBound }
        let place = from > 0 ? sources[from - 1].upperBound : sources.first?.lowerBound ?? text.startIndex
        return place..<place
    }

    private mutating func add(_ character: Character, _ source: Range<String.Index>) {
        characters.append(character)
        sources.append(source)
    }

    private mutating func dropTrailingSpaces() {
        while characters.last == " " {
            characters.removeLast()
            sources.removeLast()
        }
    }
}
#endif
