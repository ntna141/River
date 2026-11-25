import Foundation
import GRDB

enum Files {
    static func insert(
        _ db: Database, _ id: FileID, item: Item.ID, name: String, type: String, size: Int64?, preview: Data?
    ) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO files (id, item_id, name, type, size, preview)
                VALUES (:id, :item, :name, :type, :size, :preview)
                """
        )
        try statement.execute(arguments: [
            "id": id.rawValue, "item": item.rawValue, "name": name, "type": type, "size": size, "preview": preview,
        ])
    }

    static func of(_ db: Database, item: Item.ID, location: (FileID) -> URL) throws -> [FileInfo] {
        let statement = try db.cachedStatement(
            sql: "SELECT id, name, type, size, preview FROM files WHERE item_id = ? ORDER BY rowid"
        )
        return try Row.fetchAll(statement, arguments: [item.rawValue]).map { row in
            let id = FileID(rawValue: row["id"])
            let size: Int64? = row["size"]
            return FileInfo(
                id: id, item: item, name: row["name"], type: row["type"], preview: row["preview"],
                contents: size.map { .local(location(id), size: $0) } ?? .previewOnly
            )
        }
    }

    static func stored(_ db: Database) throws -> [FileID] {
        let statement = try db.cachedStatement(sql: "SELECT id FROM files WHERE size IS NOT NULL")
        return try String.fetchAll(statement).map(FileID.init(rawValue:))
    }

    static func stored(_ db: Database, item: Item.ID) throws -> [FileID] {
        let statement = try db.cachedStatement(sql: "SELECT id FROM files WHERE item_id = ? AND size IS NOT NULL")
        return try String.fetchAll(statement, arguments: [item.rawValue]).map(FileID.init(rawValue:))
    }

    static func delete(_ db: Database, _ id: FileID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "DELETE FROM files WHERE id = ?")
        try statement.execute(arguments: [id.rawValue])
        return db.changesCount > 0
    }
}
