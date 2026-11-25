import GRDB

enum FilterIndex {
    static func replace(_ db: Database, namespaceID: Int64, documentID: Int64, name: String, values: [DatabaseValue]) throws {
        let remove = try db.cachedStatement(sql: "DELETE FROM filter_index WHERE document_id = ? AND name = ?")
        try remove.execute(arguments: [documentID, name])

        let insert = try db.cachedStatement(
            sql: "INSERT OR IGNORE INTO filter_index (namespace_id, name, value, document_id) VALUES (?, ?, ?, ?)"
        )
        for value in values where !value.isNull {
            try insert.execute(arguments: [namespaceID, name, value, documentID])
        }
    }

    static func removeDocument(_ db: Database, documentID: Int64) throws {
        let statement = try db.cachedStatement(sql: "DELETE FROM filter_index WHERE document_id = ?")
        try statement.execute(arguments: [documentID])
    }

    static func removeAttribute(_ db: Database, namespaceID: Int64, name: String) throws {
        let statement = try db.cachedStatement(sql: "DELETE FROM filter_index WHERE namespace_id = ? AND name = ?")
        try statement.execute(arguments: [namespaceID, name])
    }

    static func documents(_ db: Database, namespaceID: Int64, name: String, equalTo value: DatabaseValue, limit: Int = -1) throws -> [Int64] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT document_id FROM filter_index
                WHERE namespace_id = ? AND name = ? AND value = ?
                ORDER BY document_id LIMIT ?
                """
        )
        return try Int64.fetchAll(statement, arguments: [namespaceID, name, value, limit])
    }
}
