import Foundation
import Testing
@testable import RiverLibrary

@Suite struct TextIndexTests {
    @Test func notesAreFoundByAnyWordBestMatchFirst() async throws {
        try await withLibrary { library, _ in
            let both = try await library.add("receipt from the airport")
            let one = try await library.add("airport parking is expensive and far away from everything else")
            try await library.add("ideas for the garden")

            let hits = try await library.search("airport receipt")
            #expect(hits.map(\.id) == [both, one])
            #expect(hits.first?.item.text == "receipt from the airport")
            #expect(hits.first?.snippet.contains("airport") == true)
            #expect(try await library.search("nothing").isEmpty)
        }
    }

    @Test func theLastWordMatchesWhileItIsStillBeingTyped() async throws {
        try await withLibrary { library, _ in
            let airport = try await library.add("receipt from the airport")
            let garden = try await library.add("ideas for the garden")
            #expect(try await library.search("airp").map(\.id) == [airport])
            #expect(try await library.search("ideas gar").map(\.id) == [garden])
            #expect(try await library.search("gar ideas").map(\.id) == [garden])
            #expect(try await library.search("gar airport").map(\.id) == [airport])
        }
    }

    @Test func caseAndAccentsAreIgnored() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("Lunch at the Café Régence")
            for query in ["cafe", "CAFÉ", "regence", "cafe\u{301}"] {
                #expect(try await library.search(query).map(\.id) == [id])
            }
        }
    }

    @Test func editsDeletesAndMergesKeepTheIndexCurrent() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add("receipt from the airport", tags: ["a"])
            let other = try await library.add("airport lounge")

            try await library.tag(id, "b")
            #expect(try await library.search("receipt").map(\.id) == [id])

            try await library.setText("ticket for the train", of: id)
            #expect(try await library.search("receipt").isEmpty)
            #expect(try await library.search("airport").map(\.id) == [other])
            #expect(try await library.search("train").map(\.id) == [id])

            let remote = try await copy(library, id)
            try remote.setText("ticket for the train to Lisbon")
            try await library.change(id) { try $0.merge(remote) }
            #expect(try await library.search("lisbon").map(\.id) == [id])

            try await library.delete(other)
            #expect(try await library.search("airport").isEmpty)
            #expect(try await Library(directory: directory).search("lisbon").map(\.id) == [id])
        }
    }

    @Test func aDeletedNotesWordsNeverTurnUpOnALaterNote() async throws {
        try await withLibrary { library, _ in
            for _ in 0..<3 {
                let gone = try await library.add("receipt from the airport")
                try await library.delete(gone)
                try await library.add("ideas for the garden")
            }
            #expect(try await library.search("airport").isEmpty)
            #expect(try await library.search("garden").count == 3)
        }
    }

    @Test func searchCanBeNarrowedToATagAndLimited() async throws {
        try await withLibrary { library, _ in
            let trip = try await library.add("airport receipt", tags: ["Travel"])
            let home = try await library.add("airport delivery receipt", tags: ["home"])
            #expect(Set(try await library.search("receipt").map(\.id)) == [trip, home])
            #expect(try await library.search("receipt", tagged: " TRAVEL").map(\.id) == [trip])
            #expect(try await library.search("receipt", tagged: "nothing").isEmpty)
            #expect(try await library.search("receipt", limit: 1).count == 1)
            #expect(try await library.search("receipt", limit: 0).isEmpty)
        }
    }

    @Test func anyTextCanBeTypedIntoSearch() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("receipt from the airport")
            for query in ["\"airport", "airport*", "(airport) -x", "airport OR", "NEAR(airport", "text:airport", "airport'"] {
                #expect(try await library.search(query).map(\.id) == [id])
            }
            for query in ["", "   ", "!!!", "\"", "* ( ) -", "air:port"] {
                #expect(try await library.search(query).isEmpty)
            }
        }
    }

    @Test func aNoteNeedsAtLeastHalfOfTheWordsToBeFound() async throws {
        try await withLibrary { library, _ in
            let pie = try await library.add("red apple pie")
            let car = try await library.add("red car")
            let tart = try await library.add("green banana tart")

            #expect(try await library.search("red apple banana").map(\.id) == [pie])
            #expect(Set(try await library.search("green banana apple red").map(\.id)) == [pie, tart])
            #expect(try await library.search("red banana").count == 3)
            #expect(try await library.search("car banana lorry").isEmpty)
            #expect(try await library.search("car banana").count == 2)
            #expect(try await library.search("red car").first?.id == car)
            #expect(TextIndex.atLeastHalf(of: ["a", "b", "c"]) == "(a AND b) OR (a AND c) OR (b AND c)")
            #expect(TextIndex.atLeastHalf(of: ["a", "b"]) == "(a) OR (b)")
        }
    }

    @Test func aWordFoundInMuchOfTheLibraryDoesNotMatchOnItsOwn() async throws {
        try await withLibrary { library, _ in
            for number in 1...4 {
                try await library.add("weekly plan \(number)")
                try await library.add("monthly budget \(number)")
            }
            let trip = try await library.add("airport parking")

            #expect(try await library.search("weekly").count == 4)
            #expect(try await library.search("weekly monthly").isEmpty)
            #expect(try await library.search("weekly airport").map(\.id) == [trip])
            #expect(try await library.search("airport weekly").map(\.id) == [trip])
        }
    }
}

@Suite struct SplitterTests {
    static let words: @Sendable (String) async throws -> Int = { $0.split(whereSeparator: \.isWhitespace).count }

    func split(_ text: String, budget: Int) async throws -> [String] {
        try await Splitter.split(text, budget: budget, count: Self.words).map { String(text[$0]) }
    }

    @Test func shortTextIsOneChunkAndBlankTextIsNone() async throws {
        #expect(try await split("just a short note", budget: 10) == ["just a short note"])
        #expect(try await split("", budget: 10).isEmpty)
        #expect(try await split(" \n\n ", budget: 10).isEmpty)
    }

    @Test func longTextSplitsBetweenParagraphs() async throws {
        let paragraphs = (1...6).map { "paragraph \($0) has four" }
        let text = paragraphs.joined(separator: "\n\n")
        let chunks = try await split(text, budget: 10)
        #expect(chunks.joined() == text)
        #expect(chunks.count == 3)
        #expect(chunks[0] == paragraphs[0] + "\n\n" + paragraphs[1] + "\n\n")
        for chunk in chunks {
            #expect(try await Self.words(chunk) <= 10)
        }
    }

    @Test func oneOversizedParagraphIsSplitByLinesThenWords() async throws {
        let lines = "one two three four five six\nseven eight nine ten eleven twelve"
        #expect(try await split(lines, budget: 6) == ["one two three four five six\n", "seven eight nine ten eleven twelve"])

        let long = (1...30).map { "w\($0)" }.joined(separator: " ")
        let chunks = try await split(long, budget: 8)
        #expect(chunks.joined() == long)
        #expect(chunks.count >= 4)
        for chunk in chunks {
            #expect(try await Self.words(chunk) <= 8)
        }
    }

    @Test func neighbouringChunksShareTheEndOfTheEarlierOne() async throws {
        let paragraphs = (1...4).map { number in (1...12).map { "p\(number)w\($0)" }.joined(separator: " ") }
        let text = paragraphs.joined(separator: "\n\n")
        let ranges = try await Splitter.split(text, budget: 20, overlap: 3, count: Self.words)
        let chunks = ranges.map { String(text[$0]) }

        #expect(chunks.count == 4)
        #expect(chunks[0] == paragraphs[0] + "\n\n")
        #expect(chunks[1] == "p1w10 p1w11 p1w12\n\n" + paragraphs[1] + "\n\n")
        #expect(chunks[3] == "p3w10 p3w11 p3w12\n\n" + paragraphs[3])
        for (previous, next) in zip(ranges, ranges.dropFirst()) {
            #expect(next.lowerBound < previous.upperBound)
            #expect(next.lowerBound > previous.lowerBound)
        }
        for chunk in chunks {
            #expect(try await Self.words(chunk) <= 20)
        }
        #expect(ranges.first?.lowerBound == text.startIndex)
        #expect(ranges.last?.upperBound == text.endIndex)
    }

    @Test func overlapNeverPushesAChunkOverTheLimit() async throws {
        let text = (1...6).map { number in (1...9).map { "p\(number)w\($0)" }.joined(separator: " ") }.joined(separator: "\n\n")
        let chunks = try await Splitter.split(text, budget: 20, overlap: 3, count: Self.words).map { String(text[$0]) }
        #expect(chunks.count == 6)
        for chunk in chunks {
            #expect(try await Self.words(chunk) <= 20)
        }
    }

    @Test func aNoteThatFitsIsNeverSplitToMakeRoomForOverlap() async throws {
        let text = (1...19).map { "w\($0)" }.joined(separator: " ")
        #expect(try await Splitter.split(text, budget: 20, overlap: 3, count: Self.words).map { String(text[$0]) } == [text])
    }

    @Test func textThatCannotBeSplitFurtherIsKeptWhole() async throws {
        #expect(try await Splitter.split("unbreakable", budget: 0, count: { _ in 5 }).count >= 1)
    }
}

@Suite(.timeLimit(.minutes(1))) struct IndexerTests {
    func indexer(_ library: Library, _ embedder: TextEmbedder) -> Indexer {
        Indexer(library: library, embedder: embedder, quiet: .seconds(10))
    }

    @Test func waitingItemsAreEmbeddedOnce() async throws {
        try await withLibrary { library, _ in
            let texts = Embedded()
            let worker = indexer(library, fakeEmbedder(recording: texts))
            let id = try await library.add("receipt from the airport")
            try await library.add("ideas for the garden")
            #expect(try await library.waiting() == 2)

            #expect(await worker.embedPending(quiet: 0) == 2)
            #expect(await worker.embedPending(quiet: 0) == 0)
            #expect(try await library.waiting() == 0)
            #expect(Set(await texts.all) == ["receipt from the airport", "ideas for the garden"])

            let chunks = try await library.chunks(of: id, model: "fake")
            #expect(chunks.map(\.start) == [0])
            #expect(chunks.map(\.end) == ["receipt from the airport".utf16.count])
            #expect(chunks.map { close(Vectors.unpack($0.vector), Vectors.normalised(meaning("receipt from the airport"))!) } == [true])
        }
    }

    @Test func itemsAreLeftAloneUntilTheyHaveSettled() async throws {
        try await withLibrary { library, directory in
            let worker = indexer(library, fakeEmbedder())
            try await library.add("receipt from the airport")
            #expect(await worker.embedPending(quiet: 60) == 0)
            #expect(try await library.waiting() == 1)

            try settle(directory)
            #expect(await worker.embedPending(quiet: 60) == 1)
            #expect(try await library.waiting() == 0)
        }
    }

    @Test func changingTheTextMakesItWaitAgainButTaggingDoesNot() async throws {
        try await withLibrary { library, _ in
            let texts = Embedded()
            let worker = indexer(library, fakeEmbedder(recording: texts))
            let id = try await library.add("receipt from the airport")
            _ = await worker.embedPending(quiet: 0)

            try await library.tag(id, "travel")
            try await library.setText("receipt from the airport", of: id)
            #expect(try await library.waiting() == 0)

            try await library.setText("ideas for the garden", of: id)
            #expect(try await library.waiting() == 1)
            #expect(await worker.embedPending(quiet: 0) == 1)
            #expect(await texts.all == ["receipt from the airport", "ideas for the garden"])
            #expect(try await library.vectors(for: id, model: "fake").map { close($0, Vectors.normalised(meaning("ideas for the garden"))!) } == [true])
        }
    }

    @Test func aResultForTextThatChangedMeanwhileIsThrownAway() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("receipt from the airport")
            let interrupted = indexer(library, fakeEmbedder(before: {
                try await library.setText("ideas for the garden", of: id)
            }))
            #expect(await interrupted.embedPending(quiet: 0) == 0)
            #expect(try await library.chunks(of: id, model: "fake").isEmpty)
            #expect(try await library.waiting() == 1)

            #expect(await indexer(library, fakeEmbedder()).embedPending(quiet: 0) == 1)
            #expect(try await library.vectors(for: id, model: "fake").map { close($0, Vectors.normalised(meaning("ideas for the garden"))!) } == [true])
        }
    }

    @Test func unchangedPartsOfALongNoteAreNotEmbeddedAgain() async throws {
        try await withLibrary { library, _ in
            let texts = Embedded()
            let worker = indexer(library, fakeEmbedder(budget: 6, recording: texts))
            let first = "plane tickets are booked now\n\n"
            let second = "the garden needs more soil\n\n"
            let id = try await library.add(first + second + "dinner recipe for friday night")
            #expect(await worker.embedPending(quiet: 0) == 1)
            #expect(await texts.all == [first, second, "dinner recipe for friday night"])

            let chunks = try await library.chunks(of: id, model: "fake")
            #expect(chunks.map(\.start) == [0, first.utf16.count, (first + second).utf16.count])
            #expect(chunks.map(\.end) == chunks.dropFirst().map(\.start) + [(first + second).utf16.count + 30])

            await texts.clear()
            try await library.setText(first + second + "invoice for the new laptop", of: id)
            #expect(await worker.embedPending(quiet: 0) == 1)
            #expect(await texts.all == ["invoice for the new laptop"])
            let after = try await library.chunks(of: id, model: "fake")
            #expect(after.count == 3)
            #expect(Array(after.prefix(2)) == Array(chunks.prefix(2)))
        }
    }

    @Test func anOpenNoteWaitsForAMinuteWithoutEdits() async throws {
        try await withLibrary { library, directory in
            let worker = Indexer(library: library, embedder: fakeEmbedder(), quiet: .seconds(10), whileOpen: .seconds(60))
            let id = try await library.add("receipt from the airport")
            await library.beginEditing(id)
            try execute(directory, "UPDATE items SET modified = modified - 30000")
            #expect(await worker.embedPending(quiet: 10) == 0)

            try execute(directory, "UPDATE items SET modified = modified - 40000")
            #expect(await worker.embedPending(quiet: 10) == 1)
        }
    }

    @Test func aClosedNoteSettlesLikeAnyOther() async throws {
        try await withLibrary { library, directory in
            let worker = Indexer(library: library, embedder: fakeEmbedder(), quiet: .seconds(10), whileOpen: .seconds(60))
            let id = try await library.add("receipt from the airport")
            await library.beginEditing(id)
            await library.beginEditing(id)
            try execute(directory, "UPDATE items SET modified = modified - 30000")
            await library.endEditing(id)
            #expect(await worker.embedPending(quiet: 10) == 0)

            await library.endEditing(id)
            #expect(await worker.embedPending(quiet: 10) == 1)
        }
    }

    @Test func flushingEmbedsOpenNotesToo() async throws {
        try await withLibrary { library, _ in
            let worker = Indexer(library: library, embedder: fakeEmbedder(), quiet: .seconds(10), whileOpen: .seconds(60))
            let id = try await library.add("receipt from the airport")
            await library.beginEditing(id)
            #expect(await worker.embedPending(quiet: 0) == 0)
            await worker.flush()
            #expect(try await library.waiting() == 0)
        }
    }

    @Test func onlyChangedParagraphsAreCountedAgain() async throws {
        try await withLibrary { library, _ in
            let counted = Embedded()
            let fake = fakeEmbedder(budget: 20)
            let embedder = TextEmbedder(
                model: "fake", maxTokens: 20, minimumScore: 0.25,
                countTokens: {
                    await counted.add([$0])
                    return try await fake.countTokens($0)
                },
                embedDocuments: fake.embedDocuments, embedQuery: fake.embedQuery
            )
            let worker = indexer(library, embedder)
            var paragraphs = (1...40).map { number in (1...12).map { "p\(number)w\($0)" }.joined(separator: " ") }
            let id = try await library.add(paragraphs.joined(separator: "\n\n"))
            #expect(await worker.embedPending(quiet: 0) == 1)
            #expect(await !counted.all.contains(paragraphs.joined(separator: "\n\n")))

            await counted.clear()
            paragraphs[20] = paragraphs[20].replacingOccurrences(of: "p21w5 ", with: "edited ")
            try await library.setText(paragraphs.joined(separator: "\n\n"), of: id)
            #expect(await worker.embedPending(quiet: 0) == 1)
            let again = await counted.all
            #expect(!again.isEmpty)
            #expect(again.allSatisfy { $0.contains("edited") })
        }
    }

    @Test func storedChunksOfALongNoteOverlap() async throws {
        try await withLibrary { library, _ in
            let texts = Embedded()
            let paragraphs = (1...3).map { number in (1...12).map { "p\(number)w\($0)" }.joined(separator: " ") }
            let id = try await library.add(paragraphs.joined(separator: "\n\n"))
            #expect(await indexer(library, fakeEmbedder(budget: 20, recording: texts)).embedPending(quiet: 0) == 1)

            let chunks = try await library.chunks(of: id, model: "fake")
            #expect(chunks.count == 3)
            #expect(await texts.all.dropFirst().first == "p1w10 p1w11 p1w12\n\n" + paragraphs[1] + "\n\n")
            for (previous, next) in zip(chunks, chunks.dropFirst()) {
                #expect(next.start < previous.end)
            }
            #expect(chunks.first?.start == 0)
            #expect(chunks.last?.end == paragraphs.joined(separator: "\n\n").utf16.count)
        }
    }

    @Test func aNewModelEmbedsEverythingAgain() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add("receipt from the airport")
            #expect(await indexer(library, fakeEmbedder(model: "old")).embedPending(quiet: 0) == 1)
            #expect(try await library.waiting(model: "old") == 0)
            #expect(try await library.waiting(model: "new") == 1)

            #expect(await indexer(library, fakeEmbedder(model: "new")).embedPending(quiet: 0) == 1)
            #expect(try await library.chunks(of: id, model: "old").isEmpty)
            #expect(try await library.chunks(of: id, model: "new").count == 1)
            #expect(try rows(directory, in: "vectors") == 1)
        }
    }

    @Test func oneTextFailingDoesNotHoldUpTheRest() async throws {
        try await withLibrary { library, _ in
            let texts = Embedded()
            let worker = indexer(library, fakeEmbedder(recording: texts, failing: { $0.contains("broken") }))
            let bad = try await library.add("this one is broken")
            let good = try await library.add("receipt from the airport")

            #expect(await worker.embedPending(quiet: 0) == 2)
            #expect(try await library.chunks(of: bad, model: "fake").isEmpty)
            #expect(try await library.chunks(of: good, model: "fake").count == 1)
            #expect(try await library.waiting() == 0)
            #expect(await worker.embedPending(quiet: 0) == 0)
            #expect(await texts.all.count == 2)
        }
    }

    @Test func aFailedBatchLeavesEverythingWaiting() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("receipt from the airport")
            let failing = indexer(library, fakeEmbedder(before: { throw Oops() }))
            #expect(await failing.embedPending(quiet: 0) == 0)
            #expect(try await library.waiting() == 1)
            #expect(try await library.chunks(of: id, model: "fake").isEmpty)

            #expect(await indexer(library, fakeEmbedder()).embedPending(quiet: 0) == 1)
        }
    }

    @Test func emptyNotesSettleWithoutCallingTheModel() async throws {
        try await withLibrary { library, _ in
            let texts = Embedded()
            let id = try await library.add()
            #expect(await indexer(library, fakeEmbedder(recording: texts)).embedPending(quiet: 0) == 1)
            #expect(await texts.all.isEmpty)
            #expect(try await library.waiting() == 0)
            #expect(try await library.chunks(of: id, model: "fake").isEmpty)
        }
    }

    @Test func cancellingAFlushLeavesTheItemPendingForTheNextFlush() async throws {
        try await withLibrary { library, _ in
            let (started, start) = AsyncStream.makeStream(of: Void.self)
            let (blocked, release) = AsyncStream.makeStream(of: Void.self)
            let worker = indexer(library, fakeEmbedder(before: {
                start.finish()
                for await _ in blocked {}
                try Task.checkCancellation()
            }))
            let id = try await library.add("receipt from the airport")
            let flush = Task { await worker.flush() }
            for await _ in started {}
            flush.cancel()
            release.finish()
            await flush.value
            #expect(try await library.waiting() == 1)
            await worker.flush()
            #expect(try await library.waiting() == 0)
            #expect(try await library.chunks(of: id, model: "fake").count == 1)
        }
    }

    @Test func flushEmbedsItemsThatHaveNotSettledYet() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: fakeEmbedder(), quiet: .seconds(3600))
            try await library.add("receipt from the airport")
            try await library.add("ideas for the garden")
            #expect(try await library.waiting() == 2)

            await library.flushEmbedding()
            #expect(try await library.waiting() == 0)
        }
    }

    @Test func onlyOpenDraftsWaitByDefault() async throws {
        try await withLibrary { library, _ in
            let seen = Embedded()
            await library.startEmbedding(with: fakeEmbedder(recording: seen))
            let draft = try await library.addDraft("unfinished", tags: [])
            try await library.add("receipt from the airport")
            #expect(try await eventually { await seen.all.contains("receipt from the airport") })
            #expect(await seen.all == ["receipt from the airport"])
            await library.endEditing(draft.item.id)
            #expect(try await eventually { try await library.waiting() == 0 })
            #expect(await seen.all == ["receipt from the airport", "unfinished"])
        }
    }

    @Test func theWorkerComesBackWhenAnItemSettlesWithoutAnotherChange() async throws {
        try await withLibrary { library, _ in
            let embedded = Moments()
            await library.startEmbedding(with: fakeEmbedder(before: { await embedded.mark() }), quiet: .milliseconds(400))
            let added = Date()
            try await library.add("receipt from the airport")
            #expect(try await eventually { try await library.waiting() == 0 })
            let first = try #require(await embedded.all.first)
            #expect(added.milliseconds <= first.addingTimeInterval(-0.4).milliseconds)
        }
    }

    @Test func anItemThatSettledDuringTheScanWakesTheWorker() async throws {
        try await withLibrary { library, directory in
            let worker = indexer(library, fakeEmbedder())
            try await library.add("receipt from the airport")
            try settle(directory)
            let pending = try await library.pendingVectors(model: "fake", pictures: false)
            let start = try #require(pending.first?.modified)
            #expect(await worker.embedPending(quiet: 10, now: start) == 0)
            #expect(try await eventually { try await library.waiting() == 0 })
            await worker.stop()
        }
    }

    @Test func anOpenNoteIsEmbeddedSoonAfterItCloses() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: fakeEmbedder(), quiet: .milliseconds(200), whileOpen: .seconds(3600))
            let id = try await library.add("receipt from the airport")
            await library.beginEditing(id)
            try await Task.sleep(for: .milliseconds(700))
            #expect(try await library.waiting() == 1)

            await library.endEditing(id)
            #expect(try await eventually { try await library.waiting() == 0 })
        }
    }

    @Test func itemsFromBeforeTheWorkerStartedAreEmbeddedToo() async throws {
        try await withLibrary { library, directory in
            try await library.add("receipt from the airport")
            try settle(directory)
            await library.startEmbedding(with: fakeEmbedder())
            #expect(try await eventually { try await library.waiting() == 0 })
        }
    }

    @Test func chunksReceiveTheItemsTitleAndReembedWhenTheTitleChanges() async throws {
        try await withLibrary { library, _ in
            let seen = Embedded()
            let fake = fakeEmbedder()
            let embedder = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.25,
                countTokens: fake.countTokens,
                embedDocuments: fake.embedDocuments,
                embedTitledDocuments: { items in
                    await seen.add(items.map { "\($0.title ?? "none")|\($0.text)" })
                    return try await fake.embedDocuments(items.map(\.text))
                },
                embedQuery: fake.embedQuery
            )
            let worker = indexer(library, embedder)
            let id = try await library.add(
                "# Conversation\n\nreceipt from the airport",
                source: .app(name: "Google Chrome", bundleID: nil, window: "Lisbon Trip · Blog", url: nil)
            )
            #expect(await worker.embedPending(quiet: 0) == 1)
            #expect(await seen.all == ["Lisbon Trip|# Conversation\n\nreceipt from the airport"])

            await seen.clear()
            try await library.setText("# Lisbon Flights\n\nreceipt from the airport", of: id)
            #expect(await worker.embedPending(quiet: 0) == 1)
            #expect(await seen.all == ["Lisbon Flights|# Lisbon Flights\n\nreceipt from the airport"])
        }
    }
}

@Suite(.timeLimit(.minutes(1))) struct MeaningSearchTests {
    @Test func matchesFarBelowTheBestAreLeftOut() async throws {
        try await withLibrary { library, _ in
            let fake = fakeEmbedder()
            let embedder = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.25, margin: 0.35,
                countTokens: fake.countTokens, embedDocuments: fake.embedDocuments, embedQuery: fake.embedQuery
            )
            await library.startEmbedding(with: embedder, quiet: .seconds(3600))
            let whole = try await library.add("garden soil")
            let half = try await library.add("soil receipt")
            let quarter = try await library.add("soil receipt invoice bill")
            await library.flushEmbedding()

            #expect(try await library.searchMeaning("flower").map(\.id) == [whole, half])
            #expect(try await library.search("flower").map(\.id) == [whole, half])
            try await library.delete(whole)
            try await library.delete(half)
            #expect(try await library.searchMeaning("flower").map(\.id) == [quarter])
        }
    }

    @Test func notesAreFoundByMeaningWithoutSharingAWord() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: fakeEmbedder(), quiet: .seconds(3600))
            let airport = try await library.add("receipt from the airport")
            try await library.add("ideas for the garden")
            await library.flushEmbedding()

            let hits = try await library.search("plane invoice")
            #expect(hits.map(\.id) == [airport])
            #expect(hits.first?.snippet == "receipt from the airport")
            #expect(try await library.search("dinner").isEmpty)
        }
    }

    @Test func aNoteThatMatchesBothWaysComesFirst() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: fakeEmbedder(), quiet: .seconds(3600))
            let words = try await library.add("my invoice folder is on the shelf")
            let meaning = try await library.add("bill and payment")
            let both = try await library.add("invoice and receipt and payment")
            await library.flushEmbedding()

            let hits = try await library.search("invoice")
            #expect(hits.first?.id == both)
            #expect(Set(hits.map(\.id)) == [words, meaning, both])
        }
    }

    @Test func sharingOnlySomeOfTheWordsNeverBeatsAMatchByMeaning() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: fakeEmbedder(), quiet: .seconds(3600))
            let filler = try await library.add("continue to the garden")
            let meant = try await library.add("recipe ideas")
            let weaker = try await library.add("food and a flower")
            await library.flushEmbedding()

            #expect(try await library.search("dinner to cook").map(\.id) == [meant, weaker])
            #expect(try await library.search("continue the dinner to cook").map(\.id) == [meant, weaker, filler])
            #expect(try await library.search("to the garden").first?.id == filler)
        }
    }

    @Test func theMatchingPartOfALongNoteIsShown() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: fakeEmbedder(budget: 6), quiet: .seconds(3600))
            let id = try await library.add("plane tickets are booked now\n\nthe garden needs more soil\n\ndinner at eight on friday")
            await library.flushEmbedding()

            let hits = try await library.search("flower")
            #expect(hits.map(\.id) == [id])
            #expect(hits.first?.snippet == "the garden needs more soil")
        }
    }

    @Test func searchStillWorksOnWordsBeforeAnythingIsEmbeddedOrIfTheModelFails() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add("receipt from the airport")
            let broken = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.25, countTokens: { _ in 1 }, embedDocuments: { _ in throw Oops() },
                embedQuery: { _ in throw Oops() }
            )
            await library.startEmbedding(with: broken, quiet: .seconds(3600))
            #expect(try await library.search("airport").map(\.id) == [id])
            #expect(try await library.search("plane").isEmpty)
        }
    }

    @Test func textAndMeaningSearchCanRunSeparately() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: fakeEmbedder(), quiet: .seconds(3600))
            let word = try await library.add("flight itinerary")
            let related = try await library.add("receipt from the airport")
            await library.flushEmbedding()

            #expect(try await library.searchText("flight").map(\.id) == [word])
            #expect(Set(try await library.searchMeaning("flight").map(\.id)) == [word, related])
        }
    }

    @Test func repeatedSearchesReuseTheCachedQueryVector() async throws {
        try await withLibrary { library, _ in
            let queries = Embedded()
            let embedder = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.25,
                countTokens: { $0.split(whereSeparator: \.isWhitespace).count },
                embedDocuments: { texts in texts.map { .success(meaning($0)) } },
                embedQuery: { text in
                    await queries.add([text])
                    return meaning(text)
                }
            )
            await library.startEmbedding(with: embedder, quiet: .seconds(3600))
            let trip = try await library.add("receipt from the airport", tags: ["travel"])
            let garden = try await library.add("ideas for the garden")
            await library.flushEmbedding()
            await queries.clear()

            #expect(try await library.searchMeaning("plane invoice").map(\.id) == [trip])
            #expect(try await library.searchMeaning("  plane invoice  ", tagged: "travel").map(\.id) == [trip])
            #expect(try await library.search("plane invoice").map(\.id) == [trip])
            try await library.add("unrelated note")
            #expect(try await library.searchMeaning("plane invoice").map(\.id) == [trip])
            #expect(await queries.all == ["plane invoice"])

            #expect(try await library.searchMeaning("flower").map(\.id) == [garden])
            #expect(await queries.all == ["plane invoice", "flower"])

            await library.startEmbedding(with: embedder, quiet: .seconds(3600))
            #expect(try await library.searchMeaning("plane invoice").map(\.id) == [trip])
            #expect(await queries.all == ["plane invoice", "flower", "plane invoice"])
        }
    }

    @Test func meaningSearchHonoursEveryFilter() async throws {
        try await withLibrary { library, _ in
            let embedder = TextEmbedder(
                model: "fake", maxTokens: 500, minimumScore: 0.25,
                countTokens: { $0.split(whereSeparator: \.isWhitespace).count },
                embedDocuments: { texts in texts.map { .success(meaning($0)) } },
                embedQuery: { meaning($0) }
            )
            await library.startEmbedding(with: embedder, quiet: .seconds(3600))
            let day = Date(timeIntervalSince1970: 1_700_000_000)
            let old = try await library.add("receipt from the airport", tags: ["travel", "work"], kind: .note, at: day)
            let new = try await library.add(
                "receipt from the airport", source: .link(URL(string: "https://mail.example.com/1")!), kind: .doc, at: day + 100
            )
            await library.flushEmbedding()

            func found(_ filter: ItemFilter) async throws -> Set<Item.ID> {
                Set(try await library.search("plane invoice", limit: 10, filter: filter).map(\.id))
            }
            func changed(_ change: (inout ItemFilter) -> Void) -> ItemFilter {
                var filter = ItemFilter()
                change(&filter)
                return filter
            }
            #expect(try await library.searchText("plane invoice").isEmpty)
            #expect(try await found(ItemFilter()) == [old, new])
            #expect(try await library.search("plane invoice").allSatisfy { $0.place == .note(0) })
            #expect(try await found(ItemFilter(tags: ["Travel", "work"])) == [old])
            #expect(try await found(ItemFilter(excludedTags: ["work"])) == [new])
            for tag in try await library.item(new).tags {
                try await library.untag(new, tag)
            }
            #expect(try await found(changed { $0.isUntagged = true }) == [new])
            #expect(try await found(changed { $0.kinds = [.note, .link] }) == [old])
            #expect(try await found(changed { $0.site = "example.com" }) == [new])
            #expect(try await found(changed { $0.since = day + 100 }) == [new])
            #expect(try await found(changed { $0.until = day + 100 }) == [old])
        }
    }
}
