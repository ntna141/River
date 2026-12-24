import Accelerate
import Foundation
import GRDB

struct AutoTagger {
    struct Distribution: Codable, Equatable, Sendable {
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

    struct TagProfile: Codable, Sendable {
        let id: String
        let name: String
        let query: [Float]
        let textStats: Distribution
        let pictureStats: Distribution
        let centre: Centre
        let embeddedCount: Int
    }

    struct Centre: Codable, Sendable {
        static let none = Centre(text: nil, picture: nil)

        let text: [Float]?
        let picture: [Float]?

        init(text: [Float]?, picture: [Float]?) {
            self.text = text
            self.picture = picture
        }

        init(of items: some Collection<ItemVectors>) {
            text = Self.mean(items.compactMap { $0.textRepresentation() })
            picture = Self.mean(items.compactMap { $0.pictureRepresentation() })
        }

        private static func mean(_ vectors: [[Float]]) -> [Float]? {
            guard vectors.count >= Distribution.minimumBackground, let size = vectors.first?.count else { return nil }
            var sum = [Float](repeating: 0, count: size)
            for vector in vectors where vector.count == size {
                vDSP_vadd(sum, 1, vector, 1, &sum, 1, vDSP_Length(size))
            }
            return vDSP.divide(sum, Float(vectors.count))
        }
    }

    struct ItemVectors {
        var textChunks: [(position: Int, data: Data, isBody: Bool)] = []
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
        let hasFiles: Bool

        var isLink: Bool { kind == .link }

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
    static let learningStrength: Float = 0.15
    static let removalBar: Float = 0.05
    static let autoExampleWeight: Float = 0.5
    static let nearestExamples = 3
    static let rejectionSimilarity: Float = 0.85
    static let rejectionMargin: Float = 0.03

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
    ) throws -> (items: [Item.ID], textStats: Distribution, pictureStats: Distribution, centre: Centre, embeddedCount: Int) {
        guard let unitQuery = Vectors.normalised(query) else {
            return ([], .empty, .empty, .none, 0)
        }
        let byItem = try loadVectors(db, model: embedder.model)
        let embeddedCount = byItem.count
        guard !byItem.isEmpty else {
            return ([], .empty, .empty, .none, 0)
        }
        let existingLinks = Dictionary(uniqueKeysWithValues: try Tags.links(db, tagged: tagID).map { ($0.item, $0.kind) })
        let metas = try loadMetadata(db, ids: Array(byItem.keys))
        let tagWords = words(in: queryText(for: name))
        let bodyHits = try ftsMatches(db, words: tagWords)

        var scratch = [Float](repeating: 0, count: unitQuery.count)
        var textScores: [Item.ID: Float] = [:]
        var bodyScores: [Item.ID: Float] = [:]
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
            if let bodyScore = scored.body {
                bodyScores[id] = bodyScore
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
        let linkBodyFloor = textStats.threshold(
            floor: embedder.minimumScore, spread: embedder.autoTagSpread, minimumGap: Self.textMinimumGap
        )
        let pictureFloor = pictureStats.threshold(
            floor: embedder.autoTagPictureScore, spread: embedder.autoTagSpread, minimumGap: Self.pictureMinimumGap
        )

        let centre = Centre(of: byItem.values)
        let examples = Examples(links: existingLinks, vectors: byItem, centre: centre)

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
                linkBodyScore: meta.isLink ? bodyScores[id] : nil,
                pictureScore: pictureScores[id],
                hasEligibleText: hasEligibleText,
                isLink: meta.isLink,
                textRep: hasEligibleText ? vectors.textRepresentation() : nil,
                pictureRep: pictureScores[id] != nil ? vectors.pictureRepresentation() : nil,
                lexical: lexical,
                textFloor: textFloor,
                linkBodyFloor: linkBodyFloor,
                pictureFloor: pictureFloor,
                examples: examples
            ) {
                matched.append((id, margin))
            }
        }

        matched.sort { $0.margin != $1.margin ? $0.margin > $1.margin : $0.id.rawValue < $1.id.rawValue }
        return (matched.map(\.id), textStats, pictureStats, centre, embeddedCount)
    }

    static func backgroundStats(
        _ db: Database, queries: [String: [Float]], model: String
    ) throws -> (stats: [String: (textStats: Distribution, pictureStats: Distribution)], centre: Centre, embeddedCount: Int) {
        let unitQueries = queries.compactMapValues(Vectors.normalised)
        guard !unitQueries.isEmpty else {
            return ([:], .none, 0)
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
        return (result, Centre(of: byItem.values), byItem.count)
    }

    static func tagsForNewItem(
        _ db: Database, item: Item.ID, profiles: [TagProfile], embedder: TextEmbedder
    ) throws -> (eligible: Bool, tags: [String]) {
        guard let meta = try loadMetadata(db, ids: [item])[item] else {
            return (false, [])
        }
        guard !meta.isLink || meta.hasFiles else {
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
        var exampleIDs: Set<Item.ID> = []
        for profile in candidates {
            let links = Dictionary(uniqueKeysWithValues: try Tags.links(db, tagged: profile.id).map { ($0.item, $0.kind) })
            linksByTag[profile.id] = links
            exampleIDs.formUnion(links.keys)
        }
        let exampleVectors = try loadVectors(db, model: embedder.model, items: exampleIDs)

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
            let linkBodyFloor = profile.textStats.threshold(
                floor: embedder.minimumScore, spread: embedder.autoTagSpread, minimumGap: Self.textMinimumGap
            )
            let pictureFloor = profile.pictureStats.threshold(
                floor: embedder.autoTagPictureScore, spread: embedder.autoTagSpread, minimumGap: Self.pictureMinimumGap
            )
            let examples = Examples(links: linksByTag[profile.id] ?? [:], vectors: exampleVectors, centre: profile.centre)

            if let margin = bestMargin(
                textScore: scored.text,
                linkBodyScore: meta.isLink ? scored.body : nil,
                pictureScore: hasPicture ? scored.picture : nil,
                hasEligibleText: hasEligibleText,
                isLink: meta.isLink,
                textRep: textRep,
                pictureRep: pictureRep,
                lexical: lexical,
                textFloor: textFloor,
                linkBodyFloor: linkBodyFloor,
                pictureFloor: pictureFloor,
                examples: examples
            ) {
                scoredTags.append((profile.id, margin))
            }
        }

        scoredTags.sort { $0.margin != $1.margin ? $0.margin > $1.margin : $0.id < $1.id }
        return (true, Array(scoredTags.prefix(Self.maxTagsPerNewItem).map(\.id)))
    }

    private static func bestMargin(
        textScore: Float?,
        linkBodyScore: Float?,
        pictureScore: Float?,
        hasEligibleText: Bool,
        isLink: Bool,
        textRep: [Float]?,
        pictureRep: [Float]?,
        lexical: Float,
        textFloor: Float,
        linkBodyFloor: Float,
        pictureFloor: Float,
        examples: Examples
    ) -> Float? {
        var best: Float?
        func consider(_ score: Float, floor: Float) {
            let margin = score + lexical - examples.bar - floor
            if margin >= 0 {
                best = max(best ?? 0, margin)
            }
        }
        if hasEligibleText, let learned = examples.text.adjustment(for: textRep) {
            if let textScore {
                consider(textScore + learned, floor: textFloor)
            }
            if let linkBodyScore {
                consider(linkBodyScore + learned, floor: linkBodyFloor)
            }
        }
        if let pictureScore, let learned = examples.picture.adjustment(for: pictureRep) {
            consider(pictureScore + learned, floor: hasEligibleText && !isLink ? max(pictureFloor, textFloor) : pictureFloor)
        }
        return best
    }

    static func embeddedItemCount(_ db: Database, model: String) throws -> Int {
        let statement = try db.cachedStatement(sql: "SELECT count(DISTINCT item_id) FROM vectors WHERE model = ?")
        return try Int.fetchOne(statement, arguments: [model]) ?? 0
    }

    private struct Example {
        let vector: [Float]
        let direction: [Float]?
        let kind: TagLinkKind

        var weight: Float { kind == .auto ? AutoTagger.autoExampleWeight : 1 }
    }

    private struct ExampleSet {
        let centre: [Float]?
        private var members: [Example] = []
        private var removed: [Example] = []

        init(centre: [Float]?) {
            self.centre = centre
        }

        mutating func add(_ vector: [Float]?, kind: TagLinkKind) {
            guard let vector else { return }
            let example = Example(vector: vector, direction: direction(of: vector), kind: kind)
            if kind == .rejected {
                removed.append(example)
            } else {
                members.append(example)
            }
        }

        func adjustment(for vector: [Float]?) -> Float? {
            guard let vector else { return 0 }
            if let closest = removed.map({ Vectors.dot(vector, $0.vector) }).max(), closest >= AutoTagger.rejectionSimilarity {
                let member = members.filter { $0.kind == .manual }.map { Vectors.dot(vector, $0.vector) }.max()
                if closest > (member ?? -.infinity) + AutoTagger.rejectionMargin {
                    return nil
                }
            }
            guard let direction = direction(of: vector) else { return 0 }
            let toward = Self.closeness(of: direction, to: members)
            let away = max(0, Self.closeness(of: direction, to: removed))
            return AutoTagger.learningStrength * (toward - away)
        }

        private func direction(of vector: [Float]) -> [Float]? {
            guard let centre, centre.count == vector.count else { return nil }
            return Vectors.normalised(vDSP.subtract(vector, centre))
        }

        private static func closeness(of direction: [Float], to examples: [Example]) -> Float {
            let nearest = examples
                .compactMap { $0.direction.map { Vectors.dot(direction, $0) } }
                .sorted(by: >).prefix(AutoTagger.nearestExamples)
            guard !nearest.isEmpty else { return 0 }
            let evidence = examples.reduce(0) { $0 + $1.weight }
            return nearest.reduce(0, +) / Float(nearest.count) * evidence / (evidence + 2)
        }
    }

    private struct Examples {
        private(set) var text: ExampleSet
        private(set) var picture: ExampleSet
        let bar: Float

        init(links: [Item.ID: TagLinkKind], vectors: [Item.ID: ItemVectors], centre: Centre) {
            text = ExampleSet(centre: centre.text)
            picture = ExampleSet(centre: centre.picture)
            for (id, kind) in links {
                guard let item = vectors[id] else { continue }
                text.add(item.textRepresentation(), kind: kind)
                picture.add(item.pictureRepresentation(), kind: kind)
            }
            let removed = links.values.filter { $0 == .rejected }.count
            let excess = max(0, 2 * removed - links.count)
            bar = AutoTagger.removalBar * Float(removed + excess) / Float(links.count + 3)
        }
    }

    private static func score(
        vectors: ItemVectors, query: [Float], scratch: inout [Float]
    ) -> (text: Float?, body: Float?, backgroundText: Float?, picture: Float?) {
        var textResult: Float?
        var bodyResult: Float?
        var backgroundTextResult: Float?
        if !vectors.textChunks.isEmpty {
            var chunkScores: [Float] = []
            var bodyScores: [Float] = []
            chunkScores.reserveCapacity(vectors.textChunks.count)
            for chunk in vectors.textChunks {
                if let s = Vectors.dot(chunk.data, query, scratch: &scratch) {
                    chunkScores.append(s)
                    if chunk.isBody {
                        bodyScores.append(s)
                    }
                }
            }
            bodyResult = overall(bodyScores)
            if let overall = overall(chunkScores) {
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
        return (textResult, bodyResult, backgroundTextResult, pictureResult)
    }

    private static func overall(_ scores: [Float]) -> Float? {
        guard let first = scores.first else { return nil }
        guard scores.count > 1 else { return first }
        return 0.4 * first + 0.6 * scores.reduce(0, +) / Float(scores.count)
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
            vectors.textChunks.append((position, data, fileID != nil))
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
                        WHERE files.item_id = items.id), 0) AS file_len,
                    EXISTS (SELECT 1 FROM files WHERE files.item_id = items.id) AS has_files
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
                    fileTextLength: row["file_len"],
                    hasFiles: row["has_files"]
                )
            }
        }
        return metas
    }
}
