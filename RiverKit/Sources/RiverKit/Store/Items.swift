import Foundation
import GRDB

enum Items {
    private static let columns = """
        id, created, link, text,
        (SELECT json_group_array(tag) FROM item_tags WHERE item_id = items.id) AS tags
        """

    static func insert(_ db: Database, _ id: Item.ID, snapshot: Data) throws {
        let statement = try db.cachedStatement(sql: "INSERT INTO items (id, snapshot) VALUES (?, ?)")
        try statement.execute(arguments: [id.rawValue, snapshot])
    }

    static func update(_ db: Database, _ item: Item, at now: Date) throws {
        let statement = try db.cachedStatement(
            sql: """
                UPDATE items SET created = :created, link = :link, text = :text,
                    modified = CASE WHEN text IS NOT :text OR modified = 0 THEN :now ELSE modified END,
                    embedded_model = CASE WHEN text IS NOT :text THEN NULL ELSE embedded_model END
                WHERE id = :id AND (created IS NOT :created OR link IS NOT :link OR text IS NOT :text OR modified = 0)
                """
        )
        try statement.execute(arguments: [
            "id": item.id.rawValue, "created": item.createdAt.milliseconds, "link": item.source?.link,
            "text": item.text, "now": now.milliseconds,
        ])
        try Tags.set(db, item.id, item.tags)
    }

    static func state(_ db: Database, _ id: Item.ID) throws -> (text: String, version: Data)? {
        let statement = try db.cachedStatement(
            sql: "SELECT text, version FROM items JOIN item_state ON item_id = id WHERE id = ?"
        )
        return try Row.fetchOne(statement, arguments: [id.rawValue]).map { ($0["text"], $0["version"]) }
    }

    static func hasText(_ db: Database, _ id: Item.ID, _ text: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM items WHERE id = ? AND text = ?")
        return try Int.fetchOne(statement, arguments: [id.rawValue, text]) != nil
    }

    static func setEmbedded(_ db: Database, _ id: Item.ID, model: String) throws {
        let statement = try db.cachedStatement(sql: "UPDATE items SET embedded_model = ? WHERE id = ?")
        try statement.execute(arguments: [model, id.rawValue])
    }

    static func needingVectors(
        _ db: Database, model: String, unchangedSince cutoff: Date, limit: Int
    ) throws -> [(id: Item.ID, text: String)] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT id, text FROM items WHERE embedded_model IS NOT ? AND modified <= ?
                ORDER BY modified DESC LIMIT ?
                """
        )
        return try Row.fetchAll(statement, arguments: [model, cutoff.milliseconds, limit]).map {
            (Item.ID(rawValue: $0["id"]), $0["text"])
        }
    }

    static func earliestChangeNeedingVectors(_ db: Database, model: String, after cutoff: Date) throws -> Date? {
        let statement = try db.cachedStatement(
            sql: "SELECT min(modified) FROM items WHERE embedded_model IS NOT ? AND modified > ?"
        )
        return try Int64.fetchOne(statement, arguments: [model, cutoff.milliseconds]).map(Date.init(milliseconds:))
    }

    static func exists(_ db: Database, _ id: Item.ID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM items WHERE id = ?")
        return try Int.fetchOne(statement, arguments: [id.rawValue]) != nil
    }

    static func get(_ db: Database, _ id: Item.ID) throws -> Item? {
        let statement = try db.cachedStatement(sql: "SELECT \(columns) FROM items WHERE id = ?")
        return try Row.fetchOne(statement, arguments: [id.rawValue]).map(item)
    }

    static func list(_ db: Database, before: Item?, limit: Int, tagged tag: String?) throws -> [Item] {
        var conditions: [String] = []
        var arguments: [String: (any DatabaseValueConvertible)?] = ["limit": limit]
        if let tag {
            conditions.append("EXISTS (SELECT 1 FROM item_tags WHERE item_id = items.id AND tag = :tag)")
            arguments["tag"] = tag
        }
        if let before {
            conditions.append("(created, id) < (:created, :id)")
            arguments["created"] = before.createdAt.milliseconds
            arguments["id"] = before.id.rawValue
        }
        let filter = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
        let statement = try db.cachedStatement(
            sql: "SELECT \(columns) FROM items \(filter) ORDER BY created DESC, id DESC LIMIT :limit"
        )
        return try Row.fetchAll(statement, arguments: StatementArguments(arguments)).map(item)
    }

    static func data(_ db: Database, _ id: Item.ID) throws -> (snapshot: Data, edits: [Data])? {
        let stored = try db.cachedStatement(sql: "SELECT snapshot FROM items WHERE id = ?")
        guard let snapshot = try Data.fetchOne(stored, arguments: [id.rawValue]) else { return nil }
        let edits = try db.cachedStatement(sql: "SELECT bytes FROM edits WHERE item_id = ? ORDER BY seq")
        return (snapshot, try Data.fetchAll(edits, arguments: [id.rawValue]))
    }

    static func append(_ db: Database, _ id: Item.ID, _ edit: Data) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO edits (item_id, seq, bytes)
                VALUES (?, (SELECT coalesce(max(seq), 0) + 1 FROM edits WHERE item_id = ?), ?)
                """
        )
        try statement.execute(arguments: [id.rawValue, id.rawValue, edit])
    }

    static func compact(_ db: Database, _ id: Item.ID, snapshot: Data) throws {
        let update = try db.cachedStatement(sql: "UPDATE items SET snapshot = ? WHERE id = ?")
        try update.execute(arguments: [snapshot, id.rawValue])
        let clear = try db.cachedStatement(sql: "DELETE FROM edits WHERE item_id = ?")
        try clear.execute(arguments: [id.rawValue])
    }

    static func delete(_ db: Database, _ id: Item.ID) throws {
        let statement = try db.cachedStatement(sql: "DELETE FROM items WHERE id = ?")
        try statement.execute(arguments: [id.rawValue])
    }

    private static func item(_ row: Row) throws -> Item {
        let tags: String = row["tags"]
        return Item(
            id: Item.ID(rawValue: row["id"]), createdAt: Date(milliseconds: row["created"]),
            text: row["text"], tags: Set(try JSONDecoder().decode([String].self, from: Data(tags.utf8))),
            source: Item.Source(link: row["link"])
        )
    }
}
