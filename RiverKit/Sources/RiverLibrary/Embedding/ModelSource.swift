public import Foundation
public import Gemmbeddings

public struct ModelSource: Sendable {
    public typealias Progress = @Sendable (ModelStore.SetupStep) -> Void
    public typealias Setup = @Sendable (@escaping Progress) async throws -> Void

    public static let hosted = ModelStore.defaultSource

    public var isSetUp: @Sendable () -> Bool
    public var setUp: Setup
    public var load: @Sendable () async throws -> TextEmbedder
    public var loadIfInstalled: @Sendable () async throws -> TextEmbedder?
    public var isSetUpForPictures: @Sendable () -> Bool
    public var setUpPictures: Setup

    public init(
        isSetUp: @escaping @Sendable () -> Bool,
        setUp: @escaping Setup,
        load: @escaping @Sendable () async throws -> TextEmbedder,
        loadIfInstalled: (@Sendable () async throws -> TextEmbedder?)? = nil,
        isSetUpForPictures: @escaping @Sendable () -> Bool = { true },
        setUpPictures: @escaping Setup = { _ in }
    ) {
        self.isSetUp = isSetUp
        self.setUp = setUp
        self.load = load
        self.loadIfInstalled = loadIfInstalled ?? { isSetUp() ? try await load() : nil }
        self.isSetUpForPictures = isSetUpForPictures
        self.setUpPictures = setUpPictures
    }

    public static func gemma(from address: URL = hosted, in directory: URL) -> ModelSource {
        let configuration = Embedder.Configuration(maxLoadedVisionModels: 1, idleUnload: .seconds(300))
        return ModelSource(
            isSetUp: { ModelStore.isReady(TextEmbedder.gemmaUses, in: directory, from: address) },
            setUp: {
                try await ModelStore.prepare(
                    TextEmbedder.gemmaUses, from: address, to: directory, configuration: configuration, progress: $0)
            },
            load: {
                let embedder = try await Embedder.load(from: directory, configuration: configuration)
                return .gemma(embedder, pictures: embedder.isInstalled(.imagesUpTo(.standard)))
            },
            loadIfInstalled: {
                guard let embedder = try await Embedder.loadIfInstalled(
                    for: TextEmbedder.gemmaUses, in: directory, configuration: configuration
                ) else { return nil }
                return .gemma(embedder, pictures: embedder.isInstalled(.imagesUpTo(.standard)))
            },
            isSetUpForPictures: { ModelStore.isReady(TextEmbedder.gemmaPictureUses, in: directory, from: address) },
            setUpPictures: {
                try await ModelStore.prepare(
                    TextEmbedder.gemmaPictureUses, from: address, to: directory, configuration: configuration, progress: $0)
            }
        )
    }
}
