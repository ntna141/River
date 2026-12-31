#if os(macOS)
import AppKit
#else
import UIKit
#endif
import OSLog
import WebKit

private let log = Logger(subsystem: "River", category: "Editor")

extension EditorSurface {
    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var editor: EditorSurface
        weak var view: EditorWebView?
        private var isShown = false
        private var isLoadingInitial = false
        private var shownText: String?
        private var shownTitle: String?
        private var shownImages: [String: EditorImage]?
        private var shownCover: String?
        private var textVersion = 0
        private var titleVersion = 0
        private var pasted: [(id: Int, names: [String])] = []

        init(editor: EditorSurface) {
            self.editor = editor
        }

        func attach(_ view: EditorWebView) {
            self.view = view
            view.messages.target = self
            view.navigationDelegate = self
            if let loaded = view.loaded {
                shownImages = loaded.images
                shownCover = loaded.cover
                shownTitle = loaded.title
                shownText = loaded.text
                textVersion = 0
                titleVersion = 0
                isShown = true
                isLoadingInitial = false
                allowImages()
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
                    #if os(macOS)
                    NSWorkspace.shared.open(link)
                    #else
                    UIApplication.shared.open(link)
                    #endif
                }
            case "images":
                guard let id = body["id"] as? Int, let images = body["images"] as? [String] else { return }
                add(images.compactMap { Data(base64Encoded: $0) }, pastedAs: id)
            case "pickImages":
                guard let id = body["id"] as? Int else { return }
                EditorImagePicker.pick(from: view) { [weak self] images in
                    self?.add(images, pastedAs: id)
                }
            case "copyImages":
                guard let id = body["id"] as? Int, let text = body["text"] as? String, let images = body["images"] as? [String: String]
                else { return }
                copy(images, in: Self.native(text), pastedAs: id)
            case "context":
                editor.controller.show(
                    isInTable: body["isInTable"] as? Bool ?? false,
                    isMenuOpen: body["isMenuOpen"] as? Bool ?? false
                )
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
            case "tick":
                #if !os(macOS)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                #endif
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
            view.files.loadImage = editor.loadImage
            view.files.images = editor.images
            guard view.isReady else { return }
            if !isShown {
                guard editor.isLoaded, editor.areImagesLoaded, !isLoadingInitial else { return }
                isLoadingInitial = true
                let images = editor.images
                let cover = editor.cover
                let title = editor.title
                let text = editor.text
                let joinsTitle = editor.joinsTitle
                let bottomInset = editor.bottomInset
                let loadImage = editor.loadImage
                Task { @MainActor [weak self, weak view] in
                    guard let self, let view, self.view === view else { return }
                    await view.load(
                        images: images, cover: cover, title: title, text: text, joinsTitle: joinsTitle,
                        bottomInset: bottomInset, loadImage: loadImage
                    )
                    guard self.view === view, view.isReady else { return }
                    self.shownImages = images
                    self.shownCover = cover
                    self.shownTitle = title
                    self.shownText = text
                    self.textVersion = 0
                    self.titleVersion = 0
                    self.isLoadingInitial = false
                    self.isShown = true
                    self.allowImages()
                    self.editor.shown()
                    self.update()
                }
                return
            }
            if editor.images != shownImages || editor.cover != shownCover {
                shownImages = editor.images
                shownCover = editor.cover
                view.call(
                    "river.show(pictures, cover)",
                    ["pictures": EditorWebView.imagePayload(editor.images), "cover": editor.cover ?? ""]
                )
            }
            placePasted()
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

        private func allowImages() {
            view?.call("river.allowImages(allowed)", ["allowed": editor.controller.canPickImages])
        }

        private func add(_ images: [Data], pastedAs id: Int) {
            Task {
                var names: [String] = []
                for image in images {
                    if let name = await editor.addImage(image) {
                        names.append(name)
                    }
                }
                pasted.append((id, names))
                placePasted()
            }
        }

        private func copy(_ images: [String: String], in text: String, pastedAs id: Int) {
            Task {
                var names: [String: String] = [:]
                for (name, image) in images.sorted(by: { $0.key < $1.key }) {
                    names[name] = await editor.copyImage?(image)
                }
                guard let view, isShown else { return append([Self.renamed(names, in: text)]) }
                view.callAsyncJavaScript(
                    "return river.insertCopy(id, text, names)", arguments: ["id": id, "text": text, "names": names], in: nil, in: .page
                ) { result in
                    if (try? result.get()) as? Bool != true {
                        self.append([Self.renamed(names, in: text)])
                    }
                }
            }
        }

        private static func renamed(_ names: [String: String], in text: String) -> String {
            var pieces = text.components(separatedBy: "](")
            for index in pieces.indices.dropFirst() {
                for (old, new) in names {
                    for address in [old, Self.address(old)] where pieces[index].hasPrefix("\(address))") {
                        pieces[index] = Self.address(new) + pieces[index].dropFirst(address.count)
                        break
                    }
                }
            }
            return pieces.joined(separator: "](")
        }

        private static func address(_ name: String) -> String {
            name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        }

        func placePasted() {
            guard let view else {
                for paste in pasted {
                    append(Self.lines(paste.names))
                }
                pasted.removeAll()
                return
            }
            guard isShown else { return }
            let ready = pasted.filter { $0.names.allSatisfy { editor.images[$0] != nil } }
            pasted.removeAll { paste in ready.contains { $0.id == paste.id } }
            for paste in ready {
                let lines = Self.lines(paste.names)
                view.callAsyncJavaScript(
                    "return river.insertPictures(id, lines)", arguments: ["id": paste.id, "lines": lines], in: nil, in: .page
                ) { result in
                    if (try? result.get()) as? Bool != true {
                        self.append(lines)
                    }
                }
            }
        }

        private func append(_ lines: [String]) {
            guard !lines.isEmpty else { return }
            let start = editor.text.isEmpty || editor.text.hasSuffix("\n") ? "" : "\n"
            editor.text += start + lines.joined(separator: "\n") + "\n"
        }

        private static func lines(_ names: [String]) -> [String] {
            names.map { "![](\(address($0)))" }
        }

        private func restart() {
            shownText = nil
            shownTitle = nil
            shownImages = nil
            shownCover = nil
            textVersion = 0
            titleVersion = 0
            isShown = false
            isLoadingInitial = false
            view?.loaded = nil
            view?.canUndo = false
            view?.canRedo = false
            editor.controller.show(isInTable: false, isMenuOpen: false)
            update()
        }

        private static func native(_ bridged: String) -> String {
            var text = bridged
            text.makeContiguousUTF8()
            return text
        }
    }
}
