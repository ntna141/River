import Foundation
import GRDB

struct StoredTag: Equatable {
    let id: String
    let name: String
    let created: Int64
    let version: Int64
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
        let statement = try db.cachedStatement(sql: "SELECT id, name, created, version FROM tags WHERE id = ?")
        return try Row.fetchOne(statement, arguments: [id]).map {
            StoredTag(id: $0["id"], name: $0["name"], created: $0["created"], version: $0["version"])
        }
    }

    @discardableResult
    static func create(_ db: Database, _ name: String, at date: Date) throws -> String {
        if let id = try id(db, named: name) {
            return id
        }
        let id = UUID().uuidString.lowercased()
        let statement = try db.cachedStatement(sql: "INSERT INTO tags (id, name, created) VALUES (?, ?, ?)")
        try statement.execute(arguments: [id, name, date.milliseconds])
        return id
    }

    static func rename(_ db: Database, _ id: String, to name: String) throws {
        let statement = try db.cachedStatement(sql: "UPDATE tags SET name = ?, version = version + 1 WHERE id = ?")
        try statement.execute(arguments: [name, id])
    }

    static func delete(_ db: Database, _ id: String) throws {
        for item in try items(db, tagged: id, uploadedOnly: true) {
            try TagDeletes.add(db, Records.linkID(item: item, tag: id).recordName)
        }
        if try TagState.cloud(db, id) != nil {
            try TagDeletes.add(db, Records.tagID(id).recordName)
        }
        let statement = try db.cachedStatement(sql: "DELETE FROM tags WHERE id = ?")
        try statement.execute(arguments: [id])
    }

    static func items(_ db: Database, tagged id: String, uploadedOnly: Bool = false) throws -> [Item.ID] {
        let statement = try db.cachedStatement(
            sql: "SELECT item_id FROM item_tags WHERE tag_id = ? AND (NOT ? OR cloud IS NOT NULL)"
        )
        return try String.fetchAll(statement, arguments: [id, uploadedOnly]).map(Item.ID.init(rawValue:))
    }

    static func link(_ db: Database, _ item: Item.ID, _ tag: String) throws {
        let statement = try db.cachedStatement(sql: "INSERT OR IGNORE INTO item_tags (item_id, tag_id) VALUES (?, ?)")
        try statement.execute(arguments: [item.rawValue, tag])
        if db.changesCount > 0 {
            try TagDeletes.remove(db, Records.linkID(item: item, tag: tag).recordName)
        }
    }

    static func unlink(_ db: Database, _ item: Item.ID, _ tag: String) throws {
        if try LinkState.cloud(db, item, tag) != nil {
            try TagDeletes.add(db, Records.linkID(item: item, tag: tag).recordName)
        }
        let statement = try db.cachedStatement(sql: "DELETE FROM item_tags WHERE item_id = ? AND tag_id = ?")
        try statement.execute(arguments: [item.rawValue, tag])
    }

    static func merge(_ db: Database, _ loser: String, into winner: String) throws {
        for item in try items(db, tagged: loser) {
            try link(db, item, winner)
        }
        try delete(db, loser)
    }
}

enum TagState {
    static func cloud(_ db: Database, _ id: String) throws -> Data? {
        let statement = try db.cachedStatement(sql: "SELECT cloud FROM tags WHERE id = ?")
        return try Data?.fetchOne(statement, arguments: [id]) ?? nil
    }

    static func needsUpload(_ db: Database, _ id: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM tags WHERE id = ? AND uploaded IS NOT version")
        return try Int.fetchOne(statement, arguments: [id]) != nil
    }

    static func needingUpload(_ db: Database) throws -> [String] {
        try String.fetchAll(db.cachedStatement(sql: "SELECT id FROM tags WHERE uploaded IS NOT version"))
    }

    static func uploaded(_ db: Database) throws -> [String] {
        try String.fetchAll(db.cachedStatement(sql: "SELECT id FROM tags WHERE cloud IS NOT NULL"))
    }

    static func confirm(_ db: Database, _ id: String, uploaded version: Int64, cloud: Data) throws {
        let statement = try db.cachedStatement(sql: "UPDATE tags SET uploaded = ?, cloud = ? WHERE id = ?")
        try statement.execute(arguments: [version, cloud, id])
    }

    static func setCloud(_ db: Database, _ id: String, _ cloud: Data) throws {
        let statement = try db.cachedStatement(sql: "UPDATE tags SET cloud = ? WHERE id = ?")
        try statement.execute(arguments: [cloud, id])
    }

    static func insertReceived(_ db: Database, _ tag: StoredTag, cloud: Data) throws {
        let statement = try db.cachedStatement(
            sql: "INSERT INTO tags (id, name, created, version, uploaded, cloud) VALUES (?, ?, ?, ?, ?, ?)"
        )
        try statement.execute(arguments: [tag.id, tag.name, tag.created, tag.version, tag.version, cloud])
    }

    static func applyRemote(_ db: Database, _ tag: StoredTag, cloud: Data) throws {
        let statement = try db.cachedStatement(
            sql: "UPDATE tags SET name = ?, created = ?, version = ?, uploaded = ?, cloud = ? WHERE id = ?"
        )
        try statement.execute(arguments: [tag.name, tag.created, tag.version, tag.version, cloud, tag.id])
    }

    static func forgetCloud(_ db: Database, uploadAgain: Bool) throws {
        try db.execute(
            sql: "UPDATE tags SET cloud = NULL, uploaded = CASE WHEN ? THEN NULL ELSE version END", arguments: [uploadAgain]
        )
        try db.execute(sql: "UPDATE item_tags SET cloud = NULL, uploaded = ?", arguments: [!uploadAgain])
        try db.execute(sql: "DELETE FROM tag_deletes")
        try db.execute(sql: "DELETE FROM waiting_tags")
    }
}

enum LinkState {
    typealias Link = (item: Item.ID, tag: String)

    private static func links(_ rows: [Row]) -> [Link] {
        rows.map { (Item.ID(rawValue: $0["item_id"]), $0["tag_id"]) }
    }

    private static let ready = """
        SELECT item_tags.item_id, item_tags.tag_id FROM item_tags
        JOIN item_state ON item_state.item_id = item_tags.item_id JOIN tags ON tags.id = item_tags.tag_id
        WHERE item_tags.uploaded = 0 AND item_state.cloud IS NOT NULL AND tags.cloud IS NOT NULL
        """

    static func exists(_ db: Database, _ item: Item.ID, _ tag: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM item_tags WHERE item_id = ? AND tag_id = ?")
        return try Int.fetchOne(statement, arguments: [item.rawValue, tag]) != nil
    }

    static func cloud(_ db: Database, _ item: Item.ID, _ tag: String) throws -> Data? {
        let statement = try db.cachedStatement(sql: "SELECT cloud FROM item_tags WHERE item_id = ? AND tag_id = ?")
        return try Data?.fetchOne(statement, arguments: [item.rawValue, tag]) ?? nil
    }

    static func needsUpload(_ db: Database, _ item: Item.ID, _ tag: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: ready + " AND item_tags.item_id = ? AND item_tags.tag_id = ?")
        return try Row.fetchOne(statement, arguments: [item.rawValue, tag]) != nil
    }

    static func needingUpload(_ db: Database) throws -> [Link] {
        links(try Row.fetchAll(db.cachedStatement(sql: ready)))
    }

    static func needingUpload(_ db: Database, item: Item.ID) throws -> [Link] {
        links(try Row.fetchAll(db.cachedStatement(sql: ready + " AND item_tags.item_id = ?"), arguments: [item.rawValue]))
    }

    static func needingUpload(_ db: Database, tag: String) throws -> [Link] {
        links(try Row.fetchAll(db.cachedStatement(sql: ready + " AND item_tags.tag_id = ?"), arguments: [tag]))
    }

    static func confirm(_ db: Database, _ item: Item.ID, _ tag: String, cloud: Data) throws {
        let statement = try db.cachedStatement(
            sql: "UPDATE item_tags SET uploaded = 1, cloud = ? WHERE item_id = ? AND tag_id = ?"
        )
        try statement.execute(arguments: [cloud, item.rawValue, tag])
    }

    static func insertReceived(_ db: Database, _ item: Item.ID, _ tag: String, cloud: Data) throws {
        let statement = try db.cachedStatement(
            sql: "INSERT OR REPLACE INTO item_tags (item_id, tag_id, uploaded, cloud) VALUES (?, ?, 1, ?)"
        )
        try statement.execute(arguments: [item.rawValue, tag, cloud])
    }

    @discardableResult
    static func remove(_ db: Database, _ item: Item.ID, _ tag: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "DELETE FROM item_tags WHERE item_id = ? AND tag_id = ?")
        try statement.execute(arguments: [item.rawValue, tag])
        return db.changesCount > 0
    }
}

enum TagDeletes {
    static func add(_ db: Database, _ record: String) throws {
        let statement = try db.cachedStatement(sql: "INSERT OR IGNORE INTO tag_deletes (record) VALUES (?)")
        try statement.execute(arguments: [record])
    }

    static func remove(_ db: Database, _ record: String) throws {
        let statement = try db.cachedStatement(sql: "DELETE FROM tag_deletes WHERE record = ?")
        try statement.execute(arguments: [record])
    }

    static func contains(_ db: Database, _ record: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM tag_deletes WHERE record = ?")
        return try Int.fetchOne(statement, arguments: [record]) != nil
    }

    static func all(_ db: Database) throws -> [String] {
        try String.fetchAll(db.cachedStatement(sql: "SELECT record FROM tag_deletes"))
    }
}

enum WaitingTags {
    static func add(_ db: Database, _ item: Item.ID, _ tag: String, cloud: Data) throws {
        let statement = try db.cachedStatement(
            sql: "INSERT OR REPLACE INTO waiting_tags (item_id, tag_id, cloud) VALUES (?, ?, ?)"
        )
        try statement.execute(arguments: [item.rawValue, tag, cloud])
    }

    static func remove(_ db: Database, _ item: Item.ID, _ tag: String) throws {
        let statement = try db.cachedStatement(sql: "DELETE FROM waiting_tags WHERE item_id = ? AND tag_id = ?")
        try statement.execute(arguments: [item.rawValue, tag])
    }

    static func remove(_ db: Database, tag: String) throws {
        let statement = try db.cachedStatement(sql: "DELETE FROM waiting_tags WHERE tag_id = ?")
        try statement.execute(arguments: [tag])
    }

    @discardableResult
    static func attach(_ db: Database) throws -> Bool {
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO item_tags (item_id, tag_id, uploaded, cloud)
                SELECT item_id, tag_id, 1, cloud FROM waiting_tags
                WHERE item_id IN (SELECT id FROM items) AND tag_id IN (SELECT id FROM tags)
                """
        )
        let attached = db.changesCount > 0
        try db.execute(
            sql: "DELETE FROM waiting_tags WHERE item_id IN (SELECT id FROM items) AND tag_id IN (SELECT id FROM tags)"
        )
        return attached
    }
}
