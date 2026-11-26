public import Foundation
import GRDB
import os

let log = Logger(subsystem: "River", category: "Library")

public actor Library {
    let author = UInt64.random(in: 0 ..< .max)
    let outbox: URL
    private let database: DatabasePool
    private let filesDirectory: URL
    private var listeners: [AsyncStream<Void>.Continuation] = []
    private var indexer: Indexer?
    private var sync: Sync?

    public init(directory: URL) throws {
        filesDirectory = directory.appendingPathComponent("files")
        outbox = directory.appendingPathComponent("outbox")
        try FileManager.default.createDirectory(at: filesDirectory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: outbox)
        try FileManager.default.createDirectory(at: outbox, withIntermediateDirectories: true)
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
            try Docs.save(db, doc, over: nil)
        }
        return doc.id
    }

    public func setText(_ text: String, of id: Item.ID) throws {
        try change(id) { try $0.setText(text) }
    }

    public func tag(_ id: Item.ID, _ tag: String) throws {
        try change(id) { try $0.setTag(tag, true) }
    }

    public func untag(_ id: Item.ID, _ tag: String) throws {
        try change(id) { try $0.setTag(tag, false) }
    }

    public func delete(_ id: Item.ID) throws {
        let files = try write { db in
            let files = try Files.stored(db, item: id)
            if try ItemState.cloud(db, id) != nil {
                try CloudDeletes.add(db, id)
            }
            try Items.delete(db, id)
            return files
        }
        removeFiles(files)
    }

    public func edit(_ id: Item.ID) async throws -> Editing {
        guard let state = try await read({ try Items.state($0, id) }) else {
            throw LibraryError.unknownItem(id)
        }
        let editing = Editing(library: self, id: id, text: state.text, version: state.version)
        await editing.listen(to: updates())
        return editing
    }

    func save(_ text: String, of id: Item.ID, basedOn version: Data) throws -> (text: String, version: Data) {
        try write { db in
            let (doc, stored) = try Docs.load(db, id, author: author)
            if version != stored.version, let fork = doc.fork(at: version) {
                try fork.setText(text)
                try doc.merge(fork)
            } else {
                try doc.setText(text)
            }
            if doc.version != stored.version {
                try Docs.save(db, doc, over: stored)
            }
            return (try doc.item.text, doc.version)
        }
    }

    nonisolated func version(of id: Item.ID) async throws -> Data? {
        try await read { try ItemState.version($0, id) }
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

    public func search(_ query: String, limit: Int = 30, tagged tag: String? = nil) async throws -> [SearchHit] {
        let tag = tag.map(Tags.normalised).flatMap { $0.isEmpty ? nil : $0 }
        let limit = max(limit, 0)
        let embedder = indexer?.embedder
        var meaning: [Float]?
        if let embedder, !query.allSatisfy(\.isWhitespace) {
            do {
                meaning = try await embedder.embedQuery(query)
            } catch {
                log.error("could not embed the search: \(String(describing: error), privacy: .public)")
            }
        }
        return try await database.read { [meaning] db in
            let words = try TextIndex.matches(db, query, tagged: tag, limit: limit * 2)
            var passages: [Item.ID: VectorMatch] = [:]
            var similar: [Item.ID] = []
            if let embedder, let meaning {
                for match in try Vectors.nearest(db, to: meaning, model: embedder.model, tagged: tag, limit: limit * 2)
                where match.score >= embedder.minimumScore && passages[match.item] == nil {
                    passages[match.item] = match
                    similar.append(match.item)
                }
            }
            let snippets = Dictionary(words.map { ($0.item, $0.snippet) }, uniquingKeysWith: { first, _ in first })
            return try Ranking.merge([words.map(\.item), similar], limit: limit).compactMap { id in
                guard let item = try Items.get(db, id) else { return nil }
                let passage = passages[id].map { Ranking.passage(item.text, start: $0.start, end: $0.end) }
                return SearchHit(item: item, snippet: snippets[id] ?? passage ?? "")
            }
        }
    }

    public func startEmbedding(with embedder: TextEmbedder, quiet: Duration = .seconds(10)) async {
        await indexer?.stop()
        let indexer = Indexer(library: self, embedder: embedder, quiet: quiet)
        self.indexer = indexer
        await indexer.start(listeningTo: updates())
    }

    public func flushEmbedding() async {
        await indexer?.flush()
    }

    public func startSync(cloudKitContainer: String) throws {
        sync = try Sync(database: database, containerID: cloudKitContainer, library: self)
    }

    public func syncNow() async throws {
        try await sync?.syncNow()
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

    func setChunks(_ chunks: [Chunk], model: String, for item: Item.ID, ifTextIs text: String) throws -> Bool {
        try write(announcing: false) { db in
            guard try Items.hasText(db, item, text) else { return false }
            try Vectors.set(db, item: item, model: model, chunks: chunks)
            try Items.setEmbedded(db, item, model: model)
            return true
        }
    }

    nonisolated func chunks(of item: Item.ID, model: String) async throws -> [Chunk] {
        try await database.read { try Vectors.of($0, item: item, model: model) }
    }

    nonisolated func itemsNeedingVectors(
        model: String, unchangedSince cutoff: Date, limit: Int
    ) async throws -> [(id: Item.ID, text: String)] {
        try await database.read { try Items.needingVectors($0, model: model, unchangedSince: cutoff, limit: limit) }
    }

    nonisolated func earliestChangeNeedingVectors(model: String, after cutoff: Date) async throws -> Date? {
        try await database.read { try Items.earliestChangeNeedingVectors($0, model: model, after: cutoff) }
    }

    nonisolated func nearest(
        to query: [Float], model: String, limit: Int = 30, tagged tag: String? = nil
    ) async throws -> [VectorMatch] {
        let tag = tag.map(Tags.normalised).flatMap { $0.isEmpty ? nil : $0 }
        return try await database.read { try Vectors.nearest($0, to: query, model: model, tagged: tag, limit: limit) }
    }

    nonisolated func document(_ id: Item.ID) async throws -> Data {
        try await read { try Docs.load($0, id, author: self.author).doc.snapshot() }
    }

    func change(_ id: Item.ID, _ body: (ItemDoc) throws -> Void) throws {
        try write { db in
            let (doc, stored) = try Docs.load(db, id, author: author)
            try body(doc)
            if doc.version != stored.version {
                try Docs.save(db, doc, over: stored)
            }
        }
    }

    func applyFromCloud(_ body: (Database) throws -> Cloud.Outcome) throws -> CloudChanges {
        let outcome = try write(announcing: false, body)
        removeFiles(outcome.removedFiles)
        sync?.add(outcome.changes)
        if outcome.touched {
            announce()
        }
        return outcome.changes
    }

    nonisolated func read<T: Sendable>(_ body: @Sendable @escaping (Database) throws -> T) async throws -> T {
        try await database.read(body)
    }

    func write<T>(announcing: Bool = true, _ body: (Database) throws -> T) throws -> T {
        let (result, changed, pending) = try database.write { db in
            let before = db.totalChangesCount
            let result = try body(db)
            let changed = db.totalChangesCount != before
            return (result, changed, changed && announcing && sync != nil ? try Cloud.pending(db) : nil)
        }
        if let pending {
            sync?.add(pending)
        }
        if changed && announcing {
            announce()
        }
        return result
    }

    private func announce() {
        listeners.removeAll { listener in
            if case .terminated = listener.yield() { true } else { false }
        }
    }

    private func removeFiles(_ files: [FileID]) {
        for file in files {
            remove(location(file))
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
