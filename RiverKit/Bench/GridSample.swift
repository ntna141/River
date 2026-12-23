import CoreGraphics
import RiverGrid

struct GridDice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

enum GridSample {
    static let tags = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta"]
    private static let words = [
        "river", "note", "design", "speech", "model", "budget", "garden", "مرحبا", "日本語", "quarterly", "review", "👩🏽‍💻", "a",
        "averylongwordthatdoesnotfitonasinglelineofacard",
    ]

    static func cards(_ range: Range<Int>, prefix: String = "card", pins: Int = 0) -> [GridCard] {
        range.map { index in
            var dice = GridDice(state: UInt64(index) &* 7919 &+ 17)
            func text(_ count: Int) -> String {
                (0..<count).map { _ in words.randomElement(using: &dice)! }.joined(separator: " ")
            }
            let shape = Int.random(in: 0..<10, using: &dice)
            let topics = Array(tags.prefix(Int.random(in: 0...tags.count, using: &dice)))
            let origin = Bool.random(using: &dice) ? "Safari" : nil
            return GridCard(
                id: "\(prefix)-\(index)", title: text(Int.random(in: 1...9, using: &dice)), excerpt: text(Int.random(in: 0...60, using: &dice)),
                image: shape < 4 ? "\(prefix)-picture-\(index)" : nil, isTall: shape == 0, tags: (origin.map { [$0] } ?? []) + topics,
                topics: topics, appID: origin == nil ? nil : "app", hasLink: shape > 7, isSnippet: Bool.random(using: &dice), isPinned: index < pins
            )
        }
    }

    static func picture(shade: CGFloat, size: CGSize) -> CGImage {
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(srgbRed: shade, green: 0.4, blue: 1 - shade, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: size.width * 0.1, y: size.height * 0.8, width: size.width * 0.3, height: size.height * 0.1))
        return context.makeImage()!
    }
}
