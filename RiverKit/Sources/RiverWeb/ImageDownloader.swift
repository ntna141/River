import Foundation
import ImageIO
import RiverLibrary
import UniformTypeIdentifiers

struct DownloadedImage: Sendable {
    let file: URL
    let type: UTType
    let suitablePreview: Bool

    init?(_ file: URL) {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier), type.conforms(to: .image),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 1, height > 1, width <= 80_000_000 / height,
              CGImageSourceGetStatus(source) == .statusComplete
        else { return nil }
        self.file = file
        self.type = type
        suitablePreview = min(width, height) >= 100 && max(width, height) >= 200
    }

    func attachment(_ name: String) -> Attachment {
        Attachment(name: name + "." + (type.preferredFilenameExtension ?? "img"), type: type.identifier, contents: file)
    }
}

struct ImageDownloader: Sendable {
    static let imageLimit = 12 * 1024 * 1024
    let session: URLSession
    let directory: URL
    var downloaded: DownloadedPage?

    func file(_ url: URL, limit: Int64) async throws -> URL {
        guard url.isWebURL else { throw URLError(.unsupportedURL) }
        if let downloaded, downloaded.response.succeeded, downloaded.response.request == url {
            let size = try downloaded.file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= limit else { throw URLError(.dataLengthExceedsMaximum) }
            let target = directory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.copyItem(at: downloaded.file, to: target)
            return target
        }
        let (temporary, _) = try await session.limitedDownload(url, limit: limit)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let target = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.moveItem(at: temporary, to: target)
        return target
    }

    func images(_ urls: [URL]) async throws -> [URL: DownloadedImage] {
        var seen = Set<URL>()
        let candidates = urls.filter { $0.isWebURL && seen.insert($0).inserted }.prefix(24)
        var queue = candidates.makeIterator()
        let deadline = ContinuousClock.now + .seconds(8)
        let images = await withTaskGroup(of: (URL, DownloadedImage?).self) { group in
            var results: [URL: DownloadedImage] = [:]
            var remaining = 48 * 1024 * 1024
            func next() {
                guard !Task.isCancelled, ContinuousClock.now < deadline, remaining > 0, let url = queue.next() else { return }
                let limit = Int64(min(remaining, Self.imageLimit))
                group.addTask {
                    guard let file = try? await file(url, limit: limit) else { return (url, nil) }
                    return (url, DownloadedImage(file))
                }
            }
            for _ in 0..<3 { next() }
            for await (url, image) in group {
                if let image, let size = try? image.file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= remaining {
                    remaining -= size
                    results[url] = image
                }
                next()
            }
            return results
        }
        try Task.checkCancellation()
        return images
    }
}

extension URLSession {
    func limitedDownload(_ url: URL, limit: Int64) async throws -> (file: URL, url: URL) {
        let request = URLRequest(url: url, timeoutInterval: 8)
        let (file, response) = try await download(for: request, delegate: DownloadLimit(limit: limit))
        do {
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let final = http.url, final.isWebURL,
                  let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= limit
            else { throw URLError(.badServerResponse) }
            return (file, final)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }
}

private final class DownloadLimit: NSObject, URLSessionDownloadDelegate {
    let limit: Int64

    init(limit: Int64) {
        self.limit = limit
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        request.url?.isWebURL == true ? request : nil
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > limit || totalBytesExpectedToWrite > limit { downloadTask.cancel() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
