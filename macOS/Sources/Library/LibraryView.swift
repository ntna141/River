import RiverCore
import RiverKit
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
    @State private var model: LibraryModel
    @State private var shown = Shown.all
    @State private var opened: LibraryEntry?
    @State private var toast = Toast()
    @FocusState private var isSearching: Bool

    init(river: River) {
        self.river = river
        _model = State(initialValue: LibraryModel(library: river.library))
    }

    var body: some View {
        ZStack {
            VStack(alignment: .leading, spacing: 0) {
                header
                grid
            }
            .overlay(alignment: .bottomTrailing) { kinds }
            .overlay(alignment: .bottomLeading) { status }
            .allowsHitTesting(opened == nil)
            .accessibilityHidden(opened != nil)
            if let opened {
                detail(opened)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            ToastView(toast: toast)
        }
        .background(Palette.window.ignoresSafeArea())
        .frame(minWidth: 760, minHeight: 520)
        .environment(toast)
        .animation(.easeOut(duration: 0.18), value: opened?.id)
        .task(id: model.request) {
            await model.watch(model.request)
        }
        .onAppear { isSearching = true }
    }

    private var entries: [LibraryEntry] {
        switch shown {
        case .all: model.entries
        case .docs: model.entries.filter { $0.kind == .doc }
        case .screens: model.entries.filter { $0.kind == .screen }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isSearching ? Palette.ink : Palette.gray)
                TextField("Search", text: Binding(get: { model.request.query }, set: { model.search($0) }))
                    .textFieldStyle(.plain)
                    .font(.system(size: 20, weight: .semibold))
                    .focused($isSearching)
                    .onExitCommand { model.search("") }
                if model.request.isSearch {
                    Text("\(entries.count)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.gray)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) {
                    tab("All", tag: nil)
                    ForEach(model.tabs, id: \.self) { tab($0, tag: $0) }
                }
            }
        }
        .padding(.horizontal, Self.margin)
        .padding(.top, 20)
    }

    private func tab(_ title: String, tag: String?) -> some View {
        Button(title) {
            if model.request.tag != tag {
                model.pick(tag)
            }
        }
        .buttonStyle(.quiet(isOn: model.request.tag == tag))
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
                    open: { opened = placed.entry }, pick: { model.pick($0) }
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
            notice("Nothing", Text("No catch mentions \(Text(model.request.query.trimmingCharacters(in: .whitespaces)).foregroundStyle(.primary))."))
        } else if model.request.tag != nil || shown != .all {
            notice("Nothing", Text("Nothing here yet."))
        } else {
            notice("Empty", Text("Press \(Text("⇧⌘").foregroundStyle(.primary)) on any window to catch it."))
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

    private var kinds: some View {
        HStack(spacing: 16) {
            ForEach(Shown.allCases) { kind in
                Button(kind.rawValue) { shown = kind }
                    .buttonStyle(.quiet(isOn: shown == kind))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .floating()
        .padding(.trailing, Self.margin)
        .padding(.bottom, 20)
    }

    @ViewBuilder private var status: some View {
        if river.model != .ready {
            ModelStatus(river: river)
                .frame(maxWidth: 300, alignment: .leading)
                .floating()
                .padding(.leading, Self.margin)
                .padding(.bottom, 20)
        }
    }

    @ViewBuilder private func detail(_ entry: LibraryEntry) -> some View {
        let close = {
            opened = nil
            isSearching = true
        }
        let pick = { (tag: String) in
            if model.request.tag != tag {
                model.pick(tag)
            }
            close()
        }
        switch entry.kind {
        case .doc:
            ArticleView(library: model.library, entry: entry, tag: model.request.tag, close: close, pick: pick)
                .id(entry.id)
        case .screen:
            PictureView(library: model.library, entry: entry, tag: model.request.tag, close: close, pick: pick) { opened = $0 }
                .id(entry.id)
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
            Text(from)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.gray)
                .lineLimit(1)
            Spacer(minLength: 12)
            actions
        }
        .padding(EdgeInsets(top: 16, leading: 32, bottom: 12, trailing: 32))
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
            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color.primary, in: .rect(cornerRadius: 11))
            .scaleEffect(toast.isShown ? 1 : 0.1, anchor: .bottom)
            .opacity(toast.isShown ? 1 : 0)
            .animation(.spring(duration: 0.4, bounce: 0.3), value: toast.isShown)
            .padding(.bottom, 74)
            .allowsHitTesting(false)
    }
}
