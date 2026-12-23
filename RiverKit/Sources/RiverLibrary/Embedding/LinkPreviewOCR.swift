import CoreGraphics
import Foundation
import GRDB

struct LinkPreviewOCR: Equatable, Sendable {
    let item: Item.ID
    let file: FileID?
    let crop: Crop?

    init(_ db: Database, item: Item.ID) throws {
        self.item = item
        let picture = try Files.picture(db, of: item)
        file = picture?.file
        crop = picture?.crop
    }

    static func recognize(_ image: CGImage) async throws -> String {
        try await CatchEncoder.readLines(in: image).map(\.text).joined(separator: "\n")
    }
}

extension Library {
    nonisolated func pendingLinkPreviews(
        for items: [Item.ID], model: String, skipping failed: Set<Item.ID>
    ) async throws -> [Item.ID: LinkPreviewOCR] {
        try await read { db in
            let filter: SQL = items.isEmpty ? "embedded_model = \(model)" : "id IN \(items.map(\.rawValue))"
            let statement = try db.makeStatement(literal: """
                SELECT id FROM items WHERE kind = 'link' AND ocr IS NULL AND \(filter) ORDER BY row DESC
                """)
            let rows = try String.fetchCursor(statement)
            let limit = items.isEmpty ? Indexer.pictureBatch : items.count
            var previews: [Item.ID: LinkPreviewOCR] = [:]
            while previews.count < limit, let id = try rows.next() {
                let item = Item.ID(rawValue: id)
                if !failed.contains(item) {
                    previews[item] = try LinkPreviewOCR(db, item: item)
                }
            }
            return previews
        }
    }

    func savePreviewText(_ results: [(LinkPreviewOCR, String)]) throws {
        try write(syncing: false) { db in
            let update = try db.cachedStatement(sql: "UPDATE items SET ocr = ? WHERE id = ? AND kind = 'link' AND ocr IS NULL")
            for (preview, text) in results where try LinkPreviewOCR(db, item: preview.item) == preview {
                try update.execute(arguments: [text, preview.item.rawValue])
            }
        }
    }
}
