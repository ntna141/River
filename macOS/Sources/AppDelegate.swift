import AppKit
import OSLog
import RiverCore
import RiverHelperKit
import RiverMacKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let river = Result { try River() }
    let progress = CatchProgress()
    let settings = SettingsRequest()
    let shortcuts = ShortcutStore()
    let helper = HelperBridge()
    weak var mainWindow: NSWindow?
    var openMainWindow: (@MainActor () -> Void)?

    private var catcher: Catcher?
    private var idleCleanup: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Appearance.onApply = { [weak self] appearance in
            self?.helper.setAppearance(appearance)
        }
        Appearance.applySaved()

        shortcuts.onOpenChange = { [weak self] hotKey in
            self?.helper.setOpenHotKey(hotKey)
        }
        shortcuts.onRecordingChange = { [weak self] paused in
            self?.helper.setShortcutPaused(paused)
        }

        helper.start { [weak self] event in
            self?.handle(event)
        }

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
        let catcher = Catcher(library: river.library, pages: pages, chrome: chrome, progress: progress, helper: helper)
        Task {
            await river.startSync()
            if river.sync == .active {
                NSApp.registerForRemoteNotifications()
            }
        }
        Task {
            await river.prepareModel()
        }
        Task {
            await pages.forgetDeleted()
        }
        catcher.needsSetup = { [weak self] in
            UserDefaults.standard.set(CatchStage.capture.rawValue, forKey: PreferenceKey.catchOnboarding)
            self?.showWindow()
        }
        self.catcher = catcher
    }

    func applicationWillTerminate(_ notification: Notification) {
        helper.stop()
    }

    func registerMainWindow(_ window: NSWindow) {
        mainWindow = window
    }

    func showWindow() {
        if NSApp.isHidden {
            NSApp.unhide(nil)
        }
        if let window = mainWindow {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else {
            NSApp.activate()
            openMainWindow?()
        }
    }

    func toggleWindow() {
        catcher?.interruptShortcut()
        if let window = mainWindow, window.isVisible, NSApp.isActive, window.isOnActiveSpace {
            if window.styleMask.contains(.fullScreen) {
                NSApp.deactivate()
            } else {
                NSApp.hide(nil)
            }
            return
        }
        showWindow()
    }

    func openSettings() {
        settings.open()
        showWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func applicationDidResignActive(_ notification: Notification) {
        idleCleanup?.cancel()
        idleCleanup = Task {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled, !NSApp.isActive else { return }
            EditorPool.shared.clear()
            if case .success(let river) = river {
                river.library.releaseMemory()
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        idleCleanup?.cancel()
        idleCleanup = nil
        if NSApp.windows.contains(where: \.isVisible) {
            EditorPool.shared.prepareDeferred()
        }
    }

    func applicationDidHide(_ notification: Notification) {
        idleCleanup?.cancel()
        idleCleanup = nil
        ImageCache.clear()
        EditorPool.shared.clear()
        if case .success(let river) = river {
            river.library.releaseMemory()
        }
    }

    func applicationDidUnhide(_ notification: Notification) {
        if NSApp.windows.contains(where: \.isVisible) {
            EditorPool.shared.prepareDeferred()
        }
    }

    private func handle(_ event: HelperEvent) {
        switch event {
        case .toggleRiver:
            toggleWindow()
        case .openRiver:
            showWindow()
        case .catchWindow:
            catcher?.catchNow()
        case .openSettings:
            openSettings()
        case .quitRiver:
            NSApp.terminate(nil)
        }
    }
}
