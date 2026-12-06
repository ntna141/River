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

    static func picture(_ db: Database, of item: Item.ID) throws -> (file: FileID, crop: Crop?)? {
        let statement = try db.cachedStatement(
            sql: """
                SELECT id, name, type, crop_x, crop_y, crop_width, crop_height
                FROM files WHERE item_id = ? AND size IS NOT NULL ORDER BY rowid
                """
        )
        let images = try Row.fetchAll(statement, arguments: [item.rawValue]).filter {
            UTType($0["type"] as String)?.conforms(to: .image) == true
        }
        let shown = images.first { ($0["name"] as String).wholeMatch(of: #/image-\d+\..+/#) == nil } ?? images.first
        return shown.map { (FileID(rawValue: $0["id"]), crop($0)) }
    }

    static func of(_ db: Database, item: Item.ID, location: (FileID) -> URL) throws -> [FileInfo] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT id, name, type, size, preview, crop_x, crop_y, crop_width, crop_height
                FROM files WHERE item_id = ? ORDER BY rowid
                """
        )
        return try Row.fetchAll(statement, arguments: [item.rawValue]).map { row in
            let id = FileID(rawValue: row["id"])
            let size: Int64? = row["size"]
            return FileInfo(
                id: id, item: item, name: row["name"], type: row["type"], preview: row["preview"], crop: crop(row),
                contents: size.map { .local(location(id), size: $0) } ?? .previewOnly
            )
        }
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

    static func text(_ db: Database, of page: FilePage) throws -> String? {
        let statement = try db.cachedStatement(sql: "SELECT text FROM file_text WHERE file_id = ? AND page = ?")
        return try String.fetchOne(statement, arguments: [page.file.rawValue, page.page])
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
