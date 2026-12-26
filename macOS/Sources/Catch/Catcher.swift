import AppKit
import os
import OSLog
import RiverHelperLink
import RiverLibrary
import RiverMacCapture

@MainActor
final class Catcher {
    var needsSetup: @MainActor () -> Void = {}
    var onOutcome: @MainActor (WindowCatcher.Outcome, CatchTarget) -> Void = { _, _ in }

    private let catcher: WindowCatcher
    private let helper: HelperBridge
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "Catch")
    private var catching: Task<Void, Never>?

    init(library: Library, pages: CaughtPages, chrome: ChromeLink, progress: CatchProgress, helper: HelperBridge) {
        catcher = WindowCatcher(library: library, pages: pages, chrome: chrome, progress: progress)
        self.helper = helper
    }

    func catchNow() {
        start(catchFrontWindow)
    }

    func catchRegion() {
        start(catchSelectedRegion)
    }

    private func start(_ work: @escaping @MainActor () async throws -> Void) {
        guard catching == nil else { return }
        catching = Task {
            do {
                try await work()
            } catch WindowCapture.Failure.notAllowed {
                logger.notice("Catch needs Screen Recording")
                needsSetup()
            } catch {
                logger.error("Catch failed: \(String(describing: error), privacy: .public)")
                NSSound.beep()
            }
            catching = nil
        }
    }

    private func catchSelectedRegion() async throws {
        guard CGPreflightScreenCaptureAccess() else { throw WindowCapture.Failure.notAllowed }
        let target = try WindowCapture.regionTarget()
        let selected = OSAllocatedUnfairLock(initialState: CGRect.zero)
        let item = try await catcher.catchRegion(target) { [helper] in
            try await RegionCapture.picture {
                switch await helper.selectRegion() {
                case .selected(let rect, let helperPID):
                    selected.withLock { $0 = rect }
                    return .region(rect, excludingPID: helperPID)
                case .cancelled:
                    return .cancelled
                case .unavailable:
                    return .fallback
                }
            }
        }
        guard item != nil else { return }
        helper.showPopup(over: selected.withLock { $0 }, .caught)
    }

    private func catchFrontWindow() async throws {
        defer { helper.finishFrame() }
        let target = try WindowCapture.frontTarget()
        helper.showFrame(around: target.frame)
        let outcome = try await catcher.catchWindow(target)
        onOutcome(outcome, target)
        switch outcome {
        case .caught:
            helper.showPopup(over: target.frame, .caught)
        case .pageNotRead:
            helper.showPopup(over: target.frame, .pageNotRead)
        case .modelNotReady:
            helper.showPopup(over: target.frame, .modelNotReady)
        }
    }
}
