import Foundation
import Testing
@testable import VecStore

let photoSchema: Schema = [
    "title": .init(type: .string, fullText: true),
    "tags": .init(type: .strings),
    "rating": .init(type: .int),
]

func photos(_ db: SearchDB) throws -> Namespace {
    let photos = try db.namespace("photos", schema: photoSchema)
    try photos.upsert([
        Document(id: "a", ["title": .string("Ramen in Tokyo"), "tags": .strings(["food", "japan"]), "rating": .int(5)]),
        Document(id: "b", ["title": .string("Kyoto temples"), "tags": .strings(["japan"]), "rating": .int(4)]),
        Document(id: "c", ["title": .string("Pizza in Naples"), "tags": .strings(["food", "italy"])]),
    ])
    return photos
}

func ids(_ documents: [Document]) -> [String] {
    documents.map(\.id).sorted()
}

@Suite struct QueryTests {
    let db = try! SearchDB.inMemory()

    @Test func filterMatchesListElements() throws {
        let photos = try photos(db)
        #expect(ids(try photos.query(filter: .equal("tags", .string("japan")))) == ["a", "b"])
        #expect(ids(try photos.query(filter: .equal("rating", .int(4)))) == ["b"])
    }

    @Test func textMatchesAnyWord() throws {
        let photos = try photos(db)
        #expect(ids(try photos.query(text: "ramen pizza")) == ["a", "c"])
        #expect(ids(try photos.query(text: "nothing")) == [])
    }

    @Test func textAndFilterCombine() throws {
        let photos = try photos(db)
        #expect(ids(try photos.query(filter: .equal("tags", .string("japan")), text: "ramen pizza")) == ["a"])
    }

    @Test func noArgumentsReturnsEverything() throws {
        let photos = try photos(db)
        #expect(ids(try photos.query()) == ["a", "b", "c"])
        #expect(try photos.count() == 3)
    }

    @Test func limitIsRespected() throws {
        let photos = try photos(db)
        #expect(try photos.query(limit: 2).count == 2)
        #expect(try photos.query(filter: .equal("tags", .string("food")), limit: 1).count == 1)
        #expect(try photos.query(text: "in", limit: 1).count == 1)
        #expect(try photos.query(limit: -5).count == 0)
    }

    @Test func textOnANamespaceWithoutFullTextFindsNothing() throws {
        let numbers = try db.namespace("numbers", schema: ["n": .init(type: .int)])
        try numbers.upsert([Document(id: "a", ["n": .int(1)])])
        #expect(try numbers.query(text: "1") == [])
    }
}

@Suite struct WriteTests {
    let db = try! SearchDB.inMemory()

    @Test func patchChangesOnlyGivenFieldsAndReindexes() throws {
        let photos = try photos(db)
        try photos.patch([Document(id: "a", ["title": .string("Sushi in Tokyo")])])

        #expect(try photos.get(id: "a") == Document(id: "a", ["title": .string("Sushi in Tokyo"), "tags": .strings(["food", "japan"]), "rating": .int(5)]))
        #expect(ids(try photos.query(text: "ramen")) == [])
        #expect(ids(try photos.query(text: "sushi")) == ["a"])
    }

    @Test func patchIgnoresMissingDocuments() throws {
        let photos = try photos(db)
        try photos.patch([Document(id: "missing", ["rating": .int(1)])])
        #expect(try photos.get(id: "missing") == nil)
        #expect(try photos.count() == 3)
    }

    @Test func upsertReplacesTheWholeDocument() throws {
        let photos = try photos(db)
        try photos.upsert([Document(id: "a", ["title": .string("Sushi in Tokyo")])])

        #expect(try photos.get(id: "a") == Document(id: "a", ["title": .string("Sushi in Tokyo")]))
        #expect(ids(try photos.query(filter: .equal("tags", .string("japan")))) == ["b"])
    }

    @Test func writesInTheSameMillisecondKeepTheLast() throws {
        let photos = try photos(db)
        for rating in 1...3 {
            try photos.upsert([Document(id: "b", ["rating": .int(Int64(rating))])])
        }
        #expect(try photos.get(id: "b")?.attributes["rating"] == .int(3))
    }

    @Test func deleteHidesEverywhereAndUpsertRevives() throws {
        let photos = try photos(db)
        try photos.delete(ids: ["c"])

        #expect(try photos.get(id: "c") == nil)
        #expect(try photos.count() == 2)
        #expect(ids(try photos.query(text: "pizza")) == [])
        #expect(ids(try photos.query(filter: .equal("tags", .string("italy")))) == [])

        try photos.patch([Document(id: "c", ["title": .string("Pizza again")])])
        #expect(try photos.get(id: "c") == nil)

        try photos.upsert([Document(id: "c", ["title": .string("Pizza again")])])
        #expect(try photos.get(id: "c") == Document(id: "c", ["title": .string("Pizza again")]))
        #expect(ids(try photos.query(text: "pizza")) == ["c"])
    }

    @Test func unchangedValuesKeepTheirTimestamps() throws {
        let notes = try db.namespace("notes", schema: ["title": .init(type: .string), "tags": .init(type: .strings)])
        try notes.upsert([Document(id: "d", ["title": .string("a"), "tags": .strings(["x"])])])
        let before = try timestamps(notes, "d")
        Thread.sleep(forTimeInterval: 0.01)
        try notes.upsert([Document(id: "d", ["title": .string("b"), "tags": .strings(["x"])])])
        let after = try timestamps(notes, "d")

        #expect(after["tags"] == before["tags"])
        #expect(after["title"]! > before["title"]!)
    }

    @Test func emptyUpsertOfANewDocumentDoesNothing() throws {
        let photos = try photos(db)
        try photos.upsert([Document(id: "empty", [:])])
        #expect(try photos.get(id: "empty") == nil)
        #expect(try photos.count() == 3)
    }

    @Test func uuidIDsAreLowercased() throws {
        let photos = try photos(db)
        let id = UUID()
        try photos.upsert([Document(id: id, ["rating": .int(1)])])
        #expect(try photos.get(id: id.uuidString.lowercased()) != nil)
    }

    @Test func nanIsAccepted() throws {
        let floats = try db.namespace("floats", schema: ["v": .init(type: .float)])
        try floats.upsert([Document(id: "n", ["v": .float(.nan)])])
        #expect(try floats.count() == 1)
    }

    func timestamps(_ namespace: Namespace, _ id: String) throws -> [String: Int64] {
        try namespace.store.writer.read { db in
            let row = try #require(try Documents.find(db, namespaceID: namespace.id, externalID: id))
            return Dictionary(uniqueKeysWithValues: try Attributes.all(db, documentID: row.id).map { ($0.name, $0.modifiedAt) })
        }
    }
}

@Suite struct SchemaTests {
    let db = try! SearchDB.inMemory()

    @Test func makingAnAttributeFilterableBackfillsIt() throws {
        _ = try photos(db)
        let reopened = try db.namespace("photos", schema: [
            "title": .init(type: .string, fullText: true, filterable: true),
            "tags": .init(type: .strings, filterable: false),
            "rating": .init(type: .int),
        ])

        #expect(ids(try reopened.query(filter: .equal("title", .string("Kyoto temples")))) == ["b"])
        #expect(throws: SearchDBError.notFilterable("tags")) {
            try reopened.query(filter: .equal("tags", .string("japan")))
        }
        #expect(ids(try reopened.query(text: "kyoto")) == ["b"])
    }

    @Test func addingAFullTextAttributeIndexesExistingValues() throws {
        let v1 = try db.namespace("notes", schema: ["title": .init(type: .string), "body": .init(type: .string)])
        try v1.upsert([Document(id: "d", ["title": .string("hello"), "body": .string("world")])])
        let v2 = try db.namespace("notes", schema: ["title": .init(type: .string), "body": .init(type: .string, fullText: true)])

        #expect(ids(try v2.query(text: "world")) == ["d"])
    }

    @Test func attributesOutsideTheSchemaSurviveUpsert() throws {
        let v1 = try db.namespace("drop", schema: ["title": .init(type: .string), "tag": .init(type: .string)])
        try v1.upsert([Document(id: "d", ["title": .string("a"), "tag": .string("x")])])
        let v2 = try db.namespace("drop", schema: ["title": .init(type: .string)])
        try v2.upsert([Document(id: "d", ["title": .string("b")])])
        #expect(try v2.get(id: "d") == Document(id: "d", ["title": .string("b")]))

        let v3 = try db.namespace("drop", schema: ["title": .init(type: .string), "tag": .init(type: .string)])
        #expect(try v3.get(id: "d") == Document(id: "d", ["title": .string("b"), "tag": .string("x")]))
    }

    @Test func removeAttributeMakesItStartEmptyWhenReAdded() throws {
        let v1 = try db.namespace("drop", schema: ["title": .init(type: .string), "tag": .init(type: .string)])
        try v1.upsert([Document(id: "d", ["title": .string("a"), "tag": .string("x")])])
        let v2 = try db.namespace("drop", schema: ["title": .init(type: .string)])
        try v2.removeAttribute("tag")

        let v3 = try db.namespace("drop", schema: ["title": .init(type: .string), "tag": .init(type: .string)])
        #expect(try v3.get(id: "d") == Document(id: "d", ["title": .string("a")]))
        #expect(try v3.query(filter: .equal("tag", .string("x"))) == [])
        #expect(throws: SearchDBError.invalidName("_deleted")) { try v3.removeAttribute("_deleted") }
    }

    @Test func storedValuesOfAnOldTypeAreNotIndexed() throws {
        let v1 = try db.namespace("retype", schema: ["v": .init(type: .int)])
        try v1.upsert([Document(id: "d", ["v": .int(42)])])
        _ = try db.namespace("retype", schema: [:])
        let v3 = try db.namespace("retype", schema: ["v": .init(type: .string, fullText: true)])

        #expect(ids(try v3.query(text: "42")) == [])
        #expect(try v3.get(id: "d") == Document(id: "d", [:]))
    }

    @Test func duplicateSchemaKeysKeepTheLast() {
        let schema: Schema = ["a": .init(type: .int), "a": .init(type: .string)]
        #expect(schema.attributes["a"]?.type == .string)
    }

    @Test func handlesGoStaleWhenTheSchemaChanges() throws {
        let v1 = try db.namespace("s", schema: ["title": .init(type: .string)])
        let v2 = try db.namespace("s", schema: ["title": .init(type: .string), "body": .init(type: .string)])

        #expect(throws: SearchDBError.staleNamespace("s")) { try v1.upsert([Document(id: "d", ["title": .string("x")])]) }
        #expect(throws: SearchDBError.staleNamespace("s")) { try v1.count() }
        try v2.upsert([Document(id: "d", ["body": .string("ok")])])

        _ = try db.namespace("s", schema: ["title": .init(type: .string), "body": .init(type: .string)])
        #expect(try v2.count() == 1)
    }

    @Test func handlesGoStaleWhenTheNamespaceIsDeleted() throws {
        let old = try db.namespace("old", schema: ["t": .init(type: .string)])
        try db.deleteNamespace("old")
        let new = try db.namespace("new", schema: ["t": .init(type: .string)])

        #expect(throws: SearchDBError.staleNamespace("old")) { try old.upsert([Document(id: "x", ["t": .string("leak")])]) }
        #expect(try new.count() == 0)
    }
}

@Suite struct ErrorTests {
    let db = try! SearchDB.inMemory()

    @Test func badSchemas() throws {
        _ = try photos(db)
        #expect(throws: SearchDBError.typeChanged(name: "rating", from: .int, to: .float)) {
            try db.namespace("photos", schema: ["rating": .init(type: .float)])
        }
        #expect(throws: SearchDBError.fullTextNeedsString("n")) {
            try db.namespace("x", schema: ["n": .init(type: .int, fullText: true)])
        }
        for name in ["_deleted", "1a", "a-b", "é", String(repeating: "a", count: 254)] {
            #expect(throws: SearchDBError.invalidName(name)) {
                try db.namespace("x", schema: [name: .init(type: .int)])
            }
        }
    }

    @Test func badNamespaceNames() {
        for name in ["", "_x", "é", String(repeating: "a", count: 256)] {
            #expect(throws: SearchDBError.invalidName(name)) {
                try db.namespace(name, schema: [:])
            }
        }
    }

    @Test func badDocuments() throws {
        let photos = try photos(db)
        #expect(throws: SearchDBError.unknownAttribute("nope")) {
            try photos.upsert([Document(id: "x", ["nope": .int(1)])])
        }
        #expect(throws: SearchDBError.typeMismatch(name: "rating", expected: .int, got: .string)) {
            try photos.upsert([Document(id: "x", ["rating": .string("5")])])
        }
        for id in ["", "_x", "é", String(repeating: "a", count: 256)] {
            #expect(throws: SearchDBError.invalidID(id)) {
                try photos.upsert([Document(id: id, ["rating": .int(1)])])
            }
        }
    }

    @Test func badFilters() throws {
        let photos = try photos(db)
        #expect(throws: SearchDBError.notFilterable("title")) {
            try photos.query(filter: .equal("title", .string("x")))
        }
        #expect(throws: SearchDBError.typeMismatch(name: "rating", expected: .int, got: .string)) {
            try photos.query(filter: .equal("rating", .string("5")))
        }
        #expect(throws: SearchDBError.typeMismatch(name: "tags", expected: .string, got: .strings)) {
            try photos.query(filter: .equal("tags", .strings(["a"])))
        }
    }
}

@Suite struct StorageTests {
    @Test func dataSurvivesReopeningTheFile() throws {
        let path = try temporaryPath()
        do {
            _ = try photos(try SearchDB(path: path))
        }
        let reopened = try SearchDB(path: path).namespace("photos", schema: photoSchema)
        #expect(ids(try reopened.query(text: "ramen")) == ["a"])
    }

    @Test func deleteLocalDataRemovesTheFiles() throws {
        let path = try temporaryPath()
        do {
            _ = try photos(try SearchDB(path: path))
        }
        try SearchDB.deleteLocalData(path: path)
        #expect(try SearchDB(path: path).namespaces() == [])
    }

    @Test func deleteNamespaceRemovesItsData() throws {
        let db = try SearchDB.inMemory()
        _ = try photos(db)
        try db.deleteNamespace("photos")
        #expect(try db.namespaces() == [])

        let recreated = try db.namespace("photos", schema: photoSchema)
        #expect(try recreated.count() == 0)
        #expect(ids(try recreated.query(text: "ramen")) == [])
    }

    func temporaryPath() throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("db.sqlite").path
    }
}
