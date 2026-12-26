import RiverDesign
import RiverEditor
import RiverUI
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) @MainActor struct NoteSessionTests {
    private func entry(_ id: Item.ID, in library: Library) async throws -> LibraryEntry {
        LibraryEntry(item: try await library.item(id), snippet: "", picture: nil)
    }

    @Test func findingAndAddingATagTakeTurns() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk")
            let session = NoteSession(OpenNote(store: library, entry: try await entry(id, in: library)))
            #expect(session.input == .writing && !session.canFind)
            session.toggleFind()
            #expect(!session.isFinding)

            session.editorShown()
            session.toggleFind()
            #expect(session.isFinding)
            session.isAddingTag = true
            #expect(session.isAddingTag && !session.isFinding)
            session.closeFind()
            #expect(session.isAddingTag)
            session.toggleFind()
            #expect(session.isFinding && !session.isAddingTag)
            session.isAddingTag = false
            #expect(session.isFinding)
            session.toggleFind()
            #expect(session.input == .writing)
        }
    }

    @Test func sharingTakesTurnsWithFinding() async throws {
        try await withLibrary { library, _ in
            let session = NoteSession(OpenNote(store: library))
            session.toggleSharing()
            #expect(!session.canShare && session.input == .writing)

            session.note.draft.body = "buy milk"
            session.editorShown()
            session.toggleFind()
            session.toggleSharing()
            #expect(session.isSharing && !session.isFinding)
            session.closeFind()
            #expect(session.isSharing)
            session.toggleFind()
            #expect(session.isFinding)
            session.closeSharing()
            #expect(session.isFinding)
            session.toggleSharing()
            session.toggleSharing()
            #expect(session.input == .writing)
        }
    }

    @Test func thereIsNothingToFindInANoteThatIsGone() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk")
            let session = NoteSession(OpenNote(store: library, loaded: LoadedNote(entry: try await entry(id, in: library), initial: nil)))
            session.editorShown()
            session.toggleFind()
            #expect(session.note.draft.isGone && !session.isFinding)
        }
    }

    @Test func aNewNoteSaysWhenItIsCreated() async throws {
        try await withLibrary { library, _ in
            var created: [LibraryEntry] = []
            let note = OpenNote(store: library, initialTags: ["ideas"], onCreated: { created.append($0) })
            let following = Task { await note.follow() }
            note.draft.body = "plan"
            await note.draft.flush()
            let id = try #require(note.draft.id)
            #expect(created.map(\.id) == [id] && note.entry?.id == id)
            #expect(try await library.item(id).tags == ["ideas"])
            following.cancel()
            await following.value
            #expect(await library.openItems().isEmpty)
        }
    }

    @Test func aPictureThatCannotBeReadSaysSo() async throws {
        try await withLibrary { library, _ in
            let note = OpenNote(store: library)
            let toast = Toast()
            note.reportFailures(to: toast)
            let name = await note.addPicture(.init("not an image".utf8))
            #expect(name == nil && toast.text == "Could not add image")
        }
    }

    @Test(arguments: [true, false]) func followingAgainShowsPicturesAddedMeanwhile(isPrepared: Bool) async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk")
            let entry = try await entry(id, in: library)
            let state = try await library.state(of: id)
            let note = isPrepared
                ? OpenNote(store: library, loaded: LoadedNote(entry: entry, initial: state))
                : OpenNote(store: library, entry: entry)
            #expect(note.arePicturesLoaded == isPrepared)
            let first = Task { await note.follow() }
            #expect(try await eventually { note.arePicturesLoaded && note.draft.isLoaded })
            try await Task.sleep(for: .milliseconds(50))
            first.cancel()
            await first.value

            try await library.addFile(to: id, name: "map.png", type: "public.png")
            let second = Task { await note.follow() }
            #expect(try await eventually { note.pictures.keys.contains("map.png") })
            second.cancel()
            await second.value
        }
    }
}
