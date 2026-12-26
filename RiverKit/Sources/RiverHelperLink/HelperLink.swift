#if os(macOS)
import Foundation
import Network
import OSLog

public actor HelperServer {
    public static let socket = URL.applicationSupportDirectory.appendingPathComponent("River/helper.sock")

    private let socket: URL
    private let queue = DispatchQueue(label: "app.river.helper-server")
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "HelperServer")
    private let onConnect: @Sendable () async -> Void
    private let onDisconnect: @Sendable () async -> Void
    private let onEvent: @Sendable (HelperEvent) async -> Void
    private var listener: NWListener?
    private var connection: NWConnection?
    private var buffer = Data()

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

    public func start() throws {
        listener?.cancel()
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
        try? FileManager.default.removeItem(at: socket)
    }

    public func send(_ command: HelperCommand) {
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
                    let onEvent = self.onEvent
                    Task { await onEvent(event) }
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
    private var connection: NWConnection?
    private var buffer = Data()
    private var isStopped = false

    public init(
        socket: URL = HelperServer.socket,
        onCommand: @escaping @Sendable (HelperCommand) async -> Void,
        onDisconnect: @escaping @Sendable () async -> Void = {}
    ) {
        self.socket = socket
        self.onCommand = onCommand
        self.onDisconnect = onDisconnect
    }

    public func connect() {
        isStopped = false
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
        connection?.cancel()
        connection = nil
        buffer.removeAll()
    }

    public func send(_ event: HelperEvent) {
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
                    let onCommand = self.onCommand
                    Task { await onCommand(command) }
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
