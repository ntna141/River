import Foundation

actor Indexer {
    static let batch = 64
    static let chunkTokens = 500

    private struct Piece {
        let filePage: FilePage?
        let start: Int
        let end: Int
        let text: String
        let fingerprint: Data
        let vector: Data?
    }

    nonisolated let embedder: TextEmbedder
    private weak var library: Library?
    private let quiet: TimeInterval
    private let whileOpen: TimeInterval
    private let counts: TokenCounts
    private let wakes: AsyncStream<Void>
    private let wake: AsyncStream<Void>.Continuation
    private var pass: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var listening: [Task<Void, Never>] = []

    init(library: Library, embedder: TextEmbedder, quiet: Duration, whileOpen: Duration = .seconds(60)) {
        self.library = library
        self.embedder = embedder
        self.quiet = Self.seconds(quiet)
        self.whileOpen = Self.seconds(whileOpen)
        counts = TokenCounts(embedder.countTokens)
        (wakes, wake) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    deinit {
        timer?.cancel()
        for task in listening {
            task.cancel()
        }
    }

    func start(listeningTo updates: AsyncStream<Void>) {
        listening.append(Task(priority: .background) { [wake] in
            for await _ in updates {
                wake.yield()
            }
            wake.finish()
        })
        listening.append(Task(priority: .background) { [weak self, wakes] in
            for await _ in wakes {
                await self?.run(quiet: self?.quiet ?? 0)
                await self?.wakeWhenTheNextItemSettles()
            }
        })
    }

    func stop() {
        wake.finish()
        timer?.cancel()
        pass?.cancel()
        for task in listening {
            task.cancel()
        }
    }

    func flush() async {
        await run(quiet: 0)
    }

    func wakeUp() {
        wake.yield()
    }

    private func run(quiet: TimeInterval) async {
        let previous = pass
        let next = Task(priority: .background) { [weak self] in
            await previous?.value
            while !Task.isCancelled, await self?.embedPending(quiet: quiet) ?? 0 > 0 {}
        }
        pass = next
        await withTaskCancellationHandler {
            await next.value
        } onCancel: {
            next.cancel()
        }
    }

    private func wakeWhenTheNextItemSettles() async {
        timer?.cancel()
        guard let library, let pending = try? await library.pendingVectors(model: embedder.model) else { return }
        let wait = waiting(for: await library.openItems(), quiet: quiet)
        let now = Date()
        guard let settles = pending.map({ $0.modified.addingTimeInterval(wait($0.id)) }).filter({ $0 > now }).min() else {
            return
        }
        let delay = settles.timeIntervalSince(now) + 0.01
        timer = Task(priority: .background) { [wake] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled {
                wake.yield()
            }
        }
    }

    private func waiting(for open: Set<Item.ID>, quiet: TimeInterval) -> @Sendable (Item.ID) -> TimeInterval {
        let whileOpen = quiet == 0 ? 0 : max(quiet, self.whileOpen)
        return { open.contains($0) ? whileOpen : quiet }
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    func embedPending(quiet: TimeInterval) async -> Int {
        guard let library else { return 0 }
        do {
            let model = embedder.model
            let wait = waiting(for: await library.openItems(), quiet: quiet)
            let now = Date()
            let items = try await library.itemsNeedingVectors(model: model, limit: Self.batch) { id, modified in
                modified.milliseconds <= now.addingTimeInterval(-wait(id)).milliseconds
            }
            let counts = self.counts
            let budget = embedder.documentTokens
            var plans: [(id: Item.ID, parts: [Part], pieces: [Piece])] = []
            for item in items {
                let stored = try await library.chunks(of: item.id, model: model)
                let known = Dictionary(stored.map { ($0.fingerprint, $0.vector) }, uniquingKeysWith: { first, _ in first })
                var pieces: [Piece] = []
                for part in item.parts {
                    let made = stored.filter { $0.filePage == part.filePage }
                    if Chunk.cover(made, part.text) {
                        pieces += made.map {
                            Piece(filePage: $0.filePage, start: $0.start, end: $0.end, text: "", fingerprint: $0.fingerprint, vector: $0.vector)
                        }
                        continue
                    }
                    let ranges = try await Splitter.split(
                        part.text, budget: budget, overlap: budget * 15 / 100, count: { try await counts.tokens(in: $0) }
                    )
                    for range in ranges {
                        let text = String(part.text[range])
                        let fingerprint = Chunk.fingerprint(of: text)
                        pieces.append(Piece(
                            filePage: part.filePage, start: range.lowerBound.utf16Offset(in: part.text),
                            end: range.upperBound.utf16Offset(in: part.text), text: text, fingerprint: fingerprint,
                            vector: known[fingerprint]
                        ))
                    }
                }
                plans.append((item.id, item.parts, pieces))
            }

            let missing = plans.flatMap(\.pieces).filter { $0.vector == nil }.map(\.text)
            var results = try await (missing.isEmpty ? [] : embedder.embedDocuments(missing))[...]
            guard results.count == missing.count else {
                log.error("embedder returned \(results.count) results for \(missing.count) texts")
                return 0
            }

            var finished = 0
            for plan in plans {
                var chunks: [Chunk] = []
                for piece in plan.pieces {
                    var vector = piece.vector
                    if vector == nil {
                        switch results.removeFirst() {
                        case let .success(values): vector = Vectors.pack(values)
                        case let .failure(error):
                            log.error(
                                "could not embed part of \(plan.id.rawValue, privacy: .public): \(String(describing: error), privacy: .public)"
                            )
                        }
                    }
                    if let vector {
                        chunks.append(Chunk(
                            filePage: piece.filePage, start: piece.start, end: piece.end, fingerprint: piece.fingerprint,
                            vector: vector
                        ))
                    }
                }
                if try await library.setChunks(chunks, model: model, for: plan.id, ifPartsAre: plan.parts) {
                    finished += 1
                }
            }
            return finished
        } catch {
            log.error("embedding pass failed: \(String(describing: error), privacy: .public)")
            return 0
        }
    }
}
