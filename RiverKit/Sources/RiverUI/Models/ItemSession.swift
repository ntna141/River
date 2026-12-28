import RiverLibrary

@MainActor
public protocol ItemSession: AnyObject {
    var note: OpenNote { get }
    var shareSheet: ShareSheet { get }
    var shareContent: ShareContent { get }
    var isShowingOptions: Bool { get }
    var isAskingDelete: Bool { get }
    var canShare: Bool { get }
    func toggleOptions()
    func closeOptions()
    func askDelete()
}

extension ItemSession {
    public var canDelete: Bool { note.draft.id != nil && !note.draft.isGone }
    public var hasOptions: Bool { canShare || canDelete }
    public var isUsingOptions: Bool { isShowingOptions || isAskingDelete }

    var itemName: String {
        switch note.entry?.kind {
        case .text, nil: "note"
        case .screen: "image"
        case .link: "link"
        case .file: "file"
        }
    }

    public func confirmDelete(_ delete: @escaping @MainActor (Item.ID) async -> Bool) async {
        guard isAskingDelete else { return }
        closeOptions()
        await note.draft.flush()
        guard canDelete, let id = note.draft.id else { return }
        note.draft.isBeingDeleted = true
        if await !delete(id) {
            note.draft.isBeingDeleted = false
        }
    }
}
