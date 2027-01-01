import CoreGraphics
import Observation
import RiverHelperLink
import RiverLibrary
import RiverUI

@MainActor @Observable
final class CaptureTour {
    enum Step {
        case off, capture, open, made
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
    private var note: Item.ID?
    var place: CGRect?
    var page: CGRect?
    var isItemOpen = false

    init(practice: PracticeCaptures) {
        self.practice = practice
    }

    var step: Step {
        if !isOn {
            .off
        } else if note != nil {
            .made
        } else if hasText == true {
            .open
        } else {
            .capture
        }
    }

    var writing: Item.ID? { step == .made ? note : nil }

    var hasText: Bool? {
        guard let reading, reading.item == item else { return nil }
        return reading.hasText
    }

    var hasCaptured: Bool { item != nil && hasText != false }

    var tip: HelperTip? {
        guard step == .capture else { return nil }
        if hasText == false { return .selectAgain }
        return item == nil ? .select : nil
    }

    func setOn(_ isOn: Bool) {
        guard isOn != self.isOn else { return }
        self.isOn = isOn
        restart()
    }

    func restart() {
        isSelecting = false
        item = nil
        reading = nil
        note = nil
        place = nil
        page = nil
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

    func back() {
        guard step == .open else { return }
        restart()
    }

    func created(_ note: Item.ID, from item: Item.ID) {
        guard leads(to: item) else { return }
        practice.add(note)
    }

    func madeNote(_ note: Item.ID, from item: Item.ID) {
        guard leads(to: item) else { return }
        page = nil
        self.note = note
    }

    func leads(to item: Item.ID) -> Bool {
        step == .open && self.item == item
    }
}
