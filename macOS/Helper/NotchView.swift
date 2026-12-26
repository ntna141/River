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

    private static let sheetWidth: CGFloat = 504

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
    let isNew: Bool
    let openedDirectly: Bool
    let draft: NotchDraft
    let controller = MarkdownEditor.Controller(canPickImages: false)
    let preparedEditor: PreparedEditor?
    var isEditorShown: Bool
    var tags: [String]
    var isAddingTag = false
    var place: MarkdownEditor.Controller.Place?
    var isFindOpen = false

    func closeFind() {
        withAnimation(.bar) { isFindOpen = false }
        controller.endFind()
    }

    init(bridge: NotchBridge, openedDirectly: Bool, tag: String? = nil, prepared: PreparedEditor? = nil) {
        isNew = true
        self.openedDirectly = openedDirectly
        draft = NotchDraft(bridge: bridge)
        preparedEditor = prepared
        isEditorShown = prepared != nil
        tags = tag.map { [$0] } ?? []
        draft.pendingTags = tags
    }

    init(
        bridge: NotchBridge, entry: LibraryEntry, draft: NotchDraft? = nil,
        openedDirectly: Bool = false, prepared: PreparedEditor? = nil
    ) {
        isNew = false
        self.openedDirectly = openedDirectly
        self.draft = draft ?? NotchDraft(bridge: bridge, entry: entry)
        preparedEditor = prepared
        isEditorShown = prepared != nil
        tags = entry.topics
    }
}

@MainActor @Observable
final class NotchCaptureSession {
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

enum NotchMode: NotchContent {
    case search
    case note(NotchNoteSession)
    case capture(NotchCaptureSession)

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

    var draft: NotchDraft? {
        switch self {
        case .search: nil
        case .note(let session): session.draft
        case .capture(let session): session.draft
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
            Button("Find", action: find)
                .keyboardShortcut("f", modifiers: .command)
                .disabled(!state.isExpanded)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.76), value: state.isExpanded)
        .onChange(of: state.isExpanded) { _, isExpanded in
            if !isExpanded { closeTagPicker() }
        }
        .onChange(of: state.mode.kind) { isTaggingCard = false }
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
                        bridge.setTag(tag, on: id, add: true)
                    } else {
                        session.draft.pendingTags.append(tag)
                    }
                },
                remove: { tag in
                    session.tags.removeAll { $0 == tag }
                    if let id = session.draft.itemID {
                        bridge.setTag(tag, on: id, add: false)
                    } else {
                        session.draft.pendingTags.removeAll { $0 == tag }
                    }
                }
            )
            .opacity(session.draft.isGone ? 0 : 1)
            .allowsHitTesting(!session.draft.isGone)
            if session.isFindOpen, !session.draft.isGone {
                NoteFindBar(
                    controller: session.controller, text: session.draft.text, close: session.closeFind
                )
                .id(session.id)
                .padding(.horizontal, 20)
                .transition(.bar(from: .top))
            }
        case .capture(let session):
            header(
                entry: session.entry, tags: session.tags, isAddingTag: Bindable(session).isAddingTag, inset: 24,
                origin: {
                    await session.draft.flush()
                    return session.entry
                },
                add: { tag in
                    guard !session.tags.contains(tag) else { return }
                    session.tags.insert(tag, at: 0)
                    bridge.setTag(tag, on: session.entry.id, add: true)
                },
                remove: { tag in
                    session.tags.removeAll { $0 == tag }
                    bridge.setTag(tag, on: session.entry.id, add: false)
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
                names: tags, available: bridge.userTags, picked: nil, isAdding: isAddingTag, isInline: true,
                pick: { tag in
                    Task {
                        bridge.pick(tag, from: await origin())
                        onBackToSearch()
                    }
                },
                add: add, remove: remove
            )
            if case .note(let session) = state.mode {
                Button(session.isFindOpen ? "Close Find" : "Find in note", systemImage: "magnifyingglass", action: find)
                    .buttonStyle(.icon(isFilled: session.isFindOpen, size: 24))
                    .help(session.isFindOpen ? "Close Find (⌘F)" : "Find in note (⌘F)")
                    .disabled(!session.isEditorShown || session.draft.isGone)
            }
        }
        .padding(EdgeInsets(top: 10, leading: inset, bottom: 0, trailing: inset))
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
            NotchCaptureContent(bridge: bridge, session: session)
                .id(session.id)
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
        .padding(.horizontal, rowMetrics.edgeInset)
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
                if !session.capturedText.isEmpty {
                    ToolButton(
                        symbol: session.showsText ? (session.image == nil ? "note.text" : "photo") : "text.alignleft",
                        help: session.showsText ? (session.image == nil ? "Show notes" : "Show preview") : "Show captured text",
                        isActive: session.showsText
                    ) {
                        session.showsText.toggle()
                    }
                    BarDivider()
                }
                if session.entry.picture != nil {
                    ToolButton(symbol: "photo", help: "Copy image") { actions.copyImage(session.entry) }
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
        case .capture:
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

    private func find() {
        switch state.mode {
        case .note(let session):
            guard session.isEditorShown, !session.draft.isGone else { return }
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
            if bridge.search.canGoBack {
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
                    addPicture: { data in
                        let name = await session.draft.addPicture(data)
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

private struct NotchCaptureContent: View {
    let bridge: NotchBridge
    let session: NotchCaptureSession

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
                        if session.image != nil || session.entry.kind != .link { stage }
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
            let isLong = PreparedCapture.isLong(session.entry.picture?.aspect ?? 1.5)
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
