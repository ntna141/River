#if os(macOS)
import AppKit
import RiverDesign
import SwiftUI

@MainActor @Observable
public final class SwipeProgress {
    public private(set) var isForwarding = false
    public private(set) var hintAmount: CGFloat = 0
    @ObservationIgnored public var canForwardPage = false
    @ObservationIgnored private var amount: CGFloat = 0
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private weak var page: PageContainer?

    public init() {}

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
            hintAmount = 0
            apply()
        } else if amount < 0, canForwardPage {
            self.amount = amount
            if !isForwarding {
                isForwarding = true
            }
            hintAmount = 0
            apply()
        } else {
            hintAmount = amount
        }
    }

    func animatePage(to targetAmount: CGFloat, duration: CFTimeInterval, completion: @escaping @MainActor (_ isFinished: Bool) -> Void) {
        guard let page else {
            completion(true)
            return
        }
        let targetShift = isOpen ? max(0, targetAmount) : 1 + min(0, targetAmount)
        page.animateShift(to: targetShift, duration: duration, completion: completion)
    }

    func clearHint() {
        hintAmount = 0
    }

    public func settle(open: Bool) {
        page?.cancelAnimation()
        isOpen = open
        amount = 0
        isForwarding = false
        hintAmount = 0
        apply()
    }

    public func release() {
        page?.cancelAnimation()
        page = nil
        settle(open: false)
    }

    private func apply() {
        page?.shift = isOpen ? max(0, amount) : 1 + min(0, amount)
    }
}

public struct PageHost<Content: View>: View {
    let content: Content
    let swipe: SwipeProgress
    @Environment(\.paneDragging) private var dragging

    public init(content: Content, swipe: SwipeProgress) {
        self.content = content
        self.swipe = swipe
    }

    public var body: some View {
        PageFrame(content: content.environment(\.paneDragging, dragging), swipe: swipe)
    }
}

private struct PageFrame<Content: View>: NSViewRepresentable {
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
        container.cancelAnimation()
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
    private var animationCompletion: ((Bool) -> Void)?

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
        hosting.safeAreaRegions = []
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

    func animateShift(to target: CGFloat, duration: CFTimeInterval, completion: @escaping @MainActor (_ isFinished: Bool) -> Void) {
        cancelAnimation()
        guard abs(target - shift) > 0.001, window != nil else {
            shift = target
            completion(true)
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
        endAnimation(isFinished: false)
    }

    private func endAnimation(isFinished: Bool) {
        displayLink?.invalidate()
        displayLink = nil
        let completion = animationCompletion
        animationCompletion = nil
        completion?(isFinished)
    }

    @objc private func stepAnimation(_ link: CADisplayLink) {
        let progress = min(max((CACurrentMediaTime() - animationStart) / animationDuration, 0), 1)
        let t = Self.curve.value(at: progress)
        shift = fromShift + (toShift - fromShift) * t
        if progress >= 1 {
            endAnimation(isFinished: true)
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
#endif
