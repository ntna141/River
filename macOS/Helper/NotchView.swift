import AppKit
import Observation
import RiverCore
import RiverHelperKit
import RiverKit
import SwiftUI

struct NotchGeometry: Equatable {
    let screenFrame: CGRect
    let notchWidth: CGFloat
    let notchHeight: CGFloat

    private static let sheetWidth: CGFloat = 504

    var sheetTop: CGFloat { notchHeight + Toolbar.gap }
    var expandedWidth: CGFloat { min(Self.sheetWidth, screenFrame.width - 80) }
    var panelWidth: CGFloat { expandedWidth + 120 }
    var panelHeight: CGFloat { 600 }

    var panelRect: NSRect {
        NSRect(
            x: (screenFrame.midX - panelWidth / 2).rounded(),
            y: (screenFrame.maxY - panelHeight).rounded(),
            width: panelWidth.rounded(),
            height: panelHeight.rounded()
        )
    }

    static func forScreen(_ screen: NSScreen) -> NotchGeometry {
        let frame = screen.frame
        let safeTop = screen.safeAreaInsets.top
        if safeTop > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let width = max(frame.width - left.width - right.width, 160)
            return NotchGeometry(screenFrame: frame, notchWidth: width, notchHeight: safeTop)
        }
        let menuBar = max(frame.maxY - screen.visibleFrame.maxY, 24)
        return NotchGeometry(screenFrame: frame, notchWidth: 180, notchHeight: menuBar)
    }
}

@MainActor @Observable
final class NotchNoteSession {
    let id = UUID()
    let isNew: Bool
    let openedDirectly: Bool
    let draft: NotchDraft
    let controller = MarkdownEditor.Controller()
    let preparedWebView: EditorWebView?
    var isEditorShown: Bool
    var tags: [String]
    var isAddingTag = false
    var place: MarkdownEditor.Controller.Place?

    init(bridge: NotchBridge, openedDirectly: Bool, prepared: EditorWebView? = nil) {
        isNew = true
        self.openedDirectly = openedDirectly
        draft = NotchDraft(bridge: bridge)
        preparedWebView = prepared
        isEditorShown = prepared != nil
        tags = []
    }

    init(
        bridge: NotchBridge, entry: LibraryEntry, draft: NotchDraft? = nil,
        openedDirectly: Bool = false, prepared: EditorWebView? = nil
    ) {
        isNew = false
        self.openedDirectly = openedDirectly
        self.draft = draft ?? NotchDraft(bridge: bridge, entry: entry)
        preparedWebView = prepared
        isEditorShown = prepared != nil
        tags = entry.topics
    }
}

@MainActor @Observable
final class NotchScreenshotSession {
    let id = UUID()
    let entry: LibraryEntry
    let draft: NotchDraft
    var image: CGImage?
    var isImageLoaded = false
    var showsText = false
    var tags: [String]
    var isAddingTag = false

    var capturedText: String {
        draft.capturedText
    }

    var isLoaded: Bool {
        isImageLoaded && draft.isLoaded
    }

    init(bridge: NotchBridge, entry: LibraryEntry) {
        self.entry = entry
        draft = NotchDraft(bridge: bridge, entry: entry)
        tags = entry.topics
    }
}

enum NotchMode {
    case search
    case note(NotchNoteSession)
    case screenshot(NotchScreenshotSession)

    var isSearch: Bool {
        if case .search = self { true } else { false }
    }

    var isNewNote: Bool {
        if case .note(let session) = self { session.isNew } else { false }
    }

    var isNote: Bool {
        if case .note = self { true } else { false }
    }

    var isScreenshot: Bool {
        if case .screenshot = self { true } else { false }
    }

    var kind: Int {
        switch self {
        case .search: 0
        case .note: 1
        case .screenshot: 2
        }
    }
}

@MainActor @Observable
final class NotchState {
    var geometry: NotchGeometry
    var isExpanded = false
    var mode: NotchMode = .search
    var returnEntry: LibraryEntry?
    var searchFocusToken = 0
    let toast = Toast()
    let stage = EditorStage()

    init(geometry: NotchGeometry) {
        self.geometry = geometry
    }
}

struct NotchRootView: View {
    let bridge: NotchBridge
    let state: NotchState
    let onStartNewNote: () -> Void
    let onOpenEntry: (LibraryEntry) -> Void
    let onBackToSearch: () -> Void
    let onOpenInRiver: () -> Void
    let onDismiss: () -> Void

    @State private var isDragging = false

    private enum Height {
        static let sheet: CGFloat = 426
        static let bar: CGFloat = 38
        static let editor = sheet - bar
        static let shelfTop: CGFloat = 12
        static let firstHeader: CGFloat = 24
        static let header: CGFloat = 22
        static let shelfBottom: CGFloat = 8
    }

    private struct Shelf {
        let title: String
        let entries: [LibraryEntry]
        var count = 0
        var isLoading = false
        var allowsPinDrag = false
        var openMore: (() -> Void)?
    }

    private static let shelfLimit = 10
    private let rowMetrics = LibraryGrid.Presentation.notchRow

    private var surfaceColor: Color {
        state.mode.isNote ? Palette.page : Palette.window
    }

    private var isAddingTag: Bool {
        switch state.mode {
        case .search: false
        case .note(let session): session.isAddingTag
        case .screenshot(let session): session.isAddingTag
        }
    }

    private var sheetWidth: CGFloat {
        state.isExpanded ? state.geometry.expandedWidth : state.geometry.notchWidth
    }

    private var sheetHeight: CGFloat {
        state.isExpanded ? Height.sheet : state.geometry.notchHeight
    }

    var body: some View {
        ZStack(alignment: .top) {
            StageHost(stage: state.stage)
                .frame(width: state.geometry.expandedWidth, height: Height.editor)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .opacity(0)

            Color.clear
                .contentShape(.rect)
                .onTapGesture(perform: onDismiss)

            VStack(spacing: Toolbar.gap) {
                sheet
                if state.isExpanded {
                    floatingBottomBar
                        .frame(maxWidth: state.geometry.expandedWidth)
                    .transition(.opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.96, anchor: .top)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            .contentShape(.rect)
            .onTapGesture {}
            .padding(.top, state.isExpanded ? state.geometry.sheetTop : 0)
        }
        .frame(width: state.geometry.panelWidth, height: state.geometry.panelHeight, alignment: .top)
        .background(EscapeKey(isEnabled: state.isExpanded && !isDragging && !isAddingTag, action: handleEscape))
        .background(SwipeBack(isEnabled: state.isExpanded && !isDragging && canNavigateBack, action: navigateBack))
        .background {
            Button("Back", action: navigateBack)
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!state.isExpanded || !canNavigateBack)
                .opacity(0)
                .accessibilityHidden(true)
            Button("New Note", action: onStartNewNote)
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!state.isExpanded || !state.mode.isSearch)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Focus Search") {
                if !state.mode.isSearch {
                    onBackToSearch()
                }
                focusSearch()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(!state.isExpanded)
            .opacity(0)
            .accessibilityHidden(true)
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.76), value: state.isExpanded)
        .onChange(of: bridge.query) {
            if !bridge.isSearchActive {
                state.returnEntry = nil
            }
        }
    }

    private var sheet: some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(.rect)
                .onTapGesture {}

            if state.isExpanded {
                VStack(spacing: 0) {
                    header
                    content
                }
                .frame(width: state.geometry.expandedWidth, height: Height.sheet, alignment: .top)
                .transition(.opacity)
            }
        }
        .frame(width: sheetWidth, height: sheetHeight, alignment: .top)
        .clipShape(Toolbar.shape)
        .surface(Toolbar.shape, fill: surfaceColor, radius: 12, y: 5)
        .opacity(state.isExpanded ? 1 : 0)
    }

    @ViewBuilder private var header: some View {
        switch state.mode {
        case .search:
            EmptyView()
        case .note(let session):
            header(
                entry: session.draft.entry.flatMap { $0.app != nil || !session.isNew ? $0 : nil },
                tags: session.tags, isAddingTag: Bindable(session).isAddingTag, inset: 20,
                origin: {
                    await session.draft.flush()
                    return session.draft.entry
                },
                add: { tag in
                    guard !session.tags.contains(tag) else { return }
                    session.tags.insert(tag, at: 0)
                    if let id = session.draft.itemID {
                        bridge.toggleTag(id, tag: tag, add: true)
                    } else {
                        session.draft.pendingTags.append(tag)
                    }
                },
                remove: { tag in
                    session.tags.removeAll { $0 == tag }
                    if let id = session.draft.itemID {
                        bridge.toggleTag(id, tag: tag, add: false)
                    } else {
                        session.draft.pendingTags.removeAll { $0 == tag }
                    }
                }
            )
            .opacity(session.draft.isGone ? 0 : 1)
            .allowsHitTesting(!session.draft.isGone)
        case .screenshot(let session):
            header(
                entry: session.entry, tags: session.tags, isAddingTag: Bindable(session).isAddingTag, inset: 24,
                origin: {
                    await session.draft.flush()
                    return session.entry
                },
                add: { tag in
                    guard !session.tags.contains(tag) else { return }
                    session.tags.insert(tag, at: 0)
                    bridge.toggleTag(session.entry.id, tag: tag, add: true)
                },
                remove: { tag in
                    session.tags.removeAll { $0 == tag }
                    bridge.toggleTag(session.entry.id, tag: tag, add: false)
                }
            )
        }
    }

    private func header(
        entry: LibraryEntry?, tags: [String], isAddingTag: Binding<Bool>, inset: CGFloat,
        origin: @escaping () async -> LibraryEntry?,
        add: @escaping (String) -> Void, remove: @escaping (String) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            BackChip(help: "Back to search (esc)", action: onBackToSearch)
            if let entry {
                EntryTrail(entry: entry, showsLink: false)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.gray)
                    .lineLimit(1)
                    .fixedSize()
            }
            TagList(
                names: tags, picked: nil, isAdding: isAddingTag, isInline: true,
                pick: { tag in
                    Task {
                        state.returnEntry = await origin()
                        bridge.query = tag
                        onBackToSearch()
                    }
                },
                add: add, remove: remove
            )
        }
        .padding(EdgeInsets(top: 10, leading: inset, bottom: 0, trailing: inset))
        .frame(height: Height.bar)
    }

    @ViewBuilder private var content: some View {
        switch state.mode {
        case .search:
            searchContent
        case .note(let session):
            NotchNoteContent(bridge: bridge, session: session)
                .id(session.id)
        case .screenshot(let session):
            NotchScreenshotContent(bridge: bridge, session: session)
                .id(session.id)
        }
    }

    private var shelves: (first: Shelf, second: Shelf) {
        if bridge.isSearchActive {
            return (
                Shelf(title: "Matches", entries: bridge.matches, count: bridge.matches.count, openMore: openSearchInRiver),
                Shelf(
                    title: "Similar", entries: bridge.similar, count: bridge.similar.count,
                    isLoading: bridge.isSearchingMeaning, openMore: openSearchInRiver
                )
            )
        }
        let pinned = bridge.matches.filter(\.isPinned)
        let recent = bridge.matches.filter { !$0.isPinned }
        if pinned.isEmpty {
            return (
                Shelf(title: "Recent", entries: Array(recent.prefix(Self.shelfLimit))),
                Shelf(title: "Earlier", entries: Array(recent.dropFirst(Self.shelfLimit)), openMore: onOpenInRiver)
            )
        }
        return (
            Shelf(title: "Pinned", entries: pinned, allowsPinDrag: true, openMore: onOpenInRiver),
            Shelf(title: "Recent", entries: recent, openMore: onOpenInRiver)
        )
    }

    @ViewBuilder private var searchContent: some View {
        if bridge.isLoaded && bridge.matches.isEmpty && !bridge.isSearchActive {
            Text("No items in your library yet")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.gray)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let shelves = shelves
            VStack(spacing: 0) {
                shelfHeader(shelves.first, showsBack: bridge.isSearchActive)
                    .frame(height: Height.firstHeader)
                shelfRow(shelves.first, showsNoMatches: bridge.isSearchActive)
                shelfHeader(shelves.second, showsBack: false)
                    .frame(height: Height.header)
                shelfRow(shelves.second, showsNoMatches: false)
            }
            .padding(.top, Height.shelfTop)
            .padding(.bottom, Height.shelfBottom)
        }
    }

    private func shelfHeader(_ shelf: Shelf, showsBack: Bool) -> some View {
        HStack(spacing: 8) {
            if showsBack {
                BackChip(help: "Back (esc)", action: goBack)
            }
            SectionTitle(shelf.title, count: shelf.count, isLoading: shelf.isLoading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, rowMetrics.edgeInset)
    }

    @ViewBuilder private func shelfRow(_ shelf: Shelf, showsNoMatches: Bool) -> some View {
        if !shelf.entries.isEmpty {
            row(shelf)
                .frame(height: rowMetrics.height)
        } else if showsNoMatches {
            NoMatchesNotice(query: bridge.query.trimmingCharacters(in: .whitespaces))
                .padding(.horizontal, rowMetrics.edgeInset)
                .frame(height: rowMetrics.height)
                .clipped()
        } else {
            Color.clear
                .frame(height: rowMetrics.height)
        }
    }

    private func row(_ shelf: Shelf) -> some View {
        LibraryGrid(
            presentation: .row(rowMetrics),
            entries: Array(shelf.entries.prefix(Self.shelfLimit)),
            fetchImage: { [weak bridge] file, maxSide in
                await bridge?.fetchThumbnail(file: file, maxSide: maxSide)
            },
            query: bridge.query,
            userTags: bridge.userTags,
            allowsSelection: false,
            allowsPinDrag: shelf.allowsPinDrag,
            open: { entry in
                state.returnEntry = nil
                onOpenEntry(entry)
            },
            pick: { tag in
                bridge.query = tag
            },
            pin: { entry in
                bridge.togglePin(entry.id)
                state.toast.show(entry.isPinned ? "Unpinned" : "Pinned", symbol: entry.isPinned ? "pin.slash" : "pin")
            },
            move: { entry, previous, next in
                bridge.movePin(entry, after: previous, before: next)
            },
            dragging: { active in
                isDragging = active
                if active {
                    bridge.holdUpdates()
                } else {
                    bridge.releaseUpdates()
                }
            },
            delete: { entry in
                bridge.deleteItem(entry.id)
                state.toast.show("Deleted", symbol: "trash")
            },
            toggleTag: { ids, tag, add in
                for id in ids {
                    bridge.toggleTag(id, tag: tag, add: add)
                }
                state.toast.show(add ? "Tagged #\(tag)" : "Removed #\(tag)", symbol: "number")
            },
            copyText: { entry in
                bridge.copyText(entry.id)
                state.toast.show("Text copied")
            },
            copyImage: { entry in
                if let file = entry.picture?.file {
                    bridge.copyImage(file)
                    state.toast.show("Image copied")
                }
            },
            copyLink: { entry in
                if let link = entry.link {
                    Clipboard.copy(link.absoluteString)
                    state.toast.show("Link copied")
                }
            },
            moreTitle: shelf.entries.count > Self.shelfLimit && shelf.openMore != nil ? "More in River" : nil,
            openMore: shelf.openMore ?? {}
        )
    }

    private func openSearchInRiver() {
        bridge.openSearchInApp()
        onDismiss()
    }

    private var canNavigateBack: Bool {
        switch state.mode {
        case .search: bridge.isSearchActive
        case .note, .screenshot: true
        }
    }

    private func navigateBack() {
        switch state.mode {
        case .search:
            if bridge.isSearchActive {
                goBack()
            }
        case .note, .screenshot:
            onBackToSearch()
        }
    }

    private func goBack() {
        let entry = state.returnEntry
        state.returnEntry = nil
        bridge.query = ""
        if let entry {
            onOpenEntry(entry)
        } else {
            focusSearch()
        }
    }

    private var floatingBottomBar: some View {
        HStack(spacing: Toolbar.gap) {
            MorphingBar(state.mode.kind) {
                mainTools
            }
            if !state.mode.isScreenshot {
                MorphingBar(state.mode.kind) {
                    sideTool
                }
                .transition(.bar(from: .top))
            }
            openButton
        }
        .confirming(state.toast)
        .animation(.bar, value: state.mode.kind)
    }

    @ViewBuilder private var mainTools: some View {
        switch state.mode {
        case .search:
            SearchGroup(focus: focusSearch) {
                NotchSearchField(
                    text: Bindable(bridge).query,
                    placeholder: "Search",
                    focusToken: state.searchFocusToken,
                    onEscape: handleEscape
                )
            } status: {
                SearchStatus(
                    readiness: searchReadiness, count: bridge.isSearchActive ? bridge.matches.count + bridge.similar.count : nil,
                    retry: bridge.retryModel
                )
            }
        case .note(let session):
            FormattingToolbar(controller: session.controller)
        case .screenshot(let session):
            HStack(spacing: Toolbar.itemSpacing) {
                if !session.capturedText.isEmpty {
                    ToolButton(
                        symbol: session.showsText ? "photo" : "text.alignleft",
                        help: session.showsText ? "Show screenshot" : "Show captured text",
                        isActive: session.showsText
                    ) {
                        session.showsText.toggle()
                    }
                    BarDivider()
                }
                if let file = session.entry.picture?.file {
                    ToolButton(symbol: "photo", help: "Copy image") {
                        bridge.copyImage(file)
                        state.toast.show("Image copied")
                    }
                }
                if !session.capturedText.isEmpty {
                    ToolButton(symbol: "square.on.square", help: "Copy text") {
                        Clipboard.copy(session.capturedText)
                        state.toast.show("Text copied")
                    }
                }
            }
            .toolbarGroup()
        }
    }

    @ViewBuilder private var sideTool: some View {
        switch state.mode {
        case .search:
            ToolButton(symbol: "square.and.pencil", help: "New note") {
                onStartNewNote()
            }
            .toolbarGroup()
        case .note(let session):
            ToolButton(symbol: "square.on.square", help: "Copy text") {
                Clipboard.copy(session.draft.text)
                state.toast.show("Text copied")
            }
            .toolbarGroup()
        case .screenshot:
            EmptyView()
        }
    }

    private var openButton: some View {
        OpenInRiverButton(icon: bridge.riverAppIcon, action: onOpenInRiver)
            .toolbarGroup()
    }

    private var searchReadiness: SearchReadiness {
        switch bridge.modelStatus {
        case .ready: .ready
        case .preparing: .preparing
        case .downloading(let fraction): .downloading(fraction)
        case .failed: .failed
        }
    }

    private func focusSearch() {
        state.searchFocusToken += 1
    }

    private func handleEscape() {
        switch state.mode {
        case .search:
            if !bridge.query.isEmpty {
                goBack()
            } else {
                onDismiss()
            }
        case .note(let session):
            if session.openedDirectly {
                onDismiss()
            } else {
                onBackToSearch()
            }
        case .screenshot:
            onBackToSearch()
        }
    }
}

private struct BackChip: View {
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Hovering { isHovered, _ in
                BackArrow()
                    .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    .frame(width: 17, height: 8)
                    .foregroundStyle(isHovered ? Palette.ink : Palette.body)
                    .padding(.horizontal, 9)
                    .frame(height: TagPill.height)
                    .background(isHovered ? Palette.hover : Palette.chip, in: TagPill.shape)
                    .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel("Back")
    }
}

private struct BackArrow: Shape {
    func path(in rect: CGRect) -> Path {
        let head = rect.height / 2
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.move(to: CGPoint(x: rect.minX + head, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.minX + head, y: rect.maxY))
        return path
    }
}

private struct SwipeBack: NSViewRepresentable {
    let isEnabled: Bool
    let action: () -> Void

    @MainActor
    final class Coordinator {
        var isEnabled = false
        var action: () -> Void = {}
        weak var view: NSView?
        private var monitor: Any?
        private var travel: CGFloat = 0
        private var drift: CGFloat = 0
        private var isTracking = false

        func start() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.handle(event)
                }
                return event
            }
        }

        func stop() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }

        private func handle(_ event: NSEvent) {
            guard isEnabled, let window = view?.window, event.window === window, event.momentumPhase.isEmpty else { return }
            if event.phase.contains(.began) {
                travel = 0
                drift = 0
                isTracking = !isOverScrolledRow(event, in: window)
            } else if event.phase.contains(.changed), isTracking {
                travel += event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
                drift += abs(event.scrollingDeltaY)
                if drift > 24, drift > abs(travel) {
                    isTracking = false
                } else if travel > 70 {
                    isTracking = false
                    action()
                }
            } else if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                isTracking = false
            }
        }

        private func isOverScrolledRow(_ event: NSEvent, in window: NSWindow) -> Bool {
            guard let content = window.contentView else { return false }
            let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
            var node = content.hitTest(point)
            while let current = node {
                if let scroll = current as? NSScrollView,
                   (scroll.documentView?.frame.width ?? 0) > scroll.contentSize.width + 1 {
                    return scroll.contentView.bounds.minX > 0.5
                }
                node = current.superview
            }
            return false
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.start()
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.action = action
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }
}

struct NotchNoteContent: View {
    static let bottomInset: CGFloat = 60

    let bridge: NotchBridge
    let session: NotchNoteSession

    var body: some View {
        ZStack(alignment: .top) {
            if session.draft.isGone {
                ContentUnavailableView("This note is gone", systemImage: "trash")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MarkdownEditor(
                    text: Bindable(session.draft).body,
                    title: Bindable(session.draft).title,
                    isLoaded: session.draft.isLoaded,
                    arePicturesLoaded: session.draft.isLoaded,
                    pictures: session.draft.pictures,
                    bottomInset: Self.bottomInset,
                    library: nil,
                    loadThumbnail: { [weak bridge] file, maxSide in
                        guard let data = await bridge?.fetchThumbnailData(file: file, maxSide: maxSide) else { return nil }
                        return (data, "image/png")
                    },
                    controller: session.controller,
                    prepared: session.preparedWebView
                ) {
                    session.isEditorShown = true
                    focusEditor()
                }
                if !session.isEditorShown {
                    Palette.page
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if session.preparedWebView != nil, !session.isNew {
                Task { @MainActor in
                    focusEditor()
                }
            }
        }
        .task {
            if !session.isNew {
                await session.draft.loadExisting()
            }
        }
    }

    private func focusEditor() {
        if session.isNew {
            session.controller.focusTitle()
        } else if let place = session.place {
            session.controller.focus(at: place)
        } else if session.openedDirectly {
            session.controller.focusEnd()
        }
    }
}

private struct NotchScreenshotContent: View {
    let bridge: NotchBridge
    let session: NotchScreenshotSession

    private static let stageHeight: CGFloat = 332

    var body: some View {
        Group {
            if !session.isLoaded {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if session.showsText && !session.capturedText.isEmpty {
                ScrollView {
                    Text(session.capturedText)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 26)
                        .padding(.vertical, 16)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        stage
                        if !session.draft.isGone {
                            notes
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.automatic)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            guard !session.isLoaded else { return }
            async let draftTask: Void = session.draft.loadExisting()
            let image: CGImage? = if let picture = session.entry.picture {
                await bridge.fetchThumbnail(file: picture.file, maxSide: 1600)
            } else {
                nil
            }
            await draftTask
            session.image = image
            session.isImageLoaded = true
        }
    }

    @ViewBuilder private var stage: some View {
        if let image = session.image {
            let isLong = PreparedScreenshot.isLong(session.entry.picture?.aspect ?? 1.5)
            if isLong {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.edge))
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.top, 14)
                    .padding(.bottom, 18)
            } else {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.edge))
                    .padding(.horizontal, 24)
                    .padding(.top, 14)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, minHeight: Self.stageHeight, maxHeight: Self.stageHeight)
            }
        } else {
            ContentUnavailableView("Picture unavailable", systemImage: "photo")
                .frame(maxWidth: .infinity)
                .frame(height: 220)
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle()
                .fill(Palette.line)
                .frame(height: 1)
                .padding(.bottom, 8)
            Text("Notes")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.gray)
            NotchNoteEditor(text: Bindable(session.draft).body, placeholder: "Add a note")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 22)
    }
}

private struct NotchNoteEditor: NSViewRepresentable {
    private static let minHeight: CGFloat = 160

    @Binding var text: String
    let placeholder: String

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var isUpdating = false

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdating, let view = notification.object as? NoteTextView else { return }
            let current = view.string
            if text.wrappedValue != current {
                text.wrappedValue = current
            }
            view.updatePlaceholderVisibility()
            view.invalidateIntrinsicContentSize()
        }
    }

    final class NoteTextView: NSTextView {
        private let placeholderField = NSTextField(labelWithString: "")

        init(placeholder: String) {
            let storage = NSTextStorage()
            let layout = NSLayoutManager()
            storage.addLayoutManager(layout)
            let container = NSTextContainer(size: NSSize(width: 200, height: CGFloat.greatestFiniteMagnitude))
            container.widthTracksTextView = true
            container.heightTracksTextView = false
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            super.init(frame: .zero, textContainer: container)

            isEditable = true
            isSelectable = true
            isRichText = false
            importsGraphics = false
            drawsBackground = false
            isVerticallyResizable = false
            isHorizontallyResizable = false
            allowsUndo = true
            isAutomaticSpellingCorrectionEnabled = true
            isAutomaticQuoteSubstitutionEnabled = false
            isAutomaticDashSubstitutionEnabled = false
            textContainerInset = .zero

            placeholderField.stringValue = placeholder
            placeholderField.font = .systemFont(ofSize: 14)
            placeholderField.isBezeled = false
            placeholderField.isBordered = false
            placeholderField.drawsBackground = false
            placeholderField.isEditable = false
            placeholderField.isSelectable = false
            placeholderField.translatesAutoresizingMaskIntoConstraints = false
            addSubview(placeholderField)
            NSLayoutConstraint.activate([
                placeholderField.leadingAnchor.constraint(equalTo: leadingAnchor),
                placeholderField.topAnchor.constraint(equalTo: topAnchor),
            ])

            applyAppearance()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyAppearance()
        }

        func applyAppearance() {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 5
            defaultParagraphStyle = paragraph
            font = .systemFont(ofSize: 14)
            effectiveAppearance.performAsCurrentDrawingAppearance {
                textColor = Palette.bodyColor
                insertionPointColor = Palette.inkColor
                placeholderField.textColor = Palette.grayColor.withAlphaComponent(0.6)
                typingAttributes = [
                    .font: NSFont.systemFont(ofSize: 14),
                    .foregroundColor: Palette.bodyColor,
                    .paragraphStyle: paragraph,
                ]
                if let storage = textStorage, storage.length > 0 {
                    storage.addAttributes(typingAttributes, range: NSRange(location: 0, length: storage.length))
                }
            }
        }

        func updatePlaceholderVisibility() {
            placeholderField.isHidden = !string.isEmpty
        }

        func measuredHeight(for width: CGFloat) -> CGFloat {
            guard let container = textContainer, let layout = layoutManager else {
                return NotchNoteEditor.minHeight
            }
            if abs(container.containerSize.width - width) > 0.5 {
                container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
            }
            layout.ensureLayout(for: container)
            let used = layout.usedRect(for: container).height
            return ceil(used) + 12
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NoteTextView {
        let view = NoteTextView(placeholder: placeholder)
        view.delegate = context.coordinator
        view.string = text
        view.applyAppearance()
        view.updatePlaceholderVisibility()
        return view
    }

    func updateNSView(_ view: NoteTextView, context: Context) {
        context.coordinator.text = $text
        if view.string != text {
            context.coordinator.isUpdating = true
            view.string = text
            view.applyAppearance()
            view.updatePlaceholderVisibility()
            context.coordinator.isUpdating = false
            view.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NoteTextView, context: Context) -> CGSize? {
        let width = proposal.width ?? nsView.bounds.width
        guard width > 0 else { return CGSize(width: 200, height: Self.minHeight) }
        return CGSize(width: width, height: max(Self.minHeight, nsView.measuredHeight(for: width)))
    }
}

private struct OpenInRiverButton: View {
    let icon: NSImage?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 22, height: 22)
            } else {
                Image(systemName: "arrow.up.right")
            }
        }
        .buttonStyle(.icon(isFilled: false, size: Toolbar.buttonSize, font: Toolbar.symbol, corner: Toolbar.buttonCorner))
        .help("Open in River")
        .accessibilityLabel("Open in River")
    }
}

private struct NotchSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusToken: Int
    let onEscape: () -> Void

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var onEscape: () -> Void
        var lastFocusToken = -1

        init(text: Binding<String>, onEscape: @escaping () -> Void) {
            self.text = text
            self.onEscape = onEscape
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                onEscape()
                return true
            }
            return false
        }
    }

    final class ContainerView: NSView {
        let field = NSTextField()
        private let placeholderText: String

        init(placeholder: String) {
            placeholderText = placeholder
            super.init(frame: .zero)
            field.isBezeled = false
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            field.font = .systemFont(ofSize: 14)
            field.translatesAutoresizingMaskIntoConstraints = false
            field.setAccessibilityLabel(placeholder)
            addSubview(field)
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: leadingAnchor),
                field.trailingAnchor.constraint(equalTo: trailingAnchor),
                field.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            applyAppearance()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyAppearance()
            if window != nil {
                Task { @MainActor [weak self] in
                    self?.focus()
                }
            }
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            applyAppearance()
        }

        func focus() {
            guard let window, window.canBecomeKey else { return }
            if !window.isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
            if window.firstResponder !== field.currentEditor() {
                window.makeFirstResponder(field)
            }
            if let editor = field.currentEditor() as? NSTextView {
                let end = (field.stringValue as NSString).length
                editor.selectedRange = NSRange(location: end, length: 0)
            }
        }

        private func applyAppearance() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                field.textColor = Palette.inkColor
                field.placeholderAttributedString = NSAttributedString(
                    string: placeholderText,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 14),
                        .foregroundColor: Palette.grayColor,
                    ]
                )
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onEscape: onEscape)
    }

    func makeNSView(context: Context) -> ContainerView {
        let view = ContainerView(placeholder: placeholder)
        view.field.delegate = context.coordinator
        view.field.stringValue = text
        context.coordinator.lastFocusToken = focusToken
        return view
    }

    func updateNSView(_ view: ContainerView, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onEscape = onEscape
        if view.field.stringValue != text {
            view.field.stringValue = text
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            Task { @MainActor in
                view.focus()
            }
        }
    }
}
