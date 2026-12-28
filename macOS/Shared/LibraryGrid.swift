import AppKit
import RiverGrid
import RiverLibrary
import RiverUI
import SwiftUI

struct LibraryGrid: NSViewControllerRepresentable {
    typealias Presentation = GridPresentation

    var presentation = Presentation.grid
    let list: EntryList
    let actions: EntryActions
    let fetchImage: @Sendable (FileID, Int) async -> CGImage?
    var loading: Set<Item.ID> = []
    var isSelecting = false
    var allowsSelection = true
    var allowsPinDrag = true
    var openBeside: ((LibraryEntry) -> Void)?
    var clearSelection: () -> Void = {}
    let move: (_ entry: LibraryEntry, _ previous: LibraryEntry?, _ next: LibraryEntry?) -> Void
    let dragging: (Bool) -> Void
    var deleteSelected: (Set<Item.ID>) -> Void = { _ in }
    let newTag: (Set<Item.ID>, CGRect) -> Void
    var moreTitle: String?
    var openMore: () -> Void = {}
    var create: (() -> Void)?
    var pointed: Item.ID?
    var movePointed: (CGRect?) -> Void = { _ in }

    func makeNSViewController(context: Context) -> GridController {
        GridController(presentation: presentation, pictures: pictures)
    }

    func makeCoordinator() -> EntryCards {
        EntryCards()
    }

    private var pictures: CardPictures {
        let fetchImage = fetchImage
        return CardPictures(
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
        var content = GridContent()
        cards.show(list, in: &content)
        content.loading = Set(loading.map(\.rawValue))
        content.isSelecting = isSelecting
        content.showsCreate = create != nil
        content.moreTitle = moreTitle
        content.pointed = pointed?.rawValue
        controller.pictures = pictures
        controller.allowsSelection = allowsSelection
        controller.allowsPinDrag = allowsPinDrag
        controller.actions = gridActions(for: cards)
        controller.update(content)
    }

    private func gridActions(for cards: EntryCards) -> GridActions {
        var grid = GridActions()
        cards.connect(actions, to: &grid)
        grid.openBeside = openBeside.map(cards.act)
        grid.clearSelection = clearSelection
        grid.move = { [weak cards] id, previous, next in
            if let cards, let entry = cards[id] {
                move(entry, previous.flatMap { cards[$0] }, next.flatMap { cards[$0] })
            }
        }
        grid.dragging = dragging
        grid.deleteSelected = { deleteSelected(Set($0.map(Item.ID.init(rawValue:)))) }
        grid.newTag = { newTag(Set($0.map(Item.ID.init(rawValue:))), $1) }
        grid.openMore = openMore
        grid.create = create ?? {}
        grid.movePointed = movePointed
        return grid
    }
}
