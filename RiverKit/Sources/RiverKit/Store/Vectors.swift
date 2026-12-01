import Accelerate
import Foundation
import GRDB

#if !arch(arm64)
#error("River stores half-precision vectors, which needs Apple Silicon")
#endif

struct FilePage: Equatable, Sendable {
    let file: FileID
    let page: Int
}

struct Part: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case text
        case picture(Crop?)
    }

    let filePage: FilePage?
    let text: String
    var kind = Kind.text
}

struct Chunk: Equatable, Sendable {
    var filePage: FilePage?
    let start: Int
    let end: Int
    let fingerprint: Data
    let vector: Data
}

struct VectorMatch: Equatable, Sendable {
    let item: Item.ID
    let position: Int
    let filePage: FilePage?
    let start: Int
    let end: Int
    let score: Float

    var isPicture: Bool {
        filePage != nil && start == end
    }
}

enum Vectors {
    static func normalised(_ vector: [Float]) -> [Float]? {
        let sum = vector.reduce(0.0) { $0 + Double($1) * Double($1) }
        guard sum.isFinite, sum > 0 else { return nil }
        let length = sum.squareRoot()
        return vector.map { Float(Double($0) / length) }
    }

    static func pack(_ vector: [Float]) -> Data? {
        normalised(vector).map { unit in unit.map(Float16.init).withUnsafeBytes { Data($0) } }
    }

    static func unpack(_ data: Data) -> [Float] {
        data.withUnsafeBytes { bytes in
            (0..<bytes.count / 2).map { Float(bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Float16.self)) }
        }
    }

    static func set(_ db: Database, item: Item.ID, model: String, chunks: [Chunk]) throws {
        let clear = try db.cachedStatement(sql: "DELETE FROM vectors WHERE item_id = ?")
        try clear.execute(arguments: [item.rawValue])
        let insert = try db.cachedStatement(
            sql: """
                INSERT INTO vectors (item_id, position, model, file_id, page, start, end, fingerprint, vector)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """
        )
        for (position, chunk) in chunks.enumerated() {
            try insert.execute(arguments: [
                item.rawValue, position, model, chunk.filePage?.file.rawValue, chunk.filePage?.page, chunk.start, chunk.end,
                chunk.fingerprint, chunk.vector,
            ])
        }
    }

    static func of(_ db: Database, item: Item.ID, model: String) throws -> [Chunk] {
        let statement = try db.cachedStatement(
            sql: """
                SELECT file_id, page, start, end, fingerprint, vector FROM vectors WHERE item_id = ? AND model = ?
                ORDER BY position
                """
        )
        return try Row.fetchAll(statement, arguments: [item.rawValue, model]).map {
            Chunk(filePage: filePage($0), start: $0["start"], end: $0["end"], fingerprint: $0["fingerprint"], vector: $0["vector"])
        }
    }

    private static func filePage(_ row: Row) -> FilePage? {
        (row["file_id"] as String?).map { FilePage(file: FileID(rawValue: $0), page: row["page"]) }
    }

    static func nearest(
        _ db: Database, to query: [Float], model: String, tagged tag: String?, kind: Item.Kind? = nil, origin: String? = nil,
        limit: Int
    ) throws -> [VectorMatch] {
        guard limit > 0, let query = normalised(query) else { return [] }
        var filter = "model = :model"
        var arguments: [String: (any DatabaseValueConvertible)?] = ["model": model]
        if let tag {
            filter += " AND item_id IN (SELECT item_id FROM item_tags WHERE tag_id = (SELECT id FROM tags WHERE name = :tag))"
            arguments["tag"] = tag
        }
        if let origin {
            filter += " AND item_id IN (SELECT id FROM items WHERE origin = :origin)"
            arguments["origin"] = origin
        }
        if let kind {
            filter += " AND item_id IN (SELECT id FROM items WHERE kind = :kind)"
            arguments["kind"] = kind.rawValue
        }
        let scan = try db.cachedStatement(sql: "SELECT id, vector, item_id FROM vectors WHERE \(filter)")

        let size = query.count * 2
        let trimAt = max(limit * 2, 256)
        var best: [String: (id: Int64, score: Float)] = [:]
        var floor = -Float.infinity
        var floats = [Float](repeating: 0, count: query.count)
        let rows = try Row.fetchCursor(scan, arguments: StatementArguments(arguments))
        while let row = try rows.next() {
            var score: Float = 0
            let compared = try row.withUnsafeData(atIndex: 1) { stored -> Bool in
                guard let stored, stored.count == size else { return false }
                stored.withUnsafeBytes { source in
                    floats.withUnsafeMutableBytes { destination in
                        widen(source.baseAddress!, into: destination.baseAddress!, count: query.count)
                    }
                }
                vDSP_dotpr(floats, 1, query, 1, &score, vDSP_Length(query.count))
                return true
            }
            guard compared, score > floor else { continue }
            let found = (id: row[0] as Int64, score: score)
            let item: String = row[2]
            if let held = best[item], !closer(found, held) { continue }
            best[item] = found
            if best.count >= trimAt {
                let kept = best.sorted { closer($0.value, $1.value) }.prefix(limit)
                floor = kept.last!.value.score
                best = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
        }
        let top = best.values.sorted(by: closer)

        let place = try db.cachedStatement(sql: "SELECT item_id, position, file_id, page, start, end FROM vectors WHERE id = ?")
        return try top.prefix(limit).map { hit in
            let row = try Row.fetchOne(place, arguments: [hit.id])!
            return VectorMatch(
                item: Item.ID(rawValue: row["item_id"]), position: row["position"], filePage: filePage(row),
                start: row["start"], end: row["end"],
                score: hit.score
            )
        }
    }

    private static func closer(_ a: (id: Int64, score: Float), _ b: (id: Int64, score: Float)) -> Bool {
        a.score != b.score ? a.score > b.score : a.id < b.id
    }

    private static func widen(_ source: UnsafeRawPointer, into destination: UnsafeMutableRawPointer, count: Int) {
        var from = vImage_Buffer(
            data: UnsafeMutableRawPointer(mutating: source), height: 1, width: vImagePixelCount(count), rowBytes: count * 2
        )
        var to = vImage_Buffer(data: destination, height: 1, width: vImagePixelCount(count), rowBytes: count * 4)
        vImageConvert_Planar16FtoPlanarF(&from, &to, 0)
    }
}
