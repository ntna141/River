import CoreGraphics
import Foundation
import ImageIO
import Network
import UniformTypeIdentifiers

final class CaptureServer: Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "CaptureServer")

    init(respondAfter ready: DispatchGroup = DispatchGroup()) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let queue = queue
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                let path = request.split(separator: " ").dropFirst().first ?? ""
                let (mime, body) = Self.response(path)
                let status = switch path {
                case "/missing": "404 Not Found"
                case "/blocked", "/bad-preview": "403 Forbidden"
                default: "200 OK"
                }
                let length = path == "/oversize" ? 40 * 1024 * 1024 : body.count
                let header = "HTTP/1.1 \(status)\r\nContent-Type: \(mime)\r\nContent-Length: \(length)\r\nConnection: close\r\n\r\n"
                ready.notify(queue: queue) {
                    connection.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
    }

    func start() async throws -> URL {
        let (states, signal) = AsyncStream.makeStream(of: NWListener.State.self)
        listener.stateUpdateHandler = { signal.yield($0) }
        listener.start(queue: queue)
        defer { signal.finish() }
        for await state in states {
            switch state {
            case .ready:
                return URL(string: "http://127.0.0.1:\(listener.port!.rawValue)")!
            case .failed(let error): throw error
            default: break
            }
        }
        throw CancellationError()
    }

    func stop() { listener.cancel() }

    private static func response(_ path: Substring) -> (String, Data) {
        switch path {
        case "/photo", "/other":
            let data = NSMutableData()
            let image = CGContext(data: nil, width: 400, height: 220, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
            let encoder = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(encoder, image, nil)
            CGImageDestinationFinalize(encoder)
            return ("image/png", data as Data)
        case "/paper":
            let data = NSMutableData()
            let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: nil, nil)!
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 0, y: 0, width: 80, height: 50))
            context.endPDFPage()
            context.closePDF()
            return ("application/pdf", data as Data)
        case "/blocked", "/bad-preview":
            let html = """
                <html><head><meta content="Shared &amp; saved" property="og:title">
                <meta property="og:description" content="A public summary">
                <meta property="og:image" content="/invalid">
                <meta name="twitter:image" content="\(path == "/blocked" ? "/photo" : "/invalid")">
                </head><body>Sign in to continue.</body></html>
                """
            return ("text/html", Data(html.utf8))
        case "/article":
            let html = """
                <html><head><title>River story</title><meta property="og:image" content="/photo"></head>
                <body><main><article><h1>River story</h1>
                <img src="/photo" alt="Cover" width="400" height="220">
                <p>This is the opening paragraph of an article about a river that flows through the city.</p>
                <p>Many people visit the river in summer because the weather is warm and the paths are open.</p>
                <script>setTimeout(() => document.querySelector('article').insertAdjacentHTML('beforeend', '<p>The final paragraph was rendered by JavaScript.</p>'), 100)</script>
                </article></main></body></html>
                """
            return ("text/html", Data(html.utf8))
        case "/invalid":
            return ("image/png", Data("unreadable".utf8))
        default:
            return ("text/html", Data("<title>Text only</title><main><p>Text without any image.</p></main>".utf8))
        }
    }
}
