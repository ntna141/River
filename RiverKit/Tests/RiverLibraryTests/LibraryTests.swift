import Loro
import Foundation
import GRDB
import Testing
@testable import RiverLibrary

@Suite struct LibraryTests {
    @Test func addedNoteCanBeReadBack() async throws {
        try await withLibrary { library, _ in
            let before = Date()
            let id = try await library.add("receipt from the airport", tags: ["Travel", " receipts ", "  "])
            let item = try await library.item(id)
            #expect(item.id == id)
            #expect(item.text == "receipt from the airport")
            #expect(item.tags == ["travel", "receipts"])
            #expect(item.source == nil)
            #expect(item.createdAt >= before.addingTimeInterval(-0.001))
            #expect(item.createdAt <= Date())
        }
    }

    @Test func whatAnItemOpensAsIsKept() async throws {
        try await withLibrary { library, directory in
            let plain = try await library.add("a line")
            let caught = try await library.add("page text", kind: .picture)
            #expect(try await library.item(plain).kind == nil)
            #expect(try await library.item(caught).kind == .picture)

            let reopened = try Library(directory: directory)
            #expect(try await reopened.item(caught).kind == .picture)
            #expect(try await reopened.items().first { $0.id == caught }?.kind == .picture)
        }
    }

    @Test func upgradeRestoresOnlyMissingLinkKindsFromSyncedDocuments() throws {
        let pool = try DatabaseQueue()
        try Schema.migrator.migrate(pool, upTo: "20261217223752_link_download_session")
        let url = URL(string: "https://example.org/article")!
        let link = Item.ID(), edited = Item.ID(), plain = Item.ID(), document = Item.ID(), screen = Item.ID()
        let preview = FileID()
        let notes = "# Article\n\nMy notes"
        try pool.write { db in
            for (id, kind) in [(link, Item.Kind.link), (edited, nil), (plain, nil), (document, .doc), (screen, .picture)] {
                let doc = try ItemDoc(id, author: 1)
                try doc.fill(text: notes, source: .link(url), kind: kind, at: Date())
                try insertBeforeTrash(db, doc)
            }
            let change = try Docs.load(db, edited, author: 2).doc
            try change.setKind(.link)
            try Items.append(db, edited, change.changesSinceLoaded())
            try Items.setVersion(db, edited, change.version)
            try db.execute(sql: "UPDATE items SET kind = NULL WHERE id = ?", arguments: [link.rawValue])
            try Files.insert(db, FileID(), item: link, name: "cover.png", type: "public.png", size: 12)
            try Files.insert(db, preview, item: link, name: "preview.png", type: "public.png", size: 12)
            try db.execute(sql: "UPDATE items SET embedded_model = 'current'")
        }

        let content = "SELECT id, snapshot, version, text, modified FROM items ORDER BY id"
        let before = try pool.read { try Row.fetchAll($0, sql: content) }
        try Schema.migrator.migrate(pool)
        try pool.read { db throws -> Void in
            #expect(try Items.get(db, link)?.kind == .link)
            #expect(try Items.get(db, edited)?.kind == .link)
            #expect(try Items.get(db, plain)?.kind == nil)
            #expect(try Items.get(db, document)?.kind == .doc)
            #expect(try Items.get(db, screen)?.kind == .picture)
            #expect(try Files.picture(db, of: link)?.file == preview)
            #expect(try Items.pendingVectors(db, model: "current", pictures: true).map(\.id) == [link])
            #expect(try Row.fetchAll(db, sql: content) == before)
            #expect(try Cloud.pending(db) == CloudChanges())
        }
    }

    @Test func itemCanBeEmpty() async throws {
        try await withLibrary { library, _ in
            let item = try await library.item(try await library.add())
            #expect(item.text == "")
            #expect(item.tags.isEmpty)
        }
    }

    @Test func linkIsKept() async throws {
        try await withLibrary { library, _ in
            let url = try #require(URL(string: "https://example.com/article?id=7"))
            let id = try await library.add("worth reading", source: .link(url))
            #expect(try await library.item(id).source == .link(url))
            try await library.setText("worth reading twice", of: id)
            #expect(try await library.item(id).source == .link(url))
        }
    }

    @Test func theAppAndWindowAnItemCameFromAreKept() async throws {
        try await withLibrary { library, directory in
            let safari = Item.Source.app(
                name: "Safari", bundleID: "com.apple.Safari", window: "Lease \u{2013} Google Docs",
                url: URL(string: "https://docs.google.com/document/d/lease")
            )
            let unnamed = Item.Source.app(name: "Preview", bundleID: nil, window: nil, url: nil)
            let id = try await library.add(source: safari, at: Date(timeIntervalSince1970: 1))
            let other = try await library.add(source: unnamed, at: Date(timeIntervalSince1970: 2))
            #expect(try await library.item(id).source == safari)
            #expect(try await library.item(other).source == unnamed)
            #expect(try await saved(library, id).source == safari)
            #expect(try await saved(library, other).source == unnamed)

            try await library.setText("the signed copy", of: id)
            let reopened = try Library(directory: directory)
            #expect(try await reopened.item(id).source == safari)
            #expect(try await reopened.items().map(\.source) == [safari, unnamed])
        }
    }

    @Test func textCanBeReplaced() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("first draft")
            try await library.setText("second draft, longer", of: id)
            #expect(try await library.item(id).text == "second draft, longer")
            try await library.setText("", of: id)
            #expect(try await library.item(id).text == "")
        }
    }

    @Test func tagsAreAddedAndRemovedByNormalisedName() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("note")
            try await library.tag(id, "Travel")
            try await library.tag(id, "  travel ")
            try await library.tag(id, "Food")
            try await library.tag(id, "   ")
            #expect(try await library.item(id).tags == ["travel", "food"])

            try await library.untag(id, "TRAVEL")
            try await library.untag(id, "never added")
            #expect(try await library.item(id).tags == ["food"])
            #expect(try await library.item(id).text == "note")
        }
    }

    @Test func awkwardTagsAreStoredOneWay() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("n", tags: ["a\u{1F}b", "x,y", "travel\n", "\tfood", "\u{FEFF}bom", "[\"q\"]"])
            let item = try await library.item(id)
            #expect(item == (try await saved(library, id)))
            #expect(item.tags.sorted() == ["ab", "x,y", "travel", "food", "bom", "[\"q\"]"].sorted())
            for tag in item.tags {
                #expect(try await library.items(tagged: tag).map(\.id) == [id])
                try await library.untag(id, tag)
            }
            #expect(try await library.item(id).tags.isEmpty)
            #expect(try await library.createdTags().count == 6)
        }
    }

    @Test func accentedTagsMatchHoweverTheyWereTyped() async throws {
        try await withLibrary { library, _ in
            let decomposed = "Cafe\u{301}"
            let composed = "caf\u{E9}"
            let id = try await library.add("n", tags: [decomposed])
            let other = try await library.add("m", tags: [composed])
            try await library.tag(id, composed)

            #expect(Array(try await library.item(id).tags.first!.unicodeScalars) == Array(composed.unicodeScalars))
            #expect(Set(try await library.items(tagged: composed).map(\.id)) == [id, other])
            #expect(Set(try await library.items(tagged: decomposed).map(\.id)) == [id, other])
            #expect(try await library.createdTags() == [composed])

            try await library.untag(id, composed)
            #expect(try await library.item(id).tags.isEmpty)
            #expect(try await saved(library, id).tags.isEmpty)
        }
    }

    @Test func unknownItems() async throws {
        try await withLibrary { library, _ in
            let missing = Item.ID()
            await #expect(throws: LibraryError.unknownItem(missing)) {
                try await library.item(missing)
            }
            await #expect(throws: LibraryError.unknownItem(missing)) {
                try await library.setText("x", of: missing)
            }
            await #expect(throws: LibraryError.unknownItem(missing)) {
                try await library.tag(missing, "x")
            }
            try await library.delete(missing)
        }
    }

    @Test func whatYouReadMatchesTheSavedDocument() async throws {
        try await withLibrary { library, _ in
            let url = try #require(URL(string: "https://example.com"))
            let id = try await library.add("one", source: .link(url), tags: ["a"])
            #expect(try await library.item(id) == (try await saved(library, id)))

            try await library.setText("two \u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467} cafe\u{301}\r\n", of: id)
            try await library.tag(id, "b")
            try await library.untag(id, "a")
            let item = try await library.item(id)
            #expect(item == (try await saved(library, id)))
            #expect(item.text == "two \u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467} cafe\u{301}\r\n")
            #expect(item.tags == ["b"])
        }
    }

    @Test func documentsMadeSeparatelyForTheSameItemMerge() throws {
        let id = Item.ID()
        let phone = try ItemDoc(id, author: 1)
        try phone.fill(text: "phone", source: nil, at: Date())
        let mac = try ItemDoc(id, author: 2)
        try mac.fill(text: "mac", source: nil, at: Date())
        try phone.merge(mac)
        try mac.merge(phone)

        let merged = try phone.item
        #expect(merged == (try mac.item))
        #expect(merged.text.contains("phone"))
        #expect(merged.text.contains("mac"))
    }

    @Test func separateEditsInOneSaveLeaveTheTextBetweenThemAlone() throws {
        let id = Item.ID()
        let phone = try ItemDoc(id, author: 1)
        try phone.fill(text: "alpha beta gamma delta", source: nil, at: Date())
        let mac = try ItemDoc(id, saved: [try phone.snapshot()], author: 2)

        try phone.setText("ALPHA beta gamma DELTA")
        try mac.setText("alpha beta NEW gamma delta")
        try phone.merge(mac)
        try mac.merge(phone)

        #expect(try phone.item.text == "ALPHA beta NEW gamma DELTA")
        #expect(try mac.item.text == "ALPHA beta NEW gamma DELTA")
    }

    @Test func separateEditsToAVeryLongNoteAlsoLeaveTheMiddleAlone() throws {
        let id = Item.ID()
        let middle = bulk(2000)
        let half = middle.index(middle.startIndex, offsetBy: middle.count / 2)
        let phone = try ItemDoc(id, author: 1)
        try phone.fill(text: "alpha " + middle + " delta", source: nil, at: Date())
        let mac = try ItemDoc(id, saved: [try phone.snapshot()], author: 2)

        try phone.setText("ALPHA " + middle + " DELTA")
        try mac.setText("alpha " + middle[..<half] + " NEW " + middle[half...] + " delta")
        try phone.merge(mac)

        #expect(try phone.item.text == "ALPHA " + middle[..<half] + " NEW " + middle[half...] + " DELTA")
    }

    @Test func aLongNoteCanBeReplacedOutrightOrCutDown() throws {
        let doc = try ItemDoc(Item.ID(), author: 1)
        try doc.fill(text: bulk(1000), source: nil, at: Date())
        for text in [bulk(1000), "short now", bulk(1000), bulk(300) + "kept"] {
            try doc.setText(text)
            #expect(try doc.item.text == text)
        }
    }

    @Test func replacingMostOfALongNoteLeavesTheRestAlone() throws {
        let id = Item.ID()
        let family = "\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467} "
        let replacement = bulk(1000)
        let phone = try ItemDoc(id, author: 1)
        try phone.fill(text: family + "cafe\u{301}\r\n" + bulk(1000) + " the end", source: nil, at: Date())
        let mac = try ItemDoc(id, saved: [try phone.snapshot()], author: 2)

        try phone.setText(family + "cafe\u{301}\r\n" + replacement + " the end")
        try mac.setText(String(try mac.item.text.replacing("cafe\u{301}", with: "tea").replacing("the end", with: "THE END")))
        try phone.merge(mac)

        #expect(Array(try phone.item.text.unicodeScalars) == Array((family + "tea\r\n" + replacement + " THE END").unicodeScalars))
    }

    @Test func byteOrderMarksNeverReachTheNote() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("\u{FEFF}one\u{FEFF} two")
            #expect(try await library.item(id).text == "one two")
            #expect(try await saved(library, id).text == "one two")

            let long = bulk(1000)
            try await library.setText("\u{FEFF}" + long, of: id)
            let other = bulk(1000)
            try await library.setText("\u{FEFF}" + other + "\u{FEFF}", of: id)
            #expect(try await library.item(id).text == other)
            #expect(try await saved(library, id).text == other)
            #expect(try await copy(library, id).document.getText(id: "note").lenUnicode() == 36_000)
        }
    }

    @Test func aNoteRewrittenManyTimesKeepsOnlyTwoOlderVersions() throws {
        let doc = try ItemDoc(Item.ID(), author: 1)
        var texts = [bulk()]
        try doc.fill(text: texts[0], source: nil, at: Date())
        for _ in 0..<30 {
            texts.append(bulk())
            try doc.setText(texts[texts.count - 1])
        }

        let stored = try doc.snapshot()
        #expect(stored.count < texts[30].utf8.count * 6)
        let reloaded = try ItemDoc(doc.id, saved: [stored], author: 2)
        #expect(try reloaded.item.text == texts[30])
        #expect(reloaded.olderVersions.count == 2)
        #expect(try reloaded.fork(at: reloaded.olderVersions[1])?.item.text == texts[29])
        #expect(try reloaded.fork(at: reloaded.olderVersions[0])?.item.text == texts[28])
        #expect(try reloaded.snapshot().count == stored.count)
    }

    @Test func shortNotesAndSmallEditsNeverCountAsRewrites() throws {
        let id = Item.ID()
        let phone = try ItemDoc(id, author: 1)
        try phone.fill(text: bulk(10), source: nil, at: Date())
        let mac = try ItemDoc(id, saved: [try phone.snapshot()], author: 2)
        for _ in 0..<5 {
            try mac.setText(bulk(10))
        }
        let long = bulk()
        for round in 0..<5 {
            try mac.setText(long)
            try mac.setText(String(long.dropLast(1100)) + " shortened \(round)")
        }
        try phone.setText("typed offline " + (try phone.item.text))

        let reloaded = try ItemDoc(id, saved: [try mac.snapshot()], author: 2)
        #expect(reloaded.olderVersions.isEmpty)
        #expect(try reloaded.merge(phone))
        #expect(try reloaded.item.text.contains("typed offline "))
    }

    @Test func aDeviceThatMissedMoreThanTwoRewritesCanNoLongerMerge() throws {
        let id = Item.ID()
        let start = try ItemDoc(id, author: 1)
        try start.fill(text: bulk(), source: nil, at: Date())
        let shared = try start.snapshot()
        func offline(_ author: UInt64) throws -> ItemDoc {
            let device = try ItemDoc(id, saved: [shared], author: author)
            try device.setText("typed offline " + (try device.item.text))
            return device
        }
        let mac = try ItemDoc(id, saved: [shared], author: 2)
        try mac.setText(bulk())
        try mac.setText(bulk())

        let afterTwo = try ItemDoc(id, saved: [try mac.snapshot()], author: 2)
        #expect(try afterTwo.merge(try offline(3)))
        #expect(try afterTwo.item.text.contains("typed offline "))
        let phone = try offline(4)
        #expect(try phone.merge(try ItemDoc(id, saved: [try mac.snapshot()], author: 2)))
        #expect(try phone.item.text == (try afterTwo.item.text))

        try mac.setText(bulk())
        let afterThree = try ItemDoc(id, saved: [try mac.snapshot()], author: 2)
        #expect(try !afterThree.merge(try offline(5)))
        #expect(try afterThree.item.text == (try mac.item.text))
        #expect(try !(try offline(6)).merge(afterThree))

        let tablet = try ItemDoc(id, saved: [shared], author: 7)
        try tablet.merge(mac)
        try tablet.setText((try tablet.item.text) + " from the tablet")
        #expect(try afterThree.merge(tablet))
        #expect(try tablet.merge(afterThree))
        #expect(try afterThree.item.text == (try mac.item.text) + " from the tablet")
        #expect(try tablet.item == (try afterThree.item))
    }

    @Test func textIsStoredExactlyHoweverItChanged() throws {
        let doc = try ItemDoc(Item.ID(), author: 1)
        try doc.fill(text: "start", source: nil, at: Date())
        let texts = [
            "", "a", "abc", "xabcx", "abc", "a\u{301}bc", "abc", "one two three", "one 2 three", "1 two 3", "",
            "\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467} family", "\u{1F469} family", bulk(80), bulk(80) + "!", "end",
        ]
        for text in texts {
            try doc.setText(text)
            #expect(Array(try doc.item.text.unicodeScalars) == Array(text.unicodeScalars))
        }
    }
}

@Suite struct ListingTests {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    func fill(_ library: Library, _ count: Int) async throws -> [Item.ID] {
        var ids: [Item.ID] = []
        for index in 0..<count {
            ids.append(try await library.add(
                "item \(index)", tags: index.isMultiple(of: 2) ? ["even"] : ["odd", "Prime"],
                at: Self.start.addingTimeInterval(Double(index))
            ))
        }
        return ids
    }

    @Test func itemsAreListedNewestFirst() async throws {
        try await withLibrary { library, _ in
            let ids = try await fill(library, 5)
            let items = try await library.items()
            #expect(items.map(\.id) == ids.reversed())
            #expect(items.first?.text == "item 4")
            #expect(items.first?.tags == ["even"])
            #expect(items.first?.createdAt == Self.start.addingTimeInterval(4))
        }
    }

    @Test func pagesContinueFromTheLastItem() async throws {
        try await withLibrary { library, _ in
            let ids = try await fill(library, 7)
            let first = try await library.items(limit: 3)
            let second = try await library.items(before: first.last, limit: 3)
            let third = try await library.items(before: second.last, limit: 3)
            let fourth = try await library.items(before: third.last, limit: 3)
            #expect((first + second + third).map(\.id) == ids.reversed())
            #expect(third.count == 1)
            #expect(fourth.isEmpty)
            #expect(try await library.items(limit: 0).isEmpty)
            #expect(try await library.items(limit: -1).isEmpty)
        }
    }

    @Test func itemsAddedAtTheSameInstantAreAllListedOnce() async throws {
        try await withLibrary { library, _ in
            var ids: Set<Item.ID> = []
            for _ in 0..<6 {
                ids.insert(try await library.add("same moment", at: Self.start))
            }
            let first = try await library.items(limit: 4)
            let second = try await library.items(before: first.last, limit: 4)
            #expect((first + second).count == 6)
            #expect(Set((first + second).map(\.id)) == ids)
        }
    }

    @Test func itemsAddedNowAreListedInOrderWithTheirRealTime() async throws {
        try await withLibrary { library, _ in
            let before = Date()
            var ids: Set<Item.ID> = []
            for _ in 0..<40 {
                ids.insert(try await library.add("now"))
            }
            let after = Date()

            var listed: [Item] = []
            while true {
                let page = try await library.items(before: listed.last, limit: 7)
                if page.isEmpty { break }
                listed += page
            }
            #expect(listed.count == 40)
            #expect(Set(listed.map(\.id)) == ids)
            #expect(listed.map(\.createdAt) == listed.map(\.createdAt).sorted(by: >))
            #expect(listed.allSatisfy { $0.createdAt >= before.addingTimeInterval(-0.001) && $0.createdAt <= after.addingTimeInterval(0.001) })
        }
    }

    static let past = Date(timeIntervalSince1970: 1_700_000_000)

    func fillPast(_ library: Library, _ count: Int) async throws -> [Item.ID] {
        var ids: [Item.ID] = []
        for index in 0..<count {
            ids.append(try await library.add("item \(index)", tags: ["old"], at: Self.past.addingTimeInterval(Double(index))))
        }
        return ids
    }

    @Test func editingMovesAnItemToTheTop() async throws {
        try await withLibrary { library, directory in
            let ids = try await fillPast(library, 4)
            try await library.setText("changed", of: ids[1])
            let order = [ids[1], ids[3], ids[2], ids[0]]
            #expect(try await library.items().map(\.id) == order)
            #expect(try await library.items(tagged: "old").map(\.id) == order)
            let item = try await library.item(ids[1])
            #expect(item.createdAt == Self.past.addingTimeInterval(1))
            #expect(item.editedAt > item.createdAt)

            let first = try await library.items(limit: 2)
            #expect(try await library.items(before: first.last, limit: 2).map(\.id) == [ids[2], ids[0]])
            #expect(try await Library(directory: directory).items().map(\.id) == order)
        }
    }

    @Test func onlyAChangeToTheTextCountsAsAnEdit() async throws {
        try await withLibrary { library, _ in
            let ids = try await fillPast(library, 3)
            try await library.setText("item 0", of: ids[0])
            try await library.tag(ids[0], "new")
            try await library.pin(ids[0])
            try await library.unpin(ids[0])
            try await library.setKind(.note, of: ids[0])
            try await library.trash([ids[0]])
            try await library.restore([ids[0]])
            #expect(try await library.items().map(\.id) == ids.reversed())
            #expect(try await library.item(ids[0]).editedAt == Self.past)
        }
    }

    @Test func listingDoesNotSortTheWholeLibrary() async throws {
        try await withLibrary { library, directory in
            _ = try await fillPast(library, 3)
            for filter in ["", "AND origin = 'a'"] {
                let plan = try await database(directory).read { db in
                    try Row.fetchAll(db, sql: """
                        EXPLAIN QUERY PLAN SELECT id FROM items WHERE trashed IS NULL AND pin IS NULL \(filter)
                        ORDER BY edited DESC, id DESC LIMIT 5
                        """).map { $0["detail"] as String }
                }
                #expect(plan.contains { $0.contains(filter.isEmpty ? "items_by_place" : "items_by_origin") })
                #expect(!plan.contains { $0.contains("TEMP B-TREE") })
            }
        }
    }

    @Test func upgradeKeepsTheOrderAndTheEditsItKnowsAbout() throws {
        let pool = try DatabaseQueue()
        try Schema.migrator.migrate(pool, upTo: "20261226190000_app_icons")
        let (undoable, sent, plain, newest, broken) = (Item.ID(), Item.ID(), Item.ID(), Item.ID(), Item.ID())
        let ids = [undoable, sent, plain, newest, broken]
        func day(_ number: Int) -> Date { Self.past.addingTimeInterval(Double(number) * 86_400) }
        try pool.write { db in
            for (index, id) in ids.enumerated() {
                let doc = try ItemDoc(id, author: 1)
                try doc.fill(text: "note", source: nil, at: day(index))
                if id == sent { try doc.edit("changed", at: day(20)) }
                try Items.insert(db, id, snapshot: id == broken ? Data("garbage".utf8) : doc.snapshot(), version: doc.version)
                try db.execute(
                    sql: "UPDATE items SET created = ?, modified = ? WHERE id = ?",
                    arguments: [day(index).milliseconds, day(30 - index).milliseconds, id.rawValue]
                )
            }
            try UndoableEdits.add(db, undoable, before: "", versionBefore: Data(), versionAfter: Data(), at: day(10))
        }
        try Schema.migrator.migrate(pool)
        try pool.read { db in
            let listed = try Items.list(db, before: nil, limit: 10, filter: ItemFilter())
            #expect(listed.map(\.id) == [sent, undoable, broken, newest, plain])
            #expect(listed.map(\.editedAt) == [day(20), day(10), day(4), day(3), day(2)])
            #expect(try Cloud.pending(db) == CloudChanges())
        }
    }

    @Test func listCanBeNarrowedToATag() async throws {
        try await withLibrary { library, _ in
            let ids = try await fill(library, 6)
            #expect(try await library.items(tagged: "even").map(\.id) == [ids[4], ids[2], ids[0]])
            #expect(try await library.items(tagged: " PRIME ").map(\.id) == [ids[5], ids[3], ids[1]])
            #expect(try await library.items(limit: 2, tagged: "odd").map(\.id) == [ids[5], ids[3]])
            #expect(try await library.items(tagged: "nothing").isEmpty)
            #expect(try await library.items(tagged: "  ").count == 6)

            let page = try await library.items(limit: 2, tagged: "even")
            #expect(try await library.items(before: page.last, tagged: "even").map(\.id) == [ids[0]])
        }
    }

    @Test func pinnedItemsComeFirstInTheOrderTheyWerePinned() async throws {
        try await withLibrary { library, directory in
            let ids = try await fill(library, 5)
            try await library.pin(ids[1])
            try await library.pin(ids[3])
            try await library.pin(ids[0])
            #expect(try await library.items().map(\.id) == [ids[1], ids[3], ids[0], ids[4], ids[2]])
            #expect(try await library.items().map(\.isPinned) == [true, true, true, false, false])
            #expect(try await library.item(ids[3]).isPinned)
            #expect(try await library.items(tagged: "even").map(\.id) == [ids[0], ids[4], ids[2]])

            try await library.unpin(ids[3])
            #expect(try await library.items().map(\.id) == [ids[1], ids[0], ids[4], ids[3], ids[2]])
            #expect(try await library.item(ids[3]).pin == nil)

            try await library.pin(ids[3])
            #expect(try await library.items().map(\.id) == [ids[1], ids[0], ids[3], ids[4], ids[2]])

            let reopened = try Library(directory: directory)
            #expect(try await reopened.items().map(\.id) == [ids[1], ids[0], ids[3], ids[4], ids[2]])
        }
    }

    @Test func pinningAgainKeepsAnItemsPlace() async throws {
        try await withLibrary { library, _ in
            let ids = try await fill(library, 3)
            try await library.pin(ids[0])
            try await library.pin(ids[1])
            let version = try await library.version(of: ids[0])
            try await expect(library, signals: false) {
                try await library.pin(ids[0])
                try await library.unpin(ids[2])
            }
            #expect(try await library.version(of: ids[0]) == version)
            #expect(try await library.items().map(\.id) == [ids[0], ids[1], ids[2]])
            await #expect(throws: LibraryError.unknownItem(Item.ID(rawValue: "missing"))) {
                try await library.pin(Item.ID(rawValue: "missing"))
            }
        }
    }

    @Test func pinnedItemsCanBeMovedAmongThemselves() async throws {
        try await withLibrary { library, directory in
            let ids = try await fill(library, 6)
            for id in ids.prefix(4) {
                try await library.pin(id)
            }
            #expect(try await library.items().map(\.id) == [ids[0], ids[1], ids[2], ids[3], ids[5], ids[4]])

            try await library.movePin(ids[3], before: ids[0])
            #expect(try await library.items().map(\.id) == [ids[3], ids[0], ids[1], ids[2], ids[5], ids[4]])
            try await library.movePin(ids[3], after: ids[1])
            #expect(try await library.items().map(\.id) == [ids[0], ids[1], ids[3], ids[2], ids[5], ids[4]])
            try await library.movePin(ids[0])
            #expect(try await library.items().map(\.id) == [ids[1], ids[3], ids[2], ids[0], ids[5], ids[4]])
            try await library.movePin(ids[2], after: ids[1], before: ids[3])
            #expect(try await library.items().map(\.id) == [ids[1], ids[2], ids[3], ids[0], ids[5], ids[4]])

            let versions = try await [library.version(of: ids[2]), library.version(of: ids[0])]
            try await expect(library, signals: false) {
                try await library.movePin(ids[2], before: ids[3])
                try await library.movePin(ids[2], after: ids[1])
                try await library.movePin(ids[0])
                try await library.movePin(ids[0], after: ids[3])
            }
            #expect(try await [library.version(of: ids[2]), library.version(of: ids[0])] == versions)

            try await library.movePin(ids[4], before: ids[1])
            #expect(try await library.items().map(\.id) == [ids[4], ids[1], ids[2], ids[3], ids[0], ids[5]])
            try await library.pin(ids[5])
            #expect(try await library.items().map(\.id) == [ids[4], ids[1], ids[2], ids[3], ids[0], ids[5]])
            #expect(try await Library(directory: directory).items().map(\.id) == [ids[4], ids[1], ids[2], ids[3], ids[0], ids[5]])
            await #expect(throws: LibraryError.unknownItem(Item.ID(rawValue: "missing"))) {
                try await library.movePin(Item.ID(rawValue: "missing"), before: ids[1])
            }
        }
    }

    @Test func movingIntoTheSameGapManyTimesKeepsEveryPinApart() async throws {
        try await withLibrary { library, _ in
            let ids = try await fill(library, 4)
            for id in ids.prefix(3) {
                try await library.pin(id)
            }
            var order = [ids[0], ids[1], ids[2]]
            for _ in 0..<120 {
                try await library.movePin(order[2], after: order[0], before: order[1])
                order = [order[0], order[2], order[1]]
                let listed = try await library.items()
                #expect(listed.map(\.id) == order + [ids[3]])
                let pins = listed.compactMap(\.pin)
                #expect(pins == pins.sorted() && Set(pins).count == 3)
            }
            for _ in 0..<40 {
                try await library.movePin(order[2], before: order[0])
                order = [order[2], order[0], order[1]]
            }
            #expect(try await library.items().map(\.id) == order + [ids[3]])
            #expect(try await library.items().compactMap(\.pin).filter { $0 > 0 }.count == 3)
        }
    }

    @Test func pagesContinueThroughPinnedItems() async throws {
        try await withLibrary { library, _ in
            let ids = try await fill(library, 7)
            try await library.pin(ids[2])
            try await library.pin(ids[5])
            var listed: [Item] = []
            while true {
                let page = try await library.items(before: listed.last, limit: 3)
                if page.isEmpty { break }
                listed += page
            }
            #expect(listed.map(\.id) == [ids[2], ids[5], ids[6], ids[4], ids[3], ids[1], ids[0]])
        }
    }

    @Test func aPinDoesNotCountAsAnEditToTheText() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add("steady")
            try execute(directory, "UPDATE items SET modified = 5, embedded_model = 'm'")
            try await library.pin(id)
            let untouched = try await database(directory).read { db in
                try Int.fetchOne(db, sql: "SELECT count(*) FROM items WHERE modified = 5 AND embedded_model = 'm' AND pin > 0")
            }
            #expect(untouched == 1)
        }
    }

    @Test func tagsYouMakeAreKeptNewestFirstWhetherOrNotAnythingHasThem() async throws {
        try await withLibrary { library, _ in
            let first = try await library.add("a")
            #expect(try await library.createdTags().isEmpty)

            try await library.createTag(" Voice AI ", at: Self.start)
            try await library.tag(first, "Reading", at: Self.start.addingTimeInterval(1))
            try await library.createTag("reading", at: Self.start.addingTimeInterval(2))
            try await library.createTag("  ", at: Self.start.addingTimeInterval(3))
            #expect(try await library.createdTags() == ["reading", "voice ai"])

            try await library.untag(first, "reading")
            #expect(try await library.createdTags() == ["reading", "voice ai"])
            #expect(try await library.items(tagged: "reading").isEmpty)
        }
    }

    @Test func tagsCanBeMovedAmongThemselves() async throws {
        try await withLibrary { library, directory in
            for (index, name) in ["alpha", "beta", "gamma", "delta"].enumerated() {
                try await library.createTag(name, at: Self.start.addingTimeInterval(Double(index)))
            }
            #expect(try await library.createdTags() == ["delta", "gamma", "beta", "alpha"])

            try await library.moveTag("alpha", before: "delta")
            #expect(try await library.createdTags() == ["alpha", "delta", "gamma", "beta"])
            try await library.moveTag("alpha", after: "gamma")
            #expect(try await library.createdTags() == ["delta", "gamma", "alpha", "beta"])
            try await library.moveTag("delta")
            #expect(try await library.createdTags() == ["gamma", "alpha", "beta", "delta"])
            try await library.moveTag("beta", after: "gamma", before: "alpha")
            #expect(try await library.createdTags() == ["gamma", "beta", "alpha", "delta"])

            try await expect(library, signals: false) {
                try await library.moveTag("beta", before: "alpha")
                try await library.moveTag("beta", after: "gamma")
                try await library.moveTag("delta")
                try await library.moveTag("delta", after: "alpha")
                try await library.moveTag("missing", before: "alpha")
            }

            try await library.createTag("fresh")
            #expect(try await library.createdTags() == ["fresh", "gamma", "beta", "alpha", "delta"])
            #expect(try await Library(directory: directory).createdTags() == ["fresh", "gamma", "beta", "alpha", "delta"])
        }
    }

    @Test func movingATagIntoTheSameGapManyTimesKeepsEveryTagApart() async throws {
        try await withLibrary { library, _ in
            for (index, name) in ["a", "b", "c"].enumerated() {
                try await library.createTag(name, at: Self.start.addingTimeInterval(Double(index)))
            }
            var order = ["c", "b", "a"]
            for _ in 0..<120 {
                try await library.moveTag(order[2], after: order[0], before: order[1])
                order = [order[0], order[2], order[1]]
                #expect(try await library.createdTags() == order)
            }
            for _ in 0..<40 {
                try await library.moveTag(order[2], before: order[0])
                order = [order[2], order[0], order[1]]
                #expect(try await library.createdTags() == order)
            }
        }
    }

    @Test func deletingATagTakesItOffEveryItem() async throws {
        try await withLibrary { library, directory in
            let first = try await library.add("a", tags: ["reading", "other"])
            let second = try await library.add("b", tags: ["reading"])
            let version = try await library.version(of: first)

            try await library.deleteTag("Reading")
            #expect(try await library.createdTags() == ["other"])
            #expect(try await library.item(first).tags == ["other"])
            #expect(try await library.item(second).tags.isEmpty)
            #expect(try await library.items(tagged: "reading").isEmpty)
            #expect(try await library.version(of: first) == version)
            #expect(try rows(directory, in: "item_tags") == 1)

            try await library.deleteTag("never made")
            try await library.tag(second, "reading")
            #expect(try await library.item(second).tags == ["reading"])
        }
    }

    @Test func renamingATagKeepsItOnItsItems() async throws {
        try await withLibrary { library, directory in
            let first = try await library.add("a", tags: ["reading", "work"])
            let second = try await library.add("b", tags: ["reading"])

            try await library.renameTag("Reading", to: " To Read ")
            #expect(try await library.item(first).tags == ["to read", "work"])
            #expect(try await library.item(second).tags == ["to read"])
            #expect(Set(try await library.items(tagged: "to read").map(\.id)) == [first, second])
            #expect(try await library.items(tagged: "reading").isEmpty)
            #expect(Set(try await library.createdTags()) == ["to read", "work"])

            try await library.renameTag("to read", to: "work")
            #expect(try await library.createdTags() == ["work"])
            #expect(try await library.item(first).tags == ["work"])
            #expect(try await library.item(second).tags == ["work"])
            #expect(try rows(directory, in: "item_tags") == 2)

            try await library.renameTag("never made", to: "x")
            try await library.renameTag("work", to: "  ")
            #expect(try await library.createdTags() == ["work"])
        }
    }

    @Test func whereAnItemCameFromIsKeptApartFromItsTags() async throws {
        try await withLibrary { library, _ in
            let page = try #require(URL(string: "https://www.X.com/home?tab=1"))
            let caught = try await library.add(source: .app(name: "Google Chrome", bundleID: nil, window: nil, url: page), tags: ["later"])
            let linked = try await library.add(source: .link(page))
            let slack = try await library.add(source: .app(name: " Slack ", bundleID: nil, window: nil, url: nil))
            let local = try await library.add(
                source: .app(name: "Safari", bundleID: nil, window: nil, url: URL(string: "file:///Users/me/notes.html"))
            )
            let blank = try await library.add(source: .app(name: "  ", bundleID: nil, window: nil, url: nil))
            let written = try await library.add("mine", tags: ["x.com"])

            #expect(try await library.item(caught).origin == "x.com")
            #expect(try await library.item(caught).tags == ["later"])
            #expect(try await library.item(linked).origin == "x.com")
            #expect(try await library.item(slack).origin == "slack")
            #expect(try await library.item(local).origin == "safari")
            #expect(try await library.item(blank).origin == nil)
            #expect(try await library.item(written).origin == nil)
            #expect(try await library.item(caught) == (try await saved(library, caught)))

            #expect(Set(try await library.items(origin: "x.com").map(\.id)) == [caught, linked])
            #expect(try await library.items(tagged: "x.com").map(\.id) == [written])
            #expect(try await library.items(tagged: "later", origin: "x.com").map(\.id) == [caught])
            #expect(try await library.items(origin: "slack").map(\.id) == [slack])
            #expect(try await library.createdTags().sorted() == ["later", "x.com"])
        }
    }

    @Test func listsAndSearchesCanBeNarrowedToAKind() async throws {
        try await withLibrary { library, _ in
            let note = try await library.add("written thoughts", tags: ["a"], kind: .note, at: Self.start)
            let doc = try await library.add("caught thoughts", tags: ["a"], kind: .doc, at: Self.start.addingTimeInterval(1))
            let picture = try await library.add("", tags: ["a"], kind: .picture, at: Self.start.addingTimeInterval(2))
            let plain = try await library.add("plain thoughts", at: Self.start.addingTimeInterval(3))

            #expect(try await library.items().map(\.id) == [plain, picture, doc, note])
            #expect(try await library.items(kinds: [.note]).map(\.id) == [note])
            #expect(try await library.items(kinds: [.doc]).map(\.id) == [doc])
            #expect(try await library.items(kinds: [.picture]).map(\.id) == [picture])
            #expect(try await library.items(tagged: "a", kinds: [.doc]).map(\.id) == [doc])
            #expect(try await library.items(limit: 1, kinds: [.note]).map(\.id) == [note])

            #expect(Set(try await library.searchText("thoughts").map(\.item.id)) == [note, doc, plain])
            #expect(try await library.searchText("thoughts", kinds: [.doc]).map(\.item.id) == [doc])
            #expect(try await library.searchText("thoughts", tagged: "a", kinds: [.note]).map(\.item.id) == [note])
            #expect(try await library.searchText("thoughts", kinds: [.picture]).isEmpty)
        }
    }

    @Test func aListCanCarryOnlyTheStartOfEachText() async throws {
        try await withLibrary { library, directory in
            let long = "# Title\n\n" + String(repeating: "caf\u{E9} \u{1F30A} ", count: 4000)
            let start = String(long.unicodeScalars.prefix(Item.previewLength))
            let short = try await library.add("short", at: Self.start)
            let id = try await library.add(long, tags: ["a"], kind: .doc, at: Self.start.addingTimeInterval(1))

            let listed = try await library.items(tagged: "a", kinds: [.doc], previewOnly: true)
            #expect(listed.map(\.id) == [id])
            #expect(listed[0].text == start)
            #expect(listed[0].tags == ["a"])
            #expect(try await library.items(previewOnly: true).map(\.text) == [start, "short"])
            #expect(try await library.items().map(\.text) == [long, "short"])
            #expect(try await library.item(id).text == long)

            try await library.setText("rewritten " + long, of: id)
            try await library.setText("", of: short)
            try await library.setKind(.note, of: id)
            #expect(try await library.items(previewOnly: true).map(\.text) == [String(("rewritten " + long).unicodeScalars.prefix(Item.previewLength)), ""])
            let stale = try await database(directory).read { db in
                try Int.fetchOne(db, sql: "SELECT count(*) FROM items WHERE preview IS NOT substr(text, 1, ?)", arguments: [Item.previewLength])
            }
            #expect(stale == 0)
        }
    }

    @Test func itemsStillToEmbedAreFoundWhateverModelTheyHad() async throws {
        try await withLibrary { library, directory in
            var ids: [Item.ID] = []
            for index in 0..<4 {
                ids.append(try await library.add("note \(index)", kind: .note, at: Self.start.addingTimeInterval(Double(index))))
            }
            let picture = try await library.add("", kind: .picture, at: Self.start.addingTimeInterval(4))
            for (id, model) in zip(ids + [picture], ["NULL", "'a'", "'m'", "'z'", "NULL"]) {
                try execute(directory, "UPDATE items SET embedded_model = \(model) WHERE id = '\(id.rawValue)'")
            }

            #expect(Set(try await library.pendingVectors(model: "m", pictures: false).map(\.id)) == [ids[0], ids[1], ids[3]])
            #expect(Set(try await library.pendingVectors(model: "m", pictures: true).map(\.id)) == [ids[0], ids[1], ids[3], picture])
            #expect(try await library.pendingVectors(model: "z", pictures: false).map(\.id).contains(ids[3]) == false)

            let plan = try await database(directory).read { db in
                try Row.fetchAll(
                    db, sql: "EXPLAIN QUERY PLAN " + Items.pendingVectorsQuery, arguments: ["model": "m", "pictures": false]
                ).map { $0["detail"] as String }
            }
            #expect(plan.contains { $0.contains("items_by_embedding") })
            #expect(!plan.contains { $0.hasPrefix("SCAN items") })
        }
    }

    @Test func vectorsOfAFileAreFoundWithoutReadingThemAll() async throws {
        try await withLibrary { _, directory in
            let plan = try await database(directory).read { db in
                try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN DELETE FROM vectors WHERE file_id = ?", arguments: ["f"])
                    .map { $0["detail"] as String }
            }
            #expect(plan.contains { $0.contains("vectors_by_file") })
            #expect(!plan.contains { $0.hasPrefix("SCAN vectors") })
        }
    }

    @Test func changingAKindKeepsEverythingElse() async throws {
        try await withLibrary { library, _ in
            let page = Item.Source.app(name: "Safari", bundleID: nil, window: "A page", url: URL(string: "https://example.org/a")!)
            let id = try await library.add("caught thoughts", source: page, tags: ["a"], kind: .note, at: Self.start)
            let before = try await library.item(id)

            try await library.setKind(.doc, of: id)
            let after = try await library.item(id)
            #expect(after.kind == .doc)
            #expect(after == (try await saved(library, id)))
            #expect((after.text, after.tags, after.source, after.createdAt) == (before.text, before.tags, before.source, before.createdAt))
            #expect(try await library.items(kinds: [.doc]).map(\.id) == [id])
            #expect(try await library.items(kinds: [.note]).isEmpty)
            #expect(try await library.searchText("thoughts", kinds: [.doc]).map(\.item.id) == [id])
        }
    }

    @Test func editsAndDeletesShowUpInTheList() async throws {
        try await withLibrary { library, _ in
            let ids = try await fill(library, 3)
            try await library.setText("rewritten", of: ids[1])
            try await library.delete(ids[2])

            let items = try await library.items()
            #expect(items.map(\.id) == [ids[1], ids[0]])
            #expect(items.map(\.text) == ["rewritten", "item 0"])
            #expect(try await library.items(tagged: "even").map(\.id) == [ids[0]])
            #expect(try await library.items(tagged: "odd").map(\.id) == [ids[1]])
        }
    }

    @Test func batchTaggingAndDeletingUpdatesAllChosenItems() async throws {
        try await withLibrary { library, _ in
            let first = try await library.add("one")
            let second = try await library.add("two", tags: ["keep"])
            let third = try await library.add("three")
            let missing = Item.ID()

            try await library.tag([first, second, first, missing], "  Trip ")
            #expect(try await library.item(first).tags == ["trip"])
            #expect(try await library.item(second).tags == ["keep", "trip"])
            #expect(try await library.item(third).tags.isEmpty)

            try await library.untag([first, second, missing], "TRIP")
            #expect(try await library.item(first).tags.isEmpty)
            #expect(try await library.item(second).tags == ["keep"])

            try await library.delete([first, third, first])
            #expect(try await library.items().map(\.id) == [second])
        }
    }
}
