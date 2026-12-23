import CoreGraphics

enum PaneWidths {
    static let least: CGFloat = 456
    static let leastAlone: CGFloat = 380

    static func least(for count: Int) -> CGFloat {
        count == 1 ? leastAlone : least * CGFloat(count)
    }

    static func share(_ total: CGFloat, wanted: [CGFloat?]) -> [CGFloat] {
        var spare = max(total - least * CGFloat(wanted.count), 0)
        let widths = wanted.map { width -> CGFloat? in
            guard let width else { return nil }
            let extra = min(max(width - least, 0), spare)
            spare -= extra
            return least + extra
        }
        let shared = widths.filter { $0 == nil }.count
        let share = shared == 0 ? 0 : (spare / CGFloat(shared)).rounded(.down)
        var placed = widths.map { ($0 ?? least + share).rounded(.down) }
        if let first = placed.indices.first {
            placed[first] += total - placed.reduce(0, +)
        }
        return placed
    }
}
