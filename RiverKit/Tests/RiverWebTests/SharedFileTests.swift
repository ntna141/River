import CoreGraphics
import Foundation
import ImageIO
import RiverLibrary
@testable import RiverWeb
import Testing
import UniformTypeIdentifiers

@Suite(.timeLimit(.minutes(1))) struct SharedFileTests {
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
        let photos = try #require(SharedFiles(items))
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
            guard case .file(let asset, _) = job.source else {
                Issue.record("not a file")
                return
            }
            #expect(asset == PhotoImport.key(of: first))
            #expect(job.tags == ["trip", "japan"])
            #expect(try await queue.jobs().allSatisfy { $0.status == .pending && $0.url == nil })
        }
        let file = root.appending(path: "downloads/\(job.ticket.uuidString)/original")
        #expect(try Data(contentsOf: file) == first)
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        #expect(try await queue.processFiles(limit: 1) == 1)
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

    private func provider(_ data: Data, type: UTType, name: String?) -> NSExtensionItem {
        let item = NSExtensionItem()
        let provider = NSItemProvider()
        provider.suggestedName = name
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { done in
            done(data, nil)
            return nil
        }
        item.attachments = [provider]
        return item
    }

    @Test func aSharedFileIsQueuedAndKeepsItsName() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        let shared = try #require(SharedFiles([provider(Data("Harbour budget".utf8), type: .plainText, name: "Budget")]))
        #expect(!shared.areImages)
        #expect(shared.name == "Budget")
        #expect(try await shared.enqueue(in: queue, notes: "Check this", tags: ["work"]) == 1)
        #expect(try await queue.jobs().first?.name?.hasPrefix("Budget") == true)
        #expect(try await queue.processFiles() == 1)
        let item = try #require(try await library.items().first)
        #expect(item.kind == .file && item.text == "# Budget\n\nCheck this" && item.tags == ["work"])
        #expect(try await library.files(of: item.id).original?.name.hasPrefix("Budget") == true)
    }

    @Test func textAndLinksAreNotSharedAsFiles() {
        #expect(SharedFiles([provider(Data("some words".utf8), type: .plainText, name: nil)]) == nil)
        #expect(SharedFiles([provider(Data("https://river.app".utf8), type: .url, name: nil)]) == nil)
        #expect(SharedFiles([provider(Data(), type: .propertyList, name: nil)]) == nil)
    }

    private func written(_ text: String, _ name: String) throws -> URL {
        let folder = root.appending(path: "source-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try Data(text.utf8).write(to: file)
        return file
    }

    @Test func addingFilesReportsWhatWasSavedWhatIsThereAndWhatFailed() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        let budget = try written("Harbour budget", "budget.txt")
        #expect(await queue.add([budget, try written("let tide = 4", "tide.swift")], tags: ["work"]) == .init(saved: 2))
        #expect(FileManager.default.fileExists(atPath: budget.path))
        let again = await queue.add([try written("Harbour budget", "copy.txt"), try written("", "empty.txt")], tags: [])
        #expect(again == .init(duplicates: 1, failure: "This file is empty."))
        #expect(try await library.items().count == 2)
        #expect(try await queue.jobs().isEmpty)
    }

    @Test func aFileThatFailedBeforeCanBeAddedAgain() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let file = try written("Harbour budget", "budget.txt")
        let failing = ImportQueue(library: library, links: LinkDownloads(library: library), processFile: { _, _ in throw URLError(.unknown) })
        #expect(await failing.add([file], tags: []).failure == "Could not add budget.txt. Try again in Settings.")
        #expect(try await failing.jobs().map(\.failed) == [true])
        #expect(await ImportQueue(library: library).add([file], tags: []) == .init(saved: 1))
        #expect(try await failing.jobs().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "downloads").path).isEmpty)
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
        #expect(try await queue.processFiles(limit: 1) == 1)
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
        #expect(try await queue.enqueueFiles([.init(file: staged(bad)), .init(file: staged(image()))]).count == 2)
        #expect(try await queue.processFiles() == 1)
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
        try await queue.enqueueFiles([.init(file: staged(data))])
        var job = try #require(try await library.downloads().first)
        let pending = job
        job.state = .processing
        try await library.updateDownload(job, replacing: pending)
        let picker = await PhotoImporter(queue: queue)
        await picker.start([{ data }])
        await picker.wait()
        #expect(try await queue.processFiles() == 0)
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
        let queue = ImportQueue(library: library, links: LinkDownloads(library: library), processFile: { _, _ in
            signal.yield()
            try await Task.sleep(for: .seconds(30))
            return false
        })
        try await queue.enqueueFiles([.init(file: staged(image()))])
        let work = Task { try await queue.processFiles() }
        var iterator = started.makeAsyncIterator()
        _ = await iterator.next()
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(try await library.items().isEmpty)
        #expect(try await queue.jobs().first?.status == .pending)
        let resumed = ImportQueue(library: library)
        #expect(try await resumed.processFiles() == 1)
        #expect(try await resumed.jobs().isEmpty)
    }

    @Test func cancellingDuringProcessingPreventsTheSave() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let (started, signal) = AsyncStream.makeStream(of: UUID.self)
        let queue = ImportQueue(library: library, links: LinkDownloads(library: library), processFile: { job, _ in
            signal.yield(job.id)
            try await Task.sleep(for: .seconds(30))
            return false
        })
        try await queue.enqueueFiles([.init(file: staged(image()))])
        let work = Task { try await queue.processFiles() }
        var iterator = started.makeAsyncIterator()
        let id = try #require(await iterator.next())
        try await queue.cancel(id)
        #expect(try await work.value == 0)
        #expect(try await library.items().isEmpty)
        #expect(try await queue.jobs().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "downloads").path).isEmpty)
    }

    @Test func theShareSheetImportsEachFileOnceAndLeavesTheAppsWorkAlone() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try Library(directory: root)
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        try await queue.enqueueFiles([.init(file: staged(image())), .init(file: staged(image(600))), .init(file: staged(image(900)))])
        let job = try #require(try await app.downloads().first)
        var taken = job
        taken.state = .processing
        try await app.updateDownload(taken, replacing: job)
        try await queue.saveThenRead()
        #expect(try await app.items().count == 2)
        #expect(try await app.downloads().map(\.id) == [job.id])
        #expect(try await ImportQueue(library: app).processFiles() == 1)
        #expect(try await app.items().count == 3)
        #expect(try await app.downloads().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "downloads").path).isEmpty)
    }

    @Test func theShareSheetDoesNotFightTheAppOverAFile() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try Library(directory: root)
        let library = try Library(directory: root)
        let (attempts, attempted) = AsyncStream.makeStream(of: Void.self)
        let queue = ImportQueue(library: library, links: LinkDownloads(library: library), processFile: { job, library in
            attempted.yield()
            _ = try await ImportQueue(library: app).processFiles()
            return try await FileImport.process(job, in: library)
        })
        try await queue.enqueueFiles([.init(file: staged(image()))])
        try await queue.saveThenRead()
        attempted.finish()
        #expect(await attempts.reduce(0) { count, _ in count + 1 } == 1)
        #expect(try await app.items().count == 1)
        #expect(try await app.downloads().isEmpty)
    }

    @Test func aSharedDocumentIsFinishedInTheShareSheet() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let (saves, saved) = AsyncStream.makeStream(of: Void.self)
        let queue = ImportQueue(library: library) { saved.yield() }
        try await queue.enqueueFiles([.init(file: staged(Data("Harbour budget".utf8)), name: "budget.txt")])
        try await queue.saveThenRead()
        try await queue.saveThenRead()
        saved.finish()
        #expect(await saves.reduce(0) { count, _ in count + 1 } == 1)
        #expect(try await library.items().map(\.kind) == [.file])
        #expect(try await queue.jobs().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "downloads").path).isEmpty)
    }

    @Test func aFileThatFailsInTheShareSheetIsTriedAgainByTheApp() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let sheet = ImportQueue(library: library, links: LinkDownloads(library: library), processFile: { _, _ in throw URLError(.unknown) })
        try await sheet.enqueueFiles([.init(file: staged(image()))])
        try await sheet.enqueueFiles([.init(file: staged(Data("unreadable".utf8)))])
        try await sheet.saveThenRead()
        #expect(try await sheet.jobs().map(\.status) == [.pending, .pending])
        let app = ImportQueue(library: library)
        await app.resume()
        #expect(try await library.items().count == 1)
        #expect(try await app.jobs().map(\.status) == [.failed])
    }

    @Test func aLinkThatFailsInTheShareSheetIsTriedAgainByTheApp() async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: "oversize")
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let sheet = ImportQueue(library: library, links: LinkDownloads(library: library, isShareSheet: true))
        let id = try await sheet.enqueue(url, tags: [])
        try await sheet.waitForLink(id)
        #expect(try await library.downloads().map(\.state) == [.pending])
        let app = ImportQueue(library: library)
        await app.resume()
        #expect(try await app.outcome(of: id) == .failed)
    }

    @Test func waitingForALinkEndsWhenItIsSavedOrCannotFinish() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        for state in [ImportJob.State.pending, .failed, .waitingForForeground] {
            var job = ImportJob(url: URL(string: "https://example.invalid")!, page: nil, notes: "")
            job.state = state
            try await library.enqueueDownload(job)
            try await queue.waitForLink(job.id)
        }
        var job = ImportJob(url: URL(string: "https://example.invalid")!, page: nil, notes: "")
        job.state = .downloading
        try await library.enqueueDownload(job)
        let id = job.id
        async let waited: Void = queue.waitForLink(id)
        try await library.cancelDownload(id)
        try await waited
    }

    @Test func backgroundImportLeavesLinksForTheLinkProcessor() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        let link = ImportJob(url: URL(string: "https://example.invalid")!, page: nil, notes: "Link")
        try await library.enqueueDownload(link)
        try await queue.enqueueFiles([.init(file: staged(image()))])
        async let one = queue.processFiles()
        async let two = queue.processFiles()
        let total = try await one + two
        #expect(total == 1)
        #expect(try await queue.jobs().map(\.id) == [link.id])
        #expect(try await library.items().map(\.kind) == [.picture])
    }

    @Test func aFileThatCrashesRepeatedlyFailsInsteadOfLooping() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let poisoned = try image(300)
        let healthy = try image(600)
        let ids = try await ImportQueue(library: library).enqueueFiles([.init(file: staged(poisoned)), .init(file: staged(healthy))])
        let poisonedID = try #require(ids.first)
        let counter = Counter()
        let crashing = ImportQueue(library: library, links: LinkDownloads(library: library), processFile: { job, library in
            if job.id == poisonedID {
                await counter.increment()
                return false
            }
            return try await FileImport.process(job, in: library)
        })

        for _ in 0..<ImportQueue.maxFileAttempts {
            #expect(try await crashing.processFiles(limit: 1) == 0)
        }
        #expect(await counter.value == ImportQueue.maxFileAttempts)
        #expect(try await crashing.processFiles() == 1)
        #expect(await counter.value == ImportQueue.maxFileAttempts)
        #expect(try await library.items().count == 1)
        #expect(try await crashing.jobs().map(\.failed) == [true])

        let recovered = ImportQueue(library: library)
        try await recovered.retry(poisonedID)
        #expect(try await library.items().count == 2)
        #expect(try await recovered.jobs().isEmpty)
    }

    @Test func cancellingAFileImportDoesNotBurnCrashAttempts() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        try await ImportQueue(library: library).enqueueFiles([.init(file: staged(image()))])

        for _ in 0..<(ImportQueue.maxFileAttempts + 1) {
            let (started, signal) = AsyncStream.makeStream(of: Void.self)
            let queue = ImportQueue(library: library, links: LinkDownloads(library: library), processFile: { _, _ in
                signal.yield()
                try await Task.sleep(for: .seconds(30))
                return false
            })
            let work = Task { try await queue.processFiles() }
            var iterator = started.makeAsyncIterator()
            _ = await iterator.next()
            work.cancel()
            await #expect(throws: CancellationError.self) { try await work.value }
        }

        let resumed = ImportQueue(library: library)
        #expect(try await resumed.processFiles() == 1)
        #expect(try await library.items().count == 1)
    }
}

private actor Counter {
    var value = 0
    func increment() { value += 1 }
}
