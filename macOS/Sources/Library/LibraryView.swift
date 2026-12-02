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

    private enum OpenPage {
        case prepared(PreparedArticle)
        case lazy(UUID, LibraryEntry)

        var id: UUID {
            switch self {
            case .prepared(let article): article.id
            case .lazy(let id, _): id
            }
        }

        var entry: LibraryEntry {
            switch self {
            case .prepared(let article): article.entry
            case .lazy(_, let entry): entry
            }
        }

        var prepared: PreparedArticle? {
            if case .prepared(let article) = self { article } else { nil }
        }
    }

    private struct ForwardPage {
        let id: UUID
        let entry: LibraryEntry
    }

    private static let margin: CGFloat = 32
    private static let detailBarHeight: CGFloat = 56

    let river: River
    let progress: CatchProgress
    let settings: SettingsRequest
    @Environment(\.displayScale) private var displayScale
    @State private var model: LibraryModel
    @State private var toast = Toast()
    @State private var opened: OpenPage?
    @State private var forward: ForwardPage?
    @State private var swipe = SwipeProgress()
    @State private var sheet: Sheet?
    @State private var isMatchesExpanded = false
    @State private var isAddingTag = false
    @State private var renaming: String?
    @State private var stage = EditorStage()
    @State private var opening: Task<Void, Never>?
    @State private var isSearchOpen = false
    @State private var selected: Set<Item.ID> = []
    @State private var isTagPickerOpen = false
    @State private var pendingDelete: Set<Item.ID>?
    @State private var searchClicks = ClickAway()
    @FocusState private var isSearching: Bool

    init(river: River, progress: CatchProgress, settings: SettingsRequest) {
        self.river = river
        self.progress = progress
        self.settings = settings
        _model = State(initialValue: LibraryModel(library: river.library))
    }

    var body: some View {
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
            .background(Palette.window.ignoresSafeArea())
            .allowsHitTesting(opened == nil && pendingDelete == nil)
            .accessibilityHidden(opened != nil || pendingDelete != nil)
            if let page = opened ?? preview {
                PageHost(content: detail(page).background(Palette.page.ignoresSafeArea()).environment(toast), swipe: swipe)
                    .ignoresSafeArea()
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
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
        .animation(.easeOut(duration: 0.14), value: pendingDelete != nil)
        .background {
            SwipeNavigation(
                canGoBack: sheet == nil && opened != nil, canGoForward: sheet == nil && opened == nil && forward != nil,
                progress: swipe, finish: finishSwipe, go: { $0 == .back ? goBack() : goForward() }
            )
            Button("Forward", action: goForward)
                .keyboardShortcut("]", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Search", action: startSearch)
                .keyboardShortcut("f", modifiers: .command)
                .disabled(opened != nil)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Select All", action: selectAll)
                .keyboardShortcut("a", modifiers: .command)
                .disabled(!canUseGridShortcuts || (entries.isEmpty && similar.isEmpty))
                .opacity(0)
                .accessibilityHidden(true)
            EscapeKey(isEnabled: isTagPickerOpen && pendingDelete == nil) {
                isTagPickerOpen = false
            }
            EscapeKey(isEnabled: canUseGridShortcuts && !selected.isEmpty, action: clearSelection)
            Button("Clear Selection", action: clearSelection)
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(!canUseGridShortcuts || selected.isEmpty)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Close Tag Picker") { isTagPickerOpen = false }
                .keyboardShortcut(.escape, modifiers: [])
                .disabled(!isTagPickerOpen || pendingDelete != nil)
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
        }
        .background(Palette.window.ignoresSafeArea())
        .frame(minWidth: 380, minHeight: 420)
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
        .onChange(of: settings.opens) {
            openSettingsIfPending()
        }
        .onAppear {
            EditorPool.shared.prepareDeferred()
            openSettingsIfPending()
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

    private var header: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Shown.allCases) { tab($0.rawValue, kind: $0, tag: nil) }
                Rectangle()
                    .fill(Palette.faint)
                    .frame(width: 1, height: 14)
                    .padding(.horizontal, 6)
                ZStack(alignment: .leading) {
                    if isAddingTag {
                        NewTagField(isAdding: $isAddingTag, isTab: true, add: model.add)
                            .frame(width: 150)
                            .transition(.opacity)
                    } else {
                        Button("New tag", systemImage: "plus") { isAddingTag = true }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.tabGlyph)
                            .help("New tag")
                            .transition(.opacity)
                    }
                }
                .frame(width: isAddingTag ? 150 : Control.height, alignment: .leading)
                .clipped()
                ForEach(model.tabs, id: \.self) { tag in
                    if renaming == tag {
                        NewTagField(
                            isAdding: Binding(get: { renaming == tag }, set: { if !$0 { renaming = nil } }), isTab: true,
                            initial: tag
                        ) { model.rename(tag, to: $0) }
                        .frame(width: 150)
                    } else if model.isSource(tag) {
                        tab(tag, kind: .all, tag: tag)
                    } else {
                        tab("#\(tag)", kind: .all, tag: tag)
                            .contextMenu {
                                Button("Rename") { renaming = tag }
                                Button("Delete Tag") { model.remove(tag) }
                            }
                    }
                }
            }
            .animation(.easeOut(duration: 0.2), value: isAddingTag)
        }
        .padding(.horizontal, Self.margin)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private var canUseGridShortcuts: Bool {
        opened == nil && sheet == nil && !isSearching && !isAddingTag && renaming == nil && !isTagPickerOpen && pendingDelete == nil
    }

    private var selectedEntries: [LibraryEntry] {
        guard !selected.isEmpty else { return [] }
        return (entries + similar).filter { selected.contains($0.id) }
    }

    @ViewBuilder private var bottomBar: some View {
        Group {
            if selected.isEmpty {
                searchBar
            } else {
                selectionBar
            }
        }
        .animation(.easeOut(duration: 0.16), value: selected.isEmpty)
    }

    private var selectionBar: some View {
        VStack(spacing: 8) {
            if isTagPickerOpen {
                SelectionTagPicker(
                    tags: model.userTags,
                    selected: selectedEntries,
                    toggle: { tag, add in toggleTag(selected, tag: tag, add: add) },
                    create: { tag in createAndApplyTag(tag, to: selected) },
                    close: { isTagPickerOpen = false }
                )
                .floating()
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
            }
            HStack(spacing: 2) {
                Text("\(selected.count) selected")
                    .font(Control.strong)
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 10)
                BarDivider()
                ToolButton(letter: "#", help: "Tag selected items (T)", weight: .semibold, isActive: isTagPickerOpen) {
                    isTagPickerOpen.toggle()
                }
                ToolButton(symbol: "trash", help: "Delete selected items (⌫)") {
                    requestDelete(selected)
                }
                BarDivider()
                ToolButton(symbol: "xmark", help: "Clear selection (esc)", action: clearSelection)
            }
            .padding(5)
            .floating()
            .confirming(toast)
        }
        .padding(.bottom, 20)
        .animation(.easeOut(duration: 0.14), value: isTagPickerOpen)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Image(systemName: "magnifyingglass")
                    .font(Control.symbol)
                    .foregroundStyle(Palette.gray)
                    .frame(width: Control.height, height: Control.height)
                    .contentShape(.rect)
                    .onTapGesture(perform: startSearch)
                searchField
                    .frame(minWidth: 120, idealWidth: 220, maxWidth: 220)
                    .frame(height: Control.height)
                searchStatus
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.gray)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.trailing, 10)
            }
            .padding(5)
            .floating()
            ToolButton(symbol: "gearshape", help: "Settings") { sheet = .settings }
                .padding(5)
                .floating()
        }
        .confirming(toast)
        .padding(.horizontal, 16)
        .padding(.bottom, 20)
    }

    @ViewBuilder private var searchField: some View {
        if isSearchOpen {
            TextField("", text: Binding(get: { model.request.query }, set: { model.search($0) }))
                .textFieldStyle(.plain)
                .font(Control.label)
                .foregroundStyle(Palette.ink)
                .focused($isSearching)
                .focusEffectDisabled()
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
            .font(Control.label)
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
                renaming = tag
                return
            }
            model.show(kind.kind)
            if model.picked != tag {
                model.pick(tag)
            }
        }
        .buttonStyle(.tab(isOn: shown == kind && model.picked == tag))
    }

    private var grid: some View {
        LibraryGrid(
            entries: entries, similar: similar, isSimilarLoading: model.isSearchingMeaning,
            isMatchesExpanded: isMatchesExpanded, library: model.library, query: model.request.query,
            tag: model.picked, loading: progress.loading,
            selected: selected, userTags: model.userTags,
            open: open,
            toggleSelect: toggleSelect,
            clearSelection: clearSelection,
            pick: {
                model.show(nil)
                model.pick($0)
            },
            pin: togglePin,
            move: movePin,
            dragging: { $0 ? model.holdUpdates() : model.releaseUpdates() },
            delete: delete,
            deleteSelected: requestDelete,
            toggleTag: toggleTag,
            copyText: copyText,
            copyLink: copyLink,
            loadMore: model.loadMore,
            toggleMatches: { isMatchesExpanded.toggle() },
            create: showsNewNote ? { newNote() } as () -> Void : nil
        )
        .overlay(alignment: .topLeading) {
            if let failure = model.failure {
                notice("Unreadable", Text("River could not read the library. \(failure)"))
                    .padding(.horizontal, Self.margin)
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

    @ViewBuilder private var searchStatus: some View {
        switch river.model {
        case .ready:
            if model.request.isSearch {
                Text("\(entries.count + similar.count)")
            }
        case .idle, .loading:
            Text("Preparing search")
        case .downloading(let fraction):
            Text("Downloading the search model \(Int(fraction * 100))%")
        case .failed:
            HStack(spacing: 10) {
                Text("Search by meaning is unavailable")
                Button("Try again", systemImage: "arrow.clockwise") {
                    Task { await river.prepareModel() }
                }
                .buttonStyle(.quiet)
            }
        }
    }

    private func detail(_ page: OpenPage) -> some View {
        ArticleView(
            library: model.library, entry: page.entry, prepared: page.prepared, tag: model.picked,
            isEscapeOn: opened != nil, close: goBack,
            pick: { tag in
                show(tagged: tag)
                goBack()
            }
        )
        .id(page.id)
    }

    private func show(tagged tag: String) {
        model.show(nil)
        if model.picked != tag {
            model.pick(tag)
        }
    }

    private func open(_ entry: LibraryEntry) {
        if entry.kind == .screen, let picture = entry.picture {
            openScreenshot(entry, picture)
        } else {
            edit(entry)
        }
    }

    private func openScreenshot(_ entry: LibraryEntry, _ picture: LibraryEntry.Picture) {
        opening?.cancel()
        let scale = displayScale
        opening = Task {
            let prepared = await ScreenshotSheet.prepare(entry: entry, picture: picture, scale: scale, library: model.library)
            guard !Task.isCancelled, sheet == nil, opened == nil else { return }
            sheet = .screenshot(prepared)
        }
    }

    private func edit(_ entry: LibraryEntry) {
        opening?.cancel()
        opening = Task {
            guard let prepared = await prepareArticle(for: entry) else { return }
            guard !Task.isCancelled, sheet == nil, opened == nil else {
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
        withAnimation(.smooth(duration: duration)) {
            opened = .prepared(prepared)
        }
    }

    private func prepareArticle(for entry: LibraryEntry) async -> PreparedArticle? {
        let library = model.library
        let webView = EditorPool.shared.take()
        stage.stage(webView)
        async let stateTask = try? await library.state(of: entry.id)
        async let picturesTask = ArticleView.pictures(of: entry.id, in: library)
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
        await webView.load(
            pictures: pictures, title: titled.title, text: titled.body, library: library
        )
        guard !Task.isCancelled else {
            stage.discard(webView)
            return nil
        }
        stage.release(webView)
        return PreparedArticle(id: UUID(), entry: entry, initial: state, isGone: false, pictures: pictures, webView: webView)
    }

    private func goBack() {
        opening?.cancel()
        model.releaseUpdates()
        guard sheet == nil, let page = opened else { return }
        forward = ForwardPage(id: UUID(), entry: page.entry)
        swipe.release()
        withAnimation(.smooth(duration: 0.26)) {
            opened = nil
        }
    }

    private func goForward() {
        guard sheet == nil, opened == nil, let page = forward else { return }
        edit(page.entry)
    }

    private func finishSwipe(_ direction: SwipeNavigation.Direction?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            switch direction {
            case .back where opened != nil:
                if let page = opened {
                    forward = ForwardPage(id: UUID(), entry: page.entry)
                }
                opened = nil
            case .forward where opened == nil && forward != nil:
                if let page = forward {
                    opened = .lazy(page.id, page.entry)
                    isSearching = false
                }
            default:
                break
            }
            swipe.settle(open: opened != nil)
        }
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
            model.holdUpdates()
            do {
                let entry = try await model.newNote(tagged: tag)
                let state = try? await model.library.state(of: entry.id)
                guard !Task.isCancelled, sheet == nil, opened == nil else {
                    stage.discard(webView)
                    model.releaseUpdates()
                    return
                }
                stage.release(webView)
                webView.focusesTitle = state != nil
                let prepared = PreparedArticle(
                    id: UUID(), entry: entry, initial: state, isGone: state == nil, pictures: [:], webView: webView
                )
                present(prepared, duration: 0.18)
                model.releaseUpdates(after: .milliseconds(220))
            } catch {
                stage.discard(webView)
                model.releaseUpdates()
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

    private func movePin(_ entry: LibraryEntry, after previous: LibraryEntry?, before next: LibraryEntry?) {
        Task {
            if await !model.movePin(entry, after: previous, before: next) {
                toast.show("Could not move", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func delete(_ entry: LibraryEntry) {
        Task {
            if await model.delete(entry) {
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
        selected.removeAll()
    }

    private func pruneSelection() {
        guard !selected.isEmpty else { return }
        let visible = Set(entries.map(\.id)).union(similar.map(\.id))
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
                let captured = await ScreenshotSheet.capturedText(for: entry.id, picture: picture, library: library)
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

    private func copyLink(_ entry: LibraryEntry) {
        guard let link = entry.link else { return }
        Clipboard.copy(link.absoluteString)
        toast.show("Link copied")
    }

    private func createAndApplyTag(_ raw: String, to ids: Set<Item.ID>) {
        let name = raw.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "-")
        guard !name.isEmpty else { return }
        toggleTag(ids, tag: name, add: true)
    }

    private func openSettingsIfPending() {
        guard settings.consume() else { return }
        opening?.cancel()
        clearSelection()
        sheet = .settings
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
                    show(tagged: tag)
                    goBack()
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
            SettingsView(close: closeSheet)
        }
    }
}

struct DetailBar<Info: View, Actions: View>: View {
    let close: () -> Void
    var isEscapeOn = true
    @ViewBuilder let info: Info
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Button("Library", systemImage: "arrow.left", action: close)
                .buttonStyle(.soft)
                .keyboardShortcut(isEscapeOn ? .cancelAction : nil)
                .help("Back to the library (esc)")
            info
                .font(.system(size: 12))
                .foregroundStyle(Palette.gray)
                .lineLimit(1)
                .padding(.leading, 5)
            Spacer(minLength: 12)
            actions
        }
        .padding(EdgeInsets(top: 16, leading: 32, bottom: 12, trailing: 32))
        .background {
            Button("Back", action: close)
                .keyboardShortcut("[", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

private struct DeleteConfirmDialog: View {
    let count: Int
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture(perform: cancel)
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Delete \(count) items?")
                        .font(.system(size: 15, weight: .semibold))
                        .kerning(-0.2)
                        .foregroundStyle(Palette.ink)
                    Text("This permanently removes them from your library.")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.gray)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    Button("Cancel", action: cancel)
                        .buttonStyle(.quiet)
                        .keyboardShortcut(.cancelAction)
                    Button("Delete", action: confirm)
                        .buttonStyle(.destructive)
                }
            }
            .padding(20)
            .frame(width: 320)
            .surface(RoundedRectangle(cornerRadius: 14, style: .continuous), radius: 24, y: 10)
        }
        .background(EscapeKey(isEnabled: true, action: cancel))
    }
}

private struct SelectionTagPicker: View {
    private enum Mark {
        case none, some, all
    }

    let tags: [String]
    let selected: [LibraryEntry]
    let toggle: (String, Bool) -> Void
    let create: (String) -> Void
    let close: () -> Void

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    private var normalisedDraft: String {
        draft.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "-")
    }

    private var matchingTags: [String] {
        let term = normalisedDraft
        guard !term.isEmpty else { return tags }
        return tags.filter { $0.localizedStandardContains(term) }
    }

    private var canCreate: Bool {
        let name = normalisedDraft
        return !name.isEmpty && !tags.contains(name)
    }

    private var listHeight: CGFloat {
        let count = matchingTags.count + (canCreate ? 1 : 0)
        return min(CGFloat(count) * Control.height + CGFloat(max(count - 1, 0)) * 2, 210)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("#")
                    .font(Control.strong)
                    .foregroundStyle(Palette.gray)
                TextField("Find or create tag", text: $draft)
                    .textFieldStyle(.plain)
                    .font(Control.label)
                    .foregroundStyle(Palette.ink)
                    .focused($isFocused)
                    .focusEffectDisabled()
                    .onSubmit(submit)
                    .onExitCommand(perform: close)
            }
            .padding(.horizontal, 8)
            .frame(height: Control.height)
            .background(Palette.chip, in: Control.shape)

            if matchingTags.isEmpty && !canCreate {
                Text("Type a name to create a tag")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.gray)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(matchingTags, id: \.self) { tag in
                            row(for: tag)
                        }
                        if canCreate {
                            createRow(named: normalisedDraft)
                        }
                    }
                }
                .frame(height: listHeight)
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(8)
        .frame(width: 224)
        .onAppear {
            Task { isFocused = true }
        }
    }

    private func mark(for tag: String) -> Mark {
        let count = selected.filter { $0.topics.contains(tag) }.count
        if count == 0 {
            return .none
        }
        return count == selected.count ? .all : .some
    }

    private func row(for tag: String) -> some View {
        let state = mark(for: tag)
        return Button {
            toggle(tag, state != .all)
        } label: {
            Hovering { isHovered, _ in
                HStack(spacing: 8) {
                    Group {
                        switch state {
                        case .all:
                            Image(systemName: "checkmark")
                                .foregroundStyle(Palette.ink)
                        case .some:
                            Image(systemName: "minus")
                                .foregroundStyle(Palette.gray)
                        case .none:
                            Color.clear
                        }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 12, height: 12)
                    Text("#\(tag)")
                        .font(Control.label)
                        .foregroundStyle(state == .all || isHovered ? Palette.ink : Palette.body)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: Control.height)
                .background(isHovered ? Palette.chip : .clear, in: Control.shape)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }

    private func createRow(named name: String) -> some View {
        Button {
            create(name)
            draft = ""
        } label: {
            Hovering { isHovered, _ in
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.gray)
                        .frame(width: 12, height: 12)
                    Text("Create #\(name)")
                        .font(Control.label)
                        .foregroundStyle(isHovered ? Palette.ink : Palette.body)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: Control.height)
                .background(isHovered ? Palette.chip : .clear, in: Control.shape)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }

    private func submit() {
        let name = normalisedDraft
        guard !name.isEmpty else { return }
        if tags.contains(name) {
            toggle(name, mark(for: name) != .all)
        } else {
            create(name)
        }
        draft = ""
    }
}
