import CoreText
import Foundation
import GRDB
import PDFKit
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct FileReadingTests {
    enum Page {
        case text(String), scan(String), blank
    }

    private func draw(_ words: String, in context: CGContext) {
        let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
        let text = NSAttributedString(string: words, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        context.textPosition = CGPoint(x: 60, y: 600)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
    }

    private func scanned(_ words: String) throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: 1224, height: 1584, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1224, height: 1584))
        context.scaleBy(x: 2, y: 2)
        draw(words, in: context)
        return try #require(context.makeImage())
    }

    private func pdf(_ pages: [Page], in directory: URL) throws -> URL {
        let folder = directory.appendingPathComponent("source-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("lease.pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try #require(CGContext(file as CFURL, mediaBox: &box, nil))
        for page in pages {
            context.beginPDFPage(nil)
            switch page {
            case .text(let words): draw(words, in: context)
            case .scan(let words): context.draw(try scanned(words), in: box)
            case .blank: break
            }
            context.endPDFPage()
        }
        context.closePDF()
        return file
    }

    private func isRead(_ library: Library) async throws -> Bool {
        try await library.read { try UnreadFile.first($0, skipping: []) } == nil
    }

    private func unread(_ library: Library) async throws -> UnreadFile {
        try #require(try await library.read { try UnreadFile.first($0, skipping: []) })
    }

    private func original(_ library: Library) async throws -> FileInfo {
        let item = try #require(try await library.items().first)
        return try #require(try await library.files(of: item.id).original)
    }

    private let long = "This page already carries more than enough of its own text"

    @Test func aScanIsReadEmbeddedAndOpensAtTheRightPage() async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            try await FileImport.store(try pdf([.scan("Rent is due monthly"), .scan("Pets need a deposit")], in: directory), in: library)
            #expect(try await library.search("deposit").isEmpty)

            await library.startEmbedding(with: fakeEmbedder(recording: embedded))
            #expect(try await eventually { try await isRead(library) })
            await library.flushEmbedding()

            let hit = try #require(try await library.search("deposit").first)
            #expect(hit.page == 1)
            #expect(hit.snippet.contains("Pets need a deposit"))
            #expect(await embedded.all.contains("Pets need a deposit"))
            #expect(try await library.item(hit.id).text == "# lease")
        }
    }

    @Test func onlyPagesWithLittleTextAreRecognizedAndNeverTwice() async throws {
        try await withLibrary { library, directory in
            let file = try pdf([.text(long), .scan("words"), .text("Scanned with an app"), .blank], in: directory)
            try await FileImport.store(file, in: library)
            let count = Embedded()
            for _ in 0..<2 {
                let reader = FileReader(library: library) { _ in
                    await count.add(["page"])
                    return await count.all.count == 3 ? "" : "Everything the camera saw"
                }
                await reader.start(listeningTo: library.updates())
                #expect(try await eventually { try await isRead(library) })
                await reader.stop()
            }
            #expect(await count.all.count == 3)
            let pages = try await library.text(of: original(library).id)
            #expect(pages.keys.sorted() == [0, 1, 2, 3])
            #expect(pages[0]?.contains(long) == true)
            #expect(pages[1] == "Everything the camera saw")
            #expect(pages[2] == "Everything the camera saw")
            #expect(pages[3] == "")
        }
    }

    @Test func aLongScanIsReadInBatchesUpToALimit() async throws {
        try await withLibrary { library, directory in
            let pages = Array(repeating: Page.blank, count: UnreadFile.batch + 2) + [.text(long)]
            try await FileImport.store(try pdf(pages, in: directory), in: library)
            let url = library.location(try await original(library).id)

            let first = try await unread(library)
            let read = try await first.read(at: url) { _ in "Seen" }
            #expect(read.next == UnreadFile.batch)
            #expect(!read.isFinished)
            try await library.save(read, of: first)

            let second = try await unread(library)
            #expect(second.next == UnreadFile.batch)
            #expect(second.recognized == UnreadFile.batch)
            let rest = try await second.read(at: url) { _ in "Seen" }
            #expect(rest.text.keys.sorted() == [UnreadFile.batch, UnreadFile.batch + 1, UnreadFile.batch + 2])
            #expect(rest.isFinished)

            let spent = UnreadFile(
                item: second.item, file: second.file, type: .pdf, isNew: false, next: 0, recognized: UnreadFile.maxRecognized, saved: [:]
            )
            let limited = try await spent.read(at: url) { _ in "Seen" }
            #expect(limited.text.keys.sorted() == [UnreadFile.batch + 2])
            #expect(limited.isFinished)
        }
    }

    @Test func flushingDoesNotWaitForAScanAndTheScanIsNotEmbeddedBeforeItIsRead() async throws {
        try await withLibrary { library, directory in
            let embedded = Embedded()
            let (gate, open) = AsyncStream.makeStream(of: Void.self)
            await library.startReading { _ in
                for await _ in gate {}
                return "Lantern"
            }
            try await FileImport.store(try pdf([.scan("words")], in: directory), in: library)
            await library.startEmbedding(with: fakeEmbedder(recording: embedded))
            await library.flushEmbedding()
            #expect(await embedded.all.isEmpty)
            open.finish()
            #expect(try await eventually { await embedded.all.contains("Lantern") })
        }
    }

    @Test func aScanIsFoundByItsWordsWithoutAModel() async throws {
        try await withLibrary { library, directory in
            await library.startReading { _ in "Lantern" }
            try await FileImport.store(try pdf([.scan("words")], in: directory), in: library)
            #expect(try await eventually { try await library.search("lantern").count == 1 })
        }
    }

    @Test func aFileThatCannotBeRecognizedDoesNotHoldUpTheOthers() async throws {
        try await withLibrary { library, directory in
            for _ in 0..<2 {
                try await FileImport.store(try pdf([.scan("words")], in: directory), in: library)
            }
            let count = Embedded()
            await library.startReading { _ in
                await count.add(["page"])
                if await count.all.count == 1 { throw Oops() }
                return "Lantern"
            }
            #expect(try await eventually { try await library.search("lantern").count == 1 })
            #expect(await count.all.count == 2)
            await library.startEmbedding(with: fakeEmbedder())
            await library.flushEmbedding()
            #expect(try await library.waiting(model: "fake") == 0)
        }
    }

    @Test func aFileThisDeviceCannotReadIsStillEmbeddedAndTriedAgainLater() async throws {
        try await withLibrary { library, directory in
            let folder = directory.appendingPathComponent("source")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("model.bin")
            try Data([0, 1, 2, 255]).write(to: file)
            try await FileImport.store(file, in: library)
            await library.startEmbedding(with: fakeEmbedder())
            #expect(try await eventually { try await !unread(library).isNew })
            #expect(try await eventually { try await library.search("model").count == 1 })
            await library.flushEmbedding()
            #expect(try await library.waiting(model: "fake") == 0)
        }
    }

    @Test func wordsReadOnTheMacAreKeptWhereTheFileCannotBeRead() async throws {
        let read = try await UnreadFile(
            item: Item.ID(), file: FileID(), type: .data, isNew: true, next: 0, recognized: 0, saved: [0: "Quarterly harbour budget"]
        ).read(at: URL(filePath: "/nowhere")) { _ in "" }
        #expect(read.isFinished)
        #expect(read.text.isEmpty)
    }

    @Test func textReadOnOneDeviceIsNotReadAgainOnAnother() async throws {
        let cloud = FakeCloud()
        let a = try await Device(cloud), b = try await Device(cloud)
        try await FileImport.store(try pdf([.scan("words"), .blank], in: a.directory), in: a.library)
        let scan = try await unread(a.library)
        let seen = Embedded()
        let read = try await scan.read(at: a.library.location(scan.file)) { _ in
            await seen.add(["page"])
            return await seen.all.count == 1 ? "Pets need a deposit" : ""
        }
        try await a.library.save(read, of: scan)
        try await settle([a, b])

        #expect(try await b.library.search("deposit").first?.page == 0)
        let arrived = try await unread(b.library)
        let again = try await arrived.read(at: b.library.location(arrived.file)) { _ in
            await seen.add(["again"])
            return "other"
        }
        #expect(again.isFinished)
        #expect(again.text.isEmpty)
        #expect(await seen.all == ["page", "page"])
    }

    @Test func aFileThatCrashesRepeatedlyIsSkippedAndStillEmbedded() async throws {
        try await withLibrary { library, directory in
            let poisoned = try await FileImport.store(try pdf([.scan("poison")], in: directory), in: library)
            let healthy = try await FileImport.store(try pdf([.scan("healthy")], in: directory), in: library)
            let poisonedFile = try #require(try await library.files(of: poisoned).original?.id)

            for _ in 0..<UnreadFile.maxAttempts {
                let next = try #require(try await library.read { try UnreadFile.first($0, skipping: []) })
                let target = next.file == poisonedFile
                    ? next
                    : UnreadFile(
                        item: poisoned, file: poisonedFile, type: .pdf, isNew: true, next: 0, recognized: 0, saved: [:]
                    )
                try await library.beginReading(target)
            }

            let seen = Embedded()
            await library.startReading { _ in
                await seen.add(["page"])
                return "Lantern"
            }
            #expect(try await eventually { try await library.search("lantern").map(\.id) == [healthy] })
            #expect(try await isRead(library))
            #expect(await seen.all == ["page"])

            await library.startEmbedding(with: fakeEmbedder())
            await library.flushEmbedding()
            #expect(try await library.waiting(model: "fake") == 0)
        }
    }

    @Test func cancellingAFileReadDoesNotBurnCrashAttempts() async throws {
        try await withLibrary { library, directory in
            try await FileImport.store(try pdf([.scan("words")], in: directory), in: library)
            for _ in 0..<(UnreadFile.maxAttempts + 1) {
                let (started, signal) = AsyncStream.makeStream(of: Void.self)
                let reader = FileReader(library: library) { _ in
                    signal.yield()
                    try await Task.sleep(for: .seconds(30))
                    return "Never"
                }
                await reader.start(listeningTo: library.updates())
                var iterator = started.makeAsyncIterator()
                _ = await iterator.next()
                await reader.stop()
            }
            await library.startReading { _ in "Lantern" }
            #expect(try await eventually { try await library.search("lantern").count == 1 })
        }
    }

    @Test func theAttemptsUpgradeKeepsExistingFileReadingRows() throws {
        let queue = try DatabaseQueue()
        try Schema.migrator.migrate(queue, upTo: "20261229120000_edited")
        try queue.write { db in
            try db.execute(sql: "PRAGMA defer_foreign_keys = ON; INSERT INTO items (id, snapshot, version) VALUES ('item', x'', x'')")
            try db.execute(sql: "INSERT INTO files (id, item_id, name, type) VALUES ('f', 'item', 'a.pdf', 'com.adobe.pdf')")
            try db.execute(sql: "INSERT INTO file_reading (file_id, next, recognized, finished) VALUES ('f', 2, 1, 0)")
        }
        try Schema.migrator.migrate(queue)
        let attempts = try queue.read { try Int.fetchOne($0, sql: "SELECT attempts FROM file_reading WHERE file_id = 'f'") }
        #expect(attempts == 0)
    }
}
