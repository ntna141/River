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

    let window: NSWindow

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

    func value(_ script: String, in view: EditorWebView) async throws -> String? {
        try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page) as? String
    }

    func eventually(_ condition: () async throws -> Bool) async throws -> Bool {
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

    @Test func theControllerKnowsWhenTheCaretIsInATable() async throws {
        let view = try await openPage()
        defer { close(view) }
        let note = Note()
        note.text = "Prices"
        var shown = false
        let controller = MarkdownEditor.Controller(canPickImages: false)
        controller.view = view
        let editor = MarkdownEditor(
            text: Binding(get: { note.text }, set: { note.text = $0 }),
            title: Binding(get: { note.title }, set: { note.title = $0 }),
            isLoaded: true, areImagesLoaded: true, images: [:], addImage: { _ in nil }, controller: controller
        ) { shown = true }
        let coordinator = editor.surface.makeCoordinator()
        coordinator.attach(view)
        #expect(try await eventually { shown })

        controller.insert(.table)
        #expect(try await eventually { controller.isInTable })
        #expect(note.text == "Prices\n\n| Column 1 | Column 2 |\n| --- | --- |\n|  |  |\n\n")
        controller.changeTable(.addRow)
        #expect(try await eventually { note.text.contains("|  |  |\n|  |  |") })
        controller.changeTable(.addColumn)
        controller.changeTable(.alignRight)
        #expect(try await eventually { note.text.contains("| --- | ---: | --- |") })
        controller.changeTable(.deleteColumn)
        controller.changeTable(.deleteRow)
        #expect(try await eventually { note.text.contains("| --- | --- |\n|  |  |\n\n") })
        controller.changeTable(.delete)
        #expect(try await eventually { !controller.isInTable && !note.text.contains("|") })

        view.call("river.view.dispatch({ changes: { from: river.view.state.doc.length, insert: '/' }, selection: { anchor: river.view.state.doc.length + 1 }, userEvent: 'input.type' })")
        #expect(try await eventually { controller.isMenuOpen })
        let labels = "return [...document.querySelectorAll('.cm-slash .cm-completionLabel')].map((label) => label.textContent).join()"
        #expect(try await value(labels, in: view) == "Title,Heading,Subhead,List,Numbered,Checklist,Quote,Table,Code block,Divider,Formula")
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
            isLoaded: true, areImagesLoaded: true, images: [:], addImage: { _ in nil }, controller: .init()
        ) { shown = true }
        let coordinator = editor.surface.makeCoordinator()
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
