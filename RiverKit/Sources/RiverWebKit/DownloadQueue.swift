import Foundation
import OSLog
import RiverKit

public actor DownloadQueue {
    public struct Job: Identifiable, Sendable {
        public enum Status: Sendable {
            case downloading, processing, waitingForForeground, failed
        }

        public let id: UUID
        public let url: URL
        public let status: Status
        public var failed: Bool { status == .failed }

        init(_ job: LinkDownload) {
            id = job.id
            url = job.url
            status = switch job.state {
            case .pending, .downloading: .downloading
            case .processing: .processing
            case .waitingForForeground: .waitingForForeground
            case .failed: .failed
            }
        }
    }

    private static let recoveryDelay: TimeInterval = 180
    private static let transferLifetime: TimeInterval = 7 * 24 * 60 * 60
    private let library: Library
    private let onSaved: @Sendable () async -> Void
    private let fetchPreview: @Sendable (URL) async throws -> LinkPreview
    private let group: String?
    private let identifier: String
    private let log = Logger(subsystem: "River", category: "Downloads")
    private var foreground = false
    private var recovery: Task<Void, Never>?
    private var recoveryDate: Date?
    private var sessions: [String: URLSession] = [:]
    private var completions: [String: @Sendable () -> Void] = [:]
    private var processing: [UUID: Task<LinkDownload?, Never>] = [:]
    private var previews: [UUID: Task<LinkPreview?, Never>] = [:]

    public init(library: Library, onSaved: @escaping @Sendable () async -> Void = {}) {
        self.init(library: library, onSaved: onSaved, fetchPreview: LinkPreview.fetch)
    }

    init(
        library: Library, onSaved: @escaping @Sendable () async -> Void = {},
        fetchPreview: @escaping @Sendable (URL) async throws -> LinkPreview
    ) {
        self.fetchPreview = fetchPreview
        self.library = library
        self.onSaved = onSaved
        let group = Bundle.main.object(forInfoDictionaryKey: "RiverAppGroup") as? String
        self.group = group
        identifier = Self.sessionID(group, share: Bundle.main.bundleURL.pathExtension == "appex")
    }

    deinit {
        recovery?.cancel()
        for preview in previews.values { preview.cancel() }
        for session in sessions.values { session.finishTasksAndInvalidate() }
    }

    private static func sessionID(_ group: String?, share: Bool) -> String {
        (group ?? "River") + (share ? ".downloads.share" : ".downloads.app")
    }

    @discardableResult
    public func enqueue(_ link: SharedLink, notes: String = "") async throws -> UUID {
        let job = LinkDownload(url: link.url, page: try link.page.map { try JSONEncoder().encode($0) }, notes: notes)
        try await library.enqueueDownload(job)
        await start(job)
        return job.id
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
        job.ticket = UUID()
        try await library.updateDownload(job, replacing: old)
        removeFiles(old.ticket)
        await start(job)
    }

    public func cancel(_ id: UUID) async throws {
        guard let job = try await library.downloads().first(where: { $0.id == id }) else { return }
        try await library.cancelDownload(id)
        processing[id]?.cancel()
        for session in sessions.values {
            for task in await session.allTasks where task.taskDescription == job.ticket.uuidString {
                task.cancel()
            }
        }
        removeFiles(job.ticket)
    }

    public func enteredBackground() {
        foreground = false
        recovery?.cancel()
        recovery = nil
        recoveryDate = nil
    }

    public func resume() async {
        foreground = true
        recovery?.cancel()
        recovery = nil
        recoveryDate = nil
        do {
            let jobs = try await library.downloads()
            let active = await activeTransfers()
            for job in jobs where processing[job.id] == nil {
                guard !Task.isCancelled else { return }
                switch job.state {
                case .pending:
                    await start(job)
                case .downloading:
                    if let page = try? DownloadedPage(in: directory(job.ticket)) {
                        if page.response.succeeded {
                            await process(job, downloaded: page)
                        } else {
                            await complete(job.ticket, outcome: .classify(error: nil, status: page.response.status, received: 0, expected: 0))
                        }
                    } else if let task = active[job.ticket] {
                        if task.state == .suspended { task.resume() }
                    } else {
                        let otherSession = job.sessionID.map { $0 != identifier && sessions[$0] == nil } ?? false
                        let timeout = otherSession ? Self.transferLifetime : 0
                        let deadline = job.updated.addingTimeInterval(timeout + Self.recoveryDelay)
                        if deadline <= Date() {
                            await recover(job)
                        } else {
                            scheduleRecovery(at: deadline)
                        }
                    }
                case .processing, .waitingForForeground:
                    await process(job, downloaded: try? DownloadedPage(in: directory(job.ticket)))
                case .failed:
                    break
                }
            }
        } catch {
            log.error("Cannot resume downloads: \(error.localizedDescription)")
        }
    }

    var ownSession: URLSession { session(for: identifier) }

    private func activeTransfers() async -> [UUID: URLSessionTask] {
        _ = ownSession
        var active: [UUID: URLSessionTask] = [:]
        for session in sessions.values {
            for task in await session.allTasks where task.state == .running || task.state == .suspended {
                if let ticket = task.taskDescription.flatMap(UUID.init(uuidString:)) {
                    active[ticket] = task
                }
            }
        }
        return active
    }

    private func scheduleRecovery(at date: Date) {
        guard foreground else { return }
        if let recoveryDate, recoveryDate <= date { return }
        recovery?.cancel()
        recoveryDate = date
        recovery = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) } catch { return }
            await self?.checkTransfers()
        }
    }

    private func checkTransfers() async {
        guard foreground else { return }
        recovery = nil
        recoveryDate = nil
        await resume()
    }

    private func recover(_ old: LinkDownload, offline: Bool = false) async {
        guard offline || old.attempts < 3 else { return await unavailable(old) }
        await start(old, offline: offline)
    }

    private func link(for job: LinkDownload) throws -> SharedLink {
        let page = try job.page.map { try JSONDecoder().decode(ExtractedPage.self, from: $0) }
        guard let link = SharedLink(job.url, page: page) else { throw URLError(.unsupportedURL) }
        return link
    }

    private func startPreview(_ post: SocialPost?, for url: URL) -> Task<LinkPreview?, Never>? {
        guard case .x = post else { return nil }
        return Task { [fetchPreview] in try? await fetchPreview(url) }
    }

    private func start(_ job: LinkDownload, offline: Bool = false) async {
        do {
            let link = try link(for: job)
            let post = SocialPost(link.url)
            let url: URL
            if let page = link.page, !page.isDirectFile {
                guard let candidate = page.firstImage else {
                    await process(job, downloaded: nil)
                    return
                }
                url = candidate
            } else {
                url = post?.embedURL ?? link.url
            }
            var next = job
            next.state = .downloading
            next.ticket = UUID()
            next.updated = Date()
            next.sessionID = identifier
            if !offline { next.attempts += 1 }
            let task = ownSession.downloadTask(with: url)
            task.taskDescription = next.ticket.uuidString
            if offline { task.earliestBeginDate = Date(timeIntervalSinceNow: 30) }
            do {
                try await library.updateDownload(next, replacing: job)
                if !offline { previews[next.ticket] = startPreview(post, for: link.url) }
                task.resume()
                removeFiles(job.ticket)
                scheduleRecovery(at: next.updated.addingTimeInterval(Self.recoveryDelay))
            } catch {
                task.cancel()
                throw error
            }
        } catch is CancellationError {
        } catch {
            await fail(job)
        }
    }

    func complete(_ ticket: UUID, outcome: DownloadEvents.Outcome) async {
        do {
            guard let job = try await library.download(ticket: ticket) else {
                removeFiles(ticket)
                return
            }
            guard job.state == .downloading else { return }
            switch outcome {
            case .downloaded:
                guard let page = try? DownloadedPage(in: directory(ticket)) else { return await fail(job) }
                await process(job, downloaded: page)
            case .offline:
                await recover(job, offline: true)
            case .transient:
                await recover(job)
            case .tooLarge:
                await unavailable(job, tooLarge: true)
            case .rejected:
                await unavailable(job)
            }
        } catch {
            log.error("Cannot finish download: \(error.localizedDescription)")
        }
    }

    private func unavailable(_ job: LinkDownload, tooLarge: Bool = false) async {
        if let page = try? link(for: job).page, !page.isDirectFile, page.firstImage != nil {
            await process(job, downloaded: nil)
        } else if !tooLarge, job.page == nil {
            await process(job, downloaded: try? DownloadedPage(in: directory(job.ticket)), previewOnly: true)
        } else {
            await fail(job)
        }
    }

    private func process(_ job: LinkDownload, downloaded: DownloadedPage?, previewOnly: Bool = false) async {
        guard processing[job.id] == nil else { return }
        let task = Task<LinkDownload?, Never> {
            var active = job
            active.updated = max(Date(), job.updated.addingTimeInterval(0.001))
            active.state = .processing
            do {
                try await library.updateDownload(active, replacing: job)
                let link = try link(for: active)
                let document: WebDocument
                if link.page == nil, let post = SocialPost(link.url) ?? downloaded.flatMap({ SocialPost($0.response.url) }) {
                    let preview = previews[job.ticket] ?? startPreview(post, for: link.url)
                    defer {
                        previews[job.ticket] = nil
                        preview?.cancel()
                    }
                    document = try await WebCapture().capture(
                        post, source: link.url, downloaded: downloaded, previewOnly: previewOnly, preview: preview
                    )
                } else if link.page == nil, previewOnly || downloaded?.response.succeeded == false {
                    document = try await WebCapture().linkPreview(link.url, downloaded: downloaded)
                } else if let downloaded {
                    do {
                        let capture = try await WebCapture().capture(link, downloaded: downloaded)
                        guard capture.hasContent else {
                            capture.removeTemporaryFiles()
                            throw URLError(.cannotLoadFromNetwork)
                        }
                        document = capture
                    } catch {
                        try Task.checkCancellation()
                        guard link.page == nil, downloaded.response.needsRendering else { throw error }
                        if let preview = try await WebCapture().openGraphPreview(downloaded) {
                            document = preview
                        } else if !foreground {
                            var waiting = active
                            waiting.state = .waitingForForeground
                            waiting.updated = Date()
                            try await library.updateDownload(waiting, replacing: active)
                            return waiting
                        } else {
                            document = try await link.document()
                        }
                    }
                } else if var page = link.page, !page.isDirectFile, let rejected = page.firstImage {
                    page.previewURLs.removeAll { $0 == rejected }
                    page.images.removeAll { $0 == rejected }
                    document = try await WebCapture().download(page)
                } else {
                    document = try await link.document()
                }
                defer { document.removeTemporaryFiles() }
                guard document.hasContent else { throw URLError(.cannotLoadFromNetwork) }
                try Task.checkCancellation()
                _ = try await document.save(in: library, notes: active.notes, completing: active)
                removeFiles(active.ticket)
                await onSaved()
            } catch is CancellationError {
            } catch {
                await fail(active)
            }
            return nil
        }
        processing[job.id] = task
        let waiting = await task.value
        processing[job.id] = nil
        if let waiting, foreground {
            await process(waiting, downloaded: downloaded)
        }
    }

    private func fail(_ job: LinkDownload) async {
        var failed = job
        failed.state = .failed
        failed.updated = Date()
        do {
            try await library.updateDownload(failed, replacing: job)
            removeFiles(job.ticket)
        } catch is CancellationError {
        } catch {
            log.error("Cannot record download failure: \(error.localizedDescription)")
        }
    }

    private func directory(_ ticket: UUID) -> URL {
        library.downloadsDirectory.appending(path: ticket.uuidString)
    }

    private func removeFiles(_ ticket: UUID) {
        previews.removeValue(forKey: ticket)?.cancel()
        try? FileManager.default.removeItem(at: directory(ticket))
    }

    public func handleBackgroundEvents(forSession id: String, completionHandler: @escaping @Sendable () -> Void) -> Bool {
        guard id == identifier || id == Self.sessionID(group, share: true) else { return false }
        completions.updateValue(completionHandler, forKey: id)?()
        _ = session(for: id)
        return true
    }

    private func session(for id: String) -> URLSession {
        if let existing = sessions[id] { return existing }
        let config: URLSessionConfiguration
        if let group {
            config = .background(withIdentifier: id)
            config.sharedContainerIdentifier = group
            config.sessionSendsLaunchEvents = true
        } else {
            config = .ephemeral
        }
        config.waitsForConnectivity = true
        config.timeoutIntervalForResource = Self.transferLifetime
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let (events, continuation) = AsyncStream.makeStream(of: DownloadEvents.Event.self)
        let delegate = DownloadEvents(directory: library.downloadsDirectory, events: continuation)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        sessions[id] = session
        Task { [weak self] in
            for await event in events {
                guard let self else { return }
                switch event {
                case .completed(let ticket, let outcome):
                    await self.complete(ticket, outcome: outcome)
                case .finished:
                    await self.finishEvents(id)
                }
            }
            await self?.invalidated(session, id: id)
        }
        return session
    }

    private func invalidated(_ session: URLSession, id: String) {
        guard sessions[id] === session else { return }
        sessions[id] = nil
        completions.removeValue(forKey: id)?()
    }

    private func finishEvents(_ id: String) {
        if id != identifier { sessions.removeValue(forKey: id)?.finishTasksAndInvalidate() }
        completions.removeValue(forKey: id)?()
    }
}
