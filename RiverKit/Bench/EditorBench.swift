#if os(macOS)
import AppKit
import RiverEditor
import WebKit

@MainActor
enum EditorBench {
    private static let short = """
        Milk, eggs and **bread**.

        - [ ] flour
        - [x] sugar
        """

    private static let long = (0..<250).map { index in
        """
        ## Section \(index)

        Some **bold** and *italic* words with a [link](https://example.com/\(index)) and `code`.

        - one
        - two

        > A quoted line that is long enough to wrap when the window is narrow, as many notes do.

        """
    }.joined(separator: "\n")

    static func run(assets: URL) async throws -> [String: Double] {
        EditorFiles.folder = assets
        let window = NSWindow(
            contentRect: NSRect(x: -2400, y: 100, width: 760, height: 900), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.orderFrontRegardless()
        let warmUp = try await start(in: window)
        warmUp.teardown()

        var starts: [Double] = []
        for _ in 0..<5 {
            let started = ContinuousClock.now
            let view = try await start(in: window)
            starts.append((ContinuousClock.now - started).microseconds / 1000)
            view.teardown()
        }

        let view = try await start(in: window)
        var opens: [Double] = []
        for _ in 0..<12 {
            await view.load(images: [:], title: "Short", text: short)
            let started = ContinuousClock.now
            await view.load(images: [:], title: "Long", text: long)
            opens.append((ContinuousClock.now - started).microseconds / 1000)
        }
        var layouts: [Double] = []
        for _ in 0..<12 {
            await view.load(images: [:], title: "Short", text: short)
            layouts.append(try await layOut(long, in: view))
        }
        guard try await text(in: view) == long else { throw Wrong(reason: "the long note was not shown as written") }
        let typing = try await type(in: view)
        await view.load(images: [:], title: "Short", text: short)
        let shortTyping = try await type(in: view)
        view.teardown()
        window.close()
        return [
            "start ms": median(starts),
            "open long note ms": median(opens),
            "lay out long note ms": median(layouts),
            "key in long note us": typing,
            "key in short note us": shortTyping,
        ]
    }

    private static func start(in window: NSWindow) async throws -> EditorWebView {
        let view = EditorPool.shared.take()
        view.frame = window.contentView!.bounds
        window.contentView!.addSubview(view)
        await view.waitUntilReady()
        guard view.isReady else { throw Wrong(reason: "the editor did not start") }
        return view
    }

    private static func layOut(_ text: String, in view: EditorWebView) async throws -> Double {
        let state: [String: Any] = ["pictures": [String: Any](), "cover": "", "title": "Long", "text": text, "bottomInset": 120.0]
        let started = ContinuousClock.now
        _ = try await view.callAsyncJavaScript(
            "window.opening = river.load(state); document.body.getBoundingClientRect(); return true",
            arguments: ["state": state], in: nil, contentWorld: .page
        )
        let took = (ContinuousClock.now - started).microseconds / 1000
        _ = try await view.callAsyncJavaScript("return await window.opening", arguments: [:], in: nil, contentWorld: .page)
        return took
    }

    private static func text(in view: EditorWebView) async throws -> String? {
        try await view.callAsyncJavaScript(
            "return river.view.state.doc.toString()", arguments: [:], in: nil, contentWorld: .page
        ) as? String
    }

    private static func type(in view: EditorWebView) async throws -> Double {
        let keys = 100
        let script = """
            const view = river.view
            let at = view.state.doc.line(Math.min(3, view.state.doc.lines)).to
            const before = view.state.doc.length
            for (let key = 0; key < keys; key++) {
                view.dispatch({ changes: { from: at, insert: "a" }, selection: { anchor: at + 1 } })
                at += 1
                view.contentDOM.getBoundingClientRect()
            }
            return view.state.doc.length - before
            """
        var samples: [Double] = []
        for _ in 0..<9 {
            let started = ContinuousClock.now
            let typed = try await view.callAsyncJavaScript(script, arguments: ["keys": keys], in: nil, contentWorld: .page) as? Int
            samples.append((ContinuousClock.now - started).microseconds / Double(keys))
            guard typed == keys else { throw Wrong(reason: "typed letters were lost") }
        }
        return median(samples)
    }
}
#endif
