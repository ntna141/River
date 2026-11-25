import Foundation
import Testing
@testable import DocStore

@Suite(.timeLimit(.minutes(1))) struct ChangesTests {
    @Test func eachDocKeepsOnlyItsLatestChange() async throws {
        try await withStore { store, _ in
            let first = try await store.create()
            let second = try await store.create()
            try await store.edit(first, append("a"))
            try await store.edit(first, append("b"))

            let changes = try await store.changes(after: 0)
            #expect(changes.map(\.doc) == [second, first])
            #expect(changes.map(\.kind) == [.content, .content])
            #expect(changes.map(\.fromSync) == [false, false])
            #expect(changes[0].number < changes[1].number)
        }
    }

    @Test func readerCatchesUpFromWhereItStopped() async throws {
        try await withStore { store, _ in
            let first = try await store.create()
            let seen = try #require(try await store.changes(after: 0).last?.number)
            #expect(try await store.changes(after: seen).isEmpty)

            let second = try await store.create()
            try await store.edit(first, append("a"))
            #expect(try await store.changes(after: seen).map(\.doc) == [second, first])
        }
    }

    @Test func everyWriteMovesItsKindOfChangeForward() async throws {
        try await withStore { store, _ in
            let doc = try await store.create()
            var seen = try #require(try await store.changes(after: 0).last?.number)

            func next() async throws -> [DocChange.Kind] {
                let changes = try await store.changes(after: seen)
                seen = changes.last?.number ?? seen
                return changes.map(\.kind)
            }

            let file = try await store.addFile(to: doc, name: "a", type: "public.data")
            #expect(try await next() == [.files])
            try await store.addFile(to: doc, name: "b", type: "public.data")
            #expect(try await next() == [.files])
            try await store.removeFile(file)
            #expect(try await next() == [.files])

            try await store.updateDerived(for: doc, put: ["k": Data([1])])
            #expect(try await next() == [.derived])
            try await store.updateDerived(for: doc, put: ["k": Data([2])])
            #expect(try await next() == [.derived])
            try await store.updateDerived(for: doc, remove: ["k"])
            #expect(try await next() == [.derived])
            try await store.updateDerived(for: doc, remove: ["k"])
            #expect(try await next() == [])

            try await store.edit(doc, append("a"))
            #expect(try await next() == [.content])
            #expect(try await store.changes(after: 0).map(\.kind) == [.files, .derived, .content])
        }
    }

    @Test func deletingReplacesADocsChangesWithOne() async throws {
        try await withStore { store, _ in
            let doc = try await store.create()
            try await store.addFile(to: doc, name: "a", type: "public.data")
            let seen = try #require(try await store.changes(after: 0).last?.number)
            try await store.delete(doc)

            let changes = try await store.changes(after: 0)
            #expect(changes.map(\.kind) == [.deleted])
            #expect(try #require(changes.first).number > seen)
        }
    }

    @Test func updatesFireAfterEveryWrite() async throws {
        try await withStore { store, directory in
            let doc = try await store.create()
            try await expect(store, signals: true) { try await store.create() }
            try await expect(store, signals: true) { try await store.edit(doc, append("a")) }
            try await expect(store, signals: true) { try await store.updateDerived(for: doc, put: ["k": Data([1])]) }
            try await expect(store, signals: true) { try await store.updateDerived(for: doc, remove: ["k"]) }
            let file = try await store.addFile(to: doc, name: "a", type: "public.data")
            try await expect(store, signals: true) {
                try await store.addFile(to: doc, name: "b", type: "public.data", contents: try source(in: directory, "x"))
            }
            try await expect(store, signals: true) { try await store.removeFile(file) }
            try await expect(store, signals: true) { try await store.delete(doc) }
        }
    }

    @Test func updatesStayQuietWhenNothingChanged() async throws {
        try await withStore { store, _ in
            let doc = try await store.create()
            try await expect(store, signals: false) { try await store.edit(doc) { _ in } }
            try await expect(store, signals: false) { try await store.delete(DocID()) }
            try await expect(store, signals: false) { try await store.updateDerived(for: doc, remove: ["absent"]) }
            try await expect(store, signals: false) { try await store.removeFile(FileID()) }
            try await expect(store, signals: false) { _ = try await store.read(doc, text) }
        }
    }

    @Test func newListenerIsToldToLookStraightAway() async throws {
        try await withStore { store, _ in
            var iterator = await store.updates().makeAsyncIterator()
            #expect(await iterator.next() != nil)
        }
    }

    @Test func cancellingOneListenerDoesNotSilenceTheNext() async throws {
        try await withStore { store, _ in
            let abandoned = await store.updates()
            let listening = Task { for await _ in abandoned {} }
            listening.cancel()
            await listening.value

            try await expect(store, signals: true) { try await store.create() }
        }
    }

    @Test func updatesEndWhenTheStoreGoesAway() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("docstore-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        var store: DocStore? = try DocStore(directory: directory, seed: seed)
        var iterator = await store!.updates().makeAsyncIterator()
        #expect(await iterator.next() != nil)
        store = nil
        #expect(await iterator.next() == nil)
    }
}
