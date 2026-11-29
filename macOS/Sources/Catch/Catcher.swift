import AppKit
import OSLog
import RiverKit
import RiverMacKit

@MainActor
final class Catcher {
    var needsSetup: @MainActor () -> Void = {}

    private let catcher: WindowCatcher
    private let popup = CatchPopup()
    private let frame = CatchFrame()
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "Catch")
    private var statusItem: StatusItem?
    private var shortcut: CatchShortcut?
    private var catching: Task<Void, Never>?

    init(library: Library, pages: CaughtPages, chrome: ChromeLink, progress: CatchProgress) {
        catcher = WindowCatcher(library: library, pages: pages, chrome: chrome, progress: progress)
        statusItem = StatusItem { [weak self] in
            self?.catchNow()
        }
        shortcut = CatchShortcut { [weak self] in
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
        defer { frame.finish() }
        do {
            let target = try WindowCapture.frontTarget()
            frame.show(around: target.frame)
            switch try await catcher.catchWindow(target) {
            case .caught:
                popup.show(over: target.frame)
            case .pageNotRead:
                popup.show(over: target.frame, .pageNotRead)
            case .modelNotReady:
                popup.show(over: target.frame, .modelNotReady)
            }
        } catch WindowCapture.Failure.notAllowed {
            logger.notice("Catch needs Screen Recording")
            needsSetup()
        } catch {
            logger.error("Catch failed: \(String(describing: error), privacy: .public)")
            NSSound.beep()
        }
    }
}
