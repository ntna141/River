import AppKit
import OSLog
import RiverCore
import RiverMacKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let river = Result { try River() }
    let progress = CatchProgress()
    private var catcher: Catcher?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Appearance.applySaved()
        guard case .success(let river) = river else { return }
        let pages = CaughtPages(
            directory: URL.applicationSupportDirectory.appendingPathComponent("River/caught"), library: river.library
        )
        let chrome = ChromeLink(socket: ChromeLink.socket)
        Task {
            do {
                try await chrome.start()
                if let executable = Bundle.main.executableURL {
                    try ChromeHost.register(executable: executable, in: URL.applicationSupportDirectory.appendingPathComponent("Google/Chrome"))
                }
            } catch {
                Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "ChromeLink")
                    .error("Could not open the link to Chrome: \(String(describing: error), privacy: .public)")
            }
        }
        let catcher = Catcher(library: river.library, pages: pages, chrome: chrome, progress: progress)
        Task {
            await river.prepareModel()
        }
        Task {
            await pages.forgetDeleted()
        }
        catcher.needsSetup = {
            UserDefaults.standard.set(CatchStage.capture.rawValue, forKey: PreferenceKey.catchOnboarding)
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        }
        self.catcher = catcher
    }
}
