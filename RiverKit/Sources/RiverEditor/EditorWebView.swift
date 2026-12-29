#if os(macOS)
import AppKit
#else
import UIKit
#endif
import OSLog
import WebKit

private let log = Logger(subsystem: "River", category: "Editor")

package final class EditorWebView: WKWebView {
    struct Loaded: Equatable {
        let images: [String: EditorImage]
        let cover: String?
        let title: String
        let text: String
    }

    let files: EditorFiles
    let messages: MessageRelay
    package var isReady = false
    var isWarmed = false
    var loaded: Loaded?
    var canUndo = false
    var canRedo = false
    var focusesTitle = false
    #if !os(macOS)
    private struct PendingCaret {
        let docTop: CGFloat
        let docBottom: CGFloat
        let baseOffsetY: CGFloat
        let timestamp: CFTimeInterval
    }

    private struct KeyboardScrollAnimation {
        let startY: CGFloat
        let targetY: CGFloat
        let minY: CGFloat
        let startedAt: CFTimeInterval
        let duration: Double
        let deadline: CFTimeInterval
        var hasObservedInFlight: Bool = false
    }

    private static let keyboardToolbarClearance: CGFloat = 76
    private var pendingCaret: PendingCaret?
    private var isKeyboardShown = false
    private var keyboardOverlap: CGFloat = 0
    private var suppressWebKitZoomUntil: CFTimeInterval = 0
    private var keyboardScrollAnimation: KeyboardScrollAnimation?
    private var keyboardDisplayLink: CADisplayLink?
    private var focusFallbackWork: DispatchWorkItem?
    private let keyboardScrollTracker = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    #endif
    private var readyWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var loadWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    init() {
        let files = EditorFiles()
        let messages = MessageRelay()
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(files, forURLScheme: EditorFiles.scheme)
        configuration.userContentController.add(messages, name: "river")
        self.files = files
        self.messages = messages
        super.init(frame: .zero, configuration: configuration)
        #if os(macOS)
        setValue(false, forKey: "drawsBackground")
        allowsMagnification = false
        #else
        isOpaque = false
        backgroundColor = .clear
        scrollView.backgroundColor = .clear
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        removeInputAccessory()
        keyboardScrollTracker.backgroundColor = .clear
        keyboardScrollTracker.isUserInteractionEnabled = false
        addSubview(keyboardScrollTracker)
        installZoomSuppression()
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillShow(_:)), name: UIResponder.keyboardWillShowNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardDidShow(_:)), name: UIResponder.keyboardDidShowNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(keyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil
        )
        #endif
        allowsBackForwardNavigationGestures = false
        #if DEBUG
            isInspectable = true
        #endif
    }

    package required init?(coder: NSCoder) {
        nil
    }

    #if os(macOS)
    package override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard focusesTitle, window != nil else { return }
        focusesTitle = false
        Task { @MainActor in
            guard let window else { return }
            window.makeFirstResponder(self)
            call("river.focusTitle()")
        }
    }
    #else
    fileprivate var shouldSuppressWebKitZoom: Bool {
        keyboardDisplayLink != nil || CACurrentMediaTime() < suppressWebKitZoomUntil
    }

    func recordCaret(
        top: CGFloat,
        bottom: CGFloat,
        scrollY: CGFloat,
        focus: Bool = false,
        immediateFocus: Bool = false
    ) {
        let now = CACurrentMediaTime()
        pendingCaret = PendingCaret(
            docTop: scrollY + top,
            docBottom: scrollY + bottom,
            baseOffsetY: scrollY,
            timestamp: now
        )
        suppressWebKitZoomUntil = max(suppressWebKitZoomUntil, now + 1.5)
        focusFallbackWork?.cancel()
        focusFallbackWork = nil
        if focus, !isKeyboardShown {
            if immediateFocus {
                becomeFirstResponder()
            }
            let delay: TimeInterval = immediateFocus ? 0.06 : 0.03
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.isKeyboardShown, self.window != nil,
                      !self.scrollView.isTracking, !self.scrollView.isDragging
                else { return }
                self.call("river.focusContent()")
                self.becomeFirstResponder()
            }
            focusFallbackWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            return
        }
        guard isKeyboardShown, keyboardOverlap > 0, window != nil,
              !scrollView.isTracking, !scrollView.isDragging,
              keyboardDisplayLink == nil
        else { return }
        let visibleTop: CGFloat = 12
        let visibleBottom = bounds.height - keyboardOverlap - Self.keyboardToolbarClearance
        guard visibleBottom > visibleTop else { return }
        let minOffsetY = -scrollView.adjustedContentInset.top
        var targetY = scrollY
        if bottom > visibleBottom {
            targetY = scrollY + bottom - visibleBottom
        } else if top < visibleTop {
            targetY = max(minOffsetY, scrollY + top - visibleTop)
        } else {
            return
        }
        let insetBottom = max(keyboardOverlap, scrollView.adjustedContentInset.bottom)
        let maxOffsetY = max(minOffsetY, scrollView.contentSize.height + insetBottom - bounds.height)
        targetY = min(max(minOffsetY, targetY), maxOffsetY)
        if abs(targetY - scrollView.contentOffset.y) > 1 {
            startKeyboardScrollAnimation(from: scrollView.contentOffset.y, to: targetY, duration: 0.25, curve: 7)
        }
    }

    @objc private func keyboardWillShow(_ notification: Notification) {
        guard isReady, let window, !scrollView.isTracking, !scrollView.isDragging else { return }
        guard let info = notification.userInfo,
              let endFrame = info[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        else { return }
        let webFrame = convert(bounds, to: window)
        let overlap = max(0, webFrame.maxY - endFrame.minY)
        keyboardOverlap = overlap
        guard overlap > 0 else { return }

        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        let curve = (info[UIResponder.keyboardAnimationCurveUserInfoKey] as? UInt) ?? 7
        let now = CACurrentMediaTime()
        suppressWebKitZoomUntil = max(suppressWebKitZoomUntil, now + max(duration, 0.5) + 0.5)

        let wasShown = isKeyboardShown
        isKeyboardShown = true
        focusFallbackWork?.cancel()
        focusFallbackWork = nil
        guard !wasShown,
              let caret = pendingCaret,
              now - caret.timestamp < 2.0
        else { return }
        pendingCaret = nil

        let visibleTop: CGFloat = 12
        let visibleBottom = bounds.height - overlap - Self.keyboardToolbarClearance
        let minOffsetY = -scrollView.adjustedContentInset.top
        var targetY = caret.baseOffsetY
        if visibleBottom > visibleTop {
            if caret.docBottom - targetY > visibleBottom {
                targetY = caret.docBottom - visibleBottom
            } else if caret.docTop - targetY < visibleTop {
                targetY = max(minOffsetY, caret.docTop - visibleTop)
            }
        }
        let insetBottom = max(overlap, scrollView.adjustedContentInset.bottom)
        let maxOffsetY = max(minOffsetY, scrollView.contentSize.height + insetBottom - bounds.height)
        targetY = min(max(minOffsetY, targetY), maxOffsetY)

        if abs(targetY - caret.baseOffsetY) < 0.5 {
            stopKeyboardScrollAnimation()
            if abs(scrollView.contentOffset.y - targetY) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: targetY), animated: false)
            }
            return
        }
        startKeyboardScrollAnimation(from: caret.baseOffsetY, to: targetY, duration: duration, curve: curve)
    }

    private func startKeyboardScrollAnimation(from startY: CGFloat, to targetY: CGFloat, duration: Double, curve: UInt) {
        stopKeyboardScrollAnimation()
        guard !scrollView.isTracking, !scrollView.isDragging else { return }
        let clampedDuration = max(0.15, duration)
        let options = UIView.AnimationOptions(rawValue: curve << 16)
            .union([.beginFromCurrentState, .overrideInheritedDuration, .overrideInheritedCurve])
        UIView.performWithoutAnimation {
            keyboardScrollTracker.layer.removeAllAnimations()
            keyboardScrollTracker.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        UIView.animate(withDuration: clampedDuration, delay: 0, options: options) {
            self.keyboardScrollTracker.frame = CGRect(x: 0, y: 100, width: 1, height: 1)
        }
        let now = CACurrentMediaTime()
        let effectiveDuration = curve == 7 ? max(clampedDuration, 0.52) : clampedDuration
        keyboardScrollAnimation = KeyboardScrollAnimation(
            startY: startY,
            targetY: targetY,
            minY: -scrollView.adjustedContentInset.top,
            startedAt: now,
            duration: clampedDuration,
            deadline: now + effectiveDuration + 0.15
        )
        let link = CADisplayLink(target: self, selector: #selector(stepKeyboardScroll(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        keyboardDisplayLink = link
    }

    @objc private func stepKeyboardScroll(_ link: CADisplayLink) {
        guard let animation = keyboardScrollAnimation else {
            stopKeyboardScrollAnimation()
            return
        }
        if scrollView.isTracking || scrollView.isDragging || window == nil {
            stopKeyboardScrollAnimation()
            return
        }
        let now = CACurrentMediaTime()
        let hasLayerAnimation = !(keyboardScrollTracker.layer.animationKeys()?.isEmpty ?? true)
        if now >= animation.deadline || !hasLayerAnimation {
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: animation.targetY), animated: false)
            stopKeyboardScrollAnimation()
            return
        }
        if let presentation = keyboardScrollTracker.layer.presentation() {
            let progress = presentation.frame.origin.y / 100
            if !animation.hasObservedInFlight {
                if progress >= 0.99 && now - animation.startedAt < animation.duration * 0.5 {
                    return
                }
                keyboardScrollAnimation?.hasObservedInFlight = true
            }
            let y = max(animation.minY, animation.startY + (animation.targetY - animation.startY) * progress)
            if abs(scrollView.contentOffset.y - y) > 0.1 {
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: y), animated: false)
            }
        }
    }

    private func stopKeyboardScrollAnimation() {
        keyboardDisplayLink?.invalidate()
        keyboardDisplayLink = nil
        keyboardScrollAnimation = nil
        keyboardScrollTracker.layer.removeAllAnimations()
    }

    @objc private func keyboardDidShow(_ notification: Notification) {
        guard isReady, window != nil else { return }
        if keyboardDisplayLink == nil, let animation = keyboardScrollAnimation {
            keyboardScrollAnimation = nil
            if !scrollView.isTracking, !scrollView.isDragging, abs(scrollView.contentOffset.y - animation.targetY) > 1 {
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: animation.targetY), animated: false)
            }
        }
    }

    @objc private func keyboardWillHide(_ notification: Notification) {
        isKeyboardShown = false
        keyboardOverlap = 0
        pendingCaret = nil
        suppressWebKitZoomUntil = 0
        focusFallbackWork?.cancel()
        focusFallbackWork = nil
        stopKeyboardScrollAnimation()
    }

    private func installZoomSuppression() {
        let target = scrollView
        let base: AnyClass = type(of: target)
        let name = NSStringFromClass(base) + "RiverEditor"
        if let subclass = NSClassFromString(name) {
            object_setClass(target, subclass)
            return
        }
        let selector = #selector(UIScrollView.zoom(to:animated:))
        guard let subclass = objc_allocateClassPair(base, name, 0),
              let method = class_getInstanceMethod(base, selector)
        else { return }
        let original = method_getImplementation(method)
        typealias ZoomIMP = @convention(c) (AnyObject, Selector, CGRect, Bool) -> Void
        let callOriginal = unsafeBitCast(original, to: ZoomIMP.self)
        let block: @convention(block) (UIScrollView, CGRect, Bool) -> Void = { scrollView, rect, animated in
            if let webView = scrollView.superview as? EditorWebView, webView.shouldSuppressWebKitZoom {
                return
            }
            callOriginal(scrollView, selector, rect, animated)
        }
        class_addMethod(subclass, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method))
        objc_registerClassPair(subclass)
        object_setClass(target, subclass)
    }

    private func removeInputAccessory() {
        guard let content = scrollView.subviews.first(where: { NSStringFromClass(type(of: $0)).hasPrefix("WKContent") })
        else { return }
        let base: AnyClass = type(of: content)
        let name = NSStringFromClass(base) + "WithoutAccessory"
        if let bare = NSClassFromString(name) {
            object_setClass(content, bare)
            return
        }
        let getter = #selector(getter: UIResponder.inputAccessoryView)
        guard let bare = objc_allocateClassPair(base, name, 0),
              let method = class_getInstanceMethod(UIResponder.self, getter)
        else { return }
        let none: @convention(block) (AnyObject) -> UIView? = { _ in nil }
        class_addMethod(bare, getter, imp_implementationWithBlock(none), method_getTypeEncoding(method))
        objc_registerClassPair(bare)
        object_setClass(content, bare)
    }

    package override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopKeyboardScrollAnimation()
            return
        }
        guard focusesTitle else { return }
        focusesTitle = false
        Task { @MainActor in
            guard window != nil else { return }
            becomeFirstResponder()
            call("river.focusTitle()")
        }
    }
    #endif

    func markReady() {
        isReady = true
        let waiters = Array(readyWaiters.values)
        readyWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    package func waitUntilReady() async {
        guard !isReady else { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if isReady || Task.isCancelled {
                    continuation.resume()
                } else {
                    readyWaiters[id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.readyWaiters.removeValue(forKey: id)?.resume()
            }
        }
    }

    static func imagePayload(_ images: [String: EditorImage]) -> [String: Any] {
        images.mapValues { image in
            var entry: [String: Any] = ["id": image.id]
            if let size = image.size {
                entry["size"] = [size.width, size.height]
            }
            return entry
        }
    }

    package func load(
        images: [String: EditorImage],
        cover: String? = nil,
        title: String,
        text: String,
        joinsTitle: Bool = false,
        bottomInset: CGFloat = 120,
        loadImage: EditorImageLoader? = nil
    ) async {
        files.loadImage = loadImage
        files.images = images
        let state: [String: Any] = [
            "pictures": Self.imagePayload(images),
            "cover": cover ?? "",
            "title": title,
            "text": text,
            "joinsTitle": joinsTitle,
            "bottomInset": Double(bottomInset),
        ]
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume()
                    return
                }
                loadWaiters[id] = continuation
                callAsyncJavaScript("return await river.load(state)", arguments: ["state": state], in: nil, in: .page) { [weak self] result in
                    if case .failure(let error) = result {
                        log.error("river.load failed: \(String(describing: error), privacy: .public)")
                    }
                    self?.loadWaiters.removeValue(forKey: id)?.resume()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.loadWaiters.removeValue(forKey: id)?.resume()
            }
        }
        guard !Task.isCancelled else { return }
        if window != nil {
            isWarmed = true
        }
        loaded = Loaded(images: images, cover: cover, title: title, text: text)
    }

    func resetForReuse() {
        let loads = Array(loadWaiters.values)
        loadWaiters.removeAll()
        for waiter in loads {
            waiter.resume()
        }
        files.reset()
        loaded = nil
        canUndo = false
        canRedo = false
        #if !os(macOS)
        pendingCaret = nil
        isKeyboardShown = false
        keyboardOverlap = 0
        suppressWebKitZoomUntil = 0
        focusFallbackWork?.cancel()
        focusFallbackWork = nil
        stopKeyboardScrollAnimation()
        #endif
        removeFromSuperview()
        call("river.reset()")
    }

    package func teardown() {
        let ready = Array(readyWaiters.values)
        readyWaiters.removeAll()
        for waiter in ready {
            waiter.resume()
        }
        let loads = Array(loadWaiters.values)
        loadWaiters.removeAll()
        for waiter in loads {
            waiter.resume()
        }
        #if !os(macOS)
        focusFallbackWork?.cancel()
        focusFallbackWork = nil
        stopKeyboardScrollAnimation()
        NotificationCenter.default.removeObserver(self)
        #endif
        files.reset()
        messages.target = nil
        navigationDelegate = nil
        configuration.userContentController.removeScriptMessageHandler(forName: "river")
        stopLoading()
        removeFromSuperview()
    }

    #if os(macOS)
    @objc func undo(_ sender: Any?) {
        call("river.undo()")
    }

    @objc func redo(_ sender: Any?) {
        call("river.redo()")
    }

    package override func selectAll(_ sender: Any?) {
        call("river.selectAll()")
    }

    package override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)):
            canUndo
        case #selector(redo(_:)):
            canRedo
        case #selector(selectAll(_:)):
            true
        default:
            super.validateUserInterfaceItem(item)
        }
    }
    #endif

    func call(_ script: String, _ arguments: [String: Any] = [:]) {
        callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
            if case .failure(let error) = result {
                log.error("\(script, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            }
        }
    }
}
