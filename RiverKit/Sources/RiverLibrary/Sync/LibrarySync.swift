import CloudKit
import Foundation

extension Library {
    nonisolated func cloudPending() async throws -> CloudChanges {
        try await read { try Cloud.pending($0) }
    }

    nonisolated func cloudRecord(_ recordID: CKRecord.ID) async -> CKRecord? {
        do {
            return try await read { try Cloud.record($0, recordID, author: self.author, outbox: self.outbox, location: self.location) }
        } catch {
            log.error(
                "could not prepare \(recordID.recordName, privacy: .public) for upload: \(String(describing: error), privacy: .public)"
            )
            return nil
        }
    }

    @discardableResult
    func cloudReceived(modified: [CKRecord], deleted: [CKRecord.ID]) throws -> CloudChanges {
        let model = embeddingModel
        let pictures = embedsPictures
        try copyMissingFiles(modified)
        return try applyFromCloud {
            try Cloud.received(
                $0, modified: modified, deleted: deleted, author: author, model: model, pictures: pictures, location: location
            )
        }
    }

    @discardableResult
    func cloudSent(
        saved: [CKRecord], failedSaves: [(CKRecord.ID, CKError)], deleted: [CKRecord.ID],
        failedDeletes: [(CKRecord.ID, CKError)]
    ) throws -> CloudChanges {
        for record in saved {
            try? FileManager.default.removeItem(at: outbox.appendingPathComponent(record.recordID.recordName))
        }
        let model = embeddingModel
        let pictures = embedsPictures
        return try applyFromCloud {
            try Cloud.sent(
                $0, saved: saved, failedSaves: failedSaves, deleted: deleted, failedDeletes: failedDeletes,
                author: author, model: model, pictures: pictures, location: location
            )
        }
    }

    @discardableResult
    func cloudSignedIn(_ user: String) throws -> CloudChanges {
        try applyFromCloud { try Cloud.signedIn($0, user) }
    }

    @discardableResult
    func cloudSwitched(to user: String) throws -> CloudChanges {
        try applyFromCloud { try Cloud.switched($0, to: user) }
    }

    @discardableResult
    func cloudZoneDeleted() throws -> CloudChanges {
        try applyFromCloud { try Cloud.zoneDeleted($0) }
    }

    @discardableResult
    func cloudDataReset() throws -> CloudChanges {
        try applyFromCloud { try Cloud.dataReset($0) }
    }

    func cloudSaveState(_ data: Data) throws {
        try write(announcing: false, syncing: false) { try SyncState.save($0, data) }
    }

    nonisolated func cloudOutdated(_ listed: [CloudTag]) async throws -> [CKRecord.ID] {
        try await read { try Cloud.outdated($0, listed) }
    }

    nonisolated func cloudPullToken() async throws -> Data? {
        guard let saved = try? Data(contentsOf: pullToken),
              let stored = try? PropertyListDecoder().decode(PullToken.self, from: saved)
        else { return nil }
        let user = try await read { try SyncState.user($0) }
        return stored.user == user ? stored.token : nil
    }

    nonisolated func cloudSavePullToken(_ token: Data?) async throws {
        guard let token else {
            try? FileManager.default.removeItem(at: pullToken)
            return
        }
        let user = try await read { try SyncState.user($0) }
        try PropertyListEncoder().encode(PullToken(user: user, token: token)).write(to: pullToken, options: .atomic)
    }
}

private struct PullToken: Codable {
    let user: String?
    let token: Data
}
