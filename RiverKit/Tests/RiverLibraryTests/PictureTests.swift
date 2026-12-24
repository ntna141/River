import CoreGraphics
import Foundation
import ImageIO
import RiverUI
import Testing
import UniformTypeIdentifiers
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct PictureTests {
    func picture(width: Int, height: Int, in directory: URL) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0, green: 0.5, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    func seeing(_ seen: Embedded, words: Embedded = Embedded()) -> TextEmbedder {
        let fake = fakeEmbedder(recording: words)
        return TextEmbedder(
            model: "fake", maxTokens: 500, minimumScore: 0.25,
            countTokens: fake.countTokens, embedDocuments: fake.embedDocuments, embedQuery: fake.embedQuery,
            embedPictures: { images in
                await seen.add(images.map { "\($0.width)x\($0.height)" })
                return images.map { _ in .success(meaning("garden")) }
            }
        )
    }

    func screenshot(_ library: Library, _ contents: URL, text: String = "ideas for the airport") async throws -> (item: Item.ID, file: FileID) {
        try await library.add(
            .unembedded(text), kind: .picture, title: "Spring", attaching: Attachment(name: "Window.png", type: "public.png", contents: contents)
        )
    }

    @Test(arguments: [Item.Kind.link, .picture, .note, .doc, nil])
    func primaryImageMatchesTheLibraryPreview(_ kind: Item.Kind?) async throws {
        try await withLibrary { library, directory in
            let item = try await library.add("Story\n\n![](image-1.png)", kind: kind)
            for (name, type, expected) in [
                ("preview.pdf", "com.adobe.pdf", nil),
                ("image-1.png", "public.png", "image-1.png"),
                ("Screenshot.png", "public.png", "Screenshot.png"),
                ("preview.png", "public.png", kind == .link ? "preview.png" : "Screenshot.png"),
            ] {
                try await library.addFile(
                    to: item, name: name, type: type, contents: try picture(width: 30, height: 20, in: directory)
                )
                let files = try await library.files(of: item)
                let shown = await LibraryModel.pictures(of: [item], in: library)[item]
                let stored = try await library.read { try Files.picture($0, of: item)?.file }
                #expect(files.primaryImage(for: kind)?.name == expected)
                #expect(shown?.file == files.primaryImage(for: kind)?.id)
                #expect(stored == shown?.file)
            }
        }
    }

    @Test func primaryImageCanShowAPreviewBeforeTheFullImageArrives() async throws {
        try await withLibrary { library, directory in
            let image = try picture(width: 30, height: 20, in: directory)
            let preview = try Data(contentsOf: image)
            let added = try await library.add("Story", kind: .link, attaching: [
                Attachment(name: "image-1.png", type: "public.png", contents: image),
                Attachment(name: "preview.png", type: "public.png", preview: preview),
            ])
            let shown = await LibraryModel.pictures(of: [added.item], in: library)[added.item]
            let stored = try await library.read { try Files.picture($0, of: added.item)?.file }
            #expect(shown?.file == added.files[1])
            #expect(try await library.primaryImages(of: [added.item])[added.item]?.preview == preview)
            #expect(stored == added.files[0])
        }
    }

    @Test func linkPreviewOCRAndEmbeddingShareOneImageAndOverlap() async throws {
        try await withLibrary { library, directory in
            let url = try picture(width: 600, height: 400, in: directory)
            _ = try await library.add("Link", kind: .link, attaching: Attachment(name: "preview.png", type: "public.png", contents: url))
            let embedded = Embedded(), recognized = Embedded()
            let (gate, release) = AsyncStream.makeStream(of: Void.self)
            let fake = fakeEmbedder()
            let embedder = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.25,
                countTokens: fake.countTokens, embedDocuments: fake.embedDocuments, embedQuery: fake.embedQuery,
                embedPictures: { images in
                    await embedded.add(images.map { String(describing: ObjectIdentifier($0)) })
                    for await _ in gate {}
                    return images.map { _ in .success(meaning("garden")) }
                }
            )
            let worker = Indexer(library: library, embedder: embedder, quiet: .zero) { image in
                await recognized.add([String(describing: ObjectIdentifier(image))])
                for await _ in gate {}
                return "Lantern"
            }
            let pass = Task { await worker.flush() }
            let overlapped = try await eventually {
                let images = await embedded.all
                return await recognized.all.count == 1 && images.count == 1
            }
            release.finish()
            await pass.value
            #expect(overlapped)
            let images = await embedded.all
            #expect(images.count == 1)
            #expect(await recognized.all == images)
        }
    }

    @Test func aScreenshotsPictureIsEmbeddedOnceAndFoundByMeaning() async throws {
        try await withLibrary { library, directory in
            let seen = Embedded()
            let words = Embedded()
            await library.startEmbedding(with: seeing(seen, words: words), quiet: .seconds(3600))
            let added = try await screenshot(library, try picture(width: 400, height: 200, in: directory))
            try await library.addFile(
                to: added.item, name: "image-1.png", type: "public.png", contents: try picture(width: 90, height: 90, in: directory)
            )
            await library.flushEmbedding()

            #expect(await seen.all == ["400x200"])
            #expect(await words.all.isEmpty)
            #expect(try await library.waiting(pictures: true) == 0)
            let chunks = try await library.chunks(of: added.item, model: "fake")
            #expect(chunks.map(\.filePage) == [FilePage(file: added.file, page: 0)])
            #expect(chunks.map(\.start) == [0])
            #expect(chunks.map(\.end) == [0])
            #expect(close(Vectors.unpack(try #require(chunks.first).vector), Vectors.normalised(meaning("garden"))!))

            let hits = try await library.searchMeaning("flower")
            #expect(hits.map(\.id) == [added.item])
            #expect(hits.first?.snippet == "")
            #expect(try await library.search("flower").map(\.id) == [added.item])

            try await library.setText("# Summer", of: added.item)
            await library.flushEmbedding()
            #expect(await seen.all == ["400x200"])
            #expect(try await library.chunks(of: added.item, model: "fake") == chunks)
        }
    }

    @Test func croppingAScreenshotEmbedsItsPictureAgain() async throws {
        try await withLibrary { library, directory in
            let seen = Embedded()
            await library.startEmbedding(with: seeing(seen), quiet: .seconds(3600))
            let added = try await screenshot(library, try picture(width: 400, height: 200, in: directory))
            await library.flushEmbedding()
            let whole = try await library.chunks(of: added.item, model: "fake")

            try await library.setCrop(Crop(x: 0, y: 0, width: 0.5, height: 1), of: added.file)
            await library.flushEmbedding()
            #expect(await seen.all == ["400x200", "200x200"])
            let cropped = try await library.chunks(of: added.item, model: "fake")
            #expect(cropped.count == 1)
            #expect(cropped.first?.fingerprint != whole.first?.fingerprint)

            try await library.setCrop(Crop(x: 0, y: 0, width: 0.5, height: 1), of: added.file)
            await library.flushEmbedding()
            #expect(await seen.all.count == 2)
        }
    }

    @Test func enablingPicturesAddsMissingVectorsWithoutRepeatingTextOrImages() async throws {
        try await withLibrary { library, directory in
            let url = try picture(width: 400, height: 200, in: directory)
            let added = try await library.add(
                .unembedded("Garden article"), kind: .link, title: "Flowers",
                attaching: Attachment(name: "preview.png", type: "public.png", contents: url)
            )
            await library.startEmbedding(with: fakeEmbedder())
            await library.flushEmbedding()
            let text = try await library.chunks(of: added.item, model: "fake")
            #expect(!text.isEmpty)
            #expect(text.filter(\.isPicture).isEmpty)

            let images = Embedded(), words = Embedded()
            await library.startEmbedding(with: seeing(images, words: words))
            await library.flushEmbedding()
            let all = try await library.chunks(of: added.item, model: "fake")
            #expect(all.filter { !$0.isPicture } == text)
            #expect(all.filter(\.isPicture).map(\.filePage?.file) == [added.file])
            #expect(await words.all.isEmpty)
            #expect(await images.all == ["400x200"])

            let reopened = try Library(directory: directory)
            await reopened.startEmbedding(with: seeing(images, words: words))
            await reopened.flushEmbedding()
            #expect(await images.all == ["400x200"])
            #expect(await words.all.isEmpty)
        }
    }

    @Test func changingThePrimaryImageUpdatesItsVector() async throws {
        try await withLibrary { library, directory in
            let images = Embedded()
            await library.startEmbedding(with: seeing(images), quiet: .seconds(3600))
            let id = try await library.add("Story", kind: .link)
            await library.flushEmbedding()
            let first = try await library.addFile(
                to: id, name: "image-1.png", type: "public.png", contents: try picture(width: 200, height: 100, in: directory)
            )
            await library.flushEmbedding()
            let cover = try await library.addFile(
                to: id, name: "preview.png", type: "public.png", contents: try picture(width: 300, height: 200, in: directory)
            )
            await library.flushEmbedding()
            #expect(try await library.chunks(of: id, model: "fake").filter(\.isPicture).first?.filePage?.file == cover)
            try await library.removeFile(cover)
            await library.flushEmbedding()
            #expect(try await library.chunks(of: id, model: "fake").filter(\.isPicture).first?.filePage?.file == first)
            #expect(await images.all == ["200x100", "300x200", "200x100"])
        }
    }

    @Test func screenshotsWaitUntilPicturesCanBeEmbeddedWithoutHoldingUpNotes() async throws {
        try await withLibrary { library, directory in
            let words = Embedded()
            await library.startEmbedding(with: fakeEmbedder(recording: words), quiet: .seconds(3600))
            let added = try await screenshot(library, try picture(width: 400, height: 200, in: directory))
            let note = try await library.add("receipt from the airport")
            await library.flushEmbedding()

            #expect(await words.all == ["receipt from the airport"])
            #expect(try await library.waiting() == 0)
            #expect(try await library.waiting(pictures: true) == 1)
            #expect(try await library.chunks(of: added.item, model: "fake").isEmpty)
            #expect(try await library.searchMeaning("flower").isEmpty)

            let seen = Embedded()
            await library.startEmbedding(with: seeing(seen), quiet: .seconds(3600))
            await library.flushEmbedding()
            #expect(await seen.all == ["400x200"])
            #expect(try await library.waiting(pictures: true) == 0)
            #expect(try await library.searchMeaning("flower").map(\.id) == [added.item])
            #expect(try await library.searchMeaning("plane invoice").map(\.id) == [note])
        }
    }

    @Test func aPictureThatCannotBeReadLeavesNoVector() async throws {
        try await withLibrary { library, directory in
            let seen = Embedded()
            await library.startEmbedding(with: seeing(seen), quiet: .seconds(3600))
            let added = try await screenshot(library, try source(in: directory, "pixels"))
            await library.flushEmbedding()

            #expect(await seen.all.isEmpty)
            #expect(try await library.waiting(pictures: true) == 0)
            #expect(try await library.chunks(of: added.item, model: "fake").isEmpty)
            #expect(try await library.search("airport").map(\.id) == [added.item])
        }
    }

    @Test func aFailedPictureBatchLeavesTheScreenshotWaiting() async throws {
        try await withLibrary { library, directory in
            let fake = fakeEmbedder()
            let failing = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.25,
                countTokens: fake.countTokens, embedDocuments: fake.embedDocuments, embedQuery: fake.embedQuery,
                embedPictures: { _ in throw Oops() }
            )
            await library.startEmbedding(with: failing, quiet: .seconds(3600))
            _ = try await screenshot(library, try picture(width: 400, height: 200, in: directory))
            await library.flushEmbedding()
            #expect(try await library.waiting(pictures: true) == 1)
        }
    }

    @Test func pictureMatchesHaveALowerFloorAndTheSameReachFromTheBest() {
        let fake = fakeEmbedder()
        let embedder = TextEmbedder(
            model: "fake", maxTokens: 500, minimumScore: 0.7, margin: 0.05, minimumPictureScore: 0.6,
            countTokens: fake.countTokens, embedDocuments: fake.embedDocuments, embedQuery: fake.embedQuery
        )
        func match(_ score: Float, picture: Bool) -> VectorMatch {
            VectorMatch(
                item: Item.ID(), position: 0, filePage: picture ? FilePage(file: FileID(), page: 0) : nil, start: 0, end: picture ? 0 : 9,
                score: score
            )
        }
        let matches = [
            match(0.8, picture: false), match(0.76, picture: false), match(0.72, picture: false), match(0.65, picture: true),
            match(0.61, picture: true), match(0.59, picture: true),
        ]
        #expect(embedder.relevant(matches).map(\.score) == [0.8, 0.76])
        #expect(embedder.relevant(Array(matches.dropFirst(2))).map(\.score) == [0.72])
        #expect(embedder.relevant([match(0.66, picture: false), match(0.65, picture: true), match(0.61, picture: true)]).map(\.score) == [0.65, 0.61])
        #expect(embedder.relevant([match(0.66, picture: false), match(0.59, picture: true)]).isEmpty)
        #expect(embedder.relevant([match(0.9, picture: true), match(0.86, picture: true), match(0.7, picture: true)]).map(\.score) == [0.9, 0.86])
    }
}
