import RiverGrid
import RiverLibrary

public struct EntryList {
    var entries: [LibraryEntry]
    var similar: [LibraryEntry] = []
    var isSimilarLoading = false
    var isMatchesExpanded = false
    var query: String
    var tag: String?
    var selected: Set<Item.ID> = []
    var userTags: [String]

    public init(_ entries: [LibraryEntry], query: String, tag: String?, userTags: [String]) {
        self.entries = entries
        self.query = query
        self.tag = tag
        self.userTags = userTags
    }

    @MainActor
    public init(_ model: LibraryModel, selected: Set<Item.ID>, isMatchesExpanded: Bool) {
        self.init(model.entries, query: model.request.query, tag: model.picked, userTags: model.userTags)
        similar = model.similar
        isSimilarLoading = model.isSearchingMeaning
        self.selected = selected
        self.isMatchesExpanded = isMatchesExpanded
    }
}

@MainActor
public struct EntryActions {
    let open: (LibraryEntry) -> Void
    let pick: (String) -> Void
    let delete: (LibraryEntry) -> Void
    let pin: (LibraryEntry) -> Void
    let copyText: (LibraryEntry) -> Void
    let copyImage: (LibraryEntry) -> Void
    let copyLink: (LibraryEntry) -> Void
    public var toggleTag: (Set<Item.ID>, String, Bool) -> Void
    public var toggleSelect: (Item.ID) -> Void = { _ in }
    public var loadMore: () -> Void = {}
    public var toggleMatches: () -> Void = {}

    public init(
        _ actions: ItemActions<some ItemStore>, open: @escaping (LibraryEntry) -> Void, pick: @escaping (String) -> Void,
        delete: @escaping (LibraryEntry) -> Void
    ) {
        self.open = open
        self.pick = pick
        self.delete = delete
        pin = actions.togglePin
        copyText = actions.copyText
        copyImage = actions.copyImage
        copyLink = actions.copyLink
        toggleTag = actions.toggleTag
    }
}

extension EntryCards {
    public func show(_ list: EntryList, in content: inout some CardContent) {
        show(list.entries, similar: list.similar)
        content.entries = entries
        content.similar = similar
        content.isSimilarLoading = list.isSimilarLoading
        content.isMatchesExpanded = list.isMatchesExpanded
        content.query = list.query
        content.tag = list.tag
        content.selected = Set(list.selected.map(\.rawValue))
        content.userTags = list.userTags
    }

    public func connect(_ entries: EntryActions, to grid: inout some CardActions) {
        grid.open = act(entries.open)
        grid.toggleSelect = { entries.toggleSelect(Item.ID(rawValue: $0)) }
        grid.pick = entries.pick
        grid.pin = act(entries.pin)
        grid.delete = act(entries.delete)
        grid.toggleTag = { entries.toggleTag(Set($0.map(Item.ID.init(rawValue:))), $1, $2) }
        grid.copyText = act(entries.copyText)
        grid.copyImage = act(entries.copyImage)
        grid.copyLink = act(entries.copyLink)
        grid.loadMore = entries.loadMore
        grid.toggleMatches = entries.toggleMatches
    }

    public func act(_ perform: @escaping (LibraryEntry) -> Void) -> (GridCard.ID) -> Void {
        { [weak self] id in
            if let entry = self?[id] {
                perform(entry)
            }
        }
    }
}
