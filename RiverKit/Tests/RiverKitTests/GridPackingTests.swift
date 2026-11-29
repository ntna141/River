import RiverCore
import Testing

@Suite struct GridPackingTests {
    @Test func singleRowItemsFillRowsInOrder() {
        let bands = GridPacking.bands(spans: [1, 1, 1, 1, 1], columns: 3)
        #expect(bands.map(\.rows) == [1, 1])
        #expect(bands[0].cells.map(\.index) == [0, 1, 2])
        #expect(bands[0].cells.map(\.column) == [0, 1, 2])
        #expect(bands[1].cells.map(\.index) == [3, 4])
        #expect(bands[1].id == 1)
    }

    @Test func aTallItemKeepsItsRowsInOneBand() {
        let bands = GridPacking.bands(spans: [1, 1, 2, 1, 1, 1], columns: 4)
        #expect(bands.count == 1)
        #expect(bands[0].rows == 2)
        let tall = bands[0].cells.first { $0.index == 2 }
        #expect(tall == GridBand.Cell(index: 2, column: 2, row: 0, rows: 2))
        #expect(bands[0].cells.first { $0.index == 3 } == GridBand.Cell(index: 3, column: 3, row: 0, rows: 1))
        #expect(bands[0].cells.first { $0.index == 4 } == GridBand.Cell(index: 4, column: 0, row: 1, rows: 1))
        #expect(bands[0].cells.first { $0.index == 5 } == GridBand.Cell(index: 5, column: 1, row: 1, rows: 1))
    }

    @Test func laterItemsFillTheGapATallItemLeaves() {
        let bands = GridPacking.bands(spans: [1, 2, 1], columns: 2)
        #expect(bands.count == 1)
        #expect(bands[0].cells.first { $0.index == 2 } == GridBand.Cell(index: 2, column: 0, row: 1, rows: 1))
    }

    @Test func noTwoItemsShareACell() {
        let spans = [2, 1, 1, 2, 1, 2, 1, 1, 1, 2, 1]
        for columns in 1...5 {
            var seen: Set<[Int]> = []
            for band in GridPacking.bands(spans: spans, columns: columns) {
                for cell in band.cells {
                    for row in cell.row..<cell.row + cell.rows {
                        #expect(seen.insert([band.id + row, cell.column]).inserted)
                        #expect(row < band.rows)
                    }
                    #expect(cell.column < columns)
                }
            }
            #expect(seen.count == spans.reduce(0, +))
        }
    }

    @Test func noColumnsIsTreatedAsOne() {
        let bands = GridPacking.bands(spans: [1, 2], columns: 0)
        #expect(bands.map(\.rows) == [1, 2])
        #expect(GridPacking.bands(spans: [], columns: 3).isEmpty)
    }
}
