#if os(macOS)
import Foundation
import Network
import OSLog
import Synchronization

private final class Outbox<Item: Sendable>: Sendable {
    private struct State: Sendable {
        var pending: [Item] = []
        var isDraining = false
    }

    private let state = Mutex(State())

    func enqueue(_ item: Item, drain: @escaping @Sendable () async -> Void) {
        let shouldStart = state.withLock { state in
            state.pending.append(item)
            if state.isDraining { return false }
            state.isDraining = true
            return true
        }
        if shouldStart {
            Task { await drain() }
        }
    }

    func drain(_ deliver: (Item) -> Void) {
        while true {
            let batch = state.withLock { state -> [Item] in
                if state.pending.isEmpty {
                    state.isDraining = false
                    return []
                }
                let items = state.pending
                state.pending.removeAll(keepingCapacity: true)
                return items
            }
            if batch.isEmpty { return }
            for item in batch {
                deliver(item)
            }
        }
    }

    func clear() {
        state.withLock { $0.pending.removeAll() }
    }
}

private struct Delivery<Item: Sendable> {
    private var continuation: AsyncStream<Item>.Continuation?
    private var task: Task<Void, Never>?

    mutating func start(_ handle: @escaping @Sendable (Item) async -> Void) {
        stop()
        let (stream, continuation) = AsyncStream.makeStream(of: Item.self)
        self.continuation = continuation
        task = Task {
            for await item in stream {
                await handle(item)
            }
        }
    }

    func yield(_ item: Item) {
        continuation?.yield(item)
    }

    mutating func stop() {
        continuation?.finish()
        continuation = nil
        task?.cancel()
        task = nil
    }
}

public actor HelperServer {
    public static let socket = URL.applicationSupportDirectory.appendingPathComponent("River/helper.sock")

    private let socket: URL
    private let queue = DispatchQueue(label: "app.river.helper-server")
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "HelperServer")
    private let onConnect: @Sendable () async -> Void
    private let onDisconnect: @Sendable () async -> Void
    private let onEvent: @Sendable (HelperEvent) async -> Void
    private let outbox = Outbox<HelperCommand>()
    private var listener: NWListener?
    private var connection: NWConnection?
    private var buffer = Data()
    private var delivery = Delivery<HelperEvent>()

    public init(
        socket: URL = HelperServer.socket,
        onConnect: @escaping @Sendable () async -> Void = {},
        onDisconnect: @escaping @Sendable () async -> Void = {},
        onEvent: @escaping @Sendable (HelperEvent) async -> Void
    ) {
        self.socket = socket
        self.onConnect = onConnect
        self.onDisconnect = onDisconnect
        self.onEvent = onEvent
    }

    deinit {
        delivery.stop()
    }

    public func start() throws {
        listener?.cancel()
        delivery.start(onEvent)
        try FileManager.default.createDirectory(at: socket.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: socket)
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: socket.path)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        connection?.cancel()
        connection = nil
        buffer.removeAll()
        outbox.clear()
        delivery.stop()
        try? FileManager.default.removeItem(at: socket)
    }

    public nonisolated func enqueue(_ command: HelperCommand) {
        outbox.enqueue(command) { await self.drainOutbox() }
    }

    public func send(_ command: HelperCommand) {
        drainOutbox()
        write(command)
    }

    private func drainOutbox() {
        outbox.drain(write)
    }

    private func write(_ command: HelperCommand) {
        guard let connection else { return }
        guard let framed = try? HelperFrame.encode(command) else { return }
        connection.send(content: framed, completion: .contentProcessed { [weak self] error in
            if let error {
                Task { await self?.handleSendError(error, on: connection) }
            }
        })
    }

    private func accept(_ incoming: NWConnection) {
        connection?.cancel()
        connection = incoming
        buffer.removeAll()
        incoming.stateUpdateHandler = { [weak self] state in
            Task { await self?.stateChanged(state, on: incoming) }
        }
        incoming.start(queue: queue)
    }

    private func stateChanged(_ state: NWConnection.State, on incoming: NWConnection) {
        guard connection === incoming else { return }
        switch state {
        case .ready:
            read(from: incoming)
            let onConnect = self.onConnect
            Task { await onConnect() }
        case .failed, .cancelled:
            connection = nil
            buffer.removeAll()
            let onDisconnect = self.onDisconnect
            Task { await onDisconnect() }
        default:
            break
        }
    }

    private func handleSendError(_ error: NWError, on target: NWConnection) {
        logger.error("Helper send failed: \(String(describing: error), privacy: .public)")
        if connection === target {
            target.cancel()
            connection = nil
            buffer.removeAll()
            let onDisconnect = self.onDisconnect
            Task { await onDisconnect() }
        }
    }

    private func read(from incoming: NWConnection) {
        incoming.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            Task { await self?.received(data, isComplete: isComplete, error: error, from: incoming) }
        }
    }

    private func received(_ data: Data?, isComplete: Bool, error: NWError?, from incoming: NWConnection) {
        guard connection === incoming else { return }
        if let data, !data.isEmpty {
            buffer.append(data)
            while let payload = HelperFrame.take(from: &buffer) {
                if let event = try? JSONDecoder().decode(HelperEvent.self, from: payload) {
                    delivery.yield(event)
                }
            }
        }
        if isComplete || error != nil {
            incoming.cancel()
            connection = nil
            buffer.removeAll()
            let onDisconnect = self.onDisconnect
            Task { await onDisconnect() }
            return
        }
        read(from: incoming)
    }
}

public actor HelperClient {
    private let socket: URL
    private let queue = DispatchQueue(label: "app.river.helper-client")
    private let onCommand: @Sendable (HelperCommand) async -> Void
    private let onDisconnect: @Sendable () async -> Void
    private let outbox = Outbox<HelperEvent>()
    private var connection: NWConnection?
    private var buffer = Data()
    private var isStopped = false
    private var delivery = Delivery<HelperCommand>()

    public init(
        socket: URL = HelperServer.socket,
        onCommand: @escaping @Sendable (HelperCommand) async -> Void,
        onDisconnect: @escaping @Sendable () async -> Void = {}
    ) {
        self.socket = socket
        self.onCommand = onCommand
        self.onDisconnect = onDisconnect
    }

    deinit {
        delivery.stop()
    }

    public func connect() {
        isStopped = false
        delivery.start(onCommand)
        let connection = NWConnection(to: .unix(path: socket.path), using: .tcp)
        self.connection = connection
        buffer.removeAll()
        connection.stateUpdateHandler = { [weak self] state in
            Task { await self?.stateChanged(state, on: connection) }
        }
        connection.start(queue: queue)
    }

    public func disconnect() {
        isStopped = true
        outbox.clear()
        connection?.cancel()
        connection = nil
        buffer.removeAll()
        delivery.stop()
    }

    public nonisolated func enqueue(_ event: HelperEvent) {
        outbox.enqueue(event) { await self.drainOutbox() }
    }

    public func send(_ event: HelperEvent) {
        drainOutbox()
        write(event)
    }

    private func drainOutbox() {
        outbox.drain(write)
    }

    private func write(_ event: HelperEvent) {
        guard let connection else { return }
        guard let framed = try? HelperFrame.encode(event) else { return }
        connection.send(content: framed, completion: .contentProcessed { _ in })
    }

    private func stateChanged(_ state: NWConnection.State, on current: NWConnection) {
        guard connection === current else { return }
        switch state {
        case .ready:
            read(from: current)
        case .failed, .cancelled:
            connection = nil
            buffer.removeAll()
            if !isStopped {
                let onDisconnect = self.onDisconnect
                Task { await onDisconnect() }
            }
        default:
            break
        }
    }

    private func read(from current: NWConnection) {
        current.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            Task { await self?.received(data, isComplete: isComplete, error: error, from: current) }
        }
    }

    private func received(_ data: Data?, isComplete: Bool, error: NWError?, from current: NWConnection) {
        guard connection === current else { return }
        if let data, !data.isEmpty {
            buffer.append(data)
            while let payload = HelperFrame.take(from: &buffer) {
                if let command = try? JSONDecoder().decode(HelperCommand.self, from: payload) {
                    delivery.yield(command)
                }
            }
        }
        if isComplete || error != nil {
            current.cancel()
            connection = nil
            buffer.removeAll()
            if !isStopped {
                let onDisconnect = self.onDisconnect
                Task { await onDisconnect() }
            }
            return
        }
        read(from: current)
    }
}
#endif
