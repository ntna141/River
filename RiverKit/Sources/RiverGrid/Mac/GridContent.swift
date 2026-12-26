#if os(macOS)
import CoreGraphics

public struct GridContent: CardContent, Equatable {
    public var entries: [GridCard] = []
    public var similar: [GridCard] = []
    public var isSimilarLoading = false
    public var isMatchesExpanded = false
    public var query = ""
    public var tag: String?
    public var loading: Set<GridCard.ID> = []
    public var selected: Set<GridCard.ID> = []
    public var isSelecting = false
    public var userTags: [String] = []
    public var showsCreate = false
    public var moreTitle: String?

    public init() {}
}

@MainActor
public struct GridActions: CardActions {
    public var open: (GridCard.ID) -> Void = { _ in }
    public var openBeside: ((GridCard.ID) -> Void)?
    public var toggleSelect: (GridCard.ID) -> Void = { _ in }
    public var clearSelection: () -> Void = {}
    public var pick: (String) -> Void = { _ in }
    public var pin: (GridCard.ID) -> Void = { _ in }
    public var move: (_ card: GridCard.ID, _ previous: GridCard.ID?, _ next: GridCard.ID?) -> Void = { _, _, _ in }
    public var dragging: (Bool) -> Void = { _ in }
    public var delete: (GridCard.ID) -> Void = { _ in }
    public var deleteSelected: (Set<GridCard.ID>) -> Void = { _ in }
    public var toggleTag: (Set<GridCard.ID>, String, Bool) -> Void = { _, _, _ in }
    public var newTag: ((_ cards: Set<GridCard.ID>, _ place: CGRect) -> Void)?
    public var copyText: (GridCard.ID) -> Void = { _ in }
    public var copyImage: (GridCard.ID) -> Void = { _ in }
    public var copyLink: (GridCard.ID) -> Void = { _ in }
    public var loadMore: () -> Void = {}
    public var toggleMatches: () -> Void = {}
    public var openMore: () -> Void = {}
    public var create: () -> Void = {}

    public init() {}
}

public struct GridPictures: Sendable {
    public let fetchImage: @Sendable (_ name: String, _ maxSide: Int) async -> CGImage?
    public let cachedIcon: @MainActor @Sendable (_ appID: String) -> CGImage?
    public let loadIcon: @MainActor @Sendable (_ appID: String) async -> CGImage?

    public init(
        fetchImage: @escaping @Sendable (_ name: String, _ maxSide: Int) async -> CGImage?,
        cachedIcon: @escaping @MainActor @Sendable (_ appID: String) -> CGImage?,
        loadIcon: @escaping @MainActor @Sendable (_ appID: String) async -> CGImage?
    ) {
        self.fetchImage = fetchImage
        self.cachedIcon = cachedIcon
        self.loadIcon = loadIcon
    }
}
#endif
