import Automerge
public import Foundation
import GRDB
import os

let log = Logger(subsystem: "River", category: "Library")

public actor Library {
    private static let alwaysCompactBelow = 1024

    private struct Stored {
        let heads: Set<ChangeHash>
        let snapshot: Int
        let pending: Int
    }

    private let database: DatabasePool
    private let filesDirectory: URL
    private let author = ActorId()
    private var listeners: [AsyncStream<Void>.Continuation] = []

    public init(directory: URL) throws {
        filesDirectory = directory.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        database = try Schema.open(path: directory.appendingPathComponent("store.sqlite").path)

        let stored = Set(try database.read { try Files.stored($0) }.map(\.rawValue))
        let strays = try FileManager.default.contentsOfDirectory(atPath: filesDirectory.path).filter { !stored.contains($0) }
        for name in strays {
            remove(filesDirectory.appendingPathComponent(name))
        }
        if !strays.isEmpty {
            log.notice("removed \(strays.count) files with no record")
        }
    }

    deinit {
        for listener in listeners {
            listener.finish()
        }
    }

    @discardableResult
    public func add(
        _ text: String = "", source: Item.Source? = nil, tags: Set<String> = [], at date: Date = Date()
    ) throws -> Item.ID {
        let doc = try ItemDoc(Item.ID(), author: author)
        try doc.fill(text: text, source: source, tags: tags, at: date)
        try write { db in
            try save(db, doc, over: nil)
        }
        return doc.id
    }

    public func setText(_ text: String, of id: Item.ID) throws {
        try edit(id) { try $0.setText(text) }
    }

    public func tag(_ id: Item.ID, _ tag: String) throws {
        try edit(id) { try $0.setTag(tag, true) }
    }

    public func untag(_ id: Item.ID, _ tag: String) throws {
        try edit(id) { try $0.setTag(tag, false) }
    }

    public func delete(_ id: Item.ID) throws {
        let files = try write { db in
            let files = try Files.stored(db, item: id)
            try Items.delete(db, id)
            return files
        }
        for file in files {
            remove(location(file))
        }
    }

    public nonisolated func item(_ id: Item.ID) async throws -> Item {
        guard let item = try await database.read({ try Items.get($0, id) }) else {
            throw LibraryError.unknownItem(id)
        }
        return item
    }

    public nonisolated func items(before: Item? = nil, limit: Int = 50, tagged tag: String? = nil) async throws -> [Item] {
        let tag = tag.map(Tags.normalised).flatMap { $0.isEmpty ? nil : $0 }
        return try await database.read { try Items.list($0, before: before, limit: max(limit, 0), tagged: tag) }
    }

    public nonisolated func tags() async throws -> [TagCount] {
        try await database.read { try Tags.counts($0) }
    }

    public func updates() -> AsyncStream<Void> {
        let (stream, listener) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        listener.yield()
        listeners.append(listener)
        return stream
    }

    @discardableResult
    func addFile(
        to item: Item.ID, name: String, type: String, contents: URL? = nil, preview: Data? = nil
    ) throws -> FileID {
        let id = FileID()
        do {
            try write { db in
                guard try Items.exists(db, item) else {
                    throw LibraryError.unknownItem(item)
                }
                let size = try contents.map { try copy($0, to: location(id)) }
                try Files.insert(db, id, item: item, name: name, type: type, size: size, preview: preview)
            }
        } catch {
            remove(location(id))
            throw error
        }
        return id
    }

    nonisolated func files(of item: Item.ID) async throws -> [FileInfo] {
        try await database.read { try Files.of($0, item: item, location: self.location) }
    }

    func removeFile(_ file: FileID) throws {
        if try write({ try Files.delete($0, file) }) {
            remove(location(file))
        }
    }

    func setVectors(_ vectors: [[Float]], model: String, for item: Item.ID) throws {
        let packed = try vectors.map { vector in
            guard let data = Vectors.pack(vector) else {
                throw LibraryError.invalidVector
            }
            return data
        }
        try write(signalling: false) { db in
            guard try Items.exists(db, item) else {
                throw LibraryError.unknownItem(item)
            }
            try Vectors.set(db, item: item, model: model, vectors: packed)
        }
    }

    nonisolated func vectors(for item: Item.ID, model: String) async throws -> [[Float]] {
        try await database.read { try Vectors.of($0, item: item, model: model) }.map(Vectors.unpack)
    }

    nonisolated func nearest(
        to query: [Float], model: String, limit: Int = 30, tagged tag: String? = nil
    ) async throws -> [VectorMatch] {
        let tag = tag.map(Tags.normalised).flatMap { $0.isEmpty ? nil : $0 }
        return try await database.read { try Vectors.nearest($0, to: query, model: model, tagged: tag, limit: limit) }
    }

    nonisolated func document(_ id: Item.ID) async throws -> Data {
        try await database.read { try self.load($0, id).doc.document.save() }
    }

    func edit(_ id: Item.ID, _ body: (ItemDoc) throws -> Void) throws {
        try write { db in
            let (doc, stored) = try load(db, id)
            try body(doc)
            if doc.document.heads() != stored.heads {
                try save(db, doc, over: stored)
            }
        }
    }

    private nonisolated func load(_ db: Database, _ id: Item.ID) throws -> (doc: ItemDoc, stored: Stored) {
        guard let data = try Items.data(db, id) else {
            throw LibraryError.unknownItem(id)
        }
        do {
            let doc = try ItemDoc(id, saved: data.bytes, author: author)
            return (doc, Stored(
                heads: doc.document.heads(), snapshot: data.snapshot, pending: data.bytes.count - data.snapshot
            ))
        } catch {
            log.error(
                "item \(id.rawValue, privacy: .public) is unreadable (\(data.bytes.count) bytes): \(String(describing: error), privacy: .public)"
            )
            throw LibraryError.corrupt(id)
        }
    }

    private nonisolated func save(_ db: Database, _ doc: ItemDoc, over stored: Stored?) throws {
        if let stored {
            let edit = try doc.document.encodeChangesSince(heads: stored.heads)
            if stored.snapshot < Self.alwaysCompactBelow || stored.pending + edit.count >= stored.snapshot {
                try Items.compact(db, doc.id, snapshot: doc.document.save())
            } else {
                try Items.append(db, doc.id, edit)
            }
        } else {
            try Items.insert(db, doc.id, snapshot: doc.document.save())
        }
        try Items.update(db, try doc.item)
    }

    private func write<T>(signalling: Bool = true, _ body: (Database) throws -> T) throws -> T {
        let (result, changed) = try database.write { db in
            let before = db.totalChangesCount
            return (try body(db), db.totalChangesCount != before)
        }
        if changed && signalling {
            listeners.removeAll { listener in
                if case .terminated = listener.yield() { true } else { false }
            }
        }
        return result
    }

    private nonisolated func location(_ file: FileID) -> URL {
        filesDirectory.appendingPathComponent(file.rawValue)
    }
}

private func copy(_ source: URL, to destination: URL) throws -> Int64 {
    let source = source.resolvingSymlinksInPath()
    let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard values.isRegularFile == true, let size = values.fileSize else {
        throw LibraryError.notAFile(source)
    }
    try FileManager.default.copyItem(at: source, to: destination)
    return Int64(size)
}

private func remove(_ file: URL) {
    do {
        try FileManager.default.removeItem(at: file)
    } catch CocoaError.fileNoSuchFile {
    } catch {
        log.error(
            "could not remove \(file.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)"
        )
    }
}
