import RiverGrid
import RiverLibrary
import RiverUI
import SwiftUI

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

    func makeCoordinator() -> EntryCards {
        EntryCards()
    }

    func makeUIViewController(context: Context) -> PhoneGridController {
        let library = library
        return PhoneGridController(pictures: PhoneGridPictures { name, maxSide in
            try? await library.thumbnail(of: FileID(rawValue: name), maxSide: maxSide)
        })
    }

    func updateUIViewController(_ controller: PhoneGridController, context: Context) {
        let cards = context.coordinator
        cards.show(entries, similar: similar)
        controller.actions = actions(for: cards)
        controller.update(content(of: cards))
    }

    private func content(of cards: EntryCards) -> PhoneGridContent {
        var content = PhoneGridContent()
        content.columns = columns
        content.entries = cards.entries
        content.similar = cards.similar
        content.isSimilarLoading = isSimilarLoading
        content.isMatchesExpanded = isMatchesExpanded
        content.query = query
        content.tag = activeTag
        content.contextKey = contextKey
        content.selected = Set(selected.map(\.rawValue))
        content.userTags = userTags
        content.topInset = topInset
        content.bottomInset = bottomInset
        content.canHideHeader = canHideHeader
        content.isHeaderHidden = isHeaderHidden
        return content
    }

    private func actions(for cards: EntryCards) -> PhoneGridActions {
        func act(_ perform: @escaping (LibraryEntry) -> Void) -> (GridCard.ID) -> Void {
            { [weak cards] id in
                if let entry = cards?[id] {
                    perform(entry)
                }
            }
        }
        var actions = PhoneGridActions()
        actions.open = act(open)
        actions.toggleSelect = { toggleSelect(Item.ID(rawValue: $0)) }
        actions.pick = pick
        actions.pin = act(pin)
        actions.delete = act(delete)
        actions.toggleTag = { toggleTag(Item.ID(rawValue: $0), $1, $2) }
        actions.newTag = act(newTag)
        actions.copyText = act(copyText)
        actions.copyImage = act(copyImage)
        actions.copyLink = act(copyLink)
        actions.loadMore = loadMore
        actions.toggleMatches = toggleMatches
        actions.headerHidden = onHeaderHiddenChange
        actions.pulled = onPullOffset
        actions.dragging = onScrollDrag
        actions.scrolling = onScrollActivity
        actions.swiped = onHorizontalSwipe
        return actions
    }
}
