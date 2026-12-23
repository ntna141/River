public enum TagNames {
    public static func draft(_ raw: String) -> String {
        raw.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "-")
    }

    public static func ordered(_ tags: [String], picked: String?, keepingLeading: Bool = false) -> [String] {
        let start = keepingLeading ? 1 : 0
        guard let picked, let index = tags.firstIndex(of: picked), index > start else { return tags }
        var ordered = tags
        ordered.remove(at: index)
        ordered.insert(picked, at: start)
        return ordered
    }

    public static func matching(_ tags: [String], for raw: String) -> [String] {
        let term = draft(raw)
        guard !term.isEmpty else { return tags }
        let queryWords = term.split(separator: "-").map(String.init)
        var scored: [(tag: String, rank: Int, index: Int)] = []
        scored.reserveCapacity(tags.count)
        for (index, tag) in tags.enumerated() {
            if let rank = matchRank(tag: tag, term: term, queryWords: queryWords) {
                scored.append((tag, rank, index))
            }
        }
        scored.sort {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            return $0.index < $1.index
        }
        return scored.map(\.tag)
    }

    private static func matchRank(tag: String, term: String, queryWords: [String]) -> Int? {
        if tag == term { return 0 }
        if tag.hasPrefix(term) { return 1 }
        let tagWords = tag.split(separator: "-").map(String.init)
        if tagWords.contains(where: { $0.hasPrefix(term) }) { return 2 }
        if tag.contains(term) { return 3 }
        if queryWords.count > 1, queryWords.allSatisfy({ word in
            tagWords.contains { $0.contains(word) }
        }) {
            return 4
        }
        let meaningful = queryWords.filter { $0.count >= 2 }
        if !meaningful.isEmpty, meaningful.contains(where: { word in
            tagWords.contains { $0.hasPrefix(word) }
        }) {
            return 5
        }
        if term.count >= 4 {
            let limit = term.count >= 7 ? 2 : 1
            if tag.count >= 4, editDistance(term, tag, limit: limit) <= limit { return 6 }
            if tagWords.contains(where: { $0.count >= 4 && abs($0.count - term.count) <= limit && editDistance(term, $0, limit: limit) <= limit }) {
                return 6
            }
        }
        return nil
    }

    private static func editDistance(_ a: String, _ b: String, limit: Int) -> Int {
        let lhs = Array(a)
        let rhs = Array(b)
        let m = lhs.count
        let n = rhs.count
        if abs(m - n) > limit { return limit + 1 }
        if m == 0 { return n }
        if n == 0 { return m }
        var matrix = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        for i in 0...m { matrix[i][0] = i }
        for j in 0...n { matrix[0][j] = j }
        for i in 1...m {
            var rowMin = Int.max
            for j in 1...n {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                var value = min(
                    matrix[i - 1][j] + 1,
                    matrix[i][j - 1] + 1,
                    matrix[i - 1][j - 1] + cost
                )
                if i > 1, j > 1, lhs[i - 1] == rhs[j - 2], lhs[i - 2] == rhs[j - 1] {
                    value = min(value, matrix[i - 2][j - 2] + 1)
                }
                matrix[i][j] = value
                if value < rowMin { rowMin = value }
            }
            if rowMin > limit { return limit + 1 }
        }
        return matrix[m][n]
    }
}
