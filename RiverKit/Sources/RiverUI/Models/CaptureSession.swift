import Observation
import RiverLibrary
import SwiftUI

@MainActor @Observable
public final class CaptureSession: Shareable {
    private enum Panel {
        case tags, share
    }

    private enum Step: Equatable {
        case open, leaving
        case failed(String)
    }

    public let library: any NoteStore
    public let prepared: PreparedCapture
    public let note: OpenNote
    public let shareSheet = ShareSheet()
    public var showsText = false
    private var panel: Panel?
    private var step = Step.open
    @ObservationIgnored private let createNote: @MainActor (FileID) async throws -> Void
    @ObservationIgnored private let openEditor: @MainActor () async -> Bool

    public init(
        library: any NoteStore, prepared: PreparedCapture,
        createNote: @escaping @MainActor (FileID) async throws -> Void,
        openEditor: @escaping @MainActor () async -> Bool = { false }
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
    public var canEdit: Bool { draft.isLoaded && step != .leaving }
    public var canMakeNote: Bool { prepared.file != nil && step != .leaving }

    public var failure: String? {
        if case .failed(let reason) = step { reason } else { nil }
    }

    public var isAddingTag: Bool {
        get { panel == .tags }
        set {
            if newValue {
                panel = .tags
            } else if panel == .tags {
                panel = nil
            }
        }
    }

    public var isSharing: Bool { panel == .share }
    public var canShare: Bool { !shareContent.isEmpty }

    public var shareContent: ShareContent {
        ShareContent(
            text: prepared.capturedText,
            image: entry.picture.map { ShareContent.Picture(file: $0.file, item: entry.id, store: library) },
            link: entry.kind == .link ? entry.link : nil, file: prepared.opened?.url, export: export
        )
    }

    private var export: NoteExport? {
        guard entry.kind != .file, !prepared.capturedMarkdown.allSatisfy(\.isWhitespace) else { return nil }
        let captured = Titled(prepared.capturedMarkdown)
        return NoteExport(
            title: entry.title.isEmpty ? captured.title : entry.title, body: captured.body, item: entry.id,
            cover: entry.picture.flatMap { picture in prepared.files.first { $0.value.id == picture.file }?.key }, store: library
        )
    }

    public func toggleSharing() {
        if isSharing {
            closeSharing()
        } else if canShare {
            withAnimation(.bar) { panel = .share }
        }
    }

    public func closeSharing() {
        guard isSharing else { return }
        withAnimation(.bar) { panel = nil }
    }

    public func leaveForEditor() {
        guard step != .leaving else { return }
        step = .leaving
        Task {
            await draft.flush()
            if await !openEditor() {
                step = .open
            }
        }
    }

    public func makeNote() {
        guard let file = prepared.file, step != .leaving else { return }
        step = .leaving
        Task {
            do {
                try await createNote(file)
            } catch {
                step = .failed("The note could not be created. \(error.localizedDescription)")
            }
        }
    }
}
