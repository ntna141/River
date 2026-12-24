#if os(macOS)
import AppKit
import Testing
@testable import RiverPanes

@MainActor @Suite(.serialized, .timeLimit(.minutes(2))) struct PaneStackTests {
    @Test(arguments: [1, 2, 3]) func theWindowAlwaysShowsTheState(seed: UInt64) async throws {
        let stage = try await PaneStage()
        defer { stage.close() }
        var dice = Dice(state: seed)
        for _ in 0..<25 {
            let count = stage.state.panes.count
            let place = Int.random(in: 0..<count, using: &dice)
            let distance = CGFloat.random(in: -1200...1200, using: &dice).rounded()
            switch Int.random(in: 0..<10, using: &dice) {
            case 0, 1, 2:
                stage.panes.place(Page(["a", "b", "c"].randomElement(using: &dice)!))
            case 3:
                stage.panes.close(stage.panes.ids[place])
            case 4:
                stage.panes.showHome(replacingOnlySide: Bool.random(using: &dice))
            case 5:
                stage.window.setContentSize(NSSize(width: [1400, 1500, 1800].randomElement(using: &dice)!, height: 400))
            case 6 where count > 1:
                stage.drag(stage.handles(SplitHandle.Grip.self)[Int.random(in: 0..<count - 1, using: &dice)], by: distance / 4)
            case 7 where count > 1:
                stage.drag(stage.handles(PaneDragHandle.Grip.self)[place], by: 3, distance / 3, distance)
                stage.panes.place(Page("d"))
            case 8 where count > 1, 9 where count > 1:
                stage.drag(stage.handles(PaneDragHandle.Grip.self)[place], by: 3, distance / 3, distance)
            default:
                stage.panes.remove([Page.ID(rawValue: "b")])
            }
            stage.drop()
            try await stage.rest()
        }
    }

    @Test func draggingAHandleReordersThePanes() async throws {
        let stage = try await PaneStage()
        defer { stage.close() }
        stage.panes.place(Page("a"))
        stage.panes.place(Page("b"))
        try await stage.rest()
        let handle = stage.handles(PaneDragHandle.Grip.self)[0]
        let seen = try await stage.positions(of: "b") { stage.drag(handle, by: 2, 309, 926) }
        #expect(stage.frames.mapValues(\.minX) == ["home": 926, "a": 0, "b": 500])
        #expect(seen.count > 3)
        #expect(stage.state.names == ["home", "a", "b"])
        stage.drop()
        try await stage.rest()
        #expect(stage.state.names == ["a", "b", "home"])
    }

    @Test func aGripInsideAnOpenPageMovesItsPane() async throws {
        let stage = try await PaneStage(hasPage: true)
        defer { stage.close() }
        stage.panes.place(Page("a"))
        try await stage.wait { stage.handles(PaneDragHandle.Grip.self).count == 3 }
        try await stage.wait { stage.frames["home"]?.width == 750 && stage.frames["a"]?.minX == 750 }
        let handle = try #require(stage.handles(PaneDragHandle.Grip.self).first { stage.isInPage($0) })
        stage.drag(handle, by: 2, 309, 700)
        #expect(stage.state.drag.liftedID == .home)
        stage.drop()
        try await stage.wait { stage.state.names == ["a", "home"] }
    }

    @Test func theLibrarySlidesInOnItsSide() async throws {
        let stage = try await PaneStage()
        defer { stage.close() }
        stage.panes.place(Page("a"), homeEdge: .trailing)
        try await stage.rest()
        #expect(stage.frames.mapValues(\.minX) == ["a": 0, "home": 750])
        let seen = try await stage.positions(of: "a") { stage.panes.moveHome(to: .leading) }
        #expect(seen.count > 3)
        try await stage.rest()
        #expect(stage.frames.mapValues(\.minX) == ["a": 750, "home": 0])
    }

    @Test func movingAPaneDoesNotRebuildThePages() async throws {
        let stage = try await PaneStage()
        defer { stage.close() }
        stage.panes.place(Page("a"))
        stage.panes.place(Page("b"))
        try await stage.rest()
        let handle = stage.handles(PaneDragHandle.Grip.self)[0]
        stage.drag(handle, by: 2, 10)
        stage.layOut()
        #expect(stage.frames["home"]?.minX == 10)
        let built = stage.pagesBuilt
        for distance in 11...200 {
            handle.mouseDragged(with: stage.event(250 + CGFloat(distance)))
            stage.layOut()
            #expect(stage.frames["home"]?.minX == CGFloat(distance))
        }
        #expect(stage.pagesBuilt == built)
        let seen = try await stage.positions(of: "home") { stage.drop() }
        #expect(seen.count > 3 && seen.allSatisfy { (0...200).contains($0) })
        try await stage.rest()
        #expect(stage.state.names == ["home", "a", "b"])
    }

    @Test func escapePutsThePaneBack() async throws {
        let stage = try await PaneStage()
        defer { stage.close() }
        stage.panes.place(Page("a"))
        try await stage.rest()
        stage.drag(stage.handles(PaneDragHandle.Grip.self)[1], by: -100, -700)
        stage.pressEscape()
        stage.drop()
        try await stage.rest()
        #expect(stage.state.names == ["home", "a"])
    }

    @Test func closingDuringADragStillSlides() async throws {
        let stage = try await PaneStage()
        defer { stage.close() }
        stage.panes.place(Page("a"))
        stage.panes.place(Page("b"))
        try await stage.rest()
        stage.drag(stage.handles(PaneDragHandle.Grip.self)[1], by: 20, 60)
        let seen = try await stage.positions(of: "b") { stage.panes.close(stage.panes.ids[1]) }
        #expect(seen.count > 3)
        stage.drop()
        try await stage.rest()
        #expect(stage.state.names == ["home", "b"])
    }

    @Test func aSmallMoveOrALockedWindowDoesNotLiftAPane() async throws {
        for canReorder in [true, false] {
            let stage = try await PaneStage(canReorder: canReorder)
            defer { stage.close() }
            stage.panes.place(Page("a"))
            try await stage.rest()
            stage.drag(stage.handles(PaneDragHandle.Grip.self)[0], by: canReorder ? 3 : 700)
            #expect(stage.state.drag == .idle)
            stage.drop()
        }
    }

    @Test func theDividerResizesAndADoubleClickResets() async throws {
        let stage = try await PaneStage()
        defer { stage.close() }
        stage.panes.place(Page("a"))
        try await stage.rest()
        let divider = stage.handles(SplitHandle.Grip.self)[0]
        stage.drag(divider, by: -50, -150)
        #expect(stage.frames["a"]?.width == 750)
        stage.drop()
        try await stage.rest()
        #expect(stage.frames["a"]?.width == 900 && stage.panes.layout.widths == [0, 900])
        stage.drag(stage.handles(SplitHandle.Grip.self)[0], by: -5000)
        try await Task.sleep(for: .milliseconds(50))
        stage.drop()
        try await stage.rest()
        #expect(stage.frames["home"]?.width == PaneWidths.least && stage.panes.layout.widths == [0, 1044])
        stage.handles(SplitHandle.Grip.self)[0].mouseDown(with: stage.event(0, clicks: 2))
        try await stage.rest()
        #expect(stage.frames["a"]?.width == 750 && stage.panes.layout.widths == [0, 0])
    }

    @Test func clickingAPaneFocusesItButItsHandlesDoNot() async throws {
        let stage = try await PaneStage()
        defer { stage.close() }
        stage.panes.place(Page("a"))
        try await stage.rest()
        func click(_ x: CGFloat, _ y: CGFloat) {
            let event = stage.event(x)
            event.place.y = y
            stage.handles(PaneClicks.Watcher.self).forEach { $0.handle(event) }
        }
        #expect(!stage.panes.isHomeKey)
        click(375, 395)
        #expect(!stage.panes.isHomeKey)
        click(300, 200)
        #expect(stage.panes.isHomeKey)
        click(755, 200)
        #expect(stage.panes.isHomeKey)
        click(1000, 200)
        #expect(!stage.panes.isHomeKey)
    }
}
#endif
