#if os(macOS)
import Foundation
import Network
import OSLog
import RiverLibrary

public struct ChromePage: Sendable {
    public struct Image: Sendable, Equatable {
        public let url: String
        public let type: String
        public let data: Data
    }

    public let page: CaughtPage
    public let markdown: String
    public let words: Int
    public let offScreenWords: Int
    public let posts: [SourceLink]
    public let crop: Crop?
    public let picture: Data
    public let pdf: Data?
    public let images: AsyncStream<Image>
}

public struct ChromePageInfo: Sendable, Equatable {
    public let url: URL?
    public let title: String
    public let posts: [SourceLink]

    public init(url: URL?, title: String, posts: [SourceLink]) {
        self.url = url
        self.title = title
        self.posts = posts
    }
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
        let answer: CheckedContinuation<ChromePage, any Error>
        let images: AsyncStream<ChromePage.Image>
        let arriving: AsyncStream<ChromePage.Image>.Continuation
        let watchdog: Task<Void, Never>
        var page: (CaughtPage, markdown: String, words: Int, offScreenWords: Int, posts: [SourceLink], crop: Crop?)?
        var picture: Data?
        var pdf: Data?
        var isAnswered = false
    }

    private struct WaitingInfo {
        let answer: CheckedContinuation<ChromePageInfo, any Error>
        let watchdog: Task<Void, Never>
    }

    private static let maxFrameBytes = 64 << 20

    private let socket: URL
    private let queue = DispatchQueue(label: "app.river.chrome-link")
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "ChromeLink")
    private var listener: NWListener?
    private var connection: NWConnection?
    private var waiting: [String: Waiting] = [:]
    private var waitingInfo: [String: WaitingInfo] = [:]

    public init(socket: URL) {
        self.socket = socket
    }

    public var isConnected: Bool {
        connection != nil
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

    public func page(timeout: Duration = .seconds(20)) async throws -> ChromePage {
        try Task.checkCancellation()
        guard let connection else { throw Failure.notConnected }
        let id = UUID().uuidString
        let request = ChromeFrame.encode(try JSONEncoder().encode(["type": "catch", "id": id]))
        let (images, arriving) = AsyncStream.makeStream(of: ChromePage.Image.self)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { answer in
                if Task.isCancelled {
                    arriving.finish()
                    answer.resume(throwing: CancellationError())
                    return
                }
                let watchdog = Task {
                    try? await Task.sleep(for: timeout)
                    if !Task.isCancelled {
                        end(id, Failure.timedOut)
                    }
                }
                waiting[id] = Waiting(answer: answer, images: images, arriving: arriving, watchdog: watchdog)
                connection.send(content: request, completion: .contentProcessed { [weak self] error in
                    if error != nil {
                        Task { await self?.end(id, Failure.disconnected) }
                    }
                })
            }
        } onCancel: {
            Task { await self.end(id, CancellationError()) }
        }
    }

    public func pageInfo(timeout: Duration = .seconds(5)) async throws -> ChromePageInfo {
        try Task.checkCancellation()
        guard let connection else { throw Failure.notConnected }
        let id = UUID().uuidString
        let request = ChromeFrame.encode(try JSONEncoder().encode(["type": "catch", "id": id, "only": "info"]))
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { answer in
                if Task.isCancelled {
                    answer.resume(throwing: CancellationError())
                    return
                }
                let watchdog = Task {
                    try? await Task.sleep(for: timeout)
                    if !Task.isCancelled {
                        endInfo(id, Failure.timedOut)
                    }
                }
                waitingInfo[id] = WaitingInfo(answer: answer, watchdog: watchdog)
                connection.send(content: request, completion: .contentProcessed { [weak self] error in
                    if error != nil {
                        Task { await self?.endInfo(id, Failure.disconnected) }
                    }
                })
            }
        } onCancel: {
            Task { await self.endInfo(id, CancellationError()) }
        }
    }

    private func accept(_ connection: NWConnection) {
        if self.connection != nil {
            self.connection?.cancel()
            endAll(Failure.disconnected)
        }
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
                endAll(Failure.disconnected)
            }
            connection.cancel()
        }
    }

    private func endAll(_ failure: any Error) {
        for id in Array(waiting.keys) {
            end(id, failure)
        }
        for id in Array(waitingInfo.keys) {
            endInfo(id, failure)
        }
    }

    private func received(_ frame: Data) {
        guard !waiting.isEmpty || !waitingInfo.isEmpty else { return }
        let message: ChromeMessage
        do {
            message = try JSONDecoder().decode(ChromeMessage.self, from: frame)
        } catch {
            logger.error("Ignored a message from Chrome: \(String(describing: error), privacy: .public)")
            return
        }
        if let info = waitingInfo[message.id] {
            switch message.body {
            case let .info(found):
                waitingInfo.removeValue(forKey: message.id)
                info.watchdog.cancel()
                info.answer.resume(returning: found)
            case let .page(page, _, _, _, posts, _):
                waitingInfo.removeValue(forKey: message.id)
                info.watchdog.cancel()
                info.answer.resume(returning: ChromePageInfo(url: page.url, title: page.title, posts: posts))
            case .done:
                endInfo(message.id, Failure.refused("the answer was incomplete"))
            case let .failed(reason):
                endInfo(message.id, Failure.refused(reason))
            case .image, .picture, .pdf:
                break
            }
            return
        }
        guard var asked = waiting[message.id] else { return }
        switch message.body {
        case let .page(page, markdown, words, offScreenWords, posts, crop):
            asked.page = (page, markdown, words, offScreenWords, posts, crop)
        case .info:
            break
        case let .image(image):
            asked.arriving.yield(image)
        case let .picture(picture):
            asked.picture = picture
        case let .pdf(pdf):
            asked.pdf = pdf
        case .done:
            return end(message.id, Failure.refused("the answer was incomplete"))
        case let .failed(reason):
            return end(message.id, Failure.refused(reason))
        }
        if !asked.isAnswered, let (page, markdown, words, offScreenWords, posts, crop) = asked.page, let picture = asked.picture {
            asked.isAnswered = true
            asked.answer.resume(
                returning: ChromePage(
                    page: page, markdown: markdown, words: words, offScreenWords: offScreenWords, posts: posts, crop: crop,
                    picture: picture, pdf: asked.pdf, images: asked.images
                )
            )
        }
        waiting[message.id] = asked
    }

    private func end(_ id: String, _ failure: any Error) {
        guard let asked = waiting.removeValue(forKey: id) else { return }
        asked.watchdog.cancel()
        asked.arriving.finish()
        if !asked.isAnswered {
            asked.answer.resume(throwing: failure)
        }
    }

    private func endInfo(_ id: String, _ failure: any Error) {
        guard let asked = waitingInfo.removeValue(forKey: id) else { return }
        asked.watchdog.cancel()
        asked.answer.resume(throwing: failure)
    }

    private static func frames(from connection: NWConnection) -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { stream in
            @Sendable func next() {
                connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { header, _, _, error in
                    guard let header, header.count == 4 else { return stream.finish(throwing: error) }
                    let length = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
                    guard length > 0 else { return next() }
                    guard length <= maxFrameBytes else { return stream.finish(throwing: Failure.disconnected) }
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
        case page(CaughtPage, markdown: String, words: Int, offScreenWords: Int, posts: [SourceLink], crop: Crop?)
        case info(ChromePageInfo)
        case image(ChromePage.Image)
        case picture(Data)
        case pdf(Data)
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

    private struct Post: Decodable {
        let url: String
        let title: String
        let frame: [Double]?

        func crop(in view: [Double]) -> Crop? {
            guard let frame, frame.count == 4, view[2] > 0, view[3] > 0 else { return nil }
            let x = min(max((frame[0] - view[0]) / view[2], 0), 1)
            let y = min(max((frame[1] - view[1]) / view[3], 0), 1)
            return Crop(x: x, y: y, width: min(frame[2] / view[2], 1 - x), height: min(frame[3] / view[3], 1 - y))
        }
    }

    private enum Key: String, CodingKey {
        case type, id, url, title, view, root, markdown, words, offScreenWords, spills, posts, mime, data, reason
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
            let markdown = try values.decode(String.self, forKey: .markdown)
            let words = try values.decodeIfPresent(Int.self, forKey: .words) ?? Declutter.wordCount(markdown)
            let offScreenWords: Int
            if let counted = try values.decodeIfPresent(Int.self, forKey: .offScreenWords) {
                offScreenWords = counted
            } else {
                let spills = try values.decodeIfPresent(Bool.self, forKey: .spills) ?? false
                offScreenWords = spills ? words : 0
            }
            let sent = try values.decodeIfPresent([Post].self, forKey: .posts) ?? []
            let posts = sent.compactMap { post in
                URL(string: post.url).map { SourceLink(title: post.title, url: $0) }
            }
            let crop = sent.count == 1 && posts.count == 1 ? sent[0].crop(in: view) : nil
            body = .page(page, markdown: markdown, words: words, offScreenWords: offScreenWords, posts: posts, crop: crop)
        case "info":
            let sent = try values.decodeIfPresent([Post].self, forKey: .posts) ?? []
            let posts = sent.compactMap { post in
                URL(string: post.url).map { SourceLink(title: post.title, url: $0) }
            }
            let urlString = try values.decodeIfPresent(String.self, forKey: .url) ?? ""
            let title = try values.decodeIfPresent(String.self, forKey: .title) ?? ""
            body = .info(ChromePageInfo(url: urlString.isEmpty ? nil : URL(string: urlString), title: title, posts: posts))
        case "image":
            body = .image(ChromePage.Image(
                url: try values.decode(String.self, forKey: .url), type: try values.decode(String.self, forKey: .mime),
                data: try values.decode(Data.self, forKey: .data)
            ))
        case "picture":
            body = .picture(try values.decode(Data.self, forKey: .data))
        case "pdf":
            body = .pdf(try values.decode(Data.self, forKey: .data))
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
