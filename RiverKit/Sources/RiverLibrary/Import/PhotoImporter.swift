public import Foundation
public import Observation
import os

private let photoLog = Logger(subsystem: "River", category: "PhotoImporter")

@MainActor @Observable
public final class PhotoImporter {
    public typealias Photo = @Sendable () async throws -> Data

    public enum State: Equatable, Sendable {
        case idle
        case running(done: Int, total: Int)
        case finished(imported: Int, skipped: Int, failed: Int)
    }

    private enum Staged: Sendable {
        case queued(UUID)
        case duplicate, failed, cancelled
    }

    public private(set) var state = State.idle

    public var isRunning: Bool {
        if case .running = state { true } else { false }
    }

    private let queue: ImportQueue
    private let concurrency: Int
    private var running: Task<Void, Never>?

    public init(queue: ImportQueue, concurrency: Int = 3) {
        self.queue = queue
        self.concurrency = max(1, concurrency)
    }

    public func start(_ photos: [Photo], tags: Set<String> = []) {
        guard running == nil, !photos.isEmpty else { return }
        state = .running(done: 0, total: photos.count)
        running = Task {
            await run(photos, tags: tags.sorted())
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

    private func run(_ photos: [Photo], tags: [String]) async {
        var waiting = photos.makeIterator()
        var (imported, skipped, failed) = (0, 0, 0)
        var jobs: [UUID] = []
        var importing: Task<Void, Never>?

        func show() {
            state = .running(done: imported + skipped + failed, total: photos.count)
        }

        await withTaskGroup(of: Staged.self) { group in
            for _ in 0..<concurrency {
                guard let next = waiting.next() else { break }
                group.addTask { await self.stage(next, tags: tags) }
            }
            for await staged in group {
                switch staged {
                case .queued(let id):
                    jobs.append(id)
                    if importing == nil {
                        importing = Task { [queue] in await queue.resumeFiles() }
                    }
                case .duplicate: skipped += 1
                case .failed: failed += 1
                case .cancelled: break
                }
                show()
                if !Task.isCancelled, let next = waiting.next() {
                    group.addTask { await self.stage(next, tags: tags) }
                }
            }
        }

        await withTaskCancellationHandler {
            let rest = Task { [queue] in await queue.resumeFiles() }
            for id in jobs {
                switch try? await queue.outcome(of: id) {
                case .saved: imported += 1
                case .failed, nil: failed += Task.isCancelled ? 0 : 1
                case .cancelled: break
                }
                show()
            }
            await rest.value
            await importing?.value
        } onCancel: { [queue, jobs] in
            Task {
                for id in jobs { try? await queue.cancel(id) }
            }
        }
        photoLog.info("imported \(imported) photos, skipped \(skipped), failed \(failed)")
        state = .finished(imported: imported, skipped: skipped, failed: failed)
    }

    @concurrent
    private nonisolated func stage(_ photo: Photo, tags: [String]) async -> Staged {
        do {
            try Task.checkCancellation()
            let original = try await photo()
            try Task.checkCancellation()
            return try await queue.stage(original, tags: tags).map(Staged.queued) ?? .duplicate
        } catch is CancellationError {
            return .cancelled
        } catch {
            photoLog.error("could not import a photo: \(String(describing: error), privacy: .public)")
            return .failed
        }
    }
}
