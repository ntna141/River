import CloudKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(2))) struct VectorSyncTests {
    func pair() async throws -> (FakeCloud, Device, Device) {
        let cloud = FakeCloud()
        return (cloud, try await Device(cloud), try await Device(cloud))
    }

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

    @Test func vectorsEmbeddedOnOneDeviceArriveOnAnotherWithoutReembedding() async throws {
        let (cloud, a, b) = try await pair()
        let embeddedA = Embedded()
        let embeddedB = Embedded()
        await a.library.startEmbedding(with: fakeEmbedder(recording: embeddedA), quiet: .seconds(3600))
        await b.library.startEmbedding(with: fakeEmbedder(recording: embeddedB), quiet: .seconds(3600))

        let id = try await a.library.add("receipt from the airport")
        await a.library.flushEmbedding()
        #expect(await embeddedA.all == ["receipt from the airport"])

        try await settle([a, b])
        #expect(try await b.library.waiting() == 0)
        #expect(try await b.library.searchMeaning("plane invoice").map(\.id) == [id])
        await b.library.flushEmbedding()
        #expect(await embeddedB.all.isEmpty)

        let saves = cloud.saves
        try await settle([a, b])
        #expect(cloud.saves == saves)
        #expect(cloud.records.filter { $0.recordType == RecordKind.vectors.rawValue }.count == 1)
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func caughtDocumentVectorsArriveWithoutReembedding() async throws {
        let (cloud, a, b) = try await pair()
        let embeddedB = Embedded()
        await b.library.startEmbedding(with: fakeEmbedder(recording: embeddedB), quiet: .seconds(3600))

        let text = EmbeddedText(model: "fake", passages: [
            EmbeddedText.Passage(text: "plane tickets are booked now", vector: meaning("plane")),
            EmbeddedText.Passage(text: "the garden needs more soil", vector: meaning("garden")),
        ])
        let pictureURL = try source(in: a.directory, "pixels")
        let added = try await a.library.add(
            text, kind: .doc, attaching: Attachment(name: "Page.png", type: "public.png", contents: pictureURL)
        )
        try await settle([a, b])

        #expect(try await b.library.waiting() == 0)
        #expect(try await b.library.searchMeaning("flower").map(\.id) == [added.item])
        await b.library.flushEmbedding()
        #expect(await embeddedB.all.isEmpty)
        #expect(cloud.records.filter { $0.recordType == RecordKind.vectors.rawValue }.count == 1)
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func screenshotVectorsReachADeviceWithoutPictureEmbedding() async throws {
        let (cloud, mac, phone) = try await pair()
        let seenMac = Embedded()
        let embeddedPhone = Embedded()
        await mac.library.startEmbedding(with: seeing(seenMac), quiet: .seconds(3600))
        await phone.library.startEmbedding(with: fakeEmbedder(recording: embeddedPhone), quiet: .seconds(3600))

        let url = try picture(width: 400, height: 200, in: mac.directory)
        let added = try await mac.library.add(
            .unembedded("window text"), kind: .picture, title: "Garden",
            attaching: Attachment(name: "Window.png", type: "public.png", contents: url)
        )
        await mac.library.flushEmbedding()
        #expect(await seenMac.all == ["400x200"])

        try await settle([mac, phone])
        #expect(try await phone.library.waiting(pictures: true) == 0)
        #expect(try await phone.library.searchMeaning("flower").map(\.id) == [added.item])
        await phone.library.flushEmbedding()
        #expect(await embeddedPhone.all.isEmpty)
        #expect(cloud.records.filter { $0.recordType == RecordKind.vectors.rawValue }.count == 1)
        #expect(try await mac.isIdle())
        #expect(try await phone.isIdle())
    }

    @Test func vectorsArrivingBeforeTheirItemOrFileWaitAndAttach() async throws {
        let (cloud, a, b) = try await pair()
        let seen = Embedded()
        await a.library.startEmbedding(with: seeing(seen), quiet: .seconds(3600))

        let note = try await a.library.add("receipt from the airport")
        let picURL = try picture(width: 400, height: 200, in: a.directory)
        let shot = try await a.library.add(
            .unembedded("ignored"), kind: .picture, title: "Shot",
            attaching: Attachment(name: "Window.png", type: "public.png", contents: picURL)
        )
        await a.library.flushEmbedding()
        try await settle([a])

        let noteItem = try #require(cloud.records.first { $0.recordID == CloudKey.item(note).recordID })
        let noteVec = try #require(cloud.records.first { $0.recordID == CloudKey.vectors(note).recordID })
        let shotItem = try #require(cloud.records.first { $0.recordID == CloudKey.item(shot.item).recordID })
        let shotFile = try #require(cloud.records.first { $0.recordID == CloudKey.file(shot.file).recordID })
        let shotVec = try #require(cloud.records.first { $0.recordID == CloudKey.vectors(shot.item).recordID })

        try await b.library.cloudReceived(modified: [noteVec, shotItem, shotVec], deleted: [])
        try await b.relaunch()
        try await b.library.cloudReceived(modified: [noteItem, shotFile], deleted: [])

        let embeddedB = Embedded()
        await b.library.startEmbedding(with: fakeEmbedder(recording: embeddedB), quiet: .seconds(3600))
        #expect(try await b.library.waiting(pictures: true) == 0)
        #expect(try await b.library.searchMeaning("plane invoice").map(\.id) == [note])
        #expect(try await b.library.searchMeaning("flower").map(\.id) == [shot.item])
        await b.library.flushEmbedding()
        #expect(await embeddedB.all.isEmpty)
    }

    @Test func updatedVectorsArrivingBeforeTheirItemEditStillSkipReembedding() async throws {
        let (cloud, a, b) = try await pair()
        await a.library.startEmbedding(with: fakeEmbedder(), quiet: .seconds(3600))
        let embeddedB = Embedded()
        await b.library.startEmbedding(with: fakeEmbedder(recording: embeddedB), quiet: .seconds(3600))

        let id = try await a.library.add("receipt from the airport")
        await a.library.flushEmbedding()
        try await settle([a, b])

        try await a.library.setText("ideas for the garden", of: id)
        await a.library.flushEmbedding()
        try await settle([a])

        let itemRecord = try #require(cloud.records.first { $0.recordID == CloudKey.item(id).recordID })
        let vecRecord = try #require(cloud.records.first { $0.recordID == CloudKey.vectors(id).recordID })

        try await b.library.cloudReceived(modified: [vecRecord], deleted: [])
        try await b.library.cloudReceived(modified: [itemRecord], deleted: [])
        #expect(try await b.library.waiting() == 0)
        #expect(try await b.library.searchMeaning("flower").map(\.id) == [id])
        await b.library.flushEmbedding()
        #expect(await embeddedB.all.isEmpty)
    }

    @Test func concurrentEditsReuseSyncedChunksAndUploadTheMergedVectors() async throws {
        let (_, a, b) = try await pair()
        let embeddedA = Embedded()
        let embeddedB = Embedded()
        await a.library.startEmbedding(with: fakeEmbedder(budget: 6, recording: embeddedA), quiet: .seconds(3600))
        await b.library.startEmbedding(with: fakeEmbedder(budget: 6, recording: embeddedB), quiet: .seconds(3600))

        let first = "plane tickets are booked now\n\n"
        let second = "the garden needs more soil\n\n"
        let third = "dinner recipe for friday night"
        let id = try await a.library.add(first + second + third)
        await a.library.flushEmbedding()
        try await settle([a, b])

        await embeddedB.clear()
        try await a.library.setText(first + second + "invoice for the new laptop", of: id)
        await a.library.flushEmbedding()
        try await b.library.setText("flight to lisbon is set\n\n" + second + third, of: id)
        try await settle([a, b])

        await b.library.flushEmbedding()
        let ranOnB = await embeddedB.all
        #expect(!ranOnB.contains(second))
        #expect(ranOnB.contains { $0.contains("lisbon") })

        try await settle([a, b])
        #expect(try await a.library.chunks(of: id, model: "fake") == (try await b.library.chunks(of: id, model: "fake")))
        #expect(try await a.library.waiting() == 0)
        #expect(try await b.library.waiting() == 0)
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func deletingAnItemRemovesItsVectorsFromTheCloud() async throws {
        let (cloud, a, b) = try await pair()
        await a.library.startEmbedding(with: fakeEmbedder(), quiet: .seconds(3600))
        let id = try await a.library.add("receipt from the airport")
        await a.library.flushEmbedding()
        try await settle([a, b])
        #expect(cloud.records.filter { $0.recordType == RecordKind.vectors.rawValue }.count == 1)

        try await b.library.delete(id)
        try await settle([a, b])
        #expect(cloud.records.isEmpty)
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func resettingEncryptedDataUploadsVectorsAgain() async throws {
        let (cloud, a, b) = try await pair()
        await a.library.startEmbedding(with: fakeEmbedder(), quiet: .seconds(3600))
        let embeddedB = Embedded()
        await b.library.startEmbedding(with: fakeEmbedder(recording: embeddedB), quiet: .seconds(3600))

        let id = try await a.library.add("receipt from the airport")
        await a.library.flushEmbedding()
        try await settle([a, b])

        cloud.resetEncryptedData()
        try await settle([a, b])
        #expect(cloud.records.filter { $0.recordType == RecordKind.vectors.rawValue }.count == 1)

        let late = try await Device(cloud)
        let embeddedLate = Embedded()
        await late.library.startEmbedding(with: fakeEmbedder(recording: embeddedLate), quiet: .seconds(3600))
        try await settle([late])
        #expect(try await late.library.searchMeaning("plane invoice").map(\.id) == [id])
        await late.library.flushEmbedding()
        #expect(await embeddedLate.all.isEmpty)
    }

    @Test func aFailedEmbeddingOnOneDeviceDoesNotDamageTheOtherDevicesVectors() async throws {
        let (cloud, a, b) = try await pair()
        await a.library.startEmbedding(with: fakeEmbedder(budget: 6), quiet: .seconds(3600))
        await b.library.startEmbedding(
            with: fakeEmbedder(budget: 6, failing: { $0.contains("soil") }), quiet: .seconds(3600)
        )

        let first = "plane tickets are booked now\n\n"
        let second = "the garden needs more soil"
        let id = try await a.library.add(first + second)
        await a.library.flushEmbedding()
        try await settle([a, b])

        let complete = try await a.library.chunks(of: id, model: "fake")
        #expect(complete.count == 2)

        let partial = Records.StoredVectors(model: "fake", chunks: Array(complete.prefix(1)))
        let partialRecord = try Records.record(id, vectors: partial, cloud: nil, outbox: a.directory)
        try await a.library.cloudReceived(modified: [partialRecord], deleted: [])
        #expect(try await a.library.chunks(of: id, model: "fake") == complete)
        #expect(try await a.library.waiting() == 0)

        let brokenID = try await b.library.add(first + second)
        await b.library.flushEmbedding()
        try await settle([b])
        #expect(cloud.records.filter { $0.recordID == CloudKey.vectors(brokenID).recordID }.isEmpty)
    }

    @Test func aRemoteVectorsDeleteMakesTheItemWaitToBeEmbeddedAgain() async throws {
        let (cloud, a, b) = try await pair()
        await a.library.startEmbedding(with: fakeEmbedder(), quiet: .seconds(3600))
        await b.library.startEmbedding(with: fakeEmbedder(), quiet: .seconds(3600))
        let id = try await a.library.add("receipt from the airport")
        await a.library.flushEmbedding()
        try await settle([a, b])
        #expect(try await b.library.waiting() == 0)

        _ = cloud.delete([CloudKey.vectors(id).recordID])
        try await b.fetch()
        #expect(try await b.library.chunks(of: id, model: "fake").isEmpty)
        #expect(try await b.library.waiting() == 1)
    }

    @Test func corruptAndMismatchedModelVectorsAreIgnored() async throws {
        let (_, a, b) = try await pair()
        await a.library.startEmbedding(with: fakeEmbedder(model: "model-a"), quiet: .seconds(3600))
        await b.library.startEmbedding(with: fakeEmbedder(model: "model-b"), quiet: .seconds(3600))
        let id = try await a.library.add("receipt from the airport")
        await a.library.flushEmbedding()
        try await settle([a, b])
        #expect(try await b.library.chunks(of: id, model: "model-a").isEmpty)
        #expect(try await b.library.waiting(model: "model-b") == 1)

        let badChunk = Chunk(start: -5, end: 10, fingerprint: Data([1]), vector: Data([0, 0]))
        let badPayload = try Records.encodeVectors(Records.StoredVectors(model: "model-b", chunks: [badChunk]))
        #expect(Records.decodeVectors(badPayload) == nil)
        let badRecord = CKRecord(recordType: RecordKind.vectors.rawValue, recordID: CloudKey.vectors(id).recordID)
        badRecord.encryptedValues["vectors"] = badPayload
        try await b.library.cloudReceived(modified: [badRecord], deleted: [])
        #expect(try await b.library.waiting(model: "model-b") == 1)

        await b.library.flushEmbedding()
        try await settle([a, b])
        #expect(try await b.isIdle())
        #expect(try await a.isIdle())
        #expect(try await b.library.waiting(model: "model-b") == 0)
        #expect(try await a.library.waiting(model: "model-a") == 0)
    }

    @Test func largeVectorsTravelAsAFile() async throws {
        let (cloud, a, b) = try await pair()
        let count = 520
        let passages = (0..<count).map { index in
            var vector = [Float](repeating: 0.01, count: 512)
            vector[index % 512] = Float(index + 1)
            vector[(index * 7 + 13) % 512] = Float(index + 2)
            return EmbeddedText.Passage(text: "passage \(index) about airport", vector: vector)
        }
        let text = EmbeddedText(model: "fake", passages: passages)
        let pictureURL = try source(in: a.directory, "pixels")
        let added = try await a.library.add(
            text, kind: .doc, attaching: Attachment(name: "Big.png", type: "public.png", contents: pictureURL)
        )
        try await settle([a, b])

        let vecRecord = try #require(cloud.records.first { $0.recordID == CloudKey.vectors(added.item).recordID })
        #expect(vecRecord["file"] is CKAsset)
        #expect((vecRecord.encryptedValues["vectors"] as Data?) == nil)
        #expect(try await b.library.chunks(of: added.item, model: "fake").count == count)
        #expect(try await b.library.waiting() == 0)
    }
}
