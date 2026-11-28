#if os(macOS)
import AppKit
import OSLog
import RiverKit

public struct WindowCatcher: Sendable {
    public enum Outcome: Sendable, Equatable {
        case caught(Item.ID)
        case pageNotRead
        case modelNotReady
    }

    private let library: Library
    private let pages: CaughtPages
    private let reader = WindowText()
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "Catch")

    public init(library: Library, pages: CaughtPages) {
        self.library = library
        self.pages = pages
    }

    @concurrent
    public func catchWindow(_ target: CatchTarget) async throws -> Outcome {
        let clock = ContinuousClock()
        let start = clock.now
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

    func save(
        _ caught: CaughtText, from target: CatchTarget, picture: EncodedCatch
    ) async throws -> (outcome: Outcome, cleaned: Declutter.Cleaned?) {
        let record = CatchRecord(target: target, page: caught)
        var cleaned: Declutter.Cleaned?
        if let page = caught.page {
            guard let embedder = await library.embedder else { return (.modelNotReady, nil) }
            cleaned = try await Declutter(embedder: embedder).cleaned(page)
        }
        let item: Item.ID
        if let cleaned, !cleaned.text.passages.isEmpty {
            item = try await library.add(
                cleaned.text, asNote: cleaned.isArticle, source: record.source, tags: record.tags, attaching: record.attachment(picture)
            ).item
        } else {
            item = try await library.add(
                source: record.source, tags: record.tags, attaching: record.attachment(picture, text: record.text)
            ).item
        }
        if let page = caught.page {
            do {
                try await pages.keep(page, for: item)
            } catch {
                logger.error("Could not keep the page: \(String(describing: error), privacy: .public)")
            }
        }
        return (.caught(item), cleaned)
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
