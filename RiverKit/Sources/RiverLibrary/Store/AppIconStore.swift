import Foundation
import GRDB

enum AppIconStore {
    static func copy(_ db: Database, from doc: ItemDoc) throws {
        guard let icon = doc.appIcon else {
            let statement = try db.cachedStatement(sql: "DELETE FROM app_icons WHERE item_id = ?")
            try statement.execute(arguments: [doc.id.rawValue])
            return
        }
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO app_icons (item_id, icon) VALUES (?, ?)
                ON CONFLICT (item_id) DO UPDATE SET icon = excluded.icon WHERE icon IS NOT excluded.icon
                """
        )
        try statement.execute(arguments: [doc.id.rawValue, icon])
    }

    static func icon(_ db: Database, of app: String) throws -> Data? {
        let statement = try db.cachedStatement(
            sql: """
                SELECT icon FROM items JOIN app_icons ON app_icons.item_id = items.id
                WHERE bundle_id = ? ORDER BY trashed IS NOT NULL, created DESC, items.id LIMIT 1
                """
        )
        return try Data.fetchOne(statement, arguments: [app])
    }

    static func missing(_ db: Database) throws -> [String] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT DISTINCT bundle_id FROM items WHERE bundle_id IS NOT NULL AND trashed IS NULL
                EXCEPT
                SELECT bundle_id FROM app_icons JOIN items ON items.id = app_icons.item_id WHERE trashed IS NULL
                """
        )
        return try String.fetchAll(statement)
    }

    static func items(_ db: Database, from app: String) throws -> [Item.ID] {
        let statement = try db.cachedStatement(
            sql: "SELECT id FROM items WHERE bundle_id = ? AND trashed IS NULL ORDER BY created DESC, id"
        )
        return try String.fetchAll(statement, arguments: [app]).map(Item.ID.init(rawValue:))
    }
}
