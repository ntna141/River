import Foundation
import RiverLibrary
import Testing
@testable import RiverWeb

@Suite(.timeLimit(.minutes(1))) struct DownloadQueueTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func settle(_ queue: ImportQueue) async throws {
        let deadline = ContinuousClock.now + .seconds(18)
        while try await queue.jobs().contains(where: { !$0.failed }) {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    @Test func savesSafariTextAndNotesWithoutFetchingThePage() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let url = URL(string: "https://example.invalid/private")!
        let page = ExtractedPage(url: url, title: "Private", markdown: "Only in Safari")
        try await confirmation("The extension can schedule sync before dismissal") { saved in
            let queue = ImportQueue(library: library) {
                #expect((try? await library.downloads().isEmpty) == true)
                #expect((try? await library.items().first?.text) == "# Private\n\nKeep this")
                saved()
            }
            try await queue.enqueue(#require(SharedLink(url, page: page)), notes: "Keep this")
        }
        let item = try #require(try await library.items().first)
        #expect(item.source == .link(url))
        #expect(item.text == "# Private\n\nKeep this")
        let file = try #require(try await library.files(of: item.id).first)
        #expect(try await library.text(of: file.id) == [0: "# Private\n\nOnly in Safari"])
        #expect(try await library.downloads().isEmpty)
    }

    @Test(arguments: ["photo", "paper", "article"])
    func downloadsAURLAndSavesItsContent(_ path: String) async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: path)
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let (saves, saved) = AsyncStream.makeStream(of: Bool.self)
        let queue = ImportQueue(library: library) {
            saved.yield((try? await library.downloads().isEmpty) == true)
        }
        try await queue.enqueue(#require(SharedLink(url)), notes: "Read again")
        try await settle(queue)
        #expect(try await queue.jobs().isEmpty)
        var iterator = saves.makeAsyncIterator()
        #expect(await iterator.next() == true)
        let items = try await library.items()
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(item.kind == (path == "paper" ? .file : .link) && item.source == .link(url))
        #expect(Titled(item.text).body == "Read again")
        let files = try await library.files(of: item.id)
        let preview = try #require(files.primaryImage(for: item.kind))
        if path == "paper" { #expect(files.map(\.name).contains("document.pdf")) }
        if path == "article" {
            let text = try await library.text(of: preview.id)
            #expect(text[0]?.contains("rendered by JavaScript") == true)
            #expect(text[0]?.contains("preview.png") == true)
        }
    }

    @Test func resumesSafariCaptureAfterReopeningTheDatabase() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = URL(string: "https://example.invalid/safari")!
        let page = ExtractedPage(url: url, title: "Shared", markdown: "Read me")
        let job = ImportJob(url: url, page: try JSONEncoder().encode(page), notes: "Notes", tags: ["reading"])
        do {
            let writer = try Library(directory: root)
            try await writer.enqueueDownload(job)
            #expect(try await writer.items().isEmpty)
        }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        await queue.resume()
        await queue.resume()
        #expect(try await library.items().map(\.text) == ["# Shared\n\nNotes"])
        #expect(try await library.items().map(\.tags) == [["reading"]])
        #expect(try await queue.jobs().isEmpty)
    }

    @Test func keepsSafariContentWhenDownloadingThePreview() async throws {
        let server = try CaptureServer()
        let preview = try await server.start().appending(path: "photo")
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        let url = URL(string: "https://example.invalid/private")!
        let page = ExtractedPage(url: url, title: "Private", markdown: "Signed in", previewURLs: [preview])
        try await queue.enqueue(#require(SharedLink(url, page: page)), notes: "Read later")
        try await settle(queue)
        let item = try #require(try await library.items().first)
        let file = try #require(try await library.files(of: item.id).first)
        #expect(file.name == "preview.png")
        #expect(try await library.text(of: file.id) == [0: "# Private\n\nSigned in"])
        #expect(item.text == "# Private\n\nRead later")
    }

    @Test(arguments: [ImportJob.State.downloading, .processing, .waitingForForeground])
    func resumesFromTheDownloadedFileWithoutTheNetwork(_ state: ImportJob.State) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = URL(string: "https://example.invalid/offline")!
        var job = ImportJob(url: url, page: nil, notes: "Offline")
        job.state = state
        let directory = root.appending(path: "downloads").appending(path: job.ticket.uuidString)
        do {
            let writer = try Library(directory: root)
            try await writer.enqueueDownload(job)
            let source = root.appending(path: "temporary")
            let html = "<title>Offline story</title><main><p>Text from a completed background download.</p></main>"
            try Data(html.utf8).write(to: source)
            let response = try #require(HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"]
            ))
            try DownloadedPage.store(source, request: url, response: response, in: directory)
        }
        let reader = try Library(directory: root)
        let queue = ImportQueue(library: reader)
        await queue.resume()
        let item = try #require(try await reader.items().first)
        let file = try #require(try await reader.files(of: item.id).first)
        let text = try await reader.text(of: file.id)
        #expect(text[0]?.contains("completed background download") == true)
        #expect(item.source == .link(url))
        #expect(Titled(item.text).body == "Offline")
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(try await queue.jobs().isEmpty)
    }

    @Test func reconnectsToAnExistingTaskInsteadOfReplacingIt() async throws {
        let ready = DispatchGroup()
        let server = try CaptureServer(respondAfter: ready)
        let url = try await server.start().appending(path: "paper")
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let links = LinkDownloads(library: library)
        let queue = ImportQueue(library: library, links: links)
        var job = ImportJob(url: url, page: nil, notes: "Already running")
        job.state = .downloading
        job.attempts = 3
        job.updated = Date(timeIntervalSinceNow: -600)
        try await library.enqueueDownload(job)
        let session = await links.ownSession
        let task = session.downloadTask(with: url)
        task.taskDescription = job.ticket.uuidString
        do {
            ready.enter()
            defer { ready.leave() }
            task.resume()
            try #require(await session.allTasks.contains { $0.taskDescription == job.ticket.uuidString })
            await queue.resume()
            #expect(try await library.download(ticket: job.ticket)?.state == .downloading)
        }
        try await settle(queue)
        #expect(try await queue.jobs().isEmpty)
        #expect(try await library.items().count == 1)
    }

    @Test func leavesAnExtensionTransferAloneWhileItWaitsOffline() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        var job = ImportJob(url: URL(string: "https://example.invalid/story")!, page: nil, notes: "Offline")
        job.sessionID = "River.downloads.share"
        job.state = .downloading
        job.updated = Date(timeIntervalSinceNow: -3600)
        job.attempts = 3
        try await library.enqueueDownload(job)
        let links = LinkDownloads(library: library)
        let queue = ImportQueue(library: library, links: links)
        await queue.resume()
        let current = try #require(try await library.download(ticket: job.ticket))
        #expect(current.state == .downloading && current.attempts == 3)
        #expect(await links.ownSession.allTasks.isEmpty)
        #expect(try await library.items().isEmpty)
    }

    @Test(arguments: [true, false])
    func losingConnectivityDoesNotExhaustRetriesOrDropSafariMedia(_ safari: Bool) async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: "photo")
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let links = LinkDownloads(library: library)
        let queue = ImportQueue(library: library, links: links)
        let page = ExtractedPage(url: url, title: "Story", markdown: "Signed in", previewURLs: [url])
        var job = ImportJob(url: url, page: safari ? try JSONEncoder().encode(page) : nil, notes: "Offline")
        job.state = .downloading
        job.attempts = 3
        try await library.enqueueDownload(job)
        let result = DownloadEvents.Outcome.classify(
            error: URLError(.notConnectedToInternet), status: nil, received: 0, expected: -1
        )
        #expect(result == .offline)
        await links.complete(job.ticket, outcome: result)
        try await settle(queue)
        let item = try #require(try await library.items().first)
        #expect(Titled(item.text).body == "Offline")
        let file = try #require(try await library.files(of: item.id).first)
        #expect(file.name == "preview.png")
        if safari {
            #expect(try await library.text(of: file.id) == [0: "# Story\n\nSigned in"])
        }
    }

    @Test func aRejectedSafariPreviewKeepsTheArticleAndNotes() async throws {
        let server = try CaptureServer()
        let preview = try await server.start().appending(path: "missing")
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        let url = URL(string: "https://example.invalid/private")!
        let page = ExtractedPage(url: url, title: "Story", markdown: "Original text", previewURLs: [preview])
        try await queue.enqueue(#require(SharedLink(url, page: page)), notes: "Read later")
        try await settle(queue)
        let item = try #require(try await library.items().first)
        #expect(item.text == "# Story\n\nRead later")
        let file = try #require(try await library.files(of: item.id).first)
        #expect(try await library.text(of: file.id) == [0: "# Story\n\nOriginal text"])
    }

    @Test func anOversizeResponseIsNotDownloadedAgain() async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: "oversize")
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        try await queue.enqueue(#require(SharedLink(url)))
        try await settle(queue)
        let job = try #require(try await library.downloads().first)
        #expect(job.attempts == 1 && job.state == .failed)
        #expect(try await library.items().isEmpty)
    }

    @Test func anOversizeCancellationIsPermanent() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let links = LinkDownloads(library: library)
        var job = ImportJob(url: URL(string: "https://example.invalid/large")!, page: nil, notes: "Large")
        job.state = .downloading
        job.attempts = 1
        try await library.enqueueDownload(job)
        let result = DownloadEvents.Outcome.classify(
            error: URLError(.cancelled), status: 200, received: 512, expected: DownloadedPage.limit + 1
        )
        #expect(result == .tooLarge)
        await links.complete(job.ticket, outcome: result)
        let stopped = try #require(try await library.download(ticket: job.ticket))
        #expect(stopped.state == .failed && stopped.attempts == 1)
        #expect(await links.ownSession.allTasks.isEmpty)
    }

    @Test func failedBackgroundRenderingWaitsForForeground() async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: "article")
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let links = LinkDownloads(library: library)
        let queue = ImportQueue(library: library, links: links)
        var job = ImportJob(url: url, page: nil, notes: "Later")
        job.state = .downloading
        try await library.enqueueDownload(job)
        let directory = library.downloadsDirectory.appending(path: job.ticket.uuidString)
        let source = root.appending(path: "temporary")
        try Data("HTML".utf8).write(to: source)
        let response = try #require(HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"]
        ))
        try DownloadedPage.store(source, request: url, response: response, in: directory)
        let body = directory.appending(path: "body")
        try FileManager.default.removeItem(at: body)
        try FileManager.default.createDirectory(at: body, withIntermediateDirectories: true)
        await links.complete(job.ticket, outcome: .downloaded)
        #expect(try await queue.jobs().first?.status == .waitingForForeground)
        #expect(try await library.items().isEmpty)
        await queue.resume()
        #expect(try await queue.jobs().isEmpty)
        #expect(try await library.items().first?.source == .link(url))
    }

    @Test func retriesAnInterruptedTransferAndRejectsItsOldCallback() async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: "paper")
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        var job = ImportJob(url: url, page: nil, notes: "Recovery")
        job.state = .downloading
        job.attempts = 1
        job.updated = Date(timeIntervalSinceNow: -600)
        try await library.enqueueDownload(job)
        let queue = ImportQueue(library: library)
        await queue.resume()
        #expect(try await library.download(ticket: job.ticket) == nil)
        try await settle(queue)
        #expect(try await library.items().count == 1)
        #expect(try await queue.jobs().isEmpty)
    }

    @Test func aBlockedPageSavesItsSocialPreviewAndNotes() async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: "blocked")
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        try await queue.enqueue(#require(SharedLink(url)), notes: "Read later")
        try await settle(queue)
        #expect(try await queue.jobs().isEmpty)
        let item = try #require(try await library.items().first)
        #expect(item.kind == .link && item.source == .link(url))
        #expect(item.text == "# Shared & saved\n\nRead later")
        let file = try #require(try await library.files(of: item.id).first)
        #expect(file.name == "preview.png")
        #expect(try await library.thumbnail(of: file.id, maxSide: 100) != nil)
        #expect(try await library.text(of: file.id)[0] == "# Shared & saved\n\nA public summary")
    }

    @Test func resumingARejectedPageUsesOnlyItsPreview() async throws {
        let server = try CaptureServer()
        let base = try await server.start()
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let url = base.appending(path: "original")
        var job = ImportJob(url: url, page: nil, notes: "Keep this")
        job.state = .downloading
        try await library.enqueueDownload(job)
        let source = root.appending(path: "rejected")
        let html = """
            <head><meta property="og:title" content="Original title"><meta property="og:image" content="photo"></head>
            <body>Sign in to continue.</body>
            """
        try Data(html.utf8).write(to: source)
        let response = try #require(HTTPURLResponse(
            url: base.appending(path: "redirected"), statusCode: 403, httpVersion: nil, headerFields: ["Content-Type": "text/html"]
        ))
        let directory = library.downloadsDirectory.appending(path: job.ticket.uuidString)
        try DownloadedPage.store(source, request: url, response: response, in: directory)
        let queue = ImportQueue(library: library)
        await queue.resume()
        #expect(try await queue.jobs().isEmpty)
        let item = try #require(try await library.items().first)
        #expect(item.source == .link(url))
        #expect(item.text == "# Original title\n\nKeep this")
        #expect(try await library.files(of: item.id).map(\.name) == ["preview.png"])
        #expect(try await library.search("continue").isEmpty)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test(arguments: ["missing", "bad-preview"])
    func aFailedRequestStaysLocalAndCanBeRetriedOrCancelled(_ path: String) async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: path)
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library) {
            Issue.record("A failed download requested sync")
        }
        let id = try await queue.enqueue(#require(SharedLink(url)), notes: "Important")
        try await settle(queue)
        let first = try #require(try await library.downloads().first)
        #expect(first.state == .failed)
        try await queue.retry(id)
        try await settle(queue)
        let second = try #require(try await library.downloads().first)
        #expect(second.state == .failed && second.ticket != first.ticket)
        #expect(second.notes == "Important")
        #expect(try await library.items().isEmpty)
        try await queue.cancel(id)
        #expect(try await queue.jobs().isEmpty)
    }

    @Test func aCancelledOrCompletedJobCannotCommitAgain() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let url = URL(string: "https://example.invalid/story")!
        let document = try await WebCapture().download(ExtractedPage(url: url, title: "Story", markdown: "Page"))
        defer { document.removeTemporaryFiles() }
        for cancel in [true, false] {
            var job = ImportJob(url: url, page: nil, notes: "")
            job.state = .processing
            try await library.enqueueDownload(job)
            if cancel {
                try await library.cancelDownload(job.id)
            } else {
                _ = try await document.save(in: library, notes: "", completing: job)
            }
            await #expect(throws: CancellationError.self) {
                _ = try await document.save(in: library, notes: "", completing: job)
            }
        }
        #expect(try await library.items().count == 1)
        #expect(try await library.downloads().isEmpty)
    }

    @Test(arguments: [("article", ImportQueue.Outcome.saved), ("oversize", .failed)]) func aTypedLinkSaysHowItWent(
        path: String, expected: ImportQueue.Outcome
    ) async throws {
        let server = try CaptureServer()
        let url = try await server.start().appending(path: path)
        defer { server.stop() }
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        let id = try await queue.enqueue(url, tags: ["reading"])
        #expect(try await queue.outcome(of: id) == expected)
        #expect(try await library.items().map(\.tags) == (expected == .saved ? [["reading"]] : []))
        #expect(try await queue.jobs().count == (expected == .saved ? 0 : 1))
    }

    @Test func aCancelledLinkIsNotReportedAsSaved() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        let queue = ImportQueue(library: library)
        let id = try await queue.enqueue(URL(string: "https://example.invalid/page")!, tags: [])
        try await queue.cancel(id)
        #expect(try await queue.outcome(of: id) == .cancelled)
    }

    @Test func aLinkStuckInProcessingFailsAfterThreeAttempts() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(directory: root)
        var job = ImportJob(url: URL(string: "https://example.invalid/crash")!, page: nil, notes: "")
        job.state = .processing
        job.attempts = 3
        try await library.enqueueDownload(job)
        let queue = ImportQueue(library: library)
        await queue.resume()
        let saved = try #require(try await library.downloads().first)
        #expect(saved.state == .failed)
    }
}
