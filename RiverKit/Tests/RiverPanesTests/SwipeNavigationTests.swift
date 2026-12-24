#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import RiverPanes

@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct SwipeNavigationTests {
    @MainActor private final class Stage {
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 600, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        let progress = SwipeProgress()
        let page = PageContainer(rootView: AnyView(EmptyView()))
        var calls: [String] = []
        private var coordinator: SwipeWatcher.Coordinator!

        init(isPage: Bool = false, isOpen: Bool = false, strip: HorizontalScrollRegion = HorizontalScrollRegion(), asksView: Bool = false) {
            window.isReleasedWhenClosed = false
            window.alphaValue = 0.01
            page.frame = window.contentView!.bounds
            window.contentView!.addSubview(page)
            window.orderFrontRegardless()
            progress.canForwardPage = true
            progress.attach(page)
            progress.settle(open: isOpen)
            coordinator = SwipeWatcher.Coordinator(swipe: SwipeNavigation(
                canGoBack: true, canGoForward: true, isPageSwipe: { _ in isPage }, strip: strip, progress: progress,
                scrollsSideways: { _, _, _ in asksView },
                finish: { [weak self] in self?.calls.append($0.map { "finish \($0)" } ?? "finish") },
                go: { [weak self] in self?.calls.append("go \($0)") }
            ))
            coordinator.view = window.contentView
            coordinator.isTrackingOn = { true }
        }

        @discardableResult
        func send(_ phase: NSEvent.Phase, _ distance: CGFloat = 0, at place: NSPoint = NSPoint(x: 300, y: 200), button: Int? = nil) -> Bool {
            let event = StagedEvent()
            event.owner = window
            event.kind = button == nil ? .scrollWheel : .otherMouseDown
            event.button = button ?? 0
            event.scrollPhase = phase
            event.distance = distance
            event.place = place
            return coordinator.handle(event)
        }

        func swipe(_ distances: CGFloat..., at place: NSPoint = NSPoint(x: 300, y: 200)) -> Bool {
            for (index, distance) in distances.enumerated() {
                send(index == 0 ? .began : .changed, distance, at: place)
            }
            return send(.ended, at: place)
        }

        func waitForCalls() async throws {
            for _ in 0..<100 where calls.isEmpty {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }

    @Test func anOpenPageFollowsTheFingersAndCloses() async throws {
        let stage = Stage(isPage: true, isOpen: true)
        defer { stage.window.close() }
        #expect(stage.page.shift == 0)
        stage.send(.began, 32)
        stage.send(.changed, 128)
        #expect(stage.page.shift == 0.5 && stage.progress.hintAmount == 0)
        stage.send(.ended)
        #expect(stage.calls.isEmpty)
        try await stage.waitForCalls()
        #expect(stage.calls == ["finish back"] && stage.page.shift == 1)
    }

    @Test func aPageComesBackFromTheRight() async throws {
        let stage = Stage(isPage: true)
        defer { stage.window.close() }
        #expect(stage.page.shift == 1)
        stage.send(.began, -32)
        stage.send(.changed, -48)
        #expect(stage.progress.isForwarding && stage.page.shift == 0.75)
        stage.send(.ended)
        try await stage.waitForCalls()
        #expect(stage.calls == ["finish forward"] && stage.page.shift == 0)
    }

    @Test func swipingStillWorksAfterThePageIsClosedMidway() async throws {
        let stage = Stage(isPage: true, isOpen: true)
        defer { stage.window.close() }
        #expect(stage.swipe(32, 64))
        try await Task.sleep(for: .milliseconds(40))
        #expect(stage.calls.isEmpty && !stage.swipe(32, 64))
        stage.progress.release()
        stage.progress.attach(stage.page)
        stage.progress.settle(open: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(stage.calls.isEmpty)
        #expect(stage.swipe(32, 64))
        try await stage.waitForCalls()
        #expect(stage.calls == ["finish back"])
    }

    @Test func withoutAPageOnlyAHintIsShown() {
        let stage = Stage()
        defer { stage.window.close() }
        stage.send(.began, 24)
        #expect(stage.progress.hintAmount == 0.5 && !stage.progress.isForwarding)
        stage.send(.ended)
        #expect(stage.progress.hintAmount == 0 && stage.calls == ["finish back"])
    }

    @Test func mouseButtonsGoBackAndForward() {
        let stage = Stage()
        defer { stage.window.close() }
        #expect(stage.send([], button: 3) && stage.send([], button: 4) && !stage.send([], button: 2))
        #expect(stage.calls == ["go back", "go forward"])
    }

    @Test func whatScrollsSidewaysScrollsFirst() {
        var strip = HorizontalScrollRegion()
        strip.frame = CGRect(x: 0, y: 0, width: 600, height: 50)
        strip.visibleMaxX = 600
        strip.contentWidth = 900
        let stage = Stage(strip: strip)
        defer { stage.window.close() }
        let onStrip = NSPoint(x: 300, y: 380)
        #expect(!stage.swipe(-30, -60, at: onStrip) && stage.swipe(30, 60, at: onStrip))

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 100))
        stage.window.contentView!.addSubview(scroll)
        let onScroll = NSPoint(x: 100, y: 50)
        #expect(!stage.swipe(-30, at: onScroll) && stage.swipe(30, at: onScroll))
        scroll.contentView.scroll(to: NSPoint(x: 300, y: 0))
        #expect(stage.swipe(-30, at: onScroll) && !stage.swipe(30, at: onScroll))

        let asking = Stage(asksView: true)
        defer { asking.window.close() }
        #expect(!asking.swipe(30))
    }
}
#endif
