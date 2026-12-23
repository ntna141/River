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
        var isLoaded = true
        var isOpen = false
        var prepared: PreparedEditor?
        var shownCount = 0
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
                        text: Bindable(desk).text, title: Bindable(desk).title,
                        isLoaded: desk.isLoaded, areImagesLoaded: true, images: desk.images,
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
