package import Foundation
import GRDB

package struct ImportJob: Sendable {
    package enum State: String, Sendable {
        case pending, downloading, processing, waitingForForeground, failed
    }

    package enum Source: Sendable, Equatable {
        case link(URL)
        case file(asset: String, name: String?)
    }

    package enum Step: Sendable {
        case everything, saving, reading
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
    package var step = Step.everything

    package var isFile: Bool {
        if case .file = source { return true }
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
            source = .file(asset: asset, name: row["file_name"])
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
        let change = step == .saving ? "UPDATE link_downloads SET state = 'pending', attempts = 0" : "DELETE FROM link_downloads"
        try db.execute(
            sql: "\(change) WHERE id = ? AND ticket = ? AND state = 'processing' AND updated = ?",
            arguments: [id.uuidString, ticket.uuidString, updated.milliseconds]
        )
        guard db.changesCount == 1 else { throw CancellationError() }
    }

    func insert(_ db: Database) throws {
        let (address, asset, name): (String, String?, String?) = switch source {
        case .link(let url): (url.absoluteString, nil, nil)
        case .file(let asset, let name): (originalPath, asset, name)
        }
        try db.execute(sql: """
            INSERT INTO link_downloads (id, url, page, notes, created, updated, state, attempts, ticket, session_id, image_asset, file_name, tags)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [
                id.uuidString, address, page, notes, created.milliseconds,
                updated.milliseconds, state.rawValue, attempts, ticket.uuidString, sessionID, asset, name, storedTags,
            ])
    }
}

extension Library {
    package func enqueueDownload(_ job: ImportJob) throws {
        try write(syncing: false) { try job.insert($0) }
    }

    func enqueueFiles(_ files: [(original: ImportQueue.Original, asset: String)], notes: String, tags: [String] = []) throws -> [UUID] {
        var added: [UUID] = []
        var folders: [URL] = []
        var replaced: [String] = []
        do {
            try write(syncing: false) { db in
                for (original, asset) in files {
                    try Task.checkCancellation()
                    replaced += try String.fetchAll(
                        db, sql: "DELETE FROM link_downloads WHERE image_asset = ? AND state = 'failed' RETURNING ticket", arguments: [asset]
                    )
                    guard try !Items.containsAsset(db, asset),
                          try Int.fetchOne(db, sql: "SELECT 1 FROM link_downloads WHERE image_asset = ?", arguments: [asset]) == nil
                    else { continue }
                    let job = ImportJob(source: .file(asset: asset, name: original.name), notes: notes, tags: tags)
                    let directory = downloadsDirectory.appending(path: job.ticket.uuidString)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    folders.append(directory)
                    try FileManager.default.moveItem(at: original.file, to: downloadsDirectory.appending(path: job.originalPath))
                    try job.insert(db)
                    added.append(job.id)
                }
            }
            for ticket in replaced { try? FileManager.default.removeItem(at: downloadsDirectory.appending(path: ticket)) }
            return added
        } catch {
            for directory in folders { try? FileManager.default.removeItem(at: directory) }
            throw error
        }
    }

    func finishImport(_ job: ImportJob) throws {
        try write(syncing: false) { try job.finish($0) }
    }

    func finishImport(_ job: ImportJob, words: String, ofAsset asset: String) throws {
        try write { db in
            if !words.isEmpty, let unread = try PhotoImport.unread(db, asset: asset) {
                try change(db, unread.picture.item) {
                    try $0.setFileText(unread.record.note(words), of: unread.picture.id, page: 0)
                }
            }
            try job.finish(db)
        }
    }

    nonisolated func nextFile() async throws -> ImportJob? {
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
