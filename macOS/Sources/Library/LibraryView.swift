import AppKit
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

    private enum GridMode: Equatable {
        case browse(searchOpen: Bool)
        case select(items: Set<Item.ID>, tagPickerOpen: Bool)
    }

    private enum TagEdit: Equatable {
        case adding
        case renaming(String)
    }

    private enum Dialog: Equatable {
        case delete(Set<Item.ID>)
        case discardSelection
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
    @State private var tagEdit: TagEdit?
    @State private var stage = EditorStage()
    @State private var opening: Task<Void, Never>?
    @State private var gridMode: GridMode = .browse(searchOpen: false)
    @State private var barWidth: CGFloat?
    @State private var dialog: Dialog?
    @State private var searchClicks = ClickAway()
    @State private var workspace = Workspace()
    @State private var mainWidth: CGFloat = 0
    @State private var paneSettleToken = 0
    @State private var paneEscapeMonitor: Any?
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
                ForEach(Array(workspace.displayedPanes.enumerated()), id: \.element.id) { index, pane in
                    let isLifted = workspace.reorder.liftedID == pane.id
                    let isRaised = workspace.reorder.raisedID == pane.id
                    paneView(for: pane, at: index)
                        .layoutValue(key: SplitWidth.self, value: pane.width)
                        .offset(x: PaneReorder.xOffset(index: index, phase: workspace.reorder))
                        .zIndex(isRaised ? 1 : 0)
                        .transaction { transaction in
                            if isLifted {
                                transaction.animation = nil
                            }
                        }
                }
            }
            .background(Palette.page.ignoresSafeArea())
            .allowsHitTesting(!isConfirming)
            .accessibilityHidden(isConfirming)
            if let dialog {
                dialogView(dialog)
                    .background(EscapeKey(isEnabled: true) { self.dialog = nil })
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
                if model.request.query.isEmpty, case .browse(true) = gridMode {
                    gridMode = .browse(searchOpen: false)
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
        .onChange(of: workspace.panes.map(\.kept)) {
            Pane.save(workspace.panes)
        }
        .onChange(of: workspace.panes.map(\.id)) { _, next in
            guard let baseOrder = workspace.reorder.baseOrder, Set(next) != Set(baseOrder) else { return }
            switch workspace.reorder {
            case .dragging:
                cancelPaneDrag(animated: false)
            case .settling:
                clearPaneSettling()
            case .idle:
                break
            }
        }
        .onAppear {
            EditorPool.shared.prepareDeferred()
            openSettingsIfPending()
            openItemIfPending()
        }
        .task {
            await restorePanes()
        }
        .onDisappear {
            cancelPaneDrag(animated: false)
            opening?.cancel()
            searchClicks.stop()
            model.releaseUpdates()
            ImageCache.clear()
            EditorPool.shared.clear()
            river.library.releaseMemory()
        }
    }

    @ViewBuilder private func dialogView(_ dialog: Dialog) -> some View {
        switch dialog {
        case .delete(let ids):
            DeleteConfirmDialog(
                count: ids.count,
                cancel: { self.dialog = nil },
                confirm: {
                    self.dialog = nil
                    deleteItems(ids)
                }
            )
        case .discardSelection:
            ConfirmDialog(
                title: "Discard selection?",
                detail: "\(selected.count) items are selected.",
                cancelTitle: "Keep Selecting",
                confirmTitle: "Discard",
                cancel: { self.dialog = nil },
                confirm: clearSelection
            )
        }
    }

    private func paneView(for pane: Pane, at index: Int) -> some View {
        PaneSlot(
            width: pane.shownWidth,
            limit: workspace.maxWidth(of: pane.id),
            state: workspace.slotState(for: pane, at: index),
            focus: { focus(pane.id) },
            resize: { width in workspace.resize(pane.id, to: width) },
            measure: { width in measurePane(pane.id, width) },
            onDragBegan: { beginPaneDrag(of: pane.id, translation: $0) },
            onDragChanged: { movePaneDrag(of: pane.id, translation: $0) },
            onDragEnded: { endPaneDrag(of: pane.id) }
        ) {
            paneContent(for: pane, at: index)
        }
        .transition(.move(edge: pane.isLibrary ? .leading : .trailing))
    }

    @ViewBuilder private func paneContent(for pane: Pane, at index: Int) -> some View {
        switch workspace.role(for: pane, at: index) {
        case .soloLibrary, .splitLibrary:
            main
        case .soloNote(let note):
            BesidePane(
                library: model.library, note: note, tag: model.picked,
                chrome: .detail(
                    back: { returnToLibrary(from: note) },
                    moveToSide: { _, _ in showLibraryPane() },
                    closePane: nil
                ),
                isKey: workspace.isKey(pane.id),
                isEscapeOn: sheet == nil && !isConfirming,
                pick: closeAndShow(tagged:),
                openScreenshot: screenshotOpener(for: note.entry, from: .beside)
            )
        case .splitNote(let note, let showsLibraryButton):
            BesidePane(
                library: model.library, note: note, tag: model.picked,
                chrome: .beside(
                    close: { closePane(pane.id) },
                    showLibrary: showsLibraryButton ? { showLibraryPane() } : nil
                ),
                isKey: workspace.isKey(pane.id),
                isEscapeOn: sheet == nil && !isConfirming,
                pick: closeAndShow(tagged:),
                openScreenshot: screenshotOpener(for: note.entry, from: .beside)
            )
        }
    }

    private func screenshotOpener(for entry: LibraryEntry, from origin: ScreenshotOrigin) -> (() -> Void)? {
        guard entry.kind == .screen, let picture = entry.picture else { return nil }
        return { openScreenshot(entry, picture, from: origin) }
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
                        .onTapGesture { setTagPickerOpen(false) }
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
                setTagPickerOpen(false)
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
            Button("Close Tag Picker") { setTagPickerOpen(false) }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(!isTagPickerOpen || isConfirming)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Tag Selected") { setTagPickerOpen(true) }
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
            Button("New Note", action: newNote)
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!workspace.hasLibrary || !isMainKey || opened != nil || sheet != nil || isConfirming)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Undo Auto-tag") { model.undoTagAction() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!canUseGridShortcuts || !model.canUndoTag)
                .opacity(0)
                .accessibilityHidden(true)
        }
        .background(Palette.window.ignoresSafeArea())
        .frame(minHeight: 420)
        .transaction(value: workspace.panes.map(\.id)) { $0.animation = nil }
    }

    private var isMainKey: Bool {
        workspace.isMainKey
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
                    if workspace.isSplit {
                        closeLibraryButton
                    }
                }
                .padding(.horizontal, margin)
                .padding(.top, 16)
                tagRow
            } else {
                HStack(alignment: .top, spacing: 0) {
                    tagRow
                    if workspace.isSplit {
                        closeLibraryButton
                            .padding(.top, 16)
                            .padding(.trailing, margin)
                    }
                }
            }
        }
    }

    private var closeLibraryButton: some View {
        Button("Close", systemImage: "xmark") { closePane(.library) }
            .buttonStyle(.icon)
            .help("Close library")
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
                    if tagEdit == .adding {
                        TagDraftPill(
                            initial: "",
                            minWidth: 48,
                            accessibilityLabel: "New tag",
                            continuesOnSubmit: true,
                            commit: { name in
                                forward = nil
                                model.add(name)
                            },
                            cancel: { tagEdit = nil }
                        )
                        .transition(.crossfade)
                    } else {
                        Button("New tag", systemImage: "plus") { tagEdit = .adding }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.tabGlyph)
                            .help("New tag")
                            .transition(.crossfade)
                    }
                    TagBar(
                        tags: model.userTags,
                        activeTag: shown == .all ? model.request.tag : nil,
                        renaming: renamingTag,
                        autoTaggingTag: model.autoTaggingTag,
                        refreshableTag: model.refreshableTag,
                        tagUndo: model.tagUndo,
                        isModelReady: river.model == .ready,
                        tagInfo: { model.tagInfo($0) },
                        select: { navigate(kind: nil, tag: $0) },
                        beginRename: startRenaming,
                        commitRename: { tag, next in
                            tagEdit = nil
                            model.rename(tag, to: next)
                        },
                        cancelRename: { tagEdit = nil },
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
                .padding(.top, isCompact ? 10 : 16)
                .padding(.bottom, isCompact ? 8 : 16)
                .animation(.bar, value: tagEdit == .adding)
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
                if let tag, tagEdit != .adding {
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
        tagEdit = .renaming(tag)
    }

    private var renamingTag: String? {
        if case .renaming(let tag) = tagEdit { tag } else { nil }
    }

    private var isCompact: Bool {
        mainWidth > 0 && mainWidth < LibraryGrid.Presentation.Grid.compactWidth
    }

    private var margin: CGFloat {
        isCompact ? LibraryGrid.Presentation.Grid.compact.margin : Self.margin
    }

    private var canUseGridShortcuts: Bool {
        isMainKey && opened == nil && sheet == nil && !isSearching && tagEdit == nil && !isTagPickerOpen && !isConfirming
    }

    private var selected: Set<Item.ID> {
        if case .select(let items, _) = gridMode { items } else { [] }
    }

    private var isPicking: Bool {
        if case .select = gridMode { true } else { false }
    }

    private var isTagPickerOpen: Bool {
        if case .select(_, true) = gridMode { true } else { false }
    }

    private var isSearchOpen: Bool {
        if case .browse(true) = gridMode { true } else { false }
    }

    private var selectedEntries: [LibraryEntry] {
        guard !selected.isEmpty else { return [] }
        return (entries + similar).filter { selected.contains($0.id) }
    }

    private var isConfirming: Bool {
        dialog != nil
    }

    private func setTagPickerOpen(_ open: Bool) {
        guard case .select(let items, _) = gridMode else { return }
        gridMode = .select(items: items, tagPickerOpen: open && !items.isEmpty)
    }

    private var bottomBar: some View {
        VStack(spacing: Toolbar.gap) {
            if isTagPickerOpen {
                SelectionTagPicker(
                    tags: model.userTags,
                    selected: selectedEntries,
                    toggle: { tag, add in toggleTag(selected, tag: tag, add: add) },
                    create: { tag in createAndApplyTag(tag, to: selected) },
                    close: { setTagPickerOpen(false) }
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
                            toggleTagPicker: { setTagPickerOpen(!isTagPickerOpen) },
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
                        ToolButton(symbol: "checkmark.circle", help: "Select items") {
                            gridMode = .select(items: [], tagPickerOpen: false)
                        }
                        .toolbarGroup()
                    }
                }
                if !isPicking {
                    ToolButton(symbol: "gearshape", help: "Settings (⌘,)") { sheet = .settings }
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
        let wasOpen = isSearchOpen
        dialog = nil
        gridMode = .browse(searchOpen: true)
        if wasOpen {
            isSearching = true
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
            selected: selected, isSelecting: isPicking, userTags: model.userTags,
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
            chrome: .detail(
                back: goBack,
                moveToSide: { entry, caret in keepBeside(entry, caret: caret) },
                closePane: workspace.isSplit ? { closePane(.library) } : nil
            ),
            isEscapeOn: opened != nil && sheet == nil && !isConfirming,
            isKey: isMainKey,
            pick: closeAndShow(tagged:),
            onCreated: { created in
                if case .new(let id, let tag, let webView, _) = opened, id == page.id {
                    opened = .new(id, initialTag: tag, webView: webView, created: created)
                }
            },
            openScreenshot: page.entry.flatMap { screenshotOpener(for: $0, from: .page) }
        )
        .id(page.id)
    }

    private func closeAndShow(tagged tag: String) {
        if !workspace.hasLibrary {
            cancelPaneDrag(animated: false)
            clearPaneSettling()
            withAnimation(.smooth(duration: 0.26)) {
                workspace.showLibrary(replaceSolo: true)
            }
        } else if opened != nil {
            opening?.cancel()
            model.releaseUpdates()
            swipe.release()
            withAnimation(.smooth(duration: 0.26)) {
                opened = nil
            }
            _ = workspace.focus(.library)
        } else {
            _ = workspace.focus(.library)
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
        workspace.containsNote(id)
    }

    private func focus(_ pane: PaneID) {
        guard !isConfirming, workspace.focus(pane) else { return }
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    private func openBeside(_ entry: LibraryEntry) {
        opening?.cancel()
        if forward?.entry.id == entry.id {
            forward = nil
        }
        withAnimation(.smooth(duration: 0.26)) {
            workspace.place(entry)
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
            workspace.place(entry, caret: caret)
        }
    }

    private func closePane(_ id: PaneID) {
        guard workspace.isSplit else { return }
        cancelPaneDrag(animated: false)
        clearPaneSettling()
        if id == .library {
            opening?.cancel()
            model.releaseUpdates()
            swipe.release()
            forward = nil
            opened = nil
        }
        withAnimation(.smooth(duration: 0.26)) {
            _ = workspace.close(id)
        }
    }

    private func returnToLibrary(from note: BesideNote) {
        cancelPaneDrag(animated: false)
        clearPaneSettling()
        forward = ForwardPage(id: UUID(), entry: note.entry)
        withAnimation(.smooth(duration: 0.26)) {
            workspace.returnToLibrary()
        }
    }

    private func showLibraryPane() {
        if workspace.hasLibrary {
            focus(.library)
            return
        }
        cancelPaneDrag(animated: false)
        clearPaneSettling()
        withAnimation(.smooth(duration: 0.26)) {
            workspace.showLibrary()
        }
    }

    private func closeBeside(holding ids: Set<Item.ID>) {
        guard workspace.panes.contains(where: { pane in
            pane.note.map { ids.contains($0.entry.id) } ?? false
        }) else { return }
        cancelPaneDrag(animated: false)
        clearPaneSettling()
        _ = workspace.removeNotes(holding: ids)
    }

    private func measurePane(_ id: PaneID, _ width: CGFloat) {
        if id == .library, mainWidth != width {
            mainWidth = width
        }
        workspace.measure(id, width)
    }

    private func beginPaneDrag(of id: PaneID, translation: CGFloat) {
        guard !workspace.reorder.isActive, !isConfirming, sheet == nil else { return }
        guard let drag = PaneReorder.begin(id: id, panes: workspace.panes, translation: translation) else { return }
        workspace.reorder = .dragging(drag)
        installPaneEscapeMonitor()
    }

    private func movePaneDrag(of id: PaneID, translation: CGFloat) {
        guard case .dragging(var current) = workspace.reorder, current.id == id else { return }
        let changed = PaneReorder.update(&current, translation: translation)
        if changed {
            withAnimation(PaneReorder.animation) {
                workspace.reorder = .dragging(current)
            }
        } else {
            workspace.reorder = .dragging(current)
        }
    }

    private func endPaneDrag(of id: PaneID) {
        guard case .dragging(let current) = workspace.reorder, current.id == id else { return }
        removePaneEscapeMonitor()
        paneSettleToken += 1
        let token = paneSettleToken
        let targetOffset = current.slots[current.place] - current.homeX[current.origin]
        let nextSettling = PaneReorder.Settle(
            id: current.id,
            origin: current.origin,
            baseOrder: current.baseOrder,
            widths: current.widths,
            place: current.place,
            targetOffset: targetOffset
        )
        withAnimation(PaneReorder.animation, completionCriteria: .removed) {
            workspace.reorder = .settling(nextSettling)
        } completion: {
            guard paneSettleToken == token else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if current.place != current.origin {
                    workspace.commitOrder(from: current.origin, to: current.place, widths: current.widths)
                }
                workspace.reorder = .idle
            }
        }
    }

    private func cancelPaneDrag(animated: Bool) {
        guard case .dragging(let current) = workspace.reorder else { return }
        removePaneEscapeMonitor()
        if animated {
            paneSettleToken += 1
            let token = paneSettleToken
            let nextSettling = PaneReorder.Settle(
                id: current.id,
                origin: current.origin,
                baseOrder: current.baseOrder,
                widths: current.widths,
                place: current.origin,
                targetOffset: 0
            )
            withAnimation(PaneReorder.animation, completionCriteria: .removed) {
                workspace.reorder = .settling(nextSettling)
            } completion: {
                guard paneSettleToken == token else { return }
                clearPaneSettling()
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                workspace.reorder = .idle
            }
        }
    }

    private func clearPaneSettling() {
        paneSettleToken += 1
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if case .settling = workspace.reorder {
                workspace.reorder = .idle
            }
        }
    }

    private func installPaneEscapeMonitor() {
        removePaneEscapeMonitor()
        paneEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            cancelPaneDrag(animated: true)
            return nil
        }
    }

    private func removePaneEscapeMonitor() {
        if let paneEscapeMonitor {
            NSEvent.removeMonitor(paneEscapeMonitor)
        }
        paneEscapeMonitor = nil
    }

    private func restorePanes() async {
        let saved = Pane.saved().prefix(BesideNote.limit + 1)
        guard !workspace.isSplit, workspace.hasLibrary, !saved.isEmpty else { return }
        let itemIDs = saved.compactMap { kept -> Item.ID? in
            if case .note(let id) = kept.kind { id } else { nil }
        }
        let library = model.library
        let pictures = await LibraryModel.pictures(of: itemIDs, in: library)
        var restored: [Pane] = []
        var hasSavedLibrary = false
        var noteCount = 0
        for kept in saved {
            switch kept.kind {
            case .library:
                guard !hasSavedLibrary else { continue }
                hasSavedLibrary = true
                var pane = Pane.library
                pane.width = kept.width
                restored.append(pane)
            case .note(let id):
                guard noteCount < BesideNote.limit, id != opened?.entry?.id,
                      let item = try? await library.item(id)
                else { continue }
                noteCount += 1
                let entry = LibraryEntry(item: item, snippet: "", picture: pictures[id])
                restored.append(Pane.note(BesideNote(entry: entry), width: kept.width))
            }
        }
        if !hasSavedLibrary && restored.count == 1 {
            restored.insert(.library, at: 0)
        }
        workspace.restore(restored)
    }

    private func edit(_ entry: LibraryEntry) {
        if workspace.focusNote(entry.id) {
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
        _ = workspace.focus(.library)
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
                _ = workspace.focus(.library)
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
                if case .select(var items, let open) = gridMode {
                    items.remove(entry.id)
                    gridMode = .select(items: items, tagPickerOpen: open && !items.isEmpty)
                }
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
        var items = selected
        var open = isTagPickerOpen
        if items.contains(id) {
            items.remove(id)
            if items.isEmpty {
                open = false
            }
        } else {
            items.insert(id)
        }
        gridMode = .select(items: items, tagPickerOpen: open)
    }

    private func selectAll() {
        let ids = Set((entries + similar).map(\.id).filter { !progress.loading.contains($0) })
        gridMode = .select(items: ids, tagPickerOpen: isTagPickerOpen)
    }

    private func clearSelection() {
        if dialog == .discardSelection {
            dialog = nil
        }
        if case .select = gridMode {
            gridMode = .browse(searchOpen: isSearching || !model.request.query.isEmpty)
        }
    }

    private func leaveSelection() {
        if selected.count >= Self.discardWarning {
            dialog = .discardSelection
        } else {
            clearSelection()
        }
    }

    private func pruneSelection() {
        guard case .select(let items, let open) = gridMode, !items.isEmpty else { return }
        let visible = Set(entries.map(\.id)).union(similar.map(\.id))
        let kept = items.intersection(visible)
        if kept != items {
            if kept.isEmpty, dialog == .discardSelection {
                dialog = nil
            }
            gridMode = .select(items: kept, tagPickerOpen: open && !kept.isEmpty)
        }
    }

    private func requestDelete(_ ids: Set<Item.ID>) {
        guard !ids.isEmpty else { return }
        setTagPickerOpen(false)
        if ids.count == 1 {
            deleteItems(ids)
        } else {
            dialog = .delete(ids)
        }
    }

    private func deleteItems(_ ids: Set<Item.ID>) {
        let count = ids.count
        Task {
            if await model.delete(ids) {
                closeBeside(holding: ids)
                if case .select(var items, let open) = gridMode {
                    items.subtract(ids)
                    if items.isEmpty {
                        gridMode = .browse(searchOpen: !model.request.query.isEmpty)
                    } else {
                        gridMode = .select(items: items, tagPickerOpen: open)
                    }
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
            if !workspace.hasLibrary {
                showLibraryPane()
            }
            if opened != nil {
                swipe.release()
                opened = nil
            }
            _ = workspace.focus(.library)
            model.search(query)
            gridMode = .browse(searchOpen: true)
        }
        guard let id = openItem.consume() else { return }
        opening?.cancel()
        clearSelection()
        sheet = nil
        if workspace.focusNote(id) {
            return
        }
        if !workspace.hasLibrary {
            cancelPaneDrag(animated: false)
            clearPaneSettling()
            workspace.showLibrary(replaceSolo: true)
        }
        if opened?.entry?.id == id {
            _ = workspace.focus(.library)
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
