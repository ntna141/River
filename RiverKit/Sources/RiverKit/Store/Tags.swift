import Foundation
import GRDB

public struct TagInfo: Equatable, Hashable, Sendable {
    public let name: String
    public let autoCount: Int

    public init(name: String, autoCount: Int) {
        self.name = name
        self.autoCount = autoCount
    }
}

public struct AutoTagChange: Equatable, Sendable {
    public let added: [Item.ID]
    public let removed: [Item.ID]

    public init(added: [Item.ID] = [], removed: [Item.ID] = []) {
        self.added = added
        self.removed = removed
    }

    public var isEmpty: Bool {
        added.isEmpty && removed.isEmpty
    }
}

public enum TagRenameOutcome: Equatable, Sendable {
    case unchanged
    case renamed(name: String, autoCount: Int)
    case merged(name: String)
}

enum TagLinkKind: Int, Equatable, Sendable {
    case manual = 0
    case auto = 1
    case rejected = 2

    var priority: Int {
        switch self {
        case .manual: 2
        case .rejected: 1
        case .auto: 0
        }
    }
}

struct StoredTag: Equatable {
    let id: String
    let name: String
    let created: Int64
}

enum Tags {
    enum UntagOutcome {
        case unchanged
        case deleted
        case rejected
    }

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

    static func infos(_ db: Database) throws -> [TagInfo] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT tags.name,
                    (SELECT count(*) FROM item_tags WHERE item_tags.tag_id = tags.id AND item_tags.kind = 1) AS auto_count
                FROM tags ORDER BY tags.created DESC, tags.name
                """
        )
        return try Row.fetchAll(statement).map {
            TagInfo(name: $0["name"], autoCount: $0["auto_count"])
        }
    }

    static func all(_ db: Database) throws -> [StoredTag] {
        let statement = try db.cachedStatement(
            sql: "SELECT id, name, created FROM tags ORDER BY created DESC, name"
        )
        return try Row.fetchAll(statement).map {
            StoredTag(id: $0["id"], name: $0["name"], created: $0["created"])
        }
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

    static func firstCreated(_ db: Database) throws -> Int64? {
        let statement = try db.cachedStatement(sql: "SELECT max(created) FROM tags")
        return try Int64?.fetchOne(statement) ?? nil
    }

    static func create(_ db: Database, _ name: String, at date: Date) throws -> (id: String, created: Bool) {
        if let id = try id(db, named: name) {
            return (id, false)
        }
        let id = UUID().uuidString.lowercased()
        let created = max((try firstCreated(db)).map { $0 + 1 } ?? date.milliseconds, date.milliseconds)
        try insert(db, StoredTag(id: id, name: name, created: created))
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
        let statement = try db.cachedStatement(sql: "SELECT item_id FROM item_tags WHERE tag_id = ? AND kind != 2")
        return try String.fetchAll(statement, arguments: [id]).map(Item.ID.init(rawValue:))
    }

    static func links(_ db: Database, tagged id: String) throws -> [(item: Item.ID, kind: TagLinkKind)] {
        let statement = try db.cachedStatement(sql: "SELECT item_id, kind FROM item_tags WHERE tag_id = ?")
        return try Row.fetchAll(statement, arguments: [id]).compactMap { row in
            guard let kind = TagLinkKind(rawValue: row["kind"]) else { return nil }
            return (Item.ID(rawValue: row["item_id"]), kind)
        }
    }

    static func links(_ db: Database, of item: Item.ID) throws -> [String: TagLinkKind] {
        let statement = try db.cachedStatement(sql: "SELECT tag_id, kind FROM item_tags WHERE item_id = ?")
        var result: [String: TagLinkKind] = [:]
        for row in try Row.fetchAll(statement, arguments: [item.rawValue]) {
            if let kind = TagLinkKind(rawValue: row["kind"]) {
                result[row["tag_id"]] = kind
            }
        }
        return result
    }

    static func autoCount(_ db: Database, tagged id: String) throws -> Int {
        let statement = try db.cachedStatement(sql: "SELECT count(*) FROM item_tags WHERE tag_id = ? AND kind = 1")
        return try Int.fetchOne(statement, arguments: [id]) ?? 0
    }

    static func linkKind(_ db: Database, _ item: Item.ID, _ tag: String) throws -> TagLinkKind? {
        let statement = try db.cachedStatement(sql: "SELECT kind FROM item_tags WHERE item_id = ? AND tag_id = ?")
        return try Int.fetchOne(statement, arguments: [item.rawValue, tag]).flatMap(TagLinkKind.init(rawValue:))
    }

    static func linkExists(_ db: Database, _ item: Item.ID, _ tag: String) throws -> Bool {
        try linkKind(db, item, tag) != nil
    }

    @discardableResult
    static func link(_ db: Database, _ item: Item.ID, _ tag: String, kind: TagLinkKind = .manual) throws -> Bool {
        switch kind {
        case .manual:
            let statement = try db.cachedStatement(
                sql: """
                    INSERT INTO item_tags (item_id, tag_id, kind) VALUES (?, ?, 0)
                    ON CONFLICT(item_id, tag_id) DO UPDATE SET kind = 0 WHERE kind != 0
                    """
            )
            try statement.execute(arguments: [item.rawValue, tag])
            return db.changesCount > 0
        case .auto:
            let statement = try db.cachedStatement(
                sql: "INSERT OR IGNORE INTO item_tags (item_id, tag_id, kind) VALUES (?, ?, 1)"
            )
            try statement.execute(arguments: [item.rawValue, tag])
            return db.changesCount > 0
        case .rejected:
            let statement = try db.cachedStatement(
                sql: """
                    INSERT INTO item_tags (item_id, tag_id, kind) VALUES (?, ?, 2)
                    ON CONFLICT(item_id, tag_id) DO UPDATE SET kind = 2 WHERE kind = 1
                    """
            )
            try statement.execute(arguments: [item.rawValue, tag])
            return db.changesCount > 0
        }
    }

    @discardableResult
    static func mergeLink(_ db: Database, _ item: Item.ID, _ tag: String, kind: TagLinkKind) throws -> (changed: Bool, keptLocal: Bool) {
        if let existing = try linkKind(db, item, tag) {
            if existing == kind {
                return (false, false)
            }
            if existing.priority > kind.priority {
                return (false, true)
            }
            let statement = try db.cachedStatement(sql: "UPDATE item_tags SET kind = ? WHERE item_id = ? AND tag_id = ?")
            try statement.execute(arguments: [kind.rawValue, item.rawValue, tag])
            return (db.changesCount > 0, false)
        }
        let statement = try db.cachedStatement(sql: "INSERT INTO item_tags (item_id, tag_id, kind) VALUES (?, ?, ?)")
        try statement.execute(arguments: [item.rawValue, tag, kind.rawValue])
        return (db.changesCount > 0, false)
    }

    static func untag(_ db: Database, _ item: Item.ID, _ tag: String) throws -> UntagOutcome {
        guard let existing = try linkKind(db, item, tag) else { return .unchanged }
        switch existing {
        case .manual:
            _ = try unlink(db, item, tag)
            return .deleted
        case .auto:
            let statement = try db.cachedStatement(sql: "UPDATE item_tags SET kind = 2 WHERE item_id = ? AND tag_id = ?")
            try statement.execute(arguments: [item.rawValue, tag])
            return .rejected
        case .rejected:
            return .unchanged
        }
    }

    @discardableResult
    static func unlink(_ db: Database, _ item: Item.ID, _ tag: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "DELETE FROM item_tags WHERE item_id = ? AND tag_id = ?")
        try statement.execute(arguments: [item.rawValue, tag])
        return db.changesCount > 0
    }

    @discardableResult
    static func unlinkAuto(_ db: Database, _ item: Item.ID, _ tag: String) throws -> Bool {
        let statement = try db.cachedStatement(sql: "DELETE FROM item_tags WHERE item_id = ? AND tag_id = ? AND kind = 1")
        try statement.execute(arguments: [item.rawValue, tag])
        return db.changesCount > 0
    }

    static func removeAllAuto(_ db: Database, tagged id: String) throws -> [Item.ID] {
        let fetch = try db.cachedStatement(sql: "SELECT item_id FROM item_tags WHERE tag_id = ? AND kind = 1")
        let ids = try String.fetchAll(fetch, arguments: [id]).map(Item.ID.init(rawValue:))
        guard !ids.isEmpty else { return [] }
        let clear = try db.cachedStatement(sql: "DELETE FROM item_tags WHERE tag_id = ? AND kind = 1")
        try clear.execute(arguments: [id])
        return ids
    }

    static func removeAllRejected(_ db: Database, tagged id: String) throws -> [Item.ID] {
        let fetch = try db.cachedStatement(sql: "SELECT item_id FROM item_tags WHERE tag_id = ? AND kind = 2")
        let ids = try String.fetchAll(fetch, arguments: [id]).map(Item.ID.init(rawValue:))
        guard !ids.isEmpty else { return [] }
        let clear = try db.cachedStatement(sql: "DELETE FROM item_tags WHERE tag_id = ? AND kind = 2")
        try clear.execute(arguments: [id])
        return ids
    }
}
