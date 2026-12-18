import Foundation
import RiverCore
import Testing
@testable import RiverKit

actor FakeModel {
    private(set) var downloads = 0
    private(set) var sawProgress = false
    private(set) var sawPreparing = false
    private var failures: Int
    private var river: River?

    init(failures: Int = 0) {
        self.failures = failures
    }

    func watch(_ river: River) {
        self.river = river
    }

    func download(marker: URL, progress: ModelSource.Progress) async throws {
        downloads += 1
        if failures > 0 {
            failures -= 1
            throw Oops()
        }
        progress(.downloading(completedBytes: 125, totalBytes: 1000))
        if let river {
            sawProgress = try await eventually { await river.model == .downloading(0.125) }
            progress(.preparing)
            sawPreparing = try await eventually { await river.model == .loading }
        }
        try Data().write(to: marker)
    }
}

@MainActor @Suite(.timeLimit(.minutes(1))) struct CoreTests {
    func withRiver(
        installed: Bool = false, model: FakeModel = FakeModel(), loads: Bool = true,
        _ body: (River, FakeModel) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-core-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let marker = directory.appendingPathComponent("installed")
        if installed {
            try Data().write(to: marker)
        }
        let source = ModelSource(
            isSetUp: { FileManager.default.fileExists(atPath: marker.path) },
            setUp: { try await model.download(marker: marker, progress: $0) },
            load: {
                guard loads else { throw Oops() }
                return fakeEmbedder()
            }
        )
        let river = try River(directory: directory.appendingPathComponent("library"), model: source)
        await model.watch(river)
        try await body(river, model)
    }

    @Test func aMissingModelIsDownloadedWithProgressThenLoaded() async throws {
        try await withRiver { river, model in
            #expect(river.model == .idle)
            await river.prepareModel()
            #expect(river.model == .ready)
            #expect(await model.downloads == 1)
            #expect(await model.sawProgress)
            #expect(await model.sawPreparing)
        }
    }

    @Test func notesWrittenBeforeTheModelWasReadyAreEmbeddedOnceItIs() async throws {
        try await withRiver { river, _ in
            let early = try await river.library.add("receipt from the airport")
            await river.prepareModel()
            let late = try await river.library.add("plant the garden")
            await river.enteredBackground()

            #expect(try await river.library.waiting() == 0)
            #expect(try await river.library.vectors(for: early, model: "fake").count == 1)
            #expect(try await river.library.vectors(for: late, model: "fake").count == 1)
            #expect(try await river.library.search("flight").map(\.id) == [early])
        }
    }

    @Test func anInstalledModelIsNotDownloadedAgain() async throws {
        try await withRiver(installed: true) { river, model in
            await river.prepareModel()
            #expect(river.model == .ready)
            #expect(await model.downloads == 0)
        }
    }

    @Test func aFailedDownloadIsReportedAndCanBeTriedAgain() async throws {
        try await withRiver(model: FakeModel(failures: 1)) { river, model in
            await river.prepareModel()
            guard case .failed = river.model else {
                Issue.record("expected a failure, got \(river.model)")
                return
            }
            let id = try await river.library.add("still usable without the model")
            #expect(try await river.library.search("usable").map(\.id) == [id])

            await river.prepareModel()
            #expect(river.model == .ready)
            #expect(await model.downloads == 2)
        }
    }

    @Test func aModelThatWillNotLoadIsReported() async throws {
        try await withRiver(installed: true, loads: false) { river, _ in
            await river.prepareModel()
            guard case .failed = river.model else {
                Issue.record("expected a failure, got \(river.model)")
                return
            }
        }
    }

    @Test func preparingTwiceAtOnceDownloadsOnce() async throws {
        try await withRiver { river, model in
            async let first: Void = river.prepareModel()
            async let second: Void = river.prepareModel()
            _ = await (first, second)
            await river.prepareModel()
            #expect(river.model == .ready)
            #expect(await model.downloads == 1)
        }
    }

    @Test func syncStaysOffWithoutCloudKitContainer() async throws {
        try await withRiver(installed: true) { river, _ in
            let id = try await river.library.add("Waiting for iCloud")
            #expect(await river.pushChanges() == false)
            #expect(try await river.library.cloudPending().saveRecords == [CloudKey.item(id).recordID])
            #expect(river.sync == .off)
            await river.syncNow()
            #expect(river.sync == .off)
            async let first: Void = river.syncNow()
            async let second: Void = river.syncNow()
            _ = await (first, second)
            #expect(river.sync == .off)
        }
    }

    @Test func tagMatchingRanksExactPrefixWordAndTypos() {
        let tags = ["reading-list", "speech-models", "design", "ai-tools", "dev"]
        #expect(TagNames.matching(tags, for: "") == tags)
        #expect(TagNames.matching(tags, for: "des") == ["design"])
        #expect(TagNames.matching(tags, for: "model") == ["speech-models"])
        #expect(TagNames.matching(tags, for: "models speech") == ["speech-models"])
        #expect(TagNames.matching(tags, for: "desgin") == ["design"])
        #expect(TagNames.matching(tags, for: "speach") == ["speech-models"])
        #expect(TagNames.matching(tags, for: "zzz").isEmpty)
        #expect(TagNames.matching(["design-system", "my-design", "design"], for: "design") == ["design", "design-system", "my-design"])
    }
}
