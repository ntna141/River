#if os(macOS)
import AppKit
import OSLog
import RiverKit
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
                text: PageText.clean(await CatchEncoder.recognizeText(in: image)), url: page.url,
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

    func catchPage(_ page: ChromePage, in target: CatchTarget, since start: ContinuousClock.Instant) async throws -> Outcome {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = folder.appendingPathComponent("picture.png")
        try page.picture.write(to: picture)
        let read = CaughtText(text: PageText.text(from: page.page.root), url: page.page.url, method: .chrome, page: page.page)
        let window = CatchTarget(
            pid: target.pid, windowID: target.windowID, frame: target.frame, title: page.page.title, appName: target.appName,
            bundleID: target.bundleID, bundleURL: target.bundleURL, launchDate: target.launchDate
        )
        let saved = try await save(read, from: window, picture: EncodedCatch(file: picture), article: page.markdown)
        logger.notice(
            """
            \(saved.outcome == .modelNotReady ? "Not caught, the embedding model is not ready:" : "Caught", privacy: .public) \
            a page from Chrome's extension, \(read.text.count) chars, \(page.markdown.count) chars as an article, \
            \(saved.cleaned.map(Self.described) ?? "not cleaned", privacy: .public), \
            total \((ContinuousClock().now - start).milliseconds) ms
            """
        )
        if case .caught(let item) = saved.outcome, saved.asArticle {
            await progress?.began(item)
            Task {
                await attach(page.images, to: item)
                await progress?.ended(item)
            }
        }
        return saved.outcome
    }

    private func attach(_ images: AsyncStream<ChromePage.Image>, to item: Item.ID) async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var added = 0
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for await image in images {
                guard let type = UTType(mimeType: image.type), let ending = type.preferredFilenameExtension else { continue }
                added += 1
                let name = "image-\(added).\(ending)"
                let file = folder.appendingPathComponent(name)
                try image.data.write(to: file)
                try await library.addFile(to: item, name: name, type: type.identifier, contents: file)
                let editing = try await library.edit(item)
                let note = await editing.text
                let placed = note.replacingOccurrences(of: "](\(image.url)", with: "](\(name)")
                if placed != note {
                    try await editing.save(placed)
                }
            }
            logger.notice("Added \(added) images to a page caught from Chrome's extension")
        } catch {
            logger.error("Could not add the images of a caught page: \(String(describing: error), privacy: .public)")
        }
    }

    func save(
        _ caught: CaughtText, from target: CatchTarget, picture: EncodedCatch, article: String? = nil
    ) async throws -> (outcome: Outcome, cleaned: Declutter.Cleaned?, asArticle: Bool) {
        let record = CatchRecord(target: target, page: caught)
        var cleaned: Declutter.Cleaned?
        if let page = caught.page {
            guard let embedder = await library.embedder else { return (.modelNotReady, nil, false) }
            cleaned = try await Declutter(embedder: embedder).cleaned(page)
        }
        let item: Item.ID
        var asArticle = false
        if let cleaned, cleaned.isArticle, let article, !article.isEmpty {
            item = try await library.add(
                record.note(article), source: record.source, tags: record.tags, kind: .note, attaching: [record.attachment(picture)]
            ).item
            asArticle = true
        } else if let cleaned, !cleaned.text.passages.isEmpty {
            item = try await library.add(
                cleaned.text, asNote: cleaned.isArticle, title: record.title(of: article), source: record.source, tags: record.tags,
                attaching: record.attachment(picture)
            ).item
        } else {
            item = try await library.add(
                Titled(title: record.title(of: article), body: "").text, source: record.source, tags: record.tags, kind: .picture,
                attaching: record.attachment(picture, text: record.text)
            ).item
        }
        if let page = caught.page {
            do {
                try await pages.keep(page, for: item)
            } catch {
                logger.error("Could not keep the page: \(String(describing: error), privacy: .public)")
            }
        }
        return (.caught(item), cleaned, asArticle)
    }

    private static func described(_ cleaned: Declutter.Cleaned) -> String {
        let kept = cleaned.text.passages.count
        let place = kept == 0 ? "nothing worth keeping, saved whole" : cleaned.isArticle ? "saved as the note" : "saved with the picture"
        return String(
            format: "kept %d of %d chunks, %d chars, one thing %.2f, article %.2f, %@",
            kept, cleaned.chunks, cleaned.text.text.count, cleaned.oneThing, cleaned.article, place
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
