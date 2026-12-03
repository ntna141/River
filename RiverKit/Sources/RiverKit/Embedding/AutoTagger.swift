import Accelerate
import Foundation
import GRDB

struct AutoTagger {
    struct Distribution: Equatable, Sendable {
        static let minimumBackground = 8

        let median: Float
        let mad: Float
        let count: Int

        static let empty = Distribution(median: 0, mad: 0, count: 0)

        init(median: Float, mad: Float, count: Int) {
            self.median = median
            self.mad = mad
            self.count = count
        }

        init(scores: [Float]) {
            guard !scores.isEmpty else {
                self = .empty
                return
            }
            let sorted = scores.sorted()
            let med = Self.median(ofSorted: sorted)
            let deviations = sorted.map { abs($0 - med) }.sorted()
            median = med
            mad = Self.median(ofSorted: deviations)
            count = sorted.count
        }

        func threshold(floor: Float, spread: Float, minimumGap: Float = 0) -> Float {
            guard count >= Self.minimumBackground, spread > 0 else { return floor }
            let sigma = max(1.4826 * mad, 0.015)
            return max(floor, median + max(spread * sigma, minimumGap))
        }

        private static func median(ofSorted values: [Float]) -> Float {
            let mid = values.count / 2
            if values.count.isMultiple(of: 2) {
                return (values[mid - 1] + values[mid]) / 2
            }
            return values[mid]
        }
    }

    struct TagProfile: Sendable {
        let id: String
        let name: String
        let query: [Float]
        let textStats: Distribution
        let pictureStats: Distribution
        let embeddedCount: Int
    }

    struct ItemVectors {
        var textChunks: [(position: Int, data: Data)] = []
        var picture: Data?

        func textRepresentation() -> [Float]? {
            guard !textChunks.isEmpty else { return nil }
            let first = Vectors.unpack(textChunks[0].data)
            if textChunks.count == 1 {
                return first
            }
            var sum = [Float](repeating: 0, count: first.count)
            for chunk in textChunks {
                let values = Vectors.unpack(chunk.data)
                guard values.count == sum.count else { continue }
                vDSP_vadd(sum, 1, values, 1, &sum, 1, vDSP_Length(sum.count))
            }
            return Vectors.normalised(sum)
        }

        func pictureRepresentation() -> [Float]? {
            picture.map(Vectors.unpack)
        }
    }

    struct ItemMeta {
        let id: Item.ID
        let text: String
        let windowTitle: String?
        let link: String?
        let kind: Item.Kind?
        let fileTextLength: Int

        var isEligibleText: Bool {
            if fileTextLength >= AutoTagger.minimumTextLength {
                return true
            }
            let readable = Readable(text).text.trimmingCharacters(in: .whitespacesAndNewlines)
            return readable.count >= AutoTagger.minimumTextLength
        }
    }

    static let minimumTextLength = 12
    static let maxTagsPerNewItem = 3
    static let textMinimumGap: Float = 0.065
    static let pictureMinimumGap: Float = 0.070
    static let titleLexicalBoost: Float = 0.04
    static let bodyLexicalBoost: Float = 0.02
    static let viewportAlignmentFloor: Float = 0.50
    static let rejectionSimilarity: Float = 0.85
    static let rejectionMargin: Float = 0.03
    static let positiveSimilarity: Float = 0.80
    static let positiveBoost: Float = 0.03
    static let positivePenaltySimilarity: Float = 0.55
    static let positivePenalty: Float = 0.03

    static func queryText(for tag: String) -> String {
        tag.replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    static func words(in text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    static func stem(_ word: String) -> String {
        guard word.count >= 4 else { return word }
        if word.hasSuffix("ies"), word.count >= 5 {
            return String(word.dropLast(3)) + "y"
        }
        if word.hasSuffix("es"), word.count >= 5,
           let before = word.dropLast(2).last, "sxzho".contains(before) {
            return String(word.dropLast(2))
        }
        if word.hasSuffix("s"), !word.hasSuffix("ss") {
            return String(word.dropLast())
        }
        return word
    }

    static func matchesForTag(
        _ db: Database, tagID: String, name: String, query: [Float], embedder: TextEmbedder
    ) throws -> (items: [Item.ID], textStats: Distribution, pictureStats: Distribution, embeddedCount: Int) {
        guard let unitQuery = Vectors.normalised(query) else {
            return ([], .empty, .empty, 0)
        }
        let byItem = try loadVectors(db, model: embedder.model)
        let embeddedCount = byItem.count
        guard !byItem.isEmpty else {
            return ([], .empty, .empty, 0)
        }
        let existingLinks = Dictionary(uniqueKeysWithValues: try Tags.links(db, tagged: tagID).map { ($0.item, $0.kind) })
        let metas = try loadMetadata(db, ids: Array(byItem.keys))
        let tagWords = words(in: queryText(for: name))
        let bodyHits = try ftsMatches(db, words: tagWords)

        var scratch = [Float](repeating: 0, count: unitQuery.count)
        var textScores: [Item.ID: Float] = [:]
        var backgroundTextScores: [Float] = []
        var pictureScores: [Item.ID: Float] = [:]
        textScores.reserveCapacity(byItem.count)
        backgroundTextScores.reserveCapacity(byItem.count)
        pictureScores.reserveCapacity(byItem.count / 2)

        for (id, vectors) in byItem {
            let scored = score(vectors: vectors, query: unitQuery, scratch: &scratch)
            if let textScore = scored.text {
                textScores[id] = textScore
            }
            if let base = scored.backgroundText {
                backgroundTextScores.append(base)
            }
            if let pictureScore = scored.picture {
                pictureScores[id] = pictureScore
            }
        }

        let textStats = Distribution(scores: backgroundTextScores)
        let pictureStats = Distribution(scores: Array(pictureScores.values))
        let textFloor = textStats.threshold(
            floor: embedder.autoTagScore, spread: embedder.autoTagSpread, minimumGap: Self.textMinimumGap
        )
        let pictureFloor = pictureStats.threshold(
            floor: embedder.autoTagPictureScore, spread: embedder.autoTagSpread, minimumGap: Self.pictureMinimumGap
        )

        let exemplars = collectExemplars(links: existingLinks, vectors: byItem)

        var matched: [(id: Item.ID, margin: Float)] = []
        for (id, vectors) in byItem {
            if existingLinks[id] != nil {
                continue
            }
            guard let meta = metas[id] else { continue }
            let lexical = lexicalBoost(meta: meta, tagWords: tagWords, bodyHits: bodyHits)
            let hasEligibleText = textScores[id] != nil && meta.isEligibleText
            if let margin = bestMargin(
                textScore: textScores[id],
                pictureScore: pictureScores[id],
                hasEligibleText: hasEligibleText,
                textRep: hasEligibleText ? vectors.textRepresentation() : nil,
                pictureRep: pictureScores[id] != nil ? vectors.pictureRepresentation() : nil,
                lexical: lexical,
                textFloor: textFloor,
                pictureFloor: pictureFloor,
                exemplars: exemplars
            ) {
                matched.append((id, margin))
            }
        }

        matched.sort { $0.margin != $1.margin ? $0.margin > $1.margin : $0.id.rawValue < $1.id.rawValue }
        return (matched.map(\.id), textStats, pictureStats, embeddedCount)
    }

    static func backgroundStats(
        _ db: Database, queries: [String: [Float]], model: String
    ) throws -> (stats: [String: (textStats: Distribution, pictureStats: Distribution)], embeddedCount: Int) {
        let unitQueries = queries.compactMapValues(Vectors.normalised)
        guard !unitQueries.isEmpty else {
            return ([:], 0)
        }
        let byItem = try loadVectors(db, model: model)
        var result: [String: (textStats: Distribution, pictureStats: Distribution)] = [:]
        result.reserveCapacity(unitQueries.count)
        for (id, unitQuery) in unitQueries {
            var scratch = [Float](repeating: 0, count: unitQuery.count)
            var textScores: [Float] = []
            var pictureScores: [Float] = []
            textScores.reserveCapacity(byItem.count)
            for vectors in byItem.values {
                let scored = score(vectors: vectors, query: unitQuery, scratch: &scratch)
                if let t = scored.backgroundText { textScores.append(t) }
                if let p = scored.picture { pictureScores.append(p) }
            }
            result[id] = (Distribution(scores: textScores), Distribution(scores: pictureScores))
        }
        return (result, byItem.count)
    }

    static func tagsForNewItem(
        _ db: Database, item: Item.ID, profiles: [TagProfile], embedder: TextEmbedder
    ) throws -> (eligible: Bool, tags: [String]) {
        guard let meta = try loadMetadata(db, ids: [item])[item] else {
            return (false, [])
        }
        let vectors = try loadItemVectors(db, item: item, model: embedder.model)
        let hasPicture = vectors.picture != nil
        let hasEligibleText = !vectors.textChunks.isEmpty && meta.isEligibleText
        guard hasPicture || hasEligibleText else {
            return (false, [])
        }
        guard !profiles.isEmpty else {
            return (true, [])
        }

        let existing = try Tags.links(db, of: item)
        let candidates = profiles.filter { existing[$0.id] == nil }
        guard !candidates.isEmpty else {
            return (true, [])
        }

        let textRep = hasEligibleText ? vectors.textRepresentation() : nil
        let pictureRep = hasPicture ? vectors.pictureRepresentation() : nil

        var linksByTag: [String: [Item.ID: TagLinkKind]] = [:]
        var exemplarItemIDs: Set<Item.ID> = []
        for profile in candidates {
            let relevant = Dictionary(
                uniqueKeysWithValues: try Tags.links(db, tagged: profile.id)
                    .filter { $0.kind == .manual || $0.kind == .rejected }
                    .map { ($0.item, $0.kind) }
            )
            linksByTag[profile.id] = relevant
            exemplarItemIDs.formUnion(relevant.keys)
        }
        let exemplarVectors = try loadVectors(db, model: embedder.model, items: exemplarItemIDs)

        var scoredTags: [(id: String, margin: Float)] = []
        for profile in candidates {
            var scratch = [Float](repeating: 0, count: profile.query.count)
            let scored = score(vectors: vectors, query: profile.query, scratch: &scratch)
            let tagWords = words(in: queryText(for: profile.name))
            let bodyHits: Set<Item.ID> = try ftsMatchesItem(db, item: item, words: tagWords) ? [item] : []
            let lexical = lexicalBoost(meta: meta, tagWords: tagWords, bodyHits: bodyHits)

            let textFloor = profile.textStats.threshold(
                floor: embedder.autoTagScore, spread: embedder.autoTagSpread, minimumGap: Self.textMinimumGap
            )
            let pictureFloor = profile.pictureStats.threshold(
                floor: embedder.autoTagPictureScore, spread: embedder.autoTagSpread, minimumGap: Self.pictureMinimumGap
            )
            let exemplars = collectExemplars(links: linksByTag[profile.id] ?? [:], vectors: exemplarVectors)

            if let margin = bestMargin(
                textScore: scored.text,
                pictureScore: hasPicture ? scored.picture : nil,
                hasEligibleText: hasEligibleText,
                textRep: textRep,
                pictureRep: pictureRep,
                lexical: lexical,
                textFloor: textFloor,
                pictureFloor: pictureFloor,
                exemplars: exemplars
            ) {
                scoredTags.append((profile.id, margin))
            }
        }

        scoredTags.sort { $0.margin != $1.margin ? $0.margin > $1.margin : $0.id < $1.id }
        return (true, Array(scoredTags.prefix(Self.maxTagsPerNewItem).map(\.id)))
    }

    private static func bestMargin(
        textScore: Float?,
        pictureScore: Float?,
        hasEligibleText: Bool,
        textRep: [Float]?,
        pictureRep: [Float]?,
        lexical: Float,
        textFloor: Float,
        pictureFloor: Float,
        exemplars: Exemplars
    ) -> Float? {
        var best: Float?
        if hasEligibleText, let rawText = textScore {
            if let adjusted = adjustWithExemplars(
                score: rawText + lexical,
                representation: textRep,
                positives: exemplars.textPositives,
                rejecteds: exemplars.textRejecteds
            ), adjusted >= textFloor {
                best = max(best ?? -.infinity, adjusted - textFloor)
            }
        }
        if let rawPicture = pictureScore {
            let effectivePictureFloor = hasEligibleText ? max(pictureFloor, textFloor) : pictureFloor
            if let adjusted = adjustWithExemplars(
                score: rawPicture + lexical,
                representation: pictureRep,
                positives: exemplars.picturePositives,
                rejecteds: exemplars.pictureRejecteds
            ), adjusted >= effectivePictureFloor {
                best = max(best ?? -.infinity, adjusted - effectivePictureFloor)
            }
        }
        return best
    }

    static func embeddedItemCount(_ db: Database, model: String) throws -> Int {
        let statement = try db.cachedStatement(sql: "SELECT count(DISTINCT item_id) FROM vectors WHERE model = ?")
        return try Int.fetchOne(statement, arguments: [model]) ?? 0
    }

    private struct Exemplars {
        var textPositives: [[Float]] = []
        var textRejecteds: [[Float]] = []
        var picturePositives: [[Float]] = []
        var pictureRejecteds: [[Float]] = []
    }

    private static func collectExemplars(
        links: [Item.ID: TagLinkKind], vectors: [Item.ID: ItemVectors]
    ) -> Exemplars {
        var result = Exemplars()
        for (id, kind) in links where kind == .manual || kind == .rejected {
            guard let itemVectors = vectors[id] else { continue }
            if let textRep = itemVectors.textRepresentation() {
                if kind == .manual {
                    result.textPositives.append(textRep)
                } else {
                    result.textRejecteds.append(textRep)
                }
            }
            if let picRep = itemVectors.pictureRepresentation() {
                if kind == .manual {
                    result.picturePositives.append(picRep)
                } else {
                    result.pictureRejecteds.append(picRep)
                }
            }
        }
        return result
    }

    private static func adjustWithExemplars(
        score: Float, representation: [Float]?, positives: [[Float]], rejecteds: [[Float]]
    ) -> Float? {
        guard let rep = representation else { return score }
        let posSims = positives.map { Vectors.dot(rep, $0) }.sorted(by: >)
        let maxPos = posSims.first
        if !rejecteds.isEmpty {
            let maxRej = rejecteds.map { Vectors.dot(rep, $0) }.max() ?? -.infinity
            if maxRej >= Self.rejectionSimilarity, maxPos == nil || maxRej > maxPos! + Self.rejectionMargin {
                return nil
            }
        }
        var adjusted = score
        if posSims.count >= 2 {
            let topCount = min(3, posSims.count)
            let posMean = posSims.prefix(topCount).reduce(0, +) / Float(topCount)
            if posMean >= Self.positiveSimilarity {
                adjusted += Self.positiveBoost
            } else if posSims.count >= 5, posMean < Self.positivePenaltySimilarity {
                adjusted -= Self.positivePenalty
            }
        }
        return adjusted
    }

    private static func score(
        vectors: ItemVectors, query: [Float], scratch: inout [Float]
    ) -> (text: Float?, backgroundText: Float?, picture: Float?) {
        var textResult: Float?
        var backgroundTextResult: Float?
        if !vectors.textChunks.isEmpty {
            var chunkScores: [Float] = []
            chunkScores.reserveCapacity(vectors.textChunks.count)
            for chunk in vectors.textChunks {
                if let s = Vectors.dot(chunk.data, query, scratch: &scratch) {
                    chunkScores.append(s)
                }
            }
            if !chunkScores.isEmpty {
                let first = chunkScores[0]
                let mean = chunkScores.reduce(0, +) / Float(chunkScores.count)
                let overall = chunkScores.count == 1 ? first : 0.4 * first + 0.6 * mean
                backgroundTextResult = overall
                var value = overall
                if let picData = vectors.picture, chunkScores.count > 1, chunkScores.count == vectors.textChunks.count {
                    let picVector = Vectors.unpack(picData)
                    if picVector.count == query.count {
                        var bestIndex: Int?
                        var bestAlignment = Self.viewportAlignmentFloor
                        for (index, chunk) in vectors.textChunks.enumerated() {
                            if let alignment = Vectors.dot(chunk.data, picVector, scratch: &scratch), alignment >= bestAlignment {
                                bestAlignment = alignment
                                bestIndex = index
                            }
                        }
                        if let bestIndex {
                            value = max(value, chunkScores[bestIndex])
                        }
                    }
                }
                textResult = value
            }
        }
        let pictureResult = vectors.picture.flatMap { Vectors.dot($0, query, scratch: &scratch) }
        return (textResult, backgroundTextResult, pictureResult)
    }

    private static func lexicalBoost(meta: ItemMeta, tagWords: [String], bodyHits: Set<Item.ID>) -> Float {
        guard !tagWords.isEmpty else { return 0 }
        var headerParts = [Titled(meta.text).title]
        if let window = meta.windowTitle {
            headerParts.append(window)
        }
        if let link = meta.link, let url = URL(string: link) {
            if let host = url.host(percentEncoded: false) {
                headerParts.append(host)
            }
            headerParts.append(url.path(percentEncoded: false))
        }
        let headerTokens = Set(words(in: headerParts.joined(separator: " ")).map(stem))
        if tagWords.map(stem).allSatisfy(headerTokens.contains) {
            return Self.titleLexicalBoost
        }
        if bodyHits.contains(meta.id) {
            return Self.bodyLexicalBoost
        }
        return 0
    }

    private static func ftsPattern(for words: [String]) -> String {
        words.map { word in
            let root = stem(word)
            return root == word ? "\"\(word)\"" : "(\"\(word)\" OR \"\(root)\")"
        }.joined(separator: " AND ")
    }

    private static func ftsMatches(_ db: Database, words: [String]) throws -> Set<Item.ID> {
        guard !words.isEmpty else { return [] }
        let pattern = ftsPattern(for: words)
        var hits: Set<Item.ID> = []
        let textStmt = try db.cachedStatement(
            sql: "SELECT items.id FROM search JOIN items ON items.row = search.rowid WHERE search MATCH ?"
        )
        for id in try String.fetchAll(textStmt, arguments: [pattern]) {
            hits.insert(Item.ID(rawValue: id))
        }
        let fileStmt = try db.cachedStatement(
            sql: """
                SELECT DISTINCT files.item_id FROM file_search
                JOIN file_text ON file_text.row = file_search.rowid
                JOIN files ON files.id = file_text.file_id
                WHERE file_search MATCH ?
                """
        )
        for id in try String.fetchAll(fileStmt, arguments: [pattern]) {
            hits.insert(Item.ID(rawValue: id))
        }
        return hits
    }

    private static func ftsMatchesItem(_ db: Database, item: Item.ID, words: [String]) throws -> Bool {
        guard !words.isEmpty else { return false }
        let pattern = ftsPattern(for: words)
        let textStmt = try db.cachedStatement(
            sql: "SELECT 1 FROM search JOIN items ON items.row = search.rowid WHERE items.id = ? AND search MATCH ? LIMIT 1"
        )
        if try Int.fetchOne(textStmt, arguments: [item.rawValue, pattern]) != nil {
            return true
        }
        let fileStmt = try db.cachedStatement(
            sql: """
                SELECT 1 FROM file_search
                JOIN file_text ON file_text.row = file_search.rowid
                JOIN files ON files.id = file_text.file_id
                WHERE files.item_id = ? AND file_search MATCH ? LIMIT 1
                """
        )
        return try Int.fetchOne(fileStmt, arguments: [item.rawValue, pattern]) != nil
    }

    private static func appendVector(
        position: Int, fileID: String?, start: Int, end: Int, data: Data, into vectors: inout ItemVectors
    ) {
        if fileID != nil && start == end {
            vectors.picture = data
        } else {
            vectors.textChunks.append((position, data))
        }
    }

    private static func loadVectors(_ db: Database, model: String) throws -> [Item.ID: ItemVectors] {
        let statement = try db.cachedStatement(
            sql: "SELECT item_id, position, file_id, start, end, vector FROM vectors WHERE model = ? ORDER BY item_id, position"
        )
        var byItem: [Item.ID: ItemVectors] = [:]
        let rows = try Row.fetchCursor(statement, arguments: [model])
        while let row = try rows.next() {
            let id = Item.ID(rawValue: row[0])
            appendVector(position: row[1], fileID: row[2], start: row[3], end: row[4], data: row[5], into: &byItem[id, default: ItemVectors()])
        }
        return byItem
    }

    private static func loadVectors(_ db: Database, model: String, items: Set<Item.ID>) throws -> [Item.ID: ItemVectors] {
        guard !items.isEmpty else { return [:] }
        var byItem: [Item.ID: ItemVectors] = [:]
        byItem.reserveCapacity(items.count)
        let ordered = items.map(\.rawValue)
        let batchSize = 500
        for startIndex in stride(from: 0, to: ordered.count, by: batchSize) {
            let slice = Array(ordered[startIndex..<min(startIndex + batchSize, ordered.count)])
            let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
            var arguments: [DatabaseValueConvertible?] = [model]
            arguments.append(contentsOf: slice)
            let rows = try Row.fetchCursor(
                db,
                sql: "SELECT item_id, position, file_id, start, end, vector FROM vectors WHERE model = ? AND item_id IN (\(placeholders)) ORDER BY item_id, position",
                arguments: StatementArguments(arguments)
            )
            while let row = try rows.next() {
                let id = Item.ID(rawValue: row[0])
                appendVector(position: row[1], fileID: row[2], start: row[3], end: row[4], data: row[5], into: &byItem[id, default: ItemVectors()])
            }
        }
        return byItem
    }

    private static func loadItemVectors(_ db: Database, item: Item.ID, model: String) throws -> ItemVectors {
        let statement = try db.cachedStatement(
            sql: "SELECT position, file_id, start, end, vector FROM vectors WHERE item_id = ? AND model = ? ORDER BY position"
        )
        var vectors = ItemVectors()
        let rows = try Row.fetchCursor(statement, arguments: [item.rawValue, model])
        while let row = try rows.next() {
            appendVector(position: row[0], fileID: row[1], start: row[2], end: row[3], data: row[4], into: &vectors)
        }
        return vectors
    }

    private static func loadMetadata(_ db: Database, ids: [Item.ID]) throws -> [Item.ID: ItemMeta] {
        guard !ids.isEmpty else { return [:] }
        var metas: [Item.ID: ItemMeta] = [:]
        metas.reserveCapacity(ids.count)
        let itemStmt = try db.cachedStatement(
            sql: """
                SELECT items.id, items.text, items.window_title, items.link, items.kind,
                    coalesce((SELECT sum(length(file_text.text)) FROM file_text JOIN files ON files.id = file_text.file_id
                        WHERE files.item_id = items.id), 0) AS file_len
                FROM items WHERE items.id = ?
                """
        )
        for id in ids {
            if let row = try Row.fetchOne(itemStmt, arguments: [id.rawValue]) {
                metas[id] = ItemMeta(
                    id: id,
                    text: row["text"],
                    windowTitle: row["window_title"],
                    link: row["link"],
                    kind: (row["kind"] as String?).flatMap(Item.Kind.init(rawValue:)),
                    fileTextLength: row["file_len"]
                )
            }
        }
        return metas
    }
}
