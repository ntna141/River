import Foundation
import RiverCore
import Testing
@testable import RiverKit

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

    @Test func onlyTheSizesInUseAreLoaded() async throws {
        let model = try await Embedder.load(from: try #require(modelDirectory))
        let embedder = TextEmbedder.gemma(model)
        #expect(model.loadedFunctions.isEmpty)

        _ = try await embedder.embedQuery("air travel")
        #expect(model.loadedFunctions == ["embed_64"])

        let oversized = (0..<3000).map { "word\($0 % 23)" }.joined(separator: " ")
        let results = try await embedder.embedDocuments(["Boarding pass for the 9am departure to Lisbon.", oversized])
        #expect(try results.map { try $0.get().count } == [512, 512])
        #expect(model.loadedFunctions == ["embed_512", "embed_64"])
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
}
