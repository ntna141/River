import Foundation
import GRDB

enum SyncState {
    static func load(_ db: Database) throws -> Data? {
        let statement = try db.cachedStatement(sql: "SELECT data FROM sync_state WHERE id = 1")
        return try Data.fetchOne(statement)
    }

    static func save(_ db: Database, _ data: Data) throws {
        let statement = try db.cachedStatement(
            sql: "INSERT INTO sync_state (id, data) VALUES (1, ?) ON CONFLICT (id) DO UPDATE SET data = excluded.data"
        )
        try statement.execute(arguments: [data])
    }

    static func user(_ db: Database) throws -> String? {
        let statement = try db.cachedStatement(sql: "SELECT user FROM sync_state WHERE id = 1")
        return try String.fetchOne(statement)
    }

    static func saveUser(_ db: Database, _ user: String) throws {
        let statement = try db.cachedStatement(
            sql: "INSERT INTO sync_state (id, user) VALUES (1, ?) ON CONFLICT (id) DO UPDATE SET user = excluded.user"
        )
        try statement.execute(arguments: [user])
    }
}
