import CloudKit
import GRDB
import os

private let log = Logger(subsystem: "SyncedVector", category: "sync")

protocol SyncQueue: Sendable {
    func add(_ changes: QueueChanges)
}

struct QueueChanges: Equatable, Sendable {
    var saveRecords: [CKRecord.ID] = []
    var saveZones: [CKRecordZone.ID] = []
    var deleteZones: [CKRecordZone.ID] = []

    func apply(to engine: CKSyncEngine) {
        engine.state.add(pendingDatabaseChanges: deleteZones.map { .deleteZone($0) } + saveZones.map { .saveZone(CKRecordZone(zoneID: $0)) })
        engine.state.add(pendingRecordZoneChanges: saveRecords.map { .saveRecord($0) })
    }
}

final class Sync: SyncQueue {
    let engine: CKSyncEngine
    private let delegate: Delegate

    init(
        store: Store, containerID: String, automaticallySync: Bool = true,
        observe: (@Sendable (CKSyncEngine.Event) -> Void)? = nil
    ) throws {
        let saved = try store.writer.read { try SyncState.load($0) }
        delegate = Delegate(store: store, observe: observe)
        var configuration = CKSyncEngine.Configuration(
            database: CKContainer(identifier: containerID).privateCloudDatabase,
            stateSerialization: saved.flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) },
            delegate: delegate
        )
        configuration.automaticallySync = automaticallySync
        engine = CKSyncEngine(configuration)
        try delegate.pending().apply(to: engine)
    }

    func add(_ changes: QueueChanges) {
        changes.apply(to: engine)
    }
}

final class Delegate: CKSyncEngineDelegate {
    let store: Store
    private let observe: (@Sendable (CKSyncEngine.Event) -> Void)?
    private let fetchFailed = OSAllocatedUnfairLock(initialState: false)

    init(store: Store, observe: (@Sendable (CKSyncEngine.Event) -> Void)? = nil) {
        self.store = store
        self.observe = observe
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { recordID in
            let record = self.record(recordID)
            if record == nil {
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
            }
            return record
        }
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        observe?(event)
        do {
            switch event {
            case .stateUpdate(let update):
                try saveState(JSONEncoder().encode(update.stateSerialization))
            case .accountChange(let change):
                switch change.changeType {
                case .signIn(let current):
                    try signedIn(current.recordName).apply(to: syncEngine)
                case .switchAccounts(_, let current):
                    try switched(to: current.recordName)
                default:
                    break
                }
            case .fetchedDatabaseChanges(let fetched):
                let resets = fetched.deletions.filter { $0.reason == .encryptedDataReset }.map(\.zoneID)
                let deleted = fetched.deletions.filter { $0.reason != .encryptedDataReset }.map(\.zoneID)
                do {
                    try received(zoneDeletions: deleted, resets: resets).apply(to: syncEngine)
                } catch {
                    markFetchFailed()
                    throw error
                }
            case .fetchedRecordZoneChanges(let fetched):
                do {
                    try received(records: fetched.modifications.map(\.record))
                } catch {
                    markFetchFailed()
                    throw error
                }
            case .sentDatabaseChanges(let changes):
                try sent(zoneDeletes: changes.deletedZoneIDs, failures: changes.failedZoneDeletes).apply(to: syncEngine)
            case .sentRecordZoneChanges(let changes):
                try sent(records: changes.savedRecords, failures: changes.failedRecordSaves.map { ($0.record.recordID, $0.error) }).apply(to: syncEngine)
            default:
                break
            }
        } catch {
            log.error("Sync event failed: \(String(describing: error), privacy: .public)")
        }
    }

    func pending() throws -> QueueChanges {
        try store.writer.read { db in
            QueueChanges(
                saveRecords: try Documents.pending(db).map { Records.id(namespace: $0.namespace, document: $0.externalID) },
                deleteZones: try ZoneDeletes.all(db).map { CKRecordZone.ID(zoneName: $0) }
            )
        }
    }

    func signedIn(_ user: String) throws -> QueueChanges {
        let last = try store.writer.read { try SyncState.user($0) }
        if let last, last != user {
            try switched(to: user)
            return QueueChanges()
        }
        try store.writer.write { db in try SyncState.saveUser(db, user) }
        return try pending()
    }

    func switched(to user: String) throws {
        try store.writer.write { db in
            try Documents.forgetSync(db)
            try ZoneDeletes.removeAll(db)
            try SyncState.saveUser(db, user)
        }
    }

    func markFetchFailed() {
        fetchFailed.withLock { $0 = true }
    }

    func saveState(_ data: Data) throws {
        guard !fetchFailed.withLock({ $0 }) else { return }
        try store.writer.write { db in try SyncState.save(db, data) }
    }

    func record(_ recordID: CKRecord.ID) -> CKRecord? {
        try? store.writer.read { db in
            guard try !ZoneDeletes.contains(db, recordID.zoneID.zoneName),
                  let id = try documentID(db, recordID)
            else { return nil }
            return Records.record(
                id: recordID,
                systemFields: try Documents.systemFields(db, id: id),
                attributes: try Attributes.all(db, documentID: id)
            )
        }
    }

    func received(records: [CKRecord]) throws {
        try store.writer.write { db in
            var namespaces: [String: Namespace] = [:]
            for record in records {
                // The private database may hold other data of the app's; only our record type creates namespaces.
                guard record.recordType == Records.type else { continue }
                let name = record.recordID.zoneID.zoneName
                guard let namespace = try namespaces[name] ?? namespace(db, name, create: true) else { continue }
                namespaces[name] = namespace
                try receive(db, namespace, record)
            }
        }
    }

    func received(zoneDeletions deleted: [CKRecordZone.ID], resets: [CKRecordZone.ID]) throws -> QueueChanges {
        try store.writer.write { db in
            var queue = QueueChanges()
            for zoneID in deleted {
                try zoneGone(db, zoneID.zoneName)
            }
            for zoneID in resets {
                guard let namespace = try Namespaces.named(db, zoneID.zoneName) else { continue }
                try Documents.resetSync(db, namespaceID: namespace.id)
                queue.saveRecords += try Documents.externalIDs(db, namespaceID: namespace.id).map {
                    Records.id(namespace: zoneID.zoneName, document: $0)
                }
            }
            return queue
        }
    }

    func sent(zoneDeletes: [CKRecordZone.ID], failures: [CKRecordZone.ID: CKError]) throws -> QueueChanges {
        var deleted = Set(zoneDeletes.map(\.zoneName))
        for (zoneID, error) in failures {
            if error.code == .zoneNotFound {
                deleted.insert(zoneID.zoneName)
            } else {
                log.error("Zone delete failed for \(zoneID.zoneName, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
        guard !deleted.isEmpty else { return QueueChanges() }
        return try store.writer.write { db in
            for name in deleted {
                try ZoneDeletes.remove(db, name)
            }
            return QueueChanges(
                saveRecords: try Documents.pending(db)
                    .filter { deleted.contains($0.namespace) }
                    .map { Records.id(namespace: $0.namespace, document: $0.externalID) }
            )
        }
    }

    func sent(records saved: [CKRecord], failures: [(CKRecord.ID, CKError)]) throws -> QueueChanges {
        try store.writer.write { db in
            var queue = QueueChanges()
            for record in saved {
                guard let id = try documentID(db, record.recordID) else { continue }
                let sentAt = Records.changes(record).map(\.modifiedAt).max() ?? 0
                try Documents.confirmSent(db, id: id, sentAt: sentAt, systemFields: Records.systemFields(record))
                if try Documents.isPending(db, id: id) {
                    queue.saveRecords.append(record.recordID)
                }
            }
            for (recordID, error) in failures {
                switch error.code {
                case .serverRecordChanged:
                    guard let server = error.serverRecord,
                          let namespace = try namespace(db, recordID.zoneID.zoneName, create: false)
                    else { continue }
                    try receive(db, namespace, server)
                case .zoneNotFound:
                    guard let id = try documentID(db, recordID) else { continue }
                    if try Documents.systemFields(db, id: id) != nil {
                        try zoneGone(db, recordID.zoneID.zoneName)
                        continue
                    }
                    queue.saveZones.append(recordID.zoneID)
                case .unknownItem:
                    guard let id = try documentID(db, recordID) else { continue }
                    try Documents.setSystemFields(db, id: id, nil)
                case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
                     .requestRateLimited, .notAuthenticated, .accountTemporarilyUnavailable, .operationCancelled:
                    continue
                default:
                    log.fault("Save failed for \(recordID.recordName, privacy: .public): \(String(describing: error), privacy: .public)")
                    continue
                }
                queue.saveRecords.append(recordID)
            }
            return queue
        }
    }

    private func zoneGone(_ db: Database, _ name: String) throws {
        guard let namespace = try Namespaces.named(db, name) else { return }
        try Documents.deleteSynced(db, namespaceID: namespace.id)
        if try Documents.count(db, namespaceID: namespace.id) == 0 {
            try Namespaces.delete(db, id: namespace.id)
        } else {
            try FullText.removeMissing(db, namespaceID: namespace.id)
            for (name, attribute) in try Schema(json: namespace.schema).attributes {
                guard let dimensions = attribute.type.dimensions else { continue }
                try Vectors.rebuild(db, namespaceID: namespace.id, name: name, dimensions: dimensions)
            }
        }
    }

    private func namespace(_ db: Database, _ name: String, create: Bool) throws -> Namespace? {
        guard try !ZoneDeletes.contains(db, name) else { return nil }
        let row: NamespaceRow
        if let existing = try Namespaces.named(db, name) {
            row = existing
        } else if create {
            let schema = try Schema().json()
            row = NamespaceRow(id: try Namespaces.insert(db, name: name, schema: schema), name: name, schema: schema)
        } else {
            return nil
        }
        return Namespace(store: store, sync: nil, id: row.id, schemaJSON: row.schema, name: name, schema: try Schema(json: row.schema))
    }

    private func receive(_ db: Database, _ namespace: Namespace, _ record: CKRecord) throws {
        guard record.recordType == Records.type else { return }
        let id = try Documents.findOrInsert(db, namespaceID: namespace.id, externalID: record.recordID.recordName)
        try namespace.apply(db, documentID: id, changes: Records.changes(record), origin: .remote)
        try Documents.setSystemFields(db, id: id, Records.systemFields(record))
    }

    private func documentID(_ db: Database, _ recordID: CKRecord.ID) throws -> Int64? {
        guard let namespace = try Namespaces.named(db, recordID.zoneID.zoneName) else { return nil }
        return try Documents.find(db, namespaceID: namespace.id, externalID: recordID.recordName)?.id
    }
}
