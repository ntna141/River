#if os(macOS)
import AppKit
import RiverImages
import Testing
@testable import RiverGrid

@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct GridControllerTests {
    enum Change: String, CaseIterable {
        case append, remove, reorder, edit, replace, search, results, clear, similar, moreSimilar, similarLoading, expand, tag, loading
        case select, selecting, userTags, create, more, resize, scroll
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6]) func everyCellAlwaysLooksLikeANewOne(seed: UInt64) async throws {
        try await fuzz(GridStage(), seed: seed)
    }

    @Test(arguments: [1, 2, 3, 4]) func everyCellInARowAlwaysLooksLikeANewOne(seed: UInt64) async throws {
        try await fuzz(GridStage(.row(GridPresentation.notchRow), size: NSSize(width: 520, height: 200)), seed: seed)
    }

    private func fuzz(_ stage: GridStage, seed: UInt64) async throws {
        defer { stage.close() }
        var dice = Dice(state: seed)
        var next = 200
        stage.content.entries = Sample.cards(0..<60, pins: 3)
        stage.content.showsCreate = true
        stage.content.userTags = Sample.tags
        stage.show()
        try await stage.settle()
        var history: [String] = []
        for _ in 0..<30 {
            let changes = (0..<Int.random(in: 1...4, using: &dice)).map { _ in Change.allCases.randomElement(using: &dice)! }
            history.append(changes.map(\.rawValue).joined(separator: " + "))
            for change in changes {
                make(change, on: stage, next: &next, dice: &dice)
            }
            stage.show()
            try await stage.settle(after: history)
        }
    }

    private func make(_ change: Change, on stage: GridStage, next: inout Int, dice: inout Dice) {
        let count = stage.content.entries.count
        let shown = stage.expected.compactMap { if case .card(let card) = $0 { card.id } else { nil } }
        func fresh(_ most: Int, prefix: String = "card", pins: Int = 0) -> [GridCard] {
            defer { next += most }
            return Sample.cards(next..<next + Int.random(in: 0...most, using: &dice), prefix: prefix, pins: next + pins)
        }
        switch change {
        case .append:
            stage.content.entries += fresh(20)
        case .remove:
            for _ in 0..<min(3, count) { stage.content.entries.remove(at: Int.random(in: 0..<stage.content.entries.count, using: &dice)) }
        case .reorder where count > 1:
            stage.content.entries.swapAt(Int.random(in: 0..<count, using: &dice), Int.random(in: 0..<count, using: &dice))
        case .edit:
            let visible = Set(stage.visibleCards.shuffled(using: &dice).prefix(4))
            for index in stage.content.entries.indices where visible.contains(stage.content.entries[index].id) {
                next += 1
                stage.content.entries[index] = Sample.card(stage.content.entries[index].id, seed: next)
            }
        case .reorder:
            break
        case .replace:
            stage.content.entries = fresh(50, pins: 2)
        case .search:
            stage.content.query = ["river", "note design", "日本", "speech", " a "].randomElement(using: &dice)!
            stage.content.similar = []
            stage.content.isSimilarLoading = true
        case .results:
            stage.content.similar += fresh(12, prefix: "similar")
            stage.content.isSimilarLoading = false
        case .clear:
            stage.content.query = ["", "  "].randomElement(using: &dice)!
        case .similar:
            stage.content.similar = fresh(20, prefix: "similar") + stage.content.entries.prefix(Int.random(in: 0...2, using: &dice))
        case .moreSimilar:
            stage.content.similar += fresh(6, prefix: "similar")
        case .similarLoading:
            stage.content.isSimilarLoading.toggle()
        case .expand:
            stage.content.isMatchesExpanded.toggle()
        case .tag:
            stage.content.tag = Bool.random(using: &dice) ? Sample.tags.randomElement(using: &dice) : nil
        case .loading:
            stage.content.loading = Bool.random(using: &dice) ? Set(shown.prefix(20).shuffled(using: &dice).prefix(3)) : []
        case .select:
            stage.content.selected = Bool.random(using: &dice) ? Set(shown.shuffled(using: &dice).prefix(5)) : []
        case .selecting:
            stage.content.isSelecting.toggle()
        case .userTags:
            stage.content.userTags = Array(Sample.tags.shuffled(using: &dice).prefix(Int.random(in: 0...6, using: &dice)))
        case .create:
            stage.content.showsCreate.toggle()
        case .more:
            stage.content.moreTitle = [nil, "More in River", "See all"].randomElement(using: &dice)!
        case .resize:
            let width: CGFloat = stage.presentation.row == nil ? .random(in: 420...1300, using: &dice) : .random(in: 300...700, using: &dice)
            stage.window.setContentSize(NSSize(width: width.rounded(), height: stage.window.frame.height))
        case .scroll:
            stage.scroll(to: CGFloat.random(in: 0...max(stage.list.frame.height, stage.list.frame.width, 1), using: &dice))
        }
    }

    @Test func aPictureCanBeReplacedInPlace() async throws {
        let stage = GridStage()
        defer { stage.close() }
        func show(_ picture: String) {
            stage.content.entries = (0..<4).map {
                GridCard(
                    id: "\($0)", title: "Picture", excerpt: "", image: "\(picture)-\($0)", isTall: false, tags: [], topics: [],
                    appID: nil, hasLink: false, isSnippet: false, isPinned: false
                )
            }
            stage.show()
        }
        show("before")
        try await stage.settle()
        show("after")
        try await stage.settle()
    }

    @Test func picturesStayWhenANewResultArrives() async throws {
        let stage = GridStage()
        defer { stage.close() }
        func card(_ id: String, image: String?) -> GridCard {
            GridCard(
                id: id, title: "Picture", excerpt: "", image: image, isTall: false, tags: [], topics: [],
                appID: nil, hasLink: false, isSnippet: false, isPinned: false
            )
        }
        stage.content.query = "river"
        stage.content.similar = (0..<30).map { card("\($0)", image: "kept-\($0)") }
        stage.show()
        try await stage.settle()
        ImageCache.clear()
        stage.content.similar.remove(at: 5)
        stage.content.similar.insert(card("new", image: nil), at: 1)
        stage.show()
        #expect(stage.problem() == nil)
    }

    @Test(arguments: [0, 3]) func theHeaderStopsLoadingWhenSimilarResultsArrive(matches: Int) async throws {
        let stage = GridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<matches)
        stage.content.query = "river"
        stage.content.isSimilarLoading = true
        stage.show()
        try await stage.settle(comparingPictures: false)
        let place = IndexPath(item: max(matches, 1), section: 0)
        func header() throws -> SimilarHeader {
            try #require((stage.list.item(at: place) as? SimilarHeaderGridItem)?.hosting?.rootView)
        }
        #expect(try header().isLoading)

        stage.content.similar = Sample.cards(50..<56, prefix: "similar")
        stage.content.isSimilarLoading = false
        stage.show()
        #expect(try !header().isLoading)
        #expect(try header().count == 6)
    }

    @Test func theLayoutFindsEveryCellInARectangle() async throws {
        let stage = GridStage()
        defer { stage.close() }
        var dice = Dice(state: 5)
        stage.content.entries = Sample.cards(0..<150, pins: 3)
        stage.show()
        try await stage.settle()
        for round in 0..<12 {
            if round.isMultiple(of: 3) {
                stage.content.entries.swapAt(1, 5 + round)
                stage.show()
            }
            let layout = stage.list.collectionViewLayout!
            for _ in 0..<40 {
                let area = CGRect(
                    x: .random(in: -50...900, using: &dice), y: .random(in: -500...12_000, using: &dice),
                    width: .random(in: 1...1200, using: &dice), height: .random(in: 1...2000, using: &dice)
                )
                let found = Set(layout.layoutAttributesForElements(in: area).compactMap(\.indexPath?.item))
                let wanted = Set((0..<150).filter { layout.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))!.frame.intersects(area) })
                #expect(found == wanted)
            }
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    @Test func resizingMovesEveryCardToItsNewPlace() async throws {
        let stage = GridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<80)
        stage.show()
        for width in [1100, 680, 420, 1500, 1101] {
            stage.window.setContentSize(NSSize(width: width, height: 780))
            try await stage.settle()
        }
    }

    @Test func aRowShowsEveryCardWhileScrolling() async throws {
        let stage = GridStage(.row(GridPresentation.notchRow), size: NSSize(width: 640, height: 180))
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<20)
        stage.content.moreTitle = "All notes"
        stage.show()
        for offset in stride(from: 0, through: 4600, by: 460) {
            stage.scroll(to: CGFloat(offset))
            try await stage.settle()
        }
    }

    @Test func picturesNearTheScreenLoadEarlyAndFarOnesWait() async throws {
        let stage = GridStage()
        defer { stage.close() }
        stage.show()
        stage.content.entries = (0..<200).map {
            GridCard(
                id: "\($0)", title: "Picture", excerpt: "", image: "near-\($0)", isTall: false, tags: [], topics: [],
                appID: nil, hasLink: false, isSnippet: false, isPinned: false
            )
        }
        stage.show()
        try await stage.settle()
        for _ in 0..<50 where stage.fetched.count < 24 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(stage.fetched.isSuperset(of: (0..<24).map { "near-\($0)" }))
        #expect(stage.fetched.count <= 32)
    }

    @Test func moreCardsAreAskedForNearTheEnd() async throws {
        let stage = GridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<100)
        stage.show()
        try await stage.settle()
        #expect(!stage.calls.contains("load more"))
        stage.scroll(to: .greatestFiniteMagnitude)
        try await Task.sleep(for: .milliseconds(100))
        #expect(stage.calls.contains("load more"))
    }

    @Test func clicksReachTheRightCard() async throws {
        let stage = GridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<30, pins: 2)
        stage.show()
        try await stage.settle()
        let middle = NSPoint(x: 60, y: 60)
        for index in 0..<8 {
            let card = try #require(stage.card(index))
            stage.click(card, at: middle)
            stage.click(card, at: middle, flags: .shift)
            stage.click(card, at: middle, flags: .command)
        }
        #expect(stage.calls == (0..<8).flatMap { ["open card-\($0)", "select card-\($0)", "beside card-\($0)"] })

        stage.calls = []
        let pinned = try #require(stage.card(1))
        stage.click(pinned, at: NSPoint(x: pinned.bounds.width - 5, y: 5))
        #expect(stage.calls == ["pin card-1"])

        stage.calls = []
        stage.content.selected = ["card-3"]
        stage.show()
        stage.click(try #require(stage.card(5)), at: middle)
        #expect(stage.calls == ["select card-5"])
    }

    @Test func tagsArePickedWhereTheyAreDrawn() async throws {
        let stage = GridStage()
        defer { stage.close() }
        stage.content.entries = [
            GridCard(
                id: "tagged", title: "Tags", excerpt: "", image: nil, isTall: false, tags: ["alpha", "beta"], topics: ["alpha", "beta"],
                appID: nil, hasLink: false, isSnippet: false, isPinned: false
            )
        ]
        stage.show()
        try await stage.settle()
        let card = try #require(stage.card(0))
        for x in stride(from: 26, to: 130, by: 8) {
            stage.click(card, at: NSPoint(x: CGFloat(x), y: card.bounds.height - 22))
        }
        let picked = stage.calls.filter { $0.hasPrefix("pick") }
        #expect(picked == picked.sorted() && Set(picked) == ["pick alpha", "pick beta"])
        stage.calls = []
        stage.content.tag = "beta"
        stage.show()
        stage.click(card, at: NSPoint(x: 34, y: card.bounds.height - 22))
        #expect(stage.calls == ["pick beta"])
    }

    @Test func menusActOnOneCardOrTheSelection() async throws {
        let stage = GridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<30)
        stage.content.userTags = ["alpha", "new"]
        stage.show()
        try await stage.settle()
        let card = try #require(stage.card(4))
        for title in ["Open to the Side", "Select", "Copy Text", "Pin", "#new", "Delete"] {
            #expect(stage.choose(title, in: card))
        }
        #expect(stage.calls == ["beside card-4", "select card-4", "text card-4", "pin card-4", "tag [\"card-4\"] new true", "delete card-4"])

        stage.calls = []
        stage.content.selected = ["card-2", "card-4"]
        stage.show()
        #expect(!stage.choose("Copy Text", in: card))
        #expect(stage.choose("#new", in: card))
        #expect(stage.choose("Delete 2 Items", in: card))
        #expect(stage.calls == ["tag [\"card-2\", \"card-4\"] new true", "delete [\"card-2\", \"card-4\"]"])
    }

    @Test func theTagMenuStartsWithANewTag() async throws {
        let stage = GridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<30)
        stage.show()
        try await stage.settle()
        let card = try #require(stage.card(4))
        #expect(stage.tagMenu(of: card) == ["New Tag…"])

        stage.content.userTags = ["alpha", "beta"]
        stage.show()
        #expect(stage.tagMenu(of: card) == ["New Tag…", "", "#alpha", "#beta"])
        #expect(stage.choose("New Tag…", in: card))
        let place = try #require(stage.places.last)
        let shown = card.convert(card.bounds, to: nil)
        #expect(abs(place.minX - shown.minX) < 1)
        #expect(abs(place.minY - (stage.window.contentView!.bounds.height - shown.maxY)) < 1)

        stage.content.selected = ["card-2", "card-4"]
        stage.show()
        #expect(stage.choose("New Tag…", in: card))
        #expect(stage.calls == ["new tag [\"card-4\"]", "new tag [\"card-2\", \"card-4\"]"])
    }

    @Test func aCardThatIsLoadingIgnoresClicks() async throws {
        let stage = GridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<10)
        stage.content.loading = ["card-1"]
        stage.show()
        try await stage.settle(comparingPictures: false)
        let card = try #require(stage.card(1))
        stage.click(card, at: NSPoint(x: 60, y: 60))
        #expect(!stage.choose("Delete", in: card))
        #expect(stage.calls.isEmpty)
    }

    @Test func draggingAPinnedCardReordersThePins() async throws {
        let stage = GridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<60, pins: 3).map {
            GridCard(
                id: $0.id, title: $0.title, excerpt: $0.excerpt, image: nil, isTall: false, tags: [], topics: [],
                appID: nil, hasLink: false, isSnippet: false, isPinned: $0.isPinned
            )
        }
        stage.show()
        try await stage.settle()

        func drag(_ index: Int, by distance: CGFloat, drop: Bool = true) throws {
            let card = try #require(stage.card(index))
            let start = card.convert(NSPoint(x: 100, y: 100), to: nil)
            card.mouseDown(with: stage.event(.leftMouseDown, at: start))
            for step in 1...4 {
                card.mouseDragged(with: stage.event(.leftMouseDragged, at: NSPoint(x: start.x + distance * CGFloat(step) / 4, y: start.y)))
            }
            if drop {
                card.mouseUp(with: stage.event(.leftMouseUp, at: NSPoint(x: start.x + distance, y: start.y)))
            }
        }

        try drag(2, by: -520)
        #expect(stage.calls == ["dragging true", "dragging false", "move card-2 after nothing before card-0"])
        stage.content.entries.insert(stage.content.entries.remove(at: 2), at: 0)
        stage.show()
        try await stage.settle()

        stage.calls = []
        try drag(0, by: 20)
        #expect(stage.calls == ["dragging true", "dragging false"])
        try await stage.settle()

        stage.calls = []
        try drag(5, by: -500)
        #expect(stage.calls.isEmpty)

        try drag(1, by: 260, drop: false)
        stage.content.entries.removeLast(4)
        stage.show()
        #expect(stage.calls == ["dragging true", "dragging false"])
        try await stage.settle()
    }
}
#endif
