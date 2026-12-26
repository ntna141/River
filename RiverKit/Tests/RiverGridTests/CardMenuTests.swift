import Testing
@testable import RiverGrid

@Suite struct CardMenuTests {
    private static func card(_ id: String, topics: [String] = [], isRich: Bool = false) -> GridCard {
        GridCard(
            id: id, title: "Title", excerpt: "Words", image: isRich ? "picture" : nil, isTall: false, tags: topics, topics: topics,
            appID: nil, hasLink: isRich, isSnippet: false, isPinned: isRich
        )
    }

    private let cards = [
        "a": card("a", topics: ["alpha", "beta"], isRich: true),
        "b": card("b", topics: ["alpha"]),
        "c": card("c"),
    ]

    private func menu(
        _ id: String, selected: Set<String> = [], activeTag: String? = nil, userTags: [String] = ["alpha", "beta", "gamma"],
        opensBeside: Bool = true, canSelect: Bool = true, canAddTag: Bool = true
    ) -> CardMenu {
        CardMenu(
            for: cards[id]!, selected: selected, byID: cards, activeTag: activeTag, userTags: userTags,
            opensBeside: opensBeside, canSelect: canSelect, canAddTag: canAddTag
        )
    }

    private func titles(_ menu: CardMenu) -> [[String]] {
        menu.sections.map { section in
            section.map { element in
                switch element {
                case .item(let item): item.title
                case .submenu(let title, _, _): title
                }
            }
        }
    }

    private func tags(_ menu: CardMenu) -> [CardMenu.Item] {
        for case .submenu(_, _, let sections) in menu.sections.joined() {
            return sections.joined().filter { $0.action != .newTag }
        }
        return []
    }

    @Test func aCardOffersOnlyWhatItHas() {
        #expect(titles(menu("a", activeTag: "alpha")) == [
            ["Open to the Side", "Select"],
            ["Tag", "Copy Image", "Copy Text", "Copy Link", "Unpin", "Remove #alpha"],
            ["Delete"],
        ])
        #expect(titles(menu("c", activeTag: "alpha", opensBeside: false)) == [["Select"], ["Tag", "Copy Text", "Pin"], ["Delete"]])
    }

    @Test func aSelectionOffersOnlyWhatWorksOnAllOfIt() {
        #expect(titles(menu("c", selected: ["b", "c"], activeTag: "alpha")) == [
            ["Deselect"], ["Tag", "Remove #alpha"], ["Delete 2 Items"],
        ])
    }

    @Test func aCardOutsideTheSelectionOrAloneInItStandsForItself() {
        #expect(titles(menu("c", selected: ["a", "b"])) == [["Open to the Side", "Select"], ["Tag", "Copy Text", "Pin"], ["Delete"]])
        #expect(titles(menu("c", selected: ["c"])) == [["Open to the Side", "Deselect"], ["Tag", "Copy Text", "Pin"], ["Delete"]])
    }

    @Test func tagsAreMarkedAcrossTheSelection() {
        let marked = tags(menu("a", selected: ["a", "b"]))
        #expect(marked.map(\.mark) == [.on, .mixed, .off])
        #expect(marked.map(\.action) == [.tag("alpha", add: false), .tag("beta", add: true), .tag("gamma", add: true)])
    }

    @Test func aSourceIsNotOfferedForRemoval() {
        #expect(!titles(menu("a", activeTag: "alpha", userTags: ["beta"])).joined().contains("Remove #alpha"))
    }

    @Test func emptySectionsAreLeftOut() {
        let bare = menu("a", selected: ["a", "b"], userTags: [], canSelect: false, canAddTag: false)
        #expect(titles(bare) == [["Delete 2 Items"]])
    }
}
