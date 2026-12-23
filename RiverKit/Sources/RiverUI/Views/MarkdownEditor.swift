#if os(macOS)
import AppKit
public typealias PlatformView = NSView
#else
import UIKit
public typealias PlatformView = UIView
#endif
import OSLog
import RiverLibrary
import SwiftUI
import UniformTypeIdentifiers
import WebKit

private let log = Logger(subsystem: "River", category: "Editor")

public struct EditorPicture: Equatable, Sendable {
    public let file: FileInfo
    public let size: CGSize?

    public init(file: FileInfo, size: CGSize?) {
        self.file = file
        self.size = size
    }

    public var cacheKey: String {
        if let crop = file.crop {
            return "\(file.id.rawValue)-\(crop.x)-\(crop.y)-\(crop.width)-\(crop.height)"
        }
        return file.id.rawValue
    }

    @concurrent
    public static func pictures(of item: Item.ID, in library: Library) async -> [String: EditorPicture] {
        let files = (try? await library.files(of: item)) ?? []
        return Dictionary(
            files.filter { UTType($0.type)?.conforms(to: .image) == true }
                .map { ($0.name, EditorPicture(file: $0, size: $0.imageShape()?.size)) },
            uniquingKeysWith: { first, _ in first }
        )
    }
}

@MainActor
public struct PreparedArticle {
    public nonisolated let id: UUID
    public nonisolated let entry: LibraryEntry
    public nonisolated let initial: (text: String, version: Data)?
    public nonisolated let isGone: Bool
    public nonisolated let pictures: [String: EditorPicture]
    public let webView: EditorWebView?

    public init(
        id: UUID,
        entry: LibraryEntry,
        initial: (text: String, version: Data)?,
        isGone: Bool,
        pictures: [String: EditorPicture],
        webView: EditorWebView?
    ) {
        self.id = id
        self.entry = entry
        self.initial = initial
        self.isGone = isGone
        self.pictures = pictures
        self.webView = webView
    }
}

@MainActor
public struct MarkdownEditor {
    @MainActor
    public final class Controller {
        public struct Place: Sendable {
            let isInTitle: Bool
            let anchor: Int
            let head: Int
            let top: Double
        }

        fileprivate weak var view: EditorWebView?

        public init() {}

        #if os(macOS)
        public struct FindQuery: Equatable {
            public var text = ""
            public var matchCase = false
            public var wholeWord = false

            public init() {}
        }

        public func find(_ query: FindQuery, step: Int, refresh: Bool, result: @escaping (Int, Int) -> Void) {
            view?.callAsyncJavaScript(
                "return river.find(query, step, refresh, options)",
                arguments: [
                    "query": query.text, "step": step, "refresh": refresh,
                    "options": ["matchCase": query.matchCase, "wholeWord": query.wholeWord],
                ], in: nil, in: .page
            ) { response in
                guard case .success(let value) = response, let counts = value as? [Int], counts.count == 2 else { return }
                result(counts[0], counts[1])
            }
        }

        public func endFind() {
            guard let view else { return }
            view.window?.makeFirstResponder(view)
            view.call("river.endFind()")
        }
        #else
        public func endEditing() {
            view?.endEditing(true)
        }
        #endif

        public func place() async -> Place? {
            guard let view else { return nil }
            let script = """
                const field = document.getElementById("title")
                const inTitle = document.activeElement === field
                const selection = river.view.state.selection.main
                return {
                    inTitle,
                    anchor: inTitle ? field.selectionStart : selection.anchor,
                    head: inTitle ? field.selectionEnd : selection.head,
                    top: window.scrollY,
                }
                """
            let found = try? await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
            guard let values = found as? [String: Any],
                  let isInTitle = values["inTitle"] as? Bool,
                  let anchor = values["anchor"] as? Int,
                  let head = values["head"] as? Int,
                  let top = values["top"] as? Double
            else { return nil }
            return Place(isInTitle: isInTitle, anchor: anchor, head: head, top: top)
        }

        public func focus(at place: Place) {
            guard let view else { return }
            #if os(macOS)
            view.window?.makeFirstResponder(view)
            #else
            view.becomeFirstResponder()
            #endif
            let script = """
                if (place.inTitle) {
                    const field = document.getElementById("title")
                    field.focus({ preventScroll: true })
                    field.setSelectionRange(Math.min(place.anchor, field.value.length), Math.min(place.head, field.value.length))
                } else {
                    const length = river.view.state.doc.length
                    river.focus(false)
                    river.view.dispatch({ selection: { anchor: Math.min(place.anchor, length), head: Math.min(place.head, length) } })
                }
                window.scrollTo(0, place.top)
                """
            view.call(script, ["place": ["inTitle": place.isInTitle, "anchor": place.anchor, "head": place.head, "top": place.top]])
        }

        public func focus() {
            guard let view else { return }
            #if os(macOS)
            view.window?.makeFirstResponder(view)
            #else
            view.recordCaret(top: 0, bottom: 40, scrollY: 0)
            view.becomeFirstResponder()
            #endif
            view.call("river.focus(true)")
        }

        public func focusEnd() {
            guard let view else { return }
            #if os(macOS)
            view.window?.makeFirstResponder(view)
            #else
            let height = view.scrollView.contentSize.height
            let scrollY = view.scrollView.contentOffset.y
            view.recordCaret(top: max(0, height - 140 - scrollY), bottom: max(20, height - 110 - scrollY), scrollY: scrollY)
            view.becomeFirstResponder()
            #endif
            view.call("river.focus(false); river.view.dispatch({ selection: { anchor: river.view.state.doc.length }, scrollIntoView: true })")
        }

        public func focusTitle() {
            guard let view else { return }
            #if os(macOS)
            view.window?.makeFirstResponder(view)
            #else
            view.recordCaret(top: 0, bottom: 48, scrollY: 0)
            view.becomeFirstResponder()
            #endif
            view.call("river.focusTitle()")
        }

        public func wrap(_ mark: String) {
            view?.call("river.wrap(mark)", ["mark": mark])
        }

        func color(_ kind: String, _ color: String) {
            view?.call("river.color(kind, color)", ["kind": kind, "color": color])
        }

        public func link() {
            view?.call("river.link()")
        }

        public func prefix(_ mark: String) {
            view?.call("river.prefix(mark)", ["mark": mark])
        }
    }

    @MainActor
    public final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var editor: MarkdownEditor
        weak var view: EditorWebView?
        private var isShown = false
        private var isLoadingInitial = false
        private var shownText: String?
        private var shownTitle: String?
        private var shownPictures: [String: EditorPicture]?
        private var shownCover: String?
        private var textVersion = 0
        private var titleVersion = 0

        init(editor: MarkdownEditor) {
            self.editor = editor
        }

        func attach(_ view: EditorWebView) {
            self.view = view
            view.messages.target = self
            view.navigationDelegate = self
            if let loaded = view.loaded {
                shownPictures = loaded.pictures
                shownCover = loaded.cover
                shownTitle = loaded.title
                shownText = loaded.text
                textVersion = 0
                titleVersion = 0
                isShown = true
                isLoadingInitial = false
                update()
            } else if view.isReady {
                restart()
            }
        }

        public func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let kind = body["kind"] as? String, let view else { return }
            switch kind {
            case "ready":
                view.markReady()
                restart()
            case "text":
                guard let typed = (body["text"] as? String).map(Self.native), let version = body["version"] as? Int else { return }
                textVersion = version
                shownText = typed
                if editor.text != typed {
                    editor.text = typed
                }
            case "title":
                guard let typed = (body["title"] as? String).map(Self.native), let version = body["version"] as? Int else { return }
                titleVersion = version
                shownTitle = typed
                if editor.title != typed {
                    editor.title = typed
                }
            case "history":
                view.canUndo = body["canUndo"] as? Bool ?? false
                view.canRedo = body["canRedo"] as? Bool ?? false
            case "open":
                if let link = (body["url"] as? String).flatMap(URL.init(string:)),
                   ["http", "https", "mailto"].contains(link.scheme?.lowercased()) {
                    #if os(macOS)
                    NSWorkspace.shared.open(link)
                    #else
                    UIApplication.shared.open(link)
                    #endif
                }
            case "openCover":
                editor.openCover?()
            case "caret":
                #if !os(macOS)
                if let top = body["top"] as? Double,
                   let bottom = body["bottom"] as? Double,
                   let scrollY = body["scrollY"] as? Double {
                    let focus = body["focus"] as? Bool == true
                    let immediate = body["immediate"] as? Bool == true
                    view.recordCaret(
                        top: CGFloat(top),
                        bottom: CGFloat(bottom),
                        scrollY: CGFloat(scrollY),
                        focus: focus,
                        immediateFocus: immediate
                    )
                }
                #endif
            case "error":
                log.error("the editor page failed: \(body["message"] as? String ?? "", privacy: .public)")
            default:
                break
            }
        }

        public func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.request.url == EditorFiles.page ? .allow : .cancel
        }

        public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            view?.isReady = false
            view?.isWarmed = false
            view?.loaded = nil
            isLoadingInitial = false
            isShown = false
            webView.load(URLRequest(url: EditorFiles.page))
        }

        func update() {
            guard let view else { return }
            view.files.library = editor.library
            view.files.loadThumbnail = editor.loadThumbnail
            view.files.pictures = editor.pictures
            guard view.isReady else { return }
            if !isShown {
                guard editor.isLoaded, editor.arePicturesLoaded, !isLoadingInitial else { return }
                isLoadingInitial = true
                let pictures = editor.pictures
                let cover = editor.coverPicture
                let title = editor.title
                let text = editor.text
                let bottomInset = editor.bottomInset
                let library = editor.library
                let loadThumbnail = editor.loadThumbnail
                Task { @MainActor [weak self, weak view] in
                    guard let self, let view, self.view === view else { return }
                    await view.load(
                        pictures: pictures, cover: cover, title: title, text: text,
                        bottomInset: bottomInset, library: library, loadThumbnail: loadThumbnail
                    )
                    guard self.view === view, view.isReady else { return }
                    self.shownPictures = pictures
                    self.shownCover = cover
                    self.shownTitle = title
                    self.shownText = text
                    self.textVersion = 0
                    self.titleVersion = 0
                    self.isLoadingInitial = false
                    self.isShown = true
                    self.editor.shown()
                    self.update()
                }
                return
            }
            if editor.pictures != shownPictures || editor.coverPicture != shownCover {
                shownPictures = editor.pictures
                shownCover = editor.coverPicture
                view.call(
                    "river.show(pictures, cover)",
                    ["pictures": EditorWebView.picturePayload(editor.pictures), "cover": editor.coverPicture ?? ""]
                )
            }
            guard editor.isLoaded else { return }
            if editor.title != shownTitle {
                shownTitle = editor.title
                view.call("river.setTitle(title, basedOn)", ["title": editor.title, "basedOn": titleVersion])
            }
            if editor.text != shownText {
                shownText = editor.text
                view.call("river.set(text, basedOn)", ["text": editor.text, "basedOn": textVersion])
            }
        }

        private func restart() {
            shownText = nil
            shownTitle = nil
            shownPictures = nil
            shownCover = nil
            textVersion = 0
            titleVersion = 0
            isShown = false
            isLoadingInitial = false
            view?.loaded = nil
            view?.canUndo = false
            view?.canRedo = false
            update()
        }

        private static func native(_ bridged: String) -> String {
            var text = bridged
            text.makeContiguousUTF8()
            return text
        }
    }

    @Binding public var text: String
    @Binding public var title: String
    public let isLoaded: Bool
    public let arePicturesLoaded: Bool
    public let pictures: [String: EditorPicture]
    public let coverPicture: String?
    public let openCover: (() -> Void)?
    public let bottomInset: CGFloat
    public let library: Library?
    public let loadThumbnail: (@Sendable (FileID, Int) async -> (data: Data, type: String)?)?
    public let controller: Controller
    public let prepared: EditorWebView?
    public let shown: () -> Void

    public init(
        text: Binding<String>,
        title: Binding<String>,
        isLoaded: Bool,
        arePicturesLoaded: Bool,
        pictures: [String: EditorPicture],
        coverPicture: String? = nil,
        openCover: (() -> Void)? = nil,
        bottomInset: CGFloat = 120,
        library: Library? = nil,
        loadThumbnail: (@Sendable (FileID, Int) async -> (data: Data, type: String)?)? = nil,
        controller: Controller,
        prepared: EditorWebView?,
        shown: @escaping () -> Void
    ) {
        _text = text
        _title = title
        self.isLoaded = isLoaded
        self.arePicturesLoaded = arePicturesLoaded
        self.pictures = pictures
        self.coverPicture = coverPicture
        self.openCover = openCover
        self.bottomInset = bottomInset
        self.library = library
        self.loadThumbnail = loadThumbnail
        self.controller = controller
        self.prepared = prepared
        self.shown = shown
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(editor: self)
    }

    fileprivate func makeEditorView(coordinator: Coordinator) -> EditorWebView {
        let view = prepared ?? EditorPool.shared.take()
        controller.view = view
        coordinator.attach(view)
        return view
    }

    fileprivate func updateEditorView(_ view: EditorWebView, coordinator: Coordinator) {
        coordinator.editor = self
        controller.view = view
        coordinator.update()
    }

    fileprivate static func dismantleEditorView(_ view: EditorWebView, coordinator: Coordinator) {
        if coordinator.editor.controller.view === view {
            coordinator.editor.controller.view = nil
        }
        if coordinator.view === view {
            coordinator.view = nil
        }
        EditorPool.shared.recycle(view)
    }
}

#if os(macOS)
extension MarkdownEditor: NSViewRepresentable {
    public func makeNSView(context: Context) -> EditorWebView {
        makeEditorView(coordinator: context.coordinator)
    }

    public func updateNSView(_ view: EditorWebView, context: Context) {
        updateEditorView(view, coordinator: context.coordinator)
    }

    public static func dismantleNSView(_ view: EditorWebView, coordinator: Coordinator) {
        dismantleEditorView(view, coordinator: coordinator)
    }
}
#else
extension MarkdownEditor: UIViewRepresentable {
    public func makeUIView(context: Context) -> EditorWebView {
        makeEditorView(coordinator: context.coordinator)
    }

    public func updateUIView(_ view: EditorWebView, context: Context) {
        updateEditorView(view, coordinator: context.coordinator)
    }

    public static func dismantleUIView(_ view: EditorWebView, coordinator: Coordinator) {
        view.endEditing(true)
        dismantleEditorView(view, coordinator: coordinator)
    }
}
#endif

@MainActor
public final class EditorStage {
    fileprivate weak var container: PlatformView?
    private var staged: EditorWebView?

    public init() {}

    public func attach(_ view: PlatformView) {
        guard container !== view else { return }
        container = view
        if let staged, staged.superview !== view {
            mount(staged, in: view)
        }
        EditorPool.shared.attach(self)
    }

    public func detach(_ view: PlatformView) {
        guard container === view else { return }
        container = nil
        EditorPool.shared.detach(self)
    }

    public func stage(_ webView: EditorWebView) {
        if let previous = staged, previous !== webView {
            EditorPool.shared.recycle(previous)
        }
        staged = webView
        guard let container else { return }
        if webView.superview !== container {
            mount(webView, in: container)
        } else if webView.frame != container.bounds {
            webView.frame = container.bounds
        }
    }

    public func holdSpare(_ webView: EditorWebView) {
        guard staged == nil, let container else { return }
        if webView.superview !== container {
            mount(webView, in: container)
        } else if webView.frame != container.bounds {
            webView.frame = container.bounds
        }
    }

    public func release(_ webView: EditorWebView) {
        if staged === webView {
            staged = nil
        }
        webView.removeFromSuperview()
    }

    public func discard(_ webView: EditorWebView) {
        if staged === webView {
            staged = nil
        }
        EditorPool.shared.recycle(webView)
    }

    private func mount(_ webView: EditorWebView, in container: PlatformView) {
        webView.frame = container.bounds
        #if os(macOS)
        webView.autoresizingMask = [.width, .height]
        #else
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        #endif
        container.addSubview(webView)
    }
}

#if os(macOS)
public struct StageHost: NSViewRepresentable {
    public final class Container: NSView {
        public override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        public override func layout() {
            super.layout()
            if bounds.width > 0, bounds.height > 0 {
                EditorPool.shared.warmIfNeeded()
            }
        }
    }

    public let stage: EditorStage

    public init(stage: EditorStage) {
        self.stage = stage
    }

    public func makeCoordinator() -> EditorStage {
        stage
    }

    public func makeNSView(context: Context) -> Container {
        let view = Container()
        view.wantsLayer = true
        stage.attach(view)
        return view
    }

    public func updateNSView(_ view: Container, context: Context) {
        stage.attach(view)
    }

    public static func dismantleNSView(_ view: Container, coordinator: EditorStage) {
        coordinator.detach(view)
        for subview in view.subviews {
            subview.removeFromSuperview()
        }
    }
}
#else
public struct StageHost: UIViewRepresentable {
    public final class Container: UIView {
        public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            nil
        }

        public override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.width > 0, bounds.height > 0 {
                EditorPool.shared.warmIfNeeded()
            }
        }
    }

    public let stage: EditorStage

    public init(stage: EditorStage) {
        self.stage = stage
    }

    public func makeCoordinator() -> EditorStage {
        stage
    }

    public func makeUIView(context: Context) -> Container {
        let view = Container()
        view.isUserInteractionEnabled = false
        stage.attach(view)
        return view
    }

    public func updateUIView(_ view: Container, context: Context) {
        stage.attach(view)
    }

    public static func dismantleUIView(_ view: Container, coordinator: EditorStage) {
        coordinator.detach(view)
        for subview in view.subviews {
            subview.removeFromSuperview()
        }
    }
}
#endif

@MainActor
public final class EditorPool: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    public static let shared = EditorPool()

    private weak var hostStage: EditorStage?
    private weak var active: EditorWebView?
    private var spare: EditorWebView?
    private var prepareTask: Task<Void, Never>?

    public func attach(_ stage: EditorStage) {
        hostStage = stage
        if let spare {
            stage.holdSpare(spare)
            warmIfNeeded()
        }
    }

    public func detach(_ stage: EditorStage) {
        if hostStage === stage {
            hostStage = nil
        }
    }

    public func prepareDeferred() {
        guard spare == nil, active == nil, prepareTask == nil else { return }
        prepareTask = Task { @MainActor in
            await Task.yield()
            prepareTask = nil
            guard !Task.isCancelled else { return }
            prepare()
        }
    }

    public func prepare() {
        prepareTask?.cancel()
        prepareTask = nil
        guard spare == nil, active == nil, canPrepareSpare else { return }
        let view = EditorWebView()
        view.messages.target = self
        view.navigationDelegate = self
        hostStage?.holdSpare(view)
        view.load(URLRequest(url: EditorFiles.page))
        spare = view
    }

    public func take() -> EditorWebView {
        prepareTask?.cancel()
        prepareTask = nil
        if let view = spare {
            spare = nil
            active = view
            return view
        }
        let view = EditorWebView()
        view.messages.target = self
        view.navigationDelegate = self
        view.load(URLRequest(url: EditorFiles.page))
        active = view
        return view
    }

    public func keep(_ controller: MarkdownEditor.Controller) {
        if let view = controller.view, active === view {
            active = nil
        }
        prepareDeferred()
    }

    public func recycle(_ view: EditorWebView) {
        if active === view {
            active = nil
        }
        guard view !== spare else { return }
        guard view.isReady, spare == nil, canRecycleSpare else {
            view.teardown()
            return
        }
        view.resetForReuse()
        view.messages.target = self
        view.navigationDelegate = self
        spare = view
        hostStage?.holdSpare(view)
        warmIfNeeded()
    }

    public func clear() {
        prepareTask?.cancel()
        prepareTask = nil
        spare?.teardown()
        spare = nil
    }

    public func warmIfNeeded() {
        guard let view = spare, view.isReady, !view.isWarmed,
              view.window != nil, view.bounds.width > 0, view.bounds.height > 0
        else { return }
        view.isWarmed = true
        view.call("return await river.painted()")
    }

    private var canPrepareSpare: Bool {
        #if os(macOS)
        !NSApp.isHidden && (hostStage?.container?.window != nil || NSApp.windows.contains(where: \.isVisible))
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }

    private var canRecycleSpare: Bool {
        #if os(macOS)
        !NSApp.isHidden && (hostStage?.container?.window != nil || NSApp.windows.contains(where: \.isVisible))
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }

    public func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        switch kind {
        case "ready":
            if let view = message.webView as? EditorWebView {
                view.markReady()
                if view === spare {
                    warmIfNeeded()
                }
            }
        case "error":
            log.error("the editor page failed: \(body["message"] as? String ?? "", privacy: .public)")
        default:
            break
        }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if let view = webView as? EditorWebView {
            if view === spare {
                clear()
                return
            }
            view.isReady = false
            view.isWarmed = false
            view.loaded = nil
        }
        webView.load(URLRequest(url: EditorFiles.page))
    }
}

public final class EditorWebView: WKWebView {
    public struct Loaded: Equatable {
        public let pictures: [String: EditorPicture]
        public let cover: String?
        public let title: String
        public let text: String
    }

    public let files: EditorFiles
    public let messages: MessageRelay
    public var isReady = false
    public var isWarmed = false
    public var loaded: Loaded?
    public var canUndo = false
    public var canRedo = false
    public var focusesTitle = false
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

    public init() {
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

    public required init?(coder: NSCoder) {
        nil
    }

    #if os(macOS)
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override func viewDidMoveToWindow() {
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

    public func recordCaret(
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

    public override func didMoveToWindow() {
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

    public func markReady() {
        isReady = true
        let waiters = Array(readyWaiters.values)
        readyWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    public func waitUntilReady() async {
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

    public static func picturePayload(_ pictures: [String: EditorPicture]) -> [String: Any] {
        pictures.mapValues { picture in
            var entry: [String: Any] = ["id": picture.cacheKey]
            if let size = picture.size {
                entry["size"] = [size.width, size.height]
            }
            return entry
        }
    }

    public func load(
        pictures: [String: EditorPicture],
        cover: String? = nil,
        title: String,
        text: String,
        bottomInset: CGFloat = 120,
        library: Library? = nil,
        loadThumbnail: (@Sendable (FileID, Int) async -> (data: Data, type: String)?)? = nil
    ) async {
        files.library = library
        files.loadThumbnail = loadThumbnail
        files.pictures = pictures
        let state: [String: Any] = [
            "pictures": Self.picturePayload(pictures),
            "cover": cover ?? "",
            "title": title,
            "text": text,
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
        loaded = Loaded(pictures: pictures, cover: cover, title: title, text: text)
    }

    public func resetForReuse() {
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

    public func teardown() {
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

    public override func selectAll(_ sender: Any?) {
        call("river.selectAll()")
    }

    public override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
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

    public func call(_ script: String, _ arguments: [String: Any] = [:]) {
        callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
            if case .failure(let error) = result {
                log.error("\(script, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            }
        }
    }
}

@MainActor
public final class EditorFiles: NSObject, WKURLSchemeHandler {
    public static let scheme = "river"
    public static let page = URL(string: "\(scheme)://editor/index.html")!
    nonisolated public static let largestSide = 1600

    public var pictures: [String: EditorPicture] = [:]
    public var library: Library?
    public var loadThumbnail: (@Sendable (FileID, Int) async -> (data: Data, type: String)?)?
    private var loading: [ObjectIdentifier: Task<Void, Never>] = [:]

    public func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let name = url.path.removingPercentEncoding.map { String($0.drop { $0 == "/" }) } ?? ""
        switch url.host {
        case "editor":
            respond(to: task, with: Self.bundled(name))
        case "picture":
            guard let file = pictures[name]?.file else {
                respond(to: task, with: nil)
                return
            }
            let key = ObjectIdentifier(task)
            let library = library
            let loadThumbnail = loadThumbnail
            loading[key] = Task {
                let found = await Self.load(file, from: library, loadThumbnail: loadThumbnail)
                guard loading.removeValue(forKey: key) != nil, !Task.isCancelled else { return }
                respond(to: task, with: found)
            }
        default:
            respond(to: task, with: nil)
        }
    }

    public func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        loading.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    public func reset() {
        for task in loading.values {
            task.cancel()
        }
        loading.removeAll()
        pictures = [:]
        library = nil
        loadThumbnail = nil
    }

    private func respond(to task: any WKURLSchemeTask, with found: (data: Data, type: String)?) {
        guard let url = task.request.url, let found else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        task.didReceive(URLResponse(url: url, mimeType: found.type, expectedContentLength: found.data.count, textEncodingName: nil))
        task.didReceive(found.data)
        task.didFinish()
    }

    private static func bundled(_ name: String) -> (data: Data, type: String)? {
        let types = ["html": "text/html", "js": "text/javascript", "css": "text/css", "woff2": "font/woff2"]
        guard let type = types[(name as NSString).pathExtension],
              let folder = Bundle.main.resourceURL?.appendingPathComponent("Editor", isDirectory: true).standardizedFileURL
        else { return nil }
        let source = folder.appendingPathComponent(name).standardizedFileURL
        guard source.path.hasPrefix(folder.path + "/"), let data = try? Data(contentsOf: source) else { return nil }
        return (data, type)
    }

    @concurrent
    private nonisolated static func load(
        _ file: FileInfo,
        from library: Library?,
        loadThumbnail: (@Sendable (FileID, Int) async -> (data: Data, type: String)?)?
    ) async -> (data: Data, type: String)? {
        if file.crop == nil, case .local(let url, _) = file.contents, let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            return (data, UTType(file.type)?.preferredMIMEType ?? "application/octet-stream")
        }
        if let library, let made = try? await library.thumbnailData(of: file.id, maxSide: largestSide) {
            return (made.data, UTType(made.type)?.preferredMIMEType ?? "image/png")
        }
        if let loadThumbnail, let made = await loadThumbnail(file.id, largestSide) {
            return made
        }
        if case .local = file.contents {
            log.error("could not load the picture \(file.id.rawValue, privacy: .public)")
        }
        return file.preview.map { ($0, "image/jpeg") }
    }
}

public final class MessageRelay: NSObject, WKScriptMessageHandler {
    public weak var target: (any WKScriptMessageHandler)?

    public func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
