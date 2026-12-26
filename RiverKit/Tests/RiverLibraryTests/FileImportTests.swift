import CoreText
import Foundation
import GRDB
import PDFKit
import Testing
@testable import RiverLibrary
@testable import RiverUI

@Suite struct FileImportTests {
    private func pdf(_ pages: [String], title: String? = nil) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let info = title.map { [kCGPDFContextTitle: $0] as CFDictionary }
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, info)!
        for page in pages {
            context.beginPDFPage(nil)
            context.textPosition = CGPoint(x: 72, y: 600)
            let font = CTFontCreateWithName("Helvetica" as CFString, 18, nil)
            let text = NSAttributedString(string: page, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func write(_ data: Data, _ name: String, in directory: URL) throws -> URL {
        let folder = directory.appendingPathComponent("source-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try data.write(to: file)
        return file
    }

    @Test func aPDFKeepsItsFileACoverAndTheTextOfEachPage() async throws {
        try await withLibrary { library, directory in
            let data = pdf(["Rivers carry sediment", "", "Deltas form slowly"], title: "A Study of Rivers")
            try await FileImport.store(try write(data, "paper.pdf", in: directory), in: library)
            let item = try #require(try await library.items().first)
            #expect(item.kind == .file)
            #expect(item.text == "# A Study of Rivers")
            let files = try await library.files(of: item.id)
            #expect(files.map(\.name) == ["cover.jpg", "paper.pdf"])
            #expect(files.primaryImage(for: .file)?.name == "cover.jpg")
            let original = try #require(files.original)
            #expect(try Data(contentsOf: library.location(original.id)) == data)
            await library.startReading()
            #expect(try await eventually { try await library.text(of: original.id).keys.sorted() == [0, 1, 2] })
        }
    }

    @Test func aSearchFindsTheFileAndThePage() async throws {
        try await withLibrary { library, directory in
            try await FileImport.store(try write(pdf(["Rivers carry sediment", "Deltas form slowly"]), "paper.pdf", in: directory), in: library)
            await library.startReading()
            #expect(try await eventually { try await !library.search("deltas").isEmpty })
            let hit = try #require(try await library.search("deltas").first)
            #expect(hit.item.text == "# paper")
            #expect(hit.page == 1)
        }
    }

    @Test func aHeadingReplacesAMeaninglessNameOnly() async throws {
        try await withLibrary { library, directory in
            for (name, title) in [("1706.03762v7.pdf", "Rivers carry sediment"), ("Lease 2026.pdf", "Lease 2026")] {
                try await FileImport.store(try write(pdf(["Rivers carry sediment"]), name, in: directory), in: library)
                #expect(try await library.items().first?.text == "# \(title)")
            }
            try await FileImport.store(try write(pdf([""]), "2024-11-03.pdf", in: directory), in: library)
            #expect(try await library.items().first?.text == "# 2024-11-03")
        }
    }

    @Test func textAndWordFilesAreReadForSearch() async throws {
        try await withLibrary { library, directory in
            let word = try NSAttributedString(string: "Quarterly harbour budget").data(
                from: NSRange(location: 0, length: 24), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]
            )
            try await FileImport.store(try write(word, "budget.docx", in: directory), in: library)
            try await FileImport.store(try write(Data("let tide = 4".utf8), "tide.swift", in: directory), in: library)
            await library.startReading()
            #expect(try await eventually { try await library.search("harbour").map(\.item.text) == ["# budget"] })
            #expect(try await eventually { try await library.search("tide").map(\.item.text) == ["# tide"] })
        }
    }

    @Test func aFileRiverCannotReadIsStillKept() async throws {
        try await withLibrary { library, directory in
            let data = Data([0, 1, 2, 255])
            try await FileImport.store(try write(data, "model.bin", in: directory), in: library)
            let item = try #require(try await library.items(kinds: [.file]).first)
            let original = try #require(try await library.files(of: item.id).original)
            #expect(try Data(contentsOf: library.location(original.id)) == data)
            #expect(try await library.search("model").map(\.id) == [item.id])
        }
    }

    @Test func foldersEmptyFilesAndLargeFilesAreRefused() async throws {
        try await withLibrary { library, directory in
            await #expect(throws: FileImport.Failure.folder) { try await FileImport.store(directory, in: library) }
            let empty = try write(Data(), "empty.txt", in: directory)
            await #expect(throws: FileImport.Failure.empty) { try await FileImport.store(empty, in: library) }
            let large = try write(Data([1]), "large.bin", in: directory)
            let handle = try FileHandle(forWritingTo: large)
            try handle.truncate(atOffset: UInt64(FileImport.maxBytes) + 1)
            try handle.close()
            await #expect(throws: FileImport.Failure.tooLarge) { try await FileImport.store(large, in: library) }
            #expect(try await library.items().isEmpty)
        }
    }

    @Test(arguments: ["image-3.pdf", "image-12.final.pdf", "cover.jpg"])
    func aNameRiverUsesItselfIsChanged(_ name: String) {
        #expect(FileImport.safeName(name) == "File \(name)")
        #expect(!UnusedImages.isInText(FileImport.safeName(name)))
    }

    @Test func aFileNamedLikeAPastedImageIsNeverSweptAway() async throws {
        try await withLibrary { library, directory in
            try await FileImport.store(try write(pdf(["Rivers"]), "image-3.pdf", in: directory), in: library)
            _ = try await library.sweepUnusedImages(at: Date(), deleting: true)
            let later = Date().addingTimeInterval(UnusedImages.keptFor * 2)
            #expect(try await library.sweepUnusedImages(at: later, deleting: true).isEmpty)
        }
    }

    @Test func aFileReachesTheOtherDeviceWhole() async throws {
        let cloud = FakeCloud()
        let (a, b) = (try await Device(cloud), try await Device(cloud))
        let data = pdf(["Rivers carry sediment", "Deltas form slowly"])
        try await FileImport.store(try write(data, "paper.pdf", in: a.directory), in: a.library)
        await a.library.startReading()
        #expect(try await eventually { try await !a.library.search("deltas").isEmpty })
        try await settle([a, b])
        let item = try #require(try await b.library.items().first)
        #expect(item.kind == .file)
        let original = try #require(try await b.library.files(of: item.id).original)
        #expect(try Data(contentsOf: b.library.location(original.id)) == data)
        #expect(try await b.library.search("deltas").first?.page == 1)
    }

    @Test func upgradeRestoresFilesAnOlderVersionDidNotKnow() throws {
        let pool = try DatabaseQueue()
        try Schema.migrator.migrate(pool, upTo: "20261224093000_undoable_edits")
        let file = Item.ID(), untyped = Item.ID(), broken = Item.ID()
        try pool.write { db in
            for id in [file, untyped] {
                let doc = try ItemDoc(id, author: 1)
                try doc.fill(text: "note", source: nil, kind: id == file ? .file : nil, at: Date())
                try Items.insert(db, id, snapshot: doc.snapshot(), version: doc.version)
            }
            try Items.insert(db, broken, snapshot: Data("garbage".utf8), version: Data())
        }
        try Schema.migrator.migrate(pool)
        let kinds = try pool.read { db in
            try [file, untyped, broken].map { try String.fetchOne(db, sql: "SELECT kind FROM items WHERE id = ?", arguments: [$0.rawValue]) }
        }
        #expect(kinds == ["file", nil, nil])
    }

    @Test func openingAFileGivesACopyWithItsNameThatCannotBeChanged() async throws {
        try await withLibrary { library, directory in
            let data = pdf(["Rivers"])
            try await FileImport.store(try write(data, "paper.pdf", in: directory), in: library)
            let item = try #require(try await library.items().first)
            let entry = LibraryEntry(item: item, snippet: "", picture: await LibraryModel.pictures(of: [item.id], in: library)[item.id])
            #expect(entry.kind == .file)
            #expect(entry.hasPreview)
            let prepared = await PreparedCapture.prepare(entry: entry, scale: 1, library: library)
            let opened = try #require(prepared.opened)
            defer { try? FileManager.default.removeItem(at: opened.url.deletingLastPathComponent()) }
            #expect(opened.isPDF)
            #expect(opened.url.lastPathComponent == "paper.pdf")
            #expect(try Data(contentsOf: opened.url) == data)
            #expect(!FileManager.default.isWritableFile(atPath: opened.url.path))
            #expect(prepared.captured.isEmpty)
            #expect(!prepared.canToggle)

            await library.startReading()
            #expect(try await eventually { try await library.search("rivers").first?.page == 0 })
            let read = await PreparedCapture.prepare(entry: entry, scale: 1, library: library)
            #expect(read.canToggle)
            #expect(read.capturedText == "Rivers")
            let note = try await library.item(library.note(from: try #require(read.file)))
            #expect(note.kind == .note)
            #expect(note.text == "# paper\n\nRivers")
        }
    }
}
