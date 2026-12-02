import Foundation
import GRDB

struct StoredTag: Equatable {
    let id: String
    let name: String
    let created: Int64
}

enum Tags {
    static func normalised(_ tag: String) -> String {
        let visible = tag.unicodeScalars.filter { $0.properties.generalCategory != .control && $0 != "\u{FEFF}" }
        return String(String.UnicodeScalarView(visible))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .precomposedStringWithCanonicalMapping
    }

    static func origin(link: String?, app: String?) -> String? {
        if let url = link.flatMap(URL.init(string:)), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
           var host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty {
            if host.hasPrefix("www.") {
                host.removeFirst(4)
            }
            return normalised(host)
        }
        return app.map(normalised).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func created(_ db: Database) throws -> [String] {
        let statement = try db.cachedStatement(sql: "SELECT name FROM tags ORDER BY created DESC, name")
        return try String.fetchAll(statement)
    }

    static func id(_ db: Database, named name: String) throws -> String? {
        let statement = try db.cachedStatement(sql: "SELECT id FROM tags WHERE name = ?")
        return try String.fetchOne(statement, arguments: [name])
    }

    static func tag(_ db: Database, _ id: String) throws -> StoredTag? {
        let statement = try db.cachedStatement(sql: "SELECT id, name, created FROM tags WHERE id = ?")
        return try Row.fetchOne(statement, arguments: [id]).map {
            StoredTag(id: $0["id"], name: $0["name"], created: $0["created"])
        }
    }

    static func create(_ db: Database, _ name: String, at date: Date) throws -> (id: String, created: Bool) {
        if let id = try id(db, named: name) {
            return (id, false)
        }
        let id = UUID().uuidString.lowercased()
        try insert(db, StoredTag(id: id, name: name, created: date.milliseconds))
        return (id, true)
    }

    static func insert(_ db: Database, _ tag: StoredTag) throws {
        let statement = try db.cachedStatement(sql: "INSERT INTO tags (id, name, created) VALUES (?, ?, ?)")
        try statement.execute(arguments: [tag.id, tag.name, tag.created])
    }

    @discardableResult
    static func update(_ db: Database, _ id: String, name: String, created: Int64? = nil) throws -> Bool {
        if let created {
            let statement = try db.cachedStatement(sql: "UPDATE tags SET name = ?, created = ? WHERE id = ?")
            try statement.execute(arguments: [name, created, id])
        } else {
            let statement = try db.cachedStatement(sql: "UPDATE tags SET name = ? WHERE id = ?")
            try statement.execute(arguments: [name, id])
        }
        return db.changesCount > 0
    }

    @discardableResult
    static func delete(_ db: Database, _ id: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "DELETE FROM tags WHERE id = ?")
        try statement.execute(arguments: [id])
        return db.changesCount > 0
    }

    static func items(_ db: Database, tagged id: String) throws -> [Item.ID] {
        let statement = try db.cachedStatement(sql: "SELECT item_id FROM item_tags WHERE tag_id = ?")
        return try String.fetchAll(statement, arguments: [id]).map(Item.ID.init(rawValue:))
    }

    @discardableResult
    static func link(_ db: Database, _ item: Item.ID, _ tag: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "INSERT OR IGNORE INTO item_tags (item_id, tag_id) VALUES (?, ?)")
        try statement.execute(arguments: [item.rawValue, tag])
        return db.changesCount > 0
    }

    static func linkExists(_ db: Database, _ item: Item.ID, _ tag: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM item_tags WHERE item_id = ? AND tag_id = ?")
        return try Int.fetchOne(statement, arguments: [item.rawValue, tag]) != nil
    }

    @discardableResult
    static func unlink(_ db: Database, _ item: Item.ID, _ tag: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "DELETE FROM item_tags WHERE item_id = ? AND tag_id = ?")
        try statement.execute(arguments: [item.rawValue, tag])
        return db.changesCount > 0
    }
}
