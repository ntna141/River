import Foundation
import GRDB

enum Derived {
    static func put(_ db: Database, doc: DocID, key: String, payload: Data) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO derived (doc_id, key, payload) VALUES (?, ?, ?)
                ON CONFLICT (doc_id, key) DO UPDATE SET payload = excluded.payload
                """
        )
        try statement.execute(arguments: [doc, key, payload])
    }

    static func of(_ db: Database, doc: DocID) throws -> [String: Data] {
        let statement = try db.cachedStatement(sql: "SELECT key, payload FROM derived WHERE doc_id = ?")
        var result: [String: Data] = [:]
        for row in try Row.fetchAll(statement, arguments: [doc]) {
            result[row["key"]] = row["payload"]
        }
        return result
    }

    static func remove(_ db: Database, doc: DocID, key: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "DELETE FROM derived WHERE doc_id = ? AND key = ?")
        try statement.execute(arguments: [doc, key])
        return db.changesCount > 0
    }
}
