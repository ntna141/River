import Foundation
import RiverDesign
import RiverLibrary

let failed = "exclamationmark.triangle"

extension Toast {
    public func copyText(_ text: String) {
        guard !text.allSatisfy(\.isWhitespace) else {
            show("No text to copy", symbol: failed)
            return
        }
        Clipboard.copy(text)
        show("Text copied")
    }
}

public protocol LinkImports: Sendable {
    func save(_ link: URL, tags: [String]) async throws -> ImportQueue.Outcome
}

extension ImportQueue: LinkImports {
    public func save(_ link: URL, tags: [String]) async throws -> Outcome {
        try await outcome(of: enqueue(link, tags: tags))
    }
}

@MainActor
public struct ItemActions<Store: ItemStore> {
    private let store: Store
    private let toast: Toast

    public init(store: Store, toast: Toast) {
        self.store = store
        self.toast = toast
    }

    public func togglePin(_ entry: LibraryEntry) {
        Task {
            if await store.setPinned(!entry.isPinned, entry.id) {
                toast.show(entry.isPinned ? "Unpinned" : "Pinned", symbol: entry.isPinned ? "pin.slash" : "pin")
            } else {
                toast.show(entry.isPinned ? "Could not unpin" : "Could not pin", symbol: failed)
            }
        }
    }

    public func movePin(_ entry: LibraryEntry, after previous: LibraryEntry?, before next: LibraryEntry?) {
        Task {
            if await !store.movePin(entry.id, after: previous?.id, before: next?.id) {
                toast.show("Could not move", symbol: failed)
            }
        }
    }

    public func toggleTag(_ ids: Set<Item.ID>, tag: String, add: Bool) {
        Task {
            let ok = add ? await store.tag(ids, with: tag) : await store.untag(ids, from: tag)
            if ok {
                toast.show(add ? "Tagged #\(tag)" : "Removed #\(tag)", symbol: "number")
            } else {
                toast.show("Could not update tag", symbol: failed)
            }
        }
    }

    public func delete(_ ids: Set<Item.ID>, then cleanUp: @escaping () -> Void) {
        guard !ids.isEmpty else { return }
        Task {
            if await store.delete(ids) {
                cleanUp()
                toast.show(ids.count == 1 ? "Deleted" : "Deleted \(ids.count) items", symbol: "trash") { [store, weak toast] in
                    guard let toast else { return }
                    ItemActions(store: store, toast: toast).restore(ids)
                }
            } else {
                toast.show("Could not delete", symbol: failed)
            }
        }
    }

    private func restore(_ ids: Set<Item.ID>) {
        Task {
            if await store.restore(ids) {
                toast.show(ids.count == 1 ? "Restored" : "Restored \(ids.count) items", symbol: "arrow.uturn.backward")
            } else {
                toast.show("Could not restore", symbol: failed)
            }
        }
    }

    public func copyText(_ entry: LibraryEntry) {
        Task {
            if await store.copyText(of: entry) {
                toast.show("Text copied")
            } else {
                toast.show("No text to copy", symbol: failed)
            }
        }
    }

    public func copyImage(_ entry: LibraryEntry) {
        guard let picture = entry.picture else { return }
        Task {
            if await store.copyImage(picture.file) {
                toast.show("Image copied")
            } else {
                toast.show("Could not copy image", symbol: failed)
            }
        }
    }

    public func copyLink(_ entry: LibraryEntry) {
        guard let link = entry.link else { return }
        Clipboard.copy(link.absoluteString)
        toast.show("Link copied")
    }

    public func saveLink(_ url: URL, tags: [String], with imports: some LinkImports) {
        let name = url.host() ?? url.absoluteString
        toast.show("Saving \(name)", symbol: "link", spelledOut: true)
        Task {
            do {
                switch try await imports.save(url, tags: tags) {
                case .saved: toast.show("Saved \(name)", spelledOut: true)
                case .failed: toast.show("Could not save \(name). Try again in Settings.", symbol: failed, spelledOut: true)
                case .cancelled: break
                }
            } catch {
                toast.show("Could not save \(name)", symbol: failed, spelledOut: true)
            }
        }
    }
}

extension ItemActions where Store == LibraryModel {
    public func moveTag(_ tag: String, after previous: String?, before next: String?) {
        Task {
            if await !store.moveTag(tag, after: previous, before: next) {
                toast.show("Could not move", symbol: failed)
            }
        }
    }

    public func importFiles(_ files: [URL], with queue: ImportQueue) {
        guard !files.isEmpty else { return }
        let tags = store.request.tag.map { [$0] } ?? []
        toast.show(
            files.count == 1 ? "Adding \(files[0].lastPathComponent)" : "Adding \(files.count) files", symbol: "square.and.arrow.down",
            spelledOut: true
        )
        Task {
            let added = await queue.add(files, tags: tags)
            if let failure = added.failure {
                let detail = files.count == 1 ? failure : "Added \(added.saved) of \(files.count). \(failure)"
                toast.show(detail, symbol: failed, spelledOut: true)
            } else if added.saved == 0, added.duplicates > 0 {
                toast.show("Already in River", symbol: "checkmark", spelledOut: true)
            } else {
                toast.show(added.saved == 1 ? "Added" : "Added \(added.saved) files", spelledOut: true)
            }
        }
    }

    public func saveLink(_ url: URL, with queue: ImportQueue) {
        saveLink(url, tags: store.request.tag.map { [$0] } ?? [], with: queue)
    }
}
