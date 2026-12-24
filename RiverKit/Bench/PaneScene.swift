#if os(macOS)
import AppKit
import RiverPanes
import SwiftUI

struct SamplePage: Identifiable {
    struct ID: RawRepresentable, Hashable, Sendable {
        let rawValue: String
    }

    let id: ID
}

final class SwipeEvent: NSEvent {
    weak var owner: NSWindow?
    var place = NSPoint.zero
    var step: NSEvent.Phase = []
    var distance: CGFloat = 0

    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { owner }
    override var locationInWindow: NSPoint { place }
    override var phase: NSEvent.Phase { step }
    override var momentumPhase: NSEvent.Phase { [] }
    override var scrollingDeltaX: CGFloat { distance }
    override var scrollingDeltaY: CGFloat { 0 }
    override var isDirectionInvertedFromDevice: Bool { true }
}

private final class SampleContent: NSView {}

private struct SamplePane: NSViewRepresentable {
    let hue: CGFloat

    func makeNSView(context: Context) -> SampleContent {
        let view = SampleContent()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: SampleContent, context: Context) {
        view.layer?.backgroundColor = NSColor(hue: hue, saturation: 0.25, brightness: 0.8, alpha: 1).cgColor
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SampleContent, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

private struct SampleDesk: View {
    let scene: PaneScene
    private var panes = PaneModel<SamplePage>()

    init(scene: PaneScene) {
        self.scene = scene
    }

    var body: some View {
        PaneStack(panes, focus: { panes.focus($0) }) { pane, _ in
            content(of: pane)
        }
        .background {
            SwipeNavigation(
                canGoBack: true, canGoForward: true, isPageSwipe: { _ in true }, strip: HorizontalScrollRegion(), progress: scene.swipe,
                finish: { _ in scene.swipe.settle(open: true) }, go: { _ in }
            )
        }
        .overlay {
            if scene.hasPage {
                PageHost(content: SamplePane(hue: 0.3), swipe: scene.swipe)
            }
        }
        .onAppear { scene.panes = panes }
    }

    private func content(of pane: Pane<SamplePage>) -> some View {
        scene.pagesBuilt += 1
        return SamplePane(hue: pane.side == nil ? 0.1 : pane.side?.id.rawValue == "a" ? 0.55 : 0.8)
            .overlay(alignment: .top) { PaneGrip() }
    }
}

@MainActor
final class PaneScene {
    let window: NSWindow
    private(set) var view: NSView!
    let swipe = SwipeProgress()
    let hasPage: Bool
    var pagesBuilt = 0
    var panes: PaneModel<SamplePage>!

    init(width: CGFloat = 1500, height: CGFloat = 800, isDark: Bool = false, hasPage: Bool = false) {
        self.hasPage = hasPage
        window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window.contentView!.wantsLayer = true
        let host = NSHostingView(rootView: SampleDesk(scene: self))
        host.sizingOptions = []
        view = host
        view.frame = window.contentView!.bounds
        view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(view)
        window.orderFrontRegardless()
        draw()
        if hasPage {
            Self.turnSwipingOn()
            swipe.settle(open: true)
        }
    }

    var edges: [CGFloat] {
        found(in: window.contentView!).map { $0.convert($0.bounds, to: nil).minX }.sorted()
    }

    func draw() {
        window.contentView!.layoutSubtreeIfNeeded()
        CATransaction.flush()
    }

    func rest() async throws {
        try await Task.sleep(for: .milliseconds(400))
        draw()
    }

    func open(_ names: String...) async throws {
        for name in names {
            panes.place(SamplePage(id: SamplePage.ID(rawValue: name)))
            draw()
        }
        try await rest()
        guard edges.count == names.count + 1 else { throw Wrong(reason: "\(edges.count) panes are shown instead of \(names.count + 1)") }
    }

    func mouse(_ type: NSEvent.EventType, _ x: CGFloat, y: CGFloat? = nil) {
        window.sendEvent(NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: y ?? window.frame.height - 5), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!)
    }

    func swipe(_ phase: NSEvent.Phase, _ distance: CGFloat = 0) {
        let event = SwipeEvent()
        event.owner = window
        event.place = NSPoint(x: window.frame.width / 2, y: window.frame.height / 2)
        event.step = phase
        event.distance = distance
        NSApp.sendEvent(event)
    }

    private static func turnSwipingOn() {
        var settings = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        settings["AppleEnableSwipeNavigateWithScrolls"] = true
        UserDefaults.standard.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
    }

    private func found(in view: NSView) -> [SampleContent] {
        (view as? SampleContent).map { [$0] } ?? view.subviews.flatMap { found(in: $0) }
    }
}
#endif
