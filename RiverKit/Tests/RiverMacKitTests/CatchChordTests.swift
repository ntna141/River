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

    @Test func pressingAndReleasingShiftCommandFiresOnce() {
        #expect(fires([[.shift], [.shift, .command], [.command], []]) == [false, false, true, false])
    }

    @Test func theKeysCanGoDownInEitherOrder() {
        #expect(fires([[.command], [.shift, .command], []]) == [false, false, true])
    }

    @Test func anotherKeyWhileHeldCancelsIt() {
        #expect(fires([[.shift, .command], nil, [.shift], []]) == [false, false, false, false])
    }

    @Test func addingAnotherModifierCancelsIt() {
        #expect(fires([[.shift, .command], [.shift, .command, .option], [.shift, .command], [.shift]]) == [false, false, false, true])
    }

    @Test func oneModifierAloneDoesNothing() {
        #expect(fires([[.shift], [], [.command], []]) == [false, false, false, false])
    }
}
