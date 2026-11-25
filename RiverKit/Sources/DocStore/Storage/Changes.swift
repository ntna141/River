import Foundation
import GRDB

enum Changes {
    static func record(_ db: Database, _ doc: DocID, _ kind: DocChange.Kind) throws {
        if kind == .deleted {
            let clear = try db.cachedStatement(sql: "DELETE FROM changes WHERE doc_id = ?")
            try clear.execute(arguments: [doc])
        }
        let insert = try db.cachedStatement(
            sql: "INSERT OR REPLACE INTO changes (doc_id, kind, from_sync) VALUES (?, ?, 0)"
        )
        try insert.execute(arguments: [doc, kind])
    }

    static func after(_ db: Database, _ number: Int64) throws -> [DocChange] {
        let statement = try db.cachedStatement(
            sql: "SELECT number, doc_id, kind, from_sync FROM changes WHERE number > ? ORDER BY number"
        )
        return try Row.fetchAll(statement, arguments: [number]).map { row in
            DocChange(number: row["number"], doc: row["doc_id"], kind: row["kind"], fromSync: row["from_sync"])
        }
    }
}
