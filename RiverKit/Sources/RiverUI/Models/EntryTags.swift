import Foundation
import Observation
import RiverDesign
import RiverLibrary

@MainActor @Observable
public final class EntryTags {
    public private(set) var names: [String]
    public private(set) var available: [String] = []
    @ObservationIgnored private weak var toast: Toast?
    private let library: any NoteStore
    private let id: Item.ID?
    private let draft: Draft?
    private var pendingWrites = 0
    private var changes = 0

    private var activeID: Item.ID? {
        id ?? draft?.id
    }

    public init(library: any NoteStore, entry: LibraryEntry) {
        self.library = library
        id = entry.id
        draft = nil
        names = entry.topics
    }

    public init(library: any NoteStore, draft: Draft, initialTags: [String]) {
        self.library = library
        id = nil
        self.draft = draft
        names = initialTags
    }

    public func reportFailures(to toast: Toast) {
        self.toast = toast
    }

    public func follow() async {
        await reload()
        for await _ in await library.updates() {
            await reload()
        }
    }

    private func reload() async {
        let known = changes
        guard let found = try? await library.tags(of: activeID) else { return }
        guard pendingWrites == 0, known == changes else {
            available = names.filter { !found.available.contains($0) } + found.available
            return
        }
        available = found.available
        if let chosen = found.chosen {
            names = chosen
        }
    }

    public func add(_ name: String) {
        changes += 1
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
                try await library.addTag(name, to: itemID)
            } catch {
                if isNew {
                    names.removeAll { $0 == name }
                }
                toast?.show("Could not update tag", symbol: failed)
            }
        }
    }

    public func remove(_ name: String) {
        guard let place = names.firstIndex(of: name) else { return }
        changes += 1
        names.remove(at: place)
        guard let itemID = activeID else {
            draft?.pendingTags.removeAll { $0 == name }
            return
        }
        pendingWrites += 1
        Task {
            defer { pendingWrites -= 1 }
            do {
                try await library.removeTag(name, from: itemID)
            } catch {
                names.insert(name, at: min(place, names.count))
                toast?.show("Could not update tag", symbol: failed)
            }
        }
    }
}
