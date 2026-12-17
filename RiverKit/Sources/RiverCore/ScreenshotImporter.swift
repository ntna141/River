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

public struct ScreenshotChanges: Sendable {
    public let candidates: [ScreenshotCandidate]
    public let mark: Data?

    public init(candidates: [ScreenshotCandidate], mark: Data?) {
        self.candidates = candidates
        self.mark = mark
    }
}

public struct ScreenshotReader: Sendable {
    public var list: @Sendable (_ taken: DateInterval?) async throws -> [ScreenshotCandidate]
    public var changes: @Sendable (_ mark: Data?, _ since: Date) async throws -> ScreenshotChanges
    public var load: @Sendable (_ id: String) async throws -> Data

    public init(
        list: @escaping @Sendable (_ taken: DateInterval?) async throws -> [ScreenshotCandidate],
        changes: @escaping @Sendable (_ mark: Data?, _ since: Date) async throws -> ScreenshotChanges,
        load: @escaping @Sendable (_ id: String) async throws -> Data
    ) {
        self.list = list
        self.changes = changes
        self.load = load
    }
}

public struct ScreenshotWatch: Equatable, Sendable {
    public var mark: Data?
    public var since: Date

    public init(mark: Data?, since: Date) {
        self.mark = mark
        self.since = since
    }
}

public struct ScreenshotWatchStore: Sendable {
    public var load: @Sendable () -> ScreenshotWatch?
    public var save: @Sendable (ScreenshotWatch?) -> Void

    public init(load: @escaping @Sendable () -> ScreenshotWatch?, save: @escaping @Sendable (ScreenshotWatch?) -> Void) {
        self.load = load
        self.save = save
    }

    public static let standard = ScreenshotWatchStore(
        load: {
            (UserDefaults.standard.object(forKey: "screenshotImportSince") as? Date).map {
                ScreenshotWatch(mark: UserDefaults.standard.data(forKey: "screenshotImportMark"), since: $0)
            }
        },
        save: { watch in
            UserDefaults.standard.set(watch?.since, forKey: "screenshotImportSince")
            UserDefaults.standard.set(watch?.mark, forKey: "screenshotImportMark")
        }
    )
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

    private enum Source {
        case taken(DateInterval?)
        case changes
    }

    public private(set) var state = State.idle

    public var isRunning: Bool {
        if case .running = state { true } else { false }
    }

    public var isAutomatic: Bool {
        get { watch != nil }
        set {
            guard newValue != isAutomatic else { return }
            keep(newValue ? ScreenshotWatch(mark: nil, since: .now) : nil)
            isCatchUpWanted = false
        }
    }

    private let library: Library
    private let reader: ScreenshotReader
    private let concurrency: Int
    private let store: ScreenshotWatchStore
    private var running: Task<Void, Never>?
    private var claimed: Set<String> = []
    private var isCatchUpWanted = false
    private var watch: ScreenshotWatch?

    public init(
        library: Library, reader: ScreenshotReader, concurrency: Int = 3, store: ScreenshotWatchStore = .standard
    ) {
        self.library = library
        self.reader = reader
        self.concurrency = max(1, concurrency)
        self.store = store
        watch = store.load()
    }

    public func count(taken: DateInterval?) async throws -> Int {
        let known = try await library.importedCloudAssets()
        return try await reader.list(taken).count { !Self.isKnown($0, in: known) }
    }

    public func start(taken: DateInterval?) {
        guard running == nil else { return }
        begin(.taken(taken))
    }

    public func catchUp() {
        guard isAutomatic else { return }
        guard running == nil else {
            isCatchUpWanted = true
            return
        }
        begin(.changes)
    }

    public func catchUpNow() async {
        catchUp()
        await withTaskCancellationHandler {
            await wait()
        } onCancel: {
            Task { @MainActor in self.cancel() }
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

    private func begin(_ source: Source) {
        let before = state
        state = .running(done: 0, total: 0)
        running = Task {
            await run(source, before: before)
            running = nil
            if isCatchUpWanted {
                isCatchUpWanted = false
                catchUp()
            }
        }
    }

    private static func isKnown(_ candidate: ScreenshotCandidate, in cloudAssets: Set<String>) -> Bool {
        candidate.cloudAsset.map(cloudAssets.contains) ?? false
    }

    private func run(_ source: Source, before: State) async {
        let started = Date.now
        let isCatchUp = if case .changes = source { true } else { false }
        let candidates: [ScreenshotCandidate]
        let mark: Data?
        let known: Set<String>
        do {
            let found = switch source {
            case .taken(let taken):
                ScreenshotChanges(candidates: try await reader.list(taken), mark: nil)
            case .changes:
                try await reader.changes(watch?.mark, watch?.since ?? started)
            }
            candidates = found.candidates.sorted { $0.taken > $1.taken }
            mark = found.mark
            known = try await library.importedCloudAssets()
            claimed = try await library.importedAssets()
        } catch is CancellationError {
            state = isCatchUp ? before : .finished(imported: 0, skipped: 0, failed: 0)
            return
        } catch {
            log.error("could not list screenshots: \(String(describing: error), privacy: .public)")
            state = isCatchUp ? before : .failed(error.localizedDescription)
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
        if isCatchUp {
            if isAutomatic, failed == 0, !Task.isCancelled {
                keep(ScreenshotWatch(mark: mark, since: started))
            }
            if imported == 0, failed == 0 {
                state = before
                return
            }
        }
        state = .finished(imported: imported, skipped: skipped, failed: failed)
    }

    private func keep(_ watch: ScreenshotWatch?) {
        self.watch = watch
        store.save(watch)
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
