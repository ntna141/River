import CloudKit

final class FakeCloud {
    private enum Entry {
        case record(CKRecord.ID)
        case zoneDeleted(CKRecordZone.ID, reset: Bool)
    }

    let user: String
    private var zones: [String: [String: CKRecord]] = [:]
    private var log: [Entry] = []
    private var nextTag = 0

    init(user: String = UUID().uuidString) {
        self.user = user
    }

    var zoneNames: [String] {
        zones.keys.sorted()
    }

    func records(in zone: String) -> [CKRecord] {
        (zones[zone] ?? [:]).values.sorted { $0.recordID.recordName < $1.recordID.recordName }
    }

    func saveZone(_ id: CKRecordZone.ID) {
        if zones[id.zoneName] == nil {
            zones[id.zoneName] = [:]
        }
    }

    func deleteZone(_ id: CKRecordZone.ID) -> CKError? {
        guard zones.removeValue(forKey: id.zoneName) != nil else { return CKError(.zoneNotFound) }
        log.append(.zoneDeleted(id, reset: false))
        return nil
    }

    func resetEncryptedData() {
        for name in zones.keys.sorted() {
            log.append(.zoneDeleted(CKRecordZone.ID(zoneName: name), reset: true))
        }
        zones = [:]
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
            let stored = record.copy() as! CKRecord
            stored.parent = CKRecord.Reference(recordID: CKRecord.ID(recordName: "tag-\(nextTag)", zoneID: id.zoneID), action: .none)
            zones[id.zoneID.zoneName]![id.recordName] = stored
            log.append(.record(id))
            saved.append(stored.copy() as! CKRecord)
        }
        return (saved, failures)
    }

    func changes(since cursor: Int) -> (records: [CKRecord], deleted: [CKRecordZone.ID], resets: [CKRecordZone.ID], cursor: Int) {
        var ids: [CKRecord.ID] = []
        var deleted: [CKRecordZone.ID] = []
        var resets: [CKRecordZone.ID] = []
        for entry in log[cursor...] {
            switch entry {
            case .record(let id):
                if !ids.contains(id) {
                    ids.append(id)
                }
            case .zoneDeleted(let zone, let reset):
                if reset {
                    resets.append(zone)
                } else {
                    deleted.append(zone)
                }
            }
        }
        let records = ids.compactMap { zones[$0.zoneID.zoneName]?[$0.recordName]?.copy() as? CKRecord }
        return (records, deleted, resets, log.count)
    }

    private static func tag(_ record: CKRecord) -> String? {
        record.parent?.recordID.recordName
    }
}
