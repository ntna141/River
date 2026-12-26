import AppKit
import Observation
import RiverDesign
import RiverEditor
import RiverGrid
import RiverHelperLink
import RiverLibrary
import RiverUI
import SwiftUI

struct NotchGeometry: Equatable {
    let screenFrame: CGRect
    let notchWidth: CGFloat
    let notchHeight: CGFloat

    private static let sheetWidth: CGFloat = 560

    var sheetTop: CGFloat { notchHeight + Toolbar.gap }
    var expandedWidth: CGFloat { min(Self.sheetWidth, screenFrame.width - 80) }
    var panelWidth: CGFloat { expandedWidth + 240 }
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
    let note: OpenNote
    let isNew: Bool
    let openedDirectly: Bool
    let controller = MarkdownEditor.Controller(canPickImages: false)
    let preparedEditor: PreparedEditor?
    var isEditorShown: Bool
    var isAddingTag = false
    var place: MarkdownEditor.Controller.Place?
    var isFindOpen = false

    func closeFind() {
        withAnimation(.bar) { isFindOpen = false }
        controller.endFind()
    }

    init(note: OpenNote, isNew: Bool, openedDirectly: Bool, prepared: PreparedEditor?, toast: Toast) {
        self.note = note
        self.isNew = isNew
        self.openedDirectly = openedDirectly
        preparedEditor = prepared
        isEditorShown = prepared != nil
        note.tags.reportFailures(to: toast)
    }
}

enum NotchMode: NotchContent {
    case search
    case note(NotchNoteSession)
    case capture(CaptureSession)

    var isSearch: Bool {
        if case .search = self { true } else { false }
    }

    var isNewNote: Bool {
        if case .note(let session) = self { session.isNew } else { false }
    }

    var isNote: Bool {
        if case .note = self { true } else { false }
    }

    var isCapture: Bool {
        if case .capture = self { true } else { false }
    }

    @MainActor var note: OpenNote? {
        switch self {
        case .search: nil
        case .note(let session): session.note
        case .capture(let session): session.note
        }
    }

    var kind: Int {
        switch self {
        case .search: 0
        case .note: 1
        case .capture: 2
        }
    }
}

@MainActor @Observable
final class NotchState {
    var geometry: NotchGeometry
    var window = NotchWindowState<NotchMode>()
    var searchFocusToken = 0
    let toast = Toast()
    let stage = EditorStage()

    init(geometry: NotchGeometry) {
        self.geometry = geometry
    }

    var isExpanded: Bool {
        window.isExpanded
    }

    var mode: NotchMode {
        window.content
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
    @State private var isTaggingCard = false
    @State private var isAdding = false
    @State private var tagTarget: TagTarget?

    private enum Shelves {
        case first, second
    }

    private struct TagTarget {
        let entry: LibraryEntry
        let shelf: Shelves
        let card: CGRect
        var tags: [String]
    }

    private enum Height {
        static let sheet: CGFloat = 426
        static let bar: CGFloat = 38
        static let editor = sheet - bar
        static let shelfTop: CGFloat = 12
        static let firstHeader: CGFloat = 24
        static let header: CGFloat = 22
        static let untitled: CGFloat = 10
        static let shelfBottom: CGFloat = 8
    }

    private enum Corner {
        static let top: CGFloat = 10
        static let height = Height.bar - top
        static let inset: CGFloat = 22
        static let room = inset + OpenInRiverButton.size + 8
    }

    private struct Shelf {
        var title: String?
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
        case .search: isTaggingCard
        case .note(let session): session.isAddingTag
        case .capture(let session): session.isAddingTag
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
                .onTapGesture {
                    if isAdding {
                        isAdding = false
                    } else {
                        onDismiss()
                    }
                }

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
        .overlay {
            if isAddingTag {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture(perform: closeTagPicker)
            }
        }
        .background(EscapeKey(isEnabled: state.isExpanded && !isDragging && !isAddingTag && !isBlockMenuOpen, action: handleEscape))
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
            Button("Import File", action: importFiles)
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(!state.isExpanded || !state.mode.isSearch)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Find", action: find)
                .keyboardShortcut("f", modifiers: .command)
                .disabled(!state.isExpanded)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.76), value: state.isExpanded)
        .onChange(of: state.isExpanded) { _, isExpanded in
            if !isExpanded {
                closeTagPicker()
                isAdding = false
            }
        }
        .onChange(of: state.mode.kind) {
            isTaggingCard = false
            isAdding = false
        }
        .onChange(of: bridge.search.query) { isAdding = false }
        .onChange(of: isAdding) { _, isOpen in
            if !isOpen, state.isExpanded, state.mode.isSearch { focusSearch() }
        }
        .onChange(of: isTaggingCard) { _, isTagging in
            if isTagging {
                bridge.holdUpdates()
            } else {
                bridge.releaseUpdates()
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
                .overlay {
                    if isAdding {
                        Color.clear
                            .contentShape(.rect)
                            .onTapGesture { isAdding = false }
                    }
                }
                .overlay(alignment: .topTrailing) {
                    OpenInRiverButton(icon: bridge.riverAppIcon, action: onOpenInRiver)
                        .frame(height: Corner.height)
                        .padding(EdgeInsets(top: Corner.top, leading: 0, bottom: 0, trailing: Corner.inset))
                }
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
                note: session.note,
                entry: session.note.entry.flatMap { $0.app != nil || !session.isNew ? $0 : nil },
                isAddingTag: Bindable(session).isAddingTag, inset: 20
            )
            .opacity(session.note.draft.isGone ? 0 : 1)
            .allowsHitTesting(!session.note.draft.isGone)
            if session.isFindOpen, !session.note.draft.isGone {
                NoteFindBar(
                    controller: session.controller, text: session.note.draft.text, close: session.closeFind
                )
                .id(session.id)
                .padding(.horizontal, 20)
                .transition(.bar(from: .top))
            }
        case .capture(let session):
            header(
                note: session.note, entry: session.entry, isAddingTag: Bindable(session).isAddingTag, inset: 24
            )
        }
    }

    private func header(
        note: OpenNote, entry: LibraryEntry?, isAddingTag: Binding<Bool>, inset: CGFloat
    ) -> some View {
        HStack(spacing: 8) {
            BackChip(help: "Back to search (⌘[)", action: onBackToSearch)
            if let entry {
                ViewThatFits(in: .horizontal) {
                    EntryTrail(entry: entry, showsLink: false)
                        .fixedSize()
                    Text(entry.day)
                }
                .font(.system(size: 12))
                .foregroundStyle(Palette.gray)
                .lineLimit(1)
            }
            TagList(
                names: note.tags.names, available: note.tags.available, picked: nil, isAdding: isAddingTag, isInline: true,
                pick: { tag in
                    Task {
                        await note.draft.flush()
                        bridge.pick(tag, from: note.entry)
                        onBackToSearch()
                    }
                },
                add: note.tags.add, remove: note.tags.remove
            )
            if case .note(let session) = state.mode {
                Button(session.isFindOpen ? "Close Find" : "Find in note", systemImage: "magnifyingglass", action: find)
                    .buttonStyle(.icon(isFilled: session.isFindOpen, size: 24))
                    .help(session.isFindOpen ? "Close Find (⌘F)" : "Find in note (⌘F)")
                    .disabled(!session.isEditorShown || session.note.draft.isGone)
            }
        }
        .padding(EdgeInsets(top: Corner.top, leading: inset, bottom: 0, trailing: Corner.room))
        .frame(height: Height.bar)
    }

    @ViewBuilder private var content: some View {
        switch state.mode {
        case .search:
            searchContent
        case .note(let session):
            NotchNoteContent(bridge: bridge, session: session, toast: state.toast)
                .id(session.id)
        case .capture(let session):
            NotchCaptureContent(session: session)
                .id(ObjectIdentifier(session))
        }
    }

    private var actions: ItemActions<NotchBridge> {
        ItemActions(store: bridge, toast: state.toast)
    }

    private var shelves: (first: Shelf, second: Shelf) {
        if bridge.search.request.isSearch {
            return (
                Shelf(
                    title: bridge.search.picked == nil ? "Matches" : nil, entries: bridge.matches, count: bridge.matches.count,
                    openMore: openSearchInRiver
                ),
                Shelf(
                    title: "Similar", entries: bridge.similar, count: bridge.similar.count,
                    isLoading: bridge.isSearchingMeaning, openMore: openSearchInRiver
                )
            )
        }
        let pinned = bridge.matches.filter(\.isPinned)
        let recent = bridge.matches.filter { !$0.isPinned }
        if bridge.search.picked != nil {
            let entries = pinned + recent
            let split = min(max((entries.count + 1) / 2, 2), Self.shelfLimit)
            return (
                Shelf(entries: Array(entries.prefix(split)), allowsPinDrag: true),
                Shelf(entries: Array(entries.dropFirst(split)), allowsPinDrag: true, openMore: openSearchInRiver)
            )
        }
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
        if bridge.isEmpty && !bridge.search.isNarrowed {
            Text("No items in your library yet")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.gray)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let shelves = shelves
            VStack(spacing: 0) {
                shelfHeader(shelves.first, showsBack: bridge.search.canGoBack)
                    .frame(height: Height.firstHeader)
                shelfRow(shelves.first, at: .first)
                if shelves.second.title != nil {
                    shelfHeader(shelves.second, showsBack: false)
                        .frame(height: Height.header)
                        .opacity(shelves.second.entries.isEmpty && !bridge.search.request.isSearch ? 0 : 1)
                } else {
                    Color.clear.frame(height: Height.untitled)
                }
                shelfRow(shelves.second, at: .second)
            }
            .padding(.top, Height.shelfTop)
            .padding(.bottom, Height.shelfBottom)
        }
    }

    private func shelfHeader(_ shelf: Shelf, showsBack: Bool) -> some View {
        HStack(spacing: 8) {
            if showsBack {
                BackChip(help: "Back (esc)", action: goBack)
                if let picked = bridge.search.picked {
                    Text(bridge.search.request.tag == nil ? picked : "#\(picked)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .frame(height: TagPill.height)
                        .background(Palette.chip, in: TagPill.shape)
                }
            }
            if let title = shelf.title {
                SectionTitle(title, count: shelf.count, isLoading: shelf.isLoading)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, rowMetrics.edgeInset)
        .padding(.trailing, Corner.room)
    }

    @ViewBuilder private func shelfRow(_ shelf: Shelf, at place: Shelves) -> some View {
        if !shelf.entries.isEmpty {
            row(shelf, at: place)
                .frame(height: rowMetrics.height)
        } else if place == .first, bridge.search.request.isSearch {
            NoMatchesNotice(query: bridge.search.query.trimmingCharacters(in: .whitespaces))
                .padding(.horizontal, rowMetrics.edgeInset)
                .frame(height: rowMetrics.height)
                .clipped()
        } else if place == .first, bridge.isEmpty, bridge.search.picked != nil {
            Text(bridge.search.request.tag == nil ? "Nothing from here yet" : "No items with this tag yet")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.gray)
                .frame(maxWidth: .infinity)
                .frame(height: rowMetrics.height)
        } else {
            Color.clear
                .frame(height: rowMetrics.height)
        }
    }

    private func row(_ shelf: Shelf, at place: Shelves) -> some View {
        LibraryGrid(
            presentation: .row(rowMetrics),
            entries: Array(shelf.entries.prefix(Self.shelfLimit)),
            fetchImage: { [weak bridge] file, maxSide in
                await bridge?.fetchThumbnail(file: file, maxSide: maxSide)
            },
            query: bridge.search.query,
            tag: bridge.search.picked,
            userTags: bridge.userTags,
            allowsSelection: false,
            allowsPinDrag: shelf.allowsPinDrag,
            open: onOpenEntry,
            pick: bridge.toggle,
            pin: actions.togglePin,
            move: actions.movePin,
            dragging: { active in
                isDragging = active
                if active {
                    bridge.holdUpdates()
                } else {
                    bridge.releaseUpdates()
                }
            },
            delete: { entry in
                actions.delete([entry.id]) {}
            },
            toggleTag: actions.toggleTag,
            newTag: { ids, card in
                guard let entry = shelf.entries.first(where: { ids.contains($0.id) }) else { return }
                tagTarget = TagTarget(entry: entry, shelf: place, card: card, tags: entry.topics)
                isTaggingCard = true
            },
            copyText: actions.copyText,
            copyImage: actions.copyImage,
            copyLink: actions.copyLink,
            moreTitle: shelf.entries.count > Self.shelfLimit && shelf.openMore != nil ? "More in River" : nil,
            openMore: shelf.openMore ?? {}
        )
        .popover(
            isPresented: Binding(
                get: { isTaggingCard && tagTarget?.shelf == place },
                set: { if !$0 { isTaggingCard = false } }
            ),
            attachmentAnchor: .rect(.rect(tagTarget?.card ?? .zero)), arrowEdge: .trailing
        ) {
            if let tagTarget {
                TagPickerList(
                    tags: bridge.userTags + tagTarget.tags.filter { !bridge.userTags.contains($0) },
                    mark: { tagTarget.tags.contains($0) ? .all : .none },
                    startsWithNewTag: true,
                    toggle: tagCard,
                    create: { tagCard($0, add: true) },
                    close: { isTaggingCard = false }
                )
                .frostedPopover()
            }
        }
    }

    private func tagCard(_ tag: String, add: Bool) {
        guard let target = tagTarget, target.tags.contains(tag) != add else { return }
        if add {
            tagTarget?.tags.append(tag)
        } else {
            tagTarget?.tags.removeAll { $0 == tag }
        }
        actions.toggleTag([target.entry.id], tag: tag, add: add)
    }

    private func closeTagPicker() {
        isTaggingCard = false
        switch state.mode {
        case .search: break
        case .note(let session): session.isAddingTag = false
        case .capture(let session): session.isAddingTag = false
        }
    }

    private func openSearchInRiver() {
        bridge.openSearchInApp()
        onDismiss()
    }

    private var canNavigateBack: Bool {
        switch state.mode {
        case .search: bridge.search.canGoBack
        case .note, .capture: true
        }
    }

    private func navigateBack() {
        switch state.mode {
        case .search:
            if bridge.search.canGoBack {
                goBack()
            }
        case .note, .capture:
            onBackToSearch()
        }
    }

    private func goBack() {
        if let entry = bridge.search.goBack() {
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
            if !state.mode.isCapture {
                MorphingBar(state.mode.kind) {
                    sideTool
                }
                .overlay(alignment: .bottomTrailing) { addPanel }
                .transition(.bar(from: .top))
            }
        }
        .confirming(state.toast)
        .animation(.bar, value: state.mode.kind)
    }

    private var addPanel: some View {
        ZStack(alignment: .bottomTrailing) {
            if isAdding {
                AddPanel(
                    importFiles: importFiles,
                    saveLink: { link in
                        isAdding = false
                        actions.saveLink(link, tags: bridge.search.request.tag.map { [$0] } ?? [], with: bridge)
                    },
                    newNote: onStartNewNote,
                    close: { isAdding = false }
                )
                .transition(.bar(from: .bottomTrailing))
            }
        }
        .fixedSize()
        .padding(.bottom, Toolbar.badgeSize + Toolbar.gap)
        .animation(.bar, value: isAdding)
    }

    private func importFiles() {
        bridge.importFilesInApp()
        onDismiss()
    }

    @ViewBuilder private var mainTools: some View {
        switch state.mode {
        case .search:
            SearchGroup(focus: focusSearch) {
                SearchTextField(
                    text: Bindable(bridge).search.query,
                    placeholder: "Search",
                    fontSize: Toolbar.labelSize,
                    focusToken: state.searchFocusToken,
                    onEscape: handleEscape
                )
            } status: {
                SearchStatus(
                    readiness: searchReadiness, count: bridge.search.request.isSearch ? bridge.matches.count + bridge.similar.count : nil,
                    retry: bridge.retryModel
                )
            }
        case .note(let session):
            FormattingToolbar(controller: session.controller)
        case .capture(let session):
            HStack(spacing: Toolbar.itemSpacing) {
                if !session.prepared.captured.isEmpty {
                    ToolButton(
                        symbol: session.showsText ? (session.prepared.image == nil ? "note.text" : "photo") : "text.alignleft",
                        help: session.showsText ? (session.prepared.image == nil ? "Show notes" : "Show preview") : "Show captured text",
                        isActive: session.showsText
                    ) {
                        session.showsText.toggle()
                    }
                    BarDivider()
                }
                if session.entry.picture != nil {
                    ToolButton(symbol: "photo", help: "Copy image") { actions.copyImage(session.entry) }
                }
                if !session.prepared.capturedText.isEmpty {
                    ToolButton(symbol: "square.on.square", help: "Copy text") {
                        state.toast.copyText(session.prepared.capturedText)
                    }
                }
                if let opened = session.prepared.opened {
                    ToolButton(symbol: "arrow.up.forward.app", help: "Open file") { NSWorkspace.shared.open(opened.url) }
                }
            }
            .toolbarGroup()
        }
    }

    @ViewBuilder private var sideTool: some View {
        switch state.mode {
        case .search:
            ToolButton(symbol: "plus", help: "Add", isActive: isAdding) { isAdding.toggle() }
                .toolbarGroup()
        case .note(let session):
            ToolButton(symbol: "square.on.square", help: "Copy text") {
                state.toast.copyText(session.note.draft.text)
            }
            .toolbarGroup()
        case .capture:
            EmptyView()
        }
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

    private func find() {
        switch state.mode {
        case .note(let session):
            guard session.isEditorShown, !session.note.draft.isGone else { return }
            if session.isFindOpen {
                session.closeFind()
            } else {
                session.isAddingTag = false
                withAnimation(.bar) { session.isFindOpen = true }
            }
        case .search:
            focusSearch()
        case .capture:
            onBackToSearch()
        }
    }

    private var isBlockMenuOpen: Bool {
        guard case .note(let session) = state.mode else { return false }
        return session.controller.isMenuOpen
    }

    private func handleEscape() {
        switch state.mode {
        case .search:
            if isAdding {
                isAdding = false
            } else if bridge.search.canGoBack {
                goBack()
            } else {
                onDismiss()
            }
        case .note(let session):
            if session.isFindOpen {
                session.closeFind()
            } else if session.openedDirectly {
                onDismiss()
            } else {
                onBackToSearch()
            }
        case .capture:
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
    let toast: Toast

    var body: some View {
        ZStack(alignment: .top) {
            if session.note.draft.isGone {
                ContentUnavailableView("This note is gone", systemImage: "trash")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MarkdownEditor(
                    text: Bindable(session.note.draft).body,
                    title: Bindable(session.note.draft).title,
                    isLoaded: session.note.draft.isLoaded,
                    arePicturesLoaded: session.note.arePicturesLoaded,
                    pictures: session.note.pictures,
                    bottomInset: Self.bottomInset,
                    library: nil,
                    loadThumbnail: { [weak bridge] file, maxSide in
                        guard let data = await bridge?.fetchThumbnailData(file: file, maxSide: maxSide) else { return nil }
                        return (data, "image/png")
                    },
                    addPicture: { data in
                        let name = await session.note.addPicture(data)
                        if name == nil {
                            toast.show("Could not add image", symbol: "exclamationmark.triangle")
                        }
                        return name
                    },
                    controller: session.controller,
                    prepared: session.preparedEditor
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
            if session.preparedEditor != nil, !session.isNew {
                Task { @MainActor in
                    focusEditor()
                }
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

private struct NotchCaptureContent: View {
    let session: CaptureSession

    private static let margin: CGFloat = 24
    private static let pictureHeight: CGFloat = 320

    @FocusState private var focus: CaptureField?

    private var prepared: PreparedCapture { session.prepared }

    private var isReading: Bool {
        session.showsText && !prepared.captured.isEmpty
    }

    var body: some View {
        Group {
            if isReading {
                CapturedPage(session, margin: 20) {
                    HStack(spacing: 8) {
                        CreateNoteButton(session)
                    }
                    .padding(EdgeInsets(top: 4, leading: 20, bottom: 12, trailing: 14))
                }
                .padding(EdgeInsets(top: 8, leading: 16, bottom: 16, trailing: 16))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if prepared.image != nil || session.entry.kind != .link {
                            stage
                        }
                        details
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            Color.clear
                .focusable()
                .focusEffectDisabled()
                .focused($focus, equals: .sheet)
        }
        .defaultFocus($focus, .sheet)
    }

    @ViewBuilder private var stage: some View {
        if let image = prepared.image {
            Image(decorative: image, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(.rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.edge))
                .frame(maxWidth: .infinity, maxHeight: PreparedCapture.isLong(session.entry.picture?.aspect ?? 1.5) ? nil : Self.pictureHeight)
                .padding(EdgeInsets(top: 14, leading: Self.margin, bottom: 0, trailing: Self.margin))
        } else {
            CaptureMissing(prepared)
                .frame(maxWidth: .infinity)
                .frame(height: 200)
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            CaptureTitle(session, focus: $focus)
            ItemLinks(library: session.library, entry: session.entry, gap: 0)
                .padding(.top, 6)
            if let linkPreview = prepared.linkPreview {
                CapturedTextPreview(text: linkPreview) {
                    session.showsText = true
                }
                .padding(.top, 14)
            }
            if !session.draft.isGone {
                CaptureNotes(session, focus: $focus)
                    .frame(minHeight: 140)
                    .padding(.top, 18)
            }
        }
        .padding(EdgeInsets(top: 16, leading: Self.margin, bottom: 22, trailing: Self.margin))
    }
}

private struct OpenInRiverButton: View {
    nonisolated static let size: CGFloat = 24

    let icon: NSImage?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 20, height: 20)
            } else {
                Image(systemName: "arrow.up.right")
            }
        }
        .buttonStyle(.icon(isFilled: false, size: Self.size))
        .help("Open in River")
        .accessibilityLabel("Open in River")
    }
}
