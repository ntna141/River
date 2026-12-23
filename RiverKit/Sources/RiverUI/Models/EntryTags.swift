import Foundation
import Observation
import RiverLibrary
import SwiftUI

@MainActor @Observable
public final class EntryTags {
    public private(set) var names: [String]
    public private(set) var available: [String] = []
    private let library: Library
    private let id: Item.ID?
    private let draft: Draft?
    private var pendingWrites = 0

    private var activeID: Item.ID? {
        id ?? draft?.id
    }

    public init(library: Library, entry: LibraryEntry) {
        self.library = library
        id = entry.id
        draft = nil
        names = entry.topics
    }

    public init(library: Library, draft: Draft, initialTags: [String]) {
        self.library = library
        id = nil
        self.draft = draft
        names = initialTags
    }

    public func follow() async {
        await reload()
        for await _ in await library.updates() {
            await reload()
        }
    }

    private func reload() async {
        if let infos = try? await library.tagInfos() {
            let fetched = infos.map(\.name)
            if pendingWrites == 0 {
                available = fetched
            } else {
                var merged = fetched
                for tag in names where !merged.contains(tag) {
                    merged.insert(tag, at: 0)
                }
                available = merged
            }
        }
        if pendingWrites == 0, let itemID = activeID, let item = try? await library.item(itemID) {
            names = item.tags.filter { $0 != item.origin }.sorted()
        }
    }

    public func add(_ name: String) {
        let isNew = !names.contains(name)
        if isNew {
            names.insert(name, at: 0)
        }
        if !available.contains(name) {
            available.insert(name, at: 0)
        }
        guard let itemID = activeID else {
            if let draft, !draft.pendingTags.contains(name) {
                draft.pendingTags.append(name)
            }
            return
        }
        pendingWrites += 1
        Task {
            defer { pendingWrites -= 1 }
            do {
                try await library.tag(itemID, name)
            } catch {
                if isNew {
                    names.removeAll { $0 == name }
                }
            }
        }
    }

    public func remove(_ name: String) {
        guard let place = names.firstIndex(of: name) else { return }
        names.remove(at: place)
        guard let itemID = activeID else {
            draft?.pendingTags.removeAll { $0 == name }
            return
        }
        pendingWrites += 1
        Task {
            defer { pendingWrites -= 1 }
            do {
                try await library.untag(itemID, name)
            } catch {
                names.insert(name, at: min(place, names.count))
            }
        }
    }
}

public struct WrappingRow: Layout {
    public var spacing: CGFloat

    public init(spacing: CGFloat) {
        self.spacing = spacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(of: subviews, within: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(of: subviews, within: bounds.width) {
            var x = bounds.minX
            for place in row.members {
                let size = subviews[place].sizeThatFits(.unspecified)
                let fitted = CGSize(width: min(size.width, bounds.width), height: size.height)
                subviews[place].place(at: CGPoint(x: x, y: y + (row.height - fitted.height) / 2), proposal: ProposedViewSize(fitted))
                x += fitted.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(of subviews: Subviews, within limit: CGFloat) -> [(members: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(members: [Int], width: CGFloat, height: CGFloat)] = []
        for (place, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let width = min(size.width, limit)
            if let last = rows.last, last.width + spacing + width <= limit {
                rows[rows.count - 1] = (last.members + [place], last.width + spacing + width, max(last.height, size.height))
            } else {
                rows.append(([place], width, size.height))
            }
        }
        return rows
    }
}
