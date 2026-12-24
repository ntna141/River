import Foundation
import GRDB

enum UndoableEdits {
    static let keptFor: TimeInterval = 30 * 24 * 60 * 60
    static let keptPerItem = 10

    struct Edit {
        let row: Int64
        let before: String
        let versionBefore: Data
        let versionAfter: Data
    }

    static func add(
        _ db: Database, _ id: Item.ID, before: String, versionBefore: Data, versionAfter: Data, at date: Date
    ) throws {
        try deleteExpired(db, at: date)
        try db.execute(
            sql: "INSERT INTO undoable_edits (item_id, before, version_before, version_after, edited) VALUES (?, ?, ?, ?, ?)",
            arguments: [id.rawValue, before, versionBefore, versionAfter, date.milliseconds]
        )
        try db.execute(
            sql: """
                DELETE FROM undoable_edits WHERE item_id = :id AND row NOT IN (
                    SELECT row FROM undoable_edits WHERE item_id = :id ORDER BY row DESC LIMIT :kept
                )
                """,
            arguments: ["id": id.rawValue, "kept": keptPerItem]
        )
    }

    static func latest(_ db: Database, _ id: Item.ID) throws -> Edit? {
        let statement = try db.cachedStatement(
            sql: "SELECT row, before, version_before, version_after FROM undoable_edits WHERE item_id = ? ORDER BY row DESC LIMIT 1"
        )
        return try Row.fetchOne(statement, arguments: [id.rawValue]).map {
            Edit(row: $0["row"], before: $0["before"], versionBefore: $0["version_before"], versionAfter: $0["version_after"])
        }
    }

    static func count(_ db: Database, _ id: Item.ID) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT count(*) FROM undoable_edits WHERE item_id = ?", arguments: [id.rawValue])!
    }

    static func remove(_ db: Database, _ edit: Edit) throws {
        try db.execute(sql: "DELETE FROM undoable_edits WHERE row = ?", arguments: [edit.row])
    }

    static func removeAll(_ db: Database, _ id: Item.ID) throws {
        try db.execute(sql: "DELETE FROM undoable_edits WHERE item_id = ?", arguments: [id.rawValue])
    }

    static func rebase(_ db: Database, _ edit: Edit, before: String, versionAfter: Data) throws {
        try db.execute(
            sql: "UPDATE undoable_edits SET before = ?, version_after = ? WHERE row = ?", arguments: [before, versionAfter, edit.row]
        )
    }

    static func deleteExpired(_ db: Database, at now: Date) throws {
        try db.execute(sql: "DELETE FROM undoable_edits WHERE edited <= ?", arguments: [now.addingTimeInterval(-keptFor).milliseconds])
    }
}
