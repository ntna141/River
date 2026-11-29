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

    private struct Placed: Identifiable {
        let cell: GridBand.Cell
        let entry: LibraryEntry

        var id: Item.ID { entry.id }
    }

    private static let margin: CGFloat = 32
    private static let gap: CGFloat = 18
    private static let rowHeight: CGFloat = 208
    private static let minimumWidth: CGFloat = 240

    let river: River
    let progress: CatchProgress
    @State private var model: LibraryModel
    @State private var shown = Shown.all
    @State private var toast = Toast()
    @State private var opened: LibraryEntry?
    @State private var forward: LibraryEntry?
    @State private var swipe = SwipeProgress()
    @FocusState private var isSearching: Bool

    init(river: River, progress: CatchProgress) {
        self.river = river
        self.progress = progress
        _model = State(initialValue: LibraryModel(library: river.library))
    }

    var body: some View {
        GeometryReader { area in
            ZStack {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    grid
                }
                .overlay(alignment: .bottom) {
                    searchBar
                }
                .modifier(LibraryParallax(progress: swipe, isCovered: opened != nil, width: area.size.width))
                .allowsHitTesting(opened == nil)
                .accessibilityHidden(opened != nil)
                if let page = opened ?? (swipe.isForwarding ? forward : nil) {
                    detail(page)
                        .background(Palette.page.ignoresSafeArea())
                        .background(alignment: .leading) {
                            LinearGradient(colors: [.clear, Palette.float], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 16)
                                .offset(x: -16)
                                .allowsHitTesting(false)
                        }
                        .modifier(PageSlide(progress: swipe, isOpen: opened != nil, width: area.size.width))
                        .transition(.move(edge: .trailing))
                        .zIndex(1)
                }
            }
            .background {
                SwipeNavigation(
                    canGoBack: opened != nil, canGoForward: opened == nil && forward != nil, progress: swipe,
                    finish: finishSwipe, go: { $0 == .back ? goBack() : goForward() }
                )
                Button("Forward", action: goForward)
                    .keyboardShortcut("]", modifiers: .command)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .bottom) {
            ToastView(toast: toast)
        }
        .background(Palette.window.ignoresSafeArea())
        .frame(minWidth: 760, minHeight: 520)
        .environment(toast)
        .task(id: model.request) {
            await model.watch(model.request)
        }
        .onAppear {
            isSearching = true
            EditorPool.shared.prepare()
        }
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
            HStack(spacing: 2) {
                ForEach(Shown.allCases) { tab($0.rawValue, kind: $0, tag: nil) }
                ForEach(model.tabs, id: \.self) { tab($0, kind: .all, tag: $0) }
            }
        }
        .padding(.horizontal, Self.margin)
        .padding(.top, 20)
    }

    private var searchBar: some View {
        HStack(spacing: 2) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSearching ? Palette.ink : Palette.gray)
                TextField("Search", text: Binding(get: { model.request.query }, set: { model.search($0) }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .focused($isSearching)
                    .onExitCommand { model.search("") }
                    .frame(width: 260)
                searchStatus
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.gray)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            BarDivider()
            SettingsLink {
                BarIcon(symbol: "gearshape")
            }
            .buttonStyle(.plain)
            .help("Settings")
        }
        .padding(4)
        .floating()
        .hiddenWhileToasting(toast)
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
        GeometryReader { area in
            let inner = max(area.size.width - Self.margin * 2, Self.minimumWidth)
            let columns = max(1, Int((inner + Self.gap) / (Self.minimumWidth + Self.gap)))
            let width = (inner - Self.gap * CGFloat(columns - 1)) / CGFloat(columns)
            let entries = entries
            let bands = GridPacking.bands(spans: entries.map { $0.isTall ? 2 : 1 }, columns: columns)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Self.gap) {
                    ForEach(bands) { band in
                        self.band(band, of: entries, width: width)
                            .onAppear {
                                if band.id == bands.last?.id {
                                    model.loadMore()
                                }
                            }
                    }
                }
                .padding(EdgeInsets(top: 24, leading: Self.margin, bottom: 96, trailing: Self.margin))
            }
            .scrollIndicators(.hidden)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 22)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 72)
                    Color.clear.frame(height: 12)
                }
            }
            .overlay(alignment: .topLeading) {
                if entries.isEmpty {
                    empty
                        .padding(.horizontal, Self.margin)
                        .padding(.top, 70)
                }
            }
        }
    }

    private func band(_ band: GridBand, of entries: [LibraryEntry], width: CGFloat) -> some View {
        let placed = band.cells.map { Placed(cell: $0, entry: entries[$0.index]) }
        return ZStack(alignment: .topLeading) {
            ForEach(placed) { placed in
                LibraryCard(
                    entry: placed.entry, library: model.library, query: model.request.query, tag: model.request.tag,
                    isLoading: progress.loading.contains(placed.entry.id),
                    open: { open(placed.entry) },
                    pick: {
                        shown = .all
                        model.pick($0)
                    },
                    delete: { delete(placed.entry) }
                )
                .frame(width: width, height: Self.height(rows: placed.cell.rows))
                .offset(
                    x: CGFloat(placed.cell.column) * (width + Self.gap),
                    y: CGFloat(placed.cell.row) * (Self.rowHeight + Self.gap)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: Self.height(rows: band.rows), alignment: .topLeading)
    }

    private static func height(rows: Int) -> CGFloat {
        rowHeight * CGFloat(rows) + gap * CGFloat(rows - 1)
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
            HStack(spacing: 12) {
                Text("Search by meaning is unavailable")
                Button("Try again") {
                    Task { await river.prepareModel() }
                }
                .buttonStyle(.quiet)
            }
        }
    }

    @ViewBuilder private func detail(_ entry: LibraryEntry) -> some View {
        let pick = { (tag: String) in
            shown = .all
            if model.request.tag != tag {
                model.pick(tag)
            }
            goBack()
        }
        switch entry.kind {
        case .doc:
            ArticleView(library: model.library, entry: entry, tag: model.request.tag, close: goBack, pick: pick) {
                turn(entry, into: $0)
            }
            .id(entry.id)
        case .screen:
            PictureView(library: model.library, entry: entry, tag: model.request.tag, close: goBack, pick: pick) {
                turn(entry, into: $0)
            }
            .id(entry.id)
        }
    }

    private func open(_ entry: LibraryEntry) {
        swipe.reset()
        forward = nil
        withAnimation(.smooth(duration: 0.3)) {
            opened = entry
        }
    }

    private func goBack() {
        guard let page = opened else { return }
        forward = page
        withAnimation(.smooth(duration: 0.26)) {
            opened = nil
        }
        isSearching = true
    }

    private func goForward() {
        guard opened == nil, let page = forward else { return }
        swipe.reset()
        withAnimation(.smooth(duration: 0.3)) {
            opened = page
        }
    }

    private func finishSwipe(_ direction: SwipeNavigation.Direction?) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            switch direction {
            case .back:
                forward = opened
                opened = nil
            case .forward:
                opened = forward
            case nil:
                break
            }
            swipe.reset()
        }
        if direction == .back {
            isSearching = true
        }
    }

    private func delete(_ entry: LibraryEntry) {
        Task {
            if await model.delete(entry) {
                if forward?.id == entry.id {
                    forward = nil
                }
                toast.show("Deleted", symbol: "trash")
            }
        }
    }

    private func turn(_ entry: LibraryEntry, into kind: Item.Kind) {
        Task {
            if let shown = await model.show(entry, as: kind) {
                if opened == nil {
                    open(shown)
                } else {
                    opened = shown
                }
            }
        }
    }
}

extension View {
    func floating() -> some View {
        background(Palette.raised, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.line))
            .shadow(color: Palette.float, radius: 15, y: 10)
    }
}

struct DetailBar<Actions: View>: View {
    let from: String
    let close: () -> Void
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 18) {
            Button(action: close) {
                Label("Library", systemImage: "arrow.left")
            }
            .buttonStyle(.quiet)
            .keyboardShortcut(.cancelAction)
            .help("Back to the library (⌘[)")
            Text(from)
                .font(.system(size: 12, weight: .medium))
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

@MainActor @Observable
final class Toast {
    private(set) var text = ""
    private(set) var symbol = "checkmark"
    private(set) var isShown = false
    private var hiding: Task<Void, Never>?

    func show(_ text: String, symbol: String = "checkmark") {
        self.text = text
        self.symbol = symbol
        isShown = true
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled {
                isShown = false
            }
        }
    }
}

struct ToastView: View {
    let toast: Toast

    var body: some View {
        Label(toast.text, systemImage: toast.symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 16)
            .frame(height: 38)
            .floating()
            .scaleEffect(toast.isShown ? 1 : 0.92, anchor: .bottom)
            .opacity(toast.isShown ? 1 : 0)
            .animation(.spring(duration: 0.35, bounce: 0.2), value: toast.isShown)
            .padding(.bottom, 20)
            .allowsHitTesting(false)
    }
}

extension View {
    func hiddenWhileToasting(_ toast: Toast) -> some View {
        opacity(toast.isShown ? 0 : 1)
            .animation(.easeOut(duration: 0.15), value: toast.isShown)
    }
}
