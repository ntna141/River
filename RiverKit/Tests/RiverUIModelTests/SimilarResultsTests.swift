import Foundation
import Observation
import RiverLibrary
import RiverUI
import Testing

@MainActor @Suite struct SimilarResultsTests {
    private let embedder = TextEmbedder(
        model: "fake", maxTokens: 500, minimumScore: 0.25,
        countTokens: { $0.split(whereSeparator: \.isWhitespace).count },
        embedDocuments: { texts in texts.map { .success(Self.vector($0)) } },
        embedQuery: { Self.vector($0) }
    )

    nonisolated private static func vector(_ text: String) -> [Float] {
        text.contains("boat") || text.contains("ship") ? [1, 0] : [0, 1]
    }

    private func record(_ model: LibraryModel, into seen: Seen) {
        withObservationTracking {
            seen.counts.append(model.similar.count)
            seen.loading.append(model.isSearchingMeaning)
        } onChange: {
            Task { @MainActor in record(model, into: seen) }
        }
    }

    @Test func similarResultsStayWhileTheLibraryChanges() async throws {
        try await withLibrary { library, _ in
            let ship = try await library.add("a ship")
            await library.startEmbedding(with: embedder)
            await library.flushEmbedding()
            let model = LibraryModel(library: library)
            model.search("boat")
            let watching = Task { await model.watch(model.request) }
            defer { watching.cancel() }
            #expect(try await eventually { model.similar.map(\.id) == [ship] && !model.isSearchingMeaning })

            let seen = Seen()
            record(model, into: seen)
            for index in 0..<5 {
                try await library.add("unrelated \(index)")
                try await Task.sleep(for: .milliseconds(100))
            }
            let other = try await library.add("another ship")
            await library.flushEmbedding()
            try await library.createTag("wake")
            #expect(try await eventually { Set(model.similar.map(\.id)) == [ship, other] })
            #expect(!seen.counts.contains(0))
            #expect(!seen.loading.contains(true))
        }
    }

    @Test func theFirstSearchFinishesWhileTheLibraryKeepsChanging() async throws {
        try await withLibrary { library, _ in
            let ship = try await library.add("a ship")
            await library.startEmbedding(with: embedder)
            await library.flushEmbedding()
            let changing = Task {
                var index = 0
                while !Task.isCancelled {
                    try await library.add("unrelated \(index)")
                    index += 1
                    try await Task.sleep(for: .milliseconds(100))
                }
            }
            defer { changing.cancel() }
            let model = LibraryModel(library: library)
            model.search("boat")
            let watching = Task { await model.watch(model.request) }
            defer { watching.cancel() }
            #expect(try await eventually { model.similar.map(\.id) == [ship] && !model.isSearchingMeaning })
        }
    }

    @Test func anotherSearchStartsEmpty() async throws {
        try await withLibrary { library, _ in
            let ship = try await library.add("a ship")
            let tree = try await library.add("a tree")
            await library.startEmbedding(with: embedder)
            await library.flushEmbedding()
            let model = LibraryModel(library: library)
            model.search("boat")
            let first = Task { await model.watch(model.request) }
            #expect(try await eventually { model.similar.map(\.id) == [ship] })
            first.cancel()
            await first.value

            let seen = Seen()
            record(model, into: seen)
            model.search("forest")
            let second = Task { await model.watch(model.request) }
            defer { second.cancel() }
            #expect(try await eventually { model.similar.map(\.id) == [tree] && !model.isSearchingMeaning })
            #expect(seen.counts.contains(0) && seen.loading.contains(true))
        }
    }
}

@MainActor private final class Seen {
    var counts: [Int] = []
    var loading: [Bool] = []
}
