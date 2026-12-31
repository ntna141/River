import CloudKit
import Foundation
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(2))) struct KeptDataTests {
    @Test(arguments: [false, true]) func anUploadThatMeetsAnEncryptedDataResetKeepsTheLibrary(editsFirst: Bool) async throws {
        let cloud = FakeCloud()
        let device = try await Device(cloud)
        let notes = try await [device.library.add("one", tags: ["trip"]), device.library.add("two"), device.library.add("three")]
        try await settle([device])
        cloud.resetEncryptedData()
        if editsFirst {
            try await device.library.setText("one edited", of: notes[0])
        }
        let reset = CKError(.zoneNotFound, userInfo: [CKErrorUserDidResetEncryptedDataKey: NSNumber(value: true)])
        let changes = try await device.library.cloudSent(
            saved: [], failedSaves: notes.map { (CloudKey.item($0).recordID, reset) }, deleted: [], failedDeletes: []
        )
        #expect(changes.saveZones == [Records.zone])
        #expect(Set(changes.saveRecords).isSuperset(of: notes.map { CloudKey.item($0).recordID }))
        try await settle([device])
        #expect(try await device.items().count == 3)
        #expect(try await device.library.tagInfos().map(\.name) == ["trip"])
        let other = try await Device(cloud)
        try await settle([device, other])
        #expect(try await Set(other.items().map(\.text)) == [editsFirst ? "one edited" : "one", "two", "three"])
    }

    @Test func aDeletedZoneStillClearsWhatWasSynced() async throws {
        let cloud = FakeCloud()
        let device = try await Device(cloud)
        let note = try await device.library.add("one")
        try await settle([device])
        try await device.library.cloudSent(
            saved: [], failedSaves: [(CloudKey.item(note).recordID, CKError(.zoneNotFound))], deleted: [], failedDeletes: []
        )
        #expect(try await device.items().isEmpty)
    }

    @Test func aPictureCopiedToAnotherNoteOutlivesTheFirst() async throws {
        try await withLibrary { library, directory in
            let picture = directory.appending(path: "picture.png")
            try Data("pixels".utf8).write(to: picture)
            let first = try await library.add("Trip\n\n![](image-1.png)", kind: .note, attaching: [
                Attachment(name: "image-1.png", type: "public.png", contents: picture),
            ])
            let second = try await library.add("Other", kind: .note)
            let file = try #require(try await library.files(of: first.item).first)
            let name = try await library.copyPicture(file.id, to: second)
            try await library.setText("Other\n\n\(NotePicture.line(of: name))", of: second)
            try await library.setText("Trip", of: first.item)
            let start = Date()
            try await library.sweepUnusedImages(at: start, deleting: true)
            try await library.sweepUnusedImages(at: start.addingTimeInterval(31 * 24 * 60 * 60), deleting: true)
            #expect(try await library.files(of: first.item).isEmpty)
            let kept = try #require(try await library.files(of: second).first)
            #expect(kept.name == name)
            guard case .local(let url, _) = kept.contents else {
                Issue.record("the copy has no file")
                return
            }
            #expect(try Data(contentsOf: url) == Data("pixels".utf8))
        }
    }

    @Test func aSyncFailureSaysWhatToDo() {
        #expect(SyncFailure.reason(for: CKError(.notAuthenticated)).contains("Sign in to iCloud"))
        let full = CKError(.partialFailure, userInfo: [
            CKPartialErrorsByItemIDKey: [
                CKRecord.ID(recordName: "a"): CKError(.batchRequestFailed), CKRecord.ID(recordName: "b"): CKError(.quotaExceeded),
            ] as [AnyHashable: Error],
        ])
        #expect(SyncFailure.reason(for: full) == "Your iCloud storage is full.")
    }
}
