public struct GridBand: Identifiable, Equatable, Sendable {
    public struct Cell: Equatable, Sendable {
        public let index: Int
        public let column: Int
        public let row: Int
        public let rows: Int

        public init(index: Int, column: Int, row: Int, rows: Int) {
            self.index = index
            self.column = column
            self.row = row
            self.rows = rows
        }
    }

    public let id: Int
    public let rows: Int
    public let cells: [Cell]
}

public enum GridPacking {
    public static func bands(spans: [Int], columns: Int) -> [GridBand] {
        let columns = max(columns, 1)
        var taken: [[Bool]] = []
        var placed: [GridBand.Cell] = []
        var firstOpen = 0

        for (index, span) in spans.enumerated() {
            let rows = max(span, 1)
            var row = firstOpen
            var column: Int?
            while column == nil {
                column = (0..<columns).first { column in
                    (row..<row + rows).allSatisfy { $0 >= taken.count || !taken[$0][column] }
                }
                if column == nil {
                    row += 1
                }
            }
            while taken.count < row + rows {
                taken.append(Array(repeating: false, count: columns))
            }
            for covered in row..<row + rows {
                taken[covered][column!] = true
            }
            placed.append(GridBand.Cell(index: index, column: column!, row: row, rows: rows))
            while firstOpen < taken.count, taken[firstOpen].allSatisfy({ $0 }) {
                firstOpen += 1
            }
        }

        var joined = Array(repeating: false, count: taken.count)
        for cell in placed where cell.rows > 1 {
            for row in cell.row..<cell.row + cell.rows - 1 {
                joined[row] = true
            }
        }

        var byRow = Array(repeating: [GridBand.Cell](), count: taken.count)
        for cell in placed {
            byRow[cell.row].append(cell)
        }

        var bands: [GridBand] = []
        var start = 0
        for row in taken.indices where !joined[row] {
            var cells: [GridBand.Cell] = []
            for r in start...row {
                for cell in byRow[r] {
                    cells.append(GridBand.Cell(index: cell.index, column: cell.column, row: cell.row - start, rows: cell.rows))
                }
            }
            bands.append(GridBand(id: start, rows: row - start + 1, cells: cells))
            start = row + 1
        }
        return bands
    }
}
