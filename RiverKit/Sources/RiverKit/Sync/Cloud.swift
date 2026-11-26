import CloudKit
import Foundation
import GRDB

enum Cloud {
    struct Outcome {
        var changes = CloudChanges()
        var touched = false
        var removedFiles: [FileID] = []
    }

    static func pending(_ db: Database) throws -> CloudChanges {
        CloudChanges(
            saveRecords: try ItemState.needingUpload(db).map(Records.id),
            deleteRecords: try CloudDeletes.all(db).map(Records.id)
        )
    }

    static func record(_ db: Database, _ recordID: CKRecord.ID, author: UInt64, outbox: URL) throws -> CKRecord? {
        let id = Records.item(recordID)
        guard try ItemState.needsUpload(db, id), try !CloudDeletes.contains(db, id) else { return nil }
        let doc = try Docs.load(db, id, author: author).doc
        return try Records.record(
            id, cloud: try ItemState.cloud(db, id), document: doc.snapshot(), version: doc.version, outbox: outbox
        )
    }

    static func received(
        _ db: Database, modified: [CKRecord], deleted: [CKRecord.ID], author: UInt64
    ) throws -> Outcome {
        var outcome = Outcome()
        for record in modified where record.recordType == Records.type && record.recordID.zoneID == Records.zone {
            try merge(db, record, author: author, &outcome)
        }
        for recordID in deleted where recordID.zoneID == Records.zone {
            try remove(db, Records.item(recordID), &outcome)
        }
        return outcome
    }

    static func sent(
        _ db: Database, saved: [CKRecord], failedSaves: [(CKRecord.ID, CKError)], deleted: [CKRecord.ID],
        failedDeletes: [(CKRecord.ID, CKError)], author: UInt64
    ) throws -> Outcome {
        var outcome = Outcome()
        for record in saved {
            let id = Records.item(record.recordID)
            guard try Items.exists(db, id) else {
                try CloudDeletes.add(db, id)
                outcome.changes.deleteRecords.append(record.recordID)
                continue
            }
            try ItemState.confirm(db, id, uploaded: Records.version(record), cloud: Records.systemFields(record))
            if try ItemState.needsUpload(db, id) {
                outcome.changes.saveRecords.append(record.recordID)
            }
        }
        for (recordID, error) in failedSaves {
            let id = Records.item(recordID)
            switch error.code {
            case .serverRecordChanged:
                guard let server = error.serverRecord else { continue }
                try merge(db, server, author: author, &outcome)
            case .zoneNotFound:
                if try ItemState.cloud(db, id) != nil {
                    try zoneDeleted(db, &outcome)
                    continue
                }
                outcome.changes.saveZones = [Records.zone]
                outcome.changes.saveRecords.append(recordID)
            case .unknownItem:
                try remove(db, id, &outcome)
            case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable, .requestRateLimited,
                 .notAuthenticated, .accountTemporarilyUnavailable, .operationCancelled:
                continue
            default:
                log.fault(
                    "could not upload \(recordID.recordName, privacy: .public): \(String(describing: error), privacy: .public)"
                )
            }
        }
        for recordID in deleted {
            try CloudDeletes.remove(db, Records.item(recordID))
        }
        for (recordID, error) in failedDeletes {
            if error.code == .unknownItem || error.code == .zoneNotFound {
                try CloudDeletes.remove(db, Records.item(recordID))
            }
        }
        return outcome
    }

    static func signedIn(_ db: Database, _ user: String) throws -> Outcome {
        if let last = try SyncState.user(db), last != user {
            return try switched(db, to: user)
        }
        try SyncState.saveUser(db, user)
        return Outcome(changes: try pending(db))
    }

    static func switched(_ db: Database, to user: String) throws -> Outcome {
        try ItemState.forgetCloud(db, uploadAgain: false)
        try CloudDeletes.removeAll(db)
        try SyncState.saveUser(db, user)
        return Outcome()
    }

    static func zoneDeleted(_ db: Database) throws -> Outcome {
        var outcome = Outcome()
        try zoneDeleted(db, &outcome)
        return outcome
    }

    static func dataReset(_ db: Database) throws -> Outcome {
        try ItemState.forgetCloud(db, uploadAgain: true)
        try CloudDeletes.removeAll(db)
        var changes = try pending(db)
        changes.saveZones = [Records.zone]
        return Outcome(changes: changes)
    }

    private static func zoneDeleted(_ db: Database, _ outcome: inout Outcome) throws {
        for id in try ItemState.uploaded(db) {
            try remove(db, id, &outcome)
        }
        try CloudDeletes.removeAll(db)
        outcome.changes = try pending(db)
    }

    private static func remove(_ db: Database, _ id: Item.ID, _ outcome: inout Outcome) throws {
        outcome.removedFiles += try Files.stored(db, item: id)
        if try Items.exists(db, id) {
            try Items.delete(db, id)
            outcome.touched = true
        }
        try CloudDeletes.remove(db, id)
    }

    private static func merge(_ db: Database, _ record: CKRecord, author: UInt64, _ outcome: inout Outcome) throws {
        let id = Records.item(record.recordID)
        guard try !CloudDeletes.contains(db, id) else { return }
        let remote: ItemDoc
        do {
            guard let bytes = Records.document(record) else { throw LibraryError.corrupt(id) }
            remote = try ItemDoc(id, saved: [bytes], author: author)
            _ = try remote.item
        } catch {
            log.error("ignored an unreadable record for \(id.rawValue, privacy: .public)")
            return
        }
        if try Items.exists(db, id) {
            let local: (doc: ItemDoc, stored: Docs.Stored)
            do {
                local = try Docs.load(db, id, author: author)
            } catch {
                return
            }
            if try !local.doc.merge(remote) {
                try Docs.replace(db, with: remote)
                outcome.touched = true
            } else if local.doc.version != local.stored.version {
                try Docs.save(db, local.doc, over: local.stored)
                outcome.touched = true
            }
        } else {
            try Docs.save(db, remote, over: nil)
            outcome.touched = true
        }
        try ItemState.confirm(db, id, uploaded: remote.version, cloud: Records.systemFields(record))
        if try ItemState.needsUpload(db, id) {
            outcome.changes.saveRecords.append(record.recordID)
        }
    }
}
