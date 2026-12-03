import Foundation
import Observation
import RiverKit
import SwiftUI

@MainActor @Observable
public final class EntryTags {
    public private(set) var names: [String]
    private let library: Library
    private let id: Item.ID

    public init(library: Library, entry: LibraryEntry) {
        self.library = library
        id = entry.id
        names = entry.topics
    }

    public func add(_ name: String) {
        guard !names.contains(name) else { return }
        names.insert(name, at: 0)
        Task {
            do {
                try await library.tag(id, name)
            } catch {
                names.removeAll { $0 == name }
            }
        }
    }

    public func remove(_ name: String) {
        guard let place = names.firstIndex(of: name) else { return }
        names.remove(at: place)
        Task {
            do {
                try await library.untag(id, name)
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
