import CryptoKit
import Foundation

public struct EmbeddedText: Sendable {
    public struct Passage: Sendable {
        public let text: String
        public let vector: [Float]

        public init(text: String, vector: [Float]) {
            self.text = Item.noteText(text)
            self.vector = vector
        }
    }

    public let model: String
    public let passages: [Passage]

    public init(model: String, passages: [Passage]) {
        self.model = model
        self.passages = passages
    }

    public static func unembedded(_ text: String) -> EmbeddedText {
        EmbeddedText(model: "", passages: [Passage(text: text, vector: [])])
    }

    public func headed(by header: String, vector: [Float]) -> EmbeddedText {
        EmbeddedText(model: model, passages: [Passage(text: passages.isEmpty ? header : header + "\n", vector: vector)] + passages)
    }

    public var text: String {
        passages.map(\.text).joined(separator: "\n")
    }

    var chunks: [Chunk] {
        var start = 0
        return passages.enumerated().compactMap { place, passage in
            let stretch = passage.text + (place < passages.count - 1 ? "\n" : "")
            defer { start += stretch.utf16.count }
            return Vectors.pack(passage.vector).map {
                Chunk(start: start, end: start + stretch.utf16.count, fingerprint: Chunk.fingerprint(of: stretch), vector: $0)
            }
        }
    }
}

extension Chunk {
    static func fingerprint(of text: String, title: String? = nil) -> Data {
        if let title, !title.isEmpty {
            return Data(SHA256.hash(data: Data("\(title)\u{0}\(text)".utf8)))
        }
        return Data(SHA256.hash(data: Data(text.utf8)))
    }

    static func cover(_ chunks: [Chunk], _ text: String, title: String? = nil) -> Bool {
        let units = Array(text.utf16)
        var reached = 0
        for chunk in chunks {
            guard chunk.start <= reached, chunk.start < chunk.end, chunk.end <= units.count,
                  fingerprint(of: String(decoding: units[chunk.start..<chunk.end], as: UTF16.self), title: title) == chunk.fingerprint
            else { return false }
            reached = max(reached, chunk.end)
        }
        return !chunks.isEmpty && reached == units.count
    }
}
