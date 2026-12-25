import Foundation
import WebKit

@MainActor
final class PageLoader: NSObject, WKNavigationDelegate {
    private let view: WKWebView
    private var result: CheckedContinuation<ExtractedPage, Error>?
    private var timeout: Task<Void, Never>?
    private var extraction: Task<Void, Never>?
    private var fallback: ExtractedPage
    private var rendered = false
    private var loadingData = false

    init(url: URL) {
        fallback = ExtractedPage(url: url)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = .all
        view = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: config)
        super.init()
        view.navigationDelegate = self
    }

    func load(_ downloaded: DownloadedPage? = nil) async throws -> ExtractedPage {
        try Task.checkCancellation()
        let data = try downloaded.map { try Data(contentsOf: $0.file, options: .mappedIfSafe) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                result = continuation
                timeout = Task {
                    do { try await Task.sleep(for: .seconds(12)) } catch { return }
                    finish()
                }
                if let downloaded, let data {
                    loadingData = true
                    let response = downloaded.response
                    view.load(data, mimeType: response.mime, characterEncodingName: response.encoding ?? "utf-8", baseURL: response.url)
                } else {
                    view.load(URLRequest(url: fallback.url, timeoutInterval: 10))
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(cancelled: true) }
        }
    }

    private func finish(_ page: ExtractedPage? = nil, cancelled: Bool = false) {
        guard let result else { return }
        self.result = nil
        timeout?.cancel()
        extraction?.cancel()
        view.stopLoading()
        if cancelled {
            result.resume(throwing: CancellationError())
        } else {
            fallback.title = view.title ?? fallback.title
            result.resume(returning: page ?? fallback)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard result != nil, action.targetFrame?.isMainFrame == true else { return .cancel }
        guard action.request.url?.isWebURL == true else {
            finish()
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard response.isForMainFrame else { return .cancel }
        if loadingData, !(response.response is HTTPURLResponse) { return .allow }
        guard let http = response.response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            finish()
            return .cancel
        }
        let mime = http.mimeType ?? ""
        if mime == "application/pdf" || mime.hasPrefix("image/") {
            fallback.mimeType = mime
            fallback.title = http.suggestedFilename ?? ""
            finish()
            return .cancel
        }
        guard response.canShowMIMEType else {
            finish()
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        scheduleExtraction(after: .seconds(7))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        scheduleExtraction(after: .milliseconds(250))
    }

    private func scheduleExtraction(after delay: Duration) {
        guard result != nil else { return }
        extraction?.cancel()
        extraction = Task {
            do {
                try await Task.sleep(for: delay)
                var previous = 0
                for _ in 0..<8 {
                    let size = try await view.evaluateJavaScript("document.body?.innerText.length ?? 0", contentWorld: .defaultClient) as? Int
                    if let size, size > 40, size == previous { break }
                    previous = size ?? 0
                    try await Task.sleep(for: .milliseconds(250))
                }
                try Task.checkCancellation()
                try await extract()
            } catch {
                if !Task.isCancelled { finish() }
            }
        }
    }

    private func extract() async throws {
        let script = try Self.script()
        let value = try await view.evaluateJavaScript(script, contentWorld: .defaultClient)
        guard let string = value as? String else { return finish() }
        var page = try JSONDecoder().decode(ExtractedPage.self, from: Data(string.utf8))
        try Task.checkCancellation()
        page.url = fallback.url
        rendered = true
        finish(page)
    }

    static var extractorURL: URL? {
        Bundle.module.url(forResource: "extractor", withExtension: "js")
    }

    private static func script() throws -> String {
        guard let url = extractorURL else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(contentsOf: url, encoding: .utf8) + "\nJSON.stringify(RiverExtractor.extractForShare())"
    }

    func snapshot() async throws -> CGImage? {
        guard rendered else { return nil }
        let options = WKSnapshotConfiguration()
        options.snapshotWidth = 390
        let image = try await view.takeSnapshot(configuration: options)
        #if os(iOS)
        return image.cgImage
        #else
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #endif
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish() }
}
