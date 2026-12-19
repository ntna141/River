import Foundation

struct DownloadedPage: Sendable {
    struct Response: Codable, Sendable {
        let request: URL
        let url: URL
        let mime: String
        let encoding: String?
        let filename: String?
        let status: Int?

        var succeeded: Bool { (200..<300).contains(status ?? 200) }

        var needsRendering: Bool {
            ["text/html", "application/xhtml+xml", "text/plain"].contains(mime)
        }
    }

    let response: Response
    let file: URL
    static let limit: Int64 = 32 * 1024 * 1024

    static func store(_ source: URL, request: URL, response: HTTPURLResponse, in directory: URL) throws {
        guard let url = response.url, url.isWebURL,
              let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= limit
        else { throw URLError(.badServerResponse) }
        let info = Response(request: request, url: url, mime: response.mimeType ?? "",
                            encoding: response.textEncodingName, filename: response.suggestedFilename, status: response.statusCode)
        guard info.succeeded || info.mime == "text/html" || info.mime == "application/xhtml+xml" else {
            throw URLError(.badServerResponse)
        }
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        try manager.moveItem(at: source, to: directory.appending(path: "body"))
        try JSONEncoder().encode(info).write(to: directory.appending(path: "response"), options: .atomic)
    }

    init(in directory: URL) throws {
        response = try JSONDecoder().decode(Response.self, from: Data(contentsOf: directory.appending(path: "response")))
        file = directory.appending(path: "body")
        guard FileManager.default.fileExists(atPath: file.path) else { throw URLError(.fileDoesNotExist) }
    }
}
