#if os(macOS)
import AppKit
import SwiftUI

struct PaneDragHandle: NSViewRepresentable {
    let slack: CGFloat
    let onBegan: (CGFloat) -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: () -> Void
    let onHover: (Bool) -> Void

    final class Grip: NSView {
        var slack: CGFloat = 4
        var onBegan: (CGFloat) -> Void = { _ in }
        var onChanged: (CGFloat) -> Void = { _ in }
        var onEnded: () -> Void = {}
        var onHover: (Bool) -> Void = { _ in }
        private var start: CGPoint?
        private var isDragging = false
        private var isHot = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                owner: self
            ))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func heat(_ hot: Bool) {
            guard isHot != hot else { return }
            isHot = hot
            onHover(hot)
        }

        private func holds(_ event: NSEvent) -> Bool {
            bounds.contains(convert(event.locationInWindow, from: nil))
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: isDragging ? .closedHand : .openHand)
        }

        override func cursorUpdate(with event: NSEvent) {
            (isDragging ? NSCursor.closedHand : NSCursor.openHand).set()
        }

        override func mouseEntered(with event: NSEvent) {
            (isDragging ? NSCursor.closedHand : NSCursor.openHand).set()
            heat(true)
        }

        override func mouseMoved(with event: NSEvent) {
            (isDragging ? NSCursor.closedHand : NSCursor.openHand).set()
            heat(true)
        }

        override func mouseExited(with event: NSEvent) {
            if start == nil, !holds(event) {
                heat(false)
            }
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override var mouseDownCanMoveWindow: Bool {
            false
        }

        override func mouseDown(with event: NSEvent) {
            start = event.locationInWindow
            isDragging = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            let dx = event.locationInWindow.x - start.x
            let dy = event.locationInWindow.y - start.y
            NSCursor.closedHand.set()
            if isDragging {
                onChanged(dx)
                return
            }
            if hypot(dx, dy) > slack {
                isDragging = true
                onBegan(dx)
            }
        }

        override func mouseUp(with event: NSEvent) {
            guard start != nil else { return }
            let wasDragging = isDragging
            start = nil
            isDragging = false
            if wasDragging {
                onEnded()
            }
            let inside = holds(event)
            heat(inside)
            (inside ? NSCursor.openHand : NSCursor.arrow).set()
        }
    }

    func makeNSView(context: Context) -> Grip {
        let grip = Grip()
        update(grip)
        return grip
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Grip, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ grip: Grip, context: Context) {
        update(grip)
    }

    private func update(_ grip: Grip) {
        grip.slack = slack
        grip.onBegan = onBegan
        grip.onChanged = onChanged
        grip.onEnded = onEnded
        grip.onHover = onHover
    }
}

struct PaneClicks: NSViewRepresentable {
    let action: () -> Void

    final class Watcher: NSView {
        var action: () -> Void = {}
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                nonisolated(unsafe) let event = event
                MainActor.assumeIsolated {
                    self?.handle(event)
                }
                return event
            }
        }

        func stop() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }

        func handle(_ event: NSEvent) {
            guard let window, event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            let hit = window.contentView?.hitTest(event.locationInWindow)
            if hit is SplitHandle.Grip || hit is PaneDragHandle.Grip {
                return
            }
            action()
        }
    }

    func makeNSView(context: Context) -> Watcher {
        let watcher = Watcher()
        watcher.action = action
        return watcher
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Watcher, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ watcher: Watcher, context: Context) {
        watcher.action = action
    }

    static func dismantleNSView(_ watcher: Watcher, coordinator: ()) {
        watcher.stop()
    }
}

struct SplitHandle: NSViewRepresentable {
    let width: CGFloat
    let drag: (CGFloat) -> Void
    let drop: () -> Void
    let reset: () -> Void
    let hover: (Bool) -> Void

    final class Grip: NSView {
        var width: CGFloat = 0
        var drag: (CGFloat) -> Void = { _ in }
        var drop: () -> Void = {}
        var reset: () -> Void = {}
        var hover: (Bool) -> Void = { _ in }
        private var start: (x: CGFloat, width: CGFloat)?
        private var isHot = false

        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                owner: self
            ))
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func heat(_ hot: Bool) {
            guard isHot != hot else { return }
            isHot = hot
            hover(hot)
        }

        private func holds(_ event: NSEvent) -> Bool {
            bounds.contains(convert(event.locationInWindow, from: nil))
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .columnResize)
        }

        override func cursorUpdate(with event: NSEvent) {
            NSCursor.columnResize.set()
        }

        override func mouseEntered(with event: NSEvent) {
            NSCursor.columnResize.set()
            heat(true)
        }

        override func mouseMoved(with event: NSEvent) {
            NSCursor.columnResize.set()
            heat(true)
        }

        override func mouseExited(with event: NSEvent) {
            if start == nil, !holds(event) {
                heat(false)
            }
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override var mouseDownCanMoveWindow: Bool {
            false
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                start = nil
                reset()
                return
            }
            start = (event.locationInWindow.x, width)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            NSCursor.columnResize.set()
            drag(start.width + start.x - event.locationInWindow.x)
        }

        override func mouseUp(with event: NSEvent) {
            guard start != nil else { return }
            start = nil
            drop()
            heat(holds(event))
        }
    }

    func makeNSView(context: Context) -> Grip {
        let grip = Grip()
        update(grip)
        return grip
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Grip, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ grip: Grip, context: Context) {
        update(grip)
    }

    private func update(_ grip: Grip) {
        grip.width = width
        grip.drag = drag
        grip.drop = drop
        grip.reset = reset
        grip.hover = hover
    }
}
#endif
