public protocol CardContent {
    var entries: [GridCard] { get set }
    var similar: [GridCard] { get set }
    var isSimilarLoading: Bool { get set }
    var isMatchesExpanded: Bool { get set }
    var query: String { get set }
    var tag: String? { get set }
    var selected: Set<GridCard.ID> { get set }
    var userTags: [String] { get set }
}

@MainActor
public protocol CardActions {
    var open: (GridCard.ID) -> Void { get set }
    var toggleSelect: (GridCard.ID) -> Void { get set }
    var pick: (String) -> Void { get set }
    var pin: (GridCard.ID) -> Void { get set }
    var delete: (GridCard.ID) -> Void { get set }
    var toggleTag: (Set<GridCard.ID>, String, Bool) -> Void { get set }
    var copyText: (GridCard.ID) -> Void { get set }
    var copyImage: (GridCard.ID) -> Void { get set }
    var copyLink: (GridCard.ID) -> Void { get set }
    var loadMore: () -> Void { get set }
    var toggleMatches: () -> Void { get set }
}
