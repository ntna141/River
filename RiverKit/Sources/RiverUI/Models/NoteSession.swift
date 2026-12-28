import Observation
import RiverEditor
import SwiftUI

@MainActor @Observable
public final class NoteSession: ItemSession {
    public enum Input {
        case writing, addingTag, finding, options, askingDelete
        #if !os(macOS)
        case left
        #endif
    }

    public let note: OpenNote
    public let controller: MarkdownEditor.Controller
    public let preparedEditor: PreparedEditor?
    public let shareSheet = ShareSheet()
    public private(set) var input = Input.writing
    public private(set) var isEditorShown: Bool

    public init(_ note: OpenNote, prepared: PreparedEditor? = nil, canPickImages: Bool = true) {
        self.note = note
        controller = MarkdownEditor.Controller(canPickImages: canPickImages)
        preparedEditor = prepared
        isEditorShown = prepared != nil
    }

    public var isAddingTag: Bool {
        get { input == .addingTag }
        set {
            if newValue {
                startAddingTag()
            } else if input == .addingTag {
                input = .writing
            }
        }
    }

    public func editorShown() {
        isEditorShown = true
    }

    private func startAddingTag() {
        if input == .finding {
            controller.endFind()
        }
        #if !os(macOS)
        controller.endEditing()
        #endif
        input = .addingTag
    }

    public var isFinding: Bool { input == .finding }
    public var canFind: Bool { isEditorShown && !note.draft.isGone }

    public func toggleFind() {
        if isFinding {
            closeFind()
        } else if canFind {
            withAnimation(.bar) { input = .finding }
        }
    }

    public func closeFind() {
        guard isFinding else { return }
        withAnimation(.bar) { input = .writing }
        controller.endFind()
    }

    public var isShowingOptions: Bool { input == .options }
    public var isAskingDelete: Bool { input == .askingDelete }
    public var canShare: Bool { note.draft.hasText && !note.draft.isGone }
    public var shareContent: ShareContent { ShareContent(text: note.draft.text, export: note.export) }

    public func toggleOptions() {
        if isUsingOptions {
            closeOptions()
        } else if hasOptions {
            closeFind()
            withAnimation(.bar) { input = .options }
        }
    }

    public func closeOptions() {
        guard isUsingOptions else { return }
        withAnimation(.bar) { input = .writing }
    }

    public func askDelete() {
        guard isShowingOptions, canDelete else { return }
        withAnimation(.bar) { input = .askingDelete }
    }

    #if !os(macOS)
    public func leave() {
        if input == .finding {
            controller.endFind()
        }
        if input != .addingTag {
            input = .left
        }
        controller.endEditing()
    }

    public func comeBack() {
        if input == .left {
            input = .writing
        }
    }
    #endif
}
