import Foundation
import RiverCore
import Testing
@testable import RiverKit

@Suite(.timeLimit(.minutes(1))) struct DraftTests {
    func following(_ id: Item.ID, in library: Library, quiet: Duration) async throws -> (Draft, Task<Void, Never>) {
        let draft = await Draft(library: library, id: id, quiet: quiet)
        let following = Task { await draft.follow() }
        #expect(try await eventually { await draft.isLoaded })
        return (draft, following)
    }

    @Test func typingIsSavedOnceItSettles() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy")
            let (draft, following) = try await following(id, in: library, quiet: .milliseconds(100))
            defer { following.cancel() }
            #expect(await draft.text == "buy")
            #expect(await draft.isSettled)

            await MainActor.run { draft.text = "buy milk" }
            #expect(await !draft.isSettled)
            #expect(try await library.item(id).text == "buy")
            #expect(try await eventually { await draft.isSettled })
            #expect(try await library.item(id).text == "buy milk")
        }
    }

    @Test func aChangeMadeElsewhereShowsUpWhenNothingIsBeingTyped() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk")
            let (draft, following) = try await following(id, in: library, quiet: .milliseconds(100))
            defer { following.cancel() }

            try await library.setText("buy milk and eggs", of: id)
            #expect(try await eventually { await draft.text == "buy milk and eggs" })
            #expect(await draft.isSettled)
        }
    }

    @Test func flushingSavesAtOnce() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk")
            let (draft, following) = try await following(id, in: library, quiet: .seconds(60))
            defer { following.cancel() }

            await MainActor.run { draft.text = "buy milk!" }
            await draft.flush()
            #expect(await draft.isSettled)
            #expect(try await library.item(id).text == "buy milk!")
        }
    }

    @Test func theTitleAndTheBodyAreChangedApart() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("# Shopping\n\nbuy milk")
            let (draft, following) = try await following(id, in: library, quiet: .seconds(60))
            defer { following.cancel() }
            #expect(await draft.title == "Shopping")
            #expect(await draft.body == "buy milk")

            await MainActor.run { draft.body = "buy milk and eggs" }
            #expect(await draft.text == "# Shopping\n\nbuy milk and eggs")
            await MainActor.run { draft.title = "" }
            #expect(await draft.text == "buy milk and eggs")
            await MainActor.run { draft.title = "Saturday" }
            await draft.flush()
            #expect(try await library.item(id).text == "# Saturday\n\nbuy milk and eggs")
        }
    }

    @Test func anItemThatIsGoneSaysSo() async throws {
        try await withLibrary { library, _ in
            let draft = await Draft(library: library, id: Item.ID())
            await draft.follow()
            #expect(await draft.isGone)
        }
    }
}
