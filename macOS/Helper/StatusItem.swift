import AppKit
import RiverHelperKit

@MainActor
final class StatusItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let searchItem: NSMenuItem
    private let newNoteItem: NSMenuItem
    private let onSearchNotch: @MainActor () -> Void
    private let onNewNoteNotch: @MainActor () -> Void
    private let onOpen: @MainActor () -> Void
    private let onCatch: @MainActor () -> Void
    private let onSettings: @MainActor () -> Void
    private let onQuit: @MainActor () -> Void
    private let openHotKey: @MainActor () -> HotKey
    private let newNoteHotKey: @MainActor () -> HotKey

    init(
        openHotKey: @escaping @MainActor () -> HotKey,
        newNoteHotKey: @escaping @MainActor () -> HotKey,
        onSearchNotch: @escaping @MainActor () -> Void,
        onNewNoteNotch: @escaping @MainActor () -> Void,
        onOpen: @escaping @MainActor () -> Void,
        onCatch: @escaping @MainActor () -> Void,
        onSettings: @escaping @MainActor () -> Void,
        onQuit: @escaping @MainActor () -> Void
    ) {
        self.openHotKey = openHotKey
        self.newNoteHotKey = newNoteHotKey
        self.onSearchNotch = onSearchNotch
        self.onNewNoteNotch = onNewNoteNotch
        self.onOpen = onOpen
        self.onCatch = onCatch
        self.onSettings = onSettings
        self.onQuit = onQuit
        searchItem = NSMenuItem(title: "Search in Notch", action: #selector(searchNotch), keyEquivalent: "")
        newNoteItem = NSMenuItem(title: "New Note in Notch", action: #selector(newNoteNotch), keyEquivalent: "")
        super.init()

        let image = NSImage(resource: .menuBarIcon)
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        image.accessibilityDescription = "River"
        item.button?.image = image

        let menu = NSMenu()
        menu.delegate = self

        searchItem.target = self
        menu.addItem(searchItem)

        newNoteItem.target = self
        menu.addItem(newNoteItem)

        menu.addItem(.separator())

        let openItem = NSMenuItem(title: "Open River", action: #selector(openRiver), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let catchItem = NSMenuItem(title: "Capture Window", action: #selector(catchWindow), keyEquivalent: "")
        catchItem.target = self
        menu.addItem(catchItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit River", action: #selector(quitRiver), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        updateShortcuts()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        updateShortcuts()
    }

    private func updateShortcuts() {
        let open = openHotKey()
        searchItem.keyEquivalent = open.menuKeyEquivalent
        searchItem.keyEquivalentModifierMask = open.modifiers.eventFlags

        let newNote = newNoteHotKey()
        newNoteItem.keyEquivalent = newNote.menuKeyEquivalent
        newNoteItem.keyEquivalentModifierMask = newNote.modifiers.eventFlags
    }

    @objc private func searchNotch() {
        onSearchNotch()
    }

    @objc private func newNoteNotch() {
        onNewNoteNotch()
    }

    @objc private func openRiver() {
        onOpen()
    }

    @objc private func catchWindow() {
        onCatch()
    }

    @objc private func openSettings() {
        onSettings()
    }

    @objc private func quitRiver() {
        onQuit()
    }
}
