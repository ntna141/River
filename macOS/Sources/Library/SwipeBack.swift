import AppKit
import SwiftUI

@MainActor @Observable
final class SwipeProgress {
    var amount: CGFloat = 0
    private(set) var isForwarding = false

    func track(_ amount: CGFloat) {
        self.amount = amount
        if amount < 0, !isForwarding {
            isForwarding = true
        }
    }

    func reset() {
        amount = 0
        isForwarding = false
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
            guard event.phase == .began, NSEvent.isSwipeTrackingFromScrollEventsEnabled,
                  abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 1.5, !scrollsSideways(at: event)
            else { return false }
            let fingersMoveRight = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX > 0 : event.scrollingDeltaX < 0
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

struct PageSlide: ViewModifier {
    let progress: SwipeProgress
    let isOpen: Bool
    let width: CGFloat

    func body(content: Content) -> some View {
        content.offset(x: width * (isOpen ? max(0, progress.amount) : 1 + min(0, progress.amount)))
    }
}

struct LibraryParallax: ViewModifier {
    let progress: SwipeProgress
    let isCovered: Bool
    let width: CGFloat

    func body(content: Content) -> some View {
        let covered = isCovered ? 1 - max(0, progress.amount) : -min(0, progress.amount)
        content.offset(x: -width * 0.3 * covered)
    }
}
