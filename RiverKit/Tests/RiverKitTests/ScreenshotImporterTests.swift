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

    struct Check: Equatable {
        var mark: Int?
        var since: Date
    }

    struct Unavailable: Error {}

    private let photos = Mutex<[Photo]>([])
    private let loads = Mutex<[String]>([])
    private let asked = Mutex<[DateInterval?]>([])
    private let checks = Mutex<[Check]>([])
    private let isBroken = Mutex(false)
    private let isStuck = Mutex(false)

    var loaded: [String] { loads.withLock { $0 } }
    var ranges: [DateInterval?] { asked.withLock { $0 } }
    var checked: [Check] { checks.withLock { $0 } }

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
            changes: { mark, since in
                let seen = mark.flatMap { Int(String(decoding: $0, as: UTF8.self)) }
                self.checks.withLock { $0.append(Check(mark: seen, since: since)) }
                if self.isBroken.withLock({ $0 }) { throw Unavailable() }
                let all = self.photos.withLock { $0.map(\.candidate) }
                return ScreenshotChanges(
                    candidates: seen.map { Array(all.dropFirst($0)) } ?? all.filter { $0.taken >= since },
                    mark: Data(String(all.count).utf8)
                )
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

private final class Kept: Sendable {
    let watch = Mutex<ScreenshotWatch?>(nil)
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

    private func withStore(_ body: (ScreenshotWatchStore) async throws -> Void) async throws {
        let kept = Kept()
        try await body(ScreenshotWatchStore(
            load: { kept.watch.withLock { $0 } }, save: { watch in kept.watch.withLock { $0 = watch } }
        ))
    }

    private func catchUp(_ importer: ScreenshotImporter) async -> ScreenshotImporter.State {
        await importer.catchUp()
        await importer.wait()
        return await importer.state
    }

    @Test func nothingIsImportedOnItsOwnUntilItIsTurnedOn() async throws {
        try await withLibrary { library, _ in
            try await withStore { store in
                let photos = FakePhotos()
                photos.add("one", taken: .now.addingTimeInterval(60), data: try picture(0.2))
                let importer = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                #expect(await importer.isAutomatic == false)
                #expect(await catchUp(importer) == .idle)
                #expect(photos.checked.isEmpty)
                #expect(try await library.items().isEmpty)
            }
        }
    }

    @Test func screenshotsTakenAfterItIsTurnedOnAreImportedAndThenOnlyWhatIsNew() async throws {
        try await withLibrary { library, _ in
            try await withStore { store in
                let photos = FakePhotos()
                photos.add("before", taken: .now.addingTimeInterval(-3600), data: try picture(0.1))
                let importer = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                let turnedOn = Date.now
                await MainActor.run { importer.isAutomatic = true }
                photos.add("after", taken: .now.addingTimeInterval(60), cloudAsset: "cloud-1", data: try picture(0.2))

                #expect(await catchUp(importer) == .finished(imported: 1, skipped: 0, failed: 0))
                #expect(photos.checked.map(\.mark) == [nil])
                #expect(photos.checked[0].since >= turnedOn && photos.checked[0].since <= .now)
                #expect(try await library.items().map(\.cloudAsset) == ["cloud-1"])

                photos.add("late", taken: .now.addingTimeInterval(-7200), data: try picture(0.3))
                #expect(await catchUp(importer) == .finished(imported: 1, skipped: 0, failed: 0))
                #expect(photos.checked.map(\.mark) == [nil, 2])
                #expect(photos.checked[1].since > photos.checked[0].since)
                #expect(photos.loaded == ["after", "late"])
                #expect(try await library.items().count == 2)

                #expect(await catchUp(importer) == .finished(imported: 1, skipped: 0, failed: 0))
                #expect(photos.checked.map(\.mark) == [nil, 2, 3])
                #expect(photos.loaded == ["after", "late"])
            }
        }
    }

    @Test func aCheckThatFindsNothingNewLeavesTheStateAlone() async throws {
        try await withLibrary { library, _ in
            try await withStore { store in
                let photos = FakePhotos()
                photos.add("known", taken: .now.addingTimeInterval(60), cloudAsset: "cloud-1", data: try picture(0.2))
                let importer = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                #expect(await run(importer) == .finished(imported: 1, skipped: 0, failed: 0))
                await MainActor.run { importer.isAutomatic = true }

                #expect(await catchUp(importer) == .finished(imported: 1, skipped: 0, failed: 0))
                #expect(await importer.isRunning == false)
                #expect(photos.checked.map(\.mark) == [nil])
                #expect(await catchUp(importer) == .finished(imported: 1, skipped: 0, failed: 0))
                #expect(photos.checked.map(\.mark) == [nil, 1])
                #expect(photos.loaded == ["known"])
            }
        }
    }

    @Test func aCheckThatLosesAScreenshotAsksForItAgain() async throws {
        try await withLibrary { library, _ in
            try await withStore { store in
                let photos = FakePhotos()
                let importer = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                await MainActor.run { importer.isAutomatic = true }
                photos.add("gone", taken: .now.addingTimeInterval(60), data: nil)
                photos.add("fine", taken: .now.addingTimeInterval(60), data: try picture(0.2))

                #expect(await catchUp(importer) == .finished(imported: 1, skipped: 0, failed: 1))
                #expect(await catchUp(importer) == .finished(imported: 0, skipped: 1, failed: 1))
                #expect(photos.checked.map(\.mark) == [nil, nil])
                #expect(photos.checked[1].since == photos.checked[0].since)
                #expect(photos.loaded.filter { $0 == "gone" }.count == 2)
            }
        }
    }

    @Test func aLibraryThatCannotBeCheckedLeavesTheStateAlone() async throws {
        try await withLibrary { library, _ in
            try await withStore { store in
                let photos = FakePhotos()
                photos.breakListing()
                let importer = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                await MainActor.run { importer.isAutomatic = true }
                #expect(await catchUp(importer) == .idle)
                #expect(await catchUp(importer) == .idle)
                #expect(await importer.isRunning == false)
                #expect(photos.checked.map(\.mark) == [nil, nil])
            }
        }
    }

    @Test func turningItOffForgetsWhereItWas() async throws {
        try await withLibrary { library, _ in
            try await withStore { store in
                let photos = FakePhotos()
                let importer = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                await MainActor.run { importer.isAutomatic = true }
                #expect(await catchUp(importer) == .idle)
                #expect(await catchUp(importer) == .idle)
                #expect(photos.checked.map(\.mark) == [nil, 0])

                await MainActor.run { importer.isAutomatic = false }
                photos.add("while off", taken: .now.addingTimeInterval(-60), data: try picture(0.2))
                #expect(await catchUp(importer) == .idle)
                #expect(photos.checked.count == 2)

                await MainActor.run { importer.isAutomatic = true }
                #expect(await catchUp(importer) == .idle)
                #expect(photos.checked.map(\.mark) == [nil, 0, nil])
                #expect(photos.checked[2].since > photos.checked[1].since)
                #expect(try await library.items().isEmpty)
            }
        }
    }

    @Test func theChoiceAndThePlaceSurviveARestart() async throws {
        try await withLibrary { library, _ in
            try await withStore { store in
                let photos = FakePhotos()
                let first = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                await MainActor.run { first.isAutomatic = true }
                #expect(await catchUp(first) == .idle)

                photos.add("later", taken: .now.addingTimeInterval(-7200), data: try picture(0.2))
                let second = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                #expect(await second.isAutomatic)
                #expect(await catchUp(second) == .finished(imported: 1, skipped: 0, failed: 0))
                #expect(photos.checked.map(\.mark) == [nil, 0])
            }
        }
    }

    @Test func aCheckAskedForDuringAnImportRunsAfterIt() async throws {
        try await withLibrary { library, _ in
            try await withStore { store in
                let photos = FakePhotos()
                photos.add("old", taken: .now.addingTimeInterval(-3600), data: try picture(0.2))
                photos.stick()
                let importer = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                await MainActor.run { importer.isAutomatic = true }
                await importer.start(taken: nil)
                #expect(try await eventually { photos.loaded.count == 1 })
                await importer.catchUp()
                await importer.catchUp()
                #expect(photos.checked.isEmpty)
                await importer.cancel()
                await importer.wait()
                #expect(photos.checked.map(\.mark) == [nil])
                #expect(await importer.state == .finished(imported: 0, skipped: 0, failed: 0))
            }
        }
    }

    @Test func aCheckThatIsStoppedAsksAgainFromTheSamePlace() async throws {
        try await withLibrary { library, _ in
            try await withStore { store in
                let photos = FakePhotos()
                photos.stick()
                let importer = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                await MainActor.run { importer.isAutomatic = true }
                photos.add("new", taken: .now.addingTimeInterval(60), data: try picture(0.2))
                for _ in 0..<2 {
                    let loaded = photos.loaded.count
                    await importer.catchUp()
                    #expect(try await eventually { photos.loaded.count == loaded + 1 })
                    await importer.cancel()
                    await importer.wait()
                    #expect(await importer.state == .idle)
                }
                #expect(photos.checked.map(\.mark) == [nil, nil])
                #expect(try await library.items().isEmpty)
            }
        }
    }

    @Test func catchingUpNowReturnsOnceEverythingIsStored() async throws {
        try await withLibrary { library, _ in
            try await withStore { store in
                let photos = FakePhotos()
                let importer = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                await importer.catchUpNow()
                #expect(photos.checked.isEmpty)

                await MainActor.run { importer.isAutomatic = true }
                photos.add("new", taken: .now.addingTimeInterval(60), data: try picture(0.2))
                await importer.catchUpNow()
                #expect(await importer.state == .finished(imported: 1, skipped: 0, failed: 0))
                #expect(try await library.items().count == 1)
                await importer.catchUpNow()
                #expect(photos.checked.map(\.mark) == [nil, 1])
            }
        }
    }

    @Test func catchingUpNowStopsWhenItsCallerRunsOutOfTime() async throws {
        try await withLibrary { library, _ in
            try await withStore { store in
                let photos = FakePhotos()
                photos.stick()
                let importer = await ScreenshotImporter(library: library, reader: photos.reader, store: store)
                await MainActor.run { importer.isAutomatic = true }
                photos.add("new", taken: .now.addingTimeInterval(60), data: try picture(0.2))

                let wake = Task { await importer.catchUpNow() }
                #expect(try await eventually { photos.loaded.count == 1 })
                wake.cancel()
                await wake.value
                #expect(await importer.isRunning == false)
                #expect(await importer.state == .idle)
                #expect(try await library.items().isEmpty)

                let again = Task { await importer.catchUpNow() }
                #expect(try await eventually { photos.checked.count == 2 })
                again.cancel()
                await again.value
                #expect(photos.checked.map(\.mark) == [nil, nil])
            }
        }
    }

    @Test func thePlaceIsKeptInDefaults() {
        let store = ScreenshotWatchStore.standard
        let before = store.load()
        defer { store.save(before) }
        let watch = ScreenshotWatch(mark: Data("mark".utf8), since: Self.day)
        store.save(watch)
        #expect(store.load() == watch)
        store.save(ScreenshotWatch(mark: nil, since: Self.day))
        #expect(store.load() == ScreenshotWatch(mark: nil, since: Self.day))
        store.save(nil)
        #expect(store.load() == nil)
    }
}
