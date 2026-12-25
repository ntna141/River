public import Foundation
import os

package protocol LinkProcessing: Actor {
    func start(_ job: ImportJob) async
    func cancel(_ job: ImportJob) async
    func resume() async
    func enteredBackground()
    func handleBackgroundEvents(forSession id: String, completionHandler: @escaping @Sendable () -> Void) -> Bool
}

public actor ImportQueue {
    public struct Job: Identifiable, Sendable {
        public enum Status: Sendable {
            case pending, downloading, processing, waitingForForeground, failed
        }

        public let id: UUID
        public let url: URL?
        public let status: Status
        public var failed: Bool { status == .failed }

        init(_ job: ImportJob) {
            id = job.id
            url = if case .link(let url) = job.source { url } else { nil }
            status = switch job.state {
            case .pending: job.isImage ? .pending : .downloading
            case .downloading: .downloading
            case .processing: .processing
            case .waitingForForeground: .waitingForForeground
            case .failed: .failed
            }
        }
    }

    public enum Outcome: Sendable {
        case saved, failed, cancelled
    }

    package let library: Library
    package let links: any LinkProcessing
    private let processImage: @Sendable (ImportJob, Library) async throws -> Bool
    private let onSaved: @Sendable () async -> Void
    private var cancelled: Set<UUID> = []
    private var image: (id: UUID, task: Task<Bool, Error>)?
    private let log = Logger(subsystem: "River", category: "Imports")

    package init(
        library: Library, links: any LinkProcessing,
        processImage: @escaping @Sendable (ImportJob, Library) async throws -> Bool = PhotoImport.process,
        onSaved: @escaping @Sendable () async -> Void = {}
    ) {
        self.processImage = processImage
        self.library = library
        self.links = links
        self.onSaved = onSaved
    }

    @discardableResult
    package func enqueueImages(_ files: [URL], notes: String = "", tags: [String] = []) async throws -> Int {
        let images = try files.map { (file: $0, asset: try PhotoImport.key(of: $0)) }
        return try await library.enqueueImages(images, notes: notes, tags: tags)
    }

    public func enqueueImage(_ image: Data) async throws -> Bool {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try image.write(to: file)
        return try await enqueueImages([file]) == 1
    }

    public func enqueue(_ url: URL, tags: [String]) async throws -> UUID {
        let job = ImportJob(url: url, page: nil, notes: "", tags: tags)
        try await library.enqueueDownload(job)
        await links.start(job)
        return job.id
    }

    public func outcome(of id: UUID) async throws -> Outcome {
        for await _ in await library.updates() {
            guard let job = try await jobs().first(where: { $0.id == id }) else {
                return cancelled.contains(id) ? .cancelled : .saved
            }
            if job.failed { return .failed }
        }
        return .cancelled
    }

    public func updates() async -> AsyncStream<Void> {
        await library.updates()
    }

    public func jobs() async throws -> [Job] {
        try await library.downloads().map(Job.init)
    }

    public func retry(_ id: UUID) async throws {
        guard var job = try await library.downloads().first(where: { $0.id == id && $0.state == .failed }) else { return }
        let old = job
        job.attempts = 0
        job.sessionID = nil
        job.state = .pending
        job.updated = Date()
        if !job.isImage { job.ticket = UUID() }
        try await library.updateDownload(job, replacing: old)
        if job.isImage {
            await resumeImages()
        } else {
            removeFiles(old)
            await links.start(job)
        }
    }

    public func cancel(_ id: UUID) async throws {
        guard let job = try await library.downloads().first(where: { $0.id == id }) else { return }
        cancelled.insert(id)
        try await library.cancelDownload(id)
        if !job.isImage { await links.cancel(job) }
        if image?.id == id { image?.task.cancel() }
        removeFiles(job)
    }

    public func enteredBackground() async {
        await links.enteredBackground()
    }

    public func resume() async {
        async let downloads: Void = links.resume()
        await resumeImages()
        await downloads
    }

    private func resumeImages() async {
        do {
            if try await processImages() > 0 { await onSaved() }
        } catch is CancellationError {
        } catch {
            log.error("Cannot resume image imports: \(error.localizedDescription)")
        }
    }

    public func processImages(limit: Int = .max) async throws -> Int {
        guard limit > 0 else { return 0 }
        var saved = 0
        for _ in 0..<limit {
            try Task.checkCancellation()
            guard let job = try await library.nextImage() else { break }
            if let image {
                _ = await image.task.result
                continue
            }
            try Task.checkCancellation()
            let task = Task { try await self.process(job) }
            image = (job.id, task)
            defer { image = nil }
            do {
                if try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() }) {
                    saved += 1
                }
            } catch is CancellationError {
                try Task.checkCancellation()
            }
        }
        return saved
    }

    private func process(_ job: ImportJob) async throws -> Bool {
        var active = job
        active.updated = max(Date(), job.updated.addingTimeInterval(0.001))
        active.state = .processing
        try await library.updateDownload(active, replacing: job)
        do {
            try Task.checkCancellation()
            let saved = try await processImage(active, library)
            removeFiles(job)
            return saved
        } catch is CancellationError {
            var pending = active
            pending.state = .pending
            pending.updated = Date()
            try? await library.updateDownload(pending, replacing: active)
            throw CancellationError()
        } catch {
            var failed = active
            failed.state = .failed
            failed.updated = Date()
            try await library.updateDownload(failed, replacing: active)
            log.error("Cannot import image: \(error.localizedDescription)")
            return false
        }
    }

    private func directory(_ job: ImportJob) -> URL {
        library.downloadsDirectory.appending(path: job.ticket.uuidString)
    }

    private func removeFiles(_ job: ImportJob) {
        try? FileManager.default.removeItem(at: directory(job))
    }

    public func handleBackgroundEvents(forSession id: String, completionHandler: @escaping @Sendable () -> Void) async -> Bool {
        await links.handleBackgroundEvents(forSession: id, completionHandler: completionHandler)
    }
}
