#if os(macOS)
import CoreGraphics

extension GridPresentation {
    func columnCount(for width: CGFloat) -> Int {
        let grid = grid(in: width)
        let inner = max(width - grid.margin * 2, grid.minimumWidth)
        return max(1, Int((inner + grid.gap) / (grid.minimumWidth + grid.gap)))
    }
}

struct GridPlacement {
    var frames: [CGRect] = []
    var size: CGSize = .zero

    static func place(
        presentation: GridPresentation, spans: [Int], in order: [Int], headerAt: Int?, columns: Int, width: CGFloat
    ) -> GridPlacement {
        guard order.count == spans.count else {
            return place(presentation: presentation, spans: spans, headerAt: headerAt, columns: columns, width: width)
        }
        let placed = place(presentation: presentation, spans: order.map { spans[$0] }, headerAt: headerAt, columns: columns, width: width)
        var frames = placed.frames
        for (slot, index) in order.enumerated() {
            frames[index] = placed.frames[slot]
        }
        return GridPlacement(frames: frames, size: placed.size)
    }

    static func place(
        presentation: GridPresentation, spans: [Int], headerAt: Int?, columns: Int, width: CGFloat
    ) -> GridPlacement {
        if case .row(let row) = presentation {
            let step = row.cardSize.width + row.spacing
            let frames = spans.indices.map { index in
                CGRect(
                    x: row.edgeInset + CGFloat(index) * step,
                    y: row.topInset,
                    width: row.cardSize.width,
                    height: row.cardSize.height
                )
            }
            let totalWidth = spans.isEmpty
                ? row.edgeInset * 2
                : row.edgeInset * 2 + CGFloat(spans.count) * row.cardSize.width + CGFloat(max(spans.count - 1, 0)) * row.spacing
            return GridPlacement(frames: frames, size: CGSize(width: totalWidth, height: row.height))
        }

        let grid = presentation.grid(in: width)
        let inner = max(width - grid.margin * 2, grid.minimumWidth)
        let itemWidth = (inner - grid.gap * CGFloat(columns - 1)) / CGFloat(columns)
        var frames = Array(repeating: CGRect.zero, count: spans.count)
        var top = grid.topInset

        func pack(_ slice: ArraySlice<Int>) {
            guard !slice.isEmpty else { return }
            let bands = GridPacking.bands(spans: Array(slice), columns: columns)
            for band in bands {
                for cell in band.cells {
                    frames[slice.startIndex + cell.index] = CGRect(
                        x: grid.margin + CGFloat(cell.column) * (itemWidth + grid.gap),
                        y: top + CGFloat(cell.row) * (grid.rowHeight + grid.gap),
                        width: itemWidth,
                        height: grid.height(rows: cell.rows)
                    )
                }
                top += grid.height(rows: band.rows) + grid.gap
            }
            top -= grid.gap
        }

        if let split = headerAt, split >= 0, split < spans.count {
            if split == 1, spans[0] < 0 {
                frames[0] = CGRect(
                    x: grid.margin, y: grid.topInset, width: inner, height: grid.height(rows: grid.collapsedRows)
                )
            } else if split > 0 {
                pack(spans[0..<split])
            }
            top = max(top, grid.topInset + grid.height(rows: grid.collapsedRows)) + grid.headerTopGap
            frames[split] = CGRect(x: grid.margin, y: top, width: inner, height: grid.headerHeight)
            top += grid.headerHeight
            let tail = spans[(split + 1)...]
            if !tail.isEmpty {
                top += grid.headerBottomGap
                pack(tail)
            }
        } else {
            pack(spans[...])
        }
        return GridPlacement(frames: frames, size: CGSize(width: width, height: top + grid.bottomInset))
    }

    static func collapsedCount(spans: [Int], grid: GridPresentation.Grid, columns: Int) -> Int {
        let columns = max(columns, 1)
        let limit = grid.collapsedRows
        var taken = Array(repeating: Array(repeating: false, count: columns), count: limit)
        var count = 0
        for rows in spans {
            var placed = false
            for row in 0...(limit - rows) where !placed {
                if let column = (0..<columns).first(where: { col in (row..<row + rows).allSatisfy { !taken[$0][col] } }) {
                    for covered in row..<row + rows {
                        taken[covered][column] = true
                    }
                    placed = true
                }
            }
            guard placed else { break }
            count += 1
        }
        return count
    }
}
#endif
