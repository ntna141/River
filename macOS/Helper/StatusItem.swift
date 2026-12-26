import AppKit
import RiverHelperLink

@MainActor
final class StatusItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let items: [ShortcutAction: NSMenuItem]
    private let onContinueNotch: @MainActor () -> Void
    private let onSearchNotch: @MainActor () -> Void
    private let onNewNoteNotch: @MainActor () -> Void
    private let onOpen: @MainActor () -> Void
    private let onCatch: @MainActor () -> Void
    private let onCatchRegion: @MainActor () -> Void
    private let onSettings: @MainActor () -> Void
    private let onQuit: @MainActor () -> Void
    private let hotKey: @MainActor (ShortcutAction) -> HotKey

    init(
        hotKey: @escaping @MainActor (ShortcutAction) -> HotKey,
        onContinueNotch: @escaping @MainActor () -> Void,
        onSearchNotch: @escaping @MainActor () -> Void,
        onNewNoteNotch: @escaping @MainActor () -> Void,
        onOpen: @escaping @MainActor () -> Void,
        onCatch: @escaping @MainActor () -> Void,
        onCatchRegion: @escaping @MainActor () -> Void,
        onSettings: @escaping @MainActor () -> Void,
        onQuit: @escaping @MainActor () -> Void
    ) {
        self.hotKey = hotKey
        self.onContinueNotch = onContinueNotch
        self.onSearchNotch = onSearchNotch
        self.onNewNoteNotch = onNewNoteNotch
        self.onOpen = onOpen
        self.onCatch = onCatch
        self.onCatchRegion = onCatchRegion
        self.onSettings = onSettings
        self.onQuit = onQuit
        items = [
            .notch: NSMenuItem(title: "Continue in Notch", action: #selector(continueNotch), keyEquivalent: ""),
            .search: NSMenuItem(title: "Search in Notch", action: #selector(searchNotch), keyEquivalent: ""),
            .note: NSMenuItem(title: "New Note in Notch", action: #selector(newNoteNotch), keyEquivalent: ""),
            .capture: NSMenuItem(title: "Capture Window", action: #selector(catchWindow), keyEquivalent: ""),
            .region: NSMenuItem(title: "Capture Region", action: #selector(catchRegion), keyEquivalent: ""),
        ]
        super.init()

        let image = NSImage(resource: .menuBarIcon)
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        image.accessibilityDescription = "River"
        item.button?.image = image

        let menu = NSMenu()
        menu.delegate = self

        for action in [ShortcutAction.notch, .search, .note, .capture, .region] {
            if action == .capture {
                menu.addItem(.separator())
                let openItem = NSMenuItem(title: "Open River", action: #selector(openRiver), keyEquivalent: "")
                openItem.target = self
                menu.addItem(openItem)
            }
            if let item = items[action] {
                item.target = self
                menu.addItem(item)
            }
        }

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
        for (action, item) in items {
            let bound = hotKey(action)
            item.keyEquivalent = bound.menuKeyEquivalent
            item.keyEquivalentModifierMask = bound.isChord ? [] : bound.modifiers.eventFlags
        }
    }

    @objc private func continueNotch() {
        onContinueNotch()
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

    @objc private func catchRegion() {
        onCatchRegion()
    }

    @objc private func openSettings() {
        onSettings()
    }

    @objc private func quitRiver() {
        onQuit()
    }
}
