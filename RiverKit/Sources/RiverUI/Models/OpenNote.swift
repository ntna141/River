import Foundation
import Observation
import RiverDesign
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

    public var cover: String? { entry.cover(in: pictures) }
}

extension LibraryEntry {
    func cover(in pictures: [String: EditorPicture]) -> String? {
        guard kind.isCapture, let fileID = picture?.file else { return nil }
        return pictures.first { $0.value.file.id == fileID }?.key
    }
}

@MainActor @Observable
public final class OpenNote {
    public let draft: Draft
    public let tags: EntryTags
    public private(set) var pictures: [String: EditorPicture]
    public private(set) var arePicturesLoaded: Bool
    public private(set) var sources: [SourceLink] = []
    private let opened: LibraryEntry?
    private let store: any NoteStore
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var hasNewestPictures: Bool
    @ObservationIgnored private weak var toast: Toast?

    public var entry: LibraryEntry? { opened ?? draft.createdEntry }
    public var cover: String? { entry?.cover(in: pictures) }

    var export: NoteExport {
        NoteExport(title: draft.title, body: draft.body, item: draft.id, cover: cover, store: store)
    }

    public init(store: any NoteStore, initialTags: [String] = [], onCreated: ((LibraryEntry) -> Void)? = nil) {
        self.store = store
        opened = nil
        draft = Draft(library: store, initialTags: initialTags, onCreated: onCreated)
        tags = EntryTags(library: store, draft: draft, initialTags: initialTags)
        pictures = [:]
        arePicturesLoaded = true
        hasNewestPictures = true
    }

    public init(store: any NoteStore, entry: LibraryEntry) {
        self.store = store
        opened = entry
        draft = Draft(library: store, id: entry.id)
        tags = EntryTags(library: store, entry: entry)
        pictures = [:]
        arePicturesLoaded = false
        hasNewestPictures = false
    }

    public init(store: any NoteStore, loaded: LoadedNote) {
        self.store = store
        opened = loaded.entry
        draft = Draft(library: store, id: loaded.entry.id, initial: loaded.initial, isGone: loaded.initial == nil)
        tags = EntryTags(library: store, entry: loaded.entry)
        pictures = loaded.pictures
        arePicturesLoaded = true
        hasNewestPictures = true
    }

    public func reportFailures(to toast: Toast) {
        self.toast = toast
        draft.onFailure = { [weak toast] in toast?.fail("Could not save the note. River will keep trying.") }
        tags.reportFailures(to: toast)
    }

    public func open() {
        guard following == nil else { return }
        following = Task { await follow() }
    }

    public func follow() async {
        async let text: Void = draft.follow()
        async let names: Void = tags.follow()
        for await _ in await store.updates() {
            if hasNewestPictures {
                hasNewestPictures = false
            } else {
                await loadPictures()
            }
        }
        _ = await (text, names)
    }

    public func loadSources() async {
        guard let opened, let found = try? await store.sources(of: opened.id) else { return }
        sources = found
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
        if name == nil {
            toast?.fail("Could not add image")
        }
        await loadPictures()
        return name
    }

    public func copyPicture(_ key: String) async -> String? {
        let name = await draft.copyPicture(EditorPicture.file(ofKey: key))
        if name == nil {
            toast?.fail("Could not copy image")
        }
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
