#if os(macOS)
import AppKit
import CoreText
import RiverDesign

@MainActor
struct CardColors {
    let card: CGColor
    let cardClear: CGColor
    let line: CGColor
    let chip: CGColor
    let dim: CGColor
    let rim: CGColor
    let ink: CGColor
    let inkNS: NSColor
    let grayNS: NSColor
    let bodyNS: NSColor

    private static let light = make(isDark: false)
    private static let dark = make(isDark: true)

    static func forMode(isDark: Bool) -> CardColors {
        isDark ? dark : light
    }

    private static func make(isDark: Bool) -> CardColors {
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!
        var result: CardColors?
        appearance.performAsCurrentDrawingAppearance {
            let cardNS = Palette.cardColor.usingColorSpace(.sRGB) ?? Palette.cardColor
            result = CardColors(
                card: cardNS.cgColor,
                cardClear: cardNS.withAlphaComponent(0).cgColor,
                line: Palette.lineColor.cgColor,
                chip: Palette.chipColor.cgColor,
                dim: Palette.dimColor.cgColor,
                rim: Palette.rimColor.cgColor,
                ink: Palette.inkColor.cgColor,
                inkNS: Palette.inkColor.usingColorSpace(.sRGB) ?? Palette.inkColor,
                grayNS: Palette.grayColor.usingColorSpace(.sRGB) ?? Palette.grayColor,
                bodyNS: Palette.bodyColor.usingColorSpace(.sRGB) ?? Palette.bodyColor
            )
        }
        return result!
    }
}

@MainActor
enum CardTextLayoutCache {
    struct Key: Hashable {
        let id: GridCard.ID
        let title: String
        let excerpt: String
        let query: String
        let hasPreview: Bool
        let isTall: Bool
        let showsCaption: Bool
        let textWidth: Int
        let contentHeight: Int
        let isDark: Bool
        let inset: Int
    }

    struct Entry {
        let lines: [CardTextLayer.DrawnLine]
        let textY: CGFloat
        let textHeight: CGFloat
        let imageHeight: CGFloat
    }

    private static let limit = 200
    private static var cache: [Key: Entry] = [:]

    static func get(_ key: Key) -> Entry? {
        cache[key]
    }

    static func set(_ item: Entry, for key: Key) {
        if cache.count >= limit {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = item
    }

    static func trim() {
        if cache.count > 48 {
            cache.removeAll(keepingCapacity: false)
        }
    }
}

@MainActor
enum TagLineCache {
    struct Item {
        let line: CTLine
        let width: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
    }

    private struct Key: Hashable {
        let tag: String
        let isChip: Bool
        let isDark: Bool
    }

    private static let font = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static var cache: [Key: Item] = [:]

    static func trim() {
        if cache.count > 128 {
            cache.removeAll(keepingCapacity: false)
        }
    }

    static func item(tag: String, isChip: Bool, isDark: Bool) -> Item {
        let key = Key(tag: tag, isChip: isChip, isDark: isDark)
        if let existing = cache[key] {
            return existing
        }
        if cache.count > 512 {
            cache.removeAll(keepingCapacity: true)
        }
        let colors = CardColors.forMode(isDark: isDark)
        let attr = NSAttributedString(
            string: isChip ? "#\(tag)" : tag,
            attributes: [.font: font, .foregroundColor: isChip ? colors.bodyNS : colors.grayNS]
        )
        let line = CTLineCreateWithAttributedString(attr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let made = Item(line: line, width: width, ascent: ascent, descent: descent)
        cache[key] = made
        return made
    }
}

@MainActor
enum BadgeImages {
    private struct PinKey: Hashable {
        let isDark: Bool
        let isPinned: Bool
        let isPointed: Bool
        let isHighlighted: Bool
        let scale: Int
    }

    private struct SelectionKey: Hashable {
        let isDark: Bool
        let scale: Int
    }

    private struct FormatKey: Hashable {
        let text: String
        let isDark: Bool
        let scale: Int
    }

    private static let formatFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
    private static var pins: [PinKey: CGImage] = [:]
    private static var formats: [FormatKey: (image: CGImage, size: CGSize)] = [:]
    private static var selections: [SelectionKey: CGImage] = [:]

    static func pin(isDark: Bool, isPinned: Bool, isPointed: Bool, isHighlighted: Bool, scale: CGFloat) -> CGImage? {
        let s = max(1, Int(scale.rounded()))
        let key = PinKey(isDark: isDark, isPinned: isPinned, isPointed: isPointed, isHighlighted: isHighlighted, scale: s)
        if let cached = pins[key] { return cached }
        let image = render(size: CGSize(width: 34, height: 34), scale: CGFloat(s), isDark: isDark) { context, bounds in
            let badge: CGFloat = 22
            let circle = NSRect(x: bounds.midX - badge / 2, y: bounds.midY - badge / 2, width: badge, height: badge)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: NSColor.black.withAlphaComponent(0.22).cgColor)
            Palette.badgeColor.setFill()
            NSBezierPath(ovalIn: circle).fill()
            context.restoreGState()

            Palette.rimColor.setStroke()
            NSBezierPath(ovalIn: circle.insetBy(dx: 0.5, dy: 0.5)).stroke()

            let ink = isPinned || isPointed || isHighlighted ? Palette.inkColor : Palette.grayColor
            let look = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [ink]))
            guard let glyph = NSImage(systemSymbolName: isPinned ? "pin.fill" : "pin", accessibilityDescription: nil)?
                .withSymbolConfiguration(look)
            else { return }
            context.saveGState()
            context.translateBy(x: circle.midX, y: circle.midY)
            context.rotate(by: -.pi / 4)
            glyph.draw(
                in: NSRect(x: -glyph.size.width / 2, y: -glyph.size.height / 2, width: glyph.size.width, height: glyph.size.height),
                from: .zero, operation: .sourceOver, fraction: isHighlighted ? 0.6 : 1, respectFlipped: false, hints: nil
            )
            context.restoreGState()
        }
        if let image { pins[key] = image }
        return image
    }

    static func format(_ text: String, isDark: Bool, scale: CGFloat) -> (image: CGImage, size: CGSize)? {
        let s = max(1, Int(scale.rounded()))
        let key = FormatKey(text: text, isDark: isDark, scale: s)
        if let cached = formats[key] { return cached }
        let textSize = (text as NSString).size(withAttributes: [.font: formatFont])
        let size = CGSize(width: ceil(textSize.width) + 12, height: 18)
        let image = render(size: size, scale: CGFloat(s), isDark: isDark) { _, bounds in
            Palette.badgeColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
            Palette.rimColor.setStroke()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5).stroke()
            (text as NSString).draw(
                at: NSPoint(x: (bounds.width - textSize.width) / 2, y: (bounds.height - textSize.height) / 2),
                withAttributes: [.font: formatFont, .foregroundColor: Palette.bodyColor]
            )
        }
        guard let image else { return nil }
        formats[key] = (image, size)
        return (image, size)
    }

    static func selection(isDark: Bool, scale: CGFloat) -> CGImage? {
        let s = max(1, Int(scale.rounded()))
        let key = SelectionKey(isDark: isDark, scale: s)
        if let cached = selections[key] { return cached }
        let image = render(size: CGSize(width: 34, height: 34), scale: CGFloat(s), isDark: isDark) { context, bounds in
            let badge: CGFloat = 22
            let circle = NSRect(x: bounds.midX - badge / 2, y: bounds.midY - badge / 2, width: badge, height: badge)
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: NSColor.black.withAlphaComponent(0.24).cgColor)
            Palette.inkColor.setFill()
            NSBezierPath(ovalIn: circle).fill()
            context.restoreGState()

            Palette.pageColor.setStroke()
            let border = NSBezierPath(ovalIn: circle.insetBy(dx: 0.75, dy: 0.75))
            border.lineWidth = 1.5
            border.stroke()

            let look = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [Palette.pageColor]))
            guard let glyph = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?
                .withSymbolConfiguration(look)
            else { return }
            glyph.draw(
                in: NSRect(
                    x: circle.midX - glyph.size.width / 2, y: circle.midY - glyph.size.height / 2,
                    width: glyph.size.width, height: glyph.size.height
                ),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil
            )
        }
        if let image { selections[key] = image }
        return image
    }

    private static func render(
        size: CGSize, scale: CGFloat, isDark: Bool, draw: (CGContext, NSRect) -> Void
    ) -> CGImage? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil, width: Int((size.width * scale).rounded()), height: Int((size.height * scale).rounded()), bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: bitmapInfo
        ) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!
        appearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            draw(ctx, NSRect(origin: .zero, size: size))
            NSGraphicsContext.restoreGraphicsState()
        }
        return ctx.makeImage()
    }
}
#endif
