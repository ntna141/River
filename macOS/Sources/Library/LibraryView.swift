import RiverCore
import RiverKit
import RiverMacKit
import SwiftUI

struct LibraryView: View {
    private enum Shown: String, CaseIterable, Identifiable {
        case all = "All"
        case docs = "Notes"
        case screens = "Images"

        var id: Self { self }
    }

    private enum Sheet: Identifiable {
        case screenshot(LibraryEntry, LibraryEntry.Picture)
        case settings

        var id: String {
            switch self {
            case .screenshot(let entry, _): "screenshot-\(entry.id.rawValue)"
            case .settings: "settings"
            }
        }
    }

    private static let margin: CGFloat = 32

    let river: River
    let progress: CatchProgress
    @State private var model: LibraryModel
    @State private var shown = Shown.all
    @State private var toast = Toast()
    @State private var opened: LibraryEntry?
    @State private var forward: LibraryEntry?
    @State private var swipe = SwipeProgress()
    @State private var sheet: Sheet?
    @State private var settings = SettingsRequest()
    @FocusState private var isSearching: Bool

    init(river: River, progress: CatchProgress) {
        self.river = river
        self.progress = progress
        _model = State(initialValue: LibraryModel(library: river.library))
    }

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 0) {
                header
                grid
            }
            .overlay(alignment: .bottom) {
                searchBar
            }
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
        }
        .background(Palette.window.ignoresSafeArea())
        .frame(minWidth: 760, minHeight: 520)
        .environment(toast)
        .task(id: model.request) {
            await model.watch(model.request)
        }
        .sheet(item: $sheet) { shown in
            content(of: shown)
                .background(OutsideClick(action: closeSheet))
                .presentationSizing(.fitted)
        }
        .focusedSceneValue(settings)
        .onChange(of: settings.opens) { sheet = .settings }
        .onAppear {
            isSearching = true
            EditorPool.shared.prepare()
        }
    }

    private var preview: LibraryEntry? {
        swipe.isForwarding ? forward : nil
    }

    private var entries: [LibraryEntry] {
        switch shown {
        case .all: model.entries
        case .docs: model.entries.filter { $0.kind == .doc }
        case .screens: model.entries.filter { $0.kind == .screen }
        }
    }

    private var header: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Shown.allCases) { tab($0.rawValue, kind: $0, tag: nil) }
                if !model.tabs.isEmpty {
                    Rectangle()
                        .fill(Palette.faint)
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 6)
                }
                ForEach(model.tabs, id: \.self) { tab($0, kind: .all, tag: $0) }
            }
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
                TextField("", text: Binding(get: { model.request.query }, set: { model.search($0) }))
                    .textFieldStyle(.plain)
                    .font(Control.label)
                    .foregroundStyle(Palette.ink)
                    .focused($isSearching)
                    .focusEffectDisabled()
                    .onExitCommand { model.search("") }
                    .accessibilityLabel("Search")
                    .frame(width: 220, height: Control.height)
                    .overlay(alignment: .leading) {
                        if model.request.query.isEmpty {
                            Text("Search")
                                .font(Control.label)
                                .foregroundStyle(Palette.gray)
                                .allowsHitTesting(false)
                        }
                    }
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

    private func tab(_ title: String, kind: Shown, tag: String?) -> some View {
        Button(title) {
            shown = kind
            if model.request.tag != tag {
                model.pick(tag)
            }
        }
        .buttonStyle(.tab(isOn: shown == kind && model.request.tag == tag))
    }

    private var grid: some View {
        LibraryGrid(
            entries: entries, library: model.library, query: model.request.query, tag: model.request.tag,
            loading: progress.loading,
            open: open,
            pick: {
                shown = .all
                model.pick($0)
            },
            delete: delete,
            loadMore: model.loadMore
        )
        .overlay(alignment: .topLeading) {
            if entries.isEmpty {
                empty
                    .padding(.horizontal, Self.margin)
                    .padding(.top, 70)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if let failure = model.failure {
            notice("Unreadable", Text("River could not read the library. \(failure)"))
        } else if !model.isLoaded {
            EmptyView()
        } else if model.request.isSearch {
            notice("Nothing", Text("No capture mentions \(Text(model.request.query.trimmingCharacters(in: .whitespaces)).foregroundStyle(.primary))."))
        } else if model.request.tag != nil || shown != .all {
            notice("Nothing", Text("Nothing here yet."))
        } else {
            notice("Empty", Text("Press \(Text("⇧⌘").foregroundStyle(.primary)) on any window to capture it."))
        }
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
                Text("\(entries.count)")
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

    private func detail(_ entry: LibraryEntry) -> some View {
        ArticleView(
            library: model.library, entry: entry, tag: model.request.tag, close: goBack,
            pick: { tag in
                show(tagged: tag)
                goBack()
            },
            showPicture: entry.kind == .doc ? entry.picture.map { picture in { sheet = .screenshot(entry, picture) } } : nil
        )
        .id(entry.id)
    }

    private func show(tagged tag: String) {
        shown = .all
        if model.request.tag != tag {
            model.pick(tag)
        }
    }

    private func open(_ entry: LibraryEntry) {
        if entry.kind == .screen, let picture = entry.picture {
            sheet = .screenshot(entry, picture)
        } else {
            edit(entry)
        }
    }

    private func edit(_ entry: LibraryEntry) {
        swipe.settle(open: true)
        forward = nil
        withAnimation(.smooth(duration: 0.3)) {
            opened = entry
        }
    }

    private func goBack() {
        guard sheet == nil, let page = opened else { return }
        forward = page
        swipe.release()
        withAnimation(.smooth(duration: 0.26)) {
            opened = nil
        }
        isSearching = true
    }

    private func goForward() {
        guard sheet == nil, opened == nil, let page = forward else { return }
        swipe.settle(open: true)
        withAnimation(.smooth(duration: 0.3)) {
            opened = page
        }
    }

    private func finishSwipe(_ direction: SwipeNavigation.Direction?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            switch direction {
            case .back where opened != nil:
                forward = opened
                opened = nil
                isSearching = true
            case .forward where opened == nil && forward != nil:
                opened = forward
            default:
                break
            }
            swipe.settle(open: opened != nil)
        }
    }

    private func delete(_ entry: LibraryEntry) {
        Task {
            if await model.delete(entry) {
                if forward?.id == entry.id {
                    forward = nil
                }
                toast.show("Deleted", symbol: "trash")
            } else {
                toast.show("Could not delete", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func closeSheet() {
        sheet = nil
    }

    private func isShowing(_ entry: LibraryEntry) -> Bool {
        if case .screenshot(let shown, _) = sheet {
            shown.id == entry.id
        } else {
            false
        }
    }

    @ViewBuilder private func content(of sheet: Sheet) -> some View {
        switch sheet {
        case .screenshot(let entry, let picture):
            ScreenshotSheet(
                library: model.library, entry: entry, picture: picture, tag: model.request.tag, close: closeSheet,
                pick: { tag in
                    closeSheet()
                    show(tagged: tag)
                    goBack()
                },
                createNote: {
                    let note = try await model.note(from: picture, of: entry)
                    guard isShowing(entry) else { return }
                    closeSheet()
                    edit(note)
                    toast.show("Note created", symbol: "doc.text")
                },
                openEditor: {
                    guard isShowing(entry) else { return }
                    closeSheet()
                    edit(entry)
                }
            )
        case .settings:
            SettingsView(close: closeSheet)
        }
    }
}

struct DetailBar<Actions: View>: View {
    let from: String
    let close: () -> Void
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            Button("Library", systemImage: "arrow.left", action: close)
                .buttonStyle(.quiet)
                .padding(.leading, -9)
                .keyboardShortcut(.cancelAction)
                .help("Back to the library (⌘[)")
            Text(from)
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
