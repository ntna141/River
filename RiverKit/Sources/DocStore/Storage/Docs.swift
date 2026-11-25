import Foundation
import GRDB

enum Docs {
    static let alwaysCompactBelow = 1024

    static func exists(_ db: Database, _ id: DocID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM docs WHERE id = ?")
        return try Int.fetchOne(statement, arguments: [id]) != nil
    }

    static func insert(_ db: Database, _ id: DocID, snapshot: Data) throws {
        let statement = try db.cachedStatement(sql: "INSERT INTO docs (id, snapshot) VALUES (?, ?)")
        try statement.execute(arguments: [id, snapshot])
    }

    static func data(_ db: Database, _ id: DocID) throws -> Data? {
        let snapshot = try db.cachedStatement(sql: "SELECT snapshot FROM docs WHERE id = ?")
        guard var data = try Data.fetchOne(snapshot, arguments: [id]) else { return nil }
        let edits = try db.cachedStatement(sql: "SELECT bytes FROM edits WHERE doc_id = ? ORDER BY seq")
        for edit in try Data.fetchAll(edits, arguments: [id]) {
            data.append(edit)
        }
        return data
    }

    static func append(_ db: Database, _ id: DocID, _ edit: Data) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO edits (doc_id, seq, bytes)
                VALUES (?, (SELECT coalesce(max(seq), 0) + 1 FROM edits WHERE doc_id = ?), ?)
                """
        )
        try statement.execute(arguments: [id, id, edit])
    }

    static func sizes(_ db: Database, _ id: DocID) throws -> (snapshot: Int, pending: Int) {
        let statement = try db.cachedStatement(
            sql: """
                SELECT length(snapshot), (SELECT coalesce(sum(length(bytes)), 0) FROM edits WHERE doc_id = docs.id)
                FROM docs WHERE id = ?
                """
        )
        let row = try Row.fetchOne(statement, arguments: [id])!
        return (row[0], row[1])
    }

    static func compact(_ db: Database, _ id: DocID, snapshot: Data) throws {
        let update = try db.cachedStatement(sql: "UPDATE docs SET snapshot = ? WHERE id = ?")
        try update.execute(arguments: [snapshot, id])
        let clear = try db.cachedStatement(sql: "DELETE FROM edits WHERE doc_id = ?")
        try clear.execute(arguments: [id])
    }

    static func delete(_ db: Database, _ id: DocID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "DELETE FROM docs WHERE id = ?")
        try statement.execute(arguments: [id])
        return db.changesCount > 0
    }
}
