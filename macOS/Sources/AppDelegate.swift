import AppKit
import RiverCore
import RiverMacKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let river = Result { try River() }
    private var catcher: Catcher?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard case .success(let river) = river else { return }
        let pages = CaughtPages(
            directory: URL.applicationSupportDirectory.appendingPathComponent("River/caught"), library: river.library
        )
        let catcher = Catcher(library: river.library, pages: pages)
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
