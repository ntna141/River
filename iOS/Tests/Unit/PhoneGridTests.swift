import RiverImages
import Testing
import UIKit
@testable import RiverGrid

@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct PhoneGridTests {
    @Test(arguments: [1, 2, 3, 4]) func cardsAlwaysLookLikeNewOnes(seed: UInt64) async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        var dice = Dice(state: seed)
        var next = 200
        stage.content.entries = Sample.cards(0..<60, pins: 3)
        stage.show()
        try await stage.settle()
        var history: [String] = []
        for _ in 0..<25 {
            let count = stage.content.entries.count
            switch Int.random(in: 0..<16, using: &dice) {
            case 0:
                history.append("append")
                stage.content.entries += Sample.cards(next..<next + 20)
                next += 20
            case 1 where count > 8:
                history.append("remove")
                for _ in 0..<3 { stage.content.entries.remove(at: Int.random(in: 0..<stage.content.entries.count, using: &dice)) }
            case 2 where count > 2:
                history.append("reorder")
                stage.content.entries.swapAt(Int.random(in: 0..<count, using: &dice), Int.random(in: 0..<count, using: &dice))
            case 3, 4:
                history.append("edit")
                for index in stage.content.entries.indices.prefix(12) where Bool.random(using: &dice) {
                    next += 1
                    stage.content.entries[index] = Sample.card(stage.content.entries[index].id, seed: next, isPinned: Bool.random(using: &dice))
                }
            case 5:
                history.append("search")
                stage.content.query = ["river", "note design", "日本", "speech"].randomElement(using: &dice)!
                stage.content.similar = Sample.cards(next..<next + Int.random(in: 0...12, using: &dice), prefix: "similar") + stage.content.entries.prefix(1)
                stage.content.entries = Bool.random(using: &dice) ? [] : stage.content.entries
                next += 20
            case 6:
                history.append("stop searching")
                stage.content.query = ""
                stage.content.similar = []
            case 7:
                history.append("expand")
                stage.content.isMatchesExpanded.toggle()
            case 8:
                history.append("tag")
                stage.content.tag = Bool.random(using: &dice) ? Sample.tags.randomElement(using: &dice) : nil
            case 9:
                history.append("select")
                stage.content.selected = Bool.random(using: &dice) ? Set(stage.content.entries.prefix(10).shuffled(using: &dice).prefix(4).map(\.id)) : []
            case 10:
                history.append("columns")
                stage.content.columns = stage.content.columns == 1 ? 2 : 1
            case 11:
                history.append("appearance")
                stage.window.overrideUserInterfaceStyle = stage.window.overrideUserInterfaceStyle == .dark ? .light : .dark
            case 12:
                history.append("width")
                stage.window.frame.size.width = stage.window.frame.width == 402 ? 375 : 402
            case 13:
                history.append("replace")
                stage.content.entries = Sample.cards(next..<next + Int.random(in: 0...50, using: &dice), pins: next + 2)
                stage.content.contextKey = "\(next)"
                next += 50
            default:
                history.append("scroll")
                stage.scroll(to: CGFloat.random(in: 0...max(stage.list.contentSize.height, 1), using: &dice))
            }
            stage.show()
            try await stage.settle(after: history)
        }
    }

    @Test func aCardKeepsOnlyItsLatestPicture() async throws {
        let stage = try PhoneGridStage { .milliseconds($0.hasPrefix("round-3") ? 20 : 120) }
        defer { stage.close() }
        for round in 0..<4 {
            stage.content.entries = [Sample.note("a", image: "round-\(round)")]
            stage.show()
            try await Task.sleep(for: .milliseconds(10))
        }
        try await stage.settle()
        try await Task.sleep(for: .milliseconds(250))
        #expect(stage.problem() == nil)
    }

    @Test func rememberedTextIsNeverStale() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        let changes: [(PhoneGridStage) -> Void] = [
            { $0.window.overrideUserInterfaceStyle = .dark },
            { $0.content.columns = 1 },
            { $0.window.overrideUserInterfaceStyle = .light },
            { $0.window.frame.size.width = 340 },
            { $0.content.columns = 2 },
            { $0.content.query = "river" },
            { $0.content.query = "note" },
            { $0.content.entries = $0.content.entries.enumerated().map { Sample.card($1.id, seed: $0 + 50) } },
        ]
        stage.content.entries = Sample.cards(0..<12)
        stage.show()
        for change in changes {
            try await Task.sleep(for: .milliseconds(60))
            change(stage)
            stage.show()
            try await Task.sleep(for: .milliseconds(60))
            PhoneGridController.releaseMemory()
            try await stage.settle()
            stage.show()
        }
    }

    @Test func everyChangeOfSelectionIsDrawn() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = (0..<6).map { Sample.note("\($0)", isPinned: $0 == 2) }
        stage.show()
        for selected in [["0"], ["0", "1"], ["1", "2"], ["2"], []] as [Set<String>] {
            stage.content.selected = selected
            stage.show()
            try await stage.settle()
        }
    }

    @Test func picturesNearTheScreenLoadEarly() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = (0..<200).map { Sample.note("\($0)", image: "early-\($0)") }
        stage.show()
        func isLoaded(_ index: Int) -> Bool { ImageCache.hasImage(for: "early-\(index)", maxSide: 600) }
        for start in [0, 60] {
            stage.scroll(to: CGFloat(start / 2) * 204)
            try await stage.settle()
            let below = try #require(stage.list.indexPathsForVisibleItems.map(\.item).max()) + 1
            for _ in 0..<60 where !(below..<below + 8).allSatisfy(isLoaded) {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect((below..<below + 8).allSatisfy(isLoaded))
        }
        #expect(!isLoaded(199))
    }

    @Test func freeingMemoryLeavesEveryCardAsItWas() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<60, pins: 3)
        stage.show()
        try await stage.settle()
        ImageCache.clear()
        PhoneGridController.releaseMemory()
        for offset in [1200, 0] as [CGFloat] {
            stage.scroll(to: offset)
            try await stage.settle()
        }
    }

    @Test func theLayoutFindsEveryCellInARectangle() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        var dice = Dice(state: 5)
        stage.content.entries = Sample.cards(0..<150)
        for columns in [1, 2, 3] {
            stage.content.columns = columns
            stage.show()
            let layout = stage.list.collectionViewLayout
            for _ in 0..<60 {
                let area = CGRect(
                    x: .random(in: -50...300, using: &dice), y: .random(in: -500...16_000, using: &dice),
                    width: .random(in: 1...500, using: &dice), height: .random(in: 1...2000, using: &dice)
                )
                let found = Set((layout.layoutAttributesForElements(in: area) ?? []).map(\.indexPath.item))
                let wanted = Set((0..<150).filter { layout.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))!.frame.intersects(area) })
                #expect(found == wanted)
            }
        }
    }

    @Test func tappingOpensSelectsOrPicksATag() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = [Sample.note("a", tags: ["Safari", "alpha"], topics: ["alpha"]), Sample.note("b")]
        stage.show()
        try await stage.settle()
        stage.calls = []
        let card = try #require(stage.cell(0)).cardView
        let tagRow = CGPoint(x: 20, y: card.bounds.height - 20)
        stage.tap(0, at: CGPoint(x: 20, y: 20))
        stage.tap(0, at: tagRow)
        stage.tap(0, at: CGPoint(x: card.bounds.width - 4, y: tagRow.y))
        #expect(stage.calls == ["open a", "pick Safari", "open a"])

        stage.calls = []
        stage.content.selected = ["b"]
        stage.show()
        stage.tap(0, at: CGPoint(x: 20, y: 20))
        stage.tap(0, at: tagRow)
        #expect(stage.calls == ["select a", "select a"])
    }

    @Test func aPressedCardShrinksUnlessATagIsPressed() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = [Sample.note("a", tags: ["alpha"])]
        stage.show()
        try await stage.settle()
        let cell = try #require(stage.cell(0))
        let path = IndexPath(item: 0, section: 0)
        cell.lastTouchPoint = CGPoint(x: 20, y: cell.bounds.height - 20)
        stage.controller.collectionView(stage.list, didHighlightItemAt: path)
        #expect(cell.cardView.transform == .identity)
        cell.lastTouchPoint = CGPoint(x: 20, y: 20)
        stage.controller.collectionView(stage.list, didHighlightItemAt: path)
        #expect(cell.cardView.transform.a < 1 && cell.cardView.alpha < 1)
        stage.controller.collectionView(stage.list, didUnhighlightItemAt: path)
        #expect(cell.cardView.transform == .identity && cell.cardView.alpha == 1)
    }

    @Test func theMenuOffersWhatTheCardAllows() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.userTags = ["alpha", "beta"]
        stage.content.tag = "alpha"
        stage.content.entries = [Sample.note("a", tags: ["alpha"], image: "picture", hasLink: true, isPinned: true), Sample.note("b")]
        stage.show()
        try await stage.settle()
        stage.calls = []
        func titles(_ menu: UIMenu?) -> [String] {
            (menu?.children ?? []).flatMap { child in (child as? UIMenu).map { [$0.title] + titles($0) } ?? [child.title] }
        }
        #expect(titles(stage.menu(for: 0)) == [
            "", "Select", "", "Tag", "", "New Tag…", "", "#alpha", "#beta", "Copy Image", "Copy Text", "Copy Link", "Unpin", "Remove #alpha",
            "", "Delete",
        ])
        #expect(titles(stage.menu(for: 1)) == [
            "", "Select", "", "Tag", "", "New Tag…", "", "#alpha", "#beta", "Copy Text", "Pin", "", "Delete",
        ])
        func state(_ title: String) -> UIMenuElement.State? { stage.menuAction(title, for: 0)?.state }
        #expect([state("#alpha"), state("#beta")] == [.on, .off])

        for title in ["New Tag…", "#alpha", "#beta", "Copy Image", "Copy Text", "Copy Link", "Unpin", "Remove #alpha", "Select", "Delete"] {
            #expect(stage.choose(title, for: 0))
        }
        #expect(stage.calls == [
            "new tag a", "tag a alpha false", "tag a beta true", "image a", "text a", "link a", "pin a", "tag a alpha false", "select a", "delete a",
        ])
        stage.content.selected = ["a"]
        stage.show()
        #expect(titles(stage.menu(for: 0)).contains("Deselect"))

        stage.content.selected = ["a", "b"]
        stage.show()
        #expect(titles(stage.menu(for: 0)) == [
            "", "Deselect", "", "Tag", "", "New Tag…", "", "#alpha", "#beta", "Remove #alpha", "", "Delete 2 Items",
        ])
        #expect([state("#alpha"), state("#beta")] == [.mixed, .off])
        stage.calls = []
        #expect(stage.choose("#alpha", for: 0))
        #expect(stage.calls == ["tag a alpha true"])
    }

    @Test func swipingACardRevealsDeleteAndClosesTheOthers() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.columns = 1
        stage.content.entries = (0..<4).map { Sample.note("\($0)") }
        stage.show()
        try await stage.settle()
        stage.calls = []
        func isOpen(_ index: Int) -> Bool { stage.cell(index)?.deleteButton.isHidden == false }

        #expect(stage.swipe(0, by: -60) && isOpen(0))
        #expect(stage.swipe(1, by: -60) && isOpen(1) && !isOpen(0))
        #expect(stage.menu(for: 1) == nil)
        stage.tap(2, at: CGPoint(x: 20, y: 20))
        #expect(!isOpen(1) && stage.calls.isEmpty)

        stage.swipe(0, by: -20)
        #expect(!isOpen(0))
        stage.swipe(0, by: -300, end: .cancelled)
        #expect(!isOpen(0) && stage.calls.isEmpty)
        #expect(!stage.swipe(0, by: 60, speed: 100))

        stage.swipe(0, by: -60)
        stage.cell(0)?.deleteButton.sendActions(for: .touchUpInside)
        #expect(stage.calls == ["delete 0"])
        stage.calls = []
        stage.swipe(3, by: -300)
        for _ in 0..<60 where stage.calls.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(stage.calls == ["delete 3"])
    }

    @Test func onlyAListOutsideSelectionCanSwipeToDelete() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = (0..<4).map { Sample.note("\($0)") }
        stage.show()
        try await stage.settle()
        #expect(!stage.swipe(0, by: -60))
        stage.content.columns = 1
        stage.show()
        #expect(stage.swipe(0, by: -60))
        stage.content.selected = ["1"]
        stage.show()
        #expect(stage.cell(0)?.deleteButton.isHidden == true && !stage.swipe(0, by: -60))
    }

    @Test func swipingLongTagsScrollsThemInstead() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        let tags = (0..<14).map { "topic\($0)" }
        stage.content.columns = 1
        stage.content.entries = [Sample.note("a", tags: tags)]
        stage.show()
        try await stage.settle()
        let cell = try #require(stage.cell(0))
        let row = CGPoint(x: 30, y: cell.bounds.height - 20)
        #expect(cell.cardView.tagHit(at: row) == "topic0")
        #expect(!stage.swipe(0, by: -60, at: row.y))
        let place = cell.cardView.convert(row, to: nil)
        func dragTags(_ travel: CGPoint) -> Bool {
            stage.drag(cell.cardView.tagScrollGesture, from: place, by: travel) { cell.cardView.handleTagPan($0) }
        }
        #expect(dragTags(CGPoint(x: -200, y: 0)))
        #expect(cell.cardView.tagHit(at: row) != "topic0")
        #expect(dragTags(CGPoint(x: 900, y: 0)))
        #expect(cell.cardView.tagHit(at: row) == "topic0")
        #expect(!dragTags(CGPoint(x: -20, y: 90)))
    }

    @Test func swipingTheGridSidewaysIsReportedOnlyInAGrid() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<10)
        stage.show()
        stage.calls = []
        func swipe(_ travel: CGPoint) -> Bool {
            stage.drag(stage.controller.horizontalSwipe, from: CGPoint(x: 200, y: 400), by: travel) { stage.controller.handleHorizontalSwipeGesture($0) }
        }
        #expect(swipe(CGPoint(x: 120, y: 8)) && stage.calls == ["swiped 120.0 8.0"])
        #expect(!swipe(CGPoint(x: 60, y: 80)))
        stage.content.selected = ["card-1"]
        stage.show()
        #expect(!swipe(CGPoint(x: 120, y: 8)))
        stage.content.selected = []
        stage.content.columns = 1
        stage.show()
        #expect(!swipe(CGPoint(x: 120, y: 8)))
    }

    @Test func scrollingHidesTheHeaderAndComingBackShowsIt() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<200)
        stage.show()
        stage.calls = []
        for offset in [10, 30, 60, 100] as [CGFloat] { stage.scroll(to: offset) }
        #expect(stage.calls == ["header hidden true"])
        for offset in [95, 90, 80] as [CGFloat] { stage.scroll(to: offset) }
        #expect(stage.calls == ["header hidden true", "header hidden false"])
        stage.scroll(to: 200)
        stage.scroll(to: 0)
        #expect(stage.calls.suffix(2) == ["header hidden true", "header hidden false"])

        stage.calls = []
        stage.content.canHideHeader = false
        stage.show()
        stage.scroll(to: 300)
        #expect(stage.calls.isEmpty)
    }

    @Test func draggingAndPullingAreReported() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<100)
        stage.show()
        stage.calls = []
        stage.controller.scrollViewWillBeginDragging(stage.list)
        stage.list.contentOffset.y = stage.top - 40
        stage.list.contentOffset.y = stage.top
        stage.controller.scrollViewDidEndDragging(stage.list, willDecelerate: true)
        stage.controller.scrollViewDidEndDecelerating(stage.list)
        #expect(stage.calls == ["scrolling true", "dragging true", "pulled -40.0", "pulled 0.0", "dragging false", "scrolling false"])
        stage.controller.scrollViewWillBeginDragging(stage.list)
        stage.calls = []
        stage.controller.viewWillDisappear(false)
        #expect(stage.calls == ["scrolling false"])
    }

    @Test func nearingTheEndAsksForMoreOncePerLength() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<100)
        stage.show()
        func asked() -> Int { stage.calls.filter { $0 == "load more" }.count }
        #expect(asked() == 0)
        stage.scroll(to: .greatestFiniteMagnitude)
        stage.scroll(to: 0)
        stage.scroll(to: .greatestFiniteMagnitude)
        #expect(asked() == 1)
        stage.content.entries += Sample.cards(100..<200)
        stage.show()
        #expect(asked() == 1)
        stage.scroll(to: .greatestFiniteMagnitude)
        #expect(asked() == 2)

        stage.content.query = "river"
        stage.content.contextKey = "river"
        stage.show()
        #expect(asked() == 2)
        stage.content.query = ""
        stage.content.contextKey = ""
        stage.show()
        stage.scroll(to: .greatestFiniteMagnitude)
        #expect(asked() == 3)
    }

    @Test func thePlaceIsKeptUntilTheContextChanges() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = Sample.cards(0..<100)
        stage.show()
        stage.content.topInset = 150
        stage.show()
        #expect(stage.list.contentOffset.y == stage.top)

        stage.scroll(to: 1000)
        let place = stage.list.contentOffset.y
        stage.content.entries += Sample.cards(100..<120)
        stage.show()
        stage.content.topInset = 90
        stage.show()
        #expect(stage.list.contentOffset.y == place)

        stage.content.contextKey = "another"
        stage.show()
        #expect(stage.list.contentOffset.y == stage.top)
        stage.scroll(to: 1000)
        stage.content.columns = 1
        stage.show()
        #expect(stage.list.contentOffset.y == stage.top)
    }

    @Test func theHeaderStopsLoadingWhenSimilarResultsArrive() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = (0..<3).map { Sample.note("\($0)") }
        stage.content.query = "title"
        stage.content.isSimilarLoading = true
        stage.show()
        try await stage.settle()
        let header = try #require(stage.list.cellForItem(at: IndexPath(item: 3, section: 0)) as? SimilarHeaderCell)
        #expect(header.spinner.isAnimating)

        stage.content.similar = [Sample.note("similar")]
        stage.content.isSimilarLoading = false
        stage.show()
        #expect(!header.spinner.isAnimating)
    }

    @Test func theHeaderTogglesTheMatches() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = (0..<9).map { Sample.note("\($0)") }
        stage.content.query = "title"
        stage.show()
        try await stage.settle()
        stage.calls = []
        let header = try #require(stage.list.cellForItem(at: IndexPath(item: 4, section: 0)) as? SimilarHeaderCell)
        header.toggleButton.sendActions(for: .touchUpInside)
        #expect(stage.calls == ["matches"])
    }
}
