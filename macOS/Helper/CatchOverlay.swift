import AppKit
import SwiftUI

@MainActor
enum CatchOverlay {
    static func panel(_ frame: NSRect, level: NSWindow.Level = .statusBar, showing content: some View) -> NSPanel {
        let panel = OverlayPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = level
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.canHide = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let hosting = OverlayHost(rootView: content.environment(\.isFloatingSolid, true))
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        panel.contentView = hosting
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        return panel
    }

    static func rect(of window: CGRect) -> NSRect {
        let primary = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        let top = primary?.frame.height ?? window.maxY
        return NSRect(x: window.minX, y: top - window.maxY, width: window.width, height: window.height)
    }

    static func screen(for rect: NSRect) -> NSScreen? {
        let best = NSScreen.screens.max { first, second in
            area(first.frame.intersection(rect)) < area(second.frame.intersection(rect))
        }
        if let best, area(best.frame.intersection(rect)) > 0 {
            return best
        }
        let pointer = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(pointer) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private static func area(_ rect: NSRect) -> CGFloat {
        rect.isNull || rect.isEmpty ? 0 : rect.width * rect.height
    }
}

private final class OverlayHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class OverlayPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
