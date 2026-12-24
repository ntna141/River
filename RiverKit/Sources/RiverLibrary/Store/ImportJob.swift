package import Foundation
import GRDB

package struct ImportJob: Sendable {
    package enum State: String, Sendable {
        case pending, downloading, processing, waitingForForeground, failed
    }

    package enum Source: Sendable, Equatable {
        case link(URL)
        case image(asset: String)
    }

    package let id: UUID
    package let source: Source
    package let page: Data?
    package let notes: String
    package let tags: [String]
    package let created: Date
    package var updated: Date
    package var state: State
    package var attempts: Int
    package var ticket: UUID
    package var sessionID: String?

    package var isImage: Bool {
        if case .image = source { return true }
        return false
    }

    var originalPath: String { "\(ticket.uuidString)/original" }

    package init(url: URL, page: Data?, notes: String, tags: [String] = []) {
        self.init(source: .link(url), page: page, notes: notes, tags: tags)
    }

    fileprivate init(source: Source, page: Data? = nil, notes: String, tags: [String]) {
        id = UUID()
        self.source = source
        self.page = page
        self.notes = notes
        self.tags = Self.normalised(tags)
        created = Date()
        updated = created
        state = .pending
        attempts = 0
        ticket = UUID()
    }

    fileprivate init(_ row: Row) throws {
        guard let id = UUID(uuidString: row["id"]), let ticket = UUID(uuidString: row["ticket"]),
              let state = State(rawValue: row["state"])
        else { throw CocoaError(.fileReadCorruptFile) }
        self.id = id
        self.ticket = ticket
        sessionID = row["session_id"]
        self.state = state
        if let asset: String = row["image_asset"] {
            source = .image(asset: asset)
        } else if let url = URL(string: row["url"]) {
            source = .link(url)
        } else {
            throw CocoaError(.fileReadCorruptFile)
        }
        page = row["page"]
        notes = row["notes"]
        let storedTags: String? = row["tags"]
        tags = storedTags.flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? []
        created = Date(milliseconds: row["created"])
        updated = Date(milliseconds: row["updated"])
        attempts = row["attempts"]
    }

    private static func normalised(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.map(Tags.normalised).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private var storedTags: String? {
        guard !tags.isEmpty, let data = try? JSONEncoder().encode(tags) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func removeOrphans(_ db: Database, in directory: URL) throws {
        let manager = FileManager.default
        guard let folders = try? manager.contentsOfDirectory(atPath: directory.path) else { return }
        let tickets = Set(try String.fetchAll(db, sql: "SELECT ticket FROM link_downloads"))
        for folder in folders where UUID(uuidString: folder) != nil && !tickets.contains(folder) {
            try? manager.removeItem(at: directory.appending(path: folder))
        }
    }

    func finish(_ db: Database) throws {
        try db.execute(
            sql: "DELETE FROM link_downloads WHERE id = ? AND ticket = ? AND state = 'processing' AND updated = ?",
            arguments: [id.uuidString, ticket.uuidString, updated.milliseconds]
        )
        guard db.changesCount == 1 else { throw CancellationError() }
    }

    func insert(_ db: Database) throws {
        let (address, imageAsset): (String, String?) = switch source {
        case .link(let url): (url.absoluteString, nil)
        case .image(let asset): (originalPath, asset)
        }
        try db.execute(sql: """
            INSERT INTO link_downloads (id, url, page, notes, created, updated, state, attempts, ticket, session_id, image_asset, tags)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [
                id.uuidString, address, page, notes, created.milliseconds,
                updated.milliseconds, state.rawValue, attempts, ticket.uuidString, sessionID, imageAsset, storedTags,
            ])
    }
}

extension Library {
    package func enqueueDownload(_ job: ImportJob) throws {
        try write(syncing: false) { try job.insert($0) }
    }

    func enqueueImages(_ images: [(file: URL, asset: String)], notes: String, tags: [String] = []) throws -> Int {
        var folders: [URL] = []
        do {
            try write(syncing: false) { db in
                for image in images {
                    try Task.checkCancellation()
                    guard try !Items.containsAsset(db, image.asset),
                          try Int.fetchOne(db, sql: "SELECT 1 FROM link_downloads WHERE image_asset = ?",
                                           arguments: [image.asset]) == nil
                    else { continue }
                    let job = ImportJob(source: .image(asset: image.asset), notes: notes, tags: tags)
                    let directory = downloadsDirectory.appending(path: job.ticket.uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    folders.append(directory)
                    try FileManager.default.moveItem(at: image.file, to: downloadsDirectory.appending(path: job.originalPath))
                    try job.insert(db)
                }
            }
            return folders.count
        } catch {
            for directory in folders { try? FileManager.default.removeItem(at: directory) }
            throw error
        }
    }

    func finishImport(_ job: ImportJob) throws {
        try write(syncing: false) { try job.finish($0) }
    }

    nonisolated func nextImage() async throws -> ImportJob? {
        try await read { db in
            try Row.fetchOne(db, sql: """
                SELECT * FROM link_downloads WHERE image_asset IS NOT NULL AND state IN ('pending', 'processing')
                ORDER BY created, rowid LIMIT 1
                """).map(ImportJob.init)
        }
    }

    package nonisolated func downloads() async throws -> [ImportJob] {
        try await read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM link_downloads ORDER BY created, rowid").map(ImportJob.init)
        }
    }

    package nonisolated func download(ticket: UUID) async throws -> ImportJob? {
        try await read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM link_downloads WHERE ticket = ?", arguments: [ticket.uuidString])
                .map(ImportJob.init)
        }
    }

    package func updateDownload(_ job: ImportJob, replacing old: ImportJob) throws {
        try write(syncing: false) { db in
            try db.execute(sql: """
                UPDATE link_downloads SET state = ?, ticket = ?, updated = ?, attempts = ?, session_id = ?
                WHERE id = ? AND state = ? AND ticket = ? AND updated = ?
                """, arguments: [
                    job.state.rawValue, job.ticket.uuidString, job.updated.milliseconds, job.attempts, job.sessionID,
                    old.id.uuidString, old.state.rawValue, old.ticket.uuidString, old.updated.milliseconds,
                ])
            guard db.changesCount == 1 else { throw CancellationError() }
        }
    }

    package func cancelDownload(_ id: UUID) throws {
        try write(syncing: false) { db in
            try db.execute(sql: "DELETE FROM link_downloads WHERE id = ?", arguments: [id.uuidString])
        }
    }
}
