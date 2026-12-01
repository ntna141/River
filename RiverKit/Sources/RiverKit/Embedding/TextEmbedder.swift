import Foundation
public import Gemmbeddings

public struct TextEmbedder: Sendable {
    public let model: String
    public let maxTokens: Int
    public let minimumScore: Float
    public let margin: Float
    let countTokens: @Sendable (String) async throws -> Int
    public let embedDocuments: @Sendable ([String]) async throws -> [Result<[Float], any Error>]
    let embedQuery: @Sendable (String) async throws -> [Float]
    public let unload: @Sendable () async -> Void

    public init(
        model: String, maxTokens: Int, minimumScore: Float, margin: Float = .infinity,
        countTokens: @escaping @Sendable (String) async throws -> Int,
        embedDocuments: @escaping @Sendable ([String]) async throws -> [Result<[Float], any Error>],
        embedQuery: @escaping @Sendable (String) async throws -> [Float],
        unload: @escaping @Sendable () async -> Void = {}
    ) {
        self.model = model
        self.maxTokens = maxTokens
        self.minimumScore = minimumScore
        self.margin = margin
        self.countTokens = countTokens
        self.embedDocuments = embedDocuments
        self.embedQuery = embedQuery
        self.unload = unload
    }

    var documentTokens: Int {
        min(Indexer.chunkTokens, maxTokens)
    }

    func relevant(_ matches: [VectorMatch]) -> [VectorMatch] {
        guard let best = matches.first?.score else { return [] }
        return matches.filter { $0.score >= max(minimumScore, best - margin) }
    }

    public func fitsOneVector(_ text: String) async throws -> Bool {
        try await countTokens(text) <= documentTokens
    }

    public static let gemmaUses: [Capability] = [.queries, .documentsUpTo(Indexer.chunkTokens)]

    public static func gemma(_ embedder: Embedder) -> TextEmbedder {
        TextEmbedder(
            model: "embeddinggemma-2/\(embedder.dimensions.rawValue)",
            maxTokens: embedder.maxTokens,
            minimumScore: 0.68,
            margin: 0.05,
            countTokens: { try await embedder.tokenCount(of: .document($0)) },
            embedDocuments: {
                let inputs = $0.map { Input([.text($0)], prompt: .document(title: nil), truncation: .toLoadedSize) }
                return try await embedder.embeddings(inputs).collect()
            },
            embedQuery: {
                try await embedder.embed(.query($0))
            },
            unload: {
                await embedder.unload()
            }
        )
    }
}
