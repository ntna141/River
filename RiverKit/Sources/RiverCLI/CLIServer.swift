#if os(macOS)
import Foundation
import Network
import OSLog

public actor CLIServer {
    public static let socket = URL.applicationSupportDirectory.appendingPathComponent("River/agent.sock")
    static let maxRequestBytes = 16 << 20

    private let socket: URL
    private let queue = DispatchQueue(label: "app.river.cli-server")
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "CLIServer")
    private let answer: @Sendable (CLIRequest) async -> CLIReply
    private var listener: NWListener?

    public init(socket: URL = CLIServer.socket, answer: @escaping @Sendable (CLIRequest) async -> CLIReply) {
        self.socket = socket
        self.answer = answer
    }

    public func start() async throws {
        await stop()
        try FileManager.default.createDirectory(at: socket.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: socket)
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .unix(path: socket.path)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            Task { await self?.serve(connection) }
        }
        let (states, change) = AsyncStream.makeStream(of: NWListener.State.self)
        listener.stateUpdateHandler = { change.yield($0) }
        listener.start(queue: queue)
        for await state in states {
            switch state {
            case .ready:
                self.listener = listener
                return
            case .failed(let error), .waiting(let error):
                listener.cancel()
                throw error
            case .cancelled: throw CancellationError()
            default: continue
            }
        }
    }

    public func stop() async {
        guard let listener else { return }
        self.listener = nil
        await withCheckedContinuation { next in
            listener.stateUpdateHandler = { state in
                if case .cancelled = state { next.resume() }
            }
            listener.cancel()
        }
        try? FileManager.default.removeItem(at: socket)
    }

    private func serve(_ connection: NWConnection) async {
        connection.start(queue: queue)
        guard let asked = await Self.request(from: connection) else {
            connection.cancel()
            return
        }
        let reply: CLIReply
        do {
            reply = await answer(try JSONDecoder().decode(CLIRequest.self, from: asked))
        } catch {
            logger.error("Ignored a command: \(String(describing: error), privacy: .public)")
            reply = CLIReply(error: "River did not understand the command.\n", status: 1)
        }
        let content = try? JSONEncoder().encode(reply)
        connection.send(content: content, contentContext: .finalMessage, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func request(from connection: NWConnection) async -> Data? {
        var request = Data()
        while true {
            let (data, isLast) = await withCheckedContinuation { next in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, isComplete, error in
                    next.resume(returning: (error == nil ? data ?? Data() : nil, isComplete))
                }
            }
            guard let data, request.count + data.count <= maxRequestBytes else { return nil }
            request.append(data)
            if isLast { return request }
        }
    }
}
#endif
