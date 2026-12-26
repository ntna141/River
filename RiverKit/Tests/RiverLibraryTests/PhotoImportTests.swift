import CoreGraphics
import CoreText
import Foundation
import GRDB
import ImageIO
import Loro
import RiverUI
import Testing
import UniformTypeIdentifiers
import Vision
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(2))) struct PhotoImportTests {
    static let day = Date(timeIntervalSince1970: 1_800_000_000)

    private func screenshot(width: Int = 600, height: Int = 900, top: String = "", bottom: String = "") throws -> CGImage {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (words, y) in [(top, Double(height) - 120), (bottom, 80)] where !words.isEmpty {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: words, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 44, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
            ]))
            context.textPosition = CGPoint(x: 40, y: y)
            CTLineDraw(line, context)
        }
        return try #require(context.makeImage())
    }

    private func png(_ image: CGImage, orientation: Int = 1, exif: [CFString: String] = [:]) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation, kCGImagePropertyExifDictionary: exif]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func size(of file: URL) throws -> (width: Int, height: Int) {
        let source = try #require(CGImageSourceCreateWithURL(file as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return (image.width, image.height)
    }

    @Test func aPictureCanBeShrunkAsItIsEncoded() async throws {
        let image = try screenshot(width: 300, height: 600)
        let small = try await CatchEncoder.encode(image, scale: 2.0 / 3, quality: 0.45)
        defer { try? FileManager.default.removeItem(at: small.file) }
        #expect(try size(of: small.file) == (200, 400))

        let whole = try await CatchEncoder.encode(image)
        defer { try? FileManager.default.removeItem(at: whole.file) }
        #expect(try size(of: whole.file) == (300, 600))
    }

    @Test func visionCoordinatesStartAtTheBottomOfTheImage() {
        let top = RecognizedLine(text: "Morning harbour", visionBox: CGRect(x: 0.125, y: 0.75, width: 0.5, height: 0.125))
        let bottom = RecognizedLine(text: "Evening lantern", visionBox: CGRect(x: 0.25, y: 0, width: 0.625, height: 0.125))
        #expect(top.box == CGRect(x: 0.125, y: 0.125, width: 0.5, height: 0.125))
        #expect(bottom.box == CGRect(x: 0.25, y: 0.875, width: 0.625, height: 0.125))
    }

    private static func visionAvailable() async throws -> Bool {
        let image = try PhotoImportTests().screenshot(top: "Text recognition")
        let observations = try? await RecognizeTextRequest().perform(on: image)
        return observations?.isEmpty == false
    }

    @Test(.enabled("Vision could not read the control image on this machine") { try await visionAvailable() })
    func recognisedLinesSayWhereTheyAre() async throws {
        let lines = await CatchEncoder.recognizeLines(in: try screenshot(top: "Morning harbour", bottom: "Evening lantern"))
        let top = try #require(lines.first { $0.text.contains("harbour") })
        let bottom = try #require(lines.first { $0.text.contains("lantern") })
        #expect(top.box.midY < 0.3)
        #expect(bottom.box.midY > 0.7)
        #expect(lines.allSatisfy { CGRect(x: 0, y: 0, width: 1, height: 1).contains($0.box) })
        let original = try png(try screenshot(top: "Morning harbour", bottom: "Evening lantern"))
        let prepared = try await PhotoImport.prepare(original, added: Self.day)
        defer { try? FileManager.default.removeItem(at: prepared.picture.file) }
        #expect(prepared.text == "Morning harbour\nEvening lantern")
    }

    private actor NoLinks: LinkProcessing {
        func start(_ job: ImportJob) async {}
        func cancel(_ job: ImportJob) async {}
        func resume() async {}
        func enteredBackground() {}
        func handleBackgroundEvents(forSession id: String, completionHandler: @escaping @Sendable () -> Void) -> Bool { false }
    }

    @Test(.enabled("Vision could not read the control image on this machine") { try await visionAvailable() })
    func theShareSheetReadsSmallPicturesAndLeavesBigOnesToTheApp() async throws {
        try await withLibrary { library, directory in
            let small = directory.appending(path: "small.png")
            let big = directory.appending(path: "big.png")
            try png(screenshot(top: "Morning harbour")).write(to: small)
            try png(screenshot(width: 3000, height: 2400, bottom: "Evening lantern")).write(to: big)
            let queue = ImportQueue(library: library, links: NoLinks())
            try await queue.enqueueFiles([.init(file: big), .init(file: small)], notes: "Trip")
            try await queue.saveThenRead()
            #expect(try await library.items().map(\.text) == ["Trip", "Trip"])
            #expect(try await library.searchText("harbour").count == 1)
            #expect(try await library.searchText("lantern").isEmpty)
            #expect(try await queue.jobs().map(\.status) == [.pending])
            try await queue.saveThenRead()
            #expect(try await library.items().count == 2)
            #expect(try await queue.processFiles() == 1)
            let found = try #require(try await library.searchText("lantern").first)
            let picture = try #require(try await library.files(of: found.id).first)
            #expect(try await library.text(of: picture.id) == [0: "![](Screenshot.heic)\n\nEvening lantern"])
            #expect(try await library.items().count == 2)
            #expect(try await queue.jobs().isEmpty)
        }
    }

    @Test(.enabled("Vision could not read the control image on this machine") { try await visionAvailable() })
    func aPictureIsSavedBeforeItsTextIsRead() async throws {
        try await withLibrary { library, directory in
            let original = directory.appending(path: "shared.png")
            try png(screenshot(top: "Morning harbour")).write(to: original)
            let queue = ImportQueue(library: library, links: NoLinks(), processFile: { job, library in
                guard job.step != .saving else { return try await FileImport.process(job, in: library) }
                #expect(try await library.items().count == 1)
                throw CancellationError()
            })
            try await queue.enqueueFiles([.init(file: original)])
            try await queue.saveThenRead()
            #expect(try await queue.jobs().map(\.status) == [.pending])
            #expect(try await ImportQueue(library: library, links: NoLinks()).processFiles() == 1)
            #expect(try await library.searchText("harbour").count == 1)
            #expect(try await library.items().count == 1)
        }
    }

    @Test(.enabled("Vision could not read the control image on this machine") { try await visionAvailable() })
    func linkPreviewOCRFindsWordsInNewImages() async throws {
        try await withLibrary { library, directory in
            let url = directory.appending(path: "preview.png")
            try png(screenshot(top: "Morning harbour", bottom: "Evening lantern")).write(to: url)
            let seen = Embedded()
            await library.startEmbedding(with: PictureTests().seeing(seen))
            let added = try await library.add(
                .unembedded("An article"), kind: .link, title: "Reading",
                attaching: Attachment(name: "preview.png", type: "public.png", contents: url)
            )
            #expect(try await eventually { try await !library.searchText("lantern").isEmpty })
            await library.flushEmbedding()
            #expect(await seen.all == ["600x900"])
            let hits = try await library.searchText("lantern")
            #expect(hits.map(\.id) == [added.item])
            #expect(hits.first?.snippet.localizedCaseInsensitiveContains("lantern") == false)
            #expect(try await library.text(of: added.file) == [0: "An article"])
        }
    }

    @Test func linkPreviewOCRBackfillsOldLibrariesWithoutChangingCapturedText() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = directory.appending(path: "files")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let id = Item.ID(), file = FileID()
        let data = try png(screenshot())
        try data.write(to: files.appending(path: file.rawValue))
        let old = try database(directory)
        try Schema.migrator.migrate(old, upTo: "20261221044313_shared_image_imports")
        try await old.write { db in
            let doc = try ItemDoc(id, author: 1)
            try doc.fill(text: "Original notes", source: nil, kind: .link, at: Date())
            try doc.setFileText("Original article", of: file, page: 0)
            try insertBeforeTrash(db, doc)
            try Files.insert(db, file, item: id, name: "preview.png", type: "public.png", size: Int64(data.count))
            try Docs.copyFileText(db, from: doc)
            try Items.setEmbedded(db, id, model: "fake")
        }
        try old.close()
        let library = try Library(directory: directory)
        #expect(try await library.searchText("notes").map(\.id) == [id])
        let seen = Embedded()
        let worker = Indexer(library: library, embedder: PictureTests().seeing(seen), quiet: .zero) { _ in "Secret lantern" }
        await worker.flush()
        #expect(await seen.all.isEmpty)
        let hits = try await library.searchText("lante")
        #expect(hits.map(\.id) == [id])
        #expect(hits.first?.snippet.contains("lantern") == false)
        #expect(hits.first?.item.text == "Original notes")
        #expect(try await library.capturedText(of: id, preferred: file)?.text == "Original article")
        #expect(try await library.searchText("article").map(\.id) == [id])
        #expect(try await library.cloudPending() == CloudChanges())
        let reopened = try Library(directory: directory)
        let resumed = Indexer(library: reopened, embedder: fakeEmbedder(), quiet: .zero)
        #expect(await resumed.embedPending(quiet: 0) == 0)
        #expect(try await reopened.searchText("lantern").map(\.id) == [id])
        try await reopened.setText("Revised notes", of: id)
        #expect(try await reopened.searchText("revised lantern").map(\.id) == [id])
        try await reopened.setKind(.note, of: id)
        #expect(try await reopened.searchText("lantern").isEmpty)
        #expect(try await reopened.searchText("revised").map(\.id) == [id])
    }

    @Test func linkPreviewOCRTracksTheCoverAndRetriesFailures() async throws {
        try await withLibrary { library, directory in
            let url = directory.appending(path: "image.png")
            try png(screenshot()).write(to: url)
            let link = try await library.add("Link", kind: .link)
            let failing = Indexer(library: library, embedder: fakeEmbedder(), quiet: .zero) { _ in throw Oops() }
            await failing.flush()
            let file = try await library.addFile(to: link, name: "cover.png", type: "public.png", contents: url)
            await failing.flush()
            #expect(await failing.embedPending(quiet: 0) == 0)
            let retry = Indexer(library: library, embedder: fakeEmbedder(), quiet: .zero) { _ in "Harbour" }
            await retry.flush()
            #expect(try await library.searchText("harbour").map(\.id) == [link])
            try await library.setCrop(Crop(x: 0, y: 0, width: 0.5, height: 1), of: file)
            #expect(try await library.searchText("harbour").isEmpty)
            let updated = Indexer(library: library, embedder: fakeEmbedder(), quiet: .zero) { image in
                if image.width == 300 {
                    _ = try await library.addFile(to: link, name: "preview.png", type: "public.png", contents: url)
                    return "Stale"
                }
                return "Newspaper"
            }
            await updated.flush()
            #expect(try await library.searchText("stale").isEmpty)
            #expect(try await library.searchText("newspaper").map(\.id) == [link])
            try await library.delete(link)
            #expect(try await library.searchText("newspaper").isEmpty)
        }
    }

    @Test func aRecordWithNoSourceIsNamedScreenshot() {
        let record = CatchRecord(source: nil)
        #expect(record.fileName == "Screenshot.heic")
        #expect(record.title() == "")
        #expect(record.note("words") == "![](Screenshot.heic)\n\nwords")
    }

    @Test func anImportedPhotoIsStoredShrunkWithItsTextDateAndKey() async throws {
        try await withLibrary { library, _ in
            let original = try png(try screenshot(top: "Morning harbour", bottom: "Evening lantern"))
            let key = PhotoImport.key(of: original)
            let prepared = try await PhotoImport.prepare(original, added: Self.day) { image in
                #expect(image.width == 600 && image.height == 900)
                return "Morning harbour\nEvening lantern"
            }
            #expect(key.count == 64)
            #expect(prepared.asset == key)
            #expect(prepared.text == "Morning harbour\nEvening lantern")
            #expect(try size(of: prepared.picture.file) == (400, 600))

            let added = try await PhotoImport.store(prepared, in: library)
            #expect(!FileManager.default.fileExists(atPath: prepared.picture.file.path))

            let item = try await library.item(added.item)
            #expect(item.asset == key)
            #expect(item.cloudAsset == nil)
            #expect(item.kind == .picture)
            #expect(item.createdAt == Self.day)
            #expect(item.source == nil)
            let stored = try await copy(library, added.item).item
            #expect(stored.asset == key)
            #expect(stored.cloudAsset == nil)
            #expect(try await library.importedAssets() == [key])
            #expect(try await library.text(of: added.file)[0] == "![](\(prepared.record.fileName))\n\nMorning harbour\nEvening lantern")
            #expect(try await library.search("lantern").map(\.id) == [added.item])
            let picture = LibraryEntry.Picture(file: added.file, aspect: nil)
            let entry = LibraryEntry(item: item, snippet: "", picture: picture)
            let capture = await PreparedCapture.prepare(entry: entry, scale: 1, library: library)
            #expect(entry.kind == .screen && entry.kind.isCapture && entry.hasPreview)
            #expect(capture.file == added.file)
            #expect(capture.capturedText == "Morning harbour\n\nEvening lantern")
            #expect(capture.initial?.text == "")
            #expect(capture.image != nil)
        }
    }

    @Test func whatIsNotAPictureCannotBePrepared() async throws {
        await #expect(throws: PhotoImport.Failure.unreadable) {
            _ = try await PhotoImport.prepare(Data("not a picture".utf8), added: Self.day)
        }
    }

    @Test func aPictureStoredOnItsSideIsImportedUpright() async throws {
        let sideways = try png(try screenshot(width: 600, height: 300), orientation: 6)
        let prepared = try await PhotoImport.prepare(sideways, added: Self.day)
        defer { try? FileManager.default.removeItem(at: prepared.picture.file) }
        #expect(try size(of: prepared.picture.file) == (200, 400))
    }

    @Test func aLargePhotoIsReadAndStoredNoLargerThanTheLimits() async throws {
        let original = try png(try screenshot(width: 6000, height: 3000))
        let prepared = try await PhotoImport.prepare(original, added: Self.day) { image in
            #expect(image.width == 4096 && image.height == 2048)
            return ""
        }
        defer { try? FileManager.default.removeItem(at: prepared.picture.file) }
        #expect(try size(of: prepared.picture.file) == (2048, 1024))
    }

    @Test(arguments: [(600, 900, 1, 400, 600), (4032, 3024, 1, 2016, 1512), (4032, 3024, 6, 1512, 2016), (4300, 100, 1, 2048, 48)])
    func aPictureSavedWithoutItsTextIsStoredAtTheUsualSize(
        _ width: Int, _ height: Int, _ orientation: Int, _ storedWidth: Int, _ storedHeight: Int
    ) async throws {
        let original = try png(try screenshot(width: width, height: height), orientation: orientation)
        let prepared = try await PhotoImport.prepareWithoutText(original, added: Self.day, asset: "key")
        defer { try? FileManager.default.removeItem(at: prepared.picture.file) }
        #expect(prepared.text.isEmpty)
        let stored = try size(of: prepared.picture.file)
        #expect(stored.width == storedWidth && abs(stored.height - storedHeight) <= 1)
    }

    @Test func aPhotoIsDatedWhenItIsImportedNotWhenItWasTaken() async throws {
        let exif = [kCGImagePropertyExifDateTimeOriginal: "2026:03:04 05:06:07"]
        let prepared = try await PhotoImport.prepare(try png(try screenshot(), exif: exif), added: Self.day) { _ in "" }
        defer { try? FileManager.default.removeItem(at: prepared.picture.file) }
        #expect(prepared.added == Self.day)
    }

    @Test func theKeyOfAPictureFollowsItsBytes() throws {
        let one = try png(try screenshot(top: "Morning harbour"))
        let other = try png(try screenshot(top: "Evening lantern"))
        #expect(PhotoImport.key(of: one) == PhotoImport.key(of: one))
        #expect(PhotoImport.key(of: one) != PhotoImport.key(of: other))
    }

    @Test func itemsAddedAnyOtherWayHaveNoKey() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("a note")
            let item = try await library.item(id)
            #expect(item.asset == nil)
            #expect(item.cloudAsset == nil)
            #expect(try await library.importedAssets().isEmpty)
            #expect(try await library.importedCloudAssets().isEmpty)
        }
    }

    @Test func deletingAnItemForgetsItsKeys() async throws {
        try await withLibrary { library, directory in
            let picture = try source(in: directory, "pixels")
            let added = try await library.add(
                .unembedded("words"), kind: .picture, asset: "asset-1", cloudAsset: "cloud-1",
                attaching: Attachment(name: "Screenshot.heic", type: "public.heic", contents: picture)
            )
            #expect(try await library.importedCloudAssets() == ["cloud-1"])
            try await library.delete(added.item)
            #expect(try await library.importedAssets().isEmpty)
            #expect(try await library.importedCloudAssets().isEmpty)
        }
    }

    @Test func keysReachAnotherDevice() async throws {
        let cloud = FakeCloud()
        let (a, b) = (try await Device(cloud), try await Device(cloud))
        let picture = try source(in: a.directory, "pixels")
        let added = try await a.library.add(
            .unembedded("words"), kind: .picture, asset: "asset-1", cloudAsset: "cloud-1", at: Self.day,
            attaching: Attachment(name: "Screenshot.heic", type: "public.heic", contents: picture)
        )
        try await settle([a, b])
        let arrived = try await b.library.item(added.item)
        #expect(arrived.asset == "asset-1")
        #expect(arrived.cloudAsset == "cloud-1")
        #expect(try await b.library.importedAssets() == ["asset-1"])
        #expect(try await b.library.importedCloudAssets() == ["cloud-1"])
    }

    @Test func aLibraryFromBeforeKeysLearnsTheKeysItAlreadyHolds() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("store.sqlite").path

        let keyed = try ItemDoc(Item.ID(), author: 1)
        try keyed.fill(
            text: "keyed from the start", source: nil, kind: .picture, asset: "asset-1", cloudAsset: "cloud-1", at: Self.day
        )
        let plain = try ItemDoc(Item.ID(), author: 1)
        try plain.fill(text: "never keyed", source: nil, at: Self.day)
        let later = try ItemDoc(Item.ID(), author: 1)
        try later.fill(text: "keyed by a later edit", source: nil, kind: .picture, at: Self.day)
        let saved = try later.snapshot()
        let edited = try ItemDoc(later.id, saved: [saved], author: 2)
        try edited.document.getMap(id: "item").insert(key: "asset", v: "asset-2")
        let edit = try edited.changesSinceLoaded()

        do {
            let old = try DatabasePool(path: path)
            try Schema.migrator.migrate(old, upTo: "library")
            try old.write { db in
                #expect(try db.columns(in: "items").contains { ["asset", "cloud_asset"].contains($0.name) } == false)
                for (doc, snapshot) in [(keyed, try keyed.snapshot()), (plain, try plain.snapshot()), (later, saved)] {
                    try Items.insert(db, doc.id, snapshot: snapshot, version: doc.version)
                }
                try Items.append(db, later.id, edit)
            }
        }

        let opened = try Schema.open(path: path)
        let keys = try opened.read { db in
            try Row.fetchAll(db, sql: "SELECT id, asset, cloud_asset FROM items").reduce(into: [String: [String?]]()) {
                $0[$1["id"]] = [$1["asset"], $1["cloud_asset"]]
            }
        }
        #expect(keys == [
            keyed.id.rawValue: ["asset-1", "cloud-1"], plain.id.rawValue: [nil, nil], later.id.rawValue: ["asset-2", nil],
        ])
        #expect(try opened.read(Items.assets) == ["asset-1", "asset-2"])
        #expect(try opened.read(Items.cloudAssets) == ["cloud-1"])
    }
}
