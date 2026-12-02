import AppKit
import RiverMacKit

@MainActor
final class CatchShortcut {
    private var chord = CatchChord()
    private var monitor: Any?

    init(onPress: @escaping @MainActor () -> Void) {
        let watched: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: watched) { [weak self] event in
            let isModifiers = event.type == .flagsChanged
            let keys = Self.keys(event.modifierFlags)
            MainActor.assumeIsolated {
                guard let self else { return }
                if !isModifiers {
                    self.chord.interrupted()
                } else if self.chord.changed(to: keys) {
                    onPress()
                }
            }
        }
    }

    func interrupt() {
        chord.interrupted()
    }

    private nonisolated static func keys(_ flags: NSEvent.ModifierFlags) -> CatchChord.Keys {
        var keys: CatchChord.Keys = []
        if flags.contains(.shift) { keys.insert(.shift) }
        if flags.contains(.command) { keys.insert(.command) }
        if flags.contains(.control) { keys.insert(.control) }
        if flags.contains(.option) { keys.insert(.option) }
        return keys
    }
}
