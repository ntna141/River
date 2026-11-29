import Foundation

public actor Editing {
    public struct Settled: Equatable, Sendable {
        public let typed: String
        public let saved: String
    }

    public nonisolated let id: Item.ID
    public private(set) var text: String

    private let library: Library
    private let quiet: Duration
    private var version: Data
    private var saving = false
    private var pending: String?
    private var waiting: Task<Void, Never>?
    private var listeners: [AsyncStream<Void>.Continuation] = []
    private var settledListeners: [AsyncStream<Settled>.Continuation] = []
    private var listening: Task<Void, Never>?

    init(library: Library, id: Item.ID, text: String, version: Data, quiet: Duration) {
        self.library = library
        self.id = id
        self.text = text
        self.version = version
        self.quiet = quiet
    }

    deinit {
        listening?.cancel()
        waiting?.cancel()
        for listener in listeners {
            listener.finish()
        }
        for listener in settledListeners {
            listener.finish()
        }
    }

    public func update(_ text: String) {
        pending = text
        waiting?.cancel()
        waiting = Task { [weak self, quiet] in
            try? await Task.sleep(for: quiet)
            if !Task.isCancelled {
                _ = try? await self?.flush()
            }
        }
    }

    @discardableResult
    public func flush() async throws -> String {
        waiting?.cancel()
        guard let typed = pending else { return text }
        pending = nil
        do {
            let saved = try await save(typed)
            settledListeners.removeAll { listener in
                if case .terminated = listener.yield(Settled(typed: typed, saved: saved)) { true } else { false }
            }
            return saved
        } catch {
            if pending == nil {
                pending = typed
            }
            throw error
        }
    }

    public func settled() -> AsyncStream<Settled> {
        let (stream, listener) = AsyncStream.makeStream(of: Settled.self, bufferingPolicy: .bufferingNewest(1))
        settledListeners.append(listener)
        return stream
    }

    func listen(to updates: AsyncStream<Void>) {
        listening = Task { [weak self] in
            for await _ in updates {
                await self?.lookForChanges()
            }
        }
    }

    @discardableResult
    public func save(_ text: String) async throws -> String {
        saving = true
        defer { saving = false }
        let saved = try await library.save(text, of: id, basedOn: version)
        self.text = saved.text
        version = saved.version
        saving = false
        await lookForChanges()
        return saved.text
    }

    public func changes() -> AsyncStream<Void> {
        let (stream, listener) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        listeners.append(listener)
        return stream
    }

    private func lookForChanges() async {
        let current = try? await library.version(of: id)
        guard !saving, current != version else { return }
        listeners.removeAll { listener in
            if case .terminated = listener.yield() { true } else { false }
        }
    }
}
