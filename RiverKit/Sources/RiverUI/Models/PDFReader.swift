#if os(macOS)
import AppKit
import Observation
import PDFKit
import RiverDesign

@MainActor @Observable
public final class PDFReader {
    public struct Chapter: Identifiable, Equatable {
        public let id: Int
        public let title: String
        public let depth: Int
        public let page: Int
    }

    private static let zooms: ClosedRange<CGFloat> = 0.5...5
    private static let zoomStep: CGFloat = 1.2
    private static let deepestChapter = 3

    public let pageCount: Int
    public let chapters: [Chapter]
    public private(set) var page = 0
    public private(set) var isScrolling = false
    public private(set) var isSearching = false
    public private(set) var matchCount = 0
    public private(set) var match: Int?
    @ObservationIgnored let view: ReaderPDFView
    @ObservationIgnored private let document: PDFDocument
    @ObservationIgnored private let moved: (ReadingPlace) -> Void
    @ObservationIgnored private var matches: [PDFSelection] = []
    @ObservationIgnored private var searchStart = 0
    @ObservationIgnored private var searching: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var isClosed = false

    public init?(file: OpenedFile, place: ReadingPlace?, match: FileMatch?, moved: @escaping (ReadingPlace) -> Void) {
        guard file.isPDF, let document = PDFDocument(url: file.url) else { return nil }
        self.document = document
        self.moved = moved
        pageCount = document.pageCount
        chapters = Self.chapters(of: document)
        view = ReaderPDFView(document: document)
        view.start(at: match.map { ReadingPlace(page: $0.page) } ?? place, showing: match)
        page = view.place?.page ?? min(match?.page ?? place?.page ?? 0, max(document.pageCount - 1, 0))
        observe()
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        saving?.cancel()
        searching?.cancel()
        document.cancelFindString()
        savePlace()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    public func focus() {
        view.window?.makeFirstResponder(view)
    }

    public func pointerMoved() {
        if isScrolling {
            isScrolling = false
        }
    }

    public func go(toPage page: Int) {
        view.go(to: ReadingPlace(page: min(max(page, 0), pageCount - 1)))
        placeChanged()
    }

    public func zoom(in isCloser: Bool) {
        let next = view.zoom * (isCloser ? Self.zoomStep : 1 / Self.zoomStep)
        view.setZoom(min(max(next, Self.zooms.lowerBound), Self.zooms.upperBound))
    }

    public func resetZoom() {
        view.setZoom(1)
    }

    public func find(_ text: String) {
        searching?.cancel()
        document.cancelFindString()
        clearMatches()
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearching = !text.isEmpty
        guard isSearching else { return }
        searchStart = page
        searching = Task {
            try? await Task.sleep(for: .milliseconds(200))
            while document.isFinding, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
            }
            guard !Task.isCancelled else { return }
            document.beginFindString(text, withOptions: [.caseInsensitive, .diacriticInsensitive])
        }
    }

    public func endFind() {
        find("")
        view.clearSelection()
    }

    public func step(_ change: Int) {
        guard let match, !matches.isEmpty else { return }
        show((match + change + matches.count) % matches.count)
    }

    private func clearMatches() {
        matches = []
        matchCount = 0
        match = nil
        view.highlightedSelections = nil
    }

    private func found(_ selection: PDFSelection) {
        guard isSearching else { return }
        selection.color = .systemYellow.withAlphaComponent(0.45)
        matches.append(selection)
        matchCount = matches.count
        if match == nil, let page = selection.pages.first, document.index(for: page) >= searchStart {
            show(matches.count - 1)
        }
    }

    private func finishedFinding() {
        guard isSearching, !document.isFinding else { return }
        isSearching = false
        if match == nil, !matches.isEmpty {
            show(0)
        }
        view.highlightedSelections = matches
    }

    private func show(_ index: Int) {
        match = index
        let selection = matches[index]
        view.highlightedSelections = isSearching ? [selection] : matches
        view.setCurrentSelection(selection, animate: true)
        guard let page = selection.pages.first else { return }
        view.go(to: selection.bounds(for: page).insetBy(dx: 0, dy: -96), on: page)
        placeChanged()
    }

    private func observe() {
        listen(.PDFViewPageChanged, from: view) { $0.placeChanged() }
        listen(.PDFViewScaleChanged, from: view) { $0.view.scaleChanged() }
        listen(.PDFDocumentDidEndFind, from: document) { $0.finishedFinding() }
        if let scroll = view.documentView?.enclosingScrollView {
            listen(NSScrollView.didLiveScrollNotification, from: scroll) { reader in
                if !reader.isScrolling {
                    reader.isScrolling = true
                }
                reader.placeChanged()
            }
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: .PDFDocumentDidFindMatch, object: document, queue: .main
        ) { [weak self] note in
            nonisolated(unsafe) let selection = note.userInfo?["PDFDocumentFoundSelection"] as? PDFSelection
            MainActor.assumeIsolated {
                if let selection {
                    self?.found(selection)
                }
            }
        })
    }

    private func listen(_ name: Notification.Name, from source: AnyObject, _ action: @escaping @MainActor (PDFReader) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: source, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self {
                    action(self)
                }
            }
        })
    }

    private func placeChanged() {
        if let current = view.currentPage {
            let shown = document.index(for: current)
            if shown != NSNotFound, shown != page {
                page = shown
            }
        }
        saving?.cancel()
        guard !isClosed else { return }
        saving = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled {
                savePlace()
            }
        }
    }

    private func savePlace() {
        if let place = view.place {
            moved(place)
        }
    }

    private static func chapters(of document: PDFDocument) -> [Chapter] {
        var chapters: [Chapter] = []
        func add(_ outline: PDFOutline, depth: Int) {
            for index in 0..<outline.numberOfChildren {
                guard let child = outline.child(at: index) else { continue }
                if let title = child.label, !title.isEmpty, let page = child.destination?.page {
                    let place = document.index(for: page)
                    if place != NSNotFound {
                        chapters.append(Chapter(id: chapters.count, title: title, depth: depth, page: place))
                    }
                }
                if depth + 1 < deepestChapter {
                    add(child, depth: depth + 1)
                }
            }
        }
        if let root = document.outlineRoot {
            add(root, depth: 0)
        }
        return chapters
    }
}

final class ReaderPDFView: PDFView {
    private static let column: CGFloat = 900
    private static let measured = 20

    private(set) var zoom: CGFloat = 1
    var margin: CGFloat = 0 {
        didSet {
            if margin != oldValue {
                fit(keeping: place)
            }
        }
    }
    private var isFitting = false
    private var pending: ReadingPlace?
    private var match: FileMatch?

    init(document: PDFDocument) {
        super.init(frame: .zero)
        displayMode = .singlePageContinuous
        autoScales = false
        pageBreakMargins = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
        backgroundColor = .clear
        self.document = document
        documentView?.enclosingScrollView?.drawsBackground = false
    }

    required init?(coder: NSCoder) {
        nil
    }

    private var hasSize: Bool {
        bounds.width > 0 && bounds.height > 0
    }

    var place: ReadingPlace? {
        if let pending { return pending }
        guard hasSize, let document, let page = page(for: NSPoint(x: bounds.midX, y: bounds.maxY - 1), nearest: true) else { return nil }
        let index = document.index(for: page)
        guard index != NSNotFound else { return nil }
        let box = page.bounds(for: displayBox)
        let shown = convert(box, from: page)
        guard shown.height > 0 else { return ReadingPlace(page: index) }
        return ReadingPlace(page: index, offset: min(max((shown.maxY - bounds.maxY) / shown.height, 0), 1))
    }

    func start(at place: ReadingPlace?, showing match: FileMatch?) {
        pending = place ?? ReadingPlace(page: 0)
        self.match = match
    }

    func go(to place: ReadingPlace) {
        guard hasSize else {
            pending = place
            return
        }
        guard let document, document.pageCount > 0, let page = document.page(at: min(place.page, document.pageCount - 1)),
              let scroll = documentView?.enclosingScrollView, let content = scroll.documentView else { return }
        layoutDocumentView()
        let shown = content.convert(convert(page.bounds(for: displayBox), from: page), from: self)
        let clip = scroll.contentView
        let top = content.isFlipped ? shown.minY + shown.height * place.offset : shown.maxY - shown.height * place.offset - clip.bounds.height
        let wanted = NSRect(origin: NSPoint(x: clip.bounds.minX, y: top), size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(wanted).origin)
        scroll.reflectScrolledClipView(clip)
    }

    func setZoom(_ next: CGFloat) {
        zoom = next
        fit(keeping: place)
    }

    func scaleChanged() {
        guard !isFitting, hasSize, fittedScale > 0 else { return }
        zoom = scaleFactor / fittedScale
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        let kept = place
        super.setFrameSize(newSize)
        layoutSubtreeIfNeeded()
        fit(keeping: kept)
        showMatch()
    }

    private var fittedScale: CGFloat {
        guard let document, let scroll = documentView?.enclosingScrollView else { return 0 }
        let sizes = (0..<min(document.pageCount, Self.measured)).compactMap { document.page(at: $0) }.map { page in
            let box = page.bounds(for: displayBox)
            return page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        }
        guard let widest = sizes.max(by: { $0.width < $1.width }), widest.width > 0 else { return 0 }
        let fitted = max(scroll.contentSize.width - margin * 2, 1) / widest.width
        return widest.width < widest.height ? min(fitted, Self.column / widest.width) : fitted
    }

    private func fit(keeping place: ReadingPlace?) {
        guard hasSize, fittedScale > 0 else { return }
        isFitting = true
        minScaleFactor = fittedScale * 0.5
        maxScaleFactor = fittedScale * 5
        scaleFactor = fittedScale * zoom
        isFitting = false
        pending = nil
        if let place {
            go(to: place)
        }
    }

    private func showMatch() {
        guard hasSize, let match, let page = document?.page(at: match.page) else { return }
        self.match = nil
        let found = SearchWords.ranges(of: match.query, in: page.string ?? "").compactMap(page.selection(for:))
        for selection in found {
            selection.color = .systemYellow.withAlphaComponent(0.45)
        }
        highlightedSelections = found
        if let first = found.first {
            go(to: first.bounds(for: page).insetBy(dx: 0, dy: -72), on: page)
        }
    }
}
#endif
