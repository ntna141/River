import Foundation
import GRDB
import Loro
import Testing
@testable import RiverLibrary

struct Oops: Error {}

func withLibrary(_ body: (Library, URL) async throws -> Void) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-tests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    try await body(try Library(directory: directory), directory)
}

func bulk(_ count: Int = 100) -> String {
    (0..<count).map { _ in UUID().uuidString }.joined()
}

func copy(_ library: Library, _ id: Item.ID) async throws -> ItemDoc {
    try ItemDoc(id, saved: [try await library.document(id)], author: .random(in: 0 ..< .max))
}

func saved(_ library: Library, _ id: Item.ID) async throws -> Item {
    let item = try await copy(library, id).item
    return Item(
        id: item.id, createdAt: item.createdAt, editedAt: item.editedAt, text: item.text, tags: try await library.item(id).tags, source: item.source,
        origin: item.origin, kind: item.kind, pin: item.pin, asset: item.asset,
        cloudAsset: item.cloudAsset, trashed: item.trashed
    )
}

func insertBeforeTrash(_ db: Database, _ doc: ItemDoc) throws {
    let item = try doc.item
    try Items.insert(db, doc.id, snapshot: doc.snapshot(), version: doc.version)
    try db.execute(
        sql: "UPDATE items SET created = :now, modified = :now, link = :link, kind = :kind, text = :text, preview = :text WHERE id = :id",
        arguments: [
            "now": item.createdAt.milliseconds, "link": item.source?.fields.link, "kind": item.kind?.rawValue, "text": item.text,
            "id": item.id.rawValue,
        ]
    )
}

func authors(_ library: Library, _ id: Item.ID) async throws -> Int {
    try await copy(library, id).document.oplogVv().toHashmap().count
}

func source(in directory: URL, _ contents: String) throws -> URL {
    let url = directory.appendingPathComponent("source-\(UUID().uuidString)")
    try Data(contents.utf8).write(to: url)
    return url
}

func storedFiles(_ directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("files").path)
}

func database(_ directory: URL) throws -> DatabaseQueue {
    try DatabaseQueue(path: directory.appendingPathComponent("store.sqlite").path)
}

func pendingEdits(_ directory: URL, of id: Item.ID? = nil) throws -> Int {
    try database(directory).read { db in
        try Int.fetchOne(
            db, sql: "SELECT count(*) FROM edits WHERE :id IS NULL OR item_id = :id", arguments: ["id": id?.rawValue]
        )!
    }
}

func rows(_ directory: URL, in table: String) throws -> Int {
    try database(directory).read { db in
        try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)")!
    }
}

func execute(_ directory: URL, _ sql: String, _ arguments: StatementArguments = []) throws {
    try database(directory).write { db in
        try db.execute(sql: sql, arguments: arguments)
    }
}

func expect(
    _ library: Library, signals expected: Bool, sourceLocation: SourceLocation = #_sourceLocation,
    after action: () async throws -> Void
) async throws {
    let updates = await library.updates()
    var subscribed = updates.makeAsyncIterator()
    _ = await subscribed.next()
    try await action()
    let signalled = await withTaskGroup(of: Bool.self) { group in
        group.addTask {
            for await _ in updates { return true }
            return false
        }
        group.addTask {
            try? await Task.sleep(for: .milliseconds(50))
            return false
        }
        let first = await group.next()!
        group.cancelAll()
        return first
    }
    #expect(signalled == expected, sourceLocation: sourceLocation)
}

extension Library {
    func setVectors(_ vectors: [[Float]], model: String, for id: Item.ID) async throws {
        guard let parts = try await read({ try Items.parts($0, id) }) else {
            throw LibraryError.unknownItem(id)
        }
        let chunks = try vectors.enumerated().map { index, vector in
            guard let packed = Vectors.pack(vector) else { throw Oops() }
            return Chunk(start: index, end: index, fingerprint: Data([UInt8(index)]), vector: packed)
        }
        _ = try setChunks(chunks, model: model, for: id, ifPartsAre: parts)
    }

    func vectors(for id: Item.ID, model: String) async throws -> [[Float]] {
        try await chunks(of: id, model: model).map { Vectors.unpack($0.vector) }
    }

    func waiting(model: String = "fake", pictures: Bool = false) async throws -> Int {
        try await itemsNeedingVectors(model: model, pictures: pictures, unchangedSince: .distantFuture, limit: 10_000).count
    }
}

func settle(_ directory: URL) throws {
    try execute(directory, "UPDATE items SET modified = modified - 3600000")
}

let concepts: [[String]] = [
    ["airport", "flight", "plane", "travel"], ["receipt", "invoice", "bill", "payment"],
    ["garden", "plant", "flower", "soil"], ["recipe", "cook", "dinner", "food"],
]

func meaning(_ text: String) -> [Float] {
    var vector = [Float](repeating: 0, count: 8)
    for word in text.lowercased().split(whereSeparator: { !$0.isLetter }) {
        if let concept = concepts.firstIndex(where: { $0.contains(String(word)) }) {
            vector[concept] += 1
        } else {
            vector[4 + word.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 4] += 0.01
        }
    }
    return vector
}

actor Embedded {
    private(set) var all: [String] = []

    func add(_ new: [String]) {
        all += new
    }

    func clear() {
        all = []
    }
}

actor Moments {
    private(set) var all: [Date] = []

    func mark() {
        all.append(Date())
    }
}

func fakeEmbedder(
    model: String = "fake", budget: Int = 500, recording: Embedded = Embedded(),
    before: @escaping @Sendable () async throws -> Void = {},
    failing: @escaping @Sendable (String) -> Bool = { _ in false }
) -> TextEmbedder {
    TextEmbedder(
        model: model, maxTokens: budget, minimumScore: 0.25,
        countTokens: { $0.split(whereSeparator: \.isWhitespace).count },
        embedDocuments: { texts in
            try await before()
            await recording.add(texts)
            return texts.map { failing($0) ? .failure(Oops()) : .success(meaning($0)) }
        },
        embedQuery: { meaning($0) }
    )
}

func eventually(_ condition: () async throws -> Bool) async throws -> Bool {
    for _ in 0..<1200 {
        if try await condition() { return true }
        try await Task.sleep(for: .milliseconds(25))
    }
    return false
}
