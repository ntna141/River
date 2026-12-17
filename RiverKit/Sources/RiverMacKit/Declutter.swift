import Foundation
import RiverCore
import RiverKit

struct Declutter: Sendable {
    struct Cleaned: Sendable {
        let text: EmbeddedText
        let title: [Float]
        let chunks: Int
        let oneThing: Float
        let words: Int
        let offScreenWords: Int

        var isNote: Bool {
            Declutter.isNote(words: words, offScreenWords: offScreenWords)
        }
    }

    enum Failure: Error {
        case unusableVectors(count: Int, wanted: Int)
    }

    static let sureToDrop: Float = 0.1407
    static let sureOneThing: Float = 0.15
    static let minimumNoteWords = 350
    static let minimumOffScreenWords = 150

    let embedder: TextEmbedder

    @concurrent
    func cleaned(_ page: CaughtPage) async throws -> Cleaned {
        let model = try ClutterModel.bundled.get()
        let chunks = PageChunks.chunks(of: PageBlocks.blocks(in: page.root, view: page.view))
        guard !chunks.isEmpty else {
            return Cleaned(text: EmbeddedText(model: embedder.model, passages: []), title: [], chunks: 0, oneThing: 0, words: 0, offScreenWords: 0)
        }
        let title = page.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let vectors = try await embedder.embedDocuments(chunks.map(\.text) + [title]).map { try $0.get() }
        guard vectors.count == chunks.count + 1, vectors.allSatisfy({ $0.count == ClutterModel.embeddingWidth }) else {
            throw Failure.unusableVectors(count: vectors.count, wanted: chunks.count + 1)
        }
        let rows = PageChunks.rows(chunks, vectors: Array(vectors.dropLast()), title: vectors.last!, url: page.url)
        let verdict = model.judge(chunks: rows.chunks, page: rows.page)
        var passages: [EmbeddedText.Passage] = []
        var words = 0
        var offScreenWords = 0
        let chosen = Self.chosen(chunks, verdict)
        for place in chosen {
            let chunk = chunks[place]
            let count = Self.wordCount(chunk.text)
            words += count
            if !chunk.onScreen {
                offScreenWords += count
            }
            let fits = try await embedder.fitsOneVector(chunk.text)
            passages.append(EmbeddedText.Passage(text: chunk.text, vector: fits ? vectors[place] : []))
        }
        return Cleaned(
            text: EmbeddedText(model: embedder.model, passages: passages), title: vectors.last!, chunks: chunks.count,
            oneThing: verdict.oneThing, words: words, offScreenWords: offScreenWords
        )
    }

    static func chosen(_ chunks: [PageChunk], _ verdict: ClutterModel.Verdict) -> [Int] {
        let oneThing = verdict.oneThing >= sureOneThing
        return chunks.indices.filter { verdict.keep[$0] > sureToDrop && (oneThing || chunks[$0].onScreen) }
    }

    static func isNote(words: Int, offScreenWords: Int) -> Bool {
        words >= minimumNoteWords && offScreenWords >= minimumOffScreenWords
    }

    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }
}
