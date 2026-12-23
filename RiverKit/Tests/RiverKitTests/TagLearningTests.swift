import Foundation
import GRDB
import RiverCore
import Testing
@testable import RiverKit

let tagLibrary = ProcessInfo.processInfo.environment["RIVER_TAG_LIBRARY"].map { URL(fileURLWithPath: $0) }

@Suite(
    .enabled(
        if: modelDirectory != nil && tagLibrary != nil,
        "set RIVER_TAG_LIBRARY to a store.sqlite with tags in it, and RIVER_MODEL_DIR to the model; only counts are printed"
    ),
    .timeLimit(.minutes(30))
)
struct TagLearningTests {
    struct Tally {
        var found = 0
        var total = 0

        mutating func add(_ hit: Bool) {
            total += 1
            found += hit ? 1 : 0
        }
    }

    func copy() throws -> DatabaseQueue {
        var configuration = Configuration()
        configuration.readonly = true
        let source = try DatabaseQueue(path: try #require(tagLibrary).path, configuration: configuration)
        let copy = try DatabaseQueue()
        try source.backup(to: copy)
        return copy
    }

    @Test func hiddenTagsArePredictedFromTheRest() async throws {
        let database = try copy()
        let embedder = try await ModelSource.gemma(from: modelAddress, in: try #require(modelDirectory)).load()
        let tags = try await database.read { try Tags.all($0) }
        var queries: [String: [Float]] = [:]
        for tag in tags {
            queries[tag.id] = Vectors.normalised(try await embedder.embedQuery(AutoTagger.queryText(for: tag.name)))
        }
        let known = queries

        try await database.writeWithoutTransaction { db in
            var existing: [TagLinkKind: Tally] = [:]
            var arriving: [TagLinkKind: Tally] = [:]
            let embedded = try Set(String.fetchAll(db, sql: "SELECT DISTINCT item_id FROM vectors WHERE model = ?", arguments: [embedder.model]))
            let background = try AutoTagger.backgroundStats(db, queries: known, model: embedder.model)
            let profiles = tags.compactMap { tag -> AutoTagger.TagProfile? in
                guard let query = known[tag.id], let stats = background.stats[tag.id] else { return nil }
                return AutoTagger.TagProfile(
                    id: tag.id, name: tag.name, query: query,
                    textStats: stats.textStats, pictureStats: stats.pictureStats, centre: background.centre, embeddedCount: background.embeddedCount
                )
            }
            for tag in tags {
                guard let query = known[tag.id] else { continue }
                for (item, kind) in try Tags.links(db, tagged: tag.id) where embedded.contains(item.rawValue) {
                    try db.inTransaction {
                        try Tags.unlink(db, item, tag.id)
                        let matches = try AutoTagger.matchesForTag(db, tagID: tag.id, name: tag.name, query: query, embedder: embedder)
                        existing[kind, default: Tally()].add(matches.items.contains(item))
                        let chosen = try AutoTagger.tagsForNewItem(db, item: item, profiles: profiles, embedder: embedder)
                        arriving[kind, default: Tally()].add(chosen.tags.contains(tag.id))
                        return .rollback
                    }
                }
            }
            #expect(!existing.isEmpty, "the library has no tagged items with vectors")
            for (label, tallies) in [("run on a tag", existing), ("new item", arriving)] {
                let counts = [TagLinkKind.auto, .rejected, .manual].map { kind in
                    "\(kind) \(tallies[kind]?.found ?? 0)/\(tallies[kind]?.total ?? 0)"
                }
                print("TAGS \(label): \(counts.joined(separator: ", "))")
            }

            try db.inTransaction {
                for round in 1...3 {
                    var added = 0
                    for tag in tags {
                        guard let query = known[tag.id] else { continue }
                        for item in try AutoTagger.matchesForTag(db, tagID: tag.id, name: tag.name, query: query, embedder: embedder).items {
                            try Tags.link(db, item, tag.id, kind: .auto)
                            added += 1
                        }
                    }
                    print("TAGS round \(round) over \(embedded.count) items and \(tags.count) tags: \(added) added")
                }
                return .rollback
            }
        }
    }
}
