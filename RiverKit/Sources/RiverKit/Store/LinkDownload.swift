package import Foundation
import GRDB

package struct LinkDownload: Sendable {
    package enum State: String, Sendable {
        case pending, downloading, processing, waitingForForeground, failed
    }

    package let id: UUID
    package let url: URL
    package let page: Data?
    package let notes: String
    package let created: Date
    package var updated: Date
    package var state: State
    package var attempts: Int
    package var ticket: UUID
    package var sessionID: String?

    package init(url: URL, page: Data?, notes: String) {
        id = UUID()
        self.url = url
        self.page = page
        self.notes = notes
        created = Date()
        updated = created
        state = .pending
        attempts = 0
        ticket = UUID()
    }

    fileprivate init(_ row: Row) throws {
        guard let id = UUID(uuidString: row["id"]), let ticket = UUID(uuidString: row["ticket"]),
              let url = URL(string: row["url"]), let state = State(rawValue: row["state"])
        else { throw CocoaError(.fileReadCorruptFile) }
        self.id = id
        self.ticket = ticket
        sessionID = row["session_id"]
        self.url = url
        self.state = state
        page = row["page"]
        notes = row["notes"]
        created = Date(milliseconds: row["created"])
        updated = Date(milliseconds: row["updated"])
        attempts = row["attempts"]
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
}

extension Library {
    package func enqueueDownload(_ job: LinkDownload) throws {
        try write(syncing: false) { db in
            try db.execute(sql: """
                INSERT INTO link_downloads (id, url, page, notes, created, updated, state, attempts, ticket, session_id)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [
                    job.id.uuidString, job.url.absoluteString, job.page, job.notes, job.created.milliseconds,
                    job.updated.milliseconds, job.state.rawValue, job.attempts, job.ticket.uuidString, job.sessionID,
                ])
        }
    }

    package nonisolated func downloads() async throws -> [LinkDownload] {
        try await read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM link_downloads ORDER BY created, rowid").map(LinkDownload.init)
        }
    }

    package nonisolated func download(ticket: UUID) async throws -> LinkDownload? {
        try await read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM link_downloads WHERE ticket = ?", arguments: [ticket.uuidString])
                .map(LinkDownload.init)
        }
    }

    package func updateDownload(_ job: LinkDownload, replacing old: LinkDownload) throws {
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
