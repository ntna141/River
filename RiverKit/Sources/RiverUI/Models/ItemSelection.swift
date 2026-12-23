import RiverLibrary

public struct ItemSelection: Equatable {
    public enum Question: Equatable {
        case delete(Set<Item.ID>)
        case discard
    }

    private static let discardWarning = 5

    public private(set) var isSelecting = false
    public private(set) var items: Set<Item.ID> = []
    public private(set) var isTagPickerOpen = false
    public private(set) var question: Question?
    private let allowsEmpty: Bool

    public init(allowsEmpty: Bool) {
        self.allowsEmpty = allowsEmpty
    }

    public func targets(of id: Item.ID) -> Set<Item.ID> {
        items.contains(id) ? items : [id]
    }

    public mutating func select(_ ids: Set<Item.ID>) {
        items = ids
        isSelecting = true
        settle(endsWhenEmpty: !allowsEmpty)
    }

    public mutating func toggle(_ id: Item.ID) {
        select(items.symmetricDifference([id]))
    }

    public mutating func remove(_ ids: Set<Item.ID>) {
        guard !items.isDisjoint(with: ids) else { return }
        items.subtract(ids)
        settle(endsWhenEmpty: true)
    }

    public mutating func keep(_ visible: Set<Item.ID>) {
        remove(items.subtracting(visible))
    }

    public mutating func clear() {
        items = []
        settle(endsWhenEmpty: true)
    }

    public mutating func leave() {
        if items.count >= Self.discardWarning {
            question = .discard
        } else {
            clear()
        }
    }

    public mutating func openTagPicker() {
        isTagPickerOpen = !items.isEmpty
    }

    public mutating func closeTagPicker() {
        isTagPickerOpen = false
    }

    public mutating func toggleTagPicker() {
        isTagPickerOpen = !isTagPickerOpen && !items.isEmpty
    }

    public mutating func requestDelete(_ ids: Set<Item.ID>) -> Set<Item.ID> {
        isTagPickerOpen = false
        guard ids.count > 1 else { return ids }
        question = .delete(ids)
        return []
    }

    public mutating func confirmDelete() -> Set<Item.ID> {
        guard case .delete(let ids) = question else { return [] }
        question = nil
        return ids
    }

    public mutating func dismissQuestion() {
        question = nil
    }

    private mutating func settle(endsWhenEmpty: Bool) {
        guard items.isEmpty else { return }
        isTagPickerOpen = false
        if question == .discard {
            question = nil
        }
        if endsWhenEmpty {
            isSelecting = false
        }
    }
}
