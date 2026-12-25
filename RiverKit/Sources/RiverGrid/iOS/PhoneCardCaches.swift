#if os(iOS)
import CoreText
import RiverDesign
import UIKit

@MainActor
struct CardColors {
    let card: CGColor
    let cardClear: CGColor
    let line: CGColor
    let chip: CGColor
    let dim: CGColor
    let ink: CGColor
    let inkUI: UIColor
    let grayUI: UIColor
    let bodyUI: UIColor

    private static let light = make(isDark: false)
    private static let dark = make(isDark: true)

    static func forMode(isDark: Bool) -> CardColors {
        isDark ? dark : light
    }

    private static func make(isDark: Bool) -> CardColors {
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let cardUI = Palette.cardColor.resolvedColor(with: traits)
        let inkUI = Palette.inkColor.resolvedColor(with: traits)
        let grayUI = Palette.grayColor.resolvedColor(with: traits)
        let bodyUI = Palette.bodyColor.resolvedColor(with: traits)
        let lineUI = Palette.lineColor.resolvedColor(with: traits)
        let chipUI = Palette.chipColor.resolvedColor(with: traits)
        let dimUI = Palette.dimColor.resolvedColor(with: traits)
        return CardColors(
            card: cardUI.cgColor,
            cardClear: cardUI.withAlphaComponent(0).cgColor,
            line: lineUI.cgColor,
            chip: chipUI.cgColor,
            dim: dimUI.cgColor,
            ink: inkUI.cgColor,
            inkUI: inkUI,
            grayUI: grayUI,
            bodyUI: bodyUI
        )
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
        let isCompact: Bool
        let showsCaption: Bool
        let textWidth: Int
        let contentHeight: Int
        let isDark: Bool
    }

    struct Entry {
        let lines: [CardTextLayer.DrawnLine]
        let textY: CGFloat
        let textHeight: CGFloat
        let imageHeight: CGFloat
    }

    private static let limit = 1200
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
        if cache.count > 240 {
            cache.removeAll(keepingCapacity: false)
        }
    }

    static func clear() {
        cache.removeAll(keepingCapacity: false)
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
        let isCompact: Bool
        let isDark: Bool
    }

    private static let compactFont = UIFont.systemFont(ofSize: 11, weight: .medium)
    private static let listFont = UIFont.systemFont(ofSize: 12, weight: .medium)
    private static var cache: [Key: Item] = [:]

    static func trim() {
        if cache.count > 256 {
            cache.removeAll(keepingCapacity: false)
        }
    }

    static func clear() {
        cache.removeAll(keepingCapacity: false)
    }

    static func item(tag: String, isChip: Bool, isCompact: Bool, isDark: Bool) -> Item {
        let key = Key(tag: tag, isChip: isChip, isCompact: isCompact, isDark: isDark)
        if let existing = cache[key] {
            return existing
        }
        if cache.count > 1024 {
            cache.removeAll(keepingCapacity: true)
        }
        let colors = CardColors.forMode(isDark: isDark)
        let font = isCompact ? compactFont : listFont
        let attr = NSAttributedString(
            string: isChip ? "#\(tag)" : tag,
            attributes: [.font: font, .foregroundColor: isChip ? colors.bodyUI : colors.grayUI]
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
    private struct Key: Hashable {
        let isDark: Bool
        let scale: Int
    }

    private struct FormatKey: Hashable {
        let text: String
        let isDark: Bool
        let scale: Int
    }

    private static let formatFont = UIFont.systemFont(ofSize: 10, weight: .semibold)
    private static var pins: [Key: CGImage] = [:]
    private static var formats: [FormatKey: (image: CGImage, size: CGSize)] = [:]
    private static var selections: [Key: CGImage] = [:]

    static func clear() {
        pins.removeAll()
        selections.removeAll()
        formats.removeAll()
    }

    static func pin(isDark: Bool, scale: CGFloat) -> CGImage? {
        let s = max(1, Int(scale.rounded()))
        let key = Key(isDark: isDark, scale: s)
        if let cached = pins[key] { return cached }
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let raised = UIColor(Palette.raised).resolvedColor(with: traits)
        let edge = UIColor(Palette.edge).resolvedColor(with: traits)
        let ink = Palette.inkColor.resolvedColor(with: traits)
        let image = render(size: CGSize(width: 24, height: 24), scale: CGFloat(s)) { ctx, rect in
            raised.setFill()
            UIBezierPath(ovalIn: rect).fill()
            edge.setStroke()
            let stroke = UIBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            stroke.lineWidth = 1
            stroke.stroke()
            let config = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            if let glyph = UIImage(systemName: "pin.fill", withConfiguration: config)?.withTintColor(ink, renderingMode: .alwaysOriginal) {
                ctx.saveGState()
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.rotate(by: .pi / 4)
                let size = glyph.size
                glyph.draw(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
                ctx.restoreGState()
            }
        }
        if let image { pins[key] = image }
        return image
    }

    static func format(_ text: String, isDark: Bool, scale: CGFloat) -> (image: CGImage, size: CGSize)? {
        let s = max(1, Int(scale.rounded()))
        let key = FormatKey(text: text, isDark: isDark, scale: s)
        if let cached = formats[key] { return cached }
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let textSize = (text as NSString).size(withAttributes: [.font: formatFont])
        let size = CGSize(width: ceil(textSize.width) + 12, height: 18)
        let image = render(size: size, scale: CGFloat(s)) { _, rect in
            Palette.badgeColor.resolvedColor(with: traits).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 5).fill()
            Palette.rimColor.resolvedColor(with: traits).setStroke()
            UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 4.5).stroke()
            (text as NSString).draw(
                at: CGPoint(x: (rect.width - textSize.width) / 2, y: (rect.height - textSize.height) / 2),
                withAttributes: [.font: formatFont, .foregroundColor: Palette.bodyColor.resolvedColor(with: traits)]
            )
        }
        guard let image else { return nil }
        formats[key] = (image, size)
        return (image, size)
    }

    static func selection(isDark: Bool, scale: CGFloat) -> CGImage? {
        let s = max(1, Int(scale.rounded()))
        let key = Key(isDark: isDark, scale: s)
        if let cached = selections[key] { return cached }
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let ink = Palette.inkColor.resolvedColor(with: traits)
        let page = Palette.pageColor.resolvedColor(with: traits)
        let image = render(size: CGSize(width: 24, height: 24), scale: CGFloat(s)) { _, rect in
            ink.setFill()
            UIBezierPath(ovalIn: rect).fill()
            page.setStroke()
            let stroke = UIBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            stroke.lineWidth = 2
            stroke.stroke()
            let config = UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
            if let glyph = UIImage(systemName: "checkmark", withConfiguration: config)?.withTintColor(page, renderingMode: .alwaysOriginal) {
                let size = glyph.size
                glyph.draw(in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            }
        }
        if let image { selections[key] = image }
        return image
    }

    private static func render(size: CGSize, scale: CGFloat, draw: (CGContext, CGRect) -> Void) -> CGImage? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            draw(context.cgContext, CGRect(origin: .zero, size: size))
        }
        return image.cgImage
    }
}
#endif
