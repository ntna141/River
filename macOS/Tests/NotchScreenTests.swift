import AppKit
import RiverLibrary
import RiverUI
import Testing

@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct NotchScreenTests {
    private func withNotch(_ body: (NotchStage, NotchPanelController) async throws -> Void) async throws {
        let stage = try await NotchStage()
        try await stage.library.createTag("one")
        try await stage.library.createTag("two")
        let notch = NotchPanelController(bridge: stage.bridge, isPinned: true, isHidden: true)
        let result: Result<Void, any Error>
        do {
            result = .success(try await body(stage, notch))
        } catch {
            result = .failure(error)
        }
        for window in NSApp.windows where window.className.contains("NotchWindow") || window.className.contains("Popover") {
            window.contentView = nil
            window.close()
        }
        await stage.close()
        try result.get()
    }

    private func panel() async throws -> NSWindow {
        var found: NSWindow?
        _ = try await eventually {
            found = NSApp.windows.first { $0.isVisible && $0.className.contains("NotchWindow") }
            return found != nil
        }
        return try #require(found)
    }

    private func entry(_ id: Item.ID, in library: Library) async throws -> LibraryEntry {
        let pictures = await LibraryModel.pictures(of: [id], in: library)
        return LibraryEntry(item: try await library.item(id), snippet: "", picture: pictures[id])
    }

    @Test func searchOpensWithItsTagPicker() async throws {
        try await withNotch { stage, notch in
            try await stage.library.add("# A note\n\nwords", tags: ["one"])
            notch.openSearch()
            let panel = try await panel()
            let tags = try await Screen.popover(from: panel) { try await Screen.choose("New Tag…", in: panel) }
            #expect(!Screen.labels(in: tags).isEmpty)
            tags.close()
            stage.bridge.search.query = "words"
            #expect(try await eventually { stage.bridge.matches.count == 1 && !stage.bridge.isSearchingMeaning })
            stage.bridge.search.query = "nothing here"
            #expect(try await eventually { stage.bridge.matches.isEmpty })
        }
    }

    @Test(arguments: ScreenTests.Capture.allCases) func aCaptureOpens(_ kind: ScreenTests.Capture) async throws {
        try await withNotch { stage, notch in
            let id = try await kind.add(to: stage.library, in: stage.directory)
            notch.open(try await entry(id, in: stage.library))
            let panel = try await panel()
            let tags = try await Screen.popover(from: panel) { try await Screen.press("Add tag", in: panel) }
            try await Screen.press("#two", in: tags)
            #expect(try await eventually { try await stage.library.item(id).tags.contains("two") })
        }
    }

    @Test func aNoteOpensWithItsTagPicker() async throws {
        try await withNotch { stage, notch in
            let id = try await stage.library.add("# A note\n\nwords")
            notch.open(try await entry(id, in: stage.library))
            let panel = try await panel()
            let tags = try await Screen.popover(from: panel) { try await Screen.press("Add tag", in: panel) }
            try await Screen.press("#two", in: tags)
            #expect(try await eventually { try await stage.library.item(id).tags.contains("two") })
        }
    }

    @Test func aNoteIsDeletedFromItsOptions() async throws {
        try await withNotch { stage, notch in
            let id = try await stage.library.add("# A note\n\nwords")
            try await stage.library.add("# Another note")
            notch.open(try await entry(id, in: stage.library))
            let panel = try await panel()
            try await Screen.press("Options", in: panel)
            try await Screen.press("Delete note…", in: panel)
            try await Screen.press("Delete", in: panel)
            #expect(try await eventually { try await stage.library.trashed().map(\.id) == [id] })
            #expect(try await eventually { !Screen.cards(in: panel).isEmpty })
        }
    }

    @Test func aNewNoteOpensAndGoesBackToSearch() async throws {
        try await withNotch { stage, notch in
            try await stage.library.add("# A note")
            notch.openNewNote()
            let panel = try await panel()
            try await Screen.press("Back", in: panel)
            #expect(try await eventually { !Screen.cards(in: panel).isEmpty })
        }
    }
}
