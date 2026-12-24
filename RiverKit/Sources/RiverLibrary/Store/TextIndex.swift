import Foundation
import GRDB

enum TextIndex {
    static func terms(_ query: String) -> [String] {
        let words = query.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { "\"\($0)\"" }
        guard let last = words.last else { return [] }
        return words.dropLast() + [last + "*"]
    }

    static func uncommon(_ db: Database, _ terms: [String]) throws -> [String] {
        let items = try Int.fetchOne(try db.cachedStatement(sql: "SELECT count(*) FROM items"))!
        let holders = try db.cachedStatement(
            sql: """
                SELECT count(*) FROM (
                    SELECT rowid FROM search WHERE search MATCH :term
                    UNION
                    SELECT items.row FROM file_search JOIN file_text ON file_text.row = file_search.rowid
                    JOIN files ON files.id = file_text.file_id JOIN items ON items.id = files.item_id
                    WHERE file_search MATCH :term
                )
                """
        )
        return try terms.filter { try Int.fetchOne(holders, arguments: ["term": $0])! <= max(items / 4, 3) }
    }

    static func atLeastHalf(of terms: [String]) -> String {
        func groups(from start: Int, of size: Int) -> [[String]] {
            if size == 0 { return [[]] }
            guard terms.count - start >= size else { return [] }
            return groups(from: start + 1, of: size - 1).map { [terms[start]] + $0 } + groups(from: start + 1, of: size)
        }
        return groups(from: 0, of: (terms.count + 1) / 2).map { "(" + $0.joined(separator: " AND ") + ")" }.joined(separator: " OR ")
    }

    static func matches(
        _ db: Database, _ terms: [String], everyWord: Bool, inFiles: Bool, tagged tag: String?, kind: Item.Kind? = nil,
        origin: String? = nil, limit: Int
    ) throws -> [(item: Item.ID, snippet: String)] {
        guard limit > 0, !terms.isEmpty else { return [] }
        let pattern = everyWord ? terms.joined(separator: " AND ") : atLeastHalf(of: Array(terms.prefix(8)))
        let index = inFiles ? "file_search" : "search"
        let snippetColumn = inFiles ? "-1" : "CASE WHEN items.ocr IS NULL THEN -1 ELSE 0 END"
        let rows = inFiles
            ? """
                file_search JOIN file_text ON file_text.row = file_search.rowid
                JOIN files ON files.id = file_text.file_id JOIN items ON items.id = files.item_id
                """
            : "search JOIN items ON items.row = search.rowid"
        var filter = "\(index) MATCH :pattern AND items.trashed IS NULL"
        var arguments: [String: (any DatabaseValueConvertible)?] = ["pattern": pattern, "limit": limit]
        if let tag {
            filter += " AND items.id IN (SELECT item_id FROM item_tags WHERE tag_id = (SELECT id FROM tags WHERE name = :tag) AND kind != 2)"
            arguments["tag"] = tag
        }
        if let origin {
            filter += " AND items.origin = :origin"
            arguments["origin"] = origin
        }
        if let kind {
            filter += " AND items.kind = :kind"
            arguments["kind"] = kind.rawValue
        }
        let statement = try db.cachedStatement(
            sql: """
                SELECT items.id AS id, snippet(\(index), \(snippetColumn), '', '', '…', 16) AS snippet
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
