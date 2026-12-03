import RiverCore
import RiverKit
import SwiftUI

struct LibraryGrid: View {
    private static let columns = 2
    private static let rowHeight: CGFloat = 192
    private static let gap: CGFloat = 12
    private static let horizontalPadding: CGFloat = 16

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
    let onRefresh: () async -> Void

    private var isSearch: Bool {
        !query.allSatisfy(\.isWhitespace)
    }

    private var collapsedCount: Int {
        Self.twoRowCount(in: entries)
    }

    private var shownMatches: [LibraryEntry] {
        isSearch && !isMatchesExpanded ? Array(entries.prefix(collapsedCount)) : entries
    }

    private var matchBands: [GridBand] {
        GridPacking.bands(spans: shownMatches.map { $0.isTall ? 2 : 1 }, columns: Self.columns)
    }

    private var similarBands: [GridBand] {
        GridPacking.bands(spans: similar.map { $0.isTall ? 2 : 1 }, columns: Self.columns)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Self.gap) {
                if isSearch && entries.isEmpty {
                    noMatchesCard
                } else {
                    bandSection(bands: matchBands, items: shownMatches, prefix: "m")
                }

                if isSearch {
                    similarHeader
                    bandSection(bands: similarBands, items: similar, prefix: "s")
                }
            }
            .padding(.horizontal, Self.horizontalPadding)
            .padding(.top, topInset)
            .padding(.bottom, bottomInset)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable {
            await onRefresh()
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            onScrollOffset(offset)
        }
    }

    @ViewBuilder
    private func bandSection(bands: [GridBand], items: [LibraryEntry], prefix: String) -> some View {
        ForEach(bands) { band in
            BandLayout(columns: Self.columns, rowHeight: Self.rowHeight, gap: Self.gap, rows: band.rows, cells: band.cells) {
                ForEach(band.cells, id: \.index) { cell in
                    let entry = items[cell.index]
                    LibraryCard(
                        entry: entry,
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
                }
            }
            .id("\(prefix)-\(band.id)-\(band.cells.map { items[$0.index].id.rawValue }.joined(separator: "-"))")
            .onAppear {
                if prefix == "m", !isSearch || isMatchesExpanded,
                   let last = band.cells.map(\.index).max(), last >= items.count - 6 {
                    loadMore()
                }
            }
        }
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

    private static func twoRowCount(in list: [LibraryEntry]) -> Int {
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

private struct BandLayout: Layout {
    let columns: Int
    let rowHeight: CGFloat
    let gap: CGFloat
    let rows: Int
    let cells: [GridBand.Cell]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        let height = CGFloat(rows) * rowHeight + CGFloat(max(rows - 1, 0)) * gap
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let count = max(columns, 1)
        let cellWidth = max(0, (bounds.width - gap * CGFloat(count - 1)) / CGFloat(count))
        for (subview, cell) in zip(subviews, cells) {
            let x = bounds.minX + CGFloat(cell.column) * (cellWidth + gap)
            let y = bounds.minY + CGFloat(cell.row) * (rowHeight + gap)
            let height = CGFloat(cell.rows) * rowHeight + CGFloat(max(cell.rows - 1, 0)) * gap
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: cellWidth, height: height)
            )
        }
    }
}
