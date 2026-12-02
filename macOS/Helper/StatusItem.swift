import AppKit
import RiverHelperKit

@MainActor
final class StatusItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let openItem: NSMenuItem
    private let onOpen: @MainActor () -> Void
    private let onCatch: @MainActor () -> Void
    private let onSettings: @MainActor () -> Void
    private let onQuit: @MainActor () -> Void
    private let openHotKey: @MainActor () -> HotKey

    init(
        openHotKey: @escaping @MainActor () -> HotKey,
        onOpen: @escaping @MainActor () -> Void,
        onCatch: @escaping @MainActor () -> Void,
        onSettings: @escaping @MainActor () -> Void,
        onQuit: @escaping @MainActor () -> Void
    ) {
        self.openHotKey = openHotKey
        self.onOpen = onOpen
        self.onCatch = onCatch
        self.onSettings = onSettings
        self.onQuit = onQuit
        openItem = NSMenuItem(title: "Open River", action: #selector(openRiver), keyEquivalent: "")
        super.init()

        let image = NSImage(resource: .menuBarIcon)
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        image.accessibilityDescription = "River"
        item.button?.image = image

        let menu = NSMenu()
        menu.delegate = self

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
        updateShortcut()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        updateShortcut()
    }

    private func updateShortcut() {
        let hotKey = openHotKey()
        openItem.keyEquivalent = hotKey.menuKeyEquivalent
        openItem.keyEquivalentModifierMask = hotKey.modifiers.eventFlags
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
