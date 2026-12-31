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
            saveRecords: try CloudStore.pendingSaves(db).map(\.recordID),
            deleteRecords: try CloudStore.pendingDeletes(db).map(\.recordID)
        )
    }

    static func record(
        _ db: Database, _ recordID: CKRecord.ID, author: UInt64, outbox: URL, location: (FileID) -> URL
    ) throws -> CKRecord? {
        guard let key = CloudKey(recordID),
              try CloudStore.isReady(db, key),
              let info = try CloudStore.info(db, key),
              let record = try build(db, key, cloud: info.cloud, author: author, outbox: outbox, location: location)
        else { return nil }
        Records.setRevision(info.revision, on: record)
        return record
    }

    static func received(
        _ db: Database, modified: [CKRecord], deleted: [CKRecord.ID], author: UInt64, model: String? = nil,
        pictures: Bool = false, location: (FileID) -> URL
    ) throws -> Outcome {
        var outcome = Outcome()
        for kind in RecordKind.allCases {
            for record in modified where record.recordType == kind.rawValue && record.recordID.zoneID == Records.zone {
                guard let key = CloudKey(record.recordID), key.kind == kind else { continue }
                try ingest(
                    db, key, record, fromConflict: false, author: author, model: model, pictures: pictures,
                    location: location, &outcome
                )
            }
        }
        for recordID in deleted where recordID.zoneID == Records.zone {
            guard let key = CloudKey(recordID) else { continue }
            try removeLocal(db, key, pictures: pictures, &outcome)
            try CloudStore.remove(db, key)
        }
        try drainWaiting(db, author: author, model: model, pictures: pictures, &outcome)
        try appendPendingDeletes(db, &outcome)
        return outcome
    }

    static func missingFiles(_ db: Database, _ modified: [CKRecord]) throws -> [(id: FileID, contents: URL)] {
        try modified.compactMap { record in
            guard record.recordID.zoneID == Records.zone, let remote = Records.remoteFile(record), let contents = remote.contents,
                  try !Files.exists(db, remote.id),
                  try !isBlockedByDelete(db, .file(remote.id), parent: .item(remote.item))
            else { return nil }
            return (remote.id, contents)
        }
    }

    static func outdated(_ db: Database, _ listed: [CloudTag]) throws -> [CKRecord.ID] {
        try listed.compactMap { record in
            guard let key = CloudKey(record.id) else { return nil }
            guard let info = try CloudStore.info(db, key) else { return record.id }
            if info.deleted {
                return nil
            }
            return info.cloud.flatMap(Records.changeTag) == record.tag ? nil : record.id
        }
    }

    static func sent(
        _ db: Database, saved: [CKRecord], failedSaves: [(CKRecord.ID, CKError)], deleted: [CKRecord.ID],
        failedDeletes: [(CKRecord.ID, CKError)], author: UInt64, model: String? = nil, pictures: Bool = false,
        location: (FileID) -> URL
    ) throws -> Outcome {
        var outcome = Outcome()
        for record in saved {
            guard let key = CloudKey(record.recordID) else { continue }
            guard let info = try CloudStore.info(db, key), !info.deleted else {
                try CloudStore.oweDelete(db, key)
                outcome.changes.deleteRecords.append(record.recordID)
                continue
            }
            let confirmed = try CloudStore.confirm(
                db, key, uploaded: Records.revision(of: record), cloud: Records.systemFields(record)
            )
            if confirmed.needsUpload {
                outcome.changes.saveRecords.append(record.recordID)
            }
            outcome.changes.saveRecords += confirmed.unblocked.map(\.recordID)
        }
        let isReset = failedSaves.contains { isDataReset($0.1) }
        if isReset {
            outcome.changes = try dataReset(db).changes
        }
        for (recordID, error) in failedSaves {
            guard let key = CloudKey(recordID) else { continue }
            if isReset, error.code == .zoneNotFound { continue }
            let info = try CloudStore.info(db, key)
            switch error.code {
            case .serverRecordChanged:
                guard let server = error.serverRecord else { continue }
                try ingest(
                    db, key, server, fromConflict: true, author: author, model: model, pictures: pictures,
                    location: location, &outcome
                )
            case .zoneNotFound:
                if key.kind == .item, info?.cloud != nil {
                    try zoneDeleted(db, &outcome)
                    continue
                }
                outcome.changes.saveZones = [Records.zone]
                outcome.changes.saveRecords.append(recordID)
            case .unknownItem:
                if info?.cloud != nil {
                    try removeLocal(db, key, pictures: pictures, &outcome)
                    try CloudStore.remove(db, key)
                }
            case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable, .requestRateLimited,
                 .notAuthenticated, .accountTemporarilyUnavailable, .operationCancelled, .referenceViolation:
                continue
            default:
                log.fault(
                    "could not upload \(recordID.recordName, privacy: .public): \(String(describing: error), privacy: .public)"
                )
            }
        }
        let gone = deleted + failedDeletes.filter { $0.1.code == .unknownItem || $0.1.code == .zoneNotFound }.map(\.0)
        for recordID in gone {
            if let key = CloudKey(recordID) {
                try CloudStore.clearDelete(db, key)
            }
        }
        try appendPendingDeletes(db, &outcome)
        return outcome
    }

    private static func appendPendingDeletes(_ db: Database, _ outcome: inout Outcome) throws {
        let existingDeletes = Set(outcome.changes.deleteRecords)
        for key in try CloudStore.pendingDeletes(db) where !existingDeletes.contains(key.recordID) {
            outcome.changes.deleteRecords.append(key.recordID)
        }
    }

    static func signedIn(_ db: Database, _ user: String) throws -> Outcome {
        if let last = try SyncState.user(db), last != user {
            return try switched(db, to: user)
        }
        try SyncState.saveUser(db, user)
        return Outcome(changes: try pending(db))
    }

    static func switched(_ db: Database, to user: String) throws -> Outcome {
        try CloudStore.forgetCloud(db, uploadAgain: false)
        try SyncState.saveUser(db, user)
        return Outcome()
    }

    static func zoneDeleted(_ db: Database) throws -> Outcome {
        var outcome = Outcome()
        try zoneDeleted(db, &outcome)
        return outcome
    }

    private static func isDataReset(_ error: CKError) -> Bool {
        error.code == .zoneNotFound && (error.userInfo[CKErrorUserDidResetEncryptedDataKey] as? NSNumber)?.boolValue == true
    }

    static func dataReset(_ db: Database) throws -> Outcome {
        try CloudStore.forgetCloud(db, uploadAgain: true)
        var changes = try pending(db)
        changes.saveZones = [Records.zone]
        return Outcome(changes: changes)
    }

    private static func zoneDeleted(_ db: Database, _ outcome: inout Outcome) throws {
        for kind in [RecordKind.item, RecordKind.tag] {
            for key in try CloudStore.uploaded(db, kind: kind) {
                try removeLocal(db, key, pictures: false, &outcome)
                try CloudStore.remove(db, key)
            }
        }
        try CloudStore.forgetCloud(db, uploadAgain: true)
        outcome.changes = try pending(db)
    }

    private static func build(
        _ db: Database, _ key: CloudKey, cloud: Data?, author: UInt64, outbox: URL, location: (FileID) -> URL
    ) throws -> CKRecord? {
        switch key {
        case .item(let id):
            let doc = try Docs.load(db, id, author: author).doc
            return try Records.record(id, cloud: cloud, document: doc.snapshot(), outbox: outbox)
        case .tag(let id):
            guard let stored = try Tags.tag(db, id) else { return nil }
            return Records.record(stored, cloud: cloud)
        case .file(let id):
            guard let stored = try Files.file(db, id) else { return nil }
            return Records.record(stored, cloud: cloud, contents: location(id))
        case .link(let item, let tag):
            guard let kind = try Tags.linkKind(db, item, tag) else { return nil }
            return Records.linkRecord(item: item, tag: tag, kind: kind, cloud: cloud)
        case .vectors(let item):
            guard let stored = try Vectors.stored(db, item: item) else { return nil }
            return try Records.record(
                item, vectors: Records.StoredVectors(model: stored.model, chunks: stored.chunks),
                cloud: cloud, outbox: outbox
            )
        }
    }

    private static func isBlockedByDelete(_ db: Database, _ key: CloudKey, parent: CloudKey? = nil) throws -> Bool {
        if try CloudStore.isDeleted(db, key) { return true }
        if let parent = parent ?? key.parent, try CloudStore.isDeleted(db, parent) { return true }
        if let parent2 = key.parent2, try CloudStore.isDeleted(db, parent2) { return true }
        return false
    }

    private static func adoptConflict(_ db: Database, _ key: CloudKey, cloud: Data, _ outcome: inout Outcome) throws {
        try CloudStore.confirmReceived(db, key, cloud: cloud, stillDirty: true)
        outcome.changes.saveRecords.append(key.recordID)
    }

    private static func ingest(
        _ db: Database, _ key: CloudKey, _ record: CKRecord, fromConflict: Bool,
        author: UInt64, model: String?, pictures: Bool, location: (FileID) -> URL, _ outcome: inout Outcome
    ) throws {
        guard try !isBlockedByDelete(db, key) else { return }
        if fromConflict {
            log.notice("resolving conflict for \(key.recordName, privacy: .public)")
        }
        switch key {
        case .item(let id):
            try applyItem(db, id, record, author: author, pictures: pictures, &outcome)
        case .tag:
            if fromConflict {
                try adoptConflict(db, key, cloud: Records.systemFields(record), &outcome)
            } else {
                try applyTag(db, record, &outcome)
            }
        case .file:
            if fromConflict {
                try adoptConflict(db, key, cloud: Records.systemFields(record), &outcome)
            } else {
                try applyFile(db, record, author: author, pictures: pictures, location: location, &outcome)
            }
        case .link(let item, let tag):
            let kind = Records.remoteLinkKind(record)
            let cloud = Records.systemFields(record)
            if fromConflict {
                let merged = try Tags.mergeLink(db, item, tag, kind: kind)
                if merged.changed {
                    outcome.touched = true
                }
                try CloudStore.confirmReceived(db, key, cloud: cloud, stillDirty: merged.keptLocal)
                if merged.keptLocal {
                    outcome.changes.saveRecords.append(key.recordID)
                }
            } else {
                try attachLinkOrWait(db, item: item, tag: tag, kind: kind, cloud: cloud, &outcome)
            }
        case .vectors(let item):
            try applyVectors(db, item: item, record: record, fromConflict: fromConflict, model: model, pictures: pictures, &outcome)
        }
    }

    private static func removeLocal(_ db: Database, _ key: CloudKey, pictures: Bool, _ outcome: inout Outcome) throws {
        switch key {
        case .item(let id):
            outcome.removedFiles += try Files.stored(db, item: id)
            if try Items.exists(db, id) {
                try Items.delete(db, id)
                outcome.touched = true
            }
        case .tag(let id):
            if try Tags.delete(db, id) {
                outcome.touched = true
            }
        case .file(let id):
            let item = try Files.file(db, id)?.item
            if try Files.delete(db, id) {
                outcome.removedFiles.append(id)
                outcome.touched = true
            }
            if let item {
                try reconcileVectors(db, item: item, pictures: pictures)
            }
            if try CloudStore.removeWaiting(db, key) {
                outcome.removedFiles.append(id)
            }
        case .link(let item, let tag):
            if try Tags.unlink(db, item, tag) {
                outcome.touched = true
            }
        case .vectors(let item):
            _ = try Vectors.set(db, item: item, model: "", chunks: [])
            try reconcileVectors(db, item: item, pictures: pictures)
            log.notice("cleared vectors for \(item.rawValue, privacy: .public) after remote delete")
        }
    }

    private static func applyItem(
        _ db: Database, _ id: Item.ID, _ record: CKRecord, author: UInt64, pictures: Bool, _ outcome: inout Outcome
    ) throws {
        let remote: ItemDoc
        do {
            guard let bytes = Records.document(record) else { throw LibraryError.corrupt(id) }
            remote = try ItemDoc(id, saved: [bytes], author: author)
            _ = try remote.item
        } catch {
            log.error("ignored an unreadable record for \(id.rawValue, privacy: .public)")
            return
        }
        let mergedVersion: Data
        if try Items.exists(db, id) {
            let local: (doc: ItemDoc, stored: Docs.Stored)
            do {
                local = try Docs.load(db, id, author: author)
            } catch {
                return
            }
            let seen = local.doc.document.oplogVv()
            let received = record.modificationDate ?? Date()
            if try !local.doc.merge(remote) {
                let isUndated = try remote.edited == local.doc.edited && remote.item.text != local.doc.item.text
                try Docs.replace(db, with: remote, undatedEdit: isUndated ? received : nil)
                mergedVersion = remote.version
                outcome.touched = true
            } else {
                if local.doc.version != local.stored.version {
                    try Docs.save(db, local.doc, over: local.stored, undatedEdit: remote.hasUndatedEdit(since: seen) ? received : nil)
                    outcome.touched = true
                }
                mergedVersion = local.doc.version
            }
        } else {
            try Docs.save(db, remote, over: nil)
            mergedVersion = remote.version
            outcome.touched = true
        }
        let stillDirty = mergedVersion != remote.version
        try CloudStore.confirmReceived(db, .item(id), cloud: Records.systemFields(record), stillDirty: stillDirty)
        try reconcileVectors(db, item: id, pictures: pictures)
        if stillDirty {
            outcome.changes.saveRecords.append(record.recordID)
        }
    }

    private static func applyTag(_ db: Database, _ record: CKRecord, _ outcome: inout Outcome) throws {
        guard let remote = Records.remoteTag(record) else {
            log.error("ignored an unreadable tag record \(record.recordID.recordName, privacy: .public)")
            return
        }
        let key = CloudKey.tag(remote.id)
        let cloud = Records.systemFields(record)
        let exists = try Tags.tag(db, remote.id) != nil
        if exists, try CloudStore.info(db, key)?.needsUpload == true {
            try CloudStore.confirmReceived(db, key, cloud: cloud, stillDirty: true)
            return
        }
        if let twin = try Tags.id(db, named: remote.name), twin != remote.id {
            guard remote.id < twin else {
                if exists {
                    try mergeTagsLocal(db, loser: remote.id, into: twin)
                    outcome.changes = try pending(db)
                    outcome.touched = true
                }
                return
            }
            let moved = try Tags.links(db, tagged: twin)
            try CloudStore.markDeleted(db, .tag(twin))
            _ = try Tags.delete(db, twin)
            try upsertTag(db, remote, exists: exists, cloud: cloud)
            try linkMoved(db, links: moved, to: remote.id)
            outcome.changes = try pending(db)
        } else {
            try upsertTag(db, remote, exists: exists, cloud: cloud)
        }
        outcome.touched = true
    }

    private static func upsertTag(_ db: Database, _ remote: StoredTag, exists: Bool, cloud: Data) throws {
        if exists {
            _ = try Tags.update(db, remote.id, name: remote.name, created: remote.created)
        } else {
            try Tags.insert(db, remote)
        }
        try CloudStore.confirmReceived(db, .tag(remote.id), cloud: cloud)
    }

    private static func mergeTagsLocal(_ db: Database, loser: String, into winner: String) throws {
        let moved = try Tags.links(db, tagged: loser)
        try linkMoved(db, links: moved, to: winner)
        try CloudStore.markDeleted(db, .tag(loser))
        _ = try Tags.delete(db, loser)
    }

    private static func linkMoved(_ db: Database, links: [(item: Item.ID, kind: TagLinkKind)], to tag: String) throws {
        for entry in links where try Tags.mergeLink(db, entry.item, tag, kind: entry.kind).changed {
            try CloudStore.markDirty(db, .link(item: entry.item, tag: tag))
        }
    }

    private static func attachLinkOrWait(
        _ db: Database, item: Item.ID, tag: String, kind: TagLinkKind, cloud: Data, _ outcome: inout Outcome
    ) throws {
        let key = CloudKey.link(item: item, tag: tag)
        guard try !isBlockedByDelete(db, key) else { return }
        if try Items.exists(db, item), try Tags.tag(db, tag) != nil {
            let merged = try Tags.mergeLink(db, item, tag, kind: kind)
            try CloudStore.confirmReceived(db, key, cloud: cloud, stillDirty: merged.keptLocal)
            if merged.changed {
                outcome.touched = true
            }
            if merged.keptLocal {
                outcome.changes.saveRecords.append(key.recordID)
            }
        } else {
            try CloudStore.wait(
                db, key, parent: .item(item), parent2: .tag(tag), payload: Data([UInt8(kind.rawValue)]), cloud: cloud
            )
        }
    }

    private static func applyFile(
        _ db: Database, _ record: CKRecord, author: UInt64, pictures: Bool, location: (FileID) -> URL, _ outcome: inout Outcome
    ) throws {
        guard let remote = Records.remoteFile(record) else {
            log.error("ignored an unreadable file record \(record.recordID.recordName, privacy: .public)")
            return
        }
        let key = CloudKey.file(remote.id)
        guard try !CloudStore.isDeleted(db, .item(remote.item)) else { return }
        let cloud = Records.systemFields(record)
        if try Files.exists(db, remote.id) {
            if try CloudStore.info(db, key)?.needsUpload == true {
                try CloudStore.confirmReceived(db, key, parent: .item(remote.item), cloud: cloud, stillDirty: true)
            } else {
                try Files.update(db, remote.id, name: remote.name, type: remote.type, crop: remote.crop)
                try CloudStore.confirmReceived(db, key, parent: .item(remote.item), cloud: cloud)
                try Items.fileChanged(db, remote.id, at: Date())
                try reconcileVectors(db, item: remote.item, pictures: pictures)
                outcome.touched = true
            }
            return
        }
        guard remote.contents != nil else {
            log.error("file record \(record.recordID.recordName, privacy: .public) arrived without its contents")
            return
        }
        let size = (try location(remote.id).resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        try attachFileOrWait(db, remote, size: size, cloud: cloud, author: author, pictures: pictures, &outcome)
    }

    private static func attachFileOrWait(
        _ db: Database, _ file: Records.RemoteFile, size: Int64, cloud: Data, author: UInt64, pictures: Bool,
        _ outcome: inout Outcome
    ) throws {
        let key = CloudKey.file(file.id)
        guard try !isBlockedByDelete(db, key, parent: .item(file.item)) else { return }
        guard try Items.exists(db, file.item) else {
            let payload = try JSONEncoder().encode(Records.WaitingFile(file, size: size))
            try CloudStore.wait(db, key, parent: .item(file.item), payload: payload, cloud: cloud)
            return
        }
        try Files.insert(db, file.id, item: file.item, name: file.name, type: file.type, size: size, crop: file.crop)
        try CloudStore.confirmReceived(db, key, parent: .item(file.item), cloud: cloud)
        if let doc = try? Docs.load(db, file.item, author: author).doc {
            try Docs.copyFileText(db, from: doc)
        }
        try reconcileVectors(db, item: file.item, pictures: pictures)
        outcome.touched = true
    }

    private static func applyVectors(
        _ db: Database, item: Item.ID, record: CKRecord, fromConflict: Bool, model: String?, pictures: Bool,
        _ outcome: inout Outcome
    ) throws {
        let key = CloudKey.vectors(item)
        let cloud = Records.systemFields(record)
        guard let payload = Records.vectorsPayload(record), let remote = Records.decodeVectors(payload) else {
            log.error("ignored an unreadable vectors record \(record.recordID.recordName, privacy: .public)")
            if fromConflict {
                try adoptConflict(db, key, cloud: cloud, &outcome)
            }
            return
        }
        try attachVectorsOrWait(
            db, item: item, remote: remote, payload: payload, cloud: cloud,
            fromConflict: fromConflict, model: model, pictures: pictures, &outcome
        )
    }

    private static func attachVectorsOrWait(
        _ db: Database, item: Item.ID, remote: Records.StoredVectors, payload: Data, cloud: Data,
        fromConflict: Bool, model: String?, pictures: Bool, _ outcome: inout Outcome
    ) throws {
        let key = CloudKey.vectors(item)
        guard try !isBlockedByDelete(db, key) else { return }
        if let model, model != remote.model {
            log.notice("ignored vectors for \(item.rawValue, privacy: .public) from model \(remote.model, privacy: .public)")
            if fromConflict {
                try adoptConflict(db, key, cloud: cloud, &outcome)
            }
            return
        }
        let chunks = remote.restored
        guard let parts = try Items.parts(db, item, pictures: pictures) else {
            if fromConflict {
                try adoptConflict(db, key, cloud: cloud, &outcome)
                return
            }
            try CloudStore.wait(db, key, parent: .item(item), payload: payload, cloud: cloud)
            log.notice("vectors for \(item.rawValue, privacy: .public) waiting on item")
            return
        }
        for file in Set(chunks.compactMap(\.filePage?.file)) {
            if try CloudStore.isDeleted(db, .file(file)) {
                log.notice("dropped vectors for \(item.rawValue, privacy: .public) referencing deleted file")
                if fromConflict {
                    try adoptConflict(db, key, cloud: cloud, &outcome)
                }
                return
            }
            if try !Files.exists(db, file) {
                if fromConflict {
                    try adoptConflict(db, key, cloud: cloud, &outcome)
                    return
                }
                try CloudStore.wait(db, key, parent: .item(item), parent2: .file(file), payload: payload, cloud: cloud)
                log.notice("vectors for \(item.rawValue, privacy: .public) waiting on file \(file.rawValue, privacy: .public)")
                return
            }
        }
        let optionalPicture = pictures ? nil : try Items.optionalPicture(db, item)
        let incomingCovers = Vectors.covers(chunks, parts: parts, optionalPicture: optionalPicture)
        let existing = try Vectors.stored(db, item: item)
        let existingCovers = existing.map { Vectors.covers($0.chunks, parts: parts, optionalPicture: optionalPicture) } ?? false
        let isLocalDirty = try CloudStore.info(db, key)?.needsUpload == true
        let isSubsetOfExisting = existing.map { stored in
            let current = Set(stored.chunks.map(\.fingerprint))
            return chunks.allSatisfy { current.contains($0.fingerprint) }
        } ?? false
        if !incomingCovers, existingCovers, isLocalDirty || isSubsetOfExisting {
            try adoptConflict(db, key, cloud: cloud, &outcome)
            log.notice("kept complete local vectors for \(item.rawValue, privacy: .public)")
            return
        }
        _ = try Vectors.set(db, item: item, model: remote.model, chunks: chunks)
        try CloudStore.confirmReceived(db, key, cloud: cloud)
        try reconcileVectors(db, item: item, pictures: pictures)
        log.notice("\(incomingCovers ? "applied" : "stored partial", privacy: .public) vectors for \(item.rawValue, privacy: .public)")
    }

    private static func reconcileVectors(_ db: Database, item: Item.ID, pictures: Bool) throws {
        guard let parts = try Items.parts(db, item, pictures: pictures) else { return }
        let optionalPicture = pictures ? nil : try Items.optionalPicture(db, item)
        if let stored = try Vectors.stored(db, item: item),
           Vectors.covers(stored.chunks, parts: parts, optionalPicture: optionalPicture) {
            try Items.setEmbedded(db, item, model: stored.model)
        } else {
            try Items.setEmbedded(db, item, model: nil)
        }
    }

    private static func drainWaiting(
        _ db: Database, author: UInt64, model: String?, pictures: Bool, _ outcome: inout Outcome
    ) throws {
        let order = Dictionary(uniqueKeysWithValues: RecordKind.allCases.enumerated().map { ($0.element, $0.offset) })
        while true {
            let ready = try CloudStore.readyWaiting(db).sorted { (order[$0.key.kind] ?? 0) < (order[$1.key.kind] ?? 0) }
            guard !ready.isEmpty else { return }
            for waiting in ready {
                try CloudStore.removeWaiting(db, waiting.key)
                switch waiting.key {
                case .file(let id):
                    if case let .item(item)? = CloudKey(recordName: waiting.parent),
                       let decoded = try? JSONDecoder().decode(Records.WaitingFile.self, from: waiting.payload) {
                        try attachFileOrWait(
                            db, decoded.remote(id: id, item: item), size: decoded.size,
                            cloud: waiting.cloud, author: author, pictures: pictures, &outcome
                        )
                    } else {
                        log.error("dropped an unreadable waiting file \(waiting.key.recordName, privacy: .public)")
                    }
                case .link(let item, let tag):
                    let kind = waiting.payload.first.flatMap { TagLinkKind(rawValue: Int($0)) } ?? .manual
                    try attachLinkOrWait(db, item: item, tag: tag, kind: kind, cloud: waiting.cloud, &outcome)
                case .vectors(let item):
                    if let remote = Records.decodeVectors(waiting.payload) {
                        try attachVectorsOrWait(
                            db, item: item, remote: remote, payload: waiting.payload,
                            cloud: waiting.cloud, fromConflict: false, model: model, pictures: pictures, &outcome
                        )
                    } else {
                        log.error("dropped unreadable waiting vectors \(waiting.key.recordName, privacy: .public)")
                    }
                case .item, .tag:
                    break
                }
            }
        }
    }
}
