import Foundation
import RiverLibrary
import RiverUI
import Testing
import UniformTypeIdentifiers
@testable import RiverWeb

struct SharedLinkTests {
    @Test func prefersTheOpenSafariPageOverAnAttachedURL() async throws {
        let url = URL(string: "https://example.org/open")!
        let page = ExtractedPage(url: url, title: "Open page", markdown: "From Safari", previewURLs: [url.appending(path: "image")])
        let json = String(decoding: try JSONEncoder().encode(page), as: UTF8.self)
        let value = [NSExtensionJavaScriptPreprocessingResultsKey: ["url": url.absoluteString, "page": json]]
        let item = NSExtensionItem()
        item.attachments = [
            NSItemProvider(object: URL(string: "https://example.org/other")! as NSURL),
            NSItemProvider(item: value as NSDictionary, typeIdentifier: UTType.propertyList.identifier),
        ]
        let link = try #require(await SharedLink.read([item]))
        #expect(link.url == url)
        #expect(link.page?.markdown == page.markdown)
        #expect(link.page?.previewURLs == page.previewURLs)
    }

    @Test func prefersAnExplicitURLToText() async throws {
        let url = URL(string: "https://example.org/a?x=1&y=2#section")!
        let item = NSExtensionItem()
        item.attachments = [
            NSItemProvider(object: "Read https://example.org/b" as NSString),
            NSItemProvider(object: url as NSURL),
        ]
        let link = try #require(await SharedLink.read([item]))
        #expect(link.url == url)
        #expect(link.page == nil)
    }

    @Test func readsTextFromAProviderOrTheItem() async {
        let item = NSExtensionItem()
        item.attachments = [NSItemProvider(object: "🔗 Read https://example.org/one." as NSString)]
        #expect(await SharedLink.read([item])?.url.absoluteString == "https://example.org/one")
        let fallback = NSExtensionItem()
        fallback.attributedContentText = NSAttributedString(string: "Visit https://example.org/two")
        #expect(await SharedLink.read([fallback])?.url.absoluteString == "https://example.org/two")
    }

    @Test func fallsBackToLoadingTheURLWhenSafariCannotExtract() {
        let url = "https://example.org/a"
        let link = SharedLink(results: ["url": url, "page": "invalid"])
        #expect(link?.url.absoluteString == url)
        #expect(link?.page == nil)
    }

    @Test func savesNotesWithTheDownloadedPageAndItsPreview() async throws {
        let server = try CaptureServer()
        let url = try await server.start()
        defer { server.stop() }
        let image = url.appending(path: "photo")
        let page = ExtractedPage(url: url, title: "Story", markdown: "Article\n\n![Cover](\(image))", images: [image])
        let link = try #require(SharedLink(url, page: page))
        let document = try await link.document()
        defer { document.removeTemporaryFiles() }
        #expect(document.attachments.map(\.name) == ["preview.png"])
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try Library(directory: folder)
        let id = try await document.save(in: library, notes: "Read again\nCompare figures")
        document.removeTemporaryFiles()
        let item = try await library.item(id)
        #expect(item.kind == .link)
        #expect(item.text == "# Story\n\nRead again\nCompare figures")
        #expect(item.source == .link(url))
        let preview = try #require(try await library.files(of: id).first?.id)
        #expect(try await library.text(of: preview) == [0: document.markdown])
        #expect(try await library.thumbnail(of: preview, maxSide: 100) != nil)
        let picture = await LibraryModel.pictures(of: [id], in: library)[id]
        #expect(picture?.file == preview)
        let entry = LibraryEntry(item: item, snippet: "", picture: picture)
        #expect(entry.kind == .link && entry.kind.isCapture && entry.hasPreview)
        let capture = await PreparedCapture.prepare(entry: entry, scale: 1, library: library)
        #expect(capture.capturedText == "Article")
        #expect(capture.linkPreview == nil)
        #expect(capture.initial?.text == item.text)
        #expect(capture.image != nil)
        #expect(try await library.search("Article", kinds: [.link]).map(\.id) == [id])
        #expect(try await library.search("Compare", kinds: [.link]).map(\.id) == [id])
        #expect(try await library.items(kinds: [.doc]).isEmpty)
        let note = try await library.note(from: preview)
        #expect(try await library.item(note).text == document.markdown)
    }

    @Test func textOnlyLinksKeepTheirCapturedTextWhenNotesChange() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try Library(directory: folder)
        let url = URL(string: "https://example.org/text")!
        let document = try await WebCapture().download(ExtractedPage(url: url, title: "Report", markdown: "Page body"))
        let id = try await document.save(in: library)
        #expect(try await library.item(id).text == "# Report")
        try await library.setText("# Updated\n\nMy notes", of: id)
        let picture = await LibraryModel.pictures(of: [id], in: library)[id]
        let entry = LibraryEntry(item: try await library.item(id), snippet: "", picture: picture)
        #expect(entry.kind == .link && entry.kind.isCapture && !entry.hasPreview)
        let capture = await PreparedCapture.prepare(entry: entry, scale: 1, library: library)
        #expect(capture.capturedText == "Page body")
        #expect(await PreparedCapture.capturedText(for: entry, library: library) == "Page body")
        #expect(capture.initial?.text == "# Updated\n\nMy notes")
        #expect(capture.image == nil)
        let file = try #require(capture.files["page.md"])
        guard case .local(let path, _) = file.contents else {
            Issue.record("The captured page needs a file for sync.")
            return
        }
        #expect(try String(contentsOf: path, encoding: .utf8) == document.markdown)
        let note = try await library.note(from: #require(capture.file))
        #expect(try await library.item(note).text == "# Updated\n\nPage body")
    }

    @Test func aLongLinkKeepsTheWholeArticleInTheReader() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try Library(directory: folder)
        let url = URL(string: "https://example.org/article")!
        let body = (1...50).map { "Paragraph \($0)" }.joined(separator: "\n\n")
        let document = try await WebCapture().download(ExtractedPage(url: url, title: "Article", markdown: body))
        defer { document.removeTemporaryFiles() }
        let id = try await document.save(in: library)
        let entry = LibraryEntry(item: try await library.item(id), snippet: "", picture: nil)
        let capture = await PreparedCapture.prepare(entry: entry, scale: 1, library: library)
        let preview = try #require(capture.linkPreview)
        #expect(String(preview.characters).hasPrefix("Paragraph 1\n\nParagraph 2"))
        #expect(!String(preview.characters).contains("Paragraph 50"))
        #expect(capture.captured.last?.text == "Paragraph 50")
        #expect(capture.capturedText == body)
        #expect(capture.initial?.text == "# Article")
    }

    @Test func aPDFLinkIsSavedAsAFile() async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: "paper")
        defer { server.stop() }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try Library(directory: folder)
        let link = try #require(SharedLink(url, page: ExtractedPage(url: url, title: "PDF", mimeType: "application/pdf")))
        let document = try await link.document()
        defer { document.removeTemporaryFiles() }
        let id = try await document.save(in: library, notes: "Review")
        let files = try await library.files(of: id)
        #expect(files.map(\.name) == ["cover.jpg", "document.pdf"])
        let item = try await library.item(id)
        #expect(item.kind == .file)
        #expect(item.source == .link(url))
        #expect(item.text == "# PDF\n\nReview")
    }

    @Test func aFailedDownloadCannotBeSavedAsJustTheURL() async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: "missing")
        defer { server.stop() }
        let link = try #require(SharedLink(url))
        await #expect(throws: URLError.self) { try await link.document() }
    }

    @Test(arguments: ["image/png", "application/pdf"])
    func aFailedFileDownloadCannotBeSavedAsPageText(_ mime: String) async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: "missing")
        defer { server.stop() }
        let page = ExtractedPage(url: url, markdown: "File preview", mimeType: mime)
        let link = try #require(SharedLink(url, page: page))
        await #expect(throws: URLError.self) { try await link.document() }
    }

    @Test func ignoresUnsupportedLinks() {
        #expect(SharedLink(text: "Just text") == nil)
        #expect(SharedLink(text: "file:///private/file") == nil)
        #expect(SharedLink(text: "mailto:me@example.org") == nil)
        #expect(SharedLink(results: ["url": "https://user:secret@example.org/"]) == nil)
    }

    @Test func keepsSurroundingTextAsNotesWhenALinkIsSharedInText() async throws {
        let cases: [(String, String, String)] = [
            ("Great essay on memory\n\nhttps://example.org/post", "https://example.org/post", "Great essay on memory"),
            ("Check this out: https://example.org/post", "https://example.org/post", "Check this out"),
            ("https://example.org/post — great diagrams", "https://example.org/post", "great diagrams"),
            ("Read https://example.org/a before Friday", "https://example.org/a", "Read before Friday"),
            ("https://example.org/bare", "https://example.org/bare", ""),
            ("(https://example.org/wrapped).", "https://example.org/wrapped", ""),
        ]
        for (input, expectedURL, expectedNotes) in cases {
            let link = try #require(SharedLink(text: input))
            #expect(link.url.absoluteString == expectedURL)
            #expect(link.notes == expectedNotes)
        }
        let item = NSExtensionItem()
        item.attachments = [
            NSItemProvider(object: "Extra words https://example.org/b" as NSString),
            NSItemProvider(object: URL(string: "https://example.org/a")! as NSURL),
        ]
        let explicit = try #require(await SharedLink.read([item]))
        #expect(explicit.url.absoluteString == "https://example.org/a")
        #expect(explicit.notes.isEmpty)
    }

    @Test func readsPlainSharedTextAndIgnoresWhitespace() async throws {
        let providerItem = NSExtensionItem()
        providerItem.attachments = [NSItemProvider(object: "  First line\r\nSecond line  " as NSString)]
        #expect(await SharedText.read([providerItem]) == SharedText(text: "First line\nSecond line"))

        let attributed = NSExtensionItem()
        attributed.attributedContentText = NSAttributedString(string: "From reminder")
        #expect(await SharedText.read([attributed]) == SharedText(text: "From reminder"))

        let combined = try #require(await SharedText.read([providerItem, attributed]))
        #expect(combined.text == "First line\nSecond line\n\nFrom reminder")

        let dataItem = NSExtensionItem()
        let dataProvider = NSItemProvider()
        dataProvider.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .all) { done in
            done(Data("Encoded words".utf8), nil)
            return nil
        }
        dataItem.attachments = [dataProvider]
        #expect(await SharedText.read([dataItem]) == SharedText(text: "Encoded words"))

        let blank = NSExtensionItem()
        blank.attachments = [NSItemProvider(object: "  \n\t  " as NSString)]
        #expect(await SharedText.read([blank]) == nil)
    }
}
