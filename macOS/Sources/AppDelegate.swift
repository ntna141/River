import AppKit
import Darwin
import RiverDesign
import RiverEditor
import RiverHelperLink
import RiverImages
import RiverLibrary
import RiverMacCapture
import RiverUI
import RiverWeb

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let river: Result<River, any Error>
    lazy var imports = (try? river.get()).map { ImportQueue(library: $0.library) }
    let progress = CatchProgress()
    let settings = SettingsRequest()
    let request = LibraryRequest()
    let shortcuts = ShortcutStore()
    let helper: HelperBridge
    let chrome = ChromeExtension()
    let front = FrontApp()
    let commandLine = CommandLineTool()
    let trial = CatchTrial()
    let practice = PracticeCaptures()
    private(set) lazy var tour = CaptureTour(practice: practice)
    let updates = Updater()
    weak var mainWindow: NSWindow?
    var openMainWindow: (@MainActor () -> Void)?

    private var catcher: Catcher?
    private var chords: CatchShortcut?
    private var notchService: NotchService?
    private var idleCleanup: Task<Void, Never>?
    private var onboarding = CatchStage.saved

    private var isOnboardingOpen: Bool { onboarding.isOpen }
    private var selectsInRiver: Bool { tour.step == .capture }

    init(river: Result<River, any Error>, helper: HelperBridge) {
        self.river = river
        self.helper = helper
    }

    override convenience init() {
        self.init(river: Result { try River() }, helper: HelperBridge())
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Appearance.onApply = { [weak self] appearance in
            self?.helper.setAppearance(appearance)
        }
        Appearance.applySaved()

        let chords = CatchShortcut { [weak self] action, inRiver in
            self?.pressed(action, inRiver: inRiver)
        }
        chords.watch(shortcuts.hotKeys)
        self.chords = chords
        shortcuts.onChange = { [weak self] action, hotKey in
            guard let self else { return }
            self.helper.setHotKey(action, hotKey)
            self.chords?.watch(self.shortcuts.hotKeys)
        }
        shortcuts.onRecordingChange = { [weak self] paused in
            self?.helper.setShortcutPaused(paused)
        }

        if !CatchStage.saved.isSetup {
            helper.start { [weak self] event in
                self?.handle(event)
            }
        }
        front.watch()
        Task {
            await chrome.start()
        }

        guard case .success(let river) = river else { return }
        notchService = NotchService(river: river, helper: helper, imports: imports)
        commandLine.start(river.library)
        let pages = CaughtPages(
            directory: URL.applicationSupportDirectory.appendingPathComponent("River/caught"), library: river.library
        )
        let catcher = Catcher(library: river.library, pages: pages, chrome: chrome.link, progress: progress, helper: helper)
        Task {
            await river.syncNow()
            if river.sync != .off {
                NSApp.registerForRemoteNotifications()
            }
        }
        prepareSearch(at: .saved)
        Task {
            await imports?.resume()
        }
        Task(priority: .utility) {
            await AppIcons.share(with: river.library)
        }
        Task {
            await pages.forgetDeleted()
        }
        Task(priority: .background) {
            await river.cleanUpDaily()
        }
        catcher.needsSetup = { [weak self] in
            UserDefaults.standard.set(CatchStage.capture.rawValue, forKey: PreferenceKey.catchOnboarding)
            self?.setOnboarding(.capture)
            self?.showWindow()
        }
        catcher.onOutcome = { [weak self] outcome, target in
            guard let self, self.isOnboardingOpen else { return }
            if self.onboarding == .page, self.trial.caught == nil, case .caught(let id) = outcome {
                self.practice.add(id)
            }
            self.trial.tried(outcome, on: target)
            guard case .caught(let id) = outcome else { return }
            Task {
                self.trial.saved(as: try? await river.library.item(id).kind)
            }
        }
        catcher.onSelecting = tour.selecting
        catcher.onSelected = tour.selected
        catcher.onRead = tour.read
        self.catcher = catcher
    }

    private func prepareSearch(at stage: CatchStage) {
        guard stage.preparesSearch, case .success(let river) = river, river.model == .idle else { return }
        Task {
            await river.prepareModel()
        }
    }

    func setOnboarding(_ stage: CatchStage) {
        onboarding = stage
        prepareSearch(at: stage)
        tour.setOn(stage == .tour)
        if stage == .finished, case .success(let river) = river {
            Task {
                await practice.delete(from: river.library)
            }
        }
        if stage.isSetup {
            helper.stop()
        } else {
            helper.start { [weak self] event in
                self?.handle(event)
            }
        }
    }

    func tip(at stage: CatchStage) -> HelperTip? {
        switch (front.app, stage) {
        case (.chrome, .page): trial.caught == nil ? .capture : nil
        case (.chrome, .tour): tour.selectTip
        case (.river, .tour): tour.tip
        default: nil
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
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            openMainWindow?()
        }
    }

    func toggleWindow() {
        chords?.interrupt()
        guard !isOnboardingOpen else {
            showWindow()
            return
        }
        if let window = mainWindow, window.isVisible, NSApp.isActive, window.isOnActiveSpace {
            NSApp.hide(nil)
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
        request.ask(.open(id))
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
            MarkdownEditor.releaseMemory()
            if case .success(let river) = river {
                river.library.releaseMemory()
            }
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        idleCleanup?.cancel()
        idleCleanup = nil
        helper.dismissNotch()
        if NSApp.windows.contains(where: \.isVisible) {
            MarkdownEditor.warmUp()
        }
    }

    func applicationDidHide(_ notification: Notification) {
        idleCleanup?.cancel()
        idleCleanup = nil
        ImageCache.clear()
        MarkdownEditor.releaseMemory()
        if case .success(let river) = river {
            river.library.releaseMemory()
        }
        malloc_zone_pressure_relief(nil, 0)
    }

    func applicationDidUnhide(_ notification: Notification) {
        if NSApp.windows.contains(where: \.isVisible) {
            MarkdownEditor.warmUp()
        }
    }

    func ignoresInRiver(_ action: ShortcutAction) -> Bool {
        action == .capture || action == .region && !selectsInRiver
    }

    private func pressed(_ action: ShortcutAction, inRiver: Bool) {
        guard !shortcuts.isRecording else { return }
        if inRiver, ignoresInRiver(action) { return }
        switch action {
        case .capture: catcher?.catchNow()
        case .region: catcher?.catchRegion(inRiver: selectsInRiver)
        case .notch: pressed(action, inLibrary: .reopenLast)
        case .search: pressed(action, inLibrary: .startSearch)
        case .note: pressed(action, inLibrary: .newNote)
        }
    }

    private func pressed(_ action: ShortcutAction, inLibrary libraryAction: LibraryRequest.Action) {
        if isLibraryInFront {
            request.ask(libraryAction)
            showWindow()
        } else {
            helper.press(action)
        }
    }

    func wrote(_ note: Item.ID) {
        if onboarding == .note, !trial.isNoteWritten {
            practice.add(note)
        }
        trial.wrote()
    }

    func importFiles() {
        request.ask(.importFiles)
        showWindow()
    }

    private var isLibraryInFront: Bool {
        guard NSApp.isActive, !isOnboardingOpen, case .success = river, let mainWindow else { return false }
        return mainWindow.isVisible && !mainWindow.isMiniaturized && mainWindow.isOnActiveSpace
    }

    private func handle(_ event: HelperEvent) {
        switch event {
        case .press(let action):
            chords?.interrupt()
            pressed(action, inRiver: false)
        case .toggleRiver:
            toggleWindow()
        case .interruptCatch:
            chords?.interrupt()
        case .openRiver:
            showWindow()
        case .openItem(let id):
            openInApp(Item.ID(rawValue: id))
        case .openSearch(let query, let tag, let origin):
            if !isOnboardingOpen {
                request.ask(.search(query, LibraryModel.Filter(tag: tag, origin: origin)))
            }
            showWindow()
        case .catchWindow:
            catcher?.catchNow()
        case .catchRegion:
            catcher?.catchRegion(inRiver: selectsInRiver)
        case .regionSelected(let requestID, let rect):
            helper.handleRegionSelected(requestID: requestID, rect: rect)
        case .openSettings:
            openSettings()
        case .quitRiver:
            NSApp.terminate(nil)
        case .notchOpened(let note):
            trial.opened(note: note)
        case .notchResumed:
            trial.resumed()
        case .notchSearch(let requestID, let query, let tag, let origin, let limit):
            trial.searched(query)
            notchService?.search(requestID: requestID, query: query, tag: tag, origin: origin, limit: limit)
        case .notchThumbnail(let requestID, let fileID, let maxSide):
            notchService?.thumbnail(requestID: requestID, fileID: fileID, maxSide: maxSide)
        case .notchNote(let requestID, let request):
            if let notchService {
                notchService.note(requestID: requestID, request, created: wrote)
            } else {
                helper.sendNotchNoteReply(requestID: requestID, .failed)
            }
        case .notchChange(let requestID, let change):
            if let notchService {
                notchService.change(requestID: requestID, change)
            } else {
                helper.sendNotchChanged(requestID: requestID, succeeded: false)
            }
        case .notchImport(let requestID, let paths, let tags):
            if let notchService {
                notchService.importFiles(requestID: requestID, paths: paths, tags: tags)
            } else {
                helper.sendNotchImported(requestID: requestID, HelperImport(saved: 0, duplicates: 0, failure: "River is not ready"))
            }
        case .retryModel:
            notchService?.retryModel()
        case .tipBack:
            tour.back()
        case .tipNext:
            tour.next()
        }
    }
}
