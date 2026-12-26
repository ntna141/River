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
        _ db: Database, _ terms: [String], everyWord: Bool, inFiles: Bool, filter: ItemFilter, limit: Int
    ) throws -> [(item: Item.ID, snippet: String, page: FilePage?)] {
        guard limit > 0, !terms.isEmpty else { return [] }
        let pattern = everyWord ? terms.joined(separator: " AND ") : atLeastHalf(of: Array(terms.prefix(8)))
        let index = inFiles ? "file_search" : "search"
        let rows = inFiles
            ? """
                file_search JOIN file_text ON file_text.row = file_search.rowid
                JOIN files ON files.id = file_text.file_id JOIN items ON items.id = files.item_id
                """
            : "search JOIN items ON items.row = search.rowid"
        let details = inFiles
            ? "-1 AS shown, file_text.file_id AS file, file_text.page AS page"
            : "CASE WHEN items.ocr IS NULL THEN -1 ELSE 0 END AS shown"
        let long = terms.filter { inFiles && $0.count { $0.isLetter || $0.isNumber } > 3 }
        let all = Set(terms).sorted().joined(separator: " OR ")
        var arguments: [String: (any DatabaseValueConvertible)?] = [
            "pattern": pattern, "limit": limit, "all": all, "long": long.isEmpty ? all : Set(long).sorted().joined(separator: " OR "),
        ]
        let conditions = ["\(index) MATCH :pattern", "items.trashed IS NULL"] + filter.conditions(&arguments)
        let snippet = { (words: String) in
            "(SELECT snippet(\(index), found.shown, '', '', '…', 16) FROM \(index) WHERE \(index) MATCH :\(words) AND rowid = found.place)"
        }
        let statement = try db.cachedStatement(
            sql: """
                WITH matched AS MATERIALIZED (
                    SELECT items.id AS id, items.created AS created, \(index).rowid AS place, \(index).rank AS score, \(details)
                    FROM \(rows)
                    WHERE \(conditions.joined(separator: " AND "))
                ), found AS MATERIALIZED (
                    SELECT *, min(score) AS best FROM matched GROUP BY id ORDER BY best, created DESC LIMIT :limit
                )
                SELECT *, coalesce(\(snippet("long")), \(snippet("all")), '') AS snippet
                FROM found ORDER BY best, created DESC
                """
        )
        return try Row.fetchAll(statement, arguments: StatementArguments(arguments))
            .map { row in
                let page = inFiles ? FilePage(file: FileID(rawValue: row["file"]), page: row["page"]) : nil
                return (Item.ID(rawValue: row["id"]), row["snippet"], page)
            }
    }
}
