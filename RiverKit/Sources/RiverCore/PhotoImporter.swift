import Foundation
import Observation
import os
import RiverKit

private let log = Logger(subsystem: "River", category: "PhotoImporter")

@MainActor @Observable
public final class PhotoImporter {
    public typealias Photo = @Sendable () async throws -> Data

    public enum State: Equatable, Sendable {
        case idle
        case running(done: Int, total: Int)
        case finished(imported: Int, skipped: Int, failed: Int)
    }

    private enum Outcome: Sendable {
        case imported, skipped, failed, cancelled
    }

    public private(set) var state = State.idle

    public var isRunning: Bool {
        if case .running = state { true } else { false }
    }

    private let library: Library
    private let concurrency: Int
    private var running: Task<Void, Never>?
    private var claimed: Set<String> = []

    public init(library: Library, concurrency: Int = 3) {
        self.library = library
        self.concurrency = max(1, concurrency)
    }

    public func start(_ photos: [Photo]) {
        guard running == nil, !photos.isEmpty else { return }
        state = .running(done: 0, total: photos.count)
        running = Task {
            await run(photos)
            running = nil
        }
    }

    public func cancel() {
        running?.cancel()
    }

    public func wait() async {
        while let running {
            await running.value
        }
    }

    private func run(_ photos: [Photo]) async {
        do {
            claimed = try await library.importedAssets()
        } catch {
            log.error("could not read what is already imported: \(String(describing: error), privacy: .public)")
            state = .finished(imported: 0, skipped: 0, failed: photos.count)
            return
        }

        var waiting = photos.makeIterator()
        var (imported, skipped, failed) = (0, 0, 0)

        await withTaskGroup(of: Outcome.self) { group in
            for _ in 0..<concurrency {
                guard let next = waiting.next() else { break }
                group.addTask { await self.bring(next) }
            }
            for await outcome in group {
                switch outcome {
                case .imported: imported += 1
                case .skipped: skipped += 1
                case .failed: failed += 1
                case .cancelled: break
                }
                state = .running(done: imported + skipped + failed, total: photos.count)
                if !Task.isCancelled, let next = waiting.next() {
                    group.addTask { await self.bring(next) }
                }
            }
        }
        claimed = []
        log.info("imported \(imported) photos, skipped \(skipped), failed \(failed)")
        state = .finished(imported: imported, skipped: skipped, failed: failed)
    }

    private func claim(_ asset: String) -> Bool {
        claimed.insert(asset).inserted
    }

    @concurrent
    private nonisolated func bring(_ photo: Photo) async -> Outcome {
        do {
            try Task.checkCancellation()
            let original = try await photo()
            try Task.checkCancellation()
            guard await claim(PhotoImport.key(of: original)) else { return .skipped }
            try await PhotoImport.store(try await PhotoImport.prepare(original), in: library)
            return .imported
        } catch is CancellationError {
            return .cancelled
        } catch {
            log.error("could not import a photo: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }
}
