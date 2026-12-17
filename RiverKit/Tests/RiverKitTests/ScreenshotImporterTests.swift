import CoreGraphics
import Foundation
import ImageIO
import RiverCore
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import RiverKit

private final class FakePhotos: Sendable {
    struct Photo {
        var candidate: ScreenshotCandidate
        var data: Data?
    }

    struct Unavailable: Error {}

    private let photos = Mutex<[Photo]>([])
    private let loads = Mutex<[String]>([])
    private let asked = Mutex<[DateInterval?]>([])
    private let isBroken = Mutex(false)
    private let isStuck = Mutex(false)

    var loaded: [String] { loads.withLock { $0 } }
    var ranges: [DateInterval?] { asked.withLock { $0 } }

    func add(_ id: String, taken: Date, cloudAsset: String? = nil, data: Data?) {
        photos.withLock {
            $0.append(Photo(candidate: ScreenshotCandidate(id: id, taken: taken, cloudAsset: cloudAsset), data: data))
        }
    }

    func breakListing() { isBroken.withLock { $0 = true } }
    func stick() { isStuck.withLock { $0 = true } }

    var reader: ScreenshotReader {
        ScreenshotReader(
            list: { range in
                self.asked.withLock { $0.append(range) }
                if self.isBroken.withLock({ $0 }) { throw Unavailable() }
                return self.photos.withLock { $0.map(\.candidate) }.filter { range?.contains($0.taken) ?? true }
            },
            load: { id in
                self.loads.withLock { $0.append(id) }
                if self.isStuck.withLock({ $0 }) { try await Task.sleep(for: .seconds(60)) }
                guard let data = self.photos.withLock({ $0.first { $0.candidate.id == id }?.data }) else {
                    throw Unavailable()
                }
                return data
            }
        )
    }
}

@Suite(.timeLimit(.minutes(2))) struct ScreenshotImporterTests {
    static let day = Date(timeIntervalSince1970: 1_800_000_000)

    private func picture(_ shade: Double) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 90, height: 150, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: shade, green: shade, blue: shade, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 90, height: 150))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func run(_ importer: ScreenshotImporter, taken: DateInterval? = nil) async -> ScreenshotImporter.State {
        await importer.start(taken: taken)
        await importer.wait()
        return await importer.state
    }

    @Test func everyListedScreenshotIsImportedWithItsDateAndKeys() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            let (first, second) = (try picture(0.2), try picture(0.8))
            photos.add("one", taken: Self.day, cloudAsset: "cloud-1", data: first)
            photos.add("two", taken: Self.day.addingTimeInterval(60), data: second)
            let importer = await ScreenshotImporter(library: library, reader: photos.reader)
            #expect(await importer.state == .idle)
            #expect(try await importer.count(taken: nil) == 2)

            #expect(await run(importer) == .finished(imported: 2, skipped: 0, failed: 0))
            #expect(await importer.isRunning == false)

            let items = try await library.items().sorted { $0.createdAt > $1.createdAt }
            #expect(items.map(\.createdAt) == [Self.day.addingTimeInterval(60), Self.day])
            #expect(items.map(\.kind) == [.picture, .picture])
            #expect(items.map(\.cloudAsset) == [nil, "cloud-1"])
            #expect(items.map(\.asset) == [ScreenshotImport.key(of: second), ScreenshotImport.key(of: first)])
        }
    }

    @Test func aScreenshotKnownByItsCloudKeyIsSkippedWithoutBeingLoaded() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            photos.add("one", taken: Self.day, cloudAsset: "cloud-1", data: try picture(0.2))
            photos.add("two", taken: Self.day, cloudAsset: "cloud-2", data: try picture(0.8))
            let importer = await ScreenshotImporter(library: library, reader: photos.reader)
            #expect(await run(importer) == .finished(imported: 2, skipped: 0, failed: 0))
            #expect(photos.loaded.sorted() == ["one", "two"])

            photos.add("three", taken: Self.day, cloudAsset: "cloud-3", data: try picture(0.5))
            #expect(try await importer.count(taken: nil) == 1)
            #expect(await run(importer) == .finished(imported: 1, skipped: 2, failed: 0))
            #expect(photos.loaded.sorted() == ["one", "three", "two"])
            #expect(try await library.items().count == 3)
        }
    }

    @Test func aScreenshotKnownOnlyByItsBytesIsLoadedAndSkipped() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            photos.add("here", taken: Self.day, data: try picture(0.2))
            let importer = await ScreenshotImporter(library: library, reader: photos.reader)
            #expect(await run(importer) == .finished(imported: 1, skipped: 0, failed: 0))

            let elsewhere = FakePhotos()
            elsewhere.add("there", taken: Self.day, cloudAsset: "cloud-1", data: try picture(0.2))
            let other = await ScreenshotImporter(library: library, reader: elsewhere.reader)
            #expect(await run(other) == .finished(imported: 0, skipped: 1, failed: 0))
            #expect(elsewhere.loaded == ["there"])
            #expect(try await library.items().count == 1)
        }
    }

    @Test func theSamePictureTwiceInOneRunIsImportedOnce() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            for id in ["one", "two", "three", "four"] {
                photos.add(id, taken: Self.day, data: try picture(0.2))
            }
            let importer = await ScreenshotImporter(library: library, reader: photos.reader)
            #expect(await run(importer) == .finished(imported: 1, skipped: 3, failed: 0))
            #expect(try await library.items().count == 1)
        }
    }

    @Test func oneThatCannotBeReadDoesNotStopTheRest() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            photos.add("gone", taken: Self.day, data: nil)
            photos.add("broken", taken: Self.day, data: Data("not a picture".utf8))
            photos.add("fine", taken: Self.day, data: try picture(0.2))
            let importer = await ScreenshotImporter(library: library, reader: photos.reader, concurrency: 1)
            #expect(await run(importer) == .finished(imported: 1, skipped: 0, failed: 2))

            #expect(await run(importer) == .finished(imported: 0, skipped: 1, failed: 2))
            #expect(try await library.items().count == 1)
        }
    }

    @Test func onlyTheChosenDatesAreImported() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            photos.add("old", taken: Self.day.addingTimeInterval(-86_400 * 30), data: try picture(0.2))
            photos.add("new", taken: Self.day, data: try picture(0.8))
            let importer = await ScreenshotImporter(library: library, reader: photos.reader)
            let week = DateInterval(start: Self.day.addingTimeInterval(-86_400 * 7), end: Self.day)
            #expect(try await importer.count(taken: week) == 1)
            #expect(await run(importer, taken: week) == .finished(imported: 1, skipped: 0, failed: 0))
            #expect(photos.ranges == [week, week])
            #expect(try await library.items().map(\.createdAt) == [Self.day])
        }
    }

    @Test func aLibraryThatCannotBeListedIsReported() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            photos.breakListing()
            let importer = await ScreenshotImporter(library: library, reader: photos.reader)
            await #expect(throws: FakePhotos.Unavailable.self) { try await importer.count(taken: nil) }
            let state = await run(importer)
            guard case .failed = state else {
                Issue.record("expected a failure, got \(state)")
                return
            }
            #expect(await importer.isRunning == false)
        }
    }

    @Test func stoppingLeavesWhatWasNotReachedForLater() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            for (index, id) in ["one", "two", "three", "four", "five"].enumerated() {
                photos.add(id, taken: Self.day, data: try picture(Double(index) / 10))
            }
            photos.stick()
            let importer = await ScreenshotImporter(library: library, reader: photos.reader, concurrency: 2)
            await importer.start(taken: nil)
            #expect(await importer.isRunning)
            await importer.start(taken: nil)
            #expect(try await eventually { photos.loaded.count == 2 })
            await importer.cancel()
            await importer.wait()
            #expect(await importer.state == .finished(imported: 0, skipped: 0, failed: 0))
            #expect(photos.loaded.count == 2)
            #expect(photos.ranges.count == 1)
            #expect(try await library.items().isEmpty)
        }
    }
}
