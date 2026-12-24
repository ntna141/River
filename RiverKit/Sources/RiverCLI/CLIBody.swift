#if os(macOS)
import Foundation
import RiverLibrary

struct CLIBody {
    private struct Part {
        let file: FileID?
        let page: Int
        let start: Int
        let content: ReadableText
    }

    private static let maxLead = 200
    private static let around = 80

    let text: String
    private let parts: [Part]
    private let isLong: Bool

    var isShortened: Bool { parts.contains { $0.content.isShortened } }

    init(_ item: Item, library: Library, files: [FileInfo], raw: Bool = false) async throws {
        func readable(_ text: String) -> ReadableText { raw ? ReadableText(unchanged: text) : ReadableText(text) }
        let note = readable(item.text)
        var text = note.text
        var parts = [Part(file: nil, page: 0, start: 0, content: note)]
        for file in files {
            let pages = try await library.text(of: file.id).sorted { $0.key < $1.key }
            guard pages.contains(where: { !$0.value.isEmpty }) else { continue }
            text += "\n\n--- captured text: \(CLIOutput.line(file.name)) ---"
            for page in pages {
                text += "\n"
                let content = readable(page.value)
                parts.append(Part(file: file.id, page: page.key, start: text.utf16.count, content: content))
                text += content.text
            }
        }
        self.text = text
        self.parts = parts
        isLong = text.count > CLICommand.pageLength
    }

    func index(of place: MatchPlace) -> String.Index? {
        switch place {
        case .note(let start): return index(start, in: parts[0])
        case .captured(let file, let page, let start):
            return parts.first { $0.file == file && $0.page == page }.flatMap { index(start, in: $0) }
        case .picture, .title, .link: return nil
        }
    }

    func label(at index: String.Index) -> String {
        let offset = index.utf16Offset(in: text)
        let label = parts.last { $0.start <= offset }?.file == nil ? "note" : "captured text"
        return isLong ? "\(label), --from \(position(of: index))" : label
    }

    func snippet(at index: String.Index, length: Int = 0) -> String {
        let from = text.index(index, offsetBy: -Self.around, limitedBy: text.startIndex) ?? text.startIndex
        let to = text.index(index, offsetBy: length + Self.around, limitedBy: text.endIndex) ?? text.endIndex
        return (from > text.startIndex ? "…" : "") + text[from..<to] + (to < text.endIndex ? "…" : "")
    }

    func matches(of phrase: String) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        for part in parts {
            var place = text.utf16.index(text.startIndex, offsetBy: part.start)
            let end = text.utf16.index(place, offsetBy: part.content.text.utf16.count)
            while let match = text.range(of: phrase, options: .caseInsensitive, range: place..<end) {
                found.append(match)
                place = match.upperBound
            }
        }
        return found
    }

    private func position(of index: String.Index) -> Int {
        let line = text[..<index].lastIndex(where: \.isNewline).map(text.index(after:)) ?? text.startIndex
        let position = text.distance(from: text.startIndex, to: index)
        let lead = text.distance(from: line, to: index)
        return lead <= Self.maxLead ? position - lead : position
    }

    private func index(_ start: Int, in part: Part) -> String.Index? {
        let offset = part.start + part.content.offset(ofRaw: start)
        guard let index = text.utf16.index(text.startIndex, offsetBy: offset, limitedBy: text.endIndex) else { return nil }
        return index < text.endIndex ? text.rangeOfComposedCharacterSequence(at: index).lowerBound : index
    }
}
#endif
