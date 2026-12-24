public import Foundation
public import Gemmbeddings

public struct ModelSource: Sendable {
    public typealias Progress = @Sendable (ModelStore.SetupStep) -> Void
    public typealias Setup = @Sendable (@escaping Progress) async throws -> Void

    public static let hosted = URL(
        string: "https://huggingface.co/nl1cs/gemmbeddings-text/resolve/2611b78487b89a32da08a1b515c4ebd3c0b58ee7"
    )!

    public var isSetUp: @Sendable () -> Bool
    public var setUp: Setup
    public var load: @Sendable () async throws -> TextEmbedder
    public var isSetUpForPictures: @Sendable () -> Bool
    public var setUpPictures: Setup

    public init(
        isSetUp: @escaping @Sendable () -> Bool,
        setUp: @escaping Setup,
        load: @escaping @Sendable () async throws -> TextEmbedder,
        isSetUpForPictures: @escaping @Sendable () -> Bool = { true },
        setUpPictures: @escaping Setup = { _ in }
    ) {
        self.isSetUp = isSetUp
        self.setUp = setUp
        self.load = load
        self.isSetUpForPictures = isSetUpForPictures
        self.setUpPictures = setUpPictures
    }

    public static func gemma(from address: URL = hosted, in directory: URL) -> ModelSource {
        let configuration = Embedder.Configuration(idleUnload: .seconds(300))
        return ModelSource(
            isSetUp: { ModelStore.isReady(TextEmbedder.gemmaUses, in: directory) },
            setUp: {
                try await ModelStore.prepare(
                    TextEmbedder.gemmaUses, from: address, to: directory, configuration: configuration, progress: $0)
            },
            load: {
                let embedder = try await Embedder.load(from: directory, configuration: configuration)
                return .gemma(embedder, pictures: ModelStore.isInstalled(.vision, in: directory))
            },
            isSetUpForPictures: { ModelStore.isReady(TextEmbedder.gemmaPictureUses, in: directory) },
            setUpPictures: {
                try await ModelStore.prepare(
                    TextEmbedder.gemmaPictureUses, from: address, to: directory, configuration: configuration, progress: $0)
            }
        )
    }
}
