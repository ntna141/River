import AppKit
import RiverHelperLink
import RiverMacCapture

@MainActor
final class CatchShortcut {
    private var chords = CatchChords<ShortcutAction>()
    private var monitors: [Any] = []

    init(onPress: @escaping @MainActor (ShortcutAction, _ inRiver: Bool) -> Void) {
        let watched: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        let saw: (NSEvent, Bool) -> Void = { [weak self] event, inRiver in
            let isModifiers = event.type == .flagsChanged
            let keys = CatchChord.Keys(HotKey.Modifiers(eventFlags: event.modifierFlags))
            MainActor.assumeIsolated {
                guard let self else { return }
                if !isModifiers {
                    self.chords.interrupted()
                } else if let action = self.chords.changed(to: keys) {
                    onPress(action, inRiver)
                }
            }
        }
        let global = NSEvent.addGlobalMonitorForEvents(matching: watched) { saw($0, false) }
        let local = NSEvent.addLocalMonitorForEvents(matching: watched) { event in
            saw(event, true)
            return event
        }
        monitors = [global, local].compactMap { $0 }
    }

    func watch(_ hotKeys: [ShortcutAction: HotKey]) {
        let held = hotKeys.filter(\.value.isChord)
        chords = CatchChords(
            held.filter { $0.value.doubled == nil }.mapValues { CatchChord.Keys($0.modifiers) },
            doubles: held.compactMapValues { hotKey in
                hotKey.doubled.map { CatchDoubleTap(CatchChord.Keys(hotKey.modifiers), tapping: CatchChord.Keys($0)) }
            }
        )
    }

    func interrupt() {
        chords.interrupted()
    }
}
