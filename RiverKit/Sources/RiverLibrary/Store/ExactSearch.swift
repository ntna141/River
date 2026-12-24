import Foundation
import GRDB

enum ExactSearch {
    private static let around = 80

    static func matches(
        _ db: Database, _ phrase: String, filter: ItemFilter, limit: Int
    ) throws -> (hits: [SearchHit], total: Int) {
        guard limit > 0, !phrase.isEmpty else { return ([], 0) }
        var arguments: [String: (any DatabaseValueConvertible)?] = [:]
        let conditions = (["items.trashed IS NULL"] + filter.conditions(&arguments)).joined(separator: " AND ")
        let items = try db.cachedStatement(
            sql: "SELECT id, text, window_title, link FROM items WHERE \(conditions) ORDER BY created DESC, id DESC"
        )
        let captured = try db.cachedStatement(
            sql: """
                SELECT file_id, page, file_text.text AS text FROM files JOIN file_text ON file_text.file_id = files.id
                WHERE files.item_id = ? ORDER BY files.rowid, page
                """
        )
        var hits: [SearchHit] = []
        var total = 0
        let rows = try Row.fetchCursor(items, arguments: StatementArguments(arguments))
        while let row = try rows.next() {
            let id = Item.ID(rawValue: row["id"])
            var found = match(phrase, in: row["text"]).map { (snippet: $0.snippet, place: MatchPlace.note($0.offset)) }
                ?? match(phrase, in: row["window_title"]).map { ($0.snippet, .title) }
                ?? match(phrase, in: row["link"]).map { ($0.snippet, .link) }
            if found == nil {
                let pages = try Row.fetchCursor(captured, arguments: [id.rawValue])
                while found == nil, let page = try pages.next() {
                    found = match(phrase, in: page["text"]).map {
                        ($0.snippet, .captured(FileID(rawValue: page["file_id"]), page: page["page"], $0.offset))
                    }
                }
            }
            guard let found else { continue }
            total += 1
            if hits.count < limit, let item = try Items.get(db, id) {
                hits.append(SearchHit(item: item, snippet: found.snippet, place: found.place))
            }
        }
        return (hits, total)
    }

    private static func match(_ phrase: String, in text: String?) -> (snippet: String, offset: Int)? {
        guard let text, let match = text.range(of: phrase, options: .caseInsensitive) else { return nil }
        let from = text.index(match.lowerBound, offsetBy: -around, limitedBy: text.startIndex) ?? text.startIndex
        let to = text.index(match.upperBound, offsetBy: around, limitedBy: text.endIndex) ?? text.endIndex
        let snippet = (from > text.startIndex ? "…" : "") + text[from..<to] + (to < text.endIndex ? "…" : "")
        return (snippet, match.lowerBound.utf16Offset(in: text))
    }
}
