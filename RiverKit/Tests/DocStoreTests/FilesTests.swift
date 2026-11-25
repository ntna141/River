import Foundation
import Testing
@testable import DocStore

@Suite struct FilesTests {
    @Test func addedFileIsCopiedIntoTheStore() async throws {
        try await withStore { store, directory in
            let doc = try await store.create()
            let original = try source(in: directory, "hello file")
            let id = try await store.addFile(
                to: doc, name: "note.txt", type: "public.plain-text", contents: original, preview: Data([9])
            )
            try FileManager.default.removeItem(at: original)

            let file = try #require(try await store.files(of: doc).first)
            #expect(file.id == id)
            #expect(file.doc == doc)
            #expect(file.name == "note.txt")
            #expect(file.type == "public.plain-text")
            #expect(file.preview == Data([9]))
            guard case let .local(url, size) = file.contents else {
                Issue.record("file has no contents")
                return
            }
            #expect(size == 10)
            #expect(try Data(contentsOf: url) == Data("hello file".utf8))
        }
    }

    @Test func fileCanBeAPreviewOnly() async throws {
        try await withStore { store, directory in
            let doc = try await store.create()
            try await store.addFile(to: doc, name: "thumb", type: "public.jpeg", preview: Data([1, 2]))
            let file = try #require(try await store.files(of: doc).first)
            #expect(file.contents == .none)
            #expect(file.preview == Data([1, 2]))
            let stored = try storedFiles(directory)
            #expect(stored.isEmpty)
        }
    }

    @Test func filesBelongToTheirDocInTheOrderAdded() async throws {
        try await withStore { store, _ in
            let doc = try await store.create()
            let other = try await store.create()
            let first = try await store.addFile(to: doc, name: "1", type: "public.data")
            let elsewhere = try await store.addFile(to: other, name: "x", type: "public.data")
            let second = try await store.addFile(to: doc, name: "2", type: "public.data")
            #expect(try await store.files(of: doc).map(\.id) == [first, second])
            #expect(try await store.files(of: other).map(\.id) == [elsewhere])
        }
    }

    @Test func removedFileIsGoneFromDisk() async throws {
        try await withStore { store, directory in
            let doc = try await store.create()
            let kept = try await store.addFile(to: doc, name: "a", type: "public.data", contents: try source(in: directory, "x"))
            let gone = try await store.addFile(to: doc, name: "b", type: "public.data", contents: try source(in: directory, "y"))
            try await store.removeFile(gone)
            #expect(try await store.files(of: doc).map(\.id) == [kept])
            #expect(try storedFiles(directory) == [kept.rawValue])
            try await store.removeFile(gone)
        }
    }

    @Test func addingToAnUnknownDocLeavesNoFileBehind() async throws {
        try await withStore { store, directory in
            let missing = DocID()
            await #expect(throws: StoreError.unknownDoc(missing)) {
                try await store.addFile(to: missing, name: "a", type: "public.data", contents: try source(in: directory, "x"))
            }
            let stored = try storedFiles(directory)
            #expect(stored.isEmpty)
        }
    }

    @Test func symlinkIsStoredAsACopyOfItsTarget() async throws {
        try await withStore { store, directory in
            let doc = try await store.create()
            let target = try source(in: directory, "real bytes")
            let link = directory.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

            try await store.addFile(to: doc, name: "a", type: "public.data", contents: link)
            try FileManager.default.removeItem(at: target)

            guard case let .local(url, size) = try #require(try await store.files(of: doc).first).contents else {
                Issue.record("file has no contents")
                return
            }
            #expect(size == 10)
            #expect(try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false)
            #expect(try Data(contentsOf: url) == Data("real bytes".utf8))
        }
    }

    @Test func foldersAndMissingFilesAreRejected() async throws {
        try await withStore { store, directory in
            let doc = try await store.create()
            let folder = directory.appendingPathComponent("folder")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            await #expect(throws: StoreError.self) {
                try await store.addFile(to: doc, name: "a", type: "public.folder", contents: folder)
            }
            await #expect(throws: (any Error).self) {
                try await store.addFile(to: doc, name: "b", type: "public.data", contents: directory.appendingPathComponent("nope"))
            }
            #expect(try await store.files(of: doc).isEmpty)
            let stored = try storedFiles(directory)
            #expect(stored.isEmpty)
        }
    }

    @Test func filesWithNoRecordAreRemovedOnOpen() async throws {
        try await withStore { store, directory in
            let doc = try await store.create()
            let real = try await store.addFile(to: doc, name: "a", type: "public.data", contents: try source(in: directory, "x"))
            try Data("stray".utf8).write(to: directory.appendingPathComponent("files/stray"))

            _ = try DocStore(directory: directory, seed: seed)
            #expect(try storedFiles(directory) == [real.rawValue])
        }
    }

    @Test func derivedDataIsUpdatedInOneStepPerDoc() async throws {
        try await withStore { store, _ in
            let doc = try await store.create()
            let other = try await store.create()
            try await store.updateDerived(for: doc, put: ["a": Data([1]), "b": Data([2])])
            try await store.updateDerived(for: doc, put: ["a": Data([3]), "c": Data([4])], remove: ["b", "missing"])
            #expect(try await store.derived(for: doc) == ["a": Data([3]), "c": Data([4])])
            #expect(try await store.derived(for: other).isEmpty)

            let missing = DocID()
            await #expect(throws: StoreError.unknownDoc(missing)) {
                try await store.updateDerived(for: missing, put: ["a": Data([1])])
            }
        }
    }
}
