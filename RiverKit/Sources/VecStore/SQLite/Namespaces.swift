import GRDB

struct NamespaceRow: Equatable, Decodable, FetchableRecord {
    let id: Int64
    let name: String
    let schema: String
}

enum Namespaces {
    static func insert(_ db: Database, name: String, schema: String) throws -> Int64 {
        let statement = try db.cachedStatement(sql: "INSERT INTO namespaces (name, schema) VALUES (?, ?)")
        try statement.execute(arguments: [name, schema])
        return db.lastInsertedRowID
    }

    static func named(_ db: Database, _ name: String) throws -> NamespaceRow? {
        let statement = try db.cachedStatement(sql: "SELECT id, name, schema FROM namespaces WHERE name = ?")
        return try NamespaceRow.fetchOne(statement, arguments: [name])
    }

    static func schema(_ db: Database, id: Int64) throws -> String? {
        let statement = try db.cachedStatement(sql: "SELECT schema FROM namespaces WHERE id = ?")
        return try String.fetchOne(statement, arguments: [id])
    }

    static func all(_ db: Database) throws -> [NamespaceRow] {
        let statement = try db.cachedStatement(sql: "SELECT id, name, schema FROM namespaces ORDER BY name")
        return try NamespaceRow.fetchAll(statement)
    }

    static func updateSchema(_ db: Database, namespaceID: Int64, schema: String) throws {
        let statement = try db.cachedStatement(sql: "UPDATE namespaces SET schema = ? WHERE id = ?")
        try statement.execute(arguments: [schema, namespaceID])
    }

    static func delete(_ db: Database, id: Int64) throws {
        try db.execute(sql: "DROP TABLE IF EXISTS \(Tables.fullTextName(namespaceID: id))")
        try Vectors.clear(db, namespaceID: id)
        let statement = try db.cachedStatement(sql: "DELETE FROM namespaces WHERE id = ?")
        try statement.execute(arguments: [id])
    }

    static func documentCount(_ db: Database, namespaceID: Int64) throws -> Int {
        let statement = try db.cachedStatement(
            sql: "SELECT count(*) FROM documents WHERE namespace_id = ? AND deleted_at IS NULL"
        )
        return try Int.fetchOne(statement, arguments: [namespaceID]) ?? 0
    }
}
