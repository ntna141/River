import AppKit

@MainActor
final class StatusItem: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let onCatch: @MainActor () -> Void

    init(onCatch: @escaping @MainActor () -> Void) {
        self.onCatch = onCatch
        super.init()
        let image = NSImage(resource: .menuBarIcon)
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        image.accessibilityDescription = "River"
        item.button?.image = image
        let menu = NSMenu()
        let catchItem = NSMenuItem(title: "Capture Window", action: #selector(catchWindow), keyEquivalent: "")
        catchItem.target = self
        menu.addItem(catchItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit River", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
        item.menu = menu
    }

    @objc private func catchWindow() {
        onCatch()
    }
}
