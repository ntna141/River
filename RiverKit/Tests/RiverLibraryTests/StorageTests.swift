import Loro
import Foundation
import Testing
@testable import RiverLibrary

@Suite struct StorageTests {
    @Test func everythingSurvivesReopening() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add("one", tags: ["a"])
            try await library.setText("one two", of: id)
            try await library.addFile(to: id, name: "a.txt", type: "public.plain-text", contents: try source(in: directory, "data"))
            try await library.setVectors([[0, 3, 4]], model: "m", for: id)

            let reopened = try Library(directory: directory)
            #expect(try await reopened.item(id).text == "one two")
            #expect(try await reopened.item(id) == (try await saved(reopened, id)))
            #expect(try await reopened.items().map(\.id) == [id])
            #expect(try await reopened.nearest(to: [0, 3, 4], model: "m").map(\.item) == [id])
            let files = try await reopened.files(of: id)
            guard case let .local(url, size) = try #require(files.first).contents else {
                Issue.record("file lost its contents")
                return
            }
            #expect(size == 4)
            #expect(try Data(contentsOf: url) == Data("data".utf8))
        }
    }

    @Test func smallItemsAreAlwaysStoredWhole() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add()
            for text in ["a", "ab", "abc"] {
                try await library.setText(text, of: id)
                #expect(try pendingEdits(directory) == 0)
            }
            #expect(try await saved(try Library(directory: directory), id).text == "abc")
        }
    }

    @Test func editsCompactOnceTheyOutweighTheSnapshot() async throws {
        try await withLibrary { library, directory in
            var text = bulk()
            let id = try await library.add(text)
            var edits = 0
            var pending = 0
            while edits < 2000 {
                text += "a"
                try await library.setText(text, of: id)
                edits += 1
                let now = try pendingEdits(directory)
                if now < pending { break }
                pending = now
            }
            #expect(pending > 20)
            #expect(try pendingEdits(directory) == 0)

            text += "b"
            try await library.setText(text, of: id)
            #expect(try pendingEdits(directory) == 1)

            #expect(try await saved(library, id).text == text)
            let reopened = try Library(directory: directory)
            #expect(try await saved(reopened, id).text == text)
            #expect(try await reopened.item(id).text == text)
        }
    }

    @Test func oneEditLargerThanTheSnapshotCompactsStraightAway() async throws {
        try await withLibrary { library, directory in
            var text = bulk()
            let id = try await library.add(text)
            text += "."
            try await library.setText(text, of: id)
            #expect(try pendingEdits(directory) == 1)

            text += bulk(2000)
            try await library.setText(text, of: id)
            #expect(try pendingEdits(directory) == 0)

            text += "!"
            try await library.setText(text, of: id)
            #expect(try pendingEdits(directory) == 1)
            #expect(try await saved(try Library(directory: directory), id).text == text)
        }
    }

    @Test func compactingOneItemLeavesAnothersEditsAlone() async throws {
        try await withLibrary { library, directory in
            let quiet = bulk()
            let busy = bulk()
            let first = try await library.add(quiet)
            let second = try await library.add(busy)
            try await library.setText(quiet + ".", of: first)
            try await library.setText(busy + bulk(2000), of: second)

            #expect(try pendingEdits(directory, of: first) == 1)
            #expect(try pendingEdits(directory, of: second) == 0)
            #expect(try await saved(try Library(directory: directory), first).text == quiet + ".")
        }
    }

    @Test func aSaveIsAllOrNothing() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add(bulk(), tags: ["a"])
            let before = try await library.item(id)
            try execute(directory, """
                CREATE TRIGGER boom BEFORE INSERT ON tags WHEN new.name = 'boom'
                BEGIN SELECT RAISE(ABORT, 'boom'); END
                """)
            try execute(directory, """
                CREATE TRIGGER bang BEFORE UPDATE ON items WHEN new.text = 'changed'
                BEGIN SELECT RAISE(ABORT, 'bang'); END
                """)

            await #expect(throws: (any Error).self) {
                try await library.setText("changed", of: id)
            }
            #expect(try await library.item(id) == before)
            #expect(try await saved(library, id) == before)
            #expect(try pendingEdits(directory) == 0)

            await #expect(throws: (any Error).self) {
                try await library.add("never", tags: ["boom"])
            }
            #expect(try await library.items().map(\.id) == [id])
            #expect(try rows(directory, in: "items") == 1)
        }
    }

    @Test func failedEditLeavesNothingBehind() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("kept", tags: ["a"])
            await #expect(throws: Oops.self) {
                try await library.change(id) { doc in
                    try doc.setText("lost")
                    throw Oops()
                }
            }
            let item = try await library.item(id)
            #expect(item.text == "kept")
            #expect(item.tags == ["a"])
            #expect(item == (try await saved(library, id)))
            try await library.setText("kept and more", of: id)
            #expect(try await library.item(id).text == "kept and more")
        }
    }

    @Test func editThatChangesNothingWritesNothing() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add(bulk())
            try await library.change(id) { _ in }
            try await library.untag(id, "absent")
            #expect(try pendingEdits(directory) == 0)
        }
    }

    @Test func aNoteRewrittenManyTimesStaysSmallOnDisk() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add(bulk(), tags: ["kept"])
            var text = ""
            for _ in 0..<30 {
                text = bulk()
                try await library.setText(text, of: id)
            }
            let stored = try await database(directory).read { db in
                try Int.fetchOne(db, sql: "SELECT length(snapshot) + coalesce((SELECT sum(length(bytes)) FROM edits), 0) FROM items")!
            }
            #expect(stored < text.utf8.count * 10)
            #expect(try await library.document(id).count < text.utf8.count * 6)
            let reopened = try Library(directory: directory)
            #expect(try await reopened.item(id).text == text)
            #expect(try await reopened.item(id).tags == ["kept"])
            #expect(try await saved(reopened, id).text == text)
        }
    }

    @Test func changesMergedFromAnotherDeviceReachTheColumns() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add("local", tags: ["here"], at: Date(timeIntervalSince1970: 1_800_000_000))
            let remote = try await copy(library, id)
            try remote.setText("local and remote")
            let fields = remote.document.getMap(id: "item")
            try fields.insert(key: "link", v: "https://example.com/merged")
            try fields.insert(key: "created", v: Date(timeIntervalSince1970: 1_900_000_000).milliseconds)

            try await library.change(id) { doc in
                try doc.merge(remote)
            }

            let item = try await library.item(id)
            #expect(item == (try await saved(library, id)))
            #expect(item.text == "local and remote")
            #expect(item.tags == ["here"])
            #expect(item.source == .link(try #require(URL(string: "https://example.com/merged"))))
            #expect(item.createdAt == Date(timeIntervalSince1970: 1_900_000_000))
            #expect(try await Library(directory: directory).item(id) == item)
        }
    }

    @Test func everyEditFromOneLibrarySharesAnAuthor() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("a")
            for index in 0..<20 {
                try await library.setText("a \(index)", of: id)
            }
            #expect(try await authors(library, id) == 1)
        }
    }

    @Test func deleteRemovesOneItemAndEverythingAttachedToIt() async throws {
        try await withLibrary { library, directory in
            let gone = try await library.add(bulk(), tags: ["shared", "gone"])
            try await library.setText(bulk() + "!", of: gone)
            try await library.addFile(to: gone, name: "a", type: "public.data", contents: try source(in: directory, "x"))
            try await library.setVectors([[1, 0]], model: "m", for: gone)

            let words = bulk()
            let kept = try await library.add(words, tags: ["shared"])
            try await library.tag(kept, "kept")
            try await library.setText(words + "!", of: kept)
            let keptFile = try await library.addFile(to: kept, name: "b", type: "public.data", contents: try source(in: directory, "y"))
            try await library.setVectors([[0, 1]], model: "m", for: kept)
            #expect(try pendingEdits(directory, of: kept) == 1)

            try await library.delete(gone)

            await #expect(throws: LibraryError.unknownItem(gone)) {
                try await library.item(gone)
            }
            #expect(try await library.files(of: gone).isEmpty)
            #expect(try await library.vectors(for: gone, model: "m").isEmpty)
            #expect(try pendingEdits(directory, of: gone) == 0)
            #expect(try pendingEdits(directory, of: kept) == 1)
            #expect(try rows(directory, in: "item_tags") == 2)

            #expect(try await library.item(kept).tags == ["shared", "kept"])
            #expect(try await library.files(of: kept).map(\.id) == [keptFile])
            #expect(try await library.nearest(to: [1, 0], model: "m").map(\.item) == [kept])
            #expect(try rows(directory, in: "vectors") == 1)
            #expect(try storedFiles(directory) == [keptFile.rawValue])
        }
    }

    @Test func unreadableItemIsReportedByID() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add("fine")
            try execute(directory, "UPDATE items SET snapshot = ? WHERE id = ?", [Data("garbage".utf8), id.rawValue])
            await #expect(throws: LibraryError.corrupt(id)) {
                try await library.setText("x", of: id)
            }
            await #expect(throws: LibraryError.corrupt(id)) {
                try await library.document(id)
            }
        }
    }

    @Test func itemWithoutTheExpectedShapeIsReportedByID() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add("fine")
            try execute(directory, "UPDATE items SET snapshot = ? WHERE id = ?", [try LoroDoc().export(mode: .snapshot), id.rawValue])
            await #expect(throws: LibraryError.corrupt(id)) {
                try await library.setText("x", of: id)
            }
        }
    }

    @Test func libraryWrittenByANewerVersionIsRefused() async throws {
        try await withLibrary { _, directory in
            try execute(directory, "INSERT INTO grdb_migrations (identifier) VALUES ('not written yet')")
            #expect(throws: LibraryError.newerFormat) {
                try Library(directory: directory)
            }
        }
    }
}
