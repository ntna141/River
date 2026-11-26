import AppKit

@MainActor
final class StatusItem: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let onCatch: @MainActor () -> Void

    init(onCatch: @escaping @MainActor () -> Void) {
        self.onCatch = onCatch
        super.init()
        item.button?.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Catch")
        let menu = NSMenu()
        let catchItem = NSMenuItem(title: "Catch Window", action: #selector(catchWindow), keyEquivalent: "")
        catchItem.target = self
        menu.addItem(catchItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit River", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
        item.menu = menu
    }

    var anchor: NSRect? {
        guard let button = item.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    @objc private func catchWindow() {
        onCatch()
    }
}
