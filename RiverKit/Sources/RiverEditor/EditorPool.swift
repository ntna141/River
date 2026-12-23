#if os(macOS)
import AppKit
#else
import UIKit
#endif
import OSLog
import WebKit

private let log = Logger(subsystem: "River", category: "Editor")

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
