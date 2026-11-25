import Foundation
import GRDB

enum Tags {
    static func normalised(_ tag: String) -> String {
        let visible = tag.unicodeScalars.filter { $0.properties.generalCategory != .control && $0 != "\u{FEFF}" }
        return String(String.UnicodeScalarView(visible))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .precomposedStringWithCanonicalMapping
    }

    static func set(_ db: Database, _ id: Item.ID, _ tags: Set<String>) throws {
        let current = try db.cachedStatement(sql: "SELECT tag FROM item_tags WHERE item_id = ?")
        guard Set(try String.fetchAll(current, arguments: [id.rawValue])) != tags else { return }
        let clear = try db.cachedStatement(sql: "DELETE FROM item_tags WHERE item_id = ?")
        try clear.execute(arguments: [id.rawValue])
        let insert = try db.cachedStatement(sql: "INSERT INTO item_tags (item_id, tag) VALUES (?, ?)")
        for tag in tags {
            try insert.execute(arguments: [id.rawValue, tag])
        }
    }

    static func counts(_ db: Database) throws -> [TagCount] {
        let statement = try db.cachedStatement(
            sql: "SELECT tag, count(*) AS uses FROM item_tags GROUP BY tag ORDER BY uses DESC, tag"
        )
        return try Row.fetchAll(statement).map { TagCount(tag: $0["tag"], count: $0["uses"]) }
    }
}
