#if os(macOS)
import AppKit
import RiverDesign
import RiverImages

@MainActor
public final class GridController: NSViewController, NSCollectionViewDelegate {
    private static let animationDuration: CFTimeInterval = 0.25
    private static let revealMargin: CGFloat = 80
    private static let prefetchLimit = 12

    private enum Cell: Hashable {
        case create
        case noMatches
        case entry(GridCard.ID)
        case similarHeader
        case more
    }

    public var pictures: CardPictures
    public var actions = GridActions()
    public var allowsSelection = true
    public var allowsPinDrag = true

    private let presentation: GridPresentation
    private let scrollView: GridScrollView
    private let collectionView = GridCollectionView()
    private let layout: GridLayout
    private var dataSource: NSCollectionViewDiffableDataSource<Int, Cell>?
    private var entries: [GridCard] = []
    private var similar: [GridCard] = []
    private var byID: [GridCard.ID: GridCard] = [:]
    private var query = ""
    private var tag: String?
    private var loading: Set<GridCard.ID> = []
    private var selected: Set<GridCard.ID> = []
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
    private var pointed: GridCard.ID?
    private var pointedPlace: CGRect?
    private var isPointedRevealed = false
    private var isLiveScrolling = false
    private weak var hoveredItem: GridCardItem?
    private var drag: Drag?
    private var settling: GridCard.ID?
    private var escape: Any?

    private struct Drag {
        let id: GridCard.ID
        let cell: Int
        let first: Int
        let pinned: [GridCard]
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

    public init(presentation: GridPresentation, pictures: CardPictures) {
        self.presentation = presentation
        self.pictures = pictures
        self.layout = GridLayout(presentation: presentation)
        self.scrollView = presentation.row != nil ? HorizontalGridScrollView() : GridScrollView(isHorizontal: false)
        super.init(nibName: nil, bundle: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func loadView() {
        collectionView.collectionViewLayout = layout
        collectionView.backgroundColors = [.clear]
        collectionView.isSelectable = false
        collectionView.wantsLayer = true
        collectionView.layerContentsRedrawPolicy = .never
        collectionView.register(GridCardItem.self, forItemWithIdentifier: GridCardItem.identifier)
        collectionView.register(NewNoteGridItem.self, forItemWithIdentifier: NewNoteGridItem.identifier)
        collectionView.register(MoreGridItem.self, forItemWithIdentifier: MoreGridItem.identifier)
        collectionView.register(NoMatchesGridItem.self, forItemWithIdentifier: NoMatchesGridItem.identifier)
        collectionView.register(SimilarHeaderGridItem.self, forItemWithIdentifier: SimilarHeaderGridItem.identifier)
        collectionView.delegate = self
        collectionView.onBackgroundClick = { [weak self] in
            guard let self, self.isSelecting || !self.selected.isEmpty else { return }
            self.actions.clearSelection()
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
                (item as? NewNoteGridItem)?.configure { [weak self] in self?.actions.create() }
                return item
            case .more:
                let item = collectionView.makeItem(withIdentifier: MoreGridItem.identifier, for: indexPath)
                (item as? MoreGridItem)?.configure(MoreCard(title: moreTitle ?? "") { [weak self] in self?.actions.openMore() })
                return item
            case .noMatches:
                let item = collectionView.makeItem(withIdentifier: NoMatchesGridItem.identifier, for: indexPath)
                (item as? NoMatchesGridItem)?.configure(query: query)
                return item
            case .entry(let id):
                let item = collectionView.makeItem(withIdentifier: GridCardItem.identifier, for: indexPath)
                if let item = item as? GridCardItem {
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

    public override func viewDidLayout() {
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
        placePointed()
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        if presentation.row != nil {
            hasLayout = true
            scrollView.updateFade()
        }
        prefetchNeighbors()
    }

    public override func viewWillDisappear() {
        super.viewWillDisappear()
        idleTrimTask?.cancel()
        idleTrimTask = nil
        isLiveScrolling = false
        cancelPrefetching()
        cancelDrag(animated: false)
    }

    public func update(_ content: GridContent) {
        if content.pointed != pointed {
            pointed = content.pointed
            isPointedRevealed = false
        }
        defer { placePointedSoon() }
        var seen = Set<GridCard.ID>()
        let uniqueEntries = content.entries.filter { seen.insert($0.id).inserted }
        let uniqueSimilar = content.similar.filter { seen.insert($0.id).inserted }
        let gridChanged = uniqueEntries != entries || uniqueSimilar != similar || content.isSimilarLoading != isSimilarLoading
            || content.isMatchesExpanded != isMatchesExpanded || content.query != query || content.tag != tag
            || content.loading != loading || content.showsCreate != showsCreate || content.moreTitle != moreTitle
        let selectionChanged = content.selected != selected || content.isSelecting != isSelecting || content.userTags != userTags
        guard gridChanged || selectionChanged else { return }
        selected = content.selected
        isSelecting = content.isSelecting
        userTags = content.userTags
        if !gridChanged {
            reconfigureVisibleItems()
            return
        }
        let expandedChanged = content.isMatchesExpanded != isMatchesExpanded
        let sameContext = content.query == query && content.tag == tag
        entries = uniqueEntries
        similar = uniqueSimilar
        byID = Dictionary((uniqueEntries + uniqueSimilar).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        isSimilarLoading = content.isSimilarLoading
        isMatchesExpanded = content.isMatchesExpanded
        query = content.query
        tag = content.tag
        loading = content.loading
        showsCreate = content.showsCreate
        moreTitle = content.moreTitle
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
            let collapsed = GridPlacement.collapsedCount(spans: entries.map(presentation.grid.span(of:)), grid: presentation.grid, columns: layout.columns)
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
                for item in collectionView.visibleItems() {
                    (item as? GridCardItem)?.cacheImage()
                }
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
        reconfigureVisibleItems()
        scrollView.updateFade()
        if cellsChanged || spansChanged {
            schedulePrefetch()
        } else {
            prefetchNeighbors()
        }
    }

    public func collectionView(
        _ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath
    ) {
        (item as? GridCardItem)?.willDisplay()
        let showsSimilar = presentation.row == nil && !query.allSatisfy(\.isWhitespace)
        guard !showsSimilar || isMatchesExpanded else { return }
        let total = dataSource?.snapshot().numberOfItems ?? 0
        let threshold = presentation.row != nil ? 3 : layout.columns * 3
        guard indexPath.item >= total - threshold else { return }
        Task { [weak self] in
            self?.actions.loadMore()
        }
    }

    public func collectionView(
        _ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath
    ) {
        if let gridItem = item as? GridCardItem {
            if hoveredItem === gridItem {
                gridItem.hover(at: nil)
                hoveredItem = nil
            }
            gridItem.didEndDisplaying()
        }
    }

    private func configure(_ item: GridCardItem, id: GridCard.ID) {
        guard let entry = byID[id] else { return }
        item.configure(
            entry: entry, style: cardStyle, pictures: pictures, query: query, tag: tag, isLoading: loading.contains(id),
            isSelected: selected.contains(id), hasSelection: isSelecting || !selected.isEmpty,
            actions: actions(for: entry)
        )
    }

    private func actions(for entry: GridCard) -> GridCardView.Actions {
        let id = entry.id
        return GridCardView.Actions(
            open: { [weak self] in self?.actions.open(id) },
            openBeside: actions.openBeside == nil ? nil : { [weak self] in self?.actions.openBeside?(id) },
            select: allowsSelection ? { [weak self] in self?.actions.toggleSelect(id) } : { [weak self] in self?.actions.open(id) },
            pick: { [weak self] in self?.actions.pick($0) },
            pin: { [weak self] in self?.actions.pin(id) },
            drag: canDrag(entry) ? { [weak self] in self?.handle($0, of: id) } : nil,
            menu: { [weak self] in self?.menu(for: id) },
            perform: { [weak self] in self?.perform($0, on: id, from: $1) }
        )
    }

    private func menu(for id: GridCard.ID) -> CardMenu? {
        guard let entry = byID[id] else { return nil }
        return CardMenu(
            for: entry, selected: selected, byID: byID, activeTag: tag, userTags: userTags,
            opensBeside: actions.openBeside != nil, canSelect: allowsSelection, canAddTag: actions.newTag != nil
        )
    }

    private func perform(_ action: CardMenu.Action, on id: GridCard.ID, from card: GridCardView) {
        switch action {
        case .openBeside: actions.openBeside?(id)
        case .select: actions.toggleSelect(id)
        case .newTag: actions.newTag?(targets(of: id), visiblePlace(of: card))
        case .tag(let name, let add): actions.toggleTag(targets(of: id), name, add)
        case .copyImage: actions.copyImage(id)
        case .copyText: actions.copyText(id)
        case .copyLink: actions.copyLink(id)
        case .pin: actions.pin(id)
        case .delete:
            let targets = targets(of: id)
            if targets.count > 1 {
                actions.deleteSelected(targets)
            } else {
                actions.delete(id)
            }
        }
    }

    private func targets(of id: GridCard.ID) -> Set<GridCard.ID> {
        selected.contains(id) && selected.count > 1 ? selected : [id]
    }

    private func visiblePlace(of card: NSView) -> CGRect {
        var place = view.convert(card.bounds, from: card).intersection(view.bounds)
        if !view.isFlipped {
            place.origin.y = view.bounds.height - place.maxY
        }
        return place
    }

    private func placePointedSoon() {
        guard pointed != nil || pointedPlace != nil else { return }
        Task { [weak self] in
            self?.collectionView.layoutSubtreeIfNeeded()
            self?.placePointed()
        }
    }

    private func placePointed() {
        guard pointed != nil || pointedPlace != nil else { return }
        let card = pointed.flatMap { dataSource?.indexPath(for: .entry($0)) }.flatMap(collectionView.layoutAttributesForItem)?.frame
        if let card, !isPointedRevealed {
            isPointedRevealed = true
            collectionView.scrollToVisible(card.insetBy(dx: 0, dy: -Self.revealMargin))
        }
        let place = card.flatMap(windowPlace)
        guard place != pointedPlace else { return }
        pointedPlace = place
        Task { [weak self] in
            guard let self else { return }
            self.actions.movePointed(self.pointedPlace)
        }
    }

    private func windowPlace(of card: CGRect) -> CGRect? {
        guard let content = view.window?.contentView else { return nil }
        var place = collectionView.convert(card, to: content)
        if !content.isFlipped {
            place.origin.y = content.bounds.height - place.maxY
        }
        return place
    }

    private var pinned: [GridCard] {
        Array(entries.prefix { $0.isPinned })
    }

    private func canDrag(_ entry: GridCard) -> Bool {
        allowsPinDrag && selected.isEmpty && entry.isPinned && query.allSatisfy(\.isWhitespace) && !loading.contains(entry.id) && pinned.count > 1
    }

    private func handle(_ event: GridCardView.Drag, of id: GridCard.ID) {
        switch event {
        case .began(let point):
            beginDrag(of: id, at: collectionView.convert(point, from: nil))
        case .moved(let point):
            moveDrag(of: id, to: collectionView.convert(point, from: nil))
        case .ended:
            endDrag(of: id)
        }
    }

    private func beginDrag(of id: GridCard.ID, at start: NSPoint) {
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
        (collectionView.item(at: IndexPath(item: cell, section: 0)) as? GridCardItem)?.setLifted(true)
        actions.dragging(true)
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.cancelDrag(animated: true)
            return nil
        }
    }

    private func moveDrag(of id: GridCard.ID, to point: NSPoint) {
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

    private func endDrag(of id: GridCard.ID) {
        guard let drag, drag.id == id else { return }
        finishDrag()
        settling = id
        layout.release()
        startAnimation()
        actions.dragging(false)
        guard drag.place != drag.origin else {
            layout.shift(to: nil)
            return
        }
        var others = drag.pinned
        let entry = others.remove(at: drag.origin)
        actions.move(entry.id, drag.place > 0 ? others[drag.place - 1].id : nil, drag.place < others.count ? others[drag.place].id : nil)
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
        actions.dragging(false)
    }

    private func finishDrag() {
        if let drag {
            (collectionView.item(at: IndexPath(item: drag.cell, section: 0)) as? GridCardItem)?.setLifted(false)
        }
        drag = nil
        if let escape {
            NSEvent.removeMonitor(escape)
        }
        escape = nil
    }

    private func configure(_ item: SimilarHeaderGridItem) {
        let collapsed = GridPlacement.collapsedCount(spans: entries.map(presentation.grid.span(of:)), grid: presentation.grid, columns: layout.columns)
        let extra = entries.count - collapsed
        let action: (title: String, expanded: Bool, perform: () -> Void)? =
            if extra > 0 {
                (isMatchesExpanded ? "Show less" : "Show \(extra) more", isMatchesExpanded, { [weak self] in self?.actions.toggleMatches() })
            } else {
                nil
            }
        item.configure(SimilarHeader(count: similar.count, isLoading: isSimilarLoading, action: action))
    }

    private func reconfigureVisibleItems() {
        for indexPath in collectionView.indexPathsForVisibleItems() {
            switch dataSource?.itemIdentifier(for: indexPath) {
            case .entry(let id):
                if let item = collectionView.item(at: indexPath) as? GridCardItem {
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

    private var cardStyle: CardStyle {
        presentation.row != nil
            ? presentation.grid.card
            : presentation.grid(in: scrollView.contentSize.width).card
    }

    private func fitCards() {
        let style = cardStyle
        for item in collectionView.visibleItems() {
            (item as? GridCardItem)?.restyle(style)
        }
    }

    private func updateColumnCount() {
        let fitted = presentation.columnCount(for: scrollView.contentSize.width)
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
        placePointed()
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
        placePointed()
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
            CardCaches.trim()
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        refreshHover()
    }

    public override func mouseEntered(with event: NSEvent) {
        refreshHover()
    }

    public override func mouseExited(with event: NSEvent) {
        refreshHover()
    }

    public override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if isSelecting || !selected.isEmpty {
            actions.clearSelection()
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
        var found: GridCardItem?
        var foundPoint = NSPoint.zero
        for item in collectionView.visibleItems() {
            guard let gridItem = item as? GridCardItem else { continue }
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
        let style = cardStyle
        var candidates: [(key: String, file: String, maxSide: Int, distance: CGFloat)] = []
        var seen = Set<String>()
        for attributes in layout.layoutAttributesForElements(in: expanded) {
            guard !attributes.frame.intersects(visible),
                  let indexPath = attributes.indexPath,
                  case .entry(let id) = dataSource?.itemIdentifier(for: indexPath),
                  let entry = byID[id],
                  let file = entry.image
            else { continue }
            let maxSide = style.pictureSide(of: entry)
            let key = "\(file)-\(maxSide)"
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
        let fetch = pictures.fetchImage
        for item in candidates where prefetching[item.key] == nil {
            let key = item.key
            let file = item.file
            let maxSide = item.maxSide
            prefetching[key] = Task(priority: .utility) { [weak self] in
                await ImageCache.prefetch(file, maxSide: maxSide) { await fetch(file, maxSide) }
                guard !Task.isCancelled else { return }
                self?.prefetching.removeValue(forKey: key)
            }
        }
    }
}
#endif
