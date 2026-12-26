import Foundation
import Observation
import RiverLibrary

@MainActor @Observable
public final class Draft {
    public var text = "" {
        didSet {
            if !isUpdatingParts {
                let parsed = Titled(text)
                parsedTitle = parsed.title
                parsedBody = parsed.body
            }
            let nonEmpty = !text.isEmpty
            if hasText != nonEmpty {
                hasText = nonEmpty
            }
            if text != oldValue, !isShowing {
                isSettled = false
                schedule()
            }
        }
    }

    public var title: String {
        get {
            _ = text
            return parsedTitle
        }
        set {
            let clean = newValue.split(whereSeparator: \.isNewline).joined(separator: " ")
            let note = Titled(title: clean, body: parsedBody)
            parsedTitle = clean
            isUpdatingParts = true
            text = note.text
            isUpdatingParts = false
        }
    }

    public var body: String {
        get {
            _ = text
            return parsedBody
        }
        set {
            let note = Titled(title: parsedTitle, body: newValue)
            parsedBody = newValue
            isUpdatingParts = true
            text = note.text
            isUpdatingParts = false
        }
    }

    public private(set) var id: Item.ID?
    public private(set) var createdEntry: LibraryEntry?
    public var pendingTags: [String] = []
    public private(set) var isLoaded = false
    public private(set) var isGone = false
    public private(set) var isSettled = true
    public private(set) var hasText = false

    private let library: any NoteStore
    private let quiet: Duration
    private let onCreated: ((LibraryEntry) -> Void)?
    private var version: Data?
    private var timer: Task<Void, Never>?
    private var active: Task<Void, Never>?
    private var isShowing = false
    private var isEditing = false
    private var isFollowing = false
    @ObservationIgnored private var parsedTitle = ""
    @ObservationIgnored private var parsedBody = ""
    @ObservationIgnored private var isUpdatingParts = false

    public init(
        library: any NoteStore, id: Item.ID, initial: (text: String, version: Data)? = nil, isGone: Bool = false,
        quiet: Duration = .milliseconds(600)
    ) {
        self.library = library
        self.id = id
        self.quiet = quiet
        self.onCreated = nil
        if let initial {
            let parsed = Titled(initial.text)
            parsedTitle = parsed.title
            parsedBody = parsed.body
            text = initial.text
            hasText = !initial.text.isEmpty
            version = initial.version
            isLoaded = true
        } else if isGone {
            self.isGone = true
            isLoaded = true
        }
    }

    public init(
        library: any NoteStore, initialTags: [String] = [], quiet: Duration = .milliseconds(600),
        onCreated: ((LibraryEntry) -> Void)? = nil
    ) {
        self.library = library
        self.id = nil
        self.quiet = quiet
        self.pendingTags = initialTags
        self.onCreated = onCreated
        self.isLoaded = true
    }

    public func follow() async {
        guard !isGone else { return }
        isFollowing = true
        if let id, !isEditing {
            isEditing = true
            await library.beginEditing(id)
        }
        let updates = await library.updates()
        if id != nil {
            await serialize { await self.pull() }
        }
        markLoaded()
        if !isGone {
            for await _ in updates {
                if Task.isCancelled { break }
                if id != nil {
                    await serialize { await self.pull() }
                    markLoaded()
                }
                if isGone { break }
            }
        }
        timer?.cancel()
        await Task {
            await flush()
            isFollowing = false
            await stopEditing()
        }.value
    }

    private func markLoaded() {
        if !isLoaded, isGone || version != nil {
            isLoaded = true
        }
    }

    private func stopEditing() async {
        guard isEditing, let id else { return }
        isEditing = false
        await library.endEditing(id)
    }

    public func addPicture(_ data: Data) async -> String? {
        guard let picture = try? await CatchEncoder.encode(picture: data) else { return nil }
        defer { try? FileManager.default.removeItem(at: picture.file) }
        timer?.cancel()
        await serialize { await self.save(evenIfEmpty: true) }
        guard let id, !isGone else { return nil }
        let name = try? await library.addPicture(picture, to: id)
        if !isFollowing {
            await stopEditing()
        }
        return name
    }

    public func flush() async {
        timer?.cancel()
        await serialize { await self.save() }
        if !isFollowing {
            await stopEditing()
        }
    }

    private func schedule() {
        timer?.cancel()
        timer = Task { [quiet] in
            try? await Task.sleep(for: quiet)
            if !Task.isCancelled {
                await flush()
            }
        }
    }

    private func save(evenIfEmpty: Bool = false) async {
        if id == nil {
            let typed = text
            guard evenIfEmpty || !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                isSettled = true
                return
            }
            let tags = Set(pendingTags)
            do {
                let note = try await library.addNote(typed, tags: tags)
                let wanted = Set(pendingTags)
                id = note.entry.id
                version = note.version
                pendingTags.removeAll()
                isEditing = true
                createdEntry = note.entry
                onCreated?(note.entry)
                for tag in wanted.subtracting(tags) {
                    try? await library.addTag(tag, to: note.entry.id)
                }
                for tag in tags.subtracting(wanted) {
                    try? await library.removeTag(tag, from: note.entry.id)
                }
                if text == typed {
                    show(note.text)
                    isSettled = true
                    return
                }
            } catch {
                return
            }
        }
        while let id, let base = version, !isSettled {
            let typed = text
            do {
                let saved = try await library.save(typed, of: id, basedOn: base)
                version = saved.version
                if text == typed {
                    show(saved.text)
                    isSettled = true
                }
            } catch LibraryError.unknownItem {
                return markGone()
            } catch {
                return
            }
        }
    }

    private func pull() async {
        guard let id else { return }
        do {
            if let version {
                guard let current = try await library.version(of: id) else {
                    await save()
                    return markGone()
                }
                guard current != version else { return }
                if !isSettled { return await save() }
            }
            guard let state = try await library.state(of: id) else { return markGone() }
            if version == nil || isSettled {
                version = state.version
                if isSettled { show(state.text) }
            } else {
                await save()
            }
        } catch {}
    }

    private func serialize(_ work: @MainActor @escaping () async -> Void) async {
        while let active {
            await active.value
        }
        let task = Task {
            defer { self.active = nil }
            await work()
        }
        active = task
        await task.value
    }

    private func markGone() {
        version = nil
        isGone = true
    }

    private func show(_ shown: String) {
        isShowing = true
        text = shown
        isShowing = false
    }
}
