import CoreGraphics
import Foundation

actor Indexer {
    static let batch = 64
    static let chunkTokens = 500
    static let pictureSide = 1600
    static let pictureBatch = 8

    private struct Piece {
        let filePage: FilePage?
        let start: Int
        let end: Int
        let title: String?
        let text: String
        let fingerprint: Data
        var vector: Data?
        var isPicture = false
    }

    nonisolated let embedder: TextEmbedder
    private weak var library: Library?
    private let quiet: TimeInterval
    private let whileOpen: TimeInterval
    private let counts: TokenCounts
    private var active: Task<Void, Never>?
    private var dirty = false
    private var stopped = false
    private var timer: Task<Void, Never>?
    private var updates: Task<Void, Never>?

    init(library: Library, embedder: TextEmbedder, quiet: Duration, whileOpen: Duration = .seconds(60)) {
        self.library = library
        self.embedder = embedder
        self.quiet = Self.seconds(quiet)
        self.whileOpen = Self.seconds(whileOpen)
        counts = TokenCounts(embedder.countTokens)
    }

    deinit {
        updates?.cancel()
        timer?.cancel()
        active?.cancel()
    }

    func start(listeningTo updates: AsyncStream<Void>) {
        guard !stopped else { return }
        self.updates = Task(priority: .background) { [weak self] in
            for await _ in updates {
                await self?.wakeUp()
            }
        }
    }

    func stop() {
        stopped = true
        updates?.cancel()
        timer?.cancel()
        active?.cancel()
    }

    func flush() async {
        guard !stopped else { return }
        while let active {
            await active.value
        }
        guard !stopped else { return }
        let task = Task<Void, Never>(priority: .background) { [weak self] in
            await self?.drainNow()
        }
        active = task
        await task.value
    }

    func wakeUp() {
        guard !stopped else { return }
        dirty = true
        if active == nil {
            active = Task(priority: .background) { [weak self] in
                await self?.loop()
            }
        }
    }

    private func loop() async {
        defer { active = nil }
        while !stopped, !Task.isCancelled {
            while dirty, !stopped, !Task.isCancelled {
                dirty = false
                while !stopped, !Task.isCancelled, await embedPending(quiet: quiet) > 0 {}
            }
            await wakeWhenTheNextItemSettles()
            if !dirty { break }
        }
    }

    private func drainNow() async {
        defer {
            active = nil
            if dirty, !stopped {
                wakeUp()
            }
        }
        while !stopped, !Task.isCancelled, await embedPending(quiet: 0) > 0 {}
        await wakeWhenTheNextItemSettles()
    }

    private func wakeWhenTheNextItemSettles() async {
        timer?.cancel()
        guard !stopped, let library, let pending = try? await library.pendingVectors(model: embedder.model, pictures: embedder.embedPictures != nil)
        else { return }
        let open = await library.openItems()
        guard !stopped else { return }
        let wait = waiting(for: open, quiet: quiet)
        let now = Date()
        guard let settles = pending.map({ $0.modified.addingTimeInterval(wait($0.id)) }).filter({ $0 > now }).min() else {
            return
        }
        let delay = settles.timeIntervalSince(now) + 0.01
        timer = Task(priority: .background) { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled {
                await self?.wakeUp()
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
            let pictures = embedder.embedPictures != nil
            let items = try await library.itemsNeedingVectors(model: model, pictures: pictures, limit: Self.batch) { id, modified in
                modified.milliseconds <= now.addingTimeInterval(-wait(id)).milliseconds
            }
            let counts = self.counts
            let budget = embedder.documentTokens
            var plans: [(id: Item.ID, parts: [Part], pieces: [Piece])] = []
            var wanted: [(plan: Int, piece: Int, file: FileID, crop: Crop?)] = []
            for item in items {
                let stored = try await library.chunks(of: item.id, model: model)
                let known = Dictionary(stored.map { ($0.fingerprint, $0.vector) }, uniquingKeysWith: { first, _ in first })
                var pieces: [Piece] = []
                for part in item.parts {
                    if case .picture(let crop) = part.kind {
                        guard let page = part.filePage else { continue }
                        let fingerprint = Vectors.pictureFingerprint(file: page.file, crop: crop)
                        if known[fingerprint] == nil {
                            wanted.append((plans.count, pieces.count, page.file, crop))
                        }
                        pieces.append(Piece(
                            filePage: page, start: 0, end: 0, title: nil, text: "", fingerprint: fingerprint, vector: known[fingerprint], isPicture: true
                        ))
                        continue
                    }
                    let made = stored.filter { !$0.isPicture && $0.filePage == part.filePage }
                    if Chunk.cover(made, part.text, title: part.title) {
                        pieces += made.map {
                            Piece(
                                filePage: $0.filePage, start: $0.start, end: $0.end, title: part.title, text: "",
                                fingerprint: $0.fingerprint, vector: $0.vector
                            )
                        }
                        continue
                    }
                    let readable = Readable(part.text)
                    let ranges = try await Splitter.split(
                        readable.text, budget: budget, overlap: budget * 15 / 100, count: { try await counts.tokens(in: $0) }
                    )
                    let units = part.text.utf16
                    for range in ranges {
                        let place = readable.original(range)
                        let from = units.index(units.startIndex, offsetBy: place.lowerBound)
                        let text = String(part.text[from..<units.index(from, offsetBy: place.count)])
                        let fingerprint = Chunk.fingerprint(of: text, title: part.title)
                        if let last = pieces.last, last.filePage == part.filePage, last.start == place.lowerBound {
                            pieces.removeLast()
                        }
                        pieces.append(Piece(
                            filePage: part.filePage, start: place.lowerBound, end: place.upperBound, title: part.title,
                            text: Readable(text).text, fingerprint: fingerprint, vector: known[fingerprint]
                        ))
                    }
                }
                plans.append((item.id, item.parts, pieces))
            }

            if let embedPictures = embedder.embedPictures {
                for start in stride(from: 0, to: wanted.count, by: Self.pictureBatch) {
                    var places: [(plan: Int, piece: Int)] = []
                    var images: [CGImage] = []
                    for want in wanted[start..<min(start + Self.pictureBatch, wanted.count)] {
                        if let image = await library.picture(want.file, crop: want.crop) {
                            places.append((want.plan, want.piece))
                            images.append(image)
                        }
                    }
                    guard !images.isEmpty else { continue }
                    let made = try await embedPictures(images)
                    guard made.count == images.count else {
                        log.error("embedder returned \(made.count) results for \(images.count) pictures")
                        return 0
                    }
                    for (place, result) in zip(places, made) {
                        switch result {
                        case let .success(values): plans[place.plan].pieces[place.piece].vector = Vectors.pack(values)
                        case let .failure(error):
                            log.error("could not embed a picture: \(String(describing: error), privacy: .public)")
                        }
                    }
                }
            }

            let missing = plans.flatMap(\.pieces).filter { $0.vector == nil && !$0.isPicture }.map { (title: $0.title, text: $0.text) }
            var results = try await (missing.isEmpty ? [] : embedder.embedTitledDocuments(missing))[...]
            guard results.count == missing.count else {
                log.error("embedder returned \(results.count) results for \(missing.count) texts")
                return 0
            }

            var finished = 0
            for plan in plans {
                var chunks: [Chunk] = []
                for piece in plan.pieces {
                    var vector = piece.vector
                    if vector == nil, !piece.isPicture {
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
                if try await library.setChunks(chunks, model: model, for: plan.id, ifPartsAre: plan.parts, pictures: pictures) {
                    finished += 1
                    await library.autoTagIfNew(plan.id)
                }
            }
            return finished
        } catch {
            log.error("embedding pass failed: \(String(describing: error), privacy: .public)")
            return 0
        }
    }
}
