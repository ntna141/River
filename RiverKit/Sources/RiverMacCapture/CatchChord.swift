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

public struct CatchDoubleTap: Sendable {
    let keys: CatchChord.Keys
    private let tapped: CatchChord.Keys
    private var taps = 0
    private var isHeld = false

    public init(_ keys: CatchChord.Keys, tapping tapped: CatchChord.Keys) {
        self.keys = keys
        self.tapped = tapped
    }

    var isBetweenTaps: Bool {
        taps == 1 && !isHeld
    }

    mutating func changed(to keys: CatchChord.Keys) -> Bool {
        if keys == self.keys {
            if !isHeld {
                taps += 1
            }
            isHeld = true
            return false
        }
        let finished = isHeld && taps == 2 && keys.isSubset(of: self.keys)
        isHeld = false
        if finished || keys != self.keys.subtracting(tapped) {
            taps = 0
        }
        return finished
    }

    mutating func interrupted() {
        taps = 0
        isHeld = false
    }
}

public struct CatchChords<Action: Hashable & Sendable>: Sendable {
    private var chords: [(action: Action, keys: CatchChord.Keys, chord: CatchChord)]
    private var doubles: [(action: Action, tap: CatchDoubleTap)]
    private var waiting: (action: Action, keys: CatchChord.Keys)?

    public init(_ keys: [Action: CatchChord.Keys] = [:], doubles: [Action: CatchDoubleTap] = [:]) {
        chords = keys.map { ($0.key, $0.value, CatchChord($0.value)) }
        self.doubles = doubles.map { ($0.key, $0.value) }
    }

    public mutating func changed(to keys: CatchChord.Keys) -> Action? {
        var doubled: Action?
        for index in doubles.indices where doubles[index].tap.changed(to: keys) {
            doubled = doubled ?? doubles[index].action
        }
        var single: (action: Action, keys: CatchChord.Keys)?
        for index in chords.indices where chords[index].chord.changed(to: keys) {
            single = single ?? (chords[index].action, chords[index].keys)
        }
        if let doubled {
            interrupted()
            return doubled
        }
        if let single {
            interruptChords()
            waiting = single
        }
        guard let waiting else { return nil }
        if doubles.contains(where: { $0.tap.keys == waiting.keys && $0.tap.isBetweenTaps }) {
            return nil
        }
        self.waiting = nil
        guard keys != waiting.keys, keys.isSubset(of: waiting.keys) else { return nil }
        interrupted()
        return waiting.action
    }

    public mutating func interrupted() {
        interruptChords()
        for index in doubles.indices {
            doubles[index].tap.interrupted()
        }
        waiting = nil
    }

    private mutating func interruptChords() {
        for index in chords.indices {
            chords[index].chord.interrupted()
        }
    }
}
#endif
