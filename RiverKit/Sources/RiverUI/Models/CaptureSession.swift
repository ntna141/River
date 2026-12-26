import Observation
import RiverLibrary
import SwiftUI

@MainActor @Observable
public final class CaptureSession {
    public let library: any NoteStore
    public let prepared: PreparedCapture
    public let note: OpenNote
    public var showsText = false
    public var isAddingTag = false
    public private(set) var isLeaving = false
    public private(set) var failure: String?
    @ObservationIgnored private let createNote: @MainActor (FileID) async throws -> Void
    @ObservationIgnored private let openEditor: @MainActor () async -> Void

    public init(
        library: any NoteStore, prepared: PreparedCapture,
        createNote: @escaping @MainActor (FileID) async throws -> Void,
        openEditor: @escaping @MainActor () async -> Void = {}
    ) {
        self.library = library
        self.prepared = prepared
        self.createNote = createNote
        self.openEditor = openEditor
        note = prepared.initial != nil || prepared.isGone
            ? OpenNote(store: library, loaded: LoadedNote(entry: prepared.entry, initial: prepared.initial))
            : OpenNote(store: library, entry: prepared.entry)
    }

    public var entry: LibraryEntry { prepared.entry }
    public var draft: Draft { note.draft }
    public var canEdit: Bool { draft.isLoaded && !isLeaving }
    public var canMakeNote: Bool { prepared.file != nil && !isLeaving }

    public func leaveForEditor() {
        guard !isLeaving else { return }
        isLeaving = true
        Task {
            await draft.flush()
            await openEditor()
        }
    }

    public func makeNote() {
        guard let file = prepared.file, !isLeaving else { return }
        isLeaving = true
        failure = nil
        Task {
            do {
                try await createNote(file)
            } catch {
                failure = "The note could not be created. \(error.localizedDescription)"
                isLeaving = false
            }
        }
    }
}
