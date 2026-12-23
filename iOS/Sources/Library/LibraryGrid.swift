import RiverDesign
import RiverGrid
import RiverImages
import RiverLibrary
import RiverUI
import SwiftUI
import UIKit

struct LibraryGrid: UIViewControllerRepresentable {
    let columns: Int
    let entries: [LibraryEntry]
    let similar: [LibraryEntry]
    let isSimilarLoading: Bool
    let isMatchesExpanded: Bool
    let library: Library
    let query: String
    let activeTag: String?
    let contextKey: String
    let selected: Set<Item.ID>
    let userTags: [String]
    let topInset: CGFloat
    let bottomInset: CGFloat
    let canHideHeader: Bool
    let isHeaderHidden: Bool
    let open: (LibraryEntry) -> Void
    let toggleSelect: (Item.ID) -> Void
    let pick: (String) -> Void
    let pin: (LibraryEntry) -> Void
    let delete: (LibraryEntry) -> Void
    let toggleTag: (Item.ID, String, Bool) -> Void
    let newTag: (LibraryEntry) -> Void
    let copyText: (LibraryEntry) -> Void
    let copyImage: (LibraryEntry) -> Void
    let copyLink: (LibraryEntry) -> Void
    let loadMore: () -> Void
    let toggleMatches: () -> Void
    let onHeaderHiddenChange: (Bool) -> Void
    let onPullOffset: (CGFloat) -> Void
    let onScrollDrag: (Bool) -> Void
    let onScrollActivity: (Bool) -> Void
    let onHorizontalSwipe: (CGSize) -> Void

    func makeUIViewController(context: Context) -> LibraryGridController {
        LibraryGridController(library: library)
    }

    func updateUIViewController(_ controller: LibraryGridController, context: Context) {
        controller.open = open
        controller.toggleSelect = toggleSelect
        controller.pick = pick
        controller.pin = pin
        controller.delete = delete
        controller.toggleTag = toggleTag
        controller.newTag = newTag
        controller.copyText = copyText
        controller.copyImage = copyImage
        controller.copyLink = copyLink
        controller.loadMore = loadMore
        controller.toggleMatches = toggleMatches
        controller.onHeaderHiddenChange = onHeaderHiddenChange
        controller.onPullOffset = onPullOffset
        controller.onScrollDrag = onScrollDrag
        controller.onScrollActivity = onScrollActivity
        controller.onHorizontalSwipe = onHorizontalSwipe
        controller.canHideHeader = canHideHeader
        controller.syncHeaderHidden(isHeaderHidden)
        controller.update(
            columns: columns,
            entries: entries,
            similar: similar,
            isSimilarLoading: isSimilarLoading,
            isMatchesExpanded: isMatchesExpanded,
            query: query,
            activeTag: activeTag,
            contextKey: contextKey,
            selected: selected,
            userTags: userTags,
            topInset: topInset,
            bottomInset: bottomInset
        )
    }
}

@MainActor
final class LibraryGridController: UIViewController, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching, UIGestureRecognizerDelegate {
    private static let prefetchLimit = 16

    enum Cell: Hashable, Sendable {
        case noMatches
        case entry(Item.ID)
        case similarHeader
    }

    var open: (LibraryEntry) -> Void = { _ in }
    var toggleSelect: (Item.ID) -> Void = { _ in }
    var pick: (String) -> Void = { _ in }
    var pin: (LibraryEntry) -> Void = { _ in }
    var delete: (LibraryEntry) -> Void = { _ in }
    var toggleTag: (Item.ID, String, Bool) -> Void = { _, _, _ in }
    var newTag: (LibraryEntry) -> Void = { _ in }
    var copyText: (LibraryEntry) -> Void = { _ in }
    var copyImage: (LibraryEntry) -> Void = { _ in }
    var copyLink: (LibraryEntry) -> Void = { _ in }
    var loadMore: () -> Void = {}
    var toggleMatches: () -> Void = {}
    var onHeaderHiddenChange: (Bool) -> Void = { _ in }
    var onPullOffset: (CGFloat) -> Void = { _ in }
    var onScrollDrag: (Bool) -> Void = { _ in }
    var onScrollActivity: (Bool) -> Void = { _ in }
    var onHorizontalSwipe: (CGSize) -> Void = { _ in }
    var canHideHeader = true

    private let library: Library
    private let layout = LibraryGridLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private var dataSource: UICollectionViewDiffableDataSource<Int, Cell>?
    private let horizontalSwipe = UIPanGestureRecognizer()

    private var columns = 2
    private var entries: [LibraryEntry] = []
    private var similar: [LibraryEntry] = []
    private var byID: [Item.ID: LibraryEntry] = [:]
    private var isSimilarLoading = false
    private var isMatchesExpanded = false
    private var query = ""
    private var activeTag: String?
    private var contextKey = ""
    private var selected: Set<Item.ID> = []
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
    private var hasAppeared = false
    private weak var openSwipeCell: LibraryCardCell?

    private struct PrefetchKey: Hashable {
        let file: FileID
        let maxSide: Int
    }

    init(library: Library) {
        self.library = library
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidLoad() {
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

        collectionView.register(LibraryCardCell.self, forCellWithReuseIdentifier: LibraryCardCell.reuseIdentifier)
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
                let view = collectionView.dequeueReusableCell(withReuseIdentifier: LibraryCardCell.reuseIdentifier, for: indexPath) as! LibraryCardCell
                self.configure(view, id: id)
                return view
            }
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.layout.setAppearance(isDark: self.traitCollection.userInterfaceStyle == .dark)
        }
        layout.setAppearance(isDark: traitCollection.userInterfaceStyle == .dark)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
        prefetchNeighbors()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        closeOpenSwipe(animated: false)
        idleTrimTask?.cancel()
        idleTrimTask = nil
        if isActivelyScrolling {
            isActivelyScrolling = false
            onScrollActivity(false)
        }
        cancelPrefetching()
    }

    func syncHeaderHidden(_ hidden: Bool) {
        reportedHeaderHidden = hidden
    }

    func update(
        columns newColumns: Int,
        entries newEntries: [LibraryEntry],
        similar newSimilar: [LibraryEntry],
        isSimilarLoading: Bool,
        isMatchesExpanded: Bool,
        query: String,
        activeTag: String?,
        contextKey: String,
        selected: Set<Item.ID>,
        userTags: [String],
        topInset: CGFloat,
        bottomInset: CGFloat
    ) {
        let insetsChanged = abs(topInset - self.topInset) > 0.5 || abs(bottomInset - self.bottomInset) > 0.5
        if insetsChanged {
            applyInsets(top: topInset, bottom: bottomInset)
        }

        let entriesChanged = newEntries != entries
        let similarChanged = newSimilar != similar
        let gridChanged = newColumns != columns
            || entriesChanged
            || similarChanged
            || isSimilarLoading != self.isSimilarLoading
            || isMatchesExpanded != self.isMatchesExpanded
            || query != self.query
            || activeTag != self.activeTag
            || contextKey != self.contextKey
        let selectionChanged = selected != self.selected || userTags != self.userTags

        guard gridChanged || selectionChanged else { return }

        let layoutChanged = newColumns != columns
        let sameContext = contextKey == self.contextKey
        let previousSelected = self.selected

        self.selected = selected
        self.userTags = userTags

        if !selected.isEmpty {
            closeOpenSwipe(animated: true)
        }

        if !gridChanged {
            reconfigureVisibleItems(selectionDeltaOnly: true, previousSelected: previousSelected)
            return
        }

        let uniqueEntries: [LibraryEntry]
        let uniqueSimilar: [LibraryEntry]
        if entriesChanged || similarChanged {
            var seen = Set<Item.ID>()
            seen.reserveCapacity(newEntries.count + newSimilar.count)
            uniqueEntries = newEntries.filter { seen.insert($0.id).inserted }
            uniqueSimilar = newSimilar.filter { seen.insert($0.id).inserted }
            var map: [Item.ID: LibraryEntry] = [:]
            map.reserveCapacity(uniqueEntries.count + uniqueSimilar.count)
            for entry in uniqueEntries { map[entry.id] = entry }
            for entry in uniqueSimilar { map[entry.id] = entry }
            byID = map
        } else {
            uniqueEntries = entries
            uniqueSimilar = similar
        }

        columns = newColumns
        entries = uniqueEntries
        similar = uniqueSimilar
        self.isSimilarLoading = isSimilarLoading
        self.isMatchesExpanded = isMatchesExpanded
        self.query = query
        self.activeTag = activeTag
        self.contextKey = contextKey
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
        isCompact ? twoRowCount(in: entries) : min(entries.count, 3)
    }

    private func applyGrid(sameContext: Bool, layoutChanged: Bool) {
        closeOpenSwipe(animated: false)

        let shownMatches = isSearch && !isMatchesExpanded ? Array(entries.prefix(collapsedCount)) : entries
        var cells: [Cell] = []
        var layoutItems: [LibraryGridLayout.Item] = []

        if isSearch && entries.isEmpty {
            cells.append(.noMatches)
            layoutItems.append(.noMatches(query: query))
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

    private func reconfigureVisibleItems(selectionDeltaOnly: Bool, previousSelected: Set<Item.ID>) {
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
                if let cell = collectionView.cellForItem(at: indexPath) as? LibraryCardCell {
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

    private func configure(_ cell: LibraryCardCell, id: Item.ID) {
        guard let entry = byID[id] else { return }
        cell.configure(
            entry: entry,
            isCompact: isCompact,
            library: library,
            query: query,
            activeTag: activeTag,
            isSelected: selected.contains(id),
            hasSelection: !selected.isEmpty,
            allowsSwipeDelete: !isCompact && selected.isEmpty,
            pick: { [weak self] tag in self?.pick(tag) },
            delete: { [weak self, weak cell] in
                guard let self else { return }
                if self.openSwipeCell === cell {
                    self.openSwipeCell = nil
                }
                self.delete(entry)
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
            toggle: { [weak self] in self?.toggleMatches() }
        )
    }

    private func closeOpenSwipe(animated: Bool) {
        guard let openSwipeCell else { return }
        self.openSwipeCell = nil
        openSwipeCell.closeSwipe(animated: animated)
    }

    private func twoRowCount(in list: [LibraryEntry]) -> Int {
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

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? LibraryCardCell)?.willDisplay()
        checkLoadMore(at: indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if let cardCell = cell as? LibraryCardCell {
            if openSwipeCell === cardCell {
                openSwipeCell = nil
            }
            cardCell.didEndDisplaying()
        }
    }

    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard openSwipeCell == nil,
              let cell = collectionView.cellForItem(at: indexPath) as? LibraryCardCell
        else { return }
        if cell.cardView.tagHit(at: cell.lastTouchPoint) == nil {
            cell.cardView.setPressed(true)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
        (collectionView.cellForItem(at: indexPath) as? LibraryCardCell)?.cardView.setPressed(false)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        if openSwipeCell != nil {
            closeOpenSwipe(animated: true)
            return
        }
        guard case .entry(let id) = dataSource?.itemIdentifier(for: indexPath),
              let entry = byID[id]
        else { return }
        if let cell = collectionView.cellForItem(at: indexPath) as? LibraryCardCell,
           let tag = cell.cardView.tagHit(at: cell.lastTouchPoint) {
            if !selected.isEmpty {
                toggleSelect(entry.id)
            } else {
                pick(tag)
            }
            return
        }
        if !selected.isEmpty {
            toggleSelect(entry.id)
        } else {
            open(entry)
        }
    }

    func collectionView(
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

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        highlightPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        targetedPreview(for: indexPath)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        dismissalPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        targetedPreview(for: indexPath)
    }

    private func targetedPreview(for indexPath: IndexPath) -> UITargetedPreview? {
        guard let cell = collectionView.cellForItem(at: indexPath) as? LibraryCardCell else { return nil }
        let target = cell.cardView.bodyView
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        parameters.visiblePath = UIBezierPath(roundedRect: target.bounds, cornerRadius: LibraryCardView.cornerRadius)
        return UITargetedPreview(view: target, parameters: parameters)
    }

    private func makeMenu(for entry: LibraryEntry) -> UIMenu {
        var elements: [UIMenuElement] = []

        let newTag = UIAction(title: "New Tag…", image: UIImage(systemName: "plus")) { [weak self] _ in
            self?.newTag(entry)
        }
        let tagActions = userTags.map { tag -> UIAction in
            let hasTag = entry.topics.contains(tag)
            return UIAction(
                title: "#\(tag)",
                state: hasTag ? .on : .off
            ) { [weak self] _ in
                self?.toggleTag(entry.id, tag, !hasTag)
            }
        }
        elements.append(UIMenu(
            title: "Tag", image: UIImage(systemName: "number"),
            children: [UIMenu(options: .displayInline, children: [newTag])] + tagActions
        ))

        if entry.hasPreview {
            elements.append(UIAction(title: "Copy Image", image: UIImage(systemName: "photo")) { [weak self] _ in
                self?.copyImage(entry)
            })
        }

        elements.append(UIAction(title: "Copy Text", image: UIImage(systemName: "square.on.square")) { [weak self] _ in
            self?.copyText(entry)
        })

        if entry.link != nil {
            elements.append(UIAction(title: "Copy Link", image: UIImage(systemName: "link")) { [weak self] _ in
                self?.copyLink(entry)
            })
        }

        elements.append(UIAction(
            title: entry.isPinned ? "Unpin" : "Pin",
            image: UIImage(systemName: entry.isPinned ? "pin.slash" : "pin")
        ) { [weak self] _ in
            self?.pin(entry)
        })

        if let activeTag, userTags.contains(activeTag), entry.topics.contains(activeTag) {
            elements.append(UIAction(title: "Remove #\(activeTag)", image: UIImage(systemName: "xmark")) { [weak self] _ in
                self?.toggleTag(entry.id, activeTag, false)
            })
        }

        let isSelected = selected.contains(entry.id)
        elements.append(UIAction(
            title: isSelected ? "Deselect" : "Select",
            image: UIImage(systemName: isSelected ? "checkmark.circle.fill" : "checkmark.circle")
        ) { [weak self] _ in
            self?.toggleSelect(entry.id)
        })

        let deleteAction = UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            self?.delete(entry)
        }
        elements.append(UIMenu(options: .displayInline, children: [deleteAction]))

        return UIMenu(children: elements)
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths {
            guard case .entry(let id) = dataSource?.itemIdentifier(for: indexPath),
                  let entry = byID[id],
                  entry.hasPreview,
                  let file = entry.picture?.file
            else { continue }
            startPrefetch(file: file, maxSide: LibraryCardView.thumbnailSize(for: entry, compact: isCompact))
        }
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths {
            guard case .entry(let id) = dataSource?.itemIdentifier(for: indexPath),
                  let entry = byID[id],
                  let file = entry.picture?.file
            else { continue }
            let key = PrefetchKey(file: file, maxSide: LibraryCardView.thumbnailSize(for: entry, compact: isCompact))
            prefetching.removeValue(forKey: key)?.cancel()
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        closeOpenSwipe(animated: true)
        beginScrollActivity()
        onScrollDrag(true)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        onScrollDrag(false)
        if !decelerate {
            endScrollActivity()
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        endScrollActivity()
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        endScrollActivity()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offset = scrollView.contentOffset.y + scrollView.adjustedContentInset.top

        if offset < 0 {
            lastPullOffset = offset
            onPullOffset(offset)
        } else if lastPullOffset < 0 {
            lastPullOffset = 0
            onPullOffset(0)
        }

        if offset <= 8 {
            scrollRun = 0
            lastScrollOffset = max(offset, 0)
            if reportedHeaderHidden {
                reportedHeaderHidden = false
                onHeaderHiddenChange(false)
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
                    onHeaderHiddenChange(true)
                } else if scrollRun < -14, reportedHeaderHidden {
                    reportedHeaderHidden = false
                    scrollRun = 0
                    onHeaderHiddenChange(false)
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
        onScrollActivity(true)
    }

    private func endScrollActivity() {
        if isActivelyScrolling {
            isActivelyScrolling = false
            onScrollActivity(false)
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
            LibraryCardView.trimCaches()
        }
    }

    private func checkLoadMore(at itemIndex: Int) {
        guard !isSearch || isMatchesExpanded, !entries.isEmpty else { return }
        let threshold = isCompact ? 12 : 6
        guard itemIndex >= entries.count - threshold, entries.count != lastLoadMoreCount else { return }
        lastLoadMoreCount = entries.count
        loadMore()
    }

    private func checkLoadMoreByOffset(_ scrollView: UIScrollView) {
        guard !isSearch || isMatchesExpanded, !entries.isEmpty, entries.count != lastLoadMoreCount else { return }
        let remaining = scrollView.contentSize.height - (scrollView.contentOffset.y + scrollView.bounds.height)
        guard remaining < max(scrollView.bounds.height * 1.4, 900) else { return }
        lastLoadMoreCount = entries.count
        loadMore()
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

    private func startPrefetch(file: FileID, maxSide: Int) {
        let key = PrefetchKey(file: file, maxSide: maxSide)
        guard prefetching[key] == nil, !ImageCache.hasImage(for: file, maxSide: maxSide) else { return }
        let library = self.library
        prefetching[key] = Task(priority: .utility) { [weak self] in
            await ImageCache.prefetch(file: file, maxSide: maxSide, from: library)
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
                  entry.hasPreview,
                  let file = entry.picture?.file
            else { continue }
            let maxSide = LibraryCardView.thumbnailSize(for: entry, compact: isCompact)
            let key = PrefetchKey(file: file, maxSide: maxSide)
            guard seen.insert(key).inserted, !ImageCache.hasImage(for: file, maxSide: maxSide) else { continue }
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
            startPrefetch(file: item.key.file, maxSide: item.key.maxSide)
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === horizontalSwipe else { return true }
        guard isCompact, selected.isEmpty else { return false }
        let velocity = horizontalSwipe.velocity(in: collectionView)
        return abs(velocity.x) > abs(velocity.y) * 1.5
    }

    @objc private func handleHorizontalSwipeGesture(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .ended else { return }
        let translation = gesture.translation(in: collectionView)
        onHorizontalSwipe(CGSize(width: translation.x, height: translation.y))
    }
}

@MainActor
private final class LibraryGridLayout: UICollectionViewLayout {
    enum Item: Equatable {
        case noMatches(query: String)
        case entry(LibraryEntry)
        case similarHeader
    }

    private static let horizontalPadding: CGFloat = 16
    private static let gap: CGFloat = 12
    private static let rowHeight: CGFloat = 192
    private static let noMatchesHeight: CGFloat = 54
    private static let similarHeaderHeight: CGFloat = 34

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
        let inner = max(0, width - Self.horizontalPadding * 2)
        var computed = Array(repeating: CGRect.zero, count: items.count)
        var y: CGFloat = 0

        if columns > 1 {
            let itemWidth = max(0, (inner - Self.gap * CGFloat(columns - 1)) / CGFloat(columns))

            func packEntries(_ sliceIndices: [Int]) {
                guard !sliceIndices.isEmpty else { return }
                let spans = sliceIndices.map { index -> Int in
                    if case .entry(let entry) = items[index] { return entry.isTall ? 2 : 1 }
                    return 1
                }
                let bands = GridPacking.bands(spans: spans, columns: columns)
                for band in bands {
                    for cell in band.cells {
                        let actualIndex = sliceIndices[cell.index]
                        let cellHeight = CGFloat(cell.rows) * Self.rowHeight + CGFloat(max(cell.rows - 1, 0)) * Self.gap
                        let frame = CGRect(
                            x: Self.horizontalPadding + CGFloat(cell.column) * (itemWidth + Self.gap),
                            y: y + CGFloat(cell.row) * (Self.rowHeight + Self.gap),
                            width: itemWidth,
                            height: cellHeight
                        )
                        computed[actualIndex] = Self.aligned(frame, scale: scale)
                    }
                    let bandHeight = CGFloat(band.rows) * Self.rowHeight + CGFloat(max(band.rows - 1, 0)) * Self.gap
                    y += bandHeight + Self.gap
                }
            }

            var currentBatch: [Int] = []
            for (index, item) in items.enumerated() {
                switch item {
                case .entry:
                    currentBatch.append(index)
                case .noMatches:
                    packEntries(currentBatch)
                    currentBatch.removeAll(keepingCapacity: true)
                    computed[index] = Self.aligned(
                        CGRect(x: Self.horizontalPadding, y: y, width: inner, height: Self.noMatchesHeight),
                        scale: scale
                    )
                    y += Self.noMatchesHeight + Self.gap
                case .similarHeader:
                    packEntries(currentBatch)
                    currentBatch.removeAll(keepingCapacity: true)
                    computed[index] = Self.aligned(
                        CGRect(x: Self.horizontalPadding, y: y, width: inner, height: Self.similarHeaderHeight),
                        scale: scale
                    )
                    y += Self.similarHeaderHeight + Self.gap
                }
            }
            packEntries(currentBatch)
            if y > 0 {
                y -= Self.gap
            }
        } else {
            for (index, item) in items.enumerated() {
                let height: CGFloat
                switch item {
                case .noMatches:
                    height = Self.noMatchesHeight
                case .similarHeader:
                    height = Self.similarHeaderHeight
                case .entry(let entry):
                    height = LibraryCardView.measureListHeight(for: entry, query: query, cardWidth: inner, isDark: isDark)
                }
                computed[index] = Self.aligned(
                    CGRect(x: Self.horizontalPadding, y: y, width: inner, height: height),
                    scale: scale
                )
                y += height + Self.gap
            }
            if y > 0 {
                y -= Self.gap
            }
        }

        frames = computed
        contentSize = CGSize(width: width, height: max(y, 0))
        cachedAttributes = computed.enumerated().map { index, frame in
            let attr = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: index, section: 0))
            attr.frame = frame
            return attr
        }

        var indexed: [(start: CGFloat, index: Int)] = []
        indexed.reserveCapacity(computed.count)
        var maxSpan: CGFloat = 0
        for (index, frame) in computed.enumerated() {
            if frame.height > maxSpan { maxSpan = frame.height }
            indexed.append((frame.minY, index))
        }
        indexed.sort { $0.start < $1.start }
        sortedByAxis = indexed
        maxItemSpan = maxSpan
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
private final class LibraryCardCell: UICollectionViewCell, UIGestureRecognizerDelegate {
    static let reuseIdentifier = "LibraryCardCell"
    private static let revealWidth: CGFloat = 86
    private static let actionGap: CGFloat = 8

    let cardView = LibraryCardView()
    private let deleteButton = UIButton(type: .system)
    private let swipePan = UIPanGestureRecognizer()

    private(set) var lastTouchPoint: CGPoint = .zero
    private var allowsSwipeDelete = false
    private var swipeOffset: CGFloat = 0
    private var panStartOffset: CGFloat = 0
    private var crossedFullSwipe = false
    private var onDelete: () -> Void = {}
    private var onSwipeOpened: (LibraryCardCell) -> Void = { _ in }
    private var onSwipeClosed: (LibraryCardCell) -> Void = { _ in }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        contentView.clipsToBounds = false
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = UIColor(Palette.danger)
        config.baseForegroundColor = .white
        config.image = UIImage(systemName: "trash", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        config.title = "Delete"
        config.imagePlacement = .top
        config.imagePadding = 5
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 12, weight: .semibold)
            return out
        }
        config.cornerStyle = .fixed
        config.background.cornerRadius = LibraryCardView.cornerRadius
        deleteButton.configuration = config
        deleteButton.layer.cornerCurve = .continuous
        deleteButton.clipsToBounds = true
        deleteButton.isHidden = true
        deleteButton.addTarget(self, action: #selector(handleDeleteTap), for: .touchUpInside)
        contentView.addSubview(deleteButton)

        contentView.addSubview(cardView)

        swipePan.addTarget(self, action: #selector(handleSwipePan(_:)))
        swipePan.delegate = self
        contentView.addGestureRecognizer(swipePan)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        cardView.bounds = contentView.bounds
        cardView.center = CGPoint(x: contentView.bounds.midX + swipeOffset, y: contentView.bounds.midY)
        layoutDeleteButton()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        allowsSwipeDelete = false
        setSwipeOffset(0, animated: false)
        cardView.prepareForReuse()
    }

    func willDisplay() {
        cardView.willDisplay()
    }

    func didEndDisplaying() {
        setSwipeOffset(0, animated: false)
        cardView.didEndDisplaying()
    }

    func configure(
        entry: LibraryEntry,
        isCompact: Bool,
        library: Library,
        query: String,
        activeTag: String?,
        isSelected: Bool,
        hasSelection: Bool,
        allowsSwipeDelete: Bool,
        pick: @escaping (String) -> Void,
        delete: @escaping () -> Void,
        onSwipeOpened: @escaping (LibraryCardCell) -> Void,
        onSwipeClosed: @escaping (LibraryCardCell) -> Void
    ) {
        self.allowsSwipeDelete = allowsSwipeDelete
        onDelete = delete
        self.onSwipeOpened = onSwipeOpened
        self.onSwipeClosed = onSwipeClosed
        if !allowsSwipeDelete && swipeOffset != 0 {
            setSwipeOffset(0, animated: true)
        }
        cardView.configure(
            entry: entry,
            isCompact: isCompact,
            library: library,
            query: query,
            activeTag: activeTag,
            isSelected: isSelected,
            hasSelection: hasSelection,
            pick: pick
        )
    }

    func closeSwipe(animated: Bool) {
        guard swipeOffset != 0 else { return }
        setSwipeOffset(0, animated: animated)
        onSwipeClosed(self)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first {
            lastTouchPoint = touch.location(in: cardView)
        }
        super.touchesBegan(touches, with: event)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === swipePan else { return true }
        guard allowsSwipeDelete else { return false }
        let point = swipePan.location(in: cardView)
        if swipeOffset == 0 && cardView.canHandleHorizontalTagPan(at: point) {
            return false
        }
        let velocity = swipePan.velocity(in: contentView)
        guard abs(velocity.x) > abs(velocity.y) * 1.4 else { return false }
        return velocity.x < 0 || swipeOffset < -0.5
    }

    @objc private func handleSwipePan(_ gesture: UIPanGestureRecognizer) {
        let width = contentView.bounds.width
        let fullSwipeThreshold = max(160, width * 0.52)
        switch gesture.state {
        case .began:
            panStartOffset = swipeOffset
            crossedFullSwipe = -swipeOffset >= fullSwipeThreshold
            cardView.setPressed(false, animated: false)
        case .changed:
            let dx = gesture.translation(in: contentView).x
            let raw = panStartOffset + dx
            let clamped = min(0, max(-width, raw))
            setSwipeOffset(clamped, animated: false)
            let isOver = -clamped >= fullSwipeThreshold
            if isOver != crossedFullSwipe {
                crossedFullSwipe = isOver
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        case .ended, .cancelled:
            let vx = gesture.velocity(in: contentView).x
            let shouldFullDelete = gesture.state == .ended
                && (-swipeOffset >= fullSwipeThreshold || (vx < -900 && -swipeOffset > 80))
            if shouldFullDelete {
                UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) {
                    self.setSwipeOffset(-width - 16, animated: false)
                } completion: { _ in
                    self.onDelete()
                }
            } else if gesture.state == .ended && (-swipeOffset >= Self.revealWidth * 0.5 || vx < -400) {
                setSwipeOffset(-Self.revealWidth, animated: true)
                onSwipeOpened(self)
            } else {
                setSwipeOffset(0, animated: true)
                onSwipeClosed(self)
            }
        default:
            break
        }
    }

    @objc private func handleDeleteTap() {
        onDelete()
    }

    private func setSwipeOffset(_ offset: CGFloat, animated: Bool) {
        swipeOffset = offset
        if animated {
            UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.4, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.cardView.center = CGPoint(x: self.contentView.bounds.midX + offset, y: self.contentView.bounds.midY)
                self.layoutDeleteButton()
            }
        } else {
            cardView.center = CGPoint(x: contentView.bounds.midX + offset, y: contentView.bounds.midY)
            layoutDeleteButton()
        }
    }

    private func layoutDeleteButton() {
        let revealed = max(0, -swipeOffset - Self.actionGap)
        deleteButton.isHidden = revealed <= 1
        guard !deleteButton.isHidden else { return }
        deleteButton.frame = CGRect(
            x: contentView.bounds.width - revealed,
            y: 0,
            width: revealed,
            height: contentView.bounds.height
        )
    }
}

@MainActor
private final class NoMatchesCell: UICollectionViewCell {
    static let reuseIdentifier = "NoMatchesCell"

    private let box = UIView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        box.layer.cornerRadius = LibraryCardView.cornerRadius
        box.layer.cornerCurve = .continuous
        box.layer.borderWidth = 1
        contentView.addSubview(box)

        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.numberOfLines = 2
        box.addSubview(label)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyAppearance()
        }
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func configure(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        label.text = "No exact matches for \"\(trimmed)\""
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        box.frame = contentView.bounds
        label.frame = box.bounds.insetBy(dx: 16, dy: 12)
    }

    private func applyAppearance() {
        box.backgroundColor = Palette.cardColor.resolvedColor(with: traitCollection)
        box.layer.borderColor = Palette.lineColor.resolvedColor(with: traitCollection).cgColor
        label.textColor = Palette.grayColor.resolvedColor(with: traitCollection)
    }
}

@MainActor
private final class SimilarHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "SimilarHeaderCell"

    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let toggleButton = UIButton(type: .system)
    private var onToggle: () -> Void = {}

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        titleLabel.text = "Similar"
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        contentView.addSubview(titleLabel)

        contentView.addSubview(detailLabel)

        spinner.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)
        spinner.hidesWhenStopped = true
        contentView.addSubview(spinner)

        toggleButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        toggleButton.contentHorizontalAlignment = .trailing
        toggleButton.addTarget(self, action: #selector(handleToggle), for: .touchUpInside)
        contentView.addSubview(toggleButton)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyAppearance()
        }
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    func configure(count: Int, isLoading: Bool, extra: Int, isExpanded: Bool, toggle: @escaping () -> Void) {
        onToggle = toggle
        if isLoading {
            detailLabel.isHidden = true
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
            detailLabel.isHidden = false
            if count == 0 {
                detailLabel.font = .systemFont(ofSize: 13)
                detailLabel.textColor = Palette.grayColor.resolvedColor(with: traitCollection).withAlphaComponent(0.65)
                detailLabel.text = "None"
            } else {
                detailLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
                detailLabel.textColor = Palette.grayColor.resolvedColor(with: traitCollection).withAlphaComponent(0.75)
                detailLabel.text = "\(count)"
            }
        }
        toggleButton.isHidden = extra <= 0
        if extra > 0 {
            toggleButton.setTitle(isExpanded ? "Show less" : "Show \(extra) more", for: .normal)
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = contentView.bounds.width
        let topPad: CGFloat = 10
        let bottomPad: CGFloat = 2
        let midY = topPad + (contentView.bounds.height - topPad - bottomPad) / 2

        let titleSize = titleLabel.sizeThatFits(CGSize(width: width, height: 24))
        titleLabel.frame = CGRect(x: 0, y: midY - titleSize.height / 2, width: titleSize.width, height: titleSize.height)

        let detailX = titleLabel.frame.maxX + 8
        if !spinner.isHidden {
            let sSize = spinner.bounds.size
            spinner.center = CGPoint(x: detailX + sSize.width / 2, y: midY)
        }
        if !detailLabel.isHidden {
            let dSize = detailLabel.sizeThatFits(CGSize(width: width - detailX, height: 24))
            detailLabel.frame = CGRect(x: detailX, y: midY - dSize.height / 2, width: dSize.width, height: dSize.height)
        }

        if !toggleButton.isHidden {
            let bSize = toggleButton.sizeThatFits(CGSize(width: width, height: 28))
            toggleButton.frame = CGRect(x: width - bSize.width, y: midY - bSize.height / 2, width: bSize.width, height: bSize.height)
        }
    }

    @objc private func handleToggle() {
        onToggle()
    }

    private func applyAppearance() {
        titleLabel.textColor = Palette.grayColor.resolvedColor(with: traitCollection)
        toggleButton.setTitleColor(Palette.inkColor.resolvedColor(with: traitCollection), for: .normal)
    }
}
