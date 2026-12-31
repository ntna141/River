import CloudKit
import CoreGraphics
import Foundation
import GRDB
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(2))) struct FileSyncTests {
    func pair() async throws -> (FakeCloud, Device, Device) {
        let cloud = FakeCloud()
        return (cloud, try await Device(cloud), try await Device(cloud))
    }

    func catchOn(_ device: Device, bytes: String = "pixels") async throws -> (item: Item.ID, file: FileID) {
        let picture = try source(in: device.directory, bytes)
        let source = Item.Source.app(name: "Safari", bundleID: "com.apple.Safari", window: "Flights", url: nil)
        return try await device.library.add(
            "page text", source: source, tags: ["safari"],
            attaching: Attachment(name: "Safari.png", type: "public.png", contents: picture)
        )
    }

    func contents(_ device: Device, _ item: Item.ID) async throws -> [String] {
        try await device.library.files(of: item).compactMap {
            guard case let .local(url, _) = $0.contents else { return nil }
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    @Test func aCaughtScreenshotArrivesOnAnotherDevice() async throws {
        let (cloud, a, b) = try await pair()
        let (item, file) = try await catchOn(a)
        try await settle([a, b])

        #expect(try await b.library.item(item).text == "page text")
        let files = try await b.library.files(of: item)
        #expect(files.map(\.id) == [file])
        #expect(files.map(\.name) == ["Safari.png"])
        #expect(try await contents(b, item) == ["pixels"])
        #expect(cloud.uploads == 1)
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func linkCapturesSyncSeparatelyFromNotesWithoutAPreview() async throws {
        let (_, a, b) = try await pair()
        let url = URL(string: "https://example.org/story")!
        let page = "# Story\n\nCaptured words"
        let file = Attachment(name: "page.md", type: "net.daringfireball.markdown", contents: try source(in: a.directory, page))
        let added = try await a.library.add(
            .unembedded(page), kind: .link, title: "Story", notes: "My notes", source: .link(url), attaching: file
        )
        try await settle([a, b])
        let remote = try await b.library.item(added.item)
        #expect(remote.kind == .link)
        #expect(remote.source == .link(url))
        #expect(remote.text == "# Story\n\nMy notes")
        #expect(try await contents(b, added.item) == [page])
        #expect(try await b.library.search("Captured", kinds: [.link]).map(\.id) == [added.item])
        try await b.library.setText("# Story\n\nEdited", of: added.item)
        try await settle([a, b])
        #expect(try await a.library.item(added.item).text == "# Story\n\nEdited")
        #expect(try await a.library.text(of: added.file) == [0: "# Story\n\nCaptured words"])
    }

    @Test func theScreenshotSurvivesARelaunchOnTheReceivingDevice() async throws {
        let (_, a, b) = try await pair()
        let (item, _) = try await catchOn(a)
        try await settle([a, b])
        try await b.relaunch()
        #expect(try await contents(b, item) == ["pixels"])
    }

    @Test func aCropChangeSyncsWithoutUploadingTheScreenshotAgain() async throws {
        let (cloud, a, b) = try await pair()
        let (item, file) = try await catchOn(a)
        try await settle([a, b])
        let crop = try #require(Crop(x: 0.1, y: 0.2, width: 0.5, height: 0.4))

        try await a.library.setCrop(crop, of: file)
        try await settle([a, b])

        #expect(try await b.library.files(of: item).map(\.crop) == [crop])
        #expect(try await contents(b, item) == ["pixels"])
        #expect(cloud.uploads == 1)

        try await b.library.setCrop(nil, of: file)
        try await settle([a, b])
        #expect(try await a.library.files(of: item).map(\.crop) == [nil])
        #expect(cloud.uploads == 1)
    }

    @Test func aFileThatArrivesBeforeItsItemIsAttachedWhenTheItemComes() async throws {
        let (cloud, a, b) = try await pair()
        let (item, file) = try await catchOn(a)
        try await settle([a])
        let records = cloud.records
        let fileRecord = try #require(records.first { $0.recordType == RecordKind.file.rawValue })
        let itemRecord = try #require(records.first { $0.recordType == RecordKind.item.rawValue })

        try await b.library.cloudReceived(modified: [fileRecord], deleted: [])
        try await b.relaunch()
        #expect(try await b.library.items().isEmpty)

        try await b.library.cloudReceived(modified: [itemRecord], deleted: [])
        #expect(try await b.library.files(of: item).map(\.id) == [file])
        #expect(try await contents(b, item) == ["pixels"])
    }

    @Test func arrivingFilesAreCopiedBeforeTheDatabaseIsLocked() async throws {
        let (cloud, a, b) = try await pair()
        let (item, file) = try await catchOn(a)
        try await settle([a])
        let records = cloud.records
        let library = b.library
        let copied = library.location(file)
        var configuration = Configuration()
        configuration.allowsUnsafeTransactions = true
        let other = try DatabaseQueue(path: b.directory.appendingPathComponent("store.sqlite").path, configuration: configuration)
        try await other.writeWithoutTransaction { try $0.execute(sql: "BEGIN IMMEDIATE") }
        let receiving = Task { _ = try await library.cloudReceived(modified: records, deleted: []) }
        let arrived = try await eventually { FileManager.default.fileExists(atPath: copied.path) }
        try await other.writeWithoutTransaction { try $0.execute(sql: "ROLLBACK") }
        try await receiving.value
        #expect(arrived)
        #expect(try await contents(b, item) == ["pixels"])
    }

    @Test func aFileOfADeletedItemIsNotCopied() async throws {
        let (cloud, a, b) = try await pair()
        let (item, file) = try await catchOn(a)
        try await settle([a, b])
        let fileRecord = try #require(cloud.records.first { $0.recordType == RecordKind.file.rawValue })
        try await b.library.delete(item)
        try await b.library.cloudReceived(modified: [fileRecord], deleted: [])
        #expect(!FileManager.default.fileExists(atPath: b.library.location(file).path))
    }

    func catchPage(on device: Device, saying text: String) async throws -> (item: Item.ID, file: FileID) {
        let picture = Attachment(name: "Chrome.png", type: "public.png", contents: try source(in: device.directory, "pixels"), text: text)
        return try await device.library.add(attaching: picture)
    }

    @Test func theTextCaughtWithAScreenshotArrivesAndIsFoundOnAnotherDevice() async throws {
        let (cloud, a, b) = try await pair()
        let embedded = Embedded()
        await b.library.startEmbedding(with: fakeEmbedder(recording: embedded), quiet: .seconds(3600))
        let (item, file) = try await catchPage(on: a, saying: "ticket for the train")
        try await settle([a, b])

        #expect(try await b.library.text(of: file) == [0: "ticket for the train"])
        #expect(try await b.library.item(item).text.isEmpty)
        #expect(try await b.library.search("train").map(\.id) == [item])
        await b.library.flushEmbedding()
        #expect(await embedded.all == ["ticket for the train"])
        try await settle([a, b])
        #expect(cloud.uploads == 1)
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func textReadFromAFileLaterArrivesTooPageByPage() async throws {
        let (cloud, a, b) = try await pair()
        let (item, file) = try await catchPage(on: a, saying: "This agreement is made")
        try await settle([a, b])

        try await a.library.setText("Signed on the last day", of: file, page: 2)
        try await settle([a, b])
        #expect(try await b.library.text(of: file) == [0: "This agreement is made", 2: "Signed on the last day"])
        #expect(try await b.library.search("signed").map(\.id) == [item])
        #expect(cloud.uploads == 1)
    }

    @Test func textTooLongForARecordStillArrives() async throws {
        let (_, a, b) = try await pair()
        let long = String(repeating: "ticket for the train ", count: Records.inlineLimit / 20)
        let (_, file) = try await catchPage(on: a, saying: long)
        try await settle([a, b])
        #expect(try await b.library.text(of: file) == [0: long])
    }

    @Test func aFileThatArrivesBeforeItsItemGetsItsTextWhenTheItemComes() async throws {
        let (cloud, a, b) = try await pair()
        let (item, file) = try await catchPage(on: a, saying: "ticket for the train")
        try await settle([a])
        let fileRecord = try #require(cloud.records.first { $0.recordType == RecordKind.file.rawValue })
        let itemRecord = try #require(cloud.records.first { $0.recordType == RecordKind.item.rawValue })

        try await b.library.cloudReceived(modified: [fileRecord], deleted: [])
        try await b.relaunch()
        try await b.library.cloudReceived(modified: [itemRecord], deleted: [])
        #expect(try await b.library.text(of: file) == [0: "ticket for the train"])
        #expect(try await b.library.search("train").map(\.id) == [item])
    }

    @Test func anItemThatArrivesBeforeItsFileGetsItsTextWhenTheFileComes() async throws {
        let (cloud, a, b) = try await pair()
        let (item, file) = try await catchPage(on: a, saying: "ticket for the train")
        try await settle([a])
        let fileRecord = try #require(cloud.records.first { $0.recordType == RecordKind.file.rawValue })
        let itemRecord = try #require(cloud.records.first { $0.recordType == RecordKind.item.rawValue })

        try await b.library.cloudReceived(modified: [itemRecord], deleted: [])
        try await b.relaunch()
        #expect(try await b.library.search("train").isEmpty)
        try await b.library.cloudReceived(modified: [fileRecord], deleted: [])
        #expect(try await b.library.text(of: file) == [0: "ticket for the train"])
        #expect(try await b.library.search("train").map(\.id) == [item])
    }

    @Test func removingAFileRemovesItsTextEverywhere() async throws {
        let (_, a, b) = try await pair()
        let (item, file) = try await catchPage(on: a, saying: "ticket for the train")
        try await settle([a, b])

        try await a.library.removeFile(file)
        try await settle([a, b])
        for device in [a, b] {
            #expect(try await device.library.search("train").isEmpty)
            #expect(try await copy(device.library, item).fileText.isEmpty)
        }
    }

    @Test func aCropChangeLeavesTheTextAlone() async throws {
        let (_, a, b) = try await pair()
        let (_, file) = try await catchPage(on: a, saying: "ticket for the train")
        try await settle([a, b])

        try await b.library.setCrop(try #require(Crop(x: 0.1, y: 0.2, width: 0.5, height: 0.4)), of: file)
        try await settle([a, b])
        #expect(try await a.library.text(of: file) == [0: "ticket for the train"])
        #expect(try await b.library.text(of: file) == [0: "ticket for the train"])
    }

    @Test func deletingAnItemRemovesItsScreenshotEverywhere() async throws {
        let (cloud, a, b) = try await pair()
        let (item, file) = try await catchOn(a)
        try await settle([a, b])
        let received = try await b.library.files(of: item)

        try await b.library.delete(item)
        try await settle([a, b])

        #expect(try await a.library.items().isEmpty)
        #expect(cloud.records.map(\.recordType) == [RecordKind.tag.rawValue])
        #expect(try await a.library.files(of: item).isEmpty)
        for case let .local(url, _) in received.map(\.contents) {
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
        _ = file
    }

    @Test func removingAFileRemovesItsRecord() async throws {
        let (cloud, a, b) = try await pair()
        let (item, file) = try await catchOn(a)
        try await settle([a, b])

        try await a.library.removeFile(file)
        try await settle([a, b])

        #expect(!cloud.records.contains { $0.recordType == RecordKind.file.rawValue })
        #expect(try await b.library.files(of: item).isEmpty)
        #expect(try await b.library.item(item).text == "page text")
    }

    @Test func anUnusedImageIsRemovedEverywhereButNotIfAnotherDeviceUsesItAgain() async throws {
        let (cloud, a, b) = try await pair()
        let text = "Trip\n\n![](image-1.png)\n![](image-2.png)"
        let item = try await a.library.add(text, kind: .note)
        for name in ["image-1.png", "image-2.png"] {
            try await a.library.addFile(to: item, name: name, type: "public.png", contents: try source(in: a.directory, name))
        }
        try await settle([a, b])
        try await a.library.setText("Trip", of: item)
        try await settle([a, b])
        let start = Date()
        try await a.library.sweepUnusedImages(at: start, deleting: true)
        try await b.library.setText("Trip\n\n![](image-2.png)", of: item)
        try await settle([a, b])

        let later = start.addingTimeInterval(UnusedImages.keptFor)
        #expect(try await a.library.sweepUnusedImages(at: later, deleting: true).count == 1)
        try await settle([a, b])
        #expect(cloud.records.filter { $0.recordType == RecordKind.file.rawValue }.count == 1)
        for device in [a, b] {
            #expect(try await device.library.files(of: item).map(\.name) == ["image-2.png"])
        }
    }

    @Test func filesOfUnsyncedItemsWaitForTheirItem() async throws {
        let (cloud, a, _) = try await pair()
        _ = try await catchOn(a)
        #expect(try await a.library.cloudPending().saveRecords.allSatisfy { CloudKey($0)?.kind != .file })
        try await settle([a])
        #expect(cloud.records.filter { $0.recordType == RecordKind.file.rawValue }.count == 1)
    }
}

@Suite struct ThumbnailTests {
    func picture(
        width: Int, height: Int, as type: UTType = .png, turned orientation: Int = 1, opaque: Bool = true, in directory: URL
    ) throws -> URL {
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: alpha.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: opaque ? 1 : 0.5)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(for: type)
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    @Test func thumbnailsFollowTheCrop() async throws {
        try await withLibrary { library, directory in
            let picture = try picture(width: 2000, height: 1000, in: directory)
            let (item, file) = try await library.add(attaching: Attachment(name: "a.png", type: "public.png", contents: picture))

            let whole = try #require(try await library.thumbnail(of: file, maxSide: 400))
            #expect((whole.width, whole.height) == (400, 200))
            #expect(try await library.files(of: item).first?.imageShape()?.size == CGSize(width: 2000, height: 1000))

            try await library.setCrop(Crop(x: 0.5, y: 0, width: 0.25, height: 1), of: file)
            let cropped = try #require(try await library.thumbnail(of: file, maxSide: 400))
            #expect((cropped.width, cropped.height) == (200, 400))
            #expect(try await library.files(of: item).first?.imageShape()?.size == CGSize(width: 500, height: 1000))

            let again = try #require(try await library.thumbnail(of: file, maxSide: 400))
            #expect((again.width, again.height) == (200, 400))
        }
    }

    @Test func aPictureThatAlreadyFitsIsServedAsItIs() async throws {
        try await withLibrary { library, directory in
            let picture = try picture(width: 600, height: 300, as: .jpeg, in: directory)
            let (_, file) = try await library.add(attaching: Attachment(name: "a.jpg", type: "public.jpeg", contents: picture))

            let served = try #require(try await library.thumbnailData(of: file, maxSide: 800))
            #expect(served.data == (try Data(contentsOf: picture)))
            #expect(served.type == "public.jpeg")

            #expect(try await library.thumbnailData(of: file, maxSide: 300)?.type == "public.jpeg")
            let smaller = try #require(try await library.thumbnail(of: file, maxSide: 300))
            #expect((smaller.width, smaller.height) == (300, 150))

            try await library.setCrop(Crop(x: 0, y: 0, width: 0.5, height: 1), of: file)
            #expect(try await library.thumbnailData(of: file, maxSide: 800)?.type == "public.jpeg")
            let cropped = try #require(try await library.thumbnail(of: file, maxSide: 800))
            #expect((cropped.width, cropped.height) == (300, 300))
        }
    }

    @Test func transparentThumbnailsStayTransparent() async throws {
        try await withLibrary { library, directory in
            let picture = try picture(width: 600, height: 300, as: .png, opaque: false, in: directory)
            let (_, file) = try await library.add(attaching: Attachment(name: "a.png", type: "public.png", contents: picture))
            let made = try #require(try await library.thumbnailData(of: file, maxSide: 300))
            #expect(made.type == "public.heic")
            let shown = try #require(CGImageSourceCreateWithData(made.data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            #expect((shown.width, shown.height) == (300, 150))
            #expect(![.none, .noneSkipFirst, .noneSkipLast].contains(shown.alphaInfo))
            #expect(try await library.thumbnailData(of: file, maxSide: 300) == made)
            let cached = try FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("thumbnails").path)
            #expect(cached == ["\(file.rawValue)-300-whole.heic"])
        }
    }

    @Test func onlySmallThumbnailsAreKept() async throws {
        try await withLibrary { library, directory in
            let picture = try picture(width: 4000, height: 2000, in: directory)
            let (_, file) = try await library.add(attaching: Attachment(name: "a.png", type: "public.png", contents: picture))
            let folder = directory.appendingPathComponent("thumbnails").path

            let large = try #require(try await library.thumbnailData(of: file, maxSide: 1600))
            #expect(large.type == "public.jpeg")
            let shown = try #require(try await library.thumbnail(of: file, maxSide: 2800))
            #expect((shown.width, shown.height) == (2800, 1400))
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder).isEmpty)

            #expect(try await library.thumbnailData(of: file, maxSide: 600)?.type == "public.jpeg")
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder) == ["\(file.rawValue)-600-whole.jpg"])
        }
    }

    @Test func aTurnedPictureIsShownUpright() async throws {
        try await withLibrary { library, directory in
            let picture = try picture(width: 600, height: 300, as: .jpeg, turned: 6, in: directory)
            let (item, file) = try await library.add(attaching: Attachment(name: "a.jpg", type: "public.jpeg", contents: picture))

            let shape = try #require(try await library.files(of: item).first?.imageShape())
            #expect(shape.size == CGSize(width: 300, height: 600))
            #expect(shape.frames == 1)

            #expect(try await library.thumbnailData(of: file, maxSide: 800)?.type == "public.jpeg")
            let upright = try #require(try await library.thumbnail(of: file, maxSide: 800))
            #expect((upright.width, upright.height) == (300, 600))
        }
    }

    @Test func aMissingFileHasNoThumbnail() async throws {
        try await withLibrary { library, _ in
            await #expect(throws: LibraryError.unknownFile(FileID(rawValue: "none"))) {
                try await library.thumbnail(of: FileID(rawValue: "none"), maxSide: 100)
            }
        }
    }

    @Test func cropsMustFitInsideTheImage() {
        #expect(Crop(x: 0.5, y: 0, width: 0.6, height: 1) == nil)
        #expect(Crop(x: -0.1, y: 0, width: 0.5, height: 1) == nil)
        #expect(Crop(x: 0, y: 0, width: 0, height: 1) == nil)
        #expect(Crop(x: 0, y: 0, width: 1, height: 1) != nil)
    }
}
