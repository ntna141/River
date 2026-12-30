import Foundation
import GRDB

enum Docs {
    static let alwaysCompactBelow = 1024

    struct Stored {
        let version: Data
        let snapshot: Int
        let pending: Int
    }

    static func load(_ db: Database, _ id: Item.ID, author: UInt64) throws -> (doc: ItemDoc, stored: Stored) {
        guard let data = try Items.data(db, id) else {
            throw LibraryError.unknownItem(id)
        }
        let pending = data.edits.reduce(0) { $0 + $1.count }
        do {
            let doc = try ItemDoc(id, saved: [data.snapshot] + data.edits, author: author)
            return (doc, Stored(version: doc.version, snapshot: data.snapshot.count, pending: pending))
        } catch {
            log.error(
                "item \(id.rawValue, privacy: .public) is unreadable (\(data.snapshot.count + pending) bytes): \(String(describing: error), privacy: .public)"
            )
            throw LibraryError.corrupt(id)
        }
    }

    static func save(_ db: Database, _ doc: ItemDoc, over stored: Stored?, undatedEdit: Date? = nil) throws {
        let item = try doc.item
        if let stored {
            let edit = try doc.changesSinceLoaded()
            if stored.snapshot < alwaysCompactBelow || stored.pending + edit.count >= stored.snapshot {
                try Items.compact(db, doc.id, snapshot: doc.snapshot())
            } else {
                try Items.append(db, doc.id, edit)
            }
            try Items.setVersion(db, doc.id, doc.version)
        } else {
            try Items.insert(db, doc.id, snapshot: doc.snapshot(), version: doc.version)
        }
        try Items.update(db, item, at: Date(), undatedEdit: undatedEdit)
        try AppIconStore.copy(db, from: doc)
        try copyFileText(db, from: doc)
    }

    static func replace(_ db: Database, with doc: ItemDoc, undatedEdit: Date? = nil) throws {
        let item = try doc.item
        try Items.compact(db, doc.id, snapshot: doc.snapshot())
        try Items.setVersion(db, doc.id, doc.version)
        try Items.update(db, item, at: Date(), undatedEdit: undatedEdit)
        try AppIconStore.copy(db, from: doc)
        try copyFileText(db, from: doc)
    }

    static func copyFileText(_ db: Database, from doc: ItemDoc) throws {
        let files = try Files.ids(db, item: doc.id)
        guard !files.isEmpty else { return }
        let text = doc.fileText
        for file in files where try Files.replaceText(db, text[file] ?? [:], of: file) {
            try Items.fileChanged(db, file, at: Date())
        }
    }
}
