package import Foundation
import GRDB

package struct ItemFilter: Sendable {
    package let tags: [String]
    package let excludedTags: [String]
    package var isUntagged = false
    package var kinds: [Item.Kind] = []
    package var origin: String?
    package var site: String?
    package var since: Date?
    package var until: Date?

    package init(tags: [String] = [], excludedTags: [String] = []) {
        self.tags = tags.map(Tags.normalised).filter { !$0.isEmpty }
        self.excludedTags = excludedTags.map(Tags.normalised).filter { !$0.isEmpty }
    }

    init(tag: String?, kind: Item.Kind?, origin: String?) {
        self.init(tags: tag.map { [$0] } ?? [])
        self.kinds = kind.map { [$0] } ?? []
        self.origin = origin
    }

    func conditions(_ arguments: inout [String: (any DatabaseValueConvertible)?]) -> [String] {
        var conditions: [String] = []
        func tagged(_ name: String) -> String {
            """
            items.id IN (SELECT item_id FROM item_tags WHERE tag_id = (SELECT id FROM tags WHERE name = :\(name)) AND item_tags.kind != 2)
            """
        }
        for (number, tag) in tags.enumerated() {
            conditions.append(tagged("tag\(number)"))
            arguments["tag\(number)"] = tag
        }
        for (number, tag) in excludedTags.enumerated() {
            conditions.append("NOT " + tagged("excluded\(number)"))
            arguments["excluded\(number)"] = tag
        }
        if isUntagged {
            conditions.append("NOT EXISTS (SELECT 1 FROM item_tags WHERE item_id = items.id AND item_tags.kind != 2)")
        }
        if !kinds.isEmpty {
            conditions.append("items.kind IN (\(kinds.indices.map { ":kind\($0)" }.joined(separator: ", ")))")
            for (number, kind) in kinds.enumerated() {
                arguments["kind\(number)"] = kind.rawValue
            }
        }
        if let origin {
            conditions.append("items.origin = :origin")
            arguments["origin"] = origin
        }
        if let site {
            conditions.append("(items.origin = :site OR substr(items.origin, -length(:site) - 1) = '.' || :site)")
            arguments["site"] = Tags.normalised(site)
        }
        if let since {
            conditions.append("items.created >= :since")
            arguments["since"] = since.milliseconds
        }
        if let until {
            conditions.append("items.created < :until")
            arguments["until"] = until.milliseconds
        }
        return conditions
    }
}
