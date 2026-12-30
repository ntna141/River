import Loro
import CloudKit
import Foundation
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(2))) struct SyncTests {
    static let day = Date(timeIntervalSince1970: 1_800_000_000)

    func pair() async throws -> (FakeCloud, Device, Device) {
        let cloud = FakeCloud()
        return (cloud, try await Device(cloud), try await Device(cloud))
    }

    @Test func anItemAddedOnOneDeviceAppearsOnAnother() async throws {
        let (cloud, a, b) = try await pair()
        let url = try #require(URL(string: "https://example.com/a"))
        let id = try await a.library.add("receipt from the airport", source: .link(url), tags: ["Travel"], at: Self.day)
        try await settle([a, b])

        let item = try await b.library.item(id)
        #expect(item == (try await a.library.item(id)))
        #expect(item.text == "receipt from the airport")
        #expect(item.tags == ["travel"])
        #expect(item.source == .link(url))
        #expect(item.createdAt == Self.day)
        #expect(try await b.library.items().map(\.id) == [id])
        #expect(try await b.library.search("airp").map(\.id) == [id])
        #expect(try await b.library.createdTags() == ["travel"])
        #expect(cloud.records.count == 3)
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func whereAnItemWasCaughtAppearsOnAnotherDevice() async throws {
        let (_, a, b) = try await pair()
        let source = Item.Source.app(
            name: "Safari", bundleID: "com.apple.Safari", window: "Flights to Lisbon",
            url: URL(string: "https://www.flytap.com/en-pt/flights")
        )
        let id = try await a.library.add(source: source)
        try await settle([a, b])
        #expect(try await b.library.item(id).source == source)
    }

    @Test func whatAnItemOpensAsTravels() async throws {
        let (_, a, b) = try await pair()
        let id = try await a.library.add("caught on the mac", kind: .picture)
        try await settle([a, b])
        #expect(try await b.library.item(id).kind == .picture)
        #expect(try await a.library.item(id) == (try await b.library.item(id)))
    }

    @Test func theLastEditTravels() async throws {
        let (cloud, a, b) = try await pair()
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try await a.library.add("first", at: past)
        let second = try await a.library.add("second", at: past.addingTimeInterval(1))
        try await settle([a, b])
        #expect(try await b.library.items().map(\.id) == [second, first])

        try await a.library.setText("first, changed", of: first)
        try await settle([a, b])
        let fresh = try await Device(cloud)
        try await settle([a, b, fresh])
        let listed = try await a.library.items()
        #expect(listed.map(\.id) == [first, second])
        #expect(listed == (try await b.library.items()))
        #expect(listed == (try await fresh.library.items()))
    }

    @Test func editsMadeOfflineOnTwoDevicesAgreeOnTheLaterTime() async throws {
        for round in 0..<6 {
            let (_, a, b) = try await pair()
            let id = try await a.library.add("shared middle", at: Date(timeIntervalSince1970: 1_700_000_000))
            try await settle([a, b])
            try await a.library.setText("from a. shared middle", of: id)
            try await Task.sleep(for: .milliseconds(5))
            try await b.library.setText("shared middle. from b", of: id)
            let latest = try await b.library.item(id).editedAt
            try await settle(round.isMultiple(of: 2) ? [a, b] : [b, a])
            #expect(try await a.library.item(id).editedAt == latest)
            #expect(try await b.library.item(id).editedAt == latest)
            #expect(try await a.isIdle())
            #expect(try await b.isIdle())
        }
    }

    @Test func anEditFromAnOlderVersionStillMovesTheItem() async throws {
        let (_, a, b) = try await pair()
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        let first = try await a.library.add("first", at: past)
        let second = try await a.library.add("second", at: past.addingTimeInterval(1))
        try await settle([a, b])

        try await a.library.change(first) { try $0.setText("first, changed") }
        try await settle([a, b])
        #expect(try await b.library.items().map(\.id) == [first, second])
        try await b.library.tag(first, "seen")
        try await b.library.pin(second)
        try await b.library.unpin(second)
        #expect(try await b.library.items().map(\.id) == [first, second])
    }

    @Test func pinsTravelAndKeepTheirOrder() async throws {
        let (_, a, b) = try await pair()
        let first = try await a.library.add("first")
        let second = try await a.library.add("second")
        let third = try await a.library.add("third")
        try await settle([a, b])

        try await a.library.pin(first)
        try await a.library.pin(second)
        try await settle([a, b])
        #expect(try await b.library.items().map(\.id) == [first, second, third])
        #expect(try await b.library.item(second) == (try await a.library.item(second)))

        try await b.library.unpin(second)
        try await b.library.pin(third)
        try await settle([a, b])
        #expect(try await a.library.items().map(\.id) == [first, third, second])
        #expect(try await a.library.item(second).isPinned == false)
    }

    @Test func movingAPinTravels() async throws {
        let (_, a, b) = try await pair()
        let first = try await a.library.add("first")
        let second = try await a.library.add("second")
        let third = try await a.library.add("third")
        for id in [first, second, third] {
            try await a.library.pin(id)
        }
        try await settle([a, b])

        try await b.library.movePin(third, before: first)
        try await settle([a, b])
        #expect(try await a.library.items().map(\.id) == [third, first, second])

        try await a.library.movePin(first, after: second)
        try await b.library.movePin(third, after: second)
        try await settle([a, b])
        let listed = try await a.library.items()
        #expect(listed == (try await b.library.items()))
        #expect(listed.first?.id == second)
        #expect(listed.map(\.isPinned) == [true, true, true])
    }

    @Test func pinsMadeOfflineOnTwoDevicesEndUpInTheSameOrder() async throws {
        let (_, a, b) = try await pair()
        let first = try await a.library.add("first")
        let second = try await a.library.add("second")
        let both = try await a.library.add("both")
        try await settle([a, b])

        try await a.library.pin(first)
        try await a.library.pin(both)
        try await a.library.setText("edited while pinned elsewhere", of: second)
        try await b.library.pin(second)
        try await b.library.pin(both)
        try await settle([a, b])

        let listed = try await a.library.items()
        #expect(listed == (try await b.library.items()))
        #expect(Set(listed.filter(\.isPinned).map(\.id)) == [first, second, both])
        #expect(try await b.library.item(second).text == "edited while pinned elsewhere")
    }

    @Test func laterEditsTravelInBothDirections() async throws {
        let (_, a, b) = try await pair()
        let id = try await a.library.add("first", tags: ["one"])
        try await settle([a, b])

        try await b.library.setText("second", of: id)
        try await b.library.tag(id, "two")
        try await b.library.untag(id, "one")
        try await settle([a, b])
        #expect(try await a.library.item(id).text == "second")
        #expect(try await a.library.item(id).tags == ["two"])

        try await a.library.setText("third", of: id)
        try await settle([a, b])
        #expect(try await b.library.item(id).text == "third")
        #expect(try await b.library.search("second").isEmpty)
    }

    @Test func editsMadeOfflineOnTwoDevicesBothSurvive() async throws {
        let (_, a, b) = try await pair()
        let id = try await a.library.add("shared middle")
        try await settle([a, b])

        try await a.library.setText("from a. shared middle", of: id)
        try await a.library.tag(id, "a")
        try await b.library.setText("shared middle. from b", of: id)
        try await b.library.tag(id, "b")
        try await settle([a, b])

        let item = try await a.library.item(id)
        #expect(item == (try await b.library.item(id)))
        #expect(item.text == "from a. shared middle. from b")
        #expect(item.tags == ["a", "b"])
        #expect(item == (try await saved(b.library, id)))
    }

    @Test func aDeleteReachesTheOtherDevice() async throws {
        let (cloud, a, b) = try await pair()
        let gone = try await a.library.add("gone")
        let kept = try await a.library.add("kept")
        try await settle([a, b])

        try await b.library.delete(gone)
        try await settle([a, b])
        #expect(try await a.library.items().map(\.id) == [kept])
        #expect(cloud.records.map(\.recordID.recordName) == [kept.rawValue])
        #expect(try await database(b.directory).read { try CloudStore.pendingDeletes($0).count } == 0)
    }

    @Test func aDeleteBeatsAnEditMadeAtTheSameTime() async throws {
        for editorSendsFirst in [false, true] {
            let (cloud, deleter, editor) = try await pair()
            let id = try await deleter.library.add("original")
            try await settle([deleter, editor])

            try await deleter.library.delete(id)
            try await editor.library.setText("edited", of: id)
            if editorSendsFirst {
                try await editor.send()
                try await deleter.fetch()
                #expect(try await deleter.library.items().isEmpty)
                try await deleter.send()
            } else {
                try await deleter.sync()
                try await editor.send()
            }
            try await settle([deleter, editor])

            #expect(try await deleter.library.items().isEmpty)
            #expect(try await editor.library.items().isEmpty)
            #expect(cloud.records.isEmpty)
            #expect(try await deleter.isIdle())
            #expect(try await editor.isIdle())
        }
    }

    @Test func anEditMadeWhileAnUploadIsInFlightIsUploadedToo() async throws {
        let (cloud, a, b) = try await pair()
        let id = try await a.library.add("first")
        let inFlight = try #require(await a.library.cloudRecord(CloudKey.item(id).recordID))

        try await a.library.setText("second", of: id)
        cloud.saveZone(Records.zone)
        let result = cloud.save([inFlight])
        let again = try await a.library.cloudSent(saved: result.saved, failedSaves: result.failures, deleted: [], failedDeletes: [])
        #expect(again.saveRecords == [CloudKey.item(id).recordID])
        #expect(try await a.isIdle() == false)

        try await settle([a, b])
        #expect(try await b.library.item(id).text == "second")
        #expect(try await a.isIdle())
    }

    @Test func anItemDeletedDuringItsFirstUploadIsRemovedFromTheCloud() async throws {
        let (cloud, a, _) = try await pair()
        let id = try await a.library.add("short lived")
        let inFlight = try #require(await a.library.cloudRecord(CloudKey.item(id).recordID))
        try await a.library.delete(id)

        cloud.saveZone(Records.zone)
        let result = cloud.save([inFlight])
        try await a.library.cloudSent(saved: result.saved, failedSaves: result.failures, deleted: [], failedDeletes: [])
        try await a.send()
        #expect(cloud.records.isEmpty)
        #expect(try await a.isIdle())
    }

    @Test func aLocallyDeletedItemDoesNotComeBackOnASaveConflict() async throws {
        let (cloud, a, b) = try await pair()
        let id = try await a.library.add("original")
        try await settle([a, b])

        try await a.library.setText("edited on a", of: id)
        let inFlight = try #require(await a.library.cloudRecord(CloudKey.item(id).recordID))
        try await a.library.delete(id)

        try await b.library.setText("edited on b", of: id)
        try await b.sync()

        let result = cloud.save([inFlight])
        #expect(result.failures.count == 1)
        try await a.library.cloudSent(saved: result.saved, failedSaves: result.failures, deleted: [], failedDeletes: [])
        #expect(try await a.library.items().isEmpty)

        try await settle([a, b])
        #expect(try await a.library.items().isEmpty)
        #expect(try await b.library.items().isEmpty)
        #expect(cloud.records.isEmpty)
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func failedBackgroundUploadSurvivesARelaunch() async throws {
        let (_, a, b) = try await pair()
        let id = try await a.library.add("Saved offline")
        let record = CloudKey.item(id).recordID
        try await a.library.cloudSent(
            saved: [], failedSaves: [(record, CKError(.networkFailure))], deleted: [], failedDeletes: []
        )
        #expect(try await a.library.cloudPending().saveRecords == [record])
        try await a.relaunch()
        try await settle([a, b])
        #expect(try await b.library.items().map(\.id) == [id])
    }

    @Test func workThatWasNotSentSurvivesARelaunch() async throws {
        let (cloud, a, b) = try await pair()
        let synced = try await a.library.add("synced")
        try await settle([a, b])
        let added = try await a.library.add("added before quitting")
        try await a.library.delete(synced)

        try await a.relaunch()
        try await settle([a, b])
        #expect(try await b.library.items().map(\.id) == [added])
        #expect(cloud.records.count == 1)
    }

    @Test func otherRecordsInTheDatabaseAreLeftAlone() async throws {
        let (cloud, a, b) = try await pair()
        cloud.plant(CKRecord(recordType: "Other", recordID: CKRecord.ID(recordName: "x", zoneID: Records.zone)))
        cloud.plant(CKRecord(recordType: RecordKind.item.rawValue, recordID: CKRecord.ID(recordName: "y", zoneID: CKRecordZone.ID(zoneName: "Else"))))
        let id = try await a.library.add("mine")
        try await settle([a, b])
        #expect(try await b.library.items().map(\.id) == [id])
        #expect(cloud.records.count == 2)
    }

    @Test func anUnreadableRecordIsSkippedAndTheRestStillArrive() async throws {
        let (cloud, a, b) = try await pair()
        let garbage = CKRecord(recordType: RecordKind.item.rawValue, recordID: CloudKey.item(Item.ID()).recordID)
        garbage.encryptedValues["doc"] = Data("not a document".utf8)
        cloud.plant(garbage)
        let shapeless = CKRecord(recordType: RecordKind.item.rawValue, recordID: CloudKey.item(Item.ID()).recordID)
        shapeless.encryptedValues["doc"] = try LoroDoc().export(mode: .snapshot)
        cloud.plant(shapeless)

        let id = try await a.library.add("good")
        try await settle([a, b])
        #expect(try await b.library.items().map(\.id) == [id])
        #expect(try await a.library.items().map(\.id) == [id])
    }

    @Test func theZoneBeingDeletedRemovesSyncedItemsAndKeepsNewOnes() async throws {
        let (cloud, a, b) = try await pair()
        let synced = try await a.library.add("synced")
        try await settle([a, b])
        let fresh = try await b.library.add("written after")

        cloud.deleteZone()
        try await b.fetch()
        #expect(try await b.library.items().map(\.id) == [fresh])
        _ = synced

        try await settle([a, b])
        #expect(try await a.library.items().map(\.id) == [fresh])
        #expect(cloud.records.map(\.recordID.recordName) == [fresh.rawValue])
    }

    @Test func resettingEncryptedDataUploadsEverythingAgain() async throws {
        let (cloud, a, _) = try await pair()
        let first = try await a.library.add("one")
        let second = try await a.library.add("two")
        try await settle([a])

        cloud.resetEncryptedData()
        #expect(cloud.records.isEmpty)
        try await settle([a])
        #expect(Set(cloud.records.map(\.recordID.recordName)) == [first.rawValue, second.rawValue])

        let late = try await Device(cloud)
        try await settle([late])
        #expect(try await late.library.items().count == 2)
    }

    @Test func switchingAccountsUploadsNothingFromTheOldAccount() async throws {
        let old = FakeCloud()
        let new = FakeCloud()
        let a = try await Device(old)
        let kept = try await a.library.add("stays on this device")
        let edited = try await a.library.add("will be edited")
        let unsent = try await a.library.add("never reached the old account")
        try await a.library.delete(unsent)
        try await settle([a])
        try await a.library.add("written just before switching")

        try await a.switchAccount(to: new)
        try await settle([a])
        #expect(new.records.isEmpty)
        #expect(!new.hasZone)
        #expect(try await a.library.items().count == 3)
        #expect(old.records.count == 2)

        try await a.library.setText("edited under the new account", of: edited)
        try await settle([a])
        #expect(new.records.map(\.recordID.recordName) == [edited.rawValue])
        _ = kept
    }

    @Test func signingIntoADifferentAccountCountsAsASwitch() async throws {
        let old = FakeCloud()
        let new = FakeCloud()
        let a = try await Device(old)
        try await a.library.add("old account")
        try await settle([a])

        try await a.signIn(to: new)
        try await settle([a])
        #expect(new.records.isEmpty)
        #expect(try await a.library.items().count == 1)
    }

    @Test func signingBackIntoTheSameAccountUploadsWhatChangedMeanwhile() async throws {
        let (cloud, a, b) = try await pair()
        try await a.library.add("before")
        try await settle([a, b])

        let id = try await a.library.add("while signed out")
        try await a.signIn(to: cloud)
        try await settle([a, b])
        #expect(try await b.library.items().map(\.id).contains(id))
        #expect(cloud.records.count == 2)
    }

    @Test func settledDevicesSendNothingMore() async throws {
        let (cloud, a, b) = try await pair()
        let id = try await a.library.add("one")
        try await b.library.add("two")
        try await settle([a, b])
        try await a.library.setText("one, edited", of: id)
        try await settle([a, b])

        let saves = cloud.saves
        try await settle([a, b])
        try await settle([a, b])
        #expect(cloud.saves == saves)
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func aVeryLongNoteTravelsAsAFile() async throws {
        let (cloud, a, b) = try await pair()
        let text = bulk(40_000)
        let id = try await a.library.add(text)
        try await settle([a, b])

        let record = try #require(cloud.records.first)
        #expect(record["file"] is CKAsset)
        #expect((record.encryptedValues["doc"] as Data?) == nil)
        #expect(try await b.library.item(id).text == text)

        try await b.library.setText(text + " and more", of: id)
        try await settle([a, b])
        #expect(try await a.library.item(id).text == text + " and more")
    }

    @Test func changesFromAnotherDeviceRefreshTheScreenAndWaitToBeEmbedded() async throws {
        let (_, a, b) = try await pair()
        try await a.library.add("receipt from the airport")
        try await a.sync()

        try await expect(b.library, signals: true) { try await b.fetch() }
        #expect(try await b.library.waiting() == 1)
        try await expect(b.library, signals: false) { try await b.sync() }
        try await expect(a.library, signals: false) { try await a.sync() }
    }

    @Test func anOpenNoteKeepsItsUnsavedTypingWhenAnotherDevicesChangeArrives() async throws {
        let (_, a, b) = try await pair()
        let id = try await a.library.add("buy milk")
        try await settle([a, b])

        let initial = try #require(try await b.library.state(of: id))
        try await a.library.setText("buy milk and eggs", of: id)
        try await a.sync()
        try await expect(b.library, signals: true) { try await b.fetch() }

        let merged = try await b.library.save("buy milk!", of: id, basedOn: initial.version).text
        #expect(merged.hasPrefix("buy milk") && merged.contains("!") && merged.contains(" and eggs"))
        try await settle([a, b])
        #expect(try await a.library.item(id).text == merged)
    }

    @Test(arguments: [true, false])
    func aDeviceThatMissedMoreThanTwoRewritesTakesTheCloudsVersion(sendsFirst: Bool) async throws {
        let (_, a, b) = try await pair()
        let id = try await a.library.add(bulk(), tags: ["a"])
        try await settle([a, b])

        try await b.library.setText("typed offline " + (try await b.library.item(id).text), of: id)
        var latest = ""
        for _ in 0..<3 {
            latest = bulk()
            try await a.library.setText(latest, of: id)
            try await a.sync()
        }
        if sendsFirst {
            try await b.send()
        } else {
            try await b.fetch()
        }
        try await settle([a, b])

        for device in [a, b] {
            #expect(try await device.library.item(id).text == latest)
            #expect(try await device.library.item(id) == (try await saved(device.library, id)))
            #expect(try await device.library.search("offline").isEmpty)
            #expect(try await device.isIdle())
        }

        try await b.library.setText(latest + " and b carries on", of: id)
        try await a.library.tag(id, "later")
        try await settle([a, b])
        #expect(try await a.library.item(id).text == latest + " and b carries on")
        #expect(try await b.library.item(id).tags == ["a", "later"])
    }

    @Test func twoRewritesAwayAnOfflineEditStillMerges() async throws {
        let (_, a, b) = try await pair()
        let id = try await a.library.add(bulk())
        try await settle([a, b])

        try await b.library.setText("typed offline " + (try await b.library.item(id).text), of: id)
        for _ in 0..<2 {
            try await a.library.setText(bulk(), of: id)
            try await a.sync()
        }
        try await settle([a, b])

        let merged = try await a.library.item(id).text
        #expect(merged.contains("typed offline "))
        #expect(try await b.library.item(id).text == merged)
    }

    @Test func rewritesThatWereNeverUploadedGiveWayToTheCloudsVersion() async throws {
        let (_, a, b) = try await pair()
        let original = bulk()
        let id = try await a.library.add(original)
        try await settle([a, b])

        for _ in 0..<12 {
            try await a.library.setText(bulk(), of: id)
        }
        try await b.library.setText("fixed on b. " + original, of: id)
        try await b.sync()
        try await settle([a, b])

        for device in [a, b] {
            #expect(try await device.library.item(id).text == "fixed on b. " + original)
            #expect(try await device.library.item(id) == (try await saved(device.library, id)))
            #expect(try await device.isIdle())
        }
    }

    @Test func anEditorOnAMuchRewrittenNoteStillKeepsOutsideChanges() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add(bulk())
            var text = ""
            for _ in 0..<12 {
                text = bulk()
                try await library.setText(text, of: id)
            }
            let initial = try #require(try await library.state(of: id))
            try await library.setText("outside change. " + text, of: id)
            #expect(try await library.save(text + " typed", of: id, basedOn: initial.version).text == "outside change. " + text + " typed")
            #expect(try await library.item(id).text == "outside change. " + text + " typed")
        }
    }

    @Test(arguments: 0..<40)
    func devicesEndUpIdenticalWhateverTheOrder(seed: UInt64) async throws {
        var generator = SeededGenerator(seed: seed)
        let cloud = FakeCloud()
        var devices: [Device] = []
        for _ in 0..<3 {
            devices.append(try await Device(cloud))
        }
        let words = ["airport", "receipt", "garden", "dinner", "invoice", "ticket", "soil", "plane"]

        for step in 0..<80 {
            let device = devices[Int.random(in: 0..<3, using: &generator)]
            let existing = try await device.items()
            let word = words[Int.random(in: 0..<words.count, using: &generator)]
            switch Int.random(in: 0..<11, using: &generator) {
            case 0, 1:
                try await device.library.add("\(word) \(step)", tags: [word], at: Self.day.addingTimeInterval(Double(step)))
            case 2, 3:
                guard let item = existing.randomElement(using: &generator) else { continue }
                try await device.library.setText(item.text + " \(word)", of: item.id)
            case 4:
                guard let item = existing.randomElement(using: &generator) else { continue }
                try await device.library.setText("\(word) " + item.text.dropLast(3), of: item.id)
            case 5:
                guard let item = existing.randomElement(using: &generator) else { continue }
                try await device.library.tag(item.id, word)
            case 6:
                guard let item = existing.randomElement(using: &generator), let tag = item.tags.first else { continue }
                try await device.library.untag(item.id, tag)
            case 7:
                guard let item = existing.randomElement(using: &generator), step.isMultiple(of: 3) else { continue }
                try await device.library.delete(item.id)
            case 8:
                try await device.fetch()
            case 9:
                guard let item = existing.last else { continue }
                try await device.library.setText("\(word) " + bulk(40), of: item.id)
            default:
                try await device.sync()
            }
        }
        try await settle(devices)

        let expected = try await devices[0].items()
        for device in devices {
            let items = try await device.items()
            #expect(items == expected)
            #expect(try await device.isIdle())
            for item in items {
                #expect(item == (try await saved(device.library, item.id)))
            }
            let mentioning = expected.filter { item in
                item.text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0.lowercased().hasPrefix("airport") }
            }
            #expect(try await device.library.search("airport").count == min(mentioning.count, 30))
        }
        let made = try await devices[0].library.createdTags().sorted()
        for device in devices {
            #expect(try await device.library.createdTags().sorted() == made)
        }
        let records = Dictionary(grouping: cloud.records, by: \.recordType).mapValues(\.count)
        #expect(records[RecordKind.item.rawValue, default: 0] == expected.count)
        #expect(records[RecordKind.tag.rawValue, default: 0] == made.count)
        #expect(records[RecordKind.link.rawValue, default: 0] == expected.reduce(0) { $0 + $1.tags.count })
    }

    func count(_ cloud: FakeCloud, _ type: String) -> Int {
        cloud.records.filter { $0.recordType == type }.count
    }

    @Test func tagsTravelWhetherOrNotAnythingHasThem() async throws {
        let (cloud, a, b) = try await pair()
        let id = try await a.library.add("a", tags: ["reading"])
        try await a.library.createTag("someday")
        try await settle([a, b])
        #expect(try await b.library.createdTags().sorted() == ["reading", "someday"])
        #expect(try await b.library.item(id).tags == ["reading"])
        #expect((count(cloud, RecordKind.tag.rawValue), count(cloud, RecordKind.link.rawValue)) == (2, 1))

        try await b.library.tag(id, "someday")
        try await b.library.untag(id, "reading")
        try await settle([a, b])
        #expect(try await a.library.item(id).tags == ["someday"])
        #expect(try await a.library.items(tagged: "reading").isEmpty)
        #expect((count(cloud, RecordKind.tag.rawValue), count(cloud, RecordKind.link.rawValue)) == (2, 1))
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func renamingATagSendsOneRecordAndReachesEveryItem() async throws {
        let (cloud, a, b) = try await pair()
        let first = try await a.library.add("a", tags: ["reading"])
        let second = try await a.library.add("b", tags: ["reading"])
        try await settle([a, b])
        let saves = cloud.saves

        try await b.library.renameTag("reading", to: "To Read")
        try await settle([a, b])
        #expect(cloud.saves == saves + 1)
        #expect(try await a.library.item(first).tags == ["to read"])
        #expect(try await a.library.item(second).tags == ["to read"])
        #expect(try await a.library.createdTags() == ["to read"])
        #expect(try await a.library.item(first) == (try await b.library.item(first)))
    }

    @Test func movingATagTravels() async throws {
        let (_, a, b) = try await pair()
        try await a.library.createTag("first", at: Self.day)
        try await a.library.createTag("second", at: Self.day.addingTimeInterval(1))
        try await a.library.createTag("third", at: Self.day.addingTimeInterval(2))
        try await settle([a, b])
        #expect(try await b.library.createdTags() == ["third", "second", "first"])

        try await b.library.moveTag("first", before: "third")
        try await settle([a, b])
        #expect(try await a.library.createdTags() == ["first", "third", "second"])
        #expect(try await b.library.createdTags() == ["first", "third", "second"])

        try await a.library.moveTag("third", after: "second")
        try await settle([a, b])
        #expect(try await a.library.createdTags() == ["first", "second", "third"])
        #expect(try await b.library.createdTags() == ["first", "second", "third"])
    }

    @Test func deletingATagRemovesItEverywhere() async throws {
        let (cloud, a, b) = try await pair()
        let first = try await a.library.add("a", tags: ["reading", "work"])
        let second = try await a.library.add("b", tags: ["reading"])
        try await settle([a, b])

        try await b.library.deleteTag("reading")
        try await settle([a, b])
        #expect(try await a.library.item(first).tags == ["work"])
        #expect(try await a.library.item(second).tags.isEmpty)
        #expect(try await a.library.createdTags() == ["work"])
        #expect((count(cloud, RecordKind.tag.rawValue), count(cloud, RecordKind.link.rawValue)) == (1, 1))
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func theSameTagMadeOnTwoDevicesBecomesOne() async throws {
        let (cloud, a, b) = try await pair()
        let first = try await a.library.add("a", tags: ["reading"])
        let second = try await b.library.add("b", tags: ["Reading"])
        try await a.sync()
        try await settle([a, b])
        try await settle([b, a])

        for device in [a, b] {
            #expect(try await device.library.createdTags() == ["reading"])
            #expect(try await device.library.item(first).tags == ["reading"])
            #expect(try await device.library.item(second).tags == ["reading"])
            #expect(Set(try await device.library.items(tagged: "reading").map(\.id)) == [first, second])
            #expect(try await device.isIdle())
        }
        #expect((count(cloud, RecordKind.tag.rawValue), count(cloud, RecordKind.link.rawValue)) == (1, 2))
    }

    @Test func renamingOntoATagFromAnotherDeviceMergesThem() async throws {
        let (cloud, a, b) = try await pair()
        let first = try await a.library.add("a", tags: ["reading"])
        let second = try await a.library.add("b", tags: ["later"])
        try await settle([a, b])

        try await b.library.renameTag("later", to: "reading")
        try await a.library.tag(second, "work")
        try await settle([a, b])
        for device in [a, b] {
            #expect(try await device.library.createdTags().sorted() == ["reading", "work"])
            #expect(try await device.library.item(first).tags == ["reading"])
            #expect(try await device.library.item(second).tags == ["reading", "work"])
        }
        #expect((count(cloud, RecordKind.tag.rawValue), count(cloud, RecordKind.link.rawValue)) == (2, 3))
    }

    @Test func tagsOfADeletedItemLeaveTheCloudWithIt() async throws {
        let (cloud, a, b) = try await pair()
        let id = try await a.library.add("a", tags: ["reading", "work"])
        try await settle([a, b])
        try await b.library.delete(id)
        try await settle([a, b])
        #expect(try await a.library.items().isEmpty)
        #expect(try await a.library.createdTags().sorted() == ["reading", "work"])
        #expect(cloud.records.map(\.recordType) == [RecordKind.tag.rawValue, RecordKind.tag.rawValue])
        #expect(try await a.isIdle())
        #expect(try await b.isIdle())
    }

    @Test func resettingEncryptedDataUploadsTagsAgain() async throws {
        let (cloud, a, b) = try await pair()
        let id = try await a.library.add("a", tags: ["reading"])
        try await settle([a, b])
        cloud.resetEncryptedData()
        try await settle([a, b])
        #expect(try await b.library.item(id).tags == ["reading"])
        #expect((count(cloud, RecordKind.tag.rawValue), count(cloud, RecordKind.link.rawValue)) == (1, 1))
    }
}

@Suite(.timeLimit(.minutes(1))) struct EditingTests {
    @Test func savingStoresTheTextAndReturnsIt() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk")
            let initial = try #require(try await library.state(of: id))
            #expect(initial.text == "buy milk")

            let first = try await library.save("buy milk and bread", of: id, basedOn: initial.version)
            #expect(first.text == "buy milk and bread")
            #expect(try await library.item(id).text == "buy milk and bread")
            let second = try await library.save("buy bread", of: id, basedOn: first.version)
            #expect(second.text == "buy bread")
            #expect(try await library.item(id) == (try await saved(library, id)))
        }
    }

    @Test func aSaveKeepsWhatChangedSinceTheEditorLastLooked() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("buy milk")
            let initial = try #require(try await library.state(of: id))
            try await library.setText("buy milk and eggs", of: id)

            let merged = try await library.save("buy milk!", of: id, basedOn: initial.version)
            #expect(merged.text.hasPrefix("buy milk") && merged.text.contains("!") && merged.text.contains(" and eggs"))
            #expect(try await library.item(id).text == merged.text)

            try await library.setText(merged.text + " today", of: id)
            let next = try await library.save("buy oat" + merged.text.dropFirst(3), of: id, basedOn: merged.version)
            #expect(next.text == "buy oat" + merged.text.dropFirst(3) + " today")
        }
    }

    @Test func typingOnAfterASaveKeepsWhatThatSaveBroughtIn() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("milk")
            let initial = try #require(try await library.state(of: id))
            let plain = try await library.save("milk, eggs", of: id, basedOn: initial.version)
            #expect(plain.typedVersion == plain.version)

            try await library.setText("bread, milk, eggs", of: id)
            let merged = try await library.save("milk, eggs, tea", of: id, basedOn: plain.version)
            #expect(merged.text == "bread, milk, eggs, tea" && merged.typedVersion != merged.version)
            let more = try await library.save("milk, eggs, tea, jam", of: id, basedOn: merged.typedVersion)
            #expect(more.text == "bread, milk, eggs, tea, jam")
            let fewer = try await library.save("milk, tea, jam", of: id, basedOn: more.typedVersion)
            #expect(fewer.text == "bread, milk, tea, jam")
            #expect(try await library.item(id).text == "bread, milk, tea, jam")
        }
    }

    @Test func savingUnchangedTextBringsInWhatChangedElsewhere() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add(bulk())
            let initial = try #require(try await library.state(of: id))
            try await library.setText(initial.text + " and eggs", of: id)
            let before = try pendingEdits(directory)

            #expect(try await library.save(initial.text, of: id, basedOn: initial.version).text == initial.text + " and eggs")
            #expect(try pendingEdits(directory) == before)
        }
    }

    @Test func twoEditorsOnTheSameNoteBothKeepTheirWork() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("middle")
            let first = try #require(try await library.state(of: id))
            let second = try #require(try await library.state(of: id))

            let savedFirst = try await library.save("start middle", of: id, basedOn: first.version)
            #expect(savedFirst.text == "start middle")
            let savedSecond = try await library.save("middle end", of: id, basedOn: second.version)
            #expect(savedSecond.text == "start middle end")
            #expect(try await library.save("start middle", of: id, basedOn: savedFirst.version).text == "start middle end")
        }
    }

    @Test func editingAnItemThatIsGoneFails() async throws {
        try await withLibrary { library, _ in
            let missing = Item.ID()
            #expect(try await library.state(of: missing) == nil)
            let id = try await library.add("here")
            let initial = try #require(try await library.state(of: id))
            try await library.delete(id)
            await #expect(throws: LibraryError.unknownItem(id)) {
                try await library.save("still typing", of: id, basedOn: initial.version)
            }
        }
    }
}
