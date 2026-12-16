import AppKit
import OSLog
import RiverCore
import RiverKit
import SwiftUI

@MainActor
final class NotchPanelController: NSObject {
    private let bridge: NotchBridge
    private let state: NotchState
    private let isPinned: Bool
    private let isHidden: Bool
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "RiverHelper", category: "Notch")
    private var panel: NotchWindow?
    private var globalClickMonitor: Any?
    private var hideTask: Task<Void, Never>?
    private var presentTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private var notePrepareTask: Task<Void, Never>?
    private var isOpening = false
    private var isClosing = false
    private var left = Left.search

    private enum Left {
        case search
        case note(NotchNoteSession)
        case screenshot(LibraryEntry, tags: [String])
    }

    init(bridge: NotchBridge, isPinned: Bool = false, isHidden: Bool = false) {
        self.bridge = bridge
        self.isPinned = isPinned
        self.isHidden = isHidden
        let screen = Self.activeScreen()
        self.state = NotchState(geometry: NotchGeometry.forScreen(screen))
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screensDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidResignActive),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(workspaceDidChangeSpace),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(workspaceDidActivateApp),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        if !isHidden {
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = self.ensurePanel(geometry: self.state.geometry)
                EditorPool.shared.prepareDeferred()
            }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func toggleSearch() {
        bridge.interruptCatch()
        if state.isExpanded && !isClosing {
            if state.mode.isSearch {
                dismiss("search shortcut")
            } else {
                switchToSearch()
            }
            return
        }
        openSearch(on: Self.activeScreen())
    }

    func toggleNewNote() {
        bridge.interruptCatch()
        if (state.isExpanded || isOpening) && !isClosing {
            if state.mode.isNewNote || (!state.isExpanded && notePrepareTask != nil) {
                dismiss("new note shortcut")
            } else {
                startNewNote(openedDirectly: false)
            }
            return
        }
        openNewNote(on: Self.activeScreen())
    }

    func toggleLast() {
        bridge.interruptCatch()
        if state.isExpanded && !isClosing {
            dismiss("notch shortcut")
            return
        }
        openLast()
    }

    func openLast() {
        let screen = Self.activeScreen()
        switch left {
        case .search:
            openSearch(on: screen)
        case .screenshot(let entry, let tags):
            notePrepareTask?.cancel()
            notePrepareTask = nil
            bridge.interruptCatch()
            prepareToShow(on: screen)
            let session = NotchScreenshotSession(bridge: bridge, entry: entry)
            session.tags = tags
            state.mode = .screenshot(session)
            presentPanel()
        case .note(let last):
            notePrepareTask?.cancel()
            notePrepareTask = Task { [weak self] in
                await last.draft.flush()
                guard let self, !Task.isCancelled, !self.state.isExpanded, !self.isOpening else { return }
                self.resume(last, on: screen)
            }
        }
    }

    func openSearch(on screen: NSScreen? = nil) {
        notePrepareTask?.cancel()
        notePrepareTask = nil
        bridge.interruptCatch()
        let targetScreen = screen ?? Self.activeScreen()
        prepareToShow(on: targetScreen)
        state.mode = .search
        bridge.opened(note: false)
        bridge.runSearch()
        presentPanel()
        state.searchFocusToken += 1
    }

    func openNewNote(on screen: NSScreen? = nil) {
        notePrepareTask?.cancel()
        bridge.interruptCatch()
        let targetScreen = screen ?? Self.activeScreen()
        prepareToShow(on: targetScreen)
        bridge.opened(note: true)
        notePrepareTask = Task { [weak self] in
            guard let self else { return }
            let webView = await self.prepareNoteWebView(title: "", text: "", pictures: [:], focusesTitle: true)
            guard !Task.isCancelled, !self.isClosing else {
                if let webView { EditorPool.shared.recycle(webView) }
                return
            }
            self.notePrepareTask = nil
            self.state.mode = .note(NotchNoteSession(bridge: self.bridge, openedDirectly: true, prepared: webView))
            self.presentPanel()
        }
    }

    func open(_ entry: LibraryEntry, on screen: NSScreen? = nil) {
        notePrepareTask?.cancel()
        bridge.interruptCatch()
        prepareToShow(on: screen ?? Self.activeScreen())
        if entry.kind == .screen {
            notePrepareTask = nil
            state.mode = .screenshot(NotchScreenshotSession(bridge: bridge, entry: entry))
            presentPanel()
            return
        }
        notePrepareTask = Task { [weak self] in
            guard let self else { return }
            let draft = NotchDraft(bridge: self.bridge, entry: entry)
            let webView = await self.prepareExistingNote(draft: draft, focusesTitle: false)
            guard !Task.isCancelled, !self.isClosing else {
                if let webView { EditorPool.shared.recycle(webView) }
                return
            }
            self.notePrepareTask = nil
            self.state.mode = .note(NotchNoteSession(bridge: self.bridge, entry: entry, draft: draft, prepared: webView))
            self.presentPanel()
        }
    }

    #if DEBUG
    func startTagging() {
        if case .note(let session) = state.mode {
            session.isAddingTag = true
        }
    }
    #endif

    func dismiss(_ reason: String) {
        guard !isPinned, panel != nil, (state.isExpanded || isOpening), !isClosing else { return }
        logger.info("Notch dismissed: \(reason, privacy: .public)")
        isClosing = true
        isOpening = false
        notePrepareTask?.cancel()
        notePrepareTask = nil
        hideTask?.cancel()
        presentTask?.cancel()
        presentTask = nil
        stopGlobalClickMonitor()
        left = switch state.mode {
        case .search: .search
        case .note(let session): .note(session)
        case .screenshot(let session): .screenshot(session.entry, tags: session.tags)
        }

        let activeNote: NotchNoteSession? = if case .note(let session) = state.mode { session } else { nil }
        let activeScreenshot: NotchScreenshotSession? = if case .screenshot(let session) = state.mode { session } else { nil }
        hideTask = Task { [weak self] in
            if let activeNote {
                activeNote.place = await activeNote.controller.place()
                await activeNote.draft.flush()
            } else if let activeScreenshot {
                await activeScreenshot.draft.flush()
            }
            guard let self, !Task.isCancelled else { return }
            self.state.isExpanded = false
            self.bridge.isVisible = false
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            self.panel?.orderOut(nil)
            self.state.mode = .search
            self.state.returnEntry = nil
            self.isClosing = false
            self.scheduleIdleCleanup()
        }
    }

    private func prepareToShow(on screen: NSScreen) {
        hideTask?.cancel()
        hideTask = nil
        presentTask?.cancel()
        presentTask = nil
        cleanupTask?.cancel()
        cleanupTask = nil
        isClosing = false
        isOpening = true
        bridge.isVisible = true

        let geometry = NotchGeometry.forScreen(screen)
        state.geometry = geometry
        let panel = ensurePanel(geometry: geometry)
        panel.setFrame(geometry.panelRect, display: true)
    }

    private func presentPanel() {
        guard let panel else { return }
        EditorPool.shared.prepareDeferred()
        if isPinned {
            panel.orderFrontRegardless()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            panel.orderFrontRegardless()
            panel.makeKeyAndOrderFront(nil)
            startGlobalClickMonitor()
        }
        presentTask?.cancel()
        presentTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard let self, !Task.isCancelled, !self.isClosing else { return }
            self.state.isExpanded = true
            if !self.isPinned {
                self.panel?.makeKeyAndOrderFront(nil)
            }
            if self.state.mode.isSearch {
                self.state.searchFocusToken += 1
            }
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled, !self.isClosing, self.state.isExpanded else { return }
            if !self.isPinned {
                self.panel?.makeKeyAndOrderFront(nil)
            }
            if self.state.mode.isSearch {
                self.state.searchFocusToken += 1
            }
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, !self.isClosing else { return }
            self.isOpening = false
        }
    }

    private func ensurePanel(geometry: NotchGeometry) -> NotchWindow {
        if let panel {
            return panel
        }
        let panel = NotchWindow(
            contentRect: geometry.panelRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.allowsKey = !isPinned
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = isHidden
            ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
            : NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let root = NotchRootView(
            bridge: bridge,
            state: state,
            onStartNewNote: { [weak self] in
                self?.startNewNote(openedDirectly: false)
            },
            onOpenEntry: { [weak self] entry in
                self?.openEntry(entry)
            },
            onBackToSearch: { [weak self] in
                self?.switchToSearch()
            },
            onOpenInRiver: { [weak self] in
                self?.openInRiver()
            },
            onDismiss: { [weak self] in
                self?.dismiss("escape or click beside the sheet")
            }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: geometry.panelRect.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        self.panel = panel
        return panel
    }

    private func resume(_ last: NotchNoteSession, on screen: NSScreen) {
        notePrepareTask?.cancel()
        bridge.interruptCatch()
        prepareToShow(on: screen)
        if let entry = last.draft.entry, !last.draft.isGone {
            let savedTags = last.tags
            let savedPlace = last.place
            notePrepareTask = Task { [weak self] in
                guard let self else { return }
                let draft = NotchDraft(bridge: self.bridge, entry: entry)
                let webView = await self.prepareExistingNote(draft: draft, focusesTitle: false)
                guard !Task.isCancelled, !self.isClosing else {
                    if let webView { EditorPool.shared.recycle(webView) }
                    return
                }
                self.notePrepareTask = nil
                let session = NotchNoteSession(
                    bridge: self.bridge, entry: entry, draft: draft, openedDirectly: true, prepared: webView
                )
                session.tags = savedTags
                session.place = savedPlace
                self.state.mode = .note(session)
                self.presentPanel()
            }
        } else {
            bridge.opened(note: true)
            notePrepareTask = Task { [weak self] in
                guard let self else { return }
                let webView = await self.prepareNoteWebView(title: "", text: "", pictures: [:], focusesTitle: true)
                guard !Task.isCancelled, !self.isClosing else {
                    if let webView { EditorPool.shared.recycle(webView) }
                    return
                }
                self.notePrepareTask = nil
                self.state.mode = .note(NotchNoteSession(bridge: self.bridge, openedDirectly: true, prepared: webView))
                self.presentPanel()
            }
        }
    }

    private func startNewNote(openedDirectly: Bool) {
        notePrepareTask?.cancel()
        let activeDraft = activeDraft()
        notePrepareTask = Task { [weak self] in
            if let activeDraft {
                await activeDraft.flush()
            }
            guard let self, !Task.isCancelled, self.state.isExpanded, !self.isClosing else { return }
            let webView = await self.prepareNoteWebView(title: "", text: "", pictures: [:], focusesTitle: true)
            guard !Task.isCancelled, self.state.isExpanded, !self.isClosing else {
                if let webView { EditorPool.shared.recycle(webView) }
                return
            }
            self.notePrepareTask = nil
            self.state.returnEntry = nil
            self.state.mode = .note(NotchNoteSession(bridge: self.bridge, openedDirectly: openedDirectly, prepared: webView))
            self.bridge.opened(note: true)
        }
    }

    private func openEntry(_ entry: LibraryEntry) {
        notePrepareTask?.cancel()
        if entry.kind == .screen {
            notePrepareTask = nil
            state.mode = .screenshot(NotchScreenshotSession(bridge: bridge, entry: entry))
            return
        }
        notePrepareTask = Task { [weak self] in
            guard let self else { return }
            let draft = NotchDraft(bridge: self.bridge, entry: entry)
            let webView = await self.prepareExistingNote(draft: draft, focusesTitle: false)
            guard !Task.isCancelled, self.state.isExpanded, !self.isClosing else {
                if let webView { EditorPool.shared.recycle(webView) }
                return
            }
            self.notePrepareTask = nil
            self.state.mode = .note(NotchNoteSession(bridge: self.bridge, entry: entry, draft: draft, prepared: webView))
        }
    }

    private func prepareExistingNote(draft: NotchDraft, focusesTitle: Bool) async -> EditorWebView? {
        let webView = EditorPool.shared.take()
        state.stage.stage(webView)
        let draftTask = Task { @MainActor in
            await draft.loadExisting()
        }
        await withTaskCancellationHandler {
            await webView.waitUntilReady()
            await draftTask.value
        } onCancel: {
            draftTask.cancel()
        }
        guard !Task.isCancelled else {
            state.stage.discard(webView)
            return nil
        }
        if draft.isGone {
            state.stage.discard(webView)
            return nil
        }
        await webView.load(
            pictures: draft.pictures, title: draft.title, text: draft.body,
            bottomInset: NotchNoteContent.bottomInset,
            loadThumbnail: { [weak bridge] file, maxSide in
                guard let data = await bridge?.fetchThumbnailData(file: file, maxSide: maxSide) else { return nil }
                return (data, "image/png")
            }
        )
        guard !Task.isCancelled else {
            state.stage.discard(webView)
            return nil
        }
        state.stage.release(webView)
        webView.focusesTitle = focusesTitle
        return webView
    }

    private func prepareNoteWebView(
        title: String, text: String, pictures: [String: EditorPicture], focusesTitle: Bool
    ) async -> EditorWebView? {
        let webView = EditorPool.shared.take()
        state.stage.stage(webView)
        await webView.waitUntilReady()
        guard !Task.isCancelled else {
            state.stage.discard(webView)
            return nil
        }
        await webView.load(
            pictures: pictures, title: title, text: text,
            bottomInset: NotchNoteContent.bottomInset,
            loadThumbnail: { [weak bridge] file, maxSide in
                guard let data = await bridge?.fetchThumbnailData(file: file, maxSide: maxSide) else { return nil }
                return (data, "image/png")
            }
        )
        guard !Task.isCancelled else {
            state.stage.discard(webView)
            return nil
        }
        state.stage.release(webView)
        webView.focusesTitle = focusesTitle
        return webView
    }

    private func switchToSearch() {
        notePrepareTask?.cancel()
        notePrepareTask = nil
        let activeDraft = activeDraft()
        Task { [weak self] in
            if let activeDraft {
                await activeDraft.flush()
            }
            guard let self, self.state.isExpanded, !self.isClosing else { return }
            self.state.mode = .search
            self.bridge.opened(note: false)
            self.bridge.runSearch()
            self.state.searchFocusToken += 1
        }
    }

    private func activeDraft() -> NotchDraft? {
        switch state.mode {
        case .search: nil
        case .note(let session): session.draft
        case .screenshot(let session): session.draft
        }
    }

    private func openInRiver() {
        switch state.mode {
        case .search:
            dismiss("open in River")
            bridge.openInApp(nil)
        case .note(let session):
            Task { [weak self] in
                await session.draft.flush()
                let id = session.draft.itemID
                guard let self else { return }
                self.dismiss("open in River")
                self.bridge.openInApp(id)
            }
        case .screenshot(let session):
            Task { [weak self] in
                await session.draft.flush()
                guard let self else { return }
                let id = session.entry.id
                self.dismiss("open in River")
                self.bridge.openInApp(id)
            }
        }
    }

    private func startGlobalClickMonitor() {
        stopGlobalClickMonitor()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, !panel.frame.contains(NSEvent.mouseLocation) else { return }
                self.dismiss("click in another app")
            }
        }
    }

    private func stopGlobalClickMonitor() {
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
    }

    private func scheduleIdleCleanup() {
        cleanupTask?.cancel()
        cleanupTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled, let self, !self.state.isExpanded else { return }
            ImageCache.clear()
        }
    }

    @objc private func appDidResignActive() {
        guard state.isExpanded, !isClosing else { return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if front == Self.parentBundleID {
            dismiss("River came to the front")
            return
        }
        guard !isOpening else { return }
        if front != Bundle.main.bundleIdentifier {
            dismiss("lost focus to \(front ?? "another app")")
            return
        }
        if let panel, panel.frame.contains(NSEvent.mouseLocation) {
            return
        }
        dismiss("lost focus with the pointer outside")
    }

    @objc private func workspaceDidChangeSpace() {
        if state.isExpanded || isOpening {
            dismiss("space changed")
        }
    }

    @objc private func workspaceDidActivateApp(_ notification: Notification) {
        guard state.isExpanded || isOpening, !isClosing else { return }
        let activated = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
        guard activated != Bundle.main.bundleIdentifier else { return }
        if activated == Self.parentBundleID || !isOpening {
            dismiss("\(activated ?? "another app") activated")
        }
    }

    @objc private func screensDidChange() {
        if state.isExpanded || isOpening {
            dismiss("display settings changed")
        }
    }

    private static var parentBundleID: String? {
        guard let helperID = Bundle.main.bundleIdentifier, helperID.hasSuffix(".helper") else { return nil }
        return String(helperID.dropLast(".helper".count))
    }

    private static func activeScreen() -> NSScreen {
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(pointer) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
            ?? NSScreen()
    }
}

private final class NotchWindow: NSPanel {
    var allowsKey = true

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { allowsKey }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
