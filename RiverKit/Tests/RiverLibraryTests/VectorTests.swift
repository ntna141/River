import Foundation
import Testing
@testable import RiverLibrary

func close(_ a: [Float], _ b: [Float], within tolerance: Float = 0.002) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < tolerance }
}

func cosine(_ a: [Float], _ b: [Float]) -> Float {
    let dot = zip(a, b).reduce(Float(0)) { $0 + $1.0 * $1.1 }
    let lengths = (a.reduce(Float(0)) { $0 + $1 * $1 } * b.reduce(Float(0)) { $0 + $1 * $1 }).squareRoot()
    return dot / lengths
}

@Suite struct VectorTests {
    @Test func nearestComesFirstWithItsScore() async throws {
        try await withLibrary { library, _ in
            let north = try await library.add("north")
            let east = try await library.add("east")
            let between = try await library.add("between")
            try await library.setVectors([[0, 1, 0]], model: "m", for: north)
            try await library.setVectors([[1, 0, 0]], model: "m", for: east)
            try await library.setVectors([[1, 1, 0]], model: "m", for: between)

            let matches = try await library.nearest(to: [0, 5, 0], model: "m")
            #expect(matches.map(\.item) == [north, between, east])
            #expect(matches.map(\.position) == [0, 0, 0])
            #expect(close(matches.map(\.score), [1, 0.7071, 0]))
            #expect(try await library.nearest(to: [3, 0, 0], model: "m", limit: 1).map(\.item) == [east])
            #expect(try await library.nearest(to: [3, 0, 0], model: "m", limit: 0).isEmpty)
        }
    }

    @Test func vectorsAreStoredAtUnitLength() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add()
            try await library.setVectors([[3, 4, 0], [0, 0, -2]], model: "m", for: id)
            let stored = try await library.vectors(for: id, model: "m")
            #expect(stored.count == 2)
            #expect(close(stored[0], [0.6, 0.8, 0]))
            #expect(close(stored[1], [0, 0, -1]))
        }
    }

    @Test func anItemIsMatchedOnceByItsNearestVector() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add()
            let other = try await library.add()
            try await library.setVectors([[1, 0], [0, 1], [-1, 0]], model: "m", for: id)
            try await library.setVectors([[1, 1]], model: "m", for: other)

            let matches = try await library.nearest(to: [0, 1], model: "m")
            #expect(matches.map(\.item) == [id, other])
            #expect(matches.map(\.position) == [1, 0])
        }
    }

    @Test func anItemWithManyVectorsLeavesRoomForTheOthers() async throws {
        try await withLibrary { library, _ in
            let long = try await library.add()
            let short = try await library.add()
            try await library.setVectors((0..<200).map { [1, Float($0) / 1000] }, model: "m", for: long)
            try await library.setVectors([[1, 1]], model: "m", for: short)

            #expect(try await library.nearest(to: [1, 0], model: "m", limit: 2).map(\.item) == [long, short])
        }
    }

    @Test func settingVectorsReplacesTheItemsOldOnes() async throws {
        try await withLibrary { library, directory in
            let id = try await library.add()
            let other = try await library.add()
            try await library.setVectors([[1, 0], [0, 1]], model: "m", for: id)
            try await library.setVectors([[0, 1]], model: "m", for: other)
            try await library.setVectors([[-1, 0]], model: "m", for: id)

            #expect(try await library.vectors(for: id, model: "m").count == 1)
            #expect(try await library.nearest(to: [1, 0], model: "m").map(\.item) == [other, id])
            #expect(try rows(directory, in: "vectors") == 2)

            try await library.setVectors([], model: "m", for: id)
            #expect(try await library.nearest(to: [1, 0], model: "m").map(\.item) == [other])
        }
    }

    @Test func onlyVectorsFromTheSameModelAndSizeAreCompared() async throws {
        try await withLibrary { library, _ in
            let current = try await library.add()
            let older = try await library.add()
            let wider = try await library.add()
            try await library.setVectors([[1, 0]], model: "new", for: current)
            try await library.setVectors([[1, 0]], model: "old", for: older)
            try await library.setVectors([[1, 0, 0]], model: "new", for: wider)

            #expect(try await library.nearest(to: [1, 0], model: "new").map(\.item) == [current])
            #expect(try await library.nearest(to: [1, 0], model: "old").map(\.item) == [older])
            #expect(try await library.nearest(to: [1, 0, 0], model: "new").map(\.item) == [wider])
            #expect(try await library.nearest(to: [1, 0], model: "missing").isEmpty)
            #expect(try await library.vectors(for: older, model: "new").isEmpty)
        }
    }

    @Test func nearestCanBeNarrowedToATag() async throws {
        try await withLibrary { library, _ in
            let trip = try await library.add(tags: ["Travel"])
            let home = try await library.add(tags: ["home"])
            try await library.setVectors([[1, 0]], model: "m", for: trip)
            try await library.setVectors([[1, 0.1]], model: "m", for: home)

            #expect(try await library.nearest(to: [1, 0.1], model: "m").map(\.item) == [home, trip])
            #expect(try await library.nearest(to: [1, 0.1], model: "m", tagged: " TRAVEL").map(\.item) == [trip])
            #expect(try await library.nearest(to: [1, 0.1], model: "m", tagged: "nothing").isEmpty)
        }
    }

    @Test func vectorsThatCannotBeComparedAreRefused() async throws {
        try await withLibrary { library, _ in
            let id = try await library.add()
            try await library.setVectors([[1, 0]], model: "m", for: id)
            for bad: [Float] in [[0, 0], [], [.nan, 1], [.infinity, 1]] {
                await #expect(throws: Oops.self) {
                    try await library.setVectors([[0, 1], bad], model: "m", for: id)
                }
            }
            #expect(close(try await library.vectors(for: id, model: "m")[0], [1, 0]))
            #expect(try await library.nearest(to: [0, 0], model: "m").isEmpty)

            let missing = Item.ID()
            await #expect(throws: LibraryError.unknownItem(missing)) {
                try await library.setVectors([[1, 0]], model: "m", for: missing)
            }
        }
    }

    @Test func equalScoresComeBackInTheOrderStored() async throws {
        try await withLibrary { library, _ in
            var ids: [Item.ID] = []
            for _ in 0..<5 {
                let id = try await library.add()
                try await library.setVectors([[1, 2, 3]], model: "m", for: id)
                ids.append(id)
            }
            #expect(try await library.nearest(to: [1, 2, 3], model: "m").map(\.item) == ids)
            #expect(try await library.nearest(to: [1, 2, 3], model: "m", limit: 2).map(\.item) == Array(ids.prefix(2)))
        }
    }

    @Test(arguments: 0..<5)
    func resultsMatchComparingEveryStoredVector(seed: UInt64) async throws {
        try await withLibrary { library, _ in
            var generator = SeededGenerator(seed: seed)
            var ids: [Item.ID] = []
            for _ in 0..<400 {
                let id = try await library.add()
                let count = Int.random(in: 1...3, using: &generator)
                let vectors = (0..<count).map { _ in (0..<24).map { _ in Float.random(in: -1...1, using: &generator) } }
                try await library.setVectors(vectors, model: "m", for: id)
                ids.append(id)
            }
            for id in ids where Int.random(in: 0..<4, using: &generator) == 0 {
                if Bool.random(using: &generator) {
                    try await library.delete(id)
                } else {
                    try await library.setVectors(
                        [(0..<24).map { _ in Float.random(in: -1...1, using: &generator) }], model: "m", for: id
                    )
                }
            }

            var expected: [(item: Item.ID, position: Int, score: Float)] = []
            let query = (0..<24).map { _ in Float.random(in: -1...1, using: &generator) }
            for item in try await library.items(limit: 1000) {
                let scored = try await library.vectors(for: item.id, model: "m").enumerated().map { ($0.offset, cosine($0.element, query)) }
                if let best = scored.max(by: { $0.1 < $1.1 }) {
                    expected.append((item.id, best.0, best.1))
                }
            }
            expected.sort { $0.score > $1.score }

            for limit in [1, 10, 300, 5000] {
                let matches = try await library.nearest(to: query, model: "m", limit: limit)
                #expect(matches.count == min(limit, expected.count))
                #expect(close(matches.map(\.score), expected.prefix(limit).map(\.score), within: 0.0005))
                #expect(matches.map(\.score) == matches.map(\.score).sorted(by: >))
                for match in matches {
                    let same = expected.first { $0.item == match.item && $0.position == match.position }
                    #expect(abs((same?.score ?? -9) - match.score) < 0.0005)
                }
            }
        }
    }
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 0xD1B5_4A32_D192_ED03
    }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
