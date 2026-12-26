import Foundation
import Observation
import RiverLibrary

public struct LoadedNote: Sendable {
    public let entry: LibraryEntry
    public let initial: (text: String, version: Data)?
    public let pictures: [String: EditorPicture]

    public init(entry: LibraryEntry, initial: (text: String, version: Data)?, pictures: [String: EditorPicture] = [:]) {
        self.entry = entry
        self.initial = initial
        self.pictures = pictures
    }
}

@MainActor @Observable
public final class OpenNote {
    public let draft: Draft
    public let tags: EntryTags
    public private(set) var pictures: [String: EditorPicture]
    public private(set) var arePicturesLoaded: Bool
    private let opened: LibraryEntry?
    private let store: any NoteStore
    @ObservationIgnored private var following: Task<Void, Never>?

    public var entry: LibraryEntry? { opened ?? draft.createdEntry }

    public init(store: any NoteStore, initialTags: [String] = []) {
        self.store = store
        opened = nil
        draft = Draft(library: store, initialTags: initialTags)
        tags = EntryTags(library: store, draft: draft, initialTags: initialTags)
        pictures = [:]
        arePicturesLoaded = true
    }

    public init(store: any NoteStore, entry: LibraryEntry) {
        self.store = store
        opened = entry
        draft = Draft(library: store, id: entry.id)
        tags = EntryTags(library: store, entry: entry)
        pictures = [:]
        arePicturesLoaded = false
    }

    public init(store: any NoteStore, loaded: LoadedNote) {
        self.store = store
        opened = loaded.entry
        draft = Draft(library: store, id: loaded.entry.id, initial: loaded.initial, isGone: loaded.initial == nil)
        tags = EntryTags(library: store, entry: loaded.entry)
        pictures = loaded.pictures
        arePicturesLoaded = true
    }

    public func open() {
        guard following == nil else { return }
        following = Task {
            async let text: Void = draft.follow()
            async let names: Void = tags.follow()
            for await _ in await store.updates() {
                await loadPictures()
            }
            _ = await (text, names)
        }
    }

    public func close() async {
        let following = following
        self.following = nil
        following?.cancel()
        await following?.value
        await draft.flush()
    }

    public func addPicture(_ data: Data) async -> String? {
        let name = await draft.addPicture(data)
        await loadPictures()
        return name
    }

    private func loadPictures() async {
        guard let id = draft.id, let found = try? await store.pictures(of: id) else { return }
        if found != pictures {
            pictures = found
        }
        arePicturesLoaded = true
    }
}
