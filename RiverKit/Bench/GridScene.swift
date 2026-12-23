import AppKit
import RiverGrid
import RiverImages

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

@MainActor
final class GridScene {
    nonisolated static let tags = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta"]
    private nonisolated static let words = [
        "river", "note", "design", "speech", "model", "budget", "garden", "مرحبا", "日本語", "quarterly", "review", "👩🏽‍💻", "a",
        "averylongwordthatdoesnotfitonasinglelineofacard",
    ]
    private static let wide = (0..<8).map { picture(shade: CGFloat($0) / 8, size: CGSize(width: 600, height: 400)) }
    private static let tall = (0..<8).map { picture(shade: CGFloat($0) / 8, size: CGSize(width: 450, height: 900)) }
    private static let icon = picture(shade: 0.9, size: CGSize(width: 28, height: 28))

    let window: NSWindow
    let controller: GridController
    let presentation: GridPresentation
    var content = GridContent()

    init(_ presentation: GridPresentation = .grid, size: NSSize = NSSize(width: 1100, height: 780), isDark: Bool = false) {
        self.presentation = presentation
        let wide = Self.wide
        let tall = Self.tall
        let icon = Self.icon
        let pictures = GridPictures(
            fetchImage: { name, maxSide in
                let index = name.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) % 8 }
                return maxSide == 900 ? tall[index] : wide[index]
            },
            cachedIcon: { _ in icon }, loadIcon: { _ in icon }
        )
        controller = GridController(presentation: presentation, pictures: pictures)
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: 80, y: 80), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window.contentView!.wantsLayer = true
        window.contentView!.addSubview(controller.view)
        controller.view.frame = window.contentView!.bounds
        controller.view.autoresizingMask = [.width, .height]
        window.orderFrontRegardless()
        show()
    }

    var scroll: NSScrollView { controller.view as! NSScrollView }

    var room: CGFloat {
        let document = scroll.documentView!.frame
        let visible = scroll.contentView.bounds
        return max(0, presentation.row == nil ? document.height - visible.height : document.width - visible.width)
    }

    func show() {
        controller.update(content)
        draw()
    }

    func draw() {
        window.contentView!.layoutSubtreeIfNeeded()
        CATransaction.flush()
    }

    func scroll(to offset: CGFloat) {
        let place = min(max(offset, 0), room)
        scroll.contentView.scroll(to: presentation.row == nil ? NSPoint(x: 0, y: place) : NSPoint(x: place, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        draw()
    }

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

    private static func picture(shade: CGFloat, size: CGSize) -> CGImage {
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
