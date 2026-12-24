import CoreGraphics
import Testing
@testable import RiverImages

func image(width: Int = 1, height: Int = 1) throws -> CGImage {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ))
    return try #require(context.makeImage())
}

@MainActor @Suite struct ImageLRUTests {
    @Test(arguments: [1, 2, 3, 4] as [UInt64]) func behavesLikeASimpleListUnderRandomUse(seed: UInt64) throws {
        var state = seed
        func random(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        let limit = 100
        let cache = ImageLRU<Int>(limit: limit)
        let picture = try image()
        var expected: [(key: Int, cost: Int)] = []

        for _ in 0..<4000 {
            let key = random(30)
            switch random(20) {
            case 0..<9:
                let cost = 1 + random(25)
                cache.set(picture, forKey: key, cost: cost)
                expected.removeAll { $0.key == key }
                expected.insert((key, cost), at: 0)
                while expected.reduce(0, { $0 + $1.cost }) > limit {
                    expected.removeLast()
                }
            case 9..<18:
                let found = cache.get(key) != nil
                #expect(found == expected.contains { $0.key == key })
                if let place = expected.firstIndex(where: { $0.key == key }) {
                    expected.insert(expected.remove(at: place), at: 0)
                }
            case 18:
                cache.trim(to: 40)
                while expected.reduce(0, { $0 + $1.cost }) > 40 {
                    expected.removeLast()
                }
            default:
                if random(10) == 0 {
                    cache.removeAll()
                    expected.removeAll()
                }
            }
            #expect(cache.totalCost == expected.reduce(0) { $0 + $1.cost })
            #expect((0..<30).allSatisfy { key in (cache.peek(key) != nil) == expected.contains { $0.key == key } })
        }
    }
}
