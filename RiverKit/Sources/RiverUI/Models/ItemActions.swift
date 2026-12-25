import Foundation
import RiverDesign
import RiverLibrary

@MainActor
public struct ItemActions {
    private static let failed = "exclamationmark.triangle"

    private let model: LibraryModel
    private let toast: Toast

    public init(model: LibraryModel, toast: Toast) {
        self.model = model
        self.toast = toast
    }

    public func togglePin(_ entry: LibraryEntry) {
        Task {
            if await model.setPinned(!entry.isPinned, entry) {
                toast.show(entry.isPinned ? "Unpinned" : "Pinned", symbol: entry.isPinned ? "pin.slash" : "pin")
            } else {
                toast.show(entry.isPinned ? "Could not unpin" : "Could not pin", symbol: Self.failed)
            }
        }
    }

    public func movePin(_ entry: LibraryEntry, after previous: LibraryEntry?, before next: LibraryEntry?) {
        Task {
            if await !model.movePin(entry, after: previous, before: next) {
                toast.show("Could not move", symbol: Self.failed)
            }
        }
    }

    public func moveTag(_ tag: String, after previous: String?, before next: String?) {
        Task {
            if await !model.moveTag(tag, after: previous, before: next) {
                toast.show("Could not move", symbol: Self.failed)
            }
        }
    }

    public func toggleTag(_ ids: Set<Item.ID>, tag: String, add: Bool) {
        Task {
            let ok = add ? await model.tag(ids, with: tag) : await model.untag(ids, from: tag)
            if ok {
                toast.show(add ? "Tagged #\(tag)" : "Removed #\(tag)", symbol: "number")
            } else {
                toast.show("Could not update tag", symbol: Self.failed)
            }
        }
    }

    public func delete(_ ids: Set<Item.ID>, then cleanUp: @escaping () -> Void) {
        guard !ids.isEmpty else { return }
        Task {
            if await model.delete(ids) {
                cleanUp()
                toast.show(ids.count == 1 ? "Deleted" : "Deleted \(ids.count) items", symbol: "trash") { [model, weak toast] in
                    guard let toast else { return }
                    ItemActions(model: model, toast: toast).restore(ids)
                }
            } else {
                toast.show("Could not delete", symbol: Self.failed)
            }
        }
    }

    private func restore(_ ids: Set<Item.ID>) {
        Task {
            if await model.restore(ids) {
                toast.show(ids.count == 1 ? "Restored" : "Restored \(ids.count) items", symbol: "arrow.uturn.backward")
            } else {
                toast.show("Could not restore", symbol: Self.failed)
            }
        }
    }

    public func importFiles(_ files: [URL]) {
        guard !files.isEmpty else { return }
        let library = model.library
        let tags = Set(model.request.tag.map { [$0] } ?? [])
        toast.show(
            files.count == 1 ? "Adding \(files[0].lastPathComponent)" : "Adding \(files.count) files", symbol: "square.and.arrow.down",
            spelledOut: true
        )
        Task {
            var added = 0
            var failure: String?
            for file in files {
                let isScoped = file.startAccessingSecurityScopedResource()
                defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
                do {
                    try await FileImport.bring(file, into: library, tags: tags)
                    added += 1
                } catch {
                    failure = (error as? FileImport.Failure)?.errorDescription ?? "Could not add \(file.lastPathComponent)"
                }
            }
            if let failure {
                toast.show(added == 0 ? failure : "Added \(added) of \(files.count). \(failure)", symbol: Self.failed, spelledOut: true)
            } else {
                toast.show(added == 1 ? "Added" : "Added \(added) files", spelledOut: true)
            }
        }
    }

    public func saveLink(_ url: URL, with queue: ImportQueue) {
        let tags = model.request.tag.map { [$0] } ?? []
        let name = url.host() ?? url.absoluteString
        toast.show("Saving \(name)", symbol: "link", spelledOut: true)
        Task {
            do {
                switch try await queue.outcome(of: queue.enqueue(url, tags: tags)) {
                case .saved: toast.show("Saved \(name)", spelledOut: true)
                case .failed: toast.show("Could not save \(name). Try again in Settings.", symbol: Self.failed, spelledOut: true)
                case .cancelled: break
                }
            } catch {
                toast.show("Could not save \(name)", symbol: Self.failed, spelledOut: true)
            }
        }
    }

    public func copyText(_ entry: LibraryEntry) {
        let library = model.library
        Task {
            var text = entry.kind.isCapture ? await PreparedCapture.capturedText(for: entry, library: library) : ""
            if text.isEmpty {
                text = (try? await library.item(entry.id).text) ?? ""
            }
            if text.isEmpty {
                toast.show("No text to copy", symbol: Self.failed)
            } else {
                Clipboard.copy(text)
                toast.show("Text copied")
            }
        }
    }

    public func copyImage(_ entry: LibraryEntry) {
        guard let picture = entry.picture else { return }
        let library = model.library
        Task {
            if let image = try? await library.thumbnail(of: picture.file, maxSide: 8192) {
                Clipboard.copy(image)
                toast.show("Image copied")
            } else {
                toast.show("Could not copy image", symbol: Self.failed)
            }
        }
    }

    public func copyLink(_ entry: LibraryEntry) {
        guard let link = entry.link else { return }
        Clipboard.copy(link.absoluteString)
        toast.show("Link copied")
    }
}
