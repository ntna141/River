import CoreGraphics
import Foundation
import ImageIO
import RiverHelperLink
import Testing
import UniformTypeIdentifiers
@testable import RiverLibrary
@testable import RiverUI

@Suite(.timeLimit(.minutes(1))) @MainActor struct CaptureTests {
    private static let article = """
        # Rivers

        Water carries **sand**.

        ## Speeds

        | Grain | Speed |
        | --- | --- |
        | Sand | 0.3 |

        - Rolling
        """

    private func picture(_ width: Int, _ height: Int, isNoise: Bool = false, in directory: URL) throws -> URL {
        var bytes = [UInt8](repeating: 180, count: width * height * 4)
        if isNoise {
            var random = SystemRandomNumberGenerator()
            for index in bytes.indices {
                bytes[index] = UInt8.random(in: 0...255, using: &random)
            }
        }
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let image = try #require(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let url = directory.appendingPathComponent("\(UUID().uuidString).png")
        let file = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(file, image, nil)
        try #require(CGImageDestinationFinalize(file))
        return url
    }

    private func screenshot(_ library: Library, _ contents: URL) async throws -> (entry: LibraryEntry, file: FileID) {
        let added = try await library.add(
            "# Rivers", kind: .picture,
            attaching: Attachment(name: "screen.png", type: UTType.png.identifier, contents: contents, text: Self.article)
        )
        return (try await entry(added.item, in: library), added.file)
    }

    private func entry(_ id: Item.ID, in library: Library) async throws -> LibraryEntry {
        LibraryEntry(item: try await library.item(id), snippet: "", picture: await LibraryModel.pictures(of: [id], in: library)[id])
    }

    @Test(arguments: Route.allCases) func aScreenshotKeepsItsPictureAndTheFormOfItsText(route: Route) async throws {
        try await withLibrary { library, directory in
            let (entry, file) = try await screenshot(library, try picture(300, 200, in: directory))
            try await route.open(library) { store in
                let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: store)
                #expect(capture.image?.width == 300 && capture.image?.height == 200)
                #expect(capture.file == file)
                #expect(capture.canToggle)
                #expect(!capture.isGone && capture.initial?.text == "# Rivers")
                let direct = await PreparedCapture.prepare(entry: entry, scale: 2, library: library)
                #expect(capture.captured.map(\.kind) == direct.captured.map(\.kind))
                #expect(capture.captured.contains { if case .table = $0.kind { true } else { false } })
                #expect(capture.captured.contains { if case .heading = $0.kind { true } else { false } })
                #expect(capture.capturedText == direct.capturedText)
                #expect(capture.files == direct.files)
                #expect(capture.files.count == 1)
            }
        }
    }

    @Test(arguments: Route.allCases) func aScreenshotIsSharedAtItsFullSize(route: Route) async throws {
        try await withLibrary { library, directory in
            let (entry, _) = try await screenshot(library, try picture(3600, 1800, isNoise: true, in: directory))
            try await route.open(library) { store in
                let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: store)
                let session = CaptureSession(library: store, prepared: capture, createNote: { _ in })
                let content = session.shareContent
                #expect(session.canShare && content.text == capture.capturedText && content.link == nil && content.file == nil)
                let image = try #require(await content.image?.load())
                #expect(image.width == 3600 && image.height == 1800)
                #expect(await content.items().count == 1)
            }
        }
    }

    @Test func sharingAndAddingATagTakeTurns() async throws {
        try await withLibrary { library, directory in
            let (entry, _) = try await screenshot(library, try picture(300, 200, in: directory))
            let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: library)
            let session = CaptureSession(library: library, prepared: capture, createNote: { _ in })
            session.toggleOptions()
            #expect(session.isShowingOptions && !session.isAddingTag)
            session.isAddingTag = true
            #expect(session.isAddingTag && !session.isShowingOptions)
            session.closeOptions()
            #expect(session.isAddingTag)
            session.toggleOptions()
            session.isAddingTag = false
            #expect(session.isShowingOptions)
            session.toggleOptions()
            #expect(!session.isShowingOptions)
        }
    }

    @Test(arguments: Route.allCases) func aLinkShowsTheStartOfItsPageAndItsSources(route: Route) async throws {
        try await withLibrary { library, _ in
            let sources = (1...3).map { SourceLink(title: "Post \($0)", url: URL(string: "https://example.org/\($0)")!) }
            let added = try await library.add(
                EmbeddedText(model: "test", passages: [.init(text: Self.article, vector: [])]), kind: .link, title: "Rivers",
                source: .link(URL(string: "https://example.org/story")!), sources: sources,
                attaching: Attachment(name: "page.md", type: "net.daringfireball.markdown")
            )
            let entry = try await entry(added.item, in: library)
            try await route.open(library) { store in
                let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: store)
                #expect(capture.image == nil && !capture.canToggle)
                #expect(capture.linkPreview.map { String($0.characters) }?.hasPrefix("Water carries sand.") == true)
                let found = try await store.sources(of: added.item)
                #expect(found == sources)
            }
        }
    }

    @Test(arguments: Route.allCases) func aNoteMadeFromACaptureHasItsText(route: Route) async throws {
        try await withLibrary { library, directory in
            let (entry, _) = try await screenshot(library, try picture(300, 200, in: directory))
            try await route.open(library) { store in
                let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: store)
                var made: LibraryEntry?
                let session = CaptureSession(library: store, prepared: capture, createNote: { made = try await store.makeNote(from: $0) })
                session.makeNote()
                #expect(try await eventually { made != nil })
                let note = try #require(made)
                #expect(note.kind == .text && note.title == "Rivers")
                let text = try await library.item(note.id).text
                #expect(text.hasPrefix("# Rivers") && text.contains("| Sand | 0.3 |") && text.contains("![]("))
                #expect(!session.canMakeNote)
            }
        }
    }

    @Test func aNoteThatCannotBeMadeSaysSoAndCanBeTriedAgain() async throws {
        try await withLibrary { library, directory in
            let (entry, _) = try await screenshot(library, try picture(300, 200, in: directory))
            let wire = NoteWire(library)
            wire.intercept = { if case .makeNote = $0 { .failed } else { nil } }
            let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: wire.notes)
            let session = CaptureSession(library: wire.notes, prepared: capture, createNote: { _ = try await wire.notes.makeNote(from: $0) })
            session.makeNote()
            #expect(try await eventually { session.failure != nil })
            #expect(session.failure == "The note could not be created. Try again.")
            #expect(session.canMakeNote)
        }
    }

    @Test(arguments: [true, false]) func aCaptureStaysUsableWhenTheEditorCannotOpen(opens: Bool) async throws {
        try await withLibrary { library, directory in
            let (entry, _) = try await screenshot(library, try picture(300, 200, in: directory))
            let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: library)
            var asked = 0
            let session = CaptureSession(library: library, prepared: capture, createNote: { _ in }, openEditor: {
                asked += 1
                return opens
            })
            session.draft.body = "Read again"
            session.leaveForEditor()
            #expect(!session.canEdit && !session.canMakeNote)
            session.leaveForEditor()
            session.makeNote()
            #expect(try await eventually { asked == 1 })
            #expect(try await library.item(entry.id).text == "# Rivers\n\nRead again")
            try await Task.sleep(for: .milliseconds(20))
            #expect(session.canEdit == !opens && session.canMakeNote == !opens)
            #expect(asked == 1 && session.failure == nil)
        }
    }

    @Test(arguments: Route.allCases) func theTitleAndNotesOfACaptureAreSaved(route: Route) async throws {
        try await withLibrary { library, directory in
            let (entry, _) = try await screenshot(library, try picture(300, 200, in: directory))
            try await route.open(library) { store in
                let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: store)
                let session = CaptureSession(library: store, prepared: capture, createNote: { _ in })
                session.note.open()
                #expect(session.canEdit)
                session.draft.title = "Channels"
                session.draft.body = "Read again"
                await session.note.close()
                let text = try await library.item(entry.id).text
                #expect(text == "# Channels\n\nRead again")
                #expect(await library.openItems().isEmpty)
            }
        }
    }

    @Test func notesAreStillFollowedWhenAnotherViewTakesOver() async throws {
        try await withLibrary { library, directory in
            let (entry, _) = try await screenshot(library, try picture(300, 200, in: directory))
            let prepared = await PreparedCapture.prepare(entry: entry, scale: 1, library: library)
            let session = CaptureSession(library: library, prepared: prepared, createNote: { _ in })
            let first = Task { await session.follow() }
            try await Task.sleep(for: .milliseconds(100))
            session.draft.body = "typed before"
            let second = Task { await session.follow() }
            await first.value
            #expect(try await library.state(of: entry.id)?.text.contains("typed before") == true)
            try await Task.sleep(for: .milliseconds(100))
            let state = try #require(try await library.state(of: entry.id))
            _ = try await library.save("# Rivers\n\nfrom elsewhere", of: entry.id, basedOn: state.version)
            for _ in 0..<100 where session.draft.body != "from elsewhere" {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(session.draft.body == "from elsewhere")
            session.draft.body = "typed after"
            second.cancel()
            await second.value
            #expect(try await library.state(of: entry.id)?.text.contains("typed after") == true)
        }
    }

    @Test(arguments: Route.allCases) func aDeletedCaptureIsGone(route: Route) async throws {
        try await withLibrary { library, directory in
            let (entry, _) = try await screenshot(library, try picture(300, 200, in: directory))
            try await library.delete([entry.id])
            try await route.open(library) { store in
                let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: store)
                #expect(capture.isGone)
                #expect(CaptureSession(library: store, prepared: capture, createNote: { _ in }).draft.isGone)
            }
        }
    }

    @Test func aCaptureThatCouldNotBeReadIsNotGoneAndLoadsLater() async throws {
        try await withLibrary { library, directory in
            let (entry, _) = try await screenshot(library, try picture(300, 200, in: directory))
            let wire = NoteWire(library)
            wire.intercept = { if case .state = $0 { .failed } else { nil } }
            let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: wire.notes)
            #expect(!capture.isGone && capture.initial == nil)
            let session = CaptureSession(library: wire.notes, prepared: capture, createNote: { _ in })
            #expect(!session.canEdit)
            wire.intercept = { _ in nil }
            session.note.open()
            #expect(try await eventually { session.canEdit })
            #expect(session.draft.title == "Rivers")
            await session.note.close()
        }
    }

    @Test func aCaptureWithALargePictureOpensOverARealSocket() async throws {
        try await withLibrary { library, directory in
            let contents = try picture(1700, 1700, isNoise: true, in: directory)
            let original = try Data(contentsOf: contents)
            try #require(original.count > 8 << 20 && original.count <= 11 << 20)
            let (entry, _) = try await screenshot(library, contents)
            let link = try await SocketLink(library)
            let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: link.notes)
            #expect(capture.image?.width == 1700)
            #expect(capture.initial?.text == "# Rivers")
            #expect(capture.capturedText.contains("Water carries"))
            await link.stop()
        }
    }

    @Test func aPictureTooLargeToSendArrivesSmaller() async throws {
        try await withLibrary { library, directory in
            let contents = try picture(2300, 2300, isNoise: true, in: directory)
            let original = try Data(contentsOf: contents)
            try #require(original.count > 12 << 20)
            let (entry, file) = try await screenshot(library, contents)
            let wire = NoteWire(library)
            let sent = await wire.host.thumbnail(of: file, maxSide: PreparedCapture.displaySide)
            let data = try #require(sent)
            #expect(data.count <= 11 << 20)
            let capture = await PreparedCapture.prepare(entry: entry, scale: 2, library: wire.notes)
            let image = try #require(capture.image)
            #expect(image.width >= 1500 && image.width <= 2300)
        }
    }
}
