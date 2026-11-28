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
            saveRecords: try ItemState.needingUpload(db).map(Records.id) + FileState.needingUpload(db).map(Records.id),
            deleteRecords: try CloudDeletes.all(db).map(Records.id) + FileDeletes.all(db).map(Records.id)
        )
    }

    static func record(
        _ db: Database, _ recordID: CKRecord.ID, author: UInt64, outbox: URL, location: (FileID) -> URL
    ) throws -> CKRecord? {
        if let file = Records.file(recordID) {
            guard try FileState.needsUpload(db, file), try !FileDeletes.contains(db, file),
                  let stored = try FileState.file(db, file), try ItemState.cloud(db, stored.item) != nil
            else { return nil }
            let record = Records.record(stored, cloud: try FileState.cloud(db, file), contents: location(file))
            record.encryptedValues["version"] = stored.version
            return record
        }
        let id = Records.item(recordID)
        guard try ItemState.needsUpload(db, id), try !CloudDeletes.contains(db, id) else { return nil }
        let doc = try Docs.load(db, id, author: author).doc
        return try Records.record(
            id, cloud: try ItemState.cloud(db, id), document: doc.snapshot(), version: doc.version, outbox: outbox
        )
    }

    static func received(
        _ db: Database, modified: [CKRecord], deleted: [CKRecord.ID], author: UInt64, location: (FileID) -> URL
    ) throws -> Outcome {
        var outcome = Outcome()
        for record in modified where record.recordType == Records.type && record.recordID.zoneID == Records.zone {
            try merge(db, record, author: author, &outcome)
        }
        for record in modified where record.recordType == Records.fileType && record.recordID.zoneID == Records.zone {
            try receiveFile(db, record, author: author, location: location, &outcome)
        }
        for recordID in deleted where recordID.zoneID == Records.zone {
            if let file = Records.file(recordID) {
                try removeFile(db, file, &outcome)
            } else {
                try remove(db, Records.item(recordID), &outcome)
            }
        }
        return outcome
    }

    static func sent(
        _ db: Database, saved: [CKRecord], failedSaves: [(CKRecord.ID, CKError)], deleted: [CKRecord.ID],
        failedDeletes: [(CKRecord.ID, CKError)], author: UInt64
    ) throws -> Outcome {
        var outcome = Outcome()
        for record in saved {
            if let file = Records.file(record.recordID) {
                try sentFile(db, file, record, &outcome)
                continue
            }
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
            outcome.changes.saveRecords += try FileState.needingUpload(db, item: id).map(Records.id)
        }
        for (recordID, error) in failedSaves {
            if let file = Records.file(recordID) {
                try failedFile(db, file, recordID, error, &outcome)
                continue
            }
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
            if let file = Records.file(recordID) {
                try FileDeletes.remove(db, file)
            } else {
                try CloudDeletes.remove(db, Records.item(recordID))
            }
        }
        for (recordID, error) in failedDeletes where error.code == .unknownItem || error.code == .zoneNotFound {
            if let file = Records.file(recordID) {
                try FileDeletes.remove(db, file)
            } else {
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
        try FileState.forgetCloud(db, uploadAgain: false)
        try CloudDeletes.removeAll(db)
        try FileDeletes.removeAll(db)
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
        try FileState.forgetCloud(db, uploadAgain: true)
        try CloudDeletes.removeAll(db)
        try FileDeletes.removeAll(db)
        var changes = try pending(db)
        changes.saveZones = [Records.zone]
        return Outcome(changes: changes)
    }

    private static func zoneDeleted(_ db: Database, _ outcome: inout Outcome) throws {
        for id in try ItemState.uploaded(db) {
            try remove(db, id, &outcome)
        }
        try FileState.forgetCloud(db, uploadAgain: true)
        try CloudDeletes.removeAll(db)
        try FileDeletes.removeAll(db)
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
            try WaitingFiles.attach(db, to: id)
            try Docs.copyFileText(db, from: remote)
            outcome.touched = true
        }
        try ItemState.confirm(db, id, uploaded: remote.version, cloud: Records.systemFields(record))
        if try ItemState.needsUpload(db, id) {
            outcome.changes.saveRecords.append(record.recordID)
        }
    }

    private static func receiveFile(
        _ db: Database, _ record: CKRecord, author: UInt64, location: (FileID) -> URL, _ outcome: inout Outcome
    ) throws {
        guard let remote = Records.remoteFile(record) else {
            log.error("ignored an unreadable file record \(record.recordID.recordName, privacy: .public)")
            return
        }
        guard try !FileDeletes.contains(db, remote.id), try !CloudDeletes.contains(db, remote.item) else { return }
        let cloud = Records.systemFields(record)
        if try Files.exists(db, remote.id) {
            if try FileState.needsUpload(db, remote.id) {
                try FileState.setCloud(db, remote.id, cloud)
            } else {
                try FileState.applyRemote(db, remote.id, name: remote.name, type: remote.type, crop: remote.crop, cloud: cloud)
                outcome.touched = true
            }
            return
        }
        guard let contents = remote.contents else {
            log.error("file record \(record.recordID.recordName, privacy: .public) arrived without its contents")
            return
        }
        let destination = location(remote.id)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: contents, to: destination)
        let size = (try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        if try Items.exists(db, remote.item) {
            try Files.insertReceived(db, remote, size: size, cloud: cloud)
            if let doc = try? Docs.load(db, remote.item, author: author).doc {
                try Docs.copyFileText(db, from: doc)
            }
            outcome.touched = true
        } else {
            try WaitingFiles.add(db, remote, size: size, cloud: cloud)
        }
    }

    private static func removeFile(_ db: Database, _ id: FileID, _ outcome: inout Outcome) throws {
        if try Files.delete(db, id) {
            outcome.removedFiles.append(id)
            outcome.touched = true
        }
        if try WaitingFiles.remove(db, id) {
            outcome.removedFiles.append(id)
        }
        try FileDeletes.remove(db, id)
    }

    private static func sentFile(_ db: Database, _ id: FileID, _ record: CKRecord, _ outcome: inout Outcome) throws {
        guard try Files.exists(db, id) else {
            try FileDeletes.add(db, id)
            outcome.changes.deleteRecords.append(record.recordID)
            return
        }
        let version: Int64 = record.encryptedValues["version"] ?? 0
        try FileState.confirm(db, id, uploaded: version, cloud: Records.systemFields(record))
        if try FileState.needsUpload(db, id) {
            outcome.changes.saveRecords.append(record.recordID)
        }
    }

    private static func failedFile(
        _ db: Database, _ id: FileID, _ recordID: CKRecord.ID, _ error: CKError, _ outcome: inout Outcome
    ) throws {
        switch error.code {
        case .serverRecordChanged:
            guard let server = error.serverRecord else { return }
            try FileState.setCloud(db, id, Records.systemFields(server))
            outcome.changes.saveRecords.append(recordID)
        case .zoneNotFound:
            outcome.changes.saveZones = [Records.zone]
            outcome.changes.saveRecords.append(recordID)
        case .unknownItem:
            if try FileState.cloud(db, id) != nil {
                try removeFile(db, id, &outcome)
            }
        case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable, .requestRateLimited,
             .notAuthenticated, .accountTemporarilyUnavailable, .operationCancelled, .referenceViolation:
            return
        default:
            log.fault("could not upload \(recordID.recordName, privacy: .public): \(String(describing: error), privacy: .public)")
        }
    }
}
