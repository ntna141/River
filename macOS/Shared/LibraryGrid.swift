import AppKit
import RiverGrid
import RiverLibrary
import RiverUI
import SwiftUI

struct LibraryGrid: NSViewControllerRepresentable {
    typealias Presentation = GridPresentation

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
    let newTag: ((Set<Item.ID>, CGRect) -> Void)?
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
        newTag: ((Set<Item.ID>, CGRect) -> Void)? = nil,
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
        self.newTag = newTag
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
        newTag: ((Set<Item.ID>, CGRect) -> Void)?,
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
            newTag: newTag,
            copyText: copyText,
            copyImage: copyImage,
            copyLink: copyLink,
            loadMore: loadMore,
            toggleMatches: toggleMatches,
            create: create
        )
    }

    func makeNSViewController(context: Context) -> GridController {
        GridController(presentation: presentation, pictures: pictures)
    }

    func makeCoordinator() -> EntryCards {
        EntryCards()
    }

    private var pictures: GridPictures {
        let fetchImage = fetchImage
        return GridPictures(
            fetchImage: { name, maxSide in await fetchImage(FileID(rawValue: name), maxSide) },
            cachedIcon: { AppIcons.cachedCGIcon(for: $0) },
            loadIcon: { await AppIcons.loadCGIcon(for: $0) }
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: GridController, context: Context) -> CGSize? {
        if let row = presentation.row {
            return CGSize(width: proposal.width ?? row.cardSize.width + row.edgeInset * 2, height: row.height)
        }
        return proposal.replacingUnspecifiedDimensions()
    }

    func updateNSViewController(_ controller: GridController, context: Context) {
        let cards = context.coordinator
        cards.show(entries, similar: similar)
        controller.pictures = pictures
        controller.allowsSelection = allowsSelection
        controller.allowsPinDrag = allowsPinDrag
        controller.actions = actions(for: cards)
        controller.update(content(of: cards))
    }

    private func content(of cards: EntryCards) -> GridContent {
        var content = GridContent()
        content.entries = cards.entries
        content.similar = cards.similar
        content.isSimilarLoading = isSimilarLoading
        content.isMatchesExpanded = isMatchesExpanded
        content.query = query
        content.tag = tag
        content.loading = Set(loading.map(\.rawValue))
        content.selected = Set(selected.map(\.rawValue))
        content.isSelecting = isSelecting
        content.userTags = userTags
        content.showsCreate = create != nil
        content.moreTitle = moreTitle
        return content
    }

    private func actions(for cards: EntryCards) -> GridActions {
        func act(_ perform: @escaping (LibraryEntry) -> Void) -> (GridCard.ID) -> Void {
            { [weak cards] id in
                if let entry = cards?[id] {
                    perform(entry)
                }
            }
        }
        var actions = GridActions()
        actions.open = act(open)
        actions.openBeside = openBeside.map(act)
        actions.toggleSelect = { toggleSelect(Item.ID(rawValue: $0)) }
        actions.clearSelection = clearSelection
        actions.pick = pick
        actions.pin = act(pin)
        actions.move = { [weak cards] id, previous, next in
            if let cards, let entry = cards[id] {
                move(entry, previous.flatMap { cards[$0] }, next.flatMap { cards[$0] })
            }
        }
        actions.dragging = dragging
        actions.delete = act(delete)
        actions.deleteSelected = { deleteSelected(Set($0.map(Item.ID.init(rawValue:)))) }
        actions.toggleTag = { toggleTag(Set($0.map(Item.ID.init(rawValue:))), $1, $2) }
        actions.newTag = newTag.map { newTag in
            { newTag(Set($0.map(Item.ID.init(rawValue:))), $1) }
        }
        actions.copyText = act(copyText)
        actions.copyImage = act(copyImage)
        actions.copyLink = act(copyLink)
        actions.loadMore = loadMore
        actions.toggleMatches = toggleMatches
        actions.openMore = openMore
        actions.create = create ?? {}
        return actions
    }
}
