import Observation
import RiverKit

@MainActor @Observable
public final class Draft {
    public var text = "" {
        didSet {
            if text != oldValue, !isShowing {
                isSettled = false
                typing?.yield(text)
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
    private var editing: Editing?
    private var typing: AsyncStream<String>.Continuation?
    private var isShowing = false

    public init(library: Library, id: Item.ID, quiet: Duration = .milliseconds(600)) {
        self.library = library
        self.id = id
        self.quiet = quiet
    }

    public func follow() async {
        await library.beginEditing(id)
        do {
            while !Task.isCancelled {
                let editing = try await library.edit(id, quiet: quiet)
                let (typed, typing) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(1))
                self.editing = editing
                self.typing = typing
                if isSettled {
                    show(await editing.text)
                } else {
                    typing.yield(text)
                }
                isLoaded = true
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        for await text in typed {
                            await editing.update(text)
                        }
                    }
                    group.addTask { [weak self] in
                        for await result in await editing.settled() {
                            await self?.settle(result)
                        }
                    }
                    group.addTask { [weak self] in
                        for await _ in await editing.changes() {
                            if await self?.isSettled ?? true { return }
                            _ = try? await editing.flush()
                        }
                    }
                    await group.next()
                    group.cancelAll()
                }
            }
        } catch {
            isGone = true
        }
        await library.endEditing(id)
    }

    public func flush() async {
        guard let editing, !isSettled else { return }
        let typed = text
        await editing.update(typed)
        if let saved = try? await editing.flush() {
            settle(typed, as: saved)
        }
    }

    private func settle(_ result: Editing.Settled) {
        settle(result.typed, as: result.saved)
    }

    private func settle(_ typed: String, as saved: String) {
        guard typed == text else { return }
        show(saved)
        isSettled = true
    }

    private func show(_ shown: String) {
        isShowing = true
        text = shown
        isShowing = false
    }
}
