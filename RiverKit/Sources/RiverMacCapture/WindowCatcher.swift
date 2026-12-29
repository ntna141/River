#if os(macOS)
import AppKit
import OSLog
import PDFKit
import RiverLibrary
import UniformTypeIdentifiers

public struct WindowCatcher: Sendable {
    public enum Outcome: Sendable, Equatable {
        case caught(Item.ID)
        case pageNotRead
        case modelNotReady
    }

    private let library: Library
    private let pages: CaughtPages
    private let chrome: ChromeLink?
    private let progress: CatchProgress?
    private let reader = WindowText()
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "Catch")

    public init(library: Library, pages: CaughtPages, chrome: ChromeLink? = nil, progress: CatchProgress? = nil) {
        self.library = library
        self.pages = pages
        self.chrome = chrome
        self.progress = progress
    }

    @concurrent
    public func catchWindow(_ target: CatchTarget) async throws -> Outcome {
        let clock = ContinuousClock()
        let start = clock.now
        if target.bundleID == ChromeLink.browser, let chrome, await chrome.isConnected {
            do {
                return try await catchPage(try await chrome.page(), in: target, since: start)
            } catch let failure as ChromeLink.Failure {
                logger.notice("Chrome's extension did not give the page (\(String(describing: failure), privacy: .public)), reading the window instead")
            }
        }
        async let picture = WindowCapture.capture(target)
        async let read = timed { await reader.read(target) }

        let image = try await picture
        let pictureTime = clock.now - start
        async let encoded = CatchEncoder.encode(image)

        let (accessibility, textTime) = await read
        guard !accessibility.missedPage(of: target) else {
            try? FileManager.default.removeItem(at: try await encoded.file)
            logger.notice(
                """
                Not caught: \(target.bundleID ?? "unknown", privacy: .public) \
                accessibility \(accessibility.outcome.rawValue, privacy: .public) \
                \(accessibility.matchedWindow ? "matched" : "fallback window", privacy: .public) \
                after \(textTime.milliseconds) ms, \(accessibility.search, privacy: .public)
                """
            )
            return .pageNotRead
        }
        var page = accessibility
        if page.text.isEmpty {
            page = CaughtText(
                text: await CatchEncoder.recognizeText(in: image), url: page.url,
                method: .recognition, outcome: page.outcome, matchedWindow: page.matchedWindow
            )
        }

        let file = try await encoded
        defer { try? FileManager.default.removeItem(at: file.file) }
        let saved = try await save(page, from: target, picture: file)
        logger.notice(
            """
            \(saved.outcome == .modelNotReady ? "Not caught, the embedding model is not ready:" : "Caught", privacy: .public) \
            \(target.bundleID ?? "unknown", privacy: .public) \
            window \(Int(target.frame.width))x\(Int(target.frame.height)) \
            accessibility \(accessibility.outcome.rawValue, privacy: .public) \
            \(accessibility.matchedWindow ? "matched" : "fallback window", privacy: .public) \
            \(accessibility.text.count) chars in \(textTime.milliseconds) ms\(accessibility.cutShort ? " (cut short)" : "", privacy: .public), \
            read \(page.method.rawValue, privacy: .public) \(page.text.count) chars, \
            \(saved.cleaned.map(Self.described) ?? "not cleaned", privacy: .public), \
            picture \(pictureTime.milliseconds) ms, total \((clock.now - start).milliseconds) ms
            """
        )
        return saved.outcome
    }

    @concurrent
    public func catchRegion(
        _ target: CatchTarget, picture: @Sendable () async throws -> CGImage? = RegionCapture.picture,
        didRead: @escaping @Sendable (_ item: Item.ID, _ hasText: Bool) async -> Void = { _, _ in }
    ) async throws -> Item.ID? {
        let clock = ContinuousClock()
        let open = startPageInfo(in: target)
        defer { open?.cancel() }
        guard let image = try await picture() else { return nil }
        let captured = clock.now
        async let encoded = CatchEncoder.encode(image)
        let page = await finishPageInfo(open, limit: .milliseconds(300))
        let file = try await encoded
        defer { try? FileManager.default.removeItem(at: file.file) }
        let record = CatchRecord(target: target, url: page.flatMap(Self.link), window: page?.title, type: file.type)
        let added = try await store(
            .unembedded(record.note("")), as: .picture, record: record, title: record.title(), picture: file, page: nil
        )
        logger.notice(
            "Caught a region \(image.width)x\(image.height), \(page == nil ? "no page" : "with its page", privacy: .public), saved in \((clock.now - captured).milliseconds) ms"
        )
        Task(priority: .utility) {
            await didRead(added.item, recognize(image, for: added.file, record: record))
        }
        return added.item
    }

    private func recognize(_ image: CGImage, for file: FileID, record: CatchRecord) async -> Bool {
        let text = await CatchEncoder.recognizeText(in: image)
        guard !text.isEmpty else { return false }
        do {
            try await library.setText(record.note(text), of: file)
            logger.notice("Read \(text.count) chars from a caught region")
            return true
        } catch LibraryError.unknownFile {
            return false
        } catch {
            logger.error("Could not save text of a caught region: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    private func startPageInfo(in target: CatchTarget) -> Task<ChromePageInfo?, Never>? {
        guard target.bundleID == ChromeLink.browser, let chrome else { return nil }
        let logger = self.logger
        return Task {
            guard await chrome.isConnected else { return nil }
            do {
                return try await chrome.pageInfo(timeout: .seconds(5))
            } catch is CancellationError {
                return nil
            } catch {
                logger.notice("Chrome's extension did not give the page of a region (\(String(describing: error), privacy: .public))")
                return nil
            }
        }
    }

    private func finishPageInfo(_ task: Task<ChromePageInfo?, Never>?, limit: Duration) async -> ChromePageInfo? {
        guard let task else { return nil }
        return await withTaskGroup(of: ChromePageInfo?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(for: limit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            task.cancel()
            return first
        }
    }

    private static func link(to page: ChromePageInfo) -> URL? {
        page.posts.count == 1 ? page.posts[0].url : page.url
    }

    private static func link(to page: ChromePage) -> URL? {
        page.posts.count == 1 ? page.posts[0].url : page.page.url
    }

    func catchPage(_ page: ChromePage, in target: CatchTarget, since start: ContinuousClock.Instant) async throws -> Outcome {
        if let pdf = page.pdf, let added = try await addPDF(pdf, from: page.page, in: target) {
            return .caught(added)
        }
        let encoded = try await CatchEncoder.encode(data: page.picture)
        defer { try? FileManager.default.removeItem(at: encoded.file) }
        let record = CatchRecord(target: target, url: Self.link(to: page), window: page.page.title, type: encoded.type)
        let isNote = Declutter.isNote(words: page.words, offScreenWords: page.offScreenWords)
        let added = try await store(
            .unembedded(record.note(page.markdown)), as: isNote ? .doc : .picture, record: record,
            title: record.title(of: page.markdown), sources: page.posts.count > 1 ? page.posts : [],
            picture: encoded, crop: page.crop, page: page.page
        )
        logger.notice(
            """
            Caught a page from Chrome's extension, \(page.markdown.count) chars, \(page.words) words (\(page.offScreenWords) off screen), \
            \(page.posts.count) posts, \
            saved as \(isNote ? "a doc" : "a screenshot", privacy: .public), \
            total \((ContinuousClock().now - start).milliseconds) ms
            """
        )
        await progress?.began(added.item)
        Task {
            await attach(page.images, to: added.item, writtenIn: isNote ? nil : added.file)
            await progress?.ended(added.item)
        }
        return .caught(added.item)
    }

    private func attach(_ images: AsyncStream<ChromePage.Image>, to item: Item.ID, writtenIn file: FileID?) async {
        do {
            let added = try await temporaryFolder { folder in
                var added = 0
                for await image in images {
                    guard let type = UTType(mimeType: image.type), let ending = type.preferredFilenameExtension else { continue }
                    added += 1
                    let name = "image-\(added).\(ending)"
                    let location = folder.appendingPathComponent(name)
                    try image.data.write(to: location)
                    try await library.addFile(to: item, name: name, type: type.identifier, contents: location)
                    try await rewrite(item, writtenIn: file) { $0.replacingOccurrences(of: "](\(image.url)", with: "](\(name)") }
                }
                return added
            }
            logger.notice("Added \(added) images to a page caught from Chrome's extension")
        } catch {
            logger.error("Could not add the images of a caught page: \(String(describing: error), privacy: .public)")
        }
    }

    private func rewrite(_ item: Item.ID, writtenIn file: FileID?, _ change: (String) -> String) async throws {
        let text = if let file { try await library.text(of: file)[0] ?? "" } else { try await library.item(item).text }
        let changed = change(text)
        guard changed != text else { return }
        if let file {
            try await library.setText(changed, of: file)
        } else {
            try await library.setText(changed, of: item)
        }
    }

    func save(_ caught: CaughtText, from target: CatchTarget, picture: EncodedCatch) async throws -> (outcome: Outcome, cleaned: Declutter.Cleaned?) {
        let record = CatchRecord(target: target, url: caught.url, type: picture.type)
        if let file = caught.url, file.isFileURL, file.pathExtension.lowercased() == "pdf",
           let added = try await addPDF(file, named: file.lastPathComponent, title: "", record: record) {
            return (.caught(added), nil)
        }
        var cleaned: Declutter.Cleaned?
        if let page = caught.page {
            guard let embedder = await library.embedder else { return (.modelNotReady, nil) }
            cleaned = try await Declutter(embedder: embedder).cleaned(page)
        }
        let added = if let cleaned, !cleaned.text.passages.isEmpty {
            try await store(
                .unembedded(record.note(cleaned.text.text)), as: cleaned.isNote ? .doc : .picture, record: record,
                title: record.title(), picture: picture, page: caught.page
            )
        } else {
            try await store(
                .unembedded(record.note(caught.text)), as: .picture, record: record, title: record.title(), picture: picture,
                page: caught.page
            )
        }
        return (.caught(added.item), cleaned)
    }

    private func addPDF(_ file: URL, named name: String, title: String, record: CatchRecord) async throws -> Item.ID? {
        do {
            let added = try await FileImport.store(file, named: name, title: title, in: library, source: record.source)
            logger.notice("Caught a PDF")
            return added
        } catch let error as CancellationError {
            throw error
        } catch {
            logger.error("Could not keep the PDF in the window: \(String(describing: error), privacy: .private)")
            return nil
        }
    }

    private func addPDF(_ data: Data, from page: CaughtPage, in target: CatchTarget) async throws -> Item.ID? {
        guard PDFDocument(data: data) != nil else { return nil }
        return try await temporaryFolder { folder in
            let file = folder.appendingPathComponent("document.pdf")
            try data.write(to: file)
            return try await addPDF(
                file, named: FileImport.pdfName(page.url), title: page.title,
                record: CatchRecord(target: target, url: page.url, window: page.title)
            )
        }
    }

    private func store(
        _ text: EmbeddedText, as kind: Item.Kind, record: CatchRecord, title: String, sources: [SourceLink] = [],
        picture: EncodedCatch, crop: Crop? = nil, page: CaughtPage?
    ) async throws -> (item: Item.ID, file: FileID) {
        let added = try await library.add(
            text, kind: kind, title: title, source: record.source, sources: sources,
            attaching: record.attachment(picture, crop: crop)
        )
        if let page {
            await keep(page, for: added.item)
        }
        return added
    }

    private func temporaryFolder<T>(_ body: (URL) async throws -> T) async throws -> T {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try await body(folder)
    }

    private func keep(_ page: CaughtPage, for item: Item.ID) async {
        do {
            try await pages.keep(page, for: item)
        } catch {
            logger.error("Could not keep the page: \(String(describing: error), privacy: .public)")
        }
    }

    private static func described(_ cleaned: Declutter.Cleaned) -> String {
        String(
            format: "kept %d of %d chunks, %d words (%d off screen), one thing %.2f, saved as %@",
            cleaned.text.passages.count, cleaned.chunks, cleaned.words, cleaned.offScreenWords, cleaned.oneThing,
            cleaned.isNote ? "a doc" : "a screenshot"
        )
    }
}

private func timed<T: Sendable>(_ work: @Sendable () async -> T) async -> (T, Duration) {
    let clock = ContinuousClock()
    let start = clock.now
    let result = await work()
    return (result, clock.now - start)
}

extension Duration {
    fileprivate var milliseconds: Int {
        Int(components.seconds * 1000 + components.attoseconds / 1_000_000_000_000_000)
    }
}
#endif
