import AppKit
import SwiftUI

@MainActor
enum CatchOverlay {
    static func panel(_ frame: NSRect, showing content: some View) -> NSPanel {
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let hosting = NSHostingView(rootView: content)
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.orderFrontRegardless()
        return panel
    }

    static func rect(of window: CGRect) -> NSRect {
        let top = NSScreen.screens.first?.frame.height ?? window.maxY
        return NSRect(x: window.minX, y: top - window.maxY, width: window.width, height: window.height)
    }
}
