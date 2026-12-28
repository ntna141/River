import Foundation
import RiverEditor
import RiverLibrary

@MainActor
public enum LibraryPage {
    case prepared(PreparedArticle)
    case lazy(UUID, LibraryEntry)
    case new(UUID, initialTag: String?, editor: PreparedEditor?, created: LibraryEntry?)
    case document(UUID, CaptureSession)

    public var id: UUID {
        switch self {
        case .prepared(let article): article.id
        case .lazy(let id, _): id
        case .new(let id, _, _, _): id
        case .document(let id, _): id
        }
    }

    public var entry: LibraryEntry? {
        switch self {
        case .prepared(let article): article.loaded.entry
        case .lazy(_, let entry): entry
        case .new(_, _, _, let created): created
        case .document(_, let session): session.entry
        }
    }

    public var loaded: LoadedNote? {
        if case .prepared(let article) = self { article.loaded } else { nil }
    }

    public var editor: PreparedEditor? {
        switch self {
        case .prepared(let article): article.editor
        case .lazy, .document: nil
        case .new(_, _, let editor, _): editor
        }
    }

    public var document: CaptureSession? {
        if case .document(_, let session) = self { session } else { nil }
    }

    public var initialTag: String? {
        if case .new(_, let tag, _, _) = self { tag } else { nil }
    }
}

@MainActor
public struct LibraryPages {
    public struct Forward: Equatable {
        public let id: UUID
        public let entry: LibraryEntry
        public let document: CaptureSession?

        public static func == (one: Forward, other: Forward) -> Bool {
            one.id == other.id && one.entry == other.entry && one.document === other.document
        }
    }

    public enum Sheet: Identifiable {
        case capture(CaptureSession)
        case settings

        public var id: String {
            switch self {
            case .capture(let session): "capture-\(session.prepared.entry.id.rawValue)"
            case .settings: "settings"
            }
        }
    }

    public enum CaptureOrigin {
        case grid, page, beside
    }

    private enum Place {
        case grid(forward: Forward?)
        case page(LibraryPage)
    }

    private var place = Place.grid(forward: nil)
    private var loading: Task<Void, Never>?
    public var sheet: Sheet?

    public init() {}

    public var page: LibraryPage? {
        if case .page(let page) = place { page } else { nil }
    }

    public var forward: Forward? {
        if case .grid(let forward) = place { forward } else { nil }
    }

    public var forwardPage: LibraryPage? {
        forward.map { ahead in
            ahead.document.map { .document(ahead.id, $0) } ?? .lazy(ahead.id, ahead.entry)
        }
    }

    public var canShowLoadedPage: Bool {
        canReplacePage && page == nil
    }

    public var canReplacePage: Bool {
        !Task.isCancelled && sheet == nil
    }

    public func isShowing(capture id: Item.ID) -> Bool {
        if case .capture(let session) = sheet { session.entry.id == id } else { page?.document?.entry.id == id }
    }

    public mutating func load(_ work: @escaping @MainActor () async -> Void) {
        stopLoading()
        loading = Task { await work() }
    }

    public mutating func stopLoading() {
        loading?.cancel()
        loading = nil
    }

    public mutating func show(_ page: LibraryPage) {
        stopLoading()
        place = .page(page)
    }

    public func canShow(_ capture: CaptureSession, from origin: CaptureOrigin, isBeside: Bool) -> Bool {
        let isStillThere = switch origin {
        case .grid: page == nil
        case .page: page?.entry?.id == capture.entry.id
        case .beside: isBeside
        }
        return canReplacePage && isStillThere
    }

    public mutating func showLoaded(_ capture: CaptureSession, from origin: CaptureOrigin, isBeside: Bool) {
        guard canShow(capture, from: origin, isBeside: isBeside) else { return }
        sheet = .capture(capture)
    }

    public mutating func showSettings() {
        stopLoading()
        sheet = .settings
    }

    public mutating func closeSheet() {
        stopLoading()
        sheet = nil
    }

    public mutating func close(keepsForward: Bool = false) {
        guard let page else { return }
        stopLoading()
        place = .grid(forward: nil)
        if keepsForward, let entry = page.entry {
            setForward(entry, document: page.document)
        }
    }

    public mutating func setForward(_ entry: LibraryEntry, document: CaptureSession? = nil) {
        if page == nil {
            place = .grid(forward: Forward(id: UUID(), entry: entry, document: document))
        }
    }

    public mutating func clearForward() {
        if forward != nil {
            place = .grid(forward: nil)
        }
    }

    public mutating func clearForward(to ids: Set<Item.ID>) {
        if let forward, ids.contains(forward.entry.id) {
            clearForward()
        }
    }

    public mutating func created(_ entry: LibraryEntry, on id: UUID) {
        if case .page(.new(id, let tag, let editor, _)) = place {
            place = .page(.new(id, initialTag: tag, editor: editor, created: entry))
        }
    }
}
