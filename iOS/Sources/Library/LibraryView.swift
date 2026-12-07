import RiverCore
import RiverKit
import SwiftUI
import UIKit

struct LibraryView: View {
    private enum Shown: String, CaseIterable, Identifiable, Hashable {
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

    private enum TabItem: Hashable {
        case primary(Shown)
        case tag(String)
        case source(String)
    }

    private struct OpenArticle: Hashable {
        let id: UUID
        let entryID: Item.ID
        let entry: LibraryEntry
        let focusTitle: Bool

        static func == (lhs: OpenArticle, rhs: OpenArticle) -> Bool {
            lhs.id == rhs.id
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(id)
        }
    }

    private enum ActiveSheet: Identifiable {
        case screenshot(PreparedScreenshot)
        case settings

        var id: String {
            switch self {
            case .screenshot(let prepared): "screenshot-\(prepared.entry.id.rawValue)"
            case .settings: "settings"
            }
        }
    }

    private static let margin: CGFloat = 16

    let river: River
    @Environment(\.displayScale) private var displayScale
    @State private var model: LibraryModel
    @State private var toast = Toast()
    @State private var path: [OpenArticle] = []
    @State private var sheet: ActiveSheet?
    @State private var isMatchesExpanded = false
    @State private var selected: Set<Item.ID> = []
    @State private var pendingDelete: Set<Item.ID>?
    @State private var opening: Task<Void, Never>?
    @State private var primaryShown = Shown.all
    @State private var isKindMenuOpen = false
    @State private var isCreateMenuOpen = false
    @State private var isTagPickerOpen = false
    @State private var isAddingTag = false
    @State private var renaming: String?
    @State private var headerHeight: CGFloat = 52
    @State private var isHeaderHidden = false
    @State private var lastScrollOffset: CGFloat = 0
    @State private var scrollAccumulator: CGFloat = 0
    @FocusState private var isSearching: Bool

    init(river: River) {
        self.river = river
        _model = State(initialValue: LibraryModel(library: river.library))
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack(alignment: .top) {
                gridContent
                topBar
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if height > 0 {
                            headerHeight = height
                        }
                    }
                    .offset(y: isHeaderHidden ? -(headerHeight + 16) : 0)
                    .opacity(isHeaderHidden ? 0 : 1)
                    .animation(.easeOut(duration: 0.22), value: isHeaderHidden)

                if isKindMenuOpen || isCreateMenuOpen || isTagPickerOpen {
                    Color.clear
                        .contentShape(.rect)
                        .ignoresSafeArea()
                        .onTapGesture {
                            dismissPopovers()
                        }
                }

                if isKindMenuOpen {
                    kindDropdown
                        .padding(.leading, Self.margin)
                        .padding(.top, headerHeight)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
                }

                if let ids = pendingDelete {
                    DeleteConfirmDialog(
                        count: ids.count,
                        cancel: { pendingDelete = nil },
                        confirm: {
                            pendingDelete = nil
                            deleteItems(ids)
                        }
                    )
                    .transition(.opacity)
                    .zIndex(2)
                }
            }
            .animation(.spring(duration: 0.28, bounce: 0.16), value: isKindMenuOpen)
            .animation(.spring(duration: 0.32, bounce: 0.2), value: isCreateMenuOpen)
            .animation(.easeOut(duration: 0.14), value: isTagPickerOpen)
            .animation(.easeOut(duration: 0.14), value: pendingDelete != nil)
            .background(Palette.window.ignoresSafeArea())
            .overlay(alignment: .bottom) {
                if pendingDelete == nil {
                    bottomBar
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: OpenArticle.self) { open in
                ArticleView(
                    library: model.library,
                    entry: open.entry,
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
        .onChange(of: model.request.kind) { _, kind in
            isMatchesExpanded = false
            clearSelection()
            isHeaderHidden = false
            if let matched = Shown.allCases.first(where: { $0.kind == kind }) {
                primaryShown = matched
            }
        }
        .onChange(of: model.entries) { pruneSelection() }
        .onChange(of: model.similar) { pruneSelection() }
        .onChange(of: isSearching) { _, searching in
            if searching {
                dismissPopovers()
                isHeaderHidden = false
            }
        }
        .sheet(item: $sheet) { active in
            sheetContent(active)
        }
    }

    private var shown: Shown {
        Shown.allCases.first { $0.kind == model.request.kind } ?? .all
    }

    private var activeSource: String? {
        model.tabs.first { model.isSource($0) }
    }

    private var orderedTabs: [TabItem] {
        var list: [TabItem] = [.primary(primaryShown)] + model.userTags.map(TabItem.tag)
        if let source = activeSource {
            list.append(.source(source))
        }
        return list
    }

    private var activeTab: TabItem {
        if let tag = model.request.tag, shown == .all {
            return .tag(tag)
        }
        if let origin = model.request.origin, shown == .all {
            return .source(origin)
        }
        return .primary(shown)
    }

    private var isPrimaryActive: Bool {
        if case .primary = activeTab { true } else { false }
    }

    private var selectedEntries: [LibraryEntry] {
        guard !selected.isEmpty else { return [] }
        return (model.entries + model.similar).filter { selected.contains($0.id) }
    }

    private var gridContent: some View {
        LibraryGrid(
            entries: model.entries,
            similar: model.similar,
            isSimilarLoading: model.isSearchingMeaning,
            isMatchesExpanded: isMatchesExpanded,
            library: model.library,
            query: model.request.query,
            activeTag: model.picked,
            selected: selected,
            userTags: model.userTags,
            topInset: headerHeight + 16,
            bottomInset: 92,
            open: open,
            toggleSelect: toggleSelect,
            pick: { model.togglePick($0) },
            pin: togglePin,
            delete: delete,
            toggleTag: { id, tag, add in
                let ids: Set<Item.ID> = selected.contains(id) && selected.count > 1 ? selected : [id]
                toggleTag(ids, tag: tag, add: add)
            },
            copyText: copyText,
            copyImage: copyImage,
            copyLink: copyLink,
            loadMore: model.loadMore,
            toggleMatches: { isMatchesExpanded.toggle() },
            onScrollOffset: handleScrollOffset,
            onRefresh: { await river.syncNow() }
        )
        .overlay(alignment: .topLeading) {
            if let failure = model.failure {
                notice("Unreadable", "River could not read the library. \(failure)")
                    .padding(.horizontal, Self.margin)
                    .padding(.top, headerHeight + 48)
            } else if model.isLoaded && !model.request.isSearch && model.entries.isEmpty {
                emptyNotice
                    .padding(.horizontal, Self.margin)
                    .padding(.top, headerHeight + 48)
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    handleHorizontalSwipe(value.translation)
                }
        )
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
        HStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button {
                            isCreateMenuOpen = false
                            isTagPickerOpen = false
                            isKindMenuOpen.toggle()
                        } label: {
                            HStack(spacing: 5) {
                                Text(primaryShown.rawValue)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                                    .rotationEffect(.degrees(isKindMenuOpen ? 180 : 0))
                                    .animation(.easeOut(duration: 0.14), value: isKindMenuOpen)
                            }
                        }
                        .buttonStyle(.tab(isOn: isPrimaryActive || isKindMenuOpen))
                        .id(TabItem.primary(primaryShown))

                        if isAddingTag {
                            TagDraftPill(
                                initial: "",
                                minWidth: 48,
                                accessibilityLabel: "New tag",
                                continuesOnSubmit: true,
                                commit: { name in
                                    model.add(name)
                                },
                                cancel: { isAddingTag = false }
                            )
                            .id("new-tag-draft")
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
                    .padding(.leading, Self.margin)
                    .padding(.trailing, 8)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    .animation(.easeOut(duration: 0.2), value: isAddingTag)
                    .animation(.easeOut(duration: 0.16), value: model.request.tag)
                    .animation(.easeOut(duration: 0.16), value: model.tagUndo != nil)
                    .animation(.easeOut(duration: 0.16), value: model.refreshableTag)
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

            Button("Settings", systemImage: "gearshape") {
                dismissPopovers()
                sheet = .settings
            }
            .buttonStyle(.icon(isFilled: false))
            .padding(.trailing, Self.margin)
            .padding(.top, 2)
        }
        .background {
            Palette.window
                .opacity(0.95)
                .ignoresSafeArea(edges: .top)
        }
    }

    private var kindDropdown: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Shown.allCases) { item in
                FloatingMenuRow(item.rawValue, isChecked: isPrimaryActive && shown == item) {
                    primaryShown = item
                    isKindMenuOpen = false
                    model.navigate(kind: item.kind, tag: nil)
                }
            }
        }
        .padding(6)
        .frame(width: 156)
        .floating()
    }

    @ViewBuilder
    private func userTagPill(_ tag: String) -> some View {
        let isActive = activeTab == .tag(tag)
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

            Button("Delete", systemImage: "trash", role: .destructive) {
                model.remove(tag)
            }
        }
    }

    @ViewBuilder private var bottomBar: some View {
        Group {
            if selected.isEmpty {
                searchBar
            } else {
                selectionBar
            }
        }
        .padding(.horizontal, Self.margin)
        .padding(.bottom, 12)
        .animation(.easeOut(duration: 0.16), value: selected.isEmpty)
    }

    private var selectionBar: some View {
        VStack(spacing: Toolbar.gap) {
            if isTagPickerOpen {
                SelectionTagPicker(
                    tags: model.userTags,
                    selected: selectedEntries,
                    toggle: { tag, add in toggleTag(selected, tag: tag, add: add) },
                    create: { tag in toggleTag(selected, tag: tag, add: true) },
                    close: { isTagPickerOpen = false }
                )
                .floating()
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
            }
            SelectionToolbar(
                count: selected.count,
                isTagPickerOpen: isTagPickerOpen,
                toggleTagPicker: { isTagPickerOpen.toggle() },
                deleteSelected: { requestDelete(selected) },
                clearSelection: clearSelection
            )
            .confirming(toast)
        }
    }

    private var searchBar: some View {
        VStack(alignment: .trailing, spacing: 8) {
            VStack(alignment: .trailing, spacing: 8) {
                createActionPill("New tag", delay: isCreateMenuOpen ? 0.04 : 0) {
                    isCreateMenuOpen = false
                    isHeaderHidden = false
                    isAddingTag = true
                }
                createActionPill("New note", delay: 0) {
                    isCreateMenuOpen = false
                    newNote()
                }
            }
            .allowsHitTesting(isCreateMenuOpen)

            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Palette.gray)
                        .padding(.leading, 14)
                        .contentShape(.rect)
                        .onTapGesture { isSearching = true }

                    TextField(
                        "",
                        text: Binding(get: { model.request.query }, set: { model.search($0) }),
                        prompt: Text("Search").foregroundStyle(Palette.gray)
                    )
                    .plainTextInput()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .font(.system(size: 16))
                    .foregroundStyle(Palette.ink)
                    .focused($isSearching)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)

                    if !model.request.query.isEmpty {
                        Button("Clear search", systemImage: "xmark") {
                            model.search("")
                        }
                        .buttonStyle(.icon(isFilled: false, size: 32, font: .system(size: 13, weight: .semibold), corner: Toolbar.buttonCorner))
                        .padding(.trailing, 4)
                    }

                    searchStatus
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.gray)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.trailing, 14)
                }
                .frame(height: 48)
                .frame(maxWidth: .infinity)
                .floating()

                Button {
                    isKindMenuOpen = false
                    isSearching = false
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    isCreateMenuOpen.toggle()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(isCreateMenuOpen ? Palette.ink : Palette.body)
                        .rotationEffect(.degrees(isCreateMenuOpen ? 45 : 0))
                        .frame(width: 48, height: 48)
                        .contentShape(Toolbar.shape)
                }
                .buttonStyle(ActionToggleStyle(isActive: isCreateMenuOpen))
                .accessibilityLabel(isCreateMenuOpen ? "Close menu" : "New")
            }
            .confirming(toast)
        }
    }

    private func createActionPill(_ title: String, delay: Double, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(FloatingActionPillStyle())
            .scaleEffect(isCreateMenuOpen ? 1 : 0.78, anchor: .bottomTrailing)
            .offset(y: isCreateMenuOpen ? 0 : 18)
            .opacity(isCreateMenuOpen ? 1 : 0)
            .animation(.spring(duration: 0.3, bounce: 0.22).delay(delay), value: isCreateMenuOpen)
    }

    @ViewBuilder private var searchStatus: some View {
        switch river.model {
        case .ready:
            if model.request.isSearch {
                Text("\(model.entries.count + model.similar.count)")
                    .monospacedDigit()
            }
        case .idle, .loading:
            Text("Preparing")
        case .downloading(let fraction):
            Text("\(Int(fraction * 100))%")
                .monospacedDigit()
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
        case .screenshot(let prepared):
            let entry = prepared.entry
            let picture = prepared.picture
            ScreenshotSheet(
                library: model.library,
                prepared: prepared,
                activeTag: model.picked,
                pick: { tag in
                    sheet = nil
                    model.navigate(kind: nil, tag: tag)
                },
                createNote: {
                    let note = try await model.note(from: picture, of: entry)
                    sheet = nil
                    path.append(OpenArticle(id: UUID(), entryID: note.id, entry: note, focusTitle: false))
                    toast.show("Note created", symbol: "doc.text")
                },
                openEditor: {
                    sheet = nil
                    path.append(OpenArticle(id: UUID(), entryID: entry.id, entry: entry, focusTitle: false))
                }
            )
            .environment(toast)
        case .settings:
            SettingsView(river: river)
                .presentationDetents([.medium])
        }
    }

    private func dismissPopovers() {
        isKindMenuOpen = false
        isCreateMenuOpen = false
        isTagPickerOpen = false
    }

    private func selectTab(_ tab: TabItem) {
        dismissPopovers()
        isHeaderHidden = false
        switch tab {
        case .primary(let shown):
            primaryShown = shown
            model.navigate(kind: shown.kind, tag: nil)
        case .tag(let tag):
            model.navigate(kind: nil, tag: tag)
        case .source(let source):
            model.navigate(kind: nil, tag: source)
        }
    }

    private func handleHorizontalSwipe(_ translation: CGSize) {
        guard selected.isEmpty, sheet == nil, pendingDelete == nil, !isKindMenuOpen, !isCreateMenuOpen, !isAddingTag, renaming == nil else {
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

    private func handleScrollOffset(_ offset: CGFloat) {
        if offset <= 8 {
            scrollAccumulator = 0
            lastScrollOffset = max(offset, 0)
            if isHeaderHidden {
                isHeaderHidden = false
            }
            return
        }
        let delta = offset - lastScrollOffset
        lastScrollOffset = offset
        guard abs(delta) >= 0.5 else { return }
        if (delta > 0) != (scrollAccumulator > 0) {
            scrollAccumulator = 0
        }
        scrollAccumulator += delta
        if scrollAccumulator > 24, !isHeaderHidden, !isSearching, !isAddingTag, renaming == nil, !isKindMenuOpen, model.tagUndo == nil {
            isHeaderHidden = true
            scrollAccumulator = 0
        } else if scrollAccumulator < -14, isHeaderHidden {
            isHeaderHidden = false
            scrollAccumulator = 0
        }
    }

    private func open(_ entry: LibraryEntry) {
        dismissPopovers()
        isSearching = false
        if entry.kind == .screen, let picture = entry.picture {
            opening?.cancel()
            let scale = displayScale
            opening = Task {
                let prepared = await PreparedScreenshot.prepare(
                    entry: entry, picture: picture, scale: scale, library: model.library
                )
                guard !Task.isCancelled, sheet == nil else { return }
                sheet = .screenshot(prepared)
            }
        } else {
            path.append(OpenArticle(id: UUID(), entryID: entry.id, entry: entry, focusTitle: false))
        }
    }

    private func newNote() {
        isSearching = false
        clearSelection()
        let tag = model.request.tag
        Task {
            do {
                let entry = try await model.newNote(tagged: tag)
                path.append(OpenArticle(id: UUID(), entryID: entry.id, entry: entry, focusTitle: true))
            } catch {
                toast.show("Could not create a note", symbol: "exclamationmark.triangle")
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

    private func delete(_ entry: LibraryEntry) {
        if selected.contains(entry.id), selected.count > 1 {
            requestDelete(selected)
            return
        }
        Task {
            if await model.delete(entry) {
                selected.remove(entry.id)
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

    private func clearSelection() {
        isTagPickerOpen = false
        selected.removeAll()
    }

    private func pruneSelection() {
        guard !selected.isEmpty else { return }
        let visible = Set(model.entries.map(\.id)).union(model.similar.map(\.id))
        let kept = selected.intersection(visible)
        if kept != selected {
            selected = kept
            if kept.isEmpty {
                isTagPickerOpen = false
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
                selected.subtract(ids)
                if selected.isEmpty {
                    isTagPickerOpen = false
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
                text = captured.isEmpty ? ((try? await library.item(entry.id).text) ?? "") : captured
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
}

private struct ActionToggleStyle: ButtonStyle {
    let isActive: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Toolbar.shape
                    .fill(Palette.raised)
                if isActive || configuration.isPressed {
                    Toolbar.shape
                        .fill(Palette.chip)
                }
            }
            .overlay(Toolbar.shape.strokeBorder(Palette.line))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct FloatingActionPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Toolbar.strong)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background {
                Toolbar.shape
                    .fill(Palette.raised)
                if configuration.isPressed {
                    Toolbar.shape
                        .fill(Palette.chip)
                }
            }
            .overlay(Toolbar.shape.strokeBorder(Palette.line))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Toolbar.shape)
    }
}
