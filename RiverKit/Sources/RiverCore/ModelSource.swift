import Foundation
import RiverKit

public struct ModelSource: Sendable {
    public typealias Progress = @Sendable (ModelStore.SetupStep) -> Void

    public static let hosted = URL(
        string: "https://huggingface.co/nl1cs/gemmbeddings-text/resolve/2611b78487b89a32da08a1b515c4ebd3c0b58ee7"
    )!

    public var isSetUp: @Sendable () -> Bool
    public var setUp: @Sendable (@escaping Progress) async throws -> Void
    public var load: @Sendable () async throws -> TextEmbedder

    public init(
        isSetUp: @escaping @Sendable () -> Bool,
        setUp: @escaping @Sendable (@escaping Progress) async throws -> Void,
        load: @escaping @Sendable () async throws -> TextEmbedder
    ) {
        self.isSetUp = isSetUp
        self.setUp = setUp
        self.load = load
    }

    public static func gemma(from address: URL = hosted, in directory: URL) -> ModelSource {
        ModelSource(
            isSetUp: { ModelStore.isSetUp(TextEmbedder.gemmaUses, in: directory) },
            setUp: { try await ModelStore.setUp(TextEmbedder.gemmaUses, from: address, to: directory, progress: $0) },
            load: {
                let embedder = try await Embedder.load(from: directory)
                try await embedder.load(.queries)
                return .gemma(embedder)
            }
        )
    }
}
