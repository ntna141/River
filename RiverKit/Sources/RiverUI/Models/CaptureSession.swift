import Observation
import RiverLibrary
import SwiftUI

@MainActor @Observable
public final class CaptureSession: ItemSession {
    private enum Panel {
        case tags, options, deleting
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
    #if os(macOS)
    public var showsNotes = true
    @ObservationIgnored public private(set) var reader: PDFReader?
    @ObservationIgnored private var hasRead = false
    #endif
    private var panel: Panel?
    private var step = Step.open
    @ObservationIgnored private var following: Task<Void, Never>?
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

    public var isShowingOptions: Bool { panel == .options }
    public var isAskingDelete: Bool { panel == .deleting }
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

    #if os(macOS)
    public func openReader() -> PDFReader? {
        guard let file = prepared.opened else { return nil }
        reader?.close()
        let places = ReadingPlaces()
        let id = entry.id
        let match = hasRead ? nil : entry.match
        guard let opened = PDFReader(file: file, place: places.place(in: id), match: match, moved: { places.save($0, in: id) }) else {
            return nil
        }
        reader = opened
        hasRead = true
        return opened
    }

    public func close(_ closed: PDFReader) {
        closed.close()
        if reader === closed {
            reader = nil
        }
    }
    #endif

    public func follow() async {
        let previous = following
        previous?.cancel()
        let next = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await note.follow()
        }
        following = next
        await withTaskCancellationHandler {
            await next.value
        } onCancel: {
            next.cancel()
        }
    }

    public func toggleOptions() {
        if isUsingOptions {
            closeOptions()
        } else if hasOptions {
            withAnimation(.bar) { panel = .options }
        }
    }

    public func closeOptions() {
        guard isUsingOptions else { return }
        withAnimation(.bar) { panel = nil }
    }

    public func askDelete() {
        guard isShowingOptions, canDelete else { return }
        withAnimation(.bar) { panel = .deleting }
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
