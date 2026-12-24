import CoreGraphics
import Foundation
import Gemmbeddings
import RiverLibrary
import Testing
@testable import RiverMacCapture

struct Fixture: Sendable, CustomTestStringConvertible {
    static let isAvailable = Bundle.module.url(forResource: "Fixtures/arxiv.page.json", withExtension: nil) != nil
    static let all = isAvailable ? ["arxiv", "issue", "profile"].map { try! Fixture($0) } : []

    struct Tree: Decodable, Sendable {
        let role: String
        let subrole: String?
        let text: String?
        let frame: [Double]?
        let children: [Tree]

        var node: PageNode {
            PageNode(
                role: role, subrole: subrole, text: text,
                frame: frame.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }, children: children.map(\.node)
            )
        }
    }

    struct Page: Decodable, Sendable {
        let url: URL
        let title: String
        let view: [Double]
        let root: Tree
    }

    struct Block: Decodable, Sendable {
        let text: String
        let kind: String
        let onScreen: Bool
        let links: Int
        let linkShare: Float
        let nesting: Int
        let regions: [String]
    }

    struct Judged: Decodable, Sendable {
        let chunks: [String]
        let keep: [Float]
        let oneThing: Float
        let article: Float
        let saved: [String]
    }

    struct Expected: Decodable, Sendable {
        let blocks: [Block]
        let whole: Judged
        let asRead: Judged
        let texts: [String]
        let sureToDrop: Float
        let sureOneThing: Float
        let sureArticle: Float
    }

    let name: String
    let page: Page
    let expected: Expected
    let rows: [Float]
    let pageRow: [Float]
    let vectors: [String: [Float]]

    var testDescription: String { name }
    var view: CGRect { CGRect(x: page.view[0], y: page.view[1], width: page.view[2], height: page.view[3]) }
    var whole: CaughtPage { CaughtPage(root: page.root.node, view: view, title: page.title, url: page.url) }
    var asRead: CaughtPage { CaughtPage(root: Self.asReaderLeaves(page.root.node), view: view, title: page.title, url: page.url) }
    var chunks: [PageChunk] { PageChunks.chunks(of: PageBlocks.blocks(in: whole.root, view: view)) }

    init(_ name: String) throws {
        func file(_ ending: String) throws -> Data {
            guard let url = Bundle.module.url(forResource: "Fixtures/\(name).\(ending)", withExtension: nil) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return try Data(contentsOf: url)
        }
        func numbers(_ ending: String) throws -> [Float] {
            try file(ending).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        self.name = name
        page = try JSONDecoder().decode(Page.self, from: file("page.json"))
        expected = try JSONDecoder().decode(Expected.self, from: file("expected.json"))
        rows = try numbers("rows.f32")
        pageRow = try numbers("pageRow.f32")
        let all = try numbers("vectors.f32")
        vectors = Dictionary(uniqueKeysWithValues: expected.texts.enumerated().map { ($1, Array(all[$0 * 512..<($0 + 1) * 512])) })
    }

    static func asReaderLeaves(_ node: PageNode) -> PageNode {
        var node = node
        node.children = PageText.isSkipped(role: node.role, subrole: node.subrole) ? [] : node.children.map(asReaderLeaves)
        return node
    }

    func isNote(_ page: CaughtPage, _ judged: Judged) -> Bool {
        let chunks = PageChunks.chunks(of: PageBlocks.blocks(in: page.root, view: page.view))
        let offScreen = Set(chunks.filter { !$0.onScreen }.map(\.text))
        var words = 0
        var offScreenWords = 0
        for saved in judged.saved {
            let count = Declutter.wordCount(saved)
            words += count
            if offScreen.contains(saved) {
                offScreenWords += count
            }
        }
        return Declutter.isNote(words: words, offScreenWords: offScreenWords)
    }

    func embedder(recording asked: Asked = Asked(), knowingAnyText: Bool = false) -> TextEmbedder {
        TextEmbedder(
            model: "fixture", maxTokens: 512, minimumScore: 0.99,
            countTokens: { $0.unicodeScalars.count / 4 },
            embedDocuments: { [vectors] texts in
                await asked.add(texts)
                return try texts.map { .success(try #require(vectors[$0] ?? (knowingAnyText ? vectors.values.first : nil))) }
            },
            embedQuery: { _ in [] }
        )
    }
}

actor Asked {
    private(set) var texts: [String] = []

    func add(_ new: [String]) {
        texts += new
    }
}

struct PageBlocksTests {
    private func text(_ value: String) -> PageNode {
        PageNode(role: "AXStaticText", text: value)
    }

    private func link(_ value: String) -> PageNode {
        PageNode(role: "AXLink", children: [text(value)])
    }

    private func group(_ children: PageNode..., subrole: String? = nil) -> PageNode {
        PageNode(role: "AXGroup", subrole: subrole, children: children)
    }

    private func blocks(_ children: PageNode...) -> [PageBlock] {
        PageBlocks.blocks(in: PageNode(role: "AXWebArea", children: children), view: .zero)
    }

    @Test func aSentenceWithALinkInItIsOneBlock() {
        let found = blocks(group(text("See the"), link("docs"), text("for more.")))
        #expect(found.map(\.text) == ["See the docs for more."])
        #expect(found[0].kind == .text)
        #expect(found[0].links == 1)
        #expect(found[0].linkShare == 0.18)
    }

    @Test func aCommentAndItsActionLinksAreSeparateBlocks() {
        let found = blocks(group(group(group(text("Well said, thank you"))), link("REPLY"), link("SHARE")))
        #expect(found.map(\.text) == ["Well said, thank you", "REPLY", "SHARE"])
        #expect(found.map(\.kind) == [.text, .link, .link])
    }

    @Test func buttonsAndFieldsAddNothingAndSplitWhatIsAroundThem() {
        let found = blocks(group(text("Before"), PageNode(role: "AXButton", text: "Like"), text("After")))
        #expect(found.map(\.text) == ["Before", "After"])
    }

    @Test func aHeadingIsOneBlockWithItsLinksInside() {
        let found = blocks(PageNode(role: "AXHeading", text: "2", children: [link("From March 13")]))
        #expect(found.map(\.text) == ["From March 13"])
        #expect(found[0].kind == .heading)
    }

    @Test func anImageIsKnownByItsDescriptionNotItsFileName() {
        let found = blocks(group(PageNode(role: "AXImage", text: "A harbour at dusk"), PageNode(role: "AXImage", text: "hero-2x.png")))
        #expect(found.map(\.text) == ["A harbour at dusk"])
        #expect(found[0].kind == .image)
    }

    @Test func aTablesCellsAreReadOnce() {
        let cell = PageNode(role: "AXCell", children: [text("42")])
        let table = PageNode(role: "AXTable", children: [
            PageNode(role: "AXRow", children: [cell]), PageNode(role: "AXColumn", children: [cell]), group(cell),
        ])
        #expect(blocks(table).map(\.text) == ["42"])
    }

    @Test func aBlockKnowsTheRegionsAroundItAndHowDeepItSits() {
        let found = blocks(group(PageNode(role: "AXList", subrole: "AXContentList", children: [group(text("Item"))]), subrole: "AXLandmarkMain"))
        #expect(found[0].regions == ["ContentList", "LandmarkMain", "WebArea"])
        #expect(found[0].nesting == 4)
    }

    @Test func onlyWhatOverlapsTheViewIsOnScreen() {
        let view = CGRect(x: 0, y: 100, width: 800, height: 600)
        func line(_ value: String, y: Double) -> PageNode {
            group(PageNode(role: "AXStaticText", text: value, frame: CGRect(x: 10, y: y, width: 300, height: 20)))
        }
        let page = PageNode(role: "AXWebArea", children: [line("above", y: 40), line("showing", y: 400), line("below", y: 700)])
        #expect(PageBlocks.blocks(in: page, view: view).map(\.onScreen) == [false, true, false])
    }

    @Test(arguments: Fixture.all)
    func aRealPageIsGroupedTheWayTheTrainingPagesWere(_ fixture: Fixture) throws {
        let found = PageBlocks.blocks(in: fixture.whole.root, view: fixture.view)
        try #require(found.count == fixture.expected.blocks.count)
        for (block, expected) in zip(found, fixture.expected.blocks) {
            #expect(block.text == expected.text)
            #expect("\(block.kind)" == expected.kind)
            #expect(block.onScreen == expected.onScreen)
            #expect(block.links == expected.links)
            #expect(block.linkShare == expected.linkShare)
            #expect(block.nesting == expected.nesting)
            #expect(block.regions == expected.regions)
        }
    }
}

struct PageChunksTests {
    private func block(_ text: String, in region: String = "LandmarkMain", onScreen: Bool = true) -> PageBlock {
        PageBlock(kind: .text, text: text, onScreen: onScreen, links: 0, linkShare: 0, nesting: 2, regions: [region, "WebArea"])
    }

    @Test func neighbouringBlocksShareAChunkUntilItIsFull() {
        let paragraph = String(repeating: "word ", count: 139) + "end"
        let chunks = PageChunks.chunks(of: [block(paragraph), block(paragraph), block(paragraph)])
        #expect(chunks.map(\.blocks.count) == [2, 1])
        #expect(chunks[0].text == paragraph + "\n" + paragraph)
    }

    @Test func aChunkNeverCrossesFromOneRegionIntoAnother() {
        let chunks = PageChunks.chunks(of: [
            block("Home", in: "LandmarkNavigation"), block("About", in: "LandmarkNavigation"), block("The story"), block("© 2026", in: "LandmarkContentInfo"),
        ])
        #expect(chunks.map(\.text) == ["Home\nAbout", "The story", "© 2026"])
    }

    @Test func aChunkNeverCrossesTheEdgeOfTheScreen() {
        let chunks = PageChunks.chunks(of: [block("seen"), block("also seen"), block("below", onScreen: false), block("further below", onScreen: false)])
        #expect(chunks.map(\.text) == ["seen\nalso seen", "below\nfurther below"])
        #expect(chunks.map(\.onScreen) == [true, false])
    }

    @Test(.enabled(if: Fixture.isAvailable)) func longTextsAreCutWhereTheTrainingCodeCutsThem() throws {
        struct Case: Decodable {
            let text: String
            let pieces: [String]
        }
        let file = try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/pieces.json", withExtension: nil)!)
        let cases = try JSONDecoder().decode([Case].self, from: file)
        try #require(cases.count == 5)
        for example in cases {
            #expect(PageChunks.pieces(example.text) == example.pieces)
        }
    }

    @Test(arguments: Fixture.all)
    func aRealPageIsCutTheWayTheTrainingPagesWere(_ fixture: Fixture) {
        #expect(fixture.chunks.map(\.text) == fixture.expected.whole.chunks)
    }

    @Test(arguments: Fixture.all)
    func theModelIsToldTheSameNumbersAsInTraining(_ fixture: Fixture) throws {
        let chunks = fixture.chunks
        let vectors = try chunks.map { try #require(fixture.vectors[$0.text]) }
        let told = PageChunks.rows(chunks, vectors: vectors, title: try #require(fixture.vectors[fixture.page.title]), url: fixture.page.url)
        try #require(told.chunks.count == fixture.rows.count)
        try #require(told.chunks.count == chunks.count * ClutterModel.chunkWidth)
        try #require(told.page.count == ClutterModel.pageWidth && fixture.pageRow.count == ClutterModel.pageWidth)
        for (at, (mine, theirs)) in zip(told.chunks, fixture.rows).enumerated() {
            #expect(abs(mine - theirs) < 1e-5, "chunk \(at / ClutterModel.chunkWidth), number \(at % ClutterModel.chunkWidth)")
        }
        for (at, (mine, theirs)) in zip(told.page, fixture.pageRow).enumerated() {
            #expect(abs(mine - theirs) < 1e-5, "page number \(at)")
        }
    }
}

@Suite(.enabled(if: Fixture.isAvailable)) struct ClutterModelTests {
    @Test(arguments: Fixture.all)
    func theModelGivesTheSameVerdictsAsWhenItWasMade(_ fixture: Fixture) throws {
        let verdict = try ClutterModel.bundled.get().judge(chunks: fixture.rows, page: fixture.pageRow)
        try #require(verdict.keep.count == fixture.expected.whole.keep.count)
        for (mine, theirs) in zip(verdict.keep, fixture.expected.whole.keep) {
            #expect(abs(mine - theirs) < 1e-4)
        }
        #expect(abs(verdict.oneThing - fixture.expected.whole.oneThing) < 1e-4)
        #expect(abs(verdict.article - fixture.expected.whole.article) < 1e-4)
    }

    @Test func aPageWithNothingOnItGetsNoVerdicts() throws {
        let verdict = try ClutterModel.bundled.get().judge(chunks: [], page: [Float](repeating: 0, count: ClutterModel.pageWidth))
        #expect(verdict.keep.isEmpty)
    }

    @Test func aFileOfTheWrongSizeIsRefused() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bin")
        try Data(count: 400).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(throws: ClutterModel.Failure.self) { try ClutterModel(contentsOf: file) }
    }
}

@Suite(.enabled(if: Fixture.isAvailable), .timeLimit(.minutes(1))) struct DeclutterTests {
    private func chunk(_ text: String, onScreen: Bool) -> PageChunk {
        PageChunk(blocks: [PageBlock(kind: .text, text: text, onScreen: onScreen, links: 0, linkShare: 0, nesting: 1, regions: [])])
    }

    private var chunks: [PageChunk] {
        [chunk("menu", onScreen: true), chunk("headline", onScreen: true), chunk("the rest", onScreen: false)]
    }

    @Test func onAListOnlyWhatWasOnScreenIsSaved() {
        #expect(Declutter.chosen(chunks, ClutterModel.Verdict(keep: [0.02, 0.9, 0.9], oneThing: 0.05, article: 0)) == [1])
    }

    @Test func onAPageAboutOneThingTheRestOfThePageIsSavedToo() {
        #expect(Declutter.chosen(chunks, ClutterModel.Verdict(keep: [0.02, 0.9, 0.9], oneThing: 0.8, article: 0)) == [1, 2])
    }

    @Test func aChunkIsDroppedOnlyWhenTheModelIsSure() {
        #expect(Declutter.chosen(chunks, ClutterModel.Verdict(keep: [0.3, 0.9, 0.9], oneThing: 0.05, article: 0)) == [0, 1])
    }

    @Test(arguments: Fixture.all)
    func theCutOffsAreTheOnesUsedInTraining(_ fixture: Fixture) {
        #expect(Declutter.sureToDrop == fixture.expected.sureToDrop)
        #expect(Declutter.sureOneThing == fixture.expected.sureOneThing)
    }

    @Test(arguments: Fixture.all)
    func aRealPageIsCleanedTheWayTheTrainingCodeCleansIt(_ fixture: Fixture) async throws {
        for (page, expected) in [(fixture.whole, fixture.expected.whole), (fixture.asRead, fixture.expected.asRead)] {
            let cleaned = try await Declutter(embedder: fixture.embedder()).cleaned(page)
            #expect(cleaned.chunks == expected.chunks.count)
            #expect(abs(cleaned.oneThing - expected.oneThing) < 1e-4)
            #expect(cleaned.isNote == fixture.isNote(page, expected))
            #expect(cleaned.title == fixture.vectors[page.title])
            #expect(cleaned.text.passages.map(\.text) == expected.saved)
            #expect(cleaned.text.passages.map(\.vector) == expected.saved.map { fixture.vectors[$0] })
            #expect(cleaned.text.model == "fixture")
        }
    }

    @Test func aPageOnAListSavesLessThanThePageHolds() throws {
        let profile = try Fixture("profile").expected.whole
        let kept = zip(profile.chunks, profile.keep).filter { $1 > Declutter.sureToDrop }.map(\.0)
        #expect(profile.oneThing < Declutter.sureOneThing)
        #expect(profile.saved.count < kept.count)
    }

    @Test func aPageAboutOneThingSavesWhatWasBelowTheScreenToo() throws {
        let fixture = try Fixture("issue")
        let below = fixture.chunks.filter { !$0.onScreen }.map(\.text)
        #expect(fixture.expected.whole.oneThing >= Declutter.sureOneThing)
        #expect(!Set(below).isDisjoint(with: fixture.expected.whole.saved))
    }

    @Test func onlyALongPageThatRunsPastTheScreenBecomesANote() async throws {
        for (name, isNote) in [("arxiv", false), ("issue", true), ("profile", false)] {
            let fixture = try Fixture(name)
            #expect(try await Declutter(embedder: fixture.embedder()).cleaned(fixture.asRead).isNote == isNote)
        }
        #expect(!Declutter.isNote(words: 120, offScreenWords: 120))
        #expect(!Declutter.isNote(words: 500, offScreenWords: 40))
        #expect(!Declutter.isNote(words: 349, offScreenWords: 200))
        #expect(Declutter.isNote(words: 350, offScreenWords: 150))
    }

    @Test func aChunkTooLongForOneVectorGoesWithoutOne() async throws {
        let fixture = try Fixture("arxiv")
        let tight = TextEmbedder(
            model: "fixture", maxTokens: 100, minimumScore: 0.99, countTokens: { $0.unicodeScalars.count / 4 },
            embedDocuments: fixture.embedder().embedDocuments, embedQuery: { _ in [] }
        )
        let cleaned = try await Declutter(embedder: tight).cleaned(fixture.whole)
        #expect(cleaned.text.passages.map(\.text) == fixture.expected.whole.saved)
        for passage in cleaned.text.passages {
            #expect(passage.vector.isEmpty == (passage.text.unicodeScalars.count / 4 > 100))
        }
        #expect(cleaned.text.passages.contains { $0.vector.isEmpty })
    }

    @Test func anEmbedderThatAnswersShortIsAFailureNotACrash() async throws {
        let fixture = try Fixture("arxiv")
        let short = TextEmbedder(
            model: "fixture", maxTokens: 512, minimumScore: 0.99, countTokens: { _ in 1 },
            embedDocuments: { texts in texts.dropLast().map { _ in .success([Float](repeating: 0.1, count: 512)) } },
            embedQuery: { _ in [] }
        )
        await #expect(throws: Declutter.Failure.self) { try await Declutter(embedder: short).cleaned(fixture.whole) }
    }

    @Test func vectorsOfAnotherSizeAreAFailureNotACrash() async throws {
        let fixture = try Fixture("arxiv")
        let small = TextEmbedder(
            model: "fixture", maxTokens: 512, minimumScore: 0.99, countTokens: { _ in 1 },
            embedDocuments: { texts in texts.map { _ in .success([Float](repeating: 0.1, count: 256)) } },
            embedQuery: { _ in [] }
        )
        await #expect(throws: Declutter.Failure.self) { try await Declutter(embedder: small).cleaned(fixture.whole) }
    }
}

@Suite(.enabled(if: Fixture.isAvailable), .timeLimit(.minutes(1))) struct CatchSavingTests {
    private struct Catching {
        let catcher: WindowCatcher
        let library: Library
        let pages: CaughtPages
        let kept: URL
        let picture: EncodedCatch
    }

    private func withCatcher(_ body: (Catching) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-catching-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try Library(directory: directory.appendingPathComponent("library"))
        let picture = directory.appendingPathComponent("picture.heic")
        try Data("pixels".utf8).write(to: picture)
        let kept = directory.appendingPathComponent("caught")
        let pages = CaughtPages(directory: kept, library: library)
        try await body(Catching(
            catcher: WindowCatcher(library: library, pages: pages), library: library, pages: pages, kept: kept,
            picture: EncodedCatch(file: picture)
        ))
    }

    private struct Kept: Decodable, Equatable {
        let item: Item.ID
        let page: CaughtPage
    }

    private func kept(in folder: URL) throws -> [Kept] {
        try ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .map { try JSONDecoder().decode(Kept.self, from: Data(contentsOf: folder.appendingPathComponent($0))) }
    }

    private let chrome = CatchTarget(
        pid: 1, windowID: 1, frame: .zero, title: "A page", appName: "Google Chrome", bundleID: "com.google.Chrome", bundleURL: nil,
        launchDate: nil
    )

    private func read(_ page: CaughtPage) -> CaughtText {
        CaughtText(text: PageText.text(from: page.root), url: page.url, method: .walk, page: page)
    }

    private func saved(_ catching: Catching, _ caught: CaughtText) async throws -> (item: Item, pageText: [Int: String]) {
        guard case .caught(let id) = try await catching.catcher.save(caught, from: chrome, picture: catching.picture).outcome else {
            throw CocoaError(.featureUnsupported)
        }
        let file = try #require(try await catching.library.files(of: id).first)
        return (try await catching.library.item(id), try await catching.library.text(of: file.id))
    }

    @Test(arguments: Fixture.all)
    func aCaughtPageIsSavedCleanedAndDocsAreEmbeddedByIndexer(_ fixture: Fixture) async throws {
        try await withCatcher { catching in
            let asked = Asked()
            await catching.library.startEmbedding(
                with: fixture.embedder(recording: asked, knowingAnyText: true), quiet: .seconds(3600)
            )
            let page = fixture.asRead
            let (item, pageText) = try await saved(catching, read(page))

            let note = "# A page\n\n![](Google%20Chrome.heic)\n\n" + fixture.expected.asRead.saved.joined(separator: "\n")
            let isNote = fixture.isNote(page, fixture.expected.asRead)
            if isNote {
                #expect(item.text == note)
                #expect(item.kind == .doc)
                #expect(pageText.isEmpty)
            } else {
                #expect(item.text == "# A page")
                #expect(item.kind == .picture)
                #expect(pageText == [0: note])
            }
            #expect(item.source == .app(name: "Google Chrome", bundleID: "com.google.Chrome", window: "A page", url: page.url))
            #expect(try kept(in: catching.kept) == [Kept(item: item.id, page: page)])
            let askedForThePage = await asked.texts.count
            #expect(askedForThePage == fixture.expected.asRead.chunks.count + 1)
            await catching.library.flushEmbedding()
            let afterFlush = await asked.texts.count
            #expect(isNote ? afterFlush > askedForThePage : afterFlush == askedForThePage)
        }
    }

    @Test func aPageCaughtBeforeTheModelIsReadyIsNotSaved() async throws {
        let fixture = try Fixture("arxiv")
        try await withCatcher { catching in
            let outcome = try await catching.catcher.save(read(fixture.asRead), from: chrome, picture: catching.picture).outcome
            #expect(outcome == .modelNotReady)
            #expect(try await catching.library.items().isEmpty)
            #expect(try kept(in: catching.kept).isEmpty)
        }
    }

    @Test func aPageThatCannotBeCleanedIsNotSaved() async throws {
        let fixture = try Fixture("arxiv")
        try await withCatcher { catching in
            let failing = TextEmbedder(
                model: "fixture", maxTokens: 512, minimumScore: 0.99, countTokens: { _ in 1 },
                embedDocuments: { texts in texts.map { _ in .failure(CocoaError(.featureUnsupported)) } }, embedQuery: { _ in [] }
            )
            await catching.library.startEmbedding(with: failing, quiet: .seconds(3600))
            await #expect(throws: CocoaError.self) {
                _ = try await catching.catcher.save(read(fixture.asRead), from: chrome, picture: catching.picture)
            }
            let saved = try await catching.library.items()
            #expect(saved.isEmpty)
            #expect(try kept(in: catching.kept).isEmpty)
        }
    }

    @Test func aWindowWithNoPageIsSavedWholeWithItsPictureWithoutTheModel() async throws {
        try await withCatcher { catching in
            let (item, pageText) = try await saved(catching, CaughtText(text: "words in a window", url: nil, method: .walk))
            #expect(item.text == "# A page")
            #expect(pageText == [0: "# A page\n\n![](Google%20Chrome.heic)\n\nwords in a window"])
            #expect(try kept(in: catching.kept).isEmpty)
        }
    }

    @Test func aPageWithNothingWorthKeepingIsSavedWhole() async throws {
        let fixture = try Fixture("arxiv")
        try await withCatcher { catching in
            await catching.library.startEmbedding(with: fixture.embedder(), quiet: .seconds(3600))
            let empty = CaughtPage(root: PageNode(role: "AXWebArea"), view: fixture.view, title: "A page", url: nil)
            let (item, pageText) = try await saved(catching, CaughtText(text: "words on a canvas", url: nil, method: .recognition, page: empty))
            #expect(item.text == "# A page")
            #expect(pageText == [0: "# A page\n\n![](Google%20Chrome.heic)\n\nwords on a canvas"])
            #expect(try kept(in: catching.kept) == [Kept(item: item.id, page: empty)])
        }
    }

    @Test func theKeptPageOfADeletedNoteIsRemoved() async throws {
        let fixture = try Fixture("arxiv")
        try await withCatcher { catching in
            await catching.library.startEmbedding(with: fixture.embedder(), quiet: .seconds(3600))
            let gone = try await saved(catching, read(fixture.asRead)).item.id
            let stays = try await saved(catching, read(fixture.whole)).item.id
            #expect(try kept(in: catching.kept).count == 2)

            try await catching.library.delete(gone)
            await catching.pages.forgetDeleted()
            #expect(try kept(in: catching.kept) == [Kept(item: stays, page: fixture.whole)])
        }
    }
}

struct MissedPageTests {
    private func target(_ bundleID: String?) -> CatchTarget {
        CatchTarget(pid: 1, windowID: 1, frame: .zero, title: "", appName: "App", bundleID: bundleID, bundleURL: nil, launchDate: nil)
    }

    private func read(_ outcome: CaughtText.Outcome) -> CaughtText {
        CaughtText(text: "", url: nil, method: .none, outcome: outcome)
    }

    @Test func aChromePageThatWasNotReadIsAMiss() {
        #expect(read(.noPage).missedPage(of: target("com.google.Chrome")))
    }

    @Test func anAppWithNoPageToReadIsNotAMiss() {
        #expect(!read(.noPage).missedPage(of: target("com.example.Notes")))
        #expect(!read(.noWindow).missedPage(of: target("com.google.Chrome")))
        #expect(!read(.notTrusted).missedPage(of: target("com.google.Chrome")))
        #expect(!read(.read).missedPage(of: target("com.google.Chrome")))
    }
}

private let modelDirectory = ProcessInfo.processInfo.environment["RIVER_MODEL_DIR"].map { URL(fileURLWithPath: $0) }

@Suite(.enabled(if: modelDirectory != nil, "set RIVER_MODEL_DIR to the folder holding the real embedding model"), .timeLimit(.minutes(10)))
struct DeclutterRealModelTests {
    @Test(arguments: Fixture.all)
    func aRealPageIsCleanedTheSameWithTheRealEmbedder(_ fixture: Fixture) async throws {
        let embedder = TextEmbedder.gemma(try await Embedder.load(from: try #require(modelDirectory)))
        for (page, expected) in [(fixture.whole, fixture.expected.whole), (fixture.asRead, fixture.expected.asRead)] {
            let cleaned = try await Declutter(embedder: embedder).cleaned(page)
            #expect(cleaned.text.passages.map(\.text) == expected.saved)
            #expect(cleaned.text.model == embedder.model)
        }
    }
}
