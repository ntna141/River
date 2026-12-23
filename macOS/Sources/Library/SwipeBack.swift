import AppKit
import RiverDesign
import RiverGrid
import RiverUI
import SwiftUI

struct HorizontalScrollRegion: Equatable {
    var frame: CGRect = .zero
    var contentWidth: CGFloat = 0
    var visibleMinX: CGFloat = 0
    var visibleMaxX: CGFloat = 0

    var overflows: Bool {
        contentWidth > (visibleMaxX - visibleMinX) + 1
    }

    func canScroll(in direction: SwipeNavigation.Direction) -> Bool {
        guard overflows else { return false }
        switch direction {
        case .back:
            return visibleMinX > 1
        case .forward:
            return visibleMaxX < contentWidth - 1
        }
    }
}

@MainActor @Observable
final class SwipeProgress {
    private(set) var isForwarding = false
    private(set) var filterAmount: CGFloat = 0
    @ObservationIgnored var canForwardPage = false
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
        if isOpen {
            self.amount = amount
            filterAmount = 0
            apply()
        } else if amount < 0, canForwardPage {
            self.amount = amount
            if !isForwarding {
                isForwarding = true
            }
            filterAmount = 0
            apply()
        } else {
            filterAmount = amount
        }
    }

    func animatePage(to targetAmount: CGFloat, duration: CFTimeInterval = 0.18, completion: @escaping @MainActor () -> Void) {
        guard let page else {
            completion()
            return
        }
        let targetShift = isOpen ? max(0, targetAmount) : 1 + min(0, targetAmount)
        page.animateShift(to: targetShift, duration: duration, completion: completion)
    }

    func cancelPageAnimation() {
        page?.cancelAnimation()
    }

    func clearFilter() {
        filterAmount = 0
    }

    func settle(open: Bool) {
        page?.cancelAnimation()
        isOpen = open
        amount = 0
        isForwarding = false
        filterAmount = 0
        apply()
    }

    func release() {
        page?.cancelAnimation()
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
    let isPageSwipe: (Direction) -> Bool
    let tagBarRegion: HorizontalScrollRegion
    let progress: SwipeProgress
    let finish: (Direction?) -> Void
    let go: (Direction) -> Void

    @MainActor
    final class Coordinator {
        private struct ActiveGesture {
            let direction: Direction
            let tracksPage: Bool
            let isOnTagBar: Bool
            var dx: CGFloat
            var peakTravel: CGFloat
            var lastStep: CGFloat
        }

        private static let normalStart: CGFloat = 3
        private static let normalRatio: CGFloat = 1.25
        private static let normalCommit: CGFloat = 14
        private static let normalFlickTravel: CGFloat = 8
        private static let normalFlickStep: CGFloat = 3
        private static let filterFullTravel: CGFloat = 48
        private static let pageFullTravel: CGFloat = 320
        private static let tagBarStart: CGFloat = 18
        private static let tagBarRatio: CGFloat = 2.0
        private static let tagBarCommit: CGFloat = 64
        private static let tagBarFullTravel: CGFloat = 96

        var parent: SwipeNavigation
        weak var view: NSView?
        private var monitor: Any?
        private var isSettling = false
        private var pending: CGSize?
        private var active: ActiveGesture?
        private var consumeMomentum = false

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
            guard let view, let window = view.window, event.window === window else { return false }
            let x = view.convert(event.locationInWindow, from: nil).x
            guard active != nil || consumeMomentum || (x >= view.bounds.minX && x <= view.bounds.maxX) else {
                return false
            }
            if event.type == .scrollWheel {
                if !event.momentumPhase.isEmpty {
                    if consumeMomentum {
                        if event.momentumPhase == .ended || event.momentumPhase == .cancelled {
                            consumeMomentum = false
                        }
                        return true
                    }
                    return false
                }
                if event.phase == .began || event.phase == .mayBegin {
                    consumeMomentum = false
                }
                if active != nil {
                    return updateGesture(event)
                }
            }
            guard parent.canGoBack || parent.canGoForward, !isSettling else { return false }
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

        private func pointInHost(for event: NSEvent) -> CGPoint? {
            guard let view else { return nil }
            let local = view.convert(event.locationInWindow, from: nil)
            return view.isFlipped ? local : CGPoint(x: local.x, y: view.bounds.height - local.y)
        }

        private func isInTagBar(at event: NSEvent) -> Bool {
            guard let point = pointInHost(for: event), !parent.tagBarRegion.frame.isEmpty else { return false }
            return parent.tagBarRegion.frame.contains(point)
        }

        private func scrollsSideways(at event: NSEvent, direction: Direction) -> Bool {
            if isInTagBar(at: event), parent.tagBarRegion.canScroll(in: direction) {
                return true
            }
            var view = event.window?.contentView?.hitTest(event.locationInWindow)
            while let current = view {
                if let card = current as? GridCardView,
                   card.canScrollTags(at: event.locationInWindow, forward: direction == .forward) {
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

        private func go(_ direction: Direction) -> Bool {
            guard direction == .back ? parent.canGoBack : parent.canGoForward else { return false }
            parent.go(direction)
            return true
        }

        private func signedDelta(_ value: CGFloat, event: NSEvent) -> CGFloat {
            event.isDirectionInvertedFromDevice ? value : -value
        }

        private func progressAmount(for gesture: ActiveGesture, travel: CGFloat) -> CGFloat {
            let full: CGFloat = if gesture.tracksPage {
                Self.pageFullTravel
            } else if gesture.isOnTagBar {
                Self.tagBarFullTravel
            } else {
                Self.filterFullTravel
            }
            let normalized = max(0, min(1, travel / full))
            return gesture.direction == .back ? normalized : -normalized
        }

        private func updateGesture(_ event: NSEvent) -> Bool {
            guard var gesture = active else { return false }
            switch event.phase {
            case .changed, .began:
                let step = signedDelta(event.scrollingDeltaX, event: event)
                gesture.dx += event.scrollingDeltaX
                let signed = signedDelta(gesture.dx, event: event)
                let travel = gesture.direction == .back ? signed : -signed
                gesture.lastStep = gesture.direction == .back ? step : -step
                if travel > gesture.peakTravel {
                    gesture.peakTravel = travel
                }
                active = gesture
                parent.progress.track(progressAmount(for: gesture, travel: travel))
                return true
            case .ended:
                let signed = signedDelta(gesture.dx, event: event)
                let travel = gesture.direction == .back ? signed : -signed
                let didCommit: Bool
                if gesture.isOnTagBar {
                    didCommit = travel >= Self.tagBarCommit
                        || (gesture.peakTravel >= Self.tagBarCommit && travel >= gesture.peakTravel * 0.6)
                } else {
                    didCommit = travel >= Self.normalCommit
                        || (gesture.peakTravel >= Self.normalCommit && travel >= gesture.peakTravel * 0.4)
                        || (travel >= Self.normalFlickTravel && gesture.lastStep >= Self.normalFlickStep)
                }
                active = nil
                consumeMomentum = true
                completeGesture(gesture, committed: didCommit)
                return true
            case .cancelled:
                active = nil
                consumeMomentum = true
                completeGesture(gesture, committed: false)
                return true
            default:
                active = nil
                completeGesture(gesture, committed: false)
                return false
            }
        }

        private func completeGesture(_ gesture: ActiveGesture, committed: Bool) {
            if !gesture.tracksPage {
                parent.progress.clearFilter()
                parent.finish(committed ? gesture.direction : nil)
                return
            }
            isSettling = true
            let targetAmount: CGFloat = committed ? (gesture.direction == .back ? 1 : -1) : 0
            let duration: CFTimeInterval = committed ? 0.18 : 0.16
            parent.progress.animatePage(to: targetAmount, duration: duration) { [weak self] in
                guard let self else { return }
                self.isSettling = false
                self.parent.finish(committed ? gesture.direction : nil)
            }
        }

        private func track(_ event: NSEvent) -> Bool {
            guard event.momentumPhase.isEmpty, NSEvent.isSwipeTrackingFromScrollEventsEnabled else { return false }
            if event.phase == .mayBegin || (event.phase == .began && pending == nil) {
                pending = .zero
            }
            guard var moved = pending, event.phase == .began || event.phase == .changed || event.phase == .mayBegin else {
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
            let signed = signedDelta(moved.width, event: event)
            let onTagBar = isInTagBar(at: event)
            if abs(moved.width) >= Self.normalStart {
                let candidate: Direction = signed > 0 ? .back : .forward
                if scrollsSideways(at: event, direction: candidate) {
                    pending = nil
                    return false
                }
            }
            let startThreshold = onTagBar ? Self.tagBarStart : Self.normalStart
            let ratio = onTagBar ? Self.tagBarRatio : Self.normalRatio
            guard abs(moved.width) >= startThreshold, abs(moved.width) > abs(moved.height) * ratio else { return false }
            pending = nil
            let direction: Direction = signed > 0 ? .back : .forward
            guard direction == .back ? parent.canGoBack : parent.canGoForward else { return false }
            guard !scrollsSideways(at: event, direction: direction) else { return false }
            let tracksPage = parent.isPageSwipe(direction)
            let travel = direction == .back ? signed : -signed
            let step = signedDelta(event.scrollingDeltaX, event: event)
            let gesture = ActiveGesture(
                direction: direction,
                tracksPage: tracksPage,
                isOnTagBar: onTagBar,
                dx: moved.width,
                peakTravel: max(0, travel),
                lastStep: direction == .back ? step : -step
            )
            active = gesture
            parent.progress.track(progressAmount(for: gesture, travel: travel))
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

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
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
        container.update(rootView: AnyView(content))
        swipe.attach(container)
    }

    static func dismantleNSView(_ container: PageContainer, coordinator: SwipeProgress) {
        coordinator.detach(container)
        container.update(rootView: AnyView(EmptyView()))
    }
}

@MainActor @Observable
private final class PageInsets {
    var top: CGFloat = 0
}

private struct PageInsetView: View {
    let insets: PageInsets
    let content: AnyView

    var body: some View {
        content
            .padding(.top, insets.top)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.page)
    }
}

@MainActor
final class PageContainer: NSView {
    private static let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.23, y: 1), endControlPoint: UnitPoint(x: 0.32, y: 1))

    private let insets = PageInsets()
    private let hosting: NSHostingView<PageInsetView>
    private let edge = NSView()
    private let gradient = CAGradientLayer()
    private var displayLink: CADisplayLink?
    private var animationStart: CFTimeInterval = 0
    private var animationDuration: CFTimeInterval = 0.18
    private var fromShift: CGFloat = 0
    private var toShift: CGFloat = 0
    private var animationCompletion: (() -> Void)?

    var shift: CGFloat = 0 {
        didSet {
            if shift != oldValue {
                place()
            }
        }
    }

    init(rootView: AnyView) {
        hosting = NSHostingView(rootView: PageInsetView(insets: insets, content: rootView))
        hosting.sizingOptions = []
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        edge.wantsLayer = true
        edge.isHidden = true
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

    func update(rootView: AnyView) {
        hosting.rootView = PageInsetView(insets: insets, content: rootView)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        place()
    }

    override func layout() {
        super.layout()
        place()
    }

    func animateShift(to target: CGFloat, duration: CFTimeInterval, completion: @escaping @MainActor () -> Void) {
        cancelAnimation()
        guard abs(target - shift) > 0.001, window != nil else {
            shift = target
            completion()
            return
        }
        fromShift = shift
        toShift = target
        animationDuration = max(duration, 0.01)
        animationStart = CACurrentMediaTime()
        animationCompletion = completion
        let link = displayLink(target: self, selector: #selector(stepAnimation))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func cancelAnimation() {
        displayLink?.invalidate()
        displayLink = nil
        animationCompletion = nil
    }

    @objc private func stepAnimation(_ link: CADisplayLink) {
        let progress = min(max((CACurrentMediaTime() - animationStart) / animationDuration, 0), 1)
        let t = Self.curve.value(at: progress)
        shift = fromShift + (toShift - fromShift) * t
        if progress >= 1 {
            let completion = animationCompletion
            cancelAnimation()
            completion?()
        }
    }

    private func topInset() -> CGFloat {
        guard let window else { return 0 }
        let topPoint = NSPoint(x: 0, y: isFlipped ? 0 : bounds.height)
        let topInWindow = convert(topPoint, to: nil).y
        return max(0, (topInWindow - window.contentLayoutRect.maxY).rounded())
    }

    private func place() {
        let top = topInset()
        if insets.top != top {
            insets.top = top
        }
        let x = (shift * bounds.width).rounded()
        hosting.frame = NSRect(x: x, y: 0, width: bounds.width, height: bounds.height)
        edge.frame = NSRect(x: x - 16, y: 0, width: 16, height: bounds.height)
        edge.isHidden = shift <= 0.001
        gradient.frame = edge.bounds
    }
}
