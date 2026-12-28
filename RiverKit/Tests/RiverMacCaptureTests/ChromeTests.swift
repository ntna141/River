import CoreGraphics
import CoreText
import Foundation
import os
import RiverLibrary
import Testing
@testable import RiverMacCapture

final class FakeChrome: Sendable {
    private let toRelay: Int32

    init(socket: URL, answering: @escaping @Sendable (_ id: String) -> [[String: any Sendable]]) {
        var incoming: [Int32] = [0, 0]
        var outgoing: [Int32] = [0, 0]
        pipe(&incoming)
        pipe(&outgoing)
        let (relayInput, toRelay) = (incoming[0], incoming[1])
        let (fromRelay, relayOutput) = (outgoing[0], outgoing[1])
        self.toRelay = toRelay
        Thread.detachNewThread {
            ChromeHost.relay(input: relayInput, output: relayOutput, to: socket)
            close(relayInput)
            close(relayOutput)
        }
        Thread.detachNewThread {
            var buffer = Data()
            var bytes = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(fromRelay, &bytes, bytes.count)
                guard count > 0 else { return }
                buffer.append(contentsOf: bytes.prefix(count))
                while let frame = ChromeFrame.next(in: &buffer) {
                    let request = try! JSONDecoder().decode([String: String].self, from: frame.dropFirst(4))
                    for message in answering(request["id"]!) {
                        let sent = ChromeFrame.encode(try! JSONSerialization.data(withJSONObject: message))
                        sent.withUnsafeBytes { _ = write(toRelay, $0.baseAddress, $0.count) }
                    }
                }
            }
        }
    }

    func quit() {
        close(toRelay)
    }

    static func page(
        _ fixture: String, id: String, markdown: String, words: Int = 500, offScreenWords: Int = 250,
        posts: [[String: any Sendable]] = []
    ) -> [String: any Sendable] {
        let file = Bundle.module.url(forResource: "Fixtures/\(fixture).page.json", withExtension: nil)!
        var message = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: any Sendable]
        message["type"] = "page"
        message["id"] = id
        message["markdown"] = markdown
        message["words"] = words
        message["offScreenWords"] = offScreenWords
        message["posts"] = posts
        return message
    }
}

private func eventually(_ condition: () async throws -> Bool) async throws -> Bool {
    for _ in 0..<200 {
        if try await condition() { return true }
        try await Task.sleep(for: .milliseconds(25))
    }
    return false
}

@Suite(.enabled(if: Fixture.isAvailable), .timeLimit(.minutes(1))) struct ChromeLinkTests {
    static let pixels = Data("pixels".utf8)
    static let figure = Data("a figure".utf8)
    static let image = ChromePage.Image(url: "https://example.com/figure.png?size=2", type: "image/png", data: figure)

    static func all(_ images: AsyncStream<ChromePage.Image>) async -> [ChromePage.Image] {
        var arrived: [ChromePage.Image] = []
        for await image in images {
            arrived.append(image)
        }
        return arrived
    }

    private func withLink(
        answering: @escaping @Sendable (_ id: String) -> [[String: any Sendable]], _ body: (ChromeLink) async throws -> Void
    ) async throws {
        let socket = FileManager.default.temporaryDirectory.appendingPathComponent("river-\(UUID().uuidString.prefix(8)).sock")
        defer { try? FileManager.default.removeItem(at: socket) }
        let link = ChromeLink(socket: socket)
        try await link.start()
        let chrome = FakeChrome(socket: socket, answering: answering)
        defer { chrome.quit() }
        try #require(try await eventually { await link.isConnected })
        try await body(link)
    }

    static let jane = SourceLink(title: "@jane: Shipping the new index", url: URL(string: "https://x.com/jane/status/111")!)
    static let sam = SourceLink(title: "@sam: A photo from the harbour", url: URL(string: "https://x.com/sam/status/222")!)

    static func whole(
        _ fixture: String, markdown: String, words: Int = 500, offScreenWords: Int = 250, posts: [SourceLink] = [],
        frame: [Double] = [0, 0, 1, 1]
    ) -> @Sendable (String) -> [[String: any Sendable]] {
        { id in
            [
                FakeChrome.page(
                    fixture, id: id, markdown: markdown, words: words, offScreenWords: offScreenWords,
                    posts: posts.map { ["url": $0.url.absoluteString, "title": $0.title, "frame": frame] }
                ),
                ["type": "image", "id": id, "url": "https://example.com/figure.png?size=2", "mime": "image/png", "data": figure.base64EncodedString()],
                ["type": "image", "id": "another catch", "url": "https://example.com/stray.png", "mime": "image/png", "data": ""],
                ["type": "picture", "id": id, "data": pixels.base64EncodedString()],
                ["type": "done", "id": id],
            ]
        }
    }

    @Test func framesAreTakenOnlyOnceTheyAreWhole() {
        let frame = ChromeFrame.encode(Data("{}".utf8))
        var buffer = Data(frame.prefix(5))
        #expect(ChromeFrame.next(in: &buffer) == nil)
        buffer.append(frame.dropFirst(5))
        buffer.append(frame)
        #expect(ChromeFrame.next(in: &buffer) == frame)
        #expect(ChromeFrame.next(in: &buffer) == frame)
        #expect(ChromeFrame.next(in: &buffer) == nil)
    }

    @Test func thePageChromeSendsArrivesReadTheWayRiverReadsPages() async throws {
        let fixture = try Fixture("arxiv")
        try await withLink(answering: Self.whole("arxiv", markdown: "# Attention")) { link in
            let page = try await link.page(timeout: .seconds(10))
            #expect(page.page == fixture.asRead)
            #expect(page.markdown == "# Attention")
            #expect(page.posts.isEmpty)
            #expect(page.picture == Self.pixels)
            #expect(await Self.all(page.images) == [Self.image])
        }
    }

    @Test func thePostsOnScreenArriveWithThePage() async throws {
        try await withLink(answering: Self.whole("arxiv", markdown: "# Attention", posts: [Self.jane, Self.sam])) { link in
            let page = try await link.page(timeout: .seconds(10))
            #expect(page.posts == [Self.jane, Self.sam])
            #expect(page.crop == nil)
        }
    }

    @Test func thePageIsHandedOverBeforeItsImagesArrive() async throws {
        let answer: @Sendable (String) -> [[String: any Sendable]] = { id in
            [FakeChrome.page("arxiv", id: id, markdown: "# Attention"), ["type": "picture", "id": id, "data": Self.pixels.base64EncodedString()]]
        }
        try await withLink(answering: answer) { link in
            let page = try await link.page(timeout: .milliseconds(400))
            #expect(page.picture == Self.pixels)
            #expect(await Self.all(page.images).isEmpty)
        }
    }

    @Test func imagesSentAfterThePictureStillArrive() async throws {
        let answer: @Sendable (String) -> [[String: any Sendable]] = { id in
            [
                FakeChrome.page("arxiv", id: id, markdown: "# Attention"),
                ["type": "picture", "id": id, "data": Self.pixels.base64EncodedString()],
                ["type": "image", "id": id, "url": Self.image.url, "mime": "image/png", "data": Self.figure.base64EncodedString()],
                ["type": "done", "id": id],
            ]
        }
        try await withLink(answering: answer) { link in
            let page = try await link.page(timeout: .seconds(10))
            #expect(await Self.all(page.images) == [Self.image])
        }
    }

    @Test func aPageChromeCannotReadIsRefused() async throws {
        try await withLink(answering: { [["type": "failed", "id": $0, "reason": "Cannot access a chrome:// URL"]] }) { link in
            await #expect(throws: ChromeLink.Failure.refused("Cannot access a chrome:// URL")) {
                _ = try await link.page(timeout: .seconds(10))
            }
        }
    }

    @Test func anAnswerWithoutItsPictureIsRefused() async throws {
        try await withLink(answering: { [FakeChrome.page("arxiv", id: $0, markdown: ""), ["type": "done", "id": $0]] }) { link in
            await #expect(throws: ChromeLink.Failure.refused("the answer was incomplete")) {
                _ = try await link.page(timeout: .seconds(10))
            }
        }
    }

    @Test func noAnswerInTimeIsATimeoutAndTheNextRequestStillWorks() async throws {
        let first = OSAllocatedUnfairLock(initialState: true)
        let answer = Self.whole("arxiv", markdown: "")
        try await withLink(answering: { id in
            let silent = first.withLock { first in
                defer { first = false }
                return first
            }
            return silent ? [] : answer(id)
        }) { link in
            await #expect(throws: ChromeLink.Failure.timedOut) {
                _ = try await link.page(timeout: .milliseconds(200))
            }
            let page = try await link.page(timeout: .seconds(10))
            #expect(page.picture == Self.pixels)
        }
    }

    @Test func withoutChromeThereIsNothingToAsk() async throws {
        let socket = FileManager.default.temporaryDirectory.appendingPathComponent("river-\(UUID().uuidString.prefix(8)).sock")
        defer { try? FileManager.default.removeItem(at: socket) }
        let link = ChromeLink(socket: socket)
        try await link.start()
        #expect(await !link.isConnected)
        await #expect(throws: ChromeLink.Failure.notConnected) {
            _ = try await link.page()
        }
    }

    @Test func whenChromeQuitsTheLinkIsGone() async throws {
        let socket = FileManager.default.temporaryDirectory.appendingPathComponent("river-\(UUID().uuidString.prefix(8)).sock")
        defer { try? FileManager.default.removeItem(at: socket) }
        let link = ChromeLink(socket: socket)
        try await link.start()
        let chrome = FakeChrome(socket: socket, answering: { _ in [] })
        try #require(try await eventually { await link.isConnected })
        chrome.quit()
        #expect(try await eventually { await !link.isConnected })
    }

    @Test func reconnectingChromeEndsPendingRequestsImmediately() async throws {
        let socket = FileManager.default.temporaryDirectory.appendingPathComponent("river-\(UUID().uuidString.prefix(8)).sock")
        defer { try? FileManager.default.removeItem(at: socket) }
        let link = ChromeLink(socket: socket)
        try await link.start()
        let first = FakeChrome(socket: socket, answering: { _ in [] })
        try #require(try await eventually { await link.isConnected })

        let pending = Task { try await link.page(timeout: .seconds(15)) }
        try await Task.sleep(for: .milliseconds(50))
        let second = FakeChrome(socket: socket, answering: Self.whole("arxiv", markdown: "# Reconnected"))
        defer { second.quit() }

        await #expect(throws: ChromeLink.Failure.disconnected) {
            _ = try await pending.value
        }
        first.quit()
        try await Task.sleep(for: .milliseconds(50))
        try #require(try await eventually { await link.isConnected })
        let page = try await link.page(timeout: .seconds(5))
        #expect(page.markdown == "# Reconnected")
    }

    @Test func pageInfoAcceptsLightweightInfoResponse() async throws {
        let answer: @Sendable (String) -> [[String: any Sendable]] = { id in
            [
                [
                    "type": "info", "id": id,
                    "url": "https://example.com/article", "title": "Rivers",
                    "posts": [["url": Self.jane.url.absoluteString, "title": Self.jane.title]],
                ],
                ["type": "done", "id": id],
            ]
        }
        try await withLink(answering: answer) { link in
            let info = try await link.pageInfo(timeout: .seconds(5))
            #expect(info == ChromePageInfo(url: URL(string: "https://example.com/article"), title: "Rivers", posts: [Self.jane]))
        }
    }

    @Test func pageInfoResolvesFromOldPageMessageWithoutWaitingForPicture() async throws {
        let answer: @Sendable (String) -> [[String: any Sendable]] = { id in
            [FakeChrome.page("arxiv", id: id, markdown: "# Attention")]
        }
        try await withLink(answering: answer) { link in
            let fixture = try Fixture("arxiv")
            let info = try await link.pageInfo(timeout: .milliseconds(400))
            #expect(info.url == fixture.page.url)
            #expect(info.title == fixture.page.title)
        }
    }

    @Test func cancellingPageRequestReturnsImmediately() async throws {
        try await withLink(answering: { _ in [] }) { link in
            let request = Task { try await link.page(timeout: .seconds(15)) }
            try await Task.sleep(for: .milliseconds(50))
            request.cancel()
            await #expect(throws: CancellationError.self) {
                _ = try await request.value
            }
        }
    }

    @Test func theHelperIsRegisteredOnlyWhereChromeIsInstalled() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("river-chrome-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let chrome = home.appendingPathComponent("Google/Chrome")
        let manifest = chrome.appendingPathComponent("NativeMessagingHosts/app.river.catch.json")
        let executable = URL(fileURLWithPath: "/Applications/River.app/Contents/MacOS/River")

        try ChromeHost.register(executable: executable, in: chrome)
        #expect(!FileManager.default.fileExists(atPath: home.path))

        try FileManager.default.createDirectory(at: chrome, withIntermediateDirectories: true)
        try ChromeHost.register(executable: executable, in: chrome)
        let written = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: any Sendable]
        #expect(written?["name"] as? String == "app.river.catch")
        #expect(written?["path"] as? String == "/Applications/River.app/Contents/MacOS/River")
        #expect(written?["type"] as? String == "stdio")
        #expect(written?["allowed_origins"] as? [String] == ["chrome-extension://\(ChromeLink.extensionID)/"])
    }

    @Test func onlyAStartByChromeIsARelay() {
        #expect(ChromeHost.isLaunch(["/Applications/River.app/Contents/MacOS/River", "chrome-extension://\(ChromeLink.extensionID)/"]))
        #expect(!ChromeHost.isLaunch(["/Applications/River.app/Contents/MacOS/River", "-catchOnboarding", "finished"]))
        #expect(!ChromeHost.isLaunch(["chrome-extension://launched/from/an/odd/place"]))
    }
}

@Suite(.enabled(if: Fixture.isAvailable), .timeLimit(.minutes(1))) struct ChromeCatchTests {
    private static let markdown = "# Attention Is All You Need\n\n![Figure 1](https://example.com/figure.png?size=2)\n\nThe dominant sequence transduction models"

    private let chrome = CatchTarget(
        pid: 1, windowID: 1, frame: .zero, title: "", appName: "Google Chrome", bundleID: "com.google.Chrome", bundleURL: nil,
        launchDate: nil
    )

    private func withCatcher(
        _ fixture: Fixture, answering: @escaping @Sendable (_ id: String) -> [[String: any Sendable]],
        _ body: (WindowCatcher, Library, _ kept: URL, CatchProgress) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-chrome-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try Library(directory: directory.appendingPathComponent("library"))
        await library.startEmbedding(with: fixture.embedder(), quiet: .seconds(3600))
        let link = ChromeLink(socket: directory.appendingPathComponent("chrome.sock"))
        try await link.start()
        let extensionInChrome = FakeChrome(socket: directory.appendingPathComponent("chrome.sock"), answering: answering)
        defer { extensionInChrome.quit() }
        for _ in 0..<200 where await !link.isConnected {
            try await Task.sleep(for: .milliseconds(25))
        }
        let kept = directory.appendingPathComponent("caught")
        let progress = await CatchProgress()
        let pages = CaughtPages(directory: kept, library: library)
        try await body(WindowCatcher(library: library, pages: pages, chrome: link, progress: progress), library, kept, progress)
    }

    private func contents(_ file: FileInfo) throws -> Data {
        guard case let .local(url, _) = file.contents else { return Data() }
        return try Data(contentsOf: url)
    }

    @Test func anArticleCaughtInChromeBecomesAMarkdownNoteWithItsImages() async throws {
        let fixture = try Fixture("arxiv")
        try await withCatcher(fixture, answering: ChromeLinkTests.whole("arxiv", markdown: Self.markdown)) { catcher, library, kept, progress in
            guard case .caught(let id) = try await catcher.catchWindow(chrome) else {
                Issue.record("not caught")
                return
            }
            let placed = """
                # Attention Is All You Need

                ![](Google%20Chrome.png)

                ![Figure 1](image-1.png)

                The dominant sequence transduction models
                """
            for _ in 0..<200 where try await library.item(id).text != placed {
                try await Task.sleep(for: .milliseconds(25))
            }
            let item = try await library.item(id)
            #expect(item.text == placed)
            #expect(item.kind == .doc)
            #expect(item.source == .app(name: "Google Chrome", bundleID: "com.google.Chrome", window: fixture.page.title, url: fixture.page.url))
            let files = try await library.files(of: id)
            #expect(files.map(\.name) == ["Google Chrome.png", "image-1.png"])
            #expect(files.map(\.type) == ["public.png", "public.png"])
            #expect(try files.map(contents) == [ChromeLinkTests.pixels, ChromeLinkTests.figure])
            for file in files {
                #expect(try await library.text(of: file.id).isEmpty)
            }
            #expect(FileManager.default.fileExists(atPath: kept.appendingPathComponent(id.rawValue + ".json").path))
            for _ in 0..<200 where await !progress.loading.isEmpty {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(await progress.loading.isEmpty)
        }
    }

    @Test func aNoteStaysLoadingUntilItsImagesAreIn() async throws {
        let fixture = try Fixture("arxiv")
        let unfinished: @Sendable (String) -> [[String: any Sendable]] = { id in
            [
                FakeChrome.page("arxiv", id: id, markdown: Self.markdown),
                ["type": "picture", "id": id, "data": ChromeLinkTests.pixels.base64EncodedString()],
            ]
        }
        try await withCatcher(fixture, answering: unfinished) { catcher, library, _, progress in
            guard case .caught(let id) = try await catcher.catchWindow(chrome) else {
                Issue.record("not caught")
                return
            }
            #expect(await progress.loading == [id])
            #expect(try await library.files(of: id).map(\.name) == ["Google Chrome.png"])
        }
    }

    @Test func aPageThatFitsOnTheScreenIsAScreenshotHoldingTheSameNote() async throws {
        let fixture = try Fixture("issue")
        let answer = ChromeLinkTests.whole("issue", markdown: Self.markdown, words: 500, offScreenWords: 0)
        try await withCatcher(fixture, answering: answer) { catcher, library, _, progress in
            guard case .caught(let id) = try await catcher.catchWindow(chrome) else {
                Issue.record("not caught")
                return
            }
            let placed = """
                # Attention Is All You Need

                ![](Google%20Chrome.png)

                ![Figure 1](image-1.png)

                The dominant sequence transduction models
                """
            let picture = try #require(try await library.files(of: id).first)
            for _ in 0..<200 where try await library.text(of: picture.id)[0] != placed {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(try await library.item(id).text == "# Attention Is All You Need")
            #expect(try await library.item(id).kind == .picture)
            #expect(try await library.text(of: picture.id) == [0: placed])
            #expect(try await library.files(of: id).map(\.name) == ["Google Chrome.png", "image-1.png"])
            for _ in 0..<200 where await !progress.loading.isEmpty {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(await progress.loading.isEmpty)
        }
    }

    @Test func aFeedShowingOnePostIsSavedWithThatPostsLinkAndCroppedToIt() async throws {
        let fixture = try Fixture("issue")
        let view = fixture.page.view
        let left: Double = view[0] + view[2] / 4
        let top: Double = view[1] + view[3] / 2
        let frame: [Double] = [left, top, view[2] / 2, view[3] / 4]
        let answer = ChromeLinkTests.whole(
            "issue", markdown: Self.markdown, words: 40, offScreenWords: 0, posts: [ChromeLinkTests.jane], frame: frame
        )
        try await withCatcher(fixture, answering: answer) { catcher, library, _, progress in
            guard case .caught(let id) = try await catcher.catchWindow(chrome) else {
                Issue.record("not caught")
                return
            }
            let item = try await library.item(id)
            #expect(item.kind == .picture)
            #expect(item.source == .app(
                name: "Google Chrome", bundleID: "com.google.Chrome", window: fixture.page.title, url: ChromeLinkTests.jane.url
            ))
            #expect(try await library.sources(of: id).isEmpty)
            let crop = try #require(try await library.files(of: id).first?.crop)
            let cropped: [Double] = [crop.x, crop.y, crop.width, crop.height]
            let wanted: [Double] = [0.25, 0.5, 0.5, 0.25]
            for (got, want) in zip(cropped, wanted) {
                #expect(abs(got - want) < 0.001)
            }
            for _ in 0..<200 where await !progress.loading.isEmpty {
                try await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    @Test func aFeedShowingSeveralPostsKeepsALinkToEach() async throws {
        let fixture = try Fixture("issue")
        let posts = [ChromeLinkTests.jane, ChromeLinkTests.sam]
        let answer = ChromeLinkTests.whole("issue", markdown: Self.markdown, words: 40, offScreenWords: 0, posts: posts)
        try await withCatcher(fixture, answering: answer) { catcher, library, _, progress in
            guard case .caught(let id) = try await catcher.catchWindow(chrome) else {
                Issue.record("not caught")
                return
            }
            let item = try await library.item(id)
            #expect(item.source == .app(name: "Google Chrome", bundleID: "com.google.Chrome", window: fixture.page.title, url: fixture.page.url))
            #expect(try await library.sources(of: id) == posts)
            #expect(try await library.files(of: id).first?.crop == nil)
            for _ in 0..<200 where await !progress.loading.isEmpty {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(try await library.sources(of: id) == posts)
        }
    }

    @Test func aShortPageThatSpillsPastTheScreenStaysAScreenshot() async throws {
        let fixture = try Fixture("issue")
        let answer = ChromeLinkTests.whole("issue", markdown: Self.markdown, words: 180, offScreenWords: 120)
        try await withCatcher(fixture, answering: answer) { catcher, library, _, progress in
            guard case .caught(let id) = try await catcher.catchWindow(chrome) else {
                Issue.record("not caught")
                return
            }
            #expect(try await library.item(id).kind == .picture)
            for _ in 0..<200 where await !progress.loading.isEmpty {
                try await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    @Test func aChromePageIsCaughtWithoutAskingTheEmbedder() async throws {
        let fixture = try Fixture("arxiv")
        let asked = Asked()
        try await withCatcher(fixture, answering: ChromeLinkTests.whole("arxiv", markdown: Self.markdown)) { catcher, library, _, _ in
            await library.startEmbedding(with: fixture.embedder(recording: asked, knowingAnyText: true), quiet: .seconds(3600))
            guard case .caught = try await catcher.catchWindow(chrome) else {
                Issue.record("not caught")
                return
            }
            #expect(await asked.texts.isEmpty)
        }
    }

    private static func pdf(title: String?, pages: [String]) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let info = title.map { [kCGPDFContextTitle: $0] as CFDictionary }
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, info)!
        for page in pages {
            context.beginPDFPage(nil)
            context.textPosition = CGPoint(x: 72, y: 600)
            let font = CTFontCreateWithName("Helvetica" as CFString, 18, nil)
            let text = NSAttributedString(string: page, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private static func showing(_ pdf: Data) -> @Sendable (String) -> [[String: any Sendable]] {
        { id in
            [
                ["type": "pdf", "id": id, "data": pdf.base64EncodedString()],
                FakeChrome.page("arxiv", id: id, markdown: "", words: 0, offScreenWords: 0),
                ["type": "picture", "id": id, "data": ChromeLinkTests.pixels.base64EncodedString()],
                ["type": "done", "id": id],
            ]
        }
    }

    @Test func aPDFOpenInChromeIsSavedAsAFile() async throws {
        let fixture = try Fixture("arxiv")
        let paper = Self.pdf(title: "A Study of Rivers", pages: ["Sediment moves downstream", "Deltas form slowly"])
        try await withCatcher(fixture, answering: Self.showing(paper)) { catcher, library, _, _ in
            guard case .caught(let id) = try await catcher.catchWindow(chrome) else {
                Issue.record("not caught")
                return
            }
            let item = try await library.item(id)
            #expect(item.kind == .file)
            #expect(item.text == "# A Study of Rivers")
            #expect(item.source == .app(name: "Google Chrome", bundleID: "com.google.Chrome", window: fixture.page.title, url: fixture.page.url))
            let files = try await library.files(of: id)
            #expect(files.map(\.type) == ["public.jpeg", "com.adobe.pdf"])
            let original = try #require(files.original)
            #expect(try contents(original) == paper)
            await library.startReading()
            #expect(try await eventually { try await library.text(of: original.id).keys.sorted() == [0, 1] })
        }
    }

    @Test func aPDFOnThisMacIsReadFromDiskWhenTheExtensionMayNotSeeIt() async throws {
        let fixture = try Fixture("arxiv")
        let paper = Self.pdf(title: nil, pages: ["Sediment moves downstream"])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("river-pdf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("My Paper.PDF")
        try paper.write(to: file)
        try await withCatcher(fixture, answering: { _ in [] }) { catcher, library, _, _ in
            let picture = try await CatchEncoder.encode(data: ChromeLinkTests.pixels)
            defer { try? FileManager.default.removeItem(at: picture.file) }
            let caught = CaughtText(text: "viewer buttons", url: file, method: .walk, page: fixture.asRead)
            guard case .caught(let id) = try await catcher.save(caught, from: chrome, picture: picture).outcome else {
                Issue.record("not caught")
                return
            }
            #expect(try await library.item(id).text == "# My Paper")
            let original = try #require(try await library.files(of: id).original)
            #expect(original.name == "My Paper.PDF")
            #expect(try contents(original) == paper)
        }
    }

    @Test func aBrokenPDFIsCaughtLikeAnyOtherPage() async throws {
        let fixture = try Fixture("arxiv")
        try await withCatcher(fixture, answering: Self.showing(Data("not a pdf".utf8))) { catcher, library, _, _ in
            guard case .caught(let id) = try await catcher.catchWindow(chrome) else {
                Issue.record("not caught")
                return
            }
            #expect(try await library.item(id).kind == .picture)
            #expect(try await library.files(of: id).map(\.name) == ["Google Chrome.png"])
        }
    }

    @Test func aPageChromeWillNotGiveIsReadFromTheWindowInstead() async throws {
        let fixture = try Fixture("arxiv")
        try await withCatcher(fixture, answering: { [["type": "failed", "id": $0, "reason": "Cannot access a chrome:// URL"]] }) { catcher, library, _, _ in
            await #expect(throws: WindowCapture.Failure.self) {
                _ = try await catcher.catchWindow(chrome)
            }
            let saved = try await library.items()
            #expect(saved.isEmpty)
        }
    }

    private static func picture(saying words: String) -> CGImage {
        let context = CGContext(
            data: nil, width: 900, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 160))
        let font = CTFontCreateWithName("Helvetica" as CFString, 56, nil)
        let text = NSAttributedString(string: words, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        context.textPosition = CGPoint(x: 30, y: 60)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        return context.makeImage()!
    }

    @Test func aRegionKeepsOnlyItsOwnPictureAndTextWithThePageLink() async throws {
        let fixture = try Fixture("arxiv")
        try await withCatcher(fixture, answering: ChromeLinkTests.whole("arxiv", markdown: Self.markdown)) { catcher, library, kept, _ in
            let id = try #require(try await catcher.catchRegion(chrome) { Self.picture(saying: "Only this harbour") })
            let item = try await library.item(id)
            #expect(item.kind == .picture)
            #expect(item.source == .app(name: "Google Chrome", bundleID: "com.google.Chrome", window: fixture.page.title, url: fixture.page.url))
            let files = try await library.files(of: id)
            #expect(files.count == 1)
            let file = try #require(files.first)
            #expect(file.crop == nil)
            #expect(try await eventually {
                (try await library.text(of: file.id)[0] ?? "").contains("Only this harbour")
            })
            let text = try #require(try await library.text(of: file.id)[0])
            #expect(!text.contains("sequence transduction"))
            #expect(!FileManager.default.fileExists(atPath: kept.appendingPathComponent(id.rawValue + ".json").path))
        }
    }

    @Test func aRegionUsesLightweightChromeInfoAndDoesNotWaitOnSlowChrome() async throws {
        let fixture = try Fixture("arxiv")
        let infoAnswer: @Sendable (String) -> [[String: any Sendable]] = { id in
            [
                [
                    "type": "info", "id": id,
                    "url": "https://x.com/home", "title": "Home",
                    "posts": [["url": ChromeLinkTests.jane.url.absoluteString, "title": ChromeLinkTests.jane.title]],
                ],
                ["type": "done", "id": id],
            ]
        }
        try await withCatcher(fixture, answering: infoAnswer) { catcher, library, _, _ in
            let id = try #require(try await catcher.catchRegion(chrome) { Self.picture(saying: "Harbour light") })
            let item = try await library.item(id)
            #expect(item.source == .app(
                name: "Google Chrome", bundleID: "com.google.Chrome", window: "Home", url: ChromeLinkTests.jane.url
            ))
        }

        try await withCatcher(fixture, answering: { _ in [] }) { catcher, library, _, _ in
            let clock = ContinuousClock()
            let start = clock.now
            let id = try #require(try await catcher.catchRegion(chrome) { Self.picture(saying: "Quick crop") })
            let elapsed = clock.now - start
            #expect(elapsed < .seconds(2))
            guard case .app(_, _, _, let url)? = try await library.item(id).source else {
                Issue.record("no source")
                return
            }
            #expect(url == nil)
        }
    }

    @Test func aRegionIsCaughtWithoutAPageWhenChromeWillNotGiveIt() async throws {
        let fixture = try Fixture("arxiv")
        try await withCatcher(fixture, answering: { [["type": "failed", "id": $0, "reason": "Cannot access a chrome:// URL"]] }) { catcher, library, _, _ in
            let id = try #require(try await catcher.catchRegion(chrome) { Self.picture(saying: "Only this harbour") })
            guard case .app(_, _, _, let url)? = try await library.item(id).source else {
                Issue.record("no source")
                return
            }
            #expect(url == nil)
        }
    }

    @Test(arguments: ["Only this harbour", ""]) func aRegionSaysWhetherItHasText(_ words: String) async throws {
        let fixture = try Fixture("arxiv")
        try await withCatcher(fixture, answering: ChromeLinkTests.whole("arxiv", markdown: Self.markdown)) { catcher, _, _, _ in
            let (answers, answer) = AsyncStream.makeStream(of: (Item.ID, Bool).self)
            let id = try await catcher.catchRegion(chrome) { Self.picture(saying: words) } didRead: { answer.yield(($0, $1)) }
            let read = await answers.first { _ in true }
            #expect(read?.0 == id)
            #expect(read?.1 == !words.isEmpty)
        }
    }

    @Test func cancellingARegionSavesNothing() async throws {
        let fixture = try Fixture("arxiv")
        try await withCatcher(fixture, answering: ChromeLinkTests.whole("arxiv", markdown: Self.markdown)) { catcher, library, _, _ in
            let caught = try await catcher.catchRegion(chrome) { nil }
            #expect(caught == nil)
            let saved = try await library.items()
            #expect(saved.isEmpty)
        }
    }
}
