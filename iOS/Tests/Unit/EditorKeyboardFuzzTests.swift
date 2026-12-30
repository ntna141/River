@testable import RiverEditor
import UIKit
import WebKit
import XCTest

private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    mutating func int(below bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }

    mutating func pick<T>(_ items: [T]) -> T {
        items[int(below: items.count)]
    }

    mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }
}

@MainActor
private final class SpyMessageHandler: NSObject, WKScriptMessageHandler {
    weak var webView: EditorWebView?
    var caretMessages: [[String: Any]] = []
    var errors: [String] = []

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        switch kind {
        case "ready":
            webView?.markReady()
        case "caret":
            caretMessages.append(body)
        case "error":
            errors.append(body["message"] as? String ?? "unknown")
        default:
            break
        }
    }
}

@MainActor
private final class OffsetSampler: NSObject {
    private weak var scrollView: UIScrollView?
    private var link: CADisplayLink?
    private(set) var samples: [(CFTimeInterval, CGFloat)] = []

    init(scrollView: UIScrollView) {
        self.scrollView = scrollView
        super.init()
    }

    func start() {
        stop()
        samples.removeAll()
        if let scrollView {
            samples.append((CACurrentMediaTime(), scrollView.contentOffset.y))
        }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        guard let scrollView else { return }
        samples.append((CACurrentMediaTime(), scrollView.contentOffset.y))
    }

    func stop() {
        link?.invalidate()
        link = nil
    }
}

@MainActor
final class EditorKeyboardFuzzTests: XCTestCase {
    private var hostWindow: UIWindow?
    private var hostController: UIViewController?

    override func setUp() async throws {
        try await super.setUp()
        EditorPool.shared.clear()
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first
        else {
            XCTFail("Missing active UIWindowScene")
            return
        }
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        controller.view.backgroundColor = .black
        window.rootViewController = controller
        window.frame = scene.coordinateSpace.bounds
        window.windowLevel = .normal + 1
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        hostWindow = window
        hostController = controller
    }

    override func tearDown() async throws {
        EditorPool.shared.clear()
        hostWindow?.isHidden = true
        hostWindow?.rootViewController = nil
        hostWindow = nil
        hostController = nil
        try await super.tearDown()
    }

    private func attach(_ webView: EditorWebView) {
        guard let root = hostController?.view else { return }
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.frame = root.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.addSubview(webView)
        root.layoutIfNeeded()
    }

    private func makeLongMarkdown(lines count: Int = 55) -> String {
        var lines = [
            "Intro paragraph with **bold text**, *italic*, [River](https://river.app), and $x^2 + 1$.",
            "",
        ]
        for i in 1...count {
            switch i % 6 {
            case 1:
                lines.append("## Section \(i): Heading Example")
            case 2:
                lines.append("> Quoted thought \(i) about smooth keyboard scrolling on iOS.")
            case 3:
                lines.append("- Bullet item \(i) with **emphasis** and `inline code` wrapping cleanly.")
            case 4:
                lines.append("Line \(i): The quick brown fox jumps over the lazy dog while fuzzing scroll offsets.")
            case 5:
                lines.append("Formula $a_\(i)^2 + b_\(i)^2 = c_\(i)^2$ inside paragraph \(i).")
            default:
                lines.append("| Col A | Col B |\n| :--- | ---: |\n| R\(i) | \(i * 10) |")
            }
            lines.append("")
        }
        lines.append("Final bottom line for fuzz verification.")
        return lines.joined(separator: "\n")
    }

    private func postKeyboardWillShow(overlap: CGFloat, duration: Double, curve: UInt) {
        guard let window = hostWindow else { return }
        let frame = CGRect(x: 0, y: window.bounds.maxY - overlap, width: window.bounds.width, height: overlap)
        NotificationCenter.default.post(
            name: UIResponder.keyboardWillShowNotification,
            object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame),
                UIResponder.keyboardAnimationDurationUserInfoKey: duration,
                UIResponder.keyboardAnimationCurveUserInfoKey: curve,
            ]
        )
    }

    private func postKeyboardDidShow(overlap: CGFloat) {
        guard let window = hostWindow else { return }
        let frame = CGRect(x: 0, y: window.bounds.maxY - overlap, width: window.bounds.width, height: overlap)
        NotificationCenter.default.post(
            name: UIResponder.keyboardDidShowNotification,
            object: nil,
            userInfo: [UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame)]
        )
    }

    private func postKeyboardWillHide() {
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil, userInfo: nil)
    }

    private func waitScrollLayout(_ webView: EditorWebView) async {
        for attempt in 0..<600 {
            if webView.bounds.height > 0 && webView.scrollView.contentSize.height > webView.bounds.height * 1.2 {
                break
            }
            if attempt > 0 && attempt.isMultiple(of: 20) {
                webView.setNeedsLayout()
                webView.layoutIfNeeded()
                webView.call("river.view.requestMeasure()")
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        try? await Task.sleep(for: .milliseconds(40))
    }

    private func expectedTargetY(
        webView: EditorWebView,
        top: CGFloat,
        bottom: CGFloat,
        baseY: CGFloat,
        overlap: CGFloat
    ) -> CGFloat {
        let visibleTop: CGFloat = 12
        let visibleBottom = webView.bounds.height - overlap - 76
        var targetY = baseY
        if visibleBottom > visibleTop {
            if bottom > visibleBottom {
                targetY = baseY + bottom - visibleBottom
            } else if top < visibleTop {
                targetY = max(0, baseY + top - visibleTop)
            }
        }
        let insetBottom = max(overlap, webView.scrollView.adjustedContentInset.bottom)
        let maxOffsetY = max(0, webView.scrollView.contentSize.height + insetBottom - webView.bounds.height)
        return min(max(0, targetY), maxOffsetY)
    }

    private func assertSmoothTransition(
        samples: [(CFTimeInterval, CGFloat)],
        startY: CGFloat,
        targetY: CGFloat,
        maxOffsetY: CGFloat,
        context: String
    ) {
        XCTAssertGreaterThanOrEqual(samples.count, 4, "\(context): too few displayLink samples")
        let delta = targetY - startY
        let ys = samples.map(\.1)

        for y in ys {
            XCTAssertGreaterThanOrEqual(y, -1.5, "\(context): negative contentOffset \(y)")
            XCTAssertLessThanOrEqual(y, maxOffsetY + 2.0, "\(context): contentOffset \(y) exceeded max \(maxOffsetY)")
        }

        if abs(delta) < 1.0 {
            let maxDrift = ys.map { abs($0 - startY) }.max() ?? 0
            XCTAssertLessThanOrEqual(maxDrift, 1.0, "\(context): upper-half caret shifted by \(maxDrift)pt")
            return
        }

        let sign: CGFloat = delta > 0 ? 1 : -1
        var maxReversal: CGFloat = 0
        var maxStep: CGFloat = 0
        var intermediateSteps = 0
        for i in 1..<ys.count {
            let step = ys[i] - ys[i - 1]
            let signedStep = step * sign
            if signedStep < -maxReversal {
                maxReversal = -signedStep
            }
            if abs(step) > maxStep {
                maxStep = abs(step)
            }
            let minBound = min(startY, targetY) + abs(delta) * 0.05
            let maxBound = max(startY, targetY) - abs(delta) * 0.05
            if ys[i] > minBound && ys[i] < maxBound {
                intermediateSteps += 1
            }
        }

        XCTAssertLessThanOrEqual(maxReversal, 1.5, "\(context): non-monotonic reversal of \(maxReversal)pt in \(ys)")
        if abs(delta) > 45 {
            XCTAssertGreaterThanOrEqual(intermediateSteps, 2, "\(context): animation teleported without intermediate frames: \(ys)")
            XCTAssertLessThan(maxStep, abs(delta) * 0.85, "\(context): single-frame teleport \(maxStep)pt of \(abs(delta))pt")
        }
        if let finalY = ys.last {
            XCTAssertLessThanOrEqual(abs(finalY - targetY), 2.5, "\(context): finalY=\(finalY) missed targetY=\(targetY)")
        }
    }

    func testEditorPoolReusePreservesKeyboardAnimation() async throws {
        let view1 = EditorPool.shared.take()
        attach(view1)
        await view1.waitUntilReady()
        await view1.load(images: [:], title: "Note One", text: makeLongMarkdown(lines: 45))
        await waitScrollLayout(view1)

        let overlap: CGFloat = 336
        let caretTop = view1.bounds.height - 110
        let caretBottom = caretTop + 24
        let expected1 = expectedTargetY(webView: view1, top: caretTop, bottom: caretBottom, baseY: 0, overlap: overlap)
        XCTAssertGreaterThan(expected1, 150)

        let sampler1 = OffsetSampler(scrollView: view1.scrollView)
        sampler1.start()
        view1.recordCaret(top: caretTop, bottom: caretBottom, scrollY: 0)
        postKeyboardWillShow(overlap: overlap, duration: 0.25, curve: 7)
        try await Task.sleep(for: .milliseconds(700))
        postKeyboardDidShow(overlap: overlap)
        try await Task.sleep(for: .milliseconds(40))
        sampler1.stop()

        let maxY1 = max(0, view1.scrollView.contentSize.height + max(overlap, view1.scrollView.adjustedContentInset.bottom) - view1.bounds.height)
        assertSmoothTransition(samples: sampler1.samples, startY: 0, targetY: expected1, maxOffsetY: maxY1, context: "pool note 1")

        postKeyboardWillHide()
        try await Task.sleep(for: .milliseconds(40))
        EditorPool.shared.recycle(view1)

        let view2 = EditorPool.shared.take()
        XCTAssertTrue(view2 === view1, "Expected EditorPool to reuse recycled EditorWebView")
        attach(view2)
        await view2.waitUntilReady()
        await view2.load(images: [:], title: "Note Two", text: makeLongMarkdown(lines: 45))
        await waitScrollLayout(view2)

        let expected2 = expectedTargetY(webView: view2, top: caretTop, bottom: caretBottom, baseY: 0, overlap: overlap)
        XCTAssertGreaterThan(expected2, 150)
        let sampler2 = OffsetSampler(scrollView: view2.scrollView)
        sampler2.start()
        view2.recordCaret(top: caretTop, bottom: caretBottom, scrollY: 0)
        postKeyboardWillShow(overlap: overlap, duration: 0.25, curve: 7)
        try await Task.sleep(for: .milliseconds(700))
        postKeyboardDidShow(overlap: overlap)
        try await Task.sleep(for: .milliseconds(40))
        sampler2.stop()

        let maxY2 = max(0, view2.scrollView.contentSize.height + max(overlap, view2.scrollView.adjustedContentInset.bottom) - view2.bounds.height)
        assertSmoothTransition(samples: sampler2.samples, startY: 0, targetY: expected2, maxOffsetY: maxY2, context: "pool note 2 after reuse")

        postKeyboardWillHide()
        view2.teardown()
    }

    func testKeyboardScrollAnimationFuzz() async throws {
        let seed = ProcessInfo.processInfo.environment["FUZZ_SEED"].flatMap(UInt64.init) ?? 9001
        let iterations = ProcessInfo.processInfo.environment["FUZZ_ITERS"].flatMap(Int.init) ?? 28
        var rng = SplitMix64(seed: seed)

        let webView = EditorPool.shared.take()
        attach(webView)
        await webView.waitUntilReady()
        await webView.load(images: [:], title: "Scroll Fuzz \(seed)", text: makeLongMarkdown(lines: 60))
        await waitScrollLayout(webView)

        let contentHeight = webView.scrollView.contentSize.height
        let viewHeight = webView.bounds.height
        let naturalMaxScroll = max(0, contentHeight - viewHeight)
        XCTAssertGreaterThan(naturalMaxScroll, 800)

        for step in 0..<iterations {
            let overlap = CGFloat(250 + rng.int(below: 130))
            let duration = 0.16 + rng.unit() * 0.22
            let curve = UInt(rng.pick([0, 1, 2, 3, 7]))
            let startY: CGFloat
            switch step % 4 {
            case 0:
                startY = 0
            case 1:
                startY = CGFloat(rng.unit()) * naturalMaxScroll * 0.5
            case 2:
                startY = naturalMaxScroll
            default:
                startY = CGFloat(rng.unit()) * naturalMaxScroll
            }

            webView.scrollView.setContentOffset(CGPoint(x: 0, y: startY), animated: false)
            try await Task.sleep(for: .milliseconds(20))

            let visibleBottom = viewHeight - overlap - 76
            let caretTop: CGFloat
            let roll = rng.unit()
            if roll < 0.30 {
                caretTop = 24 + CGFloat(rng.unit()) * max(20, visibleBottom - 60)
            } else if roll < 0.85 {
                caretTop = visibleBottom + 20 + CGFloat(rng.unit()) * max(40, viewHeight - visibleBottom - 50)
            } else {
                caretTop = max(0, visibleBottom - 5 + CGFloat(rng.unit()) * 25)
            }
            let caretBottom = caretTop + 24

            let targetY = expectedTargetY(
                webView: webView,
                top: caretTop,
                bottom: caretBottom,
                baseY: startY,
                overlap: overlap
            )
            let insetBottom = max(overlap, webView.scrollView.adjustedContentInset.bottom)
            let maxOffsetY = max(0, webView.scrollView.contentSize.height + insetBottom - viewHeight)

            let sampler = OffsetSampler(scrollView: webView.scrollView)
            sampler.start()
            webView.recordCaret(top: caretTop, bottom: caretBottom, scrollY: startY)
            postKeyboardWillShow(overlap: overlap, duration: duration, curve: curve)

            try await Task.sleep(for: .milliseconds(25))
            webView.scrollView.zoom(to: CGRect(x: 0, y: 0, width: 120, height: 120), animated: true)

            let effectiveWait = curve == 7 ? max(duration, 0.55) : duration
            let waitMs = Int((effectiveWait + 0.20) * 1000)
            try await Task.sleep(for: .milliseconds(waitMs))
            postKeyboardDidShow(overlap: overlap)
            try await Task.sleep(for: .milliseconds(30))
            sampler.stop()

            assertSmoothTransition(
                samples: sampler.samples,
                startY: startY,
                targetY: targetY,
                maxOffsetY: maxOffsetY,
                context: "seed=\(seed) step=\(step) startY=\(Int(startY)) targetY=\(Int(targetY)) overlap=\(Int(overlap)) dur=\(String(format: "%.2f", duration)) curve=\(curve)"
            )

            postKeyboardWillHide()
            try await Task.sleep(for: .milliseconds(25))
        }

        webView.teardown()
    }

    func testAdversarialKeyboardInterruptionsAndCaretWhileOpen() async throws {
        let webView = EditorPool.shared.take()
        attach(webView)
        await webView.waitUntilReady()
        await webView.load(images: [:], title: "Interruption Fuzz", text: makeLongMarkdown(lines: 50))
        await waitScrollLayout(webView)

        let overlap: CGFloat = 336
        let caretTop = webView.bounds.height - 90
        let caretBottom = caretTop + 24

        webView.scrollView.setContentOffset(.zero, animated: false)
        webView.recordCaret(top: caretTop, bottom: caretBottom, scrollY: 0)
        postKeyboardWillShow(overlap: overlap, duration: 0.30, curve: 7)
        try await Task.sleep(for: .milliseconds(70))
        postKeyboardWillHide()
        try await Task.sleep(for: .milliseconds(35))
        let offsetAfterHide = webView.scrollView.contentOffset.y
        try await Task.sleep(for: .milliseconds(260))
        XCTAssertLessThanOrEqual(
            abs(webView.scrollView.contentOffset.y - offsetAfterHide),
            1.0,
            "DisplayLink kept mutating contentOffset after keyboardWillHide"
        )

        webView.scrollView.setContentOffset(.zero, animated: false)
        webView.recordCaret(top: caretTop, bottom: caretBottom, scrollY: 0)
        postKeyboardWillShow(overlap: overlap, duration: 0.25, curve: 7)
        try await Task.sleep(for: .milliseconds(700))
        postKeyboardDidShow(overlap: overlap)

        let openOffset = webView.scrollView.contentOffset.y
        let samplerVisible = OffsetSampler(scrollView: webView.scrollView)
        samplerVisible.start()
        webView.recordCaret(top: 120, bottom: 144, scrollY: openOffset)
        try await Task.sleep(for: .milliseconds(160))
        samplerVisible.stop()
        let maxVisibleDrift = samplerVisible.samples.map { abs($0.1 - openOffset) }.max() ?? 0
        XCTAssertLessThanOrEqual(maxVisibleDrift, 1.0, "Visible caret moved scroll while keyboard already open")

        let occludedTop = webView.bounds.height - overlap - 20
        let occludedBottom = occludedTop + 24
        let expectedOpenTarget = expectedTargetY(
            webView: webView,
            top: occludedTop,
            bottom: occludedBottom,
            baseY: openOffset,
            overlap: overlap
        )
        let samplerOccluded = OffsetSampler(scrollView: webView.scrollView)
        samplerOccluded.start()
        webView.recordCaret(top: occludedTop, bottom: occludedBottom, scrollY: openOffset)
        try await Task.sleep(for: .milliseconds(700))
        samplerOccluded.stop()
        let maxY = max(0, webView.scrollView.contentSize.height + max(overlap, webView.scrollView.adjustedContentInset.bottom) - webView.bounds.height)
        assertSmoothTransition(
            samples: samplerOccluded.samples,
            startY: openOffset,
            targetY: expectedOpenTarget,
            maxOffsetY: maxY,
            context: "caret occluded while keyboard open"
        )

        postKeyboardWillHide()
        try await Task.sleep(for: .milliseconds(30))
        webView.recordCaret(top: caretTop, bottom: caretBottom, scrollY: webView.scrollView.contentOffset.y)
        postKeyboardWillShow(overlap: overlap, duration: 0.30, curve: 7)
        try await Task.sleep(for: .milliseconds(45))
        webView.removeFromSuperview()
        let detachedOffset = webView.scrollView.contentOffset.y
        try await Task.sleep(for: .milliseconds(260))
        XCTAssertLessThanOrEqual(
            abs(webView.scrollView.contentOffset.y - detachedOffset),
            1.0,
            "DisplayLink kept running after EditorWebView detached from window"
        )
        postKeyboardWillHide()
        webView.teardown()
    }

    func testRealIOSWebKitTouchFuzz() async throws {
        let seed = ProcessInfo.processInfo.environment["FUZZ_SEED"].flatMap(UInt64.init) ?? 7007
        let steps = ProcessInfo.processInfo.environment["FUZZ_TOUCH_STEPS"].flatMap(Int.init) ?? 40
        var rng = SplitMix64(seed: seed)

        let spy = SpyMessageHandler()
        let webView = EditorWebView()
        spy.webView = webView
        webView.messages.target = spy
        attach(webView)
        webView.load(URLRequest(url: EditorFiles.page))
        await webView.waitUntilReady()

        let richDoc = """
        Intro line with **bold text**, *italic*, [River](https://river.app), and $x^2 + 1$.

        ## Section Heading

        > Quoted thought about smooth touch focus.

        - Bullet item with **emphasis**

        - [ ] Unchecked task

        | Name | Score |
        | :--- | ---: |
        | Ada | 10 |
        | Bob | 20 |

        ---

        Plain line below horizontal rule.
        """
        await webView.load(images: [:], title: "iOS Touch Fuzz", text: richDoc)
        try await Task.sleep(for: .milliseconds(100))

        let touchPoints = try await webView.evaluateJavaScript("navigator.maxTouchPoints") as? Int ?? 0
        XCTAssertGreaterThan(touchPoints, 0, "Expected real iOS WKWebView maxTouchPoints > 0")

        _ = try await webView.evaluateJavaScript("""
            window.__iosTouch = (opts) => {
              const x = opts.x, y = opts.y, dx = opts.dx || 0, dy = opts.dy || 0;
              let target = opts.selector ? document.querySelector(opts.selector) : document.elementFromPoint(x, y);
              if (!target) target = document.body;
              const makeT = (tx, ty) => ({ identifier: 1, target, clientX: tx, clientY: ty, pageX: tx + window.scrollX, pageY: ty + window.scrollY });
              const startEv = new Event("touchstart", { bubbles: true, cancelable: true });
              const tStart = [makeT(x, y)];
              Object.defineProperty(startEv, "touches", { value: tStart });
              Object.defineProperty(startEv, "targetTouches", { value: tStart });
              Object.defineProperty(startEv, "changedTouches", { value: tStart });
              target.dispatchEvent(startEv);
              if (dx !== 0 || dy !== 0) {
                const moveEv = new Event("touchmove", { bubbles: true, cancelable: true });
                const tMove = [makeT(x + dx, y + dy)];
                Object.defineProperty(moveEv, "touches", { value: tMove });
                Object.defineProperty(moveEv, "targetTouches", { value: tMove });
                Object.defineProperty(moveEv, "changedTouches", { value: tMove });
                target.dispatchEvent(moveEv);
              }
              const endEv = new Event("touchend", { bubbles: true, cancelable: true });
              Object.defineProperty(endEv, "touches", { value: [] });
              Object.defineProperty(endEv, "targetTouches", { value: [] });
              Object.defineProperty(endEv, "changedTouches", { value: [makeT(x + dx, y + dy)] });
              target.dispatchEvent(endEv);
              const v = window.river.view;
              const head = v.state.selection.main.head;
              return { head, line: v.state.doc.lineAt(head).number, hasFocus: v.hasFocus };
            };
            true;
            """)

        spy.caretMessages.removeAll()
        let quoteResult = try await webView.evaluateJavaScript("""
            (() => {
              const v = window.river.view;
              const idx = v.state.doc.toString().indexOf("Quoted thought");
              const expectedLine = v.state.doc.lineAt(idx).number;
              const s = v.domAtPos(idx + 3);
              const e = v.domAtPos(idx + 4);
              const r = document.createRange();
              r.setStart(s.node, s.offset);
              r.setEnd(e.node, e.offset);
              const rect = r.getBoundingClientRect();
              const res = window.__iosTouch({ x: (rect.left + rect.right) / 2, y: (rect.top + rect.bottom) / 2 });
              return { expectedLine, actualLine: res.line };
            })();
            """) as? [String: Any]
        XCTAssertEqual(quoteResult?["actualLine"] as? Int, quoteResult?["expectedLine"] as? Int, "Quote tap below inline math hit wrong line")
        XCTAssertTrue(spy.caretMessages.contains(where: { ($0["focus"] as? Bool) == true }), "Quote tap missed caret focus message")

        let longDoc = makeLongMarkdown(lines: 35)
        await webView.load(images: [:], title: "iOS Touch Random \(seed)", text: longDoc)
        await waitScrollLayout(webView)

        for step in 0..<steps {
            let maxScroll = max(0, webView.scrollView.contentSize.height - webView.bounds.height)
            if rng.unit() < 0.35 && maxScroll > 40 {
                let y = CGFloat(rng.unit()) * maxScroll
                webView.scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
                try await Task.sleep(for: .milliseconds(25))
            }
            if rng.unit() < 0.5 {
                _ = try await webView.evaluateJavaScript("if (document.activeElement instanceof HTMLElement) document.activeElement.blur(); true;")
            }

            let geom = try await webView.evaluateJavaScript("""
                (() => {
                  const tb = document.getElementById("title").getBoundingClientRect().bottom;
                  const b = window.river.view.contentDOM.getBoundingClientRect();
                  return { tb, left: b.left, right: b.right, w: window.innerWidth, h: window.innerHeight };
                })();
                """) as? [String: Any] ?? [:]
            let minY = max(24.0, (geom["tb"] as? Double ?? 80) + 12)
            let maxY = max(minY + 40, (geom["h"] as? Double ?? 800) - 40)
            let y = minY + rng.unit() * (maxY - minY)
            let left = geom["left"] as? Double ?? 20
            let right = geom["right"] as? Double ?? 370
            let width = geom["w"] as? Double ?? 393

            let roll = rng.unit()
            let x: Double
            let dx: Double
            let dy: Double
            let expectDrag: Bool
            if roll < 0.2 {
                x = max(2, left - 10)
                dx = 0
                dy = 0
                expectDrag = false
            } else if roll < 0.4 {
                x = min(width - 2, right + 10)
                dx = 0
                dy = 0
                expectDrag = false
            } else if roll < 0.55 {
                x = left + rng.unit() * max(10, right - left)
                dx = 22
                dy = 12
                expectDrag = true
            } else {
                x = left + rng.unit() * max(10, right - left)
                dx = (rng.unit() - 0.5) * 14
                dy = (rng.unit() - 0.5) * 14
                expectDrag = false
            }

            let hit = try await webView.evaluateJavaScript("""
                (() => {
                  const el = document.elementFromPoint(\(x), \(y));
                  return {
                    excluded: Boolean(el?.closest?.("#title, #cover, a[data-href], input.cm-task")),
                    editable: Boolean(el?.isContentEditable),
                  };
                })();
                """) as? [String: Any] ?? [:]
            let excluded = (hit["excluded"] as? Bool) == true
            let editable = (hit["editable"] as? Bool) == true

            spy.caretMessages.removeAll()
            _ = try await webView.evaluateJavaScript("window.__iosTouch({ x: \(x), y: \(y), dx: \(dx), dy: \(dy) });")
            try await Task.sleep(for: .milliseconds(15))

            XCTAssertTrue(spy.errors.isEmpty, "step \(step) JS errors: \(spy.errors)")
            let focusMsgs = spy.caretMessages.filter { ($0["focus"] as? Bool) == true }
            if expectDrag || excluded {
                XCTAssertTrue(focusMsgs.isEmpty, "step \(step) unexpected focus on drag/excluded target")
            } else {
                guard let last = focusMsgs.last else {
                    XCTFail("step \(step) valid tap missed caret focus at (\(Int(x)), \(Int(y)))")
                    continue
                }
                if !editable {
                    XCTAssertEqual(last["immediate"] as? Bool, true, "step \(step) non-editable tap should set immediate focus")
                }
            }
        }

        webView.teardown()
    }
}
