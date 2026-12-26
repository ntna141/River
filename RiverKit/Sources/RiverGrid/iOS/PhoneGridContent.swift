#if os(iOS)
import CoreGraphics

public struct PhoneGridContent: CardContent {
    public var columns = 2
    public var entries: [GridCard] = []
    public var similar: [GridCard] = []
    public var isSimilarLoading = false
    public var isMatchesExpanded = false
    public var query = ""
    public var tag: String?
    public var contextKey = ""
    public var selected: Set<GridCard.ID> = []
    public var userTags: [String] = []
    public var topInset: CGFloat = 94
    public var bottomInset: CGFloat = 68
    public var canHideHeader = true
    public var isHeaderHidden = false

    public init() {}
}

@MainActor
public struct PhoneGridActions: CardActions {
    public var open: (GridCard.ID) -> Void = { _ in }
    public var toggleSelect: (GridCard.ID) -> Void = { _ in }
    public var pick: (String) -> Void = { _ in }
    public var pin: (GridCard.ID) -> Void = { _ in }
    public var delete: (GridCard.ID) -> Void = { _ in }
    public var toggleTag: (Set<GridCard.ID>, String, Bool) -> Void = { _, _, _ in }
    public var newTag: (GridCard.ID) -> Void = { _ in }
    public var copyText: (GridCard.ID) -> Void = { _ in }
    public var copyImage: (GridCard.ID) -> Void = { _ in }
    public var copyLink: (GridCard.ID) -> Void = { _ in }
    public var loadMore: () -> Void = {}
    public var toggleMatches: () -> Void = {}
    public var headerHidden: (Bool) -> Void = { _ in }
    public var pulled: (CGFloat) -> Void = { _ in }
    public var dragging: (Bool) -> Void = { _ in }
    public var scrolling: (Bool) -> Void = { _ in }
    public var swiped: (CGSize) -> Void = { _ in }

    public init() {}
}

public struct PhoneGridPictures: Sendable {
    public let fetchImage: @Sendable (_ name: String, _ maxSide: Int) async -> CGImage?

    public init(fetchImage: @escaping @Sendable (_ name: String, _ maxSide: Int) async -> CGImage?) {
        self.fetchImage = fetchImage
    }
}
#endif
