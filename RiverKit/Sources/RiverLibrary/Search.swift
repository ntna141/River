import Foundation

public struct SearchHit: Identifiable, Equatable, Sendable {
    public let item: Item
    public let snippet: String
    package let place: MatchPlace?

    package init(item: Item, snippet: String = "", place: MatchPlace? = nil) {
        self.item = item
        self.snippet = snippet
        self.place = place
    }

    public var id: Item.ID { item.id }

    public var page: Int? {
        if case .captured(_, let page, _)? = place { page } else { nil }
    }
}

enum Ranking {
    static func merge(_ lists: [[Item.ID]], limit: Int) -> [Item.ID] {
        var scores: [Item.ID: Double] = [:]
        var order: [Item.ID] = []
        for list in lists {
            for (rank, id) in list.enumerated() {
                if scores[id] == nil {
                    order.append(id)
                }
                scores[id, default: 0] += 1 / Double(60 + rank)
            }
        }
        let position = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return Array(order.sorted { scores[$0]! != scores[$1]! ? scores[$0]! > scores[$1]! : position[$0]! < position[$1]! }.prefix(limit))
    }

    static func passage(_ text: String, start: Int, end: Int) -> String {
        let units = text.utf16
        let from = units.index(units.startIndex, offsetBy: start, limitedBy: units.endIndex) ?? units.endIndex
        let to = units.index(units.startIndex, offsetBy: end, limitedBy: units.endIndex) ?? units.endIndex
        let passage = Readable(String(units[from..<to]) ?? text).text.trimmingCharacters(in: .whitespacesAndNewlines)
        return passage.count > 200 ? passage.prefix(200) + "…" : passage
    }
}
