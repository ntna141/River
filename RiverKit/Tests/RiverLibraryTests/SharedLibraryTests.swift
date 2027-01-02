import Foundation
import GRDB
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct SharedLibraryTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("river-shared-\(UUID().uuidString)")
    private var local: URL { root.appending(path: "private/River/library") }
    private var shared: SharedLibrary { SharedLibrary(container: root.appending(path: "group")) }

    @Test func backgroundAccessEndsAfterTheLastTaskAndRollsBackInterruptedWrites() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.observesSuspensionNotifications = true
        let pool = try DatabasePool(path: root.appending(path: "test.sqlite").path, configuration: configuration)
        let access = DatabaseAccess()
        defer { access.setForeground(true) }
        let first = access.begin()
        let last = access.begin()
        access.setForeground(false)
        first()
        first()
        try pool.write { try $0.execute(sql: "CREATE TABLE notes (id INTEGER)") }
        #expect(throws: DatabaseError.self) {
            try pool.write { db in
                try db.execute(sql: "INSERT INTO notes VALUES (1)")
                last()
                try db.execute(sql: "INSERT INTO notes VALUES (2)")
            }
        }
        #expect(throws: DatabaseError.self) {
            try pool.write { try $0.execute(sql: "INSERT INTO notes VALUES (3)") }
        }
        let next = access.begin()
        try pool.write { try $0.execute(sql: "INSERT INTO notes VALUES (4)") }
        access.setForeground(true)
        next()
        try pool.write { try $0.execute(sql: "INSERT INTO notes VALUES (5)") }
        #expect(try pool.read { try Int.fetchAll($0, sql: "SELECT id FROM notes ORDER BY id") } == [4, 5])
    }

    @Test func movesTheLibraryOnceAndLeavesTheModelPrivate() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let item: Item.ID
        let file: FileID
        let model = local.deletingLastPathComponent().appending(path: "model")
        do {
            let library = try Library(directory: local)
            item = try await library.add("before", tags: ["saved"])
            file = try await library.addFile(to: item, name: "image", type: "public.data", contents: source(in: root, "image"))
            try await library.cloudSavePullToken(Data([1, 2]))
            try Data([3]).write(to: model)
        }
        let directory = try shared.prepare(migrating: local)
        #expect(!FileManager.default.fileExists(atPath: local.path))
        #expect(try Data(contentsOf: model) == Data([3]))
        #expect(try shared.prepare(migrating: local) == directory)
        let moved = try Library(directory: directory)
        #expect(try await moved.item(item).tags == ["saved"])
        #expect(try await moved.item(item).text == "before")
        #expect(try Data(contentsOf: moved.location(file)) == Data("image".utf8))
        #expect(try await moved.cloudPullToken() == Data([1, 2]))
        #expect(try await moved.cloudPending().saveRecords.contains(CloudKey.item(item).recordID))
    }

    @Test func movesCommittedChangesStillInTheWriteAheadLog() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appending(path: "original")
        let library = try Library(directory: original)
        let item = try await library.add("in the log")
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: original, to: local)
        let wal = try Data(contentsOf: local.appending(path: "store.sqlite-wal"))
        try #require(wal.count > 32)
        let directory = try shared.prepare(migrating: local)
        #expect(try Data(contentsOf: directory.appending(path: "store.sqlite-wal")) == wal)
        let moved = try Library(directory: directory)
        #expect(try await moved.item(item).text == "in the log")
        #expect(try await library.item(item).text == "in the log")
    }

    @Test func neverOverwritesAnotherLibrary() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in [local, shared.directory] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(folder.path.utf8).write(to: folder.appending(path: "store.sqlite"))
        }
        #expect(throws: SharedLibrary.Failure.conflict) { try shared.prepare(migrating: local) }
        for folder in [local, shared.directory] {
            #expect(try Data(contentsOf: folder.appending(path: "store.sqlite")) == Data(folder.path.utf8))
        }
    }

    @Test func extensionCannotCreateOrMigrateTheLibrary() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(throws: SharedLibrary.Failure.needsApp) { try shared.openForExtension() }
        #expect(!FileManager.default.fileExists(atPath: shared.directory.path))
        let directory = try shared.prepare(migrating: local)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let pool = try DatabasePool(path: directory.appending(path: "store.sqlite").path)
        try Schema.migrator.migrate(pool, upTo: "library")
        #expect(throws: SharedLibrary.Failure.needsApp) { try shared.openForExtension() }
        #expect(try !pool.read(Schema.migrator.hasCompletedMigrations))
        _ = try Library(directory: directory)
        _ = try shared.openForExtension()
    }

    @Test func extensionCanQueueAfterTheAppUpgradesAnExistingLibrary() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = try shared.prepare(migrating: local)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let pool = try DatabasePool(path: directory.appending(path: "store.sqlite").path)
        try Schema.migrator.migrate(pool, upTo: "asset")
        #expect(throws: SharedLibrary.Failure.needsApp) { try shared.openForExtension() }
        let app = try Library(directory: directory)
        let writer = try shared.openForExtension()
        let job = ImportJob(url: URL(string: "https://example.org")!, page: nil, notes: "Saved locally")
        try await writer.enqueueDownload(job)
        #expect(try await app.downloads().map(\.id) == [job.id])
        #expect(try await app.items().isEmpty)
        #expect(try await app.cloudPending().saveRecords.isEmpty)
    }

    @Test func upgradingKeepsDownloadsWithNoRecordedSession() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = try shared.prepare(migrating: local)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let pool = try DatabasePool(path: directory.appending(path: "store.sqlite").path)
        try Schema.migrator.migrate(pool, upTo: "20261217222047_link_downloads")
        let ticket = UUID()
        try await pool.write { db in
            try db.execute(sql: """
                INSERT INTO link_downloads (id, url, notes, created, updated, state, attempts, ticket)
                VALUES (?, 'https://example.org', 'Still here', 1, 1, 'downloading', 1, ?)
                """, arguments: [UUID().uuidString, ticket.uuidString])
        }
        let app = try Library(directory: directory)
        let job = try #require(try await app.download(ticket: ticket))
        #expect(job.sessionID == nil && job.state == .downloading)
        #expect(job.notes == "Still here")
    }

    @Test func reopeningRemovesOnlyAbandonedDownloadFiles() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = try shared.prepare(migrating: local)
        let job = ImportJob(url: URL(string: "https://example.org")!, page: nil, notes: "")
        let active = directory.appending(path: "downloads").appending(path: job.ticket.uuidString)
        let abandoned = directory.appending(path: "downloads").appending(path: UUID().uuidString)
        do {
            let library = try Library(directory: directory)
            try await library.enqueueDownload(job)
            for folder in [active, abandoned] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
        }
        _ = try shared.openForExtension()
        #expect(FileManager.default.fileExists(atPath: abandoned.path))
        _ = try Library(directory: directory)
        #expect(FileManager.default.fileExists(atPath: active.path))
        #expect(!FileManager.default.fileExists(atPath: abandoned.path))
    }

    @Test func extensionPreservesActiveFilesAndAppPicksUpWrites() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try Library(directory: shared.prepare(migrating: local))
        let upload = try source(in: await app.outbox, "upload")
        let copying = try source(in: shared.directory.appending(path: "files"), "copying")
        let writer = try shared.openForExtension()
        #expect(try Data(contentsOf: upload) == Data("upload".utf8))
        #expect(try Data(contentsOf: copying) == Data("copying".utf8))
        let (changes, signal) = AsyncStream.makeStream(of: CloudChanges.self)
        await app.observeSync { signal.yield($0) }
        let added = try await writer.add("shared", kind: .doc, attaching: Attachment(name: "a", type: "public.data", contents: copying))
        try await expect(app, signals: true) { try await app.refreshSharedChanges() }
        signal.finish()
        var queued = changes.makeAsyncIterator()
        #expect(await queued.next()?.saveRecords.contains(CloudKey.item(added.item).recordID) == true)
        #expect(try await app.item(added.item).text == "shared")
        #expect(try Data(contentsOf: app.location(added.file)) == Data("copying".utf8))
        try await app.add("local")
        try await expect(app, signals: false) { try await app.refreshSharedChanges() }
    }

    @Test func twoWritersShareTheSameDatabase() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let app = try Library(directory: shared.prepare(migrating: local))
        let writer = try shared.openForExtension()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for library in [app, writer] {
                group.addTask {
                    for number in 0..<20 {
                        try await library.add("entry \(number)")
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(try await app.items().count == 40)
        #expect(try await writer.items().count == 40)
    }
}
