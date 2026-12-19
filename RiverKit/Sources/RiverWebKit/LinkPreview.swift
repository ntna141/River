import Foundation
import LinkPresentation
import RiverKit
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
        try Task.checkCancellation()
        guard url.isWebURL else { throw URLError(.unsupportedURL) }
        let provider = LPMetadataProvider()
        provider.timeout = 8
        let metadata = try? await provider.startFetchingMetadata(for: url)
        try Task.checkCancellation()
        guard let metadata, let image = metadata.imageProvider else { throw URLError(.cannotLoadFromNetwork) }
        let directory = FileManager.default.temporaryDirectory.appending(path: "river-web-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appending(path: "image")
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                image.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { source, error in
                    continuation.resume(with: Result {
                        if let error { throw error }
                        guard let source, let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                              size > 0, size <= ImageDownloader.imageLimit else { throw URLError(.cannotDecodeContentData) }
                        try FileManager.default.copyItem(at: source, to: file)
                    })
                }
            }
            try Task.checkCancellation()
            guard let preview = DownloadedImage(file), preview.suitablePreview else { throw URLError(.cannotDecodeContentData) }
            let attachment = preview.attachment("preview")
            let title = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let note = Titled(
                title: title.isEmpty ? url.host() ?? url.absoluteString : title,
                body: NotePicture.line(of: attachment.name)
            )
            return WebDocument(url: url, markdown: note.text, attachments: [attachment], hasContent: true, directory: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
