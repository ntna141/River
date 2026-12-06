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
    public var isSetUpForPictures: @Sendable () -> Bool
    public var setUpPictures: @Sendable () async throws -> Void

    public init(
        isSetUp: @escaping @Sendable () -> Bool,
        setUp: @escaping @Sendable (@escaping Progress) async throws -> Void,
        load: @escaping @Sendable () async throws -> TextEmbedder,
        isSetUpForPictures: @escaping @Sendable () -> Bool = { true },
        setUpPictures: @escaping @Sendable () async throws -> Void = {}
    ) {
        self.isSetUp = isSetUp
        self.setUp = setUp
        self.load = load
        self.isSetUpForPictures = isSetUpForPictures
        self.setUpPictures = setUpPictures
    }

    #if os(macOS)
    private static let embedsPictures = true
    #else
    private static let embedsPictures = false
    #endif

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
                return .gemma(embedder, pictures: embedsPictures && ModelStore.isInstalled(.vision, in: directory))
            },
            isSetUpForPictures: { !embedsPictures || ModelStore.isReady(TextEmbedder.gemmaPictureUses, in: directory) },
            setUpPictures: {
                try await ModelStore.prepare(
                    TextEmbedder.gemmaPictureUses, from: address, to: directory, configuration: configuration)
            }
        )
    }
}
