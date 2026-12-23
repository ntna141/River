import Foundation
import Gemmbeddings
import Testing
@testable import RiverLibrary

let modelDirectory = ProcessInfo.processInfo.environment["RIVER_MODEL_DIR"].map { URL(fileURLWithPath: $0) }
let modelAddress = ProcessInfo.processInfo.environment["RIVER_MODEL_ADDRESS"].flatMap(URL.init(string:)) ?? ModelSource.hosted

@MainActor
@Suite(.enabled(if: modelDirectory != nil, "set RIVER_MODEL_DIR to a folder for the real model (downloaded there if missing)"), .timeLimit(.minutes(30)))
struct RealModelTests {
    static let model = "embeddinggemma-2/512"
    static let bicycle = "To fix a puncture, lever the tyre off the rim, find the hole in the inner tube and patch it."

    static let long = ([
        "Minutes from the residents' meeting. The lift will be serviced next month and the bins move to Thursdays.",
        bicycle,
        "Reminder that the water is off on the 3rd between ten and noon while the meter is replaced.",
    ] + (0..<60).map { "Item \($0): the committee discussed the stairwell lighting, the garden rota and the budget again." })
        .joined(separator: "\n\n")

    func withRiver(_ body: (River, URL) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-real-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = ModelSource.gemma(from: modelAddress, in: try #require(modelDirectory))
        let river = try River(directory: directory.appendingPathComponent("library"), model: source)
        let wasSetUp = source.isSetUp()
        let took = await ContinuousClock().measure { await river.prepareModel() }
        print("model \(wasSetUp ? "already set up" : "set up now"); ready after \(took)")
        #expect(river.model == .ready)
        try await body(river, directory)
    }

    @Test func notesAreEmbeddedStoredAndFoundByMeaning() async throws {
        try await withRiver { river, directory in
            let library = river.library
            let flight = try await library.add("Boarding pass for the 9am departure to Lisbon, seat 14C.")
            let dinner = try await library.add("Slow-roast the lamb shoulder for four hours with garlic and rosemary.")
            let minutes = try await library.add(Self.long)
            let clock = ContinuousClock()
            print("embedding three notes took \(await clock.measure { await river.enteredBackground() })")

            #expect(try await library.waiting(model: Self.model) == 0)
            for id in [flight, dinner, minutes] {
                let vectors = try await library.vectors(for: id, model: Self.model)
                #expect(!vectors.isEmpty)
                #expect(vectors.allSatisfy { $0.count == 512 })
                #expect(vectors.allSatisfy { abs($0.reduce(0) { $0 + $1 * $1 }.squareRoot() - 1) < 0.01 })
            }
            #expect(try await library.vectors(for: minutes, model: Self.model).count > 1)

            #expect(try await library.search("air travel").first?.id == flight)
            #expect(try await library.search("cooking meat").first?.id == dinner)
            let tyre = try #require(try await library.search("repairing bicycle flats").first)
            #expect(tyre.id == minutes)
            #expect(tyre.snippet.contains("puncture"))

            let embedder = try await ModelSource.gemma(from: modelAddress, in: try #require(modelDirectory)).load()
            for query in ["air travel", "cooking meat", "repairing bicycle flats", "mending punctured tyres", "quarterly tax filing deadline"] {
                let scores = try await library.nearest(to: try await embedder.embedQuery(query), model: Self.model, limit: 4)
                print("scores for '\(query)':", scores.map { "\(String(format: "%.3f", $0.score)) \($0.item == flight ? "flight" : $0.item == dinner ? "dinner" : "minutes")" })
            }

            try await library.setText("Notes on repotting the tomato seedlings into bigger pots.", of: flight)
            await river.enteredBackground()
            #expect(try await library.search("air travel").first?.id != flight)
            #expect(try await library.search("gardening").first?.id == flight)

            let reopened = try River(directory: directory.appendingPathComponent("library"), model: .gemma(from: modelAddress, in: try #require(modelDirectory)))
            await reopened.prepareModel()
            #expect(try await reopened.library.search("cooking meat").first?.id == dinner)
        }
    }

    @Test func linkPreviewGetsAnImageVector() async throws {
        let source = ModelSource.gemma(from: modelAddress, in: try #require(modelDirectory))
        if !source.isSetUpForPictures() { try await source.setUpPictures { _ in } }
        try await withRiver { river, directory in
            let library = river.library
            #expect(river.pictureModel == .ready)
            let embedder = try #require(await library.embedder)
            try #require(embedder.embedPictures != nil)
            let url = try PictureTests().picture(width: 400, height: 200, in: directory)
            let added = try await library.add(
                .unembedded("A garden in summer"), kind: .link, title: "Flowers",
                attaching: Attachment(name: "preview.png", type: "public.png", contents: url)
            )
            await library.flushEmbedding()
            let chunks = try await library.chunks(of: added.item, model: embedder.model)
            #expect(chunks.contains { !$0.isPicture })
            let image = try #require(chunks.filter(\.isPicture).first)
            #expect(image.filePage?.file == added.file)
            #expect(Vectors.unpack(image.vector).count == 512)
            await river.enteredBackground()
        }
    }

    @Test func onlyTheSizesInUseAreLoaded() async throws {
        let model = try await Embedder.load(from: try #require(modelDirectory))
        let embedder = TextEmbedder.gemma(model)
        #expect(await model.loadedResources.isEmpty)

        _ = try await embedder.embedQuery("air travel")
        #expect(await model.loadedResources == [.text(tokens: 64)])

        let oversized = (0..<3000).map { "word\($0 % 23)" }.joined(separator: " ")
        let results = try await embedder.embedDocuments(["Boarding pass for the 9am departure to Lisbon.", oversized])
        #expect(try results.map { try $0.get().count } == [512, 512])
        #expect(await model.loadedResources == [.text(tokens: 64), .text(tokens: 512)])
    }

    @Test func aCaughtWindowIsFoundByTheMeaningOfTheTextReadFromIt() async throws {
        try await withRiver { river, _ in
            let library = river.library
            func caught(_ app: String, _ window: String, _ text: String) async throws -> Item.ID {
                try await library.add(
                    text, source: .app(name: app, bundleID: nil, window: window, url: nil), tags: [app],
                    attaching: Attachment(name: "\(app).png", type: "public.png")
                ).item
            }
            let flight = try await caught("Safari", "TAP Air Portugal", """
                File Edit View History Bookmarks Window Help
                flytap.com
                Your trip
                Lisbon (LIS) \u{2192} Porto (OPO)
                Depart Sat 14 Mar 09:05 Arrive 10:00 TP 1952
                1 adult \u{00B7} Economy \u{00B7} Basic
                Total \u{20AC}64.18
                Continue to payment
                """)
            let chat = try await caught("Messages", "Mum", """
                Mum
                Today 18:42
                Can you pick up the lamb from the butcher on your way
                and we need rosemary and two lemons
                Delivered
                iMessage
                """)
            let code = try await caught("Xcode", "Indexer.swift", """
                River \u{203A} RiverKit \u{203A} Embedding \u{203A} Indexer.swift
                actor Indexer {
                static let batch = 64
                private var pass: Task<Void, Never>?
                func flush() async {
                await run(quiet: 0)
                Build Succeeded | Today at 21:14
                """)
            await river.enteredBackground()
            #expect(try await library.waiting(model: Self.model) == 0)

            let embedder = try await ModelSource.gemma(from: modelAddress, in: try #require(modelDirectory)).load()
            let names = [flight: "flight", chat: "chat", code: "code"]
            for query in ["booking a plane ticket", "groceries to buy for dinner", "swift concurrency source code", "quarterly tax filing deadline"] {
                let scores = try await library.nearest(to: try await embedder.embedQuery(query), model: Self.model, limit: 3)
                print("scores for '\(query)':", scores.map { "\(String(format: "%.3f", $0.score)) \(names[$0.item] ?? "?")" })
            }

            let hit = try #require(try await library.search("booking a plane ticket").first)
            #expect(hit.id == flight)
            #expect(hit.snippet.contains("Lisbon"))
            #expect(try await library.search("groceries to buy for dinner").first?.id == chat)
            #expect(try await library.search("swift concurrency source code").first?.id == code)
            #expect(try await library.search("quarterly tax filing deadline").isEmpty)
        }
    }

    @Test func aSearchAboutSomethingElseFindsNothing() async throws {
        try await withRiver { river, _ in
            let library = river.library
            try await library.add("Boarding pass for the 9am departure to Lisbon, seat 14C.")
            try await library.add("Slow-roast the lamb shoulder for four hours with garlic and rosemary.")
            await river.enteredBackground()
            #expect(try await library.search("quarterly tax filing deadline").isEmpty)
        }
    }

    @Test func autoTagMatchesRelevantNotesAndSkipsUnrelated() async throws {
        try await withRiver { river, _ in
            let library = river.library
            let flight = try await library.add("Boarding pass for the 9am departure to Lisbon, seat 14C. TAP Air Portugal flight TP1952.")
            let hotel = try await library.add("Hotel reservation in Lisbon for three nights near Baixa, check-in Friday at 3pm.")
            let lamb = try await library.add("Slow-roast the lamb shoulder for four hours with garlic, rosemary, olive oil, and lemon zest.")
            let sourdough = try await library.add("Sourdough bread recipe: mix 500g flour, 350g water, 100g active starter, and 10g salt. Bake at 250C.")
            let swift = try await library.add("Swift concurrency actors isolate mutable state and prevent data races across async tasks.")
            let taxes = try await library.add("Quarterly estimated tax payment due April 15. Download 1099 forms and keep deduction receipts.")
            let minutes = try await library.add(Self.long)
            await river.enteredBackground()

            let embedder = try #require(await library.embedder)
            let labels: [(Item.ID, String)] = [
                (flight, "flight"), (hotel, "hotel"), (lamb, "lamb"), (sourdough, "sourdough"),
                (swift, "swift"), (taxes, "taxes"), (minutes, "minutes"),
            ]
            for tag in ["travel", "recipes", "swift", "taxes", "bicycles"] {
                try await library.createTag(tag)
                let q = try await embedder.embedQuery(AutoTagger.queryText(for: tag))
                let scores = try await library.nearest(to: q, model: Self.model, limit: 10)
                let summary = scores.map { hit -> String in
                    let name = labels.first { $0.0 == hit.item }?.1 ?? "?"
                    return "\(name)=\(String(format: "%.3f", hit.score))"
                }.joined(separator: " ")
                let added = try await library.autoTagExisting(tag).added
                let taggedNames = added.map { id in labels.first { $0.0 == id }?.1 ?? "?" }
                print("tag #\(tag): tagged=\(taggedNames) | raw=\(summary)")
            }

            let travelItems = Set(try await library.items(tagged: "travel").map(\.id))
            #expect(travelItems.contains(flight))
            #expect(!travelItems.contains(lamb))
            #expect(!travelItems.contains(swift))

            let recipeItems = Set(try await library.items(tagged: "recipes").map(\.id))
            #expect(recipeItems.contains(sourdough))
            #expect(!recipeItems.contains(flight))
            #expect(!recipeItems.contains(swift))

            let swiftItems = Set(try await library.items(tagged: "swift").map(\.id))
            #expect(swiftItems.contains(swift))
            #expect(!swiftItems.contains(lamb))

            let bicycleItems = Set(try await library.items(tagged: "bicycles").map(\.id))
            #expect(!bicycleItems.contains(minutes))
        }
    }
}
