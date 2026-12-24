import RiverMacCapture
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

    @Test func anotherChordFiresOnItsOwnKeys() {
        var chord = CatchChord([.option, .command])
        #expect([[.option], [.option, .command], [.command], []].map { chord.changed(to: $0) } == [false, false, true, false])
    }

    @Test func eachChordFiresItsOwnAction() {
        var chords = CatchChords(["capture": [.control, .command], "river": [.option, .command]])
        let steps: [CatchChord.Keys] = [[.control, .command], [.command], [.option, .command], []]
        #expect(steps.map { chords.changed(to: $0) } == [nil, "capture", nil, "river"])
    }

    @Test func aChordInsideAnotherDoesNotFireTwice() {
        var chords = CatchChords(["wide": [.control, .option, .command], "narrow": [.control, .command]])
        let steps: [CatchChord.Keys] = [[.control], [.control, .option], [.control, .option, .command], [.control, .command], [.command], []]
        #expect(steps.map { chords.changed(to: $0) } == [nil, nil, nil, "wide", nil, nil])
    }
}
