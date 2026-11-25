import Accelerate
import Foundation
import GRDB

#if !arch(arm64)
#error("VecStore supports Apple Silicon only")
#endif

enum Vectors {
    static let blockSize = 64

    private struct Block {
        let id: Int64
        var ids: Data
        var vectors: Data

        var count: Int { ids.count / 8 }
    }

    static func normalized(_ vector: [Float]) -> [Float]? {
        let sum = vector.reduce(0.0) { $0 + Double($1) * Double($1) }
        guard sum.isFinite, sum > 0 else { return nil }
        let length = sum.squareRoot()
        return vector.map { Float(Double($0) / length) }
    }

    static func pack(_ vector: [Float]) -> Data {
        vector.map(Float16.init).withUnsafeBytes { Data($0) }
    }

    static func unpack(_ data: Data) -> [Float] {
        data.withUnsafeBytes { bytes in
            (0..<bytes.count / 2).map { Float(bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Float16.self)) }
        }
    }

    static func data(_ value: DatabaseValue, dimensions: Int) -> Data? {
        guard case .blob(let data) = value.storage, data.count == dimensions * 2 else { return nil }
        let sum = unpack(data).reduce(0.0) { $0 + Double($1) * Double($1) }
        guard abs(sum - 1) < 0.01 else { return nil }
        return data
    }

    static func set(_ db: Database, namespaceID: Int64, documentID: Int64, name: String, vector: Data) throws {
        if let slot = try slot(db, documentID: documentID, name: name) {
            var block = try block(db, id: slot.blockID)
            let start = slot.index * vector.count
            block.vectors.replaceSubrange(start..<start + vector.count, with: vector)
            try save(db, block)
            return
        }
        let id = withUnsafeBytes(of: documentID.littleEndian) { Data($0) }
        if var block = try lastBlock(db, namespaceID: namespaceID, name: name), block.count < blockSize {
            block.ids.append(id)
            block.vectors.append(vector)
            try save(db, block)
            try setSlot(db, documentID: documentID, name: name, blockID: block.id, index: block.count - 1)
        } else {
            let insert = try db.cachedStatement(sql: "INSERT INTO vector_blocks (namespace_id, name, ids, vectors) VALUES (?, ?, ?, ?)")
            try insert.execute(arguments: [namespaceID, name, id, vector])
            try setSlot(db, documentID: documentID, name: name, blockID: db.lastInsertedRowID, index: 0)
        }
    }

    static func remove(_ db: Database, namespaceID: Int64, documentID: Int64, name: String) throws {
        guard let hole = try slot(db, documentID: documentID, name: name) else { return }
        let delete = try db.cachedStatement(sql: "DELETE FROM vector_slots WHERE document_id = ? AND name = ?")
        try delete.execute(arguments: [documentID, name])

        var last = try lastBlock(db, namespaceID: namespaceID, name: name)!
        let size = last.vectors.count / last.count
        let lastIndex = last.count - 1
        let movedID = Data(last.ids.suffix(8))
        let movedVector = Data(last.vectors.suffix(size))
        last.ids.removeLast(8)
        last.vectors.removeLast(size)
        try save(db, last)
        if last.id == hole.blockID && lastIndex == hole.index { return }

        var target = last.id == hole.blockID ? last : try block(db, id: hole.blockID)
        target.ids.replaceSubrange(hole.index * 8..<hole.index * 8 + 8, with: movedID)
        target.vectors.replaceSubrange(hole.index * size..<hole.index * size + size, with: movedVector)
        try save(db, target)
        let moved = movedID.withUnsafeBytes { Int64(littleEndian: $0.loadUnaligned(as: Int64.self)) }
        try setSlot(db, documentID: moved, name: name, blockID: hole.blockID, index: hole.index)
    }

    static func removeDocument(_ db: Database, namespaceID: Int64, documentID: Int64) throws {
        let statement = try db.cachedStatement(sql: "SELECT name FROM vector_slots WHERE document_id = ?")
        for name in try String.fetchAll(statement, arguments: [documentID]) {
            try remove(db, namespaceID: namespaceID, documentID: documentID, name: name)
        }
    }

    static func clear(_ db: Database, namespaceID: Int64, name: String? = nil) throws {
        let slots = try db.cachedStatement(
            sql: """
                DELETE FROM vector_slots WHERE block_id IN (
                    SELECT id FROM vector_blocks WHERE namespace_id = ? AND (? IS NULL OR name = ?)
                )
                """
        )
        try slots.execute(arguments: [namespaceID, name, name])
        let blocks = try db.cachedStatement(sql: "DELETE FROM vector_blocks WHERE namespace_id = ? AND (? IS NULL OR name = ?)")
        try blocks.execute(arguments: [namespaceID, name, name])
    }

    static func rebuild(_ db: Database, namespaceID: Int64, name: String, dimensions: Int) throws {
        try clear(db, namespaceID: namespaceID, name: name)
        for (documentID, value) in try Attributes.values(db, namespaceID: namespaceID, name: name) {
            guard let vector = data(value, dimensions: dimensions) else { continue }
            try set(db, namespaceID: namespaceID, documentID: documentID, name: name, vector: vector)
        }
    }

    static func search(
        _ db: Database, namespaceID: Int64, name: String, query: [Float], within allowed: Set<Int64>?, limit: Int
    ) throws -> [(id: Int64, score: Float)] {
        guard limit > 0 else { return [] }
        let dimensions = query.count
        let trimAt = max(limit * 2, 256)
        var top: [(id: Int64, score: Float)] = []
        var floor = -Float.infinity
        var floats = [Float](repeating: 0, count: blockSize * dimensions)
        var scores = [Float](repeating: 0, count: blockSize)
        let statement = try db.cachedStatement(sql: "SELECT ids, vectors FROM vector_blocks WHERE namespace_id = ? AND name = ?")
        let rows = try Row.fetchCursor(statement, arguments: [namespaceID, name])
        while let row = try rows.next() {
            try row.withUnsafeData(atIndex: 0) { ids in
                try row.withUnsafeData(atIndex: 1) { vectors in
                    guard let ids, let vectors else { return }
                    let count = ids.count / 8
                    guard count <= blockSize, vectors.count == count * dimensions * 2 else { return }
                    vectors.withUnsafeBytes { source in
                        floats.withUnsafeMutableBytes { destination in
                            widen(source.baseAddress!, into: destination.baseAddress!, count: count * dimensions)
                        }
                    }
                    vDSP_mmul(floats, 1, query, 1, &scores, 1, vDSP_Length(count), 1, vDSP_Length(dimensions))
                    ids.withUnsafeBytes { idBytes in
                        for index in 0..<count where scores[index] > floor {
                            let id = Int64(littleEndian: idBytes.loadUnaligned(fromByteOffset: index * 8, as: Int64.self))
                            if let allowed, !allowed.contains(id) { continue }
                            top.append((id, scores[index]))
                            if top.count >= trimAt {
                                top.sort { $0.score > $1.score }
                                top.removeLast(top.count - limit)
                                floor = top[limit - 1].score
                            }
                        }
                    }
                }
            }
        }
        top.sort { $0.score > $1.score }
        return Array(top.prefix(limit))
    }

    private static func widen(_ source: UnsafeRawPointer, into destination: UnsafeMutableRawPointer, count: Int) {
        var from = vImage_Buffer(
            data: UnsafeMutableRawPointer(mutating: source), height: 1, width: vImagePixelCount(count), rowBytes: count * 2
        )
        var to = vImage_Buffer(data: destination, height: 1, width: vImagePixelCount(count), rowBytes: count * 4)
        vImageConvert_Planar16FtoPlanarF(&from, &to, 0)
    }

    private static func slot(_ db: Database, documentID: Int64, name: String) throws -> (blockID: Int64, index: Int)? {
        let statement = try db.cachedStatement(sql: "SELECT block_id, slot FROM vector_slots WHERE document_id = ? AND name = ?")
        guard let row = try Row.fetchOne(statement, arguments: [documentID, name]) else { return nil }
        return (row[0], row[1])
    }

    private static func setSlot(_ db: Database, documentID: Int64, name: String, blockID: Int64, index: Int) throws {
        let statement = try db.cachedStatement(
            sql: """
                INSERT INTO vector_slots (document_id, name, block_id, slot) VALUES (?, ?, ?, ?)
                ON CONFLICT (document_id, name) DO UPDATE SET block_id = excluded.block_id, slot = excluded.slot
                """
        )
        try statement.execute(arguments: [documentID, name, blockID, index])
    }

    private static func block(_ db: Database, id: Int64) throws -> Block {
        let statement = try db.cachedStatement(sql: "SELECT id, ids, vectors FROM vector_blocks WHERE id = ?")
        return try block(Row.fetchOne(statement, arguments: [id])!)
    }

    private static func lastBlock(_ db: Database, namespaceID: Int64, name: String) throws -> Block? {
        let statement = try db.cachedStatement(
            sql: "SELECT id, ids, vectors FROM vector_blocks WHERE namespace_id = ? AND name = ? ORDER BY id DESC LIMIT 1"
        )
        return try Row.fetchOne(statement, arguments: [namespaceID, name]).map(block)
    }

    private static func block(_ row: Row) -> Block {
        Block(id: row[0], ids: row[1], vectors: row[2])
    }

    private static func save(_ db: Database, _ block: Block) throws {
        if block.ids.isEmpty {
            let statement = try db.cachedStatement(sql: "DELETE FROM vector_blocks WHERE id = ?")
            try statement.execute(arguments: [block.id])
        } else {
            let statement = try db.cachedStatement(sql: "UPDATE vector_blocks SET ids = ?, vectors = ? WHERE id = ?")
            try statement.execute(arguments: [block.ids, block.vectors, block.id])
        }
    }
}
