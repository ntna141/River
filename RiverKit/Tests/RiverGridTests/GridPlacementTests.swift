#if os(macOS)
import CoreGraphics
import Testing
@testable import RiverGrid

@Suite struct GridPlacementTests {
    private func place(_ spans: [Int], headerAt: Int? = nil, width: CGFloat, order: [Int]? = nil) -> GridPlacement {
        let columns = GridPresentation.grid.columnCount(for: width)
        if let order {
            return GridPlacement.place(presentation: .grid, spans: spans, in: order, headerAt: headerAt, columns: columns, width: width)
        }
        return GridPlacement.place(presentation: .grid, spans: spans, headerAt: headerAt, columns: columns, width: width)
    }

    @Test func columnsFollowTheWidth() {
        #expect([200, 420, 680, 699, 700, 1100, 1500].map { GridPresentation.grid.columnCount(for: $0) } == [1, 2, 3, 3, 2, 4, 5])
    }

    @Test func cardsNeverOverlapOrLeaveTheMargins() {
        var dice = Dice(state: 1)
        for _ in 0..<300 {
            let width = CGFloat.random(in: 200...2000, using: &dice)
            let grid = GridPresentation.grid.grid(in: width)
            let count = Int.random(in: 1...40, using: &dice)
            var spans = (0..<count).map { _ in Int.random(in: 1...2, using: &dice) }
            let headerAt = Bool.random(using: &dice) ? Int.random(in: 0..<count, using: &dice) : nil
            if let headerAt { spans[headerAt] = 0 }
            let placed = place(spans, headerAt: headerAt, width: width)
            #expect(placed.frames.count == count)
            for (index, frame) in placed.frames.enumerated() {
                let right = max(width - grid.margin, grid.margin + grid.minimumWidth)
                #expect(frame.minX >= grid.margin - 0.01 && frame.maxX <= right + 0.01 && frame.minY >= grid.topInset)
                #expect(frame.maxY <= placed.size.height - grid.bottomInset + 0.01)
                #expect(frame.height == (index == headerAt ? grid.headerHeight : grid.height(rows: spans[index])))
                for other in placed.frames[(index + 1)...] {
                    #expect(!frame.insetBy(dx: 0.01, dy: 0.01).intersects(other))
                }
                if let headerAt, index != headerAt {
                    #expect(index < headerAt ? frame.maxY <= placed.frames[headerAt].minY : frame.minY >= placed.frames[headerAt].maxY)
                }
            }
        }
    }

    @Test func anOrderMovesCardsBetweenTheSameSlots() {
        let spans = [1, 1, 1, 1, 1, 1]
        let order = [3, 0, 1, 2, 5, 4]
        let plain = place(spans, width: 1100).frames
        let moved = place(spans, width: 1100, order: order).frames
        #expect(order.map { moved[$0] } == plain)
        #expect(place(spans, width: 1100, order: [0]).frames == plain)
    }

    @Test func aRowStaysOnOneLine() {
        let row = GridPresentation.notchRow
        let placed = GridPlacement.place(presentation: .row(row), spans: [1, 1, 1], headerAt: nil, columns: 1, width: 500)
        #expect(placed.frames.map(\.minX) == [22, 234, 446])
        #expect(placed.frames.allSatisfy { $0.minY == row.topInset && $0.size == row.cardSize })
        #expect(placed.size == CGSize(width: 668, height: 180))
    }

    @Test func collapsedMatchesFillTwoRowsAndNoMore() {
        var dice = Dice(state: 2)
        for _ in 0..<300 {
            let columns = Int.random(in: 1...6, using: &dice)
            let spans = (0..<20).map { _ in Int.random(in: 1...2, using: &dice) }
            let count = GridPlacement.collapsedCount(spans: spans, grid: .library, columns: columns)
            func rows(_ count: Int) -> Int {
                GridPacking.bands(spans: Array(spans.prefix(count)), columns: columns).reduce(0) { $0 + $1.rows }
            }
            #expect(rows(count) <= 2 && rows(count + 1) > 2)
        }
    }
}
#endif
