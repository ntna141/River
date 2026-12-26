public struct TagMenu: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case autoTag, removeAutoTags, rename, reorder, delete
    }

    public struct Item: Equatable, Sendable {
        public let title: String
        public let symbol: String
        public let action: Action
        public var isEnabled = true
    }

    public let sections: [[Item]]

    public init(autoCount: Int, isModelReady: Bool, canReorder: Bool = false) {
        var tagging = [Item(title: "Run Auto-tag", symbol: "bolt", action: .autoTag, isEnabled: isModelReady)]
        if autoCount > 0 {
            tagging.append(Item(
                title: "Remove \(autoCount) Auto-\(autoCount == 1 ? "tag" : "tags")", symbol: "xmark", action: .removeAutoTags
            ))
        }
        var editing = [Item(title: "Rename", symbol: "pencil", action: .rename)]
        if canReorder {
            editing.append(Item(title: "Reorder Tags", symbol: "arrow.up.arrow.down", action: .reorder))
        }
        editing.append(Item(title: "Delete Tag", symbol: "trash", action: .delete))
        sections = [tagging, editing]
    }
}
