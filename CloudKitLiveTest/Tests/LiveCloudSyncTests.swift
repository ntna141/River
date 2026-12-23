import CloudKit
import CoreGraphics
import Foundation
import ImageIO
import RiverLibrary
import Testing
import UniformTypeIdentifiers

private let smokeContainerID = "iCloud.app.syncedvector.smoketest"
private let smokeZoneID = CKRecordZone.ID(zoneName: "River", ownerName: CKCurrentUserDefaultName)

private actor RecordedEmbeddings {
    private(set) var texts: [String] = []
    private(set) var pictures: [String] = []

    func addTexts(_ values: [String]) {
        texts.append(contentsOf: values)
    }

    func addPictures(_ values: [String]) {
        pictures.append(contentsOf: values)
    }
}

private func topicVector(_ text: String) -> [Float] {
    let lower = text.lowercased()
    if lower.contains("airport") || lower.contains("flight") || lower.contains("plane") || lower.contains("travel") {
        return [1, 0, 0, 0]
    }
    if lower.contains("garden") || lower.contains("soil") || lower.contains("flower") {
        return [0, 1, 0, 0]
    }
    if lower.contains("recipe") || lower.contains("pasta") || lower.contains("kitchen") {
        return [0, 0, 1, 0]
    }
    return [0, 0, 0, 1]
}

private func makeEmbedder(recording: RecordedEmbeddings, pictures: Bool = false) -> TextEmbedder {
    let embedPictures: (@Sendable ([CGImage]) async throws -> [Result<[Float], any Error>])? = pictures ? { @Sendable images in
        await recording.addPictures(images.map { "\($0.width)x\($0.height)" })
        return images.map { _ in .success([0, 1, 0, 0]) }
    } : nil
    return TextEmbedder(
        model: "smoke-fake",
        maxTokens: 500,
        minimumScore: 0.5,
        autoTagScore: 0.7,
        autoTagSpread: 0,
        countTokens: { $0.split(whereSeparator: \.isWhitespace).count },
        embedDocuments: { inputs in
            await recording.addTexts(inputs)
            return inputs.map { .success(topicVector($0)) }
        },
        embedQuery: { topicVector($0) },
        embedPictures: embedPictures
    )
}

private func writePNG(width: Int, height: Int, in directory: URL, name: String) throws -> URL {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    context.setFillColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let url = directory.appendingPathComponent(name)
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
    #expect(CGImageDestinationFinalize(destination))
    return url
}

private func resetCloudZone() async throws {
    let db = CKContainer(identifier: smokeContainerID).privateCloudDatabase
    do {
        _ = try await db.deleteRecordZone(withID: smokeZoneID)
    } catch let error as CKError where error.code == .zoneNotFound {
        return
    }
}

private func fetchServerRecord(named name: String) async throws -> CKRecord? {
    let db = CKContainer(identifier: smokeContainerID).privateCloudDatabase
    let id = CKRecord.ID(recordName: name, zoneID: smokeZoneID)
    do {
        return try await db.record(for: id)
    } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
        return nil
    }
}

private func settle(_ libraries: [Library], rounds: Int = 3) async throws {
    for _ in 0..<rounds {
        for library in libraries {
            try await library.syncNow()
        }
    }
}

private func withCloudDevices(
    _ count: Int, _ body: ([Library], URL) async throws -> Void
) async throws {
    try await resetCloudZone()
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("river-live-sync-\(UUID().uuidString)")
    var devices: [Library] = []
    for index in 0..<count {
        let library = try Library(directory: root.appendingPathComponent("device-\(index)"))
        try await library.startSync(cloudKitContainer: smokeContainerID, automaticallySync: false)
        devices.append(library)
    }
    do {
        try await body(devices, root)
        try? FileManager.default.removeItem(at: root)
        try? await resetCloudZone()
    } catch {
        try? FileManager.default.removeItem(at: root)
        try? await resetCloudZone()
        throw error
    }
}

private func withCloudPair(_ body: (Library, Library, URL) async throws -> Void) async throws {
    try await withCloudDevices(2) { devices, root in
        try await body(devices[0], devices[1], root)
    }
}

@Suite(.serialized, .timeLimit(.minutes(5)))
struct LiveCloudSyncTests {
    @Test func itemMetadataSearchConcurrentMergeAndDelete() async throws {
        try await withCloudPair { phone, mac, _ in
            let initial = "receipt from the airport"
            let source = Item.Source.app(
                name: "Safari", bundleID: "com.apple.Safari", window: "Flights",
                url: URL(string: "https://example.com/flights")
            )
            let id = try await phone.add(initial, source: source, tags: ["travel"], kind: .note)
            try await settle([phone, mac])

            let onMac = try await mac.item(id)
            #expect(onMac == (try await phone.item(id)))
            #expect(onMac.text == initial)
            #expect(onMac.source == source)
            #expect(onMac.kind == .note)
            #expect(onMac.tags == ["travel"])
            #expect(try await mac.search("airport").map(\.id) == [id])

            try await phone.setText("from the phone. \(initial)", of: id)
            try await mac.setText("\(initial). from the mac", of: id)
            try await mac.tag(id, "merged")
            try await settle([phone, mac])

            let merged = try await phone.item(id)
            #expect(merged == (try await mac.item(id)))
            #expect(merged.text.contains("from the phone"))
            #expect(merged.text.contains("from the mac"))
            #expect(merged.tags == ["travel", "merged"])

            try await mac.delete(id)
            try await settle([mac, phone])
            #expect((try? await phone.item(id)) == nil)
            #expect(try await fetchServerRecord(named: id.rawValue) == nil)
        }
    }

    @Test func pinsAndPinOrderingSyncAcrossDevices() async throws {
        try await withCloudPair { phone, mac, _ in
            let first = try await phone.add("first")
            let second = try await phone.add("second")
            let third = try await phone.add("third")
            try await settle([phone, mac])

            try await phone.pin(first)
            try await phone.pin(second)
            try await settle([phone, mac])
            #expect(try await mac.items().map(\.id) == [first, second, third])

            try await mac.pin(third)
            try await mac.movePin(third, before: first)
            try await settle([mac, phone])
            #expect(try await phone.items().map(\.id) == [third, first, second])

            try await phone.unpin(second)
            try await settle([phone, mac])
            #expect(try await mac.item(second).isPinned == false)
            #expect(try await phone.items() == (try await mac.items()))
        }
    }

    @Test func tagLifecycleAndAutoTagPrioritiesSync() async throws {
        try await withCloudPair { phone, mac, _ in
            let day = Date(timeIntervalSince1970: 1_800_000_000)
            try await phone.createTag("first", at: day)
            try await phone.createTag("second", at: day.addingTimeInterval(1))
            try await phone.createTag("third", at: day.addingTimeInterval(2))
            let note = try await phone.add("reading list", tags: ["first"])
            try await settle([phone, mac])
            #expect(try await mac.createdTags() == ["third", "second", "first"])

            try await mac.moveTag("first", before: "third")
            try await mac.renameTag("first", to: "renamed")
            try await settle([mac, phone])
            #expect(try await phone.createdTags() == ["renamed", "third", "second"])
            #expect(try await phone.item(note).tags == ["renamed"])

            try await phone.deleteTag("second")
            try await settle([phone, mac])
            #expect(try await mac.createdTags() == ["renamed", "third"])

            let embeddedPhone = RecordedEmbeddings()
            let embeddedMac = RecordedEmbeddings()
            await phone.startEmbedding(with: makeEmbedder(recording: embeddedPhone), quiet: .seconds(3600))
            await mac.startEmbedding(with: makeEmbedder(recording: embeddedMac), quiet: .seconds(3600))

            let flight = try await phone.add("airport flight confirmation number")
            await phone.flushEmbedding()
            try await phone.createTag("travel")
            let change = try await phone.autoTagExisting("travel")
            #expect(change.added == [flight])
            try await settle([phone, mac])

            #expect(try await mac.item(flight).tags == ["travel"])
            #expect(try await mac.tagInfos().first { $0.name == "travel" } == TagInfo(name: "travel", autoCount: 1))

            try await mac.untag(flight, "travel")
            try await settle([mac, phone])
            #expect(try await phone.item(flight).tags.isEmpty)
            #expect(try await phone.autoTagExisting("travel").added.isEmpty)

            try await phone.tag(flight, "travel")
            try await settle([phone, mac])
            #expect(try await mac.item(flight).tags == ["travel"])
            #expect(try await mac.tagInfos().first { $0.name == "travel" } == TagInfo(name: "travel", autoCount: 0))
        }
    }

    @Test func fileAttachmentCropFileTextAndCascadeDelete() async throws {
        try await withCloudPair { phone, mac, root in
            let pictureURL = try writePNG(width: 64, height: 48, in: root, name: "capture.png")
            let expectedBytes = try Data(contentsOf: pictureURL)
            let added = try await phone.add(
                "screenshot caption",
                source: .app(name: "Safari", bundleID: "com.apple.Safari", window: "Boarding Pass", url: nil),
                tags: ["receipts"],
                kind: .picture,
                attaching: Attachment(name: "capture.png", type: "public.png", contents: pictureURL, text: "gate B12")
            )
            try await phone.setText("seat 14A", of: added.file, page: 1)
            try await settle([phone, mac])

            let macFiles = try await mac.files(of: added.item)
            #expect(macFiles.map(\.id) == [added.file])
            #expect(macFiles.map(\.name) == ["capture.png"])
            guard case let .local(localURL, _) = macFiles.first?.contents else {
                Issue.record("expected synced file contents on mac")
                return
            }
            #expect(try Data(contentsOf: localURL) == expectedBytes)
            #expect(try await mac.text(of: added.file) == [0: "gate B12", 1: "seat 14A"])
            #expect(try await mac.search("seat 14A").map(\.id) == [added.item])

            let crop = try #require(Crop(x: 0.1, y: 0.2, width: 0.5, height: 0.4))
            try await phone.setCrop(crop, of: added.file)
            try await settle([phone, mac])
            #expect(try await mac.files(of: added.item).map(\.crop) == [crop])

            try await mac.setCrop(nil, of: added.file)
            try await settle([mac, phone])
            #expect(try await phone.files(of: added.item).map(\.crop) == [nil])

            try await mac.delete(added.item)
            try await settle([mac, phone])
            #expect((try? await phone.item(added.item)) == nil)
            #expect(try await phone.files(of: added.item).isEmpty)
            #expect(try await fetchServerRecord(named: "file-\(added.file.rawValue)") == nil)
        }
    }

    @Test func vectorsInlineAndLargeAssetSkipReembeddingAndCascadeDelete() async throws {
        try await withCloudPair { phone, mac, root in
            let embeddedPhone = RecordedEmbeddings()
            let embeddedMac = RecordedEmbeddings()
            await phone.startEmbedding(with: makeEmbedder(recording: embeddedPhone, pictures: true), quiet: .seconds(3600))
            await mac.startEmbedding(with: makeEmbedder(recording: embeddedMac, pictures: true), quiet: .seconds(3600))

            let id = try await phone.add("receipt from the airport")
            await phone.flushEmbedding()
            #expect(await embeddedPhone.texts == ["receipt from the airport"])
            try await settle([phone, mac])

            #expect(try await mac.searchMeaning("plane flight").map(\.id) == [id])
            await mac.flushEmbedding()
            #expect(await embeddedMac.texts.isEmpty)

            let vecRecord = try await fetchServerRecord(named: "vec-\(id.rawValue)")
            #expect(vecRecord != nil)
            #expect((vecRecord?.encryptedValues["vectors"] as Data?) != nil)

            let passageCount = 520
            let passages = (0..<passageCount).map { index in
                var vector = [Float](repeating: 0.01, count: 512)
                vector[index % 512] = Float(index + 1)
                vector[(index * 7 + 13) % 512] = Float(index + 2)
                return EmbeddedText.Passage(text: "passage \(index) about airport", vector: vector)
            }
            let bigText = EmbeddedText(model: "smoke-fake", passages: passages)
            let pageURL = try writePNG(width: 32, height: 32, in: root, name: "page.png")
            let bigAdded = try await phone.add(
                bigText, kind: .doc,
                attaching: Attachment(name: "page.png", type: "public.png", contents: pageURL)
            )
            try await settle([phone, mac])

            let bigVecRecord = try await fetchServerRecord(named: "vec-\(bigAdded.item.rawValue)")
            #expect(bigVecRecord?["file"] is CKAsset)
            #expect((bigVecRecord?.encryptedValues["vectors"] as Data?) == nil)
            await mac.flushEmbedding()
            #expect(await embeddedMac.texts.isEmpty)

            try await phone.delete(id)
            try await settle([phone, mac])
            #expect(try await fetchServerRecord(named: "vec-\(id.rawValue)") == nil)
        }
    }

    @Test func largeNoteTravelsAsCKAsset() async throws {
        try await withCloudPair { phone, mac, _ in
            let body = (0..<18_000).map { _ in UUID().uuidString }.joined()
            let id = try await phone.add(body)
            try await settle([phone, mac])

            let itemRecord = try await fetchServerRecord(named: id.rawValue)
            #expect(itemRecord?["file"] is CKAsset)
            #expect((itemRecord?.encryptedValues["doc"] as Data?) == nil)
            #expect(try await mac.item(id).text == body)

            let updated = body + "\nappended on mac"
            try await mac.setText(updated, of: id)
            try await settle([mac, phone])
            #expect(try await phone.item(id).text == updated)
        }
    }

    @Test func persistedSyncStateSurvivesRelaunch() async throws {
        try await resetCloudZone()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("river-live-sync-\(UUID().uuidString)")
        let phoneDir = root.appendingPathComponent("phone")
        let macDir = root.appendingPathComponent("mac")
        do {
            let id: Item.ID
            do {
                let phone = try Library(directory: phoneDir)
                let mac = try Library(directory: macDir)
                try await phone.startSync(cloudKitContainer: smokeContainerID, automaticallySync: false)
                try await mac.startSync(cloudKitContainer: smokeContainerID, automaticallySync: false)
                id = try await phone.add("before relaunch", tags: ["persist"])
                try await settle([phone, mac])
                #expect(try await mac.item(id).text == "before relaunch")
            }

            let phone2 = try Library(directory: phoneDir)
            let mac2 = try Library(directory: macDir)
            try await phone2.startSync(cloudKitContainer: smokeContainerID, automaticallySync: false)
            try await mac2.startSync(cloudKitContainer: smokeContainerID, automaticallySync: false)

            try await mac2.setText("after relaunch", of: id)
            try await settle([mac2, phone2])
            #expect(try await phone2.item(id).text == "after relaunch")
            #expect(try await phone2.item(id).tags == ["persist"])
            try? FileManager.default.removeItem(at: root)
            try? await resetCloudZone()
        } catch {
            try? FileManager.default.removeItem(at: root)
            try? await resetCloudZone()
            throw error
        }
    }

    @Test func manualSyncFetchesWithoutAPush() async throws {
        try await resetCloudZone()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("river-live-sync-\(UUID().uuidString)")
        do {
            let phone = try Library(directory: root.appendingPathComponent("phone"))
            let mac = try Library(directory: root.appendingPathComponent("mac"))
            try await phone.startSync(cloudKitContainer: smokeContainerID, automaticallySync: false)
            try await mac.startSync(cloudKitContainer: smokeContainerID)

            let first = try await phone.add("first note", tags: ["manual"])
            try await phone.syncNow()
            for _ in 0..<40 {
                try await mac.syncNow()
                if (try? await mac.item(first)) != nil { break }
                try await Task.sleep(for: .milliseconds(500))
            }
            #expect(try await mac.item(first).text == "first note")

            let second = try await phone.add("second note")
            try await phone.setText("first note, edited", of: first)
            try await phone.syncNow()
            try await mac.syncNow()
            #expect(try await mac.item(second).text == "second note")
            #expect(try await mac.item(first).text == "first note, edited")
            #expect(try await mac.item(first).tags == ["manual"])

            try await phone.delete(second)
            try await phone.syncNow()
            try await mac.syncNow()
            #expect((try? await mac.item(second)) == nil)

            let third = try await mac.add("from the mac")
            try await mac.syncNow()
            try await phone.syncNow()
            #expect(try await phone.item(third).text == "from the mac")

            let settled = try await fetchServerRecord(named: first.rawValue)?.recordChangeTag
            #expect(settled != nil)
            try await settle([mac, phone])
            #expect(try await fetchServerRecord(named: first.rawValue)?.recordChangeTag == settled)
            #expect(try await mac.item(first) == (try await phone.item(first)))
            try? FileManager.default.removeItem(at: root)
            try? await resetCloudZone()
        } catch {
            try? FileManager.default.removeItem(at: root)
            try? await resetCloudZone()
            throw error
        }
    }

    @Test func threeDevicesConcurrentChaosConvergesIdentically() async throws {
        try await withCloudDevices(3) { devices, root in
            let (phone, mac, ipad) = (devices[0], devices[1], devices[2])
            let day = Date(timeIntervalSince1970: 1_800_000_000)

            let embeddedPhone = RecordedEmbeddings()
            let embeddedMac = RecordedEmbeddings()
            let embeddedIpad = RecordedEmbeddings()
            await phone.startEmbedding(with: makeEmbedder(recording: embeddedPhone), quiet: .seconds(3600))
            await mac.startEmbedding(with: makeEmbedder(recording: embeddedMac), quiet: .seconds(3600))
            await ipad.startEmbedding(with: makeEmbedder(recording: embeddedIpad), quiet: .seconds(3600))

            let baseA = "shared core note"
            let itemA = try await phone.add(baseA, tags: ["work"], at: day)
            let pictureURL = try writePNG(width: 40, height: 30, in: root, name: "board.png")
            let addedB = try await phone.add(
                "board photo", tags: ["travel"], kind: .picture, at: day.addingTimeInterval(1),
                attaching: Attachment(name: "board.png", type: "public.png", contents: pictureURL, text: "page zero")
            )
            let itemC = try await phone.add("temporary draft", at: day.addingTimeInterval(2))
            try await phone.pin(itemA)
            try await phone.pin(addedB.item)
            await phone.flushEmbedding()
            try await settle([phone, mac, ipad], rounds: 4)

            try await phone.setText("phone prefix. \(baseA)", of: itemA)
            try await phone.tag(itemA, "urgent")
            try await phone.pin(itemC)
            try await phone.renameTag("travel", to: "trips")
            let extraURL = try writePNG(width: 24, height: 24, in: root, name: "extra.png")
            let extraFile = try await phone.addFile(to: addedB.item, name: "extra.png", type: "public.png", contents: extraURL)
            let itemD = try await phone.add("airport ticket from phone", tags: ["trips"], at: day.addingTimeInterval(3))
            await phone.flushEmbedding()

            try await mac.setText("\(baseA). mac suffix", of: itemA)
            try await mac.createTag("Trips", at: day.addingTimeInterval(4))
            try await mac.tag(addedB.item, "trips")
            let crop = try #require(Crop(x: 0.1, y: 0.1, width: 0.6, height: 0.6))
            try await mac.setCrop(crop, of: addedB.file)
            try await mac.setText("page one from mac", of: addedB.file, page: 1)
            try await mac.delete(itemC)

            try await ipad.tag(itemA, "Urgent")
            try await ipad.movePin(addedB.item, before: itemA)
            try await ipad.setText("board photo updated on ipad", of: addedB.item)
            let itemE = try await ipad.add("garden soil recipe", tags: ["home"], at: day.addingTimeInterval(5))
            await ipad.flushEmbedding()

            try await settle([phone, mac, ipad], rounds: 5)

            let phoneItems = try await phone.items()
            let macItems = try await mac.items()
            let ipadItems = try await ipad.items()
            #expect(phoneItems == macItems)
            #expect(phoneItems == ipadItems)

            let ids = Set(phoneItems.map(\.id))
            #expect(ids == [itemA, addedB.item, itemD, itemE])
            #expect(!ids.contains(itemC))

            let mergedA = try await phone.item(itemA)
            #expect(mergedA.text.contains("phone prefix"))
            #expect(mergedA.text.contains("mac suffix"))
            #expect(mergedA.tags == ["work", "urgent"])

            let mergedB = try await ipad.item(addedB.item)
            #expect(mergedB.text == "board photo updated on ipad")
            #expect(mergedB.tags == ["trips"])
            for device in [phone, mac, ipad] {
                let files = try await device.files(of: addedB.item)
                #expect(Set(files.map(\.id)) == [addedB.file, extraFile])
                #expect(files.first { $0.id == addedB.file }?.crop == crop)
                #expect(try await device.text(of: addedB.file) == [0: "page zero", 1: "page one from mac"])
                #expect(try await device.createdTags().sorted() == ["home", "trips", "urgent", "work"])
            }
            #expect(try await ipad.searchMeaning("plane flight").map(\.id).contains(itemD))
            #expect(try await phone.searchMeaning("flower garden").map(\.id).contains(itemE))
        }
    }

    @Test(arguments: [true, false])
    func deleteBeatsConcurrentEditTagPinAndCrop(deleterSyncsFirst: Bool) async throws {
        try await withCloudPair { phone, mac, root in
            let embeddedPhone = RecordedEmbeddings()
            await phone.startEmbedding(with: makeEmbedder(recording: embeddedPhone), quiet: .seconds(3600))
            let pictureURL = try writePNG(width: 32, height: 32, in: root, name: "shot.png")
            let added = try await phone.add(
                "airport boarding pass", tags: ["travel"], kind: .picture,
                attaching: Attachment(name: "shot.png", type: "public.png", contents: pictureURL)
            )
            await phone.flushEmbedding()
            try await settle([phone, mac])

            try await phone.setText("edited boarding pass on phone", of: added.item)
            try await phone.tag(added.item, "kept")
            try await phone.pin(added.item)
            let crop = try #require(Crop(x: 0.2, y: 0.2, width: 0.5, height: 0.5))
            try await phone.setCrop(crop, of: added.file)

            try await mac.delete(added.item)

            if deleterSyncsFirst {
                try await settle([mac, phone], rounds: 4)
            } else {
                try await settle([phone, mac], rounds: 4)
            }

            #expect((try? await phone.item(added.item)) == nil)
            #expect((try? await mac.item(added.item)) == nil)
            #expect(try await phone.files(of: added.item).isEmpty)
            #expect(try await mac.files(of: added.item).isEmpty)
            #expect(try await fetchServerRecord(named: added.item.rawValue) == nil)
            #expect(try await fetchServerRecord(named: "file-\(added.file.rawValue)") == nil)
            #expect(try await fetchServerRecord(named: "vec-\(added.item.rawValue)") == nil)
        }
    }

    @Test func duplicateTagCreationAndRenameMergeAcrossDevices() async throws {
        try await withCloudPair { phone, mac, _ in
            let first = try await phone.add("book one", tags: ["reading"])
            let second = try await mac.add("book two", tags: ["Reading"])
            try await phone.syncNow()
            try await settle([phone, mac], rounds: 4)
            try await settle([mac, phone], rounds: 3)

            for device in [phone, mac] {
                #expect(try await device.createdTags() == ["reading"])
                #expect(try await device.item(first).tags == ["reading"])
                #expect(try await device.item(second).tags == ["reading"])
                #expect(Set(try await device.items(tagged: "reading").map(\.id)) == [first, second])
            }

            let third = try await phone.add("book three", tags: ["later"])
            try await settle([phone, mac])

            try await mac.renameTag("later", to: "reading")
            try await phone.tag(third, "work")
            try await settle([phone, mac], rounds: 4)

            for device in [phone, mac] {
                #expect(try await device.createdTags().sorted() == ["reading", "work"])
                #expect(try await device.item(third).tags == ["reading", "work"])
                #expect(Set(try await device.items(tagged: "reading").map(\.id)) == [first, second, third])
            }
        }
    }

    @Test func concurrentEditorSavesAndMultiFileUpdates() async throws {
        try await withCloudPair { phone, mac, root in
            let id = try await phone.add("middle line")
            let pic1 = try writePNG(width: 30, height: 20, in: root, name: "one.png")
            let pic2 = try writePNG(width: 20, height: 30, in: root, name: "two.png")
            let file1 = try await phone.addFile(to: id, name: "one.png", type: "public.png", contents: pic1)
            let file2 = try await phone.addFile(to: id, name: "two.png", type: "public.png", contents: pic2)
            try await settle([phone, mac])

            await phone.beginEditing(id)
            let initial = try #require(try await phone.state(of: id))
            try await mac.setText("middle line from mac", of: id)
            try await mac.setText("ocr from mac", of: file2, page: 0)
            try await settle([mac, phone])

            let merged = try await phone.save("from phone middle line", of: id, basedOn: initial.version)
            await phone.endEditing(id)
            try await phone.setText("ocr from phone", of: file1, page: 0)
            try await settle([phone, mac])

            #expect(merged.text.contains("from phone"))
            #expect(merged.text.contains("from mac"))
            #expect(try await phone.item(id) == (try await mac.item(id)))
            #expect(try await mac.text(of: file1) == [0: "ocr from phone"])
            #expect(try await phone.text(of: file2) == [0: "ocr from mac"])
            #expect(try await mac.search("ocr from phone").map(\.id) == [id])
            #expect(try await phone.search("ocr from mac").map(\.id) == [id])
        }
    }

    @Test func externalZoneDeletionKeepsUnsyncedWorkAndRecovers() async throws {
        try await withCloudPair { phone, mac, _ in
            let synced = try await phone.add("already in cloud", tags: ["old"])
            try await settle([phone, mac])
            #expect(try await mac.item(synced).text == "already in cloud")

            let localOnly = try await phone.add("created offline", tags: ["fresh"])
            try await resetCloudZone()

            try await mac.syncNow()
            try await settle([phone, mac], rounds: 4)

            #expect((try? await phone.item(synced)) == nil)
            #expect((try? await mac.item(synced)) == nil)
            #expect(try await phone.item(localOnly).text == "created offline")
            #expect(try await mac.item(localOnly).text == "created offline")
            #expect(try await mac.item(localOnly).tags == ["fresh"])
        }
    }
}
