import Foundation
import RiverDesign
import RiverHelperLink
import RiverUI
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) @MainActor struct OpenNoteTests {
    private func opened(_ id: Item.ID, _ wire: NoteWire) async throws -> OpenNote {
        let loaded = try #require(try await wire.notes.load(id))
        let note = OpenNote(store: wire.notes, loaded: loaded)
        note.open()
        return note
    }

    @Test(arguments: Route.allCases) func closingRightAfterTypingSavesIt(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("buy milk")
            let entry = LibraryEntry(item: try await library.item(id), snippet: "", picture: nil)
            let state = try await library.state(of: id)
            let note = OpenNote(store: store, loaded: LoadedNote(entry: entry, initial: state))
            note.open()
            note.draft.text = "buy bread"
            await note.close()
            #expect(try await library.item(id).text == "buy bread")
            #expect(await library.openItems().isEmpty)
        } }
    }

    @Test func closingDuringASaveKeepsWhatWasTypedMeanwhile() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("one")
            let wire = NoteWire(library)
            wire.intercept = { request in
                if case .save = request { try? await Task.sleep(for: .milliseconds(150)) }
                return nil
            }
            let note = try await opened(id, wire)
            note.draft.text = "one two"
            let saving = Task { await note.draft.flush() }
            #expect(try await eventually { wire.asked.contains { if case .save = $0 { true } else { false } } })
            note.draft.text = "one two three"
            await note.close()
            await saving.value
            #expect(try await library.item(id).text == "one two three")
            #expect(await library.openItems().isEmpty)
        }
    }

    @Test func aFailedSaveKeepsTheTextAndTriesAgain() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("one")
            let wire = NoteWire(library)
            let note = try await opened(id, wire)
            wire.intercept = { request in
                if case .save = request { .failed } else { nil }
            }
            note.draft.text = "one two"
            await note.draft.flush()
            #expect(!note.draft.isSettled)
            #expect(!note.draft.isGone)
            #expect(note.draft.text == "one two")
            #expect(try await library.item(id).text == "one")

            wire.intercept = { _ in nil }
            await note.close()
            #expect(try await library.item(id).text == "one two")
        }
    }

    @Test func aNoteThatCouldNotBeReadIsNotOverwritten() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("precious words")
            let entry = LibraryEntry(item: try await library.item(id), snippet: "", picture: nil)
            let wire = NoteWire(library)
            wire.intercept = { request in
                if case .state = request { .failed } else { nil }
            }
            let note = OpenNote(store: wire.notes, entry: entry)
            note.open()
            #expect(try await eventually { wire.asked.contains(.state(itemID: id.rawValue)) })
            try await Task.sleep(for: .milliseconds(100))
            #expect(!note.draft.isLoaded)
            #expect(!note.draft.isGone)

            wire.intercept = { _ in nil }
            wire.notes.changed()
            #expect(try await eventually { note.draft.isLoaded })
            #expect(note.draft.text == "precious words")
            await note.close()
            #expect(try await library.item(id).text == "precious words")
        }
    }

    @Test func tagsChangedWhileTheNoteIsCreatedAreKept() async throws {
        try await withLibrary { library, _ in
            let wire = NoteWire(library)
            wire.intercept = { request in
                if case .create = request { try? await Task.sleep(for: .milliseconds(150)) }
                return nil
            }
            let note = OpenNote(store: wire.notes, initialTags: ["ideas"])
            note.open()
            note.draft.text = "plan"
            let saving = Task { await note.draft.flush() }
            #expect(try await eventually { wire.asked.contains { if case .create = $0 { true } else { false } } })
            note.tags.add("work")
            note.tags.remove("ideas")
            await saving.value
            let id = try #require(note.draft.id)
            #expect(try await library.item(id).tags == ["work"])
            #expect(note.entry?.id == id)
            #expect(try await eventually { note.tags.names == ["work"] })
            await note.close()
            #expect(await library.openItems().isEmpty)
        }
    }

    @Test func aTagThatCannotBeChangedGoesBackAndSaysSo() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("plan", tags: ["ideas"])
            let wire = NoteWire(library)
            let note = try await opened(id, wire)
            let toast = Toast()
            note.tags.reportFailures(to: toast)
            wire.intercept = { request in
                switch request {
                case .addTag, .removeTag: .failed
                default: nil
                }
            }
            note.tags.add("work")
            #expect(note.tags.names.contains("work"))
            #expect(try await eventually { note.tags.names == ["ideas"] })
            #expect(toast.text == "Could not update tag")
            #expect(toast.shows == 1)
            note.tags.remove("ideas")
            #expect(note.tags.names.isEmpty)
            #expect(try await eventually { note.tags.names == ["ideas"] })
            #expect(toast.shows == 2)
            await note.close()
        }
    }

    @Test func changesMadeElsewhereShowUp() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("plan")
            let wire = NoteWire(library)
            let note = try await opened(id, wire)
            try await library.setText("plan b", of: id)
            try await library.tag(id, "work")
            #expect(try await eventually { note.draft.text == "plan b" && note.tags.names == ["work"] })
            try await library.trash([id])
            #expect(try await eventually { note.draft.isGone })
            await note.close()
        }
    }

    @Test func aHelperThatStopsLeavesNothingOpen() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("plan")
            let wire = NoteWire(library)
            let note = try await opened(id, wire)
            #expect(try await eventually { await library.openItems() == [id] })
            await wire.host.endAllEditing()
            #expect(await library.openItems().isEmpty)
            await library.beginEditing(id)
            await note.close()
            #expect(await library.openItems() == [id])
        }
    }

    @Test func aMissingNoteIsGoneButAnUnreadableOneIsNot() async throws {
        try await withLibrary { library, _ in
            let wire = NoteWire(library)
            let missing = try await wire.notes.load(Item.ID())
            #expect(missing == nil)
            wire.intercept = { _ in .failed }
            await #expect(throws: (any Error).self) { try await wire.notes.load(Item.ID()) }
        }
    }

    @Test func thereIsNothingToCopyFromAnEmptyNote() {
        let toast = Toast()
        toast.copyText(" \n")
        #expect(toast.text == "No text to copy")
    }

    @Test func aNoteIsWrittenOverARealSocket() async throws {
        try await withLibrary { library, _ in
            let link = try await SocketLink(library)
            let note = OpenNote(store: link.notes, initialTags: ["ideas"])
            note.open()
            for step in 1...20 {
                note.draft.body = String(repeating: "word \(step) ", count: 4000)
                async let first: Void = note.draft.flush()
                async let second: Void = note.draft.flush()
                _ = await (first, second)
            }
            note.draft.title = "Plan"
            note.draft.body = "last words"
            await note.close()
            let id = try #require(note.draft.id)
            #expect(try await library.item(id).text == "# Plan\n\nlast words")
            #expect(try await library.item(id).tags == ["ideas"])
            let items = try await library.items(limit: 10)
            #expect(items.count == 1)
            #expect(await library.openItems().isEmpty)
            await link.stop()
        }
    }
}
