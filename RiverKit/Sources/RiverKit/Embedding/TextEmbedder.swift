public import CoreGraphics
import Foundation
public import Gemmbeddings

public struct TextEmbedder: Sendable {
    public let model: String
    public let maxTokens: Int
    public let minimumScore: Float
    public let margin: Float
    public let minimumPictureScore: Float
    public let autoTagScore: Float
    public let autoTagPictureScore: Float
    public let autoTagSpread: Float
    let countTokens: @Sendable (String) async throws -> Int
    public let embedDocuments: @Sendable ([String]) async throws -> [Result<[Float], any Error>]
    let embedTitledDocuments: @Sendable ([(title: String?, text: String)]) async throws -> [Result<[Float], any Error>]
    let embedQuery: @Sendable (String) async throws -> [Float]
    let embedPictures: (@Sendable ([CGImage]) async throws -> [Result<[Float], any Error>])?
    public let unload: @Sendable () async -> Void

    public init(
        model: String, maxTokens: Int, minimumScore: Float, margin: Float = .infinity, minimumPictureScore: Float? = nil,
        autoTagScore: Float? = nil, autoTagPictureScore: Float? = nil, autoTagSpread: Float = 2.5,
        countTokens: @escaping @Sendable (String) async throws -> Int,
        embedDocuments: @escaping @Sendable ([String]) async throws -> [Result<[Float], any Error>],
        embedTitledDocuments: (@Sendable ([(title: String?, text: String)]) async throws -> [Result<[Float], any Error>])? = nil,
        embedQuery: @escaping @Sendable (String) async throws -> [Float],
        embedPictures: (@Sendable ([CGImage]) async throws -> [Result<[Float], any Error>])? = nil,
        unload: @escaping @Sendable () async -> Void = {}
    ) {
        self.model = model
        self.maxTokens = maxTokens
        self.minimumScore = minimumScore
        self.margin = margin
        let pictureFloor = minimumPictureScore ?? minimumScore
        self.minimumPictureScore = pictureFloor
        self.autoTagScore = autoTagScore ?? (minimumScore + 0.04)
        self.autoTagPictureScore = autoTagPictureScore ?? (pictureFloor + 0.04)
        self.autoTagSpread = autoTagSpread
        self.countTokens = countTokens
        self.embedDocuments = embedDocuments
        self.embedTitledDocuments = embedTitledDocuments ?? { try await embedDocuments($0.map(\.text)) }
        self.embedQuery = embedQuery
        self.embedPictures = embedPictures
        self.unload = unload
    }

    var documentTokens: Int {
        min(Indexer.chunkTokens, maxTokens)
    }

    func relevant(_ matches: [VectorMatch]) -> [VectorMatch] {
        let passing = matches.filter { $0.score >= ($0.isPicture ? minimumPictureScore : minimumScore) }
        guard let best = passing.first?.score else { return [] }
        return passing.filter { $0.score >= best - margin }
    }

    public func fitsOneVector(_ text: String) async throws -> Bool {
        try await countTokens(text) <= documentTokens
    }

    public static let gemmaUses: [Capability] = [.queries, .documentsUpTo(Indexer.chunkTokens)]
    public static let gemmaPictureUses: [Capability] = gemmaUses + [.imagesUpTo(.standard)]

    public static func gemma(_ embedder: Embedder, pictures: Bool = false) -> TextEmbedder {
        var embedPictures: (@Sendable ([CGImage]) async throws -> [Result<[Float], any Error>])?
        if pictures {
            embedPictures = { images in
                try await embedder.embeddings(images.map { Input.image($0, detail: .standard) }).collect()
            }
        }
        return TextEmbedder(
            model: "embeddinggemma-2/\(embedder.dimensions.rawValue)",
            maxTokens: embedder.installedMaxTokens ?? embedder.maxTokens,
            minimumScore: 0.68,
            margin: 0.05,
            minimumPictureScore: 0.64,
            autoTagScore: 0.70,
            autoTagPictureScore: 0.66,
            autoTagSpread: 1.6,
            countTokens: { try await embedder.tokenCount(of: .document($0)) },
            embedDocuments: {
                let inputs = $0.map { Input([.text($0)], prompt: .document(title: nil), truncation: .toLoadedSize) }
                return try await embedder.embeddings(inputs).collect()
            },
            embedTitledDocuments: {
                let inputs = $0.map { Input([.text($0.text)], prompt: .document(title: $0.title), truncation: .toLoadedSize) }
                return try await embedder.embeddings(inputs).collect()
            },
            embedQuery: {
                try await embedder.embed(.query($0))
            },
            embedPictures: embedPictures,
            unload: {
                await embedder.unload()
            }
        )
    }
}
