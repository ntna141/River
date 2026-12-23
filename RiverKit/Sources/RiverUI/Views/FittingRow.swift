import SwiftUI

public struct FittingRow: Layout {
    public var spacing: CGFloat

    public init(spacing: CGFloat) {
        self.spacing = spacing
    }

    public func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache sizes: inout [CGSize]) -> CGSize {
        let natural = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: min(natural, proposal.width ?? natural), height: sizes.map(\.height).max() ?? 0)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache sizes: inout [CGSize]) {
        var x = bounds.minX
        var fits = true
        for (subview, size) in zip(subviews, sizes) {
            fits = fits && x + size.width <= bounds.maxX + 0.5
            let point = fits ? CGPoint(x: x, y: bounds.midY) : CGPoint(x: bounds.maxX + 10_000, y: bounds.midY)
            subview.place(at: point, anchor: .leading, proposal: ProposedViewSize(size))
            x += size.width + spacing
        }
    }
}
