import RiverUI
import Testing

private enum Content: NotchContent, Equatable {
    case search, newNote, note

    var isSearch: Bool { self == .search }
    var isNewNote: Bool { self == .newNote }
}

@MainActor @Suite struct NotchWindowStateTests {
    private typealias Window = NotchWindowState<Content>

    private static let phases: [Window.Phase] = [
        .hidden, .preparing(isExpanded: false), .preparing(isExpanded: true), .opening(isExpanded: false),
        .opening(isExpanded: true), .open, .saving(isExpanded: false), .saving(isExpanded: true), .collapsing,
    ]
    private static let showing: [Window.Phase] = [.opening(isExpanded: false), .opening(isExpanded: true), .open]
    private static let going: [Window.Phase] = [.hidden, .saving(isExpanded: false), .saving(isExpanded: true), .collapsing]

    private func window(_ phase: Window.Phase, _ content: Content = .search) -> Window {
        var window = Window()
        switch phase {
        case .hidden:
            break
        case .preparing(false):
            window.open()
        case .preparing(true):
            window = self.window(.saving(isExpanded: true), content)
            window.open()
        case .opening(let isExpanded):
            window.open()
            window.show(content)
            if isExpanded {
                window.expand()
            }
        case .open:
            window = self.window(.opening(isExpanded: true), content)
            window.settle()
        case .saving(let isExpanded):
            window = self.window(isExpanded ? .open : .opening(isExpanded: false), content)
            window.startClosing()
        case .collapsing:
            window = self.window(.saving(isExpanded: true), content)
            window.collapse()
        }
        #expect(window.phase == phase)
        return window
    }

    @Test func anOpeningRunsToTheEndAndBack() {
        var window = Window()
        window.open()
        #expect(window.isActive && !window.isExpanded && !window.isShowing)
        window.show(.note)
        #expect(window.isShowing && !window.isExpanded && window.content == .note)
        window.expand()
        #expect(window.isExpanded && window.phase != .open)
        window.settle()
        #expect(window.phase == .open)
        window.startClosing()
        #expect(window.isExpanded && !window.isActive)
        window.collapse()
        #expect(!window.isExpanded && window.content == .note)
        window.hide()
        #expect(window.phase == .hidden && window.content == .search)
    }

    @Test func reopeningKeepsWhatIsOnScreenUntilTheNextIsReady() {
        var window = window(.saving(isExpanded: true), .note)
        window.open()
        #expect(window.isExpanded && window.content == .note && window.isPreparing)
        window.collapse()
        window.hide()
        #expect(window.isExpanded && window.isPreparing)
        window.show(.newNote)
        #expect(window.isExpanded && window.content == .newNote && window.phase != .open)
        window.settle()
        #expect(window.phase == .open)
    }

    @Test func aWindowDoesNotSettleBeforeItExpands() {
        var window = window(.opening(isExpanded: false))
        window.settle()
        #expect(window.phase == .opening(isExpanded: false))
    }

    @Test func onlyAnOpeningWindowExpands() {
        for phase in Self.going + [.preparing(isExpanded: false), .open] {
            var window = window(phase)
            window.expand()
            #expect(window.phase == phase)
        }
    }

    @Test func swappingContentLeavesAnOpenWindowAlone() {
        for phase in Self.showing {
            var window = window(phase)
            window.show(.note)
            #expect(window.phase == phase && window.content == .note)
        }
    }

    @Test func nothingShowsUpInAWindowThatIsClosing() {
        for phase in Self.going {
            var window = window(phase, .note)
            let content = window.content
            window.show(.newNote)
            #expect(window.phase == phase && window.content == content)
        }
    }

    @Test func shortcutsOpenAWindowThatIsGoneOrGoing() {
        for phase in Self.going {
            for shortcut in Window.Shortcut.allCases {
                #expect(window(phase, .newNote).answer(to: shortcut) == .open)
            }
        }
    }

    @Test func shortcutsSwitchOrCloseAnOpenWindow() {
        for phase in Self.showing {
            #expect(window(phase, .search).answer(to: .search) == .dismiss)
            #expect(window(phase, .note).answer(to: .search) == .replace)
            #expect(window(phase, .newNote).answer(to: .newNote) == .dismiss)
            #expect(window(phase, .note).answer(to: .newNote) == .replace)
            #expect(window(phase, .search).answer(to: .newNote) == .replace)
            for content in [Content.search, .note, .newNote] {
                #expect(window(phase, content).answer(to: .last) == .dismiss)
            }
        }
    }

    @Test func aSecondPressWhilePreparingAlwaysDoesSomething() {
        for isExpanded in [false, true] {
            let window = window(.preparing(isExpanded: isExpanded))
            #expect(window.answer(to: .last) == .dismiss)
            #expect(window.answer(to: .newNote) == .dismiss)
            #expect(window.answer(to: .search) == .open)
        }
    }

    @Test func onlyRiverClosesAWindowThatIsStillOpening() {
        for phase in Self.phases {
            let window = window(phase)
            #expect(window.closes(after: .toRiver) == window.isActive)
            #expect(window.closes(after: .toAnotherApp) == (phase == .open))
            #expect(window.closes(after: .toNothing(isPointerInside: false)) == (phase == .open))
            #expect(!window.closes(after: .toNothing(isPointerInside: true)))
        }
    }

    enum Interruption: CaseIterable {
        case none, load, show, open, close, move, expand, settle
    }

    private func isCancelled(
        _ interruption: Interruption, _ start: (inout Window, @escaping @MainActor () async -> Void) -> Void
    ) async -> Bool? {
        var window = window(.opening(isExpanded: false))
        let (gate, pass) = AsyncStream.makeStream(of: Void.self)
        let (results, report) = AsyncStream.makeStream(of: Bool.self)
        start(&window) {
            await Task { for await _ in gate { break } }.value
            report.yield(Task.isCancelled)
            report.finish()
        }
        switch interruption {
        case .none: break
        case .load: window.load {}
        case .show: window.show(.note)
        case .open: window.open()
        case .close: window.startClosing()
        case .move: window.move {}
        case .expand: window.expand()
        case .settle: window.settle()
        }
        pass.yield()
        var ends: Bool?
        for await result in results {
            ends = result
        }
        return ends
    }

    @Test(arguments: Interruption.allCases)
    func aLoadEndsWhenSomethingElseIsAskedFor(_ interruption: Interruption) async {
        let ends = await isCancelled(interruption) { $0.load($1) }
        #expect(ends == [.load, .show, .open, .close].contains(interruption))
    }

    @Test(arguments: Interruption.allCases)
    func aMotionEndsOnlyForAnotherOne(_ interruption: Interruption) async {
        let ends = await isCancelled(interruption) { $0.move($1) }
        #expect(ends == [.open, .close, .move].contains(interruption))
    }

    @Test func aClosingWindowLoadsNothing() async {
        var window = window(.saving(isExpanded: true))
        var isLoaded = false
        window.load { isLoaded = true }
        for _ in 0..<20 {
            await Task.yield()
        }
        #expect(!isLoaded)
    }
}
