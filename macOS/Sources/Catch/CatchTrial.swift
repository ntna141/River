import AppKit
import Observation
import RiverHelperLink
import RiverMacCapture

@MainActor @Observable
final class CatchTrial {
    struct Caught: Equatable {
        let title: String
        let app: String
        let isPage: Bool
    }

    enum Miss: Equatable {
        case pageNotRead, modelNotReady
    }

    private(set) var caught: Caught?
    private(set) var miss: Miss?
    private(set) var isSearchOpen = false
    private(set) var query = ""
    private(set) var isNoteOpen = false
    private(set) var isNoteWritten = false

    var hasSearched: Bool { !query.allSatisfy(\.isWhitespace) }

    func reset() {
        caught = nil
        miss = nil
        isSearchOpen = false
        query = ""
        isNoteOpen = false
        isNoteWritten = false
    }

    func tried(_ outcome: WindowCatcher.Outcome, on target: CatchTarget) {
        switch outcome {
        case .caught:
            miss = nil
            caught = Caught(
                title: target.title.isEmpty ? target.appName : target.title, app: target.appName,
                isPage: target.bundleID == ChromeLink.browser
            )
        case .pageNotRead:
            miss = .pageNotRead
        case .modelNotReady:
            miss = .modelNotReady
        }
    }

    func opened(note: Bool) {
        if note {
            isNoteOpen = true
        } else {
            isSearchOpen = true
        }
    }

    func searched(_ query: String) {
        guard !query.allSatisfy(\.isWhitespace) else { return }
        isSearchOpen = true
        self.query = query
    }

    func wrote() {
        isNoteOpen = true
        isNoteWritten = true
    }
}

@MainActor @Observable
final class ChordDrill {
    enum Result: Equatable {
        case captured, cancelled
    }

    private static let glyphs: [(key: CatchChord.Keys, glyph: String)] = [
        (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
    ]

    private(set) var keys: CatchChord.Keys = []
    private(set) var held: CatchChord.Keys = []
    private(set) var result: Result?
    private(set) var hasCaptured = false
    private(set) var hasCancelled = false

    @ObservationIgnored private var chord = CatchChord()
    @ObservationIgnored private var isArmed = false
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var fading: Task<Void, Never>?

    var isHolding: Bool { !keys.isEmpty && held == keys }

    var caps: [(key: CatchChord.Keys, glyph: String)] {
        Self.glyphs.filter { keys.contains($0.key) }
    }

    func start(_ hotKey: HotKey) {
        stop()
        keys = hotKey.isChord ? CatchChord.Keys(hotKey.modifiers) : []
        chord = CatchChord(keys)
        let watched: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitor = NSEvent.addLocalMonitorForEvents(matching: watched) { [weak self] event in
            let isModifiers = event.type == .flagsChanged
            let isKey = event.type == .keyDown
            let keys = CatchChord.Keys(HotKey.Modifiers(eventFlags: event.modifierFlags))
            let swallowed = MainActor.assumeIsolated {
                guard let self else { return false }
                if isModifiers {
                    self.changed(to: keys)
                    return false
                }
                return self.interrupted() && isKey
            }
            return swallowed ? nil : event
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        fading?.cancel()
        held = []
        isArmed = false
        chord.interrupted()
    }

    private func changed(to keys: CatchChord.Keys) {
        held = keys
        if chord.changed(to: keys) {
            hasCaptured = true
            show(.captured)
        }
        isArmed = isHolding
        if isArmed {
            fading?.cancel()
            result = nil
        }
    }

    private func interrupted() -> Bool {
        guard isArmed else { return false }
        isArmed = false
        chord.interrupted()
        hasCancelled = true
        show(.cancelled)
        return true
    }

    private func show(_ shown: Result) {
        fading?.cancel()
        result = shown
        fading = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            result = nil
        }
    }
}
