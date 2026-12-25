import CoreGraphics
import Foundation
import GRDB
import PDFKit
import UniformTypeIdentifiers

struct UnreadFile: Sendable {
    static let batch = 8
    static let maxRecognized = 200
    static let pictureSide: CGFloat = 3000
    private static let enoughText = 40

    let item: Item.ID
    let file: FileID
    let next: Int
    let recognized: Int
    let saved: [Int: String]

    @concurrent
    func read(at url: URL, recognize: @Sendable (CGImage) async throws -> String) async throws -> ReadPages {
        var read = ReadPages(next: next, recognized: recognized)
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
                let seen = if let image { TextLines.clean(try await recognize(image)) } else { "" }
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
}

extension UnreadFile {
    static func first(_ db: Database, of item: Item.ID? = nil, skipping failed: Set<FileID>) throws -> UnreadFile? {
        let statement = try db.cachedStatement(
            sql: """
                SELECT files.id, files.item_id, file_reading.next, file_reading.recognized
                FROM files JOIN items ON items.id = files.item_id LEFT JOIN file_reading ON file_reading.file_id = files.id
                WHERE items.kind = 'file' AND items.trashed IS NULL AND files.size IS NOT NULL AND files.type = :type
                    AND file_reading.finished IS NOT 1 AND (:item IS NULL OR items.id = :item)
                ORDER BY items.created DESC, files.rowid
                """
        )
        let rows = try Row.fetchCursor(statement, arguments: ["type": UTType.pdf.identifier, "item": item?.rawValue])
        while let row = try rows.next() {
            let file = FileID(rawValue: row["id"])
            guard !failed.contains(file) else { continue }
            return UnreadFile(
                item: Item.ID(rawValue: row["item_id"]), file: file, next: row["next"] ?? 0, recognized: row["recognized"] ?? 0,
                saved: try Files.text(db, of: file)
            )
        }
        return nil
    }

    func save(_ db: Database, _ read: ReadPages) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO file_reading (file_id, next, recognized, finished) VALUES (?, ?, ?, ?)
                ON CONFLICT (file_id) DO UPDATE SET
                    next = excluded.next, recognized = excluded.recognized, finished = excluded.finished
                """
        )
        try statement.execute(arguments: [file.rawValue, read.next, read.recognized, read.isFinished])
    }
}
