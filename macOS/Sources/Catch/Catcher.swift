import AppKit
import OSLog
import RiverKit
import RiverMacKit

@MainActor
final class Catcher {
    var needsSetup: @MainActor () -> Void = {}

    private let library: Library
    private let reader = WindowText()
    private let popup = CatchPopup()
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "Catch")
    private var statusItem: StatusItem?
    private var catching: Task<Void, Never>?

    init(library: Library) {
        self.library = library
        statusItem = StatusItem { [weak self] in
            self?.catchNow()
        }
    }

    func catchNow() {
        guard catching == nil else { return }
        catching = Task {
            await catchFrontWindow()
            catching = nil
        }
    }

    private func catchFrontWindow() async {
        let clock = ContinuousClock()
        let start = clock.now
        do {
            let target = try WindowCapture.frontTarget()
            async let picture = WindowCapture.capture(target)
            async let read = timed { await self.reader.read(target) }

            let image = try await picture
            let pictureTime = clock.now - start
            async let encoded = CatchEncoder.encode(image)

            let (accessibility, textTime) = await read
            var page = accessibility
            if page.text.isEmpty {
                page = CaughtText(
                    text: PageText.clean(await CatchEncoder.recognizeText(in: image)), url: page.url,
                    method: .recognition, outcome: page.outcome, matchedWindow: page.matchedWindow
                )
            }

            try await save(CatchRecord(target: target, page: page), encoded: try await encoded)
            if let anchor = statusItem?.anchor {
                popup.show(below: anchor)
            }
            logger.notice(
                """
                Caught \(target.bundleID ?? "unknown", privacy: .public) \
                window \(Int(target.frame.width))x\(Int(target.frame.height)) \
                accessibility \(accessibility.outcome.rawValue, privacy: .public) \
                \(accessibility.matchedWindow ? "matched" : "fallback window", privacy: .public) \
                \(accessibility.text.count) chars in \(textTime.milliseconds) ms, \
                saved \(page.method.rawValue, privacy: .public) \(page.text.count) chars, \
                picture \(pictureTime.milliseconds) ms, total \((clock.now - start).milliseconds) ms
                """
            )
        } catch WindowCapture.Failure.notAllowed {
            logger.notice("Catch needs Screen Recording")
            needsSetup()
        } catch {
            logger.error("Catch failed: \(String(describing: error), privacy: .public)")
            NSSound.beep()
        }
    }

    private func save(_ record: CatchRecord, encoded: EncodedCatch) async throws {
        defer { try? FileManager.default.removeItem(at: encoded.file) }
        try await library.add(record.text, source: record.source, tags: record.tags, attaching: record.attachment(encoded))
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
