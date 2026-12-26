import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI
import UIKit

struct LibraryView: View {
    private enum TabItem: Hashable {
        case primary(LibraryTab)
        case tag(String)
        case source(String)
    }

    private struct OpenArticle: Hashable {
        let id: UUID
        let entry: LibraryEntry?
        let initialTag: String?
        let focusTitle: Bool

        static func == (lhs: OpenArticle, rhs: OpenArticle) -> Bool {
            lhs.id == rhs.id
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(id)
        }
    }

    private enum ActiveSheet: Identifiable {
        case capture(PreparedCapture)
        case settings
        case actionButton
        case tagOrder
        case tags(Set<Item.ID>, startsTyping: Bool)

        var id: String {
            switch self {
            case .capture(let prepared): "capture-\(prepared.entry.id.rawValue)"
            case .settings: "settings"
            case .actionButton: "action-button"
            case .tagOrder: "tag-order"
            case .tags: "tags"
            }
        }
    }

    private static let margin: CGFloat = 16
    private static let barWidth: CGFloat = 252
    private static let barHeight: CGFloat = 48

    let river: River
    @Environment(\.displayScale) private var displayScale
    @Environment(\.importQueue) private var imports
    @State private var model: LibraryModel
    @State private var importer: PhotoImporter
    @State private var toast = Toast()
    @State private var path: [OpenArticle] = []
    @State private var sheet: ActiveSheet?
    @State private var isMatchesExpanded = false
    @State private var selection = ItemSelection(allowsEmpty: false)
    @State private var opening: Task<Void, Never>?
    @State private var isAddingTag = false
    @State private var isAdding = false
    @State private var isImporting = false
    @State private var renaming: String?
    @State private var headerHeight: CGFloat = 84
    @State private var isHeaderHidden = false
    @State private var pull = PullRefresh()
    @AppStorage(LibraryLayout.storageKey) private var layout = LibraryLayout.grid
    @AppStorage("sharingTipsSeen") private var hasSeenSharingTips = false
    @FocusState private var isSearching: Bool

    init(river: River) {
        self.river = river
        _model = State(initialValue: LibraryModel(library: river.library))
        _importer = State(initialValue: PhotoImporter(library: river.library))
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack(alignment: .top) {
                gridContent
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 0)
                    .background {
                        Palette.window
                            .opacity(0.96)
                            .ignoresSafeArea(edges: .top)
                    }
                    .overlay(alignment: .top) {
                        LinearGradient(
                            colors: [Palette.window.opacity(0.96), Palette.window.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 12)
                        .allowsHitTesting(false)
                    }
                PullIndicator(pull: pull)
                    .padding(.top, headerHeight + 16)
                topBar
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if height > 0 {
                            headerHeight = height
                        }
                    }
                    .offset(y: isHeaderHidden ? -(headerHeight + 16) : 0)
                    .opacity(isHeaderHidden ? 0 : 1)
                    .animation(.easeOut(duration: 0.22), value: isHeaderHidden)

                if case .delete(let ids) = selection.question {
                    DeleteConfirmDialog(
                        count: ids.count,
                        cancel: { selection.dismissQuestion() },
                        confirm: { deleteItems(selection.confirmDelete()) }
                    )
                    .transition(.opacity)
                    .zIndex(2)
                }
            }
            .animation(.easeOut(duration: 0.14), value: selection.question != nil)
            .background(Palette.window.ignoresSafeArea())
            .overlay {
                if isAdding {
                    Color.clear
                        .contentShape(.rect)
                        .ignoresSafeArea()
                        .onTapGesture(perform: closeAddPanel)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                if selection.question == nil {
                    bottomBar
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: OpenArticle.self) { open in
                ArticleView(
                    library: model.library,
                    entry: open.entry,
                    initialTag: open.initialTag,
                    activeTag: model.picked,
                    focusTitle: open.focusTitle,
                    pick: { tag in
                        path.removeAll()
                        model.navigate(kind: nil, tag: tag)
                    }
                )
                .environment(toast)
            }
        }
        .environment(toast)
        .task(id: model.request) {
            await model.watch(model.request)
        }
        .onChange(of: model.failure) {
            if model.failure != nil {
                isHeaderHidden = false
            }
        }
        .onChange(of: model.request.query) {
            isMatchesExpanded = false
            clearSelection()
            isHeaderHidden = false
        }
        .onChange(of: model.picked) {
            isMatchesExpanded = false
            clearSelection()
            isHeaderHidden = false
        }
        .onChange(of: model.request.kind) {
            isMatchesExpanded = false
            clearSelection()
            isHeaderHidden = false
        }
        .onChange(of: selection.isSelecting) { _, isSelecting in
            if !isSelecting {
                closeTagPicker()
            }
        }
        .onChange(of: model.entries) { pruneSelection() }
        .onChange(of: model.similar) { pruneSelection() }
        .onChange(of: model.isSearchingMeaning) { pruneSelection() }
        .onChange(of: isSearching) { _, searching in
            if searching {
                isAdding = false
                dismissPopovers()
                isHeaderHidden = false
            }
        }
        .sheet(item: $sheet) { active in
            sheetContent(active)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.item], allowsMultipleSelection: true) { picked in
            if case .success(let files) = picked, let imports {
                actions.importFiles(files, with: imports)
            }
        }
        .onAppear {
            guard ActionButton.isAvailable, !hasSeenSharingTips, sheet == nil else { return }
            sheet = .actionButton
        }
    }

    private var shown: LibraryTab {
        LibraryTab(kind: model.request.kind)
    }

    private var actions: ItemActions<LibraryModel> {
        ItemActions(store: model, toast: toast)
    }

    private var activeSource: String? {
        model.tabs.first { model.isSource($0) }
    }

    private var orderedTabs: [TabItem] {
        var list = LibraryTab.allCases.map(TabItem.primary) + model.userTags.map(TabItem.tag)
        if let source = activeSource {
            list.append(.source(source))
        }
        return list
    }

    private var activeTab: TabItem {
        if let tag = model.request.tag {
            return .tag(tag)
        }
        if let origin = model.request.origin {
            return .source(origin)
        }
        return .primary(shown)
    }

    private var gridContent: some View {
        let contextKey = "\(model.request.query)|\(model.request.kind?.rawValue ?? "")|\(model.request.tag ?? "")|\(model.request.origin ?? "")"
        let canHideHeader = !isSearching && !isAddingTag && renaming == nil && model.tagUndo == nil && model.failure == nil
        return LibraryGrid(
            columns: layout.columns,
            entries: model.entries,
            similar: model.similar,
            isSimilarLoading: model.isSearchingMeaning,
            isMatchesExpanded: isMatchesExpanded,
            library: model.library,
            query: model.request.query,
            activeTag: model.picked,
            contextKey: contextKey,
            selected: selection.items,
            userTags: model.userTags,
            topInset: headerHeight + 10,
            bottomInset: 68,
            canHideHeader: canHideHeader,
            isHeaderHidden: isHeaderHidden,
            open: open,
            toggleSelect: { selection.toggle($0) },
            pick: { tag in
                prepareForNavigation()
                model.togglePick(tag)
            },
            pin: actions.togglePin,
            delete: { requestDelete(selection.targets(of: $0.id)) },
            toggleTag: { id, tag, add in
                actions.toggleTag(selection.targets(of: id), tag: tag, add: add)
            },
            newTag: { entry in
                sheet = .tags(selection.targets(of: entry.id), startsTyping: true)
            },
            copyText: actions.copyText,
            copyImage: actions.copyImage,
            copyLink: actions.copyLink,
            loadMore: model.loadMore,
            toggleMatches: { isMatchesExpanded.toggle() },
            onHeaderHiddenChange: { hidden in
                if isHeaderHidden != hidden {
                    isHeaderHidden = hidden
                }
            },
            onPullOffset: { offset in
                pull.track(isSearching ? 0 : offset) { await river.syncNow() }
            },
            onScrollDrag: { pull.isDragging = $0 && !isSearching },
            onScrollActivity: { active in
                model.library.setThumbnailWritingPaused(active)
                if active {
                    model.holdUpdates()
                } else {
                    model.releaseUpdates(after: .milliseconds(200))
                }
            },
            onHorizontalSwipe: handleHorizontalSwipe
        )
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .overlay(alignment: .topLeading) {
            if model.failure == nil && model.isLoaded && !model.request.isSearch && model.entries.isEmpty {
                emptyNotice
                    .padding(.horizontal, Self.margin)
                    .padding(.top, headerHeight + 48)
            }
        }
    }

    private var emptyNotice: some View {
        let title: String = if let tag = model.request.tag {
            "#\(tag)"
        } else if let origin = model.request.origin {
            origin
        } else {
            shown.rawValue
        }
        let message: String = if model.request.tag != nil {
            "No items with this tag yet."
        } else {
            "Nothing here yet."
        }
        return notice(title, message)
            .allowsHitTesting(false)
    }

    private func notice(_ title: String, _ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 28, weight: .bold))
                .kerning(-0.9)
                .foregroundStyle(Palette.ink)
            Text(message)
                .font(.system(size: 14, weight: .semibold))
                .kerning(-0.2)
                .foregroundStyle(Palette.gray)
        }
    }

    private var topBar: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(LibraryTab.allCases) { item in
                                Button(item.rawValue) { selectTab(.primary(item)) }
                                    .buttonStyle(.tab(isOn: shown == item && (item != .all || model.picked == nil)))
                                    .id(item)
                            }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: shown) {
                        withAnimation { proxy.scrollTo(shown) }
                    }
                }
                Button("Settings", systemImage: "gearshape") {
                    prepareForNavigation()
                    sheet = .settings
                }
                .buttonStyle(.icon(isFilled: false, size: 32, font: .system(size: 15, weight: .medium)))
            }
            .padding(.horizontal, Self.margin)
            .frame(height: 40)

            tagRow

            if let failure = model.failure {
                Label("Could not load the library. \(failure)", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Self.margin)
                    .padding(.vertical, 6)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 6)
        .background {
            Palette.window
                .opacity(0.96)
                .ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .bottom) {
            LinearGradient(
                colors: [Palette.window.opacity(0.96), Palette.window.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 14)
            .offset(y: 14)
            .allowsHitTesting(false)
        }
    }

    private var tagRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if isAddingTag {
                        TagDraftPill(
                            initial: "",
                            minWidth: 48,
                            accessibilityLabel: "New tag",
                            commit: { name in
                                isAddingTag = false
                                model.add(name)
                            },
                            cancel: { isAddingTag = false }
                        )
                        .id("new-tag-draft")
                        .transition(.opacity)
                    } else if model.userTags.isEmpty {
                        Button("New tag", systemImage: "plus") {
                            isAddingTag = true
                        }
                        .buttonStyle(.tab(isOn: false))
                        .transition(.opacity)
                    } else {
                        Button("New tag", systemImage: "plus") {
                            isAddingTag = true
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.tabGlyph)
                        .transition(.opacity)
                    }

                    ForEach(model.userTags, id: \.self) { tag in
                        userTagPill(tag)
                            .id(TabItem.tag(tag))
                    }

                    if let source = activeSource {
                        Button(source) {
                            selectTab(.source(source))
                        }
                        .buttonStyle(.tab(isOn: activeTab == .source(source)))
                        .id(TabItem.source(source))
                    }
                }
                .padding(.horizontal, Self.margin)
                .frame(height: 36)
                .animation(.easeOut(duration: 0.2), value: isAddingTag)
                .animation(.easeOut(duration: 0.16), value: model.request.tag)
                .animation(.easeOut(duration: 0.16), value: model.tagUndo != nil)
                .animation(.easeOut(duration: 0.16), value: model.refreshableTag)
            }
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.margin)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.margin + 8)
                }
            }
            .onChange(of: activeTab) { _, next in
                guard !isAddingTag else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(next, anchor: .center)
                }
            }
            .onChange(of: isAddingTag) { _, adding in
                if adding {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("new-tag-draft", anchor: .leading)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func userTagPill(_ tag: String) -> some View {
        let isActive = model.request.tag == tag
        let isRenaming = renaming == tag
        let isWorking = model.autoTaggingTag == tag
        let showRefresh = model.refreshableTag == tag
        let undo = model.tagUndo?.tag == tag ? model.tagUndo : nil
        let isModelReady = river.model == .ready
        let autoCount = model.tagInfo(tag).autoCount

        Group {
            if isRenaming {
                TagDraftPill(
                    initial: tag,
                    accessibilityLabel: "Rename tag",
                    commit: { next in
                        renaming = nil
                        model.rename(tag, to: next)
                    },
                    cancel: { renaming = nil }
                )
            } else if isActive {
                HStack(spacing: 4) {
                    Text("#\(tag)")
                        .font(Control.strong)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.leading, 11)
                        .padding(.trailing, 4)
                        .frame(height: Control.height)

                    Rectangle()
                        .fill(Palette.faint)
                        .frame(width: 1, height: 12)

                    HStack(spacing: 2) {
                        if isWorking {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.72)
                                .frame(width: 22, height: 20)
                        } else {
                            PillIconButton(
                                symbol: "bolt",
                                label: isModelReady ? "Auto-tag" : "Preparing model…",
                                isEnabled: isModelReady,
                                showTooltip: false,
                                action: { model.autoTag(tag) }
                            )
                        }
                        PillIconButton(
                            symbol: "pencil",
                            label: "Rename",
                            showTooltip: false,
                            action: { renaming = tag }
                        )
                        if showRefresh, !isWorking {
                            PillIconButton(
                                symbol: "arrow.clockwise",
                                label: isModelReady ? "Refresh auto-tags" : "Preparing model…",
                                isActive: true,
                                isEnabled: isModelReady,
                                showTooltip: false,
                                action: { model.refreshAutoTag(tag) }
                            )
                        }
                        if let undo, !isWorking {
                            PillIconButton(
                                symbol: "arrow.uturn.backward",
                                label: undo.label,
                                isActive: true,
                                showTooltip: false,
                                action: { model.undoTagAction() }
                            )
                        }
                    }
                    .padding(.trailing, 4)
                }
                .frame(height: Control.height)
                .background(Palette.chip, in: Control.shape)
            } else {
                Button("#\(tag)") {
                    selectTab(.tag(tag))
                }
                .buttonStyle(.tab(isOn: false))
            }
        }
        .contextMenu {
            Button("Run Auto-tag", systemImage: "bolt") {
                model.autoTag(tag)
            }
            .disabled(!isModelReady)

            if autoCount > 0 {
                Button("Remove \(autoCount) Auto-\(autoCount == 1 ? "tag" : "tags")", systemImage: "xmark") {
                    model.removeAutoTags(from: tag)
                }
            }

            Divider()

            Button("Rename", systemImage: "pencil") {
                selectTab(.tag(tag))
                renaming = tag
            }

            if model.userTags.count > 1 {
                Button("Reorder Tags", systemImage: "arrow.up.arrow.down") {
                    prepareForNavigation()
                    sheet = .tagOrder
                }
            }

            Button("Delete", systemImage: "trash", role: .destructive) {
                model.remove(tag)
            }
        }
    }

    private var bottomBar: some View {
        Group {
            if selection.isSelecting {
                selectionBar
            } else {
                searchBar
            }
        }
        .padding(.horizontal, Self.margin)
        .docked(
            draggable: !selection.isSelecting,
            collapsedWidth: selection.isSelecting ? nil : Self.barWidth + Toolbar.gap + Self.barHeight + 2 * Self.margin
        ) {
            VStack(alignment: .trailing, spacing: 0) {
                ToastPill(toast: toast)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity)
                if isAdding, !selection.isSelecting {
                    addPanel
                        .padding(.bottom, Toolbar.gap)
                        .transition(.bar(from: .bottomTrailing))
                }
            }
            .padding(.horizontal, Self.margin)
        }
        .animation(.easeOut(duration: 0.16), value: selection.isSelecting)
        .animation(.bar, value: isAdding)
    }

    private var addPanel: some View {
        AddPanel(
            importFiles: {
                closeAddPanel()
                isImporting = true
            },
            saveLink: { url in
                closeAddPanel()
                if let imports {
                    actions.saveLink(url, with: imports)
                }
            },
            newNote: newNote,
            close: closeAddPanel
        )
    }

    private func closeAddPanel() {
        isAdding = false
    }

    private var selectionBar: some View {
        SelectionToolbar(
            count: selection.items.count,
            isTagPickerOpen: isTagPickerOpen,
            toggleTagPicker: { sheet = isTagPickerOpen ? nil : .tags(selection.items, startsTyping: false) },
            deleteSelected: { requestDelete(selection.items) },
            clearSelection: clearSelection
        )
    }

    private var isTagPickerOpen: Bool {
        if case .tags = sheet { true } else { false }
    }

    private var searchBar: some View {
        HStack(spacing: Toolbar.gap) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(Toolbar.symbol)
                    .foregroundStyle(Palette.gray)
                    .padding(.leading, 13)
                    .allowsHitTesting(false)

                TextField(
                    "",
                    text: Binding(get: { model.request.query }, set: { model.search($0) }),
                    prompt: Text("Search").foregroundStyle(Palette.gray)
                )
                .plainTextInput()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .font(.system(size: 15))
                .foregroundStyle(Palette.ink)
                .focused($isSearching)
                .frame(maxWidth: .infinity)
                .frame(height: Self.barHeight)

                if !model.request.query.isEmpty {
                    Button("Clear search", systemImage: "xmark") {
                        model.search("")
                    }
                    .buttonStyle(.icon(isFilled: true, size: 22, font: .system(size: 10, weight: .bold), corner: 11))
                }

                searchStatus
                    .font(Toolbar.status)
                    .foregroundStyle(Palette.gray)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.trailing, 13)
            }
            .frame(height: Self.barHeight)
            .frame(maxWidth: .infinity)
            .background {
                Button { isSearching = true } label: {
                    Color.clear.contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            }
            .floating()

            AddButton(
                isOpen: isAdding, size: Self.barHeight,
                toggle: {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    let opens = !isAdding
                    prepareForNavigation()
                    isAdding = opens
                },
                newNote: {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    newNote()
                }
            )
        }
    }

    @ViewBuilder private var searchStatus: some View {
        switch river.model {
        case .ready:
            if model.request.isSearch {
                Text("\(model.entries.count + model.similar.count)")
                    .monospacedDigit()
                    .allowsHitTesting(false)
            }
        case .idle, .loading:
            Text("Preparing")
                .allowsHitTesting(false)
        case .downloading(let fraction):
            Text("\(Int(fraction * 100))%")
                .monospacedDigit()
                .allowsHitTesting(false)
        case .failed:
            Button("Retry", systemImage: "arrow.clockwise") {
                Task { await river.prepareModel() }
            }
            .buttonStyle(.quiet)
        }
    }

    @ViewBuilder
    private func sheetContent(_ active: ActiveSheet) -> some View {
        switch active {
        case .capture(let prepared):
            let entry = prepared.entry
            CaptureSheet(
                library: model.library,
                prepared: prepared,
                activeTag: model.picked,
                pick: { tag in
                    sheet = nil
                    model.navigate(kind: nil, tag: tag)
                },
                createNote: { file in
                    let note = try await model.note(from: file, of: entry)
                    sheet = nil
                    path.append(OpenArticle(id: UUID(), entry: note, initialTag: nil, focusTitle: false))
                    toast.show("Note created", symbol: "doc.text")
                },
                openEditor: {
                    sheet = nil
                    path.append(OpenArticle(id: UUID(), entry: entry, initialTag: nil, focusTitle: false))
                }
            )
            .environment(toast)
        case .tags(let ids, let startsTyping):
            ItemTagSheet(model: model, ids: ids, startsTyping: startsTyping) { tag, add in
                actions.toggleTag(ids, tag: tag, add: add)
            }
        case .settings:
            SettingsView(river: river, importer: importer)
                .presentationDetents([.medium])
        case .actionButton:
            ActionButtonSetup()
                .onDisappear { hasSeenSharingTips = true }
        case .tagOrder:
            TagOrderSheet(model: model)
                .presentationDetents([.medium, .large])
        }
    }

    private func dismissPopovers() {
        closeTagPicker()
    }

    private func closeTagPicker() {
        if isTagPickerOpen {
            sheet = nil
        }
    }

    private func prepareForNavigation() {
        isAdding = false
        dismissPopovers()
        isSearching = false
        if isAddingTag || renaming != nil {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    private func selectTab(_ tab: TabItem) {
        prepareForNavigation()
        isHeaderHidden = false
        switch tab {
        case .primary(let shown):
            model.navigate(kind: shown.kind, tag: nil)
        case .tag(let tag):
            model.navigate(kind: nil, tag: tag)
        case .source(let source):
            model.navigate(kind: nil, tag: source)
        }
    }

    private func handleHorizontalSwipe(_ translation: CGSize) {
        guard !selection.isSelecting, sheet == nil, selection.question == nil, !isAddingTag, renaming == nil else {
            return
        }
        let dx = translation.width
        let dy = translation.height
        guard abs(dx) > 48, abs(dx) > abs(dy) * 1.5 else { return }
        let tabs = orderedTabs
        guard let current = tabs.firstIndex(of: activeTab) else { return }
        let next = dx < 0 ? current + 1 : current - 1
        guard tabs.indices.contains(next) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        selectTab(tabs[next])
    }

    private func open(_ entry: LibraryEntry) {
        opening?.cancel()
        prepareForNavigation()
        if entry.kind.isCapture {
            let scale = displayScale
            opening = Task {
                let prepared = await PreparedCapture.prepare(
                    entry: entry, scale: scale, library: model.library
                )
                guard !Task.isCancelled, sheet == nil else { return }
                sheet = .capture(prepared)
            }
        } else {
            path.append(OpenArticle(id: UUID(), entry: entry, initialTag: nil, focusTitle: false))
        }
    }

    private func newNote() {
        opening?.cancel()
        prepareForNavigation()
        clearSelection()
        let tag = model.request.tag
        path.append(OpenArticle(id: UUID(), entry: nil, initialTag: tag, focusTitle: true))
    }

    private func clearSelection() {
        closeTagPicker()
        selection.clear()
    }

    private func pruneSelection() {
        guard !selection.items.isEmpty, !model.isSearchingMeaning else { return }
        selection.keep(Set(model.entries.map(\.id)).union(model.similar.map(\.id)))
    }

    private func requestDelete(_ ids: Set<Item.ID>) {
        closeTagPicker()
        deleteItems(selection.requestDelete(ids))
    }

    private func deleteItems(_ ids: Set<Item.ID>) {
        actions.delete(ids) { selection.remove(ids) }
    }
}

@MainActor
@Observable
private final class PullRefresh {
    private static let threshold: CGFloat = 76
    private(set) var progress: CGFloat = 0
    private(set) var isRefreshing = false
    @ObservationIgnored var isDragging = false
    @ObservationIgnored private var isArmed = true

    func track(_ offset: CGFloat, refresh: @escaping () async -> Void) {
        let distance = max(-offset, 0)
        let reached = min(distance / Self.threshold, 1)
        if reached != progress {
            progress = reached
        }
        if distance < 4 {
            isArmed = true
        }
        guard reached >= 1, isArmed, isDragging, !isRefreshing else { return }
        isArmed = false
        isRefreshing = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task {
            async let shown: Void? = try? Task.sleep(for: .milliseconds(700))
            await refresh()
            _ = await shown
            isRefreshing = false
        }
    }
}

private struct PullIndicator: View {
    let pull: PullRefresh

    private var reveal: CGFloat {
        pull.isRefreshing ? 1 : pull.progress
    }

    var body: some View {
        if pull.isRefreshing || pull.progress > 0 {
            ZStack {
                if pull.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Palette.gray)
                } else {
                    Circle()
                        .trim(from: 0, to: 0.08 + 0.8 * pull.progress)
                        .stroke(Palette.gray, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 15, height: 15)
                        .rotationEffect(.degrees(-90 + 180 * pull.progress))
                }
            }
            .frame(width: 34, height: 34)
            .floating(in: Circle())
            .scaleEffect(0.6 + 0.4 * reveal)
            .opacity(reveal)
            .animation(.bar, value: pull.isRefreshing)
            .allowsHitTesting(false)
            .accessibilityHidden(!pull.isRefreshing)
            .accessibilityLabel("Syncing")
        }
    }
}

struct ToastPill: View {
    let toast: Toast

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: toast.symbol)
                .font(.system(size: 12, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
            Text(toast.text)
                .font(Toolbar.strong)
                .lineLimit(1)
            if toast.undo != nil {
                Button("Undo", action: toast.performUndo)
                    .font(Toolbar.strong)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
            }
        }
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 14)
        .frame(height: 36)
        .floating(in: Capsule())
        .scaleEffect(toast.isShown ? 1 : 0.92)
        .offset(y: toast.isShown ? 0 : 8)
        .opacity(toast.isShown ? 1 : 0)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: toast.isShown)
        .allowsHitTesting(toast.isShown && toast.undo != nil)
        .accessibilityElement(children: .contain)
        .accessibilityHidden(!toast.isShown)
    }
}

private struct ItemTagSheet: View {
    let model: LibraryModel
    let ids: Set<Item.ID>
    let startsTyping: Bool
    let toggle: (String, Bool) -> Void

    var body: some View {
        let entries = (model.entries + model.similar).filter { ids.contains($0.id) }
        TagPickerSheet(
            tags: model.userTags,
            mark: { TagPickerMark($0, across: entries) },
            toggle: toggle,
            startsTyping: startsTyping
        )
    }
}
