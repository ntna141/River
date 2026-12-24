import Foundation
import Testing
@testable import RiverLibrary

@Suite struct FilesTests {
    @Test func addedFileIsCopiedIntoTheLibrary() async throws {
        try await withLibrary { library, directory in
            let item = try await library.add()
            let original = try source(in: directory, "hello file")
            let id = try await library.addFile(
                to: item, name: "note.txt", type: "public.plain-text", contents: original, preview: Data([9])
            )
            try FileManager.default.removeItem(at: original)

            let file = try #require(try await library.files(of: item).first)
            #expect(file.id == id)
            #expect(file.item == item)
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
        try await withLibrary { library, directory in
            let item = try await library.add()
            try await library.addFile(to: item, name: "thumb", type: "public.jpeg", preview: Data([1, 2]))
            let file = try #require(try await library.files(of: item).first)
            #expect(file.contents == .previewOnly)
            #expect(file.preview == Data([1, 2]))
            let stored = try storedFiles(directory)
            #expect(stored.isEmpty)
        }
    }

    @Test func filesBelongToTheirItemInTheOrderAdded() async throws {
        try await withLibrary { library, _ in
            let item = try await library.add()
            let other = try await library.add()
            let first = try await library.addFile(to: item, name: "1", type: "public.data")
            let elsewhere = try await library.addFile(to: other, name: "x", type: "public.data")
            let second = try await library.addFile(to: item, name: "2", type: "public.data")
            #expect(try await library.files(of: item).map(\.id) == [first, second])
            #expect(try await library.files(of: other).map(\.id) == [elsewhere])
        }
    }

    @Test func removedFileIsGoneFromDisk() async throws {
        try await withLibrary { library, directory in
            let item = try await library.add()
            let kept = try await library.addFile(to: item, name: "a", type: "public.data", contents: try source(in: directory, "x"))
            let gone = try await library.addFile(to: item, name: "b", type: "public.data", contents: try source(in: directory, "y"))
            try await library.removeFile(gone)
            #expect(try await library.files(of: item).map(\.id) == [kept])
            #expect(try storedFiles(directory) == [kept.rawValue])
            try await library.removeFile(gone)
        }
    }

    @Test func addingToAnUnknownItemLeavesNoFileBehind() async throws {
        try await withLibrary { library, directory in
            let missing = Item.ID()
            await #expect(throws: LibraryError.unknownItem(missing)) {
                try await library.addFile(to: missing, name: "a", type: "public.data", contents: try source(in: directory, "x"))
            }
            let stored = try storedFiles(directory)
            #expect(stored.isEmpty)
        }
    }

    @Test func fileWhoseRecordFailsToSaveIsNotLeftBehind() async throws {
        try await withLibrary { library, directory in
            let item = try await library.add()
            try execute(directory, "CREATE TRIGGER boom BEFORE INSERT ON files BEGIN SELECT RAISE(ABORT, 'boom'); END")
            await #expect(throws: (any Error).self) {
                try await library.addFile(to: item, name: "a", type: "public.data", contents: try source(in: directory, "x"))
            }
            #expect(try await library.files(of: item).isEmpty)
            let stored = try storedFiles(directory)
            #expect(stored.isEmpty)
        }
    }

    @Test func symlinkIsStoredAsACopyOfItsTarget() async throws {
        try await withLibrary { library, directory in
            let item = try await library.add()
            let target = try source(in: directory, "real bytes")
            let link = directory.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

            try await library.addFile(to: item, name: "a", type: "public.data", contents: link)
            try FileManager.default.removeItem(at: target)

            guard case let .local(url, size) = try #require(try await library.files(of: item).first).contents else {
                Issue.record("file has no contents")
                return
            }
            #expect(size == 10)
            #expect(try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false)
            #expect(try Data(contentsOf: url) == Data("real bytes".utf8))
        }
    }

    @Test func foldersAndMissingFilesAreRejected() async throws {
        try await withLibrary { library, directory in
            let item = try await library.add()
            let folder = directory.appendingPathComponent("folder")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            await #expect {
                try await library.addFile(to: item, name: "a", type: "public.folder", contents: folder)
            } throws: { error in
                if case LibraryError.notAFile = error { true } else { false }
            }
            await #expect(throws: (any Error).self) {
                try await library.addFile(to: item, name: "b", type: "public.data", contents: directory.appendingPathComponent("nope"))
            }
            #expect(try await library.files(of: item).isEmpty)
            let stored = try storedFiles(directory)
            #expect(stored.isEmpty)
        }
    }

    @Test func filesWithNoRecordAreRemovedOnOpen() async throws {
        try await withLibrary { library, directory in
            let item = try await library.add()
            let real = try await library.addFile(to: item, name: "a", type: "public.data", contents: try source(in: directory, "x"))
            try await library.addFile(to: item, name: "thumb", type: "public.jpeg", preview: Data([1]))
            try Data("stray".utf8).write(to: directory.appendingPathComponent("files/stray"))

            _ = try Library(directory: directory)
            #expect(try storedFiles(directory) == [real.rawValue])
        }
    }
}
