import CoreGraphics

struct DragSelection {
    let anchor: GridCard.ID
    private let before: Set<GridCard.ID>
    private let adds: Bool

    init(from anchor: GridCard.ID, selected: Set<GridCard.ID>) {
        self.anchor = anchor
        before = selected
        adds = !selected.contains(anchor) || selected.count == 1
    }

    func selection(to target: GridCard.ID, in order: [GridCard.ID]) -> Set<GridCard.ID>? {
        guard let start = order.firstIndex(of: anchor), let end = order.firstIndex(of: target) else { return nil }
        let covered = order[min(start, end)...max(start, end)]
        return adds ? before.union(covered) : before.subtracting(covered)
    }

    static func scrollSpeed(at y: CGFloat, from start: CGFloat, top: CGFloat, bottom: CGFloat) -> CGFloat {
        let zone: CGFloat = 72
        let slack: CGFloat = 12
        func speed(_ depth: CGFloat) -> CGFloat { 120 + min(depth / zone, 1) * 1000 }
        if y < top + zone, y < start - slack {
            return -speed(top + zone - y)
        }
        if y > bottom - zone, y > start + slack {
            return speed(y - bottom + zone)
        }
        return 0
    }
}
