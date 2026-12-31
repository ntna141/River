import PhotosUI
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
        case sharingTips
        case tagOrder
        case link
        case tags(Set<Item.ID>, startsTyping: Bool)

        var id: String {
            switch self {
            case .capture(let prepared): "capture-\(prepared.entry.id.rawValue)"
            case .settings: "settings"
            case .sharingTips: "sharing-tips"
            case .tagOrder: "tag-order"
            case .link: "link"
            case .tags: "tags"
            }
        }
    }

    private static let margin: CGFloat = 16
    private static let barWidth: CGFloat = 252
    private static let barHeight: CGFloat = 48

    let river: River
    let importer: PhotoImporter?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.importQueue) private var imports
    @State private var model: LibraryModel
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var toast = Toast()
    @State private var path: [OpenArticle] = []
    @State private var sheet: ActiveSheet?
    @State private var isMatchesExpanded = false
    @State private var screen = LibraryScreen()
    @State private var opening: Task<Void, Never>?
    @State private var headerHeight: CGFloat = 84
    @State private var isHeaderHidden = false
    @State private var pull = PullRefresh()
    @AppStorage(LibraryLayout.storageKey) private var layout = LibraryLayout.grid
    @AppStorage(SharingTips.seenKey) private var hasSeenSharingTips = false
    @AppStorage(SharingTips.downloadKey) private var hasStartedDownload = false
    @FocusState private var isSearching: Bool

    init(river: River, importer: PhotoImporter?) {
        self.river = river
        self.importer = importer
        _model = State(initialValue: LibraryModel(library: river.library))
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

                if let question = screen.question {
                    dialog(question)
                        .transition(.opacity)
                        .zIndex(2)
                }
            }
            .animation(.easeOut(duration: 0.14), value: screen.question != nil)
            .background(Palette.window.ignoresSafeArea())
            .overlay {
                if screen.panel == .add {
                    Color.clear
                        .contentShape(.rect)
                        .ignoresSafeArea()
                        .onTapGesture { screen.close(.add) }
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottom) {
                if screen.question == nil {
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
                    },
                    delete: deleteOpen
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
        .onChange(of: screen.isSelecting) { _, isSelecting in
            if !isSelecting {
                closeTagPicker()
            }
        }
        .onChange(of: model.entries) { pruneSelection() }
        .onChange(of: model.similar) { pruneSelection() }
        .onChange(of: model.isSearchingMeaning) { pruneSelection() }
        .onChange(of: isSearching) { _, searching in
            if searching {
                closePanels()
                isHeaderHidden = false
            }
        }
        .sheet(item: $sheet) { active in
            sheetContent(active)
        }
        .fileImporter(isPresented: $screen[isShowing: .importing], allowedContentTypes: [.item], allowsMultipleSelection: true) { picked in
            if case .success(let files) = picked, let imports {
                actions.importFiles(files, with: imports)
            }
        }
        .photosPicker(
            isPresented: $screen[isShowing: .photos], selection: $pickedPhotos, matching: .images, preferredItemEncoding: .current
        )
        .onChange(of: pickedPhotos) {
            guard !pickedPhotos.isEmpty, let importer else { return }
            actions.importPhotos(pickedPhotos.map { photo in
                {
                    guard let data = try await photo.loadTransferable(type: Data.self) else {
                        throw PhotoImport.Failure.unreadable
                    }
                    return data
                }
            }, with: importer)
            pickedPhotos = []
            UIApplication.shared.finishInBackground("River.importPhotos") { await importer.wait() }
            Task { await ShareSync.scheduleImports() }
        }
        .onAppear {
            guard !hasSeenSharingTips, sheet == nil else { return }
            sheet = .sharingTips
        }
    }

    @ViewBuilder private func dialog(_ question: LibraryScreen.Question) -> some View {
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
            EmptyView()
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
        let canHideHeader = !isSearching && screen.naming == nil && model.tagUndo == nil && model.failure == nil
        return LibraryGrid(
            library: model.library,
            list: EntryList(model, selected: screen.items, isMatchesExpanded: isMatchesExpanded),
            actions: cardActions,
            columns: layout.columns,
            contextKey: contextKey,
            topInset: headerHeight + 10,
            bottomInset: 68,
            canHideHeader: canHideHeader,
            isHeaderHidden: isHeaderHidden,
            select: { screen.select($0) },
            newTag: { entry in
                sheet = .tags(screen.targets(of: [entry.id]), startsTyping: true)
            },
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
            if model.isEmpty {
                EmptyNotice(model.request)
                    .padding(.horizontal, Self.margin)
                    .padding(.top, headerHeight + 48)
            }
        }
    }

    private var cardActions: EntryActions {
        var cards = EntryActions(
            actions, open: open,
            pick: { tag in
                prepareForNavigation()
                model.togglePick(tag)
            },
            delete: { requestDelete(screen.targets(of: [$0.id])) }
        )
        cards.toggleSelect = { screen.toggle($0) }
        cards.toggleTag = { ids, tag, add in
            actions.toggleTag(screen.targets(of: ids), tag: tag, add: add)
        }
        cards.loadMore = model.loadMore
        cards.toggleMatches = { isMatchesExpanded.toggle() }
        return cards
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

            FailedImports(insets: EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) {
                prepareForNavigation()
                sheet = .settings
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Self.margin)

            if let failure = model.failure {
                LoadFailure(failure)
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
                    if screen.naming == .newTag {
                        TagDraftPill(
                            initial: "",
                            minWidth: 48,
                            accessibilityLabel: "New tag",
                            commit: { name in
                                screen.naming = nil
                                model.add(name)
                            },
                            cancel: { screen.naming = nil }
                        )
                        .id("new-tag-draft")
                        .transition(.opacity)
                    } else if model.userTags.isEmpty {
                        Button("New tag", systemImage: "plus") {
                            screen.naming = .newTag
                        }
                        .buttonStyle(.tab(isOn: false))
                        .transition(.opacity)
                    } else {
                        Button("New tag", systemImage: "plus") {
                            screen.naming = .newTag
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
                            selectTab(activeTab == .source(source) ? .primary(.all) : .source(source))
                        }
                        .buttonStyle(.tab(isOn: activeTab == .source(source)))
                        .id(TabItem.source(source))
                    }
                }
                .padding(.horizontal, Self.margin)
                .frame(height: 36)
                .animation(.easeOut(duration: 0.2), value: screen.naming == .newTag)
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
                guard screen.naming != .newTag else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(next, anchor: .center)
                }
            }
            .onChange(of: screen.naming == .newTag) { _, adding in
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
        let isRenaming = screen.renaming == tag
        let isModelReady = river.model == .ready
        let menu = TagMenu(
            autoCount: model.tagInfo(tag).autoCount, isModelReady: isModelReady, canReorder: model.userTags.count > 1
        )

        Group {
            if isRenaming {
                TagDraftPill(
                    initial: tag,
                    accessibilityLabel: "Rename tag",
                    commit: { next in
                        screen.naming = nil
                        model.rename(tag, to: next)
                    },
                    cancel: { screen.naming = nil }
                )
            } else if isActive {
                SelectedTagPill(
                    isWorking: model.autoTaggingTag == tag,
                    canRefresh: model.refreshableTag == tag,
                    undo: model.tagUndo?.tag == tag ? model.tagUndo : nil,
                    isModelReady: isModelReady,
                    autoTag: { model.autoTag(tag) },
                    rename: { screen.naming = .renaming(tag) },
                    refresh: { model.refreshAutoTag(tag) },
                    performUndo: { model.undoTagAction() }
                ) {
                    Button {
                        selectTab(.primary(.all))
                    } label: {
                        TagName(tag)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.isSelected)
                }
            } else {
                Button("#\(tag)") {
                    selectTab(.tag(tag))
                }
                .buttonStyle(.tab(isOn: false))
            }
        }
        .contextMenu {
            ForEach(menu.sections.indices, id: \.self) { index in
                if index > 0 {
                    Divider()
                }
                ForEach(menu.sections[index], id: \.title) { item in
                    Button(item.title, systemImage: item.symbol, role: item.action == .delete ? .destructive : nil) {
                        perform(item.action, on: tag)
                    }
                    .disabled(!item.isEnabled)
                }
            }
        }
    }

    private func perform(_ action: TagMenu.Action, on tag: String) {
        switch action {
        case .autoTag:
            model.autoTag(tag)
        case .removeAutoTags:
            model.removeAutoTags(from: tag)
        case .rename:
            selectTab(.tag(tag))
            screen.naming = .renaming(tag)
        case .reorder:
            prepareForNavigation()
            sheet = .tagOrder
        case .delete:
            prepareForNavigation()
            screen.requestDelete(tag: tag)
        }
    }

    private var bottomBar: some View {
        Group {
            if screen.isSelecting {
                selectionBar
            } else {
                searchBar
            }
        }
        .padding(.horizontal, Self.margin)
        .docked(
            draggable: !screen.isSelecting,
            collapsedWidth: screen.isSelecting ? nil : Self.barWidth + Toolbar.gap + Self.barHeight + 2 * Self.margin
        ) {
            VStack(alignment: .trailing, spacing: 0) {
                ToastPill(toast: toast)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity)
                if screen.panel == .add {
                    addPanel
                        .padding(.bottom, Toolbar.gap)
                        .transition(.bar(from: .bottomTrailing))
                }
            }
            .padding(.horizontal, Self.margin)
        }
        .animation(.easeOut(duration: 0.16), value: screen.isSelecting)
        .animation(.bar, value: screen.panel == .add)
    }

    private var addPanel: some View {
        AddPanel(
            importFiles: { screen.open(.importing) },
            importPhotos: { screen.open(.photos) },
            newLink: {
                screen.close(.add)
                sheet = .link
            },
            newNote: newNote
        )
    }

    private var selectionBar: some View {
        SelectionToolbar(
            count: screen.items.count,
            isTagPickerOpen: isTagPickerOpen,
            toggleTagPicker: { sheet = isTagPickerOpen ? nil : .tags(screen.items, startsTyping: false) },
            deleteSelected: { requestDelete(screen.items) },
            clearSelection: clearSelection
        )
    }

    private var isTagPickerOpen: Bool {
        if case .tags = sheet { true } else { false }
    }

    private var searchBar: some View {
        HStack(spacing: Toolbar.gap) {
            SearchGroup(
                isEmpty: model.request.query.isEmpty, height: Self.barHeight, clear: { model.search("") },
                focus: { isSearching = true }
            ) {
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
            } status: {
                LibrarySearchStatus(
                    river: river, count: model.request.isSearch ? model.entries.count + model.similar.count : nil
                )
            }

            AddButton(
                isOpen: screen.panel == .add, size: Self.barHeight,
                toggle: {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    let opens = screen.panel != .add
                    prepareForNavigation()
                    if opens {
                        screen.open(.add)
                    }
                },
                newNote: {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    newNote()
                }
            )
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
                delete: deleteOpen,
                createNote: { file in
                    let note = try await model.note(from: file, of: entry)
                    sheet = nil
                    path.append(OpenArticle(id: UUID(), entry: note, initialTag: nil, focusTitle: false))
                    toast.show("Note created", symbol: "doc.text")
                },
                openEditor: {
                    sheet = nil
                    path.append(OpenArticle(id: UUID(), entry: entry, initialTag: nil, focusTitle: false))
                    return true
                }
            )
            .environment(toast)
        case .tags(let ids, let startsTyping):
            ItemTagSheet(model: model, ids: ids, startsTyping: startsTyping) { tag, add in
                actions.toggleTag(ids, tag: tag, add: add)
            }
        case .settings:
            SettingsView(river: river, importer: importer)
                .presentationDetents([.medium, .large])
        case .sharingTips:
            SharingTips(startDownload: hasStartedDownload ? nil : { hasStartedDownload = true })
                .onDisappear { hasSeenSharingTips = true }
        case .tagOrder:
            TagOrderSheet(model: model)
                .presentationDetents([.medium, .large])
        case .link:
            LinkSheet { url in
                if let imports {
                    actions.saveLink(url, with: imports)
                }
            }
        }
    }

    private func closePanels() {
        screen.closePanel()
        closeTagPicker()
    }

    private func closeTagPicker() {
        if isTagPickerOpen {
            sheet = nil
        }
    }

    private func prepareForNavigation() {
        closePanels()
        isSearching = false
        if screen.naming != nil {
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
        guard !screen.isSelecting, screen.isIdle, sheet == nil else {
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
        screen.clear()
    }

    private func pruneSelection() {
        screen.keepShown(in: model)
    }

    private func requestDelete(_ ids: Set<Item.ID>) {
        closeTagPicker()
        deleteItems(screen.requestDelete(ids))
    }

    private func deleteItems(_ ids: Set<Item.ID>) {
        actions.delete(ids) { screen.remove(ids) }
    }

    private func deleteOpen(_ id: Item.ID) async -> Bool {
        await actions.remove([id]) {
            sheet = nil
            path.removeAll()
            screen.remove([id])
        }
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
