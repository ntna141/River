import Foundation
import GRDB

enum TextIndex {
    static func pattern(_ query: String) -> String? {
        let words = query.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { "\"\($0)\"" }
        guard let last = words.last else { return nil }
        return (words.dropLast() + [last + "*"]).joined(separator: " OR ")
    }

    static func matches(
        _ db: Database, _ query: String, tagged tag: String?, limit: Int
    ) throws -> [(item: Item.ID, snippet: String)] {
        guard limit > 0, let pattern = pattern(query) else { return [] }
        var filter = "search MATCH :pattern"
        var arguments: [String: (any DatabaseValueConvertible)?] = ["pattern": pattern, "limit": limit]
        if let tag {
            filter += " AND items.id IN (SELECT item_id FROM item_tags WHERE tag = :tag)"
            arguments["tag"] = tag
        }
        let statement = try db.cachedStatement(
            sql: """
                SELECT items.id AS id, snippet(search, 0, '', '', '…', 16) AS snippet
                FROM search JOIN items ON items.row = search.rowid
                WHERE \(filter) ORDER BY search.rank, items.created DESC LIMIT :limit
                """
        )
        return try Row.fetchAll(statement, arguments: StatementArguments(arguments)).map {
            (Item.ID(rawValue: $0["id"]), $0["snippet"])
        }
    }
}
