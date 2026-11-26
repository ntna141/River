import Foundation
import GRDB

enum ItemState {
    static func setVersion(_ db: Database, _ id: Item.ID, _ version: Data) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO item_state (item_id, version) VALUES (?, ?)
                ON CONFLICT (item_id) DO UPDATE SET version = excluded.version
                """
        )
        try statement.execute(arguments: [id.rawValue, version])
    }

    static func version(_ db: Database, _ id: Item.ID) throws -> Data? {
        let statement = try db.cachedStatement(sql: "SELECT version FROM item_state WHERE item_id = ?")
        return try Data.fetchOne(statement, arguments: [id.rawValue])
    }

    static func cloud(_ db: Database, _ id: Item.ID) throws -> Data? {
        let statement = try db.cachedStatement(sql: "SELECT cloud FROM item_state WHERE item_id = ?")
        return try Data?.fetchOne(statement, arguments: [id.rawValue]) ?? nil
    }

    static func confirm(_ db: Database, _ id: Item.ID, uploaded: Data?, cloud: Data) throws {
        let statement = try db.cachedStatement(sql: "UPDATE item_state SET uploaded = ?, cloud = ? WHERE item_id = ?")
        try statement.execute(arguments: [uploaded, cloud, id.rawValue])
    }

    static func needsUpload(_ db: Database, _ id: Item.ID) throws -> Bool {
        let statement = try db.cachedStatement(
            sql: "SELECT 1 FROM item_state WHERE item_id = ? AND uploaded IS NOT version"
        )
        return try Int.fetchOne(statement, arguments: [id.rawValue]) != nil
    }

    static func needingUpload(_ db: Database) throws -> [Item.ID] {
        let statement = try db.cachedStatement(sql: "SELECT item_id FROM item_state WHERE uploaded IS NOT version")
        return try String.fetchAll(statement).map(Item.ID.init(rawValue:))
    }

    static func uploaded(_ db: Database) throws -> [Item.ID] {
        let statement = try db.cachedStatement(sql: "SELECT item_id FROM item_state WHERE cloud IS NOT NULL")
        return try String.fetchAll(statement).map(Item.ID.init(rawValue:))
    }

    static func forgetCloud(_ db: Database, uploadAgain: Bool) throws {
        try db.execute(
            sql: "UPDATE item_state SET cloud = NULL, uploaded = CASE WHEN ? THEN NULL ELSE version END",
            arguments: [uploadAgain]
        )
    }
}

enum CloudDeletes {
    static func add(_ db: Database, _ id: Item.ID) throws {
        let statement = try db.cachedStatement(sql: "INSERT OR IGNORE INTO cloud_deletes (item_id) VALUES (?)")
        try statement.execute(arguments: [id.rawValue])
    }

    static func remove(_ db: Database, _ id: Item.ID) throws {
        let statement = try db.cachedStatement(sql: "DELETE FROM cloud_deletes WHERE item_id = ?")
        try statement.execute(arguments: [id.rawValue])
    }

    static func removeAll(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM cloud_deletes")
    }

    static func contains(_ db: Database, _ id: Item.ID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM cloud_deletes WHERE item_id = ?")
        return try Int.fetchOne(statement, arguments: [id.rawValue]) != nil
    }

    static func all(_ db: Database) throws -> [Item.ID] {
        let statement = try db.cachedStatement(sql: "SELECT item_id FROM cloud_deletes")
        return try String.fetchAll(statement).map(Item.ID.init(rawValue:))
    }
}

enum SyncState {
    static func load(_ db: Database) throws -> Data? {
        let statement = try db.cachedStatement(sql: "SELECT data FROM sync_state WHERE id = 1")
        return try Data?.fetchOne(statement) ?? nil
    }

    static func save(_ db: Database, _ data: Data?) throws {
        let statement = try db.cachedStatement(
            sql: "INSERT INTO sync_state (id, data) VALUES (1, ?) ON CONFLICT (id) DO UPDATE SET data = excluded.data"
        )
        try statement.execute(arguments: [data])
    }

    static func user(_ db: Database) throws -> String? {
        let statement = try db.cachedStatement(sql: "SELECT user FROM sync_state WHERE id = 1")
        return try String?.fetchOne(statement) ?? nil
    }

    static func saveUser(_ db: Database, _ user: String) throws {
        let statement = try db.cachedStatement(
            sql: "INSERT INTO sync_state (id, user) VALUES (1, ?) ON CONFLICT (id) DO UPDATE SET user = excluded.user"
        )
        try statement.execute(arguments: [user])
    }
}
