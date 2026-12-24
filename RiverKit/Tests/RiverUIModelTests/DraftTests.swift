import CoreGraphics
import Foundation
import ImageIO
import RiverUI
import Testing
import UniformTypeIdentifiers
@testable import RiverLibrary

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

    @Test func typingKeepsWhatChangedElsewhereMeanwhile() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk")
            let (draft, following) = try await following(id, in: library, quiet: .seconds(60))
            defer { following.cancel() }

            await MainActor.run { draft.text = "buy milk!" }
            try await library.setText("buy milk and eggs", of: id)
            #expect(try await eventually { await draft.isSettled })
            let merged = await draft.text
            #expect(merged.contains("!") && merged.contains(" and eggs"))
            #expect(try await library.item(id).text == merged)
        }
    }

    @Test func deletingElsewhereWhileDirtyMarksTheDraftGone() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk")
            let (draft, following) = try await following(id, in: library, quiet: .seconds(60))
            defer { following.cancel() }

            await MainActor.run { draft.text = "buy milk!" }
            try await library.delete(id)
            #expect(try await eventually { await draft.isGone })
        }
    }

    @Test func typingIsKeptWhenTheNoteIsTrashedElsewhere() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk")
            let (draft, following) = try await following(id, in: library, quiet: .seconds(60))
            defer { following.cancel() }

            await MainActor.run { draft.text = "buy milk!" }
            try await library.trash([id])
            #expect(try await eventually { await draft.isGone })
            #expect(try await library.trashed().map(\.text) == ["buy milk!"])
        }
    }

    @Test func overlappingFlushesDoNotDuplicateOrLoseText() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("start")
            let (draft, following) = try await following(id, in: library, quiet: .milliseconds(10))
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
        }
    }

    @Test func cancellingFollowFlushesUnsavedTyping() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy")
            let (draft, following) = try await following(id, in: library, quiet: .seconds(60))

            await MainActor.run { draft.text = "buy milk" }
            following.cancel()
            await following.value
            #expect(try await library.item(id).text == "buy milk")
        }
    }

    @Test func preloadedDraftIsReadyImmediatelyAndFollowsChanges() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("# Title\n\nhello")
            let state = try #require(try await library.state(of: id))
            let draft = await Draft(library: library, id: id, initial: state, quiet: .milliseconds(50))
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
        }
    }

    @Test func preloadedGoneDraftReportsGoneImmediately() async throws {
        try await withLibrary { library, _ in
            let draft = await Draft(library: library, id: Item.ID(), initial: nil, isGone: true)
            #expect(await draft.isLoaded)
            #expect(await draft.isGone)
            await draft.follow()
            #expect(await draft.isGone)
        }
    }

    @Test func newDraftDoesNotCreateItemWhenClosedEmpty() async throws {
        try await withLibrary { library, _ in
            let draft = await Draft(library: library, initialTags: ["ideas"], quiet: .milliseconds(50))
            let following = Task { await draft.follow() }
            await MainActor.run { draft.text = "   \n  " }
            await draft.flush()
            following.cancel()
            await following.value

            #expect(await draft.id == nil)
            let items = try await library.items()
            #expect(items.isEmpty)
        }
    }

    @Test func newDraftCreatesItemWithPendingTagsOnceTextIsTyped() async throws {
        try await withLibrary { library, _ in
            let draft = await Draft(library: library, initialTags: ["ideas"], quiet: .milliseconds(50))
            let tags = await EntryTags(library: library, draft: draft, initialTags: ["ideas"])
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
        }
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

    @Test func aPictureAddedToANoteIsKeptWithIt() async throws {
        let jpeg = try image(.jpeg)
        let png = try image(.png)
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk", kind: .note)
            let (draft, following) = try await following(id, in: library, quiet: .milliseconds(100))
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
        }
    }

    @Test func aPictureStartsAnEmptyNoteButBrokenDataDoesNot() async throws {
        let png = try image(.png)
        try await withLibrary { library, _ in
            let draft = await Draft(library: library, quiet: .milliseconds(50))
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
        }
    }

    @Test func textChangedAfterTheNoteClosedIsStillSaved() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk")
            var following: Task<Void, Never>?
            do {
                let draft = await Draft(library: library, id: id, quiet: .milliseconds(50))
                following = Task { await draft.follow() }
                #expect(try await eventually { await draft.isLoaded })
                following?.cancel()
                await following?.value
                await MainActor.run { draft.text = "buy bread" }
            }
            following = nil
            #expect(try await eventually { try await library.item(id).text == "buy bread" })
        }
    }
}
