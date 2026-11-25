import Foundation
public import Gemmbeddings

public struct TextEmbedder: Sendable {
    public let model: String
    public let maxTokens: Int
    public let minimumScore: Float
    let countTokens: @Sendable (String) async throws -> Int
    let embedDocuments: @Sendable ([String]) async throws -> [Result<[Float], any Error>]
    let embedQuery: @Sendable (String) async throws -> [Float]

    public init(
        model: String, maxTokens: Int, minimumScore: Float = 0.25,
        countTokens: @escaping @Sendable (String) async throws -> Int,
        embedDocuments: @escaping @Sendable ([String]) async throws -> [Result<[Float], any Error>],
        embedQuery: @escaping @Sendable (String) async throws -> [Float]
    ) {
        self.model = model
        self.maxTokens = maxTokens
        self.minimumScore = minimumScore
        self.countTokens = countTokens
        self.embedDocuments = embedDocuments
        self.embedQuery = embedQuery
    }

    public static func gemma(_ embedder: Embedder) -> TextEmbedder {
        TextEmbedder(
            model: "embeddinggemma-300m/\(embedder.dimensions.rawValue)",
            maxTokens: embedder.maxTokens,
            countTokens: { try await embedder.tokenCount(of: .document($0)) },
            embedDocuments: { try await embedder.embeddings($0.map { .document($0) }).collect() },
            embedQuery: { try await embedder.embed(.query($0)) }
        )
    }
}
