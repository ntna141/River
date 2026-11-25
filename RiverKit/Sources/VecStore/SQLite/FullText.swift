import GRDB

enum FullText {
    static func create(_ db: Database, namespaceID: Int64, columnCount: Int) throws {
        try db.execute(sql: Tables.fullText(namespaceID: namespaceID, columnCount: columnCount))
    }

    static func drop(_ db: Database, namespaceID: Int64) throws {
        try db.execute(sql: "DROP TABLE IF EXISTS \(Tables.fullTextName(namespaceID: namespaceID))")
    }

    static func replace(_ db: Database, namespaceID: Int64, documentID: Int64, texts: [String?]) throws {
        let table = Tables.fullTextName(namespaceID: namespaceID)
        try db.execute(sql: "DELETE FROM \(table) WHERE rowid = ?", arguments: [documentID])
        let columns = texts.indices.map { "c\($0)" }.joined(separator: ", ")
        let placeholders = texts.map { _ in "?" }.joined(separator: ", ")
        try db.execute(
            sql: "INSERT INTO \(table) (rowid, \(columns)) VALUES (?, \(placeholders))",
            arguments: StatementArguments([documentID.databaseValue] + texts.map { $0?.databaseValue ?? .null })
        )
    }

    static func remove(_ db: Database, namespaceID: Int64, documentID: Int64) throws {
        let table = Tables.fullTextName(namespaceID: namespaceID)
        try db.execute(sql: "DELETE FROM \(table) WHERE rowid = ?", arguments: [documentID])
    }

    static func removeMissing(_ db: Database, namespaceID: Int64) throws {
        let table = Tables.fullTextName(namespaceID: namespaceID)
        guard try db.tableExists(table) else { return }
        try db.execute(
            sql: "DELETE FROM \(table) WHERE rowid NOT IN (SELECT id FROM documents WHERE namespace_id = ?)",
            arguments: [namespaceID]
        )
    }

    static func rebuild(_ db: Database, namespaceID: Int64, names: [String]) throws {
        try drop(db, namespaceID: namespaceID)
        guard !names.isEmpty else { return }
        try create(db, namespaceID: namespaceID, columnCount: names.count)
        let table = Tables.fullTextName(namespaceID: namespaceID)
        let columns = names.indices.map { "c\($0)" }.joined(separator: ", ")
        let values = names
            .map { _ in "(SELECT value FROM attributes WHERE document_id = documents.id AND name = ? AND typeof(value) = 'text')" }
            .joined(separator: ", ")
        try db.execute(
            sql: """
                INSERT INTO \(table) (rowid, \(columns))
                SELECT id, \(values) FROM documents
                WHERE namespace_id = ? AND deleted_at IS NULL
                """,
            arguments: StatementArguments(names.map(\.databaseValue) + [namespaceID.databaseValue])
        )
    }

    static func search(_ db: Database, namespaceID: Int64, query: String, within documentIDs: [Int64]? = nil, limit: Int) throws -> [Int64] {
        guard let pattern = FTS5Pattern(matchingAnyTokenIn: query) else { return [] }
        let table = Tables.fullTextName(namespaceID: namespaceID)
        guard let documentIDs else {
            return try Int64.fetchAll(
                db,
                sql: "SELECT rowid FROM \(table) WHERE \(table) MATCH ? ORDER BY rank LIMIT ?",
                arguments: [pattern, limit]
            )
        }
        let ids = "[" + documentIDs.map(String.init).joined(separator: ",") + "]"
        return try Int64.fetchAll(
            db,
            sql: """
                SELECT rowid FROM \(table)
                WHERE \(table) MATCH ? AND rowid IN (SELECT value FROM json_each(?))
                ORDER BY rank LIMIT ?
                """,
            arguments: [pattern, ids, limit]
        )
    }
}
