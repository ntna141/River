import Foundation

package enum MatchPlace: Equatable, Sendable {
    case note(Int)
    case captured(FileID, page: Int, Int)
    case picture(FileID)
    case title
    case link

    init?(snippet: String, item: Item, page: FilePage?, captured: String?) {
        let shown = snippet.trimmingCharacters(in: CharacterSet(charactersIn: "…"))
        guard !shown.isEmpty else { return nil }
        func start(in text: String) -> Int? {
            text.range(of: shown, options: .literal)?.lowerBound.utf16Offset(in: text)
        }
        if let page {
            guard let offset = captured.flatMap(start) else { return nil }
            self = .captured(page.file, page: page.page, offset)
        } else if let offset = start(in: item.text) {
            self = .note(offset)
        } else if case .app(_, _, let window?, _) = item.source, start(in: window) != nil {
            self = .title
        } else {
            return nil
        }
    }

    init(_ match: VectorMatch) {
        guard let page = match.filePage else {
            self = .note(match.start)
            return
        }
        self = match.isPicture ? .picture(page.file) : .captured(page.file, page: page.page, match.start)
    }
}
