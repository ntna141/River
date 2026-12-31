import RiverGrid
import RiverLibrary
import RiverUI
import SwiftUI

struct LibraryGrid: UIViewControllerRepresentable {
    let library: Library
    let list: EntryList
    let actions: EntryActions
    let columns: Int
    let contextKey: String
    let topInset: CGFloat
    let bottomInset: CGFloat
    let canHideHeader: Bool
    let isHeaderHidden: Bool
    let select: (Set<Item.ID>) -> Void
    let newTag: (LibraryEntry) -> Void
    let onHeaderHiddenChange: (Bool) -> Void
    let onPullOffset: (CGFloat) -> Void
    let onScrollDrag: (Bool) -> Void
    let onScrollActivity: (Bool) -> Void
    let onHorizontalSwipe: (CGSize) -> Void

    func makeCoordinator() -> EntryCards {
        EntryCards()
    }

    func makeUIViewController(context: Context) -> PhoneGridController {
        let library = library
        return PhoneGridController(pictures: CardPictures(
            fetchImage: { name, maxSide in try? await library.thumbnail(of: FileID(rawValue: name), maxSide: maxSide) },
            cachedIcon: { AppIcons.cachedIcon(for: $0) },
            loadIcon: { await AppIcons.loadIcon(for: $0, from: library) }
        ))
    }

    func updateUIViewController(_ controller: PhoneGridController, context: Context) {
        let cards = context.coordinator
        var content = PhoneGridContent()
        cards.show(list, in: &content)
        content.columns = columns
        content.contextKey = contextKey
        content.topInset = topInset
        content.bottomInset = bottomInset
        content.canHideHeader = canHideHeader
        content.isHeaderHidden = isHeaderHidden
        controller.actions = gridActions(for: cards)
        controller.update(content)
    }

    private func gridActions(for cards: EntryCards) -> PhoneGridActions {
        var grid = PhoneGridActions()
        cards.connect(actions, to: &grid)
        grid.select = { select(Set($0.map(Item.ID.init(rawValue:)))) }
        grid.newTag = cards.act(newTag)
        grid.headerHidden = onHeaderHiddenChange
        grid.pulled = onPullOffset
        grid.dragging = onScrollDrag
        grid.scrolling = onScrollActivity
        grid.swiped = onHorizontalSwipe
        return grid
    }
}
