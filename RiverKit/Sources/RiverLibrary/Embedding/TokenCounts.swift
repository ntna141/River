import Foundation

actor TokenCounts {
    static let limit = 20_000
    static let longest = 16_384

    private let count: @Sendable (String) async throws -> Int
    private var known: [String: Int] = [:]

    init(_ count: @escaping @Sendable (String) async throws -> Int) {
        self.count = count
    }

    func tokens(in text: String) async throws -> Int {
        if let tokens = known[text] {
            return tokens
        }
        let tokens = try await count(text)
        if text.utf8.count <= Self.longest {
            if known.count >= Self.limit {
                known.removeAll(keepingCapacity: true)
            }
            known[text] = tokens
        }
        return tokens
    }
}
