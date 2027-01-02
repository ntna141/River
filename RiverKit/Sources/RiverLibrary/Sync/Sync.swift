import CloudKit
import Foundation
import GRDB

final class Sync: Sendable {
    private let engine: CKSyncEngine
    private let delegate: SyncDelegate
    private let cloud: CKDatabase

    init(database: DatabasePool, containerID: String, automaticallySync: Bool = true, library: Library) throws {
        let saved = try database.read { try SyncState.load($0) }
        delegate = SyncDelegate(library: library)
        cloud = CKContainer(identifier: containerID).privateCloudDatabase
        var configuration = CKSyncEngine.Configuration(
            database: cloud,
            stateSerialization: saved.flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) },
            delegate: delegate
        )
        configuration.automaticallySync = automaticallySync
        engine = CKSyncEngine(configuration)
        add(try database.read { try Cloud.pending($0) })
    }

    func syncNow() async throws {
        try await engine.fetchChanges()
        try await delegate.pull(from: cloud)
        try await sendNow()
    }

    func sendNow() async throws {
        for _ in 0..<4 {
            try Task.checkCancellation()
            do {
                try await engine.sendChanges()
                if engine.state.pendingDatabaseChanges.isEmpty && engine.state.pendingRecordZoneChanges.isEmpty {
                    return
                }
            } catch let error as CKError where Self.isHandledPartialFailure(error) {
                continue
            }
        }
        try Task.checkCancellation()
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

struct CloudTag: Sendable {
    let id: CKRecord.ID
    let tag: String?
}

actor SyncDelegate: CKSyncEngineDelegate {
    private weak var library: Library?
    private var fetchFailed = false

    init(library: Library) {
        self.library = library
    }

    func pull(from cloud: CKDatabase) async throws {
        guard let library else { return }
        let saved = try await library.cloudPullToken().flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0)
        }
        do {
            if let saved {
                try await catchUp(library, with: cloud, since: saved)
            } else {
                try await compare(library, with: cloud)
            }
        } catch let error as CKError where error.code == .changeTokenExpired {
            try await library.cloudSavePullToken(nil)
            try await compare(library, with: cloud)
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            try await library.cloudSavePullToken(nil)
        }
    }

    private func catchUp(_ library: Library, with cloud: CKDatabase, since saved: CKServerChangeToken) async throws {
        var token = saved
        while true {
            let page = try await cloud.recordZoneChanges(inZoneWith: Records.zone, since: token)
            var modified: [CKRecord] = []
            var failure: (any Error)?
            for result in page.modificationResultsByID.values {
                switch result {
                case .success(let modification):
                    modified.append(modification.record)
                case .failure(let error):
                    failure = error
                }
            }
            try await library.cloudReceived(
                modified: modified,
                deleted: page.deletions.filter { Records.types.contains($0.recordType) }.map(\.recordID)
            )
            if let failure {
                throw failure
            }
            token = page.changeToken
            try await save(token, in: library)
            if !page.moreComing {
                return
            }
        }
    }

    private func compare(_ library: Library, with cloud: CKDatabase) async throws {
        var token: CKServerChangeToken?
        var listed: [CloudTag] = []
        while true {
            let page = try await cloud.recordZoneChanges(inZoneWith: Records.zone, since: token, desiredKeys: [])
            for (id, result) in page.modificationResultsByID {
                listed.append(CloudTag(id: id, tag: try result.get().record.recordChangeTag))
            }
            token = page.changeToken
            if !page.moreComing {
                break
            }
        }
        let outdated = try await library.cloudOutdated(listed)
        var modified: [CKRecord] = []
        for start in stride(from: 0, to: outdated.count, by: 200) {
            let batch = Array(outdated[start..<min(start + 200, outdated.count)])
            for result in try await cloud.records(for: batch).values {
                do {
                    modified.append(try result.get())
                } catch let error as CKError where error.code == .unknownItem {
                    continue
                }
            }
        }
        try await library.cloudReceived(modified: modified, deleted: [])
        if let token {
            try await save(token, in: library)
        }
    }

    private func save(_ token: CKServerChangeToken, in library: Library) async throws {
        try await library.cloudSavePullToken(NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true))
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
        #if os(iOS)
        if let task = await DatabaseAccess.shared.run("River.sync", { await self.save(event) }) {
            await task.value
            return
        }
        #endif
        await save(event)
    }

    private func save(_ event: CKSyncEngine.Event) async {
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
