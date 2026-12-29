import Foundation
import RiverDesign
import RiverLibrary

extension Toast {
    public func copyText(_ text: String) {
        guard !text.allSatisfy(\.isWhitespace) else {
            fail("No text to copy")
            return
        }
        Clipboard.copy(text)
        show("Text copied")
    }

    func copyLink(_ link: URL) {
        Clipboard.copy(link.absoluteString)
        show("Link copied")
    }

    func copied(_ hasImage: Bool) {
        if hasImage {
            show("Image copied")
        } else {
            fail("Could not copy image")
        }
    }
}

public protocol Imports: Sendable {
    func save(_ link: URL, tags: [String]) async throws -> ImportQueue.Outcome
    func add(_ files: [URL], tags: [String]) async -> ImportQueue.Added
}

extension ImportQueue: Imports {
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
                toast.fail(entry.isPinned ? "Could not unpin" : "Could not pin")
            }
        }
    }

    public func movePin(_ entry: LibraryEntry, after previous: LibraryEntry?, before next: LibraryEntry?) {
        Task {
            if await !store.movePin(entry.id, after: previous?.id, before: next?.id) {
                toast.fail("Could not move")
            }
        }
    }

    public func toggleTag(_ ids: Set<Item.ID>, tag: String, add: Bool) {
        Task {
            let ok = add ? await store.tag(ids, with: tag) : await store.untag(ids, from: tag)
            if ok {
                toast.show(add ? "Tagged #\(tag)" : "Removed #\(tag)", symbol: "number")
            } else {
                toast.fail("Could not update tag")
            }
        }
    }

    public func delete(_ ids: Set<Item.ID>, then cleanUp: @escaping () -> Void) {
        guard !ids.isEmpty else { return }
        Task { _ = await remove(ids, then: cleanUp) }
    }

    public func remove(_ ids: Set<Item.ID>, then cleanUp: () -> Void) async -> Bool {
        guard await store.delete(ids) else {
            toast.fail("Could not delete")
            return false
        }
        cleanUp()
        toast.show(ids.count == 1 ? "Deleted" : "Deleted \(ids.count) items", symbol: "trash") { [store, weak toast] in
            guard let toast else { return }
            ItemActions(store: store, toast: toast).restore(ids)
        }
        return true
    }

    private func restore(_ ids: Set<Item.ID>) {
        Task {
            if await store.restore(ids) {
                toast.show(ids.count == 1 ? "Restored" : "Restored \(ids.count) items", symbol: "arrow.uturn.backward")
            } else {
                toast.fail("Could not restore")
            }
        }
    }

    public func copyText(_ entry: LibraryEntry) {
        Task {
            if await store.copyText(of: entry) {
                toast.show("Text copied")
            } else {
                toast.fail("No text to copy")
            }
        }
    }

    public func copyImage(_ entry: LibraryEntry) {
        guard let picture = entry.picture else { return }
        Task { toast.copied(await store.copyImage(picture.file)) }
    }

    public func copyLink(_ entry: LibraryEntry) {
        if let link = entry.link {
            toast.copyLink(link)
        }
    }

    public func saveLink(_ url: URL, tags: [String], with imports: some Imports) {
        let name = url.host() ?? url.absoluteString
        toast.show("Saving \(name)", symbol: "link")
        Task {
            do {
                switch try await imports.save(url, tags: tags) {
                case .saved: toast.show("Saved \(name)")
                case .failed: toast.fail("Could not save \(name). Try again in Settings.")
                case .cancelled: break
                }
            } catch {
                toast.fail("Could not save \(name)")
            }
        }
    }

    public func importFiles(_ files: [URL], tags: [String], with imports: some Imports) {
        guard !files.isEmpty else { return }
        toast.show(
            files.count == 1 ? "Adding \(files[0].lastPathComponent)" : "Adding \(files.count) files", symbol: "square.and.arrow.down"
        )
        Task {
            let added = await imports.add(files, tags: tags)
            if let failure = added.failure {
                let detail = files.count == 1 ? failure : "Added \(added.saved) of \(files.count). \(failure)"
                toast.fail(detail)
            } else if added.saved == 0, added.duplicates > 0 {
                toast.show("Already in River", symbol: "checkmark")
            } else {
                toast.show(added.saved == 1 ? "Added" : "Added \(added.saved) files")
            }
        }
    }
}

extension ItemActions where Store == LibraryModel {
    public func moveTag(_ tag: String, after previous: String?, before next: String?) {
        Task {
            if await !store.moveTag(tag, after: previous, before: next) {
                toast.fail("Could not move")
            }
        }
    }

    public func importFiles(_ files: [URL], with queue: ImportQueue) {
        importFiles(files, tags: store.request.tag.map { [$0] } ?? [], with: queue)
    }

    public func importPhotos(_ photos: [PhotoImporter.Photo], with importer: PhotoImporter) {
        guard !photos.isEmpty else { return }
        guard !importer.isRunning else {
            toast.fail("Still adding photos. Try again when that is done.")
            return
        }
        toast.show(photos.count == 1 ? "Adding photo" : "Adding \(photos.count) photos", symbol: "square.and.arrow.down")
        importer.start(photos, tags: Set(store.request.tag.map { [$0] } ?? []))
        Task {
            await importer.wait()
            guard case .finished(let imported, let skipped, let failed) = importer.state else { return }
            if failed > 0 {
                toast.fail(
                    photos.count == 1
                        ? "Could not read the photo" : "Added \(imported) of \(photos.count). \(failed) could not be read."
                )
            } else if imported > 0 {
                toast.show(imported == 1 ? "Added" : "Added \(imported) photos")
            } else if skipped > 0 {
                toast.show("Already in River")
            } else {
                toast.show("Import stopped", symbol: "stop.fill")
            }
        }
    }

    public func saveLink(_ url: URL, with queue: ImportQueue) {
        saveLink(url, tags: store.request.tag.map { [$0] } ?? [], with: queue)
    }
}
