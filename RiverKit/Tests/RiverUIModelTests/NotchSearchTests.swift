import RiverLibrary
import RiverUI
import Testing

@Suite struct NotchSearchTests {
    private static func entry(_ id: String, isPinned: Bool = false) -> LibraryEntry {
        LibraryEntry(
            id: Item.ID(rawValue: id), link: nil, from: "", day: "", app: nil, appID: nil, picture: nil, kind: .text,
            title: id, excerpt: "", tags: [], isSnippet: false, topics: [], isPinned: isPinned
        )
    }

    private var search = NotchSearch(limit: 30)

    @Test mutating func pickingATagFiltersAndKeepsTheWords() {
        search.query = "river"
        search.toggle("work", isTag: true)
        #expect(search.request == LibraryModel.Request(query: "river", tag: "work", limit: 30))
        search.toggle("example.com", isTag: false)
        #expect(search.request == LibraryModel.Request(query: "river", origin: "example.com", limit: 30))
        search.toggle("example.com", isTag: false)
        #expect(search.request == LibraryModel.Request(query: "river", limit: 30))
    }

    @Test mutating func goingBackUndoesTheWordsThenTheTag() {
        search.toggle("work", isTag: true)
        search.query = "river"
        #expect(search.goBack() == nil)
        #expect(search.request == LibraryModel.Request(tag: "work", limit: 30) && search.isNarrowed && search.canGoBack)
        #expect(search.goBack() == nil)
        #expect(search == NotchSearch(limit: 30) && !search.isNarrowed && !search.canGoBack)
    }

    @Test mutating func aTagPickedInANoteLeadsBackToItAndItsSearch() {
        search.query = "river"
        search.pick("work", isTag: true, from: Self.entry("a"))
        #expect(search.request == LibraryModel.Request(tag: "work", limit: 30))
        search.pick("ideas", isTag: true, from: Self.entry("b"))
        #expect(search.goBack()?.id.rawValue == "b")
        #expect(search.request.tag == "work")
        search.query = "delta"
        #expect(search.goBack() == nil)
        #expect(search.goBack()?.id.rawValue == "a")
        #expect(search.request == LibraryModel.Request(query: "river", limit: 30))
    }

    @Test mutating func aForgottenTrailLeavesOnlyTheFilter() {
        search.pick("work", isTag: true, from: Self.entry("a"))
        search.forgetTrail()
        #expect(search.request.tag == "work" && search.canGoBack)
        #expect(search.goBack() == nil)
        #expect(!search.canGoBack)
    }

    @Test mutating func aBlankQueryCanBeClearedButNarrowsNothing() {
        search.query = "  "
        #expect(!search.isNarrowed && search.canGoBack)
    }

    @Test func aMovedPinLandsBesideItsNeighbours() {
        let entries = [Self.entry("a", isPinned: true), Self.entry("b", isPinned: true), Self.entry("c", isPinned: true), Self.entry("d")]
        func moved(_ id: String, after previous: String? = nil, before next: String? = nil) -> String {
            entries.movingPin(
                Item.ID(rawValue: id), after: previous.map(Item.ID.init(rawValue:)), before: next.map(Item.ID.init(rawValue:))
            ).map(\.id.rawValue).joined()
        }
        #expect(moved("a", after: "b", before: "c") == "bacd")
        #expect(moved("c", before: "a") == "cabd")
        #expect(moved("a", after: "c") == "bcad")
        #expect(moved("a") == "bcad")
        #expect(moved("gone", before: "a") == "abcd")
    }
}
