import CoreText
import Foundation
import GRDB
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct LongFileTests {
    private func book(in directory: URL) throws -> URL {
        let line = "a man and an old dog walked by a river and a hill to a town with an inn\n"
        let file = directory.appendingPathComponent("book.txt")
        try Data((String(repeating: line, count: 12_000) + "the lantern keeper sold a violin").utf8).write(to: file)
        return file
    }

    @Test func onlyTheOpeningIsEmbeddedAndTheRestIsStillFoundByItsWords() async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            let item = try await FileImport.store(try book(in: directory), in: library)
            await library.startEmbedding(with: fakeEmbedder(recording: embedded))
            #expect(try await eventually { try await library.searchText("lantern violin").first?.id == item })
            await library.flushEmbedding()
            #expect(try await library.waiting(model: "fake") == 0)
            let chunks = try await library.chunks(of: item, model: "fake").filter { $0.filePage != nil }
            #expect(chunks.map(\.end).max() == Indexer.fileOpening)
            let made = await embedded.all.count
            await library.flushEmbedding()
            #expect(await embedded.all.count == made)
        }
    }

    @Test func aFileUnderTheLimitIsEmbeddedWhole() async throws {
        try await withLibrary { library, directory in
            let text = String(repeating: "a river and a hill\n", count: 3_000) + "the end"
            let file = directory.appendingPathComponent("report.txt")
            try Data(text.utf8).write(to: file)
            let item = try await FileImport.store(file, in: library)
            await library.startEmbedding(with: fakeEmbedder())
            #expect(try await eventually { try await library.searchText("end").first?.id == item })
            await library.flushEmbedding()
            let chunks = try await library.chunks(of: item, model: "fake").filter { $0.filePage != nil }
            let ends = Dictionary(grouping: chunks) { $0.filePage!.page }.values.map { $0.map(\.end).max()! }
            #expect(ends.count == 3)
            #expect(ends.reduce(0, +) + ends.count - 1 == text.utf16.count)
        }
    }

    @Test func aFileAnEarlierVersionCutShortIsReadAgain() async throws {
        try await withLibrary { library, directory in
            let file = try book(in: directory)
            let whole = try String(contentsOf: file, encoding: .utf8)
            try await FileImport.store(file, in: library)
            let unread = try #require(try await library.read { try UnreadFile.first($0, skipping: []) })
            let cut = ReadPages(text: [0: String(whole.prefix(FileText.earlierLength))], next: 0, recognized: 0)
            try await library.save(cut, of: unread)
            #expect(try await library.searchText("violin").isEmpty)
            await library.startReading()
            #expect(try await eventually { try await !library.searchText("violin").isEmpty })
            let parts = try await library.text(of: unread.file).sorted { $0.key < $1.key }.map(\.value)
            #expect(parts.joined(separator: "\n") == whole)
            #expect(parts.count > 10)
        }
    }

    @Test func theUpgradeOnlyReopensFilesThatWereCutShort() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "20261225150000_file_imports")
        try queue.write { db in
            try db.execute(sql: "PRAGMA defer_foreign_keys = ON; INSERT INTO items (id, snapshot, version) VALUES ('item', x'', x'')")
            for (id, length) in [("short", 499_999), ("cut", 500_000)] {
                try db.execute(sql: "INSERT INTO files (id, item_id, name, type) VALUES (?, 'item', ?, 'public.plain-text')", arguments: [id, id])
                try db.execute(sql: "INSERT INTO file_text (file_id, page, text) VALUES (?, 0, ?)", arguments: [id, String(repeating: "a", count: length)])
                try db.execute(sql: "INSERT INTO file_reading (file_id, next, recognized, finished) VALUES (?, 0, 0, 1)", arguments: [id])
            }
        }
        try Schema.migrator.migrate(queue)
        #expect(try queue.read { try String.fetchAll($0, sql: "SELECT file_id FROM file_reading") } == ["short"])
    }

    @Test func aLongPDFIsReadToItsLastPage() async throws {
        try await withLibrary { library, directory in
            let file = directory.appendingPathComponent("book.pdf")
            var box = CGRect(x: 0, y: 0, width: 4_000, height: 4_000)
            let context = try #require(CGContext(file as CFURL, mediaBox: &box, nil))
            let font = CTFontCreateWithName("Helvetica" as CFString, 8, nil)
            for page in 0..<120 {
                context.beginPDFPage(nil)
                for line in 0..<60 {
                    let words = page == 119 && line == 59 ? "violin" : String(repeating: "river hill ", count: 8)
                    context.textPosition = CGPoint(x: 20, y: 3_900 - line * 20)
                    let text = NSAttributedString(string: words, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                    CTLineDraw(CTLineCreateWithAttributedString(text), context)
                }
                context.endPDFPage()
            }
            context.closePDF()
            try await FileImport.store(file, in: library)
            await library.startReading()
            #expect(try await eventually { try await library.searchText("violin").first?.page == 119 })
        }
    }

    @Test func aBookFullOfMatchesDoesNotHideOtherFiles() async throws {
        try await withLibrary { library, directory in
            let item = try await FileImport.store(try book(in: directory), in: library)
            let file = directory.appendingPathComponent("trip.txt")
            try Data(("we packed bags and tickets and maps for a long week away " + String(repeating: "with friends ", count: 400) + "by a river").utf8).write(to: file)
            let other = try await FileImport.store(file, in: library)
            await library.startReading()
            #expect(try await eventually { try await library.search("violin").first?.id == item })
            #expect(try await Set(library.searchText("river", limit: 5).map(\.id)) == [item, other])
        }
    }

    @Test(arguments: ["", "one", String(repeating: "word ", count: 9_000), String(repeating: "a line\n", count: 9_000), "\n\n" + String(repeating: "é\r\n", count: 30_000)])
    func partsKeepEveryCharacter(_ text: String) {
        let parts = FileText.parts(of: text[...])
        #expect(parts.joined(separator: "\n").replacing("\r\n", with: "\n") == text.replacing("\r\n", with: "\n"))
        #expect(parts.count == 1 || parts.allSatisfy { $0.count <= 20_000 })
    }

    @Test func aLongNoteIsStillEmbeddedWhole() async throws {
        try await withLibrary { library, _ in
            let text = String(repeating: "a river and a hill\n", count: 5_000) + "the end"
            let note = try await library.add(text)
            await library.startEmbedding(with: fakeEmbedder())
            await library.flushEmbedding()
            #expect(try await library.chunks(of: note, model: "fake").map(\.end).max() == text.utf16.count)
        }
    }

    @Test func commonWordsInALongFileDoNotSlowASearchDown() async throws {
        try await withLibrary { library, directory in
            try await FileImport.store(try book(in: directory), in: library)
            await library.startReading()
            #expect(try await eventually { try await !library.searchText("violin").isEmpty })
            let took = try await ContinuousClock().measure {
                let hits = try await library.searchText("a woman and an old man sold a violin")
                #expect(hits.first?.snippet.contains("violin") == true)
            }
            #expect(took < .seconds(2))
            #expect(try await library.searchText("an inn").first?.snippet.contains("an inn") == true)
        }
    }
}
