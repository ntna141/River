import AppKit
import RiverCore
import RiverKit
import SwiftUI

struct LibraryGrid: NSViewControllerRepresentable {
    let entries: [LibraryEntry]
    let library: Library
    let query: String
    let tag: String?
    let loading: Set<Item.ID>
    let open: (LibraryEntry) -> Void
    let pick: (String) -> Void
    let delete: (LibraryEntry) -> Void
    let loadMore: () -> Void

    func makeNSViewController(context: Context) -> LibraryGridController {
        LibraryGridController(library: library)
    }

    func updateNSViewController(_ controller: LibraryGridController, context: Context) {
        controller.open = open
        controller.pick = pick
        controller.delete = delete
        controller.loadMore = loadMore
        controller.update(entries: entries, query: query, tag: tag, loading: loading)
    }
}

@MainActor
final class LibraryGridController: NSViewController, NSCollectionViewDelegate {
    private static let columnAnimationDuration: CFTimeInterval = 0.25

    var open: (LibraryEntry) -> Void = { _ in }
    var pick: (String) -> Void = { _ in }
    var delete: (LibraryEntry) -> Void = { _ in }
    var loadMore: () -> Void = {}

    private let library: Library
    private let scrollView = NSScrollView()
    private let collectionView = LibraryCollectionView()
    private let layout = LibraryGridLayout()
    private var dataSource: NSCollectionViewDiffableDataSource<Int, Item.ID>?
    private var entries: [LibraryEntry] = []
    private var byID: [Item.ID: LibraryEntry] = [:]
    private var query = ""
    private var tag: String?
    private var loading: Set<Item.ID> = []
    private var hasColumns = false
    private var displayLink: CADisplayLink?
    private var animationStart: CFTimeInterval = 0

    init(library: Library) {
        self.library = library
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        collectionView.collectionViewLayout = layout
        collectionView.backgroundColors = [.clear]
        collectionView.isSelectable = false
        collectionView.wantsLayer = true
        collectionView.register(LibraryGridItem.self, forItemWithIdentifier: LibraryGridItem.identifier)
        collectionView.delegate = self

        scrollView.documentView = collectionView
        scrollView.drawsBackground = false
        scrollView.verticalScroller = HiddenScroller()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.automaticallyAdjustsContentInsets = false
        view = scrollView

        dataSource = NSCollectionViewDiffableDataSource(collectionView: collectionView) { [unowned self] collectionView, indexPath, id in
            let item = collectionView.makeItem(withIdentifier: LibraryGridItem.identifier, for: indexPath)
            if let item = item as? LibraryGridItem {
                configure(item, id: id)
            }
            return item
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateColumnCount()
    }

    func update(entries newEntries: [LibraryEntry], query: String, tag: String?, loading: Set<Item.ID>) {
        var seen = Set<Item.ID>()
        let unique = newEntries.filter { seen.insert($0.id).inserted }
        guard unique != entries || query != self.query || tag != self.tag || loading != self.loading else { return }
        let idsChanged = unique.map(\.id) != entries.map(\.id)
        let spans = unique.map { $0.isTall ? 2 : 1 }
        entries = unique
        byID = Dictionary(unique.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.query = query
        self.tag = tag
        self.loading = loading
        if spans != layout.spans {
            layout.spans = spans
            layout.invalidateLayout()
        }
        if idsChanged {
            var snapshot = NSDiffableDataSourceSnapshot<Int, Item.ID>()
            snapshot.appendSections([0])
            snapshot.appendItems(unique.map(\.id), toSection: 0)
            dataSource?.apply(snapshot, animatingDifferences: false)
        }
        reconfigureVisibleItems()
    }

    func collectionView(
        _ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath
    ) {
        guard indexPath.item >= entries.count - layout.columns * 3 else { return }
        Task { [weak self] in
            self?.loadMore()
        }
    }

    private func configure(_ item: LibraryGridItem, id: Item.ID) {
        guard let entry = byID[id] else { return }
        item.configure(
            LibraryCard(
                entry: entry, library: library, query: query, tag: tag, isLoading: loading.contains(id),
                open: { [weak self] in self?.open(entry) },
                pick: { [weak self] in self?.pick($0) },
                delete: { [weak self] in self?.delete(entry) }
            )
        )
    }

    private func reconfigureVisibleItems() {
        for indexPath in collectionView.indexPathsForVisibleItems() {
            guard let id = dataSource?.itemIdentifier(for: indexPath),
                let item = collectionView.item(at: indexPath) as? LibraryGridItem
            else { continue }
            configure(item, id: id)
        }
    }

    private func updateColumnCount() {
        let fitted = LibraryGridLayout.columnCount(for: scrollView.contentSize.width)
        guard fitted != layout.columns || !hasColumns else { return }
        layout.transition(to: fitted)
        if hasColumns {
            startAnimation()
        } else {
            layout.progress = 1
            hasColumns = view.window != nil
            layout.invalidateLayout()
        }
    }

    private func startAnimation() {
        animationStart = CACurrentMediaTime()
        if displayLink == nil {
            let link = view.displayLink(target: self, selector: #selector(stepColumnAnimation))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        layout.invalidateLayout()
    }

    @objc private func stepColumnAnimation(_ link: CADisplayLink) {
        layout.progress = min(max((CACurrentMediaTime() - animationStart) / Self.columnAnimationDuration, 0), 1)
        layout.invalidateLayout()
        if layout.progress >= 1 {
            displayLink?.invalidate()
            displayLink = nil
        }
    }
}

@MainActor
final class LibraryGridLayout: NSCollectionViewLayout {
    static let margin: CGFloat = 32
    static let gap: CGFloat = 18
    static let rowHeight: CGFloat = 208
    static let minimumWidth: CGFloat = 240
    static let topInset: CGFloat = 24
    static let bottomInset: CGFloat = 78
    private static let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 1), endControlPoint: UnitPoint(x: 0.32, y: 1))

    private struct Placement {
        var frames: [CGRect] = []
        var height: CGFloat = 0
    }

    var spans: [Int] = []
    var progress: CGFloat = 1
    private(set) var columns = 1
    private var fromColumns = 1
    private var source: Placement?
    private var placement = Placement()
    private var contentSize = NSSize.zero

    static func columnCount(for width: CGFloat) -> Int {
        let inner = max(width - margin * 2, minimumWidth)
        return max(1, Int((inner + gap) / (minimumWidth + gap)))
    }

    func transition(to newColumns: Int) {
        if progress < 1 {
            source = placement
        } else {
            source = nil
            fromColumns = columns
        }
        columns = newColumns
        progress = 0
    }

    override func prepare() {
        super.prepare()
        guard let collectionView, collectionView.numberOfSections > 0 else {
            placement = Placement()
            contentSize = .zero
            return
        }
        let count = collectionView.numberOfItems(inSection: 0)
        let spans = (0..<count).map { $0 < self.spans.count ? self.spans[$0] : 1 }
        let width = collectionView.enclosingScrollView?.contentSize.width ?? collectionView.bounds.width
        let scale = collectionView.window?.backingScaleFactor ?? 2
        let target = Self.place(spans: spans, columns: columns, width: width)
        if progress < 1 {
            let from = source ?? Self.place(spans: spans, columns: fromColumns, width: width)
            let t = Self.curve.value(at: progress)
            placement = Placement(
                frames: target.frames.enumerated().map { index, to in
                    Self.aligned(Self.interpolate(from.frames.indices.contains(index) ? from.frames[index] : to, to, t), scale: scale)
                },
                height: from.height + (target.height - from.height) * t
            )
        } else {
            placement = Placement(frames: target.frames.map { Self.aligned($0, scale: scale) }, height: target.height)
        }
        contentSize = NSSize(width: width, height: placement.height)
    }

    override var collectionViewContentSize: NSSize {
        contentSize
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        placement.frames.enumerated().compactMap { index, frame in
            frame.intersects(rect) ? attributes(IndexPath(item: index, section: 0), frame: frame) : nil
        }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard indexPath.section == 0, placement.frames.indices.contains(indexPath.item) else { return nil }
        return attributes(indexPath, frame: placement.frames[indexPath.item])
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        newBounds.width != collectionView?.bounds.width
    }

    private func attributes(_ indexPath: IndexPath, frame: CGRect) -> NSCollectionViewLayoutAttributes {
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: indexPath)
        attributes.frame = frame
        return attributes
    }

    private static func place(spans: [Int], columns: Int, width: CGFloat) -> Placement {
        let inner = max(width - margin * 2, minimumWidth)
        let itemWidth = (inner - gap * CGFloat(columns - 1)) / CGFloat(columns)
        var frames = Array(repeating: CGRect.zero, count: spans.count)
        var top = topInset
        let bands = GridPacking.bands(spans: spans, columns: columns)
        for band in bands {
            for cell in band.cells {
                frames[cell.index] = CGRect(
                    x: margin + CGFloat(cell.column) * (itemWidth + gap),
                    y: top + CGFloat(cell.row) * (rowHeight + gap),
                    width: itemWidth,
                    height: height(rows: cell.rows)
                )
            }
            top += height(rows: band.rows) + gap
        }
        return Placement(frames: frames, height: (bands.isEmpty ? top : top - gap) + bottomInset)
    }

    private static func height(rows: Int) -> CGFloat {
        rowHeight * CGFloat(rows) + gap * CGFloat(rows - 1)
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

@MainActor
final class LibraryGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("LibraryGridItem")

    private var hosting: NSHostingView<IdentifiedCard>?

    override func loadView() {
        view = StillView()
    }

    func configure(_ card: LibraryCard) {
        let root = IdentifiedCard(card: card)
        if let hosting {
            hosting.rootView = root
            return
        }
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        self.hosting = hosting
    }
}

struct IdentifiedCard: View {
    let card: LibraryCard

    var body: some View {
        card.id(card.entry.id)
    }
}

private final class LibraryCollectionView: NSCollectionView {
    override var acceptsFirstResponder: Bool { false }
}

private final class StillView: NSView {
    override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }
}

private final class HiddenScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func draw(_ dirtyRect: NSRect) {}

    override func drawKnob() {}

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
}
