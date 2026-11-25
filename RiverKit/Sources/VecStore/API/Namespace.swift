import Foundation
import GRDB

struct AttributeChange {
    let name: String
    let value: DatabaseValue
    let modifiedAt: Int64
}

enum Origin {
    case local
    case remote
}

public struct Namespace: Sendable {
    static let deleted = "_deleted"

    let store: Store
    let sync: (any SyncQueue)?
    let id: Int64
    let schemaJSON: String
    public let name: String
    public let schema: Schema

    public func upsert(_ documents: [Document]) throws {
        try write(documents, replace: true)
    }

    public func patch(_ documents: [Document]) throws {
        try write(documents, replace: false)
    }

    public func delete(ids: [String]) throws {
        let touched = try store.writer.write { db -> [String] in
            try ensureCurrent(db)
            var touched: [String] = []
            for externalID in ids {
                guard let existing = try Documents.find(db, namespaceID: id, externalID: externalID),
                      existing.deletedAt == nil
                else { continue }
                let modifiedAt = try stamp(db, documentID: existing.id)
                var changes = [AttributeChange(name: Self.deleted, value: true.databaseValue, modifiedAt: modifiedAt)]
                for attribute in try Attributes.all(db, documentID: existing.id) where !attribute.value.isNull {
                    changes.append(AttributeChange(name: attribute.name, value: .null, modifiedAt: modifiedAt))
                }
                if try apply(db, documentID: existing.id, changes: changes, origin: .local) {
                    touched.append(externalID)
                }
            }
            return touched
        }
        didCommit(touched)
    }

    public func removeAttribute(_ attribute: String) throws {
        guard Schema.isValid(attribute) else {
            throw SearchDBError.invalidName(attribute)
        }
        let touched = try store.writer.write { db -> [String] in
            try ensureCurrent(db)
            var touched: [String] = []
            for holder in try Attributes.holders(db, namespaceID: id, name: attribute) {
                let change = AttributeChange(name: attribute, value: .null, modifiedAt: try stamp(db, documentID: holder.documentID))
                if try apply(db, documentID: holder.documentID, changes: [change], origin: .local) {
                    touched.append(holder.externalID)
                }
            }
            return touched
        }
        didCommit(touched)
    }

    public func get(id externalID: String) throws -> Document? {
        try store.writer.read { db in
            try ensureCurrent(db)
            guard let existing = try Documents.find(db, namespaceID: id, externalID: externalID),
                  existing.deletedAt == nil
            else { return nil }
            return try document(db, existing)
        }
    }

    public func query(
        filter: Filter? = nil, text: String? = nil, nearest: (attribute: String, vector: [Float])? = nil, limit: Int = 10
    ) throws -> [Document] {
        let limit = max(limit, 0)
        if let filter {
            try check(filter)
        }
        if nearest != nil && text != nil {
            throw SearchDBError.textAndVector
        }
        let query = try nearest.map { try checked(nearest: $0) }
        return try store.writer.read { db in
            try ensureCurrent(db)
            let ids: [Int64]
            if let nearest, let query {
                let allowed = try filter.map { Set(try matching(db, $0)) }
                let hits = try Vectors.search(db, namespaceID: id, name: nearest.attribute, query: query, within: allowed, limit: limit)
                let rows = try hits.compactMap { hit in try Documents.get(db, id: hit.id).map { (score: hit.score, row: $0) } }
                return try rows
                    .sorted { $0.score != $1.score ? $0.score > $1.score : $0.row.externalID < $1.row.externalID }
                    .map { try document(db, $0.row) }
            } else if text != nil && schema.fullTextNames.isEmpty {
                ids = []
            } else if let text {
                let filtered = try filter.map { try matching(db, $0) }
                ids = try FullText.search(db, namespaceID: id, query: text, within: filtered, limit: limit)
            } else if let filter {
                ids = try matching(db, filter, limit: limit)
            } else {
                ids = try Documents.live(db, namespaceID: id, limit: limit)
            }
            return try ids.compactMap { try Documents.get(db, id: $0) }.map { try document(db, $0) }
        }
    }

    public func count() throws -> Int {
        try store.writer.read { db in
            try ensureCurrent(db)
            return try Namespaces.documentCount(db, namespaceID: id)
        }
    }

    @discardableResult
    func apply(_ db: Database, documentID: Int64, changes: [AttributeChange], origin: Origin) throws -> Bool {
        let wasDeleted = try Documents.get(db, id: documentID)?.deletedAt != nil
        var changed: Set<String> = []
        for change in changes {
            if try Attributes.upsert(db, documentID: documentID, name: change.name, value: change.value, modifiedAt: change.modifiedAt) {
                changed.insert(change.name)
            }
        }
        guard !changed.isEmpty else { return false }

        if origin == .local {
            try Documents.markPending(db, id: documentID, at: changes.map(\.modifiedAt).max()!)
        }

        let deletion = try Attributes.get(db, documentID: documentID, name: Self.deleted)
        if let deletion, !deletion.value.isNull {
            if !wasDeleted {
                try Documents.setDeleted(db, id: documentID, at: deletion.modifiedAt)
                try FilterIndex.removeDocument(db, documentID: documentID)
                try Vectors.removeDocument(db, namespaceID: id, documentID: documentID)
                if !schema.fullTextNames.isEmpty {
                    try FullText.remove(db, namespaceID: id, documentID: documentID)
                }
            }
            return true
        }

        if wasDeleted {
            try Documents.setDeleted(db, id: documentID, at: nil)
        }
        let names = wasDeleted ? Set(schema.attributes.keys) : changed
        for name in names {
            guard let attribute = schema.attributes[name] else { continue }
            if attribute.filterable {
                try FilterIndex.replace(
                    db, namespaceID: id, documentID: documentID, name: name, values: try stored(db, documentID, name)?.filterValues ?? []
                )
            }
            if let dimensions = attribute.type.dimensions {
                let value = try Attributes.get(db, documentID: documentID, name: name)?.value ?? .null
                if let vector = Vectors.data(value, dimensions: dimensions) {
                    try Vectors.set(db, namespaceID: id, documentID: documentID, name: name, vector: vector)
                } else {
                    try Vectors.remove(db, namespaceID: id, documentID: documentID, name: name)
                }
            }
        }
        if names.contains(where: { schema.attributes[$0]?.fullText == true }) {
            let texts = try schema.fullTextNames.map { try stored(db, documentID, $0)?.text }
            try FullText.replace(db, namespaceID: id, documentID: documentID, texts: texts)
        }
        return true
    }

    private func write(_ documents: [Document], replace: Bool) throws {
        let documents = try documents.map(checked)
        let touched = try store.writer.write { db -> [String] in
            try ensureCurrent(db)
            var touched: [String] = []
            for document in documents {
                let existing = try Documents.find(db, namespaceID: id, externalID: document.id)
                let isLive = existing != nil && existing?.deletedAt == nil
                if !replace && !isLive { continue }
                if existing == nil && document.attributes.isEmpty { continue }

                let documentID = try existing?.id ?? Documents.insert(db, namespaceID: id, externalID: document.id)
                let modifiedAt = try stamp(db, documentID: documentID)

                var current: [String: DatabaseValue] = [:]
                for attribute in try Attributes.all(db, documentID: documentID) {
                    current[attribute.name] = attribute.value
                }
                let names = replace
                    ? Set(schema.attributes.keys).union([Self.deleted])
                    : Set(document.attributes.keys)

                let changes = names.compactMap { name -> AttributeChange? in
                    let value = document.attributes[name]?.databaseValue ?? .null
                    if (current[name] ?? .null) == value { return nil }
                    return AttributeChange(name: name, value: value, modifiedAt: modifiedAt)
                }
                if try apply(db, documentID: documentID, changes: changes, origin: .local) {
                    touched.append(document.id)
                }
            }
            return touched
        }
        didCommit(touched)
    }

    private func didCommit(_ documents: [String]) {
        guard !documents.isEmpty else { return }
        sync?.add(QueueChanges(saveRecords: documents.map { Records.id(namespace: name, document: $0) }))
    }

    private func stored(_ db: Database, _ documentID: Int64, _ name: String) throws -> AttributeValue? {
        guard let type = schema.attributes[name]?.type,
              let row = try Attributes.get(db, documentID: documentID, name: name)
        else { return nil }
        return AttributeValue(row.value, type: type)
    }

    private func ensureCurrent(_ db: Database) throws {
        guard try Namespaces.schema(db, id: id) == schemaJSON else {
            throw SearchDBError.staleNamespace(name)
        }
    }

    private func checked(_ document: Document) throws -> Document {
        guard Records.isValidID(document.id) else {
            throw SearchDBError.invalidID(document.id)
        }
        var checked = document
        for (name, value) in document.attributes {
            guard let attribute = schema.attributes[name] else {
                throw SearchDBError.unknownAttribute(name)
            }
            guard attribute.type == value.type else {
                throw SearchDBError.typeMismatch(name: name, expected: attribute.type, got: value.type)
            }
            if case .vector(let vector) = value {
                guard let normalized = Vectors.normalized(vector) else {
                    throw SearchDBError.invalidVector(name)
                }
                checked.attributes[name] = .vector(normalized)
            }
        }
        return checked
    }

    private func checked(nearest: (attribute: String, vector: [Float])) throws -> [Float] {
        guard let type = schema.attributes[nearest.attribute]?.type, type.dimensions != nil else {
            throw SearchDBError.notVector(nearest.attribute)
        }
        guard type == .vector(nearest.vector.count) else {
            throw SearchDBError.typeMismatch(name: nearest.attribute, expected: type, got: .vector(nearest.vector.count))
        }
        guard let normalized = Vectors.normalized(nearest.vector) else {
            throw SearchDBError.invalidVector(nearest.attribute)
        }
        return normalized
    }

    private func check(_ filter: Filter) throws {
        switch filter {
        case .equal(let name, let value):
            guard let attribute = schema.attributes[name], attribute.filterable else {
                throw SearchDBError.notFilterable(name)
            }
            guard attribute.type.elementType == value.type else {
                throw SearchDBError.typeMismatch(name: name, expected: attribute.type.elementType, got: value.type)
            }
        }
    }

    private func stamp(_ db: Database, documentID: Int64) throws -> Int64 {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        return max(now, (try Attributes.latest(db, documentID: documentID) ?? 0) + 1)
    }

    private func matching(_ db: Database, _ filter: Filter, limit: Int = -1) throws -> [Int64] {
        switch filter {
        case .equal(let name, let value):
            return try FilterIndex.documents(db, namespaceID: id, name: name, equalTo: value.databaseValue, limit: limit)
        }
    }

    private func document(_ db: Database, _ row: DocumentRow) throws -> Document {
        var attributes: [String: AttributeValue] = [:]
        for attribute in try Attributes.all(db, documentID: row.id) {
            guard let type = schema.attributes[attribute.name]?.type,
                  let value = AttributeValue(attribute.value, type: type)
            else { continue }
            attributes[attribute.name] = value
        }
        return Document(id: row.externalID, attributes)
    }
}
