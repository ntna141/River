import Foundation

enum Splitter {
    private typealias Piece = (range: Range<String.Index>, tokens: Int)

    private static let separators = ["\n\n", "\n", " "]
    private static let longestToken = 64

    static func split(
        _ text: String, budget: Int, overlap: Int = 0, count: @Sendable (String) async throws -> Int
    ) async throws -> [Range<String.Index>] {
        guard !text.allSatisfy(\.isWhitespace) else { return [] }
        let whole = text.startIndex..<text.endIndex
        if mightFit(text[...], budget), try await count(text) <= budget {
            return [whole]
        }
        let overlap = min(max(overlap, 0), budget / 2)
        var chunks: [Range<String.Index>] = []
        var open: Piece?
        for piece in try await pieces(of: text, in: whole, budget - overlap, separators, count) {
            if let current = open, current.tokens + piece.tokens <= budget - overlap {
                open = (current.range.lowerBound..<piece.range.upperBound, current.tokens + piece.tokens)
            } else {
                if let open { chunks.append(open.range) }
                open = piece
            }
        }
        if let open { chunks.append(open.range) }
        chunks = chunks.filter { !text[$0].allSatisfy(\.isWhitespace) }

        guard overlap > 0 else { return chunks }
        var overlapping = Array(chunks.prefix(1))
        for (previous, chunk) in zip(chunks, chunks.dropFirst()) {
            var start = previous.upperBound
            var carried = 0
            for piece in try await pieces(of: text, in: previous, overlap, separators, count).reversed() {
                guard carried + piece.tokens <= overlap else { break }
                carried += piece.tokens
                start = piece.range.lowerBound
            }
            overlapping.append(start..<chunk.upperBound)
        }
        return overlapping
    }

    private static func mightFit(_ text: Substring, _ budget: Int) -> Bool {
        text.utf8.count <= max(budget, 1) * longestToken
    }

    private static func pieces(
        of text: String, in range: Range<String.Index>, _ budget: Int, _ separators: [String],
        _ count: @Sendable (String) async throws -> Int
    ) async throws -> [Piece] {
        if mightFit(text[range], budget) {
            let tokens = try await count(String(text[range]))
            if tokens <= budget {
                return [(range, tokens)]
            }
        }
        var parts: [Range<String.Index>] = []
        var remaining = separators
        while parts.count < 2 {
            var cursor = range.lowerBound
            parts = []
            if let separator = remaining.first {
                remaining.removeFirst()
                for found in text[range].ranges(of: separator) where found.upperBound < range.upperBound {
                    parts.append(cursor..<found.upperBound)
                    cursor = found.upperBound
                }
            } else {
                guard text.distance(from: range.lowerBound, to: range.upperBound) > 1 else {
                    return [(range, try await count(String(text[range])))]
                }
                let middle = text.index(range.lowerBound, offsetBy: text.distance(from: range.lowerBound, to: range.upperBound) / 2)
                parts.append(cursor..<middle)
                cursor = middle
            }
            parts.append(cursor..<range.upperBound)
        }
        var result: [Piece] = []
        for part in parts {
            result += try await pieces(of: text, in: part, budget, remaining, count)
        }
        return result
    }
}
