import AppKit
import OSLog
import RiverKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

private let log = Logger(subsystem: "River", category: "Editor")

struct EditorPicture: Equatable, Sendable {
    let file: FileInfo
    let size: CGSize?

    var cacheKey: String {
        if let crop = file.crop {
            return "\(file.id.rawValue)-\(crop.x)-\(crop.y)-\(crop.width)-\(crop.height)"
        }
        return file.id.rawValue
    }
}

struct MarkdownEditor: NSViewRepresentable {
    @MainActor
    final class Controller {
        fileprivate weak var view: EditorWebView?

        func focus() {
            guard let view else { return }
            view.window?.makeFirstResponder(view)
            view.call("river.focus(true)")
        }

        func wrap(_ mark: String) {
            view?.call("river.wrap(mark)", ["mark": mark])
        }

        func link() {
            view?.call("river.link()")
        }

        func prefix(_ mark: String) {
            view?.call("river.prefix(mark)", ["mark": mark])
        }
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var editor: MarkdownEditor
        weak var view: EditorWebView?
        private var isShown = false
        private var isLoadingInitial = false
        private var shownText: String?
        private var shownTitle: String?
        private var shownPictures: [String: EditorPicture]?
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

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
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
                    NSWorkspace.shared.open(link)
                }
            case "error":
                log.error("the editor page failed: \(body["message"] as? String ?? "", privacy: .public)")
            default:
                break
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.request.url == EditorFiles.page ? .allow : .cancel
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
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
            view.files.pictures = editor.pictures
            guard view.isReady else { return }
            if !isShown {
                guard editor.isLoaded, editor.arePicturesLoaded, !isLoadingInitial else { return }
                isLoadingInitial = true
                let pictures = editor.pictures
                let title = editor.title
                let text = editor.text
                let library = editor.library
                Task { @MainActor [weak self, weak view] in
                    guard let self, let view, self.view === view else { return }
                    await view.load(pictures: pictures, title: title, text: text, library: library)
                    guard self.view === view, view.isReady else { return }
                    self.shownPictures = pictures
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
            if editor.pictures != shownPictures {
                shownPictures = editor.pictures
                view.call("river.show(pictures)", ["pictures": EditorWebView.picturePayload(editor.pictures)])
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

    @Binding var text: String
    @Binding var title: String
    let isLoaded: Bool
    let arePicturesLoaded: Bool
    let pictures: [String: EditorPicture]
    let library: Library
    let controller: Controller
    let prepared: EditorWebView?
    let shown: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(editor: self)
    }

    func makeNSView(context: Context) -> EditorWebView {
        let view = prepared ?? EditorPool.shared.take()
        controller.view = view
        context.coordinator.attach(view)
        return view
    }

    func updateNSView(_ view: EditorWebView, context: Context) {
        context.coordinator.editor = self
        controller.view = view
        context.coordinator.update()
    }

    static func dismantleNSView(_ view: EditorWebView, coordinator: Coordinator) {
        if coordinator.editor.controller.view === view {
            coordinator.editor.controller.view = nil
        }
        if coordinator.view === view {
            coordinator.view = nil
        }
        EditorPool.shared.recycle(view)
    }
}

@MainActor
final class EditorStage {
    fileprivate weak var container: NSView?
    private var staged: EditorWebView?

    func attach(_ view: NSView) {
        guard container !== view else { return }
        container = view
        if let staged, staged.superview !== view {
            mount(staged, in: view)
        }
        EditorPool.shared.attach(self)
    }

    func detach(_ view: NSView) {
        guard container === view else { return }
        container = nil
        EditorPool.shared.detach(self)
    }

    func stage(_ webView: EditorWebView) {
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

    func holdSpare(_ webView: EditorWebView) {
        guard staged == nil, let container else { return }
        if webView.superview !== container {
            mount(webView, in: container)
        } else if webView.frame != container.bounds {
            webView.frame = container.bounds
        }
    }

    func release(_ webView: EditorWebView) {
        if staged === webView {
            staged = nil
        }
        webView.removeFromSuperview()
    }

    func discard(_ webView: EditorWebView) {
        if staged === webView {
            staged = nil
        }
        EditorPool.shared.recycle(webView)
    }

    private func mount(_ webView: EditorWebView, in container: NSView) {
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
    }
}

struct StageHost: NSViewRepresentable {
    final class Container: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func layout() {
            super.layout()
            if bounds.width > 0, bounds.height > 0 {
                EditorPool.shared.warmIfNeeded()
            }
        }
    }

    let stage: EditorStage

    func makeCoordinator() -> EditorStage {
        stage
    }

    func makeNSView(context: Context) -> Container {
        let view = Container()
        view.wantsLayer = true
        stage.attach(view)
        return view
    }

    func updateNSView(_ view: Container, context: Context) {
        stage.attach(view)
    }

    static func dismantleNSView(_ view: Container, coordinator: EditorStage) {
        coordinator.detach(view)
        for subview in view.subviews {
            subview.removeFromSuperview()
        }
    }
}

@MainActor
final class EditorPool: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = EditorPool()

    private weak var hostStage: EditorStage?
    private weak var active: EditorWebView?
    private var spare: EditorWebView?
    private var prepareTask: Task<Void, Never>?

    func attach(_ stage: EditorStage) {
        hostStage = stage
        if let spare {
            stage.holdSpare(spare)
            warmIfNeeded()
        }
    }

    func detach(_ stage: EditorStage) {
        if hostStage === stage {
            hostStage = nil
        }
    }

    func prepareDeferred() {
        guard spare == nil, active == nil, prepareTask == nil else { return }
        prepareTask = Task { @MainActor in
            await Task.yield()
            prepareTask = nil
            guard !Task.isCancelled else { return }
            prepare()
        }
    }

    func prepare() {
        prepareTask?.cancel()
        prepareTask = nil
        guard spare == nil, active == nil, !NSApp.isHidden,
              hostStage?.container?.window != nil || NSApp.windows.contains(where: \.isVisible)
        else { return }
        let view = EditorWebView()
        view.messages.target = self
        view.navigationDelegate = self
        hostStage?.holdSpare(view)
        view.load(URLRequest(url: EditorFiles.page))
        spare = view
    }

    func take() -> EditorWebView {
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

    func recycle(_ view: EditorWebView) {
        if active === view {
            active = nil
        }
        guard view !== spare else { return }
        guard view.isReady, spare == nil, !NSApp.isHidden, NSApp.windows.contains(where: \.isVisible) else {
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

    func clear() {
        prepareTask?.cancel()
        prepareTask = nil
        spare?.teardown()
        spare = nil
    }

    func warmIfNeeded() {
        guard let view = spare, view.isReady, !view.isWarmed,
              view.window != nil, view.bounds.width > 0, view.bounds.height > 0
        else { return }
        view.isWarmed = true
        view.call("return await river.painted()")
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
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

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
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

final class EditorWebView: WKWebView {
    struct Loaded: Equatable {
        let pictures: [String: EditorPicture]
        let title: String
        let text: String
    }

    let files: EditorFiles
    let messages: MessageRelay
    var isReady = false
    var isWarmed = false
    var loaded: Loaded?
    var canUndo = false
    var canRedo = false
    var focusesTitle = false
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
        setValue(false, forKey: "drawsBackground")
        allowsMagnification = false
        allowsBackForwardNavigationGestures = false
        #if DEBUG
            isInspectable = true
        #endif
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard focusesTitle, window != nil else { return }
        focusesTitle = false
        Task { @MainActor in
            guard let window else { return }
            window.makeFirstResponder(self)
            call("river.focusTitle()")
        }
    }

    func markReady() {
        isReady = true
        let waiters = Array(readyWaiters.values)
        readyWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    func waitUntilReady() async {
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

    static func picturePayload(_ pictures: [String: EditorPicture]) -> [String: Any] {
        pictures.mapValues { picture in
            var entry: [String: Any] = ["id": picture.cacheKey]
            if let size = picture.size {
                entry["size"] = [size.width, size.height]
            }
            return entry
        }
    }

    func load(
        pictures: [String: EditorPicture], title: String, text: String, library: Library
    ) async {
        files.library = library
        files.pictures = pictures
        let state: [String: Any] = [
            "pictures": Self.picturePayload(pictures),
            "title": title,
            "text": text,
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
        loaded = Loaded(pictures: pictures, title: title, text: text)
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
        removeFromSuperview()
        call("river.reset()")
    }

    func teardown() {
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
        files.reset()
        messages.target = nil
        navigationDelegate = nil
        configuration.userContentController.removeScriptMessageHandler(forName: "river")
        stopLoading()
        removeFromSuperview()
    }

    @objc func undo(_ sender: Any?) {
        call("river.undo()")
    }

    @objc func redo(_ sender: Any?) {
        call("river.redo()")
    }

    override func selectAll(_ sender: Any?) {
        call("river.selectAll()")
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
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

    func call(_ script: String, _ arguments: [String: Any] = [:]) {
        callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
            if case .failure(let error) = result {
                log.error("\(script, privacy: .public) failed: \(String(describing: error), privacy: .public)")
            }
        }
    }
}

@MainActor
final class EditorFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "river"
    static let page = URL(string: "\(scheme)://editor/index.html")!
    nonisolated static let largestSide = 1600

    var pictures: [String: EditorPicture] = [:]
    var library: Library?
    private var loading: [ObjectIdentifier: Task<Void, Never>] = [:]

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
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
            loading[key] = Task {
                let found = await Self.load(file, from: library)
                guard loading.removeValue(forKey: key) != nil, !Task.isCancelled else { return }
                respond(to: task, with: found)
            }
        default:
            respond(to: task, with: nil)
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        loading.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    func reset() {
        for task in loading.values {
            task.cancel()
        }
        loading.removeAll()
        pictures = [:]
        library = nil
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
    private nonisolated static func load(_ file: FileInfo, from library: Library?) async -> (data: Data, type: String)? {
        if file.crop == nil, case .local(let url, _) = file.contents, let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
            return (data, UTType(file.type)?.preferredMIMEType ?? "application/octet-stream")
        }
        if let library, let made = try? await library.thumbnailData(of: file.id, maxSide: largestSide) {
            return (made.data, UTType(made.type)?.preferredMIMEType ?? "image/png")
        }
        if case .local = file.contents {
            log.error("could not load the picture \(file.id.rawValue, privacy: .public)")
        }
        return file.preview.map { ($0, "image/jpeg") }
    }
}

final class MessageRelay: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
