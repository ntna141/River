import RiverCore
import RiverKit
import RiverMacKit
import SwiftUI

struct LibraryView: View {
    private enum Shown: String, CaseIterable, Identifiable {
        case all = "Home"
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
    @Environment(\.displayScale) private var displayScale
    @State private var model: LibraryModel
    @State private var toast = Toast()
    @State private var opened: OpenPage?
    @State private var forward: ForwardPage?
    @State private var swipe = SwipeProgress()
    @State private var sheet: Sheet?
    @State private var settings = SettingsRequest()
    @State private var isMatchesExpanded = false
    @State private var isAddingTag = false
    @State private var renaming: String?
    @State private var stage = EditorStage()
    @State private var opening: Task<Void, Never>?
    @State private var isSearchOpen = false
    @FocusState private var isSearching: Bool

    init(river: River, progress: CatchProgress) {
        self.river = river
        self.progress = progress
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
            .overlay(alignment: .bottom) {
                searchBar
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
        }
        .background(Palette.window.ignoresSafeArea())
        .frame(minWidth: 760, minHeight: 520)
        .environment(toast)
        .task(id: model.request) {
            await model.watch(model.request)
        }
        .onChange(of: model.request.query) { isMatchesExpanded = false }
        .onChange(of: model.picked) { isMatchesExpanded = false }
        .onChange(of: model.request.kind) { isMatchesExpanded = false }
        .onChange(of: isSearching) {
            if !isSearching, model.request.query.isEmpty {
                isSearchOpen = false
            }
        }
        .sheet(item: $sheet) { shown in
            content(of: shown)
                .background(OutsideClick(action: closeSheet))
                .presentationSizing(.fitted)
        }
        .focusedSceneValue(settings)
        .onChange(of: settings.opens) {
            opening?.cancel()
            sheet = .settings
        }
        .onAppear {
            EditorPool.shared.prepare()
        }
        .onDisappear {
            opening?.cancel()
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
                    .frame(width: 220, height: Control.height)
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
            open: open,
            pick: {
                model.show(nil)
                model.pick($0)
            },
            pin: togglePin,
            move: movePin,
            dragging: { $0 ? model.holdUpdates() : model.releaseUpdates() },
            delete: delete,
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
            library: model.library, entry: page.entry, prepared: page.prepared, tag: model.picked, close: goBack,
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
        async let stateTask = try? await library.state(of: entry.id)
        async let picturesTask = ArticleView.pictures(of: entry.id, in: library)
        let (state, pictures) = await (stateTask, picturesTask)
        guard !Task.isCancelled else { return nil }
        guard let state else {
            return PreparedArticle(id: UUID(), entry: entry, initial: nil, isGone: true, pictures: pictures, webView: nil)
        }
        let webView = EditorPool.shared.take()
        stage.stage(webView)
        await webView.waitUntilReady()
        guard !Task.isCancelled else {
            stage.discard(webView)
            return nil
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
                if forward?.entry.id == entry.id {
                    forward = nil
                }
                toast.show("Deleted", symbol: "trash")
            } else {
                toast.show("Could not delete", symbol: "exclamationmark.triangle")
            }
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
                .help("Back to the library (⌘[)")
            info
                .font(.system(size: 12))
                .foregroundStyle(Palette.gray)
                .lineLimit(1)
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
