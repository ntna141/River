#if os(macOS)
import RiverHelperLink

public struct ChordRecording: Sendable {
    private struct Tap {
        let chord: HotKey.Modifiers
        let rest: HotKey.Modifiers
        var isSecond = false
    }

    private var peak: HotKey.Modifiers = []
    private var tap: Tap?

    public init() {}

    public mutating func changed(to modifiers: HotKey.Modifiers) -> HotKey? {
        if let tap {
            if modifiers == tap.chord {
                self.tap?.isSecond = true
                return nil
            }
            if modifiers == tap.rest, !tap.isSecond {
                return nil
            }
            self.tap = nil
            peak = modifiers
            guard modifiers.isSubset(of: tap.chord) else { return nil }
            return HotKey(modifiers: tap.chord, doubled: tap.isSecond ? tap.chord.subtracting(tap.rest) : nil)
        }
        guard modifiers.isSubset(of: peak), modifiers != peak else {
            peak = modifiers
            return nil
        }
        let chord = HotKey(modifiers: peak)
        peak = modifiers
        guard chord.isValid else { return nil }
        guard !modifiers.isEmpty, chord.modifiers.subtracting(modifiers).rawValue.nonzeroBitCount == 1 else { return chord }
        tap = Tap(chord: chord.modifiers, rest: modifiers)
        return nil
    }

    public mutating func interrupted() {
        peak = []
        tap = nil
    }
}
#endif
