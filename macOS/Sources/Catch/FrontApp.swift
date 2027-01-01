import AppKit
import Observation
import RiverMacCapture

@MainActor @Observable
final class FrontApp {
    enum App {
        case river, chrome, other
    }

    var app = App.other
    @ObservationIgnored private var activations: NSObjectProtocol?

    func watch() {
        guard activations == nil else { return }
        changed(to: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        activations = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier
            MainActor.assumeIsolated {
                self?.changed(to: id)
            }
        }
    }

    private func changed(to id: String?) {
        let river = Bundle.main.bundleIdentifier ?? "River"
        switch id {
        case river: app = .river
        case river + ".helper": break
        case ChromeLink.browser: app = .chrome
        default: app = .other
        }
    }
}
