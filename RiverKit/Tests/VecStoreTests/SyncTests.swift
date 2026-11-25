import CloudKit
import GRDB
import Testing
@testable import VecStore

@Suite struct SyncTests {
    let cloud = FakeCloud()

    @Test func editOnOneDeviceIsSearchableOnAnother() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("Buy groceries"), "tag": .string("home")])])
        try settle([mac, phone])

        let notes = try phone.notes()
        #expect(try notes.get(id: "a") == Document(id: "a", ["title": .string("Buy groceries"), "tag": .string("home")]))
        #expect(try notes.query(filter: .equal("tag", .string("home"))).map(\.id) == ["a"])
        #expect(try notes.query(text: "groceries").map(\.id) == ["a"])
    }

    @Test func recordsArriveBeforeTheAppOpensTheNamespace() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("hello"), "tag": .string("x")])])
        try settle([mac, phone])

        #expect(try phone.db.namespaces() == ["notes"])
        #expect(try phone.notes().query(filter: .equal("tag", .string("x"))).map(\.id) == ["a"])
        #expect(try phone.notes().query(text: "hello").map(\.id) == ["a"])
    }

    @Test func otherRecordTypesInTheDatabaseAreLeftAlone() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        let journal = CKRecordZone.ID(zoneName: "Journal")
        cloud.saveZone(journal)
        let entry = CKRecord(recordType: "Note", recordID: CKRecord.ID(recordName: "n1", zoneID: journal))
        entry["body"] = "# Groceries" as NSString
        #expect(cloud.save([entry]).failures.isEmpty)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")])])
        try settle([mac, phone])

        #expect(try phone.db.namespaces() == ["notes"])
        #expect(try mac.db.namespaces() == ["notes"])
        #expect(cloud.zoneNames == ["Journal", "notes"])
        #expect(cloud.records(in: "Journal").map(\.recordID.recordName) == ["n1"])
    }

    @Test func offlineEditsToDifferentFieldsBothSurvive() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("Groceries"), "tag": .string("home")])])
        try settle([mac, phone])

        try mac.notes().patch([Document(id: "a", ["title": .string("Groceries + milk")])])
        later()
        try phone.notes().patch([Document(id: "a", ["tag": .string("work")])])
        try phone.sync()
        try mac.sync()
        try settle([mac, phone])

        let expected = [Document(id: "a", ["title": .string("Groceries + milk"), "tag": .string("work")])]
        #expect(try mac.documents() == expected)
        #expect(try phone.documents() == expected)
    }

    @Test func offlineEditsToTheSameFieldKeepTheLater() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")])])
        try settle([mac, phone])

        try phone.notes().patch([Document(id: "a", ["title": .string("phone")])])
        later()
        try mac.notes().patch([Document(id: "a", ["title": .string("mac")])])
        try mac.sync()
        try phone.sync()
        try settle([mac, phone])

        #expect(try mac.documents() == [Document(id: "a", ["title": .string("mac")])])
        #expect(try phone.documents() == [Document(id: "a", ["title": .string("mac")])])
    }

    @Test func deleteSyncsAndUpsertRevives() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")])])
        try settle([mac, phone])

        try mac.notes().delete(ids: ["a"])
        try settle([mac, phone])
        #expect(try phone.notes().get(id: "a") == nil)
        #expect(try phone.notes().count() == 0)

        try phone.notes().upsert([Document(id: "a", ["title": .string("back")])])
        try settle([mac, phone])
        #expect(try mac.documents() == [Document(id: "a", ["title": .string("back")])])
    }

    @Test func deleteBeatsAConcurrentEdit() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")])])
        try settle([mac, phone])

        try mac.notes().delete(ids: ["a"])
        later()
        try phone.notes().patch([Document(id: "a", ["title": .string("edited")])])
        try settle([mac, phone])

        #expect(try mac.documents() == [])
        #expect(try phone.documents() == [])
    }

    @Test func editDuringUploadIsNotLost() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")])])

        let id = Records.id(namespace: "notes", document: "a")
        let inFlight = try #require(mac.delegate.record(id))
        mac.queue.changes.saveRecords = []
        later()
        try mac.notes().patch([Document(id: "a", ["tag": .string("x")])])
        let result = cloud.save([inFlight])
        mac.queue.add(try mac.delegate.sent(records: result.saved, failures: result.failures))
        try settle([mac, phone])

        #expect(try phone.documents() == [Document(id: "a", ["title": .string("one"), "tag": .string("x")])])
    }

    @Test func crashBeforeEngineSavedItsQueue() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")])])
        try mac.relaunch()
        try settle([mac, phone])

        #expect(try phone.documents() == [Document(id: "a", ["title": .string("one")])])
    }

    @Test func namespaceDeleteReachesOtherDevices() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")])])
        try settle([mac, phone])

        try mac.db.deleteNamespace("notes")
        try settle([mac, phone])

        #expect(try phone.db.namespaces() == [])
        #expect(cloud.zoneNames == [])
    }

    @Test func namespaceDeletedWhileAnotherDeviceHasPendingEditsFetchFirst() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")])])
        try settle([mac, phone])

        try phone.notes().patch([Document(id: "a", ["title": .string("offline edit")])])
        try mac.db.deleteNamespace("notes")
        try mac.sync()
        try phone.sync()
        try settle([mac, phone])

        #expect(try phone.db.namespaces() == [])
        #expect(try mac.db.namespaces() == [])
        #expect(cloud.zoneNames == [])
    }

    @Test func namespaceDeletedWhileAnotherDeviceHasPendingEditsSendFirst() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")]), Document(id: "b", ["title": .string("two")])])
        try settle([mac, phone])

        try phone.notes().patch([Document(id: "a", ["title": .string("offline edit")])])
        try mac.db.deleteNamespace("notes")
        try mac.sync()
        try phone.send()
        try settle([mac, phone])

        #expect(try phone.db.namespaces() == [])
        #expect(try mac.db.namespaces() == [])
        #expect(cloud.zoneNames == [])
    }

    @Test func deleteThenRecreateWhileOffline() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "old", ["title": .string("old")])])
        try settle([mac, phone])

        try mac.db.deleteNamespace("notes")
        try mac.notes().upsert([Document(id: "new", ["title": .string("new")])])
        try settle([mac, phone])

        #expect(try mac.documents().map(\.id) == ["new"])
        #expect(try phone.documents().map(\.id) == ["new"])
        #expect(cloud.records(in: "notes").map(\.recordID.recordName) == ["new"])
    }

    @Test func recreateAfterTheDeleteWasSent() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "old", ["title": .string("old")])])
        try settle([mac, phone])

        try mac.db.deleteNamespace("notes")
        try mac.send()
        try mac.notes().upsert([Document(id: "new", ["title": .string("new")])])
        try settle([mac, phone])

        #expect(try mac.documents().map(\.id) == ["new"])
        #expect(try phone.documents().map(\.id) == ["new"])
    }

    @Test func accountSwitchSendsNothingFromTheOldAccount() throws {
        let mac = try Device(cloud)
        try mac.notes().upsert([Document(id: "synced", ["title": .string("synced")])])
        try settle([mac])
        try mac.notes().upsert([Document(id: "unsent", ["title": .string("unsent")])])
        try mac.db.deleteNamespace("notes")
        try mac.notes().upsert([Document(id: "kept", ["title": .string("kept")])])

        let other = FakeCloud()
        let phone = try Device(other)
        try phone.notes().upsert([Document(id: "theirs", ["title": .string("theirs")])])
        try mac.switchAccount(to: other)
        try settle([mac, phone])

        #expect(other.records(in: "notes").map(\.recordID.recordName) == ["theirs"])
        #expect(try phone.documents().map(\.id) == ["theirs"])
        #expect(try mac.documents().map(\.id) == ["kept", "theirs"])
        #expect(cloud.zoneNames == ["notes"])
        #expect(mac.isIdle)

        try mac.notes().patch([Document(id: "kept", ["tag": .string("new")])])
        try settle([mac, phone])
        #expect(try phone.documents().map(\.id) == ["kept", "theirs"])
    }

    @Test func signOutThenSignInToAnotherAccountCountsAsASwitch() throws {
        let mac = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")])])
        mac.signOut()
        try mac.notes().upsert([Document(id: "b", ["title": .string("two")])])

        let other = FakeCloud()
        try mac.signIn(to: other)
        try settle([mac])

        #expect(other.zoneNames == [])
        #expect(try mac.documents().map(\.id) == ["a", "b"])
    }

    @Test func signingBackIntoTheSameAccountUploadsEditsMadeWhileSignedOut() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")])])
        try settle([mac, phone])

        mac.signOut()
        try mac.notes().patch([Document(id: "a", ["title": .string("offline")])])
        try mac.notes().upsert([Document(id: "b", ["title": .string("two")])])
        try mac.signIn(to: cloud)
        try settle([mac, phone])

        #expect(try phone.documents() == [Document(id: "a", ["title": .string("offline")]), Document(id: "b", ["title": .string("two")])])
    }

    @Test func removeAttributeClearsItOnEveryDevice() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one"), "tag": .string("x")])])
        try settle([mac, phone])

        try mac.notes().removeAttribute("tag")
        try settle([mac, phone])

        #expect(try phone.documents() == [Document(id: "a", ["title": .string("one")])])
        #expect(try phone.notes().query(filter: .equal("tag", .string("x"))) == [])
    }

    @Test func vectorSearchWorksOnAnotherDevice() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([
            Document(id: "a", ["title": .string("one"), "tag": .string("x"), "embedding": .vector([1, 0, 0])]),
            Document(id: "b", ["title": .string("two"), "tag": .string("y"), "embedding": .vector([0, 1, 0])]),
        ])
        try settle([mac, phone])

        #expect(try nearest(phone.notes(), [0.9, 0.1, 0]) == ["a", "b"])
        #expect(try nearest(phone.notes(), [0.9, 0.1, 0], filter: .equal("tag", .string("y"))) == ["b"])

        try mac.notes().patch([Document(id: "b", ["embedding": .vector([1, 0, 0])])])
        try mac.notes().delete(ids: ["a"])
        try settle([mac, phone])
        #expect(try nearest(phone.notes(), [1, 0, 0]) == ["b"])
        #expect(close(vector(try phone.notes().get(id: "b")), [1, 0, 0]))
    }

    @Test func remoteNamespaceDeleteKeepsVectorsOfUnsentDocuments() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert((0..<150).map { Document(id: "d\($0)", ["embedding": .vector([1, Float($0), 0])]) })
        try settle([mac, phone])

        try phone.notes().upsert([Document(id: "c", ["embedding": .vector([0, 0, 1])])])
        try mac.db.deleteNamespace("notes")
        try mac.send()
        try phone.fetch()
        #expect(try nearest(phone.notes(), [1, 1, 1], limit: 1000) == ["c"])
        #expect(try vectorIndexProblems(phone.db.store) == [])

        try settle([mac, phone])
        #expect(try nearest(mac.notes(), [1, 1, 1], limit: 1000) == ["c"])
        #expect(try nearest(phone.notes(), [1, 1, 1], limit: 1000) == ["c"])
    }

    @Test func badVectorsFromSyncAreIgnored() throws {
        let phone = try Device(cloud)
        try phone.notes().upsert([Document(id: "good", ["embedding": .vector([1, 0, 0])])])
        func record(_ id: String, _ value: DatabaseValue) -> CKRecord {
            Records.record(
                id: Records.id(namespace: "notes", document: id), systemFields: nil,
                attributes: [AttributeRow(name: "embedding", value: value, modifiedAt: 1)]
            )
        }
        try phone.delegate.received(records: [
            record("nan", Data(repeating: 0xff, count: 6).databaseValue),
            record("long", Vectors.pack([100, 0, 0]).databaseValue),
            record("short", Vectors.pack([1, 0]).databaseValue),
            record("text", "hello".databaseValue),
        ])

        #expect(try nearest(phone.notes(), [1, 0, 0], limit: 10) == ["good"])
        #expect(vector(try phone.notes().get(id: "long")) == nil)
        #expect(try vectorIndexProblems(phone.db.store) == [])
    }

    @Test func vectorsArrivingBeforeTheSchemaHasThemAreIndexedLater() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        var withoutEmbedding = notesSchema
        withoutEmbedding.attributes["embedding"] = nil
        _ = try phone.db.namespace("notes", schema: withoutEmbedding)

        try mac.notes().upsert([
            Document(id: "a", ["embedding": .vector([1, 0, 0])]),
            Document(id: "b", ["embedding": .vector([0, 1, 0])]),
        ])
        try settle([mac, phone])
        #expect(throws: SearchDBError.notVector("embedding")) {
            try phone.db.namespace("notes", schema: withoutEmbedding).query(nearest: ("embedding", [1, 0, 0]))
        }
        #expect(try nearest(phone.notes(), [1, 0.1, 0]) == ["a", "b"])

        _ = try phone.db.namespace("notes", schema: withoutEmbedding)
        try mac.notes().patch([Document(id: "a", ["embedding": .vector([0, 0, 1])])])
        try settle([mac, phone])
        #expect(try nearest(phone.notes(), [0, 0.1, 1]) == ["a", "b"])
        #expect(try vectorIndexProblems(phone.db.store) == [])
    }

    @Test func stateIsNotSavedAfterAFailedFetchWrite() throws {
        let mac = try Device(cloud)
        try mac.delegate.saveState(Data([1]))
        mac.delegate.markFetchFailed()
        try mac.delegate.saveState(Data([2]))

        #expect(try mac.db.store.writer.read { try SyncState.load($0) } == Data([1]))
    }

    @Test func keychainResetReuploadsEverything() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")]), Document(id: "b", ["title": .string("two")])])
        try settle([mac, phone])

        cloud.resetEncryptedData()
        try settle([mac, phone])

        #expect(cloud.records(in: "notes").map(\.recordID.recordName) == ["a", "b"])
        #expect(try mac.documents().map(\.id) == ["a", "b"])
        #expect(try phone.documents().map(\.id) == ["a", "b"])
    }

    @Test func settledDevicesSendNothing() throws {
        let mac = try Device(cloud)
        let phone = try Device(cloud)
        try mac.notes().upsert([Document(id: "a", ["title": .string("one")])])
        try phone.notes().upsert([Document(id: "b", ["title": .string("two")])])
        try settle([mac, phone])

        #expect(mac.isIdle)
        #expect(phone.isIdle)
        #expect(try mac.delegate.pending() == QueueChanges())
        #expect(try phone.delegate.pending() == QueueChanges())
        #expect(try mac.documents() == phone.documents())
    }
}
