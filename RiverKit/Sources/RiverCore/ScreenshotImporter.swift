import Foundation
import Observation
import os
import RiverKit

private let log = Logger(subsystem: "River", category: "ScreenshotImporter")

public struct ScreenshotCandidate: Hashable, Sendable {
    public let id: String
    public let taken: Date
    public let cloudAsset: String?

    public init(id: String, taken: Date, cloudAsset: String?) {
        self.id = id
        self.taken = taken
        self.cloudAsset = cloudAsset
    }
}

public struct ScreenshotReader: Sendable {
    public var list: @Sendable (_ taken: DateInterval?) async throws -> [ScreenshotCandidate]
    public var load: @Sendable (_ id: String) async throws -> Data

    public init(
        list: @escaping @Sendable (_ taken: DateInterval?) async throws -> [ScreenshotCandidate],
        load: @escaping @Sendable (_ id: String) async throws -> Data
    ) {
        self.list = list
        self.load = load
    }
}

@MainActor @Observable
public final class ScreenshotImporter {
    public enum State: Equatable, Sendable {
        case idle
        case running(done: Int, total: Int)
        case finished(imported: Int, skipped: Int, failed: Int)
        case failed(String)
    }

    private enum Outcome: Sendable {
        case imported, skipped, failed, cancelled
    }

    public private(set) var state = State.idle

    public var isRunning: Bool {
        if case .running = state { true } else { false }
    }

    private let library: Library
    private let reader: ScreenshotReader
    private let concurrency: Int
    private var running: Task<Void, Never>?
    private var claimed: Set<String> = []

    public init(library: Library, reader: ScreenshotReader, concurrency: Int = 3) {
        self.library = library
        self.reader = reader
        self.concurrency = max(1, concurrency)
    }

    public func count(taken: DateInterval?) async throws -> Int {
        let known = try await library.importedCloudAssets()
        return try await reader.list(taken).count { !Self.isKnown($0, in: known) }
    }

    public func start(taken: DateInterval?) {
        guard running == nil else { return }
        state = .running(done: 0, total: 0)
        running = Task {
            await run(taken)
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

    private static func isKnown(_ candidate: ScreenshotCandidate, in cloudAssets: Set<String>) -> Bool {
        candidate.cloudAsset.map(cloudAssets.contains) ?? false
    }

    private func run(_ taken: DateInterval?) async {
        let candidates: [ScreenshotCandidate]
        let known: Set<String>
        do {
            candidates = try await reader.list(taken).sorted { $0.taken > $1.taken }
            known = try await library.importedCloudAssets()
            claimed = try await library.importedAssets()
        } catch is CancellationError {
            state = .finished(imported: 0, skipped: 0, failed: 0)
            return
        } catch {
            log.error("could not list screenshots: \(String(describing: error), privacy: .public)")
            state = .failed(error.localizedDescription)
            return
        }

        var waiting = candidates.filter { !Self.isKnown($0, in: known) }.makeIterator()
        var (imported, failed) = (0, 0)
        var skipped = candidates.count { Self.isKnown($0, in: known) }
        state = .running(done: skipped, total: candidates.count)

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
                state = .running(done: imported + skipped + failed, total: candidates.count)
                if !Task.isCancelled, let next = waiting.next() {
                    group.addTask { await self.bring(next) }
                }
            }
        }
        claimed = []
        log.info("imported \(imported) screenshots, skipped \(skipped), failed \(failed)")
        state = .finished(imported: imported, skipped: skipped, failed: failed)
    }

    private func claim(_ asset: String) -> Bool {
        claimed.insert(asset).inserted
    }

    @concurrent
    private nonisolated func bring(_ candidate: ScreenshotCandidate) async -> Outcome {
        do {
            try Task.checkCancellation()
            let original = try await reader.load(candidate.id)
            try Task.checkCancellation()
            guard await claim(ScreenshotImport.key(of: original)) else { return .skipped }
            let prepared = try await ScreenshotImport.prepare(
                original, taken: candidate.taken, cloudAsset: candidate.cloudAsset
            )
            try await ScreenshotImport.store(prepared, in: library)
            return .imported
        } catch is CancellationError {
            return .cancelled
        } catch {
            log.error("could not import a screenshot: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }
}
