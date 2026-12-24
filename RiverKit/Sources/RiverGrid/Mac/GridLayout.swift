#if os(macOS)
import AppKit
import SwiftUI

@MainActor
final class GridLayout: NSCollectionViewFlowLayout {
    private static let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 1), endControlPoint: UnitPoint(x: 0.32, y: 1))

    private struct Origin {
        var frames: [CGRect?]
        var size: NSSize

        init(_ placement: GridPlacement) {
            frames = placement.frames
            size = placement.size
        }

        init(frames: [CGRect?], size: NSSize) {
            self.frames = frames
            self.size = size
        }
    }

    let presentation: GridPresentation
    var spans: [Int] = []
    var headerAt: Int?
    var progress: CGFloat = 1
    var order: [Int]?
    var floating: CGRect?
    var lifted: Int?
    private(set) var columns = 1
    private var fromColumns = 1
    private var source: Origin?
    private var placement = GridPlacement()
    private var sortedByAxis: [(start: CGFloat, index: Int)] = []
    private var maxItemSpan: CGFloat = 0
    private var contentSize = NSSize.zero

    init(presentation: GridPresentation) {
        self.presentation = presentation
        super.init()
        scrollDirection = presentation.row != nil ? .horizontal : .vertical
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func transition(to newColumns: Int) {
        if progress < 1 {
            source = Origin(placement)
        } else {
            source = nil
            fromColumns = columns
        }
        columns = newColumns
        progress = 0
    }

    func shift(to order: [Int]?) {
        source = Origin(placement)
        self.order = order
        progress = 0
    }

    func release() {
        source = Origin(placement)
        floating = nil
        progress = 0
    }

    func frames(in order: [Int]) -> [CGRect] {
        GridPlacement.place(presentation: presentation, spans: spans, in: order, headerAt: headerAt, columns: columns, width: width).frames
    }

    private var width: CGFloat {
        collectionView?.enclosingScrollView?.contentSize.width ?? collectionView?.bounds.width ?? 0
    }

    func carry(from origins: [Int?]) {
        let frames = placement.frames
        source = Origin(
            frames: origins.map { origin in origin.flatMap { frames.indices.contains($0) ? frames[$0] : nil } },
            size: placement.size
        )
        progress = 0
    }

    override func prepare() {
        super.prepare()
        guard let collectionView, collectionView.numberOfSections > 0 else {
            placement = GridPlacement()
            contentSize = .zero
            return
        }
        let count = collectionView.numberOfItems(inSection: 0)
        let spans = (0..<count).map { $0 < self.spans.count ? self.spans[$0] : 1 }
        let width = width
        let scale = collectionView.window?.backingScaleFactor ?? 2
        let order = order.flatMap { $0.count == count ? $0 : nil } ?? Array(0..<count)
        let target = GridPlacement.place(presentation: presentation, spans: spans, in: order, headerAt: headerAt, columns: columns, width: width)
        if progress < 1 {
            let from = source ?? Origin(GridPlacement.place(presentation: presentation, spans: spans, in: order, headerAt: headerAt, columns: fromColumns, width: width))
            let t = Self.curve.value(at: progress)
            placement = GridPlacement(
                frames: target.frames.enumerated().map { index, to in
                    Self.aligned(Self.interpolate((from.frames.indices.contains(index) ? from.frames[index] : nil) ?? to, to, t), scale: scale)
                },
                size: NSSize(
                    width: from.size.width + (target.size.width - from.size.width) * t,
                    height: from.size.height + (target.size.height - from.size.height) * t
                )
            )
        } else {
            placement = GridPlacement(frames: target.frames.map { Self.aligned($0, scale: scale) }, size: target.size)
        }
        if let floating, let lifted, placement.frames.indices.contains(lifted) {
            placement.frames[lifted] = Self.aligned(floating, scale: scale)
        }
        contentSize = placement.size
        rebuildSpatialIndex()
    }

    private func rebuildSpatialIndex() {
        let isHorizontal = presentation.row != nil
        var items: [(start: CGFloat, index: Int)] = []
        items.reserveCapacity(placement.frames.count)
        var maxSpan: CGFloat = 0
        for (index, frame) in placement.frames.enumerated() {
            let start = isHorizontal ? frame.minX : frame.minY
            let span = isHorizontal ? frame.width : frame.height
            if span > maxSpan { maxSpan = span }
            items.append((start, index))
        }
        items.sort { $0.start < $1.start }
        sortedByAxis = items
        maxItemSpan = maxSpan
    }

    override var collectionViewContentSize: NSSize {
        contentSize
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        guard !sortedByAxis.isEmpty else { return [] }
        let isHorizontal = presentation.row != nil
        let minEdge = (isHorizontal ? rect.minX : rect.minY) - maxItemSpan
        let maxEdge = isHorizontal ? rect.maxX : rect.maxY

        var low = 0
        var high = sortedByAxis.count
        while low < high {
            let mid = (low + high) >> 1
            if sortedByAxis[mid].start < minEdge {
                low = mid + 1
            } else {
                high = mid
            }
        }

        var result: [NSCollectionViewLayoutAttributes] = []
        var i = low
        while i < sortedByAxis.count {
            let entry = sortedByAxis[i]
            if entry.start > maxEdge { break }
            let frame = placement.frames[entry.index]
            if frame.intersects(rect) {
                result.append(attributes(IndexPath(item: entry.index, section: 0), frame: frame))
            }
            i += 1
        }
        return result
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.section == 0, placement.frames.indices.contains(indexPath.item) else { return nil }
        return attributes(indexPath, frame: placement.frames[indexPath.item])
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        presentation.row == nil && newBounds.width != collectionView?.bounds.width
    }

    private func attributes(_ indexPath: IndexPath, frame: CGRect) -> NSCollectionViewLayoutAttributes {
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
        attributes.frame = frame
        attributes.zIndex = indexPath.item == lifted ? 1 : 0
        return attributes
    }

    private static func interpolate(_ from: CGRect, _ to: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(
            x: from.minX + (to.minX - from.minX) * t,
            y: from.minY + (to.minY - from.minY) * t,
            width: from.width + (to.width - from.width) * t,
            height: from.height + (to.height - from.height) * t
        )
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
#endif
