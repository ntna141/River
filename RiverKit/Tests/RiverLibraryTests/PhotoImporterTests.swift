import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import RiverLibrary

private final class FakePhotos: Sendable {
    struct Unavailable: Error {}

    private let loads = Mutex<[String]>([])
    private let isStuck = Mutex(false)

    var loaded: [String] { loads.withLock { $0 } }

    func stick() { isStuck.withLock { $0 = true } }

    func photo(_ id: String, _ data: Data?) -> PhotoImporter.Photo {
        {
            self.loads.withLock { $0.append(id) }
            if self.isStuck.withLock({ $0 }) { try await Task.sleep(for: .seconds(60)) }
            guard let data else { throw Unavailable() }
            return data
        }
    }
}

@Suite(.timeLimit(.minutes(2))) struct PhotoImporterTests {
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

    private func run(_ importer: PhotoImporter, _ photos: [PhotoImporter.Photo]) async -> PhotoImporter.State {
        await importer.start(photos)
        await importer.wait()
        return await importer.state
    }

    @Test func everyPickedPhotoIsImportedAsAScreenWithItsKey() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            let (first, second) = (try picture(0.2), try picture(0.8))
            let importer = await PhotoImporter(queue: ImportQueue(library: library, links: NoLinks()))
            #expect(await importer.state == .idle)

            let state = await run(importer, [photos.photo("one", first), photos.photo("two", second)])
            #expect(state == .finished(imported: 2, skipped: 0, failed: 0))
            #expect(await importer.isRunning == false)

            let items = try await library.items()
            #expect(items.map(\.kind) == [.picture, .picture])
            #expect(items.allSatisfy { $0.cloudAsset == nil })
            #expect(Set(items.map(\.asset)) == [PhotoImport.key(of: first), PhotoImport.key(of: second)])
        }
    }

    @Test func pickingNothingStartsNothing() async throws {
        try await withLibrary { library, _ in
            let importer = await PhotoImporter(queue: ImportQueue(library: library, links: NoLinks()))
            #expect(await run(importer, []) == .idle)
        }
    }

    @Test func aPhotoAlreadyInTheLibraryIsSkipped() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            let (known, fresh) = (try picture(0.2), try picture(0.8))
            let importer = await PhotoImporter(queue: ImportQueue(library: library, links: NoLinks()))
            #expect(await run(importer, [photos.photo("here", known)]) == .finished(imported: 1, skipped: 0, failed: 0))

            let other = await PhotoImporter(queue: ImportQueue(library: library, links: NoLinks()))
            let again = [photos.photo("there", known), photos.photo("new", fresh)]
            #expect(await run(other, again) == .finished(imported: 1, skipped: 1, failed: 0))
            #expect(try await library.items().count == 2)
        }
    }

    @Test func theSamePictureTwiceInOneRunIsImportedOnce() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            let same = try picture(0.2)
            let importer = await PhotoImporter(queue: ImportQueue(library: library, links: NoLinks()))
            let state = await run(importer, ["one", "two", "three", "four"].map { photos.photo($0, same) })
            #expect(state == .finished(imported: 1, skipped: 3, failed: 0))
            #expect(try await library.items().count == 1)
        }
    }

    @Test func oneThatCannotBeReadDoesNotStopTheRest() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            let picked = [
                photos.photo("gone", nil),
                photos.photo("broken", Data("not a picture".utf8)),
                photos.photo("fine", try picture(0.2)),
            ]
            let importer = await PhotoImporter(queue: ImportQueue(library: library, links: NoLinks()), concurrency: 1)
            #expect(await run(importer, picked) == .finished(imported: 1, skipped: 0, failed: 2))

            #expect(await run(importer, picked) == .finished(imported: 0, skipped: 1, failed: 2))
            #expect(try await library.items().count == 1)
        }
    }

    @Test func stoppingLeavesWhatWasNotReachedForLater() async throws {
        try await withLibrary { library, _ in
            let photos = FakePhotos()
            let picked = try ["one", "two", "three", "four", "five"].enumerated().map { index, id in
                photos.photo(id, try picture(Double(index) / 10))
            }
            photos.stick()
            let importer = await PhotoImporter(queue: ImportQueue(library: library, links: NoLinks()), concurrency: 2)
            await importer.start(picked)
            #expect(await importer.isRunning)
            await importer.start(picked)
            #expect(try await eventually { photos.loaded.count == 2 })
            await importer.cancel()
            await importer.wait()
            #expect(await importer.state == .finished(imported: 0, skipped: 0, failed: 0))
            #expect(photos.loaded.count == 2)
            #expect(try await library.items().isEmpty)
        }
    }

    @Test func photosWaitingWhenTheAppDiesAreImportedNextTime() async throws {
        try await withLibrary { library, directory in
            let photos = FakePhotos()
            let picked = try (0..<4).map { photos.photo("\($0)", try picture(Double($0) / 10)) }
            let stopped = ImportQueue(library: library, links: NoLinks(), processFile: { _, _ in
                try await Task.sleep(for: .seconds(60))
                return false
            })
            let importer = await PhotoImporter(queue: stopped)
            await importer.start(picked, tags: ["trip"])
            #expect(try await eventually { try await stopped.jobs().count == 4 })
            #expect(try await library.items().isEmpty)

            let reopened = try Library(directory: directory)
            #expect(try await ImportQueue(library: reopened, links: NoLinks()).processFiles() == 4)
            let items = try await reopened.items()
            #expect(items.count == 4)
            #expect(items.allSatisfy { $0.tags == ["trip"] })
            await importer.cancel()
        }
    }
}
