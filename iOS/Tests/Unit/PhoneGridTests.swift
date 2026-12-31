import RiverImages
import Testing
import UIKit
@testable import RiverGrid

@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct PhoneGridTests {
    enum Change: String, CaseIterable {
        case append, remove, reorder, edit, replace, search, results, clear, similar, moreSimilar, similarLoading, expand, tag
        case select, userTags, columns, appearance, width, insets, scroll
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6]) func everyCellAlwaysLooksLikeANewOne(seed: UInt64) async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        var dice = Dice(state: seed)
        var next = 200
        stage.content.entries = Sample.cards(0..<60, pins: 3)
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

    private func make(_ change: Change, on stage: PhoneGridStage, next: inout Int, dice: inout Dice) {
        let count = stage.content.entries.count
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
        case .reorder:
            break
        case .edit:
            for index in stage.content.entries.indices.prefix(12) where Bool.random(using: &dice) {
                next += 1
                stage.content.entries[index] = Sample.card(stage.content.entries[index].id, seed: next, isPinned: Bool.random(using: &dice))
            }
        case .replace:
            stage.content.entries = fresh(50, pins: 2)
            stage.content.contextKey = "\(next)"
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
            stage.content.similar = fresh(12, prefix: "similar") + stage.content.entries.prefix(Int.random(in: 0...2, using: &dice))
        case .moreSimilar:
            stage.content.similar += fresh(6, prefix: "similar")
        case .similarLoading:
            stage.content.isSimilarLoading.toggle()
        case .expand:
            stage.content.isMatchesExpanded.toggle()
        case .tag:
            stage.content.tag = Bool.random(using: &dice) ? Sample.tags.randomElement(using: &dice) : nil
        case .select:
            stage.content.selected = Bool.random(using: &dice) ? Set(stage.content.entries.prefix(10).shuffled(using: &dice).prefix(4).map(\.id)) : []
        case .userTags:
            stage.content.userTags = Array(Sample.tags.shuffled(using: &dice).prefix(Int.random(in: 0...6, using: &dice)))
        case .columns:
            stage.content.columns = [1, 2, 2, 3].randomElement(using: &dice)!
        case .appearance:
            stage.window.overrideUserInterfaceStyle = stage.window.overrideUserInterfaceStyle == .dark ? .light : .dark
        case .width:
            stage.window.frame.size.width = [340, 375, 402].randomElement(using: &dice)!
        case .insets:
            stage.content.topInset = [60, 94, 150].randomElement(using: &dice)!
            stage.content.bottomInset = [0, 68, 120].randomElement(using: &dice)!
        case .scroll:
            stage.scroll(to: CGFloat.random(in: 0...max(stage.list.contentSize.height, 1), using: &dice))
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
            for _ in 0..<500 where !(below..<below + 8).allSatisfy(isLoaded) {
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
        for _ in 0..<500 where stage.calls.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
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

    @Test func draggingSidewaysWhileSelectingTicksEveryCardOnTheWay() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = (0..<40).map { Sample.note("\($0)") }
        stage.show()
        let path = [stage.center(0), stage.center(1), stage.center(4), stage.center(2)]
        #expect(!stage.dragSelection(through: path))

        stage.content.selected = ["0"]
        stage.show()
        var steps: [Set<String>] = []
        #expect(stage.dragSelection(through: path) { _ in steps.append(stage.content.selected) })
        #expect(steps == [["0", "1"], ["0", "1", "2", "3", "4"], ["0", "1", "2"]])
        #expect(stage.dragSelection(through: [stage.center(2), stage.center(1)]))
        #expect(stage.content.selected == ["0"])
        try await stage.settle()
    }

    @Test func aDragFollowsWhatIsSeenAroundTallCards() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = (0..<8).map { index in
            GridCard(
                id: "\(index)", title: "Title", excerpt: "Words", image: index == 1 ? "tall" : nil, isTall: index == 1, tags: [], topics: [],
                appID: nil, hasLink: false, isSnippet: false, isPinned: false
            )
        }
        stage.content.selected = ["7"]
        stage.show()
        let tall = stage.center(1)
        #expect(stage.dragSelection(through: [stage.center(0), CGPoint(x: tall.x, y: tall.y + 60)]))
        #expect(stage.content.selected == ["0", "1", "7"])
        #expect(stage.dragSelection(through: [stage.center(3), stage.center(2)]))
        #expect(stage.content.selected == ["0", "1", "2", "3", "7"])
    }

    @Test func holdingADragAtTheEdgeScrollsAndKeepsTicking() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = (0..<60).map { Sample.note("\($0)") }
        stage.content.selected = ["0"]
        stage.show()
        stage.calls = []
        let start = stage.center(0)
        let bottom = CGPoint(x: start.x, y: stage.list.bounds.height - stage.list.adjustedContentInset.bottom - 5)
        let dragged = stage.dragSelection(through: [start, bottom]) { _ in
            let before = stage.content.selected.count
            for _ in 0..<60 { stage.controller.scrollDragSelection(for: 1.0 / 60) }
            #expect(stage.list.contentOffset.y > stage.top + 800)
            #expect(stage.content.selected.count >= before + 8)
            for _ in 0..<1200 { stage.controller.scrollDragSelection(for: 1.0 / 60) }
            #expect(stage.content.selected.count == 59)
        }
        #expect(dragged)
        #expect(stage.calls.first == "scrolling true" && stage.calls.last == "scrolling false")
        let offset = stage.list.contentOffset.y
        stage.controller.scrollDragSelection(for: 1)
        #expect(stage.list.contentOffset.y == offset)
    }

    @Test func aDragEndsWhenItsCardsGoAway() async throws {
        let stage = try PhoneGridStage()
        defer { stage.close() }
        stage.content.entries = (0..<20).map { Sample.note("\($0)") }
        stage.content.selected = ["0"]
        stage.show()
        #expect(stage.dragSelection(through: [stage.center(0), stage.center(1), stage.center(3)]) { step in
            guard step == 1 else { return }
            stage.content.entries += [Sample.note("new")]
            stage.show()
        })
        #expect(stage.content.selected == ["0", "1", "2", "3"])
        #expect(stage.dragSelection(through: [stage.center(4), stage.center(5), stage.center(7)]) { step in
            guard step == 1 else { return }
            stage.content.entries.removeFirst()
            stage.content.selected.remove("0")
            stage.show()
        })
        #expect(stage.content.selected == ["1", "2", "3", "4", "5"])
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
