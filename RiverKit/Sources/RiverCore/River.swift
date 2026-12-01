import Foundation
import Observation
import os
import RiverKit

private let log = Logger(subsystem: "River", category: "River")

@MainActor @Observable
public final class River {
    public enum ModelState: Equatable, Sendable {
        case idle
        case downloading(Double)
        case loading
        case ready
        case failed(String)
    }

    public let library: Library
    public private(set) var model = ModelState.idle

    private let source: ModelSource
    private var preparing: Task<Void, Never>?
    private var addingPictures: Task<Void, Never>?

    public init(directory: URL, model source: ModelSource) throws {
        library = try Library(directory: directory)
        self.source = source
    }

    public convenience init() throws {
        let directory = URL.applicationSupportDirectory.appendingPathComponent("River")
        try self.init(
            directory: directory.appendingPathComponent("library"),
            model: .gemma(in: directory.appendingPathComponent("model"))
        )
    }

    public func prepareModel() async {
        if model == .ready { return }
        if preparing == nil {
            preparing = Task {
                await prepare()
                preparing = nil
            }
        }
        await preparing?.value
    }

    public func enteredBackground() async {
        await library.flushEmbedding()
        if let embedder = await library.embedder {
            await embedder.unload()
        }
    }

    private func prepare() async {
        do {
            if !source.isSetUp() {
                try await setUp()
            }
            model = .loading
            let embedder = try await source.load()
            await library.startEmbedding(with: embedder)
            model = .ready
            if !source.isSetUpForPictures(), addingPictures == nil {
                addingPictures = Task { await addPictures(replacing: embedder) }
            }
        } catch {
            model = .failed(error.localizedDescription)
        }
    }

    private func addPictures(replacing old: TextEmbedder) async {
        defer { addingPictures = nil }
        do {
            try await source.setUpPictures()
            let embedder = try await source.load()
            await library.startEmbedding(with: embedder)
            await old.unload()
        } catch {
            log.error("could not set up pictures: \(String(describing: error), privacy: .public)")
        }
    }

    private func setUp() async throws {
        model = .downloading(0)
        let (steps, step) = AsyncStream.makeStream(of: ModelStore.SetupStep.self)
        let showing = Task {
            for await step in steps {
                switch step {
                case .downloading(let fraction): model = .downloading(fraction)
                case .preparing: model = .loading
                }
            }
        }
        var failure: (any Error)?
        do {
            try await source.setUp { step.yield($0) }
        } catch {
            failure = error
        }
        step.finish()
        await showing.value
        if let failure {
            throw failure
        }
    }
}
