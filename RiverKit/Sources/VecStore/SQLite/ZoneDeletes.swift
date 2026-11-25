import GRDB

enum ZoneDeletes {
    static func add(_ db: Database, _ name: String) throws {
        let statement = try db.cachedStatement(sql: "INSERT OR IGNORE INTO zone_deletes (name) VALUES (?)")
        try statement.execute(arguments: [name])
    }

    static func remove(_ db: Database, _ name: String) throws {
        let statement = try db.cachedStatement(sql: "DELETE FROM zone_deletes WHERE name = ?")
        try statement.execute(arguments: [name])
    }

    static func removeAll(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM zone_deletes")
    }

    static func contains(_ db: Database, _ name: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM zone_deletes WHERE name = ?")
        return try Int.fetchOne(statement, arguments: [name]) != nil
    }

    static func all(_ db: Database) throws -> [String] {
        let statement = try db.cachedStatement(sql: "SELECT name FROM zone_deletes")
        return try String.fetchAll(statement)
    }
}
