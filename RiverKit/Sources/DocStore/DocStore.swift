import Automerge
import Foundation
import GRDB
import os

private let log = Logger(subsystem: "River", category: "DocStore")

public actor DocStore {
    private let writer: DatabasePool
    private let filesDirectory: URL
    private let seed: Data
    private let author = ActorId()
    private var listeners: [AsyncStream<Void>.Continuation] = []

    public init(directory: URL, seed: Data) throws {
        filesDirectory = directory.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        writer = try Storage.open(path: directory.appendingPathComponent("store.sqlite").path)
        self.seed = seed

        let stored = Set(try writer.read { try Files.stored($0) }.map(\.rawValue))
        for name in try FileManager.default.contentsOfDirectory(atPath: filesDirectory.path) where !stored.contains(name) {
            remove(filesDirectory.appendingPathComponent(name))
        }
    }

    deinit {
        for listener in listeners {
            listener.finish()
        }
    }

    @discardableResult
    public func create(_ id: DocID = DocID(), _ fill: @Sendable (Document) throws -> Void = { _ in }) throws -> DocID {
        let doc = try Document(seed)
        doc.actor = author
        try fill(doc)
        try write { db in
            try Docs.insert(db, id, snapshot: doc.save())
            try Changes.record(db, id, .content)
        }
        return id
    }

    @discardableResult
    public func edit<T: Sendable>(_ id: DocID, _ body: @Sendable (Document) throws -> T) throws -> T {
        try write { db in
            let doc = try load(db, id)
            let before = doc.heads()
            let result = try body(doc)
            guard doc.heads() != before else { return result }
            let bytes = try doc.encodeChangesSince(heads: before)
            let stored = try Docs.sizes(db, id)
            if stored.snapshot < Docs.alwaysCompactBelow || stored.pending + bytes.count >= stored.snapshot {
                try Docs.compact(db, id, snapshot: doc.save())
            } else {
                try Docs.append(db, id, bytes)
            }
            try Changes.record(db, id, .content)
            return result
        }
    }

    public nonisolated func read<T: Sendable>(_ id: DocID, _ body: @Sendable (Document) throws -> T) async throws -> T {
        try await writer.read { db in
            try body(self.load(db, id))
        }
    }

    public func delete(_ id: DocID) throws {
        let files = try write { db -> [FileID] in
            let files = try Files.stored(db, doc: id)
            guard try Docs.delete(db, id) else { return [] }
            try Changes.record(db, id, .deleted)
            return files
        }
        for file in files {
            remove(location(file))
        }
    }

    @discardableResult
    public func addFile(
        to doc: DocID, name: String, type: String, contents: URL? = nil, preview: Data? = nil
    ) throws -> FileID {
        let id = FileID()
        do {
            try write { db in
                guard try Docs.exists(db, doc) else {
                    throw StoreError.unknownDoc(doc)
                }
                let size = try contents.map { try copy($0, to: location(id)) }
                try Files.insert(db, id, doc: doc, name: name, type: type, size: size, preview: preview)
                try Changes.record(db, doc, .files)
            }
        } catch {
            remove(location(id))
            throw error
        }
        return id
    }

    public nonisolated func files(of doc: DocID) async throws -> [FileInfo] {
        try await writer.read { try Files.of($0, doc: doc, in: self.filesDirectory) }
    }

    public func removeFile(_ file: FileID) throws {
        let removed = try write { db -> Bool in
            guard let doc = try Files.doc(db, file) else { return false }
            try Files.delete(db, file)
            try Changes.record(db, doc, .files)
            return true
        }
        if removed {
            remove(location(file))
        }
    }

    public func updateDerived(for doc: DocID, put: [String: Data] = [:], remove: [String] = []) throws {
        try write { db in
            guard try Docs.exists(db, doc) else {
                throw StoreError.unknownDoc(doc)
            }
            var changed = !put.isEmpty
            for key in remove where try Derived.remove(db, doc: doc, key: key) {
                changed = true
            }
            for (key, payload) in put {
                try Derived.put(db, doc: doc, key: key, payload: payload)
            }
            if changed {
                try Changes.record(db, doc, .derived)
            }
        }
    }

    public nonisolated func derived(for doc: DocID) async throws -> [String: Data] {
        try await writer.read { try Derived.of($0, doc: doc) }
    }

    public nonisolated func changes(after number: Int64) async throws -> [DocChange] {
        try await writer.read { try Changes.after($0, number) }
    }

    public func updates() -> AsyncStream<Void> {
        let (stream, listener) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        listener.yield()
        listeners.append(listener)
        return stream
    }

    private func write<T>(_ body: (Database) throws -> T) throws -> T {
        let (result, changed) = try writer.write { db in
            let before = db.totalChangesCount
            return (try body(db), db.totalChangesCount != before)
        }
        if changed {
            listeners.removeAll { listener in
                if case .terminated = listener.yield() { true } else { false }
            }
        }
        return result
    }

    private nonisolated func load(_ db: Database, _ id: DocID) throws -> Document {
        guard let data = try Docs.data(db, id) else {
            throw StoreError.unknownDoc(id)
        }
        do {
            let doc = try Document(data)
            doc.actor = author
            return doc
        } catch {
            log.error("doc \(id.rawValue, privacy: .public) is unreadable (\(data.count) bytes): \(error)")
            throw StoreError.corrupt(id)
        }
    }

    private nonisolated func location(_ file: FileID) -> URL {
        filesDirectory.appendingPathComponent(file.rawValue)
    }
}

private func copy(_ source: URL, to destination: URL) throws -> Int64 {
    let source = source.resolvingSymlinksInPath()
    let values = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard values.isRegularFile == true, let size = values.fileSize else {
        throw StoreError.notAFile(source)
    }
    try FileManager.default.copyItem(at: source, to: destination)
    return Int64(size)
}

private func remove(_ file: URL) {
    do {
        try FileManager.default.removeItem(at: file)
    } catch CocoaError.fileNoSuchFile {
    } catch {
        log.error("could not remove \(file.lastPathComponent, privacy: .public): \(error)")
    }
}
