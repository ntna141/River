import Foundation
import Observation
import RiverLibrary

@MainActor @Observable
public final class EntryTags {
    public private(set) var names: [String]
    public private(set) var available: [String] = []
    private let library: Library
    private let id: Item.ID?
    private let draft: Draft?
    private var pendingWrites = 0

    private var activeID: Item.ID? {
        id ?? draft?.id
    }

    public init(library: Library, entry: LibraryEntry) {
        self.library = library
        id = entry.id
        draft = nil
        names = entry.topics
    }

    public init(library: Library, draft: Draft, initialTags: [String]) {
        self.library = library
        id = nil
        self.draft = draft
        names = initialTags
    }

    public func follow() async {
        await reload()
        for await _ in await library.updates() {
            await reload()
        }
    }

    private func reload() async {
        if let infos = try? await library.tagInfos() {
            let fetched = infos.map(\.name)
            if pendingWrites == 0 {
                available = fetched
            } else {
                var merged = fetched
                for tag in names where !merged.contains(tag) {
                    merged.insert(tag, at: 0)
                }
                available = merged
            }
        }
        if pendingWrites == 0, let itemID = activeID, let item = try? await library.item(itemID) {
            names = item.tags.filter { $0 != item.origin }.sorted()
        }
    }

    public func add(_ name: String) {
        let isNew = !names.contains(name)
        if isNew {
            names.insert(name, at: 0)
        }
        if !available.contains(name) {
            available.insert(name, at: 0)
        }
        guard let itemID = activeID else {
            if let draft, !draft.pendingTags.contains(name) {
                draft.pendingTags.append(name)
            }
            return
        }
        pendingWrites += 1
        Task {
            defer { pendingWrites -= 1 }
            do {
                try await library.tag(itemID, name)
            } catch {
                if isNew {
                    names.removeAll { $0 == name }
                }
            }
        }
    }

    public func remove(_ name: String) {
        guard let place = names.firstIndex(of: name) else { return }
        names.remove(at: place)
        guard let itemID = activeID else {
            draft?.pendingTags.removeAll { $0 == name }
            return
        }
        pendingWrites += 1
        Task {
            defer { pendingWrites -= 1 }
            do {
                try await library.untag(itemID, name)
            } catch {
                names.insert(name, at: min(place, names.count))
            }
        }
    }
}
