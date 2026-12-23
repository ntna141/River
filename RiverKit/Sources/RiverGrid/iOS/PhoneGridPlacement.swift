import CoreGraphics

extension GridCard {
    var span: Int { isTall ? 2 : 1 }
}

struct PhoneGridPlacement {
    enum Slot: Equatable {
        case card(rows: Int)
        case full(height: CGFloat)
    }

    static let horizontalPadding: CGFloat = 16
    static let gap: CGFloat = 12
    static let rowHeight: CGFloat = 192
    static let noMatchesHeight: CGFloat = 54
    static let similarHeaderHeight: CGFloat = 34

    let frames: [CGRect]
    let size: CGSize

    static func inner(_ width: CGFloat) -> CGFloat {
        max(0, width - horizontalPadding * 2)
    }

    static func height(rows: Int) -> CGFloat {
        CGFloat(rows) * rowHeight + CGFloat(max(rows - 1, 0)) * gap
    }

    static func place(_ slots: [Slot], columns: Int, width: CGFloat, scale: CGFloat) -> PhoneGridPlacement {
        let inner = inner(width)
        let itemWidth = max(0, (inner - gap * CGFloat(columns - 1)) / CGFloat(columns))
        var frames = Array(repeating: CGRect.zero, count: slots.count)
        var y: CGFloat = 0
        var batch: [(index: Int, rows: Int)] = []

        func packBatch() {
            guard !batch.isEmpty else { return }
            for band in GridPacking.bands(spans: batch.map(\.rows), columns: columns) {
                for cell in band.cells {
                    let frame = CGRect(
                        x: horizontalPadding + CGFloat(cell.column) * (itemWidth + gap),
                        y: y + CGFloat(cell.row) * (rowHeight + gap),
                        width: itemWidth,
                        height: height(rows: cell.rows)
                    )
                    frames[batch[cell.index].index] = aligned(frame, scale: scale)
                }
                y += height(rows: band.rows) + gap
            }
            batch.removeAll(keepingCapacity: true)
        }

        for (index, slot) in slots.enumerated() {
            switch slot {
            case .card(let rows):
                batch.append((index, rows))
            case .full(let height):
                packBatch()
                frames[index] = aligned(CGRect(x: horizontalPadding, y: y, width: inner, height: height), scale: scale)
                y += height + gap
            }
        }
        packBatch()
        if y > 0 {
            y -= gap
        }
        return PhoneGridPlacement(frames: frames, size: CGSize(width: width, height: max(y, 0)))
    }

    static func collapsedCount(spans: some Sequence<Int>, columns: Int) -> Int {
        var taken = Array(repeating: Array(repeating: false, count: columns), count: 2)
        var count = 0
        for rows in spans {
            var placed = false
            for row in 0...(2 - rows) where !placed {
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

    private static func aligned(_ rect: CGRect, scale: CGFloat) -> CGRect {
        CGRect(
            x: (rect.minX * scale).rounded() / scale,
            y: (rect.minY * scale).rounded() / scale,
            width: (rect.width * scale).rounded() / scale,
            height: (rect.height * scale).rounded() / scale
        )
    }
}
