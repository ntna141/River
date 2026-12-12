import RiverCore
import RiverKit
import RiverMacKit
import SwiftUI

struct LibraryView: View {
    private enum Shown: String, CaseIterable, Identifiable {
        case all = "Library"
        case notes = "Notes"
        case docs = "Docs"
        case screens = "Screens"

        var id: Self { self }

        var kind: Item.Kind? {
            switch self {
            case .all: nil
            case .notes: .note
            case .docs: .doc
            case .screens: .picture
            }
        }
    }

    private enum Sheet: Identifiable {
        case screenshot(PreparedScreenshot)
        case settings

        var id: String {
            switch self {
            case .screenshot(let prepared): "screenshot-\(prepared.entry.id.rawValue)"
            case .settings: "settings"
            }
        }
    }

    @MainActor
    private enum OpenPage {
        case prepared(PreparedArticle)
        case lazy(UUID, LibraryEntry)
        case new(UUID, initialTag: String?, webView: EditorWebView?, created: LibraryEntry?)

        var id: UUID {
            switch self {
            case .prepared(let article): article.id
            case .lazy(let id, _): id
            case .new(let id, _, _, _): id
            }
        }

        var entry: LibraryEntry? {
            switch self {
            case .prepared(let article): article.entry
            case .lazy(_, let entry): entry
            case .new(_, _, _, let created): created
            }
        }

        var prepared: PreparedArticle? {
            if case .prepared(let article) = self { article } else { nil }
        }

        var preparedWebView: EditorWebView? {
            switch self {
            case .prepared(let article): article.webView
            case .lazy: nil
            case .new(_, _, let webView, _): webView
            }
        }

        var initialTag: String? {
            if case .new(_, let tag, _, _) = self { tag } else { nil }
        }
    }

    private struct ForwardPage {
        let id: UUID
        let entry: LibraryEntry
    }

    private enum ScreenshotOrigin {
        case grid, page, beside
    }

    private static let margin: CGFloat = 32
    private static let detailBarHeight: CGFloat = 56
    private static let discardWarning = 5
    nonisolated private static let swipeSpace = "library-swipe"

    let river: River
    let progress: CatchProgress
    let settings: SettingsRequest
    let openItem: OpenItemRequest
    @Environment(Updater.self) private var updates
    @Environment(\.displayScale) private var displayScale
    @State private var model: LibraryModel
    @State private var toast = Toast()
    @State private var opened: OpenPage?
    @State private var forward: ForwardPage?
    @State private var swipe = SwipeProgress()
    @State private var tagBarRegion = HorizontalScrollRegion()
    @State private var sheet: Sheet?
    @State private var isMatchesExpanded = false
    @State private var isAddingTag = false
    @State private var renaming: String?
    @State private var stage = EditorStage()
    @State private var opening: Task<Void, Never>?
    @State private var isSearchOpen = false
    @State private var selected: Set<Item.ID> = []
    @State private var isSelecting = false
    @State private var barWidth: CGFloat?
    @State private var isTagPickerOpen = false
    @State private var pendingDelete: Set<Item.ID>?
    @State private var isDiscarding = false
    @State private var searchClicks = ClickAway()
    @State private var beside: [BesideNote] = []
    @State private var keyPane: BesideNote.ID?
    @State private var mainWidth: CGFloat = 0
    @FocusState private var isSearching: Bool

    init(river: River, progress: CatchProgress, settings: SettingsRequest, openItem: OpenItemRequest) {
        self.river = river
        self.progress = progress
        self.settings = settings
        self.openItem = openItem
        _model = State(initialValue: LibraryModel(library: river.library))
    }

    var body: some View {
        ZStack {
            SplitLayout {
                main
                ForEach(beside) { note in
                    BesidePane(
                        library: model.library, note: note, tag: model.picked,
                        isKey: keyPane == note.id, isEscapeOn: sheet == nil && !isConfirming,
                        maxWidth: maxWidth(of: note),
                        close: { closeBeside(note.id) },
                        pick: closeAndShow(tagged:),
                        openScreenshot: note.entry.kind == .screen ? {
                            if let picture = note.entry.picture {
                                openScreenshot(note.entry, picture, from: .beside)
                            }
                        } : nil,
                        focus: { focus(note.id) },
                        resize: { width in resizeBeside(note.id, to: width) },
                        measure: { width in measureBeside(note.id, width) }
                    )
                    .layoutValue(key: SplitWidth.self, value: note.width)
                    .transition(.move(edge: .trailing))
                }
            }
            .background(Palette.page.ignoresSafeArea())
            .allowsHitTesting(!isConfirming)
            .accessibilityHidden(isConfirming)
            if let ids = pendingDelete {
                DeleteConfirmDialog(
                    count: ids.count,
                    cancel: { pendingDelete = nil },
                    confirm: {
                        pendingDelete = nil
                        deleteItems(ids)
                    }
                )
                .background(EscapeKey(isEnabled: true) { pendingDelete = nil })
                .transition(.opacity)
                .zIndex(2)
            }
            if isDiscarding {
                ConfirmDialog(
                    title: "Discard selection?",
                    detail: "\(selected.count) items are selected.",
                    cancelTitle: "Keep Selecting",
                    confirmTitle: "Discard",
                    cancel: { isDiscarding = false },
                    confirm: clearSelection
                )
                .background(EscapeKey(isEnabled: true) { isDiscarding = false })
                .transition(.opacity)
                .zIndex(2)
            }
        }
        .animation(.easeOut(duration: 0.14), value: isConfirming)
        .environment(toast)
        .task(id: model.request) {
            await model.watch(model.request)
        }
        .onChange(of: model.request.query) {
            isMatchesExpanded = false
            clearSelection()
        }
        .onChange(of: model.picked) {
            isMatchesExpanded = false
            clearSelection()
        }
        .onChange(of: model.request.kind) {
            isMatchesExpanded = false
            clearSelection()
        }
        .onChange(of: entries) { pruneSelection() }
        .onChange(of: similar) { pruneSelection() }
        .onChange(of: isSearching) {
            if isSearching {
                searchClicks.start {
                    isSearching = false
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
            } else {
                searchClicks.stop()
                if model.request.query.isEmpty {
                    isSearchOpen = false
                }
            }
        }
        .sheet(item: $sheet) { shown in
            content(of: shown)
                .background(OutsideClick(action: closeSheet))
                .presentationSizing(.fitted)
        }
        .focusedSceneValue(settings)
        .onChange(of: forward?.id) { _, next in
            swipe.canForwardPage = next != nil
        }
        .onChange(of: settings.opens) {
            openSettingsIfPending()
        }
        .onChange(of: openItem.opens) {
            openItemIfPending()
        }
        .onChange(of: beside.map(\.kept)) {
            BesideNote.save(beside)
        }
        .onAppear {
            EditorPool.shared.prepareDeferred()
            openSettingsIfPending()
            openItemIfPending()
        }
        .task {
            await restoreBeside()
        }
        .onDisappear {
            opening?.cancel()
            searchClicks.stop()
            model.releaseUpdates()
            ImageCache.clear()
            EditorPool.shared.clear()
            river.library.releaseMemory()
        }
    }

    private var main: some View {
        ZStack {
            StageHost(stage: stage)
                .padding(.top, Self.detailBarHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .zIndex(-1)
            VStack(alignment: .leading, spacing: 0) {
                header
                grid
            }
            .overlayPreferenceValue(PillTooltipKey.self) { tip in
                GeometryReader { geo in
                    if let tip {
                        let rect = geo[tip.anchor]
                        Text(tip.label)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Palette.body)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .surface(Control.chip, line: Palette.edge, shadow: Palette.lift, radius: 6, y: 2)
                            .position(
                                x: min(max(rect.midX, 72), max(geo.size.width - 72, 72)),
                                y: rect.maxY + 21
                            )
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.12), value: tip?.label)
            }
            .overlay {
                if isTagPickerOpen {
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture { isTagPickerOpen = false }
                }
            }
            .overlay(alignment: .bottom) {
                bottomBar
            }
            .overlay {
                filterSwipeIndicator
            }
            .background(Palette.window.ignoresSafeArea())
            .allowsHitTesting(opened == nil)
            .accessibilityHidden(opened != nil)
            if let page = opened ?? preview {
                PageHost(content: detail(page).background(Palette.page.ignoresSafeArea()).environment(toast), swipe: swipe)
                    .ignoresSafeArea()
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            }
        }
        .coordinateSpace(name: Self.swipeSpace)
        .background {
            SwipeNavigation(
                canGoBack: canSwipeBack,
                canGoForward: canSwipeForward,
                isPageSwipe: { direction in
                    direction == .back ? opened != nil : opened == nil && forward != nil
                },
                tagBarRegion: opened == nil ? tagBarRegion : HorizontalScrollRegion(),
                progress: swipe, finish: finishSwipe, go: { $0 == .back ? goBack() : goForward() }
            )
            Button("Back", action: goBack)
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!canUseGridShortcuts || !model.canGoBackFilter)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Forward", action: goForward)
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!canSwipeForward || !isMainKey)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Search", action: startSearch)
                .keyboardShortcut("f", modifiers: .command)
                .disabled(opened != nil || !isMainKey)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Select All", action: selectAll)
                .keyboardShortcut("a", modifiers: .command)
                .disabled(!canUseGridShortcuts || (entries.isEmpty && similar.isEmpty))
                .opacity(0)
                .accessibilityHidden(true)
            EscapeKey(isEnabled: isTagPickerOpen && !isConfirming) {
                isTagPickerOpen = false
            }
            EscapeKey(isEnabled: canUseGridShortcuts && isPicking, action: clearSelection)
            EscapeKey(isEnabled: canUseGridShortcuts && !isPicking && model.canUndoTag) {
                model.clearTagUndo()
            }
            Button("Clear Selection", action: clearSelection)
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(!canUseGridShortcuts || selected.isEmpty)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Close Tag Picker") { isTagPickerOpen = false }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(!isTagPickerOpen || isConfirming)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Tag Selected") { isTagPickerOpen = true }
                .keyboardShortcut("t", modifiers: [])
                .disabled(!canUseGridShortcuts || selected.isEmpty)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Delete Selected") { requestDelete(selected) }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(!canUseGridShortcuts || selected.isEmpty)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Delete Selected with Command") { requestDelete(selected) }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!canUseGridShortcuts || selected.isEmpty)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Undo Auto-tag") { model.undoTagAction() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!canUseGridShortcuts || !model.canUndoTag)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .background(Palette.window.ignoresSafeArea())
        .frame(minWidth: beside.isEmpty ? BesideNote.soloWidth : BesideNote.minWidth, minHeight: 420)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { mainWidth = $0 }
        .background(PaneClicks { focus(nil) })
        .transaction(value: beside.map(\.id)) { $0.animation = nil }
    }

    private var isMainKey: Bool {
        keyPane == nil
    }

    private var preview: OpenPage? {
        swipe.isForwarding ? forward.map { .lazy($0.id, $0.entry) } : nil
    }

    private var shown: Shown {
        Shown.allCases.first { $0.kind == model.request.kind } ?? .all
    }

    private var entries: [LibraryEntry] {
        model.entries
    }

    private var similar: [LibraryEntry] {
        model.similar
    }

    private var canSwipeBack: Bool {
        sheet == nil && !isConfirming && (opened != nil || model.canGoBackFilter)
    }

    private var canSwipeForward: Bool {
        sheet == nil && !isConfirming && opened == nil && (forward != nil || model.canGoForwardFilter)
    }

    @ViewBuilder private var filterSwipeIndicator: some View {
        let amount = swipe.filterAmount
        if amount > 0.02, let label = model.backFilterLabel {
            let p = min(amount, 1)
            HStack(spacing: 5) {
                Image(systemName: "arrow.left")
                    .font(.system(size: 11, weight: .semibold))
                Text(label)
                    .font(Control.strong)
                    .lineLimit(1)
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 12)
            .frame(height: Control.height)
            .floating(in: Capsule())
            .scaleEffect(0.92 + p * 0.08)
            .opacity(min(p * 2.2, 1))
            .offset(x: -24 + p * 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .allowsHitTesting(false)
        } else if amount < -0.02, let label = model.forwardFilterLabel {
            let p = min(-amount, 1)
            HStack(spacing: 5) {
                Text(label)
                    .font(Control.strong)
                    .lineLimit(1)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 12)
            .frame(height: Control.height)
            .floating(in: Capsule())
            .scaleEffect(0.92 + p * 0.08)
            .opacity(min(p * 2.2, 1))
            .offset(x: 24 - p * 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .allowsHitTesting(false)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isCompact {
                HStack(spacing: 6) {
                    ForEach(Shown.allCases) { tab($0.rawValue, kind: $0, tag: nil) }
                    Spacer(minLength: 8)
                    settingsButton
                }
                .padding(.horizontal, margin)
                .padding(.top, 20)
                tagRow
            } else {
                HStack(alignment: .top, spacing: 0) {
                    tagRow
                    settingsButton
                        .padding(.top, 20)
                        .padding(.trailing, margin)
                }
            }
        }
    }

    private var settingsButton: some View {
        Button("Settings", systemImage: "gearshape") { sheet = .settings }
            .buttonStyle(.icon(isFilled: false))
            .help("Settings")
    }

    private var tagRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if !isCompact {
                        ForEach(Shown.allCases) { tab($0.rawValue, kind: $0, tag: nil) }
                        Rectangle()
                            .fill(Palette.faint)
                            .frame(width: 1, height: 14)
                            .padding(.horizontal, 6)
                    }
                    if isAddingTag {
                        TagDraftPill(
                            initial: "",
                            minWidth: 48,
                            accessibilityLabel: "New tag",
                            continuesOnSubmit: true,
                            commit: { name in
                                forward = nil
                                model.add(name)
                            },
                            cancel: { isAddingTag = false }
                        )
                        .transition(.crossfade)
                    } else {
                        Button("New tag", systemImage: "plus") { isAddingTag = true }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.tabGlyph)
                            .help("New tag")
                            .transition(.crossfade)
                    }
                    TagBar(
                        tags: model.userTags,
                        activeTag: shown == .all ? model.request.tag : nil,
                        renaming: renaming,
                        autoTaggingTag: model.autoTaggingTag,
                        refreshableTag: model.refreshableTag,
                        tagUndo: model.tagUndo,
                        isModelReady: river.model == .ready,
                        tagInfo: { model.tagInfo($0) },
                        select: { navigate(kind: nil, tag: $0) },
                        beginRename: startRenaming,
                        commitRename: { tag, next in
                            renaming = nil
                            model.rename(tag, to: next)
                        },
                        cancelRename: { renaming = nil },
                        autoTag: {
                            forward = nil
                            model.autoTag($0)
                        },
                        refreshAutoTag: {
                            forward = nil
                            model.refreshAutoTag($0)
                        },
                        removeAutoTags: { model.removeAutoTags(from: $0) },
                        undoTagAction: { model.undoTagAction() },
                        hoverUndo: { model.setUndoHovered($0) },
                        deleteTag: { model.remove($0) },
                        move: moveTag,
                        dragging: { $0 ? model.holdUpdates() : model.releaseUpdates() }
                    )
                    if let source = model.tabs.first(where: { model.isSource($0) }) {
                        tab(source, kind: .all, tag: source)
                            .id("tag:\(source)")
                    }
                }
                .padding(.horizontal, margin)
                .padding(.top, isCompact ? 4 : 20)
                .padding(.bottom, isCompact ? 8 : 16)
                .animation(.bar, value: isAddingTag)
                .animation(.easeOut(duration: 0.16), value: model.request.tag)
                .animation(.easeOut(duration: 0.16), value: model.tagUndo != nil)
                .animation(.easeOut(duration: 0.16), value: model.refreshableTag)
            }
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: margin)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: margin + 8)
                }
            }
            .onScrollGeometryChange(for: CGRect.self) { geo in
                CGRect(x: geo.visibleRect.minX, y: 0, width: geo.visibleRect.width, height: geo.contentSize.width)
            } action: { _, rect in
                tagBarRegion.visibleMinX = rect.minX
                tagBarRegion.visibleMaxX = rect.maxX
                tagBarRegion.contentWidth = rect.height
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.swipeSpace)) } action: { frame in
                tagBarRegion.frame = frame
            }
            .onChange(of: model.request.tag) { _, tag in
                if let tag, !isAddingTag {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("tag:\(tag)", anchor: .center)
                    }
                }
            }
            .onChange(of: model.tagUndo) { _, undo in
                if let tag = undo?.tag {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("tag:\(tag)", anchor: .center)
                    }
                }
            }
        }
    }

    private func navigate(kind: Item.Kind?, tag: String?) {
        forward = nil
        model.navigate(kind: kind, tag: tag)
    }

    private func togglePick(_ tag: String) {
        forward = nil
        model.togglePick(tag)
    }

    private func startRenaming(_ tag: String) {
        navigate(kind: nil, tag: tag)
        renaming = tag
    }

    private var isCompact: Bool {
        mainWidth > 0 && mainWidth < LibraryGrid.Presentation.Grid.compactWidth
    }

    private var margin: CGFloat {
        isCompact ? LibraryGrid.Presentation.Grid.compact.margin : Self.margin
    }

    private var canUseGridShortcuts: Bool {
        isMainKey && opened == nil && sheet == nil && !isSearching && !isAddingTag && renaming == nil && !isTagPickerOpen
            && !isConfirming
    }

    private var selectedEntries: [LibraryEntry] {
        guard !selected.isEmpty else { return [] }
        return (entries + similar).filter { selected.contains($0.id) }
    }

    private var isPicking: Bool {
        isSelecting || !selected.isEmpty
    }

    private var isConfirming: Bool {
        pendingDelete != nil || isDiscarding
    }

    private var bottomBar: some View {
        VStack(spacing: Toolbar.gap) {
            if isPicking && isTagPickerOpen {
                SelectionTagPicker(
                    tags: model.userTags,
                    selected: selectedEntries,
                    toggle: { tag, add in toggleTag(selected, tag: tag, add: add) },
                    create: { tag in createAndApplyTag(tag, to: selected) },
                    close: { isTagPickerOpen = false }
                )
                .floating()
                .transition(.bar())
            }
            HStack(spacing: Toolbar.gap) {
                MorphingBar(isPicking) {
                    if isPicking {
                        SelectionToolbar(
                            count: selected.count,
                            isTagPickerOpen: isTagPickerOpen,
                            toggleTagPicker: { isTagPickerOpen.toggle() },
                            deleteSelected: { requestDelete(selected) },
                            clearSelection: nil
                        )
                        .frame(width: barWidth)
                    } else {
                        SearchGroup(focus: startSearch) {
                            searchField
                        } status: {
                            SearchStatus(
                                readiness: searchReadiness, count: model.request.isSearch ? entries.count + similar.count : nil
                            ) {
                                Task { await river.prepareModel() }
                            }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
                    }
                }
                MorphingBar(isPicking) {
                    if isPicking {
                        ToolButton(symbol: "xmark", help: "Stop selecting (esc)", action: clearSelection)
                            .toolbarGroup()
                    } else {
                        ToolButton(symbol: "checkmark.circle", help: "Select items") { isSelecting = true }
                            .toolbarGroup()
                    }
                }
                if isCompact, showsNewNote, !isPicking {
                    ToolButton(symbol: "square.and.pencil", help: "New note") { newNote() }
                        .toolbarGroup()
                }
                if let version = updates.availableVersion {
                    ToolButton(symbol: "arrow.down.circle", help: "Update to River \(version)") { updates.install() }
                        .toolbarGroup()
                        .transition(.bar())
                }
            }
            .confirming(toast)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 20)
        .animation(.bar, value: isPicking)
        .animation(.bar, value: isTagPickerOpen)
        .animation(.bar, value: updates.availableVersion)
    }

    @ViewBuilder private var searchField: some View {
        if isSearchOpen {
            TextField("", text: Binding(get: { model.request.query }, set: { model.search($0) }))
                .plainTextInput()
                .font(Toolbar.label)
                .foregroundStyle(Palette.ink)
                .focused($isSearching)
                .onExitCommand {
                    if model.request.query.isEmpty {
                        isSearching = false
                    } else {
                        model.search("")
                    }
                }
                .accessibilityLabel("Search")
                .overlay(alignment: .leading) {
                    if model.request.query.isEmpty {
                        searchPrompt
                            .allowsHitTesting(false)
                    }
                }
                .onAppear {
                    Task { isSearching = true }
                }
        } else {
            Button(action: startSearch) {
                searchPrompt
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    private var searchPrompt: some View {
        Text("Search")
            .font(Toolbar.label)
            .foregroundStyle(Palette.gray)
    }

    private func startSearch() {
        clearSelection()
        if isSearchOpen {
            isSearching = true
        } else {
            isSearchOpen = true
        }
    }

    private func tab(_ title: String, kind: Shown, tag: String?) -> some View {
        Button(title) {
            if let tag, !model.isSource(tag), NSApp.currentEvent?.clickCount == 2 {
                startRenaming(tag)
                return
            }
            navigate(kind: kind.kind, tag: tag)
        }
        .buttonStyle(.tab(isOn: shown == kind && model.picked == tag))
    }

    private var grid: some View {
        LibraryGrid(
            entries: entries, similar: similar, isSimilarLoading: model.isSearchingMeaning,
            isMatchesExpanded: isMatchesExpanded, library: model.library, query: model.request.query,
            tag: model.picked, loading: progress.loading,
            selected: selected, isSelecting: isSelecting, userTags: model.userTags,
            open: open,
            openBeside: openBeside,
            toggleSelect: toggleSelect,
            clearSelection: leaveSelection,
            pick: togglePick,
            pin: togglePin,
            move: movePin,
            dragging: { $0 ? model.holdUpdates() : model.releaseUpdates() },
            delete: delete,
            deleteSelected: requestDelete,
            toggleTag: toggleTag,
            copyText: copyText,
            copyImage: copyImage,
            copyLink: copyLink,
            loadMore: model.loadMore,
            toggleMatches: { isMatchesExpanded.toggle() },
            create: showsNewNote && !isCompact ? { newNote() } as () -> Void : nil
        )
        .overlay(alignment: .topLeading) {
            if let failure = model.failure {
                notice("Unreadable", Text("River could not read the library. \(failure)"))
                    .padding(.horizontal, margin)
                    .padding(.top, 70)
            }
        }
    }

    private var showsNewNote: Bool {
        model.isLoaded && model.failure == nil && !model.request.isSearch && (shown == .all || shown == .notes)
    }

    private func notice(_ title: String, _ message: Text) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 32, weight: .bold))
                .kerning(-1.1)
            message
                .font(.system(size: 15, weight: .semibold))
                .kerning(-0.2)
                .foregroundStyle(.secondary)
        }
    }

    private var searchReadiness: SearchReadiness {
        switch river.model {
        case .ready: .ready
        case .idle, .loading: .preparing
        case .downloading(let fraction): .downloading(fraction)
        case .failed: .failed
        }
    }

    private func detail(_ page: OpenPage) -> some View {
        ArticleView(
            library: model.library, entry: page.entry, prepared: page.prepared,
            preparedWebView: page.preparedWebView, initialTag: page.initialTag, tag: model.picked,
            isEscapeOn: opened != nil && sheet == nil && !isConfirming, isKey: isMainKey, close: goBack,
            pick: closeAndShow(tagged:),
            onCreated: { created in
                if case .new(let id, let tag, let webView, _) = opened, id == page.id {
                    opened = .new(id, initialTag: tag, webView: webView, created: created)
                }
            },
            keepBeside: { entry, caret in keepBeside(entry, caret: caret) },
            openScreenshot: page.entry.flatMap { entry in
                entry.kind == .screen ? {
                    if let picture = entry.picture {
                        openScreenshot(entry, picture, from: .page)
                    }
                } : nil
            }
        )
        .id(page.id)
    }

    private func closeAndShow(tagged tag: String) {
        if opened != nil {
            opening?.cancel()
            model.releaseUpdates()
            swipe.release()
            withAnimation(.smooth(duration: 0.26)) {
                opened = nil
            }
        }
        navigate(kind: nil, tag: tag)
    }

    private func open(_ entry: LibraryEntry) {
        if entry.kind == .screen, let picture = entry.picture {
            openScreenshot(entry, picture)
        } else {
            edit(entry)
        }
    }

    private func openScreenshot(_ entry: LibraryEntry, _ picture: LibraryEntry.Picture, from origin: ScreenshotOrigin = .grid) {
        opening?.cancel()
        let scale = displayScale
        opening = Task {
            let prepared = await PreparedScreenshot.prepare(entry: entry, picture: picture, scale: scale, library: model.library)
            let isStillThere = switch origin {
            case .grid: opened == nil
            case .page: opened?.entry?.id == entry.id
            case .beside: isBeside(entry.id)
            }
            guard !Task.isCancelled, sheet == nil, isStillThere else { return }
            sheet = .screenshot(prepared)
        }
    }

    private func isBeside(_ id: Item.ID) -> Bool {
        beside.contains { $0.entry.id == id }
    }

    private func focus(_ pane: BesideNote.ID?) {
        guard keyPane != pane, !isConfirming else { return }
        keyPane = pane
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    private func openBeside(_ entry: LibraryEntry) {
        opening?.cancel()
        if forward?.entry.id == entry.id {
            forward = nil
        }
        withAnimation(.smooth(duration: 0.26)) {
            place(entry)
        }
    }

    private func keepBeside(_ entry: LibraryEntry, caret: MarkdownEditor.Controller.Place?) {
        guard opened?.entry?.id == entry.id, sheet == nil, !isConfirming else { return }
        opening?.cancel()
        model.releaseUpdates()
        swipe.release()
        forward = nil
        withAnimation(.smooth(duration: 0.26)) {
            opened = nil
            place(entry, caret: caret)
        }
    }

    private func place(_ entry: LibraryEntry, caret: MarkdownEditor.Controller.Place? = nil) {
        if let shown = beside.firstIndex(where: { $0.entry.id == entry.id }) {
            keyPane = beside[shown].id
            beside[shown].focusCount += 1
            return
        }
        if beside.count == BesideNote.limit {
            beside.remove(at: beside.lastIndex { $0.id != keyPane } ?? beside.count - 1)
        }
        var note = BesideNote(entry: entry)
        note.caret = caret
        beside.append(note)
        keyPane = note.id
    }

    private func closeBeside(_ pane: BesideNote.ID) {
        withAnimation(.smooth(duration: 0.26)) {
            beside.removeAll { $0.id == pane }
            if keyPane == pane {
                keyPane = nil
            }
        }
    }

    private func closeBeside(holding ids: Set<Item.ID>) {
        let gone = beside.filter { ids.contains($0.entry.id) }.map(\.id)
        guard !gone.isEmpty else { return }
        beside.removeAll { gone.contains($0.id) }
        if let keyPane, gone.contains(keyPane) {
            self.keyPane = nil
        }
    }

    private func resizeBeside(_ pane: BesideNote.ID, to width: CGFloat?) {
        guard let place = beside.firstIndex(where: { $0.id == pane }) else { return }
        guard let width else {
            for other in beside.indices {
                beside[other].width = nil
            }
            return
        }
        let change = width - beside[place].shownWidth
        for other in beside.indices where other != place {
            beside[other].width = beside[other].shownWidth - (other == place - 1 ? change : 0)
        }
        beside[place].width = width
    }

    private func measureBeside(_ pane: BesideNote.ID, _ width: CGFloat) {
        guard let place = beside.firstIndex(where: { $0.id == pane }), beside[place].shownWidth != width else { return }
        beside[place].shownWidth = width
    }

    private func maxWidth(of note: BesideNote) -> CGFloat {
        guard let place = beside.firstIndex(where: { $0.id == note.id }) else { return BesideNote.minWidth }
        let neighbour = place == 0 ? mainWidth : beside[place - 1].shownWidth
        return note.shownWidth + neighbour - BesideNote.minWidth
    }

    private func restoreBeside() async {
        let saved = BesideNote.saved().prefix(BesideNote.limit)
        guard beside.isEmpty, !saved.isEmpty else { return }
        let library = model.library
        let pictures = await LibraryModel.pictures(of: saved.map(\.id), in: library)
        var notes: [BesideNote] = []
        for kept in saved {
            if let item = try? await library.item(kept.id) {
                var note = BesideNote(entry: LibraryEntry(item: item, snippet: "", picture: pictures[kept.id]))
                note.width = kept.width
                notes.append(note)
            }
        }
        guard beside.isEmpty else { return }
        beside = notes.filter { $0.entry.id != opened?.entry?.id }
    }

    private func edit(_ entry: LibraryEntry) {
        if isBeside(entry.id) {
            place(entry)
            return
        }
        opening?.cancel()
        opening = Task {
            guard let prepared = await prepareArticle(for: entry) else { return }
            guard !Task.isCancelled, sheet == nil, opened == nil, !isBeside(entry.id) else {
                if let webView = prepared.webView {
                    EditorPool.shared.recycle(webView)
                }
                return
            }
            present(prepared)
        }
    }

    private func present(_ prepared: PreparedArticle, duration: TimeInterval = 0.26) {
        swipe.settle(open: true)
        forward = nil
        isSearching = false
        keyPane = nil
        withAnimation(.smooth(duration: duration)) {
            opened = .prepared(prepared)
        }
    }

    private func prepareArticle(for entry: LibraryEntry) async -> PreparedArticle? {
        let library = model.library
        let webView = EditorPool.shared.take()
        stage.stage(webView)
        async let stateTask = try? await library.state(of: entry.id)
        async let picturesTask = EditorPicture.pictures(of: entry.id, in: library)
        async let readyTask: Void = webView.waitUntilReady()
        let (state, pictures, _) = await (stateTask, picturesTask, readyTask)
        guard !Task.isCancelled else {
            stage.discard(webView)
            return nil
        }
        guard let state else {
            stage.discard(webView)
            return PreparedArticle(id: UUID(), entry: entry, initial: nil, isGone: true, pictures: pictures, webView: nil)
        }
        let titled = Titled(state.text)
        let cover: String? = if entry.kind == .screen, let fileID = entry.picture?.file {
            pictures.first { $0.value.file.id == fileID }?.key
        } else {
            nil
        }
        await webView.load(
            pictures: pictures, cover: cover, title: titled.title, text: titled.body, library: library
        )
        guard !Task.isCancelled else {
            stage.discard(webView)
            return nil
        }
        stage.release(webView)
        return PreparedArticle(id: UUID(), entry: entry, initial: state, isGone: false, pictures: pictures, webView: webView)
    }

    private func goBack() {
        guard sheet == nil, !isConfirming else { return }
        if let page = opened {
            opening?.cancel()
            model.releaseUpdates()
            forward = page.entry.map { ForwardPage(id: UUID(), entry: $0) }
            swipe.release()
            withAnimation(.smooth(duration: 0.26)) {
                opened = nil
            }
            return
        }
        if model.goBackFilter() {
            forward = nil
        }
    }

    private func goForward() {
        guard sheet == nil, !isConfirming, opened == nil else { return }
        if let page = forward {
            edit(page.entry)
            return
        }
        model.goForwardFilter()
    }

    private func finishSwipe(_ direction: SwipeNavigation.Direction?) {
        if opened != nil {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if direction == .back, let page = opened {
                    forward = page.entry.map { ForwardPage(id: UUID(), entry: $0) }
                    opened = nil
                }
                swipe.settle(open: opened != nil)
            }
            return
        }
        if direction == .forward, let page = forward {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                opened = .lazy(page.id, page.entry)
                isSearching = false
                keyPane = nil
                swipe.settle(open: opened != nil)
            }
            return
        }
        switch direction {
        case .back:
            if model.goBackFilter() {
                forward = nil
            }
        case .forward:
            model.goForwardFilter()
        case nil:
            break
        }
        swipe.settle(open: false)
    }

    private func newNote() {
        opening?.cancel()
        clearSelection()
        let tag = model.request.tag
        opening = Task {
            let webView = EditorPool.shared.take()
            stage.stage(webView)
            await webView.waitUntilReady()
            guard !Task.isCancelled else {
                stage.discard(webView)
                return
            }
            await webView.load(
                pictures: [:], title: "", text: "", library: model.library
            )
            guard !Task.isCancelled, sheet == nil, opened == nil else {
                stage.discard(webView)
                return
            }
            stage.release(webView)
            webView.focusesTitle = true
            swipe.settle(open: true)
            forward = nil
            isSearching = false
            withAnimation(.smooth(duration: 0.18)) {
                opened = .new(UUID(), initialTag: tag, webView: webView, created: nil)
            }
        }
    }

    private func togglePin(_ entry: LibraryEntry) {
        Task {
            if await model.setPinned(!entry.isPinned, entry) {
                toast.show(entry.isPinned ? "Unpinned" : "Pinned", symbol: entry.isPinned ? "pin.slash" : "pin")
            } else {
                toast.show(entry.isPinned ? "Could not unpin" : "Could not pin", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func movePin(_ entry: LibraryEntry, after previous: LibraryEntry?, before next: LibraryEntry?) {
        Task {
            if await !model.movePin(entry, after: previous, before: next) {
                toast.show("Could not move", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func moveTag(_ tag: String, after previous: String?, before next: String?) {
        Task {
            if await !model.moveTag(tag, after: previous, before: next) {
                toast.show("Could not move", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func delete(_ entry: LibraryEntry) {
        Task {
            if await model.delete(entry) {
                closeBeside(holding: [entry.id])
                selected.remove(entry.id)
                if forward?.entry.id == entry.id {
                    forward = nil
                }
                toast.show("Deleted", symbol: "trash")
            } else {
                toast.show("Could not delete", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func toggleSelect(_ id: Item.ID) {
        if selected.contains(id) {
            selected.remove(id)
            if selected.isEmpty {
                isTagPickerOpen = false
            }
        } else {
            selected.insert(id)
        }
    }

    private func selectAll() {
        let ids = (entries + similar).map(\.id).filter { !progress.loading.contains($0) }
        selected = Set(ids)
    }

    private func clearSelection() {
        isTagPickerOpen = false
        isSelecting = false
        isDiscarding = false
        selected.removeAll()
    }

    private func leaveSelection() {
        if selected.count >= Self.discardWarning {
            isDiscarding = true
        } else {
            clearSelection()
        }
    }

    private func pruneSelection() {
        guard !selected.isEmpty else { return }
        let visible = Set(entries.map(\.id)).union(similar.map(\.id))
        let kept = selected.intersection(visible)
        if kept != selected {
            selected = kept
            if kept.isEmpty {
                isTagPickerOpen = false
                isDiscarding = false
            }
        }
    }

    private func requestDelete(_ ids: Set<Item.ID>) {
        guard !ids.isEmpty else { return }
        isTagPickerOpen = false
        if ids.count == 1 {
            deleteItems(ids)
        } else {
            pendingDelete = ids
        }
    }

    private func deleteItems(_ ids: Set<Item.ID>) {
        let count = ids.count
        Task {
            if await model.delete(ids) {
                closeBeside(holding: ids)
                selected.subtract(ids)
                if selected.isEmpty {
                    isTagPickerOpen = false
                    isSelecting = false
                }
                if let forward, ids.contains(forward.entry.id) {
                    self.forward = nil
                }
                toast.show(count == 1 ? "Deleted" : "Deleted \(count) items", symbol: "trash")
            } else {
                toast.show("Could not delete", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func toggleTag(_ ids: Set<Item.ID>, tag: String, add: Bool) {
        Task {
            let ok = add ? await model.tag(ids, with: tag) : await model.untag(ids, from: tag)
            if ok {
                toast.show(add ? "Tagged #\(tag)" : "Removed #\(tag)", symbol: "number")
            } else {
                toast.show("Could not update tag", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func copyText(_ entry: LibraryEntry) {
        let library = model.library
        Task {
            let text: String
            if entry.kind == .screen, let picture = entry.picture {
                let captured = await PreparedScreenshot.capturedText(for: entry.id, picture: picture, library: library)
                if !captured.isEmpty {
                    text = captured
                } else {
                    text = (try? await library.item(entry.id).text) ?? ""
                }
            } else {
                text = (try? await library.item(entry.id).text) ?? ""
            }
            if text.isEmpty {
                toast.show("No text to copy", symbol: "exclamationmark.triangle")
            } else {
                Clipboard.copy(text)
                toast.show("Text copied")
            }
        }
    }

    private func copyImage(_ entry: LibraryEntry) {
        guard let picture = entry.picture else { return }
        let library = model.library
        Task {
            if let image = try? await library.thumbnail(of: picture.file, maxSide: 8192) {
                Clipboard.copy(image)
                toast.show("Image copied")
            } else {
                toast.show("Could not copy image", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func copyLink(_ entry: LibraryEntry) {
        guard let link = entry.link else { return }
        Clipboard.copy(link.absoluteString)
        toast.show("Link copied")
    }

    private func createAndApplyTag(_ raw: String, to ids: Set<Item.ID>) {
        let name = TagNames.draft(raw)
        guard !name.isEmpty else { return }
        toggleTag(ids, tag: name, add: true)
    }

    private func openSettingsIfPending() {
        guard settings.consume() else { return }
        opening?.cancel()
        clearSelection()
        sheet = .settings
    }

    private func openItemIfPending() {
        if let query = openItem.consumeQuery() {
            opening?.cancel()
            clearSelection()
            sheet = nil
            if opened != nil {
                swipe.release()
                opened = nil
            }
            model.search(query)
            isSearchOpen = true
        }
        guard let id = openItem.consume() else { return }
        opening?.cancel()
        clearSelection()
        sheet = nil
        if opened?.entry?.id == id {
            return
        }
        if opened != nil {
            swipe.release()
            opened = nil
        }
        let library = model.library
        opening = Task {
            guard let item = try? await library.item(id) else { return }
            let pictures = await LibraryModel.pictures(of: [id], in: library)
            guard !Task.isCancelled else { return }
            let entry = LibraryEntry(item: item, snippet: "", picture: pictures[id])
            open(entry)
        }
    }

    private func closeSheet() {
        opening?.cancel()
        sheet = nil
    }

    private func isShowing(_ entry: LibraryEntry) -> Bool {
        if case .screenshot(let prepared) = sheet {
            prepared.entry.id == entry.id
        } else {
            false
        }
    }

    @ViewBuilder private func content(of sheet: Sheet) -> some View {
        switch sheet {
        case .screenshot(let prepared):
            let entry = prepared.entry
            let picture = prepared.picture
            ScreenshotSheet(
                library: model.library, prepared: prepared, tag: model.picked, close: closeSheet,
                pick: { tag in
                    closeSheet()
                    closeAndShow(tagged: tag)
                },
                createNote: {
                    model.holdUpdates()
                    do {
                        let note = try await model.note(from: picture, of: entry)
                        guard isShowing(entry), let article = await prepareArticle(for: note) else {
                            model.releaseUpdates()
                            return
                        }
                        guard isShowing(entry) else {
                            if let webView = article.webView {
                                EditorPool.shared.recycle(webView)
                            }
                            model.releaseUpdates()
                            return
                        }
                        closeSheet()
                        present(article, duration: 0.18)
                        model.releaseUpdates(after: .milliseconds(220))
                        toast.show("Note created", symbol: "doc.text")
                    } catch {
                        model.releaseUpdates()
                        throw error
                    }
                },
                openEditor: {
                    if opened?.entry?.id == entry.id || isBeside(entry.id) {
                        closeSheet()
                        return
                    }
                    guard isShowing(entry), let article = await prepareArticle(for: entry) else { return }
                    guard isShowing(entry) else {
                        if let webView = article.webView {
                            EditorPool.shared.recycle(webView)
                        }
                        return
                    }
                    closeSheet()
                    present(article)
                }
            )
        case .settings:
            SettingsView(river: river, close: closeSheet)
        }
    }
}
