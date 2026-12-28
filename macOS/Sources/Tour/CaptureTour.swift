import CoreGraphics
import Observation
import RiverLibrary

@MainActor @Observable
final class CaptureTour {
    enum Step {
        case off, capture, open, editor, made
    }

    private struct Reading {
        let item: Item.ID
        let hasText: Bool
    }

    @ObservationIgnored private let practice: PracticeCaptures
    private(set) var isSelecting = false
    private(set) var item: Item.ID?
    private var isOn = false
    private var reading: Reading?
    private(set) var hasSeenEditor = false
    private var isInEditor = false
    private var hasNote = false
    var place: CGRect?
    var words: CGRect?
    var isItemOpen = false

    init(practice: PracticeCaptures) {
        self.practice = practice
    }

    var step: Step {
        if !isOn {
            .off
        } else if hasNote {
            .made
        } else if isInEditor {
            .editor
        } else if hasText == true {
            .open
        } else {
            .capture
        }
    }

    var hasText: Bool? {
        guard let reading, reading.item == item else { return nil }
        return reading.hasText
    }

    var hasCaptured: Bool { item != nil && hasText != false }

    func setOn(_ isOn: Bool) {
        guard isOn != self.isOn else { return }
        self.isOn = isOn
        restart()
    }

    func restart() {
        isSelecting = false
        item = nil
        reading = nil
        hasSeenEditor = false
        isInEditor = false
        hasNote = false
        place = nil
        words = nil
    }

    func selecting() {
        guard step == .capture else { return }
        item = nil
        isSelecting = true
    }

    func selected(_ item: Item.ID) {
        guard step == .capture else { return }
        isSelecting = true
        self.item = item
        practice.add(item)
    }

    func read(_ item: Item.ID, hasText: Bool) {
        guard step == .capture else { return }
        reading = Reading(item: item, hasText: hasText)
    }

    func openedEditor(of item: Item.ID) {
        guard leads(to: item) else { return }
        words = nil
        isInEditor = true
    }

    func leaveEditor() {
        isInEditor = false
    }

    func sawEditor() {
        hasSeenEditor = true
        isInEditor = false
    }

    func created(_ note: Item.ID, from item: Item.ID) {
        guard leads(to: item) else { return }
        practice.add(note)
    }

    func madeNote(from item: Item.ID) {
        guard leads(to: item) else { return }
        hasNote = true
    }

    func leads(to item: Item.ID) -> Bool {
        step == .open && self.item == item
    }
}
