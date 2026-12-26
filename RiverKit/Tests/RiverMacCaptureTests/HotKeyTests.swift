import Carbon.HIToolbox
import Foundation
@testable import RiverHelperLink
import RiverMacCapture
import Testing

@Suite struct HotKeyTests {
    @Test func defaultOpenShortcutIsOptionF() {
        #expect(HotKey.defaultOpen.keyCode == UInt32(kVK_ANSI_F))
        #expect(HotKey.defaultOpen.modifiers == .option)
        #expect(HotKey.defaultOpen.label == "⌥F")
        #expect(HotKey.defaultOpen.menuKeyEquivalent == "f")
        #expect(HotKey.defaultOpen.isValid)
    }

    @Test func labelOrdersModifiersConsistently() {
        let key = HotKey(keyCode: UInt32(kVK_ANSI_R), modifiers: [.command, .control, .shift, .option])
        #expect(key.label == "⌃⌥⇧⌘R")
        #expect(key.menuKeyEquivalent == "r")
    }

    @Test func validationRejectsUnmodifiedLettersAndEscape() {
        #expect(!HotKey(keyCode: UInt32(kVK_ANSI_A), modifiers: []).isValid)
        #expect(!HotKey(keyCode: UInt32(kVK_ANSI_A), modifiers: .shift).isValid)
        #expect(!HotKey(keyCode: UInt32(kVK_Escape), modifiers: .command).isValid)
        #expect(HotKey(keyCode: UInt32(kVK_F5), modifiers: []).isValid)
        #expect(HotKey(keyCode: UInt32(kVK_ANSI_R), modifiers: [.command, .shift]).isValid)
    }

    @Test func persistenceRoundTripsAndFallsBackToDefault() {
        let suiteName = "HotKeyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(HotKey.load(from: defaults) == .defaultOpen)

        let custom = HotKey(keyCode: UInt32(kVK_ANSI_K), modifiers: [.command, .option])
        custom.save(to: defaults)
        #expect(HotKey.load(from: defaults) == custom)
    }

    @Test func newNoteShortcutDefaultsAndPersistsIndependently() {
        let suiteName = "HotKeyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(HotKey.defaultNewNote.label == "⌥N")
        #expect(HotKey.defaultNewNote.isValid)
        #expect(HotKey.load(forKey: HotKey.newNotePreferenceKey, default: .defaultNewNote, from: defaults) == .defaultNewNote)

        let custom = HotKey(keyCode: UInt32(kVK_ANSI_J), modifiers: [.command, .shift])
        custom.save(forKey: HotKey.newNotePreferenceKey, to: defaults)
        #expect(HotKey.load(forKey: HotKey.newNotePreferenceKey, default: .defaultNewNote, from: defaults) == custom)
        #expect(HotKey.load(from: defaults) == .defaultOpen)
    }

    @Test func modifiersAloneNeedTwoKeys() {
        #expect(HotKey.defaultCapture.isChord)
        #expect(HotKey.defaultCapture.label == "⌃⌘")
        #expect(HotKey.defaultNotch.label == "⌥⌘")
        #expect(HotKey.defaultNotch.spacedLabel == "⌥ ⌘")
        #expect(HotKey.defaultNotch.menuKeyEquivalent.isEmpty)
        #expect(HotKey.defaultNotch.isValid)
        #expect(!HotKey(modifiers: .command).isValid)
        #expect(!HotKey(modifiers: []).isValid)
    }

    @Test func aDoubleTapIsItsOwnShortcut() throws {
        #expect(HotKey.defaultRegion.label == "⌘⌃⌃")
        #expect(HotKey.defaultRegion.spacedLabel == "⌘ ⌃ ⌃")
        #expect(HotKey.defaultRegion.isValid)
        #expect(HotKey.defaultRegion != .defaultCapture)
        let saved = try JSONEncoder().encode(HotKey.defaultRegion)
        #expect(try JSONDecoder().decode(HotKey.self, from: saved) == .defaultRegion)
    }

    private func recorded(_ steps: [HotKey.Modifiers]) -> [HotKey?] {
        var recording = ChordRecording()
        return steps.map { recording.changed(to: $0) }
    }

    @Test func recordingTellsAChordFromADoubleTap() {
        #expect(recorded([.command, [.control, .command], .command, []]) == [nil, nil, nil, .defaultCapture])
        #expect(recorded([.command, [.control, .command], []]) == [nil, nil, .defaultCapture])
        #expect(recorded([.command, [.control, .command], .command, [.control, .command], .command]) == [nil, nil, nil, nil, .defaultRegion])
        #expect(recorded([.command, []]) == [nil, nil])
        let wide: HotKey.Modifiers = [.control, .shift, .command]
        #expect(recorded([wide, [.shift, .command], .command]) == [nil, nil, HotKey(modifiers: wide)])
    }

    @Test func aRegionCanUseAKeyInstead() {
        let suiteName = "HotKeyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let custom = HotKey(keyCode: UInt32(kVK_ANSI_4), modifiers: [.control, .command])
        #expect(custom.isValid)
        #expect(custom.label == "⌃⌘4")
        custom.save(forKey: ShortcutAction.region.preferenceKey, to: defaults)
        #expect(HotKey.load(for: .region, from: defaults) == custom)
        #expect(HotKey.load(for: .capture, from: defaults) == .defaultCapture)

        var recording = ChordRecording()
        #expect(recording.changed(to: [.control, .command]) == nil)
        recording.interrupted()
        #expect(recording.changed(to: .command) == nil)
        #expect(recording.changed(to: []) == nil)
    }

    private func system(_ code: Int, _ modifiers: Int, isOn: Bool = true) -> HotKey? {
        HotKey.system([kHISymbolicHotKeyCode: code, kHISymbolicHotKeyModifiers: modifiers, kHISymbolicHotKeyEnabled: isOn])
    }

    @Test func shortcutsOfMacOSAreRecognised() {
        let fn = Int(kEventKeyModifierFnMask)
        #expect(system(kVK_ANSI_4, shiftKey | cmdKey) == HotKey(keyCode: UInt32(kVK_ANSI_4), modifiers: [.shift, .command]))
        #expect(system(kVK_F11, fn) == HotKey(keyCode: UInt32(kVK_F11), modifiers: []))
        #expect(system(kVK_LeftArrow, fn | controlKey) == HotKey(keyCode: UInt32(kVK_LeftArrow), modifiers: .control))
    }

    @Test func shortcutsMacOSDoesNotHoldStayFree() {
        #expect(system(kVK_ANSI_4, shiftKey | cmdKey, isOn: false) == nil)
        #expect(system(kVK_ANSI_F, Int(kEventKeyModifierFnMask) | controlKey) == nil)
        #expect(system(0xFFFF, cmdKey) == nil)
    }

    @Test func everyActionLoadsItsOwnDefaultAndKeepsOldKeys() throws {
        let suiteName = "HotKeyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(ShortcutAction.allCases.map { HotKey.load(for: $0, from: defaults) } == [.defaultCapture, .defaultNotch, .defaultOpen, .defaultNewNote, .defaultRegion])

        defaults.set(Data(#"{"keyCode":40,"modifiers":10}"#.utf8), forKey: ShortcutAction.search.preferenceKey)
        #expect(HotKey.load(for: .search, from: defaults) == HotKey(keyCode: UInt32(kVK_ANSI_K), modifiers: [.command, .option]))

        HotKey.defaultNotch.save(forKey: ShortcutAction.capture.preferenceKey, to: defaults)
        #expect(HotKey.load(for: .capture, from: defaults) == .defaultNotch)
    }
}
