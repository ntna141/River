import Carbon.HIToolbox
import Foundation
import RiverHelperLink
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

    @Test func everyActionLoadsItsOwnDefaultAndKeepsOldKeys() throws {
        let suiteName = "HotKeyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(ShortcutAction.allCases.map { HotKey.load(for: $0, from: defaults) } == [.defaultCapture, .defaultNotch, .defaultOpen, .defaultNewNote])

        defaults.set(Data(#"{"keyCode":40,"modifiers":10}"#.utf8), forKey: ShortcutAction.search.preferenceKey)
        #expect(HotKey.load(for: .search, from: defaults) == HotKey(keyCode: UInt32(kVK_ANSI_K), modifiers: [.command, .option]))

        HotKey.defaultNotch.save(forKey: ShortcutAction.capture.preferenceKey, to: defaults)
        #expect(HotKey.load(for: .capture, from: defaults) == .defaultNotch)
    }
}
