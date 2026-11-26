import Foundation
import GRDB

enum TextIndex {
    static func pattern(_ query: String, everyWord: Bool) -> String? {
        let words = query.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { "\"\($0)\"" }
        guard let last = words.last, everyWord || words.count > 1 else { return nil }
        return (words.dropLast() + [last + "*"]).joined(separator: everyWord ? " AND " : " OR ")
    }

    static func matches(
        _ db: Database, _ query: String, everyWord: Bool, inFiles: Bool, tagged tag: String?, limit: Int
    ) throws -> [(item: Item.ID, snippet: String)] {
        guard limit > 0, let pattern = pattern(query, everyWord: everyWord) else { return [] }
        let index = inFiles ? "file_search" : "search"
        let rows = inFiles
            ? """
                file_search JOIN file_text ON file_text.row = file_search.rowid
                JOIN files ON files.id = file_text.file_id JOIN items ON items.id = files.item_id
                """
            : "search JOIN items ON items.row = search.rowid"
        var filter = "\(index) MATCH :pattern"
        var arguments: [String: (any DatabaseValueConvertible)?] = ["pattern": pattern, "limit": limit]
        if let tag {
            filter += " AND items.id IN (SELECT item_id FROM item_tags WHERE tag = :tag)"
            arguments["tag"] = tag
        }
        let statement = try db.cachedStatement(
            sql: """
                SELECT items.id AS id, snippet(\(index), -1, '', '', '…', 16) AS snippet
                FROM \(rows)
                WHERE \(filter) ORDER BY \(index).rank, items.created DESC LIMIT :limit
                """
        )
        var seen: Set<Item.ID> = []
        return try Row.fetchAll(statement, arguments: StatementArguments(arguments))
            .map { (Item.ID(rawValue: $0["id"]), $0["snippet"]) }
            .filter { seen.insert($0.0).inserted }
    }
}
