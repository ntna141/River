import AppKit
import RiverCore
import RiverKit
import SwiftUI

struct LibraryGrid: NSViewControllerRepresentable {
    let entries: [LibraryEntry]
    let similar: [LibraryEntry]
    let isSimilarLoading: Bool
    let isMatchesExpanded: Bool
    let library: Library
    let query: String
    let tag: String?
    let loading: Set<Item.ID>
    let selected: Set<Item.ID>
    let userTags: [String]
    let open: (LibraryEntry) -> Void
    let toggleSelect: (Item.ID) -> Void
    let clearSelection: () -> Void
    let pick: (String) -> Void
    let pin: (LibraryEntry) -> Void
    let move: (_ entry: LibraryEntry, _ previous: LibraryEntry?, _ next: LibraryEntry?) -> Void
    let dragging: (Bool) -> Void
    let delete: (LibraryEntry) -> Void
    let deleteSelected: (Set<Item.ID>) -> Void
    let toggleTag: (Set<Item.ID>, String, Bool) -> Void
    let copyText: (LibraryEntry) -> Void
    let copyLink: (LibraryEntry) -> Void
    let loadMore: () -> Void
    let toggleMatches: () -> Void
    let create: (() -> Void)?

    func makeNSViewController(context: Context) -> LibraryGridController {
        LibraryGridController(library: library)
    }

    func updateNSViewController(_ controller: LibraryGridController, context: Context) {
        controller.open = open
        controller.toggleSelect = toggleSelect
        controller.clearSelection = clearSelection
        controller.pick = pick
        controller.pin = pin
        controller.move = move
        controller.dragging = dragging
        controller.delete = delete
        controller.deleteSelected = deleteSelected
        controller.toggleTag = toggleTag
        controller.copyText = copyText
        controller.copyLink = copyLink
        controller.loadMore = loadMore
        controller.toggleMatches = toggleMatches
        controller.create = create ?? {}
        controller.update(
            entries: entries, similar: similar, isSimilarLoading: isSimilarLoading,
            isMatchesExpanded: isMatchesExpanded, query: query, tag: tag, loading: loading,
            selected: selected, userTags: userTags, showsCreate: create != nil
        )
    }
}

@MainActor
final class LibraryGridController: NSViewController, NSCollectionViewDelegate {
    private static let animationDuration: CFTimeInterval = 0.25
    private static let prefetchLimit = 12

    enum Cell: Hashable {
        case create
        case noMatches
        case entry(Item.ID)
        case similarHeader
    }

    var open: (LibraryEntry) -> Void = { _ in }
    var toggleSelect: (Item.ID) -> Void = { _ in }
    var clearSelection: () -> Void = {}
    var pick: (String) -> Void = { _ in }
    var pin: (LibraryEntry) -> Void = { _ in }
    var move: (_ entry: LibraryEntry, _ previous: LibraryEntry?, _ next: LibraryEntry?) -> Void = { _, _, _ in }
    var dragging: (Bool) -> Void = { _ in }
    var delete: (LibraryEntry) -> Void = { _ in }
    var deleteSelected: (Set<Item.ID>) -> Void = { _ in }
    var toggleTag: (Set<Item.ID>, String, Bool) -> Void = { _, _, _ in }
    var copyText: (LibraryEntry) -> Void = { _ in }
    var copyLink: (LibraryEntry) -> Void = { _ in }
    var loadMore: () -> Void = {}
    var toggleMatches: () -> Void = {}
    var create: () -> Void = {}

    private let library: Library
    private let scrollView = NSScrollView()
    private let collectionView = LibraryCollectionView()
    private let layout = LibraryGridLayout()
    private var dataSource: NSCollectionViewDiffableDataSource<Int, Cell>?
    private var entries: [LibraryEntry] = []
    private var similar: [LibraryEntry] = []
    private var byID: [Item.ID: LibraryEntry] = [:]
    private var query = ""
    private var tag: String?
    private var loading: Set<Item.ID> = []
    private var selected: Set<Item.ID> = []
    private var userTags: [String] = []
    private var showsCreate = false
    private var isSimilarLoading = false
    private var isMatchesExpanded = false
    private var hasColumns = false
    private var displayLink: CADisplayLink?
    private var animationStart: CFTimeInterval = 0
    private var prefetching: [String: Task<Void, Never>] = [:]
    private var scheduledPrefetch: Task<Void, Never>?
    private var drag: Drag?
    private var settling: Item.ID?
    private var escape: Any?

    private struct Drag {
        let id: Item.ID
        let cell: Int
        let first: Int
        let pinned: [LibraryEntry]
        let home: CGRect
        let start: NSPoint
        let slots: [CGRect]
        var place: Int

        var origin: Int { cell - first }

        func order(at place: Int, count: Int) -> [Int] {
            var order = Array(0..<count)
            order.remove(at: cell)
            order.insert(cell, at: first + place)
            return order
        }
    }

    init(library: Library) {
        self.library = library
        super.init(nibName: nil, bundle: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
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
        collectionView.register(NewNoteGridItem.self, forItemWithIdentifier: NewNoteGridItem.identifier)
        collectionView.register(NoMatchesGridItem.self, forItemWithIdentifier: NoMatchesGridItem.identifier)
        collectionView.register(SimilarHeaderGridItem.self, forItemWithIdentifier: SimilarHeaderGridItem.identifier)
        collectionView.delegate = self
        collectionView.onBackgroundClick = { [weak self] in
            guard let self, !self.selected.isEmpty else { return }
            self.clearSelection()
        }

        scrollView.documentView = collectionView
        scrollView.drawsBackground = false
        scrollView.verticalScroller = HiddenScroller()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self
        ))
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollBoundsDidChange),
            name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
        view = scrollView

        dataSource = NSCollectionViewDiffableDataSource(collectionView: collectionView) { [unowned self] collectionView, indexPath, cell in
            switch cell {
            case .create:
                let item = collectionView.makeItem(withIdentifier: NewNoteGridItem.identifier, for: indexPath)
                (item as? NewNoteGridItem)?.configure(NewNoteCard { [weak self] in self?.create() })
                return item
            case .noMatches:
                let item = collectionView.makeItem(withIdentifier: NoMatchesGridItem.identifier, for: indexPath)
                (item as? NoMatchesGridItem)?.configure(query: query)
                return item
            case .entry(let id):
                let item = collectionView.makeItem(withIdentifier: LibraryGridItem.identifier, for: indexPath)
                if let item = item as? LibraryGridItem {
                    configure(item, id: id)
                }
                return item
            case .similarHeader:
                let item = collectionView.makeItem(withIdentifier: SimilarHeaderGridItem.identifier, for: indexPath)
                if let item = item as? SimilarHeaderGridItem {
                    configure(item)
                }
                return item
            }
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateColumnCount()
        prefetchNeighbors()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        prefetchNeighbors()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        cancelPrefetching()
        cancelDrag(animated: false)
    }

    func update(
        entries newEntries: [LibraryEntry], similar newSimilar: [LibraryEntry], isSimilarLoading: Bool,
        isMatchesExpanded: Bool, query: String, tag: String?, loading: Set<Item.ID>,
        selected: Set<Item.ID>, userTags: [String], showsCreate: Bool
    ) {
        var seen = Set<Item.ID>()
        let uniqueEntries = newEntries.filter { seen.insert($0.id).inserted }
        let uniqueSimilar = newSimilar.filter { seen.insert($0.id).inserted }
        let gridChanged = uniqueEntries != entries || uniqueSimilar != similar || isSimilarLoading != self.isSimilarLoading
            || isMatchesExpanded != self.isMatchesExpanded || query != self.query || tag != self.tag
            || loading != self.loading || showsCreate != self.showsCreate
        let selectionChanged = selected != self.selected || userTags != self.userTags
        guard gridChanged || selectionChanged else { return }
        self.selected = selected
        self.userTags = userTags
        if !gridChanged {
            reconfigureVisibleItems()
            return
        }
        let expandedChanged = isMatchesExpanded != self.isMatchesExpanded
        let sameContext = query == self.query && tag == self.tag
        entries = uniqueEntries
        similar = uniqueSimilar
        byID = Dictionary((uniqueEntries + uniqueSimilar).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.isSimilarLoading = isSimilarLoading
        self.isMatchesExpanded = isMatchesExpanded
        self.query = query
        self.tag = tag
        self.loading = loading
        self.showsCreate = showsCreate
        applyGrid(sameContext: sameContext, expandedChanged: expandedChanged)
    }

    private func applyGrid(sameContext: Bool = true, expandedChanged: Bool = false) {
        let showsSimilar = !query.allSatisfy(\.isWhitespace)
        let showsNoMatches = showsSimilar && entries.isEmpty && !showsCreate
        let collapsed = twoRowCount(in: entries)
        let shownMatches = showsSimilar && !isMatchesExpanded ? Array(entries.prefix(collapsed)) : entries
        var cells: [Cell] = (showsCreate ? [.create] : []) + (showsNoMatches ? [.noMatches] : []) + shownMatches.map { .entry($0.id) }
        var spans: [Int] = (showsCreate ? [1] : []) + (showsNoMatches ? [-1] : []) + shownMatches.map { $0.isTall ? 2 : 1 }
        let headerAt: Int?
        if showsSimilar {
            headerAt = cells.count
            cells.append(.similarHeader)
            spans.append(0)
            cells += similar.map { .entry($0.id) }
            spans += similar.map { $0.isTall ? 2 : 1 }
        } else {
            headerAt = nil
        }
        let previous = dataSource?.snapshot().itemIdentifiers ?? []
        let cellsChanged = cells != previous
        if cellsChanged {
            cancelDrag(animated: false)
        }
        let removing =
            cellsChanged && hasColumns && sameContext
            && cells.count < previous.count && Set(cells).isSubset(of: previous)
        let reordering =
            cellsChanged && hasColumns && sameContext
            && cells.count == previous.count && Set(cells) == Set(previous)
        let animate = removing || reordering || (expandedChanged && hasColumns && sameContext)
        if animate {
            let origins = Dictionary(previous.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            layout.carry(from: cells.map { origins[$0] })
        }
        if !sameContext {
            cancelPrefetching()
        }
        let spansChanged = spans != layout.spans || headerAt != layout.headerAt
        if spansChanged {
            layout.spans = spans
            layout.headerAt = headerAt
            layout.invalidateLayout()
        }
        if cellsChanged {
            layout.order = nil
            layout.lifted = animate ? settling.flatMap { cells.firstIndex(of: .entry($0)) } : nil
            var snapshot = NSDiffableDataSourceSnapshot<Int, Cell>()
            snapshot.appendSections([0])
            snapshot.appendItems(cells, toSection: 0)
            dataSource?.apply(snapshot, animatingDifferences: false)
        }
        if animate {
            startAnimation()
        }
        reconfigureVisibleItems()
        if cellsChanged || spansChanged {
            schedulePrefetch()
        } else {
            prefetchNeighbors()
        }
    }

    private func twoRowCount(in list: [LibraryEntry]) -> Int {
        let columns = max(layout.columns, 1)
        var taken = Array(repeating: Array(repeating: false, count: columns), count: 2)
        var count = 0
        for entry in list {
            let rows = entry.isTall ? 2 : 1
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

    func collectionView(
        _ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath
    ) {
        let showsSimilar = !query.allSatisfy(\.isWhitespace)
        guard !showsSimilar || isMatchesExpanded else { return }
        let total = dataSource?.snapshot().numberOfItems ?? 0
        guard indexPath.item >= total - layout.columns * 3 else { return }
        Task { [weak self] in
            self?.loadMore()
        }
    }

    private func configure(_ item: LibraryGridItem, id: Item.ID) {
        guard let entry = byID[id] else { return }
        item.configure(
            entry: entry, library: library, query: query, tag: tag, isLoading: loading.contains(id),
            isSelected: selected.contains(id), hasSelection: !selected.isEmpty,
            open: { [weak self] in self?.open(entry) },
            select: { [weak self] in self?.toggleSelect(id) },
            clearSelection: { [weak self] in self?.clearSelection() },
            pick: { [weak self] in self?.pick($0) },
            pin: { [weak self] in self?.pin(entry) },
            drag: canDrag(entry) ? { [weak self] in self?.handle($0, of: id) } : nil,
            delete: { [weak self] in
                guard let self else { return }
                if self.selected.contains(id), self.selected.count > 1 {
                    self.deleteSelected(self.selected)
                } else {
                    self.delete(entry)
                }
            },
            toggleTag: { [weak self] name, add in
                guard let self else { return }
                let ids: Set<Item.ID> = self.selected.contains(id) && self.selected.count > 1 ? self.selected : [id]
                self.toggleTag(ids, name, add)
            },
            copyText: { [weak self] in self?.copyText(entry) },
            copyLink: { [weak self] in self?.copyLink(entry) },
            menuState: { [weak self] in
                self?.menuState(for: entry) ?? LibraryCardView.MenuState(isBatch: false, deleteTitle: "Delete", tags: [])
            }
        )
    }

    private func menuState(for entry: LibraryEntry) -> LibraryCardView.MenuState {
        let isBatch = selected.contains(entry.id) && selected.count > 1
        let targets = isBatch ? selected.compactMap { byID[$0] } : [entry]
        let tags = userTags.map { name -> LibraryCardView.MenuTag in
            let count = targets.filter { $0.topics.contains(name) }.count
            let state: NSControl.StateValue = count == 0 ? .off : count == targets.count ? .on : .mixed
            return LibraryCardView.MenuTag(name: name, state: state)
        }
        let deleteTitle = isBatch ? "Delete \(selected.count) Items" : "Delete"
        return LibraryCardView.MenuState(isBatch: isBatch, deleteTitle: deleteTitle, tags: tags)
    }

    private var pinned: [LibraryEntry] {
        Array(entries.prefix { $0.isPinned })
    }

    private func canDrag(_ entry: LibraryEntry) -> Bool {
        selected.isEmpty && entry.isPinned && query.allSatisfy(\.isWhitespace) && !loading.contains(entry.id) && pinned.count > 1
    }

    private func handle(_ event: LibraryCardView.Drag, of id: Item.ID) {
        switch event {
        case .began(let point):
            beginDrag(of: id, at: collectionView.convert(point, from: nil))
        case .moved(let point):
            moveDrag(of: id, to: collectionView.convert(point, from: nil))
        case .ended:
            endDrag(of: id)
        }
    }

    private func beginDrag(of id: Item.ID, at start: NSPoint) {
        let cells = dataSource?.snapshot().itemIdentifiers ?? []
        let pinned = pinned
        guard drag == nil, hasColumns, let cell = cells.firstIndex(of: .entry(id)),
              let first = pinned.first.flatMap({ cells.firstIndex(of: .entry($0.id)) }),
              (first..<first + pinned.count).contains(cell), cells.count == layout.spans.count,
              let home = layout.layoutAttributesForItem(at: IndexPath(item: cell, section: 0))?.frame
        else { return }
        var drag = Drag(id: id, cell: cell, first: first, pinned: pinned, home: home, start: start, slots: [], place: cell - first)
        drag = Drag(
            id: id, cell: cell, first: first, pinned: pinned, home: home, start: start,
            slots: pinned.indices.map { layout.frames(in: drag.order(at: $0, count: cells.count))[cell] },
            place: cell - first
        )
        self.drag = drag
        settling = nil
        layout.lifted = cell
        layout.floating = home
        layout.invalidateLayout()
        (collectionView.item(at: IndexPath(item: cell, section: 0)) as? LibraryGridItem)?.setLifted(true)
        dragging(true)
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.cancelDrag(animated: true)
            return nil
        }
    }

    private func moveDrag(of id: Item.ID, to point: NSPoint) {
        guard var drag, drag.id == id else { return }
        let frame = drag.home.offsetBy(dx: point.x - drag.start.x, dy: point.y - drag.start.y)
        layout.floating = frame
        let place = drag.slots.indices.min { first, second in
            hypot(drag.slots[first].midX - frame.midX, drag.slots[first].midY - frame.midY)
                < hypot(drag.slots[second].midX - frame.midX, drag.slots[second].midY - frame.midY)
        } ?? drag.place
        if place != drag.place {
            drag.place = place
            self.drag = drag
            layout.shift(to: drag.order(at: place, count: layout.spans.count))
            startAnimation()
        } else {
            layout.invalidateLayout()
        }
    }

    private func endDrag(of id: Item.ID) {
        guard let drag, drag.id == id else { return }
        finishDrag()
        settling = id
        layout.release()
        startAnimation()
        dragging(false)
        guard drag.place != drag.origin else {
            layout.shift(to: nil)
            return
        }
        var others = drag.pinned
        let entry = others.remove(at: drag.origin)
        move(entry, drag.place > 0 ? others[drag.place - 1] : nil, drag.place < others.count ? others[drag.place] : nil)
    }

    private func cancelDrag(animated: Bool) {
        guard drag != nil else { return }
        finishDrag()
        layout.release()
        layout.shift(to: nil)
        if animated {
            settling = nil
            startAnimation()
        } else {
            layout.progress = 1
            layout.lifted = nil
            layout.invalidateLayout()
        }
        dragging(false)
    }

    private func finishDrag() {
        if let drag {
            (collectionView.item(at: IndexPath(item: drag.cell, section: 0)) as? LibraryGridItem)?.setLifted(false)
        }
        drag = nil
        if let escape {
            NSEvent.removeMonitor(escape)
        }
        escape = nil
    }

    private func configure(_ item: SimilarHeaderGridItem) {
        let collapsed = twoRowCount(in: entries)
        let extra = entries.count - collapsed
        let action: (title: String, expanded: Bool, perform: () -> Void)? =
            if extra > 0 {
                (isMatchesExpanded ? "Show less" : "Show \(extra) more", isMatchesExpanded, { [weak self] in self?.toggleMatches() })
            } else {
                nil
            }
        item.configure(SimilarHeader(count: similar.count, isLoading: isSimilarLoading, action: action))
    }

    private func reconfigureVisibleItems() {
        for indexPath in collectionView.indexPathsForVisibleItems() {
            switch dataSource?.itemIdentifier(for: indexPath) {
            case .entry(let id):
                if let item = collectionView.item(at: indexPath) as? LibraryGridItem {
                    configure(item, id: id)
                }
            case .noMatches:
                (collectionView.item(at: indexPath) as? NoMatchesGridItem)?.configure(query: query)
            case .similarHeader:
                if let item = collectionView.item(at: indexPath) as? SimilarHeaderGridItem {
                    configure(item)
                }
            default:
                continue
            }
        }
    }

    private func updateColumnCount() {
        let fitted = LibraryGridLayout.columnCount(for: scrollView.contentSize.width)
        guard fitted != layout.columns || !hasColumns else { return }
        cancelDrag(animated: false)
        let hadColumns = hasColumns
        layout.transition(to: fitted)
        if !hadColumns {
            layout.progress = 1
            hasColumns = view.window != nil
        }
        applyGrid(sameContext: false)
        if hadColumns {
            startAnimation()
        } else {
            layout.invalidateLayout()
        }
    }

    private func startAnimation() {
        animationStart = CACurrentMediaTime()
        if displayLink == nil {
            let link = view.displayLink(target: self, selector: #selector(stepAnimation))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        layout.invalidateLayout()
    }

    @objc private func stepAnimation(_ link: CADisplayLink) {
        layout.progress = min(max((CACurrentMediaTime() - animationStart) / Self.animationDuration, 0), 1)
        layout.invalidateLayout()
        if layout.progress >= 1 {
            displayLink?.invalidate()
            displayLink = nil
            if drag == nil, layout.lifted != nil {
                settling = nil
                layout.lifted = nil
                layout.invalidateLayout()
            }
            refreshHover()
        }
    }

    @objc private func scrollBoundsDidChange(_ notification: Notification) {
        prefetchNeighbors()
        refreshHover()
    }

    override func mouseMoved(with event: NSEvent) {
        refreshHover()
    }

    override func mouseEntered(with event: NSEvent) {
        refreshHover()
    }

    override func mouseExited(with event: NSEvent) {
        refreshHover()
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if !selected.isEmpty {
            clearSelection()
        }
    }

    private func refreshHover() {
        let pointed = LibraryCardView.viewUnderPointer(in: view.window)
        for item in collectionView.visibleItems() {
            (item as? LibraryGridItem)?.hover(over: pointed)
        }
    }

    private func schedulePrefetch() {
        scheduledPrefetch?.cancel()
        scheduledPrefetch = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled else { return }
            self?.prefetchNeighbors()
        }
    }

    private func cancelPrefetching() {
        scheduledPrefetch?.cancel()
        scheduledPrefetch = nil
        for task in prefetching.values {
            task.cancel()
        }
        prefetching.removeAll()
    }

    private func prefetchNeighbors() {
        let visible = scrollView.contentView.bounds
        guard visible.width > 0, visible.height > 0 else { return }
        let margin = (LibraryGridLayout.rowHeight + LibraryGridLayout.gap) * 2
        let expanded = visible.insetBy(dx: 0, dy: -margin)
        var candidates: [(key: String, file: FileID, maxSide: Int, distance: CGFloat)] = []
        var seen = Set<String>()
        for attributes in layout.layoutAttributesForElements(in: expanded) {
            guard !attributes.frame.intersects(visible),
                  let indexPath = attributes.indexPath,
                  case .entry(let id) = dataSource?.itemIdentifier(for: indexPath),
                  let entry = byID[id],
                  entry.kind == .screen,
                  let file = entry.picture?.file
            else { continue }
            let maxSide = entry.isTall ? 900 : 600
            let key = "\(file.rawValue)-\(maxSide)"
            guard seen.insert(key).inserted, ImageCache.image(for: file, maxSide: maxSide) == nil else { continue }
            let distance: CGFloat
            if attributes.frame.minY >= visible.maxY {
                distance = attributes.frame.minY - visible.maxY
            } else if attributes.frame.maxY <= visible.minY {
                distance = visible.minY - attributes.frame.maxY
            } else {
                distance = 0
            }
            candidates.append((key, file, maxSide, distance))
        }
        candidates.sort { $0.distance < $1.distance }
        if candidates.count > Self.prefetchLimit {
            candidates.removeSubrange(Self.prefetchLimit...)
        }
        let wanted = Set(candidates.map(\.key))
        for key in Array(prefetching.keys) where !wanted.contains(key) {
            prefetching.removeValue(forKey: key)?.cancel()
        }
        for item in candidates where prefetching[item.key] == nil {
            let library = self.library
            let key = item.key
            let file = item.file
            let maxSide = item.maxSide
            prefetching[key] = Task(priority: .utility) { [weak self] in
                await ImageCache.prefetch(file: file, maxSide: maxSide, from: library)
                guard !Task.isCancelled else { return }
                self?.prefetching.removeValue(forKey: key)
            }
        }
    }
}

@MainActor
final class LibraryGridLayout: NSCollectionViewLayout {
    static let margin: CGFloat = 32
    static let gap: CGFloat = 18
    static let rowHeight: CGFloat = 228
    static let minimumWidth: CGFloat = 240
    static let topInset: CGFloat = 24
    static let bottomInset: CGFloat = 78
    static let headerHeight: CGFloat = 66
    static let headerTopGap: CGFloat = 14
    static let headerBottomGap: CGFloat = 14
    private static let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 1), endControlPoint: UnitPoint(x: 0.32, y: 1))

    private struct Placement {
        var frames: [CGRect] = []
        var height: CGFloat = 0
    }

    private struct Origin {
        var frames: [CGRect?]
        var height: CGFloat

        init(_ placement: Placement) {
            frames = placement.frames
            height = placement.height
        }

        init(frames: [CGRect?], height: CGFloat) {
            self.frames = frames
            self.height = height
        }
    }

    var spans: [Int] = []
    var headerAt: Int?
    var progress: CGFloat = 1
    var order: [Int]?
    var floating: CGRect?
    var lifted: Int?
    private(set) var columns = 1
    private var fromColumns = 1
    private var source: Origin?
    private var placement = Placement()
    private var contentSize = NSSize.zero

    static func columnCount(for width: CGFloat) -> Int {
        let inner = max(width - margin * 2, minimumWidth)
        return max(1, Int((inner + gap) / (minimumWidth + gap)))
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
        Self.place(spans: spans, in: order, headerAt: headerAt, columns: columns, width: width).frames
    }

    private var width: CGFloat {
        collectionView?.enclosingScrollView?.contentSize.width ?? collectionView?.bounds.width ?? 0
    }

    func carry(from origins: [Int?]) {
        let frames = placement.frames
        source = Origin(
            frames: origins.map { origin in origin.flatMap { frames.indices.contains($0) ? frames[$0] : nil } },
            height: placement.height
        )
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
        let width = width
        let scale = collectionView.window?.backingScaleFactor ?? 2
        let order = order.flatMap { $0.count == count ? $0 : nil } ?? Array(0..<count)
        let target = Self.place(spans: spans, in: order, headerAt: headerAt, columns: columns, width: width)
        if progress < 1 {
            let from = source ?? Origin(Self.place(spans: spans, in: order, headerAt: headerAt, columns: fromColumns, width: width))
            let t = Self.curve.value(at: progress)
            placement = Placement(
                frames: target.frames.enumerated().map { index, to in
                    Self.aligned(Self.interpolate((from.frames.indices.contains(index) ? from.frames[index] : nil) ?? to, to, t), scale: scale)
                },
                height: from.height + (target.height - from.height) * t
            )
        } else {
            placement = Placement(frames: target.frames.map { Self.aligned($0, scale: scale) }, height: target.height)
        }
        if let floating, let lifted, placement.frames.indices.contains(lifted) {
            placement.frames[lifted] = Self.aligned(floating, scale: scale)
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
        attributes.zIndex = indexPath.item == lifted ? 1 : 0
        return attributes
    }

    private static func place(spans: [Int], in order: [Int], headerAt: Int?, columns: Int, width: CGFloat) -> Placement {
        guard order.count == spans.count else {
            return place(spans: spans, headerAt: headerAt, columns: columns, width: width)
        }
        let placed = place(spans: order.map { spans[$0] }, headerAt: headerAt, columns: columns, width: width)
        var frames = placed.frames
        for (slot, index) in order.enumerated() {
            frames[index] = placed.frames[slot]
        }
        return Placement(frames: frames, height: placed.height)
    }

    private static func place(spans: [Int], headerAt: Int?, columns: Int, width: CGFloat) -> Placement {
        let inner = max(width - margin * 2, minimumWidth)
        let itemWidth = (inner - gap * CGFloat(columns - 1)) / CGFloat(columns)
        var frames = Array(repeating: CGRect.zero, count: spans.count)
        var top = topInset

        func pack(_ slice: ArraySlice<Int>) {
            guard !slice.isEmpty else { return }
            let bands = GridPacking.bands(spans: Array(slice), columns: columns)
            for band in bands {
                for cell in band.cells {
                    frames[slice.startIndex + cell.index] = CGRect(
                        x: margin + CGFloat(cell.column) * (itemWidth + gap),
                        y: top + CGFloat(cell.row) * (rowHeight + gap),
                        width: itemWidth,
                        height: height(rows: cell.rows)
                    )
                }
                top += height(rows: band.rows) + gap
            }
            top -= gap
        }

        if let split = headerAt, split >= 0, split < spans.count {
            if split == 1, spans[0] < 0 {
                frames[0] = CGRect(x: margin, y: topInset, width: inner, height: height(rows: 2))
            } else if split > 0 {
                pack(spans[0..<split])
            }
            top = max(top, topInset + height(rows: 2)) + headerTopGap
            frames[split] = CGRect(x: margin, y: top, width: inner, height: headerHeight)
            top += headerHeight
            let tail = spans[(split + 1)...]
            if !tail.isEmpty {
                top += headerBottomGap
                pack(tail)
            }
        } else {
            pack(spans[...])
        }
        return Placement(frames: frames, height: top + bottomInset)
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

    private let cardView = LibraryCardView()

    override func loadView() {
        view = cardView
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cardView.prepareForReuse()
    }

    func configure(
        entry: LibraryEntry, library: Library, query: String, tag: String?, isLoading: Bool,
        isSelected: Bool, hasSelection: Bool,
        open: @escaping () -> Void, select: @escaping () -> Void, clearSelection: @escaping () -> Void,
        pick: @escaping (String) -> Void, pin: @escaping () -> Void,
        drag: ((LibraryCardView.Drag) -> Void)?, delete: @escaping () -> Void,
        toggleTag: @escaping (String, Bool) -> Void,
        copyText: @escaping () -> Void, copyLink: @escaping () -> Void,
        menuState: @escaping () -> LibraryCardView.MenuState
    ) {
        cardView.configure(
            entry: entry, library: library, query: query, tag: tag, isLoading: isLoading,
            isSelected: isSelected, hasSelection: hasSelection,
            open: open, select: select, clearSelection: clearSelection,
            pick: pick, pin: pin, drag: drag, delete: delete,
            toggleTag: toggleTag, copyText: copyText, copyLink: copyLink, menuState: menuState
        )
    }

    func setLifted(_ isLifted: Bool) {
        cardView.setLifted(isLifted)
    }

    func hover(over pointed: NSView?) {
        cardView.hover(over: pointed)
    }
}

@MainActor
final class NewNoteGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("NewNoteGridItem")

    private var hosting: NSHostingView<NewNoteCard>?

    override func loadView() {
        view = StillView()
    }

    func configure(_ card: NewNoteCard) {
        if let hosting {
            hosting.rootView = card
            return
        }
        let hosting = NSHostingView(rootView: card)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        self.hosting = hosting
    }
}

@MainActor
final class NoMatchesGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("NoMatchesGridItem")

    private var hosting: NSHostingView<NoMatchesNotice>?

    override func loadView() {
        view = StillView()
    }

    func configure(query: String) {
        let notice = NoMatchesNotice(query: query.trimmingCharacters(in: .whitespaces))
        if let hosting {
            hosting.rootView = notice
            return
        }
        let hosting = NSHostingView(rootView: notice)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        self.hosting = hosting
    }
}

struct NoMatchesNotice: View {
    let query: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No exact matches")
                .font(.system(size: 32, weight: .bold))
                .kerning(-1.1)
            Text("Nothing directly mentions \(Text(query).foregroundStyle(.primary)).")
                .font(.system(size: 15, weight: .semibold))
                .kerning(-0.2)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 46)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct SimilarHeader: View {
    let count: Int
    let isLoading: Bool
    let action: (title: String, expanded: Bool, perform: () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let action {
                Button(action: action.perform) {
                    HStack(spacing: 4) {
                        Text(action.title)
                        Image(systemName: action.expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                }
                .buttonStyle(.quiet)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
                .padding(.bottom, 16)
            }
            HStack(spacing: 8) {
                Text("Similar")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.gray)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

@MainActor
final class SimilarHeaderGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("SimilarHeaderGridItem")

    private var hosting: NSHostingView<SimilarHeader>?

    override func loadView() {
        view = StillView()
    }

    func configure(_ header: SimilarHeader) {
        if let hosting {
            hosting.rootView = header
            return
        }
        let hosting = NSHostingView(rootView: header)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        self.hosting = hosting
    }
}

private final class LibraryCollectionView: NSCollectionView {
    var onBackgroundClick: () -> Void = {}

    override var acceptsFirstResponder: Bool { false }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        onBackgroundClick()
    }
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
