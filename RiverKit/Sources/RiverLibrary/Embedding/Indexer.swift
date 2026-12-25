import CoreGraphics
import Foundation

actor Indexer {
    static let batch = 64
    static let chunkTokens = 500
    static let pictureSide = 1600
    static let pictureBatch = 8
    private static let readingPause: TimeInterval = 60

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

    private struct Picture {
        let file: FileID?
        let crop: Crop?
        let vector: (plan: Int, piece: Int)?
        let preview: LinkPreviewOCR?
    }

    nonisolated let embedder: TextEmbedder
    private let recognize: @Sendable (CGImage) async throws -> String
    private var failedPreviews = Set<Item.ID>()
    private var failedFiles = Set<FileID>()
    private var flushes = 0
    private weak var library: Library?
    private let quiet: TimeInterval
    private let whileOpen: TimeInterval
    private let counts: TokenCounts
    private var active: Task<Void, Never>?
    private var dirty = false
    private var stopped = false
    private var timer: Task<Void, Never>?
    private var updates: Task<Void, Never>?

    init(
        library: Library, embedder: TextEmbedder, quiet: Duration, whileOpen: Duration = .seconds(60),
        recognize: @escaping @Sendable (CGImage) async throws -> String = LinkPreviewOCR.recognize
    ) {
        self.recognize = recognize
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
        self.updates = Task(priority: .utility) { [weak self] in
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
        flushes += 1
        defer { flushes -= 1 }
        while let active {
            await active.value
        }
        guard !stopped else { return }
        let task = Task<Void, Never>(priority: .utility) { [weak self] in
            await self?.drainNow()
        }
        active = task
        await task.value
    }

    func wakeUp() {
        guard !stopped else { return }
        dirty = true
        if active == nil {
            active = Task(priority: .utility) { [weak self] in
                await self?.loop()
            }
        }
    }

    private func loop() async {
        defer { active = nil }
        while dirty, !stopped, !Task.isCancelled {
            dirty = false
            while !stopped, !Task.isCancelled {
                if await embedPending(quiet: quiet) > 0 { continue }
                guard await readPages() else { break }
            }
        }
    }

    private func drainNow() async {
        defer {
            active = nil
            if dirty, !stopped {
                wakeUp()
            }
        }
        while !stopped, !Task.isCancelled, await embedPending(quiet: 0, flushing: true) > 0 {}
        if timer == nil, await unreadFile() != nil {
            scheduleWakeUp(at: Date().addingTimeInterval(Self.readingPause))
        }
    }

    private func unreadFile(of item: Item.ID? = nil) async -> UnreadFile? {
        let failed = failedFiles
        do {
            return try await library?.read { try UnreadFile.first($0, of: item, skipping: failed) }
        } catch {
            log.error("could not look for unread files: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    @discardableResult
    private func readPages(of item: Item.ID? = nil) async -> Bool {
        guard !stopped, flushes == 0, let library, let unread = await unreadFile(of: item) else { return false }
        do {
            let read = try await unread.read(at: library.location(unread.file), recognize: recognize)
            try Task.checkCancellation()
            try await library.save(read, of: unread)
        } catch is CancellationError {
            return false
        } catch {
            failedFiles.insert(unread.file)
            log.error("could not read a file: \(String(describing: error), privacy: .public)")
        }
        return true
    }

    private func scheduleWakeUp(at deadline: Date?) {
        timer?.cancel()
        timer = nil
        guard !stopped, let deadline else { return }
        timer = Task(priority: .utility) { [weak self] in
            let delay = deadline.timeIntervalSinceNow
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
            }
            if !Task.isCancelled {
                await self?.wakeUp()
            }
        }
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private func readPreviews(_ previews: [(LinkPreviewOCR, CGImage?)], in library: Library) async {
        var results: [(LinkPreviewOCR, String)] = []
        for (preview, image) in previews {
            guard !Task.isCancelled else { return }
            if preview.file == nil {
                results.append((preview, ""))
            } else if let image, let text = try? await recognize(image) {
                results.append((preview, TextLines.clean(text)))
            } else {
                failedPreviews.insert(preview.item)
            }
        }
        guard !results.isEmpty, !Task.isCancelled else { return }
        do {
            try await library.savePreviewText(results)
        } catch {
            failedPreviews.formUnion(results.map { $0.0.item })
            log.error("could not store link preview text: \(error.localizedDescription, privacy: .public)")
        }
    }

    func embedPending(quiet: TimeInterval, now: Date = Date(), flushing: Bool = false) async -> Int {
        guard let library else { return 0 }
        do {
            let open = flushing ? [] : await library.openItems()
            let pending = try await library.pendingVectors(model: embedder.model, pictures: embedder.embedPictures != nil)
            var next: Date?
            var captures: [Item.ID] = []
            var others: [Item.ID] = []
            for item in pending {
                let wait = !item.isCapture && open.contains(item.id) ? max(quiet, whileOpen) : quiet
                let deadline = item.modified.addingTimeInterval(wait)
                if deadline.milliseconds > now.milliseconds {
                    next = min(next ?? deadline, deadline)
                } else if item.isCapture && item.needsTags {
                    if captures.count <= Self.pictureBatch { captures.append(item.id) }
                } else if others.count < Self.batch {
                    others.append(item.id)
                }
            }
            scheduleWakeUp(at: next)
            guard let first = captures.first else { return await embed(others, in: library) }
            await readPages(of: first)
            var finished = await embed([first], in: library)
            if captures.count > 1, !Task.isCancelled {
                finished += await embed(Array(captures.dropFirst()), in: library)
            }
            if finished == 0, !others.isEmpty, !Task.isCancelled {
                return await embed(others, in: library)
            }
            return finished
        } catch {
            log.error("could not read the embedding queue: \(error.localizedDescription, privacy: .public)")
            return 0
        }
    }

    private func embed(_ ids: [Item.ID], in library: Library) async -> Int {
        do {
            let model = embedder.model
            let pictures = embedder.embedPictures != nil
            let items = try await library.read { db in
                try ids.map { (id: $0, parts: try Items.parts(db, $0, pictures: pictures) ?? []) }
            }
            let counts = self.counts
            let budget = embedder.documentTokens
            var plans: [(id: Item.ID, parts: [Part], pieces: [Piece])] = []
            var previews = try await library.pendingLinkPreviews(for: items.map(\.id), model: model, skipping: failedPreviews)
            let backfill = items.isEmpty ? previews.count : 0
            var wanted: [Picture] = []
            for item in items {
                let stored = try await library.chunks(of: item.id, model: model)
                let known = Dictionary(stored.map { ($0.fingerprint, $0.vector) }, uniquingKeysWith: { first, _ in first })
                var pieces: [Piece] = []
                for part in item.parts {
                    if case .picture(let crop) = part.kind {
                        guard let page = part.filePage else { continue }
                        let fingerprint = Vectors.pictureFingerprint(file: page.file, crop: crop)
                        if known[fingerprint] == nil {
                            let preview = previews.removeValue(forKey: item.id)
                            wanted.append(Picture(
                                file: page.file, crop: crop, vector: (plans.count, pieces.count),
                                preview: preview?.file == page.file && preview?.crop == crop ? preview : nil
                            ))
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

            let missing = plans.flatMap(\.pieces).filter { $0.vector == nil && !$0.isPicture }.map { (title: $0.title, text: $0.text) }
            async let textVectors = missing.isEmpty ? [] : embedder.embedTitledDocuments(missing)

            for preview in previews.values {
                wanted.append(Picture(file: preview.file, crop: preview.crop, vector: nil, preview: preview))
            }
            for start in stride(from: 0, to: wanted.count, by: Self.pictureBatch) {
                var places: [(plan: Int, piece: Int)] = []
                var images: [CGImage] = []
                var reading: [(LinkPreviewOCR, CGImage?)] = []
                for want in wanted[start..<min(start + Self.pictureBatch, wanted.count)] {
                    try Task.checkCancellation()
                    let image: CGImage? = if let file = want.file { await library.picture(file, crop: want.crop) } else { nil }
                    if let place = want.vector, let image {
                        places.append(place)
                        images.append(image)
                    }
                    if let preview = want.preview {
                        reading.append((preview, image))
                    }
                }
                guard !images.isEmpty, let embedPictures = embedder.embedPictures else {
                    await readPreviews(reading, in: library)
                    continue
                }
                async let vectors = embedPictures(images)
                await readPreviews(reading, in: library)
                let made = try await vectors
                guard made.count == places.count else {
                    log.error("embedder returned \(made.count) results for \(places.count) pictures")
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

            var results = try await textVectors[...]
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
            return finished + backfill
        } catch {
            log.error("embedding pass failed: \(String(describing: error), privacy: .public)")
            return 0
        }
    }
}
