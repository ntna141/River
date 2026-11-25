import Automerge
import Foundation
import GRDB
import Testing
@testable import DocStore

let seed = Data(base64Encoded: """
    hW9Kg6XvrisAbgEQtxsK5+XC85wydvge5CsPJAHsnbxPKlpifeTNny2hwJe8C7IkQ23ntTtoPvf0bHPVnwYBAgMCEwIjAkACVgIHFQYhAiMCNAFCAlYC\
    gAECfwB/AX8BfwB/AH8HfwR0ZXh0fwB/AQF/BH8AfwAA
    """)!

struct Oops: Error {}

func note(_ doc: Document) throws -> ObjId {
    guard case let .Object(note, .Text) = try doc.get(obj: .ROOT, key: "text") else { throw Oops() }
    return note
}

func text(_ doc: Document) throws -> String {
    try doc.text(obj: note(doc))
}

func append(_ string: String) -> @Sendable (Document) throws -> Void {
    { doc in
        let note = try note(doc)
        try doc.spliceText(obj: note, start: doc.length(obj: note), delete: 0, value: string)
    }
}

func bulk(_ count: Int = 100) -> String {
    (0..<count).map { _ in UUID().uuidString }.joined()
}

func authors(_ doc: Document) -> Int {
    Set(doc.getHistory().compactMap { doc.change(hash: $0)?.actorId }).count
}

func withStore(_ body: (DocStore, URL) async throws -> Void) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("docstore-tests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    try await body(try DocStore(directory: directory, seed: seed), directory)
}

func source(in directory: URL, _ contents: String) throws -> URL {
    let url = directory.appendingPathComponent("source-\(UUID().uuidString)")
    try Data(contents.utf8).write(to: url)
    return url
}

func storedFiles(_ directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("files").path)
}

func rows(_ directory: URL, in table: String) throws -> Int {
    try DatabaseQueue(path: directory.appendingPathComponent("store.sqlite").path).read { db in
        try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)")!
    }
}

func execute(_ directory: URL, _ sql: String, _ arguments: StatementArguments = []) throws {
    try DatabaseQueue(path: directory.appendingPathComponent("store.sqlite").path).write { db in
        try db.execute(sql: sql, arguments: arguments)
    }
}

func signals(_ store: DocStore, after action: () async throws -> Void) async throws -> Bool {
    let updates = await store.updates()
    var subscribed = updates.makeAsyncIterator()
    _ = await subscribed.next()
    try await action()
    return await withTaskGroup(of: Bool.self) { group in
        group.addTask {
            for await _ in updates { return true }
            return false
        }
        group.addTask {
            try? await Task.sleep(for: .milliseconds(300))
            return false
        }
        let first = await group.next()!
        group.cancelAll()
        return first
    }
}

func expect(
    _ store: DocStore, signals expected: Bool, sourceLocation: SourceLocation = #_sourceLocation,
    after action: () async throws -> Void
) async throws {
    let signalled = try await signals(store, after: action)
    #expect(signalled == expected, sourceLocation: sourceLocation)
}
