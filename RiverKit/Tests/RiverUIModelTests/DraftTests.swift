import CoreGraphics
import Foundation
import ImageIO
import RiverUI
import Testing
import UniformTypeIdentifiers
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct DraftTests {
    @MainActor func following(_ id: Item.ID, in library: any NoteStore, quiet: Duration) async throws -> (Draft, Task<Void, Never>) {
        let draft = Draft(library: library, id: id, quiet: quiet)
        let following = Task { await draft.follow() }
        #expect(try await eventually { await draft.isLoaded })
        return (draft, following)
    }

    @Test(arguments: Route.allCases) @MainActor func typingIsSavedOnceItSettles(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("buy")
            let (draft, following) = try await following(id, in: store, quiet: .milliseconds(100))
            defer { following.cancel() }
            #expect(await draft.text == "buy")
            #expect(await draft.isSettled)

            await MainActor.run { draft.text = "buy milk" }
            #expect(await !draft.isSettled)
            #expect(try await library.item(id).text == "buy")
            #expect(try await eventually { await draft.isSettled })
            #expect(try await library.item(id).text == "buy milk")
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func aChangeMadeElsewhereShowsUpWhenNothingIsBeingTyped(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("buy milk")
            let (draft, following) = try await following(id, in: store, quiet: .milliseconds(100))
            defer { following.cancel() }

            try await library.setText("buy milk and eggs", of: id)
            #expect(try await eventually { await draft.text == "buy milk and eggs" })
            #expect(await draft.isSettled)
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func theTitleAndTheBodyAreChangedApart(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("# Shopping\n\nbuy milk")
            let (draft, following) = try await following(id, in: store, quiet: .seconds(60))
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
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func anItemThatIsGoneSaysSo(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let draft = await Draft(library: store, id: Item.ID())
            await draft.follow()
            #expect(await draft.isGone)
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func typingKeepsWhatChangedElsewhereMeanwhile(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("buy milk")
            let (draft, following) = try await following(id, in: store, quiet: .seconds(60))
            defer { following.cancel() }

            await MainActor.run { draft.text = "buy milk!" }
            try await library.setText("buy milk and eggs", of: id)
            #expect(try await eventually { await draft.isSettled })
            let merged = await draft.text
            #expect(merged.contains("!") && merged.contains(" and eggs"))
            #expect(try await library.item(id).text == merged)
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func typingIsKeptWhenTheNoteIsTrashedElsewhere(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("buy milk")
            let (draft, following) = try await following(id, in: store, quiet: .seconds(60))
            defer { following.cancel() }

            await MainActor.run { draft.text = "buy milk!" }
            try await library.trash([id])
            #expect(try await eventually { await draft.isGone })
            #expect(try await library.trashed().map(\.text) == ["buy milk!"])
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func overlappingFlushesDoNotDuplicateOrLoseText(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("start")
            let (draft, following) = try await following(id, in: store, quiet: .milliseconds(10))
            defer { following.cancel() }

            for step in 1...15 {
                await MainActor.run { draft.text = "start \(step)" }
                async let first: Void = draft.flush()
                async let second: Void = draft.flush()
                _ = await (first, second)
            }
            #expect(await draft.isSettled)
            #expect(await draft.text == "start 15")
            #expect(try await library.item(id).text == "start 15")
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func cancellingFollowFlushesUnsavedTyping(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("buy")
            let (draft, following) = try await following(id, in: store, quiet: .seconds(60))

            await MainActor.run { draft.text = "buy milk" }
            following.cancel()
            await following.value
            #expect(try await library.item(id).text == "buy milk")
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func preloadedDraftIsReadyImmediatelyAndFollowsChanges(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("# Title\n\nhello")
            let state = try #require(try await library.state(of: id))
            let draft = await Draft(library: store, id: id, initial: state, quiet: .milliseconds(50))
            #expect(await draft.isLoaded)
            #expect(await !draft.isGone)
            #expect(await draft.title == "Title")
            #expect(await draft.body == "hello")

            await MainActor.run { draft.body = "hello world" }
            let following = Task { await draft.follow() }
            defer { following.cancel() }
            #expect(try await eventually { await draft.isSettled })
            #expect(try await library.item(id).text == "# Title\n\nhello world")

            try await library.setText("# Title\n\nupdated elsewhere", of: id)
            #expect(try await eventually { await draft.body == "updated elsewhere" })
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func preloadedGoneDraftReportsGoneImmediately(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let draft = await Draft(library: store, id: Item.ID(), initial: nil, isGone: true)
            #expect(await draft.isLoaded)
            #expect(await draft.isGone)
            await draft.follow()
            #expect(await draft.isGone)
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func newDraftDoesNotCreateItemWhenClosedEmpty(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let draft = await Draft(library: store, initialTags: ["ideas"], quiet: .milliseconds(50))
            let following = Task { await draft.follow() }
            await MainActor.run { draft.text = "   \n  " }
            await draft.flush()
            following.cancel()
            await following.value

            #expect(await draft.id == nil)
            let items = try await library.items()
            #expect(items.isEmpty)
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func newDraftCreatesItemWithPendingTagsOnceTextIsTyped(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let draft = await Draft(library: store, initialTags: ["ideas"], quiet: .milliseconds(50))
            let tags = await EntryTags(library: store, draft: draft, initialTags: ["ideas"])
            let following = Task { await draft.follow() }
            defer { following.cancel() }

            await MainActor.run {
                tags.add("quick")
                draft.title = "Plan"
                draft.body = "first line"
            }
            await draft.flush()

            let id = try #require(await draft.id)
            let item = try await library.item(id)
            #expect(item.text == "# Plan\n\nfirst line")
            #expect(Set(item.tags) == Set(["ideas", "quick"]))

            await MainActor.run { draft.body = "first line updated" }
            await draft.flush()
            #expect(try await library.item(id).text == "# Plan\n\nfirst line updated")
        } }
    }

    private func image(_ type: UTType) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test(arguments: Route.allCases) @MainActor func aPictureAddedToANoteIsKeptWithIt(route: Route) async throws {
        let jpeg = try image(.jpeg)
        let png = try image(.png)
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("buy milk", kind: .note)
            let (draft, following) = try await following(id, in: store, quiet: .milliseconds(100))
            defer { following.cancel() }
            let first = try #require(await draft.addPicture(jpeg))
            let second = try #require(await draft.addPicture(png))
            #expect(first != second)

            let pictures = await EditorPicture.pictures(of: id, in: library)
            #expect(Set(pictures.keys) == [first, second])
            #expect(pictures[first]?.file.type == UTType.jpeg.identifier)
            #expect(pictures[second]?.file.type == UTType.heic.identifier)
            #expect(pictures[second]?.size == CGSize(width: 40, height: 20))
            guard case .local(let url, _)? = pictures[first]?.file.contents else {
                Issue.record("the picture has no file")
                return
            }
            #expect(try Data(contentsOf: url) == jpeg)
            #expect(try await library.item(id).kind == .note)
            #expect(try await library.item(id).text == "buy milk")
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func aPictureStartsAnEmptyNoteButBrokenDataDoesNot(route: Route) async throws {
        let png = try image(.png)
        try await withLibrary { library, _ in try await route.open(library) { store in
            let draft = await Draft(library: store, quiet: .milliseconds(50))
            let following = Task { await draft.follow() }
            defer { following.cancel() }
            #expect(await draft.addPicture(Data("not an image".utf8)) == nil)
            #expect(await draft.id == nil)
            #expect(try await library.items(limit: 10).isEmpty)

            let name = try #require(await draft.addPicture(png))
            let id = try #require(await draft.id)
            #expect(await EditorPicture.pictures(of: id, in: library)[name] != nil)
            await MainActor.run { draft.body = "![](\(name))\n" }
            #expect(try await eventually { try await library.item(id).text.contains(name) })
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func textChangedAfterTheNoteClosedIsStillSaved(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("buy milk")
            var following: Task<Void, Never>?
            do {
                let draft = await Draft(library: store, id: id, quiet: .milliseconds(50))
                following = Task { await draft.follow() }
                #expect(try await eventually { await draft.isLoaded })
                following?.cancel()
                await following?.value
                await MainActor.run { draft.text = "buy bread" }
            }
            following = nil
            #expect(try await eventually { try await library.item(id).text == "buy bread" })
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func openingANoteLeavesNothingToSave(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("# Title\n\nhello")
            let state = try #require(try await library.state(of: id))
            let ready = Draft(library: store, id: id, initial: state, quiet: .milliseconds(20))
            #expect(ready.isSettled && ready.hasText && ready.id == id)
            let waiting = Draft(library: store, id: id, quiet: .milliseconds(20))
            #expect(!waiting.isLoaded && !waiting.isGone && waiting.isSettled && waiting.id == id)
            for draft in [ready, waiting] {
                let following = Task { await draft.follow() }
                #expect(try await eventually { draft.isLoaded })
                try await Task.sleep(for: .milliseconds(80))
                #expect(draft.isSettled && draft.text == "# Title\n\nhello")
                following.cancel()
                await following.value
            }
            let now = try await library.version(of: id)
            #expect(now == state.version)
        } }
    }

    @Test(arguments: Route.allCases) @MainActor func anErasedNoteKeepsItsWordsOnScreen(route: Route) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            let id = try await library.add("buy milk")
            let (draft, following) = try await following(id, in: store, quiet: .seconds(60))
            defer { following.cancel() }
            draft.text = "buy milk and eggs"
            try await library.delete(id)
            #expect(try await eventually { draft.isGone })
            #expect(draft.isLoaded && draft.id == id && draft.text == "buy milk and eggs")
            draft.text = "buy milk, eggs and bread"
            await draft.flush()
            #expect(draft.isGone && draft.text == "buy milk, eggs and bread")
            #expect(try await library.items(limit: 10).isEmpty)
        } }
    }

    @Test @MainActor func aNoteThatCouldNotBeCreatedIsCreatedOnTheNextTry() async throws {
        try await withLibrary { library, _ in
            let wire = NoteWire(library)
            wire.intercept = { if case .create = $0 { .failed } else { nil } }
            let draft = Draft(library: wire.notes, initialTags: ["ideas"], quiet: .seconds(60))
            let following = Task { await draft.follow() }
            draft.text = "plan"
            await draft.flush()
            #expect(draft.id == nil && draft.isLoaded && !draft.isGone && !draft.isSettled && draft.text == "plan")
            wire.intercept = { _ in nil }
            following.cancel()
            await following.value
            let id = try #require(draft.id)
            #expect(draft.isSettled && draft.createdEntry?.id == id)
            #expect(try await library.item(id).text == "plan")
            #expect(try await library.item(id).tags == ["ideas"])
            #expect(try await library.items(limit: 10).count == 1)
        }
    }

    @Test @MainActor func typingDuringASaveKeepsWhatThatSaveBroughtIn() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("milk")
            let wire = NoteWire(library)
            let (draft, following) = try await following(id, in: wire.notes, quiet: .seconds(60))
            var saves = 0
            wire.intercept = { [weak draft] request in
                if case .save = request {
                    saves += 1
                    if saves == 1 {
                        _ = try? await library.setText("bread, milk", of: id)
                        draft?.text = "milk, eggs, tea"
                    }
                }
                return nil
            }
            draft.text = "milk, eggs"
            await draft.flush()
            #expect(saves == 2 && draft.isSettled && draft.text == "bread, milk, eggs, tea")
            #expect(try await library.item(id).text == "bread, milk, eggs, tea")
            following.cancel()
            await following.value
        }
    }

    @Test(arguments: Route.allCases, 1...6) @MainActor func nothingTypedAnywhereIsLost(route: Route, round: Int) async throws {
        try await withLibrary { library, _ in try await route.open(library) { store in
            var random = SystemRandomNumberGenerator()
            let startsNew = round.isMultiple(of: 2)
            var draft: Draft
            if startsNew {
                draft = Draft(library: store, quiet: .milliseconds(5))
            } else {
                draft = Draft(library: store, id: try await library.add("start"), quiet: .milliseconds(5))
            }
            var following = Task { [draft] in await draft.follow() }
            #expect(try await eventually { draft.isLoaded })
            var words: [String] = startsNew ? [] : ["start"]
            var steps: [String] = []
            for step in 1...40 {
                switch Int.random(in: 0..<10, using: &random) {
                case 0..<5:
                    let word = "here\(step)."
                    draft.body += " \(word)"
                    words.append(word)
                    steps.append("type")
                case 5, 6:
                    guard let id = draft.id else { continue }
                    let word = "away\(step)."
                    let state = try #require(try await library.state(of: id))
                    _ = try await library.save("\(word)\n\(state.text)", of: id, basedOn: state.version)
                    words.append(word)
                    steps.append("elsewhere")
                case 7:
                    let first = Task { [draft] in await draft.flush() }
                    await draft.flush()
                    await first.value
                    steps.append("flush")
                case 8:
                    guard let id = draft.id else { continue }
                    following.cancel()
                    await following.value
                    draft = Draft(library: store, id: id, quiet: .milliseconds(5))
                    following = Task { [draft] in await draft.follow() }
                    #expect(try await eventually { draft.isLoaded })
                    steps.append("reopen")
                default:
                    try await Task.sleep(for: .milliseconds(Int.random(in: 1...12, using: &random)))
                    steps.append("wait")
                }
            }
            following.cancel()
            await following.value
            let text = try await library.item(try #require(draft.id)).text
            for word in words {
                #expect(text.contains(word), "\(word) after \(steps)")
            }
            #expect(try await library.items(limit: 10).count == 1)
            #expect(await library.openItems().isEmpty)
        } }
    }

    @Test @MainActor func aFailedSaveIsReportedOnceAndRetriedAfterTheNoteCloses() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("one")
            let wire = NoteWire(library)
            var failures = 0
            var isFailing = true
            wire.intercept = { request in
                if isFailing, case .save = request { .failed } else { nil }
            }
            let state = try #require(try await wire.notes.state(of: id))
            let draft = Draft(library: wire.notes, id: id, initial: state, quiet: .milliseconds(10), retryDelay: .milliseconds(50))
            draft.onFailure = { failures += 1 }
            let following = Task { await draft.follow() }
            draft.text = "one two"
            #expect(try await eventually { failures == 1 })
            following.cancel()
            await following.value
            try await Task.sleep(for: .milliseconds(200))
            #expect(failures == 1)
            #expect(try await library.item(id).text == "one")
            isFailing = false
            #expect(try await eventually { try await library.item(id).text == "one two" })
            #expect(draft.isSettled)
        }
    }

}
