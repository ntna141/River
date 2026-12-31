import RiverLibrary
import RiverUI
import Testing

@Suite struct LibraryScreenTests {
    private let a = Item.ID(rawValue: "a")
    private let b = Item.ID(rawValue: "b")
    private let c = Item.ID(rawValue: "c")

    private func ids(_ count: Int) -> Set<Item.ID> {
        Set((0..<count).map { Item.ID(rawValue: "\($0)") })
    }

    private func selecting(_ ids: Set<Item.ID>, opening panel: LibraryScreen.Panel? = nil) -> LibraryScreen {
        var screen = LibraryScreen()
        screen.select(ids)
        if let panel {
            screen.open(panel)
        }
        return screen
    }

    @Test func untickingTheLastItemEndsSelecting() {
        var screen = LibraryScreen()
        screen.toggle(a)
        screen.toggle(b)
        screen.open(.selectionTags)
        #expect(screen.items == [a, b] && screen.panel == .selectionTags)
        screen.toggle(a)
        #expect(screen.items == [b] && screen.isSelecting && screen.panel == .selectionTags)
        screen.toggle(b)
        #expect(screen == LibraryScreen())
    }

    @Test func deletingEverythingSelectedEndsSelecting() {
        var screen = selecting([a, b], opening: .selectionTags)
        screen.remove([a])
        #expect(screen.items == [b] && screen.panel == .selectionTags)
        screen.remove([b])
        #expect(screen == LibraryScreen())
    }

    @Test func deletingAnotherItemLeavesTheSelectionAlone() {
        var screen = selecting([a], opening: .selectionTags)
        screen.remove([b])
        #expect(screen == selecting([a], opening: .selectionTags))
    }

    @Test func onlyItemsStillShownStaySelected() {
        var screen = selecting([a, b])
        screen.keep([b, c])
        #expect(screen.items == [b])
        screen.keep([c])
        #expect(screen == LibraryScreen())
    }

    @Test func clickingAwayAsksOnceEnoughIsSelected() {
        var few = selecting(ids(4))
        few.leave()
        #expect(few == LibraryScreen())
        var many = selecting(ids(5))
        many.leave()
        #expect(many.question == .discard && many.items == ids(5))
        many.dismissQuestion()
        #expect(many == selecting(ids(5)))
        many.leave()
        many.clear()
        #expect(many == LibraryScreen())
    }

    @Test func theDiscardQuestionGoesWithTheSelection() {
        var screen = selecting(ids(5))
        screen.leave()
        screen.keep([])
        #expect(screen == LibraryScreen())
    }

    @Test func oneItemIsDeletedWithoutAsking() {
        var screen = selecting([a], opening: .selectionTags)
        let deleted = screen.requestDelete([a])
        #expect(deleted == [a] && screen == selecting([a]))
        let nothing = screen.requestDelete([])
        #expect(nothing.isEmpty && screen.question == nil)
    }

    @Test func severalItemsAreDeletedOnlyOnceConfirmed() {
        var screen = selecting([a, b], opening: .selectionTags)
        let asked = screen.requestDelete([a, b])
        #expect(asked.isEmpty && screen.panel == .question(.delete([a, b])))
        screen.dismissQuestion()
        let dismissed = screen.confirmDelete()
        #expect(dismissed.isEmpty)
        _ = screen.requestDelete([a, b])
        let confirmed = screen.confirmDelete()
        let again = screen.confirmDelete()
        #expect(confirmed == [a, b] && again.isEmpty && screen.question == nil)
    }

    @Test func aDeleteQuestionOutlivesTheSelection() {
        var screen = selecting([a, b])
        _ = screen.requestDelete([a, b])
        screen.clear()
        #expect(!screen.isSelecting && screen.question == .delete([a, b]))
    }

    @Test func aTagIsDeletedOnlyOnceConfirmed() {
        var screen = LibraryScreen()
        screen.open(.add)
        screen.requestDelete(tag: "trip")
        #expect(screen.question == .deleteTag("trip") && screen.confirmDelete().isEmpty)
        screen.dismissQuestion()
        #expect(screen.confirmTagDelete() == nil)
        screen.requestDelete(tag: "trip")
        #expect(screen.confirmTagDelete() == "trip")
        #expect(screen.confirmTagDelete() == nil && screen.question == nil)
    }

    @Test func confirmingADiscardQuestionAsADeleteDoesNothing() {
        var screen = selecting(ids(5))
        screen.leave()
        let deleted = screen.confirmDelete()
        #expect(deleted.isEmpty && screen.question == .discard)
    }

    @Test func theSelectionsTagsNeedASelection() {
        var screen = LibraryScreen()
        screen.open(.selectionTags)
        #expect(screen.panel == nil)
        screen.toggle(.selectionTags)
        #expect(screen.panel == nil)
        screen.toggle(a)
        screen.toggle(.selectionTags)
        #expect(screen.panel == .selectionTags)
        screen.toggle(.selectionTags)
        #expect(screen.panel == nil)
    }

    @Test func openingOnePanelClosesTheOther() {
        var screen = selecting([a], opening: .selectionTags)
        screen.open(.cardTags)
        #expect(screen.panel == .cardTags)
        screen.close(.selectionTags)
        #expect(screen.panel == .cardTags)
        screen.open(.add)
        screen.open(.importing)
        screen.close(.add)
        #expect(screen.panel == .importing)
        screen.close(.importing)
        #expect(screen.panel == nil)
    }

    @Test func startingOrEndingASelectionClosesTheAddPanel() {
        var screen = LibraryScreen()
        screen.open(.add)
        screen.toggle(a)
        #expect(screen.panel == nil)
        screen.open(.add)
        screen.toggle(b)
        #expect(screen.panel == .add)
        screen.clear()
        #expect(screen.panel == nil)
    }

    @Test(arguments: [LibraryScreen.Panel.importing, .photos, .question(.delete([]))])
    func whatNeedsAnAnswerIsNotClosedInPassing(panel: LibraryScreen.Panel) {
        var screen = LibraryScreen()
        screen.open(panel)
        screen.closePanel()
        #expect(screen.panel == panel)
        for light in [LibraryScreen.Panel.add, .cardTags] {
            screen.open(light)
            screen.closePanel()
            #expect(screen.panel == nil)
        }
    }

    @Test func aTagNameBeingTypedIsNotLostWhenAPanelOpens() {
        var screen = LibraryScreen()
        screen.naming = .renaming("ideas")
        #expect(!screen.isIdle && screen.renaming == "ideas")
        screen.open(.add)
        screen.closePanel()
        screen.clear()
        #expect(screen.renaming == "ideas")
        screen.naming = nil
        #expect(screen.isIdle)
    }

    @Test func anActionOnASelectedCardMeansTheWholeSelection() {
        let screen = selecting([a, b])
        #expect(screen.targets(of: [a]) == [a, b])
        #expect(screen.targets(of: [c]) == [c])
    }

    @Test func noSequenceLeavesItStuck() {
        var random = SystemRandomNumberGenerator()
        let all = Array(ids(8))
        for _ in 0..<500 {
            var screen = LibraryScreen()
            var steps: [Int] = []
            for _ in 0..<40 {
                let step = Int.random(in: 0..<16, using: &random)
                let some = Set(all.shuffled(using: &random).prefix(Int.random(in: 0...8, using: &random)))
                steps.append(step)
                switch step {
                case 0, 1, 2: screen.toggle(all.randomElement(using: &random)!)
                case 3: screen.select(some)
                case 4: screen.remove(some)
                case 5: screen.keep(some)
                case 6: screen.leave()
                case 7: screen.open(.selectionTags)
                case 8: _ = screen.requestDelete(some)
                case 9: _ = screen.confirmDelete()
                case 10: screen.dismissQuestion()
                case 11: screen.toggle(.add)
                case 12: screen.toggle(.cardTags)
                case 13: screen.open(.question(.discard))
                case 14: screen.closePanel()
                default: screen.clear()
                }
                #expect(screen.panel != .selectionTags || screen.isSelecting, "\(steps)")
                #expect(screen.question != .discard || screen.isSelecting, "\(steps)")
            }
            screen.dismissQuestion()
            screen.closePanel()
            screen.clear()
            #expect(screen == LibraryScreen(), "\(steps)")
        }
    }
}
