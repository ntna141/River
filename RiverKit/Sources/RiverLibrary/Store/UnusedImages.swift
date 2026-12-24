import Foundation
import GRDB

enum UnusedImages {
    static let keptFor: TimeInterval = 30 * 24 * 60 * 60

    private static let unwritten = """
        SELECT f.id, f.name, f.item_id, i.kind FROM files f JOIN items i ON i.id = f.item_id
        WHERE f.name GLOB 'image-[0-9]*' AND instr(i.text, f.name) = 0 AND NOT EXISTS (
            SELECT 1 FROM files other JOIN file_text ON file_text.file_id = other.id
            WHERE other.item_id = f.item_id AND instr(file_text.text, f.name) > 0
        )
        """

    static func isInText(_ name: String) -> Bool {
        name.wholeMatch(of: #/image-\d+\.[A-Za-z0-9]+/#) != nil
    }

    static func all(_ db: Database) throws -> Set<FileID> {
        try found(db, Row.fetchAll(db.cachedStatement(sql: unwritten)))
    }

    static func of(_ db: Database, item: Item.ID) throws -> Set<FileID> {
        let statement = try db.cachedStatement(sql: unwritten + " AND f.item_id = ?")
        return try found(db, Row.fetchAll(statement, arguments: [item.rawValue]))
    }

    private static func found(_ db: Database, _ rows: [Row]) throws -> Set<FileID> {
        var found = Set<FileID>()
        for row in rows where isInText(row["name"]) {
            let id = FileID(rawValue: row["id"])
            let kind = (row["kind"] as String?).flatMap(Item.Kind.init(rawValue:))
            if kind != .note, kind != .doc {
                let item = Item.ID(rawValue: row["item_id"])
                if try Files.primaryImages(db, of: item).contains(id) { continue }
            }
            found.insert(id)
        }
        return found
    }

    static func mark(_ db: Database, _ unused: Set<FileID>, at now: Date) throws {
        let marked = try Set(String.fetchAll(db, sql: "SELECT file_id FROM unused_images").map(FileID.init(rawValue:)))
        let forget = try db.cachedStatement(sql: "DELETE FROM unused_images WHERE file_id = ?")
        for id in marked.subtracting(unused) {
            try forget.execute(arguments: [id.rawValue])
        }
        let add = try db.cachedStatement(sql: "INSERT INTO unused_images (file_id, since) VALUES (?, ?)")
        for id in unused.subtracting(marked) where try Files.exists(db, id) {
            try add.execute(arguments: [id.rawValue, now.milliseconds])
        }
    }

    static func expired(_ db: Database, at now: Date) throws -> [StoredFile] {
        let statement = try db.cachedStatement(sql: "SELECT file_id FROM unused_images WHERE since <= ? ORDER BY file_id")
        return try String.fetchAll(statement, arguments: [now.addingTimeInterval(-keptFor).milliseconds]).compactMap {
            try Files.file(db, FileID(rawValue: $0))
        }
    }
}
