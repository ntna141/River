import Foundation
import WebKit

@MainActor
public final class EditorFiles: NSObject, WKURLSchemeHandler {
    public static let scheme = "river"
    public static let page = URL(string: "\(scheme)://editor/index.html")!
    nonisolated public static let largestSide = 1600

    public static var folder = Bundle.main.resourceURL?.appendingPathComponent("Editor", isDirectory: true)

    public var images: [String: EditorImage] = [:]
    public var loadImage: EditorImageLoader?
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
            guard images[name] != nil, let loadImage else {
                respond(to: task, with: nil)
                return
            }
            let key = ObjectIdentifier(task)
            loading[key] = Task {
                let found = await loadImage(name, Self.largestSide)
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
        images = [:]
        loadImage = nil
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
              let folder = folder?.standardizedFileURL
        else { return nil }
        let source = folder.appendingPathComponent(name).standardizedFileURL
        guard source.path.hasPrefix(folder.path + "/"), let data = try? Data(contentsOf: source) else { return nil }
        return (data, type)
    }
}

public final class MessageRelay: NSObject, WKScriptMessageHandler {
    public weak var target: (any WKScriptMessageHandler)?

    public func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(controller, didReceive: message)
    }
}
