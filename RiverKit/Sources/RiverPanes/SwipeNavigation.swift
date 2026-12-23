#if os(macOS)
import AppKit
import SwiftUI

public struct HorizontalScrollRegion: Equatable {
    public var frame: CGRect = .zero
    public var contentWidth: CGFloat = 0
    public var visibleMinX: CGFloat = 0
    public var visibleMaxX: CGFloat = 0

    public init() {}

    func canScroll(_ direction: SwipeDirection) -> Bool {
        guard contentWidth > (visibleMaxX - visibleMinX) + 1 else { return false }
        return direction == .back ? visibleMinX > 1 : visibleMaxX < contentWidth - 1
    }
}

public struct SwipeNavigation: View {
    let canGoBack: Bool
    let canGoForward: Bool
    let isPageSwipe: (SwipeDirection) -> Bool
    let strip: HorizontalScrollRegion
    let progress: SwipeProgress
    let scrollsSideways: (NSView, NSPoint, SwipeDirection) -> Bool
    let finish: (SwipeDirection?) -> Void
    let go: (SwipeDirection) -> Void

    public init(
        canGoBack: Bool, canGoForward: Bool, isPageSwipe: @escaping (SwipeDirection) -> Bool, strip: HorizontalScrollRegion,
        progress: SwipeProgress, scrollsSideways: @escaping (_ view: NSView, _ windowPoint: NSPoint, SwipeDirection) -> Bool = { _, _, _ in false },
        finish: @escaping (SwipeDirection?) -> Void, go: @escaping (SwipeDirection) -> Void
    ) {
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
        self.isPageSwipe = isPageSwipe
        self.strip = strip
        self.progress = progress
        self.scrollsSideways = scrollsSideways
        self.finish = finish
        self.go = go
    }

    public var body: some View {
        SwipeWatcher(swipe: self)
    }
}

struct SwipeWatcher: NSViewRepresentable {
    let swipe: SwipeNavigation

    @MainActor
    final class Coordinator {
        var swipe: SwipeNavigation
        var isTrackingOn = { NSEvent.isSwipeTrackingFromScrollEventsEnabled }
        weak var view: NSView?
        private var monitor: Any?
        private var tracker = SwipeTracker()

        init(swipe: SwipeNavigation) {
            self.swipe = swipe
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

        func handle(_ event: NSEvent) -> Bool {
            guard let view, let window = view.window, event.window === window else { return false }
            switch event.type {
            case .otherMouseDown where event.buttonNumber == 3:
                return press(.back, event, in: view)
            case .otherMouseDown where event.buttonNumber == 4:
                return press(.forward, event, in: view)
            case .swipe where event.deltaX > 0:
                return press(.back, event, in: view)
            case .swipe where event.deltaX < 0:
                return press(.forward, event, in: view)
            case .scrollWheel:
                return scroll(event, in: view)
            default:
                return false
            }
        }

        private func press(_ direction: SwipeDirection, _ event: NSEvent, in view: NSView) -> Bool {
            guard tracker.canPress(direction, in: surroundings(of: event, in: view)) else { return false }
            swipe.go(direction)
            return true
        }

        private func scroll(_ event: NSEvent, in view: NSView) -> Bool {
            let step = SwipeTracker.Step(
                phase: event.phase, momentum: event.momentumPhase, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY,
                isInverted: event.isDirectionInvertedFromDevice
            )
            switch tracker.scroll(step, in: surroundings(of: event, in: view)) {
            case .ignored:
                return false
            case .consumed:
                return true
            case .moved(let amount):
                swipe.progress.track(amount)
                return true
            case .ended(let direction, let isPage, let isCommitted, let isConsumed):
                finish(isCommitted ? direction : nil, isPage: isPage)
                return isConsumed
            }
        }

        private func finish(_ direction: SwipeDirection?, isPage: Bool) {
            guard isPage else {
                swipe.progress.clearHint()
                swipe.finish(direction)
                return
            }
            let target: CGFloat = switch direction {
            case .back: 1
            case .forward: -1
            case nil: 0
            }
            swipe.progress.animatePage(to: target, duration: direction == nil ? 0.16 : 0.18) { [weak self] isFinished in
                guard let self else { return }
                self.tracker.settled()
                if isFinished {
                    self.swipe.finish(direction)
                }
            }
        }

        private func surroundings(of event: NSEvent, in view: NSView) -> SwipeTracker.Surroundings {
            let point = view.convert(event.locationInWindow, from: nil)
            let fromTop = view.isFlipped ? point : CGPoint(x: point.x, y: view.bounds.height - point.y)
            let isOnStrip = !swipe.strip.frame.isEmpty && swipe.strip.frame.contains(fromTop)
            return SwipeTracker.Surroundings(
                canGoBack: swipe.canGoBack, canGoForward: swipe.canGoForward,
                isInside: point.x >= view.bounds.minX && point.x <= view.bounds.maxX, isOnStrip: isOnStrip, isTrackingOn: isTrackingOn(),
                isPageSwipe: swipe.isPageSwipe,
                scrollsSideways: { [swipe] direction in
                    isOnStrip && swipe.strip.canScroll(direction) || Self.scrollsSideways(event, direction, swipe.scrollsSideways)
                }
            )
        }

        private static func scrollsSideways(
            _ event: NSEvent, _ direction: SwipeDirection, _ asksView: (NSView, NSPoint, SwipeDirection) -> Bool
        ) -> Bool {
            var view = event.window?.contentView?.hitTest(event.locationInWindow)
            while let current = view {
                if asksView(current, event.locationInWindow, direction) {
                    return true
                }
                if let scroll = current as? NSScrollView, let document = scroll.documentView,
                   document.frame.width > scroll.contentView.bounds.width + 1 {
                    switch direction {
                    case .back:
                        if scroll.contentView.bounds.minX > document.frame.minX + 1 {
                            return true
                        }
                    case .forward:
                        if scroll.contentView.bounds.maxX < document.frame.maxX - 1 {
                            return true
                        }
                    }
                }
                view = current.superview
            }
            return false
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(swipe: swipe)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.install()
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.swipe = swipe
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.remove()
    }
}
#endif
