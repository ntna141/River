import Foundation
import GRDB

struct CloudRecord: Equatable {
    let key: CloudKey
    let parent: String?
    let parent2: String?
    let revision: Int64
    let uploaded: Int64?
    let deleted: Bool
    let cloud: Data?

    var needsUpload: Bool {
        !deleted && uploaded != revision
    }
}

struct WaitingRecord: Equatable {
    let key: CloudKey
    let parent: String
    let parent2: String?
    let payload: Data
    let cloud: Data
}

enum CloudStore {
    private static let readyFilter = """
        r.deleted = 0 AND r.uploaded IS NOT r.revision
        AND (r.parent IS NULL OR EXISTS (SELECT 1 FROM cloud_records p WHERE p.record = r.parent AND p.cloud IS NOT NULL))
        AND (r.parent2 IS NULL OR EXISTS (SELECT 1 FROM cloud_records p WHERE p.record = r.parent2 AND p.cloud IS NOT NULL))
        """

    static func markDirty(_ db: Database, _ key: CloudKey, parent: CloudKey? = nil) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO cloud_records (record, kind, parent, parent2, revision, uploaded, deleted)
                VALUES (?, ?, ?, ?, 1, NULL, 0)
                ON CONFLICT (record) DO UPDATE SET
                    parent = COALESCE(excluded.parent, parent),
                    parent2 = COALESCE(excluded.parent2, parent2),
                    revision = revision + 1,
                    deleted = 0
                """
        )
        try statement.execute(arguments: [
            key.recordName, key.kind.rawValue, (parent ?? key.parent)?.recordName, key.parent2?.recordName,
        ])
    }

    static func markDeleted(_ db: Database, _ key: CloudKey) throws {
        let record = key.recordName
        let drop = try db.cachedStatement(sql: "DELETE FROM cloud_records WHERE record = ? AND cloud IS NULL")
        try drop.execute(arguments: [record])
        let mark = try db.cachedStatement(sql: "UPDATE cloud_records SET deleted = 1 WHERE record = ? AND cloud IS NOT NULL")
        try mark.execute(arguments: [record])
        try removeWaiting(db, key)
        try cascadeChildren(db, key)
    }

    static func oweDelete(_ db: Database, _ key: CloudKey) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO cloud_records (record, kind, revision, uploaded, deleted)
                VALUES (?, ?, 1, 1, 1)
                ON CONFLICT (record) DO UPDATE SET deleted = 1
                """
        )
        try statement.execute(arguments: [key.recordName, key.kind.rawValue])
    }

    static func remove(_ db: Database, _ key: CloudKey) throws {
        let record = key.recordName
        let statement = try db.cachedStatement(sql: "DELETE FROM cloud_records WHERE record = ?")
        try statement.execute(arguments: [record])
        try removeWaiting(db, key)
        try cascadeChildren(db, key)
    }

    private static func cascadeChildren(_ db: Database, _ key: CloudKey) throws {
        let record = key.recordName
        switch key.kind {
        case .item:
            let children = try db.cachedStatement(sql: "DELETE FROM cloud_records WHERE parent = ?")
            try children.execute(arguments: [record])
            let waiting = try db.cachedStatement(sql: "DELETE FROM cloud_waiting WHERE parent = ?")
            try waiting.execute(arguments: [record])
        case .tag:
            let unsynced = try db.cachedStatement(sql: "DELETE FROM cloud_records WHERE parent2 = ? AND cloud IS NULL")
            try unsynced.execute(arguments: [record])
            let synced = try db.cachedStatement(sql: "UPDATE cloud_records SET deleted = 1 WHERE parent2 = ? AND cloud IS NOT NULL")
            try synced.execute(arguments: [record])
            let waiting = try db.cachedStatement(sql: "DELETE FROM cloud_waiting WHERE parent2 = ?")
            try waiting.execute(arguments: [record])
        case .file, .link, .vectors:
            break
        }
    }

    static func info(_ db: Database, _ key: CloudKey) throws -> CloudRecord? {
        let statement = try db.cachedStatement(
            sql: "SELECT record, parent, parent2, revision, uploaded, deleted, cloud FROM cloud_records WHERE record = ?"
        )
        return try Row.fetchOne(statement, arguments: [key.recordName]).flatMap { row in
            guard let parsed = CloudKey(recordName: row["record"]) else { return nil }
            return CloudRecord(
                key: parsed, parent: row["parent"], parent2: row["parent2"],
                revision: row["revision"], uploaded: row["uploaded"], deleted: (row["deleted"] as Int) != 0,
                cloud: row["cloud"]
            )
        }
    }

    static func isReady(_ db: Database, _ key: CloudKey) throws -> Bool {
        let statement = try db.cachedStatement(
            sql: "SELECT 1 FROM cloud_records r WHERE r.record = ? AND \(readyFilter)"
        )
        return try Int.fetchOne(statement, arguments: [key.recordName]) != nil
    }

    static func isDeleted(_ db: Database, _ key: CloudKey) throws -> Bool {
        let statement = try db.cachedStatement(sql: "SELECT 1 FROM cloud_records WHERE record = ? AND deleted = 1")
        return try Int.fetchOne(statement, arguments: [key.recordName]) != nil
    }

    static func pendingSaves(_ db: Database) throws -> [CloudKey] {
        let statement = try db.cachedStatement(sql: "SELECT r.record FROM cloud_records r WHERE \(readyFilter)")
        return try String.fetchAll(statement).compactMap(CloudKey.init(recordName:))
    }

    static func pendingDeletes(_ db: Database) throws -> [CloudKey] {
        try String.fetchAll(db.cachedStatement(sql: "SELECT record FROM cloud_records WHERE deleted = 1"))
            .compactMap(CloudKey.init(recordName:))
    }

    static func confirm(_ db: Database, _ key: CloudKey, uploaded revision: Int64, cloud: Data) throws -> (needsUpload: Bool, unblocked: [CloudKey]) {
        let record = key.recordName
        let update = try db.cachedStatement(
            sql: "UPDATE cloud_records SET uploaded = ?, cloud = ? WHERE record = ? AND deleted = 0"
        )
        try update.execute(arguments: [revision, cloud, record])
        let stillDirty = try info(db, key)?.needsUpload == true
        let children = try db.cachedStatement(
            sql: "SELECT r.record FROM cloud_records r WHERE (r.parent = ? OR r.parent2 = ?) AND \(readyFilter)"
        )
        let unblocked = try String.fetchAll(children, arguments: [record, record]).compactMap(CloudKey.init(recordName:))
        return (stillDirty, unblocked)
    }

    static func confirmReceived(
        _ db: Database, _ key: CloudKey, parent: CloudKey? = nil, cloud: Data, stillDirty: Bool = false
    ) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO cloud_records (record, kind, parent, parent2, revision, uploaded, deleted, cloud)
                VALUES (:record, :kind, :parent, :parent2, 1, CASE WHEN :dirty THEN NULL ELSE 1 END, 0, :cloud)
                ON CONFLICT (record) DO UPDATE SET
                    parent = COALESCE(excluded.parent, parent),
                    parent2 = COALESCE(excluded.parent2, parent2),
                    revision = CASE WHEN :dirty AND uploaded IS revision THEN revision + 1 ELSE revision END,
                    uploaded = CASE WHEN :dirty THEN uploaded ELSE revision END,
                    deleted = 0,
                    cloud = excluded.cloud
                """
        )
        try statement.execute(arguments: [
            "record": key.recordName, "kind": key.kind.rawValue,
            "parent": (parent ?? key.parent)?.recordName, "parent2": key.parent2?.recordName,
            "dirty": stillDirty, "cloud": cloud,
        ])
    }

    static func clearDelete(_ db: Database, _ key: CloudKey) throws {
        let statement = try db.cachedStatement(sql: "DELETE FROM cloud_records WHERE record = ? AND deleted = 1")
        try statement.execute(arguments: [key.recordName])
    }

    static func uploaded(_ db: Database, kind: RecordKind) throws -> [CloudKey] {
        let statement = try db.cachedStatement(
            sql: "SELECT record FROM cloud_records WHERE kind = ? AND cloud IS NOT NULL AND deleted = 0"
        )
        return try String.fetchAll(statement, arguments: [kind.rawValue]).compactMap(CloudKey.init(recordName:))
    }

    static func forgetCloud(_ db: Database, uploadAgain: Bool) throws {
        try db.execute(sql: "DELETE FROM cloud_records WHERE deleted = 1")
        try db.execute(
            sql: "UPDATE cloud_records SET cloud = NULL, uploaded = CASE WHEN ? THEN NULL ELSE revision END",
            arguments: [uploadAgain]
        )
        try db.execute(sql: "DELETE FROM cloud_waiting")
    }

    static func wait(
        _ db: Database, _ key: CloudKey, parent: CloudKey, parent2: CloudKey? = nil, payload: Data, cloud: Data
    ) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT OR REPLACE INTO cloud_waiting (record, kind, parent, parent2, payload, cloud)
                VALUES (?, ?, ?, ?, ?, ?)
                """
        )
        try statement.execute(arguments: [
            key.recordName, key.kind.rawValue, parent.recordName, parent2?.recordName, payload, cloud,
        ])
    }

    @discardableResult
    static func removeWaiting(_ db: Database, _ key: CloudKey) throws -> Bool {
        let statement = try db.cachedStatement(sql: "DELETE FROM cloud_waiting WHERE record = ?")
        try statement.execute(arguments: [key.recordName])
        return db.changesCount > 0
    }

    static func waitingKeys(_ db: Database, kind: RecordKind) throws -> [CloudKey] {
        let statement = try db.cachedStatement(sql: "SELECT record FROM cloud_waiting WHERE kind = ?")
        return try String.fetchAll(statement, arguments: [kind.rawValue]).compactMap(CloudKey.init(recordName:))
    }

    static func readyWaiting(_ db: Database) throws -> [WaitingRecord] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT w.record, w.parent, w.parent2, w.payload, w.cloud FROM cloud_waiting w
                WHERE EXISTS (SELECT 1 FROM cloud_records p WHERE p.record = w.parent AND p.deleted = 0)
                  AND (w.parent2 IS NULL OR EXISTS (SELECT 1 FROM cloud_records p WHERE p.record = w.parent2 AND p.deleted = 0))
                """
        )
        return try Row.fetchAll(statement).compactMap { row in
            guard let key = CloudKey(recordName: row["record"]) else { return nil }
            return WaitingRecord(
                key: key, parent: row["parent"], parent2: row["parent2"],
                payload: row["payload"], cloud: row["cloud"]
            )
        }
    }
}

enum SyncState {
    static func load(_ db: Database) throws -> Data? {
        let statement = try db.cachedStatement(sql: "SELECT data FROM sync_state WHERE id = 1")
        return try Data?.fetchOne(statement) ?? nil
    }

    static func save(_ db: Database, _ data: Data?) throws {
        let statement = try db.cachedStatement(
            sql: "INSERT INTO sync_state (id, data) VALUES (1, ?) ON CONFLICT (id) DO UPDATE SET data = excluded.data"
        )
        try statement.execute(arguments: [data])
    }

    static func user(_ db: Database) throws -> String? {
        let statement = try db.cachedStatement(sql: "SELECT user FROM sync_state WHERE id = 1")
        return try String?.fetchOne(statement) ?? nil
    }

    static func saveUser(_ db: Database, _ user: String) throws {
        let statement = try db.cachedStatement(
            sql: "INSERT INTO sync_state (id, user) VALUES (1, ?) ON CONFLICT (id) DO UPDATE SET user = excluded.user"
        )
        try statement.execute(arguments: [user])
    }
}
