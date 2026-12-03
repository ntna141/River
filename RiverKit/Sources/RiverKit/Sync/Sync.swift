import CloudKit
import Foundation
import GRDB

final class Sync: Sendable {
    private let engine: CKSyncEngine
    private let delegate: SyncDelegate

    init(database: DatabasePool, containerID: String, automaticallySync: Bool = true, library: Library) throws {
        let saved = try database.read { try SyncState.load($0) }
        delegate = SyncDelegate(library: library)
        var configuration = CKSyncEngine.Configuration(
            database: CKContainer(identifier: containerID).privateCloudDatabase,
            stateSerialization: saved.flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) },
            delegate: delegate
        )
        configuration.automaticallySync = automaticallySync
        engine = CKSyncEngine(configuration)
        add(try database.read { try Cloud.pending($0) })
    }

    func syncNow() async throws {
        try await engine.fetchChanges()
        try await sendNow()
    }

    private func sendNow() async throws {
        for _ in 0..<4 {
            do {
                try await engine.sendChanges()
                if engine.state.pendingDatabaseChanges.isEmpty && engine.state.pendingRecordZoneChanges.isEmpty {
                    return
                }
            } catch let error as CKError where Self.isHandledPartialFailure(error) {
                continue
            }
        }
        try await engine.sendChanges()
    }

    private static func isHandledPartialFailure(_ error: CKError) -> Bool {
        guard error.code == .partialFailure,
              let partials = error.partialErrorsByItemID,
              !partials.isEmpty
        else { return false }
        let handled: Set<CKError.Code> = [.zoneNotFound, .serverRecordChanged, .unknownItem, .batchRequestFailed]
        return partials.values.allSatisfy { ($0 as? CKError).map { handled.contains($0.code) } ?? false }
    }

    func add(_ changes: CloudChanges) {
        engine.state.add(pendingDatabaseChanges: changes.saveZones.map { .saveZone(CKRecordZone(zoneID: $0)) })
        engine.state.add(
            pendingRecordZoneChanges: changes.saveRecords.map { .saveRecord($0) } + changes.deleteRecords.map { .deleteRecord($0) }
        )
    }
}

actor SyncDelegate: CKSyncEngineDelegate {
    private weak var library: Library?
    private var fetchFailed = false

    init(library: Library) {
        self.library = library
    }

    func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard let library else { return nil }
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { recordID in
            let record = await library.cloudRecord(recordID)
            if record == nil {
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
            }
            return record
        }
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard let library else { return }
        do {
            switch event {
            case .stateUpdate(let update):
                guard !fetchFailed else { return }
                try await library.cloudSaveState(JSONEncoder().encode(update.stateSerialization))
            case .accountChange(let change):
                switch change.changeType {
                case .signIn(let current):
                    try await library.cloudSignedIn(current.recordName)
                case .switchAccounts(_, let current):
                    try await library.cloudSwitched(to: current.recordName)
                default:
                    break
                }
            case .fetchedDatabaseChanges(let fetched):
                do {
                    for deletion in fetched.deletions where deletion.zoneID == Records.zone {
                        if deletion.reason == .encryptedDataReset {
                            try await library.cloudDataReset()
                        } else {
                            try await library.cloudZoneDeleted()
                        }
                    }
                } catch {
                    fetchFailed = true
                    throw error
                }
            case .fetchedRecordZoneChanges(let fetched):
                do {
                    try await library.cloudReceived(
                        modified: fetched.modifications.map(\.record),
                        deleted: fetched.deletions.filter { Records.types.contains($0.recordType) }.map(\.recordID)
                    )
                } catch {
                    fetchFailed = true
                    throw error
                }
            case .sentRecordZoneChanges(let sent):
                try await library.cloudSent(
                    saved: sent.savedRecords,
                    failedSaves: sent.failedRecordSaves.map { ($0.record.recordID, $0.error) },
                    deleted: sent.deletedRecordIDs,
                    failedDeletes: sent.failedRecordDeletes.map { ($0.key, $0.value) }
                )
            default:
                break
            }
        } catch {
            log.error("sync event failed: \(String(describing: error), privacy: .public)")
        }
    }
}
