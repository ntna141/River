#if os(macOS)
public struct CatchChord: Sendable {
    public struct Keys: OptionSet, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let shift = Keys(rawValue: 1)
        public static let command = Keys(rawValue: 2)
        public static let control = Keys(rawValue: 4)
        public static let option = Keys(rawValue: 8)
    }

    private static let chord: Keys = [.control, .command]
    private var isHeld = false

    public init() {}

    public mutating func changed(to keys: Keys) -> Bool {
        if keys == Self.chord {
            isHeld = true
            return false
        }
        let released = isHeld && keys.isSubset(of: Self.chord)
        isHeld = false
        return released
    }

    public mutating func interrupted() {
        isHeld = false
    }
}
#endif
