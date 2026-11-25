import Foundation
import GRDB

enum Files {
    static func insert(
        _ db: Database, _ id: FileID, doc: DocID, name: String, type: String, size: Int64?, preview: Data?
    ) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO files (id, doc_id, name, type, size, preview)
                VALUES (:id, :doc, :name, :type, :size, :preview)
                """
        )
        try statement.execute(arguments: [
            "id": id, "doc": doc, "name": name, "type": type, "size": size, "preview": preview,
        ])
    }

    static func of(_ db: Database, doc: DocID, in directory: URL) throws -> [FileInfo] {
        let statement = try db.cachedStatement(
            sql: "SELECT id, doc_id, name, type, size, preview FROM files WHERE doc_id = ? ORDER BY rowid"
        )
        return try Row.fetchAll(statement, arguments: [doc]).map { row in
            let id: FileID = row["id"]
            let size: Int64? = row["size"]
            return FileInfo(
                id: id, doc: row["doc_id"], name: row["name"], type: row["type"], preview: row["preview"],
                contents: size.map { .local(directory.appendingPathComponent(id.rawValue), size: $0) } ?? .none
            )
        }
    }

    static func doc(_ db: Database, _ id: FileID) throws -> DocID? {
        let statement = try db.cachedStatement(sql: "SELECT doc_id FROM files WHERE id = ?")
        return try DocID.fetchOne(statement, arguments: [id])
    }

    static func stored(_ db: Database, doc: DocID? = nil) throws -> [FileID] {
        let statement = try db.cachedStatement(
            sql: "SELECT id FROM files WHERE size IS NOT NULL AND (:doc IS NULL OR doc_id = :doc)"
        )
        return try FileID.fetchAll(statement, arguments: ["doc": doc])
    }

    static func delete(_ db: Database, _ id: FileID) throws {
        let statement = try db.cachedStatement(sql: "DELETE FROM files WHERE id = ?")
        try statement.execute(arguments: [id])
    }
}
