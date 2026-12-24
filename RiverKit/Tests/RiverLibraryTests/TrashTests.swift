import Foundation
import GRDB
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct TrashTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func day(_ number: Double) -> Date {
        start.addingTimeInterval(number * 24 * 60 * 60)
    }

    @Test func aTrashedItemIsHiddenUntilItIsRestoredWhole() async throws {
        try await withLibrary { library, directory in
            let picture = try source(in: directory, "pixels")
            let added = try await library.add(
                .unembedded("flight receipt"), kind: .link, title: "Airport", tags: ["travel"], asset: "asset-1",
                attaching: Attachment(name: "Screenshot.heic", type: "public.heic", contents: picture)
            )
            let kept = try await library.add("flight plan", tags: ["travel"])
            try await library.pin(added.item)
            await library.startEmbedding(with: fakeEmbedder())
            await library.flushEmbedding()
            let before = try await library.item(added.item)
            #expect(Set(try await library.searchMeaning("flight").map(\.id)) == [added.item, kept])

            try await library.trash([added.item, Item.ID()], at: day(0))
            #expect(try await library.items().map(\.id) == [kept])
            #expect(try await library.items(tagged: "travel").map(\.id) == [kept])
            #expect(try await library.searchText("airport").isEmpty)
            #expect(try await library.searchText("receipt").isEmpty)
            #expect(try await library.searchMeaning("flight").map(\.id) == [kept])
            #expect(try await library.state(of: added.item) == nil)
            #expect(try await library.version(of: added.item) == nil)
            #expect(try await !library.read { try Items.containsAsset($0, "asset-1") })
            #expect(try storedFiles(directory).count == 1)

            try await library.trash([added.item], at: day(9))
            #expect(try await library.trashed().map(\.trashed) == [day(0)])
            #expect(try await Library(directory: directory).trashed().map(\.id) == [added.item])

            try await library.restore([added.item, Item.ID()])
            #expect(try await library.trashed().isEmpty)
            #expect(try await library.item(added.item) == before)
            #expect(try await library.items().map(\.id) == [added.item, kept])
            #expect(try await library.searchText("receipt").map(\.id) == [added.item])
            #expect(Set(try await library.searchMeaning("flight").map(\.id)) == [added.item, kept])
        }
    }

    @Test func onlyItemsTrashedForThirtyDaysAreDeleted() async throws {
        try await withLibrary { library, directory in
            let picture = try source(in: directory, "pixels")
            let old = try await library.add(
                "old", attaching: Attachment(name: "a.png", type: "public.png", contents: picture)
            ).item
            let recent = try await library.add("recent")
            let restored = try await library.add("restored")
            let kept = try await library.add("kept")
            try await library.trash([old, restored], at: day(0))
            try await library.trash([recent], at: day(1))
            try await library.restore([restored])

            try await library.deleteExpired(at: day(29.9))
            #expect(try await library.trashed().map(\.id) == [recent, old])
            try await library.deleteExpired(at: day(30))
            #expect(try await library.trashed().map(\.id) == [recent])
            #expect(try storedFiles(directory).isEmpty)
            #expect(Set(try await library.items().map(\.id)) == [restored, kept])
        }
    }

    @Test func anUnreadableItemCanStillBeDeleted() async throws {
        try await withLibrary { library, directory in
            let broken = try await library.add("broken")
            let fine = try await library.add("fine")
            try execute(directory, "UPDATE items SET snapshot = ? WHERE id = ?", [Data("garbage".utf8), broken.rawValue])
            try await library.trash([broken, fine])
            #expect(try await library.items().isEmpty)
            #expect(try await library.trashed().map(\.id) == [fine])
        }
    }

    @Test func upgradeFindsItemsTrashedByANewerVersion() throws {
        let pool = try DatabaseQueue()
        try Schema.migrator.migrate(pool, upTo: "20261224010003_unused_images")
        let trashed = Item.ID(), edited = Item.ID(), kept = Item.ID(), broken = Item.ID()
        try pool.write { db in
            for id in [trashed, edited, kept] {
                let doc = try ItemDoc(id, author: 1)
                try doc.fill(text: "note", source: nil, at: day(-1))
                if id == trashed { try doc.setTrashed(day(0)) }
                try Items.insert(db, id, snapshot: doc.snapshot(), version: doc.version)
            }
            let change = try Docs.load(db, edited, author: 2).doc
            try change.setTrashed(day(1))
            try Items.append(db, edited, change.changesSinceLoaded())
            try Items.insert(db, broken, snapshot: Data("garbage".utf8), version: Data())
        }
        try Schema.migrator.migrate(pool)
        let found = try pool.read { try Items.trashed($0) }
        #expect(found.map(\.id) == [edited, trashed])
        #expect(found.map(\.trashed) == [day(1), day(0)])
    }

    @Test func trashingAndRestoringReachTheOtherDevice() async throws {
        let cloud = FakeCloud()
        let (a, b) = (try await Device(cloud), try await Device(cloud))
        let id = try await a.library.add("shared", tags: ["work"])
        try await settle([a, b])

        try await a.library.trash([id], at: day(0))
        try await b.library.setText("shared, edited", of: id)
        try await settle([a, b])
        for device in [a, b] {
            #expect(try await device.library.items().isEmpty)
            #expect(try await device.library.trashed().map(\.trashed) == [day(0)])
        }

        try await b.library.restore([id])
        try await settle([a, b])
        for device in [a, b] {
            #expect(try await device.library.trashed().isEmpty)
            #expect(try await device.library.items().map(\.text) == ["shared, edited"])
            #expect(try await device.library.items().map(\.tags) == [["work"]])
        }

        try await a.library.trash([id], at: day(1))
        try await settle([a, b])
        try await a.library.deleteExpired(at: day(31))
        try await settle([a, b])
        #expect(try await b.library.trashed().isEmpty)
        #expect(cloud.records.filter { $0.recordType == RecordKind.item.rawValue }.isEmpty)
    }
}
