import Foundation
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct ReadableTests {
    static let drawing = """
        <svg viewBox="0 0 10 10" aria-label="garden plan"><path d="M1,2 L3,4 L5,6 L7,8"></path>\
        <text x="1">soil <tspan>beds</tspan></text><text>R&amp;D</text></svg>
        """

    func place(_ words: String, in readable: Readable) -> Range<Int> {
        readable.original(readable.text.range(of: words)!)
    }

    @Test func aDrawingIsReadAsItsLabels() {
        #expect(Readable("before\n\n\(Self.drawing)\n\nafter").text == "before\n\ngarden plan\nsoil beds R&D\n\nafter")
        #expect(Readable("<svg><title>Rainfall</title><desc>by month</desc><circle r=\"2\"/></svg>").text == "Rainfall by month")
        #expect(Readable("a <svg width=\"4\"><path d=\"M0,0\"/></svg> b").text == "a  b")
    }

    @Test func picturesLinksAndTableRulesAreReadAsTheirWords() {
        #expect(Readable("# Trip\n\n![](Google%20Chrome.png)\n\nBooked").text == "# Trip\n\n\n\nBooked")
        #expect(Readable("see ![a map](image-1.jpeg) and [the **docs**](https://example.com/a?b=1#c) or [top](#top)").text
            == "see a map and the **docs** or top")
        #expect(Readable("[![logo](logo.png)](https://example.com) home").text == "logo home")
        #expect(Readable("| Size | Time |\n| --- | :---: |\n| <br>96K | 3<sup>2</sup> <a href=\"/x\">ms</a> |").text
            == "| Size | Time |\n\n|  96K | 32 ms |")
        let table = """
            Intro

            | Context | Prompt | Throughput |
            | --- | --- | --- |
            | 2K | 1,529 | 481 / 599 (+24%) |
            | 8K | 7,673 | 489 / 685 (+40%) |
            | 16K | 15,865 | 464 / 650 (+40%) |

            Summary
            """
        let readable = Readable(table)
        #expect(readable.text.contains("Intro"))
        #expect(readable.text.contains("| Context | Prompt | Throughput |"))
        #expect(!readable.text.contains("15,865"))
        #expect(readable.text.contains("Summary"))
        #expect(readable.original(readable.text.startIndex..<readable.text.endIndex) == 0..<table.utf16.count)
    }

    @Test func codeAndPlainPunctuationAreLeftAsTheyAre() {
        for text in ["handlers[name](event)", "let pair: Map<a, i> = [1](2)", "- [ ] buy soil\n\n---\n\nnext", "a -- b | c", "1 < 2 and 3 > 2"] {
            #expect(Readable(text).text == text)
        }
    }

    @Test func textWithoutAFinishedDrawingIsLeftAsItIs() {
        for text in ["", "just words", "about <svgs> and </svg> tags", "a drawing <svg viewBox=\"0 0 1 1\"><path d=\"M0,0\"/> left open"] {
            #expect(Readable(text).text == text)
            #expect(Readable(text).original(text.startIndex..<text.endIndex) == 0..<text.utf16.count)
        }
    }

    @Test func aDrawingInsideADrawingIsPartOfIt() {
        let nested = "<svg aria-label=\"outer\"><svg><text>inner</text></svg><text>after</text></svg>"
        #expect(Readable("one \(nested) two \(Self.drawing)").text == "one outer\ninner after two garden plan\nsoil beds R&D")
    }

    @Test func placesInTheReadableTextAreFoundInTheOriginal() {
        let labelled = "<svg aria-label=\"xy\"><path/></svg>"
        let readable = Readable("ab😀\(labelled)cd")
        #expect(readable.text == "ab😀xycd")
        let end = 4 + labelled.utf16.count
        #expect(place("ab😀xycd", in: readable) == 0..<end + 2)
        #expect(place("ab😀", in: readable) == 0..<4)
        #expect(place("b😀x", in: readable) == 1..<end)
        #expect(place("ycd", in: readable) == 4..<end + 2)
        #expect(place("cd", in: readable) == end..<end + 2)

        let silent = Readable("ab<svg></svg>cd<svg></svg>")
        #expect(silent.text == "abcd")
        #expect(place("ab", in: silent) == 0..<13)
        #expect(place("cd", in: silent) == 2..<26)
        #expect(place("abcd", in: silent) == 0..<26)
    }

    @Test func aNotesDrawingsAreEmbeddedAsTheirLabels() async throws {
        try await withLibrary { library, _ in
            let texts = Embedded()
            let worker = Indexer(library: library, embedder: fakeEmbedder(budget: 6, recording: texts), quiet: .seconds(10))
            let first = "plane tickets are booked now\n\n"
            let second = Self.drawing + "\n\n"
            let id = try await library.add(first + second + "dinner recipe for friday night")
            #expect(await worker.embedPending(quiet: 0) == 1)
            #expect(await texts.all == [first, "garden plan\nsoil beds R&D\n\n", "dinner recipe for friday night"])

            let chunks = try await library.chunks(of: id, model: "fake")
            #expect(chunks.map(\.start) == [0, first.utf16.count, (first + second).utf16.count])
            #expect(chunks.map(\.end) == chunks.dropFirst().map(\.start) + [(first + second).utf16.count + 30])

            await texts.clear()
            try await library.setText(first + second + "invoice for the new laptop", of: id)
            #expect(await worker.embedPending(quiet: 0) == 1)
            #expect(await texts.all == ["invoice for the new laptop"])
            #expect(Array(try await library.chunks(of: id, model: "fake").prefix(2)) == Array(chunks.prefix(2)))
        }
    }

    @Test func aDrawingWithMoreLabelsThanFitIsStillOneChunk() async throws {
        try await withLibrary { library, _ in
            let texts = Embedded()
            let worker = Indexer(library: library, embedder: fakeEmbedder(budget: 6, recording: texts), quiet: .seconds(10))
            let labels = (1...20).map { "<text>label\($0)</text>" }.joined()
            let crowded = "<svg aria-label=\"a chart\">\(labels)</svg>"
            let text = "plane tickets are booked now\n\n\(crowded)\n\ndinner recipe for friday night"
            let id = try await library.add(text)
            #expect(await worker.embedPending(quiet: 0) == 1)

            let chunks = try await library.chunks(of: id, model: "fake")
            #expect(chunks.map(\.start) == [0, 30, 30 + crowded.utf16.count + 2])
            #expect(Chunk.cover(chunks, text))
            #expect(await texts.all.count == 3)
            #expect(await texts.all[1].hasPrefix("a chart\nlabel1 label2"))
            #expect(await texts.all[1].contains("label20"))
        }
    }

    @Test func overlappingChunksStillCoverANoteWithDrawings() async throws {
        try await withLibrary { library, _ in
            let texts = Embedded()
            let worker = Indexer(library: library, embedder: fakeEmbedder(budget: 20, recording: texts), quiet: .seconds(10))
            let paragraphs = (1...6).map { number in (1...12).map { "p\(number)w\($0)" }.joined(separator: " ") }
            let labels = (1...30).map { "<text>label\($0)</text>" }.joined()
            let text = paragraphs.prefix(3).joined(separator: "\n\n") + "\n\n<svg aria-label=\"a chart\">\(labels)<path d=\"M1,2\"/></svg>\n\n"
                + Self.drawing + "\n\n" + paragraphs.suffix(3).joined(separator: "\n\n")
            let id = try await library.add(text)
            #expect(await worker.embedPending(quiet: 0) == 1)

            let chunks = try await library.chunks(of: id, model: "fake")
            #expect(Chunk.cover(chunks, text))
            #expect(await texts.all.allSatisfy { !$0.contains("<") && !$0.contains("M1,2") })
            #expect(await texts.all.joined().contains("label30"))
        }
    }

    @Test func theLabelsOfAMatchingDrawingAreShown() async throws {
        try await withLibrary { library, _ in
            await library.startEmbedding(with: fakeEmbedder(budget: 6), quiet: .seconds(3600))
            let id = try await library.add("plane tickets are booked now\n\n\(Self.drawing)\n\ndinner at eight on friday")
            await library.flushEmbedding()

            let hits = try await library.searchMeaning("flower")
            #expect(hits.map(\.id) == [id])
            #expect(hits.first?.snippet == "garden plan\nsoil beds R&D")
        }
    }
}
