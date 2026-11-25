import GRDB

struct AttributeRow: Equatable, FetchableRecord {
    let name: String
    let value: DatabaseValue
    let modifiedAt: Int64

    init(name: String, value: DatabaseValue, modifiedAt: Int64) {
        self.name = name
        self.value = value
        self.modifiedAt = modifiedAt
    }

    init(row: Row) throws {
        name = row["name"]
        value = row["value"]
        modifiedAt = row["modified_at"]
    }
}

enum Attributes {
    static func upsert(_ db: Database, documentID: Int64, name: String, value: DatabaseValue, modifiedAt: Int64) throws -> Bool {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO attributes (document_id, name, value, modified_at) VALUES (?, ?, ?, ?)
                ON CONFLICT (document_id, name) DO UPDATE
                SET value = excluded.value, modified_at = excluded.modified_at
                WHERE excluded.modified_at > attributes.modified_at
                   OR (excluded.modified_at = attributes.modified_at
                       AND excluded.value IS NOT NULL
                       AND (attributes.value IS NULL OR excluded.value > attributes.value))
                """
        )
        try statement.execute(arguments: [documentID, name, value, modifiedAt])
        return db.changesCount > 0
    }

    static func get(_ db: Database, documentID: Int64, name: String) throws -> AttributeRow? {
        let statement = try db.cachedStatement(
            sql: "SELECT name, value, modified_at FROM attributes WHERE document_id = ? AND name = ?"
        )
        return try AttributeRow.fetchOne(statement, arguments: [documentID, name])
    }

    static func all(_ db: Database, documentID: Int64) throws -> [AttributeRow] {
        let statement = try db.cachedStatement(
            sql: "SELECT name, value, modified_at FROM attributes WHERE document_id = ? ORDER BY name"
        )
        return try AttributeRow.fetchAll(statement, arguments: [documentID])
    }

    static func latest(_ db: Database, documentID: Int64) throws -> Int64? {
        let statement = try db.cachedStatement(
            sql: "SELECT max(modified_at) FROM attributes WHERE document_id = ?"
        )
        return try Int64.fetchOne(statement, arguments: [documentID])
    }

    static func values(_ db: Database, namespaceID: Int64, name: String) throws -> [(documentID: Int64, value: DatabaseValue)] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT attributes.document_id, attributes.value FROM attributes
                JOIN documents ON documents.id = attributes.document_id
                WHERE documents.namespace_id = ? AND documents.deleted_at IS NULL AND attributes.name = ?
                """
        )
        return try Row.fetchAll(statement, arguments: [namespaceID, name]).map { row in
            (documentID: row["document_id"], value: row["value"])
        }
    }

    static func holders(_ db: Database, namespaceID: Int64, name: String) throws -> [(documentID: Int64, externalID: String)] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT documents.id, documents.external_id FROM attributes
                JOIN documents ON documents.id = attributes.document_id
                WHERE documents.namespace_id = ? AND attributes.name = ? AND attributes.value IS NOT NULL
                """
        )
        return try Row.fetchAll(statement, arguments: [namespaceID, name]).map { ($0[0], $0[1]) }
    }
}
