import Foundation

actor TagProfileCache {
    private struct Snapshot: Codable {
        let version: Int
        let model: String
        let pictures: Bool
        let profiles: [String: AutoTagger.TagProfile]
    }

    private static let version = 1
    private let url: URL

    init(directory: URL) {
        url = directory.appendingPathComponent("tag-profiles.plist")
    }

    func load(for embedder: TextEmbedder) -> [String: AutoTagger.TagProfile] {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? PropertyListDecoder().decode(Snapshot.self, from: data),
              snapshot.version == Self.version, snapshot.model == embedder.model,
              snapshot.pictures == (embedder.embedPictures != nil)
        else { return [:] }
        return snapshot.profiles.filter { id, profile in
            id == profile.id && profile.embeddedCount >= 0 && !profile.query.isEmpty
        }
    }

    func save(_ profiles: [String: AutoTagger.TagProfile], for embedder: TextEmbedder) {
        let snapshot = Snapshot(
            version: Self.version, model: embedder.model, pictures: embedder.embedPictures != nil, profiles: profiles
        )
        do {
            let data = try PropertyListEncoder().encode(snapshot)
            try data.write(to: url, options: .atomic)
        } catch {
            log.error("could not cache tag profiles: \(error.localizedDescription, privacy: .public)")
        }
    }
}
