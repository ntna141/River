import Foundation
import GRDB

struct StoredFile: Equatable {
    let id: FileID
    let item: Item.ID
    let name: String
    let type: String
    let size: Int64?
    let crop: Crop?
    let version: Int64
}

enum FileState {
    static func file(_ db: Database, _ id: FileID) throws -> StoredFile? {
        let statement = try db.cachedStatement(
            sql: """
                SELECT id, item_id, name, type, size, crop_x, crop_y, crop_width, crop_height, version
                FROM files WHERE id = ?
                """
        )
        return try Row.fetchOne(statement, arguments: [id.rawValue]).map {
            StoredFile(
                id: FileID(rawValue: $0["id"]), item: Item.ID(rawValue: $0["item_id"]), name: $0["name"], type: $0["type"],
                size: $0["size"], crop: Files.crop($0), version: $0["version"]
            )
        }
    }

    static func cloud(_ db: Database, _ id: FileID) throws -> Data? {
        let statement = try db.cachedStatement(sql: "SELECT cloud FROM files WHERE id = ?")
        return try Data?.fetchOne(statement, arguments: [id.rawValue]) ?? nil
    }

    static func needsUpload(_ db: Database, _ id: FileID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM files WHERE id = ? AND uploaded IS NOT version")
        return try Int.fetchOne(statement, arguments: [id.rawValue]) != nil
    }

    static func needingUpload(_ db: Database) throws -> [FileID] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT files.id FROM files JOIN item_state ON item_state.item_id = files.item_id
                WHERE files.uploaded IS NOT files.version AND item_state.cloud IS NOT NULL
                """
        )
        return try String.fetchAll(statement).map(FileID.init(rawValue:))
    }

    static func needingUpload(_ db: Database, item: Item.ID) throws -> [FileID] {
        let statement = try db.cachedStatement(sql: "SELECT id FROM files WHERE item_id = ? AND uploaded IS NOT version")
        return try String.fetchAll(statement, arguments: [item.rawValue]).map(FileID.init(rawValue:))
    }

    static func confirm(_ db: Database, _ id: FileID, uploaded version: Int64, cloud: Data) throws {
        let statement = try db.cachedStatement(sql: "UPDATE files SET uploaded = ?, cloud = ? WHERE id = ?")
        try statement.execute(arguments: [version, cloud, id.rawValue])
    }

    static func setCloud(_ db: Database, _ id: FileID, _ cloud: Data) throws {
        let statement = try db.cachedStatement(sql: "UPDATE files SET cloud = ? WHERE id = ?")
        try statement.execute(arguments: [cloud, id.rawValue])
    }

    static func applyRemote(_ db: Database, _ id: FileID, name: String, type: String, crop: Crop?, cloud: Data) throws {
        let statement = try db.cachedStatement(
            sql: """
                UPDATE files SET name = :name, type = :type, crop_x = :x, crop_y = :y, crop_width = :width,
                    crop_height = :height, uploaded = version, cloud = :cloud
                WHERE id = :id
                """
        )
        try statement.execute(arguments: [
            "id": id.rawValue, "name": name, "type": type, "x": crop?.x, "y": crop?.y, "width": crop?.width,
            "height": crop?.height, "cloud": cloud,
        ])
    }

    static func forgetCloud(_ db: Database, uploadAgain: Bool) throws {
        try db.execute(
            sql: "UPDATE files SET cloud = NULL, uploaded = CASE WHEN ? THEN NULL ELSE version END",
            arguments: [uploadAgain]
        )
        try db.execute(sql: "DELETE FROM waiting_files")
    }
}

enum FileDeletes {
    static func add(_ db: Database, _ id: FileID) throws {
        let statement = try db.cachedStatement(sql: "INSERT OR IGNORE INTO file_deletes (file_id) VALUES (?)")
        try statement.execute(arguments: [id.rawValue])
    }

    static func remove(_ db: Database, _ id: FileID) throws {
        let statement = try db.cachedStatement(sql: "DELETE FROM file_deletes WHERE file_id = ?")
        try statement.execute(arguments: [id.rawValue])
    }

    static func removeAll(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM file_deletes")
    }

    static func contains(_ db: Database, _ id: FileID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM file_deletes WHERE file_id = ?")
        return try Int.fetchOne(statement, arguments: [id.rawValue]) != nil
    }

    static func all(_ db: Database) throws -> [FileID] {
        try String.fetchAll(db, sql: "SELECT file_id FROM file_deletes").map(FileID.init(rawValue:))
    }
}

enum WaitingFiles {
    static func add(_ db: Database, _ file: Records.RemoteFile, size: Int64, cloud: Data) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT OR REPLACE INTO waiting_files
                    (id, item_id, name, type, size, crop_x, crop_y, crop_width, crop_height, cloud)
                VALUES (:id, :item, :name, :type, :size, :x, :y, :width, :height, :cloud)
                """
        )
        try statement.execute(arguments: [
            "id": file.id.rawValue, "item": file.item.rawValue, "name": file.name, "type": file.type, "size": size,
            "x": file.crop?.x, "y": file.crop?.y, "width": file.crop?.width, "height": file.crop?.height, "cloud": cloud,
        ])
    }

    static func contains(_ db: Database, _ id: FileID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM waiting_files WHERE id = ?")
        return try Int.fetchOne(statement, arguments: [id.rawValue]) != nil
    }

    @discardableResult
    static func remove(_ db: Database, _ id: FileID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "DELETE FROM waiting_files WHERE id = ?")
        try statement.execute(arguments: [id.rawValue])
        return db.changesCount > 0
    }

    static func attach(_ db: Database, to item: Item.ID) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT OR IGNORE INTO files
                    (id, item_id, name, type, size, crop_x, crop_y, crop_width, crop_height, version, uploaded, cloud)
                SELECT id, item_id, name, type, size, crop_x, crop_y, crop_width, crop_height, 1, 1, cloud
                FROM waiting_files WHERE item_id = ?
                """
        )
        try statement.execute(arguments: [item.rawValue])
        try db.execute(sql: "DELETE FROM waiting_files WHERE item_id = ?", arguments: [item.rawValue])
    }
}
