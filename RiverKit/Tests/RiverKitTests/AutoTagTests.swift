import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import RiverKit

@Suite(.timeLimit(.minutes(2))) struct AutoTagTests {
    func picture(width: Int, height: Int, in directory: URL) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    func tagEmbedder(pictureMeaning: String? = nil) -> TextEmbedder {
        let fake = fakeEmbedder()
        let embedPictures: (@Sendable ([CGImage]) async throws -> [Result<[Float], any Error>])?
        if let word = pictureMeaning {
            embedPictures = { images in images.map { _ in .success(meaning(word)) } }
        } else {
            embedPictures = nil
        }
        return TextEmbedder(
            model: "fake", maxTokens: 500, minimumScore: 0.5, autoTagScore: 0.65, autoTagPictureScore: 0.65, autoTagSpread: 0,
            countTokens: fake.countTokens, embedDocuments: fake.embedDocuments, embedQuery: fake.embedQuery,
            embedPictures: embedPictures
        )
    }

    @Test func autoTagExistingMatchesRelevantItemsAndSupportsUndo() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: tagEmbedder(), quiet: .seconds(3600))
            let flight = try await library.add("boarding pass for the airport flight tomorrow")
            let recipe = try await library.add("slow roast dinner recipe for sunday")
            let manual = try await library.add("packing list for weekend")
            await library.flushEmbedding()
            try await library.tag(manual, "travel")

            let change = try await library.autoTagExisting("travel")
            #expect(change.added == [flight])
            #expect(change.removed.isEmpty)
            #expect(try await library.item(flight).tags == ["travel"])
            #expect(try await library.item(recipe).tags.isEmpty)
            #expect(try await library.item(manual).tags == ["travel"])

            let infos = try await library.tagInfos()
            #expect(infos == [TagInfo(name: "travel", autoCount: 1)])

            try await library.undoAutoTag(change, for: "travel")
            #expect(try await library.item(flight).tags.isEmpty)
            #expect(try await library.item(manual).tags == ["travel"])

            let rerun = try await library.autoTagExisting("travel")
            #expect(rerun.added == [flight])
        }
    }

    @Test func autoTagNewItemsIsAddOnlyAndDoesNotReevaluateEdits() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: tagEmbedder(), quiet: .seconds(3600))
            try await library.createTag("travel")
            try await library.createTag("recipe")

            let trip = try await library.add("flight departure from the airport terminal")
            let blank = try await library.add("")
            await library.flushEmbedding()

            #expect(try await library.item(trip).tags == ["travel"])
            #expect(try await library.item(blank).tags.isEmpty)

            try await library.setText("dinner recipe with garlic and herbs", of: trip)
            try await library.setText("simple pasta recipe to cook tonight", of: blank)
            await library.flushEmbedding()

            #expect(try await library.item(trip).tags == ["travel"])
            #expect(try await library.item(blank).tags == ["recipe"])
        }
    }

    @Test func removingAutoTagsKeepsManualAndRejectingBlocksRetagging() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: tagEmbedder(), quiet: .seconds(3600))
            let autoOne = try await library.add("airport flight ticket confirmation")
            let autoTwo = try await library.add("plane boarding gate information")
            let manual = try await library.add("suitcase checklist for vacation")
            await library.flushEmbedding()
            try await library.tag(manual, "travel")

            _ = try await library.autoTagExisting("travel")
            #expect(Set(try await library.items(tagged: "travel").map(\.id)) == [autoOne, autoTwo, manual])

            try await library.untag(autoOne, "travel")
            #expect(try await library.item(autoOne).tags.isEmpty)
            #expect(try await library.autoTagExisting("travel").added.isEmpty)

            let removed = try await library.removeAutoTags(from: "travel")
            #expect(removed == [autoTwo])
            #expect(try await library.items(tagged: "travel").map(\.id) == [manual])

            try await library.undoAutoTag(AutoTagChange(removed: removed), for: "travel")
            #expect(Set(try await library.items(tagged: "travel").map(\.id)) == [autoTwo, manual])
        }
    }

    @Test func renameKeepsTagsAndRefreshReplacesAutoAndClearsRejections() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: tagEmbedder(), quiet: .seconds(3600))
            let flight = try await library.add("airport flight ticket confirmation")
            let garden = try await library.add("flower seeds and garden soil notes")
            let manual = try await library.add("general bookmark item")
            await library.flushEmbedding()
            try await library.tag(manual, "travel")

            _ = try await library.autoTagExisting("travel")
            #expect(Set(try await library.items(tagged: "travel").map(\.id)) == [flight, manual])

            let outcome = try await library.renameTag("travel", to: "garden")
            #expect(outcome == .renamed(name: "garden", autoCount: 1))
            #expect(Set(try await library.items(tagged: "garden").map(\.id)) == [flight, manual])

            let refreshed = try await library.autoTagExisting("garden", refresh: true)
            #expect(refreshed.removed == [flight])
            #expect(refreshed.added == [garden])
            #expect(Set(try await library.items(tagged: "garden").map(\.id)) == [garden, manual])

            try await library.undoAutoTag(refreshed, for: "garden")
            #expect(Set(try await library.items(tagged: "garden").map(\.id)) == [flight, manual])
        }
    }

    @Test func longDocumentIgnoresStrayChunkUnlessViewportMatches() async throws {
        try await withLibrary { library, directory in
            let fake = fakeEmbedder()
            let embedder = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.5, autoTagScore: 0.65, autoTagPictureScore: 0.65, autoTagSpread: 0,
                countTokens: fake.countTokens, embedDocuments: fake.embedDocuments, embedQuery: fake.embedQuery,
                embedPictures: { images in images.map { _ in .success(meaning("garden")) } }
            )
            await library.startEmbedding(with: embedder, quiet: .seconds(3600))

            let plainDoc = try await library.add("general notes about committee work", kind: .doc)
            try await library.setVectors(
                [meaning("receipt"), meaning("receipt"), meaning("receipt"), meaning("flower")],
                model: "fake", for: plainDoc
            )

            let picURL = try picture(width: 300, height: 200, in: directory)
            let caughtDoc = try await library.add(
                .unembedded("receipt bill invoice payment summary"), kind: .doc, title: "Long page",
                attaching: Attachment(name: "Page.png", type: "public.png", contents: picURL)
            )
            await library.flushEmbedding()

            let caughtChunks = try await library.chunks(of: caughtDoc.item, model: "fake")
            #expect(caughtChunks.contains { $0.isPicture })
            #expect(caughtChunks.contains { !$0.isPicture })

            try await library.createTag("garden")
            let change = try await library.autoTagExisting("garden")
            #expect(!change.added.contains(plainDoc))
            #expect(change.added.contains(caughtDoc.item))
        }
    }

    @Test func autoTagLinkPrioritiesSyncAcrossDevices() async throws {
        let cloud = FakeCloud()
        let a = try await Device(cloud)
        let b = try await Device(cloud)

        await a.library.startEmbedding(with: tagEmbedder(), quiet: .seconds(3600))
        let flight = try await a.library.add("airport flight confirmation number")
        try await a.library.createTag("travel")
        await a.library.flushEmbedding()
        _ = try await a.library.autoTagExisting("travel")
        try await settle([a, b])

        let bInfos = try await b.library.tagInfos()
        #expect(bInfos == [TagInfo(name: "travel", autoCount: 1)])
        #expect(try await b.library.item(flight).tags == ["travel"])

        try await b.library.untag(flight, "travel")
        try await settle([a, b])
        #expect(try await a.library.item(flight).tags.isEmpty)
        #expect(try await a.library.autoTagExisting("travel").added.isEmpty)

        try await a.library.tag(flight, "travel")
        try await settle([a, b])
        #expect(try await b.library.item(flight).tags == ["travel"])
        #expect(try await b.library.tagInfos() == [TagInfo(name: "travel", autoCount: 0)])
    }
}
