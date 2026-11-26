import Foundation

public actor Editing {
    public nonisolated let id: Item.ID
    public private(set) var text: String

    private let library: Library
    private var version: Data
    private var saving = false
    private var listeners: [AsyncStream<Void>.Continuation] = []
    private var listening: Task<Void, Never>?

    init(library: Library, id: Item.ID, text: String, version: Data) {
        self.library = library
        self.id = id
        self.text = text
        self.version = version
    }

    deinit {
        listening?.cancel()
        for listener in listeners {
            listener.finish()
        }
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
