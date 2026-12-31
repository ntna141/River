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
        public let name: String?
        public let status: Status
        public var failed: Bool { status == .failed }

        init(_ job: ImportJob) {
            id = job.id
            (url, name) = switch job.source {
            case .link(let url): (url, nil)
            case .file(_, let name): (nil, name)
            }
            status = switch job.state {
            case .pending: job.isFile ? .pending : .downloading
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

    public struct Original: Sendable {
        let file: URL
        let name: String?

        package init(file: URL, name: String? = nil) {
            self.file = file
            self.name = name
        }
    }

    public struct Added: Equatable, Sendable {
        public var saved = 0
        public var duplicates = 0
        public var failure: String?

        public init(saved: Int = 0, duplicates: Int = 0, failure: String? = nil) {
            self.saved = saved
            self.duplicates = duplicates
            self.failure = failure
        }
    }

    package static let maxFileAttempts = 3

    package let library: Library
    package let links: any LinkProcessing
    private let processFile: @Sendable (ImportJob, Library) async throws -> Bool
    private let onSaved: @Sendable () async -> Void
    private var cancelled: Set<UUID> = []
    private var file: (id: UUID, task: Task<Bool, Error>)?
    private let log = Logger(subsystem: "River", category: "Imports")

    package init(
        library: Library, links: any LinkProcessing,
        processFile: @escaping @Sendable (ImportJob, Library) async throws -> Bool = FileImport.process,
        onSaved: @escaping @Sendable () async -> Void = {}
    ) {
        self.processFile = processFile
        self.library = library
        self.links = links
        self.onSaved = onSaved
    }

    @discardableResult
    package func enqueueFiles(_ originals: [Original], notes: String = "", tags: [String] = []) async throws -> [UUID] {
        let files = try originals.map { original in
            try FileImport.check(original)
            return (original: original, asset: try PhotoImport.key(of: original.file))
        }
        return try await library.enqueueFiles(files, notes: notes, tags: tags)
    }

    public func enqueueImage(_ image: Data) async throws -> Bool {
        try await stage(image, tags: []) != nil
    }

    func stage(_ image: Data, tags: [String]) async throws -> UUID? {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try image.write(to: file)
        return try await enqueueFiles([Original(file: file)], tags: tags).first
    }

    public func add(_ files: [URL], tags: [String]) async -> Added {
        var added = Added()
        var jobs: [(id: UUID, name: String)] = []
        for file in files {
            let name = file.lastPathComponent
            do {
                if let id = try await stage(file, tags: tags) {
                    jobs.append((id, name))
                } else {
                    added.duplicates += 1
                }
            } catch {
                added.failure = (error as? FileImport.Failure)?.errorDescription ?? "Could not add \(name)"
            }
        }
        await resumeFiles()
        for job in jobs {
            switch try? await outcome(of: job.id) {
            case .saved: added.saved += 1
            case .cancelled: break
            case .failed, nil: added.failure = "Could not add \(job.name). Try again in Settings."
            }
        }
        return added
    }

    private func stage(_ file: URL, tags: [String]) async throws -> UUID? {
        let isScoped = file.startAccessingSecurityScopedResource()
        defer { if isScoped { file.stopAccessingSecurityScopedResource() } }
        try FileImport.check(Original(file: file, name: file.lastPathComponent))
        let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: copy) }
        try FileManager.default.copyItem(at: file, to: copy)
        return try await enqueueFiles([Original(file: copy, name: file.lastPathComponent)], tags: tags).first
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
        if !job.isFile { job.ticket = UUID() }
        try await library.updateDownload(job, replacing: old)
        if job.isFile {
            await resumeFiles()
        } else {
            removeFiles(old)
            await links.start(job)
        }
    }

    public func cancel(_ id: UUID) async throws {
        guard let job = try await library.downloads().first(where: { $0.id == id }) else { return }
        cancelled.insert(id)
        try await library.cancelDownload(id)
        if !job.isFile { await links.cancel(job) }
        if file?.id == id { file?.task.cancel() }
        removeFiles(job)
    }

    public func enteredBackground() async {
        await links.enteredBackground()
    }

    public func resume() async {
        async let downloads: Void = links.resume()
        await resumeFiles()
        await downloads
    }

    func resumeFiles() async {
        do {
            if try await processFiles() > 0 { await onSaved() }
        } catch is CancellationError {
        } catch {
            log.error("Cannot resume file imports: \(error.localizedDescription)")
        }
    }

    public func processFiles(limit: Int = .max) async throws -> Int {
        guard limit > 0 else { return 0 }
        var saved = 0
        for _ in 0..<limit {
            try Task.checkCancellation()
            guard let job = try await library.nextFile() else { break }
            if let file {
                _ = await file.task.result
                continue
            }
            try Task.checkCancellation()
            let task = Task { try await self.process(job) }
            file = (job.id, task)
            defer { file = nil }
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

    public func saveThenRead() async throws {
        var saved = false
        for step in [ImportJob.Step.saving, .reading] {
            for job in try await library.downloads() where job.isFile && job.state == .pending {
                guard step == .saving || PhotoImport.isSmall(library.downloadsDirectory.appending(path: job.originalPath)) else { continue }
                var job = job
                job.step = step
                do {
                    if try await process(job) { saved = true }
                } catch is CancellationError {
                    try Task.checkCancellation()
                }
            }
        }
        if saved { await onSaved() }
    }

    public func waitForLink(_ id: UUID) async throws {
        for await _ in await library.updates() {
            guard let job = try await library.downloads().first(where: { $0.id == id }),
                  job.state == .downloading || job.state == .processing
            else { return }
        }
    }

    private func process(_ job: ImportJob) async throws -> Bool {
        if job.attempts >= Self.maxFileAttempts {
            guard job.step == .everything else { return false }
            var failed = job
            failed.state = .failed
            failed.updated = max(Date(), job.updated.addingTimeInterval(0.001))
            try await library.updateDownload(failed, replacing: job)
            log.error("Stopped importing a file after \(job.attempts) interrupted attempts")
            return false
        }
        var active = job
        active.updated = max(Date(), job.updated.addingTimeInterval(0.001))
        active.state = .processing
        active.attempts = job.attempts + 1
        try await library.updateDownload(active, replacing: job)
        do {
            try Task.checkCancellation()
            let saved = try await processFile(active, library)
            if try await library.download(ticket: job.ticket) == nil { removeFiles(job) }
            return saved
        } catch is CancellationError {
            var pending = active
            pending.state = .pending
            pending.attempts = job.attempts
            pending.updated = Date()
            try? await library.updateDownload(pending, replacing: active)
            throw CancellationError()
        } catch {
            var failed = active
            failed.state = job.step == .everything ? .failed : .pending
            if job.step != .everything { failed.attempts = job.attempts }
            failed.updated = Date()
            try await library.updateDownload(failed, replacing: active)
            log.error("Cannot import a file: \(error.localizedDescription)")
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
