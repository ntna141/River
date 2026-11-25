import CloudKit
import Foundation
import Testing
@testable import VecStore

let notesSchema: Schema = [
    "title": .init(type: .string, fullText: true),
    "tag": .init(type: .string),
    "count": .init(type: .int),
    "embedding": .init(type: .vector(3)),
]

final class FakeQueue: SyncQueue, @unchecked Sendable {
    var changes = QueueChanges()

    func add(_ new: QueueChanges) {
        for id in new.saveRecords where !changes.saveRecords.contains(id) {
            changes.saveRecords.append(id)
        }
        for zone in new.deleteZones {
            changes.saveZones.removeAll { $0 == zone }
            if !changes.deleteZones.contains(zone) {
                changes.deleteZones.append(zone)
            }
        }
        for zone in new.saveZones {
            changes.deleteZones.removeAll { $0 == zone }
            if !changes.saveZones.contains(zone) {
                changes.saveZones.append(zone)
            }
        }
    }
}

final class Device {
    var cloud: FakeCloud
    let queue = FakeQueue()
    let db: SearchDB
    let delegate: Delegate
    var cursor = 0

    init(_ cloud: FakeCloud) throws {
        self.cloud = cloud
        let store = try Store.inMemory()
        db = SearchDB(store: store, sync: queue)
        delegate = Delegate(store: store)
        queue.add(try delegate.signedIn(cloud.user))
    }

    func notes(_ name: String = "notes") throws -> Namespace {
        try db.namespace(name, schema: notesSchema)
    }

    func documents(_ name: String = "notes") throws -> [Document] {
        try notes(name).query(limit: 1000).sorted { $0.id < $1.id }
    }

    func sync() throws {
        try fetch()
        try send()
    }

    func fetch() throws {
        let changes = cloud.changes(since: cursor)
        queue.add(try delegate.received(zoneDeletions: changes.deleted, resets: changes.resets))
        try delegate.received(records: changes.records)
        cursor = changes.cursor
    }

    func send() throws {
        let zoneDeletes = queue.changes.deleteZones
        queue.changes.deleteZones = []
        if !zoneDeletes.isEmpty {
            var deleted: [CKRecordZone.ID] = []
            var failures: [CKRecordZone.ID: CKError] = [:]
            for zone in zoneDeletes {
                if let error = cloud.deleteZone(zone) {
                    failures[zone] = error
                } else {
                    deleted.append(zone)
                }
            }
            queue.add(try delegate.sent(zoneDeletes: deleted, failures: failures))
        }
        for _ in 0..<20 {
            for zone in queue.changes.saveZones {
                cloud.saveZone(zone)
            }
            queue.changes.saveZones = []
            let ids = queue.changes.saveRecords
            guard !ids.isEmpty else { return }
            queue.changes.saveRecords = []
            let result = cloud.save(ids.compactMap { delegate.record($0) })
            queue.add(try delegate.sent(records: result.saved, failures: result.failures))
        }
        Issue.record("send never settled")
    }

    func relaunch() throws {
        queue.changes = QueueChanges()
        queue.add(try delegate.pending())
    }

    func signOut() {
        queue.changes = QueueChanges()
    }

    func signIn(to cloud: FakeCloud) throws {
        self.cloud = cloud
        cursor = 0
        queue.changes = QueueChanges()
        queue.add(try delegate.signedIn(cloud.user))
    }

    func switchAccount(to cloud: FakeCloud) throws {
        self.cloud = cloud
        cursor = 0
        queue.changes = QueueChanges()
        try delegate.switched(to: cloud.user)
    }

    var isIdle: Bool {
        queue.changes == QueueChanges()
    }
}

func settle(_ devices: [Device]) throws {
    for _ in 0..<5 {
        for device in devices {
            try device.sync()
        }
    }
    for device in devices {
        try device.fetch()
    }
}

func later() {
    Thread.sleep(forTimeInterval: 0.003)
}
