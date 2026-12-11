import Foundation
import Observation
import RiverKit

@MainActor @Observable
public final class Draft {
    public var text = "" {
        didSet {
            if text != oldValue, !isShowing {
                isSettled = false
                schedule()
            }
        }
    }

    public var title: String {
        get { Titled(text).title }
        set {
            var note = Titled(text)
            note.title = newValue
            text = note.text
        }
    }

    public var body: String {
        get { Titled(text).body }
        set {
            var note = Titled(text)
            note.body = newValue
            text = note.text
        }
    }

    public private(set) var id: Item.ID?
    public private(set) var createdEntry: LibraryEntry?
    public var pendingTags: [String] = []
    public private(set) var isLoaded = false
    public private(set) var isGone = false
    public private(set) var isSettled = true

    private let library: Library
    private let quiet: Duration
    private let onCreated: ((LibraryEntry) -> Void)?
    private var version: Data?
    private var timer: Task<Void, Never>?
    private var active: Task<Void, Never>?
    private var isShowing = false
    private var isEditing = false

    public init(
        library: Library, id: Item.ID, initial: (text: String, version: Data)? = nil, isGone: Bool = false,
        quiet: Duration = .milliseconds(600)
    ) {
        self.library = library
        self.id = id
        self.quiet = quiet
        self.onCreated = nil
        if let initial {
            text = initial.text
            version = initial.version
            isLoaded = true
        } else if isGone {
            self.isGone = true
            isLoaded = true
        }
    }

    public init(
        library: Library, initialTags: [String] = [], quiet: Duration = .milliseconds(600),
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
        if let id {
            await library.beginEditing(id)
            isEditing = true
        }
        let updates = await library.updates()
        if id != nil {
            await serialize { await self.pull() }
        }
        isLoaded = true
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
            if isEditing, let id {
                isEditing = false
                await library.endEditing(id)
            }
        }.value
    }

    public func flush() async {
        timer?.cancel()
        await serialize { await self.save() }
    }

    private func schedule() {
        timer?.cancel()
        timer = Task { [weak self, quiet] in
            try? await Task.sleep(for: quiet)
            if !Task.isCancelled {
                await self?.flush()
            }
        }
    }

    private func save() async {
        if id == nil {
            let typed = text
            guard !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                isSettled = true
                return
            }
            let tags = Set(pendingTags)
            do {
                let added = try await library.add(typed, tags: tags, kind: .note)
                guard let state = try await library.state(of: added) else { return }
                let item = try await library.item(added)
                id = added
                version = state.version
                pendingTags.removeAll()
                await library.beginEditing(added)
                isEditing = true
                let entry = LibraryEntry(item: item, snippet: "", picture: nil)
                createdEntry = entry
                onCreated?(entry)
                if text == typed {
                    show(state.text)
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
                guard let current = try await library.version(of: id) else { return markGone() }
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
