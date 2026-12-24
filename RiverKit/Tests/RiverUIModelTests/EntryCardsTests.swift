import Foundation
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
}
