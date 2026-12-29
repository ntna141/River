import AppKit
import Observation
import RiverHelperLink
import RiverLibrary
import RiverMacCapture

@MainActor @Observable
final class CatchTrial {
    struct Caught: Equatable {
        let title: String
        let app: String
        let isPage: Bool
    }

    enum Miss: Equatable {
        case pageNotRead, modelNotReady
    }

    private(set) var caught: Caught?
    private(set) var miss: Miss?
    private(set) var kind: Item.Kind?
    private(set) var isSearchOpen = false
    private(set) var query = ""
    private(set) var isNoteOpen = false
    private(set) var isNoteWritten = false
    private(set) var hasResumed = false
    var passed: Set<CatchStage> = []

    var hasSearched: Bool { !query.allSatisfy(\.isWhitespace) }

    func reset() {
        caught = nil
        miss = nil
        isSearchOpen = false
        query = ""
        isNoteOpen = false
        isNoteWritten = false
        hasResumed = false
    }

    func tried(_ outcome: WindowCatcher.Outcome, on target: CatchTarget) {
        switch outcome {
        case .caught:
            miss = nil
            kind = nil
            caught = Caught(
                title: target.title.isEmpty ? target.appName : target.title, app: target.appName,
                isPage: target.bundleID == ChromeLink.browser
            )
        case .pageNotRead:
            miss = .pageNotRead
        case .modelNotReady:
            miss = .modelNotReady
        }
    }

    func saved(as kind: Item.Kind?) {
        self.kind = kind
    }

    func resumed() {
        hasResumed = true
    }

    func opened(note: Bool) {
        if note {
            isNoteOpen = true
        } else {
            isSearchOpen = true
        }
    }

    func searched(_ query: String) {
        guard !query.allSatisfy(\.isWhitespace) else { return }
        isSearchOpen = true
        self.query = query
    }

    func wrote() {
        isNoteOpen = true
        isNoteWritten = true
    }
}
