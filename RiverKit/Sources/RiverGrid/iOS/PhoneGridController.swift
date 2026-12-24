#if os(iOS)
import RiverDesign
import RiverImages
import UIKit

@MainActor
public final class PhoneGridController: UIViewController, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching, UIGestureRecognizerDelegate {
    private static let prefetchLimit = 16

    private enum Cell: Hashable, Sendable {
        case noMatches
        case entry(GridCard.ID)
        case similarHeader
    }

    public var actions = PhoneGridActions()

    private let pictures: PhoneGridPictures
    private let layout = PhoneGridLayout()
    private(set) lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private var dataSource: UICollectionViewDiffableDataSource<Int, Cell>?
    let horizontalSwipe = UIPanGestureRecognizer()

    private var columns = 2
    private var entries: [GridCard] = []
    private var similar: [GridCard] = []
    private var byID: [GridCard.ID: GridCard] = [:]
    private var isSimilarLoading = false
    private var isMatchesExpanded = false
    private var query = ""
    private var activeTag: String?
    private var contextKey = ""
    private var selected: Set<GridCard.ID> = []
    private var userTags: [String] = []
    private var topInset: CGFloat = 94
    private var bottomInset: CGFloat = 68

    private var prefetching: [PrefetchKey: Task<Void, Never>] = [:]
    private var scheduledPrefetch: Task<Void, Never>?
    private var idleTrimTask: Task<Void, Never>?
    private var lastPrefetchOffset: CGFloat = -.greatestFiniteMagnitude
    private var lastScrollOffset: CGFloat = 0
    private var scrollRun: CGFloat = 0
    private var lastPullOffset: CGFloat = 0
    private var reportedHeaderHidden = false
    private var isActivelyScrolling = false
    private var lastLoadMoreCount = -1
    private var canHideHeader = true
    private var hasAppeared = false
    private weak var openSwipeCell: PhoneCardCell?

    private struct PrefetchKey: Hashable {
        let image: String
        let maxSide: Int
    }

    public init(pictures: PhoneGridPictures) {
        self.pictures = pictures
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        nil
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.delaysContentTouches = true
        collectionView.keyboardDismissMode = .interactive
        collectionView.showsVerticalScrollIndicator = true
        collectionView.contentInsetAdjustmentBehavior = .automatic
        collectionView.isPrefetchingEnabled = true
        collectionView.scrollsToTop = true
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.contentInset = UIEdgeInsets(top: topInset, left: 0, bottom: bottomInset, right: 0)
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(top: topInset, left: 0, bottom: bottomInset, right: 0)

        collectionView.register(PhoneCardCell.self, forCellWithReuseIdentifier: PhoneCardCell.reuseIdentifier)
        collectionView.register(NoMatchesCell.self, forCellWithReuseIdentifier: NoMatchesCell.reuseIdentifier)
        collectionView.register(SimilarHeaderCell.self, forCellWithReuseIdentifier: SimilarHeaderCell.reuseIdentifier)

        horizontalSwipe.addTarget(self, action: #selector(handleHorizontalSwipeGesture(_:)))
        horizontalSwipe.delegate = self
        collectionView.addGestureRecognizer(horizontalSwipe)

        view.addSubview(collectionView)

        dataSource = UICollectionViewDiffableDataSource<Int, Cell>(collectionView: collectionView) { [unowned self] collectionView, indexPath, cell in
            switch cell {
            case .noMatches:
                let view = collectionView.dequeueReusableCell(withReuseIdentifier: NoMatchesCell.reuseIdentifier, for: indexPath) as! NoMatchesCell
                view.configure(query: self.query)
                return view
            case .similarHeader:
                let view = collectionView.dequeueReusableCell(withReuseIdentifier: SimilarHeaderCell.reuseIdentifier, for: indexPath) as! SimilarHeaderCell
                self.configure(view)
                return view
            case .entry(let id):
                let view = collectionView.dequeueReusableCell(withReuseIdentifier: PhoneCardCell.reuseIdentifier, for: indexPath) as! PhoneCardCell
                self.configure(view, id: id)
                return view
            }
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.layout.setAppearance(isDark: self.traitCollection.userInterfaceStyle == .dark)
        }
        layout.setAppearance(isDark: traitCollection.userInterfaceStyle == .dark)
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
        prefetchNeighbors()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        closeOpenSwipe(animated: false)
        idleTrimTask?.cancel()
        idleTrimTask = nil
        if isActivelyScrolling {
            isActivelyScrolling = false
            actions.scrolling(false)
        }
        cancelPrefetching()
    }

    public static func releaseMemory() {
        PhoneCardView.clearCaches()
    }

    public func update(_ content: PhoneGridContent) {
        canHideHeader = content.canHideHeader
        reportedHeaderHidden = content.isHeaderHidden

        let insetsChanged = abs(content.topInset - topInset) > 0.5 || abs(content.bottomInset - bottomInset) > 0.5
        if insetsChanged {
            applyInsets(top: content.topInset, bottom: content.bottomInset)
        }

        let entriesChanged = content.entries != entries
        let similarChanged = content.similar != similar
        let gridChanged = content.columns != columns
            || entriesChanged
            || similarChanged
            || content.isSimilarLoading != isSimilarLoading
            || content.isMatchesExpanded != isMatchesExpanded
            || content.query != query
            || content.tag != activeTag
            || content.contextKey != contextKey
        let selectionChanged = content.selected != selected || content.userTags != userTags

        guard gridChanged || selectionChanged else { return }

        let layoutChanged = content.columns != columns
        let sameContext = content.contextKey == contextKey
        let previousSelected = selected

        selected = content.selected
        userTags = content.userTags

        if !selected.isEmpty {
            closeOpenSwipe(animated: true)
        }

        if !gridChanged {
            reconfigureVisibleItems(selectionDeltaOnly: true, previousSelected: previousSelected)
            return
        }

        let uniqueEntries: [GridCard]
        let uniqueSimilar: [GridCard]
        if entriesChanged || similarChanged {
            var seen = Set<GridCard.ID>()
            seen.reserveCapacity(content.entries.count + content.similar.count)
            uniqueEntries = content.entries.filter { seen.insert($0.id).inserted }
            uniqueSimilar = content.similar.filter { seen.insert($0.id).inserted }
            var map: [GridCard.ID: GridCard] = [:]
            map.reserveCapacity(uniqueEntries.count + uniqueSimilar.count)
            for entry in uniqueEntries { map[entry.id] = entry }
            for entry in uniqueSimilar { map[entry.id] = entry }
            byID = map
        } else {
            uniqueEntries = entries
            uniqueSimilar = similar
        }

        columns = content.columns
        entries = uniqueEntries
        similar = uniqueSimilar
        isSimilarLoading = content.isSimilarLoading
        isMatchesExpanded = content.isMatchesExpanded
        query = content.query
        activeTag = content.tag
        contextKey = content.contextKey
        if !sameContext {
            lastLoadMoreCount = -1
        }
        applyGrid(sameContext: sameContext, layoutChanged: layoutChanged)
    }

    private func applyInsets(top: CGFloat, bottom: CGFloat) {
        let oldAdjustedTop = isViewLoaded ? collectionView.adjustedContentInset.top : 0
        let wasAtTop = isViewLoaded && abs(collectionView.contentOffset.y + oldAdjustedTop) < 2
        topInset = top
        bottomInset = bottom
        guard isViewLoaded else { return }
        let insets = UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
        collectionView.contentInset = insets
        collectionView.verticalScrollIndicatorInsets = insets
        if wasAtTop {
            collectionView.contentOffset = CGPoint(x: 0, y: -collectionView.adjustedContentInset.top)
        }
    }

    private var isSearch: Bool {
        !query.allSatisfy(\.isWhitespace)
    }

    private var isCompact: Bool {
        columns > 1
    }

    private var collapsedCount: Int {
        isCompact ? PhoneGridPlacement.collapsedCount(spans: entries.lazy.map(\.span), columns: columns) : min(entries.count, 3)
    }

    private func applyGrid(sameContext: Bool, layoutChanged: Bool) {
        closeOpenSwipe(animated: false)

        let shownMatches = isSearch && !isMatchesExpanded ? Array(entries.prefix(collapsedCount)) : entries
        var cells: [Cell] = []
        var layoutItems: [PhoneGridLayout.Item] = []

        if isSearch && entries.isEmpty {
            cells.append(.noMatches)
            layoutItems.append(.noMatches)
        } else {
            cells.reserveCapacity(shownMatches.count + (isSearch ? similar.count + 1 : 0))
            layoutItems.reserveCapacity(shownMatches.count + (isSearch ? similar.count + 1 : 0))
            for entry in shownMatches {
                cells.append(.entry(entry.id))
                layoutItems.append(.entry(entry))
            }
        }

        if isSearch {
            cells.append(.similarHeader)
            layoutItems.append(.similarHeader)
            for entry in similar {
                cells.append(.entry(entry.id))
                layoutItems.append(.entry(entry))
            }
        }

        let previous = dataSource?.snapshot().itemIdentifiers ?? []
        let cellsChanged = cells != previous
        let pureAppend = cellsChanged && sameContext && !layoutChanged && !previous.isEmpty
            && cells.count > previous.count && cells.starts(with: previous)
        let isSmallDeletion = cellsChanged && sameContext && !layoutChanged && hasAppeared
            && cells.count < previous.count && Set(cells).isSubset(of: previous)

        if !sameContext || layoutChanged {
            cancelPrefetching()
        }

        layout.update(
            items: layoutItems,
            columns: columns,
            query: query,
            isDark: traitCollection.userInterfaceStyle == .dark
        )

        if cellsChanged {
            var snapshot = NSDiffableDataSourceSnapshot<Int, Cell>()
            snapshot.appendSections([0])
            snapshot.appendItems(cells, toSection: 0)
            if pureAppend {
                UIView.performWithoutAnimation {
                    dataSource?.apply(snapshot, animatingDifferences: true)
                }
            } else if isSmallDeletion {
                dataSource?.apply(snapshot, animatingDifferences: true)
            } else if !sameContext || layoutChanged || previous.isEmpty {
                dataSource?.applySnapshotUsingReloadData(snapshot)
            } else {
                UIView.performWithoutAnimation {
                    dataSource?.apply(snapshot, animatingDifferences: true)
                }
            }
        }

        if (!sameContext || layoutChanged) && isViewLoaded {
            scrollRun = 0
            lastScrollOffset = 0
            collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
        }

        if !pureAppend {
            reconfigureVisibleItems(selectionDeltaOnly: false, previousSelected: selected)
        }

        if cellsChanged || layoutChanged {
            schedulePrefetch()
        } else {
            prefetchNeighbors()
        }
    }

    private func reconfigureVisibleItems(selectionDeltaOnly: Bool, previousSelected: Set<GridCard.ID>) {
        let hadSelection = !previousSelected.isEmpty
        let hasSelectionNow = !selected.isEmpty
        for indexPath in collectionView.indexPathsForVisibleItems {
            guard let item = dataSource?.itemIdentifier(for: indexPath) else { continue }
            switch item {
            case .entry(let id):
                if selectionDeltaOnly, hadSelection == hasSelectionNow,
                   previousSelected.contains(id) == selected.contains(id) {
                    continue
                }
                if let cell = collectionView.cellForItem(at: indexPath) as? PhoneCardCell {
                    configure(cell, id: id)
                }
            case .noMatches where !selectionDeltaOnly:
                (collectionView.cellForItem(at: indexPath) as? NoMatchesCell)?.configure(query: query)
            case .similarHeader where !selectionDeltaOnly:
                if let cell = collectionView.cellForItem(at: indexPath) as? SimilarHeaderCell {
                    configure(cell)
                }
            default:
                continue
            }
        }
    }

    private func configure(_ cell: PhoneCardCell, id: GridCard.ID) {
        guard let entry = byID[id] else { return }
        cell.configure(
            entry: entry,
            isCompact: isCompact,
            pictures: pictures,
            query: query,
            activeTag: activeTag,
            isSelected: selected.contains(id),
            hasSelection: !selected.isEmpty,
            allowsSwipeDelete: !isCompact && selected.isEmpty,
            pick: { [weak self] tag in self?.actions.pick(tag) },
            delete: { [weak self, weak cell] in
                guard let self else { return }
                if self.openSwipeCell === cell {
                    self.openSwipeCell = nil
                }
                self.actions.delete(entry.id)
            },
            onSwipeOpened: { [weak self] opened in
                guard let self else { return }
                if let previous = self.openSwipeCell, previous !== opened {
                    previous.closeSwipe(animated: true)
                }
                self.openSwipeCell = opened
            },
            onSwipeClosed: { [weak self] closed in
                if self?.openSwipeCell === closed {
                    self?.openSwipeCell = nil
                }
            }
        )
    }

    private func configure(_ cell: SimilarHeaderCell) {
        let extra = entries.count - collapsedCount
        cell.configure(
            count: similar.count,
            isLoading: isSimilarLoading,
            extra: extra,
            isExpanded: isMatchesExpanded,
            toggle: { [weak self] in self?.actions.toggleMatches() }
        )
    }

    private func closeOpenSwipe(animated: Bool) {
        guard let openSwipeCell else { return }
        self.openSwipeCell = nil
        openSwipeCell.closeSwipe(animated: animated)
    }

    public func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? PhoneCardCell)?.willDisplay()
        checkLoadMore(at: indexPath.item)
    }

    public func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if let cardCell = cell as? PhoneCardCell {
            if openSwipeCell === cardCell {
                openSwipeCell = nil
            }
            cardCell.didEndDisplaying()
        }
    }

    public func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard openSwipeCell == nil,
              let cell = collectionView.cellForItem(at: indexPath) as? PhoneCardCell
        else { return }
        if cell.cardView.tagHit(at: cell.lastTouchPoint) == nil {
            cell.cardView.setPressed(true)
        }
    }

    public func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
        (collectionView.cellForItem(at: indexPath) as? PhoneCardCell)?.cardView.setPressed(false)
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        if openSwipeCell != nil {
            closeOpenSwipe(animated: true)
            return
        }
        guard case .entry(let id) = dataSource?.itemIdentifier(for: indexPath),
              let entry = byID[id]
        else { return }
        if let cell = collectionView.cellForItem(at: indexPath) as? PhoneCardCell,
           let tag = cell.cardView.tagHit(at: cell.lastTouchPoint) {
            if !selected.isEmpty {
                actions.toggleSelect(entry.id)
            } else {
                actions.pick(tag)
            }
            return
        }
        if !selected.isEmpty {
            actions.toggleSelect(entry.id)
        } else {
            actions.open(entry.id)
        }
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard openSwipeCell == nil,
              let indexPath = indexPaths.first,
              case .entry(let id) = dataSource?.itemIdentifier(for: indexPath),
              let entry = byID[id]
        else { return nil }
        return UIContextMenuConfiguration(identifier: indexPath as NSCopying, previewProvider: nil) { [weak self] _ in
            self?.makeMenu(for: entry)
        }
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        highlightPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        targetedPreview(for: indexPath)
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        dismissalPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        targetedPreview(for: indexPath)
    }

    private func targetedPreview(for indexPath: IndexPath) -> UITargetedPreview? {
        guard let cell = collectionView.cellForItem(at: indexPath) as? PhoneCardCell else { return nil }
        let target = cell.cardView.bodyView
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: target.bounds, cornerRadius: PhoneCardView.cornerRadius)
        return UITargetedPreview(view: target, parameters: parameters)
    }

    private func makeMenu(for entry: GridCard) -> UIMenu {
        var elements: [UIMenuElement] = []

        let newTag = UIAction(title: "New Tag…", image: UIImage(systemName: "plus")) { [weak self] _ in
            self?.actions.newTag(entry.id)
        }
        let tagActions = userTags.map { tag -> UIAction in
            let hasTag = entry.topics.contains(tag)
            return UIAction(
                title: "#\(tag)",
                state: hasTag ? .on : .off
            ) { [weak self] _ in
                self?.actions.toggleTag(entry.id, tag, !hasTag)
            }
        }
        elements.append(UIMenu(
            title: "Tag", image: UIImage(systemName: "number"),
            children: [UIMenu(options: .displayInline, children: [newTag])] + tagActions
        ))

        if entry.hasPreview {
            elements.append(UIAction(title: "Copy Image", image: UIImage(systemName: "photo")) { [weak self] _ in
                self?.actions.copyImage(entry.id)
            })
        }

        elements.append(UIAction(title: "Copy Text", image: UIImage(systemName: "square.on.square")) { [weak self] _ in
            self?.actions.copyText(entry.id)
        })

        if entry.hasLink {
            elements.append(UIAction(title: "Copy Link", image: UIImage(systemName: "link")) { [weak self] _ in
                self?.actions.copyLink(entry.id)
            })
        }

        elements.append(UIAction(
            title: entry.isPinned ? "Unpin" : "Pin",
            image: UIImage(systemName: entry.isPinned ? "pin.slash" : "pin")
        ) { [weak self] _ in
            self?.actions.pin(entry.id)
        })

        if let activeTag, userTags.contains(activeTag), entry.topics.contains(activeTag) {
            elements.append(UIAction(title: "Remove #\(activeTag)", image: UIImage(systemName: "xmark")) { [weak self] _ in
                self?.actions.toggleTag(entry.id, activeTag, false)
            })
        }

        let isSelected = selected.contains(entry.id)
        elements.append(UIAction(
            title: isSelected ? "Deselect" : "Select",
            image: UIImage(systemName: isSelected ? "checkmark.circle.fill" : "checkmark.circle")
        ) { [weak self] _ in
            self?.actions.toggleSelect(entry.id)
        })

        let deleteAction = UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            self?.actions.delete(entry.id)
        }
        elements.append(UIMenu(options: .displayInline, children: [deleteAction]))

        return UIMenu(children: elements)
    }

    public func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths {
            guard case .entry(let id) = dataSource?.itemIdentifier(for: indexPath),
                  let entry = byID[id],
                  let image = entry.image
            else { continue }
            startPrefetch(image, maxSide: PhoneCardView.thumbnailSize(for: entry, compact: isCompact))
        }
    }

    public func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths {
            guard case .entry(let id) = dataSource?.itemIdentifier(for: indexPath),
                  let entry = byID[id],
                  let image = entry.image
            else { continue }
            let key = PrefetchKey(image: image, maxSide: PhoneCardView.thumbnailSize(for: entry, compact: isCompact))
            prefetching.removeValue(forKey: key)?.cancel()
        }
    }

    public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        closeOpenSwipe(animated: true)
        beginScrollActivity()
        actions.dragging(true)
    }

    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        actions.dragging(false)
        if !decelerate {
            endScrollActivity()
        }
    }

    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        endScrollActivity()
    }

    public func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        endScrollActivity()
    }

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offset = scrollView.contentOffset.y + scrollView.adjustedContentInset.top

        if offset < 0 {
            lastPullOffset = offset
            actions.pulled(offset)
        } else if lastPullOffset < 0 {
            lastPullOffset = 0
            actions.pulled(0)
        }

        if offset <= 8 {
            scrollRun = 0
            lastScrollOffset = max(offset, 0)
            if reportedHeaderHidden {
                reportedHeaderHidden = false
                actions.headerHidden(false)
            }
        } else {
            let delta = offset - lastScrollOffset
            lastScrollOffset = offset
            if abs(delta) >= 0.5 {
                if (delta > 0) != (scrollRun > 0) {
                    scrollRun = 0
                }
                scrollRun += delta
                if scrollRun > 24, !reportedHeaderHidden, canHideHeader {
                    reportedHeaderHidden = true
                    scrollRun = 0
                    actions.headerHidden(true)
                } else if scrollRun < -14, reportedHeaderHidden {
                    reportedHeaderHidden = false
                    scrollRun = 0
                    actions.headerHidden(false)
                }
            }
        }

        if abs(scrollView.contentOffset.y - lastPrefetchOffset) >= 200 {
            prefetchNeighbors()
        }

        checkLoadMoreByOffset(scrollView)
    }

    private func beginScrollActivity() {
        idleTrimTask?.cancel()
        idleTrimTask = nil
        guard !isActivelyScrolling else { return }
        isActivelyScrolling = true
        actions.scrolling(true)
    }

    private func endScrollActivity() {
        if isActivelyScrolling {
            isActivelyScrolling = false
            actions.scrolling(false)
        }
        prefetchNeighbors()
        scheduleIdleTrim()
    }

    private func scheduleIdleTrim() {
        idleTrimTask?.cancel()
        idleTrimTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, !self.isActivelyScrolling else { return }
            ImageCache.trimToIdle()
            PhoneCardView.trimCaches()
        }
    }

    private func checkLoadMore(at itemIndex: Int) {
        guard !isSearch || isMatchesExpanded, !entries.isEmpty else { return }
        let threshold = isCompact ? 12 : 6
        guard itemIndex >= entries.count - threshold, entries.count != lastLoadMoreCount else { return }
        lastLoadMoreCount = entries.count
        actions.loadMore()
    }

    private func checkLoadMoreByOffset(_ scrollView: UIScrollView) {
        guard !isSearch || isMatchesExpanded, !entries.isEmpty, entries.count != lastLoadMoreCount else { return }
        let remaining = scrollView.contentSize.height - (scrollView.contentOffset.y + scrollView.bounds.height)
        guard remaining < max(scrollView.bounds.height * 1.4, 900) else { return }
        lastLoadMoreCount = entries.count
        actions.loadMore()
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

    private func startPrefetch(_ image: String, maxSide: Int) {
        let key = PrefetchKey(image: image, maxSide: maxSide)
        guard prefetching[key] == nil, !ImageCache.hasImage(for: image, maxSide: maxSide) else { return }
        let fetchImage = pictures.fetchImage
        prefetching[key] = Task(priority: .utility) { [weak self] in
            await ImageCache.prefetch(image, maxSide: maxSide) { await fetchImage(image, maxSide) }
            guard !Task.isCancelled else { return }
            self?.prefetching.removeValue(forKey: key)
        }
    }

    private func prefetchNeighbors() {
        let visible = collectionView.bounds
        guard visible.width > 0, visible.height > 0 else { return }
        let movingUp = visible.minY < lastPrefetchOffset
        lastPrefetchOffset = visible.minY

        let ahead = max(visible.height * 1.6, 900)
        let behind = max(visible.height * 0.6, 360)
        let expanded = CGRect(
            x: visible.minX,
            y: visible.minY - (movingUp ? ahead : behind),
            width: visible.width,
            height: visible.height + ahead + behind
        )

        var candidates: [(key: PrefetchKey, distance: CGFloat)] = []
        var seen = Set<PrefetchKey>()
        guard let attrs = layout.layoutAttributesForElements(in: expanded) else { return }
        for attributes in attrs {
            guard !attributes.frame.intersects(visible),
                  case .entry(let id) = dataSource?.itemIdentifier(for: attributes.indexPath),
                  let entry = byID[id],
                  let image = entry.image
            else { continue }
            let maxSide = PhoneCardView.thumbnailSize(for: entry, compact: isCompact)
            let key = PrefetchKey(image: image, maxSide: maxSide)
            guard seen.insert(key).inserted, !ImageCache.hasImage(for: image, maxSide: maxSide) else { continue }
            let distance: CGFloat
            if attributes.frame.minY >= visible.maxY {
                distance = attributes.frame.minY - visible.maxY
            } else if attributes.frame.maxY <= visible.minY {
                distance = visible.minY - attributes.frame.maxY
            } else {
                distance = 0
            }
            candidates.append((key, distance))
        }

        candidates.sort { $0.distance < $1.distance }
        if candidates.count > Self.prefetchLimit {
            candidates.removeSubrange(Self.prefetchLimit...)
        }

        let wanted = Set(candidates.map(\.key))
        for key in Array(prefetching.keys) where !wanted.contains(key) {
            prefetching.removeValue(forKey: key)?.cancel()
        }
        for item in candidates {
            startPrefetch(item.key.image, maxSide: item.key.maxSide)
        }
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === horizontalSwipe else { return true }
        guard isCompact, selected.isEmpty else { return false }
        let velocity = horizontalSwipe.velocity(in: collectionView)
        return abs(velocity.x) > abs(velocity.y) * 1.5
    }

    @objc func handleHorizontalSwipeGesture(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .ended else { return }
        let translation = gesture.translation(in: collectionView)
        actions.swiped(CGSize(width: translation.x, height: translation.y))
    }
}
#endif
