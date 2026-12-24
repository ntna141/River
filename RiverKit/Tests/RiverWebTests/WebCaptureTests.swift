import Foundation
import RiverLibrary
import Testing
@testable import RiverWeb

struct WebCaptureTests {
    @Test func preservesTheSourceAndUsesMetadataWhenExtractionFails() async throws {
        let link = try #require(URL(string: "https://example.com/news"))
        let capture = WebCapture()
        let document = try await capture.download(ExtractedPage(url: link, title: "News", summary: "Today"))
        #expect(document.url == link)
        #expect(document.markdown == "# News\n\nToday")
        #expect(document.attachments.isEmpty)
        let fallback = try await capture.download(ExtractedPage(url: link))
        #expect(fallback.markdown == "# example.com\n\nhttps://example.com/news")
    }

    @Test func rewritesOnlyDownloadedImageDestinations() {
        let input = #"[site](https://example.org/a) ![label](https://example.org/a "caption") ![other](https://example.org/b)"#
        let text = WebCapture.localImages(in: input, names: ["https://example.org/a": "preview.jpg"])
        #expect(text == "[site](https://example.org/a) ![label](preview.jpg) ![other](https://example.org/b)")
    }

    @Test func rejectsLocalURLs() async throws {
        await #expect(throws: URLError.self) {
            try await WebCapture().capture(URL(filePath: "/private/test"))
        }
    }
}

extension WebCaptureTests {
    @Test func downloadsAnOpenGraphPreviewWithoutTheArticle() async throws {
        let server = try CaptureServer()
        defer { server.stop() }
        let url = try await server.start().appending(path: "article")
        let (file, response) = try await URLSession.shared.download(from: url)
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try DownloadedPage.store(file, request: url, response: #require(response as? HTTPURLResponse), in: directory)
        let downloaded = try DownloadedPage(in: directory)
        let document = try await WebCapture().linkPreview(url, downloaded: downloaded)
        defer { document.removeTemporaryFiles() }
        #expect(document.url == url)
        #expect(document.attachments.count == 1)
        #expect(document.attachments.first?.name.hasPrefix("preview.") == true)
        #expect(!document.markdown.contains("rendered by JavaScript"))
    }

    @Test func savesInlineImagesOnceAndSkipsInvalidImages() async throws {
        let server = try CaptureServer()
        let base = try await server.start()
        defer { server.stop() }
        let cover = base.appending(path: "photo")
        let image = base.appending(path: "other")
        let links = [image, cover, image, base.appending(path: "invalid"), base.appending(path: "missing")]
        let page = ExtractedPage(
            url: base, title: "Story", markdown: "![a](\(image))\n\n![b](\(cover))\n\n![c](\(image))",
            images: links, previewURLs: [cover]
        )
        let saved = try await WebCapture().download(page)
        defer { saved.removeTemporaryFiles() }
        #expect(saved.attachments.map(\.name) == ["preview.png", "image-1.png"])
        #expect(saved.markdown == "# Story\n\n![a](image-1.png)\n\n![b](preview.png)\n\n![c](image-1.png)")
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try Library(directory: folder)
        let id = try await saved.save(in: library)
        saved.removeTemporaryFiles()
        let item = try await library.item(id)
        #expect(item.kind == .link)
        #expect(item.text == "# Story")
        #expect(item.source == .link(base))
        let files = try await library.files(of: id)
        #expect(files.map(\.name) == ["preview.png", "image-1.png"])
        let preview = try #require(files.first?.id)
        #expect(try await library.text(of: preview) == [0: saved.markdown])
        for file in files {
            #expect(try await library.thumbnail(of: file.id, maxSide: 100) != nil)
        }
    }

    @Test func rendersJavaScriptAndCapturesTheLeadImage() async throws {
        let server = try CaptureServer()
        let base = try await server.start()
        defer { server.stop() }
        let page = try await WebCapture().capture(base.appending(path: "article"))
        defer { page.removeTemporaryFiles() }
        #expect(page.markdown.contains("rendered by JavaScript"))
        #expect(page.markdown.contains("(preview.png)"))
        #expect(page.attachments.map(\.name) == ["preview.png"])
    }

    @Test func handlesDirectFilesAndTextOnlyPages() async throws {
        let server = try CaptureServer()
        let base = try await server.start()
        defer { server.stop() }
        let capture = WebCapture()
        let image = try await capture.capture(base.appending(path: "photo"))
        defer { image.removeTemporaryFiles() }
        #expect(image.attachments.map(\.name) == ["preview.png"])
        #expect(image.markdown.contains("![](preview.png)"))
        let pdf = try await capture.capture(base.appending(path: "paper"))
        defer { pdf.removeTemporaryFiles() }
        #expect(pdf.attachments.map(\.name) == ["document.pdf", "preview.jpg"])
        let text = try await capture.capture(base.appending(path: "text"))
        defer { text.removeTemporaryFiles() }
        #expect(text.markdown.contains("Text without any image"))
        #expect(text.attachments.map(\.name) == ["preview.jpg"])
    }
}

extension WebCaptureTests {
    @Test func serverFailureKeepsTheOriginalLink() async throws {
        let server = try CaptureServer()
        defer { server.stop() }
        let url = try await server.start().appending(path: "missing")
        let document = try await WebCapture().capture(url)
        defer { document.removeTemporaryFiles() }
        #expect(document.url == url)
        #expect(document.markdown.contains(url.absoluteString))
        #expect(document.attachments.isEmpty)
    }

    @Test func cancellationDoesNotReturnAnEmptyCapture() async throws {
        let server = try CaptureServer()
        defer { server.stop() }
        let base = try await server.start()
        let task = Task { try await WebCapture().capture(base) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func rejectsOversizedMedia() async throws {
        let server = try CaptureServer()
        defer { server.stop() }
        let base = try await server.start()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let downloader = ImageDownloader(session: .shared, directory: folder)
        await #expect(throws: URLError.self) {
            try await downloader.file(base.appending(path: "photo"), limit: 10)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
