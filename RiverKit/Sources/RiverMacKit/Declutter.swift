import Foundation
import RiverKit

struct Declutter: Sendable {
    struct Cleaned: Sendable {
        let text: EmbeddedText
        let chunks: Int
        let oneThing: Float
        let article: Float

        var isArticle: Bool { article >= Declutter.sureArticle }
    }

    enum Failure: Error {
        case unusableVectors(count: Int, wanted: Int)
    }

    static let sureToDrop: Float = 0.1407
    static let sureOneThing: Float = 0.15
    static let sureArticle: Float = 0.8

    let embedder: TextEmbedder

    @concurrent
    func cleaned(_ page: CaughtPage) async throws -> Cleaned {
        let model = try ClutterModel.bundled.get()
        let chunks = PageChunks.chunks(of: PageBlocks.blocks(in: page.root, view: page.view))
        guard !chunks.isEmpty else {
            return Cleaned(text: EmbeddedText(model: embedder.model, passages: []), chunks: 0, oneThing: 0, article: 0)
        }
        let title = page.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let vectors = try await embedder.embedDocuments(chunks.map(\.text) + [title]).map { try $0.get() }
        guard vectors.count == chunks.count + 1, vectors.allSatisfy({ $0.count == ClutterModel.embeddingWidth }) else {
            throw Failure.unusableVectors(count: vectors.count, wanted: chunks.count + 1)
        }
        let rows = PageChunks.rows(chunks, vectors: Array(vectors.dropLast()), title: vectors.last!, url: page.url)
        let verdict = model.judge(chunks: rows.chunks, page: rows.page)
        var passages: [EmbeddedText.Passage] = []
        for place in Self.chosen(chunks, verdict) {
            let fits = try await embedder.fitsOneVector(chunks[place].text)
            passages.append(EmbeddedText.Passage(text: chunks[place].text, vector: fits ? vectors[place] : []))
        }
        return Cleaned(
            text: EmbeddedText(model: embedder.model, passages: passages), chunks: chunks.count, oneThing: verdict.oneThing,
            article: verdict.article
        )
    }

    static func chosen(_ chunks: [PageChunk], _ verdict: ClutterModel.Verdict) -> [Int] {
        let oneThing = verdict.oneThing >= sureOneThing
        return chunks.indices.filter { verdict.keep[$0] > sureToDrop && (oneThing || chunks[$0].onScreen) }
    }
}
