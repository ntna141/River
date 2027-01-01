import AppKit
import RiverDesign
import RiverEditor
import RiverGrid
import RiverImages
import RiverLibrary
import RiverMacCapture
import RiverPanes
import RiverUI
import SwiftUI

struct LibraryView: View {
    private struct TagTarget {
        var ids: Set<Item.ID> = []
        var card = CGRect.zero
    }

    private static let margin: CGFloat = 32
    private static let detailBarHeight: CGFloat = 56
    nonisolated private static let swipeSpace = "library-swipe"

    let river: River
    let progress: CatchProgress
    let settings: SettingsRequest
    let request: LibraryRequest
    let isCovered: Bool
    @Environment(Updater.self) private var updates
    @Environment(CaptureTour.self) private var tour
    @Environment(\.displayScale) private var displayScale
    @Environment(\.importQueue) private var imports
    @State private var model: LibraryModel
    @State private var toast = Toast()
    @State private var pages = LibraryPages()
    @State private var swipe = SwipeProgress()
    @State private var tagBarRegion = HorizontalScrollRegion()
    @State private var isMatchesExpanded = false
    @State private var stage = EditorStage()
    @State private var screen = LibraryScreen()
    @State private var isSearchOpen = false
    @State private var tagTarget = TagTarget()
    @State private var isDropping = false
    @State private var barWidth: CGFloat?
    @State private var windowWidth: CGFloat = 0
    @State private var besideDocuments: [Item.ID: CaptureSession] = [:]
    @State private var searchClicks = ClickAway()
    private var panes = PaneModel<BesideNote>()
    @AppStorage(PreferenceKey.librarySide) private var librarySide = PaneEdge.trailing
    @FocusState private var isSearching: Bool

    init(river: River, progress: CatchProgress, settings: SettingsRequest, request: LibraryRequest, isCovered: Bool) {
        self.river = river
        self.progress = progress
        self.settings = settings
        self.request = request
        self.isCovered = isCovered
        _model = State(initialValue: LibraryModel(library: river.library))
    }

    var body: some View {
        ZStack {
            PaneStack(panes, canReorder: !isBlocked, focus: focus) { pane, index in
                paneContent(for: pane, at: index)
            }
            .background(Palette.page.ignoresSafeArea())
            .disabled(isOutOfReach)
            .allowsHitTesting(!isConfirming && !isOutOfReach)
            .accessibilityHidden(isConfirming || isOutOfReach)
            if let question = screen.question {
                dialogView(question)
                    .background(EscapeKey(isEnabled: true) { screen.dismissQuestion() })
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .animation(.easeOut(duration: 0.14), value: isConfirming)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .background { closeSplitKey(isEnabled: pages.page == nil) }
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
        .onChange(of: model.isSearchingMeaning) { pruneSelection() }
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
        .sheet(item: $pages.sheet) { shown in
            content(of: shown)
                .background(OutsideClick { pages.closeSheet() })
                .presentationSizing(.fitted)
        }
        .environment(toast)
        .fileImporter(isPresented: $screen[isShowing: .importing], allowedContentTypes: [.item], allowsMultipleSelection: true) { picked in
            if case .success(let files) = picked {
                importFiles(files)
            }
        }
        .focusedSceneValue(settings)
        .onChange(of: isCovered) {
            if isCovered {
                screen.dismissQuestion()
                screen.closePanel()
            }
        }
        .onChange(of: tour.step) { old, step in
            guard tour.writing == nil else { return }
            showWholeLibrary()
            if old == .editor, step == .open, let item = tour.item {
                openItem(item)
            }
        }
        .onChange(of: pages.page?.id) { screen.closePanel() }
        .onChange(of: pages.sheet?.id) { _, sheet in
            screen.closePanel()
            tour.isItemOpen = sheet != nil
        }
        .onChange(of: pages.forward?.id) { _, next in
            swipe.canForwardPage = next != nil
        }
        .onChange(of: settings.opens) {
            openSettingsIfPending()
        }
        .onChange(of: request.count) {
            answerRequest()
        }
        .onChange(of: librarySide) { _, side in
            panes.moveHome(to: side)
        }
        .onChange(of: panes.layout) { _, layout in
            besideDocuments = besideDocuments.filter { panes.contains($0.key) }
            layout.save()
        }
        .onChange(of: Set(besideDocuments.keys)) { _, ids in
            UserDefaults.standard.set(ids.map(\.rawValue).sorted(), forKey: PreferenceKey.besideDocuments)
        }
        .onAppear {
            MarkdownEditor.warmUp()
            openSettingsIfPending()
            answerRequest()
        }
        .task {
            await restorePanes()
        }
        .onDisappear {
            pages.stopLoading()
            searchClicks.stop()
            model.releaseUpdates()
            ImageCache.clear()
            MarkdownEditor.releaseMemory()
            river.library.releaseMemory()
        }
    }

    @ViewBuilder private func dialogView(_ question: LibraryScreen.Question) -> some View {
        switch question {
        case .delete(let ids):
            DeleteConfirmDialog(
                count: ids.count,
                cancel: { screen.dismissQuestion() },
                confirm: { deleteItems(screen.confirmDelete()) }
            )
        case .deleteTag(let tag):
            TagDeleteDialog(tag: tag, cancel: { screen.dismissQuestion() }) {
                if let tag = screen.confirmTagDelete() {
                    model.remove(tag)
                }
            }
        case .discard:
            ConfirmDialog(
                title: "Discard selection?",
                detail: "\(screen.items.count) items are selected.",
                cancelTitle: "Keep Selecting",
                confirmTitle: "Discard",
                cancel: { screen.dismissQuestion() },
                confirm: clearSelection
            )
        }
    }

    @ViewBuilder private func paneContent(for pane: Pane<BesideNote>, at index: Int) -> some View {
        switch pane.side {
        case nil:
            main
        case let note?:
            BesidePane(
                library: model.library, note: note, document: besideDocuments[note.id], tag: model.picked,
                chrome: sideChrome(for: note, in: pane.id, at: index),
                isKey: panes.isKey(pane.id), focusCount: pane.focusCount,
                isEscapeOn: !isBlocked,
                pick: closeAndShow(tagged:),
                delete: deleteOpen,
                openCapture: captureOpener(for: note.entry, from: .beside)
            )
        }
    }

    private func sideChrome(for note: BesideNote, in pane: PaneID, at index: Int) -> ArticleView.Chrome {
        if panes.isSplit {
            .beside(pane: buttons(for: pane), showLibrary: opensLibrary(at: index) ? { showLibraryPane() } : nil)
        } else {
            .detail(back: { returnToLibrary(from: note) }, moveToSide: { _, _ in splitAgain() }, pane: nil)
        }
    }

    private func buttons(for pane: PaneID) -> PaneButtons {
        let isCorner = panes.ids.last == pane
        let closesSplit = isCorner && pane == .home && panes.ids.count == 2
        return PaneButtons(
            close: closesSplit ? nil : { closePane(pane) },
            corner: isCorner ? PaneButtons.Corner(inset: ArticleView.gutter(in: windowWidth), unsplit: closeSplit) : nil
        )
    }

    private func opensLibrary(at index: Int) -> Bool {
        !panes.hasHome && index == (librarySide == .leading ? 0 : panes.ids.count - 1)
    }

    private func captureOpener(for entry: LibraryEntry, from origin: LibraryPages.CaptureOrigin) -> (() -> Void)? {
        guard entry.kind.isCapture else { return nil }
        return { openCapture(entry, from: origin) }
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
                if screen.panel == .selectionTags || screen.panel == .add {
                    Color.clear
                        .contentShape(.rect)
                        .onTapGesture { screen.closePanel() }
                }
            }
            .overlay(alignment: .bottom) {
                bottomBar
            }
            .overlay {
                filterSwipeIndicator
            }
            .overlay {
                if isDropping {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Palette.ink.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        .padding(10)
                        .allowsHitTesting(false)
                }
            }
            .background(Palette.window.ignoresSafeArea())
            .dropDestination(for: URL.self) { dropped, _ in
                guard !isCovered else { return false }
                let files = dropped.filter(\.isFileURL)
                importFiles(files)
                return !files.isEmpty
            } isTargeted: {
                isDropping = $0 && !isCovered
            }
            .allowsHitTesting(pages.page == nil)
            .accessibilityHidden(pages.page != nil)
            if let page = pages.page ?? (swipe.isForwarding ? pages.forwardPage : nil) {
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
                    direction == .back ? pages.page != nil : pages.forward != nil
                },
                strip: pages.page == nil ? tagBarRegion : HorizontalScrollRegion(),
                progress: swipe,
                scrollsSideways: { view, point, direction in
                    (view as? GridCardView)?.canScrollTags(at: point, forward: direction == .forward) ?? false
                },
                finish: finishSwipe, go: { $0 == .back ? goBack() : goForward() }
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
                .disabled(pages.page != nil || !isMainKey)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Select All", action: selectAll)
                .keyboardShortcut("a", modifiers: .command)
                .disabled(!canUseGridShortcuts || (entries.isEmpty && similar.isEmpty))
                .opacity(0)
                .accessibilityHidden(true)
            EscapeKey(isEnabled: screen.panel == .selectionTags || (screen.panel == .add && isMainKey)) {
                screen.closePanel()
            }
            EscapeKey(isEnabled: canUseGridShortcuts && screen.isSelecting, action: clearSelection)
            EscapeKey(isEnabled: canUseGridShortcuts && !screen.isSelecting && model.canUndoTag) {
                model.clearTagUndo()
            }
            Button("Clear Selection", action: clearSelection)
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(!canUseGridShortcuts || !screen.isSelecting)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Close Tag Picker") { screen.close(.selectionTags) }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(screen.panel != .selectionTags)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Tag Selected") { screen.open(.selectionTags) }
                .keyboardShortcut("t", modifiers: [])
                .disabled(!canUseGridShortcuts || !screen.isSelecting)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Delete Selected") { requestDelete(screen.items) }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(!canUseGridShortcuts || !screen.isSelecting)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Delete Selected with Command") { requestDelete(screen.items) }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!canUseGridShortcuts || !screen.isSelecting)
                .opacity(0)
                .accessibilityHidden(true)
            Button("New Note", action: newNote)
                .keyboardShortcut("n", modifiers: .command)
                .disabled(!panes.hasHome || !isMainKey || pages.page != nil || isBlocked)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Undo", action: undo)
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!canUseGridShortcuts || !(model.canUndoTag || toast.undo != nil))
                .opacity(0)
                .accessibilityHidden(true)
        }
        .background(Palette.window.ignoresSafeArea())
        .frame(minHeight: 420)
        .transaction(value: panes.ids) { $0.animation = nil }
    }

    private var isMainKey: Bool {
        panes.isHomeKey
    }

    private var shown: LibraryTab {
        LibraryTab(kind: model.request.kind)
    }

    private var actions: ItemActions<LibraryModel> {
        ItemActions(store: model, toast: toast)
    }

    private var entries: [LibraryEntry] {
        model.entries
    }

    private var similar: [LibraryEntry] {
        model.similar
    }

    private var canSwipeBack: Bool {
        !isBlocked && (pages.page != nil || model.canGoBackFilter)
    }

    private var canSwipeForward: Bool {
        !isBlocked && pages.page == nil && (pages.forward != nil || model.canGoForwardFilter)
    }

    @ViewBuilder private var filterSwipeIndicator: some View {
        let amount = swipe.hintAmount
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
                HStack(spacing: 14) {
                    ViewThatFits(in: .horizontal) {
                        libraryTabs
                        ScrollView(.horizontal, showsIndicators: false) { libraryTabs }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    headerButtons
                }
                .padding(.leading, margin)
                .padding(.trailing, headerInset)
                .padding(.top, 16)
                tagRow
            } else {
                HStack(alignment: .top, spacing: 0) {
                    tagRow
                    headerButtons
                        .padding(.top, 16)
                        .padding(.trailing, headerInset)
                }
            }
        }
    }

    private var libraryTabs: some View {
        HStack(spacing: 6) {
            ForEach(LibraryTab.allCases) { tab($0.rawValue, kind: $0, tag: nil) }
        }
    }

    private var homeButtons: PaneButtons? {
        panes.isSplit ? buttons(for: .home) : nil
    }

    private var headerInset: CGFloat {
        homeButtons?.corner?.inset ?? margin
    }

    private var headerButtons: some View {
        HStack(spacing: 8) {
            Button("Settings", systemImage: "gearshape") {
                pages.sheet = .settings
            }
            .buttonStyle(.icon(isFilled: false, font: .system(size: 14, weight: .medium)))
            .help("Settings (⌘,)")
            if let homeButtons {
                PaneControls(buttons: homeButtons, closeHelp: "Close library")
            }
        }
    }

    private var tagRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if !isCompact {
                        ForEach(LibraryTab.allCases) { tab($0.rawValue, kind: $0, tag: nil) }
                        Rectangle()
                            .fill(Palette.faint)
                            .frame(width: 1, height: 14)
                            .padding(.horizontal, 6)
                    }
                    if screen.naming == .newTag {
                        TagDraftPill(
                            initial: "",
                            minWidth: 48,
                            accessibilityLabel: "New tag",
                            commit: { name in
                                screen.naming = nil
                                pages.clearForward()
                                model.add(name)
                            },
                            cancel: { screen.naming = nil }
                        )
                        .transition(.crossfade)
                    } else {
                        Button("New tag", systemImage: "plus") { screen.naming = .newTag }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.tabGlyph)
                            .help("New tag")
                            .transition(.crossfade)
                    }
                    TagBar(
                        tags: model.userTags,
                        activeTag: shown == .all ? model.request.tag : nil,
                        renaming: screen.renaming,
                        autoTaggingTag: model.autoTaggingTag,
                        refreshableTag: model.refreshableTag,
                        tagUndo: model.tagUndo,
                        isModelReady: river.model == .ready,
                        tagInfo: { model.tagInfo($0) },
                        select: togglePick,
                        beginRename: startRenaming,
                        commitRename: { tag, next in
                            screen.naming = nil
                            model.rename(tag, to: next)
                        },
                        cancelRename: { screen.naming = nil },
                        autoTag: {
                            pages.clearForward()
                            model.autoTag($0)
                        },
                        refreshAutoTag: {
                            pages.clearForward()
                            model.refreshAutoTag($0)
                        },
                        removeAutoTags: { model.removeAutoTags(from: $0) },
                        undoTagAction: { model.undoTagAction() },
                        hoverUndo: { model.setUndoHovered($0) },
                        deleteTag: { screen.requestDelete(tag: $0) },
                        move: actions.moveTag,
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
                .animation(.bar, value: screen.naming == .newTag)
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
                if let tag, screen.naming != .newTag {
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
        pages.clearForward()
        model.navigate(kind: kind, tag: tag)
    }

    private func togglePick(_ tag: String) {
        pages.clearForward()
        model.togglePick(tag)
    }

    private func startRenaming(_ tag: String) {
        navigate(kind: nil, tag: tag)
        screen.naming = .renaming(tag)
    }

    private var isCompact: Bool {
        panes.homeWidth > 0 && panes.homeWidth < LibraryGrid.Presentation.Grid.compactWidth
    }

    private var margin: CGFloat {
        isCompact ? LibraryGrid.Presentation.Grid.compact.margin : Self.margin
    }

    private var canUseGridShortcuts: Bool {
        isMainKey && pages.page == nil && !isBlocked && !isSearching && screen.isIdle
    }

    private var selectedEntries: [LibraryEntry] {
        guard screen.isSelecting else { return [] }
        return (entries + similar).filter { screen.items.contains($0.id) }
    }

    private var isConfirming: Bool {
        screen.question != nil
    }

    private var isOutOfReach: Bool {
        isCovered && tour.writing == nil
    }

    private var isBlocked: Bool {
        pages.sheet != nil || isConfirming || isCovered
    }

    private var bottomBar: some View {
        VStack(spacing: Toolbar.gap) {
            FailedImports { pages.showSettings() }
            if screen.panel == .selectionTags {
                SelectionTagPicker(
                    tags: model.userTags,
                    selected: selectedEntries,
                    toggle: { tag, add in actions.toggleTag(screen.items, tag: tag, add: add) },
                    create: { tag in createAndApplyTag(tag, to: screen.items) },
                    close: { screen.close(.selectionTags) }
                )
                .floating()
                .transition(.bar())
            }
            HStack(spacing: Toolbar.gap) {
                MorphingBar(screen.isSelecting) {
                    if screen.isSelecting {
                        SelectionToolbar(
                            count: screen.items.count,
                            isTagPickerOpen: screen.panel == .selectionTags,
                            toggleTagPicker: { screen.toggle(.selectionTags) },
                            deleteSelected: { requestDelete(screen.items) },
                            clearSelection: nil
                        )
                        .frame(width: barWidth)
                    } else {
                        SearchGroup(isEmpty: model.request.query.isEmpty, clear: { model.search("") }, focus: startSearch) {
                            searchField
                        } status: {
                            LibrarySearchStatus(river: river, count: model.request.isSearch ? entries.count + similar.count : nil)
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
                    }
                }
                MorphingBar(screen.isSelecting) {
                    if screen.isSelecting {
                        ToolButton(symbol: "xmark", help: "Stop selecting (esc)", action: clearSelection)
                            .toolbarGroup()
                    } else {
                        ToolButton(symbol: "plus", help: "Add", isActive: screen.panel == .add) { screen.toggle(.add) }
                            .toolbarGroup()
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    addPanel
                }
                if let version = updates.availableVersion {
                    ToolButton(symbol: "arrow.down.circle", help: "Update to River \(version)") { updates.install() }
                        .toolbarGroup()
                        .transition(.bar())
                }
            }
        }
        .confirming(toast)
        .padding(.horizontal, 16)
        .padding(.bottom, 20)
        .animation(.bar, value: screen.isSelecting)
        .animation(.bar, value: screen.panel == .selectionTags)
        .animation(.bar, value: updates.availableVersion)
    }

    private func importFiles(_ files: [URL]) {
        if let imports {
            actions.importFiles(files, with: imports)
        }
    }

    private var addPanel: some View {
        ZStack(alignment: .bottomTrailing) {
            if screen.panel == .add {
                AddPanel(
                    importFiles: { screen.open(.importing) },
                    saveLink: { url in
                        screen.closePanel()
                        if let imports {
                            actions.saveLink(url, with: imports)
                        }
                    },
                    newNote: newNote,
                    close: { screen.close(.add) }
                )
                .transition(.bar(from: .bottomTrailing))
            }
        }
        .fixedSize()
        .padding(.bottom, Toolbar.barHeight + Toolbar.gap)
        .animation(.bar, value: screen.panel == .add)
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
        screen.closePanel()
        screen.dismissQuestion()
        screen.clear()
        isSearchOpen = true
        if wasOpen {
            Task { isSearching = true }
        }
    }

    private func tab(_ title: String, kind: LibraryTab, tag: String?) -> some View {
        Button(title) {
            if let tag, !model.isSource(tag), NSApp.currentEvent?.clickCount == 2 {
                startRenaming(tag)
                return
            }
            if let tag {
                togglePick(tag)
            } else {
                navigate(kind: kind.kind, tag: nil)
            }
        }
        .buttonStyle(.tab(isOn: shown == kind && model.picked == tag))
    }

    private var grid: some View {
        LibraryGrid(
            list: EntryList(model, selected: screen.items, isMatchesExpanded: isMatchesExpanded),
            actions: cardActions,
            fetchImage: { [library = model.library] file, maxSide in try? await library.thumbnail(of: file, maxSide: maxSide) },
            loading: progress.loading,
            isSelecting: screen.isSelecting,
            openBeside: openBeside,
            clearSelection: leaveSelection,
            move: actions.movePin,
            dragging: { $0 ? model.holdUpdates() : model.releaseUpdates() },
            deleteSelected: requestDelete,
            newTag: { ids, card in
                tagTarget = TagTarget(ids: ids, card: card)
                screen.open(.cardTags)
            },
            create: showsNewNote && !isCompact ? { newNote() } as () -> Void : nil,
            pointed: tour.step == .open ? tour.item : nil,
            movePointed: { tour.place = $0 }
        )
        .popover(isPresented: $screen[isShowing: .cardTags], attachmentAnchor: .rect(.rect(tagTarget.card)), arrowEdge: .trailing) {
            SelectionTagPicker(
                tags: model.userTags,
                selected: (entries + similar).filter { tagTarget.ids.contains($0.id) },
                startsWithNewTag: true,
                toggle: { tag, add in actions.toggleTag(tagTarget.ids, tag: tag, add: add) },
                create: { tag in createAndApplyTag(tag, to: tagTarget.ids) },
                close: { screen.close(.cardTags) }
            )
            .frostedPopover()
        }
        .overlay(alignment: .topLeading) {
            if let failure = model.failure {
                LoadFailure(failure)
                    .padding(.horizontal, margin)
                    .padding(.top, 70)
            }
        }
        .overlay {
            if model.isEmpty {
                EmptyNotice(model.request, alignment: .center)
                    .padding(.horizontal, margin)
            }
        }
    }

    private var cardActions: EntryActions {
        var cards = EntryActions(actions, open: open, pick: togglePick) { deleteItems([$0.id]) }
        cards.toggleSelect = toggleSelect
        cards.loadMore = model.loadMore
        cards.toggleMatches = { isMatchesExpanded.toggle() }
        return cards
    }

    private var showsNewNote: Bool {
        model.isLoaded && model.failure == nil && !model.request.isSearch && (shown == .all || shown == .notes)
    }

    private func detail(_ page: LibraryPage) -> some View {
        let chrome = ArticleView.Chrome.detail(
            back: goBack,
            moveToSide: { entry, caret in keepBeside(entry, caret: caret) },
            pane: homeButtons
        )
        return Group {
            if let document = page.document {
                DocumentView(
                    document, tag: model.picked, chrome: chrome, isKey: isMainKey,
                    isEscapeOn: pages.page != nil && !isBlocked, pick: closeAndShow(tagged:), delete: deleteOpen
                )
            } else {
                ArticleView(
                    library: model.library, entry: page.entry, loaded: page.loaded,
                    preparedEditor: page.editor, initialTag: page.initialTag, tag: model.picked,
                    chrome: chrome,
                    isEscapeOn: pages.page != nil && !isBlocked,
                    isKey: isMainKey,
                    pick: closeAndShow(tagged:),
                    delete: deleteOpen,
                    onCreated: { created in
                        pages.created(created, on: page.id)
                    },
                    openCapture: page.entry.flatMap { captureOpener(for: $0, from: .page) }
                )
            }
        }
        .background { closeSplitKey(isEnabled: pages.page != nil) }
        .disabled(isOutOfReach)
        .id(page.id)
    }

    private func closeSplitKey(isEnabled: Bool) -> some View {
        Button("Close Split", action: closeSplit)
            .keyboardShortcut("\\", modifiers: .command)
            .disabled(!isEnabled || !panes.isSplit || isBlocked)
            .opacity(0)
            .accessibilityHidden(true)
    }

    private func closeAndShow(tagged tag: String) {
        if panes.hasHome {
            closePage()
        }
        focusLibrary()
        navigate(kind: nil, tag: tag)
    }

    private func open(_ entry: LibraryEntry) {
        if entry.kind.isCapture {
            openCapture(entry)
        } else {
            edit(entry)
        }
    }

    private func openCapture(_ entry: LibraryEntry, from origin: LibraryPages.CaptureOrigin = .grid) {
        if besideDocuments[entry.id] != nil, panes.focus(side: entry.id) {
            pages.stopLoading()
            return
        }
        let scale = displayScale
        pages.load {
            let prepared = await PreparedCapture.prepare(entry: entry, scale: scale, library: model.library)
            let session = session(for: prepared)
            if prepared.opened == nil {
                pages.showLoaded(session, from: origin, isBeside: isBeside(entry.id))
            } else if pages.canShow(session, from: origin, isBeside: isBeside(entry.id)) {
                showDocument(session)
            }
        }
    }

    private func showDocument(_ session: CaptureSession) {
        if panes.contains(session.entry.id) {
            besideDocuments[session.entry.id] = session
            panes.focus(side: session.entry.id)
        } else {
            show(.document(UUID(), session))
        }
    }

    private func isBeside(_ id: Item.ID) -> Bool {
        panes.contains(id)
    }

    private func focus(_ pane: PaneID) {
        guard !isConfirming, !isCovered, panes.focus(pane) else { return }
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    private func openBeside(_ entry: LibraryEntry) {
        pages.stopLoading()
        pages.clearForward(to: [entry.id])
        panes.place(BesideNote(entry: entry), homeEdge: librarySide)
    }

    private func keepBeside(_ entry: LibraryEntry, caret: MarkdownEditor.Controller.Place?) {
        guard pages.page?.entry?.id == entry.id, !isBlocked else { return }
        besideDocuments[entry.id] = pages.page?.document
        closePage()
        panes.place(BesideNote(entry: entry, caret: caret), homeEdge: librarySide)
    }

    private func closePane(_ id: PaneID) {
        guard panes.isSplit else { return }
        if id == .home {
            pages.stopLoading()
            closePage(duration: nil)
            pages.clearForward()
        }
        panes.close(id)
    }

    private func closeSplit() {
        guard panes.isSplit, !isBlocked else { return }
        let sides = panes.ids.filter { $0 != .home }
        guard let kept = sides.first(where: panes.isKey) ?? sides.first else { return }
        if panes.hasHome {
            pages.stopLoading()
            if pages.page == nil {
                pages.clearForward()
            } else {
                closePage(keepsForward: true, duration: nil)
            }
        }
        for pane in panes.ids where pane != kept {
            panes.close(pane)
        }
    }

    private func splitAgain() {
        if let page = pages.forwardPage {
            change(duration: nil) {
                pages.show(page)
                swipe.settle(open: true)
            }
        }
        showLibraryPane()
    }

    private func returnToLibrary(from note: BesideNote) {
        pages.setForward(note.entry, document: besideDocuments[note.id])
        panes.closeSides()
    }

    private func focusLibrary(isAnimated: Bool = true) {
        if panes.hasHome {
            panes.focus(.home)
        } else {
            panes.showHome(replacingOnlySide: true, homeEdge: librarySide, isAnimated: isAnimated)
        }
    }

    private func showLibraryPane() {
        if panes.hasHome {
            focus(.home)
            return
        }
        panes.showHome(homeEdge: librarySide)
    }

    private func restorePanes() async {
        let layout = PaneLayout.saved()
        let ids = panes.sides(in: layout)
        guard !ids.isEmpty else { return }
        let library = model.library
        let pictures = await LibraryModel.pictures(of: ids, in: library)
        let documents = Set(UserDefaults.standard.stringArray(forKey: PreferenceKey.besideDocuments) ?? [])
        var opened: [Item.ID: CaptureSession] = [:]
        var notes: [Item.ID: BesideNote] = [:]
        for id in ids {
            guard let item = try? await library.item(id) else { continue }
            let entry = LibraryEntry(item: item, snippet: "", picture: pictures[id])
            notes[id] = BesideNote(entry: entry)
            if documents.contains(id.rawValue) {
                let prepared = await PreparedCapture.prepare(entry: entry, scale: displayScale, library: library)
                if prepared.opened != nil {
                    opened[id] = session(for: prepared)
                }
            }
        }
        besideDocuments = opened
        panes.restore(layout, homeEdge: librarySide) { id in
            id == pages.page?.entry?.id ? nil : notes[id]
        }
        if pages.page != nil, !panes.hasHome {
            panes.showHome(homeEdge: librarySide, isAnimated: false)
        }
    }

    private func edit(_ entry: LibraryEntry) {
        if panes.focus(side: entry.id) {
            return
        }
        pages.load {
            guard let prepared = await prepareArticle(for: entry) else { return }
            guard pages.canShowLoadedPage, !isBeside(entry.id) else {
                prepared.editor?.discard()
                return
            }
            show(.prepared(prepared))
        }
    }

    private func show(_ page: LibraryPage, duration: TimeInterval = 0.26) {
        swipe.settle(open: true)
        isSearching = false
        focusLibrary()
        change(duration: duration) { pages.show(page) }
    }

    private func closePage(keepsForward: Bool = false, duration: TimeInterval? = 0.26) {
        guard pages.page != nil else { return }
        model.releaseUpdates()
        swipe.release()
        change(duration: duration) { pages.close(keepsForward: keepsForward) }
    }

    private func change(duration: TimeInterval?, _ change: () -> Void) {
        var transaction = Transaction(animation: duration.map { .smooth(duration: $0) })
        transaction.disablesAnimations = duration == nil
        withTransaction(transaction, change)
    }

    private func prepareArticle(for entry: LibraryEntry) async -> PreparedArticle? {
        let library = model.library
        var loaded = LoadedNote(entry: entry, initial: nil)
        let editor = await stage.prepare {
            async let state = try? await library.state(of: entry.id)
            async let pictures = EditorPicture.pictures(of: entry.id, in: library)
            loaded = await LoadedNote(entry: entry, initial: state, pictures: pictures)
            guard let initial = loaded.initial else { return nil }
            let titled = Titled(initial.text)
            return EditorNote(
                pictures: loaded.pictures, cover: loaded.cover, title: titled.title, text: titled.body, library: library
            )
        }
        guard editor != nil || (loaded.initial == nil && !Task.isCancelled) else { return nil }
        return PreparedArticle(loaded, editor: editor)
    }

    private func goBack() {
        guard !isBlocked else { return }
        if pages.page != nil {
            closePage(keepsForward: true)
        } else if model.goBackFilter() {
            pages.clearForward()
        }
    }

    private func goForward() {
        guard !isBlocked, pages.page == nil else { return }
        if let forward = pages.forward {
            if let document = forward.document {
                show(.document(UUID(), document))
            } else {
                edit(forward.entry)
            }
        } else {
            model.goForwardFilter()
        }
    }

    private func finishSwipe(_ direction: SwipeDirection?) {
        switch direction {
        case .back where pages.page != nil:
            closePage(keepsForward: true, duration: nil)
            return
        case .back:
            if model.goBackFilter() {
                pages.clearForward()
            }
        case .forward where pages.page == nil:
            if let page = pages.forwardPage {
                change(duration: nil) {
                    pages.show(page)
                    isSearching = false
                    panes.focus(.home)
                    swipe.settle(open: true)
                }
                return
            }
            model.goForwardFilter()
        case .forward, nil:
            break
        }
        change(duration: nil) { swipe.settle(open: pages.page != nil) }
    }

    private func newNote() {
        screen.closePanel()
        clearSelection()
        let tag = model.request.tag
        pages.load {
            let editor = await stage.prepare(focusesTitle: true) {
                EditorNote(pictures: [:], title: "", text: "", library: model.library)
            }
            guard let editor else { return }
            guard pages.canReplacePage else {
                editor.discard()
                return
            }
            show(.new(UUID(), initialTag: tag, editor: editor, created: nil), duration: 0.18)
        }
    }

    private func toggleSelect(_ id: Item.ID) {
        changeSelection { $0.toggle(id) }
    }

    private func selectAll() {
        let ids = Set((entries + similar).map(\.id)).subtracting(progress.loading)
        changeSelection { $0.select(ids) }
    }

    private func clearSelection() {
        changeSelection { $0.clear() }
    }

    private func leaveSelection() {
        changeSelection { $0.leave() }
    }

    private func pruneSelection() {
        changeSelection { $0.keepShown(in: model) }
    }

    private func changeSelection(_ change: (inout LibraryScreen) -> Void) {
        let wasSelecting = screen.isSelecting
        change(&screen)
        if screen.isSelecting != wasSelecting {
            isSearchOpen = wasSelecting && (isSearching || !model.request.query.isEmpty)
        }
    }

    private func undo() {
        if model.canUndoTag, !toast.isShown || toast.undo == nil {
            model.undoTagAction()
        } else {
            toast.performUndo()
        }
    }

    private func requestDelete(_ ids: Set<Item.ID>) {
        deleteItems(screen.requestDelete(ids))
    }

    private func deleteItems(_ ids: Set<Item.ID>) {
        actions.delete(ids) { forget(ids) }
    }

    private func deleteOpen(_ id: Item.ID) async -> Bool {
        await actions.remove([id]) {
            if pages.sheet != nil, pages.isShowing(capture: id) {
                pages.closeSheet()
            }
            if pages.page?.entry?.id == id {
                closePage()
            }
            forget([id])
        }
    }

    private func forget(_ ids: Set<Item.ID>) {
        panes.remove(ids)
        changeSelection { $0.remove(ids) }
        pages.clearForward(to: ids)
    }

    private func createAndApplyTag(_ raw: String, to ids: Set<Item.ID>) {
        let name = TagNames.draft(raw)
        guard !name.isEmpty else { return }
        actions.toggleTag(ids, tag: name, add: true)
    }

    private func openSettingsIfPending() {
        guard settings.consume() else { return }
        clearSelection()
        pages.showSettings()
    }

    private func answerRequest() {
        switch request.consume() {
        case .open(let id):
            openItem(id)
        case .search(let query, let filter):
            returnToGrid()
            model.navigate(to: filter)
            model.search(query)
            isSearchOpen = isSearchOpen || !query.isEmpty
        case .startSearch:
            returnToGrid(keepsForward: true, duration: 0.26)
            startSearch()
        case .newNote:
            startNewNote()
        case .importFiles:
            screen.open(.importing)
        case .reopenLast:
            if pages.forward != nil {
                goForward()
            }
        case nil:
            break
        }
    }

    private func returnToGrid(keepsForward: Bool = false, duration: TimeInterval? = nil) {
        clearSelection()
        pages.closeSheet()
        if !panes.hasHome {
            showLibraryPane()
        }
        closePage(keepsForward: keepsForward, duration: duration)
        panes.focus(.home)
    }

    private func showWholeLibrary() {
        returnToGrid()
        navigate(kind: nil, tag: nil)
        model.search("")
        isSearchOpen = false
    }

    private func startNewNote() {
        screen.dismissQuestion()
        pages.closeSheet()
        if case .new(_, _, _, nil) = pages.page {
            panes.focus(.home)
        } else {
            newNote()
        }
    }

    private func openItem(_ id: Item.ID) {
        clearSelection()
        pages.closeSheet()
        if panes.focus(side: id) {
            return
        }
        focusLibrary(isAnimated: false)
        if pages.page?.entry?.id == id {
            return
        }
        closePage(duration: nil)
        let library = model.library
        pages.load {
            guard let item = try? await library.item(id) else { return }
            let pictures = await LibraryModel.pictures(of: [id], in: library)
            guard !Task.isCancelled else { return }
            let entry = LibraryEntry(item: item, snippet: "", picture: pictures[id])
            open(entry)
        }
    }

    private func session(for prepared: PreparedCapture) -> CaptureSession {
        let entry = prepared.entry
        let session = CaptureSession(
            library: model.library, prepared: prepared,
            createNote: { file in
                model.holdUpdates()
                do {
                    let note = try await model.note(from: file, of: entry)
                    tour.created(note.id, from: entry.id)
                    guard pages.isShowing(capture: entry.id), let article = await prepareArticle(for: note) else {
                        model.releaseUpdates()
                        return
                    }
                    guard pages.isShowing(capture: entry.id) else {
                        article.editor?.discard()
                        model.releaseUpdates()
                        return
                    }
                    tour.madeNote(note.id, from: entry.id)
                    pages.closeSheet()
                    show(.prepared(article), duration: 0.18)
                    model.releaseUpdates(after: .milliseconds(220))
                    if tour.step != .made {
                        toast.show("Note created", symbol: "doc.text")
                    }
                } catch {
                    model.releaseUpdates()
                    throw error
                }
            },
            openEditor: {
                if besideDocuments[entry.id] != nil, pages.sheet == nil {
                    besideDocuments[entry.id] = nil
                    return true
                }
                if (pages.page?.entry?.id == entry.id && pages.page?.document == nil) || isBeside(entry.id) {
                    pages.closeSheet()
                    return true
                }
                guard pages.isShowing(capture: entry.id), let article = await prepareArticle(for: entry) else { return false }
                guard pages.isShowing(capture: entry.id) else {
                    article.editor?.discard()
                    return false
                }
                tour.openedEditor(of: entry.id)
                pages.closeSheet()
                show(.prepared(article))
                return true
            }
        )
        session.showsText = prepared.opened?.isBook == true && prepared.canToggle
        return session
    }

    @ViewBuilder private func content(of sheet: LibraryPages.Sheet) -> some View {
        switch sheet {
        case .capture(let session):
            CaptureSheet(
                session, tag: model.picked, close: { pages.closeSheet() },
                pick: { tag in
                    pages.closeSheet()
                    closeAndShow(tagged: tag)
                },
                delete: deleteOpen
            )
        case .settings:
            SettingsView(river: river, close: { pages.closeSheet() })
        }
    }
}
