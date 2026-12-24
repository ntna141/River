import CoreGraphics
import Testing
@testable import RiverPanes

struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

struct Page: Identifiable {
    struct ID: RawRepresentable, Hashable, Sendable {
        let rawValue: String
    }

    let id: ID

    init(_ name: String) {
        id = ID(rawValue: name)
    }
}

extension PaneState<Page> {
    var names: [String] {
        panes.map { $0.side?.id.rawValue ?? "home" }
    }

    func id(_ name: String) -> PaneID {
        panes[names.firstIndex(of: name)!].id
    }

    mutating func measure(in total: CGFloat) {
        for (pane, width) in zip(panes, PaneWidths.share(total, wanted: panes.map(\.width))) {
            _ = measure(pane.id, width)
        }
    }

    static func showing(_ sides: String..., total: CGFloat = 1500) -> PaneState {
        var state = PaneState(sideLimit: 2)
        for side in sides {
            state.place(Page(side))
        }
        state.measure(in: total)
        return state
    }
}

@Suite struct PaneStateTests {
    @Test func panesAlwaysMakeSense() {
        for seed in 1...600 as ClosedRange<UInt64> {
            var dice = Dice(state: seed)
            var state = PaneState<Page>(sideLimit: 2)
            var settling: Int?
            var history: [String] = []
            for _ in 0..<60 {
                let pane = state.panes.randomElement(using: &dice)!.id
                let distance = CGFloat.random(in: -1800...1800, using: &dice).rounded()
                switch Int.random(in: 0..<15, using: &dice) {
                case 0, 1, 2:
                    let name = ["a", "b", "c", "d"].randomElement(using: &dice)!
                    history.append("place \(name)")
                    state.place(Page(name), homeEdge: PaneEdge.allCases.randomElement(using: &dice)!)
                    #expect(state.contains(Page.ID(rawValue: name)))
                case 3:
                    history.append("close")
                    _ = state.close(pane)
                case 4:
                    history.append("show home")
                    state.showHome(replacingOnlySide: Bool.random(using: &dice), homeEdge: PaneEdge.allCases.randomElement(using: &dice)!)
                    #expect(state.hasHome && state.isHomeKey)
                case 5:
                    history.append("remove")
                    _ = state.remove([Page.ID(rawValue: "a"), Page.ID(rawValue: "c")])
                    #expect(!state.names.contains("a") && !state.names.contains("c"))
                case 6:
                    history.append("focus")
                    _ = state.focus(pane)
                    #expect(state.isKey(pane))
                case 7:
                    history.append("resize")
                    state.resize(pane, to: Bool.random(using: &dice) ? CGFloat.random(in: 456...1200, using: &dice).rounded() : nil)
                case 8, 9:
                    history.append("drag")
                    if state.beginDrag(pane, translation: distance) != nil {
                        _ = state.moveDrag(pane, translation: -distance / 2)
                    }
                case 10:
                    history.append("drop")
                    settling = state.drag.liftedID.flatMap { state.endDrag($0) } ?? settling
                case 11:
                    history.append("return")
                    settling = state.returnDrag() ?? settling
                case 12:
                    history.append("settled")
                    if let count = settling { _ = state.finishSettling(count) }
                case 13:
                    history.append("move home")
                    let edge = PaneEdge.allCases.randomElement(using: &dice)!
                    let ids = Set(state.panes.map(\.id))
                    _ = state.moveHome(to: edge)
                    #expect(Set(state.panes.map(\.id)) == ids)
                    #expect(!state.hasHome || (edge == .leading ? state.panes.first : state.panes.last)!.isHome)
                default:
                    history.append("measure")
                    state.measure(in: CGFloat.random(in: 1000...2400, using: &dice).rounded())
                }
                _ = state.stopDraggingIfPanesChanged()
                let sides = state.panes.compactMap(\.side?.id)
                let isSound = !state.panes.isEmpty && sides.count <= 2 && Set(sides).count == sides.count
                    && state.panes.count - sides.count <= 1 && state.panes.contains { $0.id == state.keyPane }
                    && (state.isSplit || state.panes[0].width == nil)
                    && Set(state.drag.order ?? state.panes.map(\.id)) == Set(state.panes.map(\.id))
                    && state.shownPanes.map(\.id) == (state.drag.order ?? state.panes.map(\.id))
                guard isSound else {
                    Issue.record("seed \(seed): \(state.names) after \(history.suffix(8))")
                    return
                }
            }
        }
    }

    @Test func droppedPanesLandWhereTheyWereShown() {
        var dice = Dice(state: 7)
        var moves = 0
        for _ in 0..<500 {
            var state = PaneState<Page>.showing("a", "b", total: 1701)
            if Bool.random(using: &dice) {
                state.resize(state.panes[2].id, to: CGFloat.random(in: 456...780, using: &dice).rounded())
                state.measure(in: 1701)
            }
            let before = state.names
            let pane = state.panes.randomElement(using: &dice)!.id
            let begun = state.beginDrag(pane, translation: CGFloat.random(in: -2000...2000, using: &dice))
            #expect(begun != nil)
            _ = state.moveDrag(pane, translation: CGFloat.random(in: -2000...2000, using: &dice))
            let count = state.endDrag(pane)!
            var shown: [PaneID: CGFloat] = [:]
            var x: CGFloat = 0
            for (index, one) in state.shownPanes.enumerated() {
                shown[one.id] = x + state.drag.offset(at: index)!
                x += one.shownWidth
            }
            let isSettled = state.finishSettling(count)
            #expect(isSettled && state.drag == .idle)
            moves += state.names == before ? 0 : 1
            #expect(PaneWidths.share(1701, wanted: state.panes.map(\.width)) == state.panes.map(\.shownWidth))
            x = 0
            for one in state.panes {
                #expect(shown[one.id] == x)
                x += one.shownWidth
            }
        }
        #expect(moves > 100)
    }

    @Test func aDraggedPaneStaysInsideTheWindow() {
        var state = PaneState<Page>.showing("a", "b")
        let begun = state.beginDrag(state.id("a"), translation: -9000)
        #expect(begun == PaneDrag.Move(travel: -500, changesPlace: true))
        #expect(state.drag.offset(at: 0) == 500 && state.drag.offset(at: 1) == nil && state.drag.offset(at: 2) == 0)
        let moved = state.moveDrag(state.id("a"), translation: 9000)
        #expect(moved == PaneDrag.Move(travel: 500, changesPlace: true))
        #expect(state.drag.offset(at: 0) == 0 && state.drag.offset(at: 1) == nil && state.drag.offset(at: 2) == -500)
    }

    @Test func aReturnedDragChangesNothing() {
        var state = PaneState<Page>.showing("a", "b")
        let begun = state.beginDrag(state.id("b"), translation: -900)
        let another = state.beginDrag(state.id("a"), translation: 20)
        #expect(begun != nil && another == nil)
        let count = state.returnDrag()!
        #expect((0..<3).allSatisfy { state.drag.offset(at: $0) == 0 })
        let isSettled = state.finishSettling(count)
        #expect(isSettled && state.names == ["home", "a", "b"])
    }

    @Test func aStoppedDropDoesNotFinishTheNextOne() {
        var state = PaneState<Page>.showing("a", "b")
        _ = state.beginDrag(state.id("b"), translation: -900)
        let stopped = state.endDrag(state.id("b"))!
        state.stopDragging()
        let isStoppedSettled = state.finishSettling(stopped)
        #expect(!isStoppedSettled && state.names == ["home", "a", "b"])
        _ = state.beginDrag(state.id("a"), translation: 900)
        let next = state.endDrag(state.id("a"))!
        let isStaleSettled = state.finishSettling(stopped)
        let isNextSettled = state.finishSettling(next)
        #expect(!isStaleSettled && isNextSettled && state.names == ["home", "b", "a"])
    }

    @Test func oneTooManyReplacesTheLastPaneNotInUse() {
        var state = PaneState<Page>.showing("a", "b")
        state.place(Page("c"))
        #expect(state.names == ["home", "b", "c"] && state.isKey(state.id("c")))
        _ = state.focus(.home)
        state.place(Page("d"))
        #expect(state.names == ["home", "b", "d"])
    }

    @Test func placingAnOpenPageFocusesItAgain() {
        var state = PaneState<Page>.showing("a", "b")
        let pane = state.id("a")
        state.place(Page("a"))
        #expect(state.names == ["home", "a", "b"] && state.keyPane == pane && state.panes[1].focusCount == 1)
        let isChanged = state.focus(pane)
        let isFound = state.focus(side: Page.ID(rawValue: "a"))
        let isMissingFound = state.focus(side: Page.ID(rawValue: "z"))
        #expect(!isChanged && isFound && !isMissingFound && state.panes[1].focusCount == 2)
    }

    @Test func homeClosesAndComesBack() {
        var state = PaneState<Page>.showing("a", "b")
        let isHomeClosed = state.close(.home)
        #expect(isHomeClosed && state.names == ["a", "b"] && !state.isHomeKey)
        let isSideClosed = state.close(state.id("b"))
        let isLastClosed = state.close(state.id("a"))
        #expect(isSideClosed && !isLastClosed && state.names == ["a"])
        var replaced = state
        state.showHome(replacingOnlySide: false)
        replaced.showHome(replacingOnlySide: true)
        #expect(state.names == ["home", "a"] && replaced.names == ["home"] && state.isHomeKey && replaced.isHomeKey)
        #expect(replaced.homeWidth == 500)
    }

    @Test func theLibraryOpensOnTheChosenSide() {
        var state = PaneState<Page>(sideLimit: 2)
        state.place(Page("a"), homeEdge: .trailing)
        #expect(state.names == ["a", "home"])
        state.place(Page("b"), homeEdge: .trailing)
        #expect(state.names == ["a", "b", "home"])
        _ = state.close(.home)
        state.showHome(replacingOnlySide: false, homeEdge: .trailing)
        #expect(state.names == ["a", "b", "home"])
        _ = state.close(state.id("b"))
        state.place(Page("b"), homeEdge: .leading)
        #expect(state.names == ["a", "b", "home"])
    }

    @Test func movingTheLibraryKeepsTheWidths() {
        var state = PaneState<Page>.showing("a")
        state.resize(state.id("a"), to: 900)
        state.measure(in: 1500)
        #expect(state.moveHome(to: .trailing) && !state.moveHome(to: .trailing))
        state.measure(in: 1500)
        #expect(state.names == ["a", "home"] && state.panes.map(\.shownWidth) == [900, 600])
    }

    @Test func aDividerTakesOnlyFromTheNeighbour() {
        var state = PaneState<Page>.showing("a", "b", total: 1800)
        #expect(state.maxWidth(of: state.id("b")) == 744)
        state.resize(state.id("b"), to: 700)
        state.measure(in: 1800)
        #expect(state.panes.map(\.shownWidth) == [600, 500, 700])
        state.resize(state.id("a"), to: 456)
        state.measure(in: 1800)
        #expect(state.panes.map(\.shownWidth) == [644, 456, 700])
        state.resize(state.id("a"), to: nil)
        state.measure(in: 1800)
        #expect(state.panes.map(\.shownWidth) == [600, 600, 600])
    }

    @Test func widthsFillTheWindow() {
        var dice = Dice(state: 3)
        for _ in 0..<500 {
            let wanted = (0..<Int.random(in: 1...3, using: &dice)).map { _ in
                Bool.random(using: &dice) ? CGFloat.random(in: 100...1500, using: &dice) : nil
            }
            let least = PaneWidths.least * CGFloat(wanted.count)
            let total = CGFloat.random(in: least...3000, using: &dice).rounded()
            let widths = PaneWidths.share(total, wanted: wanted)
            #expect(widths.reduce(0, +) == total && widths.allSatisfy { $0 >= PaneWidths.least })
        }
    }
}

@Suite struct PaneLayoutTests {
    private func restored(_ tokens: [String], _ widths: [Double], missing: Set<String> = []) -> PaneState<Page> {
        var state = PaneState<Page>(sideLimit: 2)
        _ = state.restore(PaneLayout(tokens: tokens, widths: widths)) { missing.contains($0.rawValue) ? nil : Page($0.rawValue) }
        return state
    }

    @Test func theSavedFormatDoesNotChange() {
        var state = PaneState<Page>.showing("a", "b", total: 1800)
        #expect(state.layout.tokens == ["library", "a", "b"] && state.layout.widths == [0, 0, 0])
        state.resize(state.id("b"), to: 700)
        #expect(state.layout.tokens == ["library", "a", "b"] && state.layout.widths == [0, 500, 700])
        state.closeSides()
        #expect(state.layout.tokens.isEmpty && state.layout.widths.isEmpty)
    }

    @Test func aSavedLayoutComesBack() {
        let state = restored(["a", "library", "b"], [0, 612, 700])
        #expect(state.names == ["a", "home", "b"] && state.panes.map(\.width) == [nil, 612, 700])
        #expect(state.layout == PaneLayout(tokens: ["a", "library", "b"], widths: [0, 612, 700]))
        #expect(state.keyPane == .home)
        #expect(restored(["a", "b"], [0, 500]).names == ["a", "b"])
    }

    @Test func aDamagedOrOutdatedLayoutStillOpens() {
        #expect(restored([], []).names == ["home"])
        #expect(restored(["library"], [600]).names == ["home"])
        #expect(restored(["library", "a", "b"], []).panes.allSatisfy { $0.width == nil })
        #expect(restored(["library", "a", "b"], [0, -5, 600]).panes.map(\.width) == [nil, nil, 600])
        #expect(restored(["library", "a", "b"], [0, 500, 600], missing: ["a"]).names == ["home", "b"])
        #expect(restored(["library", "a"], [0, 500], missing: ["a"]).names == ["home"])
        #expect(restored(["a", "b"], [0, 500], missing: ["b"]).names == ["home", "a"])
        #expect(restored(["library", "library", "a"], [0, 0, 0]).names == ["home", "a"])
        #expect(restored(["a", "b", "c", "library"], [0, 0, 0, 0]).names == ["a", "b"])
    }

    @Test func aLayoutIsRestoredOnlyIntoAFreshWindow() {
        var state = PaneState<Page>.showing("z")
        let layout = PaneLayout(tokens: ["library", "a"], widths: [0, 0])
        #expect(state.sides(in: layout).isEmpty)
        let isRestored = state.restore(layout) { Page($0.rawValue) }
        #expect(!isRestored && state.names == ["home", "z"])
        #expect(PaneState<Page>(sideLimit: 2).sides(in: PaneLayout(tokens: ["library", "a", "b", "c"], widths: [])).map(\.rawValue) == ["a", "b"])
    }
}
