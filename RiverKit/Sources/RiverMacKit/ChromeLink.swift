#if os(macOS)
import Foundation
import Network
import OSLog
import RiverKit

public struct ChromePage: Sendable {
    public struct Image: Sendable, Equatable {
        public let url: String
        public let type: String
        public let data: Data
    }

    public let page: CaughtPage
    public let markdown: String
    public let images: [Image]
    public let picture: Data
}

public actor ChromeLink {
    public enum Failure: Error, Equatable {
        case notConnected
        case refused(String)
        case timedOut
        case disconnected
    }

    public static let host = "app.river.catch"
    public static let extensionID = "dgnghadmnnnfhhdebkpiapagdlcmcjof"
    public static let browser = "com.google.Chrome"
    public static let socket = URL.applicationSupportDirectory.appendingPathComponent("River/chrome.sock")

    private struct Waiting {
        let id: String
        let answer: CheckedContinuation<ChromePage, any Error>
        var page: (CaughtPage, markdown: String)?
        var images: [ChromePage.Image] = []
        var picture: Data?
    }

    private let socket: URL
    private let queue = DispatchQueue(label: "app.river.chrome-link")
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "ChromeLink")
    private var listener: NWListener?
    private var connection: NWConnection?
    private var waiting: Waiting?

    public init(socket: URL) {
        self.socket = socket
    }

    public var isConnected: Bool {
        connection != nil
    }

    public func start() throws {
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

    public func page(timeout: Duration = .seconds(20)) async throws -> ChromePage {
        guard let connection else { throw Failure.notConnected }
        let id = UUID().uuidString
        fail(.disconnected)
        let request = ChromeFrame.encode(try JSONEncoder().encode(["type": "catch", "id": id]))
        let watchdog = Task {
            try await Task.sleep(for: timeout)
            if waiting?.id == id {
                fail(.timedOut)
            }
        }
        defer { watchdog.cancel() }
        return try await withCheckedThrowingContinuation { answer in
            waiting = Waiting(id: id, answer: answer)
            connection.send(content: request, completion: .contentProcessed { _ in })
        }
    }

    private func accept(_ connection: NWConnection) {
        self.connection?.cancel()
        self.connection = connection
        connection.start(queue: queue)
        Task {
            do {
                for try await frame in Self.frames(from: connection) {
                    received(frame)
                }
            } catch {
                logger.error("Chrome's link broke: \(String(describing: error), privacy: .public)")
            }
            if self.connection === connection {
                self.connection = nil
                fail(.disconnected)
            }
            connection.cancel()
        }
    }

    private func received(_ frame: Data) {
        let message: ChromeMessage
        do {
            message = try JSONDecoder().decode(ChromeMessage.self, from: frame)
        } catch {
            logger.error("Ignored a message from Chrome: \(String(describing: error), privacy: .public)")
            return
        }
        guard var waiting, waiting.id == message.id else { return }
        switch message.body {
        case let .page(page, markdown):
            waiting.page = (page, markdown)
        case let .image(image):
            waiting.images.append(image)
        case let .picture(picture):
            waiting.picture = picture
        case .done:
            self.waiting = nil
            if let (page, markdown) = waiting.page, let picture = waiting.picture {
                waiting.answer.resume(returning: ChromePage(page: page, markdown: markdown, images: waiting.images, picture: picture))
            } else {
                waiting.answer.resume(throwing: Failure.refused("the answer was incomplete"))
            }
            return
        case let .failed(reason):
            self.waiting = nil
            waiting.answer.resume(throwing: Failure.refused(reason))
            return
        }
        self.waiting = waiting
    }

    private func fail(_ failure: Failure) {
        waiting?.answer.resume(throwing: failure)
        waiting = nil
    }

    private static func frames(from connection: NWConnection) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { stream in
            @Sendable func next() {
                connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { header, _, _, error in
                    guard let header, header.count == 4 else { return stream.finish(throwing: error) }
                    let length = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
                    guard length > 0 else { return next() }
                    connection.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, error in
                        guard let body, body.count == length else { return stream.finish(throwing: error) }
                        stream.yield(body)
                        next()
                    }
                }
            }
            next()
        }
    }
}

struct ChromeMessage: Decodable {
    enum Body {
        case page(CaughtPage, markdown: String)
        case image(ChromePage.Image)
        case picture(Data)
        case done
        case failed(String)
    }

    private struct Tree: Decodable {
        let role: String
        let subrole: String?
        let text: String?
        let frame: [Double]?
        let children: [Tree]?

        var node: PageNode {
            PageNode(
                role: role, subrole: subrole, text: text,
                frame: frame.flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil },
                children: PageText.isSkipped(role: role, subrole: subrole) ? [] : (children ?? []).map(\.node)
            )
        }
    }

    private enum Key: String, CodingKey {
        case type, id, url, title, view, root, markdown, mime, data, reason
    }

    let id: String
    let body: Body

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        id = try values.decode(String.self, forKey: .id)
        switch try values.decode(String.self, forKey: .type) {
        case "page":
            let view = try values.decode([Double].self, forKey: .view)
            guard view.count == 4 else {
                throw DecodingError.dataCorruptedError(forKey: .view, in: values, debugDescription: "a view is four numbers")
            }
            let page = CaughtPage(
                root: try values.decode(Tree.self, forKey: .root).node, view: CGRect(x: view[0], y: view[1], width: view[2], height: view[3]),
                title: try values.decode(String.self, forKey: .title), url: URL(string: try values.decode(String.self, forKey: .url))
            )
            body = .page(page, markdown: try values.decode(String.self, forKey: .markdown))
        case "image":
            body = .image(ChromePage.Image(
                url: try values.decode(String.self, forKey: .url), type: try values.decode(String.self, forKey: .mime),
                data: try values.decode(Data.self, forKey: .data)
            ))
        case "picture":
            body = .picture(try values.decode(Data.self, forKey: .data))
        case "done":
            body = .done
        case "failed":
            body = .failed(try values.decode(String.self, forKey: .reason))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: values, debugDescription: "unknown message \(other)")
        }
    }
}

enum ChromeFrame {
    static func encode(_ body: Data) -> Data {
        withUnsafeBytes(of: UInt32(body.count)) { Data($0) } + body
    }

    static func next(in buffer: inout Data) -> Data? {
        guard buffer.count >= 4 else { return nil }
        let length = 4 + Int(buffer.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        guard buffer.count >= length else { return nil }
        defer { buffer = Data(buffer.dropFirst(length)) }
        return Data(buffer.prefix(length))
    }
}
#endif
