import AppKit
import RiverCore
import RiverMacKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let river = Result { try River() }
    private var catcher: Catcher?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard case .success(let river) = river else { return }
        let catcher = Catcher(library: river.library)
        catcher.needsSetup = {
            UserDefaults.standard.set(CatchStage.capture.rawValue, forKey: PreferenceKey.catchOnboarding)
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration())
        }
        self.catcher = catcher
    }
}
