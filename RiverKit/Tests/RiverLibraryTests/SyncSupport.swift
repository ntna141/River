import CloudKit
import Foundation
import Synchronization
import Testing
@testable import RiverLibrary

final class FakeCloud {
    private enum Entry {
        case saved(CKRecord.ID)
        case deleted(CKRecord.ID)
        case zoneDeleted(reset: Bool)
    }

    let user: String
    private let storage = FileManager.default.temporaryDirectory.appendingPathComponent("river-tests-cloud-\(UUID().uuidString)")
    private(set) var saves = 0
    private(set) var uploads = 0
    private var zones: [String: [String: CKRecord]] = [:]
    private var log: [Entry] = []
    private var nextTag = 0

    init(user: String = UUID().uuidString) {
        self.user = user
        try? FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: storage)
    }

    var records: [CKRecord] {
        (zones[Records.zone.zoneName] ?? [:]).values.sorted { $0.recordID.recordName < $1.recordID.recordName }
    }

    var hasZone: Bool { zones[Records.zone.zoneName] != nil }

    func saveZone(_ id: CKRecordZone.ID) {
        if zones[id.zoneName] == nil {
            zones[id.zoneName] = [:]
        }
    }

    func deleteZone() {
        zones = [:]
        log.append(.zoneDeleted(reset: false))
    }

    func resetEncryptedData() {
        zones = [:]
        log.append(.zoneDeleted(reset: true))
    }

    func plant(_ record: CKRecord) {
        saveZone(record.recordID.zoneID)
        zones[record.recordID.zoneID.zoneName]![record.recordID.recordName] = record
        log.append(.saved(record.recordID))
    }

    func save(_ records: [CKRecord]) -> (saved: [CKRecord], failures: [(CKRecord.ID, CKError)]) {
        var saved: [CKRecord] = []
        var failures: [(CKRecord.ID, CKError)] = []
        for record in records {
            let id = record.recordID
            guard let zone = zones[id.zoneID.zoneName] else {
                failures.append((id, CKError(.zoneNotFound)))
                continue
            }
            switch (zone[id.recordName], Self.tag(record)) {
            case (nil, nil):
                break
            case (nil, _?):
                failures.append((id, CKError(.unknownItem)))
                continue
            case (let existing?, let sent):
                guard Self.tag(existing) == sent else {
                    let server = existing.copy() as! CKRecord
                    failures.append((id, CKError(.serverRecordChanged, userInfo: [CKRecordChangedErrorServerRecordKey: server])))
                    continue
                }
            }
            nextTag += 1
            saves += 1
            let stored: CKRecord
            if let existing = zone[id.recordName] {
                stored = existing.copy() as! CKRecord
                let encrypted = Set(record.encryptedValues.changedKeys())
                for key in encrypted {
                    stored.encryptedValues[key] = record.encryptedValues[key]
                }
                for key in record.changedKeys() where !encrypted.contains(key) {
                    stored[key] = record[key]
                }
            } else {
                stored = record.copy() as! CKRecord
            }
            stored.parent = CKRecord.Reference(recordID: CKRecord.ID(recordName: "tag-\(nextTag)", zoneID: id.zoneID), action: .none)
            for key in record.changedKeys() {
                guard let uploaded = (record[key] as? CKAsset)?.fileURL else { continue }
                let kept = storage.appendingPathComponent("\(id.recordName)-\(key)-\(nextTag)")
                try? FileManager.default.copyItem(at: uploaded, to: kept)
                stored[key] = CKAsset(fileURL: kept)
                uploads += 1
            }
            zones[id.zoneID.zoneName]![id.recordName] = stored
            log.append(.saved(id))
            saved.append(stored.copy() as! CKRecord)
        }
        return (saved, failures)
    }

    func delete(_ ids: [CKRecord.ID]) -> (deleted: [CKRecord.ID], failures: [(CKRecord.ID, CKError)]) {
        var deleted: [CKRecord.ID] = []
        var failures: [(CKRecord.ID, CKError)] = []
        for id in ids {
            guard zones[id.zoneID.zoneName] != nil else {
                failures.append((id, CKError(.zoneNotFound)))
                continue
            }
            guard zones[id.zoneID.zoneName]!.removeValue(forKey: id.recordName) != nil else {
                failures.append((id, CKError(.unknownItem)))
                continue
            }
            log.append(.deleted(id))
            deleted.append(id)
            let children = zones[id.zoneID.zoneName]!.values.filter { ($0["item"] as? CKRecord.Reference)?.recordID == id }
            for child in children {
                zones[id.zoneID.zoneName]!.removeValue(forKey: child.recordID.recordName)
                log.append(.deleted(child.recordID))
            }
        }
        return (deleted, failures)
    }

    func changes(since cursor: Int) -> (records: [CKRecord], deleted: [CKRecord.ID], zoneDeleted: Bool, reset: Bool, cursor: Int) {
        var ids: [CKRecord.ID] = []
        var deleted: [CKRecord.ID] = []
        var zoneDeleted = false
        var reset = false
        for entry in log[cursor...] {
            switch entry {
            case .saved(let id):
                deleted.removeAll { $0 == id }
                if !ids.contains(id) { ids.append(id) }
            case .deleted(let id):
                ids.removeAll { $0 == id }
                if !deleted.contains(id) { deleted.append(id) }
            case .zoneDeleted(let isReset):
                ids = []
                deleted = []
                zoneDeleted = zoneDeleted || !isReset
                reset = reset || isReset
            }
        }
        let records = ids.compactMap { zones[$0.zoneID.zoneName]?[$0.recordName]?.copy() as? CKRecord }
        return (records, deleted, zoneDeleted, reset, log.count)
    }

    private static func tag(_ record: CKRecord) -> String? {
        record.parent?.recordID.recordName
    }
}

final class Device: @unchecked Sendable {
    var cloud: FakeCloud
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-tests-\(UUID().uuidString)")
    private(set) var library: Library
    private var cursor = 0
    private let queued = Mutex<CloudChanges>(CloudChanges())

    init(_ cloud: FakeCloud) async throws {
        self.cloud = cloud
        library = try Library(directory: directory)
        await attachObserver()
        try await library.cloudSignedIn(cloud.user)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func attachObserver() async {
        await library.observeSync { [weak self] changes in
            self?.enqueue(changes)
        }
    }

    private func enqueue(_ changes: CloudChanges) {
        queued.withLock { pending in
            for zone in changes.saveZones where !pending.saveZones.contains(zone) {
                pending.saveZones.append(zone)
            }
            for id in changes.saveRecords where !pending.saveRecords.contains(id) {
                pending.saveRecords.append(id)
            }
            for id in changes.deleteRecords where !pending.deleteRecords.contains(id) {
                pending.deleteRecords.append(id)
            }
        }
    }

    private func takeQueued() -> CloudChanges {
        queued.withLock { pending in
            let current = pending
            pending = CloudChanges()
            return current
        }
    }

    func isIdle() async throws -> Bool {
        let queueEmpty = queued.withLock { $0 == CloudChanges() }
        let pending = try await library.cloudPending()
        return queueEmpty && pending == CloudChanges()
    }

    func items() async throws -> [Item] {
        try await library.items(limit: 10_000).sorted { $0.id.rawValue < $1.id.rawValue }
    }

    func sync() async throws {
        try await fetch()
        try await send()
    }

    func fetch() async throws {
        let changes = cloud.changes(since: cursor)
        if changes.zoneDeleted {
            try await library.cloudZoneDeleted()
        }
        if changes.reset {
            try await library.cloudDataReset()
        }
        try await library.cloudReceived(modified: changes.records, deleted: changes.deleted)
        cursor = changes.cursor
    }

    func send() async throws {
        for _ in 0..<20 {
            let work = takeQueued()
            guard work != CloudChanges() else { return }
            for zone in work.saveZones {
                cloud.saveZone(zone)
            }
            let deletes = cloud.delete(work.deleteRecords)
            var records: [CKRecord] = []
            for id in work.saveRecords {
                if let record = await library.cloudRecord(id) {
                    records.append(record)
                }
            }
            let saves = cloud.save(records)
            try await library.cloudSent(
                saved: saves.saved, failedSaves: saves.failures, deleted: deletes.deleted, failedDeletes: deletes.failures
            )
        }
        Issue.record("send never settled")
    }

    func relaunch() async throws {
        library = try Library(directory: directory)
        await attachObserver()
        enqueue(try await library.cloudPending())
    }

    func signIn(to cloud: FakeCloud) async throws {
        self.cloud = cloud
        cursor = 0
        try await library.cloudSignedIn(cloud.user)
    }

    func switchAccount(to cloud: FakeCloud) async throws {
        self.cloud = cloud
        cursor = 0
        _ = takeQueued()
        try await library.cloudSwitched(to: cloud.user)
    }
}

func settle(_ devices: [Device]) async throws {
    for _ in 0..<4 {
        for device in devices {
            try await device.sync()
        }
    }
    for device in devices {
        try await device.fetch()
    }
}
