import Loro
import Foundation
import GRDB
import Testing
@testable import RiverKit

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
            #expect(try await reopened.items().map(\.source) == [unnamed, safari])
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
            #expect(try await library.tags().isEmpty)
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
            #expect(try await library.tags() == [TagCount(tag: composed, count: 2)])

            try await library.untag(id, composed)
            #expect(try await library.item(id).tags.isEmpty)
            #expect(try await saved(library, id).tags.isEmpty)
        }
    }

    @Test func tagsWrittenByAnotherVersionAreReadAndRemovedByTheSameRule() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("n")
            try await library.change(id) { doc in
                try doc.document.getMap(id: "tags").insert(key: "Travel ", v: true)
            }
            #expect(try await library.item(id).tags == ["travel"])
            #expect(try await library.items(tagged: "travel").map(\.id) == [id])

            try await library.untag(id, "travel")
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
        try phone.fill(text: "phone", source: nil, tags: ["travel"], at: Date())
        let mac = try ItemDoc(id, author: 2)
        try mac.fill(text: "mac", source: nil, tags: ["receipts"], at: Date())
        try phone.merge(mac)
        try mac.merge(phone)

        let merged = try phone.item
        #expect(merged == (try mac.item))
        #expect(merged.tags == ["travel", "receipts"])
        #expect(merged.text.contains("phone"))
        #expect(merged.text.contains("mac"))
    }

    @Test func separateEditsInOneSaveLeaveTheTextBetweenThemAlone() throws {
        let id = Item.ID()
        let phone = try ItemDoc(id, author: 1)
        try phone.fill(text: "alpha beta gamma delta", source: nil, tags: [], at: Date())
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
        try phone.fill(text: "alpha " + middle + " delta", source: nil, tags: [], at: Date())
        let mac = try ItemDoc(id, saved: [try phone.snapshot()], author: 2)

        try phone.setText("ALPHA " + middle + " DELTA")
        try mac.setText("alpha " + middle[..<half] + " NEW " + middle[half...] + " delta")
        try phone.merge(mac)

        #expect(try phone.item.text == "ALPHA " + middle[..<half] + " NEW " + middle[half...] + " DELTA")
    }

    @Test func aLongNoteCanBeReplacedOutrightOrCutDown() throws {
        let doc = try ItemDoc(Item.ID(), author: 1)
        try doc.fill(text: bulk(1000), source: nil, tags: [], at: Date())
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
        try phone.fill(text: family + "cafe\u{301}\r\n" + bulk(1000) + " the end", source: nil, tags: [], at: Date())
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
        try doc.fill(text: texts[0], source: nil, tags: ["kept"], at: Date())
        for _ in 0..<30 {
            texts.append(bulk())
            try doc.setText(texts[texts.count - 1])
        }

        let stored = try doc.snapshot()
        #expect(stored.count < texts[30].utf8.count * 6)
        let reloaded = try ItemDoc(doc.id, saved: [stored], author: 2)
        #expect(try reloaded.item.text == texts[30])
        #expect(try reloaded.item.tags == ["kept"])
        #expect(reloaded.olderVersions.count == 2)
        #expect(try reloaded.fork(at: reloaded.olderVersions[1])?.item.text == texts[29])
        #expect(try reloaded.fork(at: reloaded.olderVersions[0])?.item.text == texts[28])
        #expect(try reloaded.snapshot().count == stored.count)
    }

    @Test func shortNotesAndSmallEditsNeverCountAsRewrites() throws {
        let id = Item.ID()
        let phone = try ItemDoc(id, author: 1)
        try phone.fill(text: bulk(10), source: nil, tags: [], at: Date())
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
        try start.fill(text: bulk(), source: nil, tags: [], at: Date())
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
        try doc.fill(text: "start", source: nil, tags: [], at: Date())
        let texts = [
            "", "a", "abc", "xabcx", "abc", "a\u{301}bc", "abc", "one two three", "one 2 three", "1 two 3", "",
            "\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467} family", "\u{1F469} family", bulk(80), bulk(80) + "!", "end",
        ]
        for text in texts {
            try doc.setText(text)
            #expect(Array(try doc.item.text.unicodeScalars) == Array(text.unicodeScalars))
        }
    }

    @Test func tagsAndTextFromTwoDevicesMerge() throws {
        let id = Item.ID()
        let phone = try ItemDoc(id, author: 1)
        try phone.fill(text: "", source: nil, tags: [], at: Date())
        let mac = try ItemDoc(id, saved: [try phone.snapshot()], author: 2)

        try phone.setTag("travel", true)
        try phone.setText("from the phone. ")
        try mac.setTag("receipts", true)
        try mac.setText("from the mac. ")
        try phone.merge(mac)
        try mac.merge(phone)

        let merged = try phone.item
        #expect(merged == (try mac.item))
        #expect(merged.tags == ["travel", "receipts"])
        #expect(merged.text.contains("from the phone. "))
        #expect(merged.text.contains("from the mac. "))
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

    @Test func tagsAreCountedMostUsedFirst() async throws {
        try await withLibrary { library, _ in
            let ids = try await fill(library, 5)
            #expect(try await library.tags() == [
                TagCount(tag: "even", count: 3), TagCount(tag: "odd", count: 2), TagCount(tag: "prime", count: 2),
            ])

            try await library.untag(ids[1], "prime")
            try await library.tag(ids[0], "prime")
            try await library.tag(ids[0], "new")
            #expect(try await library.tags() == [
                TagCount(tag: "even", count: 3), TagCount(tag: "odd", count: 2), TagCount(tag: "prime", count: 2),
                TagCount(tag: "new", count: 1),
            ])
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

    @Test func editsAndDeletesShowUpInTheList() async throws {
        try await withLibrary { library, _ in
            let ids = try await fill(library, 3)
            try await library.setText("rewritten", of: ids[1])
            try await library.delete(ids[2])

            let items = try await library.items()
            #expect(items.map(\.id) == [ids[1], ids[0]])
            #expect(items.map(\.text) == ["rewritten", "item 0"])
            #expect(try await library.items(tagged: "even").map(\.id) == [ids[0]])
            #expect(try await library.tags() == [
                TagCount(tag: "even", count: 1), TagCount(tag: "odd", count: 1), TagCount(tag: "prime", count: 1),
            ])
        }
    }
}
