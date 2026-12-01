import RiverMacKit
import Testing

@Suite struct CatchChordTests {
    func fires(_ steps: [CatchChord.Keys?]) -> [Bool] {
        var chord = CatchChord()
        return steps.map { keys in
            guard let keys else {
                chord.interrupted()
                return false
            }
            return chord.changed(to: keys)
        }
    }

    @Test func pressingAndReleasingControlCommandFiresOnce() {
        #expect(fires([[.control], [.control, .command], [.command], []]) == [false, false, true, false])
    }

    @Test func commandCanGoDownFirst() {
        #expect(fires([[.command], [.control, .command], [.control], []]) == [false, false, true, false])
    }

    @Test func shiftCommandNoLongerFires() {
        #expect(fires([[.shift], [.shift, .command], [.command], []]) == [false, false, false, false])
    }

    @Test func anotherKeyWhileHeldCancelsIt() {
        #expect(fires([[.control, .command], nil, [.control], []]) == [false, false, false, false])
    }

    @Test func addingAnotherModifierCancelsIt() {
        #expect(fires([[.control, .command], [.control, .command, .shift], [.control, .command], [.control]]) == [false, false, false, true])
    }

    @Test func oneModifierAloneDoesNothing() {
        #expect(fires([[.control], [], [.command], []]) == [false, false, false, false])
    }
}
