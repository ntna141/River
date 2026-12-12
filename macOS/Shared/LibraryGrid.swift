import AppKit
import RiverCore
import RiverKit
import SwiftUI

struct LibraryGrid: NSViewControllerRepresentable {
    enum Presentation: Equatable {
        struct Row: Equatable {
            let cardSize: CGSize
            let topInset: CGFloat
            let bottomInset: CGFloat
            let edgeInset: CGFloat
            let spacing: CGFloat

            var height: CGFloat {
                cardSize.height + topInset + bottomInset
            }
        }

        struct Grid: Equatable {
            let margin: CGFloat
            let gap: CGFloat
            let rowHeight: CGFloat
            let minimumWidth: CGFloat
            let topInset: CGFloat
            let bottomInset: CGFloat
            let headerHeight: CGFloat
            let headerTopGap: CGFloat
            let headerBottomGap: CGFloat
            let collapsedRows: Int
            let cardInset: CGFloat

            static let library = Grid(
                margin: 32, gap: 18, rowHeight: 228, minimumWidth: 240, topInset: 24, bottomInset: 82,
                headerHeight: 66, headerTopGap: 14, headerBottomGap: 14, collapsedRows: 2, cardInset: 20
            )

            static let compact = Grid(
                margin: 16, gap: 12, rowHeight: 192, minimumWidth: 168, topInset: 10, bottomInset: 76,
                headerHeight: 66, headerTopGap: 14, headerBottomGap: 14, collapsedRows: 2, cardInset: 14
            )

            static let compactWidth: CGFloat = 700

            func span(of entry: LibraryEntry) -> Int {
                entry.isTall && collapsedRows > 1 ? 2 : 1
            }

            func height(rows: Int) -> CGFloat {
                rowHeight * CGFloat(rows) + gap * CGFloat(rows - 1)
            }
        }

        case grid
        case row(Row)

        var grid: Grid {
            .library
        }

        func grid(in width: CGFloat) -> Grid {
            width < Grid.compactWidth ? .compact : .library
        }

        static let notchRow = Row(
            cardSize: CGSize(width: 200, height: 158),
            topInset: 12,
            bottomInset: 10,
            edgeInset: 22,
            spacing: 12
        )

        var row: Row? {
            if case .row(let row) = self { row } else { nil }
        }
    }

    let presentation: Presentation
    let entries: [LibraryEntry]
    let similar: [LibraryEntry]
    let isSimilarLoading: Bool
    let isMatchesExpanded: Bool
    let fetchImage: @Sendable (FileID, Int) async -> CGImage?
    let query: String
    let tag: String?
    let loading: Set<Item.ID>
    let selected: Set<Item.ID>
    let isSelecting: Bool
    let userTags: [String]
    let allowsSelection: Bool
    let allowsPinDrag: Bool
    let open: (LibraryEntry) -> Void
    let openBeside: ((LibraryEntry) -> Void)?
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
    let copyImage: (LibraryEntry) -> Void
    let copyLink: (LibraryEntry) -> Void
    let loadMore: () -> Void
    let toggleMatches: () -> Void
    let moreTitle: String?
    let openMore: () -> Void
    let create: (() -> Void)?

    init(
        presentation: Presentation = .grid,
        entries: [LibraryEntry],
        similar: [LibraryEntry] = [],
        isSimilarLoading: Bool = false,
        isMatchesExpanded: Bool = false,
        fetchImage: @escaping @Sendable (FileID, Int) async -> CGImage?,
        query: String,
        tag: String? = nil,
        loading: Set<Item.ID> = [],
        selected: Set<Item.ID> = [],
        isSelecting: Bool = false,
        userTags: [String],
        allowsSelection: Bool = true,
        allowsPinDrag: Bool = true,
        open: @escaping (LibraryEntry) -> Void,
        openBeside: ((LibraryEntry) -> Void)? = nil,
        toggleSelect: @escaping (Item.ID) -> Void = { _ in },
        clearSelection: @escaping () -> Void = {},
        pick: @escaping (String) -> Void = { _ in },
        pin: @escaping (LibraryEntry) -> Void,
        move: @escaping (_ entry: LibraryEntry, _ previous: LibraryEntry?, _ next: LibraryEntry?) -> Void = { _, _, _ in },
        dragging: @escaping (Bool) -> Void = { _ in },
        delete: @escaping (LibraryEntry) -> Void,
        deleteSelected: @escaping (Set<Item.ID>) -> Void = { _ in },
        toggleTag: @escaping (Set<Item.ID>, String, Bool) -> Void,
        copyText: @escaping (LibraryEntry) -> Void,
        copyImage: @escaping (LibraryEntry) -> Void,
        copyLink: @escaping (LibraryEntry) -> Void,
        loadMore: @escaping () -> Void = {},
        toggleMatches: @escaping () -> Void = {},
        moreTitle: String? = nil,
        openMore: @escaping () -> Void = {},
        create: (() -> Void)? = nil
    ) {
        self.presentation = presentation
        self.entries = entries
        self.similar = similar
        self.isSimilarLoading = isSimilarLoading
        self.isMatchesExpanded = isMatchesExpanded
        self.fetchImage = fetchImage
        self.query = query
        self.tag = tag
        self.loading = loading
        self.selected = selected
        self.isSelecting = isSelecting
        self.userTags = userTags
        self.allowsSelection = allowsSelection
        self.allowsPinDrag = allowsPinDrag
        self.open = open
        self.openBeside = openBeside
        self.toggleSelect = toggleSelect
        self.clearSelection = clearSelection
        self.pick = pick
        self.pin = pin
        self.move = move
        self.dragging = dragging
        self.delete = delete
        self.deleteSelected = deleteSelected
        self.toggleTag = toggleTag
        self.copyText = copyText
        self.copyImage = copyImage
        self.copyLink = copyLink
        self.loadMore = loadMore
        self.toggleMatches = toggleMatches
        self.moreTitle = moreTitle
        self.openMore = openMore
        self.create = create
    }

    init(
        entries: [LibraryEntry],
        similar: [LibraryEntry],
        isSimilarLoading: Bool,
        isMatchesExpanded: Bool,
        library: Library,
        query: String,
        tag: String?,
        loading: Set<Item.ID>,
        selected: Set<Item.ID>,
        isSelecting: Bool,
        userTags: [String],
        open: @escaping (LibraryEntry) -> Void,
        openBeside: ((LibraryEntry) -> Void)?,
        toggleSelect: @escaping (Item.ID) -> Void,
        clearSelection: @escaping () -> Void,
        pick: @escaping (String) -> Void,
        pin: @escaping (LibraryEntry) -> Void,
        move: @escaping (_ entry: LibraryEntry, _ previous: LibraryEntry?, _ next: LibraryEntry?) -> Void,
        dragging: @escaping (Bool) -> Void,
        delete: @escaping (LibraryEntry) -> Void,
        deleteSelected: @escaping (Set<Item.ID>) -> Void,
        toggleTag: @escaping (Set<Item.ID>, String, Bool) -> Void,
        copyText: @escaping (LibraryEntry) -> Void,
        copyImage: @escaping (LibraryEntry) -> Void,
        copyLink: @escaping (LibraryEntry) -> Void,
        loadMore: @escaping () -> Void,
        toggleMatches: @escaping () -> Void,
        create: (() -> Void)?
    ) {
        self.init(
            presentation: .grid,
            entries: entries,
            similar: similar,
            isSimilarLoading: isSimilarLoading,
            isMatchesExpanded: isMatchesExpanded,
            fetchImage: { file, maxSide in try? await library.thumbnail(of: file, maxSide: maxSide) },
            query: query,
            tag: tag,
            loading: loading,
            selected: selected,
            isSelecting: isSelecting,
            userTags: userTags,
            allowsSelection: true,
            allowsPinDrag: true,
            open: open,
            openBeside: openBeside,
            toggleSelect: toggleSelect,
            clearSelection: clearSelection,
            pick: pick,
            pin: pin,
            move: move,
            dragging: dragging,
            delete: delete,
            deleteSelected: deleteSelected,
            toggleTag: toggleTag,
            copyText: copyText,
            copyImage: copyImage,
            copyLink: copyLink,
            loadMore: loadMore,
            toggleMatches: toggleMatches,
            create: create
        )
    }

    func makeNSViewController(context: Context) -> LibraryGridController {
        LibraryGridController(presentation: presentation, fetchImage: fetchImage)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: LibraryGridController, context: Context) -> CGSize? {
        if let row = presentation.row {
            return CGSize(width: proposal.width ?? row.cardSize.width + row.edgeInset * 2, height: row.height)
        }
        return proposal.replacingUnspecifiedDimensions()
    }

    func updateNSViewController(_ controller: LibraryGridController, context: Context) {
        controller.fetchImage = fetchImage
        controller.allowsSelection = allowsSelection
        controller.allowsPinDrag = allowsPinDrag
        controller.open = open
        controller.openBeside = openBeside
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
        controller.copyImage = copyImage
        controller.copyLink = copyLink
        controller.loadMore = loadMore
        controller.toggleMatches = toggleMatches
        controller.create = create ?? {}
        controller.openMore = openMore
        controller.update(
            entries: entries, similar: similar, isSimilarLoading: isSimilarLoading,
            isMatchesExpanded: isMatchesExpanded, query: query, tag: tag, loading: loading,
            selected: selected, isSelecting: isSelecting, userTags: userTags, showsCreate: create != nil, moreTitle: moreTitle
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
        case more
    }

    var fetchImage: @Sendable (FileID, Int) async -> CGImage?
    var allowsSelection = true
    var allowsPinDrag = true
    var open: (LibraryEntry) -> Void = { _ in }
    var openBeside: ((LibraryEntry) -> Void)?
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
    var copyImage: (LibraryEntry) -> Void = { _ in }
    var copyLink: (LibraryEntry) -> Void = { _ in }
    var loadMore: () -> Void = {}
    var toggleMatches: () -> Void = {}
    var openMore: () -> Void = {}
    var create: () -> Void = {}

    private let presentation: LibraryGrid.Presentation
    private let scrollView: LibraryScrollView
    private let collectionView = LibraryCollectionView()
    private let layout: LibraryGridLayout
    private var dataSource: NSCollectionViewDiffableDataSource<Int, Cell>?
    private var entries: [LibraryEntry] = []
    private var similar: [LibraryEntry] = []
    private var byID: [Item.ID: LibraryEntry] = [:]
    private var query = ""
    private var tag: String?
    private var loading: Set<Item.ID> = []
    private var selected: Set<Item.ID> = []
    private var isSelecting = false
    private var userTags: [String] = []
    private var showsCreate = false
    private var moreTitle: String?
    private var isSimilarLoading = false
    private var isMatchesExpanded = false
    private var hasLayout = false
    private var displayLink: CADisplayLink?
    private var animationStart: CFTimeInterval = 0
    private var prefetching: [String: Task<Void, Never>] = [:]
    private var scheduledPrefetch: Task<Void, Never>?
    private var idleTrimTask: Task<Void, Never>?
    private var lastPrefetchOffset: CGFloat = -.greatestFiniteMagnitude
    private var isLiveScrolling = false
    private weak var hoveredItem: LibraryGridItem?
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

    init(presentation: LibraryGrid.Presentation, fetchImage: @escaping @Sendable (FileID, Int) async -> CGImage?) {
        self.presentation = presentation
        self.fetchImage = fetchImage
        self.layout = LibraryGridLayout(presentation: presentation)
        self.scrollView = presentation.row != nil ? HorizontalLibraryScrollView() : LibraryScrollView(isHorizontal: false)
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
        collectionView.layerContentsRedrawPolicy = .never
        collectionView.register(LibraryGridItem.self, forItemWithIdentifier: LibraryGridItem.identifier)
        collectionView.register(NewNoteGridItem.self, forItemWithIdentifier: NewNoteGridItem.identifier)
        collectionView.register(MoreGridItem.self, forItemWithIdentifier: MoreGridItem.identifier)
        collectionView.register(NoMatchesGridItem.self, forItemWithIdentifier: NoMatchesGridItem.identifier)
        collectionView.register(SimilarHeaderGridItem.self, forItemWithIdentifier: SimilarHeaderGridItem.identifier)
        collectionView.delegate = self
        collectionView.onBackgroundClick = { [weak self] in
            guard let self, self.isSelecting || !self.selected.isEmpty else { return }
            self.clearSelection()
        }

        scrollView.documentView = collectionView
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        if presentation.row != nil {
            scrollView.horizontalScroller = HiddenHorizontalScroller()
            scrollView.hasHorizontalScroller = true
            scrollView.hasVerticalScroller = false
            scrollView.scrollerStyle = .overlay
            scrollView.verticalScrollElasticity = .none
            scrollView.horizontalScrollElasticity = .allowed
        } else {
            scrollView.verticalScroller = HiddenScroller()
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = false
        }
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self
        ))
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrollBoundsDidChange),
            name: NSView.boundsDidChangeNotification, object: scrollView.contentView
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(willStartLiveScroll),
            name: NSScrollView.willStartLiveScrollNotification, object: scrollView
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(didEndLiveScroll),
            name: NSScrollView.didEndLiveScrollNotification, object: scrollView
        )
        view = scrollView

        dataSource = NSCollectionViewDiffableDataSource(collectionView: collectionView) { [unowned self] collectionView, indexPath, cell in
            switch cell {
            case .create:
                let item = collectionView.makeItem(withIdentifier: NewNoteGridItem.identifier, for: indexPath)
                (item as? NewNoteGridItem)?.configure { [weak self] in self?.create() }
                return item
            case .more:
                let item = collectionView.makeItem(withIdentifier: MoreGridItem.identifier, for: indexPath)
                (item as? MoreGridItem)?.configure(MoreCard(title: moreTitle ?? "") { [weak self] in self?.openMore() })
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
        if presentation.row != nil {
            if !hasLayout, view.window != nil {
                hasLayout = true
            }
            scrollView.updateFade()
        } else {
            updateColumnCount()
            fitCards()
        }
        prefetchNeighbors()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if presentation.row != nil {
            hasLayout = true
            scrollView.updateFade()
        }
        prefetchNeighbors()
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        idleTrimTask?.cancel()
        idleTrimTask = nil
        isLiveScrolling = false
        cancelPrefetching()
        cancelDrag(animated: false)
    }

    func update(
        entries newEntries: [LibraryEntry], similar newSimilar: [LibraryEntry], isSimilarLoading: Bool,
        isMatchesExpanded: Bool, query: String, tag: String?, loading: Set<Item.ID>,
        selected: Set<Item.ID>, isSelecting: Bool = false, userTags: [String], showsCreate: Bool, moreTitle: String? = nil
    ) {
        var seen = Set<Item.ID>()
        let uniqueEntries = newEntries.filter { seen.insert($0.id).inserted }
        let uniqueSimilar = newSimilar.filter { seen.insert($0.id).inserted }
        let gridChanged = uniqueEntries != entries || uniqueSimilar != similar || isSimilarLoading != self.isSimilarLoading
            || isMatchesExpanded != self.isMatchesExpanded || query != self.query || tag != self.tag
            || loading != self.loading || showsCreate != self.showsCreate || moreTitle != self.moreTitle
        let selectionChanged = selected != self.selected || isSelecting != self.isSelecting || userTags != self.userTags
        guard gridChanged || selectionChanged else { return }
        self.selected = selected
        self.isSelecting = isSelecting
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
        self.moreTitle = moreTitle
        applyGrid(sameContext: sameContext, expandedChanged: expandedChanged)
    }

    private func applyGrid(sameContext: Bool = true, expandedChanged: Bool = false) {
        var cells: [Cell]
        var spans: [Int]
        let headerAt: Int?
        if presentation.row != nil {
            cells = entries.map { .entry($0.id) } + (moreTitle == nil ? [] : [.more])
            spans = Array(repeating: 1, count: cells.count)
            headerAt = nil
        } else {
            let showsSimilar = !query.allSatisfy(\.isWhitespace)
            let showsNoMatches = showsSimilar && entries.isEmpty && !showsCreate
            let collapsed = twoRowCount(in: entries)
            let shownMatches = showsSimilar && !isMatchesExpanded ? Array(entries.prefix(collapsed)) : entries
            cells = (showsCreate ? [.create] : []) + (showsNoMatches ? [.noMatches] : []) + shownMatches.map { .entry($0.id) }
            spans = (showsCreate ? [1] : []) + (showsNoMatches ? [-1] : []) + shownMatches.map(presentation.grid.span(of:))
            if showsSimilar {
                headerAt = cells.count
                cells.append(.similarHeader)
                spans.append(0)
                cells += similar.map { .entry($0.id) }
                spans += similar.map(presentation.grid.span(of:))
            } else {
                headerAt = nil
            }
        }
        let previous = dataSource?.snapshot().itemIdentifiers ?? []
        let cellsChanged = cells != previous
        if cellsChanged {
            cancelDrag(animated: false)
        }
        let removing =
            cellsChanged && hasLayout && sameContext
            && cells.count < previous.count && Set(cells).isSubset(of: previous)
        let reordering =
            cellsChanged && hasLayout && sameContext
            && cells.count == previous.count && Set(cells) == Set(previous)
        let animate = removing || reordering || (expandedChanged && hasLayout && sameContext)
        if animate {
            let origins = Dictionary(previous.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            layout.carry(from: cells.map { origins[$0] })
        }
        if !sameContext {
            cancelPrefetching()
        }
        let pureAppend = cellsChanged && !animate && sameContext && !previous.isEmpty
            && cells.count > previous.count && cells.starts(with: previous)
        let spansChanged = spans != layout.spans || headerAt != layout.headerAt
        if spansChanged {
            layout.spans = spans
            layout.headerAt = headerAt
            if !pureAppend {
                layout.invalidateLayout()
            }
        }
        if cellsChanged {
            layout.order = nil
            layout.lifted = animate ? settling.flatMap { cells.firstIndex(of: .entry($0)) } : nil
            var snapshot = NSDiffableDataSourceSnapshot<Int, Cell>()
            snapshot.appendSections([0])
            snapshot.appendItems(cells, toSection: 0)
            if pureAppend {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    dataSource?.apply(snapshot, animatingDifferences: true)
                }
            } else {
                dataSource?.apply(snapshot, animatingDifferences: false)
            }
        }
        if !sameContext, presentation.row != nil {
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        if animate {
            startAnimation()
        }
        if !pureAppend {
            reconfigureVisibleItems()
        }
        scrollView.updateFade()
        if cellsChanged || spansChanged {
            schedulePrefetch()
        } else {
            prefetchNeighbors()
        }
    }

    private func twoRowCount(in list: [LibraryEntry]) -> Int {
        let columns = max(layout.columns, 1)
        let limit = presentation.grid.collapsedRows
        var taken = Array(repeating: Array(repeating: false, count: columns), count: limit)
        var count = 0
        for entry in list {
            let rows = presentation.grid.span(of: entry)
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

    func collectionView(
        _ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath
    ) {
        (item as? LibraryGridItem)?.willDisplay()
        let showsSimilar = presentation.row == nil && !query.allSatisfy(\.isWhitespace)
        guard !showsSimilar || isMatchesExpanded else { return }
        let total = dataSource?.snapshot().numberOfItems ?? 0
        let threshold = presentation.row != nil ? 3 : layout.columns * 3
        guard indexPath.item >= total - threshold else { return }
        Task { [weak self] in
            self?.loadMore()
        }
    }

    func collectionView(
        _ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath
    ) {
        if let gridItem = item as? LibraryGridItem {
            if hoveredItem === gridItem {
                gridItem.hover(at: nil)
                hoveredItem = nil
            }
            gridItem.didEndDisplaying()
        }
    }

    private func configure(_ item: LibraryGridItem, id: Item.ID) {
        guard let entry = byID[id] else { return }
        item.setInset(cardInset)
        item.configure(
            entry: entry, fetchImage: fetchImage, query: query, tag: tag, isLoading: loading.contains(id),
            isSelected: selected.contains(id), hasSelection: isSelecting || !selected.isEmpty,
            open: { [weak self] in self?.open(entry) },
            openBeside: openBeside == nil ? nil : { [weak self] in self?.openBeside?(entry) },
            select: allowsSelection ? { [weak self] in self?.toggleSelect(id) } : { [weak self] in self?.open(entry) },
            clearSelection: { [weak self] in
                guard let self else { return }
                if self.isSelecting {
                    self.toggleSelect(id)
                } else {
                    self.clearSelection()
                }
            },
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
            copyImage: { [weak self] in self?.copyImage(entry) },
            copyLink: { [weak self] in self?.copyLink(entry) },
            menuState: { [weak self] in
                self?.menuState(for: entry) ?? LibraryCardView.MenuState(isBatch: false, deleteTitle: "Delete", removeTag: nil, tags: [])
            }
        )
    }

    private func menuState(for entry: LibraryEntry) -> LibraryCardView.MenuState {
        LibraryCardView.MenuState.make(for: entry, selected: selected, byID: byID, activeTag: tag, userTags: userTags)
    }

    private var pinned: [LibraryEntry] {
        Array(entries.prefix { $0.isPinned })
    }

    private func canDrag(_ entry: LibraryEntry) -> Bool {
        allowsPinDrag && selected.isEmpty && entry.isPinned && query.allSatisfy(\.isWhitespace) && !loading.contains(entry.id) && pinned.count > 1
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
        guard drag == nil, hasLayout, let cell = cells.firstIndex(of: .entry(id)),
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
        let dy = presentation.row != nil ? 0 : point.y - drag.start.y
        let frame = drag.home.offsetBy(dx: point.x - drag.start.x, dy: dy)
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

    private var cardInset: CGFloat {
        presentation.row != nil
            ? presentation.grid.cardInset
            : presentation.grid(in: scrollView.contentSize.width).cardInset
    }

    private func fitCards() {
        let inset = cardInset
        for item in collectionView.visibleItems() {
            (item as? LibraryGridItem)?.setInset(inset)
        }
    }

    private func updateColumnCount() {
        let fitted = layout.columnCount(for: scrollView.contentSize.width)
        guard fitted != layout.columns || !hasLayout else { return }
        cancelDrag(animated: false)
        let hadLayout = hasLayout
        layout.transition(to: fitted)
        if !hadLayout {
            layout.progress = 1
            hasLayout = view.window != nil
        }
        applyGrid(sameContext: false)
        if hadLayout {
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
        scrollView.updateFade()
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

    @objc private func willStartLiveScroll(_ notification: Notification) {
        isLiveScrolling = true
        idleTrimTask?.cancel()
        idleTrimTask = nil
        if let hoveredItem {
            hoveredItem.hover(at: nil)
            self.hoveredItem = nil
        }
    }

    @objc private func didEndLiveScroll(_ notification: Notification) {
        isLiveScrolling = false
        prefetchNeighbors()
        refreshHover()
        scheduleIdleTrim()
    }

    @objc private func scrollBoundsDidChange(_ notification: Notification) {
        scrollView.updateFade()
        let offset = presentation.row != nil ? scrollView.contentView.bounds.minX : scrollView.contentView.bounds.minY
        if abs(offset - lastPrefetchOffset) >= 240 {
            prefetchNeighbors()
        }
        if !isLiveScrolling {
            refreshHover()
            scheduleIdleTrim()
        }
    }

    private func scheduleIdleTrim() {
        idleTrimTask?.cancel()
        idleTrimTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, !self.isLiveScrolling else { return }
            ImageCache.trimToIdle()
            LibraryCardView.trimCaches()
        }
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
        if isSelecting || !selected.isEmpty {
            clearSelection()
        }
    }

    private func refreshHover() {
        guard let window = view.window, window.isKeyWindow else {
            if let hoveredItem {
                hoveredItem.hover(at: nil)
                self.hoveredItem = nil
            }
            return
        }
        let windowPoint = window.mouseLocationOutsideOfEventStream
        let inScroll = scrollView.convert(windowPoint, from: nil)
        guard scrollView.bounds.contains(inScroll) else {
            if let hoveredItem {
                hoveredItem.hover(at: nil)
                self.hoveredItem = nil
            }
            return
        }
        let inCollection = collectionView.convert(windowPoint, from: nil)
        var found: LibraryGridItem?
        var foundPoint = NSPoint.zero
        for item in collectionView.visibleItems() {
            guard let gridItem = item as? LibraryGridItem else { continue }
            let frame = gridItem.view.frame
            if frame.insetBy(dx: -12, dy: -12).contains(inCollection) {
                let local = NSPoint(x: inCollection.x - frame.minX, y: inCollection.y - frame.minY)
                if frame.contains(inCollection) || gridItem.view.hitTest(inCollection) != nil {
                    found = gridItem
                    foundPoint = local
                    break
                }
            }
        }
        if let hoveredItem, hoveredItem !== found {
            hoveredItem.hover(at: nil)
        }
        hoveredItem = found
        found?.hover(at: foundPoint)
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
        lastPrefetchOffset = presentation.row != nil ? visible.minX : visible.minY
        let expanded: CGRect
        if let row = presentation.row {
            expanded = visible.insetBy(dx: -(row.cardSize.width + row.spacing) * 2, dy: 0)
        } else {
            let margin = (presentation.grid.rowHeight + presentation.grid.gap) * 2
            expanded = visible.insetBy(dx: 0, dy: -margin)
        }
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
            if presentation.row != nil {
                if attributes.frame.minX >= visible.maxX {
                    distance = attributes.frame.minX - visible.maxX
                } else if attributes.frame.maxX <= visible.minX {
                    distance = visible.minX - attributes.frame.maxX
                } else {
                    distance = 0
                }
            } else {
                if attributes.frame.minY >= visible.maxY {
                    distance = attributes.frame.minY - visible.maxY
                } else if attributes.frame.maxY <= visible.minY {
                    distance = visible.minY - attributes.frame.maxY
                } else {
                    distance = 0
                }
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
        let fetch = fetchImage
        for item in candidates where prefetching[item.key] == nil {
            let key = item.key
            let file = item.file
            let maxSide = item.maxSide
            prefetching[key] = Task(priority: .utility) { [weak self] in
                await ImageCache.prefetch(file: file, maxSide: maxSide, fetch: fetch)
                guard !Task.isCancelled else { return }
                self?.prefetching.removeValue(forKey: key)
            }
        }
    }
}

@MainActor
final class LibraryGridLayout: NSCollectionViewFlowLayout {
    private static let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 1), endControlPoint: UnitPoint(x: 0.32, y: 1))

    private struct Placement {
        var frames: [CGRect] = []
        var size: NSSize = .zero
    }

    private struct Origin {
        var frames: [CGRect?]
        var size: NSSize

        init(_ placement: Placement) {
            frames = placement.frames
            size = placement.size
        }

        init(frames: [CGRect?], size: NSSize) {
            self.frames = frames
            self.size = size
        }
    }

    let presentation: LibraryGrid.Presentation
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
    private var sortedByAxis: [(start: CGFloat, index: Int)] = []
    private var maxItemSpan: CGFloat = 0
    private var contentSize = NSSize.zero

    init(presentation: LibraryGrid.Presentation) {
        self.presentation = presentation
        super.init()
        scrollDirection = presentation.row != nil ? .horizontal : .vertical
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func columnCount(for width: CGFloat) -> Int {
        let grid = presentation.grid(in: width)
        let inner = max(width - grid.margin * 2, grid.minimumWidth)
        return max(1, Int((inner + grid.gap) / (grid.minimumWidth + grid.gap)))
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
        Self.place(presentation: presentation, spans: spans, in: order, headerAt: headerAt, columns: columns, width: width).frames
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
            placement = Placement()
            contentSize = .zero
            return
        }
        let count = collectionView.numberOfItems(inSection: 0)
        let spans = (0..<count).map { $0 < self.spans.count ? self.spans[$0] : 1 }
        let width = width
        let scale = collectionView.window?.backingScaleFactor ?? 2
        let order = order.flatMap { $0.count == count ? $0 : nil } ?? Array(0..<count)
        let target = Self.place(presentation: presentation, spans: spans, in: order, headerAt: headerAt, columns: columns, width: width)
        if progress < 1 {
            let from = source ?? Origin(Self.place(presentation: presentation, spans: spans, in: order, headerAt: headerAt, columns: fromColumns, width: width))
            let t = Self.curve.value(at: progress)
            placement = Placement(
                frames: target.frames.enumerated().map { index, to in
                    Self.aligned(Self.interpolate((from.frames.indices.contains(index) ? from.frames[index] : nil) ?? to, to, t), scale: scale)
                },
                size: NSSize(
                    width: from.size.width + (target.size.width - from.size.width) * t,
                    height: from.size.height + (target.size.height - from.size.height) * t
                )
            )
        } else {
            placement = Placement(frames: target.frames.map { Self.aligned($0, scale: scale) }, size: target.size)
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

    private static func place(
        presentation: LibraryGrid.Presentation, spans: [Int], in order: [Int], headerAt: Int?, columns: Int, width: CGFloat
    ) -> Placement {
        guard order.count == spans.count else {
            return place(presentation: presentation, spans: spans, headerAt: headerAt, columns: columns, width: width)
        }
        let placed = place(presentation: presentation, spans: order.map { spans[$0] }, headerAt: headerAt, columns: columns, width: width)
        var frames = placed.frames
        for (slot, index) in order.enumerated() {
            frames[index] = placed.frames[slot]
        }
        return Placement(frames: frames, size: placed.size)
    }

    private static func place(
        presentation: LibraryGrid.Presentation, spans: [Int], headerAt: Int?, columns: Int, width: CGFloat
    ) -> Placement {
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
            return Placement(frames: frames, size: NSSize(width: totalWidth, height: row.height))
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
        return Placement(frames: frames, size: NSSize(width: width, height: top + grid.bottomInset))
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
        entry: LibraryEntry,
        fetchImage: @escaping @Sendable (FileID, Int) async -> CGImage?,
        query: String, tag: String?, isLoading: Bool,
        isSelected: Bool, hasSelection: Bool,
        open: @escaping () -> Void, openBeside: (() -> Void)?,
        select: @escaping () -> Void, clearSelection: @escaping () -> Void,
        pick: @escaping (String) -> Void, pin: @escaping () -> Void,
        drag: ((LibraryCardView.Drag) -> Void)?, delete: @escaping () -> Void,
        toggleTag: @escaping (String, Bool) -> Void,
        copyText: @escaping () -> Void, copyImage: @escaping () -> Void, copyLink: @escaping () -> Void,
        menuState: @escaping () -> LibraryCardView.MenuState
    ) {
        cardView.configure(
            entry: entry, fetchImage: fetchImage, query: query, tag: tag, isLoading: isLoading,
            isSelected: isSelected, hasSelection: hasSelection,
            open: open, openBeside: openBeside, select: select, clearSelection: clearSelection,
            pick: pick, pin: pin, drag: drag, delete: delete,
            toggleTag: toggleTag, copyText: copyText, copyImage: copyImage, copyLink: copyLink, menuState: menuState
        )
    }

    func setLifted(_ isLifted: Bool) {
        cardView.setLifted(isLifted)
    }

    func setInset(_ inset: CGFloat) {
        cardView.inset = inset
    }

    func hover(at localPoint: NSPoint?) {
        cardView.hover(at: localPoint)
    }

    func willDisplay() {
        cardView.willDisplay()
    }

    func didEndDisplaying() {
        cardView.didEndDisplaying()
    }
}

@MainActor
final class NewNoteGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("NewNoteGridItem")

    private var hosting: NSHostingView<NewNoteCard>?
    private var action: () -> Void = {}

    override func loadView() {
        view = StillView()
    }

    func configure(action: @escaping () -> Void) {
        self.action = action
        if hosting != nil {
            return
        }
        let hosting = NSHostingView(rootView: NewNoteCard { [weak self] in self?.action() })
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        self.hosting = hosting
    }
}

@MainActor
final class MoreGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("MoreGridItem")

    private var hosting: NSHostingView<MoreCard>?

    override func loadView() {
        view = StillView()
    }

    func configure(_ card: MoreCard) {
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
            SectionTitle("Similar", count: count, isLoading: isLoading)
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

private class LibraryScrollView: NSScrollView {
    private static let fade: CGFloat = 18

    override class var isCompatibleWithResponsiveScrolling: Bool { true }

    private let isHorizontal: Bool
    private let fadeMask = CAGradientLayer()

    init(isHorizontal: Bool) {
        self.isHorizontal = isHorizontal
        super.init(frame: .zero)
        wantsLayer = true
        if isHorizontal {
            fadeMask.startPoint = CGPoint(x: 0, y: 0.5)
            fadeMask.endPoint = CGPoint(x: 1, y: 0.5)
            fadeMask.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
            fadeMask.actions = ["bounds": NSNull(), "position": NSNull(), "locations": NSNull()]
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        updateFade()
    }

    func updateFade() {
        guard isHorizontal else { return }
        guard bounds.width > 0, let width = documentView?.frame.width, width > bounds.width + 0.5 else {
            layer?.mask = nil
            return
        }
        let offset = contentView.bounds.minX
        let leading = offset > 0.5 ? Self.fade / bounds.width : 0
        let trailing = offset + bounds.width < width - 0.5 ? Self.fade / bounds.width : 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fadeMask.frame = bounds
        fadeMask.locations = [0, NSNumber(value: Double(leading)), NSNumber(value: Double(1 - trailing)), 1]
        layer?.mask = fadeMask
        CATransaction.commit()
    }
}

private final class HorizontalLibraryScrollView: LibraryScrollView {
    override class var isCompatibleWithResponsiveScrolling: Bool { true }

    init() {
        super.init(isHorizontal: true)
    }

    override func scrollWheel(with event: NSEvent) {
        if !event.hasPreciseScrollingDeltas, abs(event.scrollingDeltaX) < 0.01, abs(event.scrollingDeltaY) > 0.01 {
            let origin = contentView.bounds.origin
            let maxX = max(0, (documentView?.frame.width ?? 0) - bounds.width)
            let nextX = min(max(0, origin.x - event.scrollingDeltaY * 18), maxX)
            contentView.scroll(to: NSPoint(x: nextX, y: 0))
            reflectScrolledClipView(contentView)
            return
        }
        super.scrollWheel(with: event)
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

private final class HiddenHorizontalScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
        0
    }

    override func draw(_ dirtyRect: NSRect) {}

    override func drawKnob() {}

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
}
