import CoreGraphics
import Foundation
import RiverDesign
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
enum CardBadges {
    enum Pin: Hashable {
        case hidden, shown, pointed, pressed
    }

    enum Art: Hashable {
        case pin(Pin, isPinned: Bool)
        case selection
        case format(String)
    }

    struct Key: Hashable {
        let art: Art
        let isDark: Bool
        let scale: Int
    }

    struct Badge {
        let image: CGImage?
        let size: CGSize
    }

    static let side: CGFloat = 34
    static let circle: CGFloat = 22
    static let center: CGFloat = 5
    private static let glyph: CGFloat = 10.5
    private static let ring: CGFloat = 1.5

    static var cache = CardCache<Key, Badge>(limit: 256, idleLimit: 256)
    private static let formatFont = PlatformFont.systemFont(ofSize: 10, weight: .semibold)

    static func badge(_ art: Art, isDark: Bool, scale: CGFloat) -> Badge {
        let scale = max(1, Int(scale.rounded()))
        return cache.value(for: Key(art: art, isDark: isDark, scale: scale)) {
            let round = CGSize(width: side, height: side)
            switch art {
            case .pin(let pin, let isPinned):
                return render(round, scale: scale) { context, bounds in
                    let circle = bounds.insetBy(dx: (side - circle) / 2, dy: (side - circle) / 2)
                    fill(circle, Palette.badgeColor.resolved(isDark: isDark), shadow: 0.22, in: context)
                    context.setStrokeColor(Palette.rimColor.resolved(isDark: isDark).cgColor)
                    context.strokeEllipse(in: circle.insetBy(dx: 0.5, dy: 0.5))
                    let colors = CardColors.forMode(isDark: isDark)
                    context.translateBy(x: circle.midX, y: circle.midY)
                    context.rotate(by: .pi / 4)
                    draw(
                        isPinned ? "pin.fill" : "pin", size: glyph, weight: .semibold,
                        color: isPinned || pin == .pointed || pin == .pressed ? colors.ink : colors.gray, opacity: pin == .pressed ? 0.6 : 1
                    )
                }
            case .selection:
                return render(round, scale: scale) { context, bounds in
                    let circle = bounds.insetBy(dx: (side - circle) / 2, dy: (side - circle) / 2)
                    let page = Palette.pageColor.resolved(isDark: isDark)
                    fill(circle, CardColors.forMode(isDark: isDark).ink, shadow: 0.24, in: context)
                    context.setStrokeColor(page.cgColor)
                    context.setLineWidth(ring)
                    context.strokeEllipse(in: circle.insetBy(dx: ring / 2, dy: ring / 2))
                    context.translateBy(x: circle.midX, y: circle.midY)
                    draw("checkmark", size: glyph, weight: .bold, color: page, opacity: 1)
                }
            case .format(let name):
                let text = name as NSString
                let room = text.size(withAttributes: [.font: formatFont])
                return render(CGSize(width: ceil(room.width) + 12, height: 18), scale: scale) { context, bounds in
                    context.setFillColor(Palette.badgeColor.resolved(isDark: isDark).cgColor)
                    context.addPath(CGPath(roundedRect: bounds, cornerWidth: 5, cornerHeight: 5, transform: nil))
                    context.fillPath()
                    context.setStrokeColor(Palette.rimColor.resolved(isDark: isDark).cgColor)
                    context.addPath(CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 4.5, cornerHeight: 4.5, transform: nil))
                    context.strokePath()
                    text.draw(
                        at: CGPoint(x: (bounds.width - room.width) / 2, y: (bounds.height - room.height) / 2),
                        withAttributes: [.font: formatFont, .foregroundColor: CardColors.forMode(isDark: isDark).body]
                    )
                }
            }
        }
    }

    private static func fill(_ circle: CGRect, _ color: PlatformColor, shadow: CGFloat, in context: CGContext) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: shadow))
        context.setFillColor(color.cgColor)
        context.fillEllipse(in: circle)
        context.restoreGState()
    }

    private static func draw(_ symbol: String, size: CGFloat, weight: PlatformFont.Weight, color: PlatformColor, opacity: CGFloat) {
        #if os(macOS)
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
        let place = CGRect(x: -glyph.size.width / 2, y: -glyph.size.height / 2, width: glyph.size.width, height: glyph.size.height)
        glyph.draw(in: place, from: .zero, operation: .sourceOver, fraction: opacity, respectFlipped: true, hints: nil)
        #else
        let look = UIImage.SymbolConfiguration(font: .systemFont(ofSize: size, weight: weight))
        guard let glyph = UIImage(systemName: symbol, withConfiguration: look)?.withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        let place = CGRect(x: -glyph.size.width / 2, y: -glyph.size.height / 2, width: glyph.size.width, height: glyph.size.height)
        glyph.draw(in: place, blendMode: .normal, alpha: opacity)
        #endif
    }

    private static func render(_ size: CGSize, scale: Int, draw: (CGContext, CGRect) -> Void) -> Badge {
        let scale = CGFloat(scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()), bitsPerComponent: 8,
            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return Badge(image: nil, size: size) }
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        #if os(macOS)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(context, CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        #else
        UIGraphicsPushContext(context)
        draw(context, CGRect(origin: .zero, size: size))
        UIGraphicsPopContext()
        #endif
        return Badge(image: context.makeImage(), size: size)
    }
}
