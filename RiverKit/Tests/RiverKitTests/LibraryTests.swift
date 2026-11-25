import Automerge
import Foundation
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
            try await library.edit(id) { doc in
                guard case let .Object(tags, _) = try doc.document.get(obj: .ROOT, key: "tags") else { throw Oops() }
                try doc.document.put(obj: tags, key: "Travel ", value: .Boolean(true))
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

    @Test func everyItemStartsFromTheSameEmptyDocument() throws {
        let document = try ItemDoc(Item.ID(), author: ActorId()).document
        #expect(document.keys(obj: .ROOT).sorted() == ["note", "tags"])
        guard case let .Object(note, .Text) = try document.get(obj: .ROOT, key: "note"),
              case let .Object(tags, .Map) = try document.get(obj: .ROOT, key: "tags")
        else {
            Issue.record("the seed has no note text or tag map")
            return
        }
        #expect(try document.text(obj: note) == "")
        #expect(document.keys(obj: tags).isEmpty)
        #expect(ItemDoc.seed.count == 126)
    }

    @Test func tagsAndTextFromTwoDevicesMerge() throws {
        let id = Item.ID()
        let phone = try ItemDoc(id, author: ActorId())
        try phone.fill(text: "", source: nil, tags: [], at: Date())
        let mac = try ItemDoc(id, saved: phone.document.save(), author: ActorId())

        try phone.setTag("travel", true)
        try phone.setText("from the phone. ")
        try mac.setTag("receipts", true)
        try mac.setText("from the mac. ")
        try phone.document.merge(other: mac.document)
        try mac.document.merge(other: phone.document)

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
            #expect(listed.allSatisfy { $0.createdAt >= before.addingTimeInterval(-0.001) && $0.createdAt <= after })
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
