#if os(macOS)
import CoreGraphics
import RiverImages

@MainActor
enum ImageBench {
    private actor Fetches {
        private(set) var count = 0

        func add() {
            count += 1
        }
    }

    static func run() async throws -> [String: Double] {
        guard let context = CGContext(
            data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 1600,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ), let picture = context.makeImage() else { throw Wrong(reason: "no picture") }

        let fetches = try await scroll(picture)
        return [
            "scroll fetches": Double(fetches),
            "cached lookup ns": try await lookup(picture),
            "uncached load us": try await loading(picture),
        ]
    }

    private static func scroll(_ picture: CGImage) async throws -> Int {
        ImageCache.clear()
        let fetches = Fetches()
        let fetch: @Sendable () async -> CGImage? = {
            await fetches.add()
            return picture
        }
        let count = 600
        let shown = 12
        var state: UInt64 = 42
        var top = 0
        for _ in 0..<60 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let distance = 6 + Int((state >> 33) % 60)
            let step = (state >> 60) < 11 ? 3 : -3
            for _ in 0..<(distance / 3) {
                top = min(max(top + step, 0), count - shown)
                for index in top..<top + shown where ImageCache.image(for: "card-\(index)", maxSide: 400) == nil {
                    guard await ImageCache.load("card-\(index)", maxSide: 400, fetch: fetch) != nil else {
                        throw Wrong(reason: "a visible image did not load")
                    }
                }
                let ahead = step > 0 ? top + shown..<min(top + shown * 2, count) : max(top - shown, 0)..<top
                for index in ahead where !ImageCache.hasImage(for: "card-\(index)", maxSide: 400) {
                    await ImageCache.prefetch("card-\(index)", maxSide: 400, fetch: fetch)
                }
            }
        }
        return await fetches.count
    }

    private static func lookup(_ picture: CGImage) async throws -> Double {
        ImageCache.clear()
        let keys = (0..<60).map { "card-\($0)" }
        for key in keys {
            _ = await ImageCache.load(key, maxSide: 400) { picture }
        }
        let rounds = 2000
        var samples: [Double] = []
        for _ in 0..<9 {
            var found = 0
            let took = ContinuousClock().measure {
                for _ in 0..<rounds {
                    for key in keys where ImageCache.image(for: key, maxSide: 400) != nil {
                        found += 1
                    }
                }
            }
            guard found == rounds * keys.count else { throw Wrong(reason: "a cached image was missing") }
            samples.append(took.microseconds * 1000 / Double(found))
        }
        return median(samples)
    }

    private static func loading(_ picture: CGImage) async throws -> Double {
        ImageCache.clear()
        var samples: [Double] = []
        for round in 0..<9 {
            let started = ContinuousClock.now
            for index in 0..<1000 {
                guard await ImageCache.load("load-\(round)-\(index)", maxSide: 400, fetch: { picture }) != nil else {
                    throw Wrong(reason: "an image did not load")
                }
            }
            samples.append((ContinuousClock.now - started).microseconds / 1000)
        }
        return median(samples)
    }
}
#endif
