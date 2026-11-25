import CloudKit
import GRDB

public enum SearchDBError: Error, Equatable {
    case unknownAttribute(String)
    case typeMismatch(name: String, expected: AttributeType, got: AttributeType)
    case notFilterable(String)
    case staleNamespace(String)
    case typeChanged(name: String, from: AttributeType, to: AttributeType)
    case fullTextNeedsString(String)
    case invalidName(String)
    case invalidID(String)
    case invalidVector(String)
    case notVector(String)
    case textAndVector
}

public final class SearchDB: Sendable {
    let store: Store
    let sync: (any SyncQueue)?

    public convenience init(path: String, cloudKitContainer: String? = nil) throws {
        let store = try Store(path: path)
        self.init(store: store, sync: try cloudKitContainer.map { try Sync(store: store, containerID: $0) })
    }

    public static func inMemory() throws -> SearchDB {
        SearchDB(store: try Store.inMemory(), sync: nil)
    }

    init(store: Store, sync: (any SyncQueue)?) {
        self.store = store
        self.sync = sync
    }

    public func namespace(_ name: String, schema: Schema) throws -> Namespace {
        guard Records.isValidID(name) else {
            throw SearchDBError.invalidName(name)
        }
        let json = try schema.json()
        let id = try store.writer.write { db -> Int64 in
            let existing = try Namespaces.named(db, name)
            let saved = try existing.map { try Schema(json: $0.schema) } ?? Schema()
            let change = try saved.changes(to: schema)

            let id: Int64
            if let existing {
                id = existing.id
                try Namespaces.updateSchema(db, namespaceID: id, schema: json)
            } else {
                id = try Namespaces.insert(db, name: name, schema: json)
            }

            for attribute in change.removedFilterable {
                try FilterIndex.removeAttribute(db, namespaceID: id, name: attribute)
            }
            for attribute in change.addedFilterable {
                let type = schema.attributes[attribute]!.type
                for (documentID, value) in try Attributes.values(db, namespaceID: id, name: attribute) {
                    let values = AttributeValue(value, type: type)?.filterValues ?? []
                    try FilterIndex.replace(db, namespaceID: id, documentID: documentID, name: attribute, values: values)
                }
            }
            if change.fullTextChanged {
                try FullText.rebuild(db, namespaceID: id, names: schema.fullTextNames)
            }
            for attribute in change.removedVectors {
                try Vectors.clear(db, namespaceID: id, name: attribute)
            }
            for attribute in change.addedVectors {
                try Vectors.rebuild(db, namespaceID: id, name: attribute, dimensions: schema.attributes[attribute]!.type.dimensions!)
            }
            return id
        }
        return Namespace(store: store, sync: sync, id: id, schemaJSON: json, name: name, schema: schema)
    }

    public func namespaces() throws -> [String] {
        try store.writer.read { db in
            try Namespaces.all(db).map(\.name)
        }
    }

    public func deleteNamespace(_ name: String) throws {
        let deleted = try store.writer.write { db -> Bool in
            guard let existing = try Namespaces.named(db, name) else { return false }
            try Namespaces.delete(db, id: existing.id)
            try ZoneDeletes.add(db, name)
            return true
        }
        if deleted {
            sync?.add(QueueChanges(deleteZones: [CKRecordZone.ID(zoneName: name)]))
        }
    }

    public static func deleteLocalData(path: String) throws {
        for file in [path, path + "-wal", path + "-shm"] where FileManager.default.fileExists(atPath: file) {
            try FileManager.default.removeItem(atPath: file)
        }
    }
}
