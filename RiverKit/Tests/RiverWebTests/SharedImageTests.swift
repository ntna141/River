import CoreGraphics
import Foundation
import ImageIO
import RiverLibrary
@testable import RiverWeb
import Testing
import UniformTypeIdentifiers

@Suite(.timeLimit(.minutes(1))) struct SharedImageTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func image(_ width: Int = 300) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: width, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func share(_ originals: [Data], in queue: ImportQueue, notes: String = "", tags: [String] = []) async throws -> Int {
        let items = originals.map { original in
            let item = NSExtensionItem()
            let provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { done in
                done(original, nil)
                return nil
            }
            item.attachments = [provider]
            return item
        }
        let photos = try #require(SharedImages(items))
        #expect(photos.count == originals.count)
        return try await photos.enqueue(in: queue, notes: notes, tags: tags)
    }

    @Test func queuesOriginalsAndImportsOnceAcrossLaunches() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try image()
        let second = try image(600)
        let job: ImportJob
        do {
            let library = try Library(directory: root)
            let queue = ImportQueue(library: library)
            #expect(try await share([first, second, first], in: queue, notes: "Shared note", tags: ["trip", " japan ", "trip"]) == 2)
            #expect(try await share([first], in: queue) == 0)
            #expect(try await library.items().isEmpty)
            job = try #require(try await library.downloads().first)
            #expect(job.source == .image(asset: PhotoImport.key(of: first)))
            #expect(job.tags == ["trip", "japan"])
            #expect(try await queue.jobs().allSatisfy { $0.status == .pending && $0.url == nil })
        }
        let file = root.appending(path: "downloads/\(job.ticket.uuidString)/original")
        #expect(try Data(contentsOf: file) == first)
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        #expect(try await queue.processImages(limit: 1) == 1)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let saved = try #require(try await library.items().first)
        #expect(saved.kind == .picture && saved.asset == PhotoImport.key(of: first))
        #expect(saved.createdAt == job.created)
        #expect(saved.text == "Shared note")
        #expect(saved.tags == ["trip", "japan"])
        #expect(Set(try await library.createdTags()) == ["trip", "japan"])
        #expect(try await queue.jobs().count == 1)
        await queue.resume()
        #expect(try await queue.jobs().isEmpty)
        #expect(try await library.importedAssets() == [PhotoImport.key(of: first), PhotoImport.key(of: second)])
        #expect(try await share([first, second], in: queue) == 0)
    }

    @Test func aScreenshotImportsLikeASharedImage() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        let screenshot = try image()
        #expect(try await queue.enqueueImage(screenshot))
        #expect(try await !queue.enqueueImage(screenshot))
        #expect(try await share([screenshot], in: queue) == 0)
        #expect(try await queue.jobs().map(\.status) == [.pending])
        #expect(try await queue.processImages(limit: 1) == 1)
        let saved = try #require(try await library.items().first)
        #expect(saved.kind == .picture && saved.asset == PhotoImport.key(of: screenshot))
        #expect(try await queue.jobs().isEmpty)
        #expect(try await !queue.enqueueImage(screenshot))
    }

    @Test func retriesWithTheSameOriginalAndCancelsFailedJobs() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        let bad = Data("unreadable".utf8)
        #expect(try await share([bad, image()], in: queue) == 2)
        #expect(try await queue.processImages() == 1)
        let job = try #require(try await library.downloads().first)
        let file = root.appending(path: "downloads/\(job.ticket.uuidString)/original")
        #expect(job.state == .failed)
        #expect(try Data(contentsOf: file) == bad)
        try await queue.retry(job.id)
        #expect(try await queue.jobs().first?.failed == true)
        #expect(try Data(contentsOf: file) == bad)
        try await queue.cancel(job.id)
        #expect(try await queue.jobs().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func resumedImageAndPickerShareDuplicateDetection() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        let data = try image()
        try await queue.enqueueImages([staged(data)])
        var job = try #require(try await library.downloads().first)
        let pending = job
        job.state = .processing
        try await library.updateDownload(job, replacing: pending)
        let picker = await PhotoImporter(library: library)
        await picker.start([{ data }])
        await picker.wait()
        #expect(try await queue.processImages() == 0)
        #expect(try await library.items().count == 1)
        #expect(try await queue.jobs().isEmpty)
    }

    private func staged(_ data: Data) throws -> URL {
        let file = root.appending(path: UUID().uuidString)
        try data.write(to: file)
        return file
    }

    @Test func expirationPreservesTheOriginalForTheNextRun() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let queue = ImportQueue(library: library, links: LinkDownloads(library: library), processImage: { _, _ in
            signal.yield()
            try await Task.sleep(for: .seconds(30))
            return false
        })
        try await queue.enqueueImages([staged(image())])
        let work = Task { try await queue.processImages() }
        var iterator = started.makeAsyncIterator()
        _ = await iterator.next()
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(try await library.items().isEmpty)
        #expect(try await queue.jobs().first?.status == .pending)
        let resumed = ImportQueue(library: library)
        #expect(try await resumed.processImages() == 1)
        #expect(try await resumed.jobs().isEmpty)
    }

    @Test func cancellingDuringProcessingPreventsTheSave() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let (started, signal) = AsyncStream.makeStream(of: UUID.self)
        let queue = ImportQueue(library: library, links: LinkDownloads(library: library), processImage: { job, _ in
            signal.yield(job.id)
            try await Task.sleep(for: .seconds(30))
            return false
        })
        try await queue.enqueueImages([staged(image())])
        let work = Task { try await queue.processImages() }
        var iterator = started.makeAsyncIterator()
        let id = try #require(await iterator.next())
        try await queue.cancel(id)
        #expect(try await work.value == 0)
        #expect(try await library.items().isEmpty)
        #expect(try await queue.jobs().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "downloads").path).isEmpty)
    }

    @Test func backgroundImportLeavesLinksForTheLinkProcessor() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        let link = ImportJob(url: URL(string: "https://example.invalid")!, page: nil, notes: "Link")
        try await library.enqueueDownload(link)
        try await queue.enqueueImages([staged(image())])
        async let one = queue.processImages()
        async let two = queue.processImages()
        let total = try await one + two
        #expect(total == 1)
        #expect(try await queue.jobs().map(\.id) == [link.id])
        #expect(try await library.items().map(\.kind) == [.picture])
    }
}
