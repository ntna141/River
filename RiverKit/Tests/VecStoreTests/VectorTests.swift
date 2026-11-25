import Foundation
import GRDB
import Testing
@testable import VecStore

let placesSchema: Schema = [
    "name": .init(type: .string, fullText: true),
    "country": .init(type: .string),
    "embedding": .init(type: .vector(3)),
]

func nearest(_ namespace: Namespace, _ vector: [Float], filter: Filter? = nil, limit: Int = 10) throws -> [String] {
    try namespace.query(filter: filter, nearest: ("embedding", vector), limit: limit).map(\.id)
}

func vector(_ document: Document?) -> [Float]? {
    guard case .vector(let value)? = document?.attributes["embedding"] else { return nil }
    return value
}

func close(_ a: [Float]?, _ b: [Float]) -> Bool {
    guard let a, a.count == b.count else { return false }
    return zip(a, b).allSatisfy { abs($0 - $1) < 0.002 }
}

func vectorIndexProblems(_ store: Store) throws -> [String] {
    try store.writer.read { db in
        var problems: [String] = []
        var expectedCount = 0
        for namespace in try Namespaces.all(db) {
            for (name, attribute) in try Schema(json: namespace.schema).attributes {
                guard let dimensions = attribute.type.dimensions else { continue }
                let size = dimensions * 2
                let blocks = try Row.fetchAll(
                    db, sql: "SELECT id, ids, vectors FROM vector_blocks WHERE namespace_id = ? AND name = ? ORDER BY id",
                    arguments: [namespace.id, name]
                )
                var indexed: [Int64: Data] = [:]
                for (position, block) in blocks.enumerated() {
                    let blockID: Int64 = block[0]
                    let ids: Data = block[1]
                    let vectors: Data = block[2]
                    let count = ids.count / 8
                    if count == 0 || count > Vectors.blockSize || (position < blocks.count - 1 && count != Vectors.blockSize) {
                        problems.append("\(namespace.name).\(name) block \(blockID) holds \(count)")
                    }
                    if vectors.count != count * size {
                        problems.append("\(namespace.name).\(name) block \(blockID) has \(vectors.count) vector bytes")
                        continue
                    }
                    for slot in 0..<count {
                        let documentID = ids.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: slot * 8, as: Int64.self) }
                        indexed[documentID] = vectors.subdata(in: slot * size..<(slot + 1) * size)
                        let row = try Row.fetchOne(
                            db, sql: "SELECT block_id, slot FROM vector_slots WHERE document_id = ? AND name = ?",
                            arguments: [documentID, name]
                        )
                        let storedBlock: Int64? = row?[0]
                        let storedSlot: Int? = row?[1]
                        if storedBlock != blockID || storedSlot != slot {
                            problems.append("\(namespace.name).\(name) document \(documentID) slot points elsewhere")
                        }
                    }
                }
                var expected: [Int64: Data] = [:]
                for (documentID, value) in try Attributes.values(db, namespaceID: namespace.id, name: name) {
                    expected[documentID] = Vectors.data(value, dimensions: dimensions)
                }
                if indexed != expected {
                    problems.append("\(namespace.name).\(name) index has \(indexed.count) vectors, attributes have \(expected.count)")
                }
                expectedCount += expected.count
            }
        }
        let slots = try Int.fetchOne(db, sql: "SELECT count(*) FROM vector_slots")!
        let packed = try Int.fetchOne(db, sql: "SELECT coalesce(sum(length(ids)), 0) / 8 FROM vector_blocks")!
        if slots != expectedCount || packed != expectedCount {
            problems.append("\(slots) slots and \(packed) packed vectors, expected \(expectedCount)")
        }
        return problems
    }
}

@Suite struct VectorTests {
    let db = try! SearchDB.inMemory()

    func places() throws -> Namespace {
        let places = try db.namespace("places", schema: placesSchema)
        try places.upsert([
            Document(id: "tokyo", ["name": .string("Tokyo"), "country": .string("japan"), "embedding": .vector([1, 0, 0])]),
            Document(id: "kyoto", ["name": .string("Kyoto"), "country": .string("japan"), "embedding": .vector([0.8, 0.6, 0])]),
            Document(id: "naples", ["name": .string("Naples"), "country": .string("italy"), "embedding": .vector([0, 1, 0])]),
            Document(id: "rome", ["name": .string("Rome"), "country": .string("italy")]),
        ])
        return places
    }

    @Test func nearestComesFirst() throws {
        let places = try places()
        #expect(try nearest(places, [1, 0.1, 0]) == ["tokyo", "kyoto", "naples"])
        #expect(try nearest(places, [0, 5, 0], limit: 1) == ["naples"])
        #expect(try nearest(places, [0, 1, 0], limit: 0) == [])
    }

    @Test func filterNarrowsNearest() throws {
        let places = try places()
        #expect(try nearest(places, [0, 1, 0], filter: .equal("country", .string("japan"))) == ["kyoto", "tokyo"])
        #expect(try nearest(places, [0, 1, 0], filter: .equal("country", .string("italy"))) == ["naples"])
    }

    @Test func vectorsAreStoredNormalized() throws {
        let places = try places()
        try places.patch([Document(id: "rome", ["embedding": .vector([3, 4, 0])])])
        #expect(close(vector(try places.get(id: "rome")), [0.6, 0.8, 0]))
        #expect(close(vector(try places.get(id: "tokyo")), [1, 0, 0]))

        try places.patch([Document(id: "rome", ["embedding": .vector([3e-23, 0, 0])])])
        #expect(close(vector(try places.get(id: "rome")), [1, 0, 0]))
        try places.patch([Document(id: "rome", ["embedding": .vector([.greatestFiniteMagnitude, .greatestFiniteMagnitude, 0])])])
        #expect(close(vector(try places.get(id: "rome")), [0.7071, 0.7071, 0]))
    }

    @Test func equalScoresAreOrderedByID() throws {
        let places = try db.namespace("places", schema: placesSchema)
        try places.upsert(["c", "a", "d", "b"].map { Document(id: $0, ["embedding": .vector([1, 0, 0])]) })
        #expect(try nearest(places, [1, 0, 0]) == ["a", "b", "c", "d"])
    }

    @Test func largeLimitsReturnEverythingInOrder() throws {
        let places = try db.namespace("places", schema: placesSchema)
        try places.upsert((0..<700).map { index in
            let angle = Float(index) / 700 * .pi / 2
            return Document(id: String(format: "p%03d", index), ["embedding": .vector([cos(angle), sin(angle), 0])])
        })
        let stored = try places.query(limit: 1000)
        func expected(_ axis: Int, _ limit: Int) -> [String] {
            stored
                .map { (id: $0.id, score: vector($0)![axis]) }
                .sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }
                .prefix(limit)
                .map(\.id)
        }
        #expect(try nearest(places, [1, 0, 0], limit: 5000) == expected(0, 700))
        #expect(try nearest(places, [0, 1, 0], limit: 300) == expected(1, 300))
        #expect(try nearest(places, [0, 1, 0], limit: 7) == expected(1, 7))
    }

    @Test func editsDeletesAndRevivesUpdateResults() throws {
        let places = try places()
        try places.patch([Document(id: "tokyo", ["embedding": .vector([0, 0, 1])])])
        #expect(try nearest(places, [0, 0, 1], limit: 1) == ["tokyo"])

        try places.delete(ids: ["tokyo"])
        #expect(try nearest(places, [0.1, 0, 1]) == ["kyoto", "naples"])

        try places.upsert([Document(id: "tokyo", ["name": .string("Tokyo"), "embedding": .vector([0, 0, 1])])])
        #expect(try nearest(places, [0, 0, 1], limit: 1) == ["tokyo"])

        try places.upsert([Document(id: "kyoto", ["name": .string("Kyoto")])])
        #expect(try nearest(places, [0, 1, 0.1]) == ["naples", "tokyo"])
    }

    @Test func removeAttributeClearsVectors() throws {
        let places = try places()
        try places.removeAttribute("embedding")
        #expect(try nearest(places, [1, 0, 0]) == [])
        #expect(vector(try places.get(id: "tokyo")) == nil)
    }

    @Test func droppingTheVectorFromTheSchemaThenReAddingIndexesExistingValues() throws {
        _ = try places()
        var withoutVector = placesSchema
        withoutVector.attributes["embedding"] = nil
        let v2 = try db.namespace("places", schema: withoutVector)
        #expect(throws: SearchDBError.notVector("embedding")) { try nearest(v2, [1, 0, 0]) }

        let v3 = try db.namespace("places", schema: placesSchema)
        #expect(try nearest(v3, [1, 0.1, 0]) == ["tokyo", "kyoto", "naples"])
    }

    @Test func reAddingWithNewDimensionsIgnoresOldValues() throws {
        _ = try places()
        var withoutVector = placesSchema
        withoutVector.attributes["embedding"] = nil
        _ = try db.namespace("places", schema: withoutVector)
        var wider = placesSchema
        wider.attributes["embedding"] = .init(type: .vector(4))
        let v3 = try db.namespace("places", schema: wider)

        #expect(try nearest(v3, [1, 0, 0, 0]) == [])
        #expect(vector(try v3.get(id: "tokyo")) == nil)
        try v3.patch([Document(id: "tokyo", ["embedding": .vector([0, 0, 0, 1])])])
        #expect(try nearest(v3, [0, 0, 0, 1]) == ["tokyo"])
    }

    @Test func badVectors() throws {
        let places = try places()
        #expect(throws: SearchDBError.typeMismatch(name: "embedding", expected: .vector(3), got: .vector(2))) {
            try places.upsert([Document(id: "x", ["embedding": .vector([1, 0])])])
        }
        for bad: [Float] in [[0, 0, 0], [.nan, 1, 0], [.infinity, 1, 0]] {
            #expect(throws: SearchDBError.invalidVector("embedding")) {
                try places.upsert([Document(id: "x", ["embedding": .vector(bad)])])
            }
            #expect(throws: SearchDBError.invalidVector("embedding")) { try nearest(places, bad) }
        }
        #expect(throws: SearchDBError.typeMismatch(name: "embedding", expected: .vector(3), got: .vector(4))) {
            try nearest(places, [1, 0, 0, 0])
        }
        #expect(throws: SearchDBError.notVector("country")) {
            try places.query(nearest: ("country", [1, 0, 0]))
        }
        #expect(throws: SearchDBError.textAndVector) {
            try places.query(text: "tokyo", nearest: ("embedding", [1, 0, 0]))
        }
    }

    @Test func badVectorSchemas() throws {
        _ = try places()
        #expect(throws: SearchDBError.invalidVector("v")) {
            try db.namespace("x", schema: ["v": .init(type: .vector(3), filterable: true)])
        }
        #expect(throws: SearchDBError.invalidVector("v")) {
            try db.namespace("x", schema: ["v": .init(type: .vector(0))])
        }
        #expect(throws: SearchDBError.fullTextNeedsString("v")) {
            try db.namespace("x", schema: ["v": .init(type: .vector(3), fullText: true)])
        }
        var changed = placesSchema
        changed.attributes["embedding"] = .init(type: .vector(4))
        #expect(throws: SearchDBError.typeChanged(name: "embedding", from: .vector(3), to: .vector(4))) {
            try db.namespace("places", schema: changed)
        }
    }

    @Test func vectorsSurviveReopeningTheFile() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        defer { try? SearchDB.deleteLocalData(path: path) }
        let schema: Schema = ["embedding": .init(type: .vector(384))]
        var random = SeededGenerator(state: 7)
        let vectors = (0..<200).map { _ in (0..<384).map { _ in Float.random(in: -1...1, using: &random) } }
        do {
            let docs = try SearchDB(path: path).namespace("docs", schema: schema)
            try docs.upsert(vectors.indices.map { Document(id: "d\($0)", ["embedding": .vector(vectors[$0])]) })
        }
        do {
            let db = try SearchDB(path: path)
            let docs = try db.namespace("docs", schema: schema)
            for index in stride(from: 0, to: 200, by: 17) {
                #expect(try docs.query(nearest: ("embedding", vectors[index]), limit: 1).map(\.id) == ["d\(index)"])
            }
            try docs.delete(ids: (0..<200).filter { $0 % 4 == 0 }.map { "d\($0)" })
            #expect(try vectorIndexProblems(db.store) == [])
        }
        let db = try SearchDB(path: path)
        let docs = try db.namespace("docs", schema: schema)
        #expect(try docs.query(nearest: ("embedding", vectors[1]), limit: 1000).count == 150)
        #expect(try docs.query(nearest: ("embedding", vectors[0]), limit: 1).map(\.id) != ["d0"])
        #expect(try vectorIndexProblems(db.store) == [])
    }

    @Test(arguments: 0..<20)
    func resultsMatchEveryStoredVectorAfterManyChanges(seed: UInt64) throws {
        var random = SeededGenerator(state: seed)
        let schema: Schema = ["embedding": .init(type: .vector(8)), "group": .init(type: .int)]
        let namespace = try db.namespace("many", schema: schema)
        let ids = (0..<150).map { "d\($0)" }
        func randomVector() -> [Float] { (0..<8).map { _ in Float.random(in: -1...1, using: &random) } }

        for step in 1...600 {
            let id = ids.randomElement(using: &random)!
            switch Int.random(in: 0..<100, using: &random) {
            case 0..<50:
                var attributes: [String: AttributeValue] = ["group": .int(Int64.random(in: 0..<3, using: &random))]
                if Int.random(in: 0..<10, using: &random) > 0 {
                    attributes["embedding"] = .vector(randomVector())
                }
                try namespace.upsert([Document(id: id, attributes)])
            case 50..<75:
                try namespace.patch([Document(id: id, ["embedding": .vector(randomVector())])])
            case 75..<99:
                try namespace.delete(ids: [id])
            default:
                try namespace.removeAttribute("embedding")
            }
            if step % 50 == 0 {
                try checkAgainstStoredVectors(namespace, ids: ids, query: randomVector(), seed: seed)
                #expect(try vectorIndexProblems(db.store) == [], "seed \(seed)")
            }
        }
    }

    func checkAgainstStoredVectors(_ namespace: Namespace, ids: [String], query: [Float], seed: UInt64) throws {
        var stored: [String: (vector: [Float], group: AttributeValue?)] = [:]
        for id in ids {
            if let document = try namespace.get(id: id), let value = vector(document) {
                stored[id] = (value, document.attributes["group"])
            }
        }
        let length = query.reduce(0) { $0 + $1 * $1 }.squareRoot()
        func score(_ id: String) -> Float {
            zip(stored[id]!.vector, query).reduce(0) { $0 + $1.0 * $1.1 / length }
        }

        let results = try nearest(namespace, query, limit: 1000)
        #expect(results.count == stored.count && Set(results) == Set(stored.keys), "seed \(seed)")
        let scores = results.map(score)
        #expect(zip(scores, scores.dropFirst()).allSatisfy { $0 + 0.001 >= $1 }, "seed \(seed) scores out of order")

        let grouped = try nearest(namespace, query, filter: .equal("group", .int(1)), limit: 1000)
        #expect(Set(grouped) == Set(stored.filter { $0.value.group == .int(1) }.keys), "seed \(seed)")

        for id in stored.keys.sorted().prefix(5) {
            #expect(try nearest(namespace, stored[id]!.vector, limit: 1) == [id], "seed \(seed) \(id) is not nearest to itself")
        }
    }
}
