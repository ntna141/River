import Foundation
import RiverDesign
import RiverGrid
import RiverLibrary
import RiverUI
import Testing

@MainActor @Suite struct EntryCardsTests {
    private func entry(_ id: String, title: String = "Title", kind: LibraryEntry.Kind = .text, aspect: Double? = nil) -> LibraryEntry {
        LibraryEntry(
            id: Item.ID(rawValue: id), link: kind == .link ? URL(string: "https://example.com") : nil, from: "", day: "", app: nil, appID: nil,
            picture: aspect.map { LibraryEntry.Picture(file: FileID(rawValue: "file-\(id)"), aspect: $0) }, kind: kind,
            title: title, excerpt: "Words", tags: ["Safari", "one"], isSnippet: true, topics: ["one"], isPinned: true
        )
    }

    @Test func aCardCarriesWhatTheGridDraws() {
        #expect(entry("a", kind: .link, aspect: 0.5).card == GridCard(
            id: "a", title: "Title", excerpt: "Words", image: "file-a", isTall: true, tags: ["Safari", "one"], topics: ["one"],
            appID: nil, hasLink: true, isSnippet: true, isPinned: true
        ))
        let note = entry("b", aspect: 0.5)
        #expect(!note.hasPreview && note.card.image == nil && !note.card.isTall && !note.card.hasLink)
    }

    @Test func cardsLeadBackToTheirLatestEntries() {
        let cards = EntryCards()
        cards.show([entry("a")], similar: [entry("a", title: "Copy"), entry("b")])
        #expect(cards["a"]?.title == "Title" && cards["b"] != nil && cards["c"] == nil)
        cards.show([entry("a", title: "New")], similar: [entry("b")])
        #expect(cards["a"]?.title == "New")
        #expect(cards.entries.map(\.title) == ["New"] && cards.similar.map(\.id) == ["b"])
    }

    @Test func anEntryThatJustWentAwayCanStillBeFound() {
        let cards = EntryCards()
        cards.show([entry("a"), entry("b")], similar: [])
        cards.show([entry("b")], similar: [])
        cards.show([entry("b")], similar: [])
        #expect(cards["a"] != nil && cards.entries.map(\.id) == ["b"])
        for index in 0..<6 {
            cards.show([entry("other-\(index)")], similar: [])
        }
        #expect(cards["a"] == nil)
    }

    #if os(macOS)
    @Test func theGridGetsItsCardsAndItsActionsLeadToEntries() {
        var calls: [String] = []
        var actions = EntryActions(
            ItemActions(store: FakeStore(), toast: Toast()), open: { calls.append("open \($0.id.rawValue)") },
            pick: { calls.append("pick \($0)") }, delete: { calls.append("delete \($0.id.rawValue)") }
        )
        actions.toggleSelect = { calls.append("select \($0.rawValue)") }
        actions.toggleTag = { ids, tag, add in calls.append("tag \(ids.map(\.rawValue).sorted()) \(tag) \(add)") }
        let cards = EntryCards()
        var content = GridContent()
        var grid = GridActions()
        cards.show(EntryList([entry("a"), entry("b")], query: "river", tag: "one", userTags: ["one", "two"]), in: &content)
        cards.connect(actions, to: &grid)
        #expect(content.entries.map(\.id) == ["a", "b"] && content.query == "river" && content.tag == "one")
        #expect(content.userTags == ["one", "two"] && content.selected.isEmpty && !content.isSimilarLoading)
        grid.open("a")
        grid.open("gone")
        grid.pick("two")
        grid.delete("b")
        grid.toggleSelect("a")
        grid.toggleTag(["b", "a"], "two", true)
        #expect(calls == ["open a", "pick two", "delete b", "select a", "tag [\"a\", \"b\"] two true"])
    }

    private final class FakeStore: ItemStore {
        func setPinned(_ isPinned: Bool, _ id: Item.ID) async -> Bool { true }
        func movePin(_ id: Item.ID, after previous: Item.ID?, before next: Item.ID?) async -> Bool { true }
        func tag(_ ids: Set<Item.ID>, with tag: String) async -> Bool { true }
        func untag(_ ids: Set<Item.ID>, from tag: String) async -> Bool { true }
        func delete(_ ids: Set<Item.ID>) async -> Bool { true }
        func restore(_ ids: Set<Item.ID>) async -> Bool { true }
        func copyText(of entry: LibraryEntry) async -> Bool { true }
        func copyImage(_ file: FileID) async -> Bool { true }
    }
    #endif
}
