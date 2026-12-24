#if os(macOS)
import RiverHelperLink

public struct CatchChord: Sendable {
    public struct Keys: OptionSet, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public init(_ modifiers: HotKey.Modifiers) {
            self = []
            if modifiers.contains(.shift) { insert(.shift) }
            if modifiers.contains(.command) { insert(.command) }
            if modifiers.contains(.control) { insert(.control) }
            if modifiers.contains(.option) { insert(.option) }
        }

        public static let shift = Keys(rawValue: 1)
        public static let command = Keys(rawValue: 2)
        public static let control = Keys(rawValue: 4)
        public static let option = Keys(rawValue: 8)
    }

    private let chord: Keys
    private var isHeld = false

    public init(_ chord: Keys = [.control, .command]) {
        self.chord = chord
    }

    public mutating func changed(to keys: Keys) -> Bool {
        if keys == chord {
            isHeld = true
            return false
        }
        let released = isHeld && keys.isSubset(of: chord)
        isHeld = false
        return released
    }

    public mutating func interrupted() {
        isHeld = false
    }
}

public struct CatchChords<Action: Hashable & Sendable>: Sendable {
    private var chords: [(action: Action, chord: CatchChord)]

    public init(_ keys: [Action: CatchChord.Keys] = [:]) {
        chords = keys.map { ($0.key, CatchChord($0.value)) }
    }

    public mutating func changed(to keys: CatchChord.Keys) -> Action? {
        var fired: Action?
        for index in chords.indices where chords[index].chord.changed(to: keys) {
            fired = fired ?? chords[index].action
        }
        if fired != nil {
            interrupted()
        }
        return fired
    }

    public mutating func interrupted() {
        for index in chords.indices {
            chords[index].chord.interrupted()
        }
    }
}
#endif
