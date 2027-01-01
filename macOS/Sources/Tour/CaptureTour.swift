import CoreGraphics
import Observation
import RiverHelperLink
import RiverLibrary
import RiverUI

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
    private var note: Item.ID?
    private(set) var isFinished = false
    var place: CGRect?
    var page: CGRect?
    var control: CaptureControl?
    var isItemOpen = false {
        didSet {
            if !isItemOpen {
                control = nil
            }
        }
    }

    init(practice: PracticeCaptures) {
        self.practice = practice
    }

    var step: Step {
        if !isOn {
            .off
        } else if note != nil {
            .made
        } else if isInEditor {
            .editor
        } else if hasText == true {
            .open
        } else {
            .capture
        }
    }

    var writing: Item.ID? {
        switch step {
        case .off, .capture, .open: nil
        case .editor: item
        case .made: note
        }
    }

    var hasText: Bool? {
        guard let reading, reading.item == item else { return nil }
        return reading.hasText
    }

    var hasCaptured: Bool { item != nil && hasText != false }

    var selectTip: HelperTip? {
        guard step == .capture else { return nil }
        if hasText == false { return .selectAgain }
        return item == nil ? .select : nil
    }

    var tip: HelperTip? {
        switch step {
        case .off, .capture: nil
        case .open where isItemOpen:
            switch control {
            case .notes: .write
            case .editor: .expand
            case .text: .readText
            case .note: .makeNote
            case nil: nil
            }
        case .open: .open
        case .editor: isItemOpen ? nil : .edit
        case .made: isItemOpen ? nil : .made
        }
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
        hasSeenEditor = false
        isInEditor = false
        note = nil
        isFinished = false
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

    func openedEditor(of item: Item.ID) {
        guard leads(to: item) else { return }
        page = nil
        isInEditor = true
    }

    func back() {
        switch step {
        case .off, .capture, .made: break
        case .open: restart()
        case .editor: isInEditor = false
        }
    }

    func next() {
        switch step {
        case .off, .capture, .open: break
        case .editor:
            hasSeenEditor = true
            isInEditor = false
        case .made: isFinished = true
        }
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
