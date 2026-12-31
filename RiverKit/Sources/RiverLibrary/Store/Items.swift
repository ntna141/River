import Foundation
import GRDB

enum Items {
    private static let columns = columns(text: "text")
    private static let previewColumns = columns(text: "preview")

    private static func columns(text: String) -> String {
        """
        id, created, edited, link, app, bundle_id, window_title, kind, origin, \(text) AS text, pin, asset, cloud_asset, trashed,
        (SELECT json_group_array(tags.name) FROM item_tags JOIN tags ON tags.id = item_tags.tag_id
            WHERE item_tags.item_id = items.id AND item_tags.kind != 2) AS tags
        """
    }

    static func insert(_ db: Database, _ id: Item.ID, snapshot: Data, version: Data) throws {
        let statement = try db.cachedStatement(sql: "INSERT INTO items (id, snapshot, version) VALUES (?, ?, ?)")
        try statement.execute(arguments: [id.rawValue, snapshot, version])
    }

    static func setVersion(_ db: Database, _ id: Item.ID, _ version: Data) throws {
        let statement = try db.cachedStatement(sql: "UPDATE items SET version = ? WHERE id = ?")
        try statement.execute(arguments: [version, id.rawValue])
    }

    static func version(_ db: Database, _ id: Item.ID) throws -> Data? {
        let statement = try db.cachedStatement(sql: "SELECT version FROM items WHERE id = ? AND trashed IS NULL")
        return try Data.fetchOne(statement, arguments: [id.rawValue])
    }

    static func update(_ db: Database, _ item: Item, at now: Date, undatedEdit: Date? = nil) throws {
        let statement = try db.cachedStatement(
            sql: """
                UPDATE items SET created = :created, link = :link, app = :app, bundle_id = :bundleID, window_title = :window,
                    kind = :kind, origin = :origin, text = :text, preview = substr(:text, 1, :previewLength), pin = :pin,
                    asset = :asset, cloud_asset = :cloudAsset, trashed = :trashed, edited = max(edited, :edited),
                    modified = CASE WHEN text IS NOT :text OR modified = 0 THEN :now ELSE modified END,
                    embedded_model = CASE WHEN text IS NOT :text OR window_title IS NOT :window THEN NULL ELSE embedded_model END
                WHERE id = :id AND (
                    created IS NOT :created OR link IS NOT :link OR app IS NOT :app OR bundle_id IS NOT :bundleID
                    OR window_title IS NOT :window OR kind IS NOT :kind OR origin IS NOT :origin OR text IS NOT :text
                    OR pin IS NOT :pin OR asset IS NOT :asset OR cloud_asset IS NOT :cloudAsset
                    OR trashed IS NOT :trashed OR edited < :edited
                    OR modified = 0
                )
                """
        )
        let source = item.source?.fields
        try statement.execute(arguments: [
            "id": item.id.rawValue, "created": item.createdAt.milliseconds, "link": source?.link, "app": source?.app,
            "bundleID": source?.bundleID, "window": source?.window, "kind": item.kind?.rawValue, "text": item.text,
            "pin": item.pin, "now": now.milliseconds, "previewLength": Item.previewLength, "origin": item.origin,
            "asset": item.asset, "cloudAsset": item.cloudAsset, "trashed": item.trashed?.milliseconds,
            "edited": max(item.editedAt, undatedEdit ?? item.editedAt).milliseconds,
        ])
    }

    static func state(_ db: Database, _ id: Item.ID) throws -> (text: String, version: Data)? {
        let statement = try db.cachedStatement(sql: "SELECT text, version FROM items WHERE id = ? AND trashed IS NULL")
        return try Row.fetchOne(statement, arguments: [id.rawValue]).map { ($0["text"], $0["version"]) }
    }

    static func parts(_ db: Database, _ id: Item.ID, pictures: Bool = false) throws -> [Part]? {
        let statement = try db.cachedStatement(sql: "SELECT text, kind, window_title, origin FROM items WHERE id = ?")
        guard let row = try Row.fetchOne(statement, arguments: [id.rawValue]) else { return nil }
        if row["kind"] as String? == Item.Kind.picture.rawValue {
            return try Files.picture(db, of: id).map {
                [Part(filePage: FilePage(file: $0.file, page: 0), text: "", kind: .picture($0.crop))]
            } ?? []
        }
        let text: String = row["text"]
        let title = Titled.embeddingTitle(text: text, windowTitle: row["window_title"], origin: row["origin"])
        var result = [Part(filePage: nil, text: text, title: title)]
        let written = try Files.parts(db, of: id)
        let isLong = row["kind"] as String? == Item.Kind.file.rawValue && written.reduce(0) { $0 + $1.text.utf16.count } > Indexer.wholeFile
        var left = isLong ? Indexer.fileOpening : .max
        for part in written where left > 0 {
            let text = String(part.text.prefix(left))
            left -= text.count
            result.append(Part(filePage: part.filePage, text: text, kind: part.kind, title: title))
        }
        if pictures, let picture = try Files.picture(db, of: id) {
            result.append(Part(filePage: FilePage(file: picture.file, page: 0), text: "", kind: .picture(picture.crop)))
        }
        return result
    }

    static func optionalPicture(_ db: Database, _ id: Item.ID) throws -> FilePage? {
        try Files.picture(db, of: id).map { FilePage(file: $0.file, page: 0) }
    }

    static func isAutoTagged(_ db: Database, _ id: Item.ID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT auto_tagged FROM items WHERE id = ?")
        return (try Int.fetchOne(statement, arguments: [id.rawValue]) ?? 1) != 0
    }

    static func setAutoTagged(_ db: Database, _ id: Item.ID) throws {
        let statement = try db.cachedStatement(sql: "UPDATE items SET auto_tagged = 1 WHERE id = ? AND auto_tagged = 0")
        try statement.execute(arguments: [id.rawValue])
    }

    static func fileChanged(_ db: Database, _ file: FileID, at now: Date) throws {
        let statement = try db.cachedStatement(
            sql: "UPDATE items SET embedded_model = NULL, modified = ? WHERE id = (SELECT item_id FROM files WHERE id = ?)"
        )
        try statement.execute(arguments: [now.milliseconds, file.rawValue])
    }

    static func setEmbedded(_ db: Database, _ id: Item.ID, model: String?) throws {
        let statement = try db.cachedStatement(sql: "UPDATE items SET embedded_model = ? WHERE id = ?")
        try statement.execute(arguments: [model, id.rawValue])
    }

    static func queueMissingPictures(_ db: Database, model: String) throws {
        let ids = try String.fetchAll(db, sql: """
            SELECT id FROM items WHERE embedded_model = ?
                AND EXISTS (SELECT 1 FROM files WHERE item_id = items.id AND size IS NOT NULL)
                AND NOT EXISTS (
                    SELECT 1 FROM vectors WHERE item_id = items.id AND model = items.embedded_model
                        AND file_id IS NOT NULL AND start = end
                )
            """, arguments: [model])
        for raw in ids {
            let id = Item.ID(rawValue: raw)
            if try Files.picture(db, of: id) != nil {
                try setEmbedded(db, id, model: nil)
            }
        }
    }

    static func needingVectors(
        _ db: Database, model: String, pictures: Bool, unchangedSince cutoff: Date, limit: Int
    ) throws -> [(id: Item.ID, parts: [Part])] {
        try pendingVectors(db, model: model, pictures: pictures).filter { $0.modified <= cutoff }.prefix(limit).map {
            ($0.id, try parts(db, $0.id, pictures: pictures) ?? [])
        }
    }

    struct PendingVector: Sendable {
        let id: Item.ID
        let modified: Date
        let isCapture: Bool
        let needsTags: Bool
    }

    static let pendingVectorsQuery = """
        SELECT id, modified, kind, auto_tagged FROM items
        WHERE (embedded_model IS NULL OR embedded_model < :model OR embedded_model > :model)
            AND (:pictures OR kind IS NOT 'picture')
            AND (kind IS NOT 'file' OR NOT EXISTS (
                SELECT 1 FROM files WHERE item_id = items.id AND size IS NOT NULL AND name != '\(FileImport.coverName)'
                    AND id NOT IN (SELECT file_id FROM file_reading WHERE attempts = 0 OR attempts >= \(UnreadFile.maxAttempts))
            ))
        ORDER BY modified DESC, row DESC
        """

    static func pendingVectors(_ db: Database, model: String, pictures: Bool) throws -> [PendingVector] {
        let statement = try db.cachedStatement(sql: pendingVectorsQuery)
        return try Row.fetchAll(statement, arguments: ["model": model, "pictures": pictures]).map {
            PendingVector(
                id: Item.ID(rawValue: $0[0]), modified: Date(milliseconds: $0[1]),
                isCapture: ($0[2] as String?).flatMap(Item.Kind.init(rawValue:))?.isCapture == true,
                needsTags: !($0[3] as Bool)
            )
        }
    }

    static func containsAsset(_ db: Database, _ asset: String) throws -> Bool {
        try id(ofAsset: asset, db) != nil
    }

    static func id(ofAsset asset: String, _ db: Database) throws -> Item.ID? {
        try String.fetchOne(db, sql: "SELECT id FROM items WHERE asset = ? AND trashed IS NULL LIMIT 1", arguments: [asset])
            .map(Item.ID.init(rawValue:))
    }

    static func assets(_ db: Database) throws -> Set<String> {
        let statement = try db.cachedStatement(sql: "SELECT asset FROM items WHERE asset IS NOT NULL")
        return Set(try String.fetchAll(statement))
    }

    static func cloudAssets(_ db: Database) throws -> Set<String> {
        let statement = try db.cachedStatement(sql: "SELECT cloud_asset FROM items WHERE cloud_asset IS NOT NULL")
        return Set(try String.fetchAll(statement))
    }

    static func exists(_ db: Database, _ id: Item.ID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM items WHERE id = ?")
        return try Int.fetchOne(statement, arguments: [id.rawValue]) != nil
    }

    static func ids(_ db: Database, startingWith start: String, trashed: Bool, limit: Int) throws -> [Item.ID] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT id FROM items
                WHERE id >= :start AND substr(id, 1, length(:start)) = :start AND (trashed IS NOT NULL) = :trashed
                ORDER BY id LIMIT :limit
                """
        )
        return try String.fetchAll(statement, arguments: ["start": start, "trashed": trashed, "limit": limit]).map(Item.ID.init(rawValue:))
    }

    static func get(_ db: Database, _ id: Item.ID) throws -> Item? {
        let statement = try db.cachedStatement(sql: "SELECT \(columns) FROM items WHERE id = ?")
        return try Row.fetchOne(statement, arguments: [id.rawValue]).map(item)
    }

    static func list(
        _ db: Database, before: Item?, limit: Int, filter: ItemFilter, previewOnly: Bool = false
    ) throws -> [Item] {
        var arguments: [String: (any DatabaseValueConvertible)?] = ["limit": limit]
        let shown = previewOnly ? previewColumns : columns
        let conditions = listed(before: before, filter: filter, &arguments)
        let statement = try db.cachedStatement(
            sql: "SELECT \(shown) FROM items WHERE \(conditions) ORDER BY pin NULLS LAST, edited DESC, id DESC LIMIT :limit"
        )
        return try Row.fetchAll(statement, arguments: StatementArguments(arguments)).map(item)
    }

    static func count(_ db: Database, before: Item?, filter: ItemFilter) throws -> Int {
        var arguments: [String: (any DatabaseValueConvertible)?] = [:]
        let conditions = listed(before: before, filter: filter, &arguments)
        let statement = try db.cachedStatement(sql: "SELECT count(*) FROM items WHERE \(conditions)")
        return try Int.fetchOne(statement, arguments: StatementArguments(arguments))!
    }

    private static func listed(
        before: Item?, filter: ItemFilter, _ arguments: inout [String: (any DatabaseValueConvertible)?]
    ) -> String {
        var conditions = ["trashed IS NULL"] + filter.conditions(&arguments)
        if let before {
            if let pin = before.pin {
                conditions.append("(pin IS NULL OR pin > :pin OR (pin = :pin AND (edited, id) < (:edited, :id)))")
                arguments["pin"] = pin
            } else {
                conditions.append("pin IS NULL AND (edited, id) < (:edited, :id)")
            }
            arguments["edited"] = before.editedAt.milliseconds
            arguments["id"] = before.id.rawValue
        }
        return conditions.joined(separator: " AND ")
    }

    static func origins(_ db: Database) throws -> [(name: String, count: Int)] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT origin, count(*) AS total FROM items WHERE origin IS NOT NULL AND trashed IS NULL
                GROUP BY origin ORDER BY total DESC, origin
                """
        )
        return try Row.fetchAll(statement).map { ($0["origin"], $0["total"]) }
    }

    static func trashed(_ db: Database) throws -> [Item] {
        let statement = try db.cachedStatement(
            sql: "SELECT \(previewColumns) FROM items WHERE trashed IS NOT NULL ORDER BY trashed DESC, id DESC"
        )
        return try Row.fetchAll(statement).map(item)
    }

    static func trashed(_ db: Database, before cutoff: Date) throws -> [Item.ID] {
        let statement = try db.cachedStatement(sql: "SELECT id FROM items WHERE trashed <= ?")
        return try String.fetchAll(statement, arguments: [cutoff.milliseconds]).map(Item.ID.init(rawValue:))
    }

    static func isTrashed(_ db: Database, _ id: Item.ID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM items WHERE id = ? AND trashed IS NOT NULL")
        return try Int.fetchOne(statement, arguments: [id.rawValue]) != nil
    }

    static func lastPin(_ db: Database) throws -> Double? {
        let statement = try db.cachedStatement(sql: "SELECT max(pin) FROM items")
        return try Double?.fetchOne(statement) ?? nil
    }

    static func pins(_ db: Database) throws -> [(id: Item.ID, pin: Double)] {
        let statement = try db.cachedStatement(
            sql: "SELECT id, pin FROM items WHERE pin IS NOT NULL ORDER BY pin, created DESC, id DESC"
        )
        return try Row.fetchAll(statement).map { (Item.ID(rawValue: $0[0]), $0[1]) }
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
            id: Item.ID(rawValue: row["id"]), createdAt: Date(milliseconds: row["created"]), editedAt: Date(milliseconds: row["edited"]),
            text: row["text"], tags: Set(try JSONDecoder().decode([String].self, from: Data(tags.utf8))),
            source: Item.Source(.init(link: row["link"], app: row["app"], bundleID: row["bundle_id"], window: row["window_title"])),
            origin: row["origin"], kind: (row["kind"] as String?).flatMap(Item.Kind.init(rawValue:)), pin: row["pin"],
            asset: row["asset"], cloudAsset: row["cloud_asset"], trashed: (row["trashed"] as Int64?).map(Date.init(milliseconds:))
        )
    }
}
