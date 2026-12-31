import CoreGraphics
import Foundation
import GRDB
import PDFKit
import UniformTypeIdentifiers

struct UnreadFile: Sendable {
    static let batch = 8
    static let maxRecognized = 200
    static let maxAttempts = 3
    static let pictureSide: CGFloat = 3000
    private static let enoughText = 40

    let item: Item.ID
    let file: FileID
    let type: UTType
    let isNew: Bool
    let next: Int
    let recognized: Int
    let attempts: Int
    let saved: [Int: String]

    init(
        item: Item.ID, file: FileID, type: UTType, isNew: Bool, next: Int, recognized: Int, attempts: Int = 0,
        saved: [Int: String]
    ) {
        self.item = item
        self.file = file
        self.type = type
        self.isNew = isNew
        self.next = next
        self.recognized = recognized
        self.attempts = attempts
        self.saved = saved
    }

    @concurrent
    func read(at url: URL, recognize: @Sendable (CGImage) async throws -> String) async throws -> ReadPages {
        var read = ReadPages(next: next, recognized: recognized)
        guard type.conforms(to: .pdf) else {
            let length = saved.values.reduce(0) { $0 + $1.count }
            guard length == 0 || length == FileText.earlierLength else {
                read.isFinished = true
                return read
            }
            guard let text = FileText.read(url, type: type) else {
                read.isUnsupported = true
                return read
            }
            read.text = text
            read.isFinished = true
            return read
        }
        guard let pdf = PDFDocument(url: url), !pdf.isLocked else {
            read.isFinished = true
            return read
        }
        var length = saved.values.reduce(0) { $0 + $1.utf8.count }
        while read.next < pdf.pageCount, length < FileText.maxLength {
            try Task.checkCancellation()
            let index = read.next
            let written = autoreleasepool { pdf.page(at: index)?.string ?? "" }
            let own = written.allSatisfy(\.isWhitespace) ? "" : written
            let known = saved[index]
            var text: String? = known ?? (own.isEmpty ? nil : own)
            if Self.needsRecognition(own, known: known), read.recognized < Self.maxRecognized {
                guard read.recognized - recognized < Self.batch else { return read }
                let image = autoreleasepool { pdf.page(at: index).flatMap { FileImport.picture(of: $0, side: Self.pictureSide) } }
                let seen = if let image { try await recognize(image) } else { "" }
                read.recognized += 1
                text = seen.count > own.count ? seen : own
            }
            if let text, text != known {
                read.text[index] = text
                length += text.utf8.count
            }
            read.next += 1
        }
        read.isFinished = true
        return read
    }

    private static func needsRecognition(_ own: String, known: String?) -> Bool {
        guard own.count(where: { !$0.isWhitespace }) < enoughText else { return false }
        return known == nil || (known == own && !own.isEmpty)
    }
}

struct ReadPages: Sendable {
    var text: [Int: String] = [:]
    var next: Int
    var recognized: Int
    var isFinished = false
    var isUnsupported = false
}

extension UnreadFile {
    static func first(_ db: Database, skipping failed: Set<FileID>) throws -> UnreadFile? {
        let statement = try db.cachedStatement(
            sql: """
                SELECT files.id, files.item_id, files.type, file_reading.next, file_reading.recognized, file_reading.attempts
                FROM files JOIN items ON items.id = files.item_id LEFT JOIN file_reading ON file_reading.file_id = files.id
                WHERE items.kind = 'file' AND items.trashed IS NULL AND files.size IS NOT NULL AND files.name != ?
                    AND file_reading.finished IS NOT 1
                    AND coalesce(file_reading.attempts, 0) < ?
                ORDER BY file_reading.file_id IS NOT NULL, items.created DESC, files.rowid
                """
        )
        let rows = try Row.fetchCursor(statement, arguments: [FileImport.coverName, maxAttempts])
        while let row = try rows.next() {
            let file = FileID(rawValue: row["id"])
            guard !failed.contains(file) else { continue }
            let storedAttempts: Int? = row["attempts"]
            let next: Int = row["next"] ?? 0
            let recognized: Int = row["recognized"] ?? 0
            let isNew = storedAttempts == nil || (storedAttempts! > 0 && next == 0 && recognized == 0)
            return UnreadFile(
                item: Item.ID(rawValue: row["item_id"]), file: file, type: UTType(row["type"]) ?? .data, isNew: isNew,
                next: next, recognized: recognized, attempts: storedAttempts ?? 0, saved: try Files.text(db, of: file)
            )
        }
        return nil
    }

    func begin(_ db: Database) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO file_reading (file_id, next, recognized, finished, attempts) VALUES (?, ?, ?, 0, 1)
                ON CONFLICT (file_id) DO UPDATE SET attempts = file_reading.attempts + 1
                """
        )
        try statement.execute(arguments: [file.rawValue, next, recognized])
    }

    func cancel(_ db: Database) throws {
        if isNew, attempts == 0 {
            let statement = try db.cachedStatement(
                sql: "DELETE FROM file_reading WHERE file_id = ? AND next = 0 AND recognized = 0 AND finished = 0 AND attempts <= 1"
            )
            try statement.execute(arguments: [file.rawValue])
        } else {
            let statement = try db.cachedStatement(
                sql: "UPDATE file_reading SET attempts = max(0, attempts - 1) WHERE file_id = ?"
            )
            try statement.execute(arguments: [file.rawValue])
        }
    }

    func save(_ db: Database, _ read: ReadPages) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO file_reading (file_id, next, recognized, finished, attempts) VALUES (?, ?, ?, ?, 0)
                ON CONFLICT (file_id) DO UPDATE SET
                    next = excluded.next, recognized = excluded.recognized, finished = excluded.finished, attempts = 0
                """
        )
        try statement.execute(arguments: [file.rawValue, read.next, read.recognized, read.isFinished])
    }
}
