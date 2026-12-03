import Carbon.HIToolbox
import Foundation
import RiverHelperKit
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
}
