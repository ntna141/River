#if os(macOS)
import AppKit
import Observation
import SwiftUI
import Testing
@testable import RiverEditor

extension EditorPageTests {
    @MainActor @Observable final class Desk {
        var title = "Shopping"
        var text = "buy milk"
        var images: [String: EditorImage] = [:]
        var joinsTitle = false
        var isLoaded = true
        var isOpen = false
        var prepared: PreparedEditor?
        var shownCount = 0
        var added: [Data] = []
        var addImage: @MainActor (Data) async -> String? = { _ in nil }
        var copied: [String] = []
        var copyImage: @MainActor (String) async -> String? = { _ in nil }
        let controller = MarkdownEditor.Controller()
        let stage = EditorStage()
    }

    struct DeskView: View {
        let desk: Desk

        var body: some View {
            ZStack {
                StageHost(stage: desk.stage).opacity(0)
                if desk.isOpen {
                    MarkdownEditor(
                        text: Bindable(desk).text, title: Bindable(desk).title, joinsTitle: desk.joinsTitle,
                        isLoaded: desk.isLoaded, areImagesLoaded: true, images: desk.images,
                        addImage: { data in
                            desk.added.append(data)
                            return await desk.addImage(data)
                        },
                        copyImage: { image in
                            desk.copied.append(image)
                            return await desk.copyImage(image)
                        },
                        controller: desk.controller, prepared: desk.prepared
                    ) { desk.shownCount += 1 }
                }
            }
        }
    }

    private func open(_ desk: Desk) {
        EditorPool.shared.clear()
        window.contentView = NSHostingView(rootView: DeskView(desk: desk))
        window.contentView!.layoutSubtreeIfNeeded()
    }

    private func finish(_ desk: Desk) async throws {
        desk.isOpen = false
        _ = try await eventually { desk.controller.view == nil }
        EditorPool.shared.clear()
        window.contentView = nil
        window.close()
    }

    private func body(of view: EditorWebView) async throws -> String? {
        try await value("return river.view.state.doc.toString()", in: view)
    }

    @Test func aPreparedNoteOpensAsItIsAndStaysInStep() async throws {
        let desk = Desk()
        open(desk)
        let prepared = try #require(await desk.stage.prepare { EditorNote(title: desk.title, text: desk.text) })
        #expect(prepared.view.superview == nil)
        desk.prepared = prepared
        desk.isOpen = true
        #expect(try await eventually { desk.controller.view === prepared.view && prepared.view.window != nil })
        #expect(try await body(of: prepared.view) == "buy milk")
        #expect(desk.shownCount == 0)

        prepared.view.call("river.view.dispatch({ changes: { from: river.view.state.doc.length, insert: ' and eggs' } })")
        #expect(try await eventually { desk.text == "buy milk and eggs" })

        desk.text = "buy bread"
        #expect(try await eventually { try await body(of: prepared.view) == "buy bread" })

        desk.title = "Bakery"
        #expect(try await eventually {
            try await value("return document.getElementById('title').value", in: prepared.view) == "Bakery"
        })

        desk.images = ["a.png": EditorImage(id: "a", size: nil)]
        #expect(try await eventually { prepared.view.files.images == desk.images })
        try await finish(desk)
    }

    private func openNote(_ desk: Desk) async throws -> EditorWebView {
        open(desk)
        desk.isOpen = true
        #expect(try await eventually { desk.shownCount == 1 })
        return try #require(desk.controller.view)
    }

    private func paste(_ contents: [String], words: String = "", into element: String = "river.view.contentDOM", in view: EditorWebView) async throws {
        _ = try await view.callAsyncJavaScript(
            """
            const data = new DataTransfer()
            for (const text of contents) data.items.add(new File([text], "a.png", { type: "image/png" }))
            if (words) data.setData("text/plain", words)
            \(element).dispatchEvent(new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true }))
            """,
            arguments: ["contents": contents, "words": words], in: nil, contentWorld: .page
        )
    }

    private func paste(_ types: [String: String], in view: EditorWebView) async throws {
        _ = try await view.callAsyncJavaScript(
            """
            const data = new DataTransfer()
            for (const [type, text] of Object.entries(types)) data.setData(type, text)
            river.view.contentDOM.dispatchEvent(new ClipboardEvent("paste", { clipboardData: data, bubbles: true, cancelable: true }))
            """,
            arguments: ["types": types], in: nil, contentWorld: .page
        )
    }

    @Test func aPictureCopiedFromOneNoteIsCopiedIntoTheNext() async throws {
        let first = Desk()
        first.text = "Look\n\n![](image-1.png)"
        first.images = ["image-1.png": EditorImage(id: "picture-one", size: nil)]
        let from = try await openNote(first)
        let taken = try #require(try await from.callAsyncJavaScript(
            """
            river.view.focus()
            river.view.dispatch({ selection: { anchor: 0, head: river.view.state.doc.length } })
            await new Promise((done) => setTimeout(done, 100))
            getSelection().selectAllChildren(river.view.contentDOM)
            const data = new DataTransfer()
            const event = new ClipboardEvent("copy", { clipboardData: data, bubbles: true, cancelable: true })
            river.view.contentDOM.dispatchEvent(event)
            return Object.fromEntries(data.types.map((type) => [type, data.getData(type)]))
            """, in: nil, contentWorld: .page
        ) as? [String: String])
        try await finish(first)

        let second = Desk()
        second.text = ""
        second.copyImage = { _ in "image-2.png" }
        let view = try await openNote(second)
        try await paste(taken, in: view)
        #expect(try await eventually { second.text == "Look\n\n![](image-2.png)" }, "\(taken) \(second.text)")
        #expect(second.copied == ["picture-one"])
        try await finish(second)
    }

    @Test func formattedTextIsPastedAsMarkdown() async throws {
        let desk = Desk()
        desk.text = ""
        let view = try await openNote(desk)
        try await paste([
            "text/plain": "Plan Eggs and milk", "text/html": "<h2>Plan</h2><ul><li><b>Eggs</b> and <a href='https://a.com'>milk</a></li></ul>",
        ], in: view)
        #expect(try await eventually { desk.text == "## Plan\n\n- **Eggs** and [milk](https://a.com)" }, "\(desk.text)")
        try await finish(desk)
    }

    @Test func turningBoldOffLeavesNoMarks() async throws {
        let desk = Desk()
        desk.text = ""
        let view = try await openNote(desk)
        for step in ["river.wrap('**')", "river.view.dispatch(river.view.state.replaceSelection('loud'))", "river.wrap('**')",
                     "river.view.dispatch(river.view.state.replaceSelection(' quiet'))"] {
            _ = try await view.callAsyncJavaScript(step, in: nil, contentWorld: .page)
        }
        #expect(try await eventually { desk.text == "**loud** quiet" }, "\(desk.text)")
        try await finish(desk)
    }

    @Test func pastedImagesAppearWhereTheyWerePastedOnceTheyAreKnown() async throws {
        let desk = Desk()
        desk.addImage = { String(decoding: $0, as: UTF8.self) + ".png" }
        let view = try await openNote(desk)
        view.call("river.view.dispatch({ selection: { anchor: 3 } })")
        try await paste(["one", "two"], in: view)
        #expect(try await eventually { desk.added == [Data("one".utf8), Data("two".utf8)] })
        view.call("river.view.dispatch({ changes: { from: 0, insert: 'please ' } })")
        #expect(try await eventually { desk.text == "please buy milk" })
        try await Task.sleep(for: .milliseconds(100))
        #expect(desk.text == "please buy milk")

        desk.images = ["one.png": EditorImage(id: "1", size: nil), "two.png": EditorImage(id: "2", size: nil)]
        #expect(try await eventually { desk.text == "please buy\n![](one.png)\n![](two.png)\n milk" })
        #expect(try await value("return String(document.querySelectorAll('.cm-picture').length)", in: view) == "2")
        #expect(try await value("return String(river.view.state.selection.main.head)", in: view) == "37")

        view.call("river.undo()")
        #expect(try await eventually { desk.text == "please buy milk" })
        try await finish(desk)
    }

    @Test func anImagePastedIntoTheTitleGoesToTheTopOfTheNote() async throws {
        let desk = Desk()
        desk.images = ["a.png": EditorImage(id: "a", size: nil)]
        desk.addImage = { _ in "a.png" }
        let view = try await openNote(desk)
        try await paste(["one"], into: "document.getElementById('title')", in: view)
        #expect(try await eventually { desk.text == "![](a.png)\nbuy milk" })
        #expect(desk.title == "Shopping")
        try await finish(desk)
    }

    @Test(arguments: [false, true])
    func aNoteThatStartsWithAPictureOpensWithoutItsSource(joinsTitle: Bool) async throws {
        let desk = Desk()
        desk.joinsTitle = joinsTitle
        desk.images = ["z.png": EditorImage(id: "z", size: nil)]
        desk.text = "![](z.png)\n\nbuy milk"
        let view = try await openNote(desk)
        let sources = "return String(document.querySelectorAll('.cm-picture-source').length)"
        let pictures = "return String(document.querySelectorAll('.cm-picture').length)"
        #expect(try await value(pictures, in: view) == "1")
        #expect(try await value(sources, in: view) == "0")

        view.call("river.focus(true)")
        #expect(try await eventually {
            try await value("return river.view.state.sliceDoc(river.view.state.selection.main.head)", in: view) == "buy milk"
        })
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await value(pictures, in: view) == "1")
        #expect(try await value(sources, in: view) == "0")

        view.call("river.view.dispatch({ selection: { anchor: river.view.state.doc.toString().indexOf('![') } })")
        #expect(try await eventually { try await value(sources, in: view) == "1" })
        #expect(desk.text == "![](z.png)\n\nbuy milk")
        try await finish(desk)
    }

    @Test func aNoteThatIsOnlyAPictureShowsItsSourceOnceItIsBeingWritten() async throws {
        let desk = Desk()
        desk.images = ["z.png": EditorImage(id: "z", size: nil)]
        desk.text = "![](z.png)"
        let view = try await openNote(desk)
        let sources = "return String(document.querySelectorAll('.cm-picture-source').length)"
        #expect(try await value(sources, in: view) == "0")
        view.call("river.focus(true)")
        #expect(try await eventually { try await value(sources, in: view) == "1" })
        try await finish(desk)
    }

    private func type(_ text: String, in view: EditorWebView) {
        view.call(
            "const { from, to } = river.view.state.selection.main; river.view.dispatch({ changes: { from, to, insert: text }, "
                + "selection: { anchor: from + text.length }, userEvent: 'input.type' })",
            ["text": text]
        )
    }

    private func press(_ key: String, in view: EditorWebView) {
        view.call(
            "river.view.contentDOM.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }))", ["key": key]
        )
    }

    @Test func aNewNoteIsWrittenInOneField() async throws {
        let desk = Desk()
        desk.joinsTitle = true
        desk.title = ""
        desk.text = ""
        desk.addImage = { _ in "a.png" }
        let view = try await openNote(desk)
        #expect(try await value("return getComputedStyle(document.getElementById('titleRow')).display", in: view) == "none")
        #expect(try await value("return river.view.contentDOM.getAttribute('autocorrect')", in: view) == "on")
        #expect(try await value("return river.view.contentDOM.getAttribute('autocapitalize')", in: view) == "sentences")
        #expect(try await value("return String(document.querySelectorAll('.cm-untitled').length)", in: view) == "1")

        view.call("river.focusTitle()")
        type("Harbour", in: view)
        press("Enter", in: view)
        type("quiet water", in: view)
        #expect(try await eventually { desk.title == "Harbour" && desk.text == "quiet water" })
        #expect(try await body(of: view) == "Harbour\nquiet water")

        view.call("river.focusTitle()")
        type(" log", in: view)
        #expect(try await eventually { desk.title == "Harbour log" })
        press("Enter", in: view)
        type("very ", in: view)
        #expect(try await eventually { desk.text == "very quiet water" })
        #expect(desk.title == "Harbour log")

        desk.title = "Bakery"
        #expect(try await eventually { try await body(of: view) == "Bakery\nvery quiet water" })
        desk.text = "buy bread"
        #expect(try await eventually { try await body(of: view) == "Bakery\nbuy bread" })
        #expect(desk.title == "Bakery")

        desk.images = ["a.png": EditorImage(id: "a", size: nil)]
        view.call("river.focusTitle()")
        try await paste(["one"], in: view)
        #expect(try await eventually { desk.text == "![](a.png)\nbuy bread" })
        #expect(desk.title == "Bakery")
        view.call("river.focusTitle(); river.insert('divider')")
        #expect(try await eventually { desk.text.hasSuffix("---\n") })
        #expect(desk.title == "Bakery")
        try await finish(desk)
    }

    @Test func theNextNoteGetsItsTitleFieldBack() async throws {
        let first = Desk()
        first.joinsTitle = true
        let view = try await openNote(first)
        #expect(try await body(of: view) == "Shopping\nbuy milk")
        first.isOpen = false
        #expect(try await eventually { first.controller.view == nil })
        let second = Desk()
        window.contentView = NSHostingView(rootView: DeskView(desk: second))
        second.isOpen = true
        #expect(try await eventually { second.shownCount == 1 })
        let next = try #require(second.controller.view)
        #expect(try await body(of: next) == "buy milk")
        #expect(try await value("return document.getElementById('title').value", in: next) == "Shopping")
        #expect(try await value("return river.view.contentDOM.getAttribute('autocorrect')", in: next) == "off")
        #expect(try await value("return String(document.documentElement.classList.contains('joined'))", in: next) == "false")
        try await finish(second)
    }

    @Test func anImageThatCannotBeAddedLeavesTheNoteAlone() async throws {
        let desk = Desk()
        let view = try await openNote(desk)
        try await paste(["one"], in: view)
        #expect(try await eventually { desk.added.count == 1 })
        try await Task.sleep(for: .milliseconds(100))
        #expect(desk.text == "buy milk")
        try await finish(desk)
    }

    @Test func wordsWinOverAnImageOfThem() async throws {
        let desk = Desk()
        let view = try await openNote(desk)
        try await paste(["one"], words: "bread and ", in: view)
        #expect(try await eventually { desk.text == "bread and buy milk" })
        #expect(desk.added.isEmpty)
        try await finish(desk)
    }

    @Test func anImageStillBeingAddedWhenTheNoteClosesIsKept() async throws {
        let desk = Desk()
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        desk.addImage = { _ in
            for await _ in gate { break }
            return "a b.png"
        }
        let view = try await openNote(desk)
        try await paste(["one"], in: view)
        #expect(try await eventually { desk.added.count == 1 })
        desk.isOpen = false
        #expect(try await eventually { desk.controller.view == nil })
        open.yield()
        #expect(try await eventually { desk.text == "buy milk\n![](a%20b.png)\n" })
        try await finish(desk)
    }

    @Test func anUnpreparedNoteWaitsForItsTextAndIsClearedWhenClosed() async throws {
        let desk = Desk()
        desk.isLoaded = false
        open(desk)
        desk.isOpen = true
        #expect(try await eventually { desk.controller.view?.isReady == true })
        try await Task.sleep(for: .milliseconds(100))
        #expect(desk.shownCount == 0)

        desk.isLoaded = true
        #expect(try await eventually { desk.shownCount == 1 })
        let view = try #require(desk.controller.view)
        #expect(try await body(of: view) == "buy milk")

        desk.isOpen = false
        #expect(try await eventually { desk.controller.view == nil && view.loaded == nil })
        #expect(try await eventually { try await body(of: view) == "" })
        #expect(EditorPool.shared.take() === view)
        view.teardown()
        try await finish(desk)
    }

    @Test func aNoteThatIsGoneOrDiscardedLeavesItsEditorForTheNextOne() async throws {
        let desk = Desk()
        open(desk)
        var used: EditorWebView?
        let gone = await desk.stage.prepare {
            used = desk.stage.container?.subviews.first as? EditorWebView
            return nil
        }
        #expect(gone == nil)
        let view = try #require(used)

        let first = try #require(await desk.stage.prepare { EditorNote(text: "one") })
        #expect(first.view === view)
        first.discard()
        #expect(view.loaded == nil)
        #expect(view.superview === desk.stage.container)

        let second = try #require(await desk.stage.prepare(focusesTitle: true) { EditorNote(text: "two") })
        #expect(second.view === view)
        #expect(second.view.focusesTitle)
        #expect(try await body(of: view) == "two")
        second.discard()
        try await finish(desk)
    }

    @Test func cancellingWhileANoteIsPreparedGivesNothingBack() async throws {
        let desk = Desk()
        open(desk)
        let (asked, ask) = AsyncStream.makeStream(of: Void.self)
        let preparing = Task { @MainActor in
            await desk.stage.prepare {
                ask.finish()
                try? await Task.sleep(for: .seconds(30))
                return EditorNote(text: "late")
            }
        }
        for await _ in asked {}
        preparing.cancel()
        #expect(await preparing.value == nil)

        let next = try #require(await desk.stage.prepare { EditorNote(text: "next") })
        #expect(try await body(of: next.view) == "next")
        next.discard()
        try await finish(desk)
    }

    @Test func anEditorKeptOpenLetsTheNextOneWarmUp() async throws {
        let desk = Desk()
        open(desk)
        let first = try #require(await desk.stage.prepare { EditorNote(text: desk.text, bottomInset: 60) })
        desk.prepared = first
        desk.isOpen = true
        #expect(try await eventually { desk.controller.view === first.view })
        MarkdownEditor.warmUp()
        try await Task.sleep(for: .milliseconds(100))
        #expect(desk.stage.container?.subviews.isEmpty == true)

        desk.controller.keepOpen()
        #expect(try await eventually { desk.stage.container?.subviews.count == 1 })
        #expect(desk.stage.container?.subviews.first !== first.view)
        MarkdownEditor.releaseMemory()
        #expect(desk.stage.container?.subviews.isEmpty == true)
        #expect(try await body(of: first.view) == "buy milk")
        try await finish(desk)
    }
}
#endif
