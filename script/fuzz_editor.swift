import AppKit
import Foundation
import WebKit

struct SplitMix64 {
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
final class FuzzRunner: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    private struct CaretMark {
        let top: Double
        let left: Double
        let lineNumber: Int
        let selectionEmpty: Bool
        let visibleLen: Int
        let lineClass: String
    }

    private let window: NSWindow
    private let webView: WKWebView
    private let editorDir: URL
    private var readyContinuation: CheckedContinuation<Void, Never>?
    private var isReady = false
    private var jsErrors: [String] = []

    init(editorDir: URL) {
        self.editorDir = editorDir
        let config = WKWebViewConfiguration()
        let controller = WKUserContentController()
        config.userContentController = controller
        let frame = NSRect(x: 0, y: 0, width: 760, height: 1200)
        self.webView = WKWebView(frame: frame, configuration: config)
        self.window = NSWindow(
            contentRect: NSRect(x: -2400, y: 100, width: 760, height: 1200),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        controller.add(self, name: "river")
        webView.navigationDelegate = self
        window.contentView = webView
        window.makeKeyAndOrderFront(nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        if kind == "ready" {
            isReady = true
            readyContinuation?.resume()
            readyContinuation = nil
        } else if kind == "error" {
            let text = body["message"] as? String ?? "unknown error"
            jsErrors.append(text)
        }
    }

    func boot() async throws {
        let htmlURL = editorDir.appendingPathComponent("index.html")
        webView.loadFileURL(htmlURL, allowingReadAccessTo: editorDir)
        if !isReady {
            await withCheckedContinuation { continuation in
                readyContinuation = continuation
            }
        }
        window.makeFirstResponder(webView)
        try await evalVoid("""
            window.__fuzzCompEvents = 0;
            window.river.view.contentDOM.addEventListener("compositionstart", () => { window.__fuzzCompEvents += 1; });
            window.river.view.contentDOM.addEventListener("compositionupdate", () => { window.__fuzzCompEvents += 1; });
            window.__fuzzRangeRect = (from, to) => {
              const view = window.river.view;
              const start = view.domAtPos(from);
              const end = view.domAtPos(to);
              const r = document.createRange();
              r.setStart(start.node, start.offset);
              r.setEnd(end.node, end.offset);
              const rects = [...r.getClientRects()].filter((rect) => rect.width > 0 || rect.height > 0);
              if (!rects.length) return null;
              const first = rects[0];
              const last = rects[rects.length - 1];
              return { left: first.left, right: last.right, top: first.top, bottom: last.bottom };
            };
            window.__fuzzInspect = () => {
              const title = document.getElementById("title");
              const titleRect = title.getBoundingClientRect();
              const view = window.river.view;
              const contentRect = view.contentDOM.getBoundingClientRect();
              const head = view.state.selection.main.head;
              const caret = view.coordsAtPos(head);
              const absoluteIssues = [];
              const walker = document.createTreeWalker(view.contentDOM, NodeFilter.SHOW_TEXT);
              let textNode;
              while ((textNode = walker.nextNode())) {
                if (!textNode.nodeValue || textNode.nodeValue.length === 0) continue;
                let el = textNode.parentElement;
                if (el?.closest?.('[contenteditable="false"]')) continue;
                while (el && el !== view.contentDOM && !el.classList.contains("cm-line")) {
                  if (getComputedStyle(el).position === "absolute") {
                    absoluteIssues.push({ text: textNode.nodeValue, cls: el.className });
                    break;
                  }
                  el = el.parentElement;
                }
              }
              const alignmentIssues = [];
              const doc = view.state.doc;
              for (let n = 1; n <= doc.lines; n++) {
                const line = doc.line(n);
                const text = line.text;
                const lineStartNode = view.domAtPos(line.from).node;
                const lineDOM = (lineStartNode.nodeType === 1 ? lineStartNode : lineStartNode.parentElement)?.closest?.(".cm-line");
                if (lineDOM && (lineDOM.classList.contains("cm-code") || lineDOM.classList.contains("cm-math-lines") || lineDOM.classList.contains("cm-table-source"))) {
                  continue;
                }
                const heading = /^(#{1,6} )(\\S)/.exec(text);
                if (heading) {
                  const markerLen = heading[1].length;
                  const contentStart = line.from + markerLen;
                  const contentRectChar = window.__fuzzRangeRect(contentStart, contentStart + 1);
                  const markerRect = window.__fuzzRangeRect(line.from, line.from + markerLen - 1);
                  if (contentRectChar) {
                    const startDom = view.domAtPos(contentStart).node;
                    const startEl = startDom.nodeType === 1 ? startDom : startDom.parentElement;
                    const inlineCode = startEl?.closest?.(".cm-inline-code");
                    const padLeft = inlineCode ? parseFloat(getComputedStyle(inlineCode).paddingLeft) || 0 : 0;
                    const delta = Math.abs((contentRectChar.left - padLeft) - titleRect.left);
                    if (delta > 2.5) {
                      alignmentIssues.push({ kind: "heading-align", line: text, contentLeft: contentRectChar.left, padLeft, titleLeft: titleRect.left });
                    }
                    if (markerRect && markerRect.right > contentRectChar.left + 1.5) {
                      alignmentIssues.push({ kind: "heading-overlap", line: text, markerRight: markerRect.right, contentLeft: contentRectChar.left });
                    }
                  }
                  const tailRect = window.__fuzzRangeRect(contentStart, line.to);
                  if (tailRect && tailRect.left < titleRect.left - 2.5) {
                    alignmentIssues.push({ kind: "heading-margin-escape", line: text, left: tailRect.left, titleLeft: titleRect.left });
                  }
                }
                const quote = /^(> )(\\S)/.exec(text);
                if (quote) {
                  const markerLen = quote[1].length;
                  const contentStart = line.from + markerLen;
                  const contentRectChar = window.__fuzzRangeRect(contentStart, contentStart + 1);
                  const markerRect = window.__fuzzRangeRect(line.from, line.from + 1);
                  if (contentRectChar) {
                    const startDom = view.domAtPos(contentStart).node;
                    const startEl = startDom.nodeType === 1 ? startDom : startDom.parentElement;
                    const inlineCode = startEl?.closest?.(".cm-inline-code");
                    const padLeft = inlineCode ? parseFloat(getComputedStyle(inlineCode).paddingLeft) || 0 : 0;
                    const expected = titleRect.left + 17;
                    const delta = Math.abs((contentRectChar.left - padLeft) - expected);
                    if (delta > 2.5) {
                      alignmentIssues.push({ kind: "quote-align", line: text, contentLeft: contentRectChar.left, padLeft, expected });
                    }
                    if (markerRect && markerRect.right > contentRectChar.left + 1.5) {
                      alignmentIssues.push({ kind: "quote-overlap", line: text, markerRight: markerRect.right, contentLeft: contentRectChar.left });
                    }
                  }
                }
              }
              let activeCompositionRect = null;
              const sel = window.getSelection();
              if (sel && sel.rangeCount > 0) {
                const r = sel.getRangeAt(0).getBoundingClientRect();
                if (r && (r.width > 0 || r.height > 0)) {
                  activeCompositionRect = { left: r.left, right: r.right, top: r.top, bottom: r.bottom };
                }
              }
              const currentLine = doc.lineAt(head);
              const hangingMatch = /^(#{1,6} |> )/.exec(currentLine.text);
              const inHangingMarker = Boolean(hangingMatch && head < currentLine.from + hangingMatch[1].length);
              const lineEndRect = currentLine.to > currentLine.from ? window.__fuzzRangeRect(currentLine.to - 1, currentLine.to) : null;
              const curLineNode = view.domAtPos(currentLine.from).node;
              const curLineDOM = (curLineNode.nodeType === 1 ? curLineNode : curLineNode.parentElement)?.closest?.(".cm-line");
              const visibleLen = curLineDOM ? curLineDOM.innerText.length : currentLine.text.length;
              const lineClass = curLineDOM ? curLineDOM.className : "";
              return {
                doc: doc.toString(),
                head,
                selectionEmpty: view.state.selection.main.empty,
                lineNumber: currentLine.number,
                inHangingMarker,
                visibleLen,
                lineClass,
                composing: view.composing,
                compEvents: window.__fuzzCompEvents,
                titleLeft: titleRect.left,
                editorRight: contentRect.right,
                caret: caret ? { left: caret.left, right: caret.right, top: caret.top, bottom: caret.bottom } : null,
                lineEndRight: lineEndRect ? lineEndRect.right : null,
                activeCompositionRect,
                absoluteIssues,
                alignmentIssues,
                tableCount: view.contentDOM.querySelectorAll(".cm-table").length,
                tableSourceCount: view.contentDOM.querySelectorAll(".cm-table-source").length,
                katexCount: view.contentDOM.querySelectorAll(".katex").length,
                svgCount: view.contentDOM.querySelectorAll(".cm-svg").length,
                hrCount: view.contentDOM.querySelectorAll(".cm-hr").length,
                taskCount: view.contentDOM.querySelectorAll(".cm-task").length,
                bulletCount: view.contentDOM.querySelectorAll(".cm-bullet").length,
                codeFenceClosedCount: view.contentDOM.querySelectorAll(".cm-fence-closed").length,
              };
            };
            """)
    }

    private func settle(_ ms: Int = 30) async {
        try? await Task.sleep(for: .milliseconds(ms))
        _ = try? await webView.callAsyncJavaScript(
            "await new Promise((r) => setTimeout(r, 15));",
            contentWorld: .page
        )
    }

    private func evalVoid(_ script: String) async throws {
        _ = try await webView.evaluateJavaScript("\(script)\nnull;")
    }

    private func evalDict(_ script: String) async throws -> [String: Any] {
        let value = try await webView.evaluateJavaScript(script)
        guard let dict = value as? [String: Any] else {
            throw NSError(domain: "FuzzEditor", code: 1, userInfo: [NSLocalizedDescriptionKey: "Expected dictionary from JS"])
        }
        return dict
    }

    private func inputClient() -> NSTextInputClient? {
        if let client = window.firstResponder as? NSTextInputClient {
            return client
        }
        return webView as? NSTextInputClient
    }

    func reset(title: String = "Title", text: String = "") async throws {
        jsErrors.removeAll()
        let titleJSON = jsonString(title)
        let textJSON = jsonString(text)
        _ = try await webView.callAsyncJavaScript(
            "await window.river.load({ pictures: {}, title: \(titleJSON), text: \(textJSON), cover: null, bottomInset: 120 }); window.river.focus(true);",
            contentWorld: .page
        )
        window.makeFirstResponder(webView)
        await settle(35)
    }

    private func setCursor(_ pos: Int) async throws {
        try await evalVoid("""
            (() => {
              const v = window.river.view;
              const p = Math.max(0, Math.min(\(pos), v.state.doc.length));
              v.focus();
              v.dispatch({ selection: { anchor: p }, scrollIntoView: true });
            })();
            """)
        await settle()
    }

    private func clickElement(_ selector: String, index: Int = 0) async throws -> Bool {
        let dict = try await evalDict("""
            (() => {
              const list = window.river.view.contentDOM.querySelectorAll(\(jsonString(selector)));
              const el = list[\(index)];
              if (!el) return { found: false };
              el.scrollIntoView({ block: "center" });
              const r = el.getBoundingClientRect();
              return { found: true, x: r.left + Math.min(r.width / 2, 16), y: r.top + r.height / 2 };
            })();
            """)
        guard (dict["found"] as? Bool) == true,
              let x = dict["x"] as? Double,
              let y = dict["y"] as? Double
        else { return false }
        try await clickClientPoint(x: x, y: y)
        return true
    }

    private func triggerTableAction(_ action: String) async throws -> Bool {
        let dict = try await evalDict("""
            (() => {
              const btn = window.river.view.contentDOM.querySelector(\(jsonString(".cm-table-action[data-action='\(action)']")));
              if (!btn) return { found: false };
              btn.dispatchEvent(new PointerEvent("pointerdown", { bubbles: true, cancelable: true }));
              return { found: true };
            })();
            """)
        await settle(35)
        return (dict["found"] as? Bool) == true
    }

    private func clickClientPoint(x: Double, y: Double) async throws {
        let viewPoint = NSPoint(x: x, y: webView.isFlipped ? y : webView.bounds.height - y)
        let winPoint = webView.convert(viewPoint, to: nil)
        let now = ProcessInfo.processInfo.systemUptime
        if let down = NSEvent.mouseEvent(
            with: .leftMouseDown, location: winPoint, modifierFlags: [],
            timestamp: now, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1
        ) {
            webView.mouseDown(with: down)
        }
        if let up = NSEvent.mouseEvent(
            with: .leftMouseUp, location: winPoint, modifierFlags: [],
            timestamp: now + 0.01, windowNumber: window.windowNumber, context: nil,
            eventNumber: 2, clickCount: 1, pressure: 0
        ) {
            webView.mouseUp(with: up)
        }
        await settle(35)
    }

    private func insertText(_ text: String) async throws {
        window.makeFirstResponder(webView)
        if let client = inputClient() {
            client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        } else {
            let escaped = jsonString(text)
            try await evalVoid("""
                (() => {
                  const v = window.river.view;
                  const s = v.state.selection.main;
                  v.dispatch({ changes: { from: s.from, to: s.to, insert: \(escaped) }, selection: { anchor: s.from + \(text.utf16.count) } });
                })();
                """)
        }
        await settle()
    }

    private func setMarkedText(_ text: String) async throws {
        window.makeFirstResponder(webView)
        guard let client = inputClient() else {
            throw NSError(domain: "FuzzEditor", code: 2, userInfo: [NSLocalizedDescriptionKey: "WKWebView did not provide NSTextInputClient"])
        }
        let len = text.utf16.count
        client.setMarkedText(text, selectedRange: NSRange(location: len, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        await settle(40)
    }

    private func cancelMarkedText() async throws {
        window.makeFirstResponder(webView)
        if let client = inputClient() {
            client.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            client.unmarkText()
        }
        await settle()
    }

    private func deleteBackward() async throws {
        try await evalVoid("""
            (() => {
              const v = window.river.view;
              const s = v.state.selection.main;
              if (s.from !== s.to) {
                v.dispatch({ changes: { from: s.from, to: s.to, insert: "" }, selection: { anchor: s.from } });
              } else if (s.from > 0) {
                const prev = Math.max(0, s.from - 1);
                v.dispatch({ changes: { from: prev, to: s.from, insert: "" }, selection: { anchor: prev } });
              }
            })();
            """)
        await settle()
    }

    private func inspect() async throws -> [String: Any] {
        try await evalDict("window.__fuzzInspect()")
    }

    private func checkInvariants(
        context: String,
        trace: [String],
        prevSameLineCaret: CaretMark? = nil,
        requireStrictMonotonic: Bool = false
    ) async throws -> CaretMark? {
        if !jsErrors.isEmpty {
            fail(context: context, reason: "JS errors: \(jsErrors.joined(separator: "; "))", trace: trace)
        }
        let snap = try await inspect()
        if let absIssues = snap["absoluteIssues"] as? [[String: Any]], !absIssues.isEmpty {
            fail(context: context, reason: "Editable text inside position:absolute: \(absIssues)", trace: trace)
        }
        if let alignIssues = snap["alignmentIssues"] as? [[String: Any]], !alignIssues.isEmpty {
            fail(context: context, reason: "Alignment invariant failed: \(alignIssues)", trace: trace)
        }
        let titleLeft = snap["titleLeft"] as? Double ?? 0
        let editorRight = snap["editorRight"] as? Double ?? 1000
        let composing = snap["composing"] as? Bool ?? false
        let lineNumber = snap["lineNumber"] as? Int ?? 0
        let selectionEmpty = snap["selectionEmpty"] as? Bool ?? true
        let inHangingMarker = snap["inHangingMarker"] as? Bool ?? false
        let visibleLen = snap["visibleLen"] as? Int ?? 0
        let lineClass = snap["lineClass"] as? String ?? ""
        guard let caret = snap["caret"] as? [String: Any],
              let caretLeft = caret["left"] as? Double,
              let caretTop = caret["top"] as? Double,
              caretLeft.isFinite, caretTop.isFinite
        else {
            fail(context: context, reason: "Missing or non-finite caret coordinates", trace: trace)
        }
        if ((!inHangingMarker || composing) && caretLeft < titleLeft - 2.5) || caretLeft > editorRight + 2.5 {
            fail(
                context: context,
                reason: "Caret escaped content column: caretLeft=\(caretLeft) titleLeft=\(titleLeft) editorRight=\(editorRight) composing=\(composing) doc=\(snap["doc"] ?? "")",
                trace: trace
            )
        }
        if composing, let compRect = snap["activeCompositionRect"] as? [String: Any],
           let compLeft = compRect["left"] as? Double, compLeft < titleLeft - 2.5
        {
            fail(
                context: context,
                reason: "Active IME composition escaped into left margin: compLeft=\(compLeft) titleLeft=\(titleLeft) doc=\(snap["doc"] ?? "")",
                trace: trace
            )
        }
        let measuredRight = composing ? (snap["lineEndRight"] as? Double ?? caretLeft) : caretLeft
        if let prev = prevSameLineCaret, prev.selectionEmpty, prev.lineNumber == lineNumber, prev.lineClass == lineClass, visibleLen > prev.visibleLen, abs(caretTop - prev.top) <= 6.0 {
            let tolerance = requireStrictMonotonic ? 2.0 : 8.0
            if measuredRight < prev.left - tolerance {
                fail(
                    context: context,
                    reason: "Caret moved backwards while typing/composing forward: prevLeft=\(prev.left) measuredRight=\(measuredRight) caretLeft=\(caretLeft) top=\(caretTop) composing=\(composing) doc=\(snap["doc"] ?? "")",
                    trace: trace
                )
            }
        }
        return CaretMark(top: caretTop, left: measuredRight, lineNumber: lineNumber, selectionEmpty: selectionEmpty, visibleLen: visibleLen, lineClass: lineClass)
    }

    private func runIMESequence(
        _ steps: [String],
        commit: Bool,
        context: String,
        trace: inout [String]
    ) async throws {
        var prev = try await checkInvariants(context: "\(context) before IME", trace: trace)
        let beforeSnap = try await inspect()
        let beforeEvents = beforeSnap["compEvents"] as? Int ?? 0
        var sawComposing = false
        var prevMarked = ""
        for (i, marked) in steps.enumerated() {
            trace.append("setMarkedText(\(jsonString(marked)))")
            try await setMarkedText(marked)
            let snap = try await inspect()
            let compEvents = snap["compEvents"] as? Int ?? 0
            if (snap["composing"] as? Bool) == true || compEvents > beforeEvents {
                sawComposing = true
            }
            let grew = i > 0 && marked.count > prevMarked.count && marked.utf16.count > prevMarked.utf16.count
            prev = try await checkInvariants(
                context: "\(context) ime[\(i)]=\(marked)",
                trace: trace,
                prevSameLineCaret: grew ? prev : nil,
                requireStrictMonotonic: true
            )
            prevMarked = marked
        }
        if !sawComposing {
            let snap = try? await inspect()
            fail(context: context, reason: "WebKit did not enter composing state during setMarkedText (snap=\(snap ?? [:]))", trace: trace)
        }
        if commit, let finalText = steps.last {
            trace.append("insertText(\(jsonString(finalText)))")
            try await insertText(finalText)
            _ = try await checkInvariants(context: "\(context) ime-commit", trace: trace)
        } else {
            trace.append("cancelMarkedText()")
            try await cancelMarkedText()
            _ = try await checkInvariants(context: "\(context) ime-cancel", trace: trace)
        }
    }

    func runAntiLayoutShiftTests() async throws {
        let doc = """
        Intro line
        # Heading One
        ## Heading Two
        ### Heading Three
        > Quoted line
        > # Quoted Heading
        Paragraph with **bold**, *italic*, ~~strike~~, `code`, [River](https://river.app), and $x^2 + 1$.
        - Bullet item
        - [ ] Unchecked task
        - [x] Checked task
        | Name | Score |
        | :--- | ---: |
        | **Ada** | 10 |
        | Bob | 20 |
        ```js
        const answer = 42
        ```
        $$
        \\sum_{i=1}^n i
        $$
        ---
        <svg width="200" height="20"><rect width="200" height="20" fill="gray"/></svg>
        End line
        """
        var trace = ["reset(anti-layout-shift fixture)"]
        try await reset(title: "Layout Fixture", text: doc)
        let initial = try await inspect()
        if (initial["tableCount"] as? Int ?? 0) < 1 {
            fail(context: "fixture table render", reason: "Expected rendered table", trace: trace)
        }
        if (initial["katexCount"] as? Int ?? 0) < 2 {
            fail(context: "fixture katex render", reason: "Expected inline + display KaTeX", trace: trace)
        }
        if (initial["svgCount"] as? Int ?? 0) < 1 {
            fail(context: "fixture svg render", reason: "Expected rendered SVG", trace: trace)
        }
        if (initial["hrCount"] as? Int ?? 0) < 1 {
            fail(context: "fixture hr render", reason: "Expected rendered horizontal rule", trace: trace)
        }
        if (initial["taskCount"] as? Int ?? 0) < 2 {
            fail(context: "fixture task render", reason: "Expected rendered task checkboxes", trace: trace)
        }
        if (initial["bulletCount"] as? Int ?? 0) < 1 {
            fail(context: "fixture bullet render", reason: "Expected rendered bullet", trace: trace)
        }
        if (initial["codeFenceClosedCount"] as? Int ?? 0) < 2 {
            fail(context: "fixture code fence collapse", reason: "Expected collapsed code fences", trace: trace)
        }

        let hangingTargets = [
            ("Heading One", "H1"),
            ("Heading Two", "H2"),
            ("Heading Three", "H3"),
            ("Quoted line", "Quote"),
            ("Quoted Heading", "Quote+H1"),
        ]
        for (needle, label) in hangingTargets {
            try await setCursor(0)
            let before = try await evalDict("""
                (() => {
                  const doc = window.river.view.state.doc.toString();
                  const idx = doc.indexOf(\(jsonString(needle)));
                  return { idx, rect: window.__fuzzRangeRect(idx, idx + 1) };
                })();
                """)
            guard let idx = before["idx"] as? Int, idx >= 0,
                  let beforeRect = before["rect"] as? [String: Any],
                  let beforeLeft = beforeRect["left"] as? Double,
                  let beforeTop = beforeRect["top"] as? Double
            else {
                fail(context: "anti-shift \(label)", reason: "Could not measure \(needle)", trace: trace)
            }
            trace.append("focus(\(label) @ \(idx + 2))")
            try await setCursor(idx + 2)
            _ = try await checkInvariants(context: "anti-shift focus \(label)", trace: trace)
            let after = try await evalDict("window.__fuzzRangeRect(\(idx), \(idx + 1)) || {}")
            guard let afterLeft = after["left"] as? Double, let afterTop = after["top"] as? Double else {
                fail(context: "anti-shift \(label)", reason: "Missing rect after focusing \(needle)", trace: trace)
            }
            if abs(afterLeft - beforeLeft) > 2.0 || abs(afterTop - beforeTop) > 2.0 {
                fail(
                    context: "anti-shift \(label)",
                    reason: "Layout shifted when focusing \(label): before=(\(beforeLeft),\(beforeTop)) after=(\(afterLeft),\(afterTop))",
                    trace: trace
                )
            }
        }

        try await setCursor(0)
        trace.append("click(.cm-table td)")
        if try await clickElement(".cm-table td", index: 0) {
            let tableEdit = try await inspect()
            if (tableEdit["tableSourceCount"] as? Int ?? 0) < 1 {
                fail(context: "table click-to-edit", reason: "Clicking table cell did not open table source", trace: trace)
            }
            _ = try await checkInvariants(context: "table edit active", trace: trace)
            trace.append("tableAction(done)")
            if !(try await triggerTableAction("done")) {
                fail(context: "table done button", reason: "Missing Done button while editing table", trace: trace)
            }
            let tableClosed = try await inspect()
            if (tableClosed["tableSourceCount"] as? Int ?? 0) != 0 || (tableClosed["tableCount"] as? Int ?? 0) < 1 {
                fail(context: "table done button", reason: "Done button did not collapse table cleanly", trace: trace)
            }
            trace.append("tableAction(add-row)")
            if !(try await triggerTableAction("add-row")) {
                fail(context: "table add-row", reason: "Missing + Row button", trace: trace)
            }
            _ = try await checkInvariants(context: "table add-row", trace: trace)
            trace.append("tableAction(add-col)")
            if !(try await triggerTableAction("add-col")) {
                fail(context: "table add-col", reason: "Missing + Col button", trace: trace)
            }
            _ = try await checkInvariants(context: "table add-col", trace: trace)
            let cols = try await evalDict("({ cols: window.river.view.contentDOM.querySelectorAll('.cm-table th').length, rows: window.river.view.contentDOM.querySelectorAll('.cm-table tbody tr').length })")
            if (cols["cols"] as? Int ?? 0) != 3 || (cols["rows"] as? Int ?? 0) != 3 {
                fail(context: "table add-row/add-col", reason: "Expected 3 cols and 3 rows, got \(cols)", trace: trace)
            }
            trace.append("tableAction(delete)")
            if !(try await triggerTableAction("delete")) {
                fail(context: "table delete", reason: "Missing Delete button", trace: trace)
            }
            let afterDelete = try await inspect()
            if (afterDelete["tableCount"] as? Int ?? 0) != 0 || (afterDelete["tableSourceCount"] as? Int ?? 0) != 0 {
                fail(context: "table delete", reason: "Delete button did not remove table", trace: trace)
            }
            _ = try await checkInvariants(context: "table delete", trace: trace)
            trace.append("river.undo() restore table")
            try await evalVoid("window.river.undo()")
            await settle()
            _ = try await checkInvariants(context: "table undo restore", trace: trace)
            try await setCursor(0)
        }

        try await setCursor(0)
        trace.append("click(.cm-task)")
        let beforeTaskDoc = (try await inspect())["doc"] as? String ?? ""
        if try await clickElement(".cm-task", index: 0) {
            let afterTaskDoc = (try await inspect())["doc"] as? String ?? ""
            if beforeTaskDoc == afterTaskDoc {
                fail(context: "task click toggle", reason: "Clicking task checkbox did not toggle task state", trace: trace)
            }
            _ = try await checkInvariants(context: "task click toggle", trace: trace)
        }

        trace.append("find('Heading')")
        let found = try await evalDict("(() => { const r = window.river.find('Heading', 0, false, { matchCase: false, wholeWord: false }); return { current: r[0], count: r[1] }; })()")
        if (found["count"] as? Int ?? 0) < 4 {
            fail(context: "find matches", reason: "Expected >= 4 matches for 'Heading', got \(found)", trace: trace)
        }
        try await evalVoid("window.river.endFind()")
        await settle()
        _ = try await checkInvariants(context: "after endFind", trace: trace)
    }

    func runTargetedRegressions() async throws {
        let telexWord = ["a", "á", "ád", "ádf", "ádfj", "ádfjk", "ádfjkj", "ádfjkjh", "ádfjkjhd"]
        let telexDiacritic = ["d", "đ", "đe", "đê", "đêm", "đêm ", "đêm n", "đêm na", "đêm nay"]
        let pinyinWord = ["n", "ni", "nih", "你", "你好", "你好世", "你好世界"]

        let prefixes = ["# ", "## ", "### ", "#### ", "##### ", "###### ", "> ", "> # ", "- ", "1. "]
        for prefix in prefixes {
            var trace: [String] = ["reset()", "insertText(\(jsonString(prefix)))"]
            try await reset(title: "Title", text: "")
            try await insertText(prefix)
            _ = try await checkInvariants(context: "regression prefix=\(prefix)", trace: trace)
            try await runIMESequence(telexWord, commit: true, context: "regression telex prefix=\(prefix)", trace: &trace)
        }

        do {
            var trace: [String] = ["reset()", "insertText(\"# \")"]
            try await reset(title: "Title", text: "")
            try await insertText("# ")
            try await runIMESequence(telexDiacritic, commit: true, context: "regression h1 telex diacritic", trace: &trace)
            trace.append("insertText(\"\\n\")")
            try await insertText("\n")
            try await insertText("## ")
            trace.append("insertText(\"## \")")
            try await runIMESequence(pinyinWord, commit: true, context: "regression h2 pinyin", trace: &trace)
        }

        do {
            var trace: [String] = ["reset()", "insertText(\"# \")"]
            try await reset(title: "Title", text: "")
            try await insertText("# ")
            try await runIMESequence(["a", "á", "ád"], commit: false, context: "regression h1 cancelled ime", trace: &trace)
        }
    }

    func runSeed(_ seed: UInt64, steps: Int) async throws {
        var rng = SplitMix64(seed: seed)
        var trace: [String] = ["reset()"]
        try await reset(title: "Fuzz \(seed)", text: "")

        let plainWords = ["hello", "world", "river", "notes", "code", " ", "123", "café", "😀"]
        let blockSnippets = [
            "# ", "## ", "### ", "> ", "> # ", "- ", "1. ", "- [ ] ", "- [x] ", "---\n",
            "| A | B |\n| :--- | ---: |\n| 1 | 2 |\n",
            "```js\nlet x = 1\n```\n",
            "$$\na + b\n$$\n",
            "$x^2$",
            "**bold**",
            "[link](https://example.com)",
            "<mark>hi</mark>",
            "<svg width=\"40\" height=\"20\"><rect width=\"40\" height=\"20\"/></svg>\n",
        ]
        let imeWords = [
            ["a", "á", "ád", "ádf", "ádfj"],
            ["o", "ô", "ôn", "ông"],
            ["u", "ư", "ươ", "ươn", "ương"],
            ["d", "đ", "đe", "đê", "đêm"],
            ["n", "ni", "你", "你好"],
        ]
        let prefixCommands = ["# ", "## ", "### ", "> ", "- ", "1. "]
        let wrapCommands = ["**", "*", "`"]
        let clickSelectors = [".cm-table td", ".cm-task", ".cm-math-inline", ".cm-math-display", ".cm-code"]

        for step in 0..<steps {
            let roll = rng.unit()
            let ctx = "seed=\(seed) step=\(step)"
            if roll < 0.22 {
                let snippet = rng.pick(blockSnippets)
                trace.append("newline+insert(\(jsonString(snippet)))")
                try await insertText("\n")
                try await insertText(snippet)
                _ = try await checkInvariants(context: ctx, trace: trace)
            } else if roll < 0.44 {
                let seq = rng.pick(imeWords)
                let shouldCommit = rng.unit() < 0.85
                try await runIMESequence(seq, commit: shouldCommit, context: ctx, trace: &trace)
            } else if roll < 0.56 {
                let word = rng.pick(plainWords)
                trace.append("insertText(\(jsonString(word)))")
                var prev = try await checkInvariants(context: "\(ctx) before type", trace: trace)
                for scalar in word {
                    let ch = String(scalar)
                    try await insertText(ch)
                    prev = try await checkInvariants(context: "\(ctx) type \(ch)", trace: trace, prevSameLineCaret: prev)
                }
            } else if roll < 0.64 {
                let p = rng.pick(prefixCommands)
                trace.append("river.prefix(\(jsonString(p)))")
                try await evalVoid("window.river.prefix(\(jsonString(p)))")
                await settle()
                _ = try await checkInvariants(context: ctx, trace: trace)
            } else if roll < 0.70 {
                let w = rng.pick(wrapCommands)
                trace.append("river.wrap(\(jsonString(w)))")
                try await evalVoid("window.river.wrap(\(jsonString(w)))")
                await settle()
                _ = try await checkInvariants(context: ctx, trace: trace)
            } else if roll < 0.78 {
                if rng.unit() < 0.4 {
                    let action = rng.pick(["add-row", "add-col", "edit", "done", "delete"])
                    trace.append("tableAction(\(action))")
                    _ = try await triggerTableAction(action)
                } else {
                    let selector = rng.pick(clickSelectors)
                    trace.append("click(\(selector))")
                    _ = try await clickElement(selector)
                }
                _ = try await checkInvariants(context: ctx, trace: trace)
            } else if roll < 0.85 {
                let snap = try await inspect()
                let doc = snap["doc"] as? String ?? ""
                let pos = doc.isEmpty ? 0 : rng.int(below: doc.utf16.count + 1)
                trace.append("setCursor(\(pos))")
                try await setCursor(pos)
                _ = try await checkInvariants(context: ctx, trace: trace)
            } else if roll < 0.91 {
                trace.append("deleteBackward()")
                try await deleteBackward()
                _ = try await checkInvariants(context: ctx, trace: trace)
            } else if roll < 0.94 {
                let q = rng.pick(["a", "1", "bold", "á", "x"])
                trace.append("find(\(jsonString(q)))+endFind()")
                try await evalVoid("window.river.find(\(jsonString(q)), 0, false, {}); window.river.endFind()")
                await settle()
                _ = try await checkInvariants(context: ctx, trace: trace)
            } else if roll < 0.97 {
                trace.append("river.undo()")
                try await evalVoid("window.river.undo()")
                await settle()
                _ = try await checkInvariants(context: ctx, trace: trace)
            } else {
                trace.append("river.redo()")
                try await evalVoid("window.river.redo()")
                await settle()
                _ = try await checkInvariants(context: ctx, trace: trace)
            }
        }
    }

    private func jsonString(_ string: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [string])
        let raw = String(decoding: data, as: UTF8.self)
        return String(raw.dropFirst().dropLast())
    }

    private func fail(context: String, reason: String, trace: [String]) -> Never {
        fputs("FAIL [\(context)]: \(reason)\n", stderr)
        fputs("Replay trace (\(trace.count) ops):\n", stderr)
        for (idx, item) in trace.enumerated() {
            fputs("  \(idx): \(item)\n", stderr)
        }
        exit(1)
    }
}

let env = ProcessInfo.processInfo.environment
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let editorDir = env["EDITOR_DIR"].map { URL(fileURLWithPath: $0) }
    ?? repoRoot.appendingPathComponent("Shared/Editor")

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

var activeRunner: FuzzRunner?

Task { @MainActor in
    let runner = FuzzRunner(editorDir: editorDir)
    activeRunner = runner
    do {
        try await runner.boot()
        if let singleSeed = env["FUZZ_SEED"].flatMap(UInt64.init) {
            let steps = env["FUZZ_STEPS"].flatMap(Int.init) ?? 40
            try await runner.runSeed(singleSeed, steps: steps)
            print("PASS WKWebView fuzz seed=\(singleSeed) steps=\(steps)")
        } else {
            try await runner.runAntiLayoutShiftTests()
            try await runner.runTargetedRegressions()
            let seedCount = env["FUZZ_SEEDS"].flatMap(Int.init) ?? 12
            let steps = env["FUZZ_STEPS"].flatMap(Int.init) ?? 35
            for i in 0..<seedCount {
                try await runner.runSeed(UInt64(2000 + i), steps: steps)
            }
            print("PASS WKWebView anti-layout-shift + targeted regressions + \(seedCount) seeds x \(steps) steps")
        }
        exit(0)
    } catch {
        fputs("ERROR: \(error)\n", stderr)
        exit(1)
    }
}

app.run()
