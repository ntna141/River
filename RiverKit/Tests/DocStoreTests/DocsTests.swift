import Automerge
import Foundation
import Testing
@testable import DocStore

@Suite struct DocsTests {
    @Test func createdDocCanBeRead() async throws {
        try await withStore { store, _ in
            let id = try await store.create(DocID(), append("hello"))
            #expect(try await store.read(id, text) == "hello")
        }
    }

    @Test func unknownDocs() async throws {
        try await withStore { store, _ in
            let missing = DocID()
            await #expect(throws: StoreError.unknownDoc(missing)) {
                try await store.read(missing, text)
            }
            await #expect(throws: StoreError.unknownDoc(missing)) {
                try await store.edit(missing, append("x"))
            }
            try await store.delete(missing)
            #expect(try await store.changes(after: 0).isEmpty)
        }
    }

    @Test func creatingAnExistingIDFailsAndKeepsTheOriginal() async throws {
        try await withStore { store, _ in
            let id = try await store.create(DocID(), append("original"))
            let before = try await store.changes(after: 0)
            await #expect(throws: (any Error).self) {
                try await store.create(id, append("replacement"))
            }
            #expect(try await store.read(id, text) == "original")
            #expect(try await store.changes(after: 0) == before)
        }
    }

    @Test func everythingSurvivesReopening() async throws {
        try await withStore { store, directory in
            let id = try await store.create(DocID(), append("one"))
            try await store.edit(id, append(" two"))
            try await store.addFile(to: id, name: "a.txt", type: "public.plain-text", contents: try source(in: directory, "data"))
            try await store.updateDerived(for: id, put: ["chunk": Data([1, 2, 3])])
            let seen = try #require(try await store.changes(after: 0).last?.number)

            let reopened = try DocStore(directory: directory, seed: seed)
            #expect(try await reopened.read(id, text) == "one two")
            #expect(try await reopened.derived(for: id) == ["chunk": Data([1, 2, 3])])
            #expect(try await reopened.changes(after: seen).isEmpty)
            #expect(try await reopened.changes(after: 0).map(\.kind) == [.content, .files, .derived])
            let files = try await reopened.files(of: id)
            guard case let .local(url, size) = try #require(files.first).contents else {
                Issue.record("file lost its contents")
                return
            }
            #expect(size == 4)
            #expect(try Data(contentsOf: url) == Data("data".utf8))
        }
    }

    @Test func smallDocsAreAlwaysStoredWhole() async throws {
        try await withStore { store, directory in
            let id = try await store.create()
            for _ in 0..<5 {
                try await store.edit(id, append("a"))
                #expect(try rows(directory, in: "edits") == 0)
            }
            #expect(try await DocStore(directory: directory, seed: seed).read(id, text) == "aaaaa")
        }
    }

    @Test func editsCompactOnceTheyOutweighTheSnapshot() async throws {
        try await withStore { store, directory in
            let start = bulk()
            let id = try await store.create(DocID(), append(start))
            var edits = 0
            var pending = 0
            while edits < 2000 {
                try await store.edit(id, append("a"))
                edits += 1
                let now = try rows(directory, in: "edits")
                if now < pending { break }
                pending = now
            }
            #expect(pending > 1)
            #expect(try rows(directory, in: "edits") == 0)

            try await store.edit(id, append("b"))
            #expect(try rows(directory, in: "edits") == 1)

            let expected = start + String(repeating: "a", count: edits) + "b"
            #expect(try await store.read(id, text) == expected)
            #expect(try await DocStore(directory: directory, seed: seed).read(id, text) == expected)
        }
    }

    @Test func oneEditLargerThanTheSnapshotCompactsStraightAway() async throws {
        try await withStore { store, directory in
            let start = bulk()
            let id = try await store.create(DocID(), append(start))
            try await store.edit(id, append("."))
            #expect(try rows(directory, in: "edits") == 1)

            let large = bulk(2000)
            try await store.edit(id, append(large))
            #expect(try rows(directory, in: "edits") == 0)

            try await store.edit(id, append("!"))
            #expect(try rows(directory, in: "edits") == 1)
            #expect(try await DocStore(directory: directory, seed: seed).read(id, text) == start + "." + large + "!")
        }
    }

    @Test func failedEditLeavesNothingBehind() async throws {
        try await withStore { store, _ in
            let id = try await store.create(DocID(), append("kept"))
            let before = try await store.changes(after: 0)
            await #expect(throws: Oops.self) {
                try await store.edit(id) { doc in
                    try append(" lost")(doc)
                    throw Oops()
                }
            }
            #expect(try await store.read(id, text) == "kept")
            #expect(try await store.changes(after: 0) == before)
            try await store.edit(id, append(" and more"))
            #expect(try await store.read(id, text) == "kept and more")
        }
    }

    @Test func editsInsideReadAreDiscarded() async throws {
        try await withStore { store, _ in
            let id = try await store.create(DocID(), append("kept"))
            try await store.read(id) { doc in try append(" lost")(doc) }
            #expect(try await store.read(id, text) == "kept")
        }
    }

    @Test func editThatChangesNothingIsNotRecorded() async throws {
        try await withStore { store, directory in
            let id = try await store.create()
            let before = try await store.changes(after: 0)
            try await store.edit(id) { _ in }
            #expect(try await store.changes(after: 0) == before)
            #expect(try rows(directory, in: "edits") == 0)
        }
    }

    @Test func editReturnsWhatItsBodyReturns() async throws {
        try await withStore { store, _ in
            let id = try await store.create()
            let length = try await store.edit(id) { doc in
                try append("four")(doc)
                return try text(doc).count
            }
            #expect(length == 4)
        }
    }

    @Test func everyEditFromOneStoreSharesAnAuthor() async throws {
        try await withStore { store, _ in
            let id = try await store.create(DocID(), append("a"))
            for _ in 0..<20 {
                try await store.edit(id, append("b"))
            }
            #expect(try await store.read(id, authors) == 2)
        }
    }

    @Test func docsCreatedSeparatelyFromTheSeedMerge() async throws {
        try await withStore { first, _ in
            try await withStore { second, _ in
                let id = DocID()
                try await first.create(id, append("from first. "))
                try await second.create(id, append("from second. "))
                let merged = try Document(try await first.read(id) { $0.save() })
                try merged.merge(other: Document(try await second.read(id) { $0.save() }))
                let result = try text(merged)
                #expect(result.contains("from first. "))
                #expect(result.contains("from second. "))
            }
        }
    }

    @Test func deleteRemovesOneDocAndEverythingAttachedToIt() async throws {
        try await withStore { store, directory in
            let gone = try await store.create(DocID(), append("gone"))
            try await store.edit(gone, append("!"))
            try await store.addFile(to: gone, name: "a", type: "public.data", contents: try source(in: directory, "x"))
            try await store.updateDerived(for: gone, put: ["chunk": Data([1])])

            let kept = try await store.create(DocID(), append("kept"))
            try await store.edit(kept, append("!"))
            let keptFile = try await store.addFile(to: kept, name: "b", type: "public.data", contents: try source(in: directory, "y"))
            try await store.updateDerived(for: kept, put: ["chunk": Data([2])])

            try await store.delete(gone)

            await #expect(throws: StoreError.unknownDoc(gone)) {
                try await store.read(gone, text)
            }
            #expect(try await store.files(of: gone).isEmpty)
            #expect(try await store.derived(for: gone).isEmpty)
            #expect(try await store.changes(after: 0).filter { $0.doc == gone }.map(\.kind) == [.deleted])

            #expect(try await store.read(kept, text) == "kept!")
            #expect(try await store.files(of: kept).map(\.id) == [keptFile])
            #expect(try await store.derived(for: kept) == ["chunk": Data([2])])
            #expect(try storedFiles(directory) == [keptFile.rawValue])
        }
    }

    @Test func recreatedDocStartsEmpty() async throws {
        try await withStore { store, directory in
            let id = try await store.create(DocID(), append(bulk()))
            try await store.edit(id, append(" more"))
            #expect(try rows(directory, in: "edits") == 1)
            try await store.delete(id)
            #expect(try rows(directory, in: "edits") == 0)
            try await store.create(id)
            #expect(try await store.read(id, text) == "")
            #expect(try await store.changes(after: 0).map(\.kind) == [.deleted, .content])
        }
    }

    @Test func unreadableDocIsReportedByID() async throws {
        try await withStore { store, directory in
            let id = try await store.create(DocID(), append("fine"))
            try execute(directory, "UPDATE docs SET snapshot = ? WHERE id = ?", [Data("garbage".utf8), id.rawValue])
            await #expect(throws: StoreError.corrupt(id)) {
                try await store.read(id, text)
            }
            await #expect(throws: StoreError.corrupt(id)) {
                try await store.edit(id, append("x"))
            }
        }
    }

    @Test func storeWrittenByANewerVersionIsRefused() async throws {
        try await withStore { _, directory in
            try execute(directory, "INSERT INTO grdb_migrations (identifier) VALUES ('v99')")
            #expect(throws: StoreError.newerFormat) {
                try DocStore(directory: directory, seed: seed)
            }
        }
    }
}
