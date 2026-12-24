#if os(macOS)
import AppKit
import Testing
@testable import RiverEditor

private final class FocusedWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct EditorTypingTests {
    private let window: NSWindow

    init() {
        _ = NSApplication.shared
        EditorFiles.folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("../../../Shared/Editor").standardizedFileURL
        window = FocusedWindow(
            contentRect: NSRect(x: -2400, y: 100, width: 600, height: 700), styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
    }

    private func click(_ selector: String, in view: EditorWebView) async throws {
        let found = try await view.callAsyncJavaScript(
            "const box = document.querySelector(selector).getBoundingClientRect(); return [box.x + box.width / 2, box.y + box.height / 2]",
            arguments: ["selector": selector], in: nil, contentWorld: .page
        )
        let middle = try #require(found as? [Double])
        let place = view.convert(NSPoint(x: middle[0], y: view.isFlipped ? middle[1] : view.bounds.height - middle[1]), to: nil)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try #require(NSEvent.mouseEvent(
                with: kind, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )))
        }
        try await Task.sleep(for: .milliseconds(150))
    }

    private func press(_ character: String, _ code: UInt16) throws {
        for kind in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(try #require(NSEvent.keyEvent(
                with: kind, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: character, charactersIgnoringModifiers: character,
                isARepeat: false, keyCode: code
            )))
        }
    }

    @Test(arguments: [".cm-hr", ".cm-bullet", ".cm-math-inline", ".cm-picture", ".cm-table-cell"])
    func lettersStillArriveAfterClicking(_ selector: String) async throws {
        let view = EditorPool.shared.take()
        view.frame = window.contentView!.bounds
        window.contentView!.addSubview(view)
        await view.waitUntilReady()
        defer {
            view.teardown()
            window.close()
        }
        await view.load(
            images: ["a.png": EditorImage(id: "a", size: CGSize(width: 40, height: 20))], title: "Title",
            text: "start\n\n---\n\n- item\n\nsum $x^2$ here\n\n![](a.png)\n\n| a | b |\n| --- | --- |\n| c | d |\n\nend"
        )
        window.makeFirstResponder(view)
        view.call("river.focus(true)")
        try await Task.sleep(for: .milliseconds(150))
        try await click(selector, in: view)
        try press("x", 7)
        var isTyped = false
        for _ in 0..<40 where !isTyped {
            try await Task.sleep(for: .milliseconds(25))
            let count = try await view.callAsyncJavaScript(
                "return river.view.state.doc.toString().split('x').length", arguments: [:], in: nil, contentWorld: .page
            )
            isTyped = count as? Int == 3
        }
        #expect(isTyped)
    }
}
#endif
