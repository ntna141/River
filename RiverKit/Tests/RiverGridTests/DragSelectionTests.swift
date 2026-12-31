import CoreGraphics
import Testing
@testable import RiverGrid

@Suite struct DragSelectionTests {
    private let order = ["a", "b", "c", "d", "e"]

    @Test func draggingFromAnUntickedCardTicksTheRunAndComingBackRestoresIt() {
        let drag = DragSelection(from: "b", selected: ["a", "d"])
        #expect(drag.selection(to: "b", in: order) == ["a", "b", "d"])
        #expect(drag.selection(to: "e", in: order) == ["a", "b", "c", "d", "e"])
        #expect(drag.selection(to: "c", in: order) == ["a", "b", "c", "d"])
        #expect(drag.selection(to: "a", in: order) == ["a", "b", "d"])
    }

    @Test func draggingFromATickedCardUnticksTheRun() {
        let drag = DragSelection(from: "d", selected: ["a", "c", "d"])
        #expect(drag.selection(to: "e", in: order) == ["a", "c"])
        #expect(drag.selection(to: "b", in: order) == ["a"])
        #expect(drag.selection(to: "d", in: order) == ["a", "c"])
    }

    @Test func draggingFromTheOnlyTickedCardKeepsSelecting() {
        let drag = DragSelection(from: "c", selected: ["c"])
        #expect(drag.selection(to: "c", in: order) == ["c"])
        #expect(drag.selection(to: "e", in: order) == ["c", "d", "e"])
    }

    @Test func aCardThatIsGoneEndsNowhere() {
        #expect(DragSelection(from: "gone", selected: ["a"]).selection(to: "a", in: order) == nil)
        #expect(DragSelection(from: "a", selected: ["a"]).selection(to: "gone", in: order) == nil)
    }

    @Test func onlyMovingTowardsAnEdgeScrolls() {
        func speed(_ y: CGFloat, from start: CGFloat) -> CGFloat {
            DragSelection.scrollSpeed(at: y, from: start, top: 100, bottom: 700)
        }
        #expect(speed(400, from: 300) == 0)
        #expect(speed(690, from: 690) == 0 && speed(110, from: 110) == 0)
        #expect(speed(690, from: 400) > speed(650, from: 400) && speed(650, from: 400) > 0)
        #expect(speed(110, from: 400) < speed(150, from: 400) && speed(150, from: 400) < 0)
        #expect(speed(900, from: 400) == speed(700, from: 400))
    }
}
