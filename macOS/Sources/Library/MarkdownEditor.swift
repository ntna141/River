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
        private var shownText: String?
        private var shownTitle: String?
        private var shownHeader: [String]?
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
            if view.isReady {
                restart()
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let kind = body["kind"] as? String, let view else { return }
            switch kind {
            case "ready":
                view.isReady = true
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
            case "pick":
                if let tag = body["tag"] as? String {
                    editor.pick(tag)
                }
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
            webView.load(URLRequest(url: EditorFiles.page))
        }

        func update() {
            guard let view else { return }
            view.files.library = editor.library
            view.files.pictures = editor.pictures
            guard view.isReady else { return }
            let header = editor.tags + [editor.picked ?? ""]
            if header != shownHeader {
                shownHeader = header
                view.call("river.header(tags, picked)", ["tags": editor.tags, "picked": editor.picked ?? NSNull()])
            }
            if editor.pictures != shownPictures {
                shownPictures = editor.pictures
                let sizes = editor.pictures.mapValues { $0.size.map { [$0.width, $0.height] as Any } ?? NSNull() }
                view.call("river.show(pictures)", ["pictures": sizes])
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
            if !isShown {
                isShown = true
                view.callAsyncJavaScript("await river.painted()", in: nil, in: .page) { [weak self] _ in
                    self?.editor.shown()
                }
            }
        }

        private func restart() {
            shownText = nil
            shownTitle = nil
            shownHeader = nil
            shownPictures = nil
            textVersion = 0
            titleVersion = 0
            isShown = false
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
    let tags: [String]
    let picked: String?
    let pictures: [String: EditorPicture]
    let library: Library
    let controller: Controller
    let pick: (String) -> Void
    let shown: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(editor: self)
    }

    func makeNSView(context: Context) -> EditorWebView {
        let view = EditorPool.shared.take()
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
        view.configuration.userContentController.removeScriptMessageHandler(forName: "river")
        view.stopLoading()
    }
}

@MainActor
final class EditorPool: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let shared = EditorPool()

    private var spare: EditorWebView?
    private var preparing: Task<Void, Never>?

    func prepare() {
        guard spare == nil else { return }
        let view = EditorWebView()
        view.messages.target = self
        view.navigationDelegate = self
        view.load(URLRequest(url: EditorFiles.page))
        spare = view
    }

    func take() -> EditorWebView {
        prepare()
        let view = spare!
        spare = nil
        preparing?.cancel()
        preparing = Task {
            try? await Task.sleep(for: .seconds(2.5))
            if !Task.isCancelled {
                prepare()
            }
        }
        return view
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], body["kind"] as? String == "ready" else { return }
        (message.webView as? EditorWebView)?.isReady = true
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        (webView as? EditorWebView)?.isReady = false
        webView.load(URLRequest(url: EditorFiles.page))
    }
}

final class EditorWebView: WKWebView {
    let files: EditorFiles
    let messages: MessageRelay
    var isReady = false
    var canUndo = false
    var canRedo = false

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
        if file.crop == nil, case .local(let url, _) = file.contents, library == nil || !isLarge(file),
           let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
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

    private nonisolated static func isLarge(_ file: FileInfo) -> Bool {
        guard let shape = file.imageShape(), shape.frames == 1 else { return false }
        return max(shape.size.width, shape.size.height) > Double(largestSide)
    }
}

final class MessageRelay: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
