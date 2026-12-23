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

    func download(marker: URL, progress: ModelSource.Progress, pictures: Bool = false) async throws {
        downloads += 1
        if failures > 0 {
            failures -= 1
            throw Oops()
        }
        progress(.downloading(completedBytes: 125, totalBytes: 1000))
        if let river {
            sawProgress = try await eventually {
                await (pictures ? river.pictureModel : river.model) == .downloading(0.125)
            }
            progress(.preparing)
            sawPreparing = try await eventually {
                await (pictures ? river.pictureModel : river.model) == .loading
            }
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

    @Test func pictureSetupCanRetryWithoutInterruptingTextSearch() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let marker = folder.appending(path: "pictures")
        let pictures = FakeModel(failures: 1)
        let source = ModelSource(
            isSetUp: { true },
            setUp: { _ in throw Oops() },
            load: {
                FileManager.default.fileExists(atPath: marker.path) ? PictureTests().seeing(Embedded()) : fakeEmbedder()
            },
            isSetUpForPictures: { FileManager.default.fileExists(atPath: marker.path) },
            setUpPictures: { try await pictures.download(marker: marker, progress: $0, pictures: true) }
        )
        let river = try River(directory: folder.appending(path: "library"), model: source)
        await pictures.watch(river)
        await river.prepareModel()
        #expect(try await eventually { @Sendable in
            if case .failed = await river.pictureModel { return true }
            return false
        })
        #expect(river.model == .ready)
        let note = try await river.library.add("receipt from the airport")
        await river.library.flushEmbedding()
        #expect(try await river.library.searchMeaning("flight").map(\.id) == [note])

        river.preparePictureModel()
        river.preparePictureModel()
        #expect(try await eventually { @Sendable in await river.pictureModel == .ready })
        #expect(await pictures.sawProgress)
        #expect(await pictures.sawPreparing)
        #expect(await pictures.downloads == 2)
        #expect(await river.library.embedsPictures)
        #expect(river.model == .ready)
        #expect(try await river.library.searchMeaning("flight").map(\.id) == [note])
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

    @Test func textOnlyLinkCardsFollowSavedTextAndKeepNotesSeparate() async throws {
        try await withRiver { river, _ in
            let library = river.library
            let source = Item.Source.link(URL(string: "https://example.org/story")!)
            let link = try await library.add(
                "# Report\n\nMy notes", source: source, kind: .link,
                attaching: Attachment(name: "page.md", type: "net.daringfireball.markdown", text: "# Report\n\nA **short** post")
            )
            let empty = try await library.add("# Another", source: source, kind: .link)
            let model = LibraryModel(library: library)
            let watch = Task { await model.watch(.init()) }
            defer { watch.cancel() }
            try #require(await eventually { @Sendable in await model.isLoaded })
            let entry = try #require(model.entries.first { $0.id == link.item })
            #expect(entry.excerpt == "A short post")
            #expect(!entry.isSnippet)
            #expect(model.entries.first { $0.id == empty }?.excerpt == "example.org")
            let capture = await PreparedCapture.prepare(entry: entry, scale: 1, library: library)
            #expect(capture.linkPreview.map { String($0.characters) } == "A short post")
            #expect(capture.initial?.text == "# Report\n\nMy notes")
            let item = try await library.item(link.item)
            let hit = LibraryEntry(item: item, snippet: "Search match", picture: nil, captured: "Page body")
            #expect(hit.excerpt == "Search match" && hit.isSnippet)
            let image = LibraryEntry.Picture(file: link.file, aspect: 1)
            #expect(LibraryEntry(item: item, snippet: "", picture: image, captured: "Page body").excerpt == "My notes")
            try await library.setText("# Report\n\nNew body", of: link.file)
            #expect(try await eventually { @Sendable in await model.entries.first { $0.id == link.item }?.excerpt == "New body" })
            try await library.setText("# Report", of: link.file)
            #expect(try await eventually { @Sendable in await model.entries.first { $0.id == link.item }?.excerpt == "My notes" })
        }
    }

    @Test func cardShowsItsPictureWhenTheFileSyncsAfterTheItem() async throws {
        let cloud = FakeCloud()
        let sender = try await Device(cloud)
        let receiver = try await Device(cloud)
        let url = try PictureTests().picture(width: 400, height: 200, in: sender.directory)
        let added = try await sender.library.add(
            .unembedded("A garden in summer"), kind: .link, title: "Flowers",
            attaching: Attachment(name: "preview.png", type: "public.png", contents: url)
        )
        try await settle([sender])
        let item = try #require(cloud.records.first { $0.recordID == CloudKey.item(added.item).recordID })
        let file = try #require(cloud.records.first { $0.recordID == CloudKey.file(added.file).recordID })

        let model = LibraryModel(library: receiver.library)
        let watch = Task { await model.watch(.init()) }
        defer { watch.cancel() }
        try await receiver.library.cloudReceived(modified: [item], deleted: [])
        try #require(await eventually { @Sendable in await model.entries.first?.id == added.item })
        #expect(model.entries.first?.picture == nil)

        try await receiver.library.cloudReceived(modified: [file], deleted: [])
        #expect(try await eventually { @Sendable in
            await model.entries.first?.picture == LibraryEntry.Picture(file: added.file, aspect: 2)
        })
    }

    @Test func clearingTheImageCacheKeepsLoadsThatAreRunning() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try PictureTests().picture(width: 40, height: 20, in: directory)
        let started = Moments()
        let load = Task {
            await ImageCache.load(file: FileID(), maxSide: 40) { _, maxSide in
                await started.mark()
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return nil }
                return Thumbnails.render(url, crop: nil, maxSide: maxSide)
            }
        }
        try #require(await eventually { @Sendable in await !started.all.isEmpty })
        ImageCache.clear()
        #expect(await load.value != nil)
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

    @Test func loadMoreAppendsPagesWithoutRestartingWatch() async throws {
        try await withRiver(installed: true) { river, _ in
            let library = river.library
            let start = Date().addingTimeInterval(-1000)
            for index in 0..<(LibraryModel.Request.page + 15) {
                try await library.add("Item \(index)", at: start.addingTimeInterval(Double(index)))
            }
            let model = LibraryModel(library: library)
            let watch = Task { await model.watch(model.request) }
            defer { watch.cancel() }
            try #require(await eventually { @Sendable in await model.entries.count == LibraryModel.Request.page })
            let initialRequest = model.request
            model.loadMore()
            try #require(await eventually { @Sendable in await model.entries.count == LibraryModel.Request.page + 15 })
            #expect(model.request == initialRequest)
            #expect(Set(model.entries.map(\.id)).count == LibraryModel.Request.page + 15)
        }
    }
}
