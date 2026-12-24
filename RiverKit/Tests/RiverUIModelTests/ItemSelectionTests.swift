import RiverLibrary
import RiverUI
import Testing

@Suite struct ItemSelectionTests {
    private let a = Item.ID(rawValue: "a")
    private let b = Item.ID(rawValue: "b")
    private let c = Item.ID(rawValue: "c")

    private func ids(_ count: Int) -> Set<Item.ID> {
        Set((0..<count).map { Item.ID(rawValue: "\($0)") })
    }

    private func selecting(_ ids: Set<Item.ID>, allowsEmpty: Bool = true, picker: Bool = false) -> ItemSelection {
        var selection = ItemSelection(allowsEmpty: allowsEmpty)
        selection.select(ids)
        if picker {
            selection.openTagPicker()
        }
        return selection
    }

    @Test func selectingCanStartWithNothingOnlyWhereThatIsAllowed() {
        #expect(selecting([]).isSelecting)
        #expect(!selecting([], allowsEmpty: false).isSelecting)
        #expect(!ItemSelection(allowsEmpty: true).isSelecting)
    }

    @Test(arguments: [true, false]) func untickingTheLastItemEndsSelectingUnlessEmptyIsAllowed(allowsEmpty: Bool) {
        var selection = ItemSelection(allowsEmpty: allowsEmpty)
        selection.toggle(a)
        selection.toggle(b)
        selection.openTagPicker()
        #expect(selection.items == [a, b] && selection.isTagPickerOpen)
        selection.toggle(a)
        #expect(selection.items == [b] && selection.isSelecting && selection.isTagPickerOpen)
        selection.toggle(b)
        #expect(selection.items.isEmpty && !selection.isTagPickerOpen)
        #expect(selection.isSelecting == allowsEmpty)
    }

    @Test(arguments: [true, false]) func deletingEverythingSelectedEndsSelecting(allowsEmpty: Bool) {
        var selection = selecting([a, b], allowsEmpty: allowsEmpty, picker: true)
        selection.remove([a])
        #expect(selection.items == [b] && selection.isSelecting && selection.isTagPickerOpen)
        selection.remove([b])
        #expect(selection == ItemSelection(allowsEmpty: allowsEmpty))
    }

    @Test func deletingAnotherItemLeavesTheSelectionAlone() {
        var one = selecting([a], picker: true)
        one.remove([b])
        #expect(one == selecting([a], picker: true))
        var none = selecting([])
        none.remove([b])
        #expect(none.isSelecting)
    }

    @Test(arguments: [true, false]) func itemsThatDisappearAreDropped(allowsEmpty: Bool) {
        var selection = selecting([a, b], allowsEmpty: allowsEmpty)
        selection.keep([b, c])
        #expect(selection.items == [b] && selection.isSelecting)
        selection.keep([c])
        #expect(selection == ItemSelection(allowsEmpty: allowsEmpty))
    }

    @Test func nothingDisappearingFromAnEmptySelectionKeepsItOpen() {
        var selection = selecting([])
        selection.keep([a])
        #expect(selection.isSelecting)
    }

    @Test func clickingAwayAsksOnceEnoughIsSelected() {
        var few = selecting(ids(4))
        few.leave()
        #expect(few == ItemSelection(allowsEmpty: true))
        var many = selecting(ids(5))
        many.leave()
        #expect(many.question == .discard && many.items == ids(5))
        many.dismissQuestion()
        #expect(many == selecting(ids(5)))
        many.leave()
        many.clear()
        #expect(many == ItemSelection(allowsEmpty: true))
    }

    @Test func theDiscardQuestionGoesWithTheSelection() {
        var selection = selecting(ids(5))
        selection.leave()
        selection.keep([])
        #expect(selection == ItemSelection(allowsEmpty: true))
    }

    @Test func oneItemIsDeletedWithoutAsking() {
        var selection = selecting([a], picker: true)
        let deleted = selection.requestDelete([a])
        #expect(deleted == [a] && selection.question == nil && !selection.isTagPickerOpen)
        #expect(selection.items == [a])
        let nothing = selection.requestDelete([])
        #expect(nothing.isEmpty && selection.question == nil)
    }

    @Test func severalItemsAreDeletedOnlyOnceConfirmed() {
        var selection = selecting([a, b], picker: true)
        let asked = selection.requestDelete([a, b])
        #expect(asked.isEmpty && selection.question == .delete([a, b]) && !selection.isTagPickerOpen)
        selection.dismissQuestion()
        let dismissed = selection.confirmDelete()
        #expect(dismissed.isEmpty)
        _ = selection.requestDelete([a, b])
        let confirmed = selection.confirmDelete()
        let again = selection.confirmDelete()
        #expect(confirmed == [a, b] && again.isEmpty && selection.question == nil)
    }

    @Test func aDeleteQuestionOutlivesTheSelection() {
        var selection = selecting([a, b])
        _ = selection.requestDelete([a, b])
        selection.clear()
        #expect(!selection.isSelecting && selection.question == .delete([a, b]))
    }

    @Test func confirmingADiscardQuestionAsADeleteDoesNothing() {
        var selection = selecting(ids(5))
        selection.leave()
        let deleted = selection.confirmDelete()
        #expect(deleted.isEmpty && selection.question == .discard)
    }

    @Test func theTagPickerNeedsItems() {
        var selection = selecting([])
        selection.openTagPicker()
        #expect(!selection.isTagPickerOpen)
        selection.toggleTagPicker()
        #expect(!selection.isTagPickerOpen)
        selection.toggle(a)
        selection.toggleTagPicker()
        #expect(selection.isTagPickerOpen)
        selection.toggleTagPicker()
        #expect(!selection.isTagPickerOpen)
        selection.openTagPicker()
        selection.openTagPicker()
        #expect(selection.isTagPickerOpen)
        selection.closeTagPicker()
        #expect(!selection.isTagPickerOpen)
    }

    @Test func anActionOnASelectedItemIsForAllOfThem() {
        let selection = selecting([a, b])
        #expect(selection.targets(of: a) == [a, b])
        #expect(selection.targets(of: c) == [c])
    }

    @Test(arguments: [true, false]) func noSequenceLeavesItStuck(allowsEmpty: Bool) {
        var random = SystemRandomNumberGenerator()
        let all = Array(ids(8))
        for _ in 0..<500 {
            var selection = ItemSelection(allowsEmpty: allowsEmpty)
            var steps: [Int] = []
            for _ in 0..<40 {
                let step = Int.random(in: 0..<12, using: &random)
                let some = Set(all.shuffled(using: &random).prefix(Int.random(in: 0...8, using: &random)))
                steps.append(step)
                switch step {
                case 0, 1, 2: selection.toggle(all.randomElement(using: &random)!)
                case 3: selection.select(some)
                case 4: selection.remove(some)
                case 5: selection.keep(some)
                case 6: selection.leave()
                case 7: selection.openTagPicker()
                case 8: _ = selection.requestDelete(some)
                case 9: _ = selection.confirmDelete()
                case 10: selection.dismissQuestion()
                default: selection.clear()
                }
                #expect(selection.isSelecting || selection.items.isEmpty, "\(steps)")
                #expect(!selection.isTagPickerOpen || !selection.items.isEmpty, "\(steps)")
                #expect(selection.question != .discard || !selection.items.isEmpty, "\(steps)")
                #expect(allowsEmpty || selection.isSelecting != selection.items.isEmpty, "\(steps)")
            }
            selection.dismissQuestion()
            selection.clear()
            #expect(selection == ItemSelection(allowsEmpty: allowsEmpty), "\(steps)")
        }
    }
}
