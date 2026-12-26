struct CardMenu: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case openBeside
        case select
        case newTag
        case tag(String, add: Bool)
        case copyImage
        case copyText
        case copyLink
        case pin
        case delete
    }

    enum Mark: Equatable, Sendable {
        case off, mixed, on
    }

    struct Item: Equatable, Sendable {
        let title: String
        var symbol: String?
        var mark = Mark.off
        let action: Action
    }

    enum Element: Equatable, Sendable {
        case item(Item)
        case submenu(title: String, symbol: String, sections: [[Item]])
    }

    let sections: [[Element]]

    init(
        for card: GridCard, selected: Set<GridCard.ID>, byID: [GridCard.ID: GridCard], activeTag: String?, userTags: [String],
        opensBeside: Bool = false, canSelect: Bool = true, canAddTag: Bool = true
    ) {
        let isSelected = selected.contains(card.id)
        let isBatch = isSelected && selected.count > 1
        let targets = isBatch ? selected.compactMap { byID[$0] } : [card]

        var opening: [Element] = []
        if opensBeside, !isBatch {
            opening.append(.item(Item(title: "Open to the Side", symbol: "rectangle.righthalf.inset.filled", action: .openBeside)))
        }
        if canSelect {
            opening.append(.item(Item(
                title: isSelected ? "Deselect" : "Select",
                symbol: isSelected ? "checkmark.circle.fill" : "checkmark.circle", action: .select
            )))
        }

        var editing: [Element] = []
        let newTag = canAddTag ? [Item(title: "New Tag…", symbol: "plus", action: .newTag)] : []
        let tags = userTags.map { name in
            let count = targets.count { $0.topics.contains(name) }
            let mark: Mark = count == 0 ? .off : count == targets.count ? .on : .mixed
            return Item(title: "#\(name)", mark: mark, action: .tag(name, add: mark != .on))
        }
        let tagSections = [newTag, tags].filter { !$0.isEmpty }
        if !tagSections.isEmpty {
            editing.append(.submenu(title: "Tag", symbol: "number", sections: tagSections))
        }
        if !isBatch {
            if card.hasPreview {
                editing.append(.item(Item(title: "Copy Image", symbol: "photo", action: .copyImage)))
            }
            editing.append(.item(Item(title: "Copy Text", symbol: "square.on.square", action: .copyText)))
            if card.hasLink {
                editing.append(.item(Item(title: "Copy Link", symbol: "link", action: .copyLink)))
            }
            editing.append(.item(Item(
                title: card.isPinned ? "Unpin" : "Pin", symbol: card.isPinned ? "pin.slash" : "pin", action: .pin
            )))
        }
        if let activeTag, userTags.contains(activeTag), targets.contains(where: { $0.topics.contains(activeTag) }) {
            editing.append(.item(Item(title: "Remove #\(activeTag)", symbol: "xmark", action: .tag(activeTag, add: false))))
        }

        let delete = Item(title: isBatch ? "Delete \(selected.count) Items" : "Delete", symbol: "trash", action: .delete)
        sections = [opening, editing, [.item(delete)]].filter { !$0.isEmpty }
    }
}
