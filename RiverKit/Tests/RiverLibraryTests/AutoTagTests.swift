import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import RiverLibrary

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

    @Test func openCapturesGetTagsBeforeTheBacklogWhileAnOpenNoteWaits() async throws {
        try await withLibrary { library, directory in
            let embedder = tagEmbedder(pictureMeaning: "travel")
            await library.startEmbedding(with: embedder, quiet: .seconds(3600))
            try await library.createTag("travel")
            let page = try source(in: directory, "page")
            let link = try await library.add(
                .unembedded("airport flight plane"), kind: .link, title: "News",
                attaching: Attachment(name: "page.md", type: "net.daringfireball.markdown", contents: page)
            ).item
            let url = try picture(width: 300, height: 200, in: directory)
            let photo = try await library.add(
                .unembedded(""), kind: .picture, attaching: Attachment(name: "trip.png", type: "public.png", contents: url)
            ).item
            let note = try await library.add("airport flight plane", kind: .note)
            for id in [link, photo, note] { await library.beginEditing(id) }
            for n in 0..<Indexer.batch {
                try await library.add("pending note \(n)", kind: .note)
            }
            let worker = Indexer(library: library, embedder: embedder, quiet: .zero)
            #expect(await worker.embedPending(quiet: 0) == 2)
            #expect(try await library.item(link).tags == ["travel"])
            #expect(try await library.item(photo).tags == ["travel"])
            #expect(try await library.waiting(pictures: true) == Indexer.batch + 1)
            #expect(await worker.embedPending(quiet: 0) == Indexer.batch)
            #expect(try await library.pendingVectors(model: "fake", pictures: true).map(\.id) == [note])
            await worker.stop()
        }
    }

    @Test func newestCaptureHasTagsBeforeTheNextOneStartsEmbedding() async throws {
        try await withLibrary { library, directory in
            try await library.createTag("travel")
            let page = try source(in: directory, "page")
            let file = Attachment(name: "page.md", type: "net.daringfireball.markdown", contents: page)
            let older = try await library.add(.unembedded("airport flight plane"), kind: .link, attaching: file).item
            let url = try picture(width: 300, height: 200, in: directory)
            let newest = try await library.add(
                .unembedded(""), kind: .picture, attaching: Attachment(name: "trip.png", type: "public.png", contents: url)
            ).item
            let fake = tagEmbedder(pictureMeaning: "travel")
            let embedder = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.5,
                countTokens: fake.countTokens, embedDocuments: { [weak library] texts in
                    #expect(try await library?.item(newest).tags == ["travel"])
                    return try await fake.embedDocuments(texts)
                }, embedQuery: fake.embedQuery, embedPictures: fake.embedPictures
            )
            await library.startEmbedding(with: embedder, quiet: .seconds(3600))
            await library.flushEmbedding()
            #expect(try await library.item(older).tags == ["travel"])
        }
    }

    @Test func failedCaptureDoesNotBlockPendingNotes() async throws {
        try await withLibrary { library, directory in
            let fake = fakeEmbedder()
            let failing = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.5, countTokens: fake.countTokens,
                embedDocuments: fake.embedDocuments, embedQuery: fake.embedQuery, embedPictures: { _ in throw Oops() }
            )
            let url = try picture(width: 300, height: 200, in: directory)
            let photo = try await library.add(
                .unembedded(""), kind: .picture, attaching: Attachment(name: "trip.png", type: "public.png", contents: url)
            ).item
            try await library.add("airport ticket", kind: .note)
            let worker = Indexer(library: library, embedder: failing, quiet: .zero)
            #expect(await worker.embedPending(quiet: 0) == 1)
            #expect(try await library.pendingVectors(model: "fake", pictures: true).map(\.id) == [photo])
        }
    }

    @Test func savedProfilesRefreshAsTheLibraryGrowsAndWhenPicturesBecomeAvailable() async throws {
        try await withLibrary { library, directory in
            let cache = TagProfileCache(directory: directory)
            let text = tagEmbedder()
            let pictures = tagEmbedder(pictureMeaning: "travel")
            try await library.createTag("travel")
            await library.startEmbedding(with: text, quiet: .seconds(3600))
            try await library.add("airport flight")
            await library.flushEmbedding()
            #expect(await cache.load(for: text).values.first?.embeddedCount == 1)
            #expect(await cache.load(for: pictures).isEmpty)

            let reopened = try Library(directory: directory)
            await reopened.startEmbedding(with: text, quiet: .seconds(3600))
            for n in 0..<5 { try await reopened.add("recipe for dinner number \(n)") }
            await reopened.flushEmbedding()
            #expect(await cache.load(for: text).values.first?.embeddedCount == 6)
            await reopened.startEmbedding(with: pictures, quiet: .seconds(3600))
            try await reopened.add("airport ticket")
            await reopened.flushEmbedding()
            #expect(await cache.load(for: pictures).values.first?.embeddedCount == 7)
        }
    }

    @Test func reopeningReusesProfilesAndRebuildsStaleOrUnreadableOnes() async throws {
        try await withLibrary { initial, directory in
            try await initial.createTag("travel")
            let queries = Embedded()
            func reopen(_ model: String = "fake") async throws -> Library {
                let library = try Library(directory: directory)
                let fake = fakeEmbedder()
                let embedder = TextEmbedder(
                    model: model, maxTokens: 500, minimumScore: 0.5, countTokens: fake.countTokens,
                    embedDocuments: fake.embedDocuments, embedQuery: { query in
                        await queries.add([query])
                        return meaning(query)
                    }
                )
                await library.startEmbedding(with: embedder, quiet: .seconds(3600))
                return library
            }
            func addLink(_ library: Library, text: String = "airport flight plane", tag: String = "travel") async throws {
                let page = try source(in: directory, "page")
                let id = try await library.add(
                    .unembedded(text), kind: .link,
                    attaching: Attachment(name: "page.md", type: "net.daringfireball.markdown", contents: page)
                ).item
                await library.flushEmbedding()
                #expect(try await library.item(id).tags == [tag])
            }

            try await addLink(reopen())
            #expect(await queries.all == ["travel"])
            let second = try await reopen()
            try await addLink(second)
            #expect(await queries.all == ["travel"])
            _ = try await second.renameTag("travel", to: "recipe")
            try await addLink(reopen(), text: "dinner recipe pasta", tag: "recipe")
            #expect(await queries.all == ["travel", "recipe"])
            try await addLink(reopen("updated"), text: "dinner recipe pasta", tag: "recipe")
            #expect(await queries.all == ["travel", "recipe", "recipe"])
            try Data("invalid".utf8).write(to: directory.appendingPathComponent("tag-profiles.plist"))
            try await addLink(reopen("updated"), text: "dinner recipe pasta", tag: "recipe")
            #expect(await queries.all == ["travel", "recipe", "recipe", "recipe"])
        }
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

    @Test func aPictureFoundByItsLookSaysWhichOne() async throws {
        try await withLibrary { library, directory in
            let fake = fakeEmbedder()
            let embedder = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.5,
                countTokens: fake.countTokens, embedDocuments: fake.embedDocuments, embedQuery: fake.embedQuery,
                embedPictures: { images in images.map { _ in .success(meaning("garden")) } }
            )
            await library.startEmbedding(with: embedder, quiet: .seconds(3600))
            let file = try picture(width: 300, height: 200, in: directory)
            let added = try await library.add(kind: .picture, attaching: Attachment(name: "a.png", type: "public.png", contents: file))
            await library.flushEmbedding()
            let hits = try await library.search("flower")
            #expect(hits.map(\.id) == [added.item] && hits.first?.place == .picture(added.file))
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

    @Test func linkIsTaggedByItsBodyWhenTheTitleSaysNothing() async throws {
        try await withLibrary { library, directory in
            await library.startEmbedding(with: tagEmbedder(), quiet: .seconds(3600))
            try await library.createTag("travel")
            let page = try source(in: directory, "page")
            let link = try await library.add(
                .unembedded("airport flight plane"), kind: .link, title: "Someone on X",
                attaching: Attachment(name: "page.md", type: "net.daringfireball.markdown", contents: page)
            ).item
            let other = try await library.add(
                .unembedded("committee minutes and notices"), kind: .link, title: "Somebody on X",
                attaching: Attachment(name: "page.md", type: "net.daringfireball.markdown", contents: page)
            ).item
            await library.flushEmbedding()
            #expect(try await library.item(link).tags == ["travel"])
            #expect(try await library.item(other).tags.isEmpty)
        }
    }

    @Test func linkPreviewPictureIsNotHeldToTheTextFloor() async throws {
        try await withLibrary { library, directory in
            let fake = fakeEmbedder()
            let embedder = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.5, autoTagScore: 1.5, autoTagPictureScore: 0.65, autoTagSpread: 0,
                countTokens: fake.countTokens, embedDocuments: fake.embedDocuments, embedQuery: fake.embedQuery,
                embedPictures: { images in images.map { _ in .success(meaning("garden")) } }
            )
            await library.startEmbedding(with: embedder, quiet: .seconds(3600))
            try await library.createTag("garden")
            let url = try picture(width: 300, height: 200, in: directory)
            func add(_ kind: Item.Kind) async throws -> Item.ID {
                try await library.add(
                    .unembedded("committee minutes and notices"), kind: kind, title: "Someone on X",
                    attaching: Attachment(name: "preview.png", type: "public.png", contents: url)
                ).item
            }
            let link = try await add(.link)
            let doc = try await add(.doc)
            await library.flushEmbedding()
            #expect(try await library.item(link).tags == ["garden"])
            #expect(try await library.item(doc).tags.isEmpty)
        }
    }

    @Test func linkArrivingBeforeItsFileIsTaggedOnceTheFileArrives() async throws {
        let cloud = FakeCloud()
        let phone = try await Device(cloud)
        let mac = try await Device(cloud)
        try await phone.library.createTag("travel")
        try await settle([phone, mac])
        await mac.library.startEmbedding(with: tagEmbedder(), quiet: .seconds(3600))

        let page = try source(in: phone.directory, "page")
        let added = try await phone.library.add(
            .unembedded("airport flight plane"), kind: .link, title: "Someone on X",
            attaching: Attachment(name: "page.md", type: "net.daringfireball.markdown", contents: page)
        )
        try await settle([phone])
        let item = try #require(cloud.records.first { $0.recordID == CloudKey.item(added.item).recordID })
        let file = try #require(cloud.records.first { $0.recordID == CloudKey.file(added.file).recordID })

        try await mac.library.cloudReceived(modified: [item], deleted: [])
        await mac.library.flushEmbedding()
        #expect(try await mac.library.item(added.item).tags.isEmpty)

        try await mac.library.cloudReceived(modified: [file], deleted: [])
        await mac.library.flushEmbedding()
        #expect(try await mac.library.item(added.item).tags == ["travel"])
    }

    func addBackground(to library: Library) async throws {
        for text in ["receipt for the invoice", "bill and payment due", "garden soil and plant", "committee minutes attached", "stairwell lighting budget"] {
            _ = try await library.add(text)
        }
    }

    @Test func tagLearnsFromItsMembers() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: tagEmbedder(), quiet: .seconds(3600))
            try await addBackground(to: library)
            let like = try await library.add("airport flight cook dinner food")
            let unlike = try await library.add("airport flight garden plant flower")
            var members: [Item.ID] = []
            for text in ["plane flight recipe dinner food", "airport plane cook recipe food", "flight airport food recipe cook", "plane airport dinner cook food", "flight plane recipe cook dinner"] {
                members.append(try await library.add(text))
            }
            await library.flushEmbedding()
            try await library.createTag("travel")
            #expect(try await library.autoTagExisting("travel").added.isEmpty)

            for member in members {
                try await library.tag(member, "travel")
            }
            #expect(try await library.autoTagExisting("travel").added == [like])

            let newLike = try await library.add("flight airport dinner recipe food")
            let newUnlike = try await library.add("flight airport plant garden soil")
            await library.flushEmbedding()
            #expect(try await library.item(newLike).tags == ["travel"])
            #expect(try await library.item(newUnlike).tags.isEmpty)
            #expect(try await library.item(unlike).tags.isEmpty)
        }
    }

    @Test func tagLearnsFromWhatWasRemovedFromIt() async throws {
        try await withLibrary { library, directory in
            await library.startEmbedding(with: tagEmbedder(), quiet: .seconds(3600))
            try await addBackground(to: library)
            let like = try await library.add("airport beside the garden")
            let unlike = try await library.add("airport beside the recipe")
            var removed: [Item.ID] = []
            for text in ["airport garden plant receipt invoice", "flight flower soil bill payment", "plane plant garden invoice bill"] {
                removed.append(try await library.add(text))
            }
            var members: [Item.ID] = []
            for text in ["airport cook recipe receipt invoice", "flight dinner food bill payment", "plane food cook invoice bill"] {
                members.append(try await library.add(text))
            }
            await library.flushEmbedding()
            try await library.createTag("travel")
            let before = try await library.autoTagExisting("travel")
            #expect(Set(before.added) == [like, unlike])
            try await library.undoAutoTag(before, for: "travel")

            for member in members {
                try await library.tag(member, "travel")
            }
            for item in removed {
                try execute(
                    directory, "INSERT INTO item_tags (item_id, tag_id, kind) SELECT ?, id, 2 FROM tags WHERE name = 'travel'",
                    [item.rawValue]
                )
            }
            #expect(try await library.autoTagExisting("travel").added == [unlike])

            let newLike = try await library.add("flight above the flower")
            await library.flushEmbedding()
            let newUnlike = try await library.add("flight above the dinner")
            await library.flushEmbedding()
            #expect(try await library.item(newLike).tags.isEmpty)
            #expect(try await library.item(newUnlike).tags == ["travel"])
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
