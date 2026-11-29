import AppKit
import SwiftUI

@MainActor @Observable
final class SwipeProgress {
    private(set) var isForwarding = false
    @ObservationIgnored private var amount: CGFloat = 0
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private weak var page: PageContainer?

    func attach(_ page: PageContainer) {
        self.page = page
        apply()
    }

    func detach(_ page: PageContainer) {
        if self.page === page {
            self.page = nil
        }
    }

    func track(_ amount: CGFloat) {
        self.amount = amount
        if amount < 0, !isForwarding {
            isForwarding = true
        }
        apply()
    }

    func settle(open: Bool) {
        isOpen = open
        amount = 0
        isForwarding = false
        apply()
    }

    func release() {
        page = nil
        settle(open: false)
    }

    private func apply() {
        page?.shift = isOpen ? max(0, amount) : 1 + min(0, amount)
    }
}

struct SwipeNavigation: NSViewRepresentable {
    enum Direction {
        case back, forward
    }

    let canGoBack: Bool
    let canGoForward: Bool
    let progress: SwipeProgress
    let finish: (Direction?) -> Void
    let go: (Direction) -> Void

    @MainActor
    final class Coordinator {
        var parent: SwipeNavigation
        weak var view: NSView?
        private var monitor: Any?
        private var isTracking = false
        private var committed: Direction?
        private var pending: CGSize?

        init(parent: SwipeNavigation) {
            self.parent = parent
        }

        func install() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe, .otherMouseDown]) { [weak self] event in
                nonisolated(unsafe) let event = event
                let handled = MainActor.assumeIsolated {
                    self?.handle(event) == true
                }
                return handled ? nil : event
            }
        }

        func remove() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard parent.canGoBack || parent.canGoForward, !isTracking, let window = view?.window, event.window === window
            else { return false }
            switch event.type {
            case .otherMouseDown where event.buttonNumber == 3:
                return go(.back)
            case .otherMouseDown where event.buttonNumber == 4:
                return go(.forward)
            case .swipe where event.deltaX > 0:
                return go(.back)
            case .swipe where event.deltaX < 0:
                return go(.forward)
            case .scrollWheel:
                return track(event)
            default:
                return false
            }
        }

        private func scrollsSideways(at event: NSEvent) -> Bool {
            var view = event.window?.contentView?.hitTest(event.locationInWindow)
            while let current = view {
                if let scroll = current as? NSScrollView, let document = scroll.documentView,
                   document.frame.width > scroll.contentView.bounds.width + 1 {
                    return true
                }
                view = current.superview
            }
            return false
        }

        private func go(_ direction: Direction) -> Bool {
            guard direction == .back ? parent.canGoBack : parent.canGoForward else { return false }
            parent.go(direction)
            return true
        }

        private func track(_ event: NSEvent) -> Bool {
            guard event.momentumPhase.isEmpty, NSEvent.isSwipeTrackingFromScrollEventsEnabled else { return false }
            if event.phase == .began {
                pending = scrollsSideways(at: event) ? nil : .zero
            }
            guard var moved = pending, event.phase == .began || event.phase == .changed else {
                pending = nil
                return false
            }
            moved.width += event.scrollingDeltaX
            moved.height += event.scrollingDeltaY
            pending = moved
            if abs(moved.height) >= 8, abs(moved.height) >= abs(moved.width) {
                pending = nil
                return false
            }
            guard abs(moved.width) >= 8, abs(moved.width) > abs(moved.height) * 2 else { return false }
            pending = nil
            let fingersMoveRight = event.isDirectionInvertedFromDevice ? moved.width > 0 : moved.width < 0
            guard fingersMoveRight ? parent.canGoBack : parent.canGoForward else { return false }
            isTracking = true
            committed = nil
            event.trackSwipeEvent(
                options: [.lockDirection, .clampGestureAmount],
                dampenAmountThresholdMin: parent.canGoForward ? -1 : 0,
                max: parent.canGoBack ? 1 : 0
            ) { [weak self] amount, phase, isComplete, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch phase {
                    case .ended:
                        self.committed = amount > 0 ? .back : amount < 0 ? .forward : nil
                    case .cancelled:
                        self.committed = nil
                    default:
                        break
                    }
                    if isComplete {
                        self.isTracking = false
                        self.parent.finish(self.committed)
                    } else {
                        self.parent.progress.track(max(-1, min(1, amount)))
                    }
                }
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.install()
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }
}

struct PageHost<Content: View>: NSViewRepresentable {
    let content: Content
    let swipe: SwipeProgress

    func makeCoordinator() -> SwipeProgress {
        swipe
    }

    func makeNSView(context: Context) -> PageContainer {
        let container = PageContainer(rootView: AnyView(content))
        swipe.attach(container)
        return container
    }

    func updateNSView(_ container: PageContainer, context: Context) {
        container.hosting.rootView = AnyView(content)
        swipe.attach(container)
    }

    static func dismantleNSView(_ container: PageContainer, coordinator: SwipeProgress) {
        coordinator.detach(container)
        container.hosting.rootView = AnyView(EmptyView())
    }
}

final class PageContainer: NSView {
    let hosting: NSHostingView<AnyView>
    private let edge = NSView()
    private let gradient = CAGradientLayer()

    var shift: CGFloat = 0 {
        didSet {
            if shift != oldValue {
                place()
            }
        }
    }

    init(rootView: AnyView) {
        hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        super.init(frame: .zero)
        wantsLayer = true
        edge.wantsLayer = true
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.colors = [NSColor.black.withAlphaComponent(0).cgColor, NSColor.black.withAlphaComponent(0.14).cgColor]
        edge.layer?.addSublayer(gradient)
        addSubview(edge)
        addSubview(hosting)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        place()
    }

    private func place() {
        let x = (shift * bounds.width).rounded()
        hosting.frame = NSRect(x: x, y: 0, width: bounds.width, height: bounds.height)
        edge.frame = NSRect(x: x - 16, y: 0, width: 16, height: bounds.height)
        gradient.frame = edge.bounds
    }
}
