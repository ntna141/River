#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import RiverEditor

@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) final class EditorPageTests {
    final class Note {
        var title = ""
        var text = ""
    }

    actor Requests {
        private(set) var all: [String] = []

        func add(_ name: String, _ maxSide: Int) {
            all.append("\(name) \(maxSide)")
        }
    }

    private let window: NSWindow

    init() {
        _ = NSApplication.shared
        EditorFiles.folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("../../../Shared/Editor").standardizedFileURL
        window = NSWindow(contentRect: NSRect(x: -2400, y: 100, width: 760, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
    }

    private func openPage() async throws -> EditorWebView {
        let view = EditorPool.shared.take()
        view.frame = window.contentView!.bounds
        window.contentView!.addSubview(view)
        await view.waitUntilReady()
        try #require(view.isReady)
        return view
    }

    private func close(_ view: EditorWebView) {
        view.teardown()
        window.close()
    }

    private func value(_ script: String, in view: EditorWebView) async throws -> String? {
        try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? String
    }

    private func eventually(_ condition: () async throws -> Bool) async throws -> Bool {
        for _ in 0..<200 {
            if try await condition() { return true }
            try await Task.sleep(for: .milliseconds(25))
        }
        return false
    }

    @Test func aNoteIsShownAndThenClearedForReuse() async throws {
        let view = try await openPage()
        defer { close(view) }
        await view.load(images: [:], title: "Shopping", text: "buy **milk**", loadImage: { _, _ in nil })
        #expect(try await value("return document.getElementById('title').value", in: view) == "Shopping")
        #expect(try await value("return river.view.state.doc.toString()", in: view) == "buy **milk**")
        #expect(view.loaded?.text == "buy **milk**")

        view.resetForReuse()
        #expect(view.loaded == nil)
        #expect(view.files.loadImage == nil)
        #expect(try await eventually { try await value("return river.view.state.doc.toString()", in: view) == "" })
    }

    @Test func imagesAreAskedForByNameAndOnlyWhenKnown() async throws {
        let view = try await openPage()
        defer { close(view) }
        let requests = Requests()
        await view.load(
            images: ["image-1.png": EditorImage(id: "one", size: CGSize(width: 40, height: 20))],
            title: "", text: "![a](image-1.png)\n\n![b](unknown.png)\n\nend",
            loadImage: { name, maxSide in
                await requests.add(name, maxSide)
                return nil
            }
        )
        #expect(try await eventually { await !requests.all.isEmpty })
        try await Task.sleep(for: .milliseconds(100))
        #expect(await Set(requests.all) == ["image-1.png 1600"])
    }

    @Test func typingAndOutsideChangesReachEachOther() async throws {
        let view = try await openPage()
        defer { close(view) }
        let note = Note()
        note.title = "Shopping"
        note.text = "buy milk"
        var shown = false
        let editor = MarkdownEditor(
            text: Binding(get: { note.text }, set: { note.text = $0 }),
            title: Binding(get: { note.title }, set: { note.title = $0 }),
            isLoaded: true, areImagesLoaded: true, images: [:], controller: .init(), prepared: view
        ) { shown = true }
        let coordinator = editor.makeCoordinator()
        coordinator.attach(view)
        #expect(try await eventually { shown })

        view.call("river.view.dispatch({ changes: { from: river.view.state.doc.length, insert: ' and eggs' } })")
        #expect(try await eventually { note.text == "buy milk and eggs" })

        note.text = "buy bread"
        coordinator.update()
        #expect(try await eventually { try await value("return river.view.state.doc.toString()", in: view) == "buy bread" })
    }
}
#endif
