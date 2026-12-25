import Foundation
import GRDB
import UniformTypeIdentifiers

struct StoredFile: Equatable {
    let id: FileID
    let item: Item.ID
    let name: String
    let type: String
    let size: Int64?
    let crop: Crop?
}

enum Files {
    static func file(_ db: Database, _ id: FileID) throws -> StoredFile? {
        let statement = try db.cachedStatement(
            sql: "SELECT id, item_id, name, type, size, crop_x, crop_y, crop_width, crop_height FROM files WHERE id = ?"
        )
        return try Row.fetchOne(statement, arguments: [id.rawValue]).map {
            StoredFile(
                id: FileID(rawValue: $0["id"]), item: Item.ID(rawValue: $0["item_id"]), name: $0["name"], type: $0["type"],
                size: $0["size"], crop: crop($0)
            )
        }
    }

    static func insert(
        _ db: Database, _ id: FileID, item: Item.ID, name: String, type: String, size: Int64?,
        preview: Data? = nil, crop: Crop? = nil
    ) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT OR IGNORE INTO files
                    (id, item_id, name, type, size, preview, crop_x, crop_y, crop_width, crop_height)
                VALUES (:id, :item, :name, :type, :size, :preview, :x, :y, :width, :height)
                """
        )
        try statement.execute(arguments: [
            "id": id.rawValue, "item": item.rawValue, "name": name, "type": type, "size": size, "preview": preview,
            "x": crop?.x, "y": crop?.y, "width": crop?.width, "height": crop?.height,
        ])
    }

    static func update(_ db: Database, _ id: FileID, name: String, type: String, crop: Crop?) throws {
        let statement = try db.cachedStatement(
            sql: """
                UPDATE files SET name = :name, type = :type, crop_x = :x, crop_y = :y, crop_width = :width,
                    crop_height = :height
                WHERE id = :id
                """
        )
        try statement.execute(arguments: [
            "id": id.rawValue, "name": name, "type": type, "x": crop?.x, "y": crop?.y, "width": crop?.width,
            "height": crop?.height,
        ])
    }

    private static func primaryImageRow(
        _ db: Database, of item: Item.ID, localOnly: Bool, skippingUnused: Bool = false
    ) throws -> Row? {
        let statement = try db.cachedStatement(
            sql: """
                SELECT f.id, f.name, f.type, f.size, f.crop_x, f.crop_y, f.crop_width, f.crop_height, i.kind,
                       CASE WHEN :localOnly THEN NULL ELSE f.preview END AS preview
                FROM files f JOIN items i ON i.id = f.item_id
                WHERE f.item_id = :item AND (NOT :localOnly OR f.size IS NOT NULL)
                ORDER BY f.rowid
                """
        )
        var rows = try Row.fetchAll(statement, arguments: ["item": item.rawValue, "localOnly": localOnly])
        guard let first = rows.first else { return nil }
        let kind = (first["kind"] as String?).flatMap(Item.Kind.init(rawValue:))
        guard var index = rows.primaryImageIndex(for: kind, { ($0["name"], $0["type"]) }) else { return nil }
        if skippingUnused, kind == .note || kind == .doc, UnusedImages.isInText(rows[index]["name"]) {
            let unused = try UnusedImages.of(db, item: item)
            rows.removeAll { unused.contains(FileID(rawValue: $0["id"])) }
            guard let used = rows.primaryImageIndex(for: kind, { ($0["name"], $0["type"]) }) else { return nil }
            index = used
        }
        return rows[index]
    }

    static func primaryImages(_ db: Database, of item: Item.ID) throws -> [FileID] {
        try [true, false].compactMap { localOnly in
            try primaryImageRow(db, of: item, localOnly: localOnly).map { FileID(rawValue: $0["id"]) }
        }
    }

    static func picture(_ db: Database, of item: Item.ID) throws -> (file: FileID, crop: Crop?)? {
        guard let row = try primaryImageRow(db, of: item, localOnly: true) else { return nil }
        return (FileID(rawValue: row["id"]), crop(row))
    }

    static func primaryImage(_ db: Database, of item: Item.ID, location: (FileID) -> URL) throws -> FileInfo? {
        guard let row = try primaryImageRow(db, of: item, localOnly: false, skippingUnused: true) else { return nil }
        return info(row, item: item, location: location)
    }

    static func of(_ db: Database, item: Item.ID, location: (FileID) -> URL) throws -> [FileInfo] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT id, name, type, size, preview, crop_x, crop_y, crop_width, crop_height
                FROM files WHERE item_id = ? ORDER BY rowid
                """
        )
        return try Row.fetchAll(statement, arguments: [item.rawValue]).map { row in
            info(row, item: item, location: location)
        }
    }

    private static func info(_ row: Row, item: Item.ID, location: (FileID) -> URL) -> FileInfo {
        let id = FileID(rawValue: row["id"])
        let size: Int64? = row["size"]
        return FileInfo(
            id: id, item: item, name: row["name"], type: row["type"], preview: row["preview"], crop: crop(row),
            contents: size.map { .local(location(id), size: $0) } ?? .previewOnly
        )
    }

    static func crop(_ row: Row) -> Crop? {
        guard let x: Double = row["crop_x"], let y: Double = row["crop_y"],
              let width: Double = row["crop_width"], let height: Double = row["crop_height"]
        else { return nil }
        return Crop(x: x, y: y, width: width, height: height)
    }

    static func crop(_ db: Database, of id: FileID) throws -> Crop? {
        let statement = try db.cachedStatement(sql: "SELECT crop_x, crop_y, crop_width, crop_height FROM files WHERE id = ?")
        return try Row.fetchOne(statement, arguments: [id.rawValue]).flatMap(crop)
    }

    static func lookupCrop(_ db: Database, of id: FileID) throws -> (exists: Bool, crop: Crop?) {
        let statement = try db.cachedStatement(sql: "SELECT crop_x, crop_y, crop_width, crop_height FROM files WHERE id = ?")
        guard let row = try Row.fetchOne(statement, arguments: [id.rawValue]) else { return (false, nil) }
        return (true, crop(row))
    }

    @discardableResult
    static func setCrop(_ db: Database, _ crop: Crop?, of id: FileID) throws -> Bool {
        let statement = try db.cachedStatement(
            sql: """
                UPDATE files SET crop_x = :x, crop_y = :y, crop_width = :width, crop_height = :height
                WHERE id = :id AND (crop_x IS NOT :x OR crop_y IS NOT :y OR crop_width IS NOT :width OR crop_height IS NOT :height)
                """
        )
        try statement.execute(arguments: [
            "id": id.rawValue, "x": crop?.x, "y": crop?.y, "width": crop?.width, "height": crop?.height,
        ])
        return db.changesCount > 0
    }

    static func stored(_ db: Database) throws -> [FileID] {
        let statement = try db.cachedStatement(sql: "SELECT id FROM files WHERE size IS NOT NULL")
        let local = try String.fetchAll(statement).map(FileID.init(rawValue:))
        let waiting = try CloudStore.waitingKeys(db, kind: .file).compactMap { key -> FileID? in
            if case .file(let id) = key { id } else { nil }
        }
        return Array(Set(local + waiting))
    }

    static func stored(_ db: Database, item: Item.ID) throws -> [FileID] {
        let statement = try db.cachedStatement(sql: "SELECT id FROM files WHERE item_id = ? AND size IS NOT NULL")
        return try String.fetchAll(statement, arguments: [item.rawValue]).map(FileID.init(rawValue:))
    }

    static func ids(_ db: Database, item: Item.ID) throws -> [FileID] {
        let statement = try db.cachedStatement(sql: "SELECT id FROM files WHERE item_id = ?")
        return try String.fetchAll(statement, arguments: [item.rawValue]).map(FileID.init(rawValue:))
    }

    static func exists(_ db: Database, _ id: FileID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM files WHERE id = ?")
        return try Int.fetchOne(statement, arguments: [id.rawValue]) != nil
    }

    @discardableResult
    static func setText(_ db: Database, _ text: String, of id: FileID, page: Int) throws -> Bool {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO file_text (file_id, page, text) VALUES (?, ?, ?)
                ON CONFLICT (file_id, page) DO UPDATE SET text = excluded.text WHERE text IS NOT excluded.text
                """
        )
        try statement.execute(arguments: [id.rawValue, page, text])
        return db.changesCount > 0
    }

    static func replaceText(_ db: Database, _ pages: [Int: String], of id: FileID) throws -> Bool {
        guard try text(db, of: id) != pages else { return false }
        let clear = try db.cachedStatement(sql: "DELETE FROM file_text WHERE file_id = ?")
        try clear.execute(arguments: [id.rawValue])
        for (page, text) in pages {
            try setText(db, text, of: id, page: page)
        }
        return true
    }

    static func readableText(_ db: Database, of id: FileID) throws -> String {
        let pages = try text(db, of: id).sorted { $0.key < $1.key }.map(\.value)
        let statement = try db.cachedStatement(
            sql: "SELECT type FROM files JOIN items ON items.id = item_id WHERE files.id = ? AND items.kind = 'file'"
        )
        guard let type = try String.fetchOne(statement, arguments: [id.rawValue]) else { return pages.joined(separator: "\n") }
        return ReadableFile.text(pages, type: UTType(type) ?? .data)
    }

    static func text(_ db: Database, of page: FilePage) throws -> String? {
        let statement = try db.cachedStatement(sql: "SELECT text FROM file_text WHERE file_id = ? AND page = ?")
        return try String.fetchOne(statement, arguments: [page.file.rawValue, page.page])
    }

    static func capturedPreviews(_ db: Database, of items: [Item.ID]) throws -> [Item.ID: String] {
        let statement = try db.makeStatement(
            literal: """
                SELECT id, (
                    SELECT substr(file_text.text, 1, \(Item.previewLength))
                    FROM files JOIN file_text ON file_text.file_id = files.id
                    WHERE files.item_id = items.id ORDER BY files.rowid, page LIMIT 1
                ) AS preview FROM items WHERE id IN \(items.map(\.rawValue))
                """
        )
        var previews: [Item.ID: String] = [:]
        for row in try Row.fetchAll(statement) {
            previews[Item.ID(rawValue: row["id"])] = row["preview"]
        }
        return previews
    }

    static func originalNames(_ db: Database, of items: [Item.ID]) throws -> [Item.ID: String] {
        let statement = try db.makeStatement(
            literal: """
                SELECT item_id, name FROM files
                WHERE item_id IN \(items.map(\.rawValue)) AND name != \(FileImport.coverName) ORDER BY rowid
                """
        )
        var names: [Item.ID: String] = [:]
        for row in try Row.fetchAll(statement) where names[Item.ID(rawValue: row["item_id"])] == nil {
            names[Item.ID(rawValue: row["item_id"])] = row["name"]
        }
        return names
    }

    static func parts(_ db: Database, of item: Item.ID) throws -> [Part] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT file_id, page, file_text.text AS text FROM file_text JOIN files ON files.id = file_id
                WHERE item_id = ? ORDER BY files.rowid, page
                """
        )
        return try Row.fetchAll(statement, arguments: [item.rawValue]).map {
            Part(filePage: FilePage(file: FileID(rawValue: $0["file_id"]), page: $0["page"]), text: $0["text"])
        }
    }

    static func text(_ db: Database, of id: FileID) throws -> [Int: String] {
        let statement = try db.cachedStatement(sql: "SELECT page, text FROM file_text WHERE file_id = ?")
        return Dictionary(uniqueKeysWithValues: try Row.fetchAll(statement, arguments: [id.rawValue]).map { ($0["page"], $0["text"]) })
    }

    static func delete(_ db: Database, _ id: FileID) throws -> Bool {
        let statement = try db.cachedStatement(sql: "DELETE FROM files WHERE id = ?")
        try statement.execute(arguments: [id.rawValue])
        return db.changesCount > 0
    }
}
