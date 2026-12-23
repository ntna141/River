import CoreGraphics
import Testing
@testable import RiverGrid

@Suite struct PhoneGridPlacementTests {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 33)
        }
    }

    private func slots(_ count: Int, using dice: inout Dice) -> [PhoneGridPlacement.Slot] {
        (0..<count).map { _ in
            Int.random(in: 0..<8, using: &dice) == 0 ? .full(height: PhoneGridPlacement.similarHeaderHeight) : .card(rows: Int.random(in: 1...2, using: &dice))
        }
    }

    @Test func cardsNeverOverlapOrLeaveTheMargins() {
        var dice = Dice(state: 1)
        for _ in 0..<300 {
            let width = CGFloat.random(in: 320...1100, using: &dice)
            let columns = Int.random(in: 1...4, using: &dice)
            let slots = slots(Int.random(in: 1...40, using: &dice), using: &dice)
            let placed = PhoneGridPlacement.place(slots, columns: columns, width: width, scale: 3)
            #expect(placed.frames.count == slots.count && placed.size.width == width)
            #expect(abs(placed.frames.map(\.maxY).max()! - placed.size.height) < 0.5)
            #expect(placed.frames.map(\.minY).min() == 0)
            for (index, frame) in placed.frames.enumerated() {
                #expect(frame.minX >= PhoneGridPlacement.horizontalPadding - 0.34)
                #expect(frame.maxX <= width - PhoneGridPlacement.horizontalPadding + 0.34)
                #expect(abs((frame.minX * 3).rounded() - frame.minX * 3) < 0.001 && abs((frame.height * 3).rounded() - frame.height * 3) < 0.001)
                switch slots[index] {
                case .card(let rows):
                    #expect(frame.height == PhoneGridPlacement.height(rows: rows))
                case .full(let height):
                    #expect(frame.height == height && abs(frame.width - PhoneGridPlacement.inner(width)) < 0.34)
                }
                for (other, second) in placed.frames.enumerated().dropFirst(index + 1) {
                    #expect(!frame.insetBy(dx: 0.4, dy: 0.4).intersects(second))
                    if case .full = slots[index] { #expect(second.minY > frame.maxY) }
                    if case .full = slots[other] { #expect(second.minY > frame.maxY) }
                }
            }
        }
    }

    @Test func aListStacksItsRowsInOrder() {
        let placed = PhoneGridPlacement.place([.full(height: 54), .full(height: 100.4), .full(height: 252)], columns: 1, width: 402, scale: 2)
        #expect(placed.frames == [
            CGRect(x: 16, y: 0, width: 370, height: 54), CGRect(x: 16, y: 66, width: 370, height: 100.5),
            CGRect(x: 16, y: 178.5, width: 370, height: 252),
        ])
        #expect(abs(placed.size.height - 430.4) < 0.001)
    }

    @Test func nothingTakesNoSpace() {
        let placed = PhoneGridPlacement.place([], columns: 2, width: 402, scale: 3)
        #expect(placed.frames.isEmpty && placed.size == CGSize(width: 402, height: 0))
    }

    @Test func collapsedMatchesFillTwoRowsAndNoMore() {
        var dice = Dice(state: 2)
        for _ in 0..<300 {
            let columns = Int.random(in: 1...4, using: &dice)
            let spans = (0..<20).map { _ in Int.random(in: 1...2, using: &dice) }
            let count = PhoneGridPlacement.collapsedCount(spans: spans, columns: columns)
            func rows(_ count: Int) -> Int {
                GridPacking.bands(spans: Array(spans.prefix(count)), columns: columns).reduce(0) { $0 + $1.rows }
            }
            #expect(rows(count) <= 2 && rows(count + 1) > 2)
        }
    }
}
