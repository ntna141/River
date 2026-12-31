import Foundation
import RiverDesign
import RiverLibrary
import RiverWeb
import RiverUI
import SQLite3
import Testing

@MainActor @Suite struct ItemActionsTests {
    private let toast = Toast()

    private func shows(_ text: String, _ symbol: String, after count: Int = 0) async throws -> Bool {
        try await eventually { toast.shows > count } && toast.text == text && toast.symbol == symbol
    }

    private func entry(_ id: Item.ID, in library: Library, picture: FileID? = nil) async throws -> LibraryEntry {
        LibraryEntry(
            item: try await library.item(id), snippet: "", picture: picture.map { LibraryEntry.Picture(file: $0, aspect: 1) }
        )
    }

    private func gone() -> LibraryEntry {
        LibraryEntry(
            id: Item.ID(rawValue: "gone"), link: nil, from: "", day: "", app: nil, appID: nil, picture: nil, kind: .text,
            title: "", excerpt: "", tags: [], isSnippet: false, topics: [], isPinned: false
        )
    }

    private func blockDeletes(in directory: URL) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(directory.appendingPathComponent("store.sqlite").path, &database) == SQLITE_OK)
        let trigger = "CREATE TRIGGER blocked BEFORE UPDATE OF trashed ON items BEGIN SELECT RAISE(ABORT, 'blocked'); END"
        try #require(sqlite3_exec(database, trigger, nil, nil, nil) == SQLITE_OK)
    }

    @Test func pinningSaysWhatItDid() async throws {
        try await withLibrary { library, _ in
            let actions = ItemActions(store: LibraryModel(library: library), toast: toast)
            let id = try await library.add("a")
            actions.togglePin(try await entry(id, in: library))
            #expect(try await shows("Pinned", "pin"))
            #expect(try await library.item(id).isPinned)
            actions.togglePin(try await entry(id, in: library))
            #expect(try await shows("Unpinned", "pin.slash", after: 1))
            #expect(try await !library.item(id).isPinned)
            actions.togglePin(gone())
            #expect(try await shows("Could not pin", "exclamationmark.triangle", after: 2))
        }
    }

    @Test func onlyAFailedMoveSaysSomething() async throws {
        try await withLibrary { library, _ in
            let actions = ItemActions(store: LibraryModel(library: library), toast: toast)
            let first = try await library.add("a")
            let second = try await library.add("b")
            try await library.pin(first)
            try await library.pin(second)
            let moved = try await entry(first, in: library)
            let before = try await library.item(first).pin
            actions.movePin(moved, after: try await entry(second, in: library), before: nil)
            #expect(try await eventually { try await library.item(first).pin != before })
            #expect(toast.shows == 0)
            actions.movePin(gone(), after: nil, before: nil)
            #expect(try await shows("Could not move", "exclamationmark.triangle"))
        }
    }

    @Test func taggingSaysWhatItDid() async throws {
        try await withLibrary { library, _ in
            let actions = ItemActions(store: LibraryModel(library: library), toast: toast)
            let ids: Set = [try await library.add("a"), try await library.add("b")]
            actions.toggleTag(ids, tag: "work", add: true)
            #expect(try await shows("Tagged #work", "number"))
            for id in ids {
                #expect(try await library.item(id).tags == ["work"])
            }
            actions.toggleTag(ids, tag: "work", add: false)
            #expect(try await shows("Removed #work", "number", after: 1))
            for id in ids {
                #expect(try await library.item(id).tags.isEmpty)
            }
            actions.toggleTag([], tag: "work", add: true)
            #expect(try await shows("Could not update tag", "exclamationmark.triangle", after: 2))
        }
    }

    @Test func deletingCleansUpBeforeItSaysSo() async throws {
        try await withLibrary { library, _ in
            let actions = ItemActions(store: LibraryModel(library: library), toast: toast)
            let ids = [try await library.add("a"), try await library.add("b"), try await library.add("c")]
            var cleanUps: [Int] = []
            actions.delete([]) { cleanUps.append(-1) }
            actions.delete([ids[0]]) { cleanUps.append(toast.shows) }
            #expect(try await shows("Deleted", "trash"))
            actions.delete([ids[1], ids[2]]) { cleanUps.append(toast.shows) }
            #expect(try await shows("Deleted 2 items", "trash", after: 1))
            #expect(cleanUps == [0, 1])
            #expect(try await library.items(limit: 10).isEmpty)
        }
    }

    @Test func aDeleteCanBeUndoneOnce() async throws {
        try await withLibrary { library, _ in
            let actions = ItemActions(store: LibraryModel(library: library), toast: toast)
            let ids: Set = [try await library.add("a"), try await library.add("b")]
            actions.delete(ids) {}
            #expect(try await shows("Deleted 2 items", "trash"))
            #expect(try await library.trashed().count == 2)
            toast.performUndo()
            #expect(try await shows("Restored 2 items", "arrow.uturn.backward", after: 1))
            #expect(toast.undo == nil)
            #expect(Set(try await library.items().map(\.id)) == ids)
        }
    }

    @Test func aFailedDeleteCleansUpNothing() async throws {
        try await withLibrary { library, directory in
            let actions = ItemActions(store: LibraryModel(library: library), toast: toast)
            let id = try await library.add("a")
            try blockDeletes(in: directory)
            var didCleanUp = false
            actions.delete([id]) { didCleanUp = true }
            #expect(try await shows("Could not delete", "exclamationmark.triangle"))
            #expect(!didCleanUp)
            #expect(try await library.item(id).text == "a")
        }
    }

    @Test func copyingNothingLeavesTheClipboardAlone() async throws {
        try await withLibrary { library, _ in
            let actions = ItemActions(store: LibraryModel(library: library), toast: toast)
            let id = try await library.add("")
            actions.copyLink(try await entry(id, in: library))
            actions.copyImage(try await entry(id, in: library))
            actions.copyText(try await entry(id, in: library))
            #expect(try await shows("No text to copy", "exclamationmark.triangle"))
            actions.copyImage(try await entry(id, in: library, picture: FileID(rawValue: "gone")))
            #expect(try await shows("Could not copy image", "exclamationmark.triangle", after: 1))
            #expect(toast.shows == 2)
        }
    }

    @Test func pickingTheSameTagAgainShowsEverything() async throws {
        try await withLibrary { library, _ in
            let model = LibraryModel(library: library)
            try await library.add("a", tags: ["one", "two"])
            let watching = Task { await model.watch(model.request) }
            defer { watching.cancel() }
            #expect(try await eventually { model.tabs.count == 2 })
            model.togglePick("one")
            #expect(model.request.tag == "one")
            model.togglePick("two")
            #expect(model.request.tag == "two")
            model.togglePick("two")
            #expect(model.currentFilter == LibraryModel.Filter())
        }
    }

    @Test func docsHoldFilesNextToCapturedPages() async throws {
        try await withLibrary { library, directory in
            let page = try await library.add("Captured page", kind: .doc)
            _ = try await library.add("A note", kind: .note)
            let file = directory.appendingPathComponent("plan.txt")
            try Data("Harbour budget".utf8).write(to: file)
            let model = LibraryModel(library: library)
            model.navigate(kind: LibraryTab.docs.kind, tag: nil)
            let watching = Task { await model.watch(model.request) }
            defer { watching.cancel() }
            ItemActions(store: model, toast: toast).importFiles([file], with: ImportQueue(library: library))
            #expect(try await eventually { model.entries.count == 2 })
            #expect(model.entries.contains { $0.id == page })
            let entry = try #require(model.entries.first { $0.kind == .file })
            #expect(entry.format == "TXT")
            #expect(entry.card.format == (entry.hasPreview ? "TXT" : nil))
        }
    }

    @Test func aFileAddedInATagGetsThatTag() async throws {
        try await withLibrary { library, directory in
            try await library.createTag("harbour")
            let file = directory.appendingPathComponent("plan.txt")
            try Data("Harbour budget".utf8).write(to: file)
            let model = LibraryModel(library: library)
            model.request.tag = "harbour"
            ItemActions(store: model, toast: toast).importFiles([file], with: ImportQueue(library: library))
            #expect(try await shows("Added", "checkmark", after: 1))
            #expect(try await library.items().first?.tags == ["harbour"])
            ItemActions(store: model, toast: toast).importFiles([file], with: ImportQueue(library: library))
            #expect(try await shows("Already in River", "checkmark", after: 3))
        }
    }

    @Test func aPhotoAddedInATagGetsThatTag() async throws {
        try await withLibrary { library, _ in
            try await library.createTag("harbour")
            let png = try #require(Data(
                base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
            ))
            let model = LibraryModel(library: library)
            model.request.tag = "harbour"
            let actions = ItemActions(store: model, toast: toast)
            let importer = PhotoImporter(queue: ImportQueue(library: library))
            actions.importPhotos([{ png }], with: importer)
            #expect(toast.text == "Adding photo")
            #expect(try await shows("Added", "checkmark", after: 1))
            #expect(try await library.items().first?.tags == ["harbour"])
            actions.importPhotos([{ png }], with: importer)
            #expect(try await shows("Already in River", "checkmark", after: 3))
            actions.importPhotos([{ Data("not a picture".utf8) }], with: importer)
            #expect(try await shows("Could not read the photo", "exclamationmark.triangle", after: 5))
        }
    }

    @Test func pickingPhotosWhileSomeAreStillBeingAddedSaysSo() async throws {
        try await withLibrary { library, _ in
            let actions = ItemActions(store: LibraryModel(library: library), toast: toast)
            let importer = PhotoImporter(queue: ImportQueue(library: library))
            let stuck: PhotoImporter.Photo = {
                try await Task.sleep(for: .seconds(60))
                return Data()
            }
            actions.importPhotos([stuck, stuck], with: importer)
            #expect(toast.text == "Adding 2 photos")
            actions.importPhotos([stuck], with: importer)
            #expect(toast.text == "Still adding photos. Try again when that is done.")
            importer.cancel()
            let isStopped = try await shows("Import stopped", "stop.fill", after: 2)
            #expect(isStopped)
        }
    }

    private actor FakeImports: Imports {
        let result: Result<ImportQueue.Outcome, any Error>
        private(set) var asked: [String] = []

        init(_ result: Result<ImportQueue.Outcome, any Error>) {
            self.result = result
        }

        func save(_ link: URL, tags: [String]) throws -> ImportQueue.Outcome {
            asked.append("\(link.absoluteString) \(tags)")
            return try result.get()
        }

        func add(_ files: [URL], tags: [String]) -> ImportQueue.Added {
            ImportQueue.Added(saved: files.count)
        }
    }

    @Test func savingALinkSaysHowItWent() async throws {
        try await withLibrary { library, _ in
            let actions = ItemActions(store: LibraryModel(library: library), toast: toast)
            let link = try #require(URL(string: "https://example.org/story"))
            let saved = FakeImports(.success(.saved))
            actions.saveLink(link, tags: ["harbour"], with: saved)
            #expect(try await shows("Saved example.org", "checkmark", after: 1))
            #expect(await saved.asked == ["https://example.org/story [\"harbour\"]"])
            actions.saveLink(link, tags: [], with: FakeImports(.success(.failed)))
            #expect(try await shows("Could not save example.org. Try again in Settings.", "exclamationmark.triangle", after: 3))
            actions.saveLink(link, tags: [], with: FakeImports(.failure(CancellationError())))
            #expect(try await shows("Could not save example.org", "exclamationmark.triangle", after: 5))
        }
    }

    @Test func everyKindHasItsTab() {
        #expect(LibraryTab.allCases.map(\.rawValue) == ["Library", "Notes", "Docs", "Screens", "Links"])
        #expect(LibraryTab.allCases.map(\.kind) == [nil, .note, .doc, .picture, .link])
        #expect(LibraryTab(kind: .file) == .docs)
        for tab in LibraryTab.allCases {
            #expect(LibraryTab(kind: tab.kind) == tab)
        }
    }
}
