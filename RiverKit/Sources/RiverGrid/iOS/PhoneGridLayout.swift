#if os(iOS)
import UIKit

@MainActor
final class PhoneGridLayout: UICollectionViewLayout {
    enum Item {
        case noMatches
        case entry(GridCard)
        case similarHeader
    }

    private var items: [Item] = []
    private var columns = 2
    private var query = ""
    private var isDark = false
    private var frames: [CGRect] = []
    private var cachedAttributes: [UICollectionViewLayoutAttributes] = []
    private var sortedByAxis: [(start: CGFloat, index: Int)] = []
    private var maxItemSpan: CGFloat = 0
    private var contentSize: CGSize = .zero
    private var preparedWidth: CGFloat = -1
    private var needsRecompute = true

    func update(items: [Item], columns: Int, query: String, isDark: Bool) {
        self.items = items
        self.columns = max(columns, 1)
        self.query = query
        self.isDark = isDark
        needsRecompute = true
        invalidateLayout()
    }

    func setAppearance(isDark: Bool) {
        guard self.isDark != isDark else { return }
        self.isDark = isDark
        if columns == 1 {
            needsRecompute = true
            invalidateLayout()
        }
    }

    override func prepare() {
        super.prepare()
        guard let collectionView else { return }
        let width = collectionView.bounds.width
        guard width > 0 else {
            frames = []
            cachedAttributes = []
            sortedByAxis = []
            contentSize = .zero
            return
        }
        if !needsRecompute && abs(width - preparedWidth) <= 0.5 && frames.count == items.count {
            return
        }
        needsRecompute = false
        preparedWidth = width

        let scale = collectionView.traitCollection.displayScale > 0 ? collectionView.traitCollection.displayScale : 3
        let placed = PhoneGridPlacement.place(slots(width: width), columns: columns, width: width, scale: scale)
        frames = placed.frames
        contentSize = placed.size
        cachedAttributes = frames.enumerated().map { index, frame in
            let attr = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
            attr.frame = frame
            return attr
        }

        var indexed: [(start: CGFloat, index: Int)] = []
        indexed.reserveCapacity(frames.count)
        var maxSpan: CGFloat = 0
        for (index, frame) in frames.enumerated() {
            if frame.height > maxSpan { maxSpan = frame.height }
            indexed.append((frame.minY, index))
        }
        indexed.sort { ($0.start, frames[$0.index].minX) < ($1.start, frames[$1.index].minX) }
        sortedByAxis = indexed
        maxItemSpan = maxSpan
    }

    private func slots(width: CGFloat) -> [PhoneGridPlacement.Slot] {
        items.map { item in
            switch item {
            case .noMatches:
                .full(height: PhoneGridPlacement.noMatchesHeight)
            case .similarHeader:
                .full(height: PhoneGridPlacement.similarHeaderHeight)
            case .entry(let entry) where columns > 1:
                .card(rows: entry.span)
            case .entry(let entry):
                .full(height: CardText.height(
                    of: entry, query: query, style: .phoneList, width: PhoneGridPlacement.inner(width), isDark: isDark
                ))
            }
        }
    }

    var cardOrder: [GridCard.ID] {
        sortedByAxis.compactMap { card(at: $0.index) }
    }

    func card(near point: CGPoint) -> GridCard.ID? {
        let inset = PhoneGridPlacement.horizontalPadding
        let x = min(max(point.x, inset), max(inset, contentSize.width - inset))
        var first: GridCard.ID?
        var last: GridCard.ID?
        for (_, index) in sortedByAxis {
            guard let id = card(at: index) else { continue }
            let frame = frames[index]
            if frame.contains(CGPoint(x: x, y: point.y)) { return id }
            if first == nil { first = id }
            if frame.maxY <= point.y || (frame.minY <= point.y && frame.minX <= x) { last = id }
        }
        return last ?? first
    }

    private func card(at index: Int) -> GridCard.ID? {
        guard items.indices.contains(index), case .entry(let card) = items[index] else { return nil }
        return card.id
    }

    override var collectionViewContentSize: CGSize {
        contentSize
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard !sortedByAxis.isEmpty else { return [] }
        let minEdge = rect.minY - maxItemSpan
        let maxEdge = rect.maxY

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

        var result: [UICollectionViewLayoutAttributes] = []
        var i = low
        while i < sortedByAxis.count {
            let entry = sortedByAxis[i]
            if entry.start > maxEdge { break }
            let attr = cachedAttributes[entry.index]
            if attr.frame.intersects(rect) {
                result.append(attr)
            }
            i += 1
        }
        return result
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard indexPath.section == 0, cachedAttributes.indices.contains(indexPath.item) else { return nil }
        return cachedAttributes[indexPath.item]
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        abs(newBounds.width - preparedWidth) > 0.5
    }
}
#endif
