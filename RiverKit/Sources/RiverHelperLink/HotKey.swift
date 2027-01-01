#if os(macOS)
import AppKit
import Carbon.HIToolbox
import Foundation

public enum ShortcutAction: String, Codable, CaseIterable, Sendable {
    case capture, notch, search, note, region

    public var isCapture: Bool {
        self == .capture || self == .region
    }

    public var preferenceKey: String {
        switch self {
        case .capture: "captureShortcut"
        case .notch: "notchShortcut"
        case .search: HotKey.preferenceKey
        case .note: HotKey.newNotePreferenceKey
        case .region: "regionShortcut"
        }
    }

    public var fallback: HotKey {
        switch self {
        case .capture: .defaultCapture
        case .notch: .defaultNotch
        case .search: .defaultOpen
        case .note: .defaultNewNote
        case .region: .defaultRegion
        }
    }
}

public struct HotKey: Codable, Equatable, Sendable {
    public struct Modifiers: OptionSet, Codable, Equatable, Sendable {
        public let rawValue: UInt32

        public init(rawValue: UInt32) {
            self.rawValue = rawValue
        }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)

        public init(eventFlags: NSEvent.ModifierFlags) {
            var value: Modifiers = []
            if eventFlags.contains(.control) { value.insert(.control) }
            if eventFlags.contains(.option) { value.insert(.option) }
            if eventFlags.contains(.shift) { value.insert(.shift) }
            if eventFlags.contains(.command) { value.insert(.command) }
            self = value
        }

        init(carbon flags: Int) {
            var value: Modifiers = []
            if flags & controlKey != 0 { value.insert(.control) }
            if flags & optionKey != 0 { value.insert(.option) }
            if flags & shiftKey != 0 { value.insert(.shift) }
            if flags & cmdKey != 0 { value.insert(.command) }
            self = value
        }

        public var carbon: UInt32 {
            var flags: UInt32 = 0
            if contains(.control) { flags |= UInt32(controlKey) }
            if contains(.option) { flags |= UInt32(optionKey) }
            if contains(.shift) { flags |= UInt32(shiftKey) }
            if contains(.command) { flags |= UInt32(cmdKey) }
            return flags
        }

        public var eventFlags: NSEvent.ModifierFlags {
            var flags: NSEvent.ModifierFlags = []
            if contains(.control) { flags.insert(.control) }
            if contains(.option) { flags.insert(.option) }
            if contains(.shift) { flags.insert(.shift) }
            if contains(.command) { flags.insert(.command) }
            return flags
        }

        public var symbols: String {
            var text = ""
            if contains(.control) { text += "⌃" }
            if contains(.option) { text += "⌥" }
            if contains(.shift) { text += "⇧" }
            if contains(.command) { text += "⌘" }
            return text
        }

        public var name: String {
            [(Modifiers.control, "Control"), (.option, "Option"), (.shift, "Shift"), (.command, "Command")]
                .filter { contains($0.0) }.map(\.1).joined(separator: " ")
        }
    }

    public static let preferenceKey = "openShortcut"
    public static let newNotePreferenceKey = "newNoteShortcut"
    public static let defaultOpen = HotKey(keyCode: UInt32(kVK_ANSI_F), modifiers: .option)
    public static let defaultNewNote = HotKey(keyCode: UInt32(kVK_ANSI_N), modifiers: .option)
    public static let defaultCapture = HotKey(modifiers: [.control, .command])
    public static let defaultRegion = HotKey(modifiers: [.control, .command], doubled: .control)
    public static let defaultNotch = HotKey(modifiers: [.option, .command])

    public let keyCode: UInt32?
    public let modifiers: Modifiers
    public let doubled: Modifiers?

    public init(keyCode: UInt32? = nil, modifiers: Modifiers, doubled: Modifiers? = nil) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.doubled = doubled
    }

    public var isChord: Bool {
        keyCode == nil
    }

    public var isValid: Bool {
        guard let keyCode else { return modifiers.rawValue.nonzeroBitCount >= 2 }
        guard keyCode != UInt32(kVK_Escape) else { return false }
        if Self.functionKeys.contains(keyCode) {
            return true
        }
        return !modifiers.intersection([.command, .option, .control]).isEmpty
    }

    public var label: String {
        "\(modifierSymbols)\(keyLabel)"
    }

    public var spacedLabel: String {
        (modifierSymbols.map(String.init) + (isChord ? [] : [keyLabel])).joined(separator: " ")
    }

    private var modifierSymbols: String {
        doubleTap.map { $0.held + $0.tapped + $0.tapped } ?? modifiers.symbols
    }

    public var doubleTap: (held: String, tapped: String, name: String)? {
        doubled.map { (modifiers.subtracting($0).symbols, $0.symbols, $0.name) }
    }

    public var keyLabel: String {
        guard let keyCode else { return "" }
        return Self.specialLabels[keyCode] ?? Self.letterLabels[keyCode] ?? "Key \(keyCode)"
    }

    public var menuKeyEquivalent: String {
        guard let keyCode else { return "" }
        if let special = Self.specialMenuEquivalents[keyCode] {
            return special
        }
        if let letter = Self.letterLabels[keyCode] {
            return letter.lowercased()
        }
        return ""
    }

    public static func load(
        forKey key: String = preferenceKey,
        default fallback: HotKey = .defaultOpen,
        from defaults: UserDefaults = .standard
    ) -> HotKey {
        guard let data = defaults.data(forKey: key),
              let saved = try? JSONDecoder().decode(HotKey.self, from: data),
              saved.isValid
        else { return fallback }
        return saved
    }

    public static func load(for action: ShortcutAction, from defaults: UserDefaults = .standard) -> HotKey {
        load(forKey: action.preferenceKey, default: action.fallback, from: defaults)
    }

    public func save(forKey key: String = Self.preferenceKey, to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: key)
        }
    }

    public static func usedByMacOS() -> [HotKey] {
        var found: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&found) == noErr, let keys = found?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return keys.compactMap(system)
    }

    static func system(_ entry: [String: Any]) -> HotKey? {
        guard entry[kHISymbolicHotKeyEnabled] as? Bool == true,
              let code = (entry[kHISymbolicHotKeyCode] as? Int).flatMap(UInt32.init(exactly:)), code < 0x80,
              let flags = entry[kHISymbolicHotKeyModifiers] as? Int
        else { return nil }
        let needsFn = flags & Int(kEventKeyModifierFnMask) != 0 && !functionKeys.contains(code) && !navigationKeys.contains(code)
        return needsFn ? nil : HotKey(keyCode: code, modifiers: Modifiers(carbon: flags))
    }

    private static let navigationKeys: Set<UInt32> = [
        UInt32(kVK_UpArrow), UInt32(kVK_DownArrow), UInt32(kVK_LeftArrow), UInt32(kVK_RightArrow),
        UInt32(kVK_Home), UInt32(kVK_End), UInt32(kVK_PageUp), UInt32(kVK_PageDown), UInt32(kVK_ForwardDelete),
    ]

    private static let functionKeys: Set<UInt32> = [
        UInt32(kVK_F1), UInt32(kVK_F2), UInt32(kVK_F3), UInt32(kVK_F4), UInt32(kVK_F5),
        UInt32(kVK_F6), UInt32(kVK_F7), UInt32(kVK_F8), UInt32(kVK_F9), UInt32(kVK_F10),
        UInt32(kVK_F11), UInt32(kVK_F12), UInt32(kVK_F13), UInt32(kVK_F14), UInt32(kVK_F15),
        UInt32(kVK_F16), UInt32(kVK_F17), UInt32(kVK_F18), UInt32(kVK_F19), UInt32(kVK_F20),
    ]

    private static let specialLabels: [UInt32: String] = [
        UInt32(kVK_Space): "Space",
        UInt32(kVK_Return): "↩",
        UInt32(kVK_Tab): "⇥",
        UInt32(kVK_Delete): "⌫",
        UInt32(kVK_ForwardDelete): "⌦",
        UInt32(kVK_UpArrow): "↑",
        UInt32(kVK_DownArrow): "↓",
        UInt32(kVK_LeftArrow): "←",
        UInt32(kVK_RightArrow): "→",
        UInt32(kVK_Home): "↖",
        UInt32(kVK_End): "↘",
        UInt32(kVK_PageUp): "⇞",
        UInt32(kVK_PageDown): "⇟",
        UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3", UInt32(kVK_F4): "F4",
        UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6", UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8",
        UInt32(kVK_F9): "F9", UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
        UInt32(kVK_F13): "F13", UInt32(kVK_F14): "F14", UInt32(kVK_F15): "F15", UInt32(kVK_F16): "F16",
        UInt32(kVK_F17): "F17", UInt32(kVK_F18): "F18", UInt32(kVK_F19): "F19", UInt32(kVK_F20): "F20",
    ]

    private static let specialMenuEquivalents: [UInt32: String] = [
        UInt32(kVK_Space): " ",
        UInt32(kVK_Return): "\r",
        UInt32(kVK_Tab): "\t",
        UInt32(kVK_Delete): "\u{08}",
        UInt32(kVK_ForwardDelete): String(UnicodeScalar(NSDeleteFunctionKey)!),
        UInt32(kVK_UpArrow): String(UnicodeScalar(NSUpArrowFunctionKey)!),
        UInt32(kVK_DownArrow): String(UnicodeScalar(NSDownArrowFunctionKey)!),
        UInt32(kVK_LeftArrow): String(UnicodeScalar(NSLeftArrowFunctionKey)!),
        UInt32(kVK_RightArrow): String(UnicodeScalar(NSRightArrowFunctionKey)!),
        UInt32(kVK_F1): String(UnicodeScalar(NSF1FunctionKey)!),
        UInt32(kVK_F2): String(UnicodeScalar(NSF2FunctionKey)!),
        UInt32(kVK_F3): String(UnicodeScalar(NSF3FunctionKey)!),
        UInt32(kVK_F4): String(UnicodeScalar(NSF4FunctionKey)!),
        UInt32(kVK_F5): String(UnicodeScalar(NSF5FunctionKey)!),
        UInt32(kVK_F6): String(UnicodeScalar(NSF6FunctionKey)!),
        UInt32(kVK_F7): String(UnicodeScalar(NSF7FunctionKey)!),
        UInt32(kVK_F8): String(UnicodeScalar(NSF8FunctionKey)!),
        UInt32(kVK_F9): String(UnicodeScalar(NSF9FunctionKey)!),
        UInt32(kVK_F10): String(UnicodeScalar(NSF10FunctionKey)!),
        UInt32(kVK_F11): String(UnicodeScalar(NSF11FunctionKey)!),
        UInt32(kVK_F12): String(UnicodeScalar(NSF12FunctionKey)!),
    ]

    private static let letterLabels: [UInt32: String] = [
        UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_C): "C", UInt32(kVK_ANSI_D): "D",
        UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F", UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H",
        UInt32(kVK_ANSI_I): "I", UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
        UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_O): "O", UInt32(kVK_ANSI_P): "P",
        UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R", UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T",
        UInt32(kVK_ANSI_U): "U", UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
        UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
        UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2", UInt32(kVK_ANSI_3): "3",
        UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5", UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7",
        UInt32(kVK_ANSI_8): "8", UInt32(kVK_ANSI_9): "9",
        UInt32(kVK_ANSI_Minus): "-", UInt32(kVK_ANSI_Equal): "=", UInt32(kVK_ANSI_LeftBracket): "[",
        UInt32(kVK_ANSI_RightBracket): "]", UInt32(kVK_ANSI_Backslash): "\\", UInt32(kVK_ANSI_Semicolon): ";",
        UInt32(kVK_ANSI_Quote): "'", UInt32(kVK_ANSI_Comma): ",", UInt32(kVK_ANSI_Period): ".",
        UInt32(kVK_ANSI_Slash): "/", UInt32(kVK_ANSI_Grave): "`",
    ]
}
#endif
