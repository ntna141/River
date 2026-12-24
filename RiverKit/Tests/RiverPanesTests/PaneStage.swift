#if os(macOS)
import AppKit
import SwiftUI
@testable import RiverPanes

final class StagedEvent: NSEvent {
    var kind = NSEvent.EventType.scrollWheel
    var place = NSPoint.zero
    var clicks = 1
    var button = 0
    var scrollPhase: NSEvent.Phase = []
    var distance: CGFloat = 0
    weak var owner: NSWindow?

    override var type: NSEvent.EventType { kind }
    override var window: NSWindow? { owner }
    override var locationInWindow: NSPoint { place }
    override var clickCount: Int { clicks }
    override var buttonNumber: Int { button }
    override var phase: NSEvent.Phase { scrollPhase }
    override var momentumPhase: NSEvent.Phase { [] }
    override var scrollingDeltaX: CGFloat { distance }
    override var scrollingDeltaY: CGFloat { 0 }
    override var isDirectionInvertedFromDevice: Bool { true }
}

private struct Marker: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.identifier = NSUserInterfaceItemIdentifier("marker-\(name)")
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

private struct Desk: View {
    let stage: PaneStage
    private var panes = PaneModel<Page>()

    init(stage: PaneStage) {
        self.stage = stage
    }

    var body: some View {
        PaneStack(panes, canReorder: stage.canReorder, focus: { panes.focus($0) }) { pane, _ in
            marker(for: pane)
        }
        .onAppear { stage.panes = panes }
    }

    private func marker(for pane: Pane<Page>) -> some View {
        stage.pagesBuilt += 1
        return Marker(name: pane.side?.id.rawValue ?? "home")
            .overlay(alignment: .top) { PaneGrip() }
            .overlay {
                if stage.hasPage, pane.isHome {
                    PageHost(content: Color.clear.overlay(alignment: .top) { PaneGrip() }, swipe: stage.swipe)
                }
            }
    }
}

@MainActor final class PaneStage {
    let window: NSWindow
    var panes: PaneModel<Page>!
    let canReorder: Bool
    let hasPage: Bool
    let swipe = SwipeProgress()
    var pagesBuilt = 0

    init(width: CGFloat = 1500, canReorder: Bool = true, hasPage: Bool = false) async throws {
        self.canReorder = canReorder
        self.hasPage = hasPage
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: width, height: 400), styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        let view = NSHostingView(rootView: Desk(stage: self))
        view.frame = window.contentView!.bounds
        view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(view)
        window.orderFrontRegardless()
        try await wait { self.panes != nil && self.frames["home"]?.width == width }
    }

    func close() {
        window.close()
    }

    var state: PaneState<Page> {
        panes.control.state
    }

    var frames: [String: CGRect] {
        var found: [String: CGRect] = [:]
        for view in all() {
            if let name = view.identifier?.rawValue, name.hasPrefix("marker-") {
                found[String(name.dropFirst(7))] = view.convert(view.bounds, to: nil)
            }
        }
        return found
    }

    var expected: [String: CGFloat] {
        let widths = PaneWidths.share(window.frame.width, wanted: state.panes.map(\.width))
        return Dictionary(uniqueKeysWithValues: state.names.enumerated().map { ($1, widths[..<$0].reduce(0, +)) })
    }

    var isAtRest: Bool {
        layOut()
        return state.drag == .idle && frames.mapValues(\.minX) == expected && handles(PaneDragHandle.Grip.self).count == (state.isSplit ? state.panes.count : 0)
            && state.panes.allSatisfy { frames[$0.side?.id.rawValue ?? "home"]?.width == $0.shownWidth }
    }

    func wait(_ isDone: () -> Bool) async throws {
        for _ in 0..<150 where !isDone() {
            try await Task.sleep(for: .milliseconds(20))
        }
        if !isDone() { throw Unsettled(names: state.names, frames: frames, expected: expected) }
    }

    func layOut() {
        window.contentView!.layoutSubtreeIfNeeded()
    }

    func rest() async throws {
        try await wait { isAtRest }
    }

    struct Unsettled: Error {
        let names: [String]
        let frames: [String: CGRect]
        let expected: [String: CGFloat]
    }

    private func all(_ view: NSView? = nil) -> [NSView] {
        let view = view ?? window.contentView!
        return [view] + view.subviews.flatMap { all($0) }
    }

    func handles<Handle: NSView>(_: Handle.Type) -> [Handle] {
        all().compactMap { $0 as? Handle }.sorted { middle($0) < middle($1) }
    }

    func isInPage(_ view: NSView) -> Bool {
        sequence(first: view, next: \.superview).contains { $0 is PageContainer }
    }

    func middle(_ view: NSView) -> CGFloat {
        view.convert(view.bounds, to: nil).midX
    }

    func event(_ x: CGFloat, clicks: Int = 1) -> StagedEvent {
        let event = StagedEvent()
        event.kind = .leftMouseDown
        event.owner = window
        event.place = NSPoint(x: x, y: 395)
        event.clicks = clicks
        return event
    }

    func drag(_ handle: NSView, by distances: CGFloat...) {
        let x = middle(handle)
        handle.mouseDown(with: event(x))
        for distance in distances {
            handle.mouseDragged(with: event(x + distance))
        }
    }

    func drop() {
        for handle in all() where handle is PaneDragHandle.Grip || handle is SplitHandle.Grip {
            handle.mouseUp(with: event(0))
        }
    }

    func pressEscape() {
        NSApp.sendEvent(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        )!)
    }

    func positions(of name: String, during change: () -> Void) async throws -> Set<CGFloat> {
        change()
        var seen: Set<CGFloat> = []
        let start = ContinuousClock.now
        while ContinuousClock.now - start < .milliseconds(500) {
            if let x = frames[name]?.minX { seen.insert(x) }
            try await Task.sleep(for: .milliseconds(5))
        }
        return seen
    }
}
#endif
