import Foundation

struct PageChunk: Sendable, Equatable {
    let blocks: [PageBlock]

    var text: String {
        blocks.map(\.text).joined(separator: "\n")
    }

    var onScreen: Bool {
        blocks[0].onScreen
    }
}

enum PageChunks {
    static let size = 1800

    static func chunks(of blocks: [PageBlock]) -> [PageChunk] {
        var chunks: [PageChunk] = []
        var current: [PageBlock] = []
        var length = 0
        for block in blocks {
            for text in pieces(block.text) {
                let characters = text.unicodeScalars.count
                if let last = current.last, length + characters > size || block.regions != last.regions || block.onScreen != last.onScreen {
                    chunks.append(PageChunk(blocks: current))
                    current = []
                    length = 0
                }
                current.append(PageBlock(
                    kind: block.kind, text: text, onScreen: block.onScreen, links: block.links, linkShare: block.linkShare,
                    nesting: block.nesting, regions: block.regions
                ))
                length += characters
            }
        }
        return current.isEmpty ? chunks : chunks + [PageChunk(blocks: current)]
    }

    static func pieces(_ text: String) -> [String] {
        var rest = text.unicodeScalars[...]
        var pieces: [String] = []
        while rest.count > size {
            let end = rest.index(rest.startIndex, offsetBy: size)
            let space = rest[...end].lastIndex(of: " ")
            let cut = space.flatMap { $0 > rest.startIndex ? $0 : nil } ?? end
            pieces.append(String(rest[..<cut]))
            rest = rest[cut...].drop { $0 == " " }
        }
        return pieces + [String(rest)]
    }

    static func rows(_ chunks: [PageChunk], vectors: [[Float]], title: [Float], url: URL?) -> (chunks: [Float], page: [Float]) {
        let count = Float(chunks.count)
        var average = [Float](repeating: 0, count: title.count)
        for vector in vectors {
            for i in average.indices {
                average[i] += vector[i] / count
            }
        }
        let length = dot(average, average).squareRoot() + 1e-9
        average = average.map { $0 / length }
        let sameRegions = Dictionary(grouping: chunks, by: { $0.blocks[0].regions }).mapValues { Float($0.count) }

        var rows: [Float] = []
        rows.reserveCapacity(chunks.count * ClutterModel.chunkWidth)
        for (place, chunk) in chunks.enumerated() {
            let blocks = chunk.blocks
            let inside = Float(blocks.count)
            let lengths = blocks.map { Float($0.text.unicodeScalars.count) }
            let characters = lengths.reduce(0, +)
            let onScreen = Float(blocks.filter(\.onScreen).count)
            rows += vectors[place]
            rows += [
                Float(place) / count, min(characters, Float(size)) / Float(size), min(inside, 20) / 20,
                zip(blocks, lengths).reduce(0) { $0 + $1.0.linkShare * $1.1 } / characters,
                min(Float(blocks.reduce(0) { $0 + $1.links }) / inside, 10) / 10, Float(min(blocks[0].nesting, 40)) / 40,
                onScreen / inside, onScreen > 0 ? 1 : 0,
            ]
            rows += PageBlock.Kind.allCases.map { kind in Float(blocks.filter { $0.kind == kind }.count) / inside }
            rows += PageBlocks.regions.map { blocks[0].regions.contains($0) ? 1 : 0 }
            rows += [dot(vectors[place], title), dot(vectors[place], average), sameRegions[blocks[0].regions]! / count, min(count, 200) / 200]
        }

        let components = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        let path = (components?.percentEncodedPath ?? "").split(separator: "/")
        let last = path.last ?? ""
        func closest(_ wanted: (PageChunk) -> Bool) -> Float {
            zip(chunks, vectors).filter { wanted($0.0) }.map { dot($0.1, title) }.max() ?? 0
        }
        let page: [Float] = [
            path.isEmpty ? 1 : 0, Float(min(path.count, 6)) / 6, Float(min(last.unicodeScalars.count, 60)) / 60,
            Float(min(last.filter { $0 == "-" }.count, 8)) / 8,
            path.joined().contains { ("0"..."9").contains($0) } ? 1 : 0, (components?.percentEncodedQuery ?? "").isEmpty ? 0 : 1,
            closest { $0.blocks.contains { $0.kind == .heading } }, closest(\.onScreen), log10(count) / 4,
        ]
        return (rows, page)
    }

    private static func dot(_ a: [Float], _ b: [Float]) -> Float {
        zip(a, b).reduce(0) { $0 + $1.0 * $1.1 }
    }
}
