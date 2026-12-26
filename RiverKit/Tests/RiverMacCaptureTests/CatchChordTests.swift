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

    private func withDouble(_ steps: [CatchChord.Keys?]) -> [String?] {
        var chords = CatchChords(
            ["window": [.control, .command], "notch": [.option, .command]],
            doubles: ["region": CatchDoubleTap([.control, .command], tapping: .control)]
        )
        return steps.map { keys in
            guard let keys else {
                chords.interrupted()
                return nil
            }
            return chords.changed(to: keys)
        }
    }

    @Test func tappingControlTwiceFiresTheDoubleOnly() {
        #expect(withDouble([.command, [.control, .command], .command, [.control, .command], .command, []]) == [nil, nil, nil, nil, "region", nil])
        #expect(withDouble([.command, [.control, .command], .command, [.control, .command], .control, []]) == [nil, nil, nil, nil, "region", nil])
    }

    @Test func tappingOnceWaitsForCommandToBeReleased() {
        #expect(withDouble([.command, [.control, .command], .command, .command, []]) == [nil, nil, nil, nil, "window"])
        #expect(withDouble([.command, [.control, .command], .control, []]) == [nil, nil, "window", nil])
        #expect(withDouble([[.control, .command], []]) == [nil, "window"])
    }

    @Test func aRepeatedEventIsNotASecondTap() {
        #expect(withDouble([[.control, .command], [.control, .command], .command, []]) == [nil, nil, nil, "window"])
    }

    @Test func anotherKeyBetweenTapsCancelsBoth() {
        #expect(withDouble([[.control, .command], .command, nil, []]) == [nil, nil, nil, nil])
        #expect(withDouble([[.control, .command], .command, [.control, .command], nil, .command, []]) == [nil, nil, nil, nil, nil, nil])
    }

    @Test func anotherChordAfterOneTapFiresOnlyThatChord() {
        #expect(withDouble([[.control, .command], .command, [.option, .command], .command]) == [nil, nil, nil, "notch"])
    }
}
