import AppKit
import Observation
import OSLog
import RiverMacCapture

@MainActor @Observable
final class ChromeExtension {
    static let store = URL(string: "https://chromewebstore.google.com/detail/\(ChromeLink.extensionID)")!
    static let example = URL(string: "https://en.wikipedia.org/wiki/River")!

    let link = ChromeLink(socket: ChromeLink.socket)
    private(set) var isConnected = false
    private(set) var isAsked = false
    private(set) var browser = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ChromeLink.browser)

    @ObservationIgnored private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "ChromeLink")

    var hasBrowser: Bool { browser != nil }

    func start() async {
        do {
            try await link.start()
        } catch {
            logger.error("Could not open the link to Chrome: \(String(describing: error), privacy: .public)")
        }
        register()
    }

    func refresh() async {
        browser = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ChromeLink.browser)
        isConnected = await link.isConnected
    }

    func add() {
        register()
        isAsked = true
        open(Self.store)
    }

    func open(_ url: URL) {
        guard let browser else { return }
        NSWorkspace.shared.open([url], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
    }

    private func register() {
        guard let executable = Bundle.main.executableURL else { return }
        do {
            try ChromeHost.register(executable: executable, in: URL.applicationSupportDirectory.appendingPathComponent("Google/Chrome"))
        } catch {
            logger.error("Could not register with Chrome: \(String(describing: error), privacy: .public)")
        }
    }
}
