import Foundation
import Observation
import RiverLibrary

@MainActor @Observable
public final class Draft {
    private enum Phase {
        case new
        case loading(Item.ID)
        case open(Item.ID, version: Data)
        case gone(Item.ID)
    }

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

    public var id: Item.ID? {
        switch phase {
        case .new: nil
        case .loading(let id), .open(let id, _), .gone(let id): id
        }
    }

    public var isLoaded: Bool {
        if case .loading = phase { false } else { true }
    }

    public var isGone: Bool {
        if case .gone = phase { true } else { false }
    }

    public private(set) var createdEntry: LibraryEntry?
    public var pendingTags: [String] = []
    @ObservationIgnored var isBeingDeleted = false
    @ObservationIgnored public var onFailure: (() -> Void)?
    public private(set) var isSettled = true
    public private(set) var hasText = false

    private let library: any NoteStore
    private let quiet: Duration
    private let retryDelay: Duration
    private let onCreated: ((LibraryEntry) -> Void)?
    private var phase: Phase
    private var timer: Task<Void, Never>?
    private var active: Task<Void, Never>?
    private var retrying: Task<Void, Never>?
    private var isShowing = false
    private var isEditing = false
    private var isFollowing = false
    @ObservationIgnored private var parsedTitle = ""
    @ObservationIgnored private var parsedBody = ""
    @ObservationIgnored private var isUpdatingParts = false

    public init(
        library: any NoteStore, id: Item.ID, initial: (text: String, version: Data)? = nil, isGone: Bool = false,
        quiet: Duration = .milliseconds(600), retryDelay: Duration = .seconds(5)
    ) {
        self.library = library
        self.quiet = quiet
        self.retryDelay = retryDelay
        self.onCreated = nil
        phase = if let initial { .open(id, version: initial.version) } else if isGone { .gone(id) } else { .loading(id) }
        if let initial {
            show(initial.text)
        }
    }

    public init(
        library: any NoteStore, initialTags: [String] = [], quiet: Duration = .milliseconds(600), retryDelay: Duration = .seconds(5),
        onCreated: ((LibraryEntry) -> Void)? = nil
    ) {
        self.library = library
        self.quiet = quiet
        self.retryDelay = retryDelay
        self.onCreated = onCreated
        phase = .new
        pendingTags = initialTags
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
        if !isGone {
            for await _ in updates {
                if Task.isCancelled { break }
                if id != nil {
                    await serialize { await self.pull() }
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

    private func stopEditing() async {
        guard isEditing, let id else { return }
        isEditing = false
        await library.endEditing(id)
    }

    public func addPicture(_ data: Data) async -> String? {
        guard let picture = try? await CatchEncoder.encode(picture: data) else { return nil }
        defer { try? FileManager.default.removeItem(at: picture.file) }
        return await add { [library] in try await library.addPicture(picture, to: $0) }
    }

    func copyPicture(_ file: FileID) async -> String? {
        await add { [library] in try await library.copyPicture(file, to: $0) }
    }

    private func add(_ picture: (Item.ID) async throws -> String) async -> String? {
        timer?.cancel()
        await serialize { await self.save(evenIfEmpty: true) }
        guard let id, !isGone else { return nil }
        let name = try? await picture(id)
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

    private func saveLater() {
        guard retrying == nil else { return }
        onFailure?()
        retrying = Task {
            while !isSettled, !isGone, !isBeingDeleted {
                try? await Task.sleep(for: retryDelay)
                await flush()
            }
            retrying = nil
        }
    }

    private func save(evenIfEmpty: Bool = false) async {
        if case .new = phase {
            let typed = text
            guard evenIfEmpty || !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                isSettled = true
                return
            }
            let tags = Set(pendingTags)
            do {
                let note = try await library.addNote(typed, tags: tags)
                let wanted = Set(pendingTags)
                phase = .open(note.entry.id, version: note.version)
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
                return saveLater()
            }
        }
        while case .open(let id, let base) = phase, !isSettled {
            let typed = text
            do {
                let saved = try await library.save(typed, of: id, basedOn: base)
                if text == typed {
                    phase = .open(id, version: saved.version)
                    show(saved.text)
                    isSettled = true
                } else {
                    phase = .open(id, version: saved.typedVersion)
                }
            } catch LibraryError.unknownItem {
                return markGone()
            } catch {
                return saveLater()
            }
        }
    }

    private func pull() async {
        guard !isBeingDeleted else { return }
        do {
            switch phase {
            case .new, .gone:
                return
            case .loading(let id):
                guard let state = try await library.state(of: id) else { return markGone() }
                phase = .open(id, version: state.version)
                if isSettled { show(state.text) }
            case .open(let id, let version):
                guard let current = try await library.version(of: id) else {
                    guard !isBeingDeleted else { return }
                    await save()
                    return markGone()
                }
                guard current != version else { return }
                guard isSettled else { return await save() }
                guard let state = try await library.state(of: id) else { return markGone() }
                guard isSettled else { return await save() }
                phase = .open(id, version: state.version)
                show(state.text)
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
        if let id {
            phase = .gone(id)
        }
    }

    private func show(_ shown: String) {
        isShowing = true
        text = shown
        isShowing = false
    }
}
