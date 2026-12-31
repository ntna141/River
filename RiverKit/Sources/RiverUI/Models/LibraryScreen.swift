import RiverLibrary

public struct LibraryScreen: Equatable {
    public enum Question: Hashable, Sendable {
        case delete(Set<Item.ID>)
        case deleteTag(String)
        case discard
    }

    public enum Panel: Hashable, Sendable {
        case add
        case importing
        case photos
        case selectionTags
        case cardTags
        case question(Question)
    }

    public enum Naming: Equatable, Sendable {
        case newTag
        case renaming(String)
    }

    private static let discardWarning = 5

    public private(set) var items: Set<Item.ID> = []
    public private(set) var panel: Panel?
    public var naming: Naming?

    public init() {}

    public var isSelecting: Bool { !items.isEmpty }
    public var isIdle: Bool { panel == nil && naming == nil }

    public var question: Question? {
        if case .question(let question) = panel { question } else { nil }
    }

    public var renaming: String? {
        if case .renaming(let tag) = naming { tag } else { nil }
    }

    public subscript(isShowing shown: Panel) -> Bool {
        get { panel == shown }
        set {
            if newValue {
                open(shown)
            } else {
                close(shown)
            }
        }
    }

    public mutating func open(_ next: Panel) {
        switch next {
        case .selectionTags, .question(.discard):
            guard isSelecting else { return }
        case .add, .importing, .photos, .cardTags, .question(.delete), .question(.deleteTag):
            break
        }
        panel = next
    }

    public mutating func close(_ shown: Panel) {
        if panel == shown {
            panel = nil
        }
    }

    public mutating func toggle(_ next: Panel) {
        if panel == next {
            panel = nil
        } else {
            open(next)
        }
    }

    public mutating func closePanel() {
        switch panel {
        case .add, .selectionTags, .cardTags: panel = nil
        case .importing, .photos, .question, nil: break
        }
    }

    public func targets(of ids: Set<Item.ID>) -> Set<Item.ID> {
        items.isDisjoint(with: ids) ? ids : items
    }

    public mutating func select(_ ids: Set<Item.ID>) {
        let wasSelecting = isSelecting
        items = ids
        if isSelecting != wasSelecting {
            close(.add)
        }
        if !isSelecting {
            close(.selectionTags)
            close(.question(.discard))
        }
    }

    public mutating func toggle(_ id: Item.ID) {
        select(items.symmetricDifference([id]))
    }

    public mutating func remove(_ ids: Set<Item.ID>) {
        select(items.subtracting(ids))
    }

    public mutating func keep(_ visible: Set<Item.ID>) {
        select(items.intersection(visible))
    }

    @MainActor
    public mutating func keepShown(in model: LibraryModel) {
        guard isSelecting, !model.isSearchingMeaning else { return }
        keep(Set(model.entries.map(\.id)).union(model.similar.map(\.id)))
    }

    public mutating func clear() {
        select([])
    }

    public mutating func leave() {
        if items.count >= Self.discardWarning {
            panel = .question(.discard)
        } else {
            clear()
        }
    }

    public mutating func requestDelete(_ ids: Set<Item.ID>) -> Set<Item.ID> {
        closePanel()
        guard ids.count > 1 else { return ids }
        panel = .question(.delete(ids))
        return []
    }

    public mutating func confirmDelete() -> Set<Item.ID> {
        guard case .question(.delete(let ids)) = panel else { return [] }
        panel = nil
        return ids
    }

    public mutating func requestDelete(tag: String) {
        closePanel()
        panel = .question(.deleteTag(tag))
    }

    public mutating func confirmTagDelete() -> String? {
        guard case .question(.deleteTag(let tag)) = panel else { return nil }
        panel = nil
        return tag
    }

    public mutating func dismissQuestion() {
        if question != nil {
            panel = nil
        }
    }
}
