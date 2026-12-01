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

    public private(set) var isLoaded = false
    public private(set) var isGone = false
    public private(set) var isSettled = true

    private let library: Library
    private let id: Item.ID
    private let quiet: Duration
    private var version: Data?
    private var timer: Task<Void, Never>?
    private var active: Task<Void, Never>?
    private var isShowing = false

    public init(
        library: Library, id: Item.ID, initial: (text: String, version: Data)? = nil, isGone: Bool = false,
        quiet: Duration = .milliseconds(600)
    ) {
        self.library = library
        self.id = id
        self.quiet = quiet
        if let initial {
            text = initial.text
            version = initial.version
            isLoaded = true
        } else if isGone {
            self.isGone = true
            isLoaded = true
        }
    }

    public func follow() async {
        guard !isGone else { return }
        await library.beginEditing(id)
        let updates = await library.updates()
        await serialize { await self.pull() }
        isLoaded = true
        if !isGone {
            for await _ in updates {
                if Task.isCancelled { break }
                await serialize { await self.pull() }
                if isGone { break }
            }
        }
        timer?.cancel()
        await Task {
            await flush()
            await library.endEditing(id)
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
        while let base = version, !isSettled {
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
