import AppKit
import OSLog
import RiverEditor
import RiverImages
import RiverLibrary
import RiverUI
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
    private var saving: Task<Void, Never>?
    private var filePicker: NSOpenPanel?
    private var left = Left.search

    private enum Left {
        case search
        case note(NotchNoteSession)
        case capture(LibraryEntry)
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
                MarkdownEditor.warmUp()
            }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func toggleSearch() {
        press(.search, open: openSearch, replace: switchToSearch)
    }

    func toggleNewNote() {
        press(.newNote, open: openNewNote, replace: startNewNote)
    }

    func toggleLast() {
        press(.last, open: openLast, replace: {})
    }

    private func press(
        _ shortcut: NotchWindowState<NotchMode>.Shortcut, open: () -> Void, replace: () -> Void
    ) {
        bridge.interruptCatch()
        switch state.window.answer(to: shortcut) {
        case .open: open()
        case .replace: replace()
        case .dismiss: dismiss("\(shortcut) shortcut")
        }
    }

    func openLast() {
        guard !state.window.isActive else { return }
        bridge.resumed()
        switch left {
        case .search:
            openSearch()
        case .capture(let entry):
            open()
            state.window.load { [weak self] in
                await self?.saving?.value
                guard let self, !Task.isCancelled else { return }
                await showCapture(entry)
            }
        case .note(let last):
            open()
            state.window.load { [weak self] in
                await self?.saving?.value
                await last.note.draft.flush()
                guard let self, !Task.isCancelled else { return }
                if let entry = last.note.entry, !last.note.draft.isGone {
                    await showNote(entry, resuming: last)
                } else {
                    await showNewNote(openedDirectly: true)
                }
            }
        }
    }

    func openSearch() {
        open()
        showSearch()
    }

    func openNewNote() {
        open()
        state.window.load { [weak self] in
            await self?.showNewNote(openedDirectly: true)
        }
    }

    func open(_ entry: LibraryEntry) {
        open()
        openEntry(entry)
    }

    #if DEBUG
    func startTagging() {
        if case .note(let session) = state.mode {
            session.editing.isAddingTag = true
        }
    }

    func startReading() {
        Task {
            while !state.mode.isCapture {
                try? await Task.sleep(for: .milliseconds(20))
            }
            if case .capture(let session) = state.mode {
                session.showsText = true
            }
        }
    }

    func delete(_ entry: LibraryEntry) {
        ItemActions(store: bridge, toast: state.toast).delete([entry.id]) {}
    }
    #endif

    func dismiss(_ reason: String) {
        guard !isPinned, state.window.isActive else { return }
        logger.info("Notch dismissed: \(reason, privacy: .public)")
        if state.window.isShowing {
            left = switch state.mode {
            case .search: .search
            case .note(let session): .note(session)
            case .capture(let session): .capture(session.entry)
            }
        }
        state.window.startClosing()
        stopGlobalClickMonitor()
        let mode = state.mode
        let saving = Task {
            if case .note(let session) = mode {
                session.place = await session.editing.controller.place()
            }
            await mode.note?.close()
        }
        self.saving = saving
        state.window.move { [weak self] in
            await saving.value
            guard let self, !Task.isCancelled else { return }
            state.window.collapse()
            bridge.isVisible = false
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            panel?.orderOut(nil)
            state.window.hide()
            bridge.search.forgetTrail()
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled else { return }
            ImageCache.clear()
        }
    }

    private func open() {
        bridge.interruptCatch()
        state.window.open()
        bridge.isVisible = true
        let geometry = NotchGeometry.forScreen(Self.activeScreen())
        state.geometry = geometry
        ensurePanel(geometry: geometry).setFrame(geometry.panelRect, display: true)
    }

    private func show(_ mode: NotchMode) {
        let isAppearing = state.window.isPreparing
        let leaving = state.mode.note
        mode.shared?.shareSheet.willSave = { [weak self] in self?.dismiss("export") }
        state.window.show(mode)
        if state.window.isActive {
            mode.note?.open()
        }
        if let leaving {
            Task { await leaving.close() }
        }
        if isAppearing {
            presentPanel()
        }
    }

    private func presentPanel() {
        MarkdownEditor.warmUp()
        if isPinned {
            panel?.orderFrontRegardless()
        } else {
            NSApp.activate(ignoringOtherApps: true)
            panel?.orderFrontRegardless()
            focusPanel()
            startGlobalClickMonitor()
        }
        state.window.move { [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            guard let self, !Task.isCancelled else { return }
            state.window.expand()
            focusPanel()
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            focusPanel()
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            state.window.settle()
        }
    }

    private func focusPanel() {
        if !isPinned {
            panel?.makeKeyAndOrderFront(nil)
        }
        if state.mode.isSearch {
            state.searchFocusToken += 1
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
                self?.startNewNote()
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
            onImport: { [weak self] in
                self?.importFiles()
            },
            onDismiss: { [weak self] in
                self?.dismiss("escape or click beside the sheet")
            }
        )
        let hosting = NSHostingView(rootView: root.environment(\.isFloatingSolid, true))
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: geometry.panelRect.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        self.panel = panel
        return panel
    }

    private func startNewNote() {
        let tag = state.mode.isSearch ? bridge.search.request.tag : nil
        state.window.load { [weak self] in
            await self?.showNewNote(openedDirectly: false, tag: tag)
        }
    }

    private func showNewNote(openedDirectly: Bool, tag: String? = nil) async {
        await state.mode.note?.draft.flush()
        guard !Task.isCancelled else { return }
        let editor = await prepareNewNote()
        guard !Task.isCancelled else {
            editor?.discard()
            return
        }
        let note = OpenNote(store: bridge.notes, initialTags: tag.map { [$0] } ?? [])
        show(.note(NotchNoteSession(
            note: note, isNew: true, openedDirectly: openedDirectly, prepared: editor, toast: state.toast
        )))
        bridge.opened(note: true)
    }

    private func openEntry(_ entry: LibraryEntry) {
        state.window.load { [weak self] in
            if entry.kind.isCapture {
                await self?.showCapture(entry)
            } else {
                await self?.showNote(entry)
            }
        }
    }

    private func showCapture(_ entry: LibraryEntry) async {
        let scale = Self.activeScreen().backingScaleFactor
        let prepared = await PreparedCapture.prepare(entry: entry, scale: scale, library: bridge.notes)
        guard !Task.isCancelled else { return }
        let session = CaptureSession(library: bridge.notes, prepared: prepared, createNote: { [weak self] file in
            try await self?.makeNote(from: file, of: entry)
        })
        session.note.reportFailures(to: state.toast)
        show(.capture(session))
    }

    private func makeNote(from file: FileID, of entry: LibraryEntry) async throws {
        let made = try await bridge.notes.makeNote(from: file)
        state.toast.show("Note created", symbol: "doc.text")
        guard state.window.isActive, case .capture(let session) = state.mode, session.entry.id == entry.id else { return }
        openEntry(made)
    }

    private func showNote(_ entry: LibraryEntry, resuming last: NotchNoteSession? = nil) async {
        guard let (note, editor) = await prepareExistingNote(entry) else { return }
        guard !Task.isCancelled else {
            editor?.discard()
            return
        }
        show(.note(NotchNoteSession(
            note: note, isNew: false, openedDirectly: last != nil, prepared: editor, place: last?.place, toast: state.toast
        )))
    }

    private func prepareExistingNote(_ entry: LibraryEntry) async -> (OpenNote, PreparedEditor?)? {
        var note: OpenNote?
        let editor = await state.stage.prepare {
            let opened = await loadNote(entry)
            note = opened
            guard opened.draft.isLoaded, !opened.draft.isGone else { return nil }
            return editorNote(title: opened.draft.title, text: opened.draft.body, pictures: opened.pictures)
        }
        return note.map { ($0, editor) }
    }

    private func loadNote(_ entry: LibraryEntry) async -> OpenNote {
        do {
            guard let loaded = try await bridge.notes.load(entry.id) else {
                return OpenNote(store: bridge.notes, loaded: LoadedNote(entry: entry, initial: nil))
            }
            return OpenNote(store: bridge.notes, loaded: loaded)
        } catch {
            return OpenNote(store: bridge.notes, entry: entry)
        }
    }

    private func prepareNewNote() async -> PreparedEditor? {
        await state.stage.prepare(focusesTitle: true) {
            editorNote(title: "", text: "", pictures: [:])
        }
    }

    private func editorNote(title: String, text: String, pictures: [String: EditorPicture]) -> EditorNote {
        EditorNote(
            pictures: pictures, title: title, text: text,
            bottomInset: NotchNoteContent.bottomInset,
            loadThumbnail: { [weak bridge] file, maxSide in
                guard let data = await bridge?.fetchThumbnailData(file: file, maxSide: maxSide) else { return nil }
                return (data, "image/png")
            }
        )
    }

    private func switchToSearch() {
        state.window.load { [weak self] in
            await self?.state.mode.note?.draft.flush()
            guard !Task.isCancelled else { return }
            self?.showSearch()
        }
    }

    private func showSearch() {
        show(.search)
        bridge.opened(note: false)
        bridge.runSearch()
        state.searchFocusToken += 1
    }

    private func importFiles() {
        if let filePicker {
            filePicker.makeKeyAndOrderFront(nil)
            return
        }
        let tags = bridge.search.request.tag.map { [$0] } ?? []
        dismiss("import")
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        filePicker = picker
        NSApp.activate(ignoringOtherApps: true)
        picker.begin { [weak self] answer in
            guard let self else { return }
            filePicker = nil
            if !state.window.isActive {
                openSearch()
            }
            if answer == .OK {
                ItemActions(store: bridge, toast: state.toast).importFiles(picker.urls, tags: tags, with: bridge)
            }
        }
    }

    private func openInRiver() {
        let mode = state.mode
        Task { [weak self] in
            await mode.note?.draft.flush()
            self?.dismiss("open in River")
            self?.bridge.openInApp(mode.note?.draft.id)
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

    @objc private func appDidResignActive() {
        guard state.isExpanded else { return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let isPointerInside = panel?.frame.contains(NSEvent.mouseLocation) ?? false
        lostFocus(to: front, isPointerInside: isPointerInside)
    }

    @objc private func workspaceDidActivateApp(_ notification: Notification) {
        let activated = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
        if activated != Bundle.main.bundleIdentifier {
            lostFocus(to: activated)
        }
    }

    private func lostFocus(to app: String?, isPointerInside: Bool = false) {
        let loss: NotchWindowState<NotchMode>.FocusLoss = switch app {
        case Self.parentBundleID: .toRiver
        case Bundle.main.bundleIdentifier: .toNothing(isPointerInside: isPointerInside)
        default: .toAnotherApp
        }
        if state.window.closes(after: loss) {
            dismiss("lost focus to \(app ?? "another app")")
        }
    }

    @objc private func workspaceDidChangeSpace() {
        dismiss("space changed")
    }

    @objc private func screensDidChange() {
        dismiss("display settings changed")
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
