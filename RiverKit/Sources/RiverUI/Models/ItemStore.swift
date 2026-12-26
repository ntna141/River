public import RiverLibrary

@MainActor
public protocol ItemStore: AnyObject {
    func setPinned(_ isPinned: Bool, _ id: Item.ID) async -> Bool
    func movePin(_ id: Item.ID, after previous: Item.ID?, before next: Item.ID?) async -> Bool
    func tag(_ ids: Set<Item.ID>, with tag: String) async -> Bool
    func untag(_ ids: Set<Item.ID>, from tag: String) async -> Bool
    func delete(_ ids: Set<Item.ID>) async -> Bool
    func restore(_ ids: Set<Item.ID>) async -> Bool
    func copyText(of entry: LibraryEntry) async -> Bool
    func copyImage(_ file: FileID) async -> Bool
}

extension [LibraryEntry] {
    public func movingPin(_ id: Item.ID, after previous: Item.ID?, before next: Item.ID?) -> [LibraryEntry] {
        guard let from = firstIndex(where: { $0.id == id }) else { return self }
        var moved = self
        let entry = moved.remove(at: from)
        let place = next.flatMap { next in moved.firstIndex { $0.id == next } }
            ?? previous.flatMap { previous in moved.firstIndex { $0.id == previous }.map { $0 + 1 } }
            ?? moved.prefix { $0.isPinned }.count
        moved.insert(entry, at: place)
        return moved
    }
}
