import Foundation
import LinkPresentation
import RiverLibrary
import UniformTypeIdentifiers

extension WebCapture {
    func openGraphPreview(_ downloaded: DownloadedPage) async throws -> WebDocument? {
        try Task.checkCancellation()
        guard let page = try? downloaded.openGraph() else { return nil }
        let preview = try await download(page)
        guard !preview.attachments.isEmpty else {
            preview.removeTemporaryFiles()
            return nil
        }
        return preview
    }

    func linkPreview(_ url: URL, downloaded: DownloadedPage? = nil) async throws -> WebDocument {
        if let downloaded, let preview = try await openGraphPreview(downloaded) { return preview }
        return try await LinkPreview.fetch(url).document(for: url)
    }
}

struct LinkPreview: Sendable {
    let title: String
    let image: Data

    static func fetch(_ url: URL) async throws -> LinkPreview {
        try Task.checkCancellation()
        guard url.isWebURL else { throw URLError(.unsupportedURL) }
        let provider = LPMetadataProvider()
        provider.timeout = 8
        let metadata = try? await provider.startFetchingMetadata(for: url)
        try Task.checkCancellation()
        guard let metadata, let image = metadata.imageProvider else { throw URLError(.cannotLoadFromNetwork) }
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            image.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { source, error in
                continuation.resume(with: Result {
                    if let error { throw error }
                    guard let source, let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                          size > 0, size <= ImageDownloader.imageLimit else { throw URLError(.cannotDecodeContentData) }
                    return try Data(contentsOf: source, options: .mappedIfSafe)
                })
            }
        }
        try Task.checkCancellation()
        return LinkPreview(title: metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", image: data)
    }

    func document(for url: URL, post: ExtractedPage? = nil) throws -> WebDocument {
        let directory = FileManager.default.temporaryDirectory.appending(path: "river-web-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appending(path: "image")
        do {
            try image.write(to: file)
            try Task.checkCancellation()
            guard let preview = DownloadedImage(file), preview.suitablePreview else { throw URLError(.cannotDecodeContentData) }
            let attachment = preview.attachment("preview")
            let note = Titled(
                title: post?.title ?? (title.isEmpty ? url.host() ?? url.absoluteString : title),
                body: post?.markdown ?? NotePicture.line(of: attachment.name)
            )
            return WebDocument(url: url, markdown: note.text, attachments: [attachment], hasContent: true, directory: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
