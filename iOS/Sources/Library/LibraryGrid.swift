import RiverCore
import RiverKit
import SwiftUI

struct LibraryGrid: View {
    private static let gap = GridPlan.gap
    private static let screenHeight: CGFloat = 252
    private static let tallHeight: CGFloat = 380
    private static let horizontalPadding: CGFloat = 16

    let columns: Int
    let entries: [LibraryEntry]
    let similar: [LibraryEntry]
    let isSimilarLoading: Bool
    let isMatchesExpanded: Bool
    let library: Library
    let query: String
    let activeTag: String?
    let selected: Set<Item.ID>
    let userTags: [String]
    let topInset: CGFloat
    let bottomInset: CGFloat
    let open: (LibraryEntry) -> Void
    let toggleSelect: (Item.ID) -> Void
    let pick: (String) -> Void
    let pin: (LibraryEntry) -> Void
    let delete: (LibraryEntry) -> Void
    let toggleTag: (Item.ID, String, Bool) -> Void
    let copyText: (LibraryEntry) -> Void
    let copyImage: (LibraryEntry) -> Void
    let copyLink: (LibraryEntry) -> Void
    let loadMore: () -> Void
    let toggleMatches: () -> Void
    let onScrollOffset: (CGFloat) -> Void
    let onScrollDrag: (Bool) -> Void

    private var isSearch: Bool {
        !query.allSatisfy(\.isWhitespace)
    }

    private var isCompact: Bool {
        columns > 1
    }

    private var collapsedCount: Int {
        isCompact ? twoRowCount(in: entries) : min(entries.count, 3)
    }

    private var shownMatches: [LibraryEntry] {
        isSearch && !isMatchesExpanded ? Array(entries.prefix(collapsedCount)) : entries
    }


    var body: some View {
        Group {
            if isCompact {
                ScrollView {
                    VStack(alignment: .leading, spacing: Self.gap) {
                        sections
                    }
                    .padding(.horizontal, Self.horizontalPadding)
                }
            } else {
                List {
                    sections
                        .listRowInsets(EdgeInsets(top: 0, leading: Self.horizontalPadding, bottom: 0, trailing: Self.horizontalPadding))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                .listStyle(.plain)
                .listRowSpacing(Self.gap)
                .environment(\.defaultMinListRowHeight, 0)
                .scrollContentBackground(.hidden)
            }
        }
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear
                .frame(height: topInset)
                .allowsHitTesting(false)
        }
        .scrollDismissesKeyboard(.interactively)
        .onScrollPhaseChange { _, phase in
            onScrollDrag(phase == .interacting)
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            let offset = geometry.contentOffset.y + geometry.contentInsets.top
            return offset <= 0 ? offset : (offset / 4).rounded(.down) * 4
        } action: { _, offset in
            onScrollOffset(offset)
        }
    }

    @ViewBuilder private var sections: some View {
        if isSearch && entries.isEmpty {
            noMatchesCard
        } else {
            section(items: shownMatches, prefix: "m")
        }

        if isSearch {
            similarHeader
            section(items: similar, prefix: "s")
        }
    }

    @ViewBuilder
    private func section(items: [LibraryEntry], prefix: String) -> some View {
        if isCompact {
            GridSection(
                plan: GridPlan(items, columns: columns),
                columns: columns,
                library: library,
                reachedEnd: {
                    if canLoadMore(prefix) {
                        loadMore()
                    }
                },
                card: card
            )
        } else {
            ForEach(items, id: \.id) { entry in
                card(entry)
                    .frame(height: entry.hasPreview ? (entry.isTall ? Self.tallHeight : Self.screenHeight) : nil)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        if selected.isEmpty {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                delete(entry)
                            }
                        }
                    }
                    .onAppear {
                        if canLoadMore(prefix), items.suffix(6).contains(where: { $0.id == entry.id }) {
                            loadMore()
                        }
                    }
            }
        }
    }

    private func canLoadMore(_ prefix: String) -> Bool {
        prefix == "m" && (!isSearch || isMatchesExpanded)
    }

    private func card(_ entry: LibraryEntry) -> EquatableView<LibraryCard> {
        LibraryCard(
            entry: entry,
            isCompact: isCompact,
            library: library,
            query: query,
            activeTag: activeTag,
            isSelected: selected.contains(entry.id),
            hasSelection: !selected.isEmpty,
            userTags: userTags,
            open: { open(entry) },
            toggleSelect: { toggleSelect(entry.id) },
            pick: pick,
            pin: { pin(entry) },
            delete: { delete(entry) },
            toggleTag: { tag, add in toggleTag(entry.id, tag, add) },
            copyText: { copyText(entry) },
            copyImage: { copyImage(entry) },
            copyLink: { copyLink(entry) }
        )
        .equatable()
    }

    private var noMatchesCard: some View {
        HStack {
            Text("No exact matches for \"\(query.trimmingCharacters(in: .whitespacesAndNewlines))\"")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.gray)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.line))
    }

    private var similarHeader: some View {
        let extra = entries.count - collapsedCount
        return HStack(spacing: 8) {
            Text("Similar")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.gray)
            if isSimilarLoading {
                ProgressView()
                    .controlSize(.small)
            } else if similar.isEmpty {
                Text("None")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.gray.opacity(0.65))
            } else {
                Text("\(similar.count)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Palette.gray.opacity(0.75))
            }
            Spacer(minLength: 8)
            if extra > 0 {
                Button(isMatchesExpanded ? "Show less" : "Show \(extra) more", action: toggleMatches)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .buttonStyle(.plain)
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 2)
    }

    private func twoRowCount(in list: [LibraryEntry]) -> Int {
        var taken = Array(repeating: Array(repeating: false, count: columns), count: 2)
        var count = 0
        for entry in list {
            let rows = entry.isTall ? 2 : 1
            var placed = false
            for row in 0...(2 - rows) where !placed {
                if let column = (0..<columns).first(where: { col in (row..<row + rows).allSatisfy { !taken[$0][col] } }) {
                    for covered in row..<row + rows {
                        taken[covered][column] = true
                    }
                    placed = true
                }
            }
            guard placed else { break }
            count += 1
        }
        return count
    }
}

extension LibraryGrid: Equatable {
    nonisolated static func == (lhs: LibraryGrid, rhs: LibraryGrid) -> Bool {
        lhs.columns == rhs.columns
            && lhs.entries == rhs.entries
            && lhs.similar == rhs.similar
            && lhs.isSimilarLoading == rhs.isSimilarLoading
            && lhs.isMatchesExpanded == rhs.isMatchesExpanded
            && lhs.query == rhs.query
            && lhs.activeTag == rhs.activeTag
            && lhs.selected == rhs.selected
            && lhs.userTags == rhs.userTags
            && lhs.topInset == rhs.topInset
            && lhs.bottomInset == rhs.bottomInset
    }
}

private struct SlotPlace: Equatable, Sendable {
    let column: Int
    let row: Int
    let rows: Int
}

private struct SlotKey: LayoutValueKey {
    static let defaultValue = SlotPlace(column: 0, row: 0, rows: 1)
}

private struct GridPlan: Sendable {
    struct Slot: Identifiable, Sendable {
        let entry: LibraryEntry
        let place: SlotPlace

        var id: Item.ID { entry.id }
    }

    static let gap: CGFloat = 12
    static let rowHeight: CGFloat = 192
    private static let ahead = 1
    private static let pitch = rowHeight + gap

    let rows: Int
    private let slots: [Slot]
    private let starts: [[Int]]

    init(_ entries: [LibraryEntry], columns: Int) {
        let bands = GridPacking.bands(spans: entries.map { $0.isTall ? 2 : 1 }, columns: columns)
        let rows = bands.last.map { $0.id + $0.rows } ?? 0
        var slots: [Slot] = []
        var starts = Array(repeating: [Int](), count: rows)
        slots.reserveCapacity(entries.count)
        for band in bands {
            for cell in band.cells {
                let row = band.id + cell.row
                starts[row].append(slots.count)
                slots.append(Slot(entry: entries[cell.index], place: SlotPlace(column: cell.column, row: row, rows: cell.rows)))
            }
        }
        self.rows = rows
        self.slots = slots
        self.starts = starts
    }

    static func window(showing bounds: CGRect?) -> ClosedRange<Int> {
        guard let bounds, bounds.minY.isFinite, bounds.maxY.isFinite else {
            return 0...5
        }
        let first = max(Int((bounds.minY / pitch).rounded(.down)) - ahead, 0)
        let last = max(Int((bounds.maxY / pitch).rounded(.down)) + ahead, first)
        return first...last
    }

    func slots(in window: ClosedRange<Int>) -> [Slot] {
        let first = max(window.lowerBound - 1, 0)
        let last = min(window.upperBound, rows - 1)
        guard first <= last else { return [] }
        return (first...last).flatMap { row in
            starts[row].compactMap { index in
                let slot = slots[index]
                return slot.place.row + slot.place.rows > window.lowerBound ? slot : nil
            }
        }
    }

    func upcoming(after window: ClosedRange<Int>, movingUp: Bool) -> [LibraryEntry] {
        let edge = movingUp ? window.lowerBound : window.upperBound
        return (1...2).flatMap { distance -> [LibraryEntry] in
            let row = edge + (movingUp ? -distance : distance)
            guard starts.indices.contains(row) else { return [] }
            return starts[row].map { slots[$0].entry }
        }
    }
}

private struct GridSection: View {
    let plan: GridPlan
    let columns: Int
    let library: Library
    let reachedEnd: () -> Void
    let card: (LibraryEntry) -> EquatableView<LibraryCard>

    @State private var window = GridPlan.window(showing: nil)
    @State private var movingUp = false

    var body: some View {
        let upcoming = plan.upcoming(after: window, movingUp: movingUp)
        SlotLayout(columns: columns, rows: plan.rows, rowHeight: GridPlan.rowHeight, gap: GridPlan.gap) {
            ForEach(plan.slots(in: window)) { slot in
                card(slot.entry)
                    .layoutValue(key: SlotKey.self, value: slot.place)
            }
        }
        .onGeometryChange(for: ClosedRange<Int>.self) { proxy in
            GridPlan.window(showing: proxy.bounds(of: .scrollView))
        } action: { previous, shown in
            movingUp = shown.lowerBound < previous.lowerBound || shown.upperBound < previous.upperBound
            window = shown
            checkEnd()
        }
        .task(id: upcoming, priority: .utility) {
            for entry in upcoming where entry.hasPreview {
                guard !Task.isCancelled else { return }
                if let picture = entry.picture {
                    await ImageCache.prefetch(
                        file: picture.file, maxSide: LibraryCard.thumbnailSize(for: entry, compact: true), from: library
                    )
                }
            }
        }
        .onChange(of: plan.rows) {
            checkEnd()
        }
    }

    private func checkEnd() {
        if window.upperBound >= plan.rows - 3 {
            reachedEnd()
        }
    }
}

private struct SlotLayout: Layout {
    let columns: Int
    let rows: Int
    let rowHeight: CGFloat
    let gap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let height = CGFloat(rows) * rowHeight + CGFloat(max(rows - 1, 0)) * gap
        return CGSize(width: proposal.width ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let count = max(columns, 1)
        let cellWidth = max(0, (bounds.width - gap * CGFloat(count - 1)) / CGFloat(count))
        for subview in subviews {
            let place = subview[SlotKey.self]
            let height = CGFloat(place.rows) * rowHeight + CGFloat(max(place.rows - 1, 0)) * gap
            subview.place(
                at: CGPoint(
                    x: bounds.minX + CGFloat(place.column) * (cellWidth + gap),
                    y: bounds.minY + CGFloat(place.row) * (rowHeight + gap)
                ),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: cellWidth, height: height)
            )
        }
    }
}
