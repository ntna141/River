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
    private let touchMode: Bool
    private var readyContinuation: CheckedContinuation<Void, Never>?
    private var isReady = false
    private var jsErrors: [String] = []
    private var caretMessages: [[String: Any]] = []
    private var isInTable = false
    private var isMenuOpen = false
    private var pickRequests: [Int] = []

    init(editorDir: URL, touchMode: Bool = false) {
        self.editorDir = editorDir
        self.touchMode = touchMode
        let config = WKWebViewConfiguration()
        let controller = WKUserContentController()
        if touchMode {
            let script = WKUserScript(
                source: "Object.defineProperty(navigator, 'maxTouchPoints', { get: () => 5, configurable: true });",
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
            controller.addUserScript(script)
        }
        config.userContentController = controller
        let width: CGFloat = touchMode ? 393 : 760
        let height: CGFloat = touchMode ? 852 : 1200
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        self.webView = WKWebView(frame: frame, configuration: config)
        self.window = NSWindow(
            contentRect: NSRect(x: -2400, y: 100, width: width, height: height),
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
        } else if kind == "caret" {
            caretMessages.append(body)
        } else if kind == "context" {
            isInTable = body["isInTable"] as? Bool ?? false
            isMenuOpen = body["isMenuOpen"] as? Bool ?? false
        } else if kind == "pickImages", let id = body["id"] as? Int {
            pickRequests.append(id)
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
            window.__fuzzFocusCount = 0;
            window.__fuzzBlurCount = 0;
            window.river.view.contentDOM.addEventListener("compositionstart", () => { window.__fuzzCompEvents += 1; });
            window.river.view.contentDOM.addEventListener("compositionupdate", () => { window.__fuzzCompEvents += 1; });
            window.river.view.contentDOM.addEventListener("focus", () => { window.__fuzzFocusCount += 1; });
            window.river.view.contentDOM.addEventListener("blur", () => { window.__fuzzBlurCount += 1; });
            window.__fuzzTouch = (opts) => {
              const x = opts.x;
              const y = opts.y;
              const dx = opts.dx || 0;
              const dy = opts.dy || 0;
              const duration = opts.duration || 25;
              const multi = Boolean(opts.multi);
              const cancel = Boolean(opts.cancel);
              const scrollDelta = opts.scrollDelta || 0;
              let target = opts.selector ? document.querySelector(opts.selector) : document.elementFromPoint(x, y);
              if (!target) target = document.body;
              if (opts.useTextNode) {
                const walker = document.createTreeWalker(target, NodeFilter.SHOW_TEXT);
                const textNode = walker.nextNode();
                if (textNode) target = textNode;
              }
              const makeTouch = (tx, ty, id = 1) => ({ identifier: id, target, clientX: tx, clientY: ty, pageX: tx + window.scrollX, pageY: ty + window.scrollY });
              const startEv = new Event("touchstart", { bubbles: true, cancelable: true });
              const t0 = makeTouch(x, y, 1);
              const startTouches = multi ? [t0, makeTouch(x + 20, y + 20, 2)] : [t0];
              Object.defineProperty(startEv, "touches", { value: startTouches });
              Object.defineProperty(startEv, "targetTouches", { value: startTouches });
              Object.defineProperty(startEv, "changedTouches", { value: startTouches });
              target.dispatchEvent(startEv);
              if (dx !== 0 || dy !== 0) {
                const moveEv = new Event("touchmove", { bubbles: true, cancelable: true });
                const tm = [makeTouch(x + dx, y + dy, 1)];
                Object.defineProperty(moveEv, "touches", { value: tm });
                Object.defineProperty(moveEv, "targetTouches", { value: tm });
                Object.defineProperty(moveEv, "changedTouches", { value: tm });
                target.dispatchEvent(moveEv);
              }
              if (scrollDelta !== 0) {
                window.scrollTo(0, Math.max(0, window.scrollY + scrollDelta));
              }
              const endName = cancel ? "touchcancel" : "touchend";
              const endEv = new Event(endName, { bubbles: true, cancelable: true });
              const te = [makeTouch(x + dx, y + dy, 1)];
              Object.defineProperty(endEv, "touches", { value: [] });
              Object.defineProperty(endEv, "targetTouches", { value: [] });
              Object.defineProperty(endEv, "changedTouches", { value: te });
              Object.defineProperty(endEv, "timeStamp", { value: startEv.timeStamp + duration });
              target.dispatchEvent(endEv);
              const v = window.river.view;
              const head = v.state.selection.main.head;
              const line = v.state.doc.lineAt(head);
              const rect = v.coordsAtPos(head);
              return {
                head,
                lineNumber: line.number,
                lineText: line.text,
                hasFocus: document.activeElement === v.contentDOM,
                scrollY: window.scrollY,
                caretTop: rect ? rect.top : null,
                caretBottom: rect ? rect.bottom : null,
                targetTag: target.nodeType === 3 ? "#text" : target.tagName,
                inCell: Boolean(v.domAtPos(head).node.parentElement?.closest(".cm-table-cell") ?? v.domAtPos(head).node.closest?.(".cm-table-cell")),
              };
            };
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
                if (lineDOM && (lineDOM.classList.contains("cm-code") || lineDOM.classList.contains("cm-math-lines") || lineDOM.classList.contains("cm-table-row"))) {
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
                    const slack = heading[1].length > 4 && titleRect.left < 32 ? 20 : 2.5;
                    if (delta > slack) {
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
                const quoteMark = quote ? view.domAtPos(line.from + 1).node : null;
                const isInCode = (quoteMark?.nodeType === 1 ? quoteMark : quoteMark?.parentElement)?.closest?.(".cm-inline-code");
                const isList = Boolean(lineDOM?.classList.contains("cm-list"));
                const item = isList && /^((?:[ \\t]*>[ \\t]?)*[ \\t]*(?:[-*+](?: \\[[ xX]\\])?|\\d{1,9}[.)]) )[\\p{L}\\d](?!\\d*[.)])/u.exec(text);
                if (item) {
                  const contentStart = line.from + item[1].length;
                  const first = window.__fuzzRangeRect(contentStart, contentStart + 1);
                  const lineStyle = getComputedStyle(lineDOM);
                  const expected = lineDOM.getBoundingClientRect().left + parseFloat(lineStyle.borderLeftWidth) + parseFloat(lineStyle.paddingLeft);
                  if (first && Math.abs(first.left - expected) > 2.5) {
                    alignmentIssues.push({ kind: "list-align", line: text, contentLeft: first.left, expected });
                  }
                }
                if (quote && !isInCode && !isList) {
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
              const formulas = [...curLineDOM?.querySelectorAll(".cm-math-inline") ?? []].reduce((sum, el) => sum + el.innerText.length, 0);
              const visibleLen = curLineDOM ? curLineDOM.innerText.length - formulas : currentLine.text.length;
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
                isOutOfStep: view.docView.tile.length !== doc.length,
                isTableBroken: [...view.contentDOM.querySelectorAll(".cm-table-row")].some((row) => {
                  const cells = [...row.querySelectorAll(".cm-table-cell")];
                  return !cells.length || cells.some((cell) => cell.parentElement !== row);
                }),
                inCell: Boolean((view.domAtPos(head).node.nodeType === 1 ? view.domAtPos(head).node : view.domAtPos(head).node.parentElement)?.closest(".cm-table-cell")),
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
        if snap["isOutOfStep"] as? Bool == true {
            fail(context: context, reason: "The page no longer covers the whole note: \(snap["doc"] ?? "")", trace: trace)
        }
        if snap["isTableBroken"] as? Bool == true {
            fail(context: context, reason: "A table row has text outside its cells: \(snap["doc"] ?? "")", trace: trace)
        }
        if (snap["lineClass"] as? String ?? "").contains("cm-table-row"), snap["inCell"] as? Bool != true, snap["composing"] as? Bool != true {
            fail(context: context, reason: "The caret is in a table but not in a cell: head=\(snap["head"] ?? "") doc=\(snap["doc"] ?? "")", trace: trace)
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
        if let prev = prevSameLineCaret, prev.selectionEmpty, prev.lineNumber == lineNumber, prev.lineClass == lineClass, !lineClass.contains("cm-table-row"), visibleLen > prev.visibleLen, abs(caretTop - prev.top) <= 6.0 {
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
        trace.append("click(.cm-table-cell)")
        let heights = "[...document.querySelectorAll('.cm-table-row')].map((row) => Math.round(row.getBoundingClientRect().height)).join()"
        let restingHeights = try await evalDict("({ rows: \(heights) })")["rows"] as? String
        if !(try await clickElement(".cm-table-row:not(.cm-table-head) > .cm-table-cell", index: 0)) {
            fail(context: "table click", reason: "Missing table cell", trace: trace)
        }
        let clicked = try await checkInvariants(context: "table cell click", trace: trace)
        _ = clicked
        if try await evalDict("({ rows: \(heights) })")["rows"] as? String != restingHeights {
            fail(context: "table cell click", reason: "The table changed shape when a cell was clicked", trace: trace)
        }
        if (try await inspect())["inCell"] as? Bool != true {
            fail(context: "table cell click", reason: "The caret is not in the cell", trace: trace)
        }
        for (action, size) in [("add-row", "2x3"), ("add-col", "3x3"), ("align-right", "3x3"), ("delete-col", "2x3"), ("delete-row", "2x2"), ("delete", "0x0")] {
            trace.append("river.table(\(action))")
            try await evalVoid("window.river.table(\(jsonString(action)))")
            await settle()
            _ = try await checkInvariants(context: "table \(action)", trace: trace)
            let shown = try await evalDict("({ size: `${document.querySelectorAll('.cm-table-head > .cm-table-cell').length}x${document.querySelectorAll('.cm-table-row:not(.cm-table-head)').length}` })")["size"] as? String
            if shown != size {
                fail(context: "table \(action)", reason: "Expected \(size), got \(shown ?? "nothing")", trace: trace)
            }
        }
        trace.append("river.undo() restore table")
        try await evalVoid("window.river.undo()")
        await settle()
        _ = try await checkInvariants(context: "table undo restore", trace: trace)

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

    private func press(_ key: String, code: Int) async throws {
        try await evalVoid("""
            window.river.view.contentDOM.dispatchEvent(new KeyboardEvent("keydown", {
              key: \(jsonString(key)), code: \(jsonString(key)), keyCode: \(code), which: \(code), bubbles: true, cancelable: true
            }));
            """)
        await settle(40)
    }

    private func slashOptions() async throws -> [String] {
        let found = try await evalDict("""
            ({ labels: [...document.querySelectorAll(".cm-slash li .cm-completionLabel")].map((label) => label.textContent) })
            """)
        return found["labels"] as? [String] ?? []
    }

    private func answerPick(with lines: [String]) async throws {
        guard let id = pickRequests.popLast() else { return }
        let list = lines.map { jsonString($0) }.joined(separator: ", ")
        try await evalVoid("window.river.insertPictures(\(id), [\(list)])")
        await settle()
    }

    func runBlockTests() async throws {
        let choices = [
            ("ta", "Table", "| Column 1 | Column 2 |"), ("todo", "Checklist", "- [ ] "), ("h1", "Title", "# "),
            ("code", "Code block", "```"), ("div", "Divider", "---"), ("math", "Formula", "$$"),
        ]
        for (typed, label, written) in choices {
            var trace = ["reset()", "insertText(/\(typed))"]
            let context = "slash \(typed)"
            try await reset(text: "first")
            try await setCursor(5)
            try await insertText("\n")
            for character in "/\(typed)" {
                try await insertText(String(character))
            }
            await settle(150)
            let options = try await slashOptions()
            if !options.contains(label) || !isMenuOpen {
                fail(context: context, reason: "Expected \(label) in an open menu, got \(options) open=\(isMenuOpen)", trace: trace)
            }
            trace.append("Enter")
            while try await evalDict("({ label: document.querySelector('.cm-slash li[aria-selected] .cm-completionLabel')?.textContent ?? '' })")["label"] as? String != label {
                try await press("ArrowDown", code: 40)
            }
            try await press("Enter", code: 13)
            let doc = (try await inspect())["doc"] as? String ?? ""
            if doc.contains("/\(typed)") || !doc.contains(written) {
                fail(context: context, reason: "Choosing \(label) left \(doc.debugDescription)", trace: trace)
            }
            if isMenuOpen {
                fail(context: context, reason: "The menu stayed open", trace: trace)
            }
            if isInTable != (label == "Table") {
                fail(context: context, reason: "Wrong table state \(isInTable)", trace: trace)
            }
            _ = try await checkInvariants(context: context, trace: trace)
            try await evalVoid("window.river.undo()")
            await settle()
            let undone = (try await inspect())["doc"] as? String ?? ""
            if !undone.contains("/\(typed)") {
                fail(context: context, reason: "One undo did not bring the typed text back: \(undone.debugDescription)", trace: trace)
            }
        }

        do {
            let trace = ["insertText(/)", "Escape"]
            try await reset(text: "")
            try await insertText("/")
            await settle(150)
            if try await slashOptions().count < 8 || !isMenuOpen {
                fail(context: "slash alone", reason: "Expected the whole menu", trace: trace)
            }
            try await press("Escape", code: 27)
            let doc = (try await inspect())["doc"] as? String ?? ""
            if isMenuOpen || doc != "/" {
                fail(context: "slash escape", reason: "Escape should close the menu and keep the slash", trace: trace)
            }
        }

        do {
            let trace = ["insert(table)", "table(add-row)", "table(add-col)", "table(delete)"]
            try await reset(text: "before\nafter")
            try await evalVoid("window.river.insert('table')")
            await settle()
            if !isInTable {
                fail(context: "table bar", reason: "The caret is in a new table but it was not reported", trace: trace)
            }
            try await evalVoid("window.river.table('add-row'); window.river.table('add-col')")
            await settle()
            let size = try await evalDict("({ cols: document.querySelectorAll('.cm-table-head > .cm-table-cell').length, rows: document.querySelectorAll('.cm-table-row:not(.cm-table-head)').length })")
            if size["cols"] as? Int != 3 || size["rows"] as? Int != 2 {
                fail(context: "table bar", reason: "Expected 3 columns and 2 rows, got \(size)", trace: trace)
            }
            try await evalVoid("window.river.table('delete')")
            await settle()
            let doc = (try await inspect())["doc"] as? String ?? ""
            if doc.contains("|") || !doc.hasPrefix("before") || !doc.hasSuffix("after") || isInTable {
                fail(context: "table bar", reason: "Deleting the table left \(doc.debugDescription)", trace: trace)
            }
        }

        do {
            let trace = ["insert(image)", "insertPictures"]
            try await reset(text: "before\nafter")
            try await setCursor(3)
            pickRequests.removeAll()
            try await evalVoid("window.river.insert('image')")
            await settle()
            if pickRequests.count != 1 {
                fail(context: "pick images", reason: "Expected one request, got \(pickRequests)", trace: trace)
            }
            try await answerPick(with: ["![](a.png)", "![](b.png)"])
            let doc = (try await inspect())["doc"] as? String ?? ""
            if doc != "before\n\n![](a.png)\n![](b.png)\n\nafter" {
                fail(context: "pick images", reason: "Pictures landed wrong: \(doc.debugDescription)", trace: trace)
            }
        }
    }

    private func lineAtCaret() async throws -> String {
        try await evalDict("""
            (() => {
              const { state } = window.river.view;
              const { head } = state.selection.main;
              const line = state.doc.lineAt(head);
              return { text: `${line.text.slice(0, head - line.from)}^${line.text.slice(head - line.from)}` };
            })();
            """)["text"] as? String ?? ""
    }

    func runTableTests() async throws {
        var trace = ["reset(table)"]
        func expect(_ line: String, _ context: String) async throws {
            await settle()
            _ = try await checkInvariants(context: context, trace: trace)
            let found = try await lineAtCaret()
            if found != line {
                let doc = (try await inspect())["doc"] as? String ?? ""
                fail(context: context, reason: "Expected \(line.debugDescription), got \(found.debugDescription) in \(doc.debugDescription)", trace: trace)
            }
        }
        func type(_ text: String) async throws {
            trace.append("type(\(text))")
            for character in text { try await insertText(String(character)) }
        }
        for (offset, line) in [(25, "| ád^ |  |"), (26, "| ád^ |  |")] {
            try await reset(text: "| a | b |\n| --- | --- |\n|  |  |")
            trace = ["reset(blank cell)", "caret(\(offset))"]
            try await evalVoid("window.river.view.focus(); window.river.view.dispatch({ selection: { anchor: \(offset) }, filter: false })")
            try await runIMESequence(["a", "á", "ád"], commit: true, context: "compose at the edge of an empty cell", trace: &trace)
            await settle(200)
            try await expect(line, "compose at the edge of an empty cell")
        }
        trace = ["reset(table)"]
        try await reset(text: "Intro\n\n| Item | Price |\n| --- | ---: |\n| Milk | 3 |\n| Jam |\n\nEnd")
        trace.append("click(Milk)")
        _ = try await clickElement(".cm-table-row:nth-of-type(3) > .cm-table-cell", index: 1)
        try await expect("| Milk | ^3 |", "click a right aligned cell")
        try await type("1|2 ")
        try await expect("| Milk | 1\\|2 ^3 |", "type a pipe")
        try await press("Tab", code: 9)
        try await expect("| Jam^ |", "tab to the next row")
        try await press("Tab", code: 9)
        try await expect("| Jam | ^ |", "tab into a missing cell")
        try await type("4")
        try await press("Enter", code: 13)
        try await expect("|  | ^ |", "Enter adds a row")
        try await runIMESequence(["a", "á", "ád"], commit: true, context: "compose in an empty cell", trace: &trace)
        await settle(200)
        try await expect("|  | ád^ |", "compose in an empty cell")
        try await press("Enter", code: 13)
        try await press("Backspace", code: 8)
        try await expect("|  | ád^ |", "backspace removes the empty row")
        try await press("Enter", code: 13)
        try await press("Enter", code: 13)
        try await expect("^", "a second Enter leaves")
        try await type("x")
        try await expect("x^", "typing after the table")
        try await press("ArrowUp", code: 38)
        try await press("ArrowUp", code: 38)
        let doc = (try await inspect())["doc"] as? String ?? ""
        if doc != "Intro\n\n| Item | Price |\n| --- | ---: |\n| Milk | 1\\|2 3 |\n| Jam | 4 |\n|  | ád |\n\nx\nEnd" {
            fail(context: "table text", reason: "The note reads \(doc.debugDescription)", trace: trace)
        }
        try await evalVoid("window.river.selectAll()")
        await settle()
        try await insertText("z")
        let replaced = (try await inspect())["doc"] as? String ?? ""
        if replaced.trimmingCharacters(in: .newlines) != "z" {
            fail(context: "replace a note with a table", reason: "Something stayed behind: \(replaced.debugDescription)", trace: trace)
        }
    }

    func runTitleUndoTests() async throws {
        let trace = ["type in the note", "focus the title", "undo", "type in the title", "undo", "redo"]
        func state() async throws -> String {
            await settle()
            return try await evalDict("({ all: `${document.getElementById('title').value}|${window.river.view.state.doc}` })")["all"] as? String ?? ""
        }
        try await reset(title: "Name", text: "body")
        try await insertText("new ")
        try await evalVoid("window.river.focusTitle(); window.river.undo()")
        var found = try await state()
        if found != "Name|new body" {
            fail(context: "title undo", reason: "Undo in the title changed the note: \(found)", trace: trace)
        }
        try await evalVoid("(() => { const title = document.getElementById('title'); title.value = 'Name 2'; title.dispatchEvent(new Event('input')); window.river.undo(); })()")
        found = try await state()
        if found != "Name|new body" {
            fail(context: "title undo", reason: "The title did not go back: \(found)", trace: trace)
        }
        try await evalVoid("window.river.redo()")
        found = try await state()
        if found != "Name 2|new body" {
            fail(context: "title redo", reason: "The title did not come back: \(found)", trace: trace)
        }
        try await evalVoid("window.river.focus(false); window.river.undo()")
        found = try await state()
        if found != "Name 2|body" {
            fail(context: "note undo", reason: "Undo in the note went wrong: \(found)", trace: trace)
        }
    }

    func runTableTouchTests() async throws {
        var trace = ["reset(table)"]
        try await reset(text: "Intro\n\n| Item | Price |\n| --- | --- |\n| Milk |  |\n| Jam |")
        for index in [0, 3, 5, 2] {
            try await evalVoid("if (document.activeElement instanceof HTMLElement) document.activeElement.blur();")
            await settle(15)
            let spot = try await evalDict("""
                (() => {
                  const el = document.querySelectorAll(".cm-table-cell")[\(index)];
                  el.dataset.probe = "1";
                  const r = el.getBoundingClientRect();
                  return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
                })();
                """)
            guard let x = spot["x"] as? Double, let y = spot["y"] as? Double else { continue }
            caretMessages.removeAll()
            trace.append("touchTap(cell \(index))")
            let res = try await evalDict("window.__fuzzTouch({ x: \(x), y: \(y), selector: '[data-probe]' })")
            await settle(20)
            _ = try await checkInvariants(context: "touch cell \(index)", trace: trace)
            let place = try await evalDict("""
                (() => {
                  const view = window.river.view;
                  const { node } = view.domAtPos(view.state.selection.main.head);
                  const cell = (node.nodeType === 1 ? node : node.parentElement).closest(".cm-table-cell");
                  return { index: [...document.querySelectorAll(".cm-table-cell")].indexOf(cell) };
                })();
                """)
            if place["index"] as? Int != index || res["hasFocus"] as? Bool != true || caretMessages.last?["focus"] as? Bool != true {
                fail(context: "touch cell \(index)", reason: "Landed in \(place), \(res), \(caretMessages)", trace: trace)
            }
            try await evalVoid("document.querySelectorAll('[data-probe]').forEach((el) => delete el.dataset.probe)")
        }
        trace.append("touchTap(below)")
        _ = try await evalDict("window.__fuzzTouch({ x: 60, y: 800 })")
        await settle(20)
        let head = try await inspect()
        if head["inCell"] as? Bool == true || (head["doc"] as? String)?.hasSuffix("|\n\n") != true {
            fail(context: "touch below a table", reason: "No room below the table: \(head["doc"] ?? "")", trace: trace)
        }
    }

    func runHeadingMarkerTests() async throws {
        let words = "Heading words"
        for level in 1...6 {
            let mark = String(repeating: "#", count: level)
            let context = "heading marker level=\(level)"
            let trace = ["reset()", "setCursor(heading)"]
            try await reset(text: "intro\n\(mark) \(words)\nend")
            let start = 6 + level + 1
            func left() async throws -> Double? {
                try await evalDict("window.__fuzzRangeRect(\(start), \(start + 1)) || {}")["left"] as? Double
            }
            let resting = try await left()
            try await setCursor(start + 3)
            let editing = try await left()
            let marker = try await evalDict("window.__fuzzRangeRect(6, \(6 + level)) || {}")
            guard let resting, let editing, let markerLeft = marker["left"] as? Double, let markerRight = marker["right"] as? Double else {
                fail(context: context, reason: "Could not measure the marker", trace: trace)
            }
            if markerLeft < 1 || markerRight - markerLeft < 4 || markerRight > editing + 0.5 {
                fail(context: context, reason: "The marker is cut off: left=\(markerLeft) right=\(markerRight) words=\(editing)", trace: trace)
            }
            if abs(editing - resting) > (level < 4 ? 2 : 20) {
                fail(context: context, reason: "The words moved from \(resting) to \(editing)", trace: trace)
            }
            _ = try await checkInvariants(context: context, trace: trace)
            try await evalVoid("document.activeElement.blur()")
            await settle()
            if let hidden = try await evalDict("window.__fuzzRangeRect(6, \(6 + level)) || {}")["left"] {
                fail(context: context, reason: "The marker shows while nothing is being edited: \(hidden)", trace: trace)
            }
        }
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
        let prefixCommands = ["# ", "## ", "### ", "> ", "- ", "1. ", "- [ ] "]
        let blockNames = ["table", "code", "divider", "formula", "image", "checklist", "numbered", "title"]
        let wrapCommands = ["**", "*", "`"]
        let clickSelectors = [".cm-table-cell", ".cm-task", ".cm-math-inline", ".cm-math-display", ".cm-code"]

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
            } else if roll < 0.58 {
                let name = rng.pick(blockNames)
                trace.append("river.insert(\(name))")
                try await evalVoid("window.river.insert(\(jsonString(name)))")
                await settle()
                if name == "image" {
                    try await answerPick(with: rng.unit() < 0.5 ? [] : ["![](a.png)"])
                }
                _ = try await checkInvariants(context: ctx, trace: trace)
            } else if roll < 0.60 {
                let typed = rng.pick(["/", "/ta", "/li", "/zz", "/code"])
                let key = rng.pick([("Enter", 13), ("Escape", 27), ("Tab", 9), ("ArrowDown", 40)])
                trace.append("newline+slash(\(typed), \(key.0))")
                try await insertText("\n")
                for character in typed {
                    try await insertText(String(character))
                }
                await settle(130)
                try await press(key.0, code: key.1)
                try await answerPick(with: ["![](a.png)"])
                _ = try await checkInvariants(context: ctx, trace: trace)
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
                    let action = rng.pick(["add-row", "add-col", "align-center", "delete-row", "delete-col", "delete"])
                    trace.append("river.table(\(action))")
                    try await evalVoid("window.river.table(\(jsonString(action)))")
                    await settle()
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
                try await evalVoid("window.river.find(\(jsonString(q)), 0, false, {}); window.river.endFind(); window.river.focus(false)")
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

    func runTouchFuzz(seedCount: Int = 8, stepsPerSeed: Int = 25) async throws {
        let richDoc = """
        Intro line with **bold text**, *italic*, [River](https://river.app), and $x^2 + 1$.

        ## Section Heading

        > Quoted thought about smooth touch focus.

        - Bullet item with **emphasis**

        - [ ] Unchecked task

        | Name | Score |
        | :--- | ---: |
        | Ada | 10 |
        | Bob | 20 |

        ---

        Plain line near the bottom of the fixture.
        """
        var trace = ["touch reset(richDoc)"]
        caretMessages.removeAll()
        try await reset(title: "Touch Fixture", text: richDoc)
        try await evalVoid("if (document.activeElement instanceof HTMLElement) document.activeElement.blur(); window.scrollTo(0, 0);")
        await settle(25)

        let quoteTarget = try await evalDict("""
            (() => {
              const v = window.river.view;
              const doc = v.state.doc.toString();
              const idx = doc.indexOf("Quoted thought");
              const r = window.__fuzzRangeRect(idx + 3, idx + 4);
              const b = v.contentDOM.getBoundingClientRect();
              return { x: r ? (r.left + r.right) / 2 : 120, y: r ? (r.top + r.bottom) / 2 : 240, left: b.left, right: b.right, expectedLine: v.state.doc.lineAt(idx).number };
            })();
            """)
        let qx = quoteTarget["x"] as? Double ?? 120
        let qy = quoteTarget["y"] as? Double ?? 240
        let expectedQuoteLine = quoteTarget["expectedLine"] as? Int ?? 0

        caretMessages.removeAll()
        trace.append("touchTap(quote text node)")
        let quoteRes = try await evalDict("window.__fuzzTouch({ x: \(qx), y: \(qy), useTextNode: true })")
        await settle(20)
        guard let lastQuoteCaret = caretMessages.last, (lastQuoteCaret["focus"] as? Bool) == true else {
            fail(context: "touch quote tap", reason: "Expected caret focus message on hidden-markdown quote tap, got \(caretMessages)", trace: trace)
        }
        if (quoteRes["lineNumber"] as? Int) != expectedQuoteLine {
            fail(context: "touch quote tap", reason: "Expected line \(expectedQuoteLine), got \(quoteRes)", trace: trace)
        }

        let headBeforeBounce = quoteRes["head"] as? Int ?? 0
        trace.append("tapCursor lock check")
        let headAfterBounce = try await evalDict("""
            (() => {
              const v = window.river.view;
              v.dispatch({ selection: { anchor: 0 }, userEvent: "select" });
              return { head: v.state.selection.main.head };
            })();
            """)["head"] as? Int ?? -1
        if headAfterBounce != headBeforeBounce {
            fail(context: "touch tapCursor lock", reason: "Native select bounced caret from \(headBeforeBounce) to \(headAfterBounce)", trace: trace)
        }

        try await evalVoid("if (document.activeElement instanceof HTMLElement) document.activeElement.blur();")
        await settle(20)
        let plainTarget = try await evalDict("""
            (() => {
              const v = window.river.view;
              const doc = v.state.doc.toString();
              const idx = doc.indexOf("Plain line near");
              const r = window.__fuzzRangeRect(idx + 2, idx + 3);
              const b = v.contentDOM.getBoundingClientRect();
              return { y: r ? (r.top + r.bottom) / 2 : 500, left: b.left, right: b.right };
            })();
            """)
        let py = plainTarget["y"] as? Double ?? 500
        let leftMarginX = max(2.0, (plainTarget["left"] as? Double ?? 20) - 14)
        let rightMarginX = min(391.0, (plainTarget["right"] as? Double ?? 373) + 14)
        for (label, mx) in [("left-margin", leftMarginX), ("right-margin", rightMarginX)] {
            caretMessages.removeAll()
            trace.append("touchTap(\(label) x=\(mx) y=\(py))")
            let res = try await evalDict("window.__fuzzTouch({ x: \(mx), y: \(py) })")
            await settle(20)
            guard let msg = caretMessages.last,
                  (msg["focus"] as? Bool) == true,
                  (msg["immediate"] as? Bool) == true
            else {
                fail(context: "touch \(label)", reason: "Expected immediate focus caret message for \(label), got \(caretMessages)", trace: trace)
            }
            if (res["hasFocus"] as? Bool) != true {
                fail(context: "touch \(label)", reason: "Expected view.hasFocus after \(label) tap, got \(res)", trace: trace)
            }
            try await evalVoid("if (document.activeElement instanceof HTMLElement) document.activeElement.blur();")
            await settle(15)
        }

        for widgetSelector in [".cm-bullet", ".cm-math-inline", ".cm-hr"] {
            try await evalVoid("if (document.activeElement instanceof HTMLElement) document.activeElement.blur();")
            await settle(15)
            let geom = try await evalDict("""
                (() => {
                  const el = document.querySelector(\(jsonString(widgetSelector)));
                  if (!el) return { found: false };
                  el.scrollIntoView({ block: "center" });
                  const r = el.getBoundingClientRect();
                  return { found: true, x: r.left + Math.max(1, Math.min(r.width / 2, 12)), y: r.top + Math.max(1, r.height / 2) };
                })();
                """)
            guard (geom["found"] as? Bool) == true,
                  let wx = geom["x"] as? Double,
                  let wy = geom["y"] as? Double
            else {
                fail(context: "touch widget \(widgetSelector)", reason: "Missing widget \(widgetSelector)", trace: trace)
            }
            caretMessages.removeAll()
            trace.append("touchTap(widget \(widgetSelector))")
            let res = try await evalDict("window.__fuzzTouch({ x: \(wx), y: \(wy), selector: \(jsonString(widgetSelector)) })")
            await settle(20)
            guard let msg = caretMessages.last,
                  (msg["focus"] as? Bool) == true,
                  (msg["immediate"] as? Bool) == true
            else {
                fail(context: "touch widget \(widgetSelector)", reason: "Expected immediate focus for \(widgetSelector), got \(caretMessages)", trace: trace)
            }
            if (res["hasFocus"] as? Bool) != true {
                fail(context: "touch widget \(widgetSelector)", reason: "Widget tap did not focus editor: \(res)", trace: trace)
            }
        }

        try await setCursor(0)
        await settle(15)
        for excluded in ["#title", ".cm-task", "a[data-href]"] {
            let geom = try await evalDict("""
                (() => {
                  const el = document.querySelector(\(jsonString(excluded)));
                  if (!el) return { found: false };
                  el.scrollIntoView({ block: "center" });
                  const r = el.getBoundingClientRect();
                  return { found: true, x: r.left + r.width / 2, y: r.top + r.height / 2 };
                })();
                """)
            if (geom["found"] as? Bool) == true,
               let ex = geom["x"] as? Double,
               let ey = geom["y"] as? Double {
                caretMessages.removeAll()
                trace.append("touchTap(excluded \(excluded))")
                _ = try await evalDict("window.__fuzzTouch({ x: \(ex), y: \(ey), selector: \(jsonString(excluded)) })")
                await settle(15)
                let focusMessages = caretMessages.filter { ($0["focus"] as? Bool) == true }
                if !focusMessages.isEmpty {
                    fail(context: "touch excluded \(excluded)", reason: "Excluded target emitted body focus message: \(focusMessages)", trace: trace)
                }
            }
        }

        caretMessages.removeAll()
        trace.append("touchDrag(dx=24)")
        _ = try await evalDict("window.__fuzzTouch({ x: \(qx), y: \(qy), dx: 24, dy: 0 })")
        trace.append("touchLongPress(duration=560)")
        _ = try await evalDict("window.__fuzzTouch({ x: \(qx), y: \(qy), duration: 560 })")
        trace.append("touchMulti")
        _ = try await evalDict("window.__fuzzTouch({ x: \(qx), y: \(qy), multi: true })")
        trace.append("touchCancel")
        _ = try await evalDict("window.__fuzzTouch({ x: \(qx), y: \(qy), cancel: true })")
        await settle(15)
        if caretMessages.contains(where: { ($0["focus"] as? Bool) == true }) {
            fail(context: "touch non-taps", reason: "Drag/long-press/multi-touch/cancel emitted focus: \(caretMessages)", trace: trace)
        }

        caretMessages.removeAll()
        trace.append("touchJitter(dx=8,dy=6)")
        _ = try await evalDict("window.__fuzzTouch({ x: \(qx), y: \(qy), dx: 8, dy: 6 })")
        await settle(15)
        if !caretMessages.contains(where: { ($0["focus"] as? Bool) == true }) {
            fail(context: "touch jitter", reason: "Small 10px jitter should still register as tap", trace: trace)
        }

        trace.append("touch focusContent re-focus")
        let focusCheck = try await evalDict("""
            (() => {
              window.river.view.contentDOM.focus({ preventScroll: true });
              const beforeFocus = window.__fuzzFocusCount;
              const beforeBlur = window.__fuzzBlurCount;
              const beforeScroll = window.scrollY;
              window.river.focusContent();
              return {
                focusDelta: window.__fuzzFocusCount - beforeFocus,
                blurDelta: window.__fuzzBlurCount - beforeBlur,
                scrollDelta: Math.abs(window.scrollY - beforeScroll),
                hasFocus: document.activeElement === window.river.view.contentDOM,
              };
            })();
            """)
        if (focusCheck["hasFocus"] as? Bool) != true || (focusCheck["focusDelta"] as? Int ?? 0) < 1 || (focusCheck["blurDelta"] as? Int ?? 0) < 1 {
            fail(context: "touch focusContent", reason: "focusContent did not cycle focus cleanly: \(focusCheck)", trace: trace)
        }

        try await reset(title: "Short Touch", text: "Line one\nLine two")
        try await evalVoid("if (document.activeElement instanceof HTMLElement) document.activeElement.blur(); window.scrollTo(0, 0);")
        await settle(20)
        caretMessages.removeAll()
        trace.append("touchTap(short note empty bottom)")
        let shortRes = try await evalDict("window.__fuzzTouch({ x: 190, y: 680 })")
        await settle(20)
        guard let shortCaret = caretMessages.last,
              (shortCaret["focus"] as? Bool) == true
        else {
            fail(context: "touch short empty bottom", reason: "Expected focus below short note, got \(caretMessages)", trace: trace)
        }
        let shortLen = (try await inspect())["doc"].flatMap { ($0 as? String)?.utf16.count } ?? -1
        if (shortRes["head"] as? Int) != shortLen {
            fail(context: "touch short empty bottom", reason: "Expected caret at doc end \(shortLen), got \(shortRes)", trace: trace)
        }

        let snippets = [
            "Plain paragraph with **bold** and *italic* words wrapping cleanly across lines.",
            "## Heading With Hidden Syntax",
            "> Quoted paragraph with hanging marker and smooth scrolling.",
            "- Bullet list entry with **emphasis** and `inline code`.",
            "Inline math formula $a^2 + b^2 = c^2$ inside a sentence.",
            "---",
            "| Col A | Col B |\n| :--- | ---: |\n| One | Two |",
            "- [ ] Task item",
            "Paragraph with [link](https://example.com) and trailing words.",
        ]
        for i in 0..<seedCount {
            let seed = UInt64(5000 + i)
            var rng = SplitMix64(seed: seed)
            var seedTrace = ["touchSeed(\(seed))"]
            let isShort = i % 3 == 0
            let blockCount = isShort ? rng.int(below: 3) + 1 : rng.int(below: 20) + 18
            var blocks: [String] = []
            for _ in 0..<blockCount {
                blocks.append(rng.pick(snippets))
            }
            try await reset(title: "Touch Seed \(seed)", text: blocks.joined(separator: "\n\n"))
            await settle(25)

            for step in 0..<stepsPerSeed {
                let ctx = "touchSeed=\(seed) step=\(step)"
                let metrics = try await evalDict("""
                    (() => {
                      const titleBottom = document.getElementById("title").getBoundingClientRect().bottom;
                      const bounds = window.river.view.contentDOM.getBoundingClientRect();
                      const maxScroll = Math.max(0, document.documentElement.scrollHeight - window.innerHeight);
                      return {
                        titleBottom,
                        left: bounds.left,
                        right: bounds.right,
                        width: window.innerWidth,
                        height: window.innerHeight,
                        maxScroll,
                        scrollY: window.scrollY,
                      };
                    })();
                    """)
                let maxScroll = metrics["maxScroll"] as? Double ?? 0
                if rng.unit() < 0.35 && maxScroll > 20 {
                    let targetScroll = rng.unit() * maxScroll
                    seedTrace.append("scrollTo(\(Int(targetScroll)))")
                    try await evalVoid("window.scrollTo(0, \(targetScroll));")
                    await settle(15)
                }
                if rng.unit() < 0.55 {
                    try await evalVoid("if (document.activeElement instanceof HTMLElement) document.activeElement.blur();")
                }

                let geom = try await evalDict("""
                    (() => {
                      const titleBottom = document.getElementById("title").getBoundingClientRect().bottom;
                      const bounds = window.river.view.contentDOM.getBoundingClientRect();
                      return { titleBottom, left: bounds.left, right: bounds.right, width: window.innerWidth, height: window.innerHeight };
                    })();
                    """)
                let minY = max(20.0, (geom["titleBottom"] as? Double ?? 80) + 12)
                let maxY = max(minY + 40, (geom["height"] as? Double ?? 852) - 40)
                let y = minY + rng.unit() * (maxY - minY)
                let left = geom["left"] as? Double ?? 20
                let right = geom["right"] as? Double ?? 373
                let width = geom["width"] as? Double ?? 393

                let roll = rng.unit()
                let x: Double
                let dx: Double
                let dy: Double
                let expectNonTap: Bool
                if roll < 0.18 {
                    x = max(2.0, left - 10)
                    dx = 0
                    dy = 0
                    expectNonTap = false
                } else if roll < 0.36 {
                    x = min(width - 2, right + 10)
                    dx = 0
                    dy = 0
                    expectNonTap = false
                } else if roll < 0.52 {
                    x = left + rng.unit() * max(10, right - left)
                    dx = 22
                    dy = 12
                    expectNonTap = true
                } else {
                    x = left + rng.unit() * max(10, right - left)
                    dx = (rng.unit() - 0.5) * 14
                    dy = (rng.unit() - 0.5) * 14
                    expectNonTap = false
                }

                let hitInfo = try await evalDict("""
                    (() => {
                      const el = document.elementFromPoint(\(x), \(y));
                      const excluded = Boolean(el?.closest?.("#title, #cover, a[data-href], input.cm-task"));
                      const editable = Boolean(el?.isContentEditable);
                      return { excluded, editable };
                    })();
                    """)
                let isExcluded = (hitInfo["excluded"] as? Bool) == true
                let wasEditable = (hitInfo["editable"] as? Bool) == true

                caretMessages.removeAll()
                seedTrace.append("touch(x=\(Int(x)),y=\(Int(y)),dx=\(Int(dx)),dy=\(Int(dy)),excl=\(isExcluded))")
                let res = try await evalDict("window.__fuzzTouch({ x: \(x), y: \(y), dx: \(dx), dy: \(dy) })")
                await settle(15)

                if !jsErrors.isEmpty {
                    fail(context: ctx, reason: "JS errors during touch fuzz: \(jsErrors.joined(separator: "; "))", trace: seedTrace)
                }
                let focusMsgs = caretMessages.filter { ($0["focus"] as? Bool) == true }
                if expectNonTap || isExcluded {
                    if !focusMsgs.isEmpty {
                        fail(context: ctx, reason: "Unexpected focus caret on drag/excluded target: \(focusMsgs)", trace: seedTrace)
                    }
                } else {
                    guard let msg = focusMsgs.last,
                          let top = msg["top"] as? Double,
                          let bottom = msg["bottom"] as? Double,
                          top.isFinite, bottom.isFinite, bottom >= top - 0.5
                    else {
                        fail(context: ctx, reason: "Valid tap missed focus caret message (msgs=\(caretMessages), res=\(res))", trace: seedTrace)
                    }
                    if !wasEditable {
                        if (msg["immediate"] as? Bool) != true || (res["hasFocus"] as? Bool) != true {
                            fail(context: ctx, reason: "Non-editable tap did not immediately focus (msg=\(msg), res=\(res))", trace: seedTrace)
                        }
                    }
                }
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
var activeTouchRunner: FuzzRunner?

Task { @MainActor in
    let runner = FuzzRunner(editorDir: editorDir)
    activeRunner = runner
    do {
        try await runner.boot()
        if env["FUZZ_TOUCH_ONLY"] == "1" {
            let touchRunner = FuzzRunner(editorDir: editorDir, touchMode: true)
            activeTouchRunner = touchRunner
            try await touchRunner.boot()
            try await touchRunner.runHeadingMarkerTests()
            try await touchRunner.runTableTouchTests()
            let touchSeeds = env["FUZZ_TOUCH_SEEDS"].flatMap(Int.init) ?? 8
            let touchSteps = env["FUZZ_TOUCH_STEPS"].flatMap(Int.init) ?? 25
            try await touchRunner.runTouchFuzz(seedCount: touchSeeds, stepsPerSeed: touchSteps)
            print("PASS WKWebView touch \(touchSeeds) seeds x \(touchSteps) steps")
        } else if let singleSeed = env["FUZZ_SEED"].flatMap(UInt64.init) {
            let steps = env["FUZZ_STEPS"].flatMap(Int.init) ?? 40
            try await runner.runSeed(singleSeed, steps: steps)
            print("PASS WKWebView fuzz seed=\(singleSeed) steps=\(steps)")
        } else {
            try await runner.runAntiLayoutShiftTests()
            try await runner.runBlockTests()
            try await runner.runTableTests()
            try await runner.runTitleUndoTests()
            try await runner.runTargetedRegressions()
            let seedCount = env["FUZZ_SEEDS"].flatMap(Int.init) ?? 12
            let steps = env["FUZZ_STEPS"].flatMap(Int.init) ?? 35
            for i in 0..<seedCount {
                try await runner.runSeed(UInt64(2000 + i), steps: steps)
            }
            let touchRunner = FuzzRunner(editorDir: editorDir, touchMode: true)
            activeTouchRunner = touchRunner
            try await touchRunner.boot()
            try await touchRunner.runHeadingMarkerTests()
            try await touchRunner.runTableTouchTests()
            let touchSeeds = env["FUZZ_TOUCH_SEEDS"].flatMap(Int.init) ?? 8
            let touchSteps = env["FUZZ_TOUCH_STEPS"].flatMap(Int.init) ?? 25
            try await touchRunner.runTouchFuzz(seedCount: touchSeeds, stepsPerSeed: touchSteps)
            print("PASS WKWebView anti-layout-shift + targeted regressions + \(seedCount) seeds x \(steps) steps + touch \(touchSeeds) seeds x \(touchSteps) steps")
        }
        exit(0)
    } catch {
        fputs("ERROR: \(error)\n", stderr)
        exit(1)
    }
}

app.run()
