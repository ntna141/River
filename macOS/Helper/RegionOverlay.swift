import AppKit

@MainActor
final class RegionOverlay {
    private static let minimumSide: CGFloat = 4

    private var panels: [RegionPanel] = []
    private var views: [RegionOverlayView] = []
    private var completion: (@MainActor (CGRect?) -> Void)?
    private var previousApp: NSRunningApplication?
    private var keyMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var dragStart: CGPoint?
    private var dragCurrent: CGPoint?
    private var lastDragPoint: CGPoint?
    private var isMovingSelection = false
    private var hasPushedCursor = false

    var selectionRect: NSRect? {
        guard let start = dragStart, let current = dragCurrent else { return nil }
        return NSRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        ).integral
    }

    var pointerLocation: CGPoint? {
        dragCurrent
    }

    func select(completion: @escaping @MainActor (CGRect?) -> Void) {
        if self.completion != nil {
            finish(rect: nil)
        }
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            completion(nil)
            return
        }

        self.completion = completion
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front == NSRunningApplication.current ? nil : front
        dragStart = nil
        dragCurrent = nil
        lastDragPoint = nil
        isMovingSelection = false

        let pointer = NSEvent.mouseLocation
        var primaryPanel: RegionPanel?
        let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))

        for screen in screens {
            let panel = RegionPanel(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = level
            panel.hidesOnDeactivate = false
            panel.canHide = false
            panel.isReleasedWhenClosed = false
            panel.sharingType = .none
            panel.ignoresMouseEvents = false
            panel.acceptsMouseMovedEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

            let view = RegionOverlayView(screenFrame: screen.frame, controller: self)
            view.frame = NSRect(origin: .zero, size: screen.frame.size)
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)

            panels.append(panel)
            views.append(view)
            if primaryPanel == nil, screen.frame.contains(pointer) {
                primaryPanel = panel
            }
        }

        installMonitors()
        NSApp.activate(ignoringOtherApps: true)
        let activePanel = primaryPanel ?? panels.first
        for panel in panels where panel !== activePanel {
            panel.orderFrontRegardless()
        }
        activePanel?.makeKeyAndOrderFront(nil)
        if let activeView = activePanel?.contentView {
            activePanel?.makeFirstResponder(activeView)
        }
        NSCursor.crosshair.push()
        NSCursor.crosshair.set()
        hasPushedCursor = true
    }

    func cancel() {
        guard completion != nil else { return }
        finish(rect: nil)
    }

    func beginDrag(at point: CGPoint) {
        dragStart = point
        dragCurrent = point
        lastDragPoint = point
        isMovingSelection = false
        redraw()
    }

    func updateDrag(to point: CGPoint) {
        guard let start = dragStart, let current = dragCurrent else { return }
        if isMovingSelection, let last = lastDragPoint {
            let dx = point.x - last.x
            let dy = point.y - last.y
            dragStart = CGPoint(x: start.x + dx, y: start.y + dy)
            dragCurrent = CGPoint(x: current.x + dx, y: current.y + dy)
        } else {
            dragCurrent = point
        }
        lastDragPoint = point
        redraw()
    }

    func endDrag(at point: CGPoint) {
        guard dragStart != nil else { return }
        updateDrag(to: point)
        if let rect = selectionRect, rect.width >= Self.minimumSide, rect.height >= Self.minimumSide {
            finish(rect: Self.cgRect(from: rect))
        } else {
            finish(rect: nil)
        }
    }

    private func redraw() {
        for view in views {
            view.needsDisplay = true
        }
    }

    private func installMonitors() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            let isKeyDown = event.type == .keyDown
            let keyCode = event.keyCode
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                if isKeyDown {
                    if keyCode == 53 {
                        self.cancel()
                        return true
                    }
                    if keyCode == 49, self.dragStart != nil {
                        self.isMovingSelection = true
                        return true
                    }
                    return true
                }
                if keyCode == 49 {
                    self.isMovingSelection = false
                    return true
                }
                return false
            }
            return handled ? nil : event
        }

        let center = NotificationCenter.default
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            },
            center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            },
            workspaceCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            },
        ]
    }

    private func finish(rect: CGRect?) {
        let done = completion
        completion = nil
        dragStart = nil
        dragCurrent = nil
        lastDragPoint = nil
        isMovingSelection = false

        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        let center = NotificationCenter.default
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in observers {
            center.removeObserver(observer)
            workspaceCenter.removeObserver(observer)
        }
        observers.removeAll()

        for panel in panels {
            panel.orderOut(nil)
        }
        panels.removeAll()
        views.removeAll()

        if hasPushedCursor {
            NSCursor.pop()
            hasPushedCursor = false
        }

        let app = previousApp
        previousApp = nil
        if let app, !app.isTerminated {
            NSApp.yieldActivation(to: app)
            app.activate(from: .current, options: [])
        }

        done?(rect)
    }

    private static func cgRect(from rect: NSRect) -> CGRect {
        let primary = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        let top = primary?.frame.height ?? rect.maxY
        return CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
    }
}

private final class RegionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

private final class RegionOverlayView: NSView {
    private static let badgeFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    private static let badgeAttributes: [NSAttributedString.Key: Any] = [
        .font: badgeFont,
        .foregroundColor: NSColor.white,
    ]

    private let screenFrame: NSRect
    private weak var controller: RegionOverlay?

    init(screenFrame: NSRect, controller: RegionOverlay) {
        self.screenFrame = screenFrame
        self.controller = controller
        super.init(frame: NSRect(origin: .zero, size: screenFrame.size))
        let tracking = NSTrackingArea(
            rect: .zero,
            options: [.inVisibleRect, .activeAlways, .cursorUpdate, .mouseMoved, .mouseEnteredAndExited],
            owner: self
        )
        addTrackingArea(tracking)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    override func mouseDown(with event: NSEvent) {
        controller?.beginDrag(at: NSEvent.mouseLocation)
    }

    override func mouseDragged(with event: NSEvent) {
        controller?.updateDrag(to: NSEvent.mouseLocation)
    }

    override func mouseUp(with event: NSEvent) {
        controller?.endDrag(at: NSEvent.mouseLocation)
    }

    override func rightMouseDown(with event: NSEvent) {
        controller?.cancel()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let controller, let globalRect = controller.selectionRect, globalRect.width > 0, globalRect.height > 0 else {
            return
        }
        let local = NSRect(
            x: globalRect.minX - screenFrame.minX,
            y: globalRect.minY - screenFrame.minY,
            width: globalRect.width,
            height: globalRect.height
        )
        if local.intersects(bounds) {
            NSColor.black.withAlphaComponent(0.08).setFill()
            local.fill()

            let outer = NSBezierPath(rect: local.insetBy(dx: -0.5, dy: -0.5))
            outer.lineWidth = 1
            NSColor.black.withAlphaComponent(0.35).setStroke()
            outer.stroke()

            let inner = NSBezierPath(rect: local.insetBy(dx: 0.5, dy: 0.5))
            inner.lineWidth = 1
            NSColor.white.withAlphaComponent(0.92).setStroke()
            inner.stroke()
        }

        if let pointer = controller.pointerLocation, screenFrame.contains(pointer), globalRect.width >= 4, globalRect.height >= 4 {
            let label = "\(Int(globalRect.width)) × \(Int(globalRect.height))" as NSString
            let textSize = label.size(withAttributes: Self.badgeAttributes)
            let pillSize = NSSize(width: ceil(textSize.width) + 14, height: ceil(textSize.height) + 8)
            let localPointer = NSPoint(x: pointer.x - screenFrame.minX, y: pointer.y - screenFrame.minY)
            let clampedX = min(max(localPointer.x + 14, 8), bounds.maxX - pillSize.width - 8)
            let preferredY = localPointer.y - pillSize.height - 14
            let clampedY = preferredY < 8 ? min(localPointer.y + 14, bounds.maxY - pillSize.height - 8) : min(preferredY, bounds.maxY - pillSize.height - 8)
            let pillRect = NSRect(origin: NSPoint(x: clampedX.rounded(), y: clampedY.rounded()), size: pillSize)
            NSColor.black.withAlphaComponent(0.72).setFill()
            NSBezierPath(roundedRect: pillRect, xRadius: 5, yRadius: 5).fill()
            let textPoint = NSPoint(
                x: pillRect.minX + (pillSize.width - textSize.width) / 2,
                y: pillRect.minY + (pillSize.height - textSize.height) / 2
            )
            label.draw(at: textPoint, withAttributes: Self.badgeAttributes)
        }
    }
}
