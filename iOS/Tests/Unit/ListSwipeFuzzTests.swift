@testable import RiverEditor
import UIKit
import WebKit
import XCTest

@MainActor
private final class PageErrors: NSObject, WKScriptMessageHandler {
    weak var webView: EditorWebView?
    var errors: [String] = []
    var ticks = 0

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        switch kind {
        case "ready":
            webView?.markReady()
        case "tick":
            ticks += 1
        case "error":
            errors.append(body["message"] as? String ?? "unknown")
        default:
            break
        }
    }
}

@MainActor
final class ListSwipeFuzzTests: XCTestCase {
    private static let note = """
    Opening words.

    - Apples
    - Pears
        - Conference
        - Williams

          a second paragraph
    - [ ] Buy bread
    - [x] Buy milk
        1. Whole
        2. Skimmed
    - \("A long item that wraps over several lines of the phone. " + "And then some more words follow it.")

    ## Steps

    1. Wash
    2. Peel
        - thinly
    3. Slice
    4.\u{20}

    > - quoted one
    > - quoted two

    | Name | Score |
    | --- | --- |
    | Ada | 10 |

    ```
    - not a list
    - in code
    ```

    Last line of text.
    """

    private static let script = """
    const view = window.river.view;
    let state = seed >>> 0;
    const unit = () => {
      state = (state + 0x6d2b79f5) >>> 0;
      let t = Math.imul(state ^ (state >>> 15), 1 | state);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
    const below = (n) => Math.floor(unit() * n);
    const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
    const text = () => view.state.doc.toString();
    const words = (doc) => doc.split("\\n").map((line) => line.replace(/^[ \\t>]*(?:(?:[-*+]|\\d+[.)])(?=[ \\t]|$)[ \\t]*)?/, "")).join("\\n");
    const touch = (target, x, y) => ({ identifier: 1, target, clientX: x, clientY: y, pageX: x + scrollX, pageY: y + scrollY });
    const send = (target, name, touches, changed) => {
      const event = new Event(name, { bubbles: true, cancelable: true });
      for (const [key, value] of [["touches", touches], ["targetTouches", touches], ["changedTouches", changed]]) {
        Object.defineProperty(event, key, { value });
      }
      target.dispatchEvent(event);
    };
    let moves = 0;
    const stuck = [];
    for (let step = 0; step < steps; step++) {
      if (!below(4)) view.contentDOM.blur();
      if (!below(5)) {
        view.focus();
        view.dispatch({ selection: { anchor: below(view.state.doc.length + 1) } });
      }
      const lines = [...view.contentDOM.querySelectorAll(".cm-line")];
      const line = lines[below(lines.length)];
      const box = line.getBoundingClientRect();
      const x = below(8) ? 60 + unit() * (innerWidth - 90) : unit() * innerWidth;
      const y = box.top + box.height / 2;
      const across = (below(2) ? 1 : -1) * unit() * 140;
      const down = below(4) ? (unit() - 0.5) * 16 : (unit() - 0.5) * 300;
      const twist = ["cancel", "second finger", "remote edit", "undo", "typing", "turn back", "gone"][below(16)] ?? "none";
      const before = text();
      const context = `seed ${seed} step ${step} ${twist} "${line.textContent}" from ${Math.round(x)} by ${Math.round(across)},${Math.round(down)}`;
      const count = 1 + below(8);
      let wanted = before;
      let isOver = false;
      send(line, "touchstart", [touch(line, x, y)], [touch(line, x, y)]);
      for (let index = 1; index <= count; index++) {
        const place = touch(line, x + across * index / count, y + down * index / count);
        send(line, "touchmove", [place], [place]);
        if (!below(6)) await wait(8 + below(20));
        if (index !== Math.ceil(count / 2)) continue;
        if (twist === "cancel") {
          send(line, "touchcancel", [], [place]);
          isOver = true;
          break;
        }
        if (twist === "second finger") {
          send(line, "touchstart", [place, { ...place, identifier: 2 }], [{ ...place, identifier: 2 }]);
          isOver = true;
          break;
        }
        if (twist === "remote edit") view.dispatch({ changes: { from: view.state.doc.length, insert: " more" } });
        if (twist === "typing") view.dispatch(view.state.replaceSelection("z"));
        if (twist === "undo") window.river.undo();
        if (twist === "gone") view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: before.replace("Apples", "Plums") } });
        wanted = text();
      }
      const isTurned = twist === "turn back";
      if (isTurned) send(line, "touchmove", [touch(line, x, y)], [touch(line, x, y)]);
      const isPulled = Math.abs(parseFloat(view.dom.style.getPropertyValue("--swipe"))) > 23;
      if (!isOver) send(line, "touchend", [], [touch(line, isTurned ? x : x + across, isTurned ? y : y + down)]);
      const after = text();
      if (isPulled && twist === "none" && after === wanted) stuck.push(`${context}\\n${wanted}`);
      if (words(after) !== words(wanted)) return { failure: `${context} changed the words\\n${wanted}\\n---\\n${after}` };
      if (after !== wanted) {
        moves++;
        if (!["none", "typing", "remote edit", "undo", "gone"].includes(twist)) return { failure: `${context} moved an item` };
        if (Math.abs(across) < 12 || Math.abs(across) <= Math.abs(down)) return { failure: `${context} was not a swipe` };
        if (!below(3)) {
          const place = view.state.selection.main.head;
          window.river.undo();
          if (text() !== wanted) return { failure: `${context} was not undone in one step\\n${wanted}\\n---\\n${text()}` };
          if (view.state.selection.main.head > view.state.doc.length || place > after.length) return { failure: `${context} lost the caret` };
        }
      }
      if (!below(5)) {
        await wait(280);
        if (view.contentDOM.querySelector(".cm-swiped")) return { failure: `${context} left an item sliding` };
        const shifted = [...view.contentDOM.querySelectorAll(".cm-line")].find((entry) => getComputedStyle(entry).transform !== "none");
        if (shifted) return { failure: `${context} left "${shifted.textContent}" shifted` };
      }
      if (text().length > 3000 || !below(40)) {
        view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: original } });
      }
    }
    return { moves, stuck };
    """

    func testRandomSwipesKeepTheNoteWhole() async throws {
        let environment = ProcessInfo.processInfo.environment
        let first = environment["FUZZ_SEED"].flatMap(Int.init) ?? 11
        let steps = environment["FUZZ_SWIPE_STEPS"].flatMap(Int.init) ?? 90
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.windowLevel = .normal + 1
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let root = try XCTUnwrap(window.rootViewController?.view)

        let messages = PageErrors()
        let webView = EditorWebView()
        messages.webView = webView
        webView.messages.target = messages
        webView.frame = root.bounds
        root.addSubview(webView)
        webView.load(URLRequest(url: EditorFiles.page))
        await webView.waitUntilReady()
        defer { webView.teardown() }

        var moves = 0
        for seed in first..<(first + 5) {
            await webView.load(images: [:], title: "Swipes", text: Self.note)
            let result = try await webView.callAsyncJavaScript(
                Self.script, arguments: ["seed": seed, "steps": steps, "original": Self.note], in: nil, contentWorld: .page
            ) as? [String: Any]
            XCTAssertNil(result?["failure"], result?["failure"] as? String ?? "")
            moves += result?["moves"] as? Int ?? 0
            XCTAssertEqual(result?["stuck"] as? [String], [], "An item was pulled far enough and did not move")
        }
        XCTAssertEqual(messages.errors, [])
        XCTAssertGreaterThan(moves, steps / 6, "Too few swipes moved an item")
        XCTAssertGreaterThan(messages.ticks, 0)
        print("swipe fuzz moved \(moves) items in \(steps * 5) gestures, \(messages.ticks) ticks")
    }
}
