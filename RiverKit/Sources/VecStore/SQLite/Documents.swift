import Foundation
import GRDB

struct DocumentRow: Equatable, Decodable, FetchableRecord {
    let id: Int64
    let namespaceID: Int64
    let externalID: String
    let deletedAt: Int64?

    enum CodingKeys: String, CodingKey {
        case id
        case namespaceID = "namespace_id"
        case externalID = "external_id"
        case deletedAt = "deleted_at"
    }
}

enum Documents {
    static func insert(_ db: Database, namespaceID: Int64, externalID: String) throws -> Int64 {
        let statement = try db.cachedStatement(
            sql: "INSERT INTO documents (namespace_id, external_id) VALUES (?, ?)"
        )
        try statement.execute(arguments: [namespaceID, externalID])
        return db.lastInsertedRowID
    }

    static func find(_ db: Database, namespaceID: Int64, externalID: String) throws -> DocumentRow? {
        let statement = try db.cachedStatement(
            sql: """
                SELECT id, namespace_id, external_id, deleted_at FROM documents
                WHERE namespace_id = ? AND external_id = ?
                """
        )
        return try DocumentRow.fetchOne(statement, arguments: [namespaceID, externalID])
    }

    static func findOrInsert(_ db: Database, namespaceID: Int64, externalID: String) throws -> Int64 {
        if let existing = try find(db, namespaceID: namespaceID, externalID: externalID) {
            return existing.id
        }
        return try insert(db, namespaceID: namespaceID, externalID: externalID)
    }

    static func get(_ db: Database, id: Int64) throws -> DocumentRow? {
        let statement = try db.cachedStatement(
            sql: "SELECT id, namespace_id, external_id, deleted_at FROM documents WHERE id = ?"
        )
        return try DocumentRow.fetchOne(statement, arguments: [id])
    }

    static func setDeleted(_ db: Database, id: Int64, at millis: Int64?) throws {
        let statement = try db.cachedStatement(sql: "UPDATE documents SET deleted_at = ? WHERE id = ?")
        try statement.execute(arguments: [millis, id])
    }

    static func live(_ db: Database, namespaceID: Int64, limit: Int) throws -> [Int64] {
        let statement = try db.cachedStatement(
            sql: "SELECT id FROM documents WHERE namespace_id = ? AND deleted_at IS NULL ORDER BY id LIMIT ?"
        )
        return try Int64.fetchAll(statement, arguments: [namespaceID, limit])
    }

    static func markPending(_ db: Database, id: Int64, at millis: Int64) throws {
        let statement = try db.cachedStatement(
            sql: "UPDATE documents SET pending_at = max(coalesce(pending_at, 0), ?) WHERE id = ?"
        )
        try statement.execute(arguments: [millis, id])
    }

    static func pending(_ db: Database) throws -> [(namespace: String, externalID: String)] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT namespaces.name, documents.external_id FROM documents
                JOIN namespaces ON namespaces.id = documents.namespace_id
                WHERE documents.pending_at IS NOT NULL
                """
        )
        return try Row.fetchAll(statement).map { ($0[0], $0[1]) }
    }

    static func isPending(_ db: Database, id: Int64) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT pending_at IS NOT NULL FROM documents WHERE id = ?")
        return try Bool.fetchOne(statement, arguments: [id]) ?? false
    }

    static func externalIDs(_ db: Database, namespaceID: Int64) throws -> [String] {
        let statement = try db.cachedStatement(sql: "SELECT external_id FROM documents WHERE namespace_id = ?")
        return try String.fetchAll(statement, arguments: [namespaceID])
    }

    static func deleteSynced(_ db: Database, namespaceID: Int64) throws {
        let statement = try db.cachedStatement(
            sql: """
                DELETE FROM documents
                WHERE namespace_id = ? AND NOT (pending_at IS NOT NULL AND system_fields IS NULL)
                """
        )
        try statement.execute(arguments: [namespaceID])
    }

    static func count(_ db: Database, namespaceID: Int64) throws -> Int {
        let statement = try db.cachedStatement(sql: "SELECT count(*) FROM documents WHERE namespace_id = ?")
        return try Int.fetchOne(statement, arguments: [namespaceID]) ?? 0
    }

    static func forgetSync(_ db: Database) throws {
        let statement = try db.cachedStatement(
            sql: "UPDATE documents SET pending_at = NULL, system_fields = NULL WHERE pending_at IS NOT NULL OR system_fields IS NOT NULL"
        )
        try statement.execute()
    }

    static func resetSync(_ db: Database, namespaceID: Int64) throws {
        let statement = try db.cachedStatement(
            sql: "UPDATE documents SET system_fields = NULL, pending_at = coalesce(pending_at, 0) WHERE namespace_id = ?"
        )
        try statement.execute(arguments: [namespaceID])
    }

    static func systemFields(_ db: Database, id: Int64) throws -> Data? {
        let statement = try db.cachedStatement(sql: "SELECT system_fields FROM documents WHERE id = ?")
        return try Data.fetchOne(statement, arguments: [id])
    }

    static func setSystemFields(_ db: Database, id: Int64, _ data: Data?) throws {
        let statement = try db.cachedStatement(sql: "UPDATE documents SET system_fields = ? WHERE id = ?")
        try statement.execute(arguments: [data, id])
    }

    static func confirmSent(_ db: Database, id: Int64, sentAt: Int64, systemFields: Data) throws {
        let statement = try db.cachedStatement(
            sql: """
                UPDATE documents SET system_fields = ?,
                    pending_at = CASE WHEN pending_at <= ? THEN NULL ELSE pending_at END
                WHERE id = ?
                """
        )
        try statement.execute(arguments: [systemFields, sentAt, id])
    }
}
