import AppKit
import RiverGrid
import RiverHelperLink
import RiverLibrary
import RiverMacCapture
import RiverPanes
import RiverUI
import SwiftUI

@MainActor final class MainStage {
    @MainActor @Observable final class Onboarding {
        var stage: CatchStage

        init(_ stage: CatchStage) {
            self.stage = stage
        }
    }

    private struct Root: View {
        let delegate: AppDelegate
        @Bindable var onboarding: Onboarding

        var body: some View {
            MainHost(appDelegate: delegate, catchStage: $onboarding.stage)
        }
    }

    let directory: URL
    let river: River
    let delegate: AppDelegate
    let onboarding: Onboarding
    let window: NSWindow

    static let sharedWindow: NSWindow = {
        HiddenWindows.install
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760), styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        return window
    }()

    var library: Library { river.library }

    init(onboarding stage: CatchStage = .finished, model: ModelSource = .missing, width: CGFloat = 1180) throws {
        prepareApp()
        PaneLayout(tokens: [], widths: []).save()
        UserDefaults.standard.removeObject(forKey: PreferenceKey.besideDocuments)
        UserDefaults.standard.removeObject(forKey: PreferenceKey.practiceCaptures)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-\(UUID().uuidString.prefix(8))")
        river = try River(directory: directory, model: model)
        delegate = AppDelegate(river: .success(river), helper: HelperBridge(socketURL: directory.appendingPathComponent("h.sock")))
        onboarding = Onboarding(stage)
        window = Self.sharedWindow
        window.setContentSize(NSSize(width: width, height: 760))
        window.contentView = NSHostingView(rootView: Root(delegate: delegate, onboarding: onboarding))
        window.orderFrontRegardless()
    }

    func sheet(besides old: NSWindow? = nil) async throws -> NSWindow {
        guard try await eventually({ window.attachedSheet != nil && window.attachedSheet !== old }), let sheet = window.attachedSheet else {
            throw MissingControl(wanted: "a sheet", shown: Screen.labels(in: window))
        }
        return sheet
    }

    func reopen() {
        window.contentView = nil
        window.contentView = NSHostingView(rootView: Root(delegate: delegate, onboarding: onboarding))
    }

    func open(_ id: Item.ID) {
        delegate.request.ask(.open(id))
    }

    func sheetCloses() async throws -> Bool {
        try await eventually { window.attachedSheet == nil }
    }

    func close() {
        delegate.helper.stop()
        for sheet in window.sheets {
            window.endSheet(sheet)
        }
        window.contentView = nil
        window.orderOut(nil)
        try? FileManager.default.removeItem(at: directory)
    }
}

struct MissingControl: Error {
    let wanted: String
    let shown: [String]
}

@MainActor enum Screen {
    static func labels(in window: NSWindow) -> [String] {
        ScreenControl.all(in: window).flatMap { [$0.label, $0.value] }.filter { !$0.isEmpty }
    }

    static func shows(_ label: String, in window: NSWindow) async throws {
        guard try await eventually({ labels(in: window).contains(label) }) else {
            throw MissingControl(wanted: label, shown: labels(in: window))
        }
    }

    static func hides(_ label: String, in window: NSWindow) async throws {
        guard try await eventually({ !labels(in: window).contains(label) }) else {
            throw MissingControl(wanted: "no \(label)", shown: labels(in: window))
        }
    }

    private static func button(_ label: String, in window: NSWindow) async throws -> ScreenControl {
        var found: ScreenControl?
        guard try await eventually({
            found = ScreenControl.all(in: window).first { $0.isButton && $0.label == label }
            return found != nil
        }), let found else {
            throw MissingControl(wanted: "a button \(label)", shown: labels(in: window))
        }
        return found
    }

    static func press(_ label: String, in window: NSWindow) async throws {
        guard try await button(label, in: window).press() else {
            throw MissingControl(wanted: "a button \(label)", shown: labels(in: window))
        }
        try await Task.sleep(for: .milliseconds(50))
    }

    static func frame(of label: String, in window: NSWindow) async throws -> NSRect {
        _ = try await button(label, in: window)
        var last = NSRect.null
        for _ in 0..<40 {
            let next = ScreenControl.all(in: window).first { $0.isButton && $0.label == label }?.frame ?? .null
            if !next.isNull, next == last { return next.offsetBy(dx: -window.frame.maxX, dy: -window.frame.maxY) }
            last = next
            try await Task.sleep(for: .milliseconds(100))
        }
        throw MissingControl(wanted: "\(label) at rest", shown: [])
    }

    static func splitKey(_ window: NSWindow) async throws {
        guard try await eventually({
            window.makeFirstResponder(nil)
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: "\\", charactersIgnoringModifiers: "\\", isARepeat: false,
                keyCode: 42
            )
            return event.map(window.performKeyEquivalent) ?? false
        }) else { throw MissingControl(wanted: "a split shortcut", shown: labels(in: window)) }
    }

    static func command(_ key: String, keyCode: UInt16, in window: NSWindow) -> Bool {
        press(key, modifiers: .command, keyCode: keyCode, in: window).map(window.performKeyEquivalent) ?? false
    }

    static func type(_ key: String, keyCode: UInt16, in window: NSWindow) {
        if let event = press(key, modifiers: [], keyCode: keyCode, in: window) { window.sendEvent(event) }
    }

    private static func press(_ key: String, modifiers: NSEvent.ModifierFlags, keyCode: UInt16, in window: NSWindow) -> NSEvent? {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false,
            keyCode: keyCode
        )
    }

    static func popover(from window: NSWindow, _ open: () async throws -> Void) async throws -> NSWindow {
        let before = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
        try await open()
        var found: NSWindow?
        guard try await eventually({
            found = NSApp.windows.first { $0.isVisible && !before.contains(ObjectIdentifier($0)) && $0.className.contains("Popover") }
            return found != nil
        }), let found else { throw MissingControl(wanted: "a popover", shown: labels(in: window)) }
        return found
    }

    static func escape(_ window: NSWindow) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        )
        if let event { NSApp.sendEvent(event) }
    }

    static func cards(in window: NSWindow) -> [GridCardView] {
        func find(_ view: NSView) -> [GridCardView] {
            (view as? GridCardView).map { [$0] } ?? view.subviews.flatMap(find)
        }
        return window.contentView.map(find) ?? []
    }

    static func choose(_ title: String, onCard index: Int = 0, in window: NSWindow) async throws {
        guard try await eventually({ cards(in: window).count > index }) else { throw MissingControl(wanted: "a card", shown: labels(in: window)) }
        let card = cards(in: window)[index]
        func find(_ menu: NSMenu) -> NSMenuItem? {
            menu.items.lazy.compactMap { $0.title == title ? $0 : $0.submenu.flatMap(find) }.first
        }
        let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: card.convert(NSPoint(x: 40, y: 40), to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )
        guard let event, let menu = card.menu(for: event), let item = find(menu), let action = item.action,
              NSApp.sendAction(action, to: item.target, from: item)
        else { throw MissingControl(wanted: "a menu item \(title)", shown: labels(in: window)) }
    }
}

extension ModelSource {
    static let missing = ModelSource(isSetUp: { false }, setUp: { _ in throw CancellationError() }, load: { throw CancellationError() })
}

func eventually(isolation: isolated (any Actor)? = #isolation, _ condition: () async throws -> Bool) async throws -> Bool {
    for _ in 0..<200 {
        if try await condition() { return true }
        try await Task.sleep(for: .milliseconds(25))
    }
    return false
}
