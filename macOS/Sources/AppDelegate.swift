import AppKit
import OSLog
import RiverCore
import RiverHelperKit
import RiverKit
import RiverMacKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let river = Result { try River() }
    let progress = CatchProgress()
    let settings = SettingsRequest()
    let openItem = OpenItemRequest()
    let shortcuts = ShortcutStore()
    let helper = HelperBridge()
    weak var mainWindow: NSWindow?
    var openMainWindow: (@MainActor () -> Void)?

    private var catcher: Catcher?
    private var notchService: NotchService?
    private var idleCleanup: Task<Void, Never>?
    private var isOnboardingOpen = CatchStage.saved.isOpen

    func applicationDidFinishLaunching(_ notification: Notification) {
        Appearance.onApply = { [weak self] appearance in
            self?.helper.setAppearance(appearance)
        }
        Appearance.applySaved()

        shortcuts.onOpenChange = { [weak self] hotKey in
            self?.helper.setOpenHotKey(hotKey)
        }
        shortcuts.onNewNoteChange = { [weak self] hotKey in
            self?.helper.setNewNoteHotKey(hotKey)
        }
        shortcuts.onRecordingChange = { [weak self] paused in
            self?.helper.setShortcutPaused(paused)
        }

        if !isOnboardingOpen {
            helper.start { [weak self] event in
                self?.handle(event)
            }
        }

        guard case .success(let river) = river else { return }
        notchService = NotchService(river: river, helper: helper)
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
            self?.setOnboardingOpen(true)
            self?.showWindow()
        }
        self.catcher = catcher
    }

    func setOnboardingOpen(_ open: Bool) {
        isOnboardingOpen = open
        if open {
            helper.stop()
        } else {
            helper.start { [weak self] event in
                self?.handle(event)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        notchService?.stop()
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
        guard !isOnboardingOpen else {
            showWindow()
            return
        }
        settings.open()
        showWindow()
    }

    func openInApp(_ id: Item.ID) {
        guard !isOnboardingOpen else {
            showWindow()
            return
        }
        openItem.open(id)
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
        helper.dismissNotch()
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
        case .interruptCatch:
            catcher?.interruptShortcut()
        case .openRiver:
            showWindow()
        case .openItem(let id):
            openInApp(Item.ID(rawValue: id))
        case .openSearch(let query):
            if !isOnboardingOpen {
                openItem.search(query)
            }
            showWindow()
        case .catchWindow:
            catcher?.catchNow()
        case .openSettings:
            openSettings()
        case .quitRiver:
            NSApp.terminate(nil)
        case .notchSearch(let requestID, let query, let limit):
            notchService?.search(requestID: requestID, query: query, limit: limit)
        case .notchThumbnail(let requestID, let fileID, let maxSide):
            notchService?.thumbnail(requestID: requestID, fileID: fileID, maxSide: maxSide)
        case .notchCreateNote(let requestID, let text):
            notchService?.createNote(requestID: requestID, text: text)
        case .notchLoadItem(let requestID, let itemID):
            notchService?.loadItem(requestID: requestID, itemID: itemID)
        case .notchSaveNote(let requestID, let itemID, let text, let version):
            notchService?.saveNote(requestID: requestID, itemID: itemID, text: text, version: version)
        case .notchTogglePin(let itemID):
            notchService?.togglePin(itemID: itemID)
        case .notchMovePin(let itemID, let afterID, let beforeID):
            notchService?.movePin(itemID: itemID, afterID: afterID, beforeID: beforeID)
        case .notchToggleTag(let itemID, let tag, let add):
            notchService?.toggleTag(itemID: itemID, tag: tag, add: add)
        case .notchDeleteItem(let itemID):
            notchService?.deleteItem(itemID: itemID)
        case .notchCopyText(let itemID):
            notchService?.copyText(itemID: itemID)
        case .notchCopyImage(let fileID):
            notchService?.copyImage(fileID: fileID)
        case .retryModel:
            notchService?.retryModel()
        }
    }
}
