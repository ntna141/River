import AppKit
import OSLog
import RiverHelperKit
import RiverKit
import RiverMacKit

@MainActor
final class Catcher {
    var needsSetup: @MainActor () -> Void = {}

    private let catcher: WindowCatcher
    private let helper: HelperBridge
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "Catch")
    private var shortcut: CatchShortcut?
    private var catching: Task<Void, Never>?

    init(library: Library, pages: CaughtPages, chrome: ChromeLink, progress: CatchProgress, helper: HelperBridge) {
        catcher = WindowCatcher(library: library, pages: pages, chrome: chrome, progress: progress)
        self.helper = helper
        shortcut = CatchShortcut { [weak self] in
            self?.catchNow()
        }
    }

    func interruptShortcut() {
        shortcut?.interrupt()
    }

    func catchNow() {
        guard catching == nil else { return }
        catching = Task {
            await catchFrontWindow()
            catching = nil
        }
    }

    private func catchFrontWindow() async {
        defer { helper.finishFrame() }
        do {
            let target = try WindowCapture.frontTarget()
            helper.showFrame(around: target.frame)
            switch try await catcher.catchWindow(target) {
            case .caught:
                helper.showPopup(over: target.frame, .caught)
            case .pageNotRead:
                helper.showPopup(over: target.frame, .pageNotRead)
            case .modelNotReady:
                helper.showPopup(over: target.frame, .modelNotReady)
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
