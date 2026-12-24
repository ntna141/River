import Foundation
import ImageIO
import PDFKit
import RiverLibrary
import UniformTypeIdentifiers

public final class WebCapture: Sendable {
    private let session: URLSession

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 10
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        session = URLSession(configuration: configuration)
    }

    public func extract(_ url: URL) async throws -> ExtractedPage {
        guard url.isWebURL else { throw URLError(.unsupportedURL) }
        if let post = SocialPost(url) { return try await postPage(post, source: url) }
        return try await PageLoader(url: url).load()
    }

    public func capture(_ url: URL) async throws -> WebDocument {
        guard url.isWebURL else { throw URLError(.unsupportedURL) }
        if let post = SocialPost(url) {
            return try await capture(post, source: url)
        }
        let loader = await PageLoader(url: url)
        let page = try await loader.load()
        return try await download(page, loader: loader)
    }

    func capture(
        _ post: SocialPost, source: URL, downloaded: DownloadedPage? = nil, previewOnly: Bool = false,
        preview: Task<LinkPreview?, Never>? = nil
    ) async throws -> WebDocument {
        async let extraction = postPage(post, source: source, downloaded: downloaded, previewOnly: previewOnly)
        if case .x = post {
            let image = if let preview { await preview.value } else { try? await LinkPreview.fetch(source) }
            try Task.checkCancellation()
            let page = try await extraction
            if !page.markdown.isEmpty, let image, let document = try? image.document(for: source, post: page) {
                return document
            }
            return try await download(page)
        }
        let page = try await extraction
        let document = try await download(page)
        if document.attachments.count < page.images.count {
            document.removeTemporaryFiles()
            throw URLError(.cannotLoadFromNetwork)
        }
        return document
    }

    private func postPage(
        _ input: SocialPost, source: URL, downloaded: DownloadedPage? = nil, previewOnly: Bool = false
    ) async throws -> ExtractedPage {
        try Task.checkCancellation()
        var post = input
        var shared: (data: Data, url: URL)?
        if case .instagramShare = input {
            if let downloaded, downloaded.response.request == source {
                shared = (try Data(contentsOf: downloaded.file, options: .mappedIfSafe), downloaded.response.url)
            } else {
                shared = try await fetch(source)
            }
            guard let shared, let resolved = SocialPost.instagramPost(at: shared.url, html: shared.data) else {
                throw URLError(.cannotDecodeContentData)
            }
            post = resolved
        }
        if !previewOnly {
            let data: Data?
            if let downloaded, downloaded.response.request == post.embedURL {
                data = downloaded.response.succeeded ? try Data(contentsOf: downloaded.file, options: .mappedIfSafe) : nil
            } else {
                data = try? await fetch(post.embedURL).data
            }
            if let data, let page = post.extract(data, source: source) { return page }
        }
        try Task.checkCancellation()
        var preview: ExtractedPage?
        if let shared {
            preview = DownloadedPage.openGraph(shared.data.prefix(512 * 1024), source: source, base: shared.url)
        } else if let downloaded, downloaded.response.request == source {
            preview = try downloaded.openGraph()
        } else {
            let response = try await fetch(source)
            preview = DownloadedPage.openGraph(response.data.prefix(512 * 1024), source: source, base: response.url)
        }
        guard var page = preview, let image = page.previewURLs.first else { throw URLError(.cannotDecodeContentData) }
        page.previewURLs = [image]
        return page
    }

    private func fetch(_ url: URL) async throws -> (data: Data, url: URL) {
        let (file, final) = try await session.limitedDownload(url, limit: DownloadedPage.limit)
        defer { try? FileManager.default.removeItem(at: file) }
        return (try Data(contentsOf: file, options: .mappedIfSafe), final)
    }

    public func download(_ page: ExtractedPage) async throws -> WebDocument {
        try await download(page, loader: nil)
    }

    func capture(_ link: SharedLink, downloaded: DownloadedPage) async throws -> WebDocument {
        let response = downloaded.response
        if let page = link.page {
            return try await download(page, loader: nil, downloaded: downloaded)
        }
        if response.mime == "application/pdf" || response.mime.hasPrefix("image/") {
            let page = ExtractedPage(url: link.url, title: response.filename ?? "", mimeType: response.mime)
            return try await download(page, loader: nil, downloaded: downloaded)
        }
        guard response.needsRendering else {
            throw URLError(.cannotDecodeContentData)
        }
        let loader = await PageLoader(url: link.url)
        let page = try await loader.load(downloaded)
        return try await download(page, loader: loader)
    }

    private func download(
        _ page: ExtractedPage, loader: PageLoader?, downloaded: DownloadedPage? = nil
    ) async throws -> WebDocument {
        try Task.checkCancellation()
        guard page.url.isWebURL else { throw URLError(.unsupportedURL) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-web-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at: directory) } }
        let downloader = ImageDownloader(session: session, directory: directory, downloaded: downloaded)
        var note = Titled(page.markdown.trimmingCharacters(in: .whitespacesAndNewlines))
        if note.title.isEmpty { note.title = page.title.trimmingCharacters(in: .whitespacesAndNewlines) }
        if note.title.isEmpty { note.title = page.url.host() ?? page.url.absoluteString }
        let attachments: [Attachment]
        let isFile = page.isDirectFile
        if isFile {
            attachments = try await Self.directFile(page, downloader: downloader, note: &note)
        } else {
            attachments = try await Self.article(page, downloader: downloader, loader: loader, note: &note)
        }
        try Task.checkCancellation()
        if note.body.isEmpty { note.body = page.summary?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let hasContent = !attachments.isEmpty || (!isFile && !note.body.isEmpty)
        if note.body.isEmpty { note.body = page.url.absoluteString }
        keep = !attachments.isEmpty
        return WebDocument(
            url: page.url, markdown: note.text, attachments: attachments, hasContent: hasContent,
            directory: keep ? directory : nil
        )
    }

    private static func directFile(_ page: ExtractedPage, downloader: ImageDownloader, note: inout Titled) async throws -> [Attachment] {
        guard let file = try? await downloader.file(page.url, limit: 32 * 1024 * 1024) else { return [] }
        try Task.checkCancellation()
        if page.mimeType == "application/pdf", let pdf = PDFDocument(url: file) {
            return try document(pdf, file: file, note: &note)
        }
        guard let image = DownloadedImage(file) else { return [] }
        let attachment = image.attachment("preview")
        note.body = NotePicture.line(of: attachment.name)
        return [attachment]
    }

    private static func article(
        _ page: ExtractedPage, downloader: ImageDownloader, loader: PageLoader?, note: inout Titled
    ) async throws -> [Attachment] {
        let candidates = page.previewURLs + page.images
        let images = try await downloader.images(candidates)
        var attachments: [Attachment] = []
        var names: [String: String] = [:]
        if let url = candidates.first(where: { images[$0]?.suitablePreview == true }), let image = images[url] {
            let cover = image.attachment("preview")
            attachments.append(cover)
            names[url.absoluteString] = cover.name
        } else if let loader, let image = try? await loader.snapshot(), let snapshot = preview(image, in: downloader.directory) {
            attachments.append(snapshot)
        }
        var number = 1
        for url in page.images where names[url.absoluteString] == nil {
            guard let image = images[url] else { continue }
            let attachment = image.attachment("image-\(number)")
            number += 1
            attachments.append(attachment)
            names[url.absoluteString] = attachment.name
        }
        note.body = localImages(in: note.body, names: names)
        return attachments
    }

    static func localImages(in markdown: String, names: [String: String]) -> String {
        guard !names.isEmpty else { return markdown }
        return markdown.replacing(#/(!\[(?:\\.|[^\]\\])*\]\()((?:[^\s()]|\([^\s()]*\))+)(?:\s+"[^"]*")?\)/#) { match in
            guard let name = names[String(match.2)] else { return String(match.0) }
            return "\(match.1)\(NotePicture.address(of: name)))"
        }
    }

    private static func document(_ pdf: PDFDocument, file: URL, note: inout Titled) throws -> [Attachment] {
        var attachments: [Attachment] = []
        attachments.append(Attachment(name: "document.pdf", type: UTType.pdf.identifier, contents: file))
        if let name = pdf.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, !name.isEmpty {
            note.title = name
        }
        if let first = pdf.page(at: 0), let preview = Self.pdfPreview(first, in: file.deletingLastPathComponent()) {
            attachments.append(preview)
        }
        var pages = [String]()
        var length = 0
        for index in 0..<min(pdf.pageCount, 200) {
            try Task.checkCancellation()
            guard let text = pdf.page(at: index)?.string, !text.isEmpty else { continue }
            pages.append(text)
            length += text.utf8.count
            if length >= 500_000 { break }
        }
        note.body = pages.joined(separator: "\n\n")
        return attachments
    }

    private static func pdfPreview(_ page: PDFPage, in directory: URL) -> Attachment? {
        let image = page.thumbnail(of: CGSize(width: 720, height: 960), for: .cropBox)
        #if os(iOS)
        guard let cgImage = image.cgImage else { return nil }
        #else
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        #endif
        return preview(cgImage, in: directory)
    }

    private static func preview(_ image: CGImage, in directory: URL) -> Attachment? {
        let file = directory.appendingPathComponent("preview.jpg")
        let type = UTType.jpeg.identifier
        guard let destination = CGImageDestinationCreateWithURL(file as CFURL, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return Attachment(name: "preview.jpg", type: type, contents: file)
    }
}
