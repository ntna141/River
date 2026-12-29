import Foundation
import RiverLibrary
import RiverUI
import Testing

@MainActor @Suite struct LibraryPagesTests {
    nonisolated private func entry(_ id: String) -> LibraryEntry {
        LibraryEntry(
            id: Item.ID(rawValue: id), link: nil, from: "", day: "", app: nil, appID: nil, picture: nil, kind: .text,
            title: id, excerpt: "", tags: [], isSnippet: false, topics: [], isPinned: false
        )
    }

    private func note(_ id: String) -> LibraryPage {
        .prepared(PreparedArticle(LoadedNote(entry: entry(id), initial: nil), editor: nil))
    }

    nonisolated private func capture(_ id: String) async throws -> CaptureSession {
        var made: CaptureSession?
        try await withLibrary { library, _ in
            let prepared = await PreparedCapture.prepare(entry: entry(id), scale: 1, library: library)
            made = await CaptureSession(library: library, prepared: prepared, createNote: { _ in })
        }
        return try #require(made)
    }

    private func isShown(_ capture: CaptureSession, over pages: LibraryPages, from origin: LibraryPages.CaptureOrigin, isBeside: Bool = false) -> Bool {
        var pages = pages
        pages.showLoaded(capture, from: origin, isBeside: isBeside)
        return pages.isShowing(capture: capture.entry.id)
    }

    @Test func aSwipedInPageIsTheOneThatWasPreviewed() throws {
        var pages = LibraryPages()
        pages.setForward(entry("a"))
        let preview = try #require(pages.forwardPage)
        #expect(pages.forwardPage?.id == preview.id)
        pages.show(preview)
        #expect(pages.page?.id == preview.id && pages.forward == nil && pages.forwardPage == nil)
        pages.close(keepsForward: true)
        #expect(pages.forward?.entry == preview.entry && pages.forward?.id != preview.id)
    }

    @Test func aNewNoteIsAheadOnlyOnceItExists() {
        var pages = LibraryPages()
        let id = UUID()
        pages.show(.new(id, initialTag: "tag", editor: nil, created: nil))
        pages.close(keepsForward: true)
        #expect(pages.forward == nil)
        pages.show(.new(id, initialTag: "tag", editor: nil, created: nil))
        pages.created(entry("other"), on: UUID())
        #expect(pages.page?.entry == nil)
        pages.created(entry("a"), on: id)
        #expect(pages.page?.id == id && pages.page?.initialTag == "tag" && pages.page?.entry?.id.rawValue == "a")
        pages.close(keepsForward: true)
        #expect(pages.forward?.entry.id.rawValue == "a")
        pages.created(entry("late"), on: id)
        #expect(pages.page == nil)
    }

    @Test func onlyTheNamedEntryIsForgotten() {
        var pages = LibraryPages()
        pages.setForward(entry("a"))
        pages.clearForward(to: [Item.ID(rawValue: "b")])
        #expect(pages.forward != nil)
        pages.clearForward(to: [Item.ID(rawValue: "a"), Item.ID(rawValue: "b")])
        #expect(pages.forward == nil)
        pages.show(note("a"))
        pages.clearForward(to: [Item.ID(rawValue: "a")])
        pages.clearForward()
        pages.setForward(entry("b"))
        #expect(pages.page?.entry?.id.rawValue == "a")
    }

    @Test func aCaptureOpensOnlyWhereItWasAskedFor() async throws {
        let shot = try await capture("a")
        var grid = LibraryPages()
        grid.setForward(entry("a"))
        var same = LibraryPages()
        same.show(note("a"))
        var other = LibraryPages()
        other.show(note("b"))
        var settings = LibraryPages()
        settings.showSettings()
        #expect(isShown(shot, over: grid, from: .grid))
        #expect(!isShown(shot, over: grid, from: .page))
        #expect(!isShown(shot, over: grid, from: .beside))
        #expect(isShown(shot, over: grid, from: .beside, isBeside: true))
        #expect(!isShown(shot, over: same, from: .grid))
        #expect(isShown(shot, over: same, from: .page))
        #expect(!isShown(shot, over: other, from: .page))
        #expect(isShown(shot, over: other, from: .beside, isBeside: true))
        #expect(!isShown(shot, over: settings, from: .grid))
        #expect(!isShown(shot, over: settings, from: .beside, isBeside: true))
    }

    @Test func aDocumentIsAheadAsADocument() async throws {
        let shot = try await capture("a")
        var pages = LibraryPages()
        pages.showLoaded(shot, from: .grid, isBeside: false)
        pages.closeSheet()
        pages.show(.document(UUID(), shot))
        #expect(pages.page?.document === shot && pages.page?.entry == shot.entry && pages.isShowing(capture: shot.entry.id))
        pages.close(keepsForward: true)
        #expect(!pages.isShowing(capture: shot.entry.id))
        #expect(pages.forward?.document === shot && pages.forwardPage?.document === shot && pages.forwardPage?.id == pages.forward?.id)
        pages.setForward(shot.entry)
        #expect(pages.forward?.document == nil && pages.forwardPage?.document == nil && pages.forwardPage?.entry == shot.entry)
        pages.show(note("a"))
        #expect(!pages.isShowing(capture: shot.entry.id))
    }

    @Test func nothingLoadsInOverAPageOrASheet() {
        var pages = LibraryPages()
        #expect(pages.canShowLoadedPage)
        pages.showSettings()
        #expect(!pages.canShowLoadedPage)
        pages.closeSheet()
        #expect(pages.canShowLoadedPage)
        pages.show(note("a"))
        #expect(!pages.canShowLoadedPage && pages.canReplacePage)
        pages.showSettings()
        #expect(!pages.canReplacePage)
    }

    @Test(arguments: Interruption.allCases)
    func aLoadIsDroppedWhenSomethingElseHappens(_ interruption: Interruption) async throws {
        let shot = try await capture("a")
        var pages = LibraryPages()
        if interruption == .close {
            pages.show(note("a"))
        }
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let (results, report) = AsyncStream.makeStream(of: Bool.self)
        pages.load {
            await Task { for await _ in gate { break } }.value
            let loaded = LibraryPages()
            let showsPage = loaded.canShowLoadedPage && loaded.canReplacePage
            let showsCapture = isShown(shot, over: loaded, from: .grid)
            report.yield(showsPage)
            report.yield(showsCapture)
            report.finish()
        }
        switch interruption {
        case .none: break
        case .load: pages.load {}
        case .stop: pages.stopLoading()
        case .show: pages.show(note("b"))
        case .close: pages.close()
        case .settings: pages.showSettings()
        case .closeSheet: pages.closeSheet()
        case .forward: pages.setForward(entry("b"))
        }
        open.yield()
        var shown: [Bool] = []
        for await result in results {
            shown.append(result)
        }
        let survives = interruption == .none || interruption == .forward
        #expect(shown == [survives, survives])
    }

    enum Interruption: CaseIterable {
        case none, load, stop, show, close, settings, closeSheet, forward
    }

    @Test(arguments: 0..<20)
    func anyOrderOfMovesKeepsTheRules(_ seed: UInt64) {
        var random = Seeded(state: seed + 1)
        var pages = LibraryPages()
        let names = ["a", "b", "c"]
        for _ in 0..<500 {
            let name = names.randomElement(using: &random)!
            let id = Item.ID(rawValue: name)
            let page = pages.page
            let forward = pages.forward
            switch Int.random(in: 0..<11, using: &random) {
            case 0:
                pages.show(note(name))
                #expect(pages.page?.entry?.id == id)
            case 1:
                pages.show(.new(UUID(), initialTag: nil, editor: nil, created: nil))
                #expect(pages.page != nil && pages.page?.entry == nil)
            case 2:
                if let next = pages.forwardPage {
                    pages.show(next)
                    #expect(pages.page?.id == forward?.id)
                }
            case 3:
                pages.close(keepsForward: true)
                #expect(pages.page == nil)
                #expect(pages.forward?.entry == (page == nil ? forward?.entry : page?.entry))
            case 4:
                pages.close()
                #expect(pages.page == nil)
                #expect(pages.forward == (page == nil ? forward : nil))
            case 5:
                pages.setForward(entry(name))
                #expect(pages.page?.id == page?.id)
                #expect(pages.forward?.entry.id == (page == nil ? id : nil))
            case 6:
                pages.clearForward()
                #expect(pages.page?.id == page?.id && pages.forward == nil)
            case 7:
                pages.clearForward(to: [id])
                #expect(pages.page?.id == page?.id && pages.forward == (forward?.entry.id == id ? nil : forward))
            case 8:
                pages.created(entry(name), on: page?.id ?? UUID())
                #expect(pages.page?.id == page?.id && pages.forward == forward)
            case 9:
                pages.showSettings()
                #expect(pages.sheet != nil && pages.page?.id == page?.id && pages.forward == forward)
            default:
                pages.closeSheet()
                #expect(pages.sheet == nil && pages.page?.id == page?.id && pages.forward == forward)
            }
            #expect(pages.page == nil || pages.forward == nil)
            #expect(pages.canShowLoadedPage == (pages.page == nil && pages.sheet == nil))
        }
    }
}

private struct Seeded: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
